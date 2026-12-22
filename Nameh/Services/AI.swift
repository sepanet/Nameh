import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Configuration

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case anthropic, openAICompatible, gemini, appleIntelligence
    var id: String { rawValue }
    /// Kinds that work without an API key (local servers, the on-device model).
    var keyOptional: Bool { self == .openAICompatible || self == .appleIntelligence }
    var title: String {
        switch self {
        case .anthropic: "Anthropic (Claude)"
        case .openAICompatible: "OpenAI-compatible"
        case .gemini: "Google Gemini"
        case .appleIntelligence: "Apple Intelligence (on-device)"
        }
    }
}

struct AIProviderConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var kind: AIProviderKind
    var baseURL: String
    var model: String

    var keychainKey: String { "ai.\(id.uuidString)" }
    var apiKey: String? { Keychain.get(keychainKey) }

    /// Starting points; every field stays editable (model names change often: the set-up guide and the editor
    /// read the models a key can use from the provider and pick a current one).
    static let presets: [AIProviderConfig] = [
        .init(name: "Apple Intelligence", kind: .appleIntelligence, baseURL: "", model: "on-device"),
        .init(name: "Claude", kind: .anthropic, baseURL: "https://api.anthropic.com/v1", model: "claude-sonnet-5-5"),
        .init(name: "OpenAI", kind: .openAICompatible, baseURL: "https://api.openai.com/v1", model: "gpt-5.4-mini"),
        .init(name: "Gemini", kind: .gemini, baseURL: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-flash-latest"),
        .init(name: "OpenRouter", kind: .openAICompatible, baseURL: "https://openrouter.ai/api/v1", model: "openrouter/auto"),
        .init(name: "Groq", kind: .openAICompatible, baseURL: "https://api.groq.com/openai/v1", model: "openai/gpt-oss-120b"),
        .init(name: "Mistral", kind: .openAICompatible, baseURL: "https://api.mistral.ai/v1", model: "mistral-large-latest"),
        .init(name: "DeepSeek", kind: .openAICompatible, baseURL: "https://api.deepseek.com", model: "deepseek-v4-flash"),
        .init(name: "xAI Grok", kind: .openAICompatible, baseURL: "https://api.x.ai/v1", model: "grok-4.7"),
        .init(name: "Ollama / LM Studio (local)", kind: .openAICompatible, baseURL: "http://192.168.1.10:11434/v1", model: "llama3.1"),
    ]
}

// MARK: - Provider-neutral conversation model

struct AITool {
    let name: String
    let description: String
    let schema: [String: Any]
}

enum AIBlock {
    case text(String)
    case toolUse(id: String, name: String, input: [String: Any])
    case toolResult(id: String, name: String, content: String, isError: Bool)
    /// A picture the user attached (JPEG or PNG).
    case image(data: Data, mimeType: String)
}

struct AIMessage {
    enum Role { case user, assistant }
    var role: Role
    var blocks: [AIBlock]

    static func user(_ text: String) -> AIMessage { AIMessage(role: .user, blocks: [.text(text)]) }

    var text: String {
        blocks.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined()
    }
    var toolUses: [(id: String, name: String, input: [String: Any])] {
        blocks.compactMap { if case .toolUse(let id, let name, let input) = $0 { return (id, name, input) } else { return nil } }
    }
    var images: [(data: Data, mimeType: String)] {
        blocks.compactMap { if case .image(let d, let m) = $0 { return (d, m) } else { return nil } }
    }
    var toolResults: [(id: String, name: String, content: String, isError: Bool)] {
        blocks.compactMap { if case .toolResult(let id, let name, let c, let e) = $0 { return (id, name, c, e) } else { return nil } }
    }
}

protocol AIClient {
    func complete(system: String, messages: [AIMessage], tools: [AITool], maxTokens: Int) async throws -> AIMessage
}

enum AIError: LocalizedError {
    case noProvider
    case missingKey(String)
    case emptyResponse
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .noProvider: String(localized: "Set up an AI provider first: Settings › AI providers › Set-up guide.")
        case .missingKey(let name): String(localized: "Missing API key for \(name).")
        case .emptyResponse: String(localized: "The AI model returned an empty answer.")
        case .unavailable(let reason): reason
        }
    }
}

private extension String {
    var withoutTrailingSlash: String { hasSuffix("/") ? String(dropLast()) : self }
}

