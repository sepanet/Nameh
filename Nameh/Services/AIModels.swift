import Foundation

/// The models a provider offers to a key, read from the provider itself, so a set-up never stays on a model name
/// that was retired (model names change every few months).
enum AIModelCatalog {
    /// Model ids the key can use for chat, the most useful first.
    static func list(_ config: AIProviderConfig, key: String) async throws -> [String] {
        let base = config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
        switch config.kind {
        case .appleIntelligence:
            return ["on-device"]
        case .anthropic:
            guard let url = URL(string: base + "/models?limit=100") else { return [] }
            var req = try HTTP.request(url, timeout: 30)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let json = try await HTTP.json(req)
            // Newest first, as the API returns them.
            return json.arr("data").compactMap { $0.str("id") }
        case .gemini:
            guard let url = URL(string: base + "/models?pageSize=200") else { return [] }
            var req = try HTTP.request(url, timeout: 30)
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            let json = try await HTTP.json(req)
            return json.arr("models").compactMap { m -> String? in
                guard let name = m.str("name"),
                      (m["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            }
            .filter(isChatModel)
            .sorted(by: newerFirst)
        case .openAICompatible:
            guard let url = URL(string: base + "/models") else { return [] }
            let req = try HTTP.request(url, bearer: key.isEmpty ? nil : key, timeout: 30)
            let json = try await HTTP.json(req)
            let ids = json.arr("data").compactMap { $0.str("id") }
            return ids.filter(isChatModel).sorted(by: newerFirst)
        }
    }

    /// A good default for e-mail work among the models of a key: fast, inexpensive and current.
    /// Keeps the current model when the key can still use it.
    static func suggested(_ models: [String], for config: AIProviderConfig) -> String? {
        guard !models.isEmpty else { return nil }
        if models.contains(config.model) { return config.model }
        let host = URL(string: config.baseURL)?.host ?? ""
        func first(_ test: (String) -> Bool) -> String? { models.first(where: test) }
        switch config.kind {
        case .anthropic:
            return first { $0.contains("sonnet") } ?? models.first
        case .gemini:
            if models.contains("gemini-flash-latest") { return "gemini-flash-latest" }
            return first { $0.contains("flash") && !$0.contains("lite") && !$0.contains("preview") && !$0.contains("exp") }
                ?? first { $0.contains("flash") } ?? models.first
        case .appleIntelligence:
            return "on-device"
        case .openAICompatible:
            if host.contains("openai.com") {
                return first { $0.range(of: #"^gpt-[0-9.]+-mini$"#, options: .regularExpression) != nil }
                    ?? first { $0.range(of: #"^gpt-[0-9.]+$"#, options: .regularExpression) != nil } ?? models.first
            }
            if host.contains("deepseek") { return first { $0.contains("flash") } ?? first { $0.contains("chat") } ?? models.first }
            if host.contains("openrouter") { return "openrouter/auto" }
            if host.contains("mistral") {
                return first { $0 == "mistral-medium-latest" } ?? first { $0 == "mistral-large-latest" } ?? models.first
            }
            if host.contains("x.ai") { return first { $0.hasPrefix("grok") && !$0.contains("image") && !$0.contains("vision") } ?? models.first }
            if host.contains("groq") {
                return first { $0.contains("gpt-oss-120b") } ?? first { $0.contains("llama") && $0.contains("70b") } ?? models.first
            }
            return models.first
        }
    }

    /// Leaves out models that cannot chat (pictures, sound, embeddings, moderation …).
    static func isChatModel(_ id: String) -> Bool {
        let id = id.lowercased()
        let excluded = ["embed", "whisper", "tts", "dall-e", "davinci", "babbage", "moderation", "audio", "realtime",
                        "transcribe", "image", "imagen", "veo", "speech", "rerank", "guard", "aqa", "omni-moderation",
                        "computer-use", "search-preview", "sora", "lyria", "native-audio", "live"]
        return !excluded.contains { id.contains($0) }
    }

    /// Higher version numbers first ("gemini-3.8-flash" before "gemini-2.5-flash"), then shorter names
    /// (the plain model before its dated or special variants).
    static func newerFirst(_ a: String, _ b: String) -> Bool {
        let va = version(a), vb = version(b)
        if va != vb { return va.lexicographicallyPrecedes(vb) == false }
        if a.count != b.count { return a.count < b.count }
        return a < b
    }

    private static func version(_ id: String) -> [Int] {
        // The first number group of the name ("gpt-5.4-mini" → [5, 4]); dates are left out.
        guard let r = id.range(of: #"\d+(\.\d+)*"#, options: .regularExpression) else { return [0] }
        let parts = id[r].split(separator: ".").compactMap { Int($0) }
        if parts.first.map({ $0 > 1000 }) == true { return [0] }
        return parts
    }
}
