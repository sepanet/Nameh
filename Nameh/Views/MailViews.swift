import SwiftUI
import SwiftData

struct MailRootView: View {
    #if NAMEH_DEMO
    @State private var probe = DemoProbe("MailRootView")
    #endif
    /// The e-mail open when Mail was left (the Mac shows one module at a time): it is open again on return.
    @MainActor static var lastOpenUID: String?
    @Environment(MailStore.self) private var mail
    @Environment(\.modelContext) private var modelContext
    @State private var selectedMessage: MailMessage?
    /// The list is the first page. (iPhone: its split view has no column for the folders, see `columns`.)
    @State private var compactColumn: NavigationSplitViewColumn = Self.isPhone ? .sidebar : .content
    @State private var search = ""
    /// Picking several e-mails (like Gmail): the list's top bar shows the count and the actions instead.
    @State private var selecting = false
    @State private var advanced = MailFilter()
    /// The list reads this many of the newest e-mails; near its end it reads further ones. A folder with years of
    /// mail opens and refreshes as fast as a small one this way.
    @State private var listLimit = Self.listPage
    static let listPage = 250
    @State private var composing: ComposeContext?
    /// iPhone: the drawer with the folders.
    @State private var showFolders = false
    @MainActor static var restoredFolder = false
    private static var isPhone: Bool { !Platform.isMac && UIDevice.current.userInterfaceIdiom == .phone }
    private var isPhone: Bool { Self.isPhone }
    @Environment(\.theme) private var theme
    @AppStorage("search.history") private var historyRaw = ""

    /// A search or a filter looks at every e-mail on the device.
    private var readLimit: Int? {
        search.trimmed.isEmpty && !advanced.isActive && SettingsStore.shared.data.listFilter == .all ? listLimit : nil
    }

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

    /// iPhone: the list and the e-mail. The folders are only in the drawer (the menu button): with a page of their own
    /// before the list, a tap on Mail while in Mail went back to them.
    @ViewBuilder private var columns: some View {
        if isPhone {
            NavigationSplitView(preferredCompactColumn: $compactColumn) { listColumn } detail: { detailColumn }
        } else {
            NavigationSplitView(preferredCompactColumn: $compactColumn) {
                MailboxSidebar(selection: Bindable(mail).selection)
                    .macColumnWidth(min: 200, ideal: 240, max: 340)
            } content: {
                listColumn
            } detail: {
                detailColumn
            }
        }
    }

