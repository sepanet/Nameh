import Foundation
import SwiftData

struct ToolHandler {
    let tool: AITool
    /// Human readable label shown in the chat while the tool runs.
    var label: String
    let run: ([String: Any]) async throws -> String
}

struct ExtractedTask: Identifiable {
    let id = UUID()
    var title: String
    var due: Date?
    var notes: String?
}

enum Prompts {
    enum ProfilePart { case tasks, summaries, writing }

    /// What the user wrote about themselves in Settings › AI › About me, for the parts that matter to this request.
    @MainActor static func profile(_ parts: ProfilePart...) -> String {
        let d = SettingsStore.shared.data
        var out: [String] = []
        if !d.profileAboutMe.trimmed.isEmpty { out.append("About the user (written by the user):\n\(d.profileAboutMe.trimmed)") }
        if parts.contains(.tasks), !d.profileTasks.trimmed.isEmpty {
            out.append("What the user counts as their task, and what to ignore (follow this strictly):\n\(d.profileTasks.trimmed)")
        }
        if parts.contains(.summaries), !d.profileSummaries.trimmed.isEmpty {
            out.append("What the user wants in summaries and must not be left out:\n\(d.profileSummaries.trimmed)")
        }
        if parts.contains(.writing), !d.profileWriting.trimmed.isEmpty {
            out.append("How the user writes e-mails (imitate this voice):\n\(d.profileWriting.trimmed)")
        }
        let memory = MemoryService.shared.promptText
        if !memory.isEmpty { out.append("What you remember about the user (from earlier reviews):\n\(memory)") }
        return out.isEmpty ? "" : "\n\n" + out.joined(separator: "\n\n")
    }

    static func languageName(_ code: String) -> String {
        if code == "fa" { return "Persian (Farsi)" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    static func translator(target: String) -> String {
        let lang = languageName(target)
        var prompt = """
        You are an expert professional translator. Translate the user's text into \(lang).
        Rules:
        - Output ONLY the translation. No notes, explanations, quotes or preamble.
        - Preserve meaning, tone, politeness level and intent; translate naturally, never word-by-word.
        - Keep paragraph breaks, lists, numbers, dates, names, e-mail addresses, URLs and code exactly.
        - Keep brand and product names in their original form unless a standard translation exists.
        - If the text is already in \(lang), return it unchanged.
        """
        if target == "fa" {
            prompt += """

            Persian-specific rules:
            - Write fluent, contemporary standard Persian as an educated native writer would.
            - Use Persian letters ی and ک (never Arabic ي and ك).
            - Use the zero-width non-joiner (U+200C) correctly: می‌شود، نامه‌ها، خانه‌ای، بزرگ‌تر.
            - Use Persian punctuation: ، ؛ ؟ « ».
            - Keep well-known technical terms in Latin script when a Persian equivalent would be unclear.
            """
        }
        return prompt
    }

    static func now() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE yyyy-MM-dd HH:mm ZZZZZ"
        return f.string(from: .now)
    }
}

@MainActor
final class AIService {
    static let shared = AIService()
    private var settings: SettingsStore { .shared }

    func client(_ providerID: UUID? = nil) throws -> AIClient {
        let s = settings.data
        let config = s.aiProviders.first { $0.id == (providerID ?? s.defaultAIProviderID) } ?? s.aiProviders.first
        // Without a provider (or its key) the set-up guide opens, so the user sees how to get one.
        guard let config else { AISetupCenter.request(); throw AIError.noProvider }
        let key = config.apiKey ?? ""
        if key.isEmpty, !config.kind.keyOptional { AISetupCenter.request(); throw AIError.missingKey(config.name) }
        switch config.kind {
        case .anthropic: return AnthropicClient(config: config, key: key)
        case .openAICompatible: return OpenAICompatibleClient(config: config, key: key)
        case .gemini: return GeminiClient(config: config, key: key)
        case .appleIntelligence: return AppleIntelligenceClient()
        }
    }

    func ask(_ prompt: String, system: String, maxTokens: Int = 4096, providerID: UUID? = nil, quick: Bool = false) async throws -> String {
        let reply = try await client(providerID).complete(system: system, messages: [.user(prompt)], tools: [],
                                                          maxTokens: maxTokens, quick: quick)
        let text = reply.text.trimmed
        guard !text.isEmpty else { throw AIError.emptyResponse }
        return text
    }

    // MARK: Mail features

