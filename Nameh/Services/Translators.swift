import Foundation
import SwiftUI

// MARK: - Translator configuration

/// Every translation engine the app can use. Free engines need no account; the others need an API key.
enum TranslatorKind: String, Codable, CaseIterable, Identifiable {
    // Built in
    case ai, apple
    // Free, no key
    case googleFree, bingFree, lingva, myMemory
    // Own server or API key
    case libreTranslate, azure, googleCloud, deepL, yandexCloud

    var id: String { rawValue }

    var defaultName: String {
        switch self {
        case .ai: "AI"
        case .apple: "Apple"
        case .googleFree: "Google Translate"
        case .bingFree: "Microsoft Translator (Bing)"
        case .lingva: "Lingva"
        case .myMemory: "MyMemory"
        case .libreTranslate: "LibreTranslate"
        case .azure: "Azure AI Translator"
        case .googleCloud: "Google Cloud Translation"
        case .deepL: "DeepL"
        case .yandexCloud: "Yandex Translate"
        }
    }

    var icon: String {
        switch self {
        case .ai: "sparkles"
        case .apple: "apple.logo"
        case .googleFree, .googleCloud: "g.circle"
        case .bingFree, .azure: "b.circle"
        case .lingva: "l.circle"
        case .myMemory: "m.circle"
        case .libreTranslate: "building.columns"
        case .deepL: "d.circle"
        case .yandexCloud: "y.circle"
        }
    }

    enum Access { case builtIn, free, key, server }
    var access: Access {
        switch self {
        case .ai, .apple: .builtIn
        case .googleFree, .bingFree, .lingva, .myMemory: .free
        case .azure, .googleCloud, .deepL, .yandexCloud: .key
        case .libreTranslate: .server
        }
    }

    var needsKey: Bool { access == .key }
    var usesBaseURL: Bool { [.lingva, .libreTranslate, .azure].contains(self) }
    var usesRegion: Bool { self == .azure }

    var defaultBaseURL: String {
        switch self {
        case .lingva: "https://lingva.ml"
        case .libreTranslate: "https://libretranslate.com"
        case .azure: "https://api.cognitive.microsofttranslator.com"
        default: ""
        }
    }

    var keyLabel: LocalizedStringKey {
        switch self {
        case .myMemory: "E-mail (optional, raises the daily limit)"
        case .yandexCloud: "API key (Api-Key …)"
        case .libreTranslate: "API key (if the server needs one)"
        default: "API key"
        }
    }

    var note: LocalizedStringKey {
        switch self {
        case .ai: "Uses your default AI provider. Best Persian quality: correct half-spaces and punctuation."
        case .apple: "Runs privately on the device (iOS 18+). Persian is not supported by Apple yet."
        case .googleFree, .bingFree:
            "Free public endpoint used by many translator apps. No account needed, but it is unofficial and may be rate-limited."
        case .lingva: "Free open-source front end for Google Translate. You can enter another Lingva instance."
        case .myMemory: "Free translation memory service, about 5,000 characters per day (50,000 with an e-mail)."
        case .libreTranslate: "Open-source engine. Use your own server or a public instance; libretranslate.com needs a key."
        case .azure: "Microsoft Azure AI Translator. Free tier: 2 million characters per month. Enter the key and the resource region."
        case .googleCloud: "Google Cloud Translation API (v2) key."
        case .deepL: "DeepL API key. Free keys (ending in :fx) are detected automatically. DeepL may not support every language."
        case .yandexCloud: "Yandex Cloud Translate API key. The folder ID goes in the Region field if your key needs it."
        }
    }

    var signUpURL: URL? {
        switch self {
        case .azure: URL(string: "https://portal.azure.com/#create/Microsoft.CognitiveServicesTextTranslation")
        case .googleCloud: URL(string: "https://console.cloud.google.com/apis/library/translate.googleapis.com")
        case .deepL: URL(string: "https://www.deepl.com/pro-api")
        case .yandexCloud: URL(string: "https://yandex.cloud/en/services/translate")
        case .libreTranslate: URL(string: "https://portal.libretranslate.com")
        default: nil
        }
    }
}