    private var listColumn: some View {
            MessageListView(selection: mail.selection ?? .allInboxes, selectedMessage: $selectedMessage, search: search,
                            selecting: $selecting, advanced: $advanced, limit: readLimit,
                            readMore: { listLimit += Self.listPage }, setSearch: { search = $0 })
                // iPhone and iPad: the system's search field. The Mac draws its own field in the list (the system's
                // dimmed the list whenever it took focus, also while scrolling).
                .modifier(SystemMailSearch(search: $search, history: Binding(get: { history }, set: { history = $0 })))
                .macColumnWidth(min: 280, ideal: 380, max: 640)
                .onSubmit(of: .search) { remember(search) }
                .onChange(of: NotificationRouter.shared.mailSearch, initial: true) { _, value in
                    // "Show e-mails from …" in the search over everything.
                    guard let value else { return }
                    NotificationRouter.shared.mailSearch = nil
                    selecting = false
                    search = value
                }
                .onChange(of: selectedMessage) { _, new in
                    if new != nil, !search.trimmed.isEmpty { remember(search) }
                    Self.lastOpenUID = new?.uid
                }
                .onAppear {
                    guard Platform.isMac, selectedMessage == nil, let uid = Self.lastOpenUID else { return }
                    selectedMessage = try? modelContext.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == uid })).first
                }
                .toolbar {
                    // On a Mac "New message" sits in the window toolbar; while picking e-mails the bar shows their actions.
                    if !Platform.isMac && !selecting {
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
    }

    private var detailColumn: some View {
            Group {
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
                        // Mac: no bar above it either, so the empty card starts as high as the list beside it.
                        .toolbar(Platform.isMac ? .hidden : .automatic, for: .navigationBar)
                }
            }
            // Mac: the e-mail is a card of its own next to the list.
            .macColumnCard(theme, fill: theme.readingBackground)
    }

    var body: some View {
        columns
        .environment(\.openMailFolders, { withAnimation(.snappy) { showFolders = true } })
        // iPhone: a round button for a new e-mail floats over the list (hold it for one written with AI).
        .overlay(alignment: .bottomTrailing) {
            if isPhone && selectedMessage == nil && !selecting && !showFolders {
                Button { composing = ComposeContext() } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(theme.accent, in: Circle())
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                }
                .contextMenu {
                    Button { composing = ComposeContext(startWithAI: true) } label: { Label("New with AI", systemImage: "sparkles") }
                }
                .accessibilityLabel(Text("New message"))
                .padding(.trailing, 20)
                .padding(.bottom, 16)
            }
        }
        // iPhone: the folders slide in from the side over four fifths of the screen; the rest leads back.
        .overlay {
            if showFolders {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .onTapGesture { withAnimation(.snappy) { showFolders = false } }
                        NavigationStack {
                            MailboxSidebar(selection: Bindable(mail).selection)
                        }
                        .frame(width: geo.size.width * 0.8)
                        .background(theme.background)
                        .transition(.move(edge: .leading))
                    }
                }
            }
        }
        .onChange(of: mail.selection) {
            listLimit = Self.listPage
            if showFolders { withAnimation(.snappy) { showFolders = false } }
        }
        // Mac: ↑ and ↓ move through the list (a text field being typed in keeps its own arrows).
        .background {
            if Platform.isMac {
                Group {
                    Button("") { stepThroughList(-1) }.keyboardShortcut(.upArrow, modifiers: [])
                    Button("") { stepThroughList(1) }.keyboardShortcut(.downArrow, modifiers: [])
                }
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
            }
        }
        .onAppear {
            guard !Self.restoredFolder else { return }
            Self.restoredFolder = true
            mail.restoreSelection(in: modelContext)
        }
        .composer(item: $composing)
        #if NAMEH_DEMO
        .onReceive(NotificationCenter.default.publisher(for: DemoRun.senderSearch)) { note in
            selecting = false
            let address = note.userInfo?["address"] as? String ?? ""
            search = address.isEmpty ? "" : "from:" + address
        }
        #endif
        .onChange(of: NotificationRouter.shared.messageUID, initial: true) { _, _ in openRoutedMessage() }
        .onChange(of: NotificationRouter.shared.messageHint, initial: true) { _, _ in openHintedMessage() }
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

    /// A push notification names the account and the server's number of the new e-mail: it is looked for on the device,
    /// fetched first when it is not there yet, and opened; without a number the account's inbox opens.
    private func openHintedMessage() {
        let router = NotificationRouter.shared
        guard let hint = router.messageHint else { return }
        router.messageHint = nil
        let account = hint.account
        let inbox = MailboxRole.inbox.rawValue
        func find() -> MailMessage? {
            guard let remoteID = hint.remoteID else { return nil }
            var d = FetchDescriptor<MailMessage>(predicate: #Predicate {
                $0.accountID == account && $0.remoteID == remoteID && $0.mailboxRole == inbox })
            d.fetchLimit = 1
            return try? modelContext.fetch(d).first
        }
        if let found = find() {
            router.messageUID = found.uid
            return
        }
        if let box = mail.mailboxes[account]?.first(where: { $0.role == .inbox }) {
            mail.visit(.mailbox(account: account, id: box.id, role: .inbox))
        } else {
            mail.visit(.allInboxes)
        }
        guard hint.remoteID != nil else { return }
        Task { @MainActor in
            await mail.refresh(accountID: account)
            if let found = find() { router.messageUID = found.uid }
        }
    }

    /// The e-mail above or below the open one in the list (or the first one when none is open).
    private func stepThroughList(_ step: Int) {
        let next: MailMessage?
        if let current = selectedMessage {
            next = neighbor(of: current, step: step)
        } else if let first = mail.listOrder.first {
            next = try? modelContext.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == first })).first
        } else {
            next = nil
        }
        guard let next else { return }
        selectedMessage = next
        NotificationCenter.default.post(name: MessageListView.reveal, object: nil, userInfo: ["uid": next.uid])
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
        // Show the folder that holds the e-mail, so the list and the open e-mail match. The view the user chose stays
        // when the e-mail is in it, and it is the one the app opens with next time in any case.
        if mail.listOrder.contains(found.uid) && search.isEmpty {
            // Already in the list on screen.
        } else if found.mailboxRole != MailboxRole.inbox.rawValue {
            mail.visit(.mailbox(account: found.accountID, id: found.mailbox,
                                role: MailboxRole(rawValue: found.mailboxRole) ?? .other))
        } else if mail.selection != .allInboxes
                    && mail.selection != .mailbox(account: found.accountID, id: found.mailbox, role: .inbox) {
            mail.visit(.allInboxes)
        }
        // A search or sender filter would hide it.
        if !search.isEmpty { search = "" }
        // An old one is further down than the list reads at first.
        if found.date < .now.addingTimeInterval(-14 * 86_400) { listLimit = max(listLimit, 20_000) }
        // Wait for the tab switch and the list to settle, then open it.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            selectedMessage = found
            compactColumn = .detail
            // The list shows where it is: scrolled to it and highlighted (also when it is inside a conversation).
            try? await Task.sleep(for: .milliseconds(250))
            NotificationCenter.default.post(name: MessageListView.reveal, object: nil, userInfo: ["uid": found.uid])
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
    @State private var editingAccount: MailAccount?
    @State private var showRecentSettings = false
    @AppStorage("sidebar.toggledSections") private var toggledSections = ""
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        List(selection: $selection) {
            Section {
                if shows("allInboxes") {
                    Label("All Inboxes", systemImage: "tray.2").tag(MailboxSelection.allInboxes)
                        .contextMenu { removeButton { setShown("allInboxes", false) } }
                }
                if shows("recent") {
                    Label("Recent e-mails", systemImage: "clock").tag(MailboxSelection.recent)
                        .contextMenu {
                            Button { showRecentSettings = true } label: { Label("What this view shows…", systemImage: "slider.horizontal.3") }
                            removeButton { setShown("recent", false) }
                        }
                }
                if shows("flagged") {
                    Label("Flagged", systemImage: "flag").tag(MailboxSelection.flagged)
                        .contextMenu { removeButton { setShown("flagged", false) } }
                }
                ForEach(favorites, id: \.key) { fav in favoriteRow(fav.box, account: fav.account, key: fav.key) }
                if !Outbox.shared.waiting.isEmpty {
                    // E-mails waiting to be sent (they could not go out yet).
                    Button { NotificationRouter.shared.showOutbox = true } label: {
                        HStack {
                            Label("Outbox", systemImage: "tray.and.arrow.up")
                            Spacer()
                            let failed = Outbox.shared.failedCount
                            Text(Outbox.shared.waiting.count, format: .number)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(failed > 0 ? Color.white : theme.secondaryText)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(failed > 0 ? Color.orange : Color.clear, in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.text)
                }
            } header: {
                HStack {
                    Text("Favourites")
                    Spacer()
                    Menu {
                        Toggle("All Inboxes", isOn: Binding(get: { shows("allInboxes") }, set: { setShown("allInboxes", $0) }))
                        Toggle("Recent e-mails", isOn: Binding(get: { shows("recent") }, set: { setShown("recent", $0) }))
                        Toggle("Flagged", isOn: Binding(get: { shows("flagged") }, set: { setShown("flagged", $0) }))
                        if !settings.data.sidebarFavorites.isEmpty {
                            Divider()
                            Button("Remove all folders from Favourites") { settings.data.sidebarFavorites = [] }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").foregroundStyle(theme.secondaryText)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(Text("Edit Favourites"))
                }
            }
            .listRowBackground(Platform.isMac ? nil : theme.surface)

            if !settings.data.mailTags.isEmpty && settings.data.showTagsInSidebar {
                Section(isExpanded: expansion("tags", Self.tagsSectionID, default: true)) {
                    ForEach(settings.data.mailTags) { tag in
                        Label { Text(verbatim: tag.name) } icon: { Image(systemName: "tag.fill").foregroundStyle(tag.color) }
                            .tag(MailboxSelection.tag(tag.id))
                    }
                } header: {
                    Text("Tags")
                }
                .listRowBackground(Platform.isMac ? nil : theme.surface)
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
                        if !AccountSignIn.hasCredentials(account) || mail.signInProblems[account.id] != nil {
                            Button {
                                if account.kind.usesOAuth {
                                    Task {
                                        do { try await AccountSignIn.signIn(account, mail: mail) }
                                        catch { mail.errors[account.id] = error.localizedDescription }
                                    }
                                } else {
                                    editingAccount = account
                                }
                            } label: {
                                Label(account.kind.usesOAuth ? "Sign in again" : "Enter password", systemImage: "person.badge.key")
                                    .font(.footnote.weight(.semibold))
                            }
                        }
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
                .listRowBackground(Platform.isMac ? nil : theme.surface)
            }

            if accounts.isEmpty {
                Button { addingAccount = true } label: {
                    Label("Add account", systemImage: "plus.circle.fill")
                }
                .listRowBackground(Platform.isMac ? nil : theme.surface)
            }
        }
        .listStyle(.sidebar)
        .macSidebarList(theme)
        .macScrollBarAtEnd()
        .navigationTitle("Mailboxes")
        .toolbar {
            // The Mac adds accounts in Settings › Accounts only.
            if !Platform.isMac {
                ToolbarItem(placement: .primaryAction) {
                    Button { addingAccount = true } label: { Image(systemName: "person.crop.circle.badge.plus") }
                        .accessibilityLabel(Text("Add account"))
                }
            }
        }
        .refreshable { await mail.refreshAll() }
        .sheet(isPresented: $addingAccount) {
            AccountSetupView().environment(\.theme, theme).environment(mail).environment(settings)
        }
        .sheet(isPresented: $showRecentSettings) { RecentMailSettingsSheet(theme: theme, settings: settings, mail: mail) }
        .sheet(item: $editingAccount) { account in
            NavigationStack {
                AccountEditView(account: account)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { editingAccount = nil }
                        }
                    }
            }
            .environment(\.theme, theme).environment(mail).environment(settings)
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
            let key = Self.favoriteKey(account.id, box.id)
            if settings.data.sidebarFavorites.contains(key) {
                removeButton { settings.data.sidebarFavorites.removeAll { $0 == key } }
            } else {
                Button { settings.data.sidebarFavorites.append(key) } label: {
                    Label("Add to Favourites", systemImage: "star")
                }
            }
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

    // MARK: Favourites

    private func shows(_ smart: String) -> Bool { !settings.data.sidebarHiddenSmart.contains(smart) }

    private func setShown(_ smart: String, _ on: Bool) {
        settings.data.sidebarHiddenSmart.removeAll { $0 == smart }
        if !on { settings.data.sidebarHiddenSmart.append(smart) }
    }

    static func favoriteKey(_ account: UUID, _ box: String) -> String { account.uuidString + "|" + box }

    /// The folders in Favourites that exist (folders of a removed account, or not loaded yet, are left out).
    private var favorites: [(key: String, account: MailAccount, box: RemoteMailbox)] {
        settings.data.sidebarFavorites.compactMap { key in
            guard let bar = key.firstIndex(of: "|"), let id = UUID(uuidString: String(key[..<bar])),
                  let account = accounts.first(where: { $0.id == id }) else { return nil }
            let boxID = String(key[key.index(after: bar)...])
            guard let box = mail.mailboxes[id]?.first(where: { $0.id == boxID }) else { return nil }
            return (key, account, box)
        }
    }

    private func favoriteRow(_ box: RemoteMailbox, account: MailAccount, key: String) -> some View {
        HStack {
            Label {
                HStack(spacing: 5) {
                    box.title
                    if accounts.count > 1 {
                        Circle().fill(Color(hex: account.colorHex)).frame(width: 6, height: 6)
                    }
                }
            } icon: { Image(systemName: box.role.symbol) }
            Spacer()
            if box.unread > 0 {
                Text(box.unread, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .tag(MailboxSelection.mailbox(account: account.id, id: box.id, role: box.role))
        .contextMenu { removeButton { settings.data.sidebarFavorites.removeAll { $0 == key } } }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label("Remove from Favourites", systemImage: "star.slash") }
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
    /// Scrolls the list to an e-mail opened from a task, notification or link.
    static let reveal = Notification.Name("Nameh.revealMessage")
    let selection: MailboxSelection
    let search: String
    @Binding var selecting: Bool
    /// Puts text into the search field ("Messages from …" writes "from:address").
    var setSearch: (String) -> Void
    /// The address part of a "from:" search: the list then shows that sender's e-mails from every folder.
    let sender: String?
    @State private var senderSearching = false
    @State private var picked: Set<MailMessage> = []
    @State private var moving: [MailMessage]?
    @Binding var advanced: MailFilter
    /// How many e-mails the list has read at most (nil: all), and the call for more.
    let limit: Int?
    var readMore: () -> Void
    /// What the list shows, worked out again only when the e-mails, the folder or the view options change.
    @State private var cache = MailListCache()
    @State private var showFilter = false
    @FocusState private var searchFocused: Bool
    @Environment(\.openMailFolders) private var openFolders
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var filterLoading = false
    @State private var showRecentSettings = false
    /// The wizard for the first account, from the empty list.
    @State private var addingAccount = false

    init(selection: MailboxSelection, selectedMessage: Binding<MailMessage?>, search: String,
         selecting: Binding<Bool>, advanced: Binding<MailFilter>, limit: Int?, readMore: @escaping () -> Void,
         setSearch: @escaping (String) -> Void) {
        self.selection = selection
        self._selectedMessage = selectedMessage
        self.search = search
        self._selecting = selecting
        self._advanced = advanced
        self.readMore = readMore
        self.setSearch = setSearch
        let sender = Self.senderToken(search)
        self.sender = sender
        let predicate: Predicate<MailMessage>
        if let sender {
            // Every folder except the trash: what was deleted should not come back in the results.
            let trash = MailboxRole.trash.rawValue
            predicate = #Predicate { $0.fromAddress.localizedStandardContains(sender) && $0.mailboxRole != trash }
        } else {
        switch selection {
        case .allInboxes:
            predicate = #Predicate { $0.mailboxRole == "inbox" }
        case .recent:
            // The days; what else an e-mail must be is looked at below (`RecentMailRules`).
            let from = SettingsStore.shared.data.recentMail.earliest(SettingsStore.shared.calendar)
            predicate = #Predicate { $0.mailboxRole == "inbox" && $0.date >= from }
        case .flagged:
            predicate = #Predicate { $0.isFlagged == true }
        case .mailbox(let accountID, _, .sent):
            // Also what lies in a second folder for sent mail (see `RemoteMailbox.alsoSent`).
            predicate = #Predicate { $0.accountID == accountID && $0.mailboxRole == "sent" }
        case .mailbox(let accountID, let id, _):
            predicate = #Predicate { $0.accountID == accountID && $0.mailbox == id }
        case .tag:
            // Tags are a list; SwiftData cannot search inside it, so the filtering happens below.
            predicate = #Predicate { !$0.tags.isEmpty }
        }
        }
        var read = limit
        if case .tag = selection { read = nil }
        if selection == .recent { read = nil }
        self.limit = read
        // The list needs only these: the bodies (often large HTML) load when an e-mail is opened,
        // so refreshing the list stays fast however much mail is stored. To and Cc come along (they are small):
        // the Mac shows them as soon as an e-mail opens, and lists of text are not read in later on their own.
        var descriptor = FetchDescriptor<MailMessage>(predicate: predicate, sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.propertiesToFetch = [\.uid, \.accountID, \.remoteID, \.mailbox, \.mailboxRole, \.fromAddress, \.fromName,
                                        \.toAddresses, \.ccAddresses,
                                        \.subject, \.preview, \.hasAttachments, \.date, \.isRead, \.isFlagged, \.tags,
                                        \.translatedText, \.messageIDHeader]
        if let read { descriptor.fetchLimit = read }
        _messages = Query(descriptor)
    }

    /// E-mails that were being written and could not be saved in the server's Drafts yet: shown at the top of Drafts
    /// (and of All Inboxes for accounts that have no Drafts folder).
    private var deviceDraftsHere: [Outbox.Item] {
        let items = Outbox.shared.deviceDrafts
        guard !items.isEmpty else { return [] }
        switch selection {
        case .mailbox(let accountID, _, let role) where role == .drafts:
            return items.filter { $0.accountID == accountID }
        case .allInboxes:
            return items.filter { item in mail.mailboxes[item.accountID]?.contains { $0.role == .drafts } != true }
        default:
            return []
        }
    }

    /// "from:someone@example.com more words" → "someone@example.com"; nil when the search is not a sender search.
    static func senderToken(_ search: String) -> String? {
        let text = search.trimmed
        guard text.lowercased().hasPrefix("from:") else { return nil }
        let rest = text.dropFirst(5).trimmingCharacters(in: .whitespaces)
        let token = rest.prefix { !$0.isWhitespace }
        return token.isEmpty ? nil : String(token)
    }

    /// The words of the search, without a leading "from:address".
    private var searchWords: String {
        guard sender != nil else { return search.trimmed }
        let rest = search.trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return String(rest.drop { !$0.isWhitespace }).trimmed
    }

    private var filtered: [MailMessage] {
        let q = searchWords.persianNormalized
        // Hidden accounts/folders stay out of combined views and search; opening the folder itself still shows it.
        var base: [MailMessage]
        let hiddenAccounts = Set(settings.data.hiddenAccounts)
        let hiddenBoxes = Set(settings.data.hiddenMailboxes)
        if sender != nil {
            base = messages.filter { m in
                !hiddenAccounts.contains(m.accountID)
                    && (hiddenBoxes.isEmpty || !hiddenBoxes.contains("\(m.accountID.uuidString)|\(m.mailbox)"))
            }
            base = Self.oneCopyEach(base.filter(\.isLive))
        } else if case .mailbox(let a, let id, _) = selection, settings.isHidden(account: a, mailbox: id) {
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
        if sender == nil, case .mailbox(_, _, .sent) = selection { base = Self.oneCopyEach(base) }
        let undoable = mail.hiddenUIDs
        if !undoable.isEmpty { base = base.filter { !undoable.contains($0.uid) } }
        if sender == nil, case .tag(let id) = selection {
            guard let tag = settings.data.mailTags.first(where: { $0.id == id }) else { return [] }
            return base.filter { m in m.tags.contains { tag.matches($0) } }.filter { m in
                q.isEmpty || [m.subject, m.senderDisplay, m.fromAddress, m.preview, m.toAddresses.joined(separator: " ")].contains { $0.persianNormalized.localizedCaseInsensitiveContains(q) }
            }
        }
        if sender == nil, selection == .recent {
            // What was in the list stays while the list is open: an unread e-mail does not vanish the moment it is read.
            let rules = settings.data.recentMail
            let calendar = settings.calendar
            var h = Hasher()
            h.combine(rules)
            h.combine(calendar.startOfDay(for: .now))
            let key = h.finalize()
            if cache.recentKey != key { cache.recentKey = key; cache.recentKept = [] }
            let belongs = rules.test(calendar)
            base = base.filter { cache.recentKept.contains($0.uid) || belongs($0) }
            cache.recentKept.formUnion(base.map(\.uid))
        }
        guard !q.isEmpty else { return base }
        return base.filter { m in
            [m.subject, m.senderDisplay, m.fromAddress, m.preview, m.toAddresses.joined(separator: " ")].contains { $0.persianNormalized.localizedCaseInsensitiveContains(q) }
        }
    }

    /// The same e-mail can be stored under two folders (Gmail labels: Inbox and All Mail). Shows it once,
    /// preferring the copy in the inbox, then any folder but "All Mail", so actions work as in that folder.
    static func oneCopyEach(_ list: [MailMessage]) -> [MailMessage] {
        func rank(_ m: MailMessage) -> Int {
            m.mailboxRole == MailboxRole.inbox.rawValue ? 0 : (m.mailboxRole == MailboxRole.all.rawValue ? 2 : 1)
        }
        var best: [String: MailMessage] = [:]
        var order: [String] = []
        for m in list {
            let key = m.messageIDHeader.map { "\(m.accountID)|\($0)" } ?? m.uid
            if let current = best[key] {
                if rank(m) < rank(current) { best[key] = m }
            } else {
                best[key] = m
                order.append(key)
            }
        }
        return order.compactMap { best[$0] }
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
        if let sender {
            Text(verbatim: messages.first?.senderDisplay ?? sender)
        } else {
            folderTitle
        }
    }

    private var folderTitle: Text {
        switch selection {
        case .allInboxes: Text("All Inboxes")
        case .recent: Text("Recent e-mails")
        case .flagged: Text("Flagged")
        case .tag(let id): Text(verbatim: settings.data.mailTags.first { $0.id == id }?.name ?? "")
        case .mailbox(let accountID, let id, _):
            mail.mailboxes[accountID]?.first { $0.id == id }?.title ?? Text(verbatim: id)
        }
    }

    /// The folder and, very small beside it, whose it is: an account, all inboxes together, or Recent e-mails.
    private var listTitle: (folder: Text, owner: Text?, color: Color?) {
        if sender != nil { return (title, nil, nil) }
        switch selection {
        case .allInboxes: return (Text("Inbox"), Text("All Inboxes"), nil)
        case .recent: return (Text("Inbox"), Text("Recent e-mails"), nil)
        case .flagged, .tag: return (folderTitle, accounts.count > 1 ? Text("All accounts") : nil, nil)
        case .mailbox(let accountID, _, _):
            guard let account = accounts.first(where: { $0.id == accountID }) else { return (folderTitle, nil, nil) }
            return (folderTitle, Text(verbatim: account.displayName.isEmpty ? account.email : account.displayName),
                    accounts.count > 1 ? Color(hex: account.colorHex) : nil)
        }
    }

    /// The small part of the title.
    @ViewBuilder private var ownerLabel: some View {
        let (_, owner, color) = listTitle
        if let owner {
            HStack(spacing: 4) {
                if let color { Circle().fill(color).frame(width: 6, height: 6) }
                owner.lineLimit(1).truncationMode(.tail)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(theme.secondaryText)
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
        /// The uid of the newest e-mail (kept as a value: it must not be read from an e-mail that was removed).
        var id: String
        var latest: MailMessage { messages[0] }
    }

    struct MessageGroup: Identifiable {
        var id: String
        var title: String
        var threads: [Conversation]
    }

    /// One row of the list. The list is flat and every row is one view of the same shape: only then SwiftUI
    /// builds just the rows on screen. (Rows nested in disclosure groups and conditions were all built, thousands
    /// of them, at every change.)
    struct ListRow: Identifiable {
        enum Content {
            case title(String, first: Bool)
            case conversation(Conversation, open: Bool)
            case message(MailMessage, inThread: Bool)
            case older
        }
        let id: String
        let content: Content

        /// The e-mail a tap on the row opens.
        var message: MailMessage? {
            if case .message(let m, _) = content { return m }
            return nil
        }
        var isTitle: Bool {
            if case .title = content { return true }
            return false
        }
        var isOlder: Bool {
            if case .older = content { return true }
            return false
        }
    }

    /// What the list shows. Works out filter, conversations and groups when something about them changed, and
    /// otherwise returns what it has: most redraws (a selection, a download, "read") change none of it.
    private var content: MailListCache {
        let view = self.view
        // With a search, a filter or a tag, what is shown depends on texts and marks that change in place.
        var tagged = false
        if case .tag = selection { tagged = true }
        if selection == .recent { tagged = true }
        let changing = tagged || !searchWords.isEmpty || advanced.isActive || view.listFilter != .all

        var h = Hasher()
        h.combine(selection)
        h.combine(sender)
        h.combine(view.listConversations)
        h.combine(view.listGroupBy)
        h.combine(view.hiddenAccounts)
        h.combine(view.recentMail)
        h.combine(view.hiddenMailboxes)
        h.combine(mail.hiddenUIDs)
        h.combine(settings.locale.identifier)
        h.combine(settings.calendar.identifier)
        h.combine(settings.calendar.firstWeekday)
        h.combine(settings.calendar.startOfDay(for: .now))
        let own = accounts.map { $0.email.lowercased() }
        h.combine(own)
        let base = changing ? visible : messages
        h.combine(base.count)
        for m in base {
            h.combine(ObjectIdentifier(m))
            h.combine(m.isLive)
        }
        let key = h.finalize()
        if cache.key != key {
            cache.key = key
            cache.shown = changing ? base : visible
            cache.group(own: Set(own), conversations: view.listConversations, by: view.listGroupBy,
                        calendar: settings.calendar, locale: settings.locale)
        }

        var r = Hasher()
        r.combine(key)
        r.combine(openThreads)
        let older = !messages.isEmpty && search.isEmpty && (mail.canLoadOlder(selection) || messages.count == limit)
        r.combine(older)
        let rowsKey = r.finalize()
        if cache.rowsKey != rowsKey {
            cache.rowsKey = rowsKey
            cache.flatten(open: openThreads, older: older)
        }
        return cache
    }

    private static var answerSubjects: [String: Bool] = [:]

    /// The subject starts with Re:, AW:, Fwd: … (an answer or forward).
    static func cachedIsAnswer(_ subject: String) -> Bool {
        if let known = answerSubjects[subject] { return known }
        let prefix = #"^\s*(re|aw|wg|fw|fwd|tr|rv|sv|vs|antw|ref|پاسخ|ارجاع|هدایت)\s*(\[\d+\])?\s*[:：]"#
        let answer = subject.range(of: prefix, options: [.regularExpression, .caseInsensitive]) != nil
        if answerSubjects.count > 5000 { answerSubjects.removeAll() }
        answerSubjects[subject] = answer
        return answer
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
            names = (String(app: "Today"), String(app: "Yesterday"), String(app: "This week"), String(app: "Last week"))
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

    /// What one row shows. Always one view (the stack), whatever is in it: see `ListRow`.
    private func rowView(_ row: ListRow, colors: [UUID: Color]) -> some View {
        let message = row.message
        // An e-mail removed a moment ago must not be read any more.
        let live = message?.isLive == true
        let isPicked = selecting && message.map { picked.contains($0) } == true
        let isOpen = !selecting && live && selectedMessage == message
        return ZStack(alignment: .leading) {
            switch row.content {
            case .title(let title, let first):
                GroupTitleRow(title: title, first: first)
            case .conversation(let thread, let open):
                if thread.messages.allSatisfy(\.isLive) { threadHeader(thread, open: open, colors: colors) }
            case .message(let message, let inThread):
                messageRow(message, inThread: inThread, picked: isPicked, color: live ? colors[message.accountID] : nil)
            case .older:
                olderRow
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // While picking, a tap picks the e-mail instead of opening it.
        .selectionDisabled(selecting || message == nil)
        .listRowInsets(row.isTitle ? EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16) : nil)
        .listRowBackground(row.isOlder ? Color.clear
                           : isPicked ? theme.accent.opacity(0.18)
                           : isOpen ? theme.accent.opacity(0.14) : theme.surface)
        .listRowSeparator(row.isTitle || row.isOlder ? .hidden : .automatic)
        .listRowSeparatorTint(theme.separator)
        .swipeActions(edge: .leading) {
            if let message, live, !selecting {
                Button { mail.setRead(message, !message.isRead) } label: {
                    message.isRead
                        ? Label("Unread", systemImage: "envelope.badge")
                        : Label("Read", systemImage: "envelope.open")
                }
                .tint(theme.accent)
            }
        }
        .swipeActions(edge: .trailing) {
            if let message, live, !selecting {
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
        .onAppear { if row.isOlder || row.id == cache.aheadID { showOlder() } }
    }

    private var olderRow: some View {
        HStack {
            Spacer()
            if mail.loadingOlder {
                ProgressView()
            } else {
                Button { showOlder() } label: {
                    Label("Load older messages", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
            }
            Spacer()
        }
        .padding(.vertical, 10)
    }

    /// Near the end of the list: more from the device while there are some, then from the server.
    /// It starts a screen or two before the end, so the list goes on without a stop.
    private func showOlder() {
        guard search.isEmpty else { return }
        if let limit, messages.count >= limit { readMore(); return }
        guard mail.canLoadOlder(selection) else { return }
        Task { await mail.loadOlder(selection) }
    }

    /// The list selects rows by id (an e-mail's uid); the rest of the app works with the e-mail itself.
    private var openRow: Binding<String?> {
        Binding {
            guard let m = selectedMessage, m.isLive else { return nil }
            return m.uid
        } set: { id in
            guard let id else {
                if selectedMessage != nil { selectedMessage = nil }
                return
            }
            guard let m = cache.rows.first(where: { $0.id == id })?.message, m.isLive, m != selectedMessage else { return }
            selectedMessage = m
        }
    }

    var body: some View {
        let content = self.content
        let groups = content.groups
        let isEmpty = content.shown.isEmpty
        let colors = accounts.count > 1 ? accountColors : [:]
        ScrollViewReader { proxy in
            List(selection: openRow) {
                ForEach(content.rows) { row in rowView(row, colors: colors) }
            }
            .onReceive(NotificationCenter.default.publisher(for: Self.reveal)) { note in
                guard let uid = note.userInfo?["uid"] as? String, let thread = cache.thread(of: uid) else { return }
                // Inside a conversation: it opens, so the e-mail can be seen.
                if thread.messages.count > 1 { openThreads.insert(thread.id) }
                withAnimation { proxy.scrollTo(uid, anchor: .center) }
            }
            #if NAMEH_DEMO
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.selectFirst)) { _ in
                selectedMessage = groups.first?.threads.first?.latest
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.selectSecond)) { _ in
                selectedMessage = groups.flatMap(\.threads).dropFirst().first?.latest
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.openRow)) { note in
                let all = groups.flatMap(\.threads)
                if let row = note.userInfo?["row"] as? Int {
                    selectedMessage = all.dropFirst(row).first?.latest
                } else if let uid = note.userInfo?["uid"] as? String {
                    selectedMessage = all.lazy.map(\.latest).first { $0.uid == uid }
                } else {
                    selectedMessage = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.openWindow)) { _ in
                if let message = selectedMessage { openInWindow(message) }
            }
            .onChange(of: selectedMessage) { _, new in
                if new != nil { DemoRun.selected = true }
                print("DEMO selected: \(new?.subject ?? "-")")
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.scrollList)) { _ in
                if let last = content.rows.last(where: { $0.message != nil }) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.selectSome)) { note in
                if note.userInfo?["none"] as? Bool == true { selecting = false; return }
                let list = groups.flatMap(\.threads).map(\.latest)
                guard let first = list.first else { return }
                startSelecting(first)
                if note.userInfo?["all"] as? Bool == true { picked = Set(visible) } else { picked.formUnion(list.prefix(2)) }
            }
            #endif
        }
        .listStyle(.plain)
        // Mac: the card around the list colours the bar above it.
        .themedList(theme, bars: !Platform.isMac)
        // Mac: the whole column is white like its rows (and the e-mail beside it), not the window's gray.
        .background(Platform.isMac ? theme.surface : Color.clear)
        .macNoScrollEdgeEffect()
        .macScrollBarAtEnd()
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
                } else if sender != nil && senderSearching {
                    ProgressView("Searching…")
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
            VStack(spacing: 0) {
                if phoneLayout && !selecting { phoneHeader }
                if Platform.isMac { macHeader }
                if Platform.isMac && !selecting {
                    MacListSearchField(text: Binding(get: { search }, set: setSearch))
                }
                if !Platform.isMac && sender == nil && !searchWords.isEmpty {
                    // The same words in tasks, notes, reports, calendars, contacts and chats.
                    Button {
                        UniversalSearch.shared.clear()
                        UniversalSearch.pendingText = searchWords
                        NotificationRouter.shared.showUniversalSearch = true
                    } label: {
                        Label("Search everywhere for “\(searchWords)”", systemImage: "sparkle.magnifyingglass")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .background(theme.accent.opacity(0.08))
                }
                if let sender {
                    SenderSearchBar(name: messages.first?.senderDisplay ?? sender, searching: senderSearching) { setSearch("") }
                }
                if advanced.isActive || view.listFilter != .all {
                    MailFilterBar(summary: filterSummary, loading: filterLoading,
                                  onEdit: { showFilter = true },
                                  onClear: { advanced = MailFilter(); settings.data.listFilter = .all })
                }
                if selecting { selectAllBar }
                // iPad: the folder's name is in the bar above.
                if !phoneLayout && !Platform.isMac && !selecting && listTitle.owner != nil {
                    HStack { ownerLabel; Spacer(minLength: 0) }
                        .padding(.horizontal, 20).padding(.vertical, 4)
                }
                if !deviceDraftsHere.isEmpty {
                    DeviceDraftsBar(items: deviceDraftsHere)
                }
            }
            // Mac: there is no bar above the list, so its title and search field cover the rows scrolling under them.
            .background(Platform.isMac ? theme.surface : Color.clear)
        }
        // Mac: the list (with its title, buttons and search field) is a white card on the window's gray.
        .macColumnCard(theme, fill: theme.surface)
        .sheet(isPresented: $showFilter) {
            MailFilterSheet(filter: $advanced, messages: filtered, calendar: settings.calendar)
                .environment(\.theme, theme)
                .environment(mail)
                .environment(settings)
        }
        .sheet(isPresented: $showRecentSettings) { RecentMailSettingsSheet(theme: theme, settings: settings, mail: mail) }
        // Like search: when the filter finds little, older mail is fetched from the server.
        .task(id: advanced) { await loadForFilter() }
        .navigationTitle(title)
        // Mac: the title and buttons sit inside the white card (macHeader), which then starts as high as the e-mail beside it.
        // iPhone: the search field and its menu take the bar's place (the bar comes back while picking).
        .toolbar(Platform.isMac || (phoneLayout && !selecting) ? .hidden : .automatic, for: .navigationBar)
        // While picking, the arrow in the top bar leaves the selection (the way back to the folders is hidden).
        .navigationBarBackButtonHidden(selecting)
        .toolbar {
            // Mac: these are in macHeader.
            if !Platform.isMac && selecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button { done() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.backward")
                            Text(picked.count, format: .number).monospacedDigit()
                        }
                    }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(Text("End selection"))
                    .accessibilityValue(Text("\(picked.count) selected"))
                }
                ToolbarItemGroup(placement: .topBarTrailing) { selectionActions }
            } else if !Platform.isMac {
                ToolbarItemGroup(placement: .topBarLeading) {
                    viewMenu
                    if !Platform.isMac {
                        // The Mac has this search in the band at the top of the window.
                        Button { NotificationRouter.shared.showUniversalSearch = true } label: {
                            Image(systemName: "sparkle.magnifyingglass")
                        }
                        .accessibilityLabel(Text("Search everything"))
                    }
                    Button { showFilter = true } label: {
                        Image(systemName: advanced.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel(Text("Filter"))
                    Button { startSelecting(nil) } label: { Image(systemName: "checkmark.circle") }
                        .accessibilityLabel(Text("Select"))
                }
            }
        }
        .sheet(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
            MoveToFolderSheet(messages: moving ?? []) { done() }
                .environment(\.theme, theme)
                .environment(mail)
                .environment(settings)
        }
        .onChange(of: selection) { done(); cache.recentKept = [] }
        // Picking the last one off ends the selection, as in Gmail.
        .onChange(of: picked) { _, new in if new.isEmpty && selecting && !keepEmptySelection { withAnimation { selecting = false } } }
        // Ended from outside (another folder, a sender search): nothing stays picked.
        .onChange(of: selecting) { _, on in if !on { picked = []; keepEmptySelection = false } }
        // "from:" searches the sender on the server too (older e-mails and other folders), shortly after typing stops.
        .task(id: sender) {
            guard let sender, sender.count >= 3 else { senderSearching = false; return }
            senderSearching = true
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await mail.searchSender(sender)
            if !Task.isCancelled { senderSearching = false }
        }
        .refreshable { cache.recentKept = []; await mail.refreshCurrent() }
        .task(id: selection) { await mail.selectionChanged(selection) }
        .onChange(of: settings.data.recentMail) { if selection == .recent { Task { await mail.completeRecent() } } }
        // The first e-mail opens as fast as the next ones.
        .task { MailWebViews.prepareSoon() }
        // The order on screen, for "previous / next e-mail" in the message view.
        .onChange(of: content.key, initial: true) { mail.listOrder = cache.order }
        // Going from e-mail to e-mail near the end of the list reads further ones, so "next" does not stop there.
        .onChange(of: selectedMessage) { _, new in
            guard let new, new.isLive, let i = cache.order.lastIndex(of: new.uid), i > cache.order.count - 20 else { return }
            showOlder()
        }
        .sheet(isPresented: $addingAccount) {
            AccountSetupView().environment(\.theme, theme).appObjects()
        }
    }

    // MARK: Mac header

    /// Mac: the folder's name with the view, filter and select buttons on the other side, inside the list's card.
    private var macHeader: some View {
        HStack(spacing: 4) {
            if selecting {
                Button { done() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.backward")
                        Text(picked.count, format: .number).monospacedDigit()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(Text("End selection"))
                .accessibilityValue(Text("\(picked.count) selected"))
                Spacer(minLength: 8)
                HStack(spacing: 14) { selectionActions }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .padding(.trailing, 6)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    listTitle.folder
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    ownerLabel
                }
                Spacer(minLength: 8)
                viewMenu
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .frame(width: 30, height: 28)
                Button { showFilter = true } label: {
                    Image(systemName: advanced.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .frame(width: 30, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Filter"))
                .help(Text("Filter"))
                Button { startSelecting(nil) } label: {
                    Image(systemName: "checkmark.circle")
                        .frame(width: 30, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Select"))
                .help(Text("Select"))
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(theme.accent)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    // MARK: Selection (like Gmail)

    /// The select button of the top bar starts with nothing picked; that must not end the selection at once.
    @State private var keepEmptySelection = false

    private var pickedLive: [MailMessage] { Array(picked).filter(\.isLive) }

    private func startSelecting(_ message: MailMessage?) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.snappy) {
            keepEmptySelection = message == nil
            if let message { picked = [message] } else { picked = [] }
            selecting = true
        }
    }

    /// Picks or unpicks e-mails (a conversation counts as all its e-mails).
    private func toggle(_ messages: [MailMessage]) {
        keepEmptySelection = false
        withAnimation(.snappy(duration: 0.2)) {
            if messages.allSatisfy({ picked.contains($0) }) {
                picked.subtract(messages)
            } else {
                picked.formUnion(messages)
            }
        }
    }

    private func done() {
        withAnimation(.snappy) {
            picked = []
            selecting = false
            keepEmptySelection = false
        }
    }

    /// Under the top bar while picking: select all (or none) and how many are picked.
    private var selectAllBar: some View {
        let visible = content.shown
        let all = !visible.isEmpty && picked.count >= visible.count
        return HStack(spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    if all { picked = [] } else { keepEmptySelection = false; picked = Set(visible) }
                }
            } label: {
                Label(all ? "Deselect all" : "Select all", systemImage: all ? "checkmark.square.fill" : "square")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(theme.separator))
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.accent)
            Spacer()
            Text("\(picked.count) selected")
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// The actions for the picked e-mails, in the top bar: archive, delete, read or unread, and more.
    @ViewBuilder private var selectionActions: some View {
        let items = pickedLive
        let allRead = !items.isEmpty && items.allSatisfy(\.isRead)
        Button { mail.archive(items); done() } label: { Image(systemName: "archivebox") }
            .accessibilityLabel(Text("Archive"))
            .disabled(items.isEmpty)
        Button(role: .destructive) {
            if let s = selectedMessage, picked.contains(s) { selectedMessage = nil }
            mail.delete(items)
            done()
        } label: { Image(systemName: "trash") }
            .accessibilityLabel(Text("Delete"))
            .disabled(items.isEmpty)
        Button { for m in items { mail.setRead(m, !allRead) } } label: {
            Image(systemName: allRead ? "envelope.badge" : "envelope.open")
        }
        .accessibilityLabel(allRead ? Text("Mark as unread") : Text("Mark as read"))
        .disabled(items.isEmpty)
        Menu {
            Button {
                let flag = !items.allSatisfy(\.isFlagged)
                for m in items where m.isFlagged != flag { mail.toggleFlag(m) }
            } label: {
                items.allSatisfy(\.isFlagged) ? Label("Unflag", systemImage: "flag.slash") : Label("Flag", systemImage: "flag")
            }
            Button { moving = items } label: { Label("Move to…", systemImage: "folder") }
            if !settings.data.mailTags.isEmpty {
                Menu { TagMenuItems(messages: items) } label: { Label("Tags", systemImage: "tag") }
            }
            Divider()
            Button { withAnimation { keepEmptySelection = false; picked = Set(visible) } } label: {
                Label("Select all", systemImage: "checkmark.circle")
            }
            Button { done() } label: { Label("End selection", systemImage: "xmark") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("More"))
    }

    private var viewMenu: some View {
        Menu { viewMenuItems } label: {
            Image(systemName: "rectangle.grid.1x2")
        }
        .accessibilityLabel(Text("View options"))
    }

    @ViewBuilder
    private var viewMenuItems: some View {
        @Bindable var s = settings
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
            if selection == .recent {
                Button { showRecentSettings = true } label: { Label("What this view shows…", systemImage: "slider.horizontal.3") }
            }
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
            ModuleHelpButton(module: .mail)
    }

    // MARK: iPhone header

    /// iPhone: a search field at the top (the menu for the folders in it), the folder's name small below it,
    /// and while searching the quick filters right there.
    private var phoneLayout: Bool { !Platform.isMac && UIDevice.current.userInterfaceIdiom == .phone }

    private var phoneHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { openFolders?() } label: {
                    Image(systemName: "line.3.horizontal").font(.system(size: 19, weight: .medium))
                }
                .accessibilityLabel(Text("Mailboxes"))
                TextField("Search mail", text: Binding(get: { search }, set: setSearch))
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !search.isEmpty || searchFocused {
                    Button { setSearch(""); searchFocused = false } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryText)
                    }
                    .accessibilityLabel(Text("Clear"))
                }
                Menu {
                    Button { startSelecting(nil) } label: { Label("Select", systemImage: "checkmark.circle") }
                    Button { NotificationRouter.shared.showUniversalSearch = true } label: {
                        Label("Search everything", systemImage: "sparkle.magnifyingglass")
                    }
                    Button { showFilter = true } label: { Label("Filter", systemImage: "line.3.horizontal.decrease.circle") }
                    Menu { viewMenuItems } label: { Label("View options", systemImage: "rectangle.grid.1x2") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 19, weight: .medium))
                }
                .accessibilityLabel(Text("More"))
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(theme.surface, in: Capsule())
            if searchFocused || !search.isEmpty || advanced.isActive {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        quickFilter("Unread", "envelope.badge", $advanced.unread)
                        quickFilter("Flagged", "flag", $advanced.flagged)
                        quickFilter("Attachment", "paperclip", $advanced.hasAttachments)
                        quickFilter("Tags", "tag", $advanced.tagged)
                        quickFilter("Notes", "square.and.pencil", $advanced.withNotes)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                listTitle.folder
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                ownerLabel
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background(theme.background)
    }

    private func quickFilter(_ title: LocalizedStringKey, _ icon: String, _ on: Binding<Bool>) -> some View {
        Button { withAnimation(.snappy) { on.wrappedValue.toggle() } } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(on.wrappedValue ? Color.white : theme.text)
                .background(on.wrappedValue ? theme.accent : theme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Conversations

    /// Conversations opened in the list (by the id of their newest e-mail).
    @State private var openThreads: Set<String> = []

    private func expansion(of thread: Conversation) -> Binding<Bool> {
        Binding {
            openThreads.contains(thread.id)
        } set: { open in
            if open { openThreads.insert(thread.id) } else { openThreads.remove(thread.id) }
        }
    }

    /// The row of a conversation: who wrote it and how many e-mails it holds; a tap opens or closes it.
    /// It names only the sender; every e-mail of it (the newest too) is listed below it, each with its subject,
    /// so the count matches what opens.
    private func threadHeader(_ thread: Conversation, open: Bool, colors: [UUID: Color]) -> some View {
        let latest = thread.latest
        var seen = Set<String>()
        let names = thread.messages.map(\.counterpartDisplay).filter { seen.insert($0).inserted }
        let unread = thread.messages.contains { !$0.isRead }
        let isPicked = selecting && thread.messages.allSatisfy { picked.contains($0) }
        return HStack(alignment: .center, spacing: 12) {
            ZStack {
                if isPicked {
                    Circle().fill(theme.accent)
                        .overlay { Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).foregroundStyle(.white) }
                } else {
                    Avatar(name: latest.counterpartDisplay, email: latest.counterpartAddress, size: 42)
                        .overlay(alignment: .topLeading) {
                            if unread {
                                Circle().fill(theme.accent)
                                    .frame(width: 11, height: 11)
                                    .overlay(Circle().stroke(theme.surface, lineWidth: 2))
                                    .offset(x: -3, y: -3)
                            }
                        }
                        .overlay { if selecting { Circle().stroke(theme.accent.opacity(0.55), lineWidth: 2) } }
                }
            }
            .frame(width: 42, height: 42)
            .contentShape(Circle())
            .onTapGesture { if selecting { toggle(thread.messages) } else { startSelecting(latest); picked.formUnion(thread.messages) } }
            .onLongPressGesture(minimumDuration: 0.3) {
                if selecting { toggle(thread.messages) } else { startSelecting(latest); picked.formUnion(thread.messages) }
            }
            Text(verbatim: names.prefix(3).joined(separator: ", "))
                .appFont(.headline, weight: unread ? .semibold : .regular)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(thread.messages.count, format: .number)
                .font(.caption.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(theme.accent.opacity(0.15), in: Capsule())
                .foregroundStyle(theme.accent)
                .accessibilityLabel(Text("\(thread.messages.count) messages"))
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.accent)
                .rotationEffect(.degrees(open ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy(duration: 0.25)) { expansion(of: thread).wrappedValue.toggle() } }
        .overlay(alignment: .leading) {
            if let color = colors[latest.accountID] {
                Capsule().fill(color).frame(width: 3).padding(.vertical, 4).offset(x: -10)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Mac: the e-mail in a window of its own.
    private func openInWindow(_ message: MailMessage) {
        guard message.isLive else { return }
        openWindow(id: MessageWindow.sceneID, value: message.uid)
    }

    private func messageRow(_ message: MailMessage, inThread: Bool, picked: Bool, color: Color?) -> some View {
        MessageRow(message: message, accountColor: color, previewLines: view.listPreviewLines, compact: inThread,
                   selecting: selecting, picked: picked,
                   onAvatar: { if selecting { toggle([message]) } else { startSelecting(message) } },
                   menu: selecting ? nil : { AnyView(LazyMenu { menuItems(message) }) })
            // The e-mails of an open conversation are set in from its row.
            .padding(.leading, inThread ? 18 : 0)
            .modifier(TapWhen(active: selecting) { toggle([message]) })
            // Mac: a double click opens the e-mail in a window of its own; one click shows it beside the list.
            .background { if Platform.isMac && !selecting { DoubleClickCatcher { openInWindow(message) } } }
    }

    /// The e-mail's context menu (on its text; holding the avatar starts the selection instead).
    @ViewBuilder private func menuItems(_ message: MailMessage) -> some View {
            if message.isLive {
                if Platform.isMac {
                    Button { openInWindow(message) } label: { Label("Open in new window", systemImage: "arrow.up.forward.square") }
                    Divider()
                }
                Button { setSearch("from:" + message.fromAddress) } label: {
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
                Button { startSelecting(message) } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
            }
    }
}

/// Builds the items of a menu when it opens, not with every row of the list.
private struct LazyMenu<Items: View>: View {
    @ViewBuilder let items: () -> Items
    var body: some View { items() }
}

/// The list's e-mails, worked out into conversations, groups and rows, and kept until something about them changes.
@MainActor
final class MailListCache {
    typealias Conversation = MessageListView.Conversation
    typealias MessageGroup = MessageListView.MessageGroup
    typealias ListRow = MessageListView.ListRow

    var key = 0
    var rowsKey = 0
    /// Recent e-mails: what the list has shown since it was opened, and the conditions and the day that holds for.
    var recentKey = 0
    var recentKept: Set<String> = []
    /// The e-mails that pass the search and the filter, newest first.
    var shown: [MailMessage] = []
    private(set) var groups: [MessageGroup] = []
    private(set) var rows: [ListRow] = []
    /// The uids in the order of the list, for the previous and the next e-mail.
    private(set) var order: [String] = []
    /// When this row comes into view, the next e-mails are read.
    private(set) var aheadID = ""

    /// What grouping needs to know about an e-mail. It never changes, so it is worked out once per e-mail.
    private struct Facts {
        let uid: String
        let date: Date
        let account: UUID
        let threadKey: String
        let isAnswer: Bool
        let people: Set<String>
    }
    /// By the e-mail object; the objects stay alive in `shown`.
    private var known: [ObjectIdentifier: Facts] = [:]

    private func facts(of m: MailMessage) -> Facts {
        if let old = known[ObjectIdentifier(m)] { return old }
        let subject = m.subject
        var people: Set<String> = [m.fromAddress.lowercased()]
        for address in m.toAddresses { people.insert(address.lowercased()) }
        for address in m.ccAddresses { people.insert(address.lowercased()) }
        return Facts(uid: m.uid, date: m.date, account: m.accountID, threadKey: MessageListView.cachedThreadKey(subject),
                     isAnswer: MessageListView.cachedIsAnswer(subject), people: people)
    }

    func thread(of uid: String) -> Conversation? {
        guard let m = shown.first(where: { $0.isLive && $0.uid == uid }) else { return nil }
        for group in groups {
            if let thread = group.threads.first(where: { $0.messages.contains(m) }) { return thread }
        }
        return nil
    }

    func group(own: Set<String>, conversations: Bool, by grouping: ListGrouping, calendar: Calendar, locale: Locale) {
        var next: [ObjectIdentifier: Facts] = [:]
        next.reserveCapacity(shown.count)
        for m in shown { next[ObjectIdentifier(m)] = facts(of: m) }
        known = next

        let threads = conversations ? self.conversations(own: own)
            : shown.map { Conversation(messages: [$0], id: next[ObjectIdentifier($0)]?.uid ?? "") }
        switch grouping {
        case .none:
            groups = [MessageGroup(id: "all", title: "", threads: threads)]
        case .sender:
            groups = Self.grouped(threads, prefix: "s:") { $0.latest.counterpartDisplay }
        case .date:
            var buckets = MessageListView.DateBuckets(calendar: calendar, locale: locale)
            groups = Self.grouped(threads, prefix: "d:") { buckets.title(for: next[ObjectIdentifier($0.latest)]?.date ?? .now) }
        }
        order = groups.flatMap { $0.threads.flatMap { $0.messages.compactMap { next[ObjectIdentifier($0)]?.uid } } }
    }

    private static func grouped(_ threads: [Conversation], prefix: String, title: (Conversation) -> String) -> [MessageGroup] {
        var order: [String] = []
        var map: [String: [Conversation]] = [:]
        for t in threads {
            let key = title(t)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(t)
        }
        return order.map { MessageGroup(id: prefix + $0, title: $0, threads: map[$0] ?? []) }
    }

    /// Conversations like other mail apps make them: an e-mail without Re:/AW:/Fwd: starts its own conversation,
    /// even when its subject was used before (a routine e-mail with the same subject every month is not a conversation).
    /// An answer or forward joins the latest earlier conversation with the same subject that it really belongs to:
    /// someone in it wrote or received it (the user's own addresses do not count) and it is at most 60 days older.
    private func conversations(own: Set<String>) -> [Conversation] {
        struct Thread { var messages: [MailMessage]; var last: Date }
        var threads: [Thread] = []
        // Per account and subject: the conversations so far, with who is in them and when the last e-mail came.
        var open: [String: [(index: Int, people: Set<String>, last: Date)]] = [:]
        for m in shown.reversed() {   // oldest first
            guard let f = known[ObjectIdentifier(m)] else { continue }
            guard !f.threadKey.isEmpty else { threads.append(Thread(messages: [m], last: f.date)); continue }
            let people = f.people.subtracting(own)
            let key = "\(f.account)|" + f.threadKey
            if f.isAnswer, let candidates = open[key],
               let pick = candidates.lastIndex(where: { c in
                   f.date.timeIntervalSince(c.last) < 60 * 86400 && (!c.people.isDisjoint(with: people) || people.isEmpty || c.people.isEmpty)
               }) {
                let c = candidates[pick]
                threads[c.index].messages.append(m)
                threads[c.index].last = max(threads[c.index].last, f.date)
                open[key]?[pick] = (c.index, c.people.union(people), max(c.last, f.date))
            } else {
                open[key, default: []].append((threads.count, people, f.date))
                threads.append(Thread(messages: [m], last: f.date))
            }
        }
        // Newest first, inside each conversation and in the list.
        return threads.sorted { $0.last > $1.last }.map { t in
            let newestFirst = Array(t.messages.reversed())
            return Conversation(messages: newestFirst, id: known[ObjectIdentifier(newestFirst[0])]?.uid ?? "")
        }
    }

    /// The groups as one flat list of rows.
    func flatten(open: Set<String>, older: Bool) {
        var out: [ListRow] = []
        out.reserveCapacity(shown.count + groups.count + 1)
        for (i, group) in groups.enumerated() {
            // The title of a group (Today, Yesterday, a sender) is an ordinary row with a thin line, not a section
            // header: headers that stick to the top got a blurred backing that covered the e-mails under it.
            if !group.title.isEmpty { out.append(ListRow(id: "group|" + group.id, content: .title(group.title, first: i == 0))) }
            for thread in group.threads {
                guard thread.messages.count > 1 else {
                    out.append(ListRow(id: thread.id, content: .message(thread.latest, inThread: false)))
                    continue
                }
                let isOpen = open.contains(thread.id)
                out.append(ListRow(id: "thread|" + thread.id, content: .conversation(thread, open: isOpen)))
                guard isOpen else { continue }
                for m in thread.messages {
                    guard let uid = known[ObjectIdentifier(m)]?.uid else { continue }
                    out.append(ListRow(id: uid, content: .message(m, inThread: true)))
                }
            }
        }
        aheadID = out.count > 40 ? out[out.count - 30].id : ""
        if older { out.append(ListRow(id: "older", content: .older)) }
        rows = out
    }
}

/// A tap that only exists while `active` (picking e-mails); otherwise the row behaves as usual.
private struct TapWhen: ViewModifier {
    let active: Bool
    let action: () -> Void
    func body(content: Content) -> some View {
        if active {
            content.contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            content
        }
    }
}

/// Above the list while it shows one sender's e-mails ("from:" search): who, whether the server is still searched, and ✕.
struct SenderSearchBar: View {
    let name: String
    var searching: Bool
    var onClear: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.crop.rectangle.stack")
            Text("Messages from \(name)").fontWeight(.semibold).lineLimit(1)
            if searching {
                ProgressView().controlSize(.mini)
                Text("Searching the server…").foregroundStyle(theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { withAnimation { onClear() } } label: {
                Image(systemName: "xmark.circle.fill").font(.body)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Show all messages"))
        }
        .font(.footnote)
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 16).padding(.vertical, 7)
        .background(theme.accent.opacity(0.1))
        .overlay(alignment: .bottom) { Rectangle().fill(theme.accent.opacity(0.35)).frame(height: 1) }
    }
}

struct MessageRow: View {
    let message: MailMessage
    var accountColor: Color?
    var threadCount = 1
    var previewLines = 2
    var compact = false
    /// Picking several e-mails (like Gmail): a picked e-mail shows a check mark instead of its avatar.
    var selecting = false
    var picked = false
    /// A tap or a hold on the avatar: starts the selection, or picks and unpicks while selecting.
    var onAvatar: (() -> Void)? = nil
    /// The context menu, on the text only, so holding the avatar can start the selection.
    var menu: (() -> AnyView)? = nil
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        // A row can be drawn once more after its e-mail was removed (sync, end of the undo time).
        if message.isLive { content } else { Color.clear.frame(height: 1) }
    }

    @ViewBuilder private var avatar: some View {
        let size: CGFloat = compact ? 30 : 42
        let face = ZStack {
            if picked {
                Circle().fill(theme.accent)
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.system(size: size * 0.42, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                Avatar(name: message.isOutgoing ? (ContactBook.shared.name(for: message.counterpartAddress) ?? message.counterpartAddress)
                                                 : message.senderDisplay,
                       email: message.counterpartAddress, size: size)
                    .overlay(alignment: .topLeading) {
                        if !message.isRead && settings.data.unreadMark != .envelope {
                            Circle().fill(theme.accent)
                                .frame(width: 11, height: 11)
                                .overlay(Circle().stroke(theme.surface, lineWidth: 2))
                                .offset(x: -3, y: -3)
                        }
                    }
                    .overlay {
                        // While picking, the e-mails not picked yet show an empty ring around the avatar.
                        if selecting {
                            Circle().stroke(theme.accent.opacity(0.55), lineWidth: 2)
                        }
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        if let onAvatar {
            face
                .onTapGesture(perform: onAvatar)
                .onLongPressGesture(minimumDuration: 0.3, perform: onAvatar)
                .accessibilityAddTraits(.isButton)
        } else {
            face
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 12) {
            avatar
            texts
                .modifier(OptionalContextMenu(menu: menu))
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 6)
        .overlay(alignment: .leading) {
            if let accountColor {
                Capsule().fill(accountColor).frame(width: 3).padding(.vertical, 4).offset(x: -10)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityAction(named: Text("Select")) { onAvatar?() }
    }

    private var texts: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !message.isRead && settings.data.unreadMark != .dot {
                        Image(systemName: "envelope.fill")
                            .font(.caption)
                            .foregroundStyle(theme.accent)
                            .accessibilityLabel(Text("Unread"))
                    }
                    Text(verbatim: message.counterpartDisplay)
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
                    Text(settings.listDate(message.date))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                BidiText(message.subject.isEmpty ? String(app: "(no subject)") : message.subject)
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
            .contentShape(Rectangle())
    }
}

/// A context menu only when there is one (none while e-mails are being picked).
private struct OptionalContextMenu: ViewModifier {
    let menu: (() -> AnyView)?
    func body(content: Content) -> some View {
        if let menu {
            content.contextMenu { menu() }
        } else {
            content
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

// MARK: - Search field of the list

/// iPhone and iPad: the system search field above the list, with the last searches as suggestions.
private struct SystemMailSearch: ViewModifier {
    @Binding var search: String
    @Binding var history: [String]
    @Environment(\.theme) private var theme
    @State private var active = false

    func body(content: Content) -> some View {
        // The Mac and the iPhone have a search field of their own above the list.
        if Platform.isMac || UIDevice.current.userInterfaceIdiom == .phone {
            content
        } else {
            content
                .searchableWithCancel(text: $search, isPresented: $active, prompt: Text("Search mail"))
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
        }
    }
}

/// Mac: the list's own search field (it never dims the list), with the last searches behind the clock.
/// The title of a group in the mail list (Today, Yesterday, a sender): small text and a thin line, no colour of its own.
struct GroupTitleRow: View {
    let title: String
    var first = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
                .layoutPriority(1)
            Rectangle()
                .fill(theme.separator)
                .frame(height: 1)
        }
        .padding(.top, first ? 2 : 10)
        .padding(.bottom, 0)
        .accessibilityAddTraits(.isHeader)
    }
}

struct MacListSearchField: View {
    @Binding var text: String
    @AppStorage("search.history") private var historyRaw = ""
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    private var history: [String] { historyRaw.isEmpty ? [] : historyRaw.components(separatedBy: "\u{1F}") }

    /// The last ten searches, newest first (the same list as on iPhone).
    private func remember() {
        let t = text.trimmed
        guard !t.isEmpty else { return }
        let list = [t] + history.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        historyRaw = list.prefix(10).joined(separator: "\u{1F}")
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondaryText)
            TextField("Search mail", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit(remember)
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityLabel(Text("Clear"))
            }
            if !history.isEmpty {
                Menu {
                    Section("Recent searches") {
                        ForEach(history, id: \.self) { term in
                            Button { text = term } label: { Label { Text(verbatim: term) } icon: { Image(systemName: "clock.arrow.circlepath") } }
                        }
                    }
                    Button(role: .destructive) { historyRaw = "" } label: { Text("Clear search history") }
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(theme.secondaryText)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Text("Recent searches"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(focused ? theme.accent.opacity(0.6) : .clear, lineWidth: 1.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}


/// E-mails that were being written and are kept on this device until they can be saved in Drafts on the server.
struct DeviceDraftsBar: View {
    let items: [Outbox.Item]
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                items.count == 1 ? Text("Kept on this device until it can be saved in Drafts")
                                 : Text("\(items.count) e-mails are kept on this device until they can be saved in Drafts")
            } icon: { Image(systemName: "iphone.and.arrow.forward") }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
            ForEach(items) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Group {
                            if item.message.subject.trimmed.isEmpty { Text("(No subject)") } else { BidiText(item.message.subject) }
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                        if let error = item.lastError {
                            Text(verbatim: error).font(.caption).foregroundStyle(.orange).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 6)
                    Button {
                        if let context = Outbox.shared.takeForEditing(item.id) { mail.reopenCompose = context }
                    } label: {
                        Text("Continue writing")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button(role: .destructive) { Outbox.shared.delete(item.id) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Delete"))
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accent.opacity(0.08))
    }
}

// MARK: - Folder drawer (iPhone)

private struct OpenMailFoldersKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// iPhone: opens the drawer with the folders.
    var openMailFolders: (() -> Void)? {
        get { self[OpenMailFoldersKey.self] }
        set { self[OpenMailFoldersKey.self] = newValue }
    }
}
