import SwiftData
import SwiftUI

/// Asks for the new password (or a new sign-in) when an account's server did not take it.
/// Shown once per start for each such account, until the user ticks "Don't show this again" for it.
struct SignInProblemHost: View {
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var showing: AccountRef?
    /// Accounts already asked about since the app started.
    @MainActor static var asked: Set<UUID> = []

    var body: some View {
        Color.clear
            .onChange(of: mail.signInProblems.keys.sorted { $0.uuidString < $1.uuidString }, initial: true) { _, _ in pick() }
            .onChange(of: Onboarding.shared.coversApp) { _, _ in pick() }
            .sheet(item: $showing, onDismiss: pick) { ref in
                SignInProblemSheet(accountID: ref.id)
                    .environment(\.theme, theme)
                    .environment(settings)
                    .environment(mail)
            }
    }

    private func pick() {
        guard showing == nil, !Onboarding.shared.coversApp else { return }
        let muted = Set(settings.data.signInAlertMuted)
        guard let id = mail.signInProblems.keys.first(where: { !muted.contains($0) && !Self.asked.contains($0) }) else { return }
        Self.asked.insert(id)
        // A moment later, so it does not cover the app while it is still opening.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if showing == nil { showing = AccountRef(id: id) }
        }
    }
}

struct SignInProblemSheet: View {
    let accountID: UUID
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Query private var accounts: [MailAccount]
    @State private var password = ""
    @State private var working = false
    @State private var errorText: String?
    @FocusState private var focused: Bool

    init(accountID: UUID) {
        self.accountID = accountID
        _accounts = Query(filter: #Predicate<MailAccount> { $0.id == accountID })
    }

    private var muted: Binding<Bool> {
        Binding(get: { settings.data.signInAlertMuted.contains(accountID) },
                set: { on in
                    settings.data.signInAlertMuted.removeAll { $0 == accountID }
                    if on { settings.data.signInAlertMuted.append(accountID) }
                })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let account = accounts.first {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: "person.badge.key.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(.orange)
                            Text(account.kind.usesOAuth ? "Sign in again" : "The password was not accepted")
                                .font(.title3.weight(.semibold))
                            Text(verbatim: account.email)
                                .font(.subheadline.weight(.medium))
                                .environment(\.layoutDirection, .leftToRight)
                            Text(account.kind.usesOAuth
                                 ? "The server no longer accepts this account's sign-in. Sign in again so new e-mails keep coming and e-mails can be sent."
                                 : "The server did not accept the password stored for this account. Enter the current password so new e-mails keep coming and e-mails can be sent.")
                                .font(.subheadline)
                                .foregroundStyle(theme.secondaryText)
                            if let reason = mail.signInProblems[accountID] {
                                Text(verbatim: reason)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(theme.surface)
                    Section {
                        if account.kind.usesOAuth {
                            Button {
                                Task { await signIn(account) }
                            } label: {
                                Label("Sign in again", systemImage: "person.badge.key")
                            }
                            .disabled(working)
                        } else {
                            SecureField("New password", text: $password)
                                .textContentType(.password)
                                .focused($focused)
                                .environment(\.layoutDirection, .leftToRight)
                                .onSubmit { Task { await save(account) } }
                            Button {
                                Task { await save(account) }
                            } label: {
                                HStack {
                                    Text("Save and try again")
                                    if working { Spacer(); ProgressView() }
                                }
                            }
                            .disabled(password.isEmpty || working)
                        }
                        if let errorText {
                            Text(verbatim: errorText).font(.footnote).foregroundStyle(.red)
                        }
                    } footer: {
                        if !account.kind.usesOAuth {
                            Text("Many services need an app-specific password instead of your usual one.")
                        }
                    }
                    .listRowBackground(theme.surface)
                    Section {
                        Toggle("Don't show this again", isOn: muted)
                    } footer: {
                        Text("Without the tick, Nameh asks each time it opens while the password is not accepted. The account's settings always let you change it.")
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle("Password needed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .onAppear { if accounts.first?.kind.usesOAuth == false { focused = true } }
        }
        .presentationDetents([.large])
    }

    private func save(_ account: MailAccount) async {
        guard !password.isEmpty else { return }
        working = true
        errorText = nil
        defer { working = false }
        Keychain.set(password, for: account.secretKey)
        mail.resetProvider(account.id)
        await mail.refresh(accountID: account.id)
        if let problem = mail.signInProblems[account.id] {
            errorText = problem
        } else {
            dismiss()
        }
    }

    private func signIn(_ account: MailAccount) async {
        working = true
        errorText = nil
        defer { working = false }
        do {
            try await AccountSignIn.signIn(account, mail: mail)
            if let problem = mail.signInProblems[account.id] { errorText = problem } else { dismiss() }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
