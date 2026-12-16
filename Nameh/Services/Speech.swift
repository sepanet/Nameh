import SwiftUI
import AVFoundation
import NaturalLanguage
import CryptoKit

// MARK: - Engines

/// Where the voice comes from. iOS has no Persian voice, so Persian needs one of the online engines.
enum SpeechEngine: String, Codable, CaseIterable, Identifiable {
    case automatic, system, edgeFree, googleFree, azure, openAI
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic"
        case .system: "iOS voices (offline)"
        case .edgeFree: "Microsoft Edge voice (free, online, Persian)"
        case .googleFree: "Google voice (free, online, no Persian)"
        case .azure: "Azure neural voices (API key)"
        case .openAI: "OpenAI voices (API key)"
        }
    }

    var keychainKey: String { "speech.\(rawValue)" }
    var apiKey: String { Keychain.get(keychainKey) ?? "" }

    /// The OpenAI key from the voice settings, or else from an OpenAI entry in the AI providers.
    @MainActor static var openAIKey: String {
        let own = SpeechEngine.openAI.apiKey
        if !own.isEmpty { return own }
        return SettingsStore.shared.data.aiProviders
            .first { $0.baseURL.contains("api.openai.com") && !($0.apiKey ?? "").isEmpty }?.apiKey ?? ""
    }

    /// Languages Google's free voice cannot speak.
    static let googleUnsupported: Set<String> = ["fa", "ps", "ku", "ckb"]
}

// MARK: - Reader with play / pause / previous / next

