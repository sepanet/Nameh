import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet (Save to Files, AirDrop, Mail …).
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Backup & restore

struct BackupSettingsView: View {
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme

    @State private var password = ""
    @State private var includeSecrets = false
    @State private var share: SharedFile?
    @State private var errorText: String?
    @State private var importing = false
    @State private var saved: [BackupEntry] = []
    @State private var restoreURL: URL?
    @State private var creating = false
    @State private var savedText: String?
    private var backup: BackupService { .shared }

    var body: some View {
        @Bindable var s = settings
        List {
            mailLocationSection

            BackupLocationSection()

            Section {
                SecureField("Password (optional)", text: $password)
                    .textContentType(.newPassword)
                Toggle("Include passwords and API keys", isOn: $includeSecrets)
                    .disabled(password.isEmpty)
                Button {
                    Task { await createNow() }
                } label: {
                    HStack {
                        Label("Back up now", systemImage: "externaldrive.badge.plus")
                        if creating { Spacer(); ProgressView() }
                    }
                }
                .disabled(creating)
            } header: {
                Text("Create a backup")
            } footer: {
                Text("Contains everything you made in Nameh: settings, themes, accounts (server settings), tasks, notes, reports and running timers, notes on e-mails, translations, summaries, tags, assistant chats, the AI memory, unsent e-mails in the Outbox and all POP3 messages. Passwords are only included in a backup protected with a password, which is then encrypted (AES-256). Without the password the backup cannot be opened – keep it somewhere safe.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker("Automatic backup", selection: $s.data.autoBackup) {
                    Text("Off").tag(AutoBackupInterval.off)
                    Text("Daily").tag(AutoBackupInterval.daily)
                    Text("Weekly").tag(AutoBackupInterval.weekly)
                }
                if let last = backup.lastAutoBackup {
                    LabeledContent("Last automatic backup", value: settings.format(last))
                }
            } footer: {
                Text("Automatic backups are saved in the place chosen above; in each place the newest five are kept. They never contain passwords.")
            }
            .listRowBackground(theme.surface)

            if !saved.isEmpty {
                Section("Your backups") {
                    ForEach(saved) { entry in
                        Button { restoreURL = entry.url } label: { BackupRow(entry: entry) }
                            .contextMenu {
                                if !entry.inCloudOnly {
                                    Button { share = SharedFile(url: entry.url) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                                }
                                Button { restoreURL = entry.url } label: { Label("Restore", systemImage: "arrow.counterclockwise") }
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task {
                                        do { try await backup.delete(entry) } catch { errorText = error.localizedDescription }
                                        await reload()
                                    }
                                } label: { Label("Delete", systemImage: "trash") }
                                if !entry.inCloudOnly {
                                    Button { share = SharedFile(url: entry.url) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                                }
                            }
                    }
                }
                .listRowBackground(theme.surface)
            }

            Section {
                Button { importing = true } label: {
                    Label("Restore from a file…", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Restoring adds what is missing and updates what exists; nothing on this device is deleted.")
            }
            .listRowBackground(theme.surface)

            pop3Section
        }
        .themedList(theme)
        .navigationTitle("Backup & restore")
        .disabled(backup.busy)
        .overlay {
            if backup.busy {
                VStack(spacing: 10) {
                    if let p = backup.progress { ProgressView(value: p) } else { ProgressView() }
                    Text(verbatim: backup.status).font(.footnote)
                }
                .padding(20)
                .frame(maxWidth: 260)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .task { await reload() }
        .onChange(of: backup.location) { Task { await reload() } }
        .refreshable { await reload() }
        .sheet(item: $share) { ActivitySheet(items: [$0.url]).presentationDetents([.medium, .large]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .json, .item]) { result in
            if case .success(let url) = result { restoreURL = url }
        }
        .restoreFlow($restoreURL)
        .alert("Backup", isPresented: Binding(get: { savedText != nil }, set: { if !$0 { savedText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: savedText ?? "") }
        .alert("Backup", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: errorText ?? "") }
    }

    private func reload() async {
        saved = await backup.allBackups()
    }

    private func createNow() async {
        creating = true
        defer { creating = false }
        do {
            let url = try await backup.create(context: context, password: password, includeSecrets: includeSecrets)
            await reload()
            if let fallback = backup.lastFallback {
                savedText = String(localized: "The backup could not be saved in the chosen place, so it was saved on this device.") + "\n" + fallback
            } else if backup.effectiveLocation == .device {
                share = SharedFile(url: url)
            } else {
                savedText = backup.effectiveLocation == .iCloud
                    ? String(localized: "The backup was saved in iCloud Drive › Nameh › Backups.")
                    : String(localized: "The backup was saved in the folder you chose.")
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: Where the mail lives

    @ViewBuilder private var mailLocationSection: some View {
        if !accounts.isEmpty {
            Section {
                ForEach(accounts) { account in
                    let pop = account.kind == .pop3
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: pop ? "iphone.gen3" : "icloud")
                            .font(.title3)
                            .foregroundStyle(pop ? .orange : theme.accent)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: account.displayName.isEmpty ? account.email : account.displayName)
                                .font(.subheadline.weight(.semibold))
                            if pop {
                                Text("POP3: messages are downloaded to this device. Many servers delete or expire them afterwards, so they may exist only here. Back them up or export them as mbox below.")
                                    .font(.caption).foregroundStyle(.orange)
                            } else {
                                Text("Messages stay on the server; this device keeps a copy. Notes, translations and summaries exist only on this device and are part of the backup.")
                                    .font(.caption).foregroundStyle(theme.secondaryText)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Where your mail is")
            }
            .listRowBackground(theme.surface)
        }
    }

    @ViewBuilder private var pop3Section: some View {
        let pops = accounts.filter { $0.kind == .pop3 }
        if !pops.isEmpty {
            Section {
                ForEach(pops) { account in
                    Button {
                        Task {
                            do { share = SharedFile(url: try await backup.exportMbox(account: account, mail: mail)) }
                            catch { errorText = error.localizedDescription }
                        }
                    } label: {
                        Label { Text("Export \(account.email) as mbox") } icon: { Image(systemName: "tray.and.arrow.up") }
                    }
                }
            } header: {
                Text("POP3 mail in a standard format")
            } footer: {
                Text("One .mbox file with every message (those on this device and those still on the server), including attachments where the original was downloaded. It opens in Thunderbird, Apple Mail (File › Import Mailboxes) and most other mail programs.")
            }
            .listRowBackground(theme.surface)
        }
    }
}

private struct LoadedBackup: Identifiable {
    let file: BackupFile
    var id: Date { file.created }
}

/// One backup in the list: when, where and how big.
private struct BackupRow: View {
    let entry: BackupEntry
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(theme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.date.map { settings.format($0) } ?? entry.url.lastPathComponent)
                    .foregroundStyle(theme.text)
                HStack(spacing: 4) {
                    place
                    if entry.automatic { Text(verbatim: "·"); Text("Automatic") }
                    if let size = entry.size, size > 0 {
                        Text(verbatim: "· " + ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                }
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            if entry.inCloudOnly {
                Image(systemName: "icloud.and.arrow.down").foregroundStyle(theme.secondaryText)
            }
        }
    }

    private var icon: String {
        switch entry.place {
        case .iCloud: "icloud"
        case .device: Platform.isMac ? "desktopcomputer" : "iphone"
        case .folder: "folder"
        }
    }

    @ViewBuilder private var place: some View {
        switch entry.place {
        case .iCloud: Text("iCloud Drive")
        case .device: Text("This device")
        case .folder: Text(verbatim: BackupFolder.name ?? "")
        }
    }
}

/// Where new backups are saved: iCloud Drive (Apple's service), this device, or a folder chosen in the Files app.
struct BackupLocationSection: View {
    @Environment(\.theme) private var theme
    @State private var pickingFolder = false
    @State private var folderName = BackupFolder.name
    @State private var errorText: String?
    private var backup: BackupService { .shared }
    private var drive: CloudDrive { .shared }

    var body: some View {
        Section {
            Picker("Save backups in", selection: Binding(get: { backup.location }, set: { choose($0) })) {
                if ICloud.builtIn { Text("iCloud Drive").tag(BackupService.Location.iCloud) }
                Text("This device").tag(BackupService.Location.device)
                Text("A folder I choose").tag(BackupService.Location.folder)
            }
            if backup.location == .folder {
                Button { pickingFolder = true } label: {
                    LabeledContent {
                        Text(verbatim: folderName ?? "")
                    } label: {
                        Label(folderName == nil ? "Choose a folder…" : "Change the folder…", systemImage: "folder.badge.plus")
                    }
                }
            }
            if backup.location != backup.effectiveLocation {
                Label {
                    Text(backup.location == .iCloud
                         ? "iCloud Drive is not available on this device right now, so backups are saved on this device."
                         : "The folder cannot be reached, so backups are saved on this device. Choose it again.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.footnote)
                .foregroundStyle(.orange)
            }
        } header: {
            Text("Where backups are saved")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                switch backup.location {
                case .iCloud:
                    Text("Backups go into iCloud Drive › Nameh › Backups. This is Apple’s iCloud service: the file goes from this device straight into your own iCloud account. Nameh has no server of its own and never stores your data on any server. They stay when the app is deleted, and a new device finds them.")
                case .device:
                    #if targetEnvironment(macCatalyst)
                    Text("Backups are kept in Nameh’s own folder on this Mac. Deleting the app also deletes them, so share or copy important backups somewhere else (swipe or right-click one in the list).")
                    #else
                    Text("Backups are kept in the Files app under On My iPhone › Nameh › Backups. Deleting the app also deletes them, so copy important backups somewhere else.")
                    #endif
                case .folder:
                    #if targetEnvironment(macCatalyst)
                    Text("Any folder on this Mac or a connected drive: iCloud Drive, Google Drive, Dropbox, OneDrive, a USB drive or a server. The file goes from this Mac straight into that folder; Nameh has no server of its own.")
                    #else
                    Text("Any folder from the Files app: iCloud Drive, Google Drive, Dropbox, OneDrive, a USB drive or a server. The file goes from this device straight into that folder; Nameh has no server of its own.")
                    #endif
                }
                if ICloud.builtIn && !ICloud.signedIn {
                    Text("Not signed in to iCloud on this device: Nameh works fully without it. Backups stay on this device or go into a folder you choose.")
                }
            }
        }
        .listRowBackground(theme.surface)
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                if BackupFolder.remember(url) {
                    folderName = BackupFolder.name
                    backup.location = .folder
                } else {
                    errorText = String(localized: "Nameh cannot keep access to this folder. Choose another one.")
                }
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .alert("Backup", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: errorText ?? "") }
    }

    private func choose(_ location: BackupService.Location) {
        if location == .folder && !BackupFolder.isSet {
            pickingFolder = true
        } else {
            backup.location = location
        }
    }
}

extension View {
    /// Opens the backup at `url` (downloading it from iCloud Drive first when needed), asks for its password
    /// if it has one, shows what it contains and restores what the user picks. Sets `url` back to nil when done.
    func restoreFlow(_ url: Binding<URL?>, onRestored: @escaping () -> Void = {}) -> some View {
        modifier(RestoreFlow(url: url, onRestored: onRestored))
    }
}

private struct RestoreFlow: ViewModifier {
    @Binding var url: URL?
    var onRestored: () -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @State private var askPassword = false
    @State private var password = ""
    @State private var loaded: BackupFile?
    @State private var loading = false
    @State private var doneText: String?
    @State private var errorText: String?
    @State private var raw: Data?

    func body(content: Content) -> some View {
        content
            .overlay {
                if loading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Opening the backup…").font(.footnote)
                    }
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .onChange(of: url) { _, new in
                if let new { Task { await open(new) } }
            }
            .alert("Backup password", isPresented: $askPassword) {
                SecureField("Password", text: $password)
                Button("Open") { Task { await decrypt() } }
                Button("Cancel", role: .cancel) { url = nil }
            } message: {
                Text("This backup is protected with a password.")
            }
            .sheet(item: Binding(get: { loaded.map(LoadedBackup.init) }, set: { if $0 == nil { loaded = nil; url = nil } })) { item in
                RestoreSheet(file: item.file) { options in
                    BackupService.shared.restore(item.file, options: options, context: context, mail: mail)
                    loaded = nil
                    url = nil
                    var text = String(localized: "The backup was restored.")
                    if item.file.secrets == nil && options.accounts && !item.file.accounts.isEmpty {
                        text += "\n" + String(localized: "Passwords were not in this backup: enter them again in Settings › Accounts.")
                    }
                    doneText = text
                    onRestored()
                    Task { await mail.refreshAll() }
                }
                .environment(\.theme, theme)
                .environment(settings)
            }
            .alert("Restore", isPresented: Binding(get: { doneText != nil }, set: { if !$0 { doneText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(verbatim: doneText ?? "") }
            .alert("Backup", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(verbatim: errorText ?? "") }
    }

    private func open(_ url: URL) async {
        loading = true
        defer { loading = false }
        do {
            let data = try await BackupService.readData(url)
            if BackupService.isEncrypted(data) {
                raw = data
                password = ""
                askPassword = true
            } else {
                loaded = try BackupService.decode(data)
            }
        } catch {
            errorText = error.localizedDescription
            self.url = nil
        }
    }

    private func decrypt() async {
        guard let data = raw else { return }
        loading = true
        defer { loading = false }
        let pw = password
        do {
            let plain = try await Task.detached(priority: .userInitiated) { try BackupService.decrypt(data, password: pw) }.value
            loaded = try BackupService.decode(plain)
            raw = nil
        } catch {
            errorText = error.localizedDescription
            url = nil
        }
    }
}

private struct RestoreSheet: View {
    let file: BackupFile
    var onRestore: (BackupService.RestoreOptions) -> Void
    @State private var options = BackupService.RestoreOptions()
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Created", value: settings.format(file.created))
                    if !file.device.isEmpty { LabeledContent("Device", value: file.device) }
                    LabeledContent("Passwords", value: file.secrets == nil ? String(localized: "Not included") : String(localized: "Included"))
                }
                .listRowBackground(theme.surface)
                Section("Restore") {
                    Toggle("Settings and themes", isOn: $options.settings)
                    Toggle(isOn: $options.accounts) { Text("Accounts (\(file.accounts.count))") }
                    Toggle(isOn: $options.tasks) { Text("Tasks (\(file.tasks.count))") }
                    Toggle(isOn: $options.notes) { Text("Notes (\(file.notes?.count ?? 0))") }
                    Toggle(isOn: $options.reports) { Text("Reports (\(file.journal?.count ?? 0))") }
                    Toggle(isOn: $options.messages) { Text("E-mails with notes, translations or summaries (\(file.messages.count))") }
                    Toggle(isOn: $options.chats) { Text("Assistant chats (\(file.chats.count))") }
                    if let waiting = file.outbox, !waiting.isEmpty {
                        Toggle(isOn: $options.outbox) { Text("Unsent e-mails in the Outbox (\(waiting.count))") }
                    }
                    if let memory = file.memory {
                        Toggle(isOn: $options.memory) { Text("AI memory (\(memory.items.count + memory.suggestions.count))") }
                    }
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Restore backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Restore") { onRestore(options); dismiss() } }
            }
        }
    }
}

// MARK: - Notifications

struct NotificationSettingsView: View {
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(MailStore.self) private var mail
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    private var service: NotificationService { .shared }

    private func leadTitle(_ minutes: Int) -> Text {
        switch minutes {
        case 0: Text("At the time")
        case 1440: Text("1 day before")
        case 60, 120: Text("\(minutes / 60) h before")
        default: Text("\(minutes) min before")
        }
    }

    var body: some View {
        @Bindable var s = settings
        let n = $s.data.notifications
        Form {
            if service.status == .denied {
                Section {
                    Label("Notifications are turned off for Nameh in iOS Settings.", systemImage: "bell.slash")
                        .foregroundStyle(.orange)
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                .listRowBackground(theme.surface)
            } else if service.status == .notDetermined {
                Section {
                    Button { Task { await service.requestPermission(); await reschedule() } } label: {
                        Label("Allow notifications", systemImage: "bell.badge")
                    }
                }
                .listRowBackground(theme.surface)
            }

            Section {
                Toggle("New e-mail", isOn: n.mail)
                if settings.data.notifications.mail {
                    ForEach(accounts.filter { !settings.isHidden(account: $0.id) }) { account in
                        Toggle(isOn: Binding(
                            get: { !settings.data.notifications.mutedAccounts.contains(account.id) },
                            set: { on in
                                settings.data.notifications.mutedAccounts.removeAll { $0 == account.id }
                                if !on { settings.data.notifications.mutedAccounts.append(account.id) }
                            })) {
                            Text(verbatim: account.displayName.isEmpty ? account.email : account.displayName)
                        }
                        .padding(.leading, 12)
                    }
                    Toggle("Show sender and preview", isOn: n.showPreview)
                }
                Toggle("Unread count on app icon", isOn: n.badge)
            } header: {
                Text("Mail")
            } footer: {
                Text("Nameh checks for new mail in the background when iOS allows it (usually every 15 minutes to a few hours, more often when you use the app regularly). Hidden accounts never notify.")
            }
            .listRowBackground(theme.surface)

            pushSection

            Section {
                Toggle("Upcoming events", isOn: n.events)
                if settings.data.notifications.events {
                    Picker("Remind me", selection: n.eventLead) {
                        ForEach(NotificationSettings.leadChoices, id: \.self) { leadTitle($0).tag($0) }
                    }
                    if !calendar.eventsAccess {
                        Button("Allow calendar access") { Task { await calendar.requestAccess(); await reschedule() } }
                    }
                }
            } header: {
                Text("Calendar")
            } footer: {
                Text("iOS Calendar already reminds you of events with alerts; turn this on if you want Nameh to remind you as well.")
            }
            .listRowBackground(theme.surface)

            Section {
                Toggle("Due tasks", isOn: n.tasks)
                if settings.data.notifications.tasks {
                    Picker("Remind me", selection: n.taskLead) {
                        ForEach(NotificationSettings.leadChoices, id: \.self) { leadTitle($0).tag($0) }
                    }
                    Picker("Tasks without a time", selection: n.taskDayHour) {
                        ForEach([6, 7, 8, 9, 10, 12, 14, 17, 20], id: \.self) { h in
                            Text(verbatim: settings.format(Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now) ?? .now,
                                                           date: .omitted, time: .shortened)).tag(h)
                        }
                    }
                }
            } header: {
                Text("Tasks")
            }
            .listRowBackground(theme.surface)

            Section {
                Toggle("Sound", isOn: n.sound)
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Notifications")
        .task { await service.refreshStatus() }
        .onChange(of: settings.data.notifications) { old, new in
            Task {
                let turnedOn = (new.mail && !old.mail) || (new.events && !old.events) || (new.tasks && !old.tasks) || (new.badge && !old.badge)
                if turnedOn && service.status == .notDetermined { await service.requestPermission() }
                await reschedule()
            }
        }
    }

    private func reschedule() async {
        await service.rescheduleAll(context: context, calendar: calendar)
    }

    @State private var pushURL = SettingsStore.shared.data.pushServerURL
    @State private var pushSecret = Keychain.get(PushService.tokenKey) ?? ""
    private var push: PushService { .shared }

    @State private var showPush = PushService.shared.enabled

    @ViewBuilder private var pushSection: some View {
        Section {
            Toggle("Use my own push server", isOn: $showPush)
            if showPush || push.enabled { pushFields }
        } footer: {
            Text("Without a server, Nameh shows new mail within seconds while it is open, and otherwise when iOS lets it check in the background (every 15 minutes to a few hours).")
        }
        .listRowBackground(theme.surface)
    }

    @ViewBuilder private var pushFields: some View {
        Group {
            TextField("Server address", text: $pushURL, prompt: Text(verbatim: "https://push.example.com"))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .environment(\.layoutDirection, .leftToRight)
            SecureField("Secret", text: $pushSecret)
                .environment(\.layoutDirection, .leftToRight)
            Button {
                settings.data.pushServerURL = pushURL.trimmed
                Keychain.set(pushSecret.trimmed, for: PushService.tokenKey)
                Task { await push.connect(context: context) }
            } label: {
                HStack {
                    Label(push.enabled ? "Update" : "Connect", systemImage: "bolt.horizontal.circle")
                    if push.working { Spacer(); ProgressView() }
                }
            }
            .disabled(pushURL.trimmed.isEmpty || pushSecret.isEmpty || push.working)
            if let error = push.lastError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            } else if push.enabled, let date = push.lastRegistered {
                Label {
                    Text("Connected – \(push.registeredAccounts) accounts watched (\(settings.format(date)))")
                } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                .font(.footnote)
            }
            if push.enabled {
                Button("Disconnect", role: .destructive) {
                    Task { await push.disconnect(); pushURL = ""; showPush = false }
                }
            }
            Text("For notifications within seconds, run the small Nameh push server (folder server/ in the project) on a machine that is always on. It watches your IMAP inboxes and therefore receives their passwords – use only a server you control, with HTTPS. Accounts signed in with Google or Microsoft are not watched; POP3 is not supported.")
                .font(.footnote).foregroundStyle(theme.secondaryText)
        }
    }
}
