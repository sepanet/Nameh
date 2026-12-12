import SwiftUI
import SwiftData

struct MailRootView: View {
    @Environment(MailStore.self) private var mail
    @Environment(\.modelContext) private var modelContext
    @State private var selectedMessage: MailMessage?
    @State private var compactColumn: NavigationSplitViewColumn = .content
    @State private var search = ""
    @State private var composing: ComposeContext?
    @Environment(\.theme) private var theme
    @AppStorage("search.history") private var historyRaw = ""

    /// The last ten searches, newest first.
    private var history: [String] {
        get { historyRaw.isEmpty ? [] : historyRaw.components(separatedBy: "\u{1F}") }
        nonmutating set { historyRaw = newValue.prefix(10).joined(separator: "\u{1F}") }
    }

    private func remember(_ term: String) {
        let t = term.trimmed
        guard !t.isEmpty else { return }
        history = [t] + history.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
    }

    var body: some View {
        @Bindable var mail = mail
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            MailboxSidebar(selection: $mail.selection)
                .macColumnWidth(min: 200, ideal: 240, max: 340)
        } content: {
            MessageListView(selection: mail.selection ?? .allInboxes, selectedMessage: $selectedMessage, search: search)
                // Mac: the search field stays in sight, as in desktop mail programs.
                .searchable(text: $search,
                            placement: Platform.isMac ? SearchFieldPlacement.navigationBarDrawer(displayMode: .always)
                                                      : SearchFieldPlacement.automatic,
                            prompt: Text("Search mail"))
                .searchSuggestions {
                    if search.isEmpty && !history.isEmpty {
                        Section {
                            ForEach(history, id: \.self) { term in
                                HStack {
                                    Label { Text(verbatim: term) } icon: { Image(systemName: "clock.arrow.circlepath") }
                                        .foregroundStyle(theme.text)
                                    Spacer()
                                    Button {
                                        withAnimation { history = history.filter { $0 != term } }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryText)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(Text("Remove from history"))
                                }
                                .searchCompletion(term)
                            }
                            Button(role: .destructive) { withAnimation { history = [] } } label: {
                                Text("Clear search history").font(.footnote)
                            }
                        } header: {
                            Text("Recent searches")
                        }
                    }
                }
                .macColumnWidth(min: 280, ideal: 380, max: 640)
                .onSubmit(of: .search) { remember(search) }
                .onChange(of: selectedMessage) { _, new in if new != nil, !search.trimmed.isEmpty { remember(search) } }
                .toolbar {
                    // On a Mac "New message" sits in the window toolbar.
                    if !Platform.isMac {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button { composing = ComposeContext() } label: { Label("New message", systemImage: "square.and.pencil") }
                            Button { composing = ComposeContext(startWithAI: true) } label: { Label("New with AI", systemImage: "sparkles") }
                        } label: {
                            Image(systemName: "square.and.pencil")
                        } primaryAction: {
                            composing = ComposeContext()
                        }
                        .accessibilityLabel(Text("New message"))
                        .accessibilityHint(Text("Long-press for a new message written with AI"))
                    }
                    }
                }
        } detail: {
            if let message = selectedMessage, message.isLive {
                MessageDetailView(message: message, onClose: { selectedMessage = nil },
                                  neighbor: { step in neighbor(of: message, step: step) },
                                  canStep: { step in
                                      guard let i = mail.listOrder.firstIndex(of: message.uid) else { return false }
                                      return mail.listOrder.indices.contains(i + step)
                                  },
                                  onNavigate: { selectedMessage = $0 })
                    .id(message.uid)
            } else {
                ContentUnavailableView("No message selected", systemImage: "envelope.open")
            }
        }
        .composer(item: $composing)
        .onChange(of: NotificationRouter.shared.messageUID, initial: true) { _, _ in openRoutedMessage() }
        .onAppCommand(pending: [.newMessage, .newMessageAI, .refresh]) { command in
            switch command {
            // The Mac opens each message in its own window, so several can be open at once.
            case .newMessage: if Platform.isMac || CommandCenter.shared.openComposers == 0 { composing = ComposeContext() }
            case .newMessageAI:
                if Platform.isMac || CommandCenter.shared.openComposers == 0 { composing = ComposeContext(startWithAI: true) }
            case .refresh: Task { await mail.refreshAll() }
            default: break
            }
        }
    }

    /// The message before (-1) or after (+1) this one in the list on screen.
    private func neighbor(of message: MailMessage, step: Int) -> MailMessage? {
        let order = mail.listOrder
        guard let i = order.firstIndex(of: message.uid), order.indices.contains(i + step) else { return nil }
        let uid = order[i + step]
        return try? modelContext.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == uid })).first
    }

    /// Opens the e-mail a notification, task or assistant link points to.
    private func openRoutedMessage() {
        let router = NotificationRouter.shared
        guard let uid = router.messageUID else { return }
        router.messageUID = nil
        let subject = router.messageSubject
        router.messageSubject = nil
        var found = try? modelContext.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == uid })).first
        // A moved e-mail gets a new id on the server: look for it by subject instead.
        if found == nil, let subject, !subject.isEmpty {
            var d = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.subject == subject }, sortBy: [SortDescriptor(\.date, order: .reverse)])
            d.fetchLimit = 1
            found = try? modelContext.fetch(d).first
        }
        guard let found else { return }
        // Show the folder that holds the e-mail, so the list and the open e-mail match.
        if found.mailboxRole != MailboxRole.inbox.rawValue {
            mail.selection = .mailbox(account: found.accountID, id: found.mailbox,
                                      role: MailboxRole(rawValue: found.mailboxRole) ?? .other)
        }
        // Wait for the tab switch and the list to settle, then open it.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            selectedMessage = found
            compactColumn = .detail
        }
    }
}

