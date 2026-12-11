import SwiftUI

/// Settings on a Mac: the topics in a sidebar on the left, the chosen page on the right
/// (like System Settings), instead of one long list stretched across the window.
struct MacSettingsScreen: View {
    @Environment(\.theme) private var theme
    @State private var page: SettingsTopic? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                ForEach(SettingsTopic.groups) { group in
                    Section(group.title) {
                        ForEach(group.topics) { topic in
                            Label(topic.title, systemImage: topic.icon).tag(topic)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .macModuleBar()
            .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 320)
        } detail: {
            NavigationStack {
                (page ?? .general).view
                    .id(page)
            }
        }
        .tint(theme.accent)
    }
}

enum SettingsTopic: String, CaseIterable, Identifiable, Hashable {
    case general, accounts
    case themes, reading, buttons, mailList
    case signatures, tags, undo
    case language, translation, speech, dictionaries
    case aiProviders, aboutMe, memory, reports, mcp
    case notifications, backup, crashReports

    var id: String { rawValue }

    struct Group: Identifiable {
        let title: LocalizedStringKey
        let topics: [SettingsTopic]
        var id: String { topics.first?.rawValue ?? "" }
    }

    static let groups: [Group] = [
        Group(title: "General", topics: [.general, .accounts]),
        Group(title: "Appearance & reading", topics: [.themes, .reading, .buttons, .mailList]),
        Group(title: "Writing & organising", topics: [.signatures, .tags, .undo]),
        Group(title: "Language", topics: [.language, .translation, .speech, .dictionaries]),
        Group(title: "Intelligence", topics: [.aiProviders, .aboutMe, .memory, .reports, .mcp]),
        Group(title: "Notifications & backup", topics: [.notifications, .backup, .crashReports]),
    ]

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .accounts: "Accounts"
        case .themes: "Themes"
        case .reading: "Reading & accessibility"
        case .buttons: "Toolbar & shortcuts"
        case .mailList: "Mail list"
        case .signatures: "Signatures"
        case .tags: "Tags"
        case .undo: "Undo"
        case .language: "Language & region"
        case .translation: "Translation"
        case .speech: "Read aloud"
        case .dictionaries: "Dictionaries"
        case .aiProviders: "AI providers"
        case .aboutMe: "About me (for the AI)"
        case .memory: "AI memory & suggestions"
        case .reports: "Reports"
        case .mcp: "MCP servers"
        case .notifications: "Notifications"
        case .backup: "Backup & restore"
        case .crashReports: "Crash reports"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .accounts: "person.crop.circle"
        case .themes: "paintpalette"
        case .reading: "textformat.size"
        case .buttons: "menubar.rectangle"
        case .mailList: "list.bullet.rectangle"
        case .signatures: "signature"
        case .tags: "tag"
        case .undo: "arrow.uturn.backward"
        case .language: "globe"
        case .translation: "translate"
        case .speech: "speaker.wave.2"
        case .dictionaries: "character.book.closed"
        case .aiProviders: "sparkles"
        case .aboutMe: "person.text.rectangle"
        case .memory: "brain"
        case .reports: "chart.bar.xaxis"
        case .mcp: "point.3.connected.trianglepath.dotted"
        case .notifications: "bell.badge"
        case .backup: "externaldrive.badge.timemachine"
        case .crashReports: "ladybug"
        }
    }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .general: MacGeneralSettingsView()
        case .accounts: AccountsSettingsView()
        case .themes: ThemeSettingsView()
        case .reading: ReadingSettingsView()
        case .buttons: MacToolbarSettingsView()
        case .mailList: MailListSettingsView()
        case .signatures: SignaturesSettingsView()
        case .tags: TagSettingsView()
        case .undo: UndoSettingsView()
        case .language: LanguageSettingsView()
        case .translation: TranslationSettingsView()
        case .speech: SpeechSettingsView()
        case .dictionaries: DictionarySettingsView()
        case .aiProviders: AIProvidersView()
        case .aboutMe: AIProfileView()
        case .memory: AIMemoryView()
        case .reports: ReportSettingsView()
        case .mcp: MCPServersView()
        case .notifications: NotificationSettingsView()
        case .backup: BackupSettingsView()
        case .crashReports: CrashReportsView()
        }
    }
}