/// Reads text sentence by sentence so the user can pause, skip and go back.
@Observable
@MainActor
final class SpeechReader: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = SpeechReader()

    private(set) var sentences: [String] = []
    private(set) var index = 0
    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var isLoading = false
    var lastError: String?

    var isSpeaking: Bool { isActive && !isPaused }

    /// Faster or slower for this reading, on top of the speed in Settings (the button on the reading bar).
    private(set) var speedFactor: Double = 1
    static let speedSteps: [Double] = [0.75, 1, 1.25, 1.5, 2]

    func cycleSpeed() {
        let i = Self.speedSteps.firstIndex(of: speedFactor) ?? 1
        speedFactor = Self.speedSteps[(i + 1) % Self.speedSteps.count]
        // Online voices change at once; the device's own voice from the next sentence.
        if let player { player.rate = Self.playerRate(speedFactor) }
    }

    /// Online voices (Microsoft, Google, Azure, OpenAI) play as audio files at this rate.
    static func playerRate(_ factor: Double) -> Float {
        min(2, max(0.5, Float((0.6 + SettingsStore.shared.data.speechRateRTL * 0.85) * factor)))
    }
    var currentSentence: String { sentences.indices.contains(index) ? sentences[index] : "" }

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var audioCache: [Int: Data] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var language = "en"

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: Public controls

    func toggle(_ text: String) {
        if isActive { stop() } else { speak(text) }
    }

    func speak(_ text: String) {
        stop()
        let clean = MailContent.speakable(text).trimmed
        guard !clean.isEmpty else { return }
        language = Self.fixedLanguage ?? clean.dominantLanguageCode ?? (clean.isRTL ? "fa" : "en")
        sentences = Self.split(clean)
        index = 0
        isActive = true
        isPaused = false
        lastError = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        playCurrent()
    }

    func pauseOrResume() {
        guard isActive else { return }
        if isPaused {
            isPaused = false
            if synthesizer.isPaused { synthesizer.continueSpeaking() }
            else if let player { player.play() }
            else { playCurrent() }
        } else {
            isPaused = true
            if synthesizer.isSpeaking { synthesizer.pauseSpeaking(at: .word) }
            player?.pause()
        }
    }

    func next() { jump(to: index + 1) }
    func previous() { jump(to: max(0, index - 1)) }

    func stop() {
        generation += 1
        synthesizer.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
        audioCache = [:]
        isActive = false
        isPaused = false
        isLoading = false
    }

    private func jump(to newIndex: Int) {
        guard isActive else { return }
        guard newIndex < sentences.count else { stop(); return }
        generation += 1
        synthesizer.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
        index = newIndex
        isPaused = false
        playCurrent()
    }

    // MARK: Playback

    private func engine(for lang: String) -> SpeechEngine {
        let chosen = SettingsStore.shared.data.speechEngine
        if chosen == .googleFree, SpeechEngine.googleUnsupported.contains(lang) { return .edgeFree }
        if chosen != .automatic { return chosen }
        if Self.systemVoice(for: lang) != nil { return .system }
        if !SpeechEngine.azure.apiKey.isEmpty, !SettingsStore.shared.data.azureSpeechRegion.isEmpty { return .azure }
        if !SpeechEngine.openAIKey.isEmpty { return .openAI }
        return .edgeFree
    }

    /// Speech rate setting for a language: right-to-left languages have their own.
    static func rate(for lang: String) -> Double {
        let code = String(lang.prefix(2)).lowercased()
        let data = SettingsStore.shared.data
        return ["fa", "ar", "ur", "ps"].contains(code) ? data.speechRateRTL : data.speechRate
    }

    /// The language chosen by hand in Settings, if any.
    static var fixedLanguage: String? {
        let chosen = SettingsStore.shared.data.speechLanguage
        return chosen == "auto" ? nil : chosen
    }

    private func sentenceLanguage(_ sentence: String) -> String {
        if let fixed = Self.fixedLanguage { return fixed }
        guard sentence.count > 12, let detected = sentence.dominantLanguageCode else { return language }
        // Keep one Persian/Arabic voice for the whole text instead of switching on every short sentence.
        if ["fa", "ar"].contains(detected), ["fa", "ar"].contains(language) { return language }
        return detected
    }

    /// Switches the reading language (or back to automatic) and replays the current sentence.
    func setLanguage(_ code: String) {
        SettingsStore.shared.data.speechLanguage = code
        if code != "auto" { language = code }
        audioCache = [:]
        if isActive { jump(to: index) }
    }

    private func playCurrent() {
        guard isActive, sentences.indices.contains(index) else { stop(); return }
        let sentence = sentences[index]
        let lang = sentenceLanguage(sentence)
        let engine = engine(for: lang)
        let token = generation

        if engine == .system {
            guard let voice = Self.systemVoice(for: lang) else {
                lastError = String(localized: "iOS has no voice for this language. Choose an online voice in Settings › Reading & accessibility.")
                stop()
                return
            }
            let utterance = AVSpeechUtterance(string: sentence)
            utterance.voice = voice
            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                                 Float(SettingsStore.shared.data.speechRate * speedFactor) * AVSpeechUtteranceDefaultSpeechRate * 2)
            synthesizer.speak(utterance)
            return
        }

        isLoading = audioCache[index] == nil
        Task {
            do {
                let data = try await audio(for: index, engine: engine, lang: lang)
                guard token == generation, isActive else { return }
                isLoading = false
                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                player.enableRate = true
                player.rate = Self.playerRate(speedFactor)
                self.player = player
                if !isPaused { player.play() }
                prefetch(index + 1, engine: engine)
            } catch {
                guard token == generation else { return }
                lastError = error.localizedDescription
                stop()
            }
        }
    }

    private func prefetch(_ i: Int, engine: SpeechEngine) {
        guard sentences.indices.contains(i), audioCache[i] == nil else { return }
        let lang = sentenceLanguage(sentences[i])
        Task { _ = try? await audio(for: i, engine: engine, lang: lang) }
    }

    private func audio(for i: Int, engine: SpeechEngine, lang: String) async throws -> Data {
        if let cached = audioCache[i] { return cached }
        let key = engine == .openAI ? SpeechEngine.openAIKey : engine.apiKey
        var data: Data
        do {
            data = try await Self.fetchAudio(sentences[i], lang: lang, engine: engine, key: key)
        } catch where engine != .edgeFree && SettingsStore.shared.data.speechEngine == .automatic {
            // Fall back to the free Edge voice instead of stopping.
            data = try await Self.fetchAudio(sentences[i], lang: lang, engine: .edgeFree, key: "")
        }
        audioCache[i] = data
        return data
    }

    private func finishedSentence() {
        guard isActive, !isPaused else { return }
        audioCache[index] = nil
        if index + 1 < sentences.count {
            index += 1
            player = nil
            playCurrent()
        } else {
            stop()
        }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finishedSentence() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finishedSentence() }
    }

    // MARK: Helpers

    static func systemVoice(for lang: String) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) }
            .max { $0.quality.rawValue < $1.quality.rawValue }
    }

    /// Sentences, with long ones cut at commas/spaces (online voices accept short pieces only).
    static func split(_ text: String, maxLength: Int = 180) -> [String] {
        var result: [String] = []
        let tokenizer = NLTokenizer(unit: .sentence)
        for paragraph in text.components(separatedBy: .newlines) where !paragraph.trimmed.isEmpty {
            tokenizer.string = paragraph
            tokenizer.enumerateTokens(in: paragraph.startIndex..<paragraph.endIndex) { range, _ in
                var sentence = paragraph[range].trimmed
                while sentence.count > maxLength {
                    let cut = sentence.index(sentence.startIndex, offsetBy: maxLength)
                    let head = sentence[..<cut]
                    let breakAt = head.lastIndex(where: { "،,;؛ ".contains($0) }) ?? cut
                    let end = breakAt == sentence.startIndex ? cut : breakAt
                    result.append(String(sentence[..<end]).trimmed)
                    sentence = String(sentence[end...]).trimmed
                }
                if !sentence.isEmpty { result.append(sentence) }
                return true
            }
        }
        return result
    }

    nonisolated static func fetchAudio(_ text: String, lang: String, engine: SpeechEngine, key: String) async throws -> Data {
        switch engine {
        case .edgeFree, .automatic, .system:
            return try await EdgeTTS.synthesize(text, voice: azureVoice(lang), lang: lang)

        case .googleFree:
            if SpeechEngine.googleUnsupported.contains(lang) {
                throw MailError.unsupported(String(localized: "Google's free voice cannot speak this language. Choose the Microsoft Edge voice in Settings › Reading & accessibility."))
            }
            // Same public endpoint Google Translate's speaker button uses (unofficial, short texts only).
            var comps = URLComponents(string: "https://translate.google.com/translate_tts")!
            comps.queryItems = [URLQueryItem(name: "ie", value: "UTF-8"), URLQueryItem(name: "client", value: "tw-ob"),
                                URLQueryItem(name: "tl", value: lang), URLQueryItem(name: "q", value: text)]
            var req = URLRequest(url: comps.url!, timeoutInterval: 20)
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            return try await HTTP.data(req)

        case .azure:
            let region = await MainActor.run { SettingsStore.shared.data.azureSpeechRegion.trimmed }
            guard !key.isEmpty, !region.isEmpty else {
                throw MailError.auth(String(localized: "Add the Azure Speech key and region in Settings › Reading & accessibility."))
            }
            let rate = await MainActor.run { Int((SettingsStore.shared.data.speechRateRTL / 0.5 - 1) * 100) }
            let ssml = """
            <speak version="1.0" xml:lang="\(lang)"><voice name="\(azureVoice(lang))">\
            <prosody rate="\(rate >= 0 ? "+" : "")\(rate)%">\(text.htmlEscaped)</prosody></voice></speak>
            """
            var req = URLRequest(url: URL(string: "https://\(region).tts.speech.microsoft.com/cognitiveservices/v1")!,
                                 timeoutInterval: 30)
            req.httpMethod = "POST"
            req.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
            req.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
            req.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
            req.setValue("Nameh", forHTTPHeaderField: "User-Agent")
            req.httpBody = Data(ssml.utf8)
            return try await HTTP.data(req)

        case .openAI:
            guard !key.isEmpty else {
                throw MailError.auth(String(localized: "Add the OpenAI key in Settings › Reading & accessibility."))
            }
            let body: [String: Any] = ["model": "gpt-4o-mini-tts", "voice": "alloy", "input": text, "response_format": "mp3"]
            return try await HTTP.data(try HTTP.request(URL(string: "https://api.openai.com/v1/audio/speech")!,
                                                        method: "POST", bearer: key, json: body, timeout: 45))
        }
    }

    nonisolated static func azureVoice(_ lang: String) -> String {
        switch lang {
        case "fa": "fa-IR-DilaraNeural"
        case "de": "de-DE-KatjaNeural"
        case "fr": "fr-FR-DeniseNeural"
        case "es": "es-ES-ElviraNeural"
        case "ar": "ar-SA-ZariyahNeural"
        case "tr": "tr-TR-EmelNeural"
        case "it": "it-IT-ElsaNeural"
        case "ru": "ru-RU-SvetlanaNeural"
        case "zh": "zh-CN-XiaoxiaoNeural"
        case "ja": "ja-JP-NanamiNeural"
        default: "en-US-JennyNeural"
        }
    }
}

