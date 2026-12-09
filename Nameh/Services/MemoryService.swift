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

/// The AI's view on an open task: do it first, or better leave it out for something more important.
struct TaskAdvice: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case focus, skip }
    var id = UUID()
    var kind: Kind
    var taskID: UUID
    var title: String
    var reason: String
    /// For `skip`: the more important task to do instead.
    var insteadID: UUID?
    var insteadTitle: String?
    var createdAt = Date()
}

struct MemoryState: Codable {
    var items: [MemoryItem] = []
    var suggestions: [TaskSuggestion] = []
    var advice: [TaskAdvice] = []
    /// When the open tasks were last weighed against each other.
    var lastAdvice: Date?
    /// Lowercased titles of dismissed or accepted suggestions, so they are not suggested again.
    var handled: [String] = []
    var lastScan: Date?
    var lastError: String?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.value(.items) ?? []
        suggestions = c.value(.suggestions) ?? []
        advice = c.value(.advice) ?? []
        lastAdvice = c.value(.lastAdvice)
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
    var advice: [TaskAdvice] { state.advice }

    /// Advice that still fits: the task is open and was not set aside by the user.
    func currentAdvice(openTasks: [TaskItem]) -> [TaskAdvice] {
        let open = Set(openTasks.map(\.id))
        return state.advice.filter { open.contains($0.taskID) }
    }

