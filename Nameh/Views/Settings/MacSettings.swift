import SwiftUI

/// Settings on a Mac: the topics in a sidebar on the left, the chosen page on the right
/// (like System Settings), instead of one long list stretched across the window.
struct MacSettingsScreen: View {
    /// The page on screen; the rail's "Customize…" opens a page by setting it.
    static let pageKey = "macSettings.page"
    @Environment(\.theme) private var theme
    @AppStorage(MacSettingsScreen.pageKey) private var pageRaw = SettingsTopic.general.rawValue

    private var page: Binding<SettingsTopic?> {
        Binding(get: { SettingsTopic(rawValue: pageRaw) ?? .general }, set: { pageRaw = ($0 ?? .general).rawValue })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: page) {
                ForEach(SettingsTopic.groups) { group in
                    Section(group.title) {
                        ForEach(group.topics) { topic in
                            Label(topic.title, systemImage: topic.icon).tag(topic)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .macSolidBars(theme)
            .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 320)
        } detail: {
            NavigationStack {
                let topic = SettingsTopic(rawValue: pageRaw) ?? .general
                topic.view
                    .id(topic)
            }
        }
        .tint(theme.accent)
    }
}

enum SettingsTopic: String, CaseIterable, Identifiable, Hashable {
    case general, accounts, contacts
    case tasks, notes, reports
    case themes, reading, buttons, mailList
    case signatures, tags, undo
    case language, translation, speech, microphone, dictionaries
    case aiProviders, aboutMe, memory, mcp
    case notifications, icloud, backup, crashReports
    case help

    var id: String { rawValue }

    struct Group: Identifiable {
        let title: LocalizedStringKey
        let topics: [SettingsTopic]
        var id: String { topics.first?.rawValue ?? "" }
    }

    static let groups: [Group] = [
        Group(title: "General", topics: [.general, .accounts, .contacts]),
        Group(title: "Tasks & Reports", topics: [.tasks, .notes, .reports]),
        Group(title: "Appearance & reading", topics: [.themes, .reading, .buttons, .mailList]),
        Group(title: "Writing & organising", topics: [.signatures, .tags, .undo]),
        Group(title: "Language", topics: [.language, .translation, .speech, .microphone, .dictionaries]),
        Group(title: "Intelligence", topics: [.aiProviders, .aboutMe, .memory, .mcp]),
        Group(title: "Notifications & backup", topics: [.notifications, .icloud, .backup, .crashReports]),
        Group(title: "Help", topics: [.help]),
    ]

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .accounts: "Accounts"
        case .contacts: "Contacts"
        case .tasks: "Tasks"
        case .notes: "Notes"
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
        case .microphone: "Microphone"
        case .dictionaries: "Dictionaries"
        case .aiProviders: "AI providers"
        case .aboutMe: "About me (for the AI)"
        case .memory: "AI memory & suggestions"
        case .reports: "Reports"
        case .mcp: "MCP servers"
        case .notifications: "Notifications"
        case .icloud: "iCloud"
        case .backup: "Backup & restore"
        case .crashReports: "Crash reports"
        case .help: "Help"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .accounts: "person.crop.circle"
        case .contacts: "person.2"
        case .tasks: "checklist"
        case .notes: "note.text"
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
        case .microphone: "mic"
        case .dictionaries: "character.book.closed"
        case .aiProviders: "sparkles"
        case .aboutMe: "person.text.rectangle"
        case .memory: "brain"
        case .reports: "chart.bar.xaxis"
        case .mcp: "point.3.connected.trianglepath.dotted"
        case .notifications: "bell.badge"
        case .icloud: "icloud"
        case .backup: "externaldrive.badge.timemachine"
        case .crashReports: "ladybug"
        case .help: "questionmark.circle"
        }
    }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .general: MacGeneralSettingsView()
        case .accounts: AccountsSettingsView()
        case .contacts: ContactSettingsView()
        case .tasks: TaskSettingsView()
        case .notes: NoteSettingsView()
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
        case .microphone: DictationSettingsView()
        case .dictionaries: DictionarySettingsView()
        case .aiProviders: AIProvidersView()
        case .aboutMe: AIProfileView()
        case .memory: AIMemoryView()
        case .reports: ReportSettingsView()
        case .mcp: MCPServersView()
        case .notifications: NotificationSettingsView()
        case .icloud: ICloudSettingsView()
        case .backup: BackupSettingsView()
        case .crashReports: CrashReportsView()
        case .help: HelpSettingsView()
        }
    }
}

