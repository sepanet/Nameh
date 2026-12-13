import SwiftUI
import SwiftData
import EventKit

/// Searches everything in the app at once, like Spotlight: e-mails, tasks, notes, report entries, calendar events,
/// contacts and assistant chats. Each kind is looked up with a small limit, so a search stays quick however much
/// is stored; e-mail bodies are not read (subject, sender and preview are).
@MainActor @Observable
final class UniversalSearch {
    static let shared = UniversalSearch()

    enum Kind: String, CaseIterable, Identifiable {
        case mail, contact, task, event, note, report, chat
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .mail: "Mail"
            case .contact: "Contacts"
            case .task: "Tasks"
            case .event: "Calendar"
            case .note: "Notes"
            case .report: "Reports"
            case .chat: "Assistant"
            }
        }

        var icon: String {
            switch self {
            case .mail: "envelope"
            case .contact: "person.crop.circle"
            case .task: "checklist"
            case .event: "calendar"
            case .note: "note.text"
            case .report: "chart.pie"
            case .chat: "sparkles"
            }
        }

        /// How many of each kind are shown.
        var limit: Int {
            switch self {
            case .mail: 12
            case .contact, .task, .event: 8
            case .note, .report, .chat: 6
            }
        }
    }

    enum Target: Hashable {
        case mail(uid: String, subject: String)
        case contact(email: String)
        case task(UUID)
        case event(Date)
        case note(UUID)
        case report(UUID)
        case chat(UUID)
    }

    struct Hit: Identifiable, Hashable {
        var id: String
        var kind: Kind
        var title: String
        var detail: String
        var date: Date?
        var target: Target
    }

    /// Text to start the iPhone's search sheet with (from the mail search).
    @ObservationIgnored static var pendingText = ""

    /// The text the results belong to.
    private(set) var query = ""
    private(set) var hits: [Kind: [Hit]] = [:]
    private(set) var searching = false

    var isEmpty: Bool { hits.values.allSatisfy(\.isEmpty) }
    var total: Int { hits.values.reduce(0) { $0 + $1.count } }
    /// The first thing found, in the order the results are shown (Return opens it).
    var firstHit: Hit? { Kind.allCases.lazy.compactMap { self.hits[$0]?.first }.first }
    /// Everything found, in the order the results are shown (for the arrow keys).
    var ordered: [Hit] { Kind.allCases.flatMap { self.hits[$0] ?? [] } }

    /// Calendar events are read once and kept for a few minutes (a search types several letters in a row).
    @ObservationIgnored private var eventCache: (time: Date, events: [EKEvent])?

    static func consumePending() -> String {
        let text = pendingText
        pendingText = ""
        return text
    }

    func clear() {
        query = ""
        hits = [:]
        searching = false
    }

    /// Runs a search; call it from a task that is cancelled when the text changes (the caller waits a moment first).
    func run(_ text: String, context: ModelContext, calendar: CalendarService) async {
        let q = text.trimmed
        guard q.count >= 2 else { clear(); query = q; return }
        query = q
        searching = true
        defer { if query == q { searching = false } }
        var found: [Kind: [Hit]] = [:]

        found[.mail] = mail(q, context: context)
        found[.task] = tasks(q, context: context)
        found[.note] = notes(q, context: context)
        found[.report] = reports(q, context: context)
        found[.chat] = chats(q)
        found[.contact] = contacts(q, context: context)
        found[.event] = localEvents(q, calendar: calendar)
        guard !Task.isCancelled, query == q else { return }
        hits = found

        // Calendars added in Nameh (CalDAV) come from their servers: they join a moment later.
        if DavStore.shared.hasCalendars {
            let dav = await davEvents(q)
            guard !Task.isCancelled, query == q, !dav.isEmpty else { return }
            let merged = ((hits[.event] ?? []) + dav)
            hits[.event] = Array(Self.nearestFirst(merged).prefix(Kind.event.limit))
        }
    }

    // MARK: Kinds

    private func mail(_ q: String, context: ModelContext) -> [Hit] {
        var d = FetchDescriptor<MailMessage>(predicate: #Predicate { m in
            m.subject.localizedStandardContains(q) || m.fromName.localizedStandardContains(q)
                || m.fromAddress.localizedStandardContains(q) || m.preview.localizedStandardContains(q)
        }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 60
        d.propertiesToFetch = [\.uid, \.accountID, \.mailbox, \.mailboxRole, \.fromAddress, \.fromName, \.subject, \.preview,
                               \.date, \.messageIDHeader]
        let settings = SettingsStore.shared
        let list = ((try? context.fetch(d)) ?? []).filter { $0.isLive && !settings.isHidden($0) }
        return MessageListView.oneCopyEach(list).prefix(Kind.mail.limit).map { m in
            Hit(id: "mail:" + m.uid, kind: .mail,
                title: m.subject.isEmpty ? String(localized: "(no subject)") : m.subject,
                detail: m.senderDisplay, date: m.date, target: .mail(uid: m.uid, subject: m.subject))
        }
    }

    private func tasks(_ q: String, context: ModelContext) -> [Hit] {
        var d = FetchDescriptor<TaskItem>(predicate: #Predicate { t in
            t.deletedAt == nil && (t.title.localizedStandardContains(q) || t.notes.localizedStandardContains(q))
        }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        d.fetchLimit = 40
        let list = (try? context.fetch(d)) ?? []
        // Open tasks first.
        let ordered = list.filter { !$0.isDone } + list.filter(\.isDone)
        return ordered.prefix(Kind.task.limit).map { t in
            Hit(id: "task:" + t.id.uuidString, kind: .task, title: t.title,
                detail: t.isDone ? String(localized: "Done") : Self.firstLine(t.notes),
                date: t.dueDate, target: .task(t.id))
        }
    }

    private func notes(_ q: String, context: ModelContext) -> [Hit] {
        var d = FetchDescriptor<Note>(predicate: #Predicate { n in
            n.deletedAt == nil && (n.title.localizedStandardContains(q) || n.plainText.localizedStandardContains(q))
        }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        d.fetchLimit = Kind.note.limit
        return ((try? context.fetch(d)) ?? []).map { n in
            Hit(id: "note:" + n.id.uuidString, kind: .note, title: n.displayTitle,
                detail: Self.snippet(n.plainText, around: q), date: n.updatedAt, target: .note(n.id))
        }
    }

    private func reports(_ q: String, context: ModelContext) -> [Hit] {
        var d = FetchDescriptor<JournalEntry>(predicate: #Predicate { e in
            e.title.localizedStandardContains(q) || e.note.localizedStandardContains(q)
        }, sortBy: [SortDescriptor(\.start, order: .reverse)])
        d.fetchLimit = Kind.report.limit
        return ((try? context.fetch(d)) ?? []).map { e in
            Hit(id: "report:" + e.id.uuidString, kind: .report, title: e.title.isEmpty ? Self.firstLine(e.note) : e.title,
                detail: Self.snippet(e.note, around: q), date: e.start, target: .report(e.id))
        }
    }

    private func chats(_ q: String) -> [Hit] {
        let found = ChatArchive.shared.chats.filter { chat in
            chat.title.localizedStandardContains(q) || chat.entries.contains { $0.text.localizedStandardContains(q) }
        }
        return found.prefix(Kind.chat.limit).map { chat in
            let line = chat.entries.first { $0.text.localizedStandardContains(q) }?.text ?? ""
            return Hit(id: "chat:" + chat.id.uuidString, kind: .chat, title: chat.title,
                       detail: Self.snippet(line, around: q), date: chat.updated, target: .chat(chat.id))
        }
    }

    private func contacts(_ q: String, context: ModelContext) -> [Hit] {
        let book = ContactBook.shared
        book.loadIfNeeded(context: context)
        return book.search(q, limit: Kind.contact.limit).map { e in
            Hit(id: "contact:" + e.id, kind: .contact, title: e.name.isEmpty ? e.email : e.name,
                detail: e.name.isEmpty ? "" : e.email, date: nil, target: .contact(email: e.email))
        }
    }

    private func localEvents(_ q: String, calendar: CalendarService) -> [Hit] {
        guard calendar.eventsAccess else { return [] }
        let events: [EKEvent]
        if let cache = eventCache, Date.now.timeIntervalSince(cache.time) < 300 {
            events = cache.events
        } else {
            let now = Date.now
            // A year back and a year ahead.
            let list = calendar.events(from: now.addingTimeInterval(-365 * 86_400), to: now.addingTimeInterval(365 * 86_400))
            eventCache = (.now, list)
            events = list
        }
        let hidden = Set(SettingsStore.shared.data.hiddenCalendars)
        let matching = events.filter { e in
            !hidden.contains(e.calendar?.calendarIdentifier ?? "")
                && ((e.title ?? "").localizedStandardContains(q) || (e.location ?? "").localizedStandardContains(q)
                    || (e.notes ?? "").localizedStandardContains(q))
        }
        let hits = matching.map { e in
            Hit(id: "event:" + (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)", kind: .event,
                title: e.title ?? "", detail: [e.location, e.calendar?.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                date: e.startDate, target: .event(e.startDate))
        }
        return Array(Self.nearestFirst(hits).prefix(Kind.event.limit))
    }

    private func davEvents(_ q: String) async -> [Hit] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        guard let from = cal.date(byAdding: .day, value: -180, to: today),
              let to = cal.date(byAdding: .day, value: 365, to: today) else { return [] }
        let hidden = Set(SettingsStore.shared.data.hiddenCalendars)
        let events = await DavStore.shared.events(from: from, to: to)
        return events.filter { e in
            !hidden.contains(DavCalendarKey.key(e))
                && (e.title.localizedStandardContains(q) || (e.location ?? "").localizedStandardContains(q)
                    || (e.notes ?? "").localizedStandardContains(q))
        }.map { e in
            Hit(id: "dav:" + e.id, kind: .event, title: e.title,
                detail: [e.location, e.calendarName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                date: e.start, target: .event(e.start))
        }
    }

    // MARK: Helpers

    /// Coming events first (soonest first), then past ones (latest first).
    private static func nearestFirst(_ hits: [Hit]) -> [Hit] {
        let now = Date.now
        let coming = hits.filter { ($0.date ?? now) >= now }.sorted { ($0.date ?? now) < ($1.date ?? now) }
        let past = hits.filter { ($0.date ?? now) < now }.sorted { ($0.date ?? now) > ($1.date ?? now) }
        return coming + past
    }

    private static func firstLine(_ text: String) -> String {
        text.trimmed.components(separatedBy: "\n").first.map { String($0.prefix(120)) } ?? ""
    }

    /// A short piece of the text around the first match.
    static func snippet(_ text: String, around q: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmed
        guard let r = flat.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return String(flat.prefix(120)) }
        let start = flat.index(r.lowerBound, offsetBy: -40, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(r.upperBound, offsetBy: 80, limitedBy: flat.endIndex) ?? flat.endIndex
        return (start > flat.startIndex ? "…" : "") + String(flat[start..<end]) + (end < flat.endIndex ? "…" : "")
    }

    // MARK: Opening

    /// Goes to what was found: the e-mail, task, note, entry, day or chat.
    static func open(_ hit: Hit) {
        let router = NotificationRouter.shared
        switch hit.target {
        case .mail(let uid, let subject):
            if let url = URL(string: DeepLink.mail(uid, subject: subject)) { router.open(url) }
        case .contact(let email):
            router.mailSearch = "from:" + email
            router.keepMailbox = true
            router.tab = .mail
        case .task(let id):
            if let url = URL(string: DeepLink.task(id)) { router.open(url) }
        case .note(let id):
            if let url = URL(string: DeepLink.note(id)) { router.open(url) }
        case .event(let date):
            if let url = URL(string: DeepLink.calendar(date)) { router.open(url) }
        case .report(let id):
            router.reportEntryID = id
            router.tabSection = "reports"
            router.tab = .tasks
        case .chat(let id):
            router.assistantChatID = id
            router.tab = .assistant
        }
    }
}

