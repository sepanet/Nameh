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
    case appleNeedsView

    var errorDescription: String? {
        switch self {
        case .missingKey(let name): String(localized: "Add an API key for \(name) in Settings › Translation services.")
        case .badResponse(let name): String(localized: "\(name) returned an answer the app could not read.")
        case .appleNeedsView: String(localized: "Apple translation runs from the Translate button.")
        }
    }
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
            let limit = Self.chunkLimit(config.kind)
            var parts: [String] = []
            for chunk in Self.chunks(text, limit: limit) {
                if chunk.trimmed.isEmpty { parts.append(chunk); continue }
                parts.append(try await Self.translateChunk(chunk, to: target, config: config))
            }
            result = parts.joined(separator: "\n")
        }
        return target == "fa" ? result.persianNormalized : result
    }

    // MARK: Engines

    private static func chunkLimit(_ kind: TranslatorKind) -> Int {
        switch kind {
        case .myMemory: 220          // 500 bytes per request; Persian letters are 2 bytes
        case .lingva: 1500           // text travels in the URL path
        case .bingFree, .azure: 9000
        default: 4500
        }
    }

    private nonisolated static func translateChunk(_ text: String, to target: String,
                                                   config: TranslatorConfig) async throws -> String {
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

        case .bingFree:
            // Token from the endpoint Microsoft Edge uses for its built-in page translation.
            let tokenData = try await HTTP.data(URLRequest(url: URL(string: "https://edge.microsoft.com/translate/auth")!))
            let token = String(decoding: tokenData, as: UTF8.self).trimmed
            var req = try microsoftRequest(base: "https://api-edge.cognitive.microsofttranslator.com", text: text, target: target)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try await microsoftResult(req, name: config.name)

        case .azure:
            var req = try microsoftRequest(base: base.isEmpty ? TranslatorKind.azure.defaultBaseURL : base, text: text, target: target)
            req.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
            if !config.region.trimmed.isEmpty { req.setValue(config.region.trimmed, forHTTPHeaderField: "Ocp-Apim-Subscription-Region") }
            return try await microsoftResult(req, name: config.name)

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
            let json = try await HTTP.json(try HTTP.request(URL(string: root + "/translate")!, method: "POST", json: body))
            guard let out = json.str("translatedText") else { throw TranslationError.badResponse(config.name) }
            return out

        case .googleCloud:
            var comps = URLComponents(string: "https://translation.googleapis.com/language/translate/v2")!
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            let body: [String: Any] = ["q": text, "target": googleCode(target), "format": "text"]
            let json = try await HTTP.json(try HTTP.request(comps.url!, method: "POST", json: body))
            guard let out = json.dict("data")?.arr("translations").first?.str("translatedText") else {
                throw TranslationError.badResponse(config.name)
            }
            return out.decodingHTMLEntities

        case .deepL:
            let host = key.hasSuffix(":fx") ? "https://api-free.deepl.com" : "https://api.deepl.com"
            let body: [String: Any] = ["text": [text], "target_lang": deepLCode(target)]
            var req = try HTTP.request(URL(string: host + "/v2/translate")!, method: "POST", json: body)
            req.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
            let json = try await HTTP.json(req)
            guard let out = json.arr("translations").first?.str("text") else { throw TranslationError.badResponse(config.name) }
            return out

        case .yandexCloud:
            var body: [String: Any] = ["texts": [text], "targetLanguageCode": target]
            if !config.region.trimmed.isEmpty { body["folderId"] = config.region.trimmed }
            var req = try HTTP.request(URL(string: "https://translate.api.cloud.yandex.net/translate/v2/translate")!,
                                       method: "POST", json: body)
            req.setValue("Api-Key \(key)", forHTTPHeaderField: "Authorization")
            let json = try await HTTP.json(req)
            guard let out = json.arr("translations").first?.str("text") else { throw TranslationError.badResponse(config.name) }
            return out

        case .ai, .apple:
            throw TranslationError.appleNeedsView
        }
    }

    private nonisolated static func microsoftRequest(base: String, text: String, target: String) throws -> URLRequest {
        var comps = URLComponents(string: base + "/translate")!
        comps.queryItems = [URLQueryItem(name: "api-version", value: "3.0"), URLQueryItem(name: "to", value: microsoftCode(target))]
        return try HTTP.request(comps.url!, method: "POST", json: [["Text": text]], timeout: 45)
    }

    private nonisolated static func microsoftResult(_ req: URLRequest, name: String) async throws -> String {
        let json = try await HTTP.jsonObject(req)
        guard let first = (json as? [[String: Any]])?.first,
              let out = first.arr("translations").first?.str("text") else { throw TranslationError.badResponse(name) }
        return out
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