private extension AIProviderConfig {
    /// The address of a request. What the user typed (address, model name) may not make one: that is said, not a crash.
    func url(_ path: String) throws -> URL {
        let base = baseURL.trimmed.withoutTrailingSlash
        guard let url = URL(string: base + path), url.scheme != nil, url.host != nil else {
            throw AIError.unavailable(String(localized: "The address of \(name) is not valid: \(base + path). Check it in Settings › AI providers."))
        }
        return url
    }
}

private func jsonString(_ object: Any) -> String {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Anthropic Messages API

struct AnthropicClient: AIClient {
    let config: AIProviderConfig
    let key: String

    func complete(system: String, messages: [AIMessage], tools: [AITool], maxTokens: Int) async throws -> AIMessage {
        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": messages.map(encode),
        ]
        if !tools.isEmpty {
            body["tools"] = tools.map { ["name": $0.name, "description": $0.description, "input_schema": $0.schema] }
        }
        var req = try HTTP.request(config.url("/messages"),
                                   method: "POST", json: body, timeout: 180)
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let json = try await HTTP.json(req)
        let blocks: [AIBlock] = json.arr("content").compactMap { c in
            switch c.str("type") {
            case "text": .text(c.str("text") ?? "")
            case "tool_use": .toolUse(id: c.str("id") ?? UUID().uuidString, name: c.str("name") ?? "",
                                      input: c.dict("input") ?? [:])
            default: nil
            }
        }
        return AIMessage(role: .assistant, blocks: blocks)
    }

    private func encode(_ m: AIMessage) -> [String: Any] {
        let content: [[String: Any]] = m.blocks.compactMap { block in
            switch block {
            case .text(let t):
                return t.isEmpty ? nil : ["type": "text", "text": t]
            case .toolUse(let id, let name, let input):
                return ["type": "tool_use", "id": id, "name": name, "input": input]
            case .toolResult(let id, _, let text, let isError):
                return ["type": "tool_result", "tool_use_id": id, "content": text, "is_error": isError]
            case .image(let data, let mime):
                return ["type": "image", "source": ["type": "base64", "media_type": mime, "data": data.base64EncodedString()]]
            }
        }
        return ["role": m.role == .user ? "user" : "assistant", "content": content]
    }
}

// MARK: - OpenAI Chat Completions (OpenAI, OpenRouter, Mistral, DeepSeek, Groq, Ollama, LM Studio…)

struct OpenAICompatibleClient: AIClient {
    let config: AIProviderConfig
    let key: String

    func complete(system: String, messages: [AIMessage], tools: [AITool], maxTokens: Int) async throws -> AIMessage {
        var wire: [[String: Any]] = [["role": "system", "content": system]]
        for m in messages {
            switch m.role {
            case .user:
                for r in m.toolResults { wire.append(["role": "tool", "tool_call_id": r.id, "content": r.content]) }
                if !m.images.isEmpty {
                    var parts: [[String: Any]] = m.images.map {
                        ["type": "image_url", "image_url": ["url": "data:\($0.mimeType);base64,\($0.data.base64EncodedString())"]]
                    }
                    if !m.text.isEmpty { parts.insert(["type": "text", "text": m.text], at: 0) }
                    wire.append(["role": "user", "content": parts])
                } else if !m.text.isEmpty {
                    wire.append(["role": "user", "content": m.text])
                }
            case .assistant:
                var entry: [String: Any] = ["role": "assistant", "content": m.text]
                let calls = m.toolUses.map { use -> [String: Any] in
                    ["id": use.id, "type": "function", "function": ["name": use.name, "arguments": jsonString(use.input)]]
                }
                if !calls.isEmpty { entry["tool_calls"] = calls }
                wire.append(entry)
            }
        }
        var body: [String: Any] = ["model": config.model, "messages": wire]
        if !tools.isEmpty {
            body["tools"] = tools.map {
                ["type": "function", "function": ["name": $0.name, "description": $0.description, "parameters": $0.schema]]
            }
        }
        let req = try HTTP.request(config.url("/chat/completions"),
                                   method: "POST", bearer: key.isEmpty ? nil : key, json: body, timeout: 180)
        let json = try await HTTP.json(req)
        guard let message = json.arr("choices").first?.dict("message") else { throw AIError.emptyResponse }
        var blocks: [AIBlock] = []
        if let text = message.str("content"), !text.isEmpty { blocks.append(.text(text)) }
        for call in message.arr("tool_calls") {
            let fn = call.dict("function")
            let args = fn?.str("arguments").flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
            blocks.append(.toolUse(id: call.str("id") ?? UUID().uuidString, name: fn?.str("name") ?? "", input: args))
        }
        return AIMessage(role: .assistant, blocks: blocks)
    }
}

// MARK: - Google Gemini

