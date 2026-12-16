import SwiftUI
import AVFoundation
import Speech

/// Speech-to-text for every microphone in the app.
/// Languages the device recognises itself are written live by Apple's recogniser. For the others (Persian, for
/// example) the audio is cut into pieces at the speaker's pauses and each piece goes at once to an AI speech service
/// with the user's own key (OpenAI gpt-4o-transcribe, Groq Whisper large-v3 or Gemini), with the text so far as
/// context: the text appears a moment after each pause instead of after Stop. Pieces without speech are never sent.
@MainActor @Observable
final class Dictation {
    static let shared = Dictation()

    private(set) var isRecording = false
    /// Spoken pieces are still being turned into text (after Stop).
    private(set) var isTranscribing = false
    /// 0…1: how loud the voice is right now (the moving bar next to the microphone).
    private(set) var level: Double = 0
    /// The microphone button that started the current recording (several fields can show one).
    private(set) var owner: UUID?
    var errorMessage: String?

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var chunker: SpeechChunker?
    private var service: SpeechService?
    private var onText: ((String) -> Void)?
    private var language = "en"
    /// AI: the text of each piece in order; nil while it is on its way.
    private var pieces: [String?] = []
    /// A new recording ignores late answers for an older one.
    private var session = UUID()
    private var lastLevel = Date.distantPast

    /// Starts listening. `onText` receives the whole text so far, again after every change.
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
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            if settings.data.dictationAlwaysAI, let service = SpeechService.find(settings) {
                try startAI(service)
            } else if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: Self.localeID(language))),
               recognizer.isAvailable, await Self.speechAuthorized() {
                try startLive(recognizer)
            } else if settings.data.dictationUseAI, let service = SpeechService.find(settings) {
                try startAI(service)
            } else if !settings.data.dictationUseAI {
                errorMessage = String(localized: "This language is not recognised by the device. Turn on “Use AI for other languages” in Settings › Microphone.")
                return
            } else {
                errorMessage = String(localized: "Voice input for this language needs an OpenAI, Groq or Gemini key (Settings › AI providers).")
                return
            }
            isRecording = true
        } catch {
            errorMessage = error.localizedDescription
            stop()
        }
    }

    /// Stops listening; the last piece is still turned into text.
    func finish(settings: SettingsStore) async {
        guard isRecording else { return }
        if let chunker {
            stopEngine()
            chunker.flush()
            self.chunker = nil
            isRecording = false
            level = 0
            if pieces.contains(where: { $0 == nil }) { isTranscribing = true } else { deactivate() }
        } else {
            stop()
        }
    }

    func stop() {
        session = UUID()
        stopEngine()
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        chunker = nil
        if isRecording || isTranscribing { deactivate() }
        isRecording = false
        isTranscribing = false
        level = 0
    }

    private func stopEngine() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// From the audio thread, at most about 15 times a second.
    nonisolated private func report(level value: Double) {
        Task { @MainActor in
            guard self.isRecording, Date.now.timeIntervalSince(self.lastLevel) > 0.066 else { return }
            self.lastLevel = .now
            self.level = value
        }
    }

    // MARK: Apple recogniser

    private func startLive(_ recognizer: SFSpeechRecognizer) throws {
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            self?.report(level: SpeechChunker.loudness(SpeechChunker.decibels(buffer)))
        }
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

    // MARK: AI speech service, piece by piece

    private func startAI(_ service: SpeechService) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let id = session
        guard let chunker = SpeechChunker(inputFormat: format,
                                          onPiece: { [weak self] samples in
                                              Task { @MainActor in self?.transcribe(samples, session: id) }
                                          },
                                          onLevel: { [weak self] value in self?.report(level: value) }) else {
            throw MailError.server(String(localized: "The microphone could not be used."))
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in chunker.add(buffer) }
        engine.prepare()
        try engine.start()
        self.engine = engine
        self.chunker = chunker
        self.service = service
        pieces = []
    }

    private func transcribe(_ samples: [Int16], session id: UUID) {
        guard id == session, let service else { return }
        let index = pieces.count
        pieces.append(nil)
        // The text so far helps with names and with words cut at the edge of a piece.
        let context = String(pieces.compactMap { $0 }.joined(separator: " ").suffix(400))
        let language = language
        Task {
            var text = ""
            do {
                text = try await service.transcribe(SpeechChunker.wav(samples), language: language, context: context)
            } catch {
                if self.session == id, self.errorMessage == nil { self.errorMessage = error.localizedDescription }
            }
            guard self.session == id, self.pieces.indices.contains(index) else { return }
            self.pieces[index] = language == "fa" ? text.trimmed.persianNormalized : text.trimmed
            self.deliver()
            if !self.isRecording, !self.pieces.contains(where: { $0 == nil }) {
                self.isTranscribing = false
                self.deactivate()
            }
        }
    }

    /// The pieces that are done, up to the first one still on its way.
    private func deliver() {
        var done: [String] = []
        for piece in pieces {
            guard let piece else { break }
            if !piece.isEmpty { done.append(piece) }
        }
        onText?(done.joined(separator: " "))
    }

    // MARK: Support

    /// How speech in a language is turned into text on this device.
    enum Support { case device, ai, none }

    static func support(for language: String, settings: SettingsStore) -> Support {
        let id = localeID(language)
        if settings.data.dictationAlwaysAI, SpeechService.find(settings) != nil { return .ai }
        let onDevice = SFSpeechRecognizer.supportedLocales().contains { $0.identifier.replacingOccurrences(of: "_", with: "-") == id }
        if onDevice { return .device }
        if settings.data.dictationUseAI, SpeechService.find(settings) != nil { return .ai }
        return .none
    }

    /// Whether an AI speech service (OpenAI, Groq or Gemini key) is set up.
    static func hasAIService(_ settings: SettingsStore) -> Bool { SpeechService.find(settings) != nil }

    /// The service and model used for languages the device does not know, for Settings.
    static func aiServiceName(_ settings: SettingsStore) -> String? { SpeechService.find(settings)?.title }

    private static func speechAuthorized() async -> Bool {
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    private static func localeID(_ code: String) -> String {
        ["fa": "fa-IR", "en": "en-US", "de": "de-DE", "fr": "fr-FR", "es": "es-ES", "ar": "ar-SA", "tr": "tr-TR",
         "it": "it-IT", "ru": "ru-RU", "zh": "zh-CN", "ja": "ja-JP"][code] ?? code
    }
}

