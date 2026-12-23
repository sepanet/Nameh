import SwiftUI
import SwiftData

/// Settings › Mail list › Recent e-mails: what that view shows.
struct RecentMailSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]

    private func included(_ account: MailAccount) -> Binding<Bool> {
        let id = account.id
        return Binding(get: { !settings.data.recentMail.withoutAccounts.contains(id) }, set: { on in
            settings.data.recentMail.withoutAccounts.removeAll { $0 == id }
            if !on { settings.data.recentMail.withoutAccounts.append(id) }
        })
    }

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker("Every e-mail of", selection: $s.data.recentMail.allDays) {
                    ForEach(RecentMailRules.allDayChoices, id: \.self) { days in
                        switch days {
                        case 0: Text("No day").tag(days)
                        case 1: Text("Today").tag(days)
                        default: Text("The last \(days) days").tag(days)
                        }
                    }
                }
            } footer: {
                Text("These e-mails are always in the view, read or not.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker("Look back", selection: $s.data.recentMail.days) {
                    ForEach(RecentMailRules.dayChoices, id: \.self) { Text("\($0) days").tag($0) }
                }
                Toggle(isOn: $s.data.recentMail.unread) { Label("Unread", systemImage: "envelope.badge") }
                Toggle(isOn: $s.data.recentMail.flagged) { Label("Flagged", systemImage: "flag") }
                Toggle(isOn: $s.data.recentMail.tagged) { Label("With a tag", systemImage: "tag") }
                Toggle(isOn: $s.data.recentMail.attachments) { Label("With attachments", systemImage: "paperclip") }
                Toggle(isOn: $s.data.recentMail.notes) { Label("With notes", systemImage: "square.and.pencil") }
            } header: {
                Text("From earlier days")
            } footer: {
                Text("An older e-mail is shown when one of these is true. What you read or unflag stays in the list until you leave it or pull it down.")
            }
            .listRowBackground(theme.surface)

            if accounts.count > 1 {
                Section {
                    ForEach(accounts) { account in
                        if !settings.isHidden(account: account.id) {
                            Toggle(isOn: included(account)) {
                                HStack(spacing: 8) {
                                    Circle().fill(Color(hex: account.colorHex)).frame(width: 8, height: 8)
                                    Text(verbatim: account.displayName.isEmpty ? account.email : account.displayName)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Accounts")
                }
                .listRowBackground(theme.surface)
            }

            Section {
                Button("Restore defaults") { withAnimation { settings.data.recentMail = RecentMailRules() } }
                    .disabled(settings.data.recentMail == RecentMailRules())
            } footer: {
                Platform.isMac
                    ? Text("Double-click Mail in the side rail to go through all inboxes, each account and Recent e-mails.")
                    : Text("Double-tap Mail in the tab bar to go through all inboxes, each account and Recent e-mails.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Recent e-mails")
    }
}

/// The same page over the list. A sheet on the Mac gets the app's objects by hand.
struct RecentMailSettingsSheet: View {
    let theme: Theme
    let settings: SettingsStore
    let mail: MailStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RecentMailSettingsView()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .environment(\.theme, theme)
        .environment(settings)
        .environment(mail)
        .environment(\.locale, settings.locale)
        .environment(\.calendar, settings.calendar)
        .appObjects()
    }
}