struct GeminiClient: AIClient {
    let config: AIProviderConfig
    let key: String

    func complete(system: String, messages: [AIMessage], tools: [AITool], maxTokens: Int) async throws -> AIMessage {
        let contents: [[String: Any]] = messages.map { m in
            let parts: [[String: Any]] = m.blocks.compactMap { block in
                switch block {
                case .text(let t): return t.isEmpty ? nil : ["text": t]
                case .toolUse(_, let name, let input): return ["functionCall": ["name": name, "args": input]]
                case .toolResult(_, let name, let content, _):
                    return ["functionResponse": ["name": name, "response": ["content": content]]]
                case .image(let data, let mime):
                    return ["inline_data": ["mime_type": mime, "data": data.base64EncodedString()]]
                }
            }
            return ["role": m.role == .user ? "user" : "model", "parts": parts]
        }
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents,
            "generationConfig": ["maxOutputTokens": maxTokens],
        ]
        if !tools.isEmpty {
            body["tools"] = [["functionDeclarations": tools.map {
                ["name": $0.name, "description": $0.description, "parameters": Self.sanitize($0.schema)]
            }]]
        }
        let url = try config.url("/models/\(config.model.trimmed):generateContent")
        var req = try HTTP.request(url, method: "POST", json: body, timeout: 180)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let json = try await HTTP.json(req)
        let parts = json.arr("candidates").first?.dict("content")?.arr("parts") ?? []
        let blocks: [AIBlock] = parts.compactMap { p in
            if let t = p.str("text") { return .text(t) }
            if let call = p.dict("functionCall") {
                return .toolUse(id: UUID().uuidString, name: call.str("name") ?? "", input: call.dict("args") ?? [:])
            }
            return nil
        }
        return AIMessage(role: .assistant, blocks: blocks)
    }

    /// Gemini accepts only an OpenAPI subset of JSON Schema.
    static func sanitize(_ schema: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in schema where !["$schema", "additionalProperties", "$id", "examples", "default", "$ref", "$defs"].contains(k) {
            if let d = v as? [String: Any] {
                if k == "properties" {
                    out[k] = d.mapValues { value -> Any in
                        if let sub = value as? [String: Any] { return sanitize(sub) }
                        return value
                    }
                } else {
                    out[k] = sanitize(d)
                }
            } else {
                out[k] = v
            }
        }
        return out
    }
}

// MARK: - Apple Intelligence (on-device Foundation Models, iOS 26+)

struct AppleIntelligenceClient: AIClient {
    func complete(system: String, messages: [AIMessage], tools: [AITool], maxTokens: Int) async throws -> AIMessage {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return try await AppleIntelligenceRunner.complete(system: system, messages: messages)
        }
        #endif
        throw AIError.unavailable(String(localized: "Apple Intelligence needs iOS 26 on a device that supports it."))
    }
}

/// Whether the on-device model can be used now.
enum AppleIntelligenceState {
    case ready, downloading, notEnabled, notEligible, needsNewerSystem

    static var current: AppleIntelligenceState {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .ready
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .notEligible
                case .appleIntelligenceNotEnabled: return .notEnabled
                case .modelNotReady: return .downloading
                @unknown default: return .notEligible
                }
            }
        }
        #endif
        return .needsNewerSystem
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
enum AppleIntelligenceRunner {
    static func complete(system: String, messages: [AIMessage]) async throws -> AIMessage {
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason):
            let text: String = switch reason {
            case .deviceNotEligible: String(localized: "This device does not support Apple Intelligence.")
            case .appleIntelligenceNotEnabled: String(localized: "Turn on Apple Intelligence in the iOS Settings app.")
            case .modelNotReady: String(localized: "Apple Intelligence is still being downloaded to this device. Keep it on Wi-Fi and charging; this can take a while. Nameh uses it as soon as it is ready.")
            @unknown default: String(localized: "Apple Intelligence is not available.")
            }
            throw AIError.unavailable(text)
        }
        let session = LanguageModelSession(instructions: system)
        // The on-device session has no tool use here; earlier turns are passed as a transcript.
        let prompt: String
        if messages.count == 1 {
            prompt = messages[0].text
        } else {
            prompt = messages.map { m in
                let body = m.text.isEmpty ? m.toolResults.map(\.content).joined(separator: "\n") : m.text
                return (m.role == .user ? "User: " : "Assistant: ") + body
            }.joined(separator: "\n\n")
        }
        let response = try await session.respond(to: prompt)
        return AIMessage(role: .assistant, blocks: [.text(response.content)])
    }
}
#endif
