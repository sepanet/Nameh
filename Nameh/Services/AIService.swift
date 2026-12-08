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
        guard let config else { throw AIError.noProvider }
        let key = config.apiKey ?? ""
        if key.isEmpty, !config.kind.keyOptional { throw AIError.missingKey(config.name) }
        switch config.kind {
        case .anthropic: return AnthropicClient(config: config, key: key)
        case .openAICompatible: return OpenAICompatibleClient(config: config, key: key)
        case .gemini: return GeminiClient(config: config, key: key)
        case .appleIntelligence: return AppleIntelligenceClient()
        }
    }

    func ask(_ prompt: String, system: String, maxTokens: Int = 4096, providerID: UUID? = nil) async throws -> String {
        let reply = try await client(providerID).complete(system: system, messages: [.user(prompt)], tools: [], maxTokens: maxTokens)
        let text = reply.text.trimmed
        guard !text.isEmpty else { throw AIError.emptyResponse }
        return text
    }

    // MARK: Mail features

    func translate(_ text: String, to target: String) async throws -> String {
        var output: [String] = []
        for chunk in Self.chunk(text, maxCharacters: 4000) {
            if chunk.trimmed.isEmpty { output.append(chunk); continue }
            output.append(try await ask(chunk, system: Prompts.translator(target: target), maxTokens: 8000))
        }
        let joined = output.joined(separator: "\n\n")
        return target == "fa" ? joined.persianNormalized : joined
    }

    func summarize(_ m: MailMessage, language: String) async throws -> String {
        let system = """
        You summarize e-mails for a busy reader. Answer in \(Prompts.languageName(language)).
        Give 2–4 short bullet points (use "• "), then one line starting with "→" stating what the reader needs to do, if anything.
        No preamble.
        """
        return try await ask(Self.describe(m), system: system, maxTokens: 800)
    }

    func draftReply(to m: MailMessage, instruction: String, language: String?) async throws -> String {
        let langRule = language.map { "Write the reply in \(Prompts.languageName($0))." }
            ?? "Write the reply in the same language as the original e-mail."
        let system = """
        You write e-mail replies on behalf of the user. \(langRule)
        Match the tone of the original. Output only the reply body (greeting, text, sign-off), no subject line.
        """
        let prompt = Self.describe(m) + "\n\n---\nWhat the reply should say: " + (instruction.isEmpty ? "A helpful, polite reply." : instruction)
        return try await ask(prompt, system: system, maxTokens: 1500)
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
        Use plain text; "• " for bullet points. For Persian use correct ی/ک, zero-width non-joiners and Persian punctuation.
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
        For Persian text use correct ی/ک, zero-width non-joiners and Persian punctuation.
        """
        return try await ask("Instruction: \(instruction)\n\nText:\n\(text)", system: system, maxTokens: 3000)
    }

    func extractTasks(from m: MailMessage, language: String) async throws -> [ExtractedTask] {
        let system = """
        Extract concrete action items for the e-mail's recipient. Today is \(Prompts.now()).
        Respond ONLY with a JSON array: [{"title": string, "due": ISO-8601 date-time or null, "notes": string or null}].
        Write titles in \(Prompts.languageName(language)), short and starting with a verb. Return [] when there are none.
        """
        let text = try await ask(Self.describe(m), system: system, maxTokens: 1500)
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

// MARK: - Built-in tools the assistant can use

@MainActor
enum LocalTools {
    static func handlers(context: ModelContext, calendar: CalendarService, settings: SettingsStore) -> [ToolHandler] {
        func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
            ["type": "object", "properties": properties, "required": required]
        }
        let string: [String: Any] = ["type": "string"]

        return [
            ToolHandler(tool: AITool(name: "search_emails",
                                     description: "Search the user's synced e-mails by keyword (subject, sender, text). Returns id, date, sender, subject and a preview.",
                                     schema: object(["query": string, "limit": ["type": "integer"]], required: ["query"])),
                        label: String(localized: "Searching mail")) { args in
                let query = (args["query"] as? String ?? "").lowercased().persianNormalized
                let limit = (args["limit"] as? NSNumber)?.intValue ?? 10
                var descriptor = FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.date, order: .reverse)])
                descriptor.fetchLimit = 1500
                let hits = try context.fetch(descriptor).filter { m in
                    query.isEmpty || [m.subject, m.senderDisplay, m.fromAddress, m.preview, m.plainBody ?? ""]
                        .contains { $0.lowercased().persianNormalized.contains(query) }
                }.prefix(limit)
                guard !hits.isEmpty else { return "No matching e-mails." }
                return hits.map {
                    "id: \($0.uid)\ndate: \(FlexibleDate.string($0.date))\nfrom: \($0.senderDisplay) <\($0.fromAddress)>\nsubject: \($0.subject)\npreview: \($0.preview.prefix(200))"
                }.joined(separator: "\n---\n")
            },

            ToolHandler(tool: AITool(name: "read_email",
                                     description: "Read the full text of an e-mail by the id returned from search_emails.",
                                     schema: object(["id": string], required: ["id"])),
                        label: String(localized: "Reading e-mail")) { args in
                let id = args["id"] as? String ?? ""
                guard let m = try context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == id })).first else {
                    return "Not found."
                }
                return AIService.describe(m)
            },

            ToolHandler(tool: AITool(name: "create_task",
                                     description: "Create a task in the user's task list.",
                                     schema: object(["title": string, "notes": string,
                                                     "due": ["type": "string", "description": "ISO-8601 date-time"]], required: ["title"])),
                        label: String(localized: "Creating task")) { args in
                let task = TaskItem(title: args["title"] as? String ?? "", notes: args["notes"] as? String ?? "",
                                    dueDate: FlexibleDate.parse(args["due"] as? String))
                context.insert(task)
                if settings.data.syncTasksToReminders {
                    task.reminderID = try? calendar.addReminder(title: task.title, notes: task.notes, due: task.dueDate)
                }
                try context.save()
                return "Task created."
            },

            ToolHandler(tool: AITool(name: "list_tasks", description: "List the user's open tasks.", schema: object([:])),
                        label: String(localized: "Reading tasks")) { _ in
                let tasks = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone == false }))
                guard !tasks.isEmpty else { return "No open tasks." }
                return tasks.map { "- \($0.title)" + ($0.dueDate.map { " (due \(FlexibleDate.string($0)))" } ?? "") }
                    .joined(separator: "\n")
            },

            ToolHandler(tool: AITool(name: "create_calendar_event",
                                     description: "Create an event in the user's default calendar.",
                                     schema: object(["title": string, "start": ["type": "string", "description": "ISO-8601"],
                                                     "end": ["type": "string", "description": "ISO-8601"],
                                                     "location": string, "notes": string], required: ["title", "start"])),
                        label: String(localized: "Adding to calendar")) { args in
                guard let start = FlexibleDate.parse(args["start"] as? String) else { return "Invalid start date." }
                let end = FlexibleDate.parse(args["end"] as? String) ?? start.addingTimeInterval(3600)
                try calendar.addEvent(title: args["title"] as? String ?? "", start: start, end: end,
                                      notes: args["notes"] as? String, location: args["location"] as? String)
                return "Event created."
            },

            ToolHandler(tool: AITool(name: "list_events",
                                     description: "List calendar events between two dates.",
                                     schema: object(["from": ["type": "string", "description": "ISO-8601"],
                                                     "to": ["type": "string", "description": "ISO-8601"]], required: ["from"])),
                        label: String(localized: "Reading calendar")) { args in
                guard let from = FlexibleDate.parse(args["from"] as? String) else { return "Invalid date." }
                let to = FlexibleDate.parse(args["to"] as? String) ?? from.addingTimeInterval(86400)
                let events = calendar.events(from: from, to: to)
                guard !events.isEmpty else { return "No events." }
                return events.map { "- \($0.title ?? "") \(FlexibleDate.string($0.startDate)) → \(FlexibleDate.string($0.endDate))" }
                    .joined(separator: "\n")
            },
        ]
    }
}
