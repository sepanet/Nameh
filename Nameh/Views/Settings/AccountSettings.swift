import SwiftUI
import SwiftData

struct AccountsSettingsView: View {
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var adding = false

    /// The default sender; an unknown or empty value shows the first account, which is what is used then.
    private var sender: Binding<String> {
        Binding(get: {
            let v = settings.data.defaultSendAccount
            if v == "ask" || accounts.contains(where: { $0.id.uuidString == v }) { return v }
            return accounts.first?.id.uuidString ?? ""
        }, set: { settings.data.defaultSendAccount = $0 })
    }

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ForEach(accounts) { account in
                    NavigationLink { AccountEditView(account: account) } label: {
                        HStack(spacing: 12) {
                            Avatar(name: account.displayName, email: account.email, size: 34)
                            VStack(alignment: .leading) {
                                Text(verbatim: account.displayName.isEmpty ? account.email : account.displayName)
                                Text(verbatim: "\(account.email.isolatedLTR) · \(account.kind.title)")
                                    .font(.caption).foregroundStyle(theme.secondaryText)
                            }
                        }
                    }
                }
                .onDelete { offsets in offsets.map { accounts[$0] }.forEach(mail.removeAccount) }
                Button { adding = true } label: { Label("Add account", systemImage: "plus.circle.fill") }
            }
            .listRowBackground(theme.surface)

            if accounts.count > 1 {
                Section {
                    Picker(selection: sender) {
                        ForEach(accounts) { a in Text(verbatim: a.email).tag(a.id.uuidString) }
                        Text("None – ask every time").tag("ask")
                    } label: {
                        Label("Send new e-mails from", systemImage: "paperplane")
                    }
                } footer: {
                    Text("Replies and forwards are always sent from the account the e-mail came to.")
                }
                .listRowBackground(theme.surface)
            }

            if !settings.data.davAccounts.isEmpty {
                Section {
                    ForEach(settings.data.davAccounts) { account in
                        NavigationLink { DavAccountEditView(accountID: account.id) } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(verbatim: account.name.isEmpty ? account.username : account.name)
                                    Text(verbatim: "\(account.provider.title) · \(account.collections.filter(\.enabled).count)/\(account.collections.count)")
                                        .font(.caption).foregroundStyle(theme.secondaryText)
                                }
                            } icon: {
                                Image(systemName: account.service == .calendar ? "calendar" : account.service == .tasks ? "checklist" : "person.crop.circle")
                                    .foregroundStyle(Color(hex: account.colorHex))
                            }
                        }
                    }
                } header: {
                    Text("Calendars, contacts & tasks")
                } footer: {
                    Text("Calendars and contacts added in iOS Settings appear automatically as well.")
                }
                .listRowBackground(theme.surface)
            }

            Section {
                TextField("Google OAuth client ID (iOS)", text: $s.data.googleClientID,
                          prompt: Text("Built in (leave empty)"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Microsoft application (client) ID", text: $s.data.microsoftClientID,
                          prompt: Text("Built in (leave empty)"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Microsoft redirect URI", text: $s.data.microsoftRedirectURI)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Advanced: OAuth apps")
            } footer: {
                Text("Needed only for Gmail API and Microsoft Graph sign-in. IMAP with an app password works without them. Google and Microsoft sign-in work without entering anything; Nameh has its own app IDs built in.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Accounts")
        .sheet(isPresented: $adding) { AccountSetupView().environment(\.theme, theme).appObjects() }
    }
}

// MARK: - Setup wizard

enum AccountPreset: String, CaseIterable, Identifiable, Hashable {
    case gmail, outlook, icloud, yahoo, fastmail, imap, pop3, jmap
    var id: String { rawValue }

    var title: String {
        switch self {
        case .gmail: "Gmail"
        case .outlook: "Outlook / Microsoft 365"
        case .icloud: "iCloud Mail"
        case .yahoo: "Yahoo Mail"
        case .fastmail: "Fastmail"
        case .imap: "IMAP"
        case .pop3: "POP3"
        case .jmap: "JMAP"
        }
    }
    var subtitle: LocalizedStringKey {
        switch self {
        case .gmail: "Google sign-in or app password"
        case .outlook: "Microsoft sign-in or app password"
        case .icloud: "App-specific password"
        case .yahoo: "App password"
        case .fastmail: "JMAP with API token"
        case .imap: "Any provider, with SMTP for sending"
        case .pop3: "Download only, with SMTP for sending"
        case .jmap: "Modern JSON mail protocol"
        }
    }
    var symbol: String {
        switch self {
        case .gmail: "envelope.fill"
        case .outlook: "envelope.badge.fill"
        case .icloud: "icloud.fill"
        case .yahoo: "envelope.open.fill"
        case .fastmail: "bolt.fill"
        case .imap, .pop3: "server.rack"
        case .jmap: "network"
        }
    }
    var color: Color {
        switch self {
        case .gmail: .red
        case .outlook: .blue
        case .icloud: .cyan
        case .yahoo: .purple
        case .fastmail: .indigo
        default: .gray
        }
    }
    var supportsOAuth: Bool { self == .gmail || self == .outlook }

    /// kind, incoming host/port/security, outgoing host/port/security, JMAP URL
    var defaults: (MailProtocolKind, String, Int, ConnectionSecurity, String, Int, ConnectionSecurity, String) {
        switch self {
        case .gmail: (.imap, "imap.gmail.com", 993, .ssl, "smtp.gmail.com", 465, .ssl, "")
        case .outlook: (.imap, "outlook.office365.com", 993, .ssl, "smtp-mail.outlook.com", 587, .startTLS, "")
        case .icloud: (.imap, "imap.mail.me.com", 993, .ssl, "smtp.mail.me.com", 587, .startTLS, "")
        case .yahoo: (.imap, "imap.mail.yahoo.com", 993, .ssl, "smtp.mail.yahoo.com", 465, .ssl, "")
        case .fastmail: (.jmap, "", 0, .ssl, "", 0, .ssl, "https://api.fastmail.com/jmap/session")
        case .imap: (.imap, "", 993, .ssl, "", 465, .ssl, "")
        case .pop3: (.pop3, "", 995, .ssl, "", 465, .ssl, "")
        case .jmap: (.jmap, "", 0, .ssl, "", 0, .ssl, "https://")
        }
    }
}

struct AccountFormView: View {
    let preset: AccountPreset
    /// Values found by automatic setup.
    var prefill: Prefill? = nil
    var onDone: () -> Void

    struct Prefill: Hashable {
        var name = ""
        var email = ""
        var password = ""
        var settings: DiscoveredSettings?
    }

    @Environment(\.modelContext) private var context
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @Query private var accounts: [MailAccount]

    @State private var useOAuth = true
    @State private var name = ""
    @State private var email = ""
    @State private var username = ""
    @State private var password = ""
    @State private var kind: MailProtocolKind = .imap
    @State private var inHost = ""
    @State private var inPort = 993
    @State private var inSecurity: ConnectionSecurity = .ssl
    @State private var outHost = ""
    @State private var outPort = 465
    @State private var outSecurity: ConnectionSecurity = .ssl
    @State private var jmapURL = ""
    @State private var showServers = false
    @State private var working = false
    @State private var errorText: String?
    @State private var wanted = DavAutoSetup.Wanted()

    private let colors = ["#3B5BDB", "#E8590C", "#2B8A3E", "#862E9C", "#C92A2A", "#0B7285"]

    var body: some View {
        Form {
            if preset.supportsOAuth {
                Section {
                    Picker("Sign-in method", selection: $useOAuth) {
                        Text(preset == .gmail ? LocalizedStringKey("Google sign-in") : LocalizedStringKey("Microsoft sign-in")).tag(true)
                        Text("App password (IMAP)").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(theme.surface)
            }

            if preset.supportsOAuth && useOAuth {
                Section {
                    Button { Task { await signInWithOAuth() } } label: {
                        HStack {
                            Spacer()
                            if working { ProgressView() } else {
                                Label(preset == .gmail ? LocalizedStringKey("Sign in with Google") : LocalizedStringKey("Sign in with Microsoft"), systemImage: "person.badge.key")
                            }
                            Spacer()
                        }
                    }
                    .disabled(working)
                } footer: {
                    Text("You'll be taken to the provider's secure sign-in page. Nameh never sees your password.")
                }
                .listRowBackground(theme.surface)
            } else {
                Section {
                    TextField("Your name", text: $name)
                    TextField("E-mail address", text: $email)
                        .keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                        .onChange(of: email) { guessServers() }
                    if kind != .jmap {
                        TextField("Username", text: $username, prompt: Text("Username (if not the e-mail address)"))
                            .textContentType(.username)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    SecureField(kind == .jmap ? LocalizedStringKey("API token") : LocalizedStringKey("Password or app password"), text: $password)
                        .environment(\.layoutDirection, .leftToRight)
                }
                .listRowBackground(theme.surface)

                Section {
                    DisclosureGroup("Server settings", isExpanded: $showServers) {
                        if kind == .jmap {
                            TextField("Session URL", text: $jmapURL)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        } else {
                            serverFields(kind == .pop3 ? LocalizedStringKey("Incoming (POP3)") : LocalizedStringKey("Incoming (IMAP)"), host: $inHost, port: $inPort, security: $inSecurity)
                            serverFields("Outgoing (SMTP)", host: $outHost, port: $outPort, security: $outSecurity)
                        }
                    }
                }
                .listRowBackground(theme.surface)

                if preset == .imap || preset == .pop3 {
                    AlsoSetUpSection(wanted: $wanted)
                }

                Section {
                    Button { Task { await savePasswordAccount() } } label: {
                        HStack { Spacer(); if working { ProgressView() } else { Text("Connect") }; Spacer() }
                    }
                    .disabled(working || email.isEmpty || password.isEmpty)
                } footer: {
                    if !email.isEmpty && !email.contains("@") {
                        Text("“E-mail address” should be the address people write to (name@example.com). Put a login name that differs from it under Username.")
                    }
                }
                .listRowBackground(theme.surface)
            }

            if let errorText {
                Section { Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle(Text(verbatim: preset.title))
        .onAppear(perform: applyDefaults)
        // Choosing a security type fills in its standard port (unless the user typed a custom one).
        .onChange(of: inSecurity) { _, new in
            if Self.standardIncoming.contains(inPort) || inPort == 0 { inPort = Self.incomingPort(kind, new) }
        }
        .onChange(of: outSecurity) { _, new in
            if Self.standardOutgoing.contains(outPort) || outPort == 0 { outPort = Self.outgoingPort(new) }
        }
        // Many providers use the same server for sending: copy it until the user types something else.
        .onChange(of: inHost) { old, new in
            let derived = Self.smtpHost(for: old)
            if outHost.isEmpty || outHost == derived { outHost = Self.smtpHost(for: new) }
        }
    }

    private func serverFields(_ title: LocalizedStringKey, host: Binding<String>, port: Binding<Int>,
                              security: Binding<ConnectionSecurity>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
            TextField("Host", text: host).textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack {
                TextField("Port", value: port, format: .number.grouping(.never)).keyboardType(.numberPad).frame(maxWidth: 90)
                Picker("Security", selection: security) {
                    ForEach(ConnectionSecurity.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.vertical, 4)
    }

    private func applyDefaults() {
        let d = preset.defaults
        (kind, inHost, inPort, inSecurity, outHost, outPort, outSecurity, jmapURL) = d
        showServers = [.imap, .pop3, .jmap].contains(preset)
        if let prefill {
            name = prefill.name
            email = prefill.email
            password = prefill.password
            if let f = prefill.settings, !f.inHost.isEmpty {
                (kind, inHost, inPort, inSecurity, outHost, outPort, outSecurity) =
                    (f.kind, f.inHost, f.inPort, f.inSecurity, f.outHost, f.outPort, f.outSecurity)
                if f.username != email { username = f.username }
                showServers = true
                if preset.supportsOAuth { useOAuth = false }
            }
        }
    }

    private func guessServers() {
        guard [.imap, .pop3].contains(preset), let domain = email.split(separator: "@").last, domain.contains(".") else { return }
        let incoming = (preset == .pop3 ? "pop." : "imap.") + domain
        if inHost.isEmpty || inHost.hasPrefix("imap.") || inHost.hasPrefix("pop.") { inHost = incoming }
        if outHost.isEmpty || outHost.hasPrefix("smtp.") { outHost = "smtp." + domain }
    }

    static let standardIncoming: Set<Int> = [993, 143, 995, 110]
    static let standardOutgoing: Set<Int> = [465, 587, 25]

    static func incomingPort(_ kind: MailProtocolKind, _ security: ConnectionSecurity) -> Int {
        switch (kind, security) {
        case (.pop3, .ssl): 995
        case (.pop3, _): 110
        case (_, .ssl): 993
        default: 143
        }
    }

    static func outgoingPort(_ security: ConnectionSecurity) -> Int {
        switch security {
        case .ssl: 465
        case .startTLS: 587
        case .none: 25
        }
    }

    static func smtpHost(for incoming: String) -> String {
        let host = incoming.trimmed
        for prefix in ["imap.", "pop3.", "pop."] where host.hasPrefix(prefix) {
            return "smtp." + host.dropFirst(prefix.count)
        }
        return host
    }

    private func nextColor() -> String { colors[accounts.count % colors.count] }

    private func savePasswordAccount() async {
        working = true
        errorText = nil
        let account = MailAccount(displayName: name, email: email.trimmed, username: username.isEmpty ? email.trimmed : username,
                                  kind: kind, incomingHost: inHost.trimmed, incomingPort: inPort, incomingSecurity: inSecurity,
                                  outgoingHost: outHost.trimmed, outgoingPort: outPort, outgoingSecurity: outSecurity,
                                  jmapSessionURL: jmapURL.trimmed, colorHex: nextColor(), sortOrder: accounts.count)
        Keychain.set(password, for: account.secretKey)
        do {
            try await MailStore.testConnection(account.snapshot)
            context.insert(account)
            try? context.save()
            if preset == .imap || preset == .pop3 {
                let s = prefill?.settings
                _ = await DavAutoSetup.setUp(wanted, email: account.email, username: account.username, password: password,
                                             mailHost: account.incomingHost, provider: s?.davProvider, caldav: s?.caldav,
                                             carddav: s?.carddav, colorHex: account.colorHex)
            }
            await mail.refresh(accountID: account.id)
            onDone()
        } catch {
            Keychain.delete(account.secretKey)
            errorText = error.localizedDescription
        }
        working = false
    }

    private func signInWithOAuth() async {
        working = true
        errorText = nil
        do {
            let provider: OAuthProvider = preset == .gmail ? .google : .microsoft
            let token = try await OAuthManager.shared.signIn(provider)
            let address = token.email ?? ""
            let account = MailAccount(displayName: token.name ?? "", email: address,
                                      kind: preset == .gmail ? .gmail : .microsoft,
                                      colorHex: nextColor(), sortOrder: accounts.count)
            OAuthManager.shared.save(token, for: account.id)
            context.insert(account)
            try? context.save()
            await mail.refresh(accountID: account.id)
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
        working = false
    }
}

// MARK: - Sign in again

/// Signs an account in again on this device. Accounts come to other devices through iCloud without their password or
/// sign-in; those travel only through iCloud Keychain (Settings › iCloud).
@MainActor
enum AccountSignIn {
    /// True when this device has the account's password or sign-in.
    static func hasCredentials(_ account: MailAccount) -> Bool {
        guard let secret = Keychain.get(account.secretKey) else { return false }
        return !secret.isEmpty
    }

    static func signIn(_ account: MailAccount, mail: MailStore) async throws {
        let provider: OAuthProvider = account.kind == .gmail ? .google : .microsoft
        let token = try await OAuthManager.shared.signIn(provider)
        if let address = token.email, !address.isEmpty, !account.email.isEmpty,
           address.lowercased() != account.email.lowercased() {
            throw MailError.auth(String(localized: "You signed in as \(address), but this account is \(account.email). Sign in with \(account.email)."))
        }
        OAuthManager.shared.save(token, for: account.id)
        mail.resetProvider(account.id)
        await mail.refresh(accountID: account.id)
    }
}

/// The section of the account screen about the sign-in on this device.
struct AccountSignInSection: View {
    let account: MailAccount
    @Binding var newPassword: String
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @State private var working = false
    @State private var errorText: String?
    @State private var refreshed = 0

    var body: some View {
        let has = AccountSignIn.hasCredentials(account) || !newPassword.isEmpty
        Section {
            Label {
                Text(has ? "Signed in on this device" : "Not signed in on this device")
            } icon: {
                Image(systemName: has ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(has ? Color.green : Color.orange)
            }
            .id(refreshed)
            if account.kind.usesOAuth {
                Button {
                    Task {
                        working = true
                        errorText = nil
                        do { try await AccountSignIn.signIn(account, mail: mail); refreshed += 1 }
                        catch { errorText = error.localizedDescription }
                        working = false
                    }
                } label: {
                    HStack {
                        Label(account.kind == .gmail ? "Sign in with Google again" : "Sign in with Microsoft again",
                              systemImage: "person.badge.key")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working)
            }
            if let errorText {
                Text(errorText).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Sign-in")
        } footer: {
            if !has {
                Text(account.kind.usesOAuth
                     ? "This account came through iCloud, but its sign-in did not: sign-ins stay on the device where they were made. Sign in again here, or turn on iCloud Keychain in Settings › iCloud on both devices so sign-ins come along."
                     : "This account came through iCloud, but its password did not: passwords stay on the device where they were typed. Enter it under Server › New password, or turn on iCloud Keychain in Settings › iCloud on both devices so passwords come along.")
            }
        }
        .listRowBackground(theme.surface)
    }
}

// MARK: - Edit

struct AccountEditView: View {
    @Bindable var account: MailAccount
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var newPassword = ""
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: $account.displayName)
                if account.kind.usesOAuth {
                    LabeledContent("E-mail address", value: account.email)
                } else {
                    LabeledContent("E-mail address") {
                        TextField("name@example.com", text: $account.email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
                LabeledContent("Protocol", value: account.kind.title)
            } footer: {
                if !account.email.contains("@") {
                    Text("This is not an e-mail address. Enter the address people write to; the login name belongs under Server › Username.")
                        .foregroundStyle(.orange)
                }
            }
            .listRowBackground(theme.surface)

            AccountSignInSection(account: account, newPassword: $newPassword)

            Section {
                Toggle(isOn: Binding(get: { settings.aiAllowed(account.id) },
                                     set: { allowed in
                                         settings.data.aiBlockedAccounts.removeAll { $0 == account.id }
                                         if !allowed { settings.data.aiBlockedAccounts.append(account.id) }
                                     })) {
                    Label("AI may read these e-mails", systemImage: "sparkles")
                }
            } footer: {
                Text("When off, the assistant, summaries, reply drafts, task suggestions and the AI memory leave this account's e-mails alone.")
            }
            .listRowBackground(theme.surface)

            Section("Signature") {
                TextEditor(text: $account.signature)
                    .frame(minHeight: 90)
                    .environment(\.layoutDirection, account.signature.isRTL ? .rightToLeft : .leftToRight)
            }
            .listRowBackground(theme.surface)

            Section("Color") {
                ColorPicker("Account color", selection: Binding(get: { Color(hex: account.colorHex) },
                                                                set: { account.colorHex = $0.hexString }),
                            supportsOpacity: false)
            }
            .listRowBackground(theme.surface)

            if !account.kind.usesOAuth {
                Section("Server") {
                    Group {
                        if account.kind == .jmap {
                            TextField("Session URL", text: $account.jmapSessionURL)
                        } else {
                            TextField("Username", text: $account.username)
                            TextField("Incoming server", text: $account.incomingHost)
                            TextField("Incoming port", value: $account.incomingPort, format: .number.grouping(.never))
                            TextField("Outgoing server", text: $account.outgoingHost)
                            TextField("Outgoing port", value: $account.outgoingPort, format: .number.grouping(.never))
                        }
                        SecureField("New password", text: $newPassword)
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                }
                .listRowBackground(theme.surface)
            }

            Section {
                Button("Delete account", role: .destructive) { confirmDelete = true }
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle(Text(verbatim: account.email))
        .onDisappear {
            let typed = !newPassword.isEmpty
            if typed { Keychain.set(newPassword, for: account.secretKey) }
            mail.resetProvider(account.id)
            if typed { let id = account.id; Task { await mail.refresh(accountID: id) } }
        }
        .confirmationDialog("Delete this account and its downloaded mail?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                mail.removeAccount(account)
                dismiss()
            }
        }
    }
}