/// The side rail, the window toolbars, the toolbar of e-mail windows and the keyboard shortcuts.
/// Buttons are added, removed and moved with plain buttons (no dragging or swiping needed).
struct MacToolbarSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var style: DetailStyle = .both
    @State private var confirmReset = false
    @State private var module: PhoneTab = .mail

    private let shortcuts: [(LocalizedStringKey, String)] = [
        ("New message", "⌘N"), ("New with AI", "⌥⌘N"), ("Check for new mail", "⇧⌘N"),
        ("Reply", "⌘R"), ("Reply all", "⇧⌘R"), ("Forward", "⇧⌘F"),
        ("Flag", "⇧⌘L"), ("Mark as unread", "⇧⌘U"), ("Archive", "⌃⌘A"), ("Delete", "⌘⌫"),
        ("Previous e-mail", "⌘["), ("Next e-mail", "⌘]"), ("Print", "⌘P"),
        ("Bigger text", "⌘+"), ("Smaller text", "⌘−"), ("Actual size", "⌘0"),
        ("Settings", "⌘,"),
        ("Today", "⇧⌘T"), ("New event", "⇧⌘E"), ("New task", "⇧⌘K"), ("New note", "⇧⌘J"),
        ("Search everything", "⌘K"),
    ]

    private var toolbarItems: Binding<[String]> {
        Binding(get: { MacChrome.items(module) }, set: { new in
            settings.data.macToolbars[MacChrome.key(module)] = new
            MacChrome.rebuildToolbars()
        })
    }

    private var messageBar: Binding<[String]> {
        @Bindable var s = settings
        return Binding(get: { s.data.macMessageBar.map(\.rawValue) },
                       set: { s.data.macMessageBar = $0.compactMap(MessageAction.init(rawValue:)) })
    }

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker(selection: $s.data.macRailOnRight) {
                    Text("Left").tag(false)
                    Text("Right").tag(true)
                } label: {
                    Label("Side", systemImage: "sidebar.left")
                }
                .pickerStyle(.segmented)
                Picker(selection: $s.data.macRailFromBottom) {
                    Text("Top to bottom").tag(false)
                    Text("Bottom to top").tag(true)
                } label: {
                    Label("Order", systemImage: "arrow.up.arrow.down")
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $s.data.macRailTitles) { Label("Show titles", systemImage: "textformat") }
                ButtonListEditor(items: $s.data.macRail, allowed: PhoneTab.modules.map(\.rawValue), repeatable: []) { id in
                    let tab = PhoneTab(rawValue: id) ?? .mail
                    return (tab.titleText, tab.icon)
                }
            } header: {
                Text("Side rail")
            } footer: {
                Text("The modules at the side of the window: which ones, in which order, on which side and from which end. A right click on the rail changes the same.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker(selection: $s.data.macBandColor) {
                    ForEach(MacBandColor.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Top bar colour", systemImage: "paintpalette")
                }
                Picker(selection: $style) {
                    ForEach(DetailStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Toolbar shows", systemImage: "menubar.rectangle")
                }
                .onChange(of: style) { _, new in MacChrome.style = new }
            } footer: {
                Text("The band at the top of the window holds the search over everything (⌘K). A right click on the row of buttons changes what they show.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker("Toolbar of", selection: $module) {
                    ForEach(MacChrome.modules) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                ButtonListEditor(items: toolbarItems, allowed: MacChrome.allowedItems(module),
                                 repeatable: ["space", "flexibleSpace"]) { id in
                    let info = MacChrome.info(id)
                    return (info.title, info.icon)
                }
            } header: {
                Text("Window toolbar")
            } footer: {
                Text("Use the arrows to move a button, the minus to remove it and the plus to add one. Changes show at once.")
            }
            .listRowBackground(theme.surface)

            Section {
                ButtonListEditor(items: messageBar,
                                 allowed: MessageAction.allCases.filter { $0 != .previous && $0 != .next }.map(\.rawValue),
                                 repeatable: []) { id in
                    let action = MessageAction(rawValue: id) ?? .reply
                    return (action.titleText, action.icon)
                }
            } header: {
                Text("E-mail window")
            } footer: {
                Text("The toolbar of an e-mail opened in a window of its own (double-click it in the list).")
            }
            .listRowBackground(theme.surface)

            Section {
                Button("Restore default toolbars") { confirmReset = true }
            }
            .listRowBackground(theme.surface)

            Section {
                ForEach(Array(PhoneTab.shortcutOrder(settings.data).enumerated()), id: \.element) { i, tab in
                    LabeledContent {
                        Text(verbatim: "⌘\(i + 1)").monospaced().environment(\.layoutDirection, .leftToRight)
                    } label: {
                        Text(tab.title)
                    }
                }
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, item in
                    LabeledContent {
                        Text(verbatim: item.1).monospaced().environment(\.layoutDirection, .leftToRight)
                    } label: {
                        Text(item.0)
                    }
                }
            } header: {
                Text("Keyboard shortcuts")
            } footer: {
                Text("⌘1 to ⌘9 follow the order of the modules in the side rail: move a module and its shortcut moves with it.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Toolbar & shortcuts")
        .onAppear { style = MacChrome.style }
        .confirmationDialog("Restore default toolbars?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Restore") {
                MacChrome.resetToolbars()
                settings.data.macMessageBar = SettingsData().macMessageBar
            }
        }
    }
}

/// An ordered list of buttons with move up / move down / remove, plus the buttons that can still be added.
/// Works with a mouse, a trackpad or touch alike – no dragging or swiping.
struct ButtonListEditor: View {
    @Binding var items: [String]
    let allowed: [String]
    /// Ids that may appear more than once (spaces).
    var repeatable: Set<String> = []
    let info: (String) -> (title: String, icon: String)
    @Environment(\.theme) private var theme

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, id in
            let item = info(id)
            HStack(spacing: 10) {
                Label { Text(verbatim: item.title) } icon: { Image(systemName: item.icon).foregroundStyle(theme.accent) }
                Spacer()
                Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0)
                    .accessibilityLabel(Text("Move up"))
                Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == items.count - 1)
                    .accessibilityLabel(Text("Move down"))
                Button { items.remove(at: index) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                    .accessibilityLabel(Text("Remove"))
            }
            .buttonStyle(.borderless)
        }
        let unused = allowed.filter { repeatable.contains($0) || !items.contains($0) }
        if !unused.isEmpty {
            Menu {
                ForEach(unused, id: \.self) { id in
                    let item = info(id)
                    Button { items.append(id) } label: { Label(item.title, systemImage: item.icon) }
                }
            } label: {
                Label("Add a button", systemImage: "plus.circle.fill")
            }
        }
    }

    private func move(_ index: Int, by step: Int) {
        let target = index + step
        guard items.indices.contains(index), items.indices.contains(target) else { return }
        items.swapAt(index, target)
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

            Section("Privacy") {
                Toggle(isOn: $s.data.loadRemoteImages) { Label("Load remote images", systemImage: "photo") }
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
