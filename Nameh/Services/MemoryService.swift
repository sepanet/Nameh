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
    /// E-mails whose suggestion the user dismissed: nothing more is suggested from them.
    var dismissedEmails: [String] = []
    /// Upcoming events seen by the last review ("title|start"), so a new appointment counts as news.
    var seenEvents: [String] = []
    var lastScan: Date?
    var lastError: String?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.value(.items) ?? []
        suggestions = c.value(.suggestions) ?? []
        handled = c.value(.handled) ?? []
        dismissedEmails = c.value(.dismissedEmails) ?? []
        seenEvents = c.value(.seenEvents) ?? []
        lastScan = c.value(.lastScan)
        lastError = c.value(.lastError)
    }
}

/// One appointment, from iOS calendars or a CalDAV calendar added in Nameh.
private struct EventLine {
    var start: Date
    var end: Date
    var title: String
    var place: String
    var calendar: String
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
    /// The suggestion opened from the task list (its preview sheet).
    var previewing: TaskSuggestion?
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
        CloudSync.shared.noteLocalChange([.memory])
    }

    // MARK: Editing

    var items: [MemoryItem] { state.items }
    var suggestions: [TaskSuggestion] { state.suggestions }
    /// Suggestions the user has not looked at yet (for the note shown when the app opens).
    func pendingCount(context: ModelContext) -> Int {
        guard settings.data.memoryEnabled else { return 0 }
        // Those put away with "Hide all" are not announced again.
        let hidden = SuggestionVisibility.ids(UserDefaults.standard.string(forKey: SuggestionVisibility.key) ?? "")
        return state.suggestions.filter { !hidden.contains($0.id) }.count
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
        if let uid = suggestion.emailUID {
            state.dismissedEmails.append(uid)
            if state.dismissedEmails.count > 300 { state.dismissedEmails.removeFirst(state.dismissedEmails.count - 300) }
        }
        save()
    }

    /// Adds the suggestion as a task, as it is or as edited in its preview (same id).
    func accept(_ suggestion: TaskSuggestion, context: ModelContext) {
        let title = suggestion.title.trimmed
        guard !title.isEmpty else { return }
        let task = TaskItem(title: title, notes: suggestion.notes, dueDate: suggestion.due,
                            sourceMessageUID: suggestion.emailUID, sourceSubject: suggestion.emailSubject)
        context.insert(task)
        try? context.save()
        // The title the AI wrote is remembered too, so an edited suggestion does not come back.
        if let original = state.suggestions.first(where: { $0.id == suggestion.id }), original.title != suggestion.title {
            remember(original.title)
        }
        state.suggestions.removeAll { $0.id == suggestion.id }
        remember(title)
        save()
    }

    private func remember(_ title: String) {
        state.handled.append(title.lowercased().trimmed)
        if state.handled.count > 300 { state.handled.removeFirst(state.handled.count - 300) }
    }

    /// Titles handled before (advice keys from older versions left out).
    private var handledTitles: [String] {
        state.handled.filter { !$0.hasPrefix("focus:") && !$0.hasPrefix("skip:") }
    }

    private static let stopWords: Set<String> = [
        "the", "a", "an", "to", "for", "and", "of", "with", "on", "in", "at", "about", "your", "my", "re", "fw", "aw", "wg",
        "der", "die", "das", "und", "für", "mit", "zu", "den", "dem", "ein", "eine", "von", "im", "am", "an", "auf",
        "le", "la", "les", "de", "des", "du", "et", "pour", "el", "los", "las", "del", "y", "para", "con",
        "را", "به", "با", "از", "و", "در", "برای", "که", "این", "آن", "یک", "تا",
    ]

    /// The words of a title, for noticing a suggestion that says the same thing in other words.
    static func words(_ title: String) -> Set<String> {
        let folded = title.lowercased()
            .replacingOccurrences(of: "ي", with: "ی").replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
        let parts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Set(parts.filter { $0.count > 1 && !stopWords.contains($0) })
    }

    /// Mostly the same words, or all the words of the shorter one.
    static func similar(_ a: Set<String>, _ b: Set<String>) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let common = a.intersection(b).count
        if Double(common) / Double(a.union(b).count) >= 0.6 { return true }
        return min(a.count, b.count) >= 2 && common == min(a.count, b.count)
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
        // Nobody pressed a button: without an AI this stays quiet instead of opening the set-up guide.
        AISetupCenter.quiet += 1
        defer { AISetupCenter.quiet -= 1 }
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
        if d.memoryUseMail && d.aiInMail {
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
                // Short ids ("m1", "m2" …): the AI copies them back reliably, so each suggestion links to its e-mail.
                sections.append("NEW E-MAILS (PERSONAL ones include their text):\n" + fresh.enumerated().map { index, m in
                    let shortID = "m\(index + 1)"
                    mailByID[shortID] = m
                    let personal = Self.looksPersonal(m) && m.hasBody && fullTexts < 15
                    if personal { fullTexts += 1 }
                    let text = personal ? MailContent(m.bodyText).main : (m.preview.isEmpty ? m.bodyText : m.preview)
                    let excerpt = String(text.collapsedWhitespace.prefix(personal ? 900 : 220))
                    let direction = m.mailboxRole == MailboxRole.sent.rawValue ? "SENT to \(m.toAddresses.prefix(3).joined(separator: ", "))" : "from \(m.senderDisplay) <\(m.fromAddress)>"
                    return "[id \(shortID)]\(personal ? " PERSONAL" : "") \(FlexibleDate.string(m.date)) \(direction) — \(m.subject)\n  \(excerpt)"
                }.joined(separator: "\n"))
            }
        }

        var hasNews = !sections.isEmpty

        if d.memoryUseNotes && d.aiInNotes {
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
                "• \(weekday.string(from: $0.start)) \($0.isPoint ? "(a moment)" : "\(Int($0.duration / 60)) min") [\(settings.journalCategory($0.categoryID).name)] \($0.title)"
            }.joined(separator: "\n"))
        }

        // Calendar: everything the user sees in the Calendar tab – iOS calendars and the ones added in Nameh (CalDAV).
        // Yesterday for follow-ups, the next two weeks for preparation. A new appointment counts as news.
        var eventKeys: [String] = []
        if d.memoryUseCalendar && d.aiInCalendar {
            calendar.refreshStatus()
            let from = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now)) ?? .now
            let to = Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now
            var events: [EventLine] = calendar.events(from: from, to: to).map { e in
                EventLine(start: e.startDate, end: e.endDate, title: e.title ?? "", place: e.location ?? "", calendar: e.calendar?.title ?? "")
            }
            events += await DavStore.shared.events(from: from, to: to).map { e in
                EventLine(start: e.start, end: e.end, title: e.title, place: e.location ?? "", calendar: e.calendarName)
            }
            events.sort { $0.start < $1.start }
            let list = events.filter { !$0.title.trimmed.isEmpty }.prefix(50)
            eventKeys = list.map { "\($0.title)|\(Int($0.start.timeIntervalSince1970))" }
            if eventKeys.contains(where: { !state.seenEvents.contains($0) }) { hasNews = true }
            if !list.isEmpty {
                sections.append("CALENDAR, YESTERDAY TO 14 DAYS AHEAD (appointments to prepare or follow up):\n" + list.map { e in
                    var line = "• \(FlexibleDate.string(e.start)) – \(FlexibleDate.string(e.end)) \(e.title)"
                    if !e.place.isEmpty { line += " @ \(e.place)" }
                    if !e.calendar.isEmpty { line += " [\(e.calendar)]" }
                    return line
                }.joined(separator: "\n"))
            }
        }

        guard hasNews || first else {
            state.lastScan = started
            state.lastError = nil
            save()
            return
        }

        if d.memoryUseTasks, !openTasks.isEmpty {
            let ranked = openTasks.sorted { ($0.heat, $1.createdAt) > ($1.heat, $0.createdAt) }.prefix(40)
            sections.append("OPEN TASKS (already planned; importance is the user's own 0–10 rating):\n" + ranked.map { t in
                var line = "• \(t.title) | importance \(Int((t.heat * 10).rounded()))"
                if let due = t.dueDate { line += " | due \(FlexibleDate.string(due))" }
                return line
            }.joined(separator: "\n"))
        }
        // What the user has already seen, done or turned down: never again, not even in other words.
        let monthAgoDone = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
        let done = allTasks.filter { $0.isDone && $0.createdAt > monthAgoDone }.suffix(40).map(\.title)
        let seen = Array(handledTitles.suffix(80)) + state.suggestions.map(\.title) + done
        if !seen.isEmpty {
            sections.append("ALREADY SUGGESTED, DONE OR REJECTED – NEVER SUGGEST THESE OR ANYTHING SIMILAR AGAIN:\n"
                + seen.map { "• \($0)" }.joined(separator: "\n"))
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
        deadlines; read PERSONAL e-mails closely), from the CALENDAR (preparing for an appointment: documents, travel, questions;
        following up one that was yesterday), and upcoming things their habits call for (a routine that is due again).
        Say briefly in notes why. Not newsletters, ads, webinars, notifications or work for others.
        Nothing that is in OPEN TASKS or in ALREADY SUGGESTED, DONE OR REJECTED, not even in other words or for the same e-mail:
        the user has seen those. Look for other, new things instead. At most 5; none is fine.
        Write everything in \(Prompts.languageName(settings.workLanguageCode)). For Persian use correct ی/ک and zero-width non-joiners.
        Respond ONLY with JSON:
        {"add": [{"topic": string, "text": string}], "update": [{"id": string, "text": string}], "remove": [string],
         "suggestions": [{"title": string, "notes": string, "due": ISO-8601 or null, "email_id": the e-mail's id such as "m3", whenever the task comes from an e-mail, else null}]}\(Prompts.profile(.tasks))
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
            apply(json, mail: mailByID, tasks: allTasks)
            if !eventKeys.isEmpty { state.seenEvents = eventKeys }
            state.lastScan = started
            state.lastError = nil
            save()
        } catch {
            state.lastError = error.localizedDescription
            lastFound = 0
            save()
        }
    }

    /// The e-mail a suggestion is about when the AI gave no id: one whose subject or sender appears in its text.
    private static func mentioned(in text: String, mail: [String: MailMessage]) -> MailMessage? {
        let t = text.lowercased()
        let hits = mail.values.filter { m in
            let subject = m.subject.lowercased().trimmed
            return (subject.count >= 8 && t.contains(subject)) || (!m.senderDisplay.isEmpty && t.contains(m.senderDisplay.lowercased()))
        }
        return hits.count == 1 ? hits.first : nil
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

    private func apply(_ json: [String: Any], mail: [String: MailMessage], tasks: [TaskItem]) {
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

        // Titles the user has seen: handled suggestions, open and recently finished tasks, suggestions still waiting.
        let monthAgo = Calendar.current.date(byAdding: .day, value: -60, to: .now) ?? .now
        var known: [Set<String>] = handledTitles.map(Self.words)
        known += tasks.filter { !$0.isDone || $0.createdAt > monthAgo }.map { Self.words($0.title) }
        known += state.suggestions.map { Self.words($0.title) }
        let exact = Set(handledTitles + tasks.map { $0.title.lowercased().trimmed } + state.suggestions.map { $0.title.lowercased().trimmed })
        let dismissedEmails = Set(state.dismissedEmails)
        var fresh: [TaskSuggestion] = []
        for s in (json["suggestions"] as? [[String: Any]] ?? []).prefix(5) {
            guard let title = s.str("title")?.trimmed, !title.isEmpty, !exact.contains(title.lowercased()) else { continue }
            let words = Self.words(title)
            guard !known.contains(where: { Self.similar($0, words) }) else { continue }
            let m = s.str("email_id").flatMap { raw -> MailMessage? in
                let id = raw.lowercased().replacingOccurrences(of: "id", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "[] :#"))
                return mail[id] ?? mail["m" + id] ?? mail.values.first { $0.uid == raw }
            } ?? Self.mentioned(in: title + " " + (s.str("notes") ?? ""), mail: mail)
            if let uid = m?.uid, dismissedEmails.contains(uid) { continue }
            fresh.append(TaskSuggestion(title: title, notes: s.str("notes") ?? "", due: FlexibleDate.parse(s.str("due")),
                                        emailUID: m?.uid, emailSubject: m?.subject))
            known.append(words)
        }
        state.suggestions = Array((fresh + state.suggestions).prefix(15))
        lastFound = fresh.count
        if !fresh.isEmpty, settings.data.memoryNotify {
            NotificationService.shared.postSuggestions(fresh.map(\.title))
        }
    }
}

extension MemoryService {
    /// Restore from a backup: adds what the backup has and this device does not; nothing here is removed.
    func merge(_ other: MemoryState) {
        let items = Set(state.items.map(\.id))
        state.items += other.items.filter { !items.contains($0.id) }
        let suggestions = Set(state.suggestions.map(\.id))
        state.suggestions += other.suggestions.filter { !suggestions.contains($0.id) }
        state.handled += other.handled.filter { !state.handled.contains($0) }
        state.dismissedEmails += other.dismissedEmails.filter { !state.dismissedEmails.contains($0) }
        save()
    }

    /// The memory as another device left it (iCloud sync, when nothing changed here meanwhile).
    func replace(_ other: MemoryState) {
        var s = other
        s.lastError = state.lastError
        state = s
        save()
    }
}