/// An AI service that turns a piece of speech into text, with the user's own key.
struct SpeechService: Sendable {
    enum Kind: Sendable { case openAI, groq, gemini }
    var kind: Kind
    var url: URL
    var key: String
    var model: String

    var title: String {
        switch kind {
        case .openAI: "OpenAI \(model)"
        case .groq: "Groq \(model)"
        case .gemini: "Gemini"
        }
    }

    /// The best one the user has a key for: OpenAI's newest transcription model, then Groq's large Whisper, then Gemini.
    @MainActor static func find(_ settings: SettingsStore) -> SpeechService? {
        let openAI = SpeechEngine.openAIKey
        if !openAI.isEmpty {
            return SpeechService(kind: .openAI, url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!,
                                 key: openAI, model: "gpt-4o-transcribe")
        }
        for p in settings.data.aiProviders where p.kind == .openAICompatible {
            guard let key = p.apiKey, !key.isEmpty else { continue }
            let base = p.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if base.contains("api.groq.com"), let url = URL(string: base + "/audio/transcriptions") {
                return SpeechService(kind: .groq, url: url, key: key, model: "whisper-large-v3")
            }
        }
        for p in settings.data.aiProviders where p.kind == .gemini {
            guard let key = p.apiKey, !key.isEmpty else { continue }
            let base = p.baseURL.isEmpty ? "https://generativelanguage.googleapis.com/v1beta"
                                         : p.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let url = URL(string: base + "/models/gemini-flash-latest:generateContent") {
                return SpeechService(kind: .gemini, url: url, key: key, model: "gemini-flash-latest")
            }
        }
        return nil
    }

    func transcribe(_ wav: Data, language: String, context: String) async throws -> String {
        kind == .gemini ? try await gemini(wav, language: language, context: context)
                        : try await whisper(wav, language: language, context: context)
    }