// MARK: - Sidebar

struct MailboxSidebar: View {
    @Binding var selection: MailboxSelection?
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @State private var addingAccount = false
    @AppStorage("sidebar.toggledSections") private var toggledSections = ""
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("All Inboxes", systemImage: "tray.2").tag(MailboxSelection.allInboxes)
                Label("Flagged", systemImage: "flag").tag(MailboxSelection.flagged)
            }
            .listRowBackground(theme.surface)

            if !settings.data.mailTags.isEmpty && settings.data.showTagsInSidebar {
                Section(isExpanded: expansion("tags", Self.tagsSectionID, default: true)) {
                    ForEach(settings.data.mailTags) { tag in
                        Label { Text(verbatim: tag.name) } icon: { Image(systemName: "tag.fill").foregroundStyle(tag.color) }
                            .tag(MailboxSelection.tag(tag.id))
                    }
                } header: {
                    Text("Tags")
                }
                .listRowBackground(theme.surface)
            }

            ForEach(accounts) { account in
                let boxes = mail.mailboxes[account.id] ?? []
                let main = boxes.filter { $0.role != .other }
                let others = boxes.filter { $0.role == .other }
                Section(isExpanded: expansion("account", account.id, default: true)) {
                    if boxes.isEmpty {
                        HStack {
                            if mail.syncing.contains(account.id) {
                                ProgressView()
                            } else {
                                Button { Task { await mail.refresh(accountID: account.id) } } label: {
                                    Label("Load folders", systemImage: "arrow.clockwise")
                                }
                            }
                        }
                        .task { if !mail.syncing.contains(account.id) { await mail.refresh(accountID: account.id) } }
                    }
                    ForEach(main) { box in row(box, account: account) }
                    if !others.isEmpty {
                        DisclosureGroup(isExpanded: expansion("folders", account.id, default: false)) {
                            ForEach(others) { box in row(box, account: account) }
                        } label: {
                            Label {
                                Text("Folders") + Text(verbatim: " (\(others.count))").foregroundStyle(theme.secondaryText)
                            } icon: { Image(systemName: "folder") }
                        }
                    }
                    if let error = mail.errors[account.id] {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    let hidden = settings.isHidden(account: account.id)
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: account.colorHex)).frame(width: 8, height: 8)
                        Text(account.displayName.isEmpty ? account.email : account.displayName)
                            .strikethrough(hidden)
                        if mail.syncing.contains(account.id) { ProgressView().controlSize(.mini) }
                        Spacer()
                        Button {
                            withAnimation { settings.setHidden(account: account.id, !hidden) }
                            if hidden { Task { await mail.refresh(accountID: account.id) } }
                        } label: {
                            Image(systemName: hidden ? "eye.slash" : "eye")
                                .foregroundStyle(hidden ? Color.orange : theme.secondaryText)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(hidden ? Text("Show this account") : Text("Hide this account"))
                    }
                    .opacity(hidden ? 0.6 : 1)
                }
                .listRowBackground(theme.surface)
            }

            if accounts.isEmpty {
                Button { addingAccount = true } label: {
                    Label("Add account", systemImage: "plus.circle.fill")
                }
                .listRowBackground(theme.surface)
            }
        }
        .listStyle(.sidebar)
        .themedList(theme)
        .navigationTitle("Mailboxes")
        .toolbar {
            Button { addingAccount = true } label: { Image(systemName: "person.crop.circle.badge.plus") }
                .accessibilityLabel(Text("Add account"))
        }
        .refreshable { await mail.refreshAll() }
        .sheet(isPresented: $addingAccount) {
            AccountSetupView().environment(\.theme, theme).environment(mail).environment(settings)
        }
    }

    private func row(_ box: RemoteMailbox, account: MailAccount) -> some View {
        let hidden = settings.isHidden(account: account.id, mailbox: box.id)
        return HStack {
            Label { box.title } icon: { Image(systemName: box.role.symbol) }
                .padding(.leading, CGFloat(min(box.depth, 4)) * 18)
                .opacity(hidden ? 0.45 : 1)
            Spacer()
            if hidden && !settings.isHidden(account: account.id) {
                Image(systemName: "eye.slash").font(.caption).foregroundStyle(.orange)
            }
            if box.unread > 0 {
                Text(box.unread, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .tag(MailboxSelection.mailbox(account: account.id, id: box.id, role: box.role))
        .contextMenu {
            if !settings.isHidden(account: account.id) {
                Button {
                    settings.setHidden(account: account.id, mailbox: box.id, !hidden)
                } label: {
                    hidden ? Label("Show in search and assistant", systemImage: "eye")
                           : Label("Hide from search and assistant", systemImage: "eye.slash")
                }
            }
        }
    }

    private static let tagsSectionID = UUID(uuidString: "00000000-0000-0000-0000-000000007A65")!

    /// Open/closed state of account sections and folder groups, remembered between launches.
    private func expansion(_ kind: String, _ id: UUID, default open: Bool) -> Binding<Bool> {
        let key = "\(kind):\(id.uuidString)"
        return Binding {
            let flipped = toggledSections.split(separator: ",").contains { $0 == key }
            return flipped ? !open : open
        } set: { newValue in
            var set = Set(toggledSections.split(separator: ",").map(String.init))
            if newValue == open { set.remove(key) } else { set.insert(key) }
            toggledSections = set.sorted().joined(separator: ",")
        }
    }
}

// MARK: - Message list

struct MessageListView: View {
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @Query private var messages: [MailMessage]
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Binding var selectedMessage: MailMessage?
    let selection: MailboxSelection
    let search: String
    @State private var senderQuery: SenderQuery?
    @State private var selecting = false
    @State private var picked: Set<MailMessage> = []
    @State private var moving: [MailMessage]?
    @State private var advanced = MailFilter()
    @State private var showFilter = false
    @State private var filterLoading = false
    /// The wizard for the first account, from the empty list.
    @State private var addingAccount = false

    init(selection: MailboxSelection, selectedMessage: Binding<MailMessage?>, search: String) {
        self.selection = selection
        self._selectedMessage = selectedMessage
        self.search = search
        let predicate: Predicate<MailMessage>
        switch selection {
        case .allInboxes:
            predicate = #Predicate { $0.mailboxRole == "inbox" }
        case .flagged:
            predicate = #Predicate { $0.isFlagged == true }
        case .mailbox(let accountID, let id, _):
            predicate = #Predicate { $0.accountID == accountID && $0.mailbox == id }
        case .tag:
            // Tags are a list; SwiftData cannot search inside it, so the filtering happens below.
            predicate = #Predicate { !$0.tags.isEmpty }
        }
        // The list needs only these: the bodies (often large HTML) load when an e-mail is opened,
        // so refreshing the list stays fast however much mail is stored. To and Cc come along (they are small):
        // the Mac shows them as soon as an e-mail opens, and lists of text are not read in later on their own.
        var descriptor = FetchDescriptor<MailMessage>(predicate: predicate, sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.propertiesToFetch = [\.uid, \.accountID, \.remoteID, \.mailbox, \.mailboxRole, \.fromAddress, \.fromName,
                                        \.toAddresses, \.ccAddresses,
                                        \.subject, \.preview, \.hasAttachments, \.date, \.isRead, \.isFlagged, \.tags,
                                        \.translatedText, \.messageIDHeader]
        _messages = Query(descriptor)
    }

    private var filtered: [MailMessage] {
        let q = search.trimmed.persianNormalized
        // Hidden accounts/folders stay out of combined views and search; opening the folder itself still shows it.
        var base: [MailMessage]
        let hiddenAccounts = Set(settings.data.hiddenAccounts)
        let hiddenBoxes = Set(settings.data.hiddenMailboxes)
        if case .mailbox(let a, let id, _) = selection, settings.isHidden(account: a, mailbox: id) {
            base = messages
        } else if hiddenAccounts.isEmpty && hiddenBoxes.isEmpty {
            base = messages
        } else {
            base = messages.filter { m in
                !hiddenAccounts.contains(m.accountID)
                    && (hiddenBoxes.isEmpty || !hiddenBoxes.contains("\(m.accountID.uuidString)|\(m.mailbox)"))
            }
        }
        base = base.filter(\.isLive)
        let undoable = mail.hiddenUIDs
        if !undoable.isEmpty { base = base.filter { !undoable.contains($0.uid) } }
        if case .tag(let id) = selection {
            guard let tag = settings.data.mailTags.first(where: { $0.id == id }) else { return [] }
            return base.filter { m in m.tags.contains { tag.matches($0) } }.filter { m in
                q.isEmpty || [m.subject, m.senderDisplay, m.fromAddress, m.preview].contains { $0.persianNormalized.localizedCaseInsensitiveContains(q) }
            }
        }
        guard !q.isEmpty else { return base }
        return base.filter { m in
            [m.subject, m.senderDisplay, m.fromAddress, m.preview].contains { $0.persianNormalized.localizedCaseInsensitiveContains(q) }
        }
    }

    private var filterSummary: String {
        var parts: [String] = []
        if view.listFilter != .all { parts.append(view.listFilter.titleText) }
        if advanced.isActive { parts.append(advanced.summary(calendar: settings.calendar)) }
        return parts.joined(separator: " · ")
    }

    /// Fetches older pages until the filter's date range is covered, or enough e-mails match (at most 25 pages).
    private func loadForFilter() async {
        guard advanced.isActive else { return }
        filterLoading = true
        defer { filterLoading = false }
        // Senders are searched on the server directly.
        for sender in advanced.senders where sender.contains("@") {
            await mail.searchSender(sender)
        }
        let earliest = advanced.earliestDate(calendar: settings.calendar)
        var pages = 0
        while pages < 25, !Task.isCancelled, mail.canLoadOlder(selection) {
            if let earliest {
                if let oldest = messages.last?.date, oldest < earliest { break }
            } else if visible.count >= 40 {
                break
            }
            if mail.loadingOlder {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            await mail.loadOlder(selection)
            pages += 1
        }
    }

    private var accountColors: [UUID: Color] {
        Dictionary(accounts.map { ($0.id, Color(hex: $0.colorHex)) }, uniquingKeysWith: { a, _ in a })
    }

    private var title: Text {
        switch selection {
        case .allInboxes: Text("All Inboxes")
        case .flagged: Text("Flagged")
        case .tag(let id): Text(verbatim: settings.data.mailTags.first { $0.id == id }?.name ?? "")
        case .mailbox(let accountID, let id, _):
            mail.mailboxes[accountID]?.first { $0.id == id }?.title ?? Text(verbatim: id)
        }
    }

    // MARK: Views (filter, grouping, conversations)

    private var view: SettingsData { settings.data }

    private var visible: [MailMessage] {
        let cal = settings.calendar
        let useAdvanced = advanced.isActive
        let listFilter = view.listFilter
        if !useAdvanced && listFilter == .all { return filtered }
        return filtered.filter { m in
            if useAdvanced && !advanced.matches(m, calendar: cal) { return false }
            switch listFilter {
            case .all: return true
            case .unread: return !m.isRead
            case .flagged: return m.isFlagged
            case .withNotes: return !m.liveComments.isEmpty
            case .translated: return m.translatedText != nil
            }
        }
    }

    struct Conversation: Identifiable {
        var messages: [MailMessage]          // newest first
        var id: String { messages[0].uid }
        var latest: MailMessage { messages[0] }
    }

    struct MessageGroup: Identifiable {
        var id: String
        var title: String
        var threads: [Conversation]
    }

    private var groups: [MessageGroup] {
        let view = self.view
        // Conversations: same subject without Re:/AW:/Fwd: … prefixes.
        var threads: [Conversation] = []
        if view.listConversations {
            var index: [String: Int] = [:]
            for m in visible {
                let base = MessageListView.cachedThreadKey(m.subject)
                let key = base.isEmpty ? m.uid : "\(m.accountID)|" + base
                if let i = index[key] { threads[i].messages.append(m) } else { index[key] = threads.count; threads.append(Conversation(messages: [m])) }
            }
        } else {
            threads = visible.map { Conversation(messages: [$0]) }
        }

        switch view.listGroupBy {
        case .none:
            return [MessageGroup(id: "all", title: "", threads: threads)]
        case .sender:
            var order: [String] = []
            var map: [String: [Conversation]] = [:]
            for t in threads {
                let key = t.latest.senderDisplay
                if map[key] == nil { order.append(key) }
                map[key, default: []].append(t)
            }
            return order.map { MessageGroup(id: "s:" + $0, title: $0, threads: map[$0] ?? []) }
        case .date:
            var order: [String] = []
            var map: [String: [Conversation]] = [:]
            var buckets = DateBuckets(calendar: settings.calendar, locale: settings.locale)
            for t in threads {
                let key = buckets.title(for: t.latest.date)
                if map[key] == nil { order.append(key) }
                map[key, default: []].append(t)
            }
            return order.map { MessageGroup(id: "d:" + $0, title: $0, threads: map[$0] ?? []) }
        }
    }

    private static var threadKeys: [String: String] = [:]

    /// `threadKey` runs a regular expression; the list asks for the same subjects on every redraw.
    static func cachedThreadKey(_ subject: String) -> String {
        if let key = threadKeys[subject] { return key }
        let key = threadKey(subject)
        if threadKeys.count > 5000 { threadKeys.removeAll() }
        threadKeys[subject] = key
        return key
    }

    /// "Today", "Yesterday", "This week", "Last week", then month and year; the boundaries are worked out once per list.
    struct DateBuckets {
        let cal: Calendar
        let today: DateInterval?
        let yesterday: DateInterval?
        let thisWeek: DateInterval?
        let lastWeek: DateInterval?
        let monthStyle: Date.FormatStyle
        let names: (today: String, yesterday: String, thisWeek: String, lastWeek: String)
        var months: [Int: String] = [:]

        init(calendar cal: Calendar, locale: Locale) {
            self.cal = cal
            let now = Date.now
            today = cal.dateInterval(of: .day, for: now)
            yesterday = cal.date(byAdding: .day, value: -1, to: now).flatMap { cal.dateInterval(of: .day, for: $0) }
            thisWeek = cal.dateInterval(of: .weekOfYear, for: now)
            lastWeek = cal.date(byAdding: .weekOfYear, value: -1, to: now).flatMap { cal.dateInterval(of: .weekOfYear, for: $0) }
            monthStyle = Date.FormatStyle(locale: locale, calendar: cal).month(.wide).year()
            names = (String(localized: "Today"), String(localized: "Yesterday"), String(localized: "This week"), String(localized: "Last week"))
        }

        mutating func title(for date: Date) -> String {
            if today?.contains(date) == true { return names.today }
            if yesterday?.contains(date) == true { return names.yesterday }
            if thisWeek?.contains(date) == true { return names.thisWeek }
            if lastWeek?.contains(date) == true { return names.lastWeek }
            let parts = cal.dateComponents([.year, .month], from: date)
            let key = (parts.year ?? 0) * 100 + (parts.month ?? 0)
            if let name = months[key] { return name }
            let name = date.formatted(monthStyle)
            months[key] = name
            return name
        }
    }

    static func threadKey(_ subject: String) -> String {
        var s = subject.trimmed
        let prefix = #"^(re|aw|wg|fw|fwd|tr|rv|sv|vs|antw|ref|پاسخ|ارجاع|هدایت)\s*(\[\d+\])?\s*[:：]\s*"#
        while let r = s.range(of: prefix, options: [.regularExpression, .caseInsensitive]) { s.removeSubrange(r) }
        return s.persianNormalized.lowercased()
    }

    // MARK: Body

    @ViewBuilder
    private func listContent(_ groups: [MessageGroup]) -> some View {
            ForEach(groups) { group in
                Section {
                    ForEach(group.threads) { thread in
                        if thread.messages.count > 1 {
                            DisclosureGroup {
                                ForEach(thread.messages.dropFirst()) { row($0, inThread: true) }
                            } label: {
                                row(thread.latest, threadCount: thread.messages.count)
                            }
                            .listRowBackground(theme.surface)
                        } else {
                            row(thread.latest)
                        }
                    }
                } header: {
                    if !group.title.isEmpty {
                        Text(verbatim: group.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                    }
                }
            }
            if !messages.isEmpty, search.isEmpty, mail.canLoadOlder(selection) {
                HStack {
                    Spacer()
                    if mail.loadingOlder {
                        ProgressView()
                    } else {
                        Button { Task { await mail.loadOlder(selection) } } label: {
                            Label("Load older messages", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                    Spacer()
                }
                .padding(.vertical, 10)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                // Loads automatically when scrolled into view.
                .onAppear { Task { await mail.loadOlder(selection) } }
            }
        }

    var body: some View {
        // Filtering and grouping run once per redraw (they touch every e-mail in the folder).
        let groups = self.groups
        let isEmpty = groups.allSatisfy { $0.threads.isEmpty }
        ScrollViewReader { proxy in
            Group {
                if selecting {
                    List(selection: $picked) { listContent(groups) }
                        .environment(\.editMode, .constant(.active))
                } else {
                    List(selection: $selectedMessage) { listContent(groups) }
                }
            }
            #if NAMEH_DEMO
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.selectFirst)) { _ in
                selectedMessage = groups.first?.threads.first?.latest
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.selectSecond)) { _ in
                selectedMessage = groups.flatMap(\.threads).dropFirst().first?.latest
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.openWindow)) { _ in
                if let message = selectedMessage { openInWindow(message) }
            }
            .onChange(of: selectedMessage) { _, new in print("DEMO selected: \(new?.subject ?? "-")") }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.scrollList)) { _ in
                if let last = groups.last?.threads.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            #endif
        }
        .listStyle(.plain)
        .themedList(theme)
        .overlay {
            if isEmpty {
                if accounts.isEmpty {
                    ContentUnavailableView {
                        Label("Welcome to Nameh", systemImage: "envelope.badge.person.crop")
                    } description: {
                        Text("Add an e-mail account to get started.")
                    } actions: {
                        Button {
                            addingAccount = true
                        } label: {
                            Label("Add an e-mail account", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if view.listFilter != .all || advanced.isActive {
                    ContentUnavailableView("No messages", systemImage: view.listFilter.icon,
                                           description: Text("Nothing matches this filter."))
                } else {
                    ContentUnavailableView("No messages", systemImage: "tray")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if advanced.isActive || view.listFilter != .all {
                MailFilterBar(summary: filterSummary, loading: filterLoading,
                              onEdit: { showFilter = true },
                              onClear: { advanced = MailFilter(); settings.data.listFilter = .all })
            }
        }
        .sheet(isPresented: $showFilter) {
            MailFilterSheet(filter: $advanced, messages: filtered, calendar: settings.calendar)
                .environment(\.theme, theme)
                .environment(mail)
                .environment(settings)
        }
        // Like search: when the filter finds little, older mail is fetched from the server.
        .task(id: advanced) { await loadForFilter() }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                viewMenu
                Button { showFilter = true } label: {
                    Image(systemName: advanced.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(Text("Filter"))
                Button { withAnimation { selecting.toggle(); picked = [] } } label: {
                    if selecting { Text("Done").bold() } else { Image(systemName: "checkmark.circle") }
                }
                .accessibilityLabel(selecting ? Text("Done") : Text("Select"))
            }
        }
        .safeAreaInset(edge: .bottom) { if selecting { bulkBar } }
        .sheet(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
            MoveToFolderSheet(messages: moving ?? []) { picked = []; selecting = false }
                .environment(\.theme, theme)
                .environment(mail)
                .environment(settings)
        }
        .onChange(of: selection) { selecting = false; picked = [] }
        .refreshable { await mail.refreshCurrent() }
        .task(id: selection) { await mail.selectionChanged(selection) }
        // The order on screen, for "previous / next e-mail" in the message view.
        .onChange(of: groups.flatMap { $0.threads.flatMap { $0.messages.map(\.uid) } }, initial: true) { _, order in
            mail.listOrder = order
        }
        .sheet(item: $senderQuery) {
            SenderMessagesView(query: $0).environment(\.theme, theme).environment(mail).environment(settings)
        }
        .sheet(isPresented: $addingAccount) {
            AccountSetupView().environment(\.theme, theme).appObjects()
        }
    }

    private var bulkBar: some View {
        let items = Array(picked).filter(\.isLive)
        let allRead = !items.isEmpty && items.allSatisfy(\.isRead)
        return VStack(spacing: 6) {
            HStack {
                Button(picked.count == visible.count ? "Deselect all" : "Select all") {
                    picked = picked.count == visible.count ? [] : Set(visible)
                }
                Spacer()
                Text("\(picked.count) selected").font(.subheadline).foregroundStyle(theme.secondaryText)
            }
            .font(.subheadline)
            HStack {
                bulkButton(allRead ? "envelope.badge" : "envelope.open", allRead ? "Mark as unread" : "Mark as read") {
                    for m in items { mail.setRead(m, !allRead) }
                }
                Spacer()
                bulkButton("flag", "Flag") {
                    let flag = !items.allSatisfy(\.isFlagged)
                    for m in items where m.isFlagged != flag { mail.toggleFlag(m) }
                }
                Spacer()
                bulkButton("folder", "Move to…") { moving = items }
                Spacer()
                if !settings.data.mailTags.isEmpty {
                    Menu { TagMenuItems(messages: items) } label: {
                        Label { Text("Tags") } icon: { Image(systemName: "tag").font(.system(size: 20)) }
                            .labelStyle(.detailStacked)
                    }
                    .accessibilityLabel(Text("Tags"))
                    Spacer()
                }
                bulkButton("archivebox", "Archive") { mail.archive(items); done() }
                Spacer()
                bulkButton("trash", "Delete", role: .destructive) {
                    if let s = selectedMessage, picked.contains(s) { selectedMessage = nil }
                    mail.delete(items)
                    done()
                }
            }
            .disabled(items.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func done() { picked = []; selecting = false }

    private func bulkButton(_ icon: String, _ label: LocalizedStringKey, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label { Text(label) } icon: { Image(systemName: icon).font(.system(size: 20)) }
                .labelStyle(.detailStacked)
                .frame(minWidth: 52, minHeight: 34)
                .accessibilityLabel(Text(label))
        }
        .buttonStyle(.borderless)
        .tint(role == .destructive ? .red : theme.accent)
    }

    private var viewMenu: some View {
        @Bindable var s = settings
        return Menu {
            Picker(selection: $s.data.listFilter) {
                ForEach(ListFilter.allCases) { f in Label(f.title, systemImage: f.icon).tag(f) }
            } label: { Label("Show", systemImage: "line.3.horizontal.decrease") }
            .pickerStyle(.menu)
            Picker(selection: $s.data.listGroupBy) {
                ForEach(ListGrouping.allCases) { Text($0.title).tag($0) }
            } label: { Label("Arrange by", systemImage: "square.stack.3d.up") }
            .pickerStyle(.menu)
            Toggle(isOn: $s.data.listConversations) { Label("Show as conversations", systemImage: "bubble.left.and.bubble.right") }
            Picker(selection: $s.data.listPreviewLines) {
                Text("No preview").tag(0)
                Text("1 line").tag(1)
                Text("2 lines").tag(2)
                Text("3 lines").tag(3)
            } label: { Label("Preview", systemImage: "text.alignleft") }
            .pickerStyle(.menu)
            Divider()
            Button {
                let d = SettingsData()
                withAnimation {
                    s.data.listFilter = d.listFilter
                    s.data.listGroupBy = d.listGroupBy
                    s.data.listConversations = d.listConversations
                    s.data.listPreviewLines = d.listPreviewLines
                    advanced = MailFilter()
                }
            } label: { Label("Default view", systemImage: "arrow.counterclockwise") }
        } label: {
            Image(systemName: "rectangle.grid.1x2")
        }
        .accessibilityLabel(Text("View options"))
    }

    /// Mac: the e-mail in a window of its own.
    private func openInWindow(_ message: MailMessage) {
        guard message.isLive else { return }
        openWindow(id: MessageWindow.sceneID, value: message.uid)
    }

    private func row(_ message: MailMessage, threadCount: Int = 1, inThread: Bool = false) -> some View {
        MessageRow(message: message,
                   accountColor: accounts.count > 1 ? accountColors[message.accountID] : nil,
                   threadCount: threadCount, previewLines: view.listPreviewLines, compact: inThread)
            .tag(message)
            .listRowBackground(selectedMessage == message ? theme.accent.opacity(0.14) : theme.surface)
            .listRowSeparatorTint(theme.separator)
            // Mac: a double click opens the e-mail in a window of its own; one click shows it beside the list.
            .background { if Platform.isMac { DoubleClickCatcher { openInWindow(message) } } }
            .contextMenu {
                if Platform.isMac {
                    Button { openInWindow(message) } label: { Label("Open in new window", systemImage: "arrow.up.forward.square") }
                    Divider()
                }
                Button { senderQuery = SenderQuery(address: message.fromAddress, name: message.senderDisplay) } label: {
                    Label("Messages from \(message.senderDisplay)", systemImage: "person.crop.rectangle.stack")
                }
                Divider()
                Button { mail.setRead(message, !message.isRead) } label: {
                    message.isRead
                        ? Label("Mark as unread", systemImage: "envelope.badge")
                        : Label("Mark as read", systemImage: "envelope.open")
                }
                Button { mail.toggleFlag(message) } label: {
                    Label(message.isFlagged ? "Unflag" : "Flag", systemImage: message.isFlagged ? "flag.slash" : "flag")
                }
                if [MailboxRole.trash.rawValue, MailboxRole.junk.rawValue, MailboxRole.archive.rawValue].contains(message.mailboxRole),
                   let inbox = mail.mailboxes[message.accountID]?.first(where: { $0.role == .inbox }) {
                    Button { mail.move(message, to: inbox.id) } label: { Label("Move to Inbox", systemImage: "tray.and.arrow.down") }
                }
                Button { moving = [message] } label: { Label("Move to…", systemImage: "folder") }
                if !settings.data.mailTags.isEmpty {
                    Menu { TagMenuItems(messages: [message]) } label: { Label("Tags", systemImage: "tag") }
                }
                Button { mail.archive(message) } label: { Label("Archive", systemImage: "archivebox") }
                Button(role: .destructive) {
                    if selectedMessage == message { selectedMessage = nil }
                    mail.delete(message)
                } label: { Label("Delete", systemImage: "trash") }
                Divider()
                Button { withAnimation { selecting = true; picked = [message] } } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
            }
            .swipeActions(edge: .leading) {
                Button { mail.setRead(message, !message.isRead) } label: {
                    message.isRead
                        ? Label("Unread", systemImage: "envelope.badge")
                        : Label("Read", systemImage: "envelope.open")
                }
                .tint(theme.accent)
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    if selectedMessage == message { selectedMessage = nil }
                    mail.delete(message)
                } label: { Label("Delete", systemImage: "trash") }
                Button { mail.archive(message) } label: { Label("Archive", systemImage: "archivebox") }
                    .tint(.indigo)
                Button { mail.toggleFlag(message) } label: { Label("Flag", systemImage: "flag") }
                    .tint(.orange)
            }
    }
}

struct MessageRow: View {
    let message: MailMessage
    var accountColor: Color?
    var threadCount = 1
    var previewLines = 2
    var compact = false
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        // A row can be drawn once more after its e-mail was removed (sync, end of the undo time).
        if message.isLive { content } else { Color.clear.frame(height: 1) }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(name: message.senderDisplay, email: message.fromAddress, size: compact ? 30 : 42)
                .overlay(alignment: .topLeading) {
                    if !message.isRead && settings.data.unreadMark != .envelope {
                        Circle().fill(theme.accent)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(theme.surface, lineWidth: 2))
                            .offset(x: -3, y: -3)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !message.isRead && settings.data.unreadMark != .dot {
                        Image(systemName: "envelope.fill")
                            .font(.caption)
                            .foregroundStyle(theme.accent)
                            .accessibilityLabel(Text("Unread"))
                    }
                    Text(verbatim: message.senderDisplay)
                        .appFont(.headline, weight: message.isRead ? .regular : .semibold)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if threadCount > 1 {
                        Text(threadCount, format: .number)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(theme.accent.opacity(0.15), in: Capsule())
                            .foregroundStyle(theme.accent)
                    }
                    if message.hasAttachments {
                        Image(systemName: "paperclip").font(.caption).foregroundStyle(theme.secondaryText)
                            .accessibilityLabel(Text("Has attachments"))
                    }
                    if message.isFlagged {
                        Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.orange)
                    }
                    Text(message.date.mailListLabel(locale: settings.locale, calendar: settings.calendar))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                BidiText(message.subject.isEmpty ? String(localized: "(no subject)") : message.subject)
                    .appFont(.subheadline, weight: message.isRead ? .regular : .medium)
                    .lineLimit(1)
                let tags = settings.data.tags(of: message)
                if !tags.isEmpty && settings.data.showTagsInList { TagChips(tags: tags) }
                if !message.preview.isEmpty, previewLines > 0 {
                    BidiText(message.preview)
                        .appFont(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(compact ? 1 : previewLines)
                }
                if !message.liveComments.isEmpty || message.translatedText != nil {
                    HStack(spacing: 10) {
                        if !message.liveComments.isEmpty {
                            Label { Text(message.liveComments.count, format: .number) } icon: { Image(systemName: "square.and.pencil") }
                        }
                        if message.translatedText != nil { Image(systemName: "translate") }
                    }
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
                }
            }
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 6)
        .overlay(alignment: .leading) {
            if let accountColor {
                Capsule().fill(accountColor).frame(width: 3).padding(.vertical, 4).offset(x: -10)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - All messages from one sender

struct SenderQuery: Identifiable {
    var address: String
    var name: String
    var id: String { address }
}

struct SenderMessagesView: View {
    let query: SenderQuery
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Query private var messages: [MailMessage]
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @State private var searching = true
    @State private var onlyAttachments = false

    init(query: SenderQuery) {
        self.query = query
        let address = query.address
        _messages = Query(filter: #Predicate<MailMessage> { $0.fromAddress == address }, sort: \MailMessage.date, order: .reverse)
    }

    /// The same message can be stored under two folders (e.g. Gmail labels); show it once.
    private var unique: [MailMessage] {
        var seen = Set<String>()
        return messages.filter { m in
            let key = m.messageIDHeader.map { "\(m.accountID)|\($0)" } ?? m.uid
            return !settings.isHidden(m) && seen.insert(key).inserted && (!onlyAttachments || m.hasAttachments)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(unique) { m in
                        NavigationLink {
                            MessageDetailView(message: m)
                        } label: {
                            MessageRow(message: m, previewLines: settings.data.listPreviewLines)
                        }
                        .listRowBackground(theme.surface)
                    }
                } header: {
                    HStack {
                        Text("\(unique.count) messages")
                        Spacer()
                        if searching { ProgressView().controlSize(.small) }
                    }
                }
            }
            .listStyle(.plain)
            .themedList(theme)
            .overlay {
                if unique.isEmpty && !searching {
                    ContentUnavailableView("No messages", systemImage: "tray")
                }
            }
            .navigationTitle(Text(verbatim: query.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Toggle(isOn: $onlyAttachments) { Image(systemName: "paperclip") }
                        .toggleStyle(.button)
                        .accessibilityLabel(Text("Only with attachments"))
                }
            }
            .task {
                await mail.searchSender(query.address)
                searching = false
            }
        }
    }
}

// MARK: - Move to folder

/// Lists the account's folders as a tree; picking one moves the messages there.
struct MoveToFolderSheet: View {
    private let source: [MailMessage]
    var onDone: () -> Void = {}
    /// Only e-mails that still exist (one removed meanwhile must never be read).
    private var messages: [MailMessage] { source.filter(\.isLive) }

    init(messages: [MailMessage], onDone: @escaping () -> Void = {}) {
        source = messages
        self.onDone = onDone
    }
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var accountIDs: [UUID] {
        var seen = Set<UUID>()
        return messages.map(\.accountID).filter { seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(accountIDs, id: \.self) { accountID in
                    let current = Set(messages.filter { $0.accountID == accountID }.map(\.mailbox))
                    Section {
                        ForEach(mail.mailboxes[accountID] ?? []) { box in
                            Button {
                                mail.move(messages.filter { $0.accountID == accountID && $0.mailbox != box.id }, to: box.id)
                                dismiss()
                                onDone()
                            } label: {
                                Label { box.title.foregroundStyle(theme.text) } icon: {
                                    Image(systemName: box.role.symbol).foregroundStyle(theme.accent)
                                }
                                .padding(.leading, CGFloat(box.depth) * 16)
                            }
                            .disabled(current == [box.id])
                        }
                    } header: {
                        if accountIDs.count > 1 { Text(verbatim: mail.account(accountID)?.email ?? "") }
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle(messages.count == 1 ? Text("Move to…") : Text("Move \(messages.count) messages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                for id in accountIDs where mail.mailboxes[id] == nil { await mail.refresh(accountID: id) }
            }
        }
    }
}