struct TranslatorConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: TranslatorKind
    var name: String
    var enabled: Bool
    var baseURL: String = ""
    var region: String = ""

    init(kind: TranslatorKind, enabled: Bool) {
        self.kind = kind
        self.name = kind.defaultName
        self.enabled = enabled
        self.baseURL = kind.defaultBaseURL
    }

    var keychainKey: String { "translator.\(id.uuidString)" }
    var apiKey: String { Keychain.get(keychainKey) ?? "" }
    var isReady: Bool { !kind.needsKey || !apiKey.isEmpty }

    /// The list a new installation starts with. Engines that need a key start switched off.
    static var defaults: [TranslatorConfig] {
        [
            .init(kind: .ai, enabled: true),
            .init(kind: .googleFree, enabled: true),
            .init(kind: .bingFree, enabled: true),
            .init(kind: .apple, enabled: true),
            .init(kind: .lingva, enabled: false),
            .init(kind: .myMemory, enabled: false),
            .init(kind: .libreTranslate, enabled: false),
            .init(kind: .azure, enabled: false),
            .init(kind: .googleCloud, enabled: false),
            .init(kind: .deepL, enabled: false),
            .init(kind: .yandexCloud, enabled: false),
        ]
    }
}

enum TranslationError: LocalizedError {
    case missingKey(String)
    case badResponse(String)
    case badAddress(String, String)
    case appleNeedsView

    var errorDescription: String? {
        switch self {
        case .missingKey(let name): String(localized: "Add an API key for \(name) in Settings › Translation services.")
        case .badResponse(let name): String(localized: "\(name) returned an answer the app could not read.")
        case .badAddress(let name, let address):
            String(localized: "The address of \(name) is not valid: \(address). Check it in Settings › Translation services.")
        case .appleNeedsView: String(localized: "Apple translation runs from the Translate button.")
        }
    }
}

/// The pass Microsoft Edge fetches for its built-in page translation. It is good for ten minutes; it used to be
/// fetched again for every part of a text.
private actor BingToken {
    static let shared = BingToken()
    private var token = ""
    private var until = Date.distantPast
    private var running: Task<String, Error>?

    func value() async throws -> String {
        if !token.isEmpty, until > .now { return token }
        if let running { return try await running.value }
        let task = Task { () throws -> String in
            let data = try await HTTP.data(URLRequest(url: URL(string: "https://edge.microsoft.com/translate/auth")!, timeoutInterval: 20))
            return String(decoding: data, as: UTF8.self).trimmed
        }
        running = task
        defer { running = nil }
        token = try await task.value
        until = .now.addingTimeInterval(8 * 60)
        return token
    }
}

/// "Too many requests" and a busy server are no failure yet: the question is asked again after a short wait.
func patiently<Answer>(_ ask: () async throws -> Answer) async throws -> Answer {
    for wait in [1.5, 5.0, 12.0] {
        do { return try await ask() }
        catch MailError.http(let code, _) where [429, 502, 503, 529].contains(code) { try await Task.sleep(for: .seconds(wait)) }
    }
    return try await ask()
}

// MARK: - Translation service

@MainActor
final class TranslationService {
    static let shared = TranslationService()
    private var settings: SettingsStore { .shared }

    var enabledTranslators: [TranslatorConfig] { settings.data.translators.filter(\.enabled) }

    /// The engine used by the Translate button.
    var defaultTranslator: TranslatorConfig? {
        let list = settings.data.translators
        return list.first { $0.id == settings.data.defaultTranslatorID && $0.enabled } ?? enabledTranslators.first
    }

