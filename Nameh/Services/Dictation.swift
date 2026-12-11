import SwiftUI
import AVFoundation
import Speech

/// Speech-to-text for the assistant and AI prompts.
/// Uses Apple's recogniser when it supports the language; otherwise records the audio and sends it to a
/// Whisper endpoint (OpenAI or Groq) using a key the user already entered.
@MainActor @Observable
final class Dictation {
    static let shared = Dictation()

    private(set) var isRecording = false
    private(set) var isTranscribing = false
    /// The microphone button that started the current recording (several fields can show one).
    private(set) var owner: UUID?
    var errorMessage: String?

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recorder: AVAudioRecorder?
    private var onText: ((String) -> Void)?
    private var language = "en"

    /// Starts listening. `onText` receives the full transcript so far (live recogniser) or once at the end (Whisper).
    func start(language: String, settings: SettingsStore, owner: UUID? = nil, onText: @escaping (String) -> Void) async {
        stop()
        self.owner = owner
        errorMessage = nil
        self.onText = onText
        self.language = language
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = String(localized: "Microphone access is off. Turn it on in Settings › Nameh.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: Self.localeID(language))),
               recognizer.isAvailable, await Self.speechAuthorized() {
                try startLive(recognizer)
            } else if settings.data.dictationUseAI, Self.whisperEndpoint(settings) != nil {
                try startRecording()
            } else if !settings.data.dictationUseAI {
                errorMessage = String(localized: "This language is not recognised by the device. Turn on “Use AI for other languages” in Settings › Microphone.")
                return
            } else {
                errorMessage = String(localized: "Voice input for this language needs an OpenAI or Groq key (Settings › AI or Read aloud).")
                return
            }
            isRecording = true
        } catch {
            errorMessage = error.localizedDescription
            stop()
        }
    }

    /// Stops listening; with Whisper this uploads the recording and delivers the text.
    func finish(settings: SettingsStore) async {
        guard isRecording else { return }
        if let recorder {
            let url = recorder.url
            recorder.stop()
            self.recorder = nil
            isRecording = false
            isTranscribing = true
            defer { isTranscribing = false; try? FileManager.default.removeItem(at: url) }
            do {
                let text = try await Self.whisper(url, language: language, settings: settings)
                onText?(text)
            } catch {
                errorMessage = error.localizedDescription
            }
            deactivate()
        } else {
            stop()
        }
    }

    func stop() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        recorder?.stop()
        recorder = nil
        if isRecording { deactivate() }
        isRecording = false
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Apple recogniser

    private func startLive(_ recognizer: SFSpeechRecognizer) throws {
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        try engine.start()
        self.engine = engine
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = (result?.isFinal ?? false) || error != nil
            Task { @MainActor in
                guard let self else { return }
                if let text { self.onText?(text) }
                if done, self.request === request { self.stop() }
            }
        }
    }

    /// How speech in a language is turned into text on this device.
    enum Support { case device, ai, none }

    static func support(for language: String, settings: SettingsStore) -> Support {
        let id = localeID(language)
        let onDevice = SFSpeechRecognizer.supportedLocales().contains { $0.identifier.replacingOccurrences(of: "_", with: "-") == id }
        if onDevice { return .device }
        if settings.data.dictationUseAI, whisperEndpoint(settings) != nil { return .ai }
        return .none
    }

    /// Whether an AI speech service (OpenAI or Groq key) is set up.
    static func hasAIService(_ settings: SettingsStore) -> Bool { whisperEndpoint(settings) != nil }

    private static func speechAuthorized() async -> Bool {
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    private static func localeID(_ code: String) -> String {
        ["fa": "fa-IR", "en": "en-US", "de": "de-DE", "fr": "fr-FR", "es": "es-ES", "ar": "ar-SA", "tr": "tr-TR",
         "it": "it-IT", "ru": "ru-RU", "zh": "zh-CN", "ja": "ja-JP"][code] ?? code
    }

    // MARK: Whisper

    private func startRecording() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                                       AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        guard recorder.record() else { throw MailError.server("Recording failed") }
        self.recorder = recorder
    }

    private static func whisperEndpoint(_ settings: SettingsStore) -> (url: URL, key: String, model: String)? {
        let speechKey = SpeechEngine.openAIKey
        if !speechKey.isEmpty { return (URL(string: "https://api.openai.com/v1/audio/transcriptions")!, speechKey, "whisper-1") }
        for p in settings.data.aiProviders where p.kind == .openAICompatible {
            guard let key = p.apiKey, !key.isEmpty else { continue }
            let base = p.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if base.contains("api.openai.com") { return (URL(string: base + "/audio/transcriptions")!, key, "whisper-1") }
            if base.contains("api.groq.com") { return (URL(string: base + "/audio/transcriptions")!, key, "whisper-large-v3") }
        }
        return nil
    }

    private static func whisper(_ file: URL, language: String, settings: SettingsStore) async throws -> String {
        guard let endpoint = whisperEndpoint(settings) else { throw AIError.unavailable("Whisper") }
        let boundary = "nameh-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", endpoint.model)
        field("language", language)
        if language == "fa" { field("prompt", "این یک متن فارسی است.") }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/m4a\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: endpoint.url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: req, from: body)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = json?["text"] as? String else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw MailError.server(message)
        }
        return language == "fa" ? text.trimmed.persianNormalized : text.trimmed
    }
}

