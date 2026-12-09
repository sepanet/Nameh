import Foundation
import SwiftData
import EventKit

/// Something the AI has learned about the user. Items the user wrote or edited are `pinned`: the AI leaves them alone.
struct MemoryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var topic: String = ""
    var updatedAt = Date()
    var pinned = false
}

/// A task the AI thinks the user might want, waiting to be accepted or dismissed.
struct TaskSuggestion: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var notes: String = ""
    var due: Date?
    var emailUID: String?
    var emailSubject: String?
    var createdAt = Date()
}

struct MemoryState: Codable {
    var items: [MemoryItem] = []
    var suggestions: [TaskSuggestion] = []
    /// Lowercased titles of dismissed or accepted suggestions, so they are not suggested again.
    var handled: [String] = []
    var lastScan: Date?
    var lastError: String?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.value(.items) ?? []
        suggestions = c.value(.suggestions) ?? []
        handled = c.value(.handled) ?? []
        lastScan = c.value(.lastScan)
        lastError = c.value(.lastError)
    }
}

/// Builds a memory about the user from mail, calendar, notes, tasks and reports, and suggests tasks.
/// The first review looks at the last two weeks; after that only at what changed since the previous review,
/// and nothing is sent to the AI when nothing changed.
@MainActor @Observable
final class MemoryService {
    static let shared = MemoryService()