    /// The model on the device answers one question at a time; the others take several at once.
    var translationsAtOnce: Int {
        let s = settings.data
        let config = s.aiProviders.first { $0.id == s.defaultAIProviderID } ?? s.aiProviders.first
        guard let config else { return 1 }
        if config.kind == .appleIntelligence { return 1 }
        // A model on the user's own computer has one graphics card to work with.
        let host = URL(string: config.baseURL.trimmed)?.host ?? ""
        return host == "localhost" || host.hasSuffix(".local") || host.range(of: #"^[0-9.]+$"#, options: .regularExpression) != nil ? 1 : 6
    }

    /// How many characters go into one question: small enough to be answered soon, and not so many questions that
    /// a provider's limit per minute is reached.
    static func translationSize(_ total: Int) -> Int { min(3000, max(1200, total / 6 + 1)) }

    func translate(_ text: String, to target: String) async throws -> String {
        let chunks = Self.chunk(text, maxCharacters: Self.translationSize(text.count))
        let system = Prompts.translator(target: target)
        let output = try await inParallel(chunks, limit: translationsAtOnce) { chunk in
            if chunk.trimmed.isEmpty { return chunk }
            return try await patiently { try await AIService.shared.ask(chunk, system: system, maxTokens: 8000, quick: true) }
        }
        let joined = output.joined(separator: "\n\n")
        return target == "fa" ? joined.persianNormalized : joined
    }

    func summarize(_ m: MailMessage, language: String) async throws -> String {
        let system = """
        You summarize e-mails for a busy reader. Answer in \(Prompts.languageName(language)).
        Give 2–4 short bullet points (use "• "), then one line starting with "→" stating what the reader needs to do, if anything.
        The "→" line is only for things this reader must do themselves; write "→ Nothing to do" otherwise.
        No preamble.\(Prompts.profile(.summaries, .tasks))
        """
        return try await ask((await describeWithAttachments(m)), system: system, maxTokens: 800)
    }

    func draftReply(to m: MailMessage, instruction: String, language: String?) async throws -> String {
        let langRule = language.map { "Write the reply in \(Prompts.languageName($0))." }
            ?? "Write the reply in the same language as the original e-mail."
        let system = """
        You write e-mail replies on behalf of the user. \(langRule)
        Match the tone of the original. Output only the reply body (greeting, text, sign-off), no subject line.\(Prompts.profile(.writing))
        """
        let prompt = (await describeWithAttachments(m)) + "\n\n---\nWhat the reply should say: " + (instruction.isEmpty ? "A helpful, polite reply." : instruction)
        return try await ask(prompt, system: system, maxTokens: 1500)
    }

    /// The note above a forwarded e-mail, written for its recipients.
    /// `recipients` describes each recipient (name, address, what is known from earlier mail).
    func forwardNote(original: String, subject: String, recipients: String, instruction: String) async throws -> String {
        let system = """
        The user forwards an e-mail. Write ONLY the short note that goes above the forwarded message, on behalf of the user.
        Address the recipients appropriately: use their names when known; judge formality from their address and organisation
        (a colleague at the same domain vs. an outside contact) and from earlier e-mails with them.
        Language: the language the user has used with these recipients before; if unknown, the language of the forwarded e-mail.
        Say briefly why it is forwarded and what the recipient should do or note, based on the subject and content. 2–5 sentences,
        with a greeting and a short sign-off with the user's name. No subject line, do not repeat the forwarded text.
        For Persian text use correct ی/ک, zero-width non-joiners and Persian punctuation.\(Prompts.profile(.writing))
        """
        var prompt = "RECIPIENTS:\n\(recipients)\n\nSUBJECT: \(subject)\n\nFORWARDED E-MAIL:\n\(String(original.prefix(12000)))"
        if !instruction.trimmed.isEmpty { prompt += "\n\nWhat the user wants to say: \(instruction)" }
        return try await ask(prompt, system: system, maxTokens: 800)
    }

    /// Writes a new e-mail (or a reply when `context` holds the original) from the user's description.
    func composeEmail(description: String, tone: String, language: String?, context: String?, existing: String?) async throws -> (subject: String, body: String) {
        let langRule = language.map { "Write in \(Prompts.languageName($0))." }
            ?? "Write in the language the user's description is written in."
        let system = """
        You write e-mails on behalf of the user. \(langRule) Tone: \(tone).
        Answer in exactly this format and nothing else:
        Subject: <subject line>

        <e-mail body with greeting, paragraphs and sign-off; no signature block>
        Use plain text; "• " for bullet points. For Persian use correct ی/ک, zero-width non-joiners and Persian punctuation.\(Prompts.profile(.writing))
        """
        var prompt = "What the e-mail should say:\n\(description)"
        if let existing, !existing.trimmed.isEmpty { prompt += "\n\nDraft the user has started (keep its intent):\n\(existing)" }
        if let context, !context.trimmed.isEmpty { prompt += "\n\nThe e-mail being answered or forwarded:\n\(context.prefix(6000))" }
        let raw = try await ask(prompt, system: system, maxTokens: 2500)
        var lines = raw.components(separatedBy: "\n")
        var subject = ""
        if let first = lines.firstIndex(where: { !$0.trimmed.isEmpty }),
           let r = lines[first].range(of: #"^\**\s*(subject|betreff|objet|asunto|موضوع)\s*\**\s*[:：]\s*"#, options: [.regularExpression, .caseInsensitive]) {
            subject = String(lines[first][r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "* ")).trimmed
            lines.removeSubrange(...first)
        }
        let body = lines.joined(separator: "\n").trimmed
        return (subject, body.isEmpty ? raw : body)
    }

    func rewrite(_ text: String, instruction: String) async throws -> String {
        let system = """
        You are a careful writing assistant. Apply the instruction to the user's e-mail text.
        Keep its language unless the instruction says otherwise. Output only the rewritten text.
        For Persian text use correct ی/ک, zero-width non-joiners and Persian punctuation.\(Prompts.profile(.writing))
        """
        return try await ask("Instruction: \(instruction)\n\nText:\n\(text)", system: system, maxTokens: 3000)
    }

    func extractTasks(from m: MailMessage, language: String) async throws -> [ExtractedTask] {
        let system = """
        Extract concrete action items that the user personally has to do because of this e-mail. Today is \(Prompts.now()).
        Be strict: newsletters, marketing, webinars and events the user did not ask about, automatic notifications,
        tasks assigned to other people, and things that are only "for information" are NOT the user's tasks.
        When in doubt, leave it out; most e-mails contain no task for the user.
        Respond ONLY with a JSON array: [{"title": string, "due": ISO-8601 date-time or null, "notes": string or null}].
        Write titles in \(Prompts.languageName(language)), short and starting with a verb. Return [] when there are none.\(Prompts.profile(.tasks))
        """
        let text = try await ask((await describeWithAttachments(m)), system: system, maxTokens: 1500)
        guard let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"),
              let array = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [[String: Any]] else {
            return []
        }
        return array.compactMap { item in
            guard let title = item.str("title"), !title.trimmed.isEmpty else { return nil }
            return ExtractedTask(title: title, due: FlexibleDate.parse(item.str("due")), notes: item.str("notes"))
        }
    }

    func explain(word: String, context: String?, language: String) async throws -> String {
        let system = """
        You are a bilingual lexicographer. Explain the word or phrase for a reader whose language is \(Prompts.languageName(language)).
        Give: meaning(s) (most likely sense in the given context first), part of speech, pronunciation hint,
        etymology/root when useful (for Persian/Arabic words give the root), 2 short example sentences, and synonyms.
        Keep it compact and use simple formatting. Answer in \(Prompts.languageName(language)).
        """
        var prompt = "Word: \(word)"
        if let context, !context.isEmpty { prompt += "\n\nContext:\n\(context.prefix(1200))" }
        return try await ask(prompt, system: system, maxTokens: 1200)
    }

    // MARK: Agent loop with tools (local + MCP)

    /// Runs the model, executes requested tools, feeds results back, until it answers in text.
    func converse(history: [AIMessage], system: String, handlers: [ToolHandler], providerID: UUID?,
                  onToolCall: (String) -> Void) async throws -> [AIMessage] {
        var messages = history
        let model = try self.client(providerID)
        for _ in 0..<10 {
            let reply = try await model.complete(system: system, messages: messages,
                                                  tools: handlers.map(\.tool), maxTokens: 4096)
            messages.append(reply)
            let uses = reply.toolUses
            if uses.isEmpty { return messages }
            var results: [AIBlock] = []
            for use in uses {
                guard let handler = handlers.first(where: { $0.tool.name == use.name }) else {
                    results.append(.toolResult(id: use.id, name: use.name, content: "Unknown tool \(use.name)", isError: true))
                    continue
                }
                onToolCall(handler.label)
                do {
                    let output = try await handler.run(use.input)
                    results.append(.toolResult(id: use.id, name: use.name, content: String(output.prefix(20000)), isError: false))
                } catch {
                    results.append(.toolResult(id: use.id, name: use.name, content: error.localizedDescription, isError: true))
                }
            }
            messages.append(AIMessage(role: .user, blocks: results))
        }
        return messages
    }

    // MARK: Helpers

    /// Set at launch so mail features can include attachment contents.
    weak var mail: MailStore?

    /// The e-mail plus the text of its attachments (PDF, Office, OCR of pictures…), for summaries, replies and tasks.
    func describeWithAttachments(_ m: MailMessage) async -> String {
        var out = Self.describe(m)
        guard m.hasAttachments, let mail else { return out }
        if mail.attachments[m.uid] == nil { await mail.loadBody(m) }
        var budget = 25_000
        for f in mail.attachments[m.uid] ?? [] where budget > 500 {
            guard let text = await AttachmentText.extract(f, maxCharacters: min(budget, 12_000)) else { continue }
            out += "\n\n--- Attachment: \(f.filename) ---\n" + text
            budget -= text.count
        }
        return out
    }

    static func describe(_ m: MailMessage) -> String {
        """
        From: \(m.senderDisplay) <\(m.fromAddress)>
        Date: \(FlexibleDate.string(m.date))
        Subject: \(m.subject)

        \(m.bodyText.prefix(14000))
        """
    }

    static func chunk(_ text: String, maxCharacters: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for paragraph in text.components(separatedBy: "\n\n") {
            if !current.isEmpty, current.count + paragraph.count > maxCharacters {
                chunks.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n\n") + paragraph
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
