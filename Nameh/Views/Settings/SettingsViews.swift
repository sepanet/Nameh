import SwiftUI

struct SettingsScreen: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            List {
                Section {
                    NavigationLink { AccountsSettingsView() } label: {
                        Label("Accounts", systemImage: "person.crop.circle")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Appearance & reading") {
                    NavigationLink { ThemeSettingsView() } label: { Label("Themes", systemImage: "paintpalette") }
                    NavigationLink { ReadingSettingsView() } label: {
                        Label("Reading & accessibility", systemImage: "textformat.size")
                    }
                    NavigationLink { MessageToolbarSettingsView() } label: {
                        Label("E-mail buttons", systemImage: "menubar.rectangle")
                    }
                    NavigationLink { MailListSettingsView() } label: {
                        Label("Mail list & gestures", systemImage: "hand.draw")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Writing & organising") {
                    NavigationLink { SignaturesSettingsView() } label: { Label("Signatures", systemImage: "signature") }
                    NavigationLink { TagSettingsView() } label: { Label("Tags", systemImage: "tag") }
                    NavigationLink { UndoSettingsView() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                }
                .listRowBackground(theme.surface)

                Section("Language") {
                    NavigationLink { LanguageSettingsView() } label: { Label("Language & region", systemImage: "globe") }
                    NavigationLink { TranslationSettingsView() } label: { Label("Translation", systemImage: "translate") }
                    NavigationLink { SpeechSettingsView() } label: { Label("Read aloud", systemImage: "speaker.wave.2") }
                    NavigationLink { DictionarySettingsView() } label: {
                        Label("Dictionaries", systemImage: "character.book.closed")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Intelligence") {
                    NavigationLink { AIProvidersView() } label: { Label("AI providers", systemImage: "sparkles") }
                    NavigationLink { MCPServersView() } label: {
                        Label("MCP servers", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Notifications & backup") {
                    NavigationLink { NotificationSettingsView() } label: { Label("Notifications", systemImage: "bell.badge") }
                    NavigationLink { BackupSettingsView() } label: {
                        Label("Backup & restore", systemImage: "externaldrive.badge.timemachine")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Privacy & tasks") {
                    Toggle(isOn: $s.data.loadRemoteImages) {
                        Label("Load remote images", systemImage: "photo")
                    }
                    Toggle(isOn: $s.data.syncTasksToReminders) {
                        Label("Sync tasks with Reminders", systemImage: "checklist")
                    }
                }
                .listRowBackground(theme.surface)

                Section {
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
                } header: {
                    Text("About Nameh")
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Settings")
        }
    }
}

struct LanguageSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker("App language", selection: $s.data.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        if lang == .system { Text("System").tag(lang) } else { Text(verbatim: lang.nativeName).tag(lang) }
                    }
                }
                Button("Open iOS language settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } footer: {
                Text("Choosing the language in iOS Settings also translates system dialogs.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker("Calendar", selection: $s.data.calendarSystem) {
                    ForEach(CalendarSystem.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Example", value: settings.format(.now, date: .long, time: .omitted))
            }
            .listRowBackground(theme.surface)

        }
        .themedList(theme)
        .navigationTitle("Language & region")
    }
}


// MARK: - Translation

struct TranslationSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker("Translate to", selection: $s.data.translationTarget) {
                    ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                }
                Picker("Translate button uses", selection: $s.data.defaultTranslatorID) {
                    Text("Automatic (first in list)").tag(UUID?.none)
                    ForEach(settings.data.translators.filter(\.enabled)) { t in
                        Text(verbatim: t.name).tag(Optional(t.id))
                    }
                }
                NavigationLink { TranslatorsView() } label: {
                    Label("Translation services", systemImage: "character.bubble")
                }
                Toggle("Offer to translate foreign e-mails", isOn: $s.data.offerTranslation)
            } header: {
                Text("Translation")
            } footer: {
                Text("AI translation gives the most natural Persian (correct half-spaces and punctuation). Selecting text and choosing Translate shows the result of every enabled service side by side.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Translation")
    }
}

// MARK: - Buttons on an open e-mail

enum MessageBar: String, CaseIterable, Identifiable {
    case top, floating, bottom
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .top: "Top"
        case .floating: "Floating"
        case .bottom: "Bottom"
        }
    }
}

struct MessageToolbarSettingsView: View {
    var bar: MessageBar = .top
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var selected: MessageBar = .top

    private var list: Binding<[MessageAction]> {
        @Bindable var s = settings
        switch selected {
        case .top: return $s.data.messageToolbar
        case .floating: return $s.data.floatingToolbar
        case .bottom: return $s.data.bottomToolbar
        }
    }

    private var defaults: [MessageAction] {
        switch selected {
        case .top: SettingsData().messageToolbar
        case .floating: SettingsData().floatingToolbar
        case .bottom: SettingsData().bottomToolbar
        }
    }

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                Picker("Bar", selection: $selected) {
                    ForEach(MessageBar.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            }
            if selected == .floating {
                Section {
                    Toggle("Show the floating bar", isOn: $s.data.showFloatingToolbar)
                } footer: {
                    Text("A small bar in the middle of an open e-mail. Translate appears only when the e-mail is in another language.")
                }
                .listRowBackground(theme.surface)
            }
            Section {
                ForEach(list.wrappedValue) { action in
                    Label { Text(action.title) } icon: { Image(systemName: action.icon).foregroundStyle(theme.accent) }
                }
                .onMove { list.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { list.wrappedValue.remove(atOffsets: $0) }
            } header: {
                switch selected {
                case .top: Text("Shown at the top of an e-mail")
                case .floating: Text("Shown in the floating bar")
                case .bottom: Text("Shown at the bottom of an e-mail")
                }
            } footer: {
                Text("Drag to reorder, swipe to remove. Three or four buttons fit best on iPhone. Everything stays in the ••• menu, which is always at the bottom. Hold any button to reach its settings.")
            }
            .listRowBackground(theme.surface)

            let unused = MessageAction.allCases.filter { !list.wrappedValue.contains($0) }
            if !unused.isEmpty {
                Section("Add a button") {
                    ForEach(unused) { action in
                        Button { list.wrappedValue.append(action) } label: {
                            HStack {
                                Label { Text(action.title).foregroundStyle(theme.text) } icon: { Image(systemName: action.icon) }
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                            }
                        }
                    }
                }
                .listRowBackground(theme.surface)
            }
            Section {
                Button("Restore default buttons") { list.wrappedValue = defaults }
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .environment(\.editMode, .constant(.active))
        .navigationTitle("E-mail buttons")
        .onAppear { selected = bar }
    }
}