/// The Mac toolbar and the keyboard shortcuts. (The floating and bottom e-mail bars exist only on iPhone and iPad.)
struct MacToolbarSettingsView: View {
    @Environment(\.theme) private var theme
    @State private var style: DetailStyle = .both
    @State private var confirmReset = false

    private let shortcuts: [(LocalizedStringKey, String)] = [
        ("New message", "⌘N"), ("New with AI", "⌥⌘N"), ("Check for new mail", "⇧⌘N"),
        ("Reply", "⌘R"), ("Reply all", "⇧⌘R"), ("Forward", "⇧⌘F"),
        ("Flag", "⇧⌘L"), ("Mark as unread", "⇧⌘U"), ("Archive", "⌃⌘A"), ("Delete", "⌘⌫"),
        ("Previous e-mail", "⌘["), ("Next e-mail", "⌘]"), ("Print", "⌘P"),
        ("Bigger text", "⌘+"), ("Smaller text", "⌘−"), ("Actual size", "⌘0"),
        ("Mail", "⌘1"), ("Calendar", "⌘2"), ("Tasks & notes", "⌘3"), ("Assistant", "⌘4"), ("Settings", "⌘,"),
        ("Today", "⇧⌘T"), ("New event", "⇧⌘E"), ("New task", "⇧⌘K"), ("New note", "⇧⌘J"),
    ]

    var body: some View {
        Form {
            Section {
                Picker(selection: $style) {
                    ForEach(DetailStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Toolbar shows", systemImage: "menubar.rectangle")
                }
                .onChange(of: style) { _, new in MacChrome.style = new }
            } footer: {
                Text("To add, remove or arrange buttons, right-click the toolbar at the top of the window and choose Customize Toolbar…, then drag buttons in or out. Mail, Calendar, Tasks & notes and the Assistant each have their own toolbar.")
            }
            .listRowBackground(theme.surface)

            Section {
                Button("Restore default toolbars") { confirmReset = true }
            }
            .listRowBackground(theme.surface)

            Section("Keyboard shortcuts") {
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, item in
                    LabeledContent {
                        Text(verbatim: item.1).monospaced().environment(\.layoutDirection, .leftToRight)
                    } label: {
                        Text(item.0)
                    }
                }
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Toolbar & shortcuts")
        .onAppear { style = MacChrome.style }
        .confirmationDialog("Restore default toolbars?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Restore") { MacChrome.resetToolbars() }
        }
    }
}

/// The settings that sit directly on the main settings list on iPhone and iPad.
struct MacGeneralSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker(selection: $s.data.detailStyle) {
                    ForEach(DetailStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Buttons show", systemImage: "square.grid.2x2")
                }
                Picker(selection: $s.data.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                Picker(selection: $s.data.startModule) {
                    ForEach(PhoneTab.startChoices) { item in
                        Label(item.title, systemImage: item.icon).tag(item.rawValue)
                    }
                } label: {
                    Label("Open with", systemImage: "arrow.right.circle")
                }
            }
            .listRowBackground(theme.surface)

            Section("Privacy & tasks") {
                Toggle(isOn: $s.data.loadRemoteImages) { Label("Load remote images", systemImage: "photo") }
                Toggle(isOn: $s.data.syncTasksToReminders) { Label("Sync tasks with Reminders", systemImage: "checklist") }
                Picker(selection: $s.data.tasksSizeByImportance) {
                    Text("Off").tag(0)
                    Text("Long lists").tag(1)
                    Text("Always").tag(2)
                } label: {
                    Label("Size tasks by importance", systemImage: "textformat.size")
                }
            }
            .listRowBackground(theme.surface)

            Section("About Nameh") {
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                Link(destination: URL(string: "https://www.cepehr.de")!) {
                    LabeledContent { Text(verbatim: "www.cepehr.de").environment(\.layoutDirection, .leftToRight) } label: {
                        Label("Website", systemImage: "globe")
                    }
                }
                Link(destination: URL(string: "mailto:nameh@cepehr.de")!) {
                    LabeledContent { Text(verbatim: "nameh@cepehr.de").environment(\.layoutDirection, .leftToRight) } label: {
                        Label("E-mail", systemImage: "envelope")
                    }
                }
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("General")
    }
}