/// Microphone button. Tap to start, tap again to stop. Long-press to choose the spoken language.
struct DictationButton: View {
    /// The field the spoken text is appended to.
    @Binding var text: String
    var size: CGFloat = 22
    @State private var base = ""
    @State private var token = UUID()
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @AppStorage("dictation.language") private var language = ""
    private var dictation: Dictation { .shared }

    private var code: String { language.isEmpty ? settings.uiLanguageCode : language }
    /// Only the button that started the recording shows it.
    private var mine: Bool { dictation.owner == token }
    private var recording: Bool { mine && dictation.isRecording }

    var body: some View {
        Menu {
            Picker("Spoken language", selection: Binding(get: { code }, set: { language = $0 })) {
                ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
            }
        } label: {
            Group {
                if mine && dictation.isTranscribing {
                    ProgressView()
                } else {
                    Image(systemName: recording ? "stop.circle.fill" : "mic.fill")
                        .font(.system(size: size))
                        .foregroundStyle(recording ? .red : theme.accent)
                        .symbolEffect(.pulse, isActive: recording)
                }
            }
            .frame(minWidth: 32, minHeight: 32)
        } primaryAction: {
            Task {
                if recording {
                    await dictation.finish(settings: settings)
                } else {
                    base = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    await dictation.start(language: code, settings: settings, owner: token) { transcript in
                        text = base.isEmpty ? transcript : base + " " + transcript
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(recording ? Text("Stop dictation") : Text("Dictate"))
        .accessibilityHint(Text("Long-press to choose the spoken language"))
        .alert("Voice input", isPresented: Binding(get: { mine && dictation.errorMessage != nil },
                                                    set: { if !$0 { dictation.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: dictation.errorMessage ?? "")
        }
        .onDisappear { if mine { dictation.stop() } }
    }
}

/// A small microphone next to a text field: spoken text is added to the field.
/// Hidden when the microphone is turned off in Settings.
struct DictationAccessory: ViewModifier {
    @Binding var text: String
    var size: CGFloat = 17
    @Environment(SettingsStore.self) private var settings

    func body(content: Content) -> some View {
        if settings.data.dictationEnabled {
            HStack(alignment: .center, spacing: 6) {
                content
                DictationButton(text: $text, size: size)
            }
        } else {
            content
        }
    }
}

extension View {
    /// Adds a microphone button for this field (see Settings › Microphone).
    func dictation(_ text: Binding<String>, size: CGFloat = 17) -> some View {
        modifier(DictationAccessory(text: text, size: size))
    }
}

/// A microphone that hands over the spoken text once, when the recording ends (for rich text editors).
struct DictationInsertButton: View {
    var size: CGFloat = 17
    let onText: (String) -> Void
    @State private var buffer = ""
    private var dictation: Dictation { .shared }

    var body: some View {
        DictationButton(text: $buffer, size: size)
            .onChange(of: dictation.isRecording) { _, now in if !now, !dictation.isTranscribing { commit() } }
            .onChange(of: dictation.isTranscribing) { _, busy in if !busy { commit() } }
    }

    private func commit() {
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        if !text.isEmpty { onText(text) }
    }
}