// MARK: - Floating player

/// Appears while something is being read aloud: previous, play/pause, next and stop.
struct SpeechPlayerBar: View {
    @Environment(\.theme) private var theme
    private var reader: SpeechReader { .shared }
    private var languageBadge: String {
        let chosen = SettingsStore.shared.data.speechLanguage
        return chosen == "auto" ? "A" : chosen.uppercased()
    }

    var body: some View {
        if reader.isActive || reader.lastError != nil {
            VStack(spacing: 6) {
                if let error = reader.lastError, !reader.isActive {
                    HStack {
                        Label(error, systemImage: "exclamationmark.triangle").font(.footnote)
                        Button { reader.lastError = nil } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(Text("Close"))
                    }
                    .foregroundStyle(.orange)
                } else {
                    BidiText(reader.currentSentence)
                        .font(.footnote)
                        .lineLimit(2)
                        .foregroundStyle(theme.secondaryText)
                    HStack(spacing: 26) {
                        Button { reader.previous() } label: { Image(systemName: "backward.fill") }
                            .accessibilityLabel(Text("Previous sentence"))
                        Button { reader.pauseOrResume() } label: {
                            if reader.isLoading { ProgressView() }
                            else { Image(systemName: reader.isPaused ? "play.fill" : "pause.fill").font(.title2) }
                        }
                        .accessibilityLabel(reader.isPaused ? Text("Play") : Text("Pause"))
                        Button { reader.next() } label: { Image(systemName: "forward.fill") }
                            .accessibilityLabel(Text("Next sentence"))
                        Button { reader.stop() } label: { Image(systemName: "stop.fill") }
                            .accessibilityLabel(Text("Stop"))
                        // Faster or slower right now: 0.75× … 2×.
                        Button { reader.cycleSpeed() } label: {
                            Text(verbatim: reader.speedFactor.formatted(.number.precision(.fractionLength(0...2))) + "×")
                                .font(.callout.weight(.semibold).monospacedDigit())
                                .frame(minWidth: 40)
                        }
                        .accessibilityLabel(Text("Speed"))
                        Menu {
                            Picker("Language", selection: Binding(
                                get: { SettingsStore.shared.data.speechLanguage },
                                set: { reader.setLanguage($0) })) {
                                Text("Automatic").tag("auto")
                                ForEach(translationLanguages, id: \.self) { code in
                                    Text(verbatim: SettingsStore.shared.languageName(code)).tag(code)
                                }
                            }
                        } label: {
                            Text(verbatim: "\(reader.index + 1)/\(reader.sentences.count) · \(languageBadge)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.secondaryText)
                        }
                        .accessibilityLabel(Text("Language"))
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}


// MARK: - Microsoft Edge "Read aloud" voices

/// The free neural voices Microsoft Edge uses for its Read Aloud feature (unofficial, may change).
/// They include natural Persian voices (fa-IR-DilaraNeural, fa-IR-FaridNeural).
enum EdgeTTS {
    private static let trustedToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let chromiumVersion = "143.0.3650.75"

    /// Rolling token the service requires: SHA-256 of Windows file-time ticks (rounded to 5 minutes) + client token.
    private static func secMSGEC() -> String {
        var seconds = Date().timeIntervalSince1970 + 11_644_473_600
        seconds -= seconds.truncatingRemainder(dividingBy: 300)
        let ticks = String(format: "%.0f", seconds * 10_000_000)
        let digest = SHA256.hash(data: Data((ticks + trustedToken).utf8))
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    /// Tries a second time after a short pause (the service sometimes drops the first connection).
    static func synthesize(_ text: String, voice: String, lang: String) async throws -> Data {
        do {
            return try await attempt(text, voice: voice, lang: lang)
        } catch {
            try await Task.sleep(for: .milliseconds(600))
            return try await attempt(text, voice: voice, lang: lang)
        }
    }

    private static func attempt(_ text: String, voice: String, lang: String) async throws -> Data {
        let connectionID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var comps = URLComponents(string: "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1")!
        comps.queryItems = [
            .init(name: "TrustedClientToken", value: trustedToken),
            .init(name: "Sec-MS-GEC", value: secMSGEC()),
            .init(name: "Sec-MS-GEC-Version", value: "1-\(chromiumVersion)"),
            .init(name: "ConnectionId", value: connectionID),
        ]
        var request = URLRequest(url: comps.url!, timeoutInterval: 20)
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromiumVersion.split(separator: ".")[0]).0.0.0 Safari/537.36 Edg/\(chromiumVersion)",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        // Since 2025 the service also wants a random client id as a cookie, as Edge sends it.
        request.setValue("muid=\(UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased());", forHTTPHeaderField: "Cookie")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        let stamp = Date().formatted(.iso8601)
        let config = """
        X-Timestamp:\(stamp)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n\
        {"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},\
        "outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}
        """
        try await socket.send(.string(config))
        let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='\(lang)'>"
            + "<voice name='\(voice)'><prosody pitch='+0Hz' rate='+0%' volume='+0%'>\(text.htmlEscaped)</prosody></voice></speak>"
        let message = "X-RequestId:\(connectionID)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(stamp)Z\r\nPath:ssml\r\n\r\n" + ssml
        try await socket.send(.string(message))

        var audio = Data()
        while true {
            switch try await socket.receive() {
            case .string(let s):
                if s.contains("Path:turn.end") {
                    guard !audio.isEmpty else { throw MailError.server("Edge voice returned no audio") }
                    return audio
                }
            case .data(let d):
                // 2-byte big-endian header length, header text, then MP3 bytes.
                guard d.count > 2 else { continue }
                let headerLength = Int(d[d.startIndex]) << 8 | Int(d[d.startIndex + 1])
                let start = d.startIndex + 2 + headerLength
                guard start <= d.endIndex else { continue }
                let header = String(decoding: d[(d.startIndex + 2)..<start], as: UTF8.self)
                if header.contains("Path:audio") { audio.append(d[start...]) }
            @unknown default:
                continue
            }
        }
    }
}
