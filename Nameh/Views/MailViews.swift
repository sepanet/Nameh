import SwiftUI
import SwiftData

struct MailRootView: View {
    @Environment(MailStore.self) private var mail
    @State private var selectedMessage: MailMessage?
    @State private var compactColumn: NavigationSplitViewColumn = .content
    @State private var search = ""
    @State private var composing: ComposeContext?

    var body: some View {
        @Bindable var mail = mail
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            MailboxSidebar(selection: $mail.selection)
        } content: {
            MessageListView(selection: mail.selection ?? .allInboxes, selectedMessage: $selectedMessage, search: search)
                .searchable(text: $search, prompt: Text("Search mail"))
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { composing = ComposeContext() } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .accessibilityLabel(Text("New message"))
                    }
                }
        } detail: {
            if let message = selectedMessage {
                MessageDetailView(message: message) { selectedMessage = nil }
                    .id(message.uid)
            } else {
                ContentUnavailableView("No message selected", systemImage: "envelope.open")
            }
        }
        .sheet(item: $composing) { ComposeView(context: $0) }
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

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("All Inboxes", systemImage: "tray.2").tag(MailboxSelection.allInboxes)
                Label("Flagged", systemImage: "flag").tag(MailboxSelection.flagged)
            }
            .listRowBackground(theme.surface)

            ForEach(accounts) { account in
                let boxes = mail.mailboxes[account.id] ?? []
                let main = boxes.filter { $0.role != .other }
                let others = boxes.filter { $0.role == .other }
                Section(isExpanded: expansion("account", account.id, default: true)) {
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
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: account.colorHex)).frame(width: 8, height: 8)
                        Text(account.displayName.isEmpty ? account.email : account.displayName)
                        if mail.syncing.contains(account.id) { ProgressView().controlSize(.mini) }
                    }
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
        .sheet(isPresented: $addingAccount) { AccountSetupView() }
    }

    private func row(_ box: RemoteMailbox, account: MailAccount) -> some View {
        HStack {
            Label { box.title } icon: { Image(systemName: box.role.symbol) }
                .padding(.leading, CGFloat(min(box.depth, 4)) * 18)
            Spacer()
            if box.unread > 0 {
                Text(box.unread, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .tag(MailboxSelection.mailbox(account: account.id, id: box.id, role: box.role))
    }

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
    @Environment(\.theme) private var theme
    @Query private var messages: [MailMessage]
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Binding var selectedMessage: MailMessage?
    let selection: MailboxSelection
    let search: String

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
        }
        _messages = Query(filter: predicate, sort: \MailMessage.date, order: .reverse)
    }

    private var filtered: [MailMessage] {
        let q = search.trimmed.persianNormalized
        guard !q.isEmpty else { return messages }
        return messages.filter { m in
            [m.subject, m.senderDisplay, m.fromAddress, m.preview].contains { $0.persianNormalized.localizedCaseInsensitiveContains(q) }
        }
    }

    private var accountColors: [UUID: Color] {
        Dictionary(accounts.map { ($0.id, Color(hex: $0.colorHex)) }, uniquingKeysWith: { a, _ in a })
    }

    private var title: Text {
        switch selection {
        case .allInboxes: Text("All Inboxes")
        case .flagged: Text("Flagged")
        case .mailbox(let accountID, let id, _):
            mail.mailboxes[accountID]?.first { $0.id == id }?.title ?? Text(verbatim: id)
        }
    }

    var body: some View {
        List(selection: $selectedMessage) {
            ForEach(filtered) { message in
                MessageRow(message: message,
                           accountColor: accounts.count > 1 ? accountColors[message.accountID] : nil)
                    .tag(message)
                    .listRowBackground(selectedMessage == message ? theme.accent.opacity(0.14) : theme.surface)
                    .listRowSeparatorTint(theme.separator)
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
        .listStyle(.plain)
        .themedList(theme)
        .overlay {
            if filtered.isEmpty {
                if accounts.isEmpty {
                    ContentUnavailableView("Welcome to Nameh", systemImage: "envelope.badge.person.crop",
                                           description: Text("Add an e-mail account from the Mailboxes list to get started."))
                } else if search.isEmpty {
                    ContentUnavailableView("No messages", systemImage: "tray")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle(title)
        .refreshable { await mail.refreshCurrent() }
        .task(id: selection) { await mail.selectionChanged(selection) }
    }
}

struct MessageRow: View {
    let message: MailMessage
    var accountColor: Color?
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(name: message.senderDisplay, email: message.fromAddress, size: 42)
                .overlay(alignment: .topLeading) {
                    if !message.isRead {
                        Circle().fill(theme.accent)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(theme.surface, lineWidth: 2))
                            .offset(x: -3, y: -3)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: message.senderDisplay)
                        .appFont(.headline, weight: message.isRead ? .regular : .semibold)
                        .lineLimit(1)
                    Spacer(minLength: 6)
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
                if !message.preview.isEmpty {
                    BidiText(message.preview)
                        .appFont(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(2)
                }
                if !message.comments.isEmpty || message.translatedText != nil {
                    HStack(spacing: 10) {
                        if !message.comments.isEmpty {
                            Label { Text(message.comments.count, format: .number) } icon: { Image(systemName: "text.bubble") }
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
