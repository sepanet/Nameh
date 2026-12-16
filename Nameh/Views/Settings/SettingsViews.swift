import SwiftUI

struct SettingsScreen: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        if Platform.isMac {
            MacSettingsScreen()
        } else {
            settingsList
        }
    }

    private var settingsList: some View {
        @Bindable var s = settings
        return NavigationStack {
            List {
                Section {
                    NavigationLink { AccountsSettingsView() } label: {
                        Label("Accounts", systemImage: "person.crop.circle")
                    }
                    NavigationLink { ContactSettingsView() } label: {
                        Label("Contacts", systemImage: "person.2")
                    }
                    NavigationLink { CalendarSettingsView() } label: {
                        Label("Calendar", systemImage: "calendar")
                    }
                }
                .listRowBackground(theme.surface)

                Section {
                    NavigationLink { ThemeSettingsView() } label: { Label("Themes", systemImage: "paintpalette") }
                    NavigationLink { TabBarSettingsView() } label: { Label("Tab bar & start", systemImage: "dock.rectangle") }
                    NavigationLink { ReadingSettingsView() } label: {
                        Label("Reading & accessibility", systemImage: "textformat.size")
                    }
                    NavigationLink { MessageToolbarSettingsView() } label: {
                        Label("E-mail buttons", systemImage: "menubar.rectangle")
                    }
                    NavigationLink { MailListSettingsView() } label: {
                        Label("Mail list & gestures", systemImage: "hand.draw")
                    }
                } header: {
                    Text("Appearance & reading")
                }
                .listRowBackground(theme.surface)

                Section("Tasks & Reports") {
                    NavigationLink { TaskSettingsView() } label: { Label("Tasks", systemImage: "checklist") }
                    NavigationLink { NoteSettingsView() } label: { Label("Notes", systemImage: "note.text") }
                    NavigationLink { ReportSettingsView() } label: { Label("Reports", systemImage: "chart.bar.xaxis") }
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
                    NavigationLink { DictationSettingsView() } label: { Label("Microphone", systemImage: "mic") }
                    NavigationLink { DictionarySettingsView() } label: {
                        Label("Dictionaries", systemImage: "character.book.closed")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Intelligence") {
                    NavigationLink { AIProvidersView() } label: { Label("AI providers", systemImage: "sparkles") }
                    NavigationLink { AIProfileView() } label: { Label("About me (for the AI)", systemImage: "person.text.rectangle") }
                    NavigationLink { AIMemoryView() } label: { Label("AI memory & suggestions", systemImage: "brain") }
                    NavigationLink { MCPServersView() } label: {
                        Label("MCP servers", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Notifications & backup") {
                    NavigationLink { NotificationSettingsView() } label: { Label("Notifications", systemImage: "bell.badge") }
                    NavigationLink { ICloudSettingsView() } label: { Label("iCloud", systemImage: "icloud") }
                    NavigationLink { BackupSettingsView() } label: {
                        Label("Backup & restore", systemImage: "externaldrive.badge.timemachine")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Privacy") {
                    Toggle(isOn: $s.data.loadRemoteImages) {
                        Label("Load remote images", systemImage: "photo")
                    }
                }
                .listRowBackground(theme.surface)

                Section("Help") {
                    HelpRows()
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
                    NavigationLink { CrashReportsView() } label: {
                        Label("Crash reports", systemImage: "ladybug")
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

    /// Example times for the date format: an hour ago, yesterday, four days, two months and over a year ago.
    private static let samples: [TimeInterval] = [-3_600, -86_400 - 1_800, -4 * 86_400, -61 * 86_400, -400 * 86_400]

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

            Section {
                Picker("Date format", selection: $s.data.listDateStyle) {
                    ForEach(ListDateStyle.allCases) { Text($0.title).tag($0) }
                }
                Picker("Show the time", selection: $s.data.listTimeShown) {
                    ForEach(ListTimeShown.allCases) { Text($0.title).tag($0) }
                }
                .disabled(settings.data.listDateStyle == .relative && settings.data.listTimeShown != .always)
                Picker("Clock", selection: $s.data.clockStyle) {
                    ForEach(ClockStyle.allCases) { Text($0.title).tag($0) }
                }
                ForEach(Self.samples, id: \.self) { offset in
                    let date = Date.now.addingTimeInterval(offset)
                    LabeledContent {
                        Text(verbatim: settings.listDate(date))
                            .monospacedDigit()
                            .foregroundStyle(theme.text)
                    } label: {
                        Text(verbatim: settings.format(date, date: .abbreviated, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                }
            } header: {
                Text("Dates in lists")
            } footer: {
                Text("How the mail list, notes and search results show when something came. Each example shows a date and how it looks in the list.")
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
                Picker(selection: $s.data.detailStyle) {
                    ForEach(DetailStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Buttons show", systemImage: "square.grid.2x2")
                }
            } footer: {
                Text("Buttons show: icons only, titles only, or an icon with a small title wherever there is room (e-mail bars, writing, notes, multiple selection).")
            }
            .listRowBackground(theme.surface)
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
                // Row identities differ per bar and per section, so a button moved between the two
                // lists is drawn fresh instead of reusing the other list's row (which lost its edit controls).
                ForEach(list.wrappedValue, id: \.self) { action in
                    Label { Text(action.title) } icon: { Image(systemName: action.icon).foregroundStyle(theme.accent) }
                        .id("used-\(selected)-\(action.rawValue)")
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

            let unused = MessageAction.allCases.filter { !list.wrappedValue.contains($0) && !MessageAction.retired.contains($0) }
            if !unused.isEmpty {
                Section("Add a button") {
                    ForEach(unused) { action in
                        Button { withAnimation { list.wrappedValue.append(action) } } label: {
                            HStack {
                                Label { Text(action.title).foregroundStyle(theme.text) } icon: { Image(systemName: action.icon) }
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                            }
                        }
                        .id("unused-\(selected)-\(action.rawValue)")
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
        .id(selected)
        .navigationTitle("E-mail buttons")
        .onAppear { selected = bar }
    }
}

// MARK: - Crash reports

struct CrashReportsView: View {
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var reports: [CrashReports.Report] = []

    var body: some View {
        List {
            Section {
                if reports.isEmpty {
                    Text("No crash reports yet.").foregroundStyle(theme.secondaryText)
                }
                ForEach(reports) { report in
                    HStack(spacing: 12) {
                        Image(systemName: report.kind == "Crash" ? "exclamationmark.triangle.fill" : "hourglass")
                            .foregroundStyle(report.kind == "Crash" ? .red : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(settings.format(report.date)).foregroundStyle(theme.text)
                            Text(verbatim: report.summary.isEmpty ? report.kind : "\(report.kind) · \(report.summary)")
                                .font(.caption).foregroundStyle(theme.secondaryText).lineLimit(2)
                        }
                        Spacer()
                        ShareLink(item: report.url) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.borderless)
                    }
                    .swipeActions {
                        Button(role: .destructive) { CrashReports.delete(report); reload() } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            } footer: {
                Text("iOS hands crash and freeze reports to Nameh the next time it starts, usually within a day. They stay on this iPhone until you share them, for example by e-mail to the developer. Crashes you sent from TestFlight (“Share” after a crash) go to App Store Connect › TestFlight › Crashes instead.")
            }
            .listRowBackground(theme.surface)

            if !reports.isEmpty {
                Section {
                    ShareLink(items: reports.map(\.url)) { Label("Share all", systemImage: "square.and.arrow.up.on.square") }
                    Button("Delete all", role: .destructive) { CrashReports.deleteAll(); reload() }
                }
                .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle("Crash reports")
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .crashReportsChanged)) { _ in reload() }
    }

    private func reload() { reports = CrashReports.all() }
}

// MARK: - About me (AI profile)

struct AIProfileView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Text("The AI reads this before summarising, finding tasks and writing for you. Write in any language, as freely as you like. Nothing is sent anywhere except to your own AI provider, together with the request.")
                    .font(.footnote).foregroundStyle(theme.secondaryText)
            }
            .listRowBackground(Color.clear)
            field("Who I am", "person",
                  "e.g. My job, what I am responsible for, the people I work with most …",
                  $s.data.profileAboutMe)
            field("What counts as my task", "checklist",
                  "e.g. Only requests addressed to me and deadlines that concern me. Ignore newsletters, ads and automatic notifications.",
                  $s.data.profileTasks)
            field("What summaries must keep", "text.badge.star",
                  "e.g. Always keep names, dates, amounts and reference numbers. Short, in my language.",
                  $s.data.profileSummaries)
            field("How I write e-mails", "pencil.line",
                  "e.g. Friendly but formal, short paragraphs, my usual greeting and sign-off …",
                  $s.data.profileWriting)
        }
        .scrollContentBackground(.hidden)
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("About me (for the AI)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func field(_ title: LocalizedStringKey, _ icon: String, _ example: LocalizedStringKey, _ text: Binding<String>) -> some View {
        Section {
            TextField(example, text: text, axis: .vertical)
                .lineLimit(3...12)
        } header: {
            Label(title, systemImage: icon)
        }
        .listRowBackground(theme.surface)
    }
}

/// Which modules sit in the tab bar, in which order, and which one the app opens with.
struct TabBarSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        let order = PhoneTab.ordered(settings.data)
        List {
            Section {
                Picker(selection: $s.data.startModule) {
                    ForEach(PhoneTab.startChoices) { item in
                        Label(item.title, systemImage: item.icon).tag(item.rawValue)
                    }
                } label: {
                    Label("Open with", systemImage: "arrow.right.circle")
                }
            } footer: {
                Text("The module the app shows when it starts.")
            }
            .listRowBackground(theme.surface)

            Section {
                ForEach(order) { item in
                    Toggle(isOn: shown(item)) {
                        Label(item.title, systemImage: item.icon)
                    }
                }
                .onMove { from, to in
                    var list = order.map(\.rawValue)
                    list.move(fromOffsets: from, toOffset: to)
                    settings.data.tabBarOrder = list
                }
            } header: {
                Text("Tab bar")
            } footer: {
                Text("Drag to change the order. On iPhone five items fit; the rest, and what is switched off, is under More.")
            }
            .listRowBackground(theme.surface)

            Section {
                Button("Restore default") {
                    settings.data.tabBarOrder = PhoneTab.modules.map(\.rawValue)
                    settings.data.tabBarHidden = []
                }
            }
            .listRowBackground(theme.surface)
        }
        .environment(\.editMode, .constant(.active))
        .themedList(theme)
        .navigationTitle("Tab bar & start")
    }

    private func shown(_ item: PhoneTab) -> Binding<Bool> {
        Binding(get: { !settings.data.tabBarHidden.contains(item.rawValue) }, set: { on in
            settings.data.tabBarHidden.removeAll { $0 == item.rawValue }
            if !on { settings.data.tabBarHidden.append(item.rawValue) }
        })
    }
}

// MARK: - Microphone

/// Turns the microphone in text fields on or off and explains, per language, how speech becomes text.
struct DictationSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @AppStorage("dictation.language") private var language = ""

    private var code: String { language.isEmpty ? settings.uiLanguageCode : language }

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Toggle(isOn: $s.data.dictationEnabled) {
                    Label("Microphone in text fields", systemImage: "mic")
                }
            } footer: {
                Text("A small microphone next to every field you can type in: new tasks, reports, notes, e-mails, comments and the assistant. Hold it to choose the spoken language.")
            }
            .listRowBackground(theme.surface)

            if settings.data.dictationEnabled {
                Section {
                    Picker("Spoken language", selection: Binding(get: { code }, set: { language = $0 })) {
                        ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                    }
                    status(for: code)
                }
                .listRowBackground(theme.surface)

                Section {
                    Toggle(isOn: $s.data.dictationUseAI) {
                        Label("Use AI for other languages", systemImage: "sparkles")
                    }
                    Toggle(isOn: $s.data.dictationAlwaysAI) {
                        Label("Use AI for every language", systemImage: "wand.and.stars")
                    }
                    .disabled(!Dictation.hasAIService(settings))
                    if let name = Dictation.aiServiceName(settings) {
                        LabeledContent("Speech service") { Text(verbatim: name) }
                    } else {
                        Label("No OpenAI, Groq or Gemini key is set up, so the microphone stays off for languages the device does not recognise. Add a key under AI providers.", systemImage: "key.slash")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } footer: {
                    Text("For languages the iPhone, iPad or Mac does not recognise itself (for example Persian). What you say is sent in pieces, at each pause, to an AI speech service with your own key – OpenAI's newest transcription model, Groq's Whisper large-v3 or Gemini, the best you have a key for – so the text appears while you speak. Silence is never sent. Languages the device knows are always recognised on the device.")
                }
                .listRowBackground(theme.surface)

                Section("All languages") {
                    ForEach(translationLanguages, id: \.self) { lang in
                        LabeledContent {
                            badge(Dictation.support(for: lang, settings: settings))
                        } label: {
                            Text(verbatim: settings.languageName(lang))
                        }
                    }
                }
                .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle("Microphone")
    }

    @ViewBuilder
    private func status(for lang: String) -> some View {
        switch Dictation.support(for: lang, settings: settings) {
        case .device:
            Label("Recognised by the device itself", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .ai:
            Label("The device does not support this language – the AI turns speech into text", systemImage: "sparkles").foregroundStyle(theme.accent)
        case .none:
            Label("The device does not support this language and no AI speech service is available, so the microphone is off for it", systemImage: "mic.slash").foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func badge(_ support: Dictation.Support) -> some View {
        switch support {
        case .device: Text("Device").foregroundStyle(.green)
        case .ai: Text("AI").foregroundStyle(theme.accent)
        case .none: Text("Off").foregroundStyle(.orange)
        }
    }
}
