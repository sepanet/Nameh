import SwiftUI
import SwiftData
import Contacts

// MARK: - Contacts module

/// Everyone in the chosen address books: this device, CardDAV accounts (SOGo, Nextcloud, iCloud …) and,
/// if wanted, the people the user wrote to. Which ones is set in Settings › Contacts.
struct ContactsScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var search = ""
    @State private var searchActive = false
    @State private var showSettings = false
    @State private var refreshing = false

    private var book: ContactBook { .shared }

    private var shown: [ContactBook.Person] {
        let q = search.trimmed.lowercased().persianNormalized
        guard !q.isEmpty else { return book.people }
        let digits = q.filter(\.isNumber)
        return book.people.filter { p in
            p.display.lowercased().persianNormalized.contains(q)
                || p.organization.lowercased().persianNormalized.contains(q)
                || p.emails.contains { $0.lowercased().contains(q) }
                || (!digits.isEmpty && p.phones.contains { $0.filter(\.isNumber).contains(digits) })
        }
    }

    /// The people under their first letter ("#" for names that start with something else).
    private var groups: [(letter: String, people: [ContactBook.Person])] {
        var order: [String] = []
        var byLetter: [String: [ContactBook.Person]] = [:]
        for p in shown {
            let first = p.display.trimmed.first
            let letter = first.map { $0.isLetter ? String($0).uppercased() : "#" } ?? "#"
            if byLetter[letter] == nil { order.append(letter) }
            byLetter[letter, default: []].append(p)
        }
        let sorted = order.filter { $0 != "#" } + (order.contains("#") ? ["#"] : [])
        return sorted.map { ($0, byLetter[$0] ?? []) }
    }

    private var needsAccess: Bool {
        book.authorization == .notDetermined && book.shows(ContactBook.deviceSource)
    }

    var body: some View {
        NavigationStack {
            List {
                if needsAccess {
                    Section {
                        Button {
                            Task { await book.requestAccess(context: context) }
                        } label: {
                            Label("Show the contacts of this device", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    } footer: {
                        Text("Nameh only reads them, on this device.")
                    }
                    .listRowBackground(theme.surface)
                }
                ForEach(groups, id: \.letter) { group in
                    Section {
                        ForEach(group.people) { p in
                            NavigationLink(value: p) { row(p) }
                        }
                    } header: {
                        Text(verbatim: group.letter)
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .overlay {
                if book.people.isEmpty && !needsAccess {
                    ContentUnavailableView {
                        Label("No contacts", systemImage: "person.2")
                    } description: {
                        Text("Allow access to the contacts of this device, or add an address book (CardDAV) in Settings › Contacts.")
                    } actions: {
                        Button("Contact settings") { showSettings = true }.buttonStyle(.borderedProminent)
                    }
                } else if !search.isEmpty && shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchableWithCancel(text: $search, isPresented: $searchActive, prompt: Text("Search contacts"))
            .navigationTitle("Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ContactBook.Person.self) { ContactDetailView(person: $0) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { Task { await refresh() } } label: {
                        if refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .accessibilityLabel(Text("Refresh"))
                    Menu {
                        Button { showSettings = true } label: { Label("Contact settings", systemImage: "gearshape") }
                        ModuleHelpButton(module: .contacts)
                    } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel(Text("Contact settings"))
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    ContactSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
                }
                .environment(\.theme, theme)
                .environment(settings)
            }
            .refreshable { await refresh() }
            .task { book.loadIfNeeded(context: context) }
            .onChange(of: settings.data.hiddenContactSources) { book.reload(context: context) }
        }
    }

    private func row(_ p: ContactBook.Person) -> some View {
        HStack(spacing: 12) {
            ContactAvatar(name: p.display, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                BidiText(p.display).appFont(.body).lineLimit(1)
                let detail = p.name.isEmpty ? (p.emails.first ?? "") : (p.organization.isEmpty ? (p.emails.first ?? p.phones.first ?? "") : p.organization)
                if !detail.isEmpty && detail != p.display {
                    BidiText(detail).appFont(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                }
            }
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 2)
    }

    private func refresh() async {
        refreshing = true
        await DavStore.shared.refreshContacts()
        book.reload(context: context)
        refreshing = false
    }
}

/// A round picture with the initials of a name.
struct ContactAvatar: View {
    let name: String
    var size: CGFloat = 36
    @Environment(\.theme) private var theme

    private var initials: String {
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    var body: some View {
        Text(verbatim: initials)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(theme.accent.gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One contact: write an e-mail, call, send a message, copy.
struct ContactDetailView: View {
    let person: ContactBook.Person
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    ContactAvatar(name: person.display, size: 76)
                    BidiText(person.display).font(.title2.weight(.semibold))
                    if !person.organization.isEmpty && person.organization != person.display {
                        BidiText(person.organization).font(.subheadline).foregroundStyle(theme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            if !person.emails.isEmpty {
                Section("E-mail") {
                    ForEach(person.emails, id: \.self) { address in
                        HStack {
                            Text(verbatim: address)
                                .textSelection(.enabled)
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                            Button { write(to: address) } label: { Image(systemName: "square.and.pencil") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(Text("New message"))
                        }
                        .contextMenu {
                            Button { write(to: address) } label: { Label("New message", systemImage: "square.and.pencil") }
                            Button { UIPasteboard.general.string = address } label: { Label("Copy", systemImage: "doc.on.doc") }
                        }
                    }
                }
                .listRowBackground(theme.surface)
            }

            if !person.phones.isEmpty {
                Section("Phone") {
                    ForEach(person.phones, id: \.self) { phone in
                        HStack(spacing: 16) {
                            Text(verbatim: phone)
                                .textSelection(.enabled)
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                            if !Platform.isMac {
                                Button { open("tel:", phone) } label: { Image(systemName: "phone") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(Text("Call"))
                            }
                            Button { open("sms:", phone) } label: { Image(systemName: "message") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(Text("Message"))
                        }
                        .contextMenu {
                            Button { UIPasteboard.general.string = phone } label: { Label("Copy", systemImage: "doc.on.doc") }
                        }
                    }
                }
                .listRowBackground(theme.surface)
            }

            Section {
                LabeledContent("From", value: ContactBook.shared.sourceName(person.source))
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle(Text(verbatim: person.display))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func write(to address: String) {
        var c = ComposeContext()
        c.to = person.name.isEmpty ? address : "\(person.name) <\(address)>"
        mail.reopenCompose = c
    }

    private func open(_ scheme: String, _ number: String) {
        let digits = number.filter { $0.isNumber || $0 == "+" }
        if let url = URL(string: scheme + digits) { openURL(url) }
    }
}

// MARK: - Settings › Contacts

/// Which address books Contacts and the address suggestions use, and the CardDAV accounts.
struct ContactSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context

    private func shown(_ source: String) -> Binding<Bool> {
        Binding(get: { !settings.data.hiddenContactSources.contains(source) }, set: { on in
            var hidden = settings.data.hiddenContactSources
            hidden.removeAll { $0 == source }
            if !on { hidden.append(source) }
            settings.data.hiddenContactSources = hidden
            ContactBook.shared.reload(context: context)
        })
    }

    private var cardDAV: [DavAccount] { settings.data.davAccounts.filter { $0.service == .contacts } }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: shown(ContactBook.deviceSource)) {
                    Label("Contacts on this device", systemImage: "iphone")
                }
                ForEach(cardDAV) { account in
                    Toggle(isOn: shown(ContactBook.davSource(account.id))) {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: account.name.isEmpty ? account.username : account.name)
                                Text(verbatim: account.provider == .custom ? "CardDAV" : account.provider.title)
                                    .font(.caption).foregroundStyle(theme.secondaryText)
                            }
                        } icon: {
                            Image(systemName: "person.crop.circle").foregroundStyle(Color(hex: account.colorHex))
                        }
                    }
                }
                Toggle(isOn: shown(ContactBook.mailSource)) {
                    Label("People you wrote to", systemImage: "envelope")
                }
            } header: {
                Text("Show contacts from")
            } footer: {
                Text("Used by Contacts and by the address suggestions while you write. Contacts of iCloud, Google or Exchange accounts added in the system settings are part of the contacts on this device.")
            }
            .listRowBackground(theme.surface)

            if ContactBook.shared.authorization == .denied {
                Section {
                    Button("Open system settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } footer: {
                    Text("Nameh may not read the contacts of this device. Allow it in the system settings.")
                }
                .listRowBackground(theme.surface)
            } else if ContactBook.shared.authorization == .notDetermined {
                Section {
                    Button("Allow access to contacts") {
                        Task { await ContactBook.shared.requestAccess(context: context) }
                    }
                }
                .listRowBackground(theme.surface)
            }

            Section {
                ForEach(cardDAV) { account in
                    NavigationLink { DavAccountEditView(accountID: account.id) } label: {
                        Text(verbatim: account.name.isEmpty ? account.username : account.name)
                    }
                }
                NavigationLink {
                    DavAccountFormView(service: .contacts, provider: .custom) {}
                } label: {
                    Label("Add an address book (CardDAV)", systemImage: "plus.circle")
                }
            } header: {
                Text("Address books")
            } footer: {
                Text("An e-mail account set up with “Automatic setup” adds its address book by itself when the server has one.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Contacts")
        .navigationBarTitleDisplayMode(.inline)
    }
}