    private(set) var state = MemoryState()
    private(set) var running = false
    /// New suggestions found by the last review (nil while none ran or after the note was closed).
    var lastFound: Int?
    private var settings: SettingsStore { .shared }

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("AIMemory.json")
    }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(MemoryState.self, from: data) {
            state = s
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        }
    }

    // MARK: Editing

    var items: [MemoryItem] { state.items }
    var suggestions: [TaskSuggestion] { state.suggestions }

    func update(_ item: MemoryItem) {
        guard let i = state.items.firstIndex(where: { $0.id == item.id }) else { return }
        var item = item
        item.pinned = true
        item.updatedAt = .now
        state.items[i] = item
        save()
    }

    func add(_ text: String) {
        guard !text.trimmed.isEmpty else { return }
        state.items.insert(MemoryItem(text: text.trimmed, pinned: true), at: 0)
        save()
    }

    func remove(_ ids: [UUID]) {
        state.items.removeAll { ids.contains($0.id) }
        save()
    }

    /// Forgets everything; the next review starts from scratch.
    func reset() {
        state = MemoryState()
        save()
    }

    func dismiss(_ suggestion: TaskSuggestion) {
        state.suggestions.removeAll { $0.id == suggestion.id }
        remember(suggestion.title)
        save()
    }

    func accept(_ suggestion: TaskSuggestion, context: ModelContext) {
        let task = TaskItem(title: suggestion.title, notes: suggestion.notes, dueDate: suggestion.due,
                            sourceMessageUID: suggestion.emailUID, sourceSubject: suggestion.emailSubject)
        context.insert(task)
        try? context.save()
        dismiss(suggestion)
    }

    private func remember(_ title: String) {
        state.handled.append(title.lowercased().trimmed)
        if state.handled.count > 300 { state.handled.removeFirst(state.handled.count - 300) }
    }

    /// Memory items for prompts (Prompts.profile).
    var promptText: String {
        guard settings.data.memoryEnabled, !state.items.isEmpty else { return "" }
        var out = ""
        for item in state.items {
            let line = "- \(item.text)\n"
            if out.count + line.count > 3000 { break }
            out += line
        }
        return out
    }

    // MARK: Review

    var isDue: Bool {
        guard settings.data.memoryEnabled, !running else { return false }
        guard let last = state.lastScan else { return true }
        let hours = settings.data.memoryIntervalHours
        return Date.now.timeIntervalSince(last) >= (hours == 0 ? 1800 : Double(hours) * 3600)
    }

    func runIfDue(context: ModelContext, calendar: CalendarService) async {
        guard isDue else { return }
        await run(context: context, calendar: calendar)
    }

    /// One review: collects what is new, asks the AI, merges the answer.
    /// `force` (the "Suggest tasks" button) looks at the last three days even when nothing changed since the last review.
    func run(context: ModelContext, calendar: CalendarService, force: Bool = false) async {
        guard !running else { return }
        running = true
        lastFound = nil
        defer { running = false }
        let started = Date.now
        var since = state.lastScan ?? Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now
        if force { since = min(since, Calendar.current.date(byAdding: .day, value: -3, to: .now) ?? since) }
        let first = state.lastScan == nil || force
        let d = settings.data
        var sections: [String] = []

        // E-mail: only headers and previews of new mail in accounts the AI may read; bodies are never downloaded for this.
        var mailByID: [String: MailMessage] = [:]
        if d.memoryUseMail {
            var descriptor = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.date > since },
                                                          sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 300
            let roles: Set<String> = [MailboxRole.inbox.rawValue, MailboxRole.sent.rawValue]
            let fresh = ((try? context.fetch(descriptor)) ?? [])
                .filter { roles.contains($0.mailboxRole) && settings.aiAllowed($0.accountID) && !settings.isHidden($0) }
                .prefix(first ? 80 : 50)
            if !fresh.isEmpty {
                sections.append("NEW E-MAILS:\n" + fresh.map { m in
                    mailByID[m.uid] = m
                    let preview = String((m.preview.isEmpty ? m.bodyText : m.preview).collapsedWhitespace.prefix(220))
                    let direction = m.mailboxRole == MailboxRole.sent.rawValue ? "SENT to \(m.toAddresses.prefix(3).joined(separator: ", "))" : "from \(m.senderDisplay) <\(m.fromAddress)>"
                    return "[id \(m.uid)] \(FlexibleDate.string(m.date)) \(direction) — \(m.subject)\n  \(preview)"
                }.joined(separator: "\n"))
            }
        }

        var hasNews = !sections.isEmpty

        if d.memoryUseNotes {
            let notes = ((try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.updatedAt > since })))) ?? []
            let live = notes.filter { $0.deletedAt == nil }.prefix(20)
            if !live.isEmpty {
                hasNews = true
                sections.append("CHANGED NOTES:\n" + live.map { "• \($0.title): \(String($0.plainText.collapsedWhitespace.prefix(300)))" }.joined(separator: "\n"))
            }
        }

        let allTasks = ((try? context.fetch(FetchDescriptor<TaskItem>())) ?? []).filter { $0.deletedAt == nil }
        let openTasks = allTasks.filter { !$0.isDone }
        if d.memoryUseTasks {
            let newTasks = allTasks.filter { $0.createdAt > since }
            if !newTasks.isEmpty { hasNews = true }
        }

        let journal = ((try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.start > since })))) ?? []
        if !journal.isEmpty {
            hasNews = true
            sections.append("REPORT ENTRIES (what the user logged doing):\n" + journal.prefix(40).map {
                "• \(FlexibleDate.string($0.start)) [\(settings.journalCategory($0.categoryID).name)] \($0.title)"
            }.joined(separator: "\n"))
        }

        guard hasNews || first else {
            state.lastScan = started
            state.lastError = nil
            save()
            return
        }

        if d.memoryUseTasks, !openTasks.isEmpty {
            sections.append("OPEN TASKS (do not suggest these again):\n" + openTasks.prefix(40).map { t in
                "• \(t.title)" + (t.dueDate.map { " (due \(FlexibleDate.string($0)))" } ?? "")
            }.joined(separator: "\n"))
        }
        if d.memoryUseCalendar {
            let end = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
            let events = calendar.events(from: Calendar.current.startOfDay(for: .now), to: end).prefix(30)
            if !events.isEmpty {
                sections.append("CALENDAR, NEXT 7 DAYS:\n" + events.map { "• \(FlexibleDate.string($0.startDate)) \($0.title ?? "")" }.joined(separator: "\n"))
            }
        }

        let memory = state.items.map { "[\($0.id.uuidString)]\($0.pinned ? " (written by user, keep)" : "") \($0.text)" }.joined(separator: "\n")
        let system = """
        You keep a long-term memory about the user of an e-mail and organiser app, and suggest tasks. Current time: \(Prompts.now()).
        Memory items are short, durable facts that help later: people and their roles, projects, recurring commitments, preferences,
        routines, important dates and deadlines. Not one-off trivia, never passwords, codes, bank or health details.
        Keep the memory under 60 items; merge duplicates; update facts that changed; remove what is clearly outdated.
        Never change or remove items marked "written by user".
        Task suggestions: only real, concrete actions the USER has to do, found in the new data (replies they owe, deadlines, appointments to prepare).
        Not newsletters, ads, webinars, notifications or work for others; nothing already in OPEN TASKS. At most 5; none is fine.
        Write everything in \(Prompts.languageName(settings.uiLanguageCode)). For Persian use correct ی/ک and zero-width non-joiners.
        Respond ONLY with JSON:
        {"add": [{"topic": string, "text": string}], "update": [{"id": string, "text": string}], "remove": [string],
         "suggestions": [{"title": string, "notes": string, "due": ISO-8601 or null, "email_id": string or null}]}\(Prompts.profile(.tasks))
        """
        let prompt = "CURRENT MEMORY:\n\(memory.isEmpty ? "(empty)" : memory)\n\n" + sections.joined(separator: "\n\n")

        do {
            let reply = try await AIService.shared.ask(prompt, system: system, maxTokens: 2500)
            guard let a = reply.firstIndex(of: "{"), let b = reply.lastIndex(of: "}"),
                  let json = try? JSONSerialization.jsonObject(with: Data(reply[a...b].utf8)) as? [String: Any] else {
                state.lastError = String(localized: "The AI answer could not be read.")
                lastFound = 0
                save()
                return
            }
            apply(json, mail: mailByID, openTasks: openTasks)
            state.lastScan = started
            state.lastError = nil
            save()
        } catch {
            state.lastError = error.localizedDescription
            lastFound = 0
            save()
        }
    }

    private func apply(_ json: [String: Any], mail: [String: MailMessage], openTasks: [TaskItem]) {
        let pinned = Set(state.items.filter(\.pinned).map(\.id))
        if let remove = json["remove"] as? [String] {
            let ids = Set(remove.compactMap(UUID.init(uuidString:))).subtracting(pinned)
            state.items.removeAll { ids.contains($0.id) }
        }
        for u in json["update"] as? [[String: Any]] ?? [] {
            guard let id = u.str("id").flatMap(UUID.init(uuidString:)), !pinned.contains(id),
                  let text = u.str("text"), !text.trimmed.isEmpty,
                  let i = state.items.firstIndex(where: { $0.id == id }) else { continue }
            state.items[i].text = text.trimmed
            state.items[i].updatedAt = .now
        }
        for n in json["add"] as? [[String: Any]] ?? [] {
            guard let text = n.str("text")?.trimmed, !text.isEmpty,
                  !state.items.contains(where: { $0.text.lowercased() == text.lowercased() }) else { continue }
            state.items.append(MemoryItem(text: text, topic: n.str("topic") ?? ""))
        }
        if state.items.count > 80 {
            let extra = state.items.filter { !$0.pinned }.sorted { $0.updatedAt < $1.updatedAt }.prefix(state.items.count - 80).map(\.id)
            state.items.removeAll { extra.contains($0.id) }
        }

        var known = Set(state.handled)
        known.formUnion(openTasks.map { $0.title.lowercased().trimmed })
        known.formUnion(state.suggestions.map { $0.title.lowercased().trimmed })
        var fresh: [TaskSuggestion] = []
        for s in (json["suggestions"] as? [[String: Any]] ?? []).prefix(5) {
            guard let title = s.str("title")?.trimmed, !title.isEmpty, !known.contains(title.lowercased()) else { continue }
            let m = s.str("email_id").flatMap { mail[$0] }
            fresh.append(TaskSuggestion(title: title, notes: s.str("notes") ?? "", due: FlexibleDate.parse(s.str("due")),
                                        emailUID: m?.uid, emailSubject: m?.subject))
            known.insert(title.lowercased())
        }
        state.suggestions = Array((fresh + state.suggestions).prefix(15))
        lastFound = fresh.count
        if !fresh.isEmpty, settings.data.memoryNotify {
            NotificationService.shared.postSuggestions(fresh.map(\.title))
        }
    }
}