    func translate(_ text: String, to target: String, using config: TranslatorConfig? = nil) async throws -> String {
        guard let config = config ?? defaultTranslator else { return try await AIService.shared.translate(text, to: target) }
        if config.kind.needsKey, config.apiKey.isEmpty { throw TranslationError.missingKey(config.name) }

        let result: String
        switch config.kind {
        case .ai: return try await AIService.shared.translate(text, to: target)
        case .apple: throw TranslationError.appleNeedsView
        default:
            result = try await Self.translateText(text, to: target, config: config)
        }
        return target == "fa" ? result.persianNormalized : result
    }

    /// Translates the pieces of an e-mail, each for itself, with several requests at once. The answer has exactly
    /// as many pieces as the question.
    func translate(pieces: [String], to target: String, using config: TranslatorConfig? = nil) async throws -> [String] {
        let (texts, place) = TranslationGroups.unique(pieces)
        guard !texts.isEmpty else { return [] }
        let done: [String]
        if let config = config ?? defaultTranslator, config.kind != .ai {
            if config.kind.needsKey, config.apiKey.isEmpty { throw TranslationError.missingKey(config.name) }
            if config.kind == .apple { throw TranslationError.appleNeedsView }
            let groups = TranslationGroups.make(texts, maxCharacters: Self.chunkLimit(config.kind), maxPieces: Self.listLimit(config.kind))
                .map { Array(texts[$0]) }
            done = try await inParallel(groups, limit: Self.atOnce(config.kind)) { group in
                try await Self.translateGroup(group, to: target, config: config)
            }.flatMap { $0 }
        } else {
            done = try await HTMLTranslation.translateWithAI(texts, to: target)
        }
        guard done.count == texts.count else { throw HTMLTranslation.Failure.mismatch }
        let clean = target == "fa" ? done.map(\.persianNormalized) : done
        return place.map { clean[$0] }
    }

    // MARK: Engines

    /// Characters per request. Small requests are answered sooner, and several run at once.
    private nonisolated static func chunkLimit(_ kind: TranslatorKind) -> Int {
        switch kind {
        case .myMemory: 220          // 500 bytes per request; Persian letters are 2 bytes
        case .lingva: 1500           // text travels in the URL path
        case .bingFree, .azure: 4000
        default: 2500
        }
    }

    /// How many requests run at the same time; the free services are asked more gently.
    private nonisolated static func atOnce(_ kind: TranslatorKind) -> Int {
        switch kind {
        case .azure, .googleCloud, .yandexCloud: 6
        case .bingFree, .googleFree, .deepL: 4
        case .libreTranslate: 3
        default: 2
        }
    }

    /// Services that take a list of texts and answer with a list, and how long that list may be. The others get
    /// the pieces as lines of one text.
    private nonisolated static func listLimit(_ kind: TranslatorKind) -> Int {
        switch kind {
        case .azure, .bingFree, .googleCloud: 100
        case .deepL: 50
        case .yandexCloud: 100
        default: .max
        }
    }

    private nonisolated static func takesList(_ kind: TranslatorKind) -> Bool { listLimit(kind) != .max }

    /// A plain text, cut at its line breaks.
    private nonisolated static func translateText(_ text: String, to target: String, config: TranslatorConfig) async throws -> String {
        try await inParallel(chunks(text, limit: chunkLimit(config.kind)), limit: atOnce(config.kind)) { chunk in
            if chunk.trimmed.isEmpty { return chunk }
            return try await patiently { try await translateChunk(chunk, to: target, config: config) }
        }.joined(separator: "\n")
    }

    private nonisolated static func translateGroup(_ texts: [String], to target: String, config: TranslatorConfig) async throws -> [String] {
        if takesList(config.kind) {
            let out = try await patiently { try await translateList(texts, to: target, config: config) }
            guard out.count == texts.count else { throw HTMLTranslation.Failure.mismatch }
            return out
        }
        if texts.count == 1 {
            // Lines the service made out of one piece belong together.
            return [try await translateText(texts[0], to: target, config: config).replacingOccurrences(of: "\n", with: " ")]
        }
        let out = try await patiently { try await translateChunk(texts.joined(separator: "\n"), to: target, config: config) }
        if let lines = HTMLTranslation.split(out, count: texts.count) { return lines }
        // The service merged or split lines: only this group is asked again, in halves.
        let half = texts.count / 2
        return try await translateGroup(Array(texts[..<half]), to: target, config: config)
            + translateGroup(Array(texts[half...]), to: target, config: config)
    }