/// The key a CalDAV calendar is hidden under ("dav:" account id and calendar name).
enum DavCalendarKey {
    static func key(_ e: DavEvent) -> String { "dav:\(e.accountID.uuidString)|\(e.calendarName)" }
    static func key(account: UUID, name: String) -> String { "dav:\(account.uuidString)|\(name)" }
}

// MARK: - Results

/// What a search over everything found, grouped by kind. Used in the Mac's search panel and the iPhone's search sheet.
struct UniversalSearchResults: View {
    /// The hit the arrow keys are on (Mac).
    var highlighted: String? = nil
    var onOpen: (UniversalSearch.Hit) -> Void
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    private var search: UniversalSearch { .shared }

    var body: some View {
        ScrollViewReader { proxy in
            results
                .onChange(of: highlighted) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
        }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2, pinnedViews: []) {
                if search.query.count < 2 {
                    hint(Text("Type at least two letters. Nameh looks through e-mails, contacts, tasks, calendars, notes, reports and assistant chats."))
                } else if search.isEmpty {
                    if search.searching {
                        HStack { Spacer(); ProgressView(); Spacer() }.padding(24)
                    } else {
                        hint(Text("Nothing found for “\(search.query)”."))
                    }
                } else {
                    ForEach(UniversalSearch.Kind.allCases) { kind in
                        if let list = search.hits[kind], !list.isEmpty {
                            Label(kind.title, systemImage: kind.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                                .padding(.horizontal, 14)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                            ForEach(list) { hit in
                                UniversalSearchRow(hit: hit, marked: hit.id == highlighted) { onOpen(hit) }
                                    .id(hit.id)
                            }
                        }
                    }
                    if search.searching {
                        HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.padding(10)
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func hint(_ text: Text) -> some View {
        text
            .font(.subheadline)
            .foregroundStyle(theme.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
    }
}

private struct UniversalSearchRow: View {
    let hit: UniversalSearch.Hit
    var marked = false
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if hit.kind == .contact || hit.kind == .mail {
                        Avatar(name: hit.kind == .mail ? hit.detail : hit.title,
                               email: hit.kind == .contact ? (hit.detail.isEmpty ? hit.title : hit.detail) : "", size: 28)
                    } else {
                        Image(systemName: hit.kind.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 28, height: 28)
                            .background(theme.accent.opacity(0.12), in: Circle())
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    BidiText(hit.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if !hit.detail.isEmpty {
                        BidiText(hit.detail)
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let date = hit.date {
                    Text(settings.listDate(date))
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.accent.opacity(marked ? 0.18 : (hovering ? 0.12 : 0)))
                    .padding(.horizontal, 6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// iPhone and iPad: the search over everything in a sheet.
struct UniversalSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendar
    @Environment(\.theme) private var theme
    @State private var text: String
    @FocusState private var focused: Bool

    init(text: String = "") { _text = State(initialValue: text) }

    var body: some View {
        NavigationStack {
            UniversalSearchResults { hit in
                dismiss()
                // After the sheet has gone, so the module can open what was found.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { UniversalSearch.open(hit) }
            }
            .background(theme.background.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.secondaryText)
                    TextField("Search everything", text: $text)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryText) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Clear"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(theme.background)
            }
            .navigationTitle("Search everything")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: text) {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await UniversalSearch.shared.run(text, context: context, calendar: calendar)
            }
            .onAppear { focused = true }
        }
    }
}