    private func whisper(_ wav: Data, language: String, context: String) async throws -> String {
        let boundary = "nameh-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        field("language", language)
        field("response_format", "json")
        let hint = language == "fa" && context.isEmpty ? "این یک متن فارسی است." : context
        if !hint.isEmpty { field("prompt", hint) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: req, from: body)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = json?["text"] as? String else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw MailError.server(message)
        }
        return text
    }

    private func gemini(_ wav: Data, language: String, context: String) async throws -> String {
        let name = Locale(identifier: "en").localizedString(forLanguageCode: language) ?? language
        var instruction = "Transcribe the speech in this audio exactly as it is spoken, in \(name), with punctuation. "
            + "Reply with the transcript only. If there is no speech, reply with nothing."
        if !context.isEmpty { instruction += "\nThe text just before it, for context only (do not repeat it): \(context)" }
        let payload: [String: Any] = [
            "contents": [["parts": [["text": instruction],
                                    ["inline_data": ["mime_type": "audio/wav", "data": wav.base64EncodedString()]]]]],
            "generationConfig": ["temperature": 0],
        ]
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw MailError.server(message)
        }
        let parts = (((json?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        return parts.compactMap { $0["text"] as? String }.joined()
    }
}

/// Collects the microphone's sound as 16 kHz mono and hands it over in pieces, each ending at a pause in the speech
/// (at the latest after 20 seconds). Stretches without speech are dropped. Runs on the audio thread.
final class SpeechChunker: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outFormat: AVAudioFormat
    private let inputRate: Double
    private let onPiece: ([Int16]) -> Void
    private let onLevel: (Double) -> Void
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var speech = 0
    private var silence = 0
    /// The loudness of the room without speech (dB), followed slowly.
    private var noise: Float = -60

    private static let rate = 16_000

    init?(inputFormat: AVAudioFormat, onPiece: @escaping ([Int16]) -> Void, onLevel: @escaping (Double) -> Void) {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Self.rate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: out) else { return nil }
        self.converter = converter
        self.outFormat = out
        self.inputRate = inputFormat.sampleRate
        self.onPiece = onPiece
        self.onLevel = onLevel
    }

    static func decibels(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return -120 }
        let channel = data[0]
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += channel[i] * channel[i] }
        return 20 * log10(max(sqrt(sum / Float(n)), 1e-7))
    }

    /// -55 dB and below: 0, -12 dB and above: 1.
    static func loudness(_ db: Float) -> Double { Double(max(0, min(1, (db + 55) / 43))) }

    func add(_ buffer: AVAudioPCMBuffer) {
        let db = Self.decibels(buffer)
        onLevel(Self.loudness(db))
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Double(Self.rate) / inputRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let channel = out.int16ChannelData?[0] else { return }
        let n = Int(out.frameLength)

        lock.lock()
        defer { lock.unlock() }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: n))
        // Speech: clearly louder than the room.
        let isSpeech = db > max(noise + 10, -50)
        if isSpeech {
            speech += n
            silence = 0
            noise += 0.002 * (db - noise)
        } else {
            silence += n
            noise += (db < noise ? 0.3 : 0.02) * (db - noise)
        }
        let r = Self.rate
        if (speech > r * 3 / 10 && silence > r * 7 / 10) || samples.count > r * 20 {
            cut()
        } else if speech == 0, samples.count > r * 3 {
            // Nothing said yet: keep only the last half second, where a word may be starting.
            samples = Array(samples.suffix(r / 2))
        }
    }

    /// Hands over what is left (Stop).
    func flush() {
        lock.lock()
        defer { lock.unlock() }
        cut()
    }

    private func cut() {
        let piece = samples
        let spoke = speech > Self.rate / 4
        samples = []
        speech = 0
        silence = 0
        if spoke { onPiece(piece) }
    }

    /// A WAV file (16-bit, 16 kHz, mono) of the samples.
    static func wav(_ samples: [Int16]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(Data("RIFF".utf8)); u32(36 + bytes); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(bytes)
        samples.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        return d
    }
}

/// A small bar that moves with the voice while a microphone listens.
struct DictationLevelBar: View {
    var color: Color = .red
    private let shape: [Double] = [0.55, 0.85, 1, 0.8, 0.5]

    var body: some View {
        let level = Dictation.shared.level
        HStack(spacing: 2) {
            ForEach(shape.indices, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: 4 + 14 * shape[i] * level)
            }
        }
        .frame(height: 18)
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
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
                } else if recording {
                    // The bar moves with the voice; the text appears in the field while speaking.
                    HStack(spacing: 5) {
                        DictationLevelBar()
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: size))
                            .foregroundStyle(.red)
                    }
                } else {
                    Image(systemName: "mic.fill")
                        .font(.system(size: size))
                        .foregroundStyle(theme.accent)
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

/// A microphone for a rich text editor: what is said is written into the text at the cursor while speaking
/// (at the end when the editor is not being edited), and corrected in place as the recogniser hears more.
struct DictationLiveButton: View {
    var size: CGFloat = 17
    let editor: RichTextController
    @State private var buffer = ""
    private var dictation: Dictation { .shared }

    var body: some View {
        DictationButton(text: $buffer, size: size)
            .onChange(of: buffer) { _, text in
                if !text.isEmpty { editor.liveDictation(text) }
            }
            .onChange(of: dictation.isRecording) { _, now in if !now, !dictation.isTranscribing { end() } }
            .onChange(of: dictation.isTranscribing) { _, busy in if !busy, !dictation.isRecording { end() } }
            .onDisappear { end() }
    }

    private func end() {
        editor.endLiveDictation()
        buffer = ""
    }
}