    private nonisolated static func address(_ string: String, _ config: TranslatorConfig) throws -> URL {
        guard let url = URL(string: string), url.scheme != nil, url.host != nil else {
            throw TranslationError.badAddress(config.name, string)
        }
        return url
    }

    /// One request with many texts, for the services that can do that.
    private nonisolated static func translateList(_ texts: [String], to target: String, config: TranslatorConfig) async throws -> [String] {
        let base = config.baseURL.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let key = config.apiKey.trimmed
        switch config.kind {
        case .bingFree:
            let url = try address("https://api-edge.cognitive.microsofttranslator.com/translate?api-version=3.0&to=\(microsoftCode(target))", config)
            let token = try await BingToken.shared.value()
            return try await microsoft(url, texts, name: config.name) { $0.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        case .azure:
            let root = base.isEmpty ? TranslatorKind.azure.defaultBaseURL : base
            let url = try address("\(root)/translate?api-version=3.0&to=\(microsoftCode(target))", config)
            // "West Europe" as Azure shows it, or its short name.
            let region = SpeechReader.azureRegion(config.region) ?? config.region.trimmed
            return try await microsoft(url, texts, name: config.name) { req in
                req.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
                if !region.isEmpty { req.setValue(region, forHTTPHeaderField: "Ocp-Apim-Subscription-Region") }
            }

        case .googleCloud:
            var comps = URLComponents(string: "https://translation.googleapis.com/language/translate/v2")!
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            let body: [String: Any] = ["q": texts, "target": googleCode(target), "format": "text"]
            let json = try await HTTP.json(try HTTP.request(comps.url!, method: "POST", json: body))
            return (json.dict("data")?.arr("translations") ?? []).compactMap { $0.str("translatedText")?.decodingHTMLEntities }

        case .deepL:
            let host = key.hasSuffix(":fx") ? "https://api-free.deepl.com" : "https://api.deepl.com"
            let body: [String: Any] = ["text": texts, "target_lang": deepLCode(target)]
            var req = try HTTP.request(URL(string: host + "/v2/translate")!, method: "POST", json: body)
            req.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
            return try await HTTP.json(req).arr("translations").compactMap { $0.str("text") }

        case .yandexCloud:
            var body: [String: Any] = ["texts": texts, "targetLanguageCode": target]
            if !config.region.trimmed.isEmpty { body["folderId"] = config.region.trimmed }
            var req = try HTTP.request(URL(string: "https://translate.api.cloud.yandex.net/translate/v2/translate")!,
                                       method: "POST", json: body)
            req.setValue("Api-Key \(key)", forHTTPHeaderField: "Authorization")
            return try await HTTP.json(req).arr("translations").compactMap { $0.str("text") }

        default:
            throw TranslationError.badResponse(config.name)
        }
    }

    private nonisolated static func microsoft(_ url: URL, _ texts: [String], name: String,
                                              sign: (inout URLRequest) -> Void) async throws -> [String] {
        var req = try HTTP.request(url, method: "POST", json: texts.map { ["Text": $0] }, timeout: 45)
        sign(&req)
        let json = try await HTTP.jsonObject(req)
        guard let list = json as? [[String: Any]] else { throw TranslationError.badResponse(name) }
        return list.compactMap { $0.arr("translations").first?.str("text") }
    }

    private nonisolated static func translateChunk(_ text: String, to target: String,
                                                   config: TranslatorConfig) async throws -> String {
        if takesList(config.kind) {
            guard let out = try await translateList([text], to: target, config: config).first else {
                throw TranslationError.badResponse(config.name)
            }
            return out
        }
        let base = config.baseURL.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let key = config.apiKey.trimmed
        switch config.kind {
        case .googleFree:
            // Same public endpoint the Google Translate browser extension uses.
            var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
            comps.queryItems = [URLQueryItem(name: "client", value: "gtx"), URLQueryItem(name: "sl", value: "auto"),
                                URLQueryItem(name: "tl", value: googleCode(target)), URLQueryItem(name: "dt", value: "t")]
            var req = URLRequest(url: comps.url!, timeoutInterval: 30)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(("q=" + formEncode(text)).utf8)
            let json = try await HTTP.jsonObject(req)
            guard let sentences = (json as? [Any])?.first as? [Any] else { throw TranslationError.badResponse(config.name) }
            return sentences.compactMap { ($0 as? [Any])?.first as? String }.joined()

        case .lingva:
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let path = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
            let root = base.isEmpty ? TranslatorKind.lingva.defaultBaseURL : base
            guard let url = URL(string: "\(root)/api/v1/auto/\(googleCode(target))/\(path)") else {
                throw TranslationError.badResponse(config.name)
            }
            let json = try await HTTP.json(URLRequest(url: url, timeoutInterval: 30))
            guard let out = json.str("translation") else { throw TranslationError.badResponse(config.name) }
            return out

        case .myMemory:
            let source = text.dominantLanguageCode ?? (text.isRTL ? "fa" : "en")
            var comps = URLComponents(string: "https://api.mymemory.translated.net/get")!
            comps.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "langpair", value: "\(source)|\(target)")]
            if !key.isEmpty { comps.queryItems?.append(URLQueryItem(name: "de", value: key)) }
            let json = try await HTTP.json(URLRequest(url: comps.url!, timeoutInterval: 30))
            guard let out = json.dict("responseData")?.str("translatedText") else { throw TranslationError.badResponse(config.name) }
            if json.int("responseStatus").map({ $0 >= 400 }) == true { throw MailError.server(out) }
            return out.decodingHTMLEntities

        case .libreTranslate:
            let root = base.isEmpty ? TranslatorKind.libreTranslate.defaultBaseURL : base
            var body: [String: Any] = ["q": text, "source": "auto", "target": target, "format": "text"]
            if !key.isEmpty { body["api_key"] = key }
            let json = try await HTTP.json(try HTTP.request(address(root + "/translate", config), method: "POST", json: body))
            guard let out = json.str("translatedText") else { throw TranslationError.badResponse(config.name) }
            return out

        default:
            throw TranslationError.appleNeedsView
        }
    }

    // MARK: Language codes

    private nonisolated static func googleCode(_ code: String) -> String {
        switch code { case "zh": "zh-CN"; case "he": "iw"; default: code }
    }
    private nonisolated static func microsoftCode(_ code: String) -> String {
        switch code { case "zh": "zh-Hans"; default: code }
    }
    private nonisolated static func deepLCode(_ code: String) -> String {
        switch code { case "en": "EN-US"; case "pt": "PT-BR"; default: code.uppercased() }
    }

    private nonisolated static func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Splits on line breaks so each request stays under the engine's limit; keeps the original line structure.
    nonisolated static func chunks(_ text: String, limit: Int) -> [String] {
        var out: [String] = []
        var current = ""
        for line in text.components(separatedBy: "\n") {
            var line = line
            while line.count > limit {
                let cut = line.index(line.startIndex, offsetBy: limit)
                let space = line[..<cut].lastIndex(where: { $0 == " " || $0 == "." || $0 == "،" }) ?? cut
                let end = space == line.startIndex ? cut : space
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(line[..<end]))
                line = String(line[end...])
            }
            if current.count + line.count + 1 > limit, !current.isEmpty {
                out.append(current)
                current = line
            } else {
                current = current.isEmpty ? line : current + "\n" + line
            }
        }
        if !current.isEmpty || out.isEmpty { out.append(current) }
        return out
    }
}
