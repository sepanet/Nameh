import SwiftUI
import SwiftData

// MARK: - Wizard

/// "Set up an account": automatic setup, or pick e-mail, calendar or contacts and then the provider.
struct AccountSetupView: View {
    enum Route: Hashable {
        case auto
        case mail(AccountPreset)
        case dav(DavAccount.Service, DavAccount.Provider)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var open: String? = "mail"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    NavigationLink(value: Route.auto) {
                        card(icon: "arrow.triangle.2.circlepath", title: "Automatic setup",
                             subtitle: "Enter your address – Nameh finds the servers", trailing: "chevron.forward")
                    }
                    .buttonStyle(.plain)

                    expandable("mail", icon: "envelope", title: "E-mail") {
                        ForEach(AccountPreset.allCases) { p in
                            NavigationLink(value: Route.mail(p)) {
                                Tile(title: p.title, symbol: p.symbol, color: p.color)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    expandable("calendar", icon: "calendar", title: "Calendar") {
                        ForEach(DavAccount.Provider.allCases) { p in
                            NavigationLink(value: Route.dav(.calendar, p)) {
                                Tile(title: p == .custom ? "CalDAV" : p.title, symbol: Self.symbol(p, .calendar), color: Self.color(p))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    expandable("contacts", icon: "person.crop.circle", title: "Contacts") {
                        ForEach(DavAccount.Provider.allCases) { p in
                            NavigationLink(value: Route.dav(.contacts, p)) {
                                Tile(title: p == .custom ? "CardDAV" : p.title, symbol: Self.symbol(p, .contacts), color: Self.color(p))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    expandable("tasks", icon: "checklist", title: "Tasks") {
                        ForEach([DavAccount.Provider.custom, .fastmail, .fruux, .yahoo]) { p in
                            NavigationLink(value: Route.dav(.tasks, p)) {
                                Tile(title: p == .custom ? "CalDAV" : p.title, symbol: Self.symbol(p, .tasks), color: Self.color(p))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Calendars and contacts added in iOS Settings (iCloud, Google, Exchange …) appear in Nameh automatically.")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding()
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("Set up an account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .auto: AutoSetupView { dismiss() }
                case .mail(let p): AccountFormView(preset: p) { dismiss() }
                case .dav(let s, let p): DavAccountFormView(service: s, provider: p) { dismiss() }
                }
            }
        }
    }

    static func symbol(_ p: DavAccount.Provider, _ s: DavAccount.Service) -> String {
        switch p {
        case .google: "g.circle.fill"
        case .yahoo: "y.circle.fill"
        case .icloud: "icloud.fill"
        case .fruux: "f.circle.fill"
        case .fastmail: "bolt.fill"
        case .custom: s == .calendar ? "calendar" : s == .tasks ? "checklist" : "person.2.fill"
        }
    }

    static func color(_ p: DavAccount.Provider) -> Color {
        switch p {
        case .google: .blue
        case .yahoo: .purple
        case .icloud: .cyan
        case .fruux: .orange
        case .fastmail: .indigo
        case .custom: .gray
        }
    }

    private func card(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, trailing: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(theme.accent).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(theme.text)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(theme.secondaryText) }
            }
            Spacer()
            Image(systemName: trailing).font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    private func expandable<Content: View>(_ id: String, icon: String, title: LocalizedStringKey,
                                           @ViewBuilder content: () -> Content) -> some View {
        let isOpen = open == id
        return VStack(spacing: 0) {
            Button { withAnimation(.snappy) { open = isOpen ? nil : id } } label: {
                card(icon: icon, title: title, trailing: isOpen ? "chevron.up" : "chevron.down")
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
            if isOpen {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 14) { content() }
                    .padding([.horizontal, .bottom], 14)
                    .padding(.top, 4)
            }
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct Tile: View {
    let title: String
    let symbol: String
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(color.gradient, in: Circle())
            Text(verbatim: title)
                .font(.caption)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(theme.text)
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Automatic setup

struct AutoSetupView: View {
    var onDone: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @Query private var accounts: [MailAccount]

    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var searching = false
    @State private var found: DiscoveredSettings?
    @State private var wanted = DavAutoSetup.Wanted()
    @State private var working = false
    @State private var errorText: String?
    @State private var notes: [String] = []

    private var prefill: AccountFormView.Prefill {
        .init(name: name, email: email.trimmed, password: password, settings: found)
    }

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: $name)
                TextField("E-mail address", text: $email)
                    .keyboardType(.emailAddress).textContentType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                    .onChange(of: email) { found = nil }
                SecureField("Password or app password", text: $password)
                    .environment(\.layoutDirection, .leftToRight)
            } footer: {
                Text("Nameh looks up the servers in Thunderbird's provider database, the domain's own settings and its DNS records (MX, SRV).")
            }
            .listRowBackground(theme.surface)

            if let f = found {
                if let preset = f.preset, preset.supportsOAuth {
                    Section {
                        NavigationLink {
                            AccountFormView(preset: preset, prefill: .init(name: name, email: email.trimmed), onDone: onDone)
                        } label: {
                            Label { Text("Continue with \(preset.title) sign-in") } icon: { Image(systemName: "person.badge.key") }
                        }
                    } footer: {
                        Text("Recommended for this provider. You can also connect below with an app password.")
                    }
                    .listRowBackground(theme.surface)
                }

                Section {
                    LabeledContent("Incoming") { serverText(f.kind == .pop3 ? "POP3" : "IMAP", f.inHost, f.inPort, f.inSecurity) }
                    LabeledContent("Outgoing") { serverText("SMTP", f.outHost, f.outPort, f.outSecurity) }
                    LabeledContent("Username") { Text(verbatim: f.username).environment(\.layoutDirection, .leftToRight) }
                    NavigationLink {
                        AccountFormView(preset: f.kind == .pop3 ? .pop3 : .imap, prefill: prefill, onDone: onDone)
                    } label: {
                        Label("Edit settings", systemImage: "slider.horizontal.3")
                    }
                } header: {
                    Text("Found settings")
                } footer: {
                    Text(verbatim: f.source)
                }
                .listRowBackground(theme.surface)

                if f.davProvider != .google {
                    AlsoSetUpSection(wanted: $wanted)
                } else {
                    Section {
                        Text("Add Google Calendar and Contacts under Calendar › Google and Contacts › Google.")
                            .font(.footnote).foregroundStyle(theme.secondaryText)
                    }
                    .listRowBackground(theme.surface)
                }
            }

            Section {
                Button {
                    Task { found == nil ? await search() : await connect() }
                } label: {
                    HStack {
                        Spacer()
                        if searching || working { ProgressView() } else { Text(found == nil ? "Continue" : "Connect") }
                        Spacer()
                    }
                }
                .disabled(searching || working || !email.contains("@") || (found != nil && password.isEmpty))
            }
            .listRowBackground(theme.surface)

            if let errorText {
                Section { Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle("Automatic setup")
    }

    private func serverText(_ proto: String, _ host: String, _ port: Int, _ security: ConnectionSecurity) -> some View {
        Text(verbatim: "\(proto) · \(host):\(port) · \(security.title)")
            .font(.footnote)
            .environment(\.layoutDirection, .leftToRight)
    }

    private func search() async {
        searching = true
        errorText = nil
        found = await AutoConfig.discover(email: email)
        searching = false
    }

    private func connect() async {
        guard let f = found else { return }
        working = true
        errorText = nil
        defer { working = false }
        let address = email.trimmed
        let account = MailAccount(displayName: name, email: address, username: f.username.isEmpty ? address : f.username,
                                  kind: f.kind, incomingHost: f.inHost, incomingPort: f.inPort, incomingSecurity: f.inSecurity,
                                  outgoingHost: f.outHost, outgoingPort: f.outPort, outgoingSecurity: f.outSecurity,
                                  colorHex: ["#3B5BDB", "#E8590C", "#2B8A3E", "#862E9C", "#C92A2A", "#0B7285"][accounts.count % 6],
                                  sortOrder: accounts.count)
        Keychain.set(password, for: account.secretKey)
        do {
            try await MailStore.testConnection(account.snapshot)
        } catch {
            Keychain.delete(account.secretKey)
            errorText = error.localizedDescription
            return
        }
        context.insert(account)
        try? context.save()

        if f.davProvider != .google {
            _ = await DavAutoSetup.setUp(wanted, email: address, username: account.username, password: password, mailHost: f.inHost,
                                         provider: f.davProvider, caldav: f.caldav, carddav: f.carddav, colorHex: account.colorHex)
        }
        await mail.refresh(accountID: account.id)
        onDone()
    }
}

// MARK: - Calendar / contacts account

struct DavAccountFormView: View {
    let service: DavAccount.Service
    let provider: DavAccount.Provider
    var onDone: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL

    @State private var username = ""
    @State private var password = ""
    @State private var server = ""
    @State private var showServer = false
    @State private var working = false
    @State private var errorText: String?

    var body: some View {
        Form {
            if provider == .google {
                Section {
                    Button { Task { await googleSignIn() } } label: {
                        HStack { Spacer(); if working { ProgressView() } else { Label("Sign in with Google", systemImage: "person.badge.key") }; Spacer() }
                    }
                    .disabled(working)
                } footer: {
                    Text("Uses the Google OAuth client ID from Settings › Accounts › Advanced. In Google Cloud, enable the CalDAV API (for calendars) for that project.")
                }
                .listRowBackground(theme.surface)
            } else {
                Section {
                    TextField(provider == .custom ? LocalizedStringKey("Username") : LocalizedStringKey("E-mail address"), text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                    SecureField(provider == .custom ? LocalizedStringKey("Password") : LocalizedStringKey("App-specific password"), text: $password)
                        .environment(\.layoutDirection, .leftToRight)
                    if let help = provider.passwordHelpURL {
                        Button { openURL(help) } label: { Label("Create an app-specific password", systemImage: "key") }
                    }
                } footer: {
                    if provider == .icloud {
                        Text("iCloud needs an app-specific password: account.apple.com › Sign-In and Security › App-Specific Passwords.")
                    }
                }
                .listRowBackground(theme.surface)

                Section {
                    if provider == .custom {
                        TextField("Server address", text: $server, prompt: Text(verbatim: "https://dav.example.com"))
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        DisclosureGroup("Server settings", isExpanded: $showServer) {
                            TextField("Server address", text: $server)
                                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                } footer: {
                    if provider == .custom {
                        Text("Nextcloud, Radicale, Baïkal, Synology, mailbox.org, Posteo and other servers. The address of the server is enough; Nameh finds the calendars or address books.")
                    }
                }
                .listRowBackground(theme.surface)

                Section {
                    Button { Task { await connect() } } label: {
                        HStack { Spacer(); if working { ProgressView() } else { Text("Connect") }; Spacer() }
                    }
                    .disabled(working || username.isEmpty || password.isEmpty || server.isEmpty)
                }
                .listRowBackground(theme.surface)
            }

            if let errorText {
                Section { Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle(Text(verbatim: "\(provider == .custom ? (service == .contacts ? "CardDAV" : "CalDAV") : provider.title)"))
        .onAppear { if server.isEmpty { server = provider.server(service) } }
    }

    private func finish(_ account: DavAccount, password: String?) async {
        var account = account
        do {
            let found = try await DAVClient(account: account, password: password).discover()
            guard !found.isEmpty else {
                switch service {
                case .calendar: errorText = String(localized: "No calendars were found on this server.")
                case .contacts: errorText = String(localized: "No address books were found on this server.")
                case .tasks: errorText = String(localized: "No task lists were found on this server.")
                }
                return
            }
            account.collections = found
            if let password { Keychain.set(password, for: account.secretKey) }
            DavStore.shared.add(account)
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func connect() async {
        working = true
        errorText = nil
        defer { working = false }
        let account = DavAccount(service: service, provider: provider, name: username.trimmed,
                                 serverURL: server.trimmed, username: username.trimmed)
        await finish(account, password: password)
    }

    private func googleSignIn() async {
        working = true
        errorText = nil
        defer { working = false }
        do {
            let token = try await OAuthManager.shared.signIn(.googleDAV)
            let address = token.email ?? ""
            let account = DavAccount(service: service, provider: .google, name: address,
                                     serverURL: provider.server(service), username: address, colorHex: "#1C7ED6")
            OAuthManager.shared.save(token, key: account.secretKey)
            await finish(account, password: nil)
            if errorText != nil { Keychain.delete(account.secretKey) }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Edit

struct DavAccountEditView: View {
    let accountID: UUID
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var working = false
    @State private var errorText: String?
    @State private var confirmDelete = false
    @State private var newPassword = ""

    private var account: DavAccount? { settings.data.davAccounts.first { $0.id == accountID } }

    var body: some View {
        Form {
            if let account {
                Section {
                    LabeledContent("Service", value: account.provider.title)
                    LabeledContent("Username") { Text(verbatim: account.username).environment(\.layoutDirection, .leftToRight) }
                    ColorPicker("Color", selection: Binding(get: { Color(hex: account.colorHex) }, set: { c in
                        var a = account; a.colorHex = c.hexString; DavStore.shared.update(a)
                    }), supportsOpacity: false)
                }
                .listRowBackground(theme.surface)

                Section {
                    ForEach(account.collections) { c in
                        Toggle(isOn: Binding(get: { c.enabled }, set: { on in
                            var a = account
                            if let i = a.collections.firstIndex(of: c) { a.collections[i].enabled = on }
                            DavStore.shared.update(a)
                            if a.service == .contacts { Task { await DavStore.shared.refreshContacts() } }
                        })) {
                            Label {
                                Text(verbatim: c.name)
                            } icon: {
                                Circle().fill(Color(hex: c.colorHex ?? account.colorHex)).frame(width: 12, height: 12)
                            }
                        }
                    }
                    Button { Task { await rediscover(account) } } label: {
                        HStack { Label("Refresh list", systemImage: "arrow.clockwise"); if working { Spacer(); ProgressView() } }
                    }
                } header: {
                    switch account.service {
                    case .calendar: Text("Calendars")
                    case .contacts: Text("Address books")
                    case .tasks: Text("Task lists")
                    }
                }
                .listRowBackground(theme.surface)

                if !account.usesOAuth {
                    Section {
                        SecureField("New password", text: $newPassword)
                            .environment(\.layoutDirection, .leftToRight)
                            .onSubmit {
                                if !newPassword.isEmpty { Keychain.set(newPassword, for: account.secretKey); DavStore.shared.invalidate() }
                            }
                    }
                    .listRowBackground(theme.surface)
                }

                if let error = errorText ?? DavStore.shared.errors[account.id] {
                    Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                        .listRowBackground(theme.surface)
                }

                Section {
                    Button("Delete account", role: .destructive) { confirmDelete = true }
                }
                .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle(Text(verbatim: account?.name ?? ""))
        .onDisappear {
            if let account, !newPassword.isEmpty { Keychain.set(newPassword, for: account.secretKey); DavStore.shared.invalidate() }
        }
        .confirmationDialog("Delete this account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let account { DavStore.shared.remove(account) }
                dismiss()
            }
        }
    }

    private func rediscover(_ account: DavAccount) async {
        working = true
        errorText = nil
        defer { working = false }
        do {
            let found = try await DAVClient(account: account).discover()
            var a = account
            let old = Dictionary(account.collections.map { ($0.url, $0.enabled) }, uniquingKeysWith: { a, _ in a })
            a.collections = found.map { var c = $0; c.enabled = old[c.url] ?? true; return c }
            DavStore.shared.update(a)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// "Also set up": calendars, contacts and task lists from the same server, with the same address and password.
struct AlsoSetUpSection: View {
    @Binding var wanted: DavAutoSetup.Wanted
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            Toggle(isOn: $wanted.calendars) { Label("Calendars", systemImage: "calendar") }
            Toggle(isOn: $wanted.contacts) { Label("Contacts", systemImage: "person.crop.circle") }
            Toggle(isOn: $wanted.tasks) { Label("Tasks", systemImage: "checklist") }
        } header: {
            Text("Also set up")
        } footer: {
            Text("Nameh looks for them on the same server with the same address and password (CalDAV and CardDAV, as on SOGo, Nextcloud or Fastmail) and adds what it finds. Which calendars, address books and lists are shown can be changed later in Settings › Accounts.")
        }
        .listRowBackground(theme.surface)
    }
}