    /// Suggestions and advice the user has not looked at yet (for the note shown when the app opens).
    func pendingCount(context: ModelContext) -> Int {
        guard settings.data.memoryEnabled else { return 0 }
        let open = ((try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []).filter { $0.deletedAt == nil }
        return state.suggestions.count + currentAdvice(openTasks: open).count
    }

    /// "Keep it": the advice goes away and is not given again for this task.
    func dismiss(_ advice: TaskAdvice) {
        state.advice.removeAll { $0.id == advice.id }
        remember("\(advice.kind.rawValue):\(advice.taskID.uuidString)")
        save()
    }

    /// "Skip it": the task is cancelled (kept under Completed, struck through).
    func skip(_ advice: TaskAdvice, context: ModelContext, calendar: CalendarService) {
        let id = advice.taskID
        if let task = try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first {
            task.isCancelled = true
            task.isDone = true
            if let id = task.reminderID { calendar.setReminder(id: id, completed: true) }
            try? context.save()
        }
        state.advice.removeAll { $0.taskID == advice.taskID }
        save()
    }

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

        // E-mail: headers and previews of new mail in accounts the AI may read. Personal e-mails (from people, not
        // newsletters or robots) are read in full; their text is fetched without marking them as read.
        var mailByID: [String: MailMessage] = [:]
        if d.memoryUseMail {
            var descriptor = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.date > since },
                                                          sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 300
            let roles: Set<String> = [MailboxRole.inbox.rawValue, MailboxRole.sent.rawValue]
            let fresh = Array(((try? context.fetch(descriptor)) ?? [])
                .filter { roles.contains($0.mailboxRole) && settings.aiAllowed($0.accountID) && !settings.isHidden($0) }
                .prefix(first ? 80 : 50))
            var downloads = 0
            for m in fresh where Self.looksPersonal(m) && !m.hasBody && !m.hasAttachments && downloads < 10 {
                guard let store = AIService.shared.mail else { break }
                downloads += 1
                await store.loadBody(m, quiet: true)
            }
            if downloads > 0 { try? context.save() }
            if !fresh.isEmpty {
                // The full text of at most 15 personal e-mails per review keeps the request small.
                var fullTexts = 0
                sections.append("NEW E-MAILS (PERSONAL ones include their text):\n" + fresh.map { m in
                    mailByID[m.uid] = m
                    let personal = Self.looksPersonal(m) && m.hasBody && fullTexts < 15
                    if personal { fullTexts += 1 }
                    let text = personal ? MailContent(m.bodyText).main : (m.preview.isEmpty ? m.bodyText : m.preview)
                    let excerpt = String(text.collapsedWhitespace.prefix(personal ? 900 : 220))
                    let direction = m.mailboxRole == MailboxRole.sent.rawValue ? "SENT to \(m.toAddresses.prefix(3).joined(separator: ", "))" : "from \(m.senderDisplay) <\(m.fromAddress)>"
                    return "[id \(m.uid)]\(personal ? " PERSONAL" : "") \(FlexibleDate.string(m.date)) \(direction) — \(m.subject)\n  \(excerpt)"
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

        // Reports: the last 30 days, so habits and routines show (what, which weekday, what time, how long).
        let monthAgo = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
        var journalDescriptor = FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.start > monthAgo },
                                                              sortBy: [SortDescriptor(\.start, order: .reverse)])
        journalDescriptor.fetchLimit = 120
        let journal = (try? context.fetch(journalDescriptor)) ?? []
        if journal.contains(where: { $0.createdAt > since }) { hasNews = true }
        if !journal.isEmpty {
            let weekday = DateFormatter()
            weekday.locale = Locale(identifier: "en_US_POSIX")
            weekday.dateFormat = "EEE yyyy-MM-dd HH:mm"
            sections.append("REPORTS, LAST 30 DAYS (what the user logged doing; learn habits and routines from them):\n" + journal.map {
                "• \(weekday.string(from: $0.start)) \(Int($0.duration / 60)) min [\(settings.journalCategory($0.categoryID).name)] \($0.title)"
            }.joined(separator: "\n"))
        }

        let allOpen = allTasks.filter { !$0.isDone }
        let adviceDue = d.memoryUseTasks && allOpen.count >= 3 && Date.now.timeIntervalSince(state.lastAdvice ?? .distantPast) > 20 * 3600

        guard hasNews || first || adviceDue else {
            state.lastScan = started
            state.lastError = nil
            save()
            return
        }

        // Open tasks with short keys, their flame (importance 0–10), due date and age, so the AI can weigh them.
        var taskKeys: [String: TaskItem] = [:]
        if d.memoryUseTasks, !openTasks.isEmpty {
            let ranked = openTasks.sorted { ($0.heat, $1.createdAt) > ($1.heat, $0.createdAt) }.prefix(40)
            sections.append("OPEN TASKS (do not suggest these again; importance is the user's own 0–10 rating):\n" + ranked.enumerated().map { i, t in
                let key = "t\(i + 1)"
                taskKeys[key] = t
                var line = "• \(key) \(t.title) | importance \(Int((t.heat * 10).rounded()))"
                if let due = t.dueDate { line += " | due \(FlexibleDate.string(due))" }
                line += " | added \(FlexibleDate.string(t.createdAt))"
                if t.sourceMessageUID != nil { line += " | from an e-mail" }
                return line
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
        Habits: from REPORTS learn the user's routines (what they do on which days and times, how long) and keep them in memory.
        Task suggestions: real, concrete actions the USER has to do: from the new data (replies they owe, promises they made,
        deadlines, appointments to prepare; read PERSONAL e-mails closely), and upcoming things their habits call for
        (a routine that is due again, preparation before something regular). Say briefly in notes why.
        Not newsletters, ads, webinars, notifications or work for others; nothing already in OPEN TASKS. At most 5; none is fine.
        Advice on OPEN TASKS: "focus" for at most 2 tasks that matter most right now; "skip" for at most 3 tasks the user had better
        leave out or drop because they matter less (low importance, no deadline, old, or crowding out more important tasks),
        each with the more important task to do instead. Short, kind, concrete reasons. No advice is fine.
        Write everything in \(Prompts.languageName(settings.uiLanguageCode)). For Persian use correct ی/ک and zero-width non-joiners.
        Respond ONLY with JSON:
        {"add": [{"topic": string, "text": string}], "update": [{"id": string, "text": string}], "remove": [string],
         "suggestions": [{"title": string, "notes": string, "due": ISO-8601 or null, "email_id": string or null}],
         "advice": [{"task": "t1", "kind": "focus" or "skip", "reason": string, "instead": "t2" or null}]}\(Prompts.profile(.tasks))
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
            if !taskKeys.isEmpty { applyAdvice(json["advice"] as? [[String: Any]] ?? [], tasks: taskKeys) }
            state.lastScan = started
            state.lastError = nil
            save()
        } catch {
            state.lastError = error.localizedDescription
            lastFound = 0
            save()
        }
    }

    /// E-mail from a person rather than a newsletter, shop or robot.
    static func looksPersonal(_ m: MailMessage) -> Bool {
        guard m.mailboxRole == MailboxRole.inbox.rawValue else { return false }
        let a = m.fromAddress.lowercased()
        let robots = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "notification", "notify", "newsletter",
                      "mailer", "bounce", "news@", "info@", "marketing", "promo", "offers", "deals", "support@", "billing@",
                      "updates@", "update@", "hello@", "team@", "digest", "alerts@", "alert@", "service@", "account@", "accounts@"]
        if robots.contains(where: { a.contains($0) }) { return false }
        let text = (m.preview + " " + m.subject).lowercased()
        return !text.contains("unsubscribe") && !text.contains("view in browser") && !text.contains("view this email")
    }

    /// Replaces the advice with the new one; advice the user already set aside is not given again.
    private func applyAdvice(_ list: [[String: Any]], tasks: [String: TaskItem]) {
        let handled = Set(state.handled)
        var out: [TaskAdvice] = []
        for a in list.prefix(5) {
            guard let key = a.str("task"), let task = tasks[key],
                  let kind = a.str("kind").flatMap(TaskAdvice.Kind.init(rawValue:)),
                  !handled.contains("\(kind.rawValue):\(task.id.uuidString)"),
                  !out.contains(where: { $0.taskID == task.id }) else { continue }
            let instead = a.str("instead").flatMap { tasks[$0] }
            out.append(TaskAdvice(kind: kind, taskID: task.id, title: task.title, reason: a.str("reason")?.trimmed ?? "",
                                  insteadID: kind == .skip ? instead?.id : nil, insteadTitle: kind == .skip ? instead?.title : nil))
        }
        state.advice = out
        state.lastAdvice = .now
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
