import SwiftUI
import SwiftData

@main
struct NamehApp: App {
    @State private var settings = SettingsStore.shared
    @State private var mail = MailStore()
    @State private var calendar = CalendarService()
    @State private var mcp = MCPManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let container: ModelContainer

    init() {
        container = Self.openDatabase()
        // Widgets: what they show, and their buttons (which the system may run in the app while it is in the background).
        let database = container
        MainActor.assumeIsolated { WidgetBridge.start(container: database) }
        #if NAMEH_DEMO
        if DemoRun.preparing { DemoRun.seed(container) }
        #endif
        NotificationService.shared.start()
        CrashReports.shared.start()
        Self.styleNavigationTitles(language: SettingsStore.shared.uiLanguageCode)
    }

    /// The database on the device. iCloud sync is Nameh's own (CloudSync, CKSyncEngine), so SwiftData must not mirror
    /// the store to CloudKit itself: with the iCloud entitlement its default is `.automatic`, which refuses models with
    /// unique attributes and made every launch of 12.1 crash. If the store still cannot be opened, the app starts with
    /// an empty in-memory store and says so, instead of quitting; nothing on the device is deleted.
    private static func openDatabase() -> ModelContainer {
        let schema = Schema([MailAccount.self, MailMessage.self, MailComment.self, TaskItem.self, Note.self, JournalEntry.self])
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .none))
        } catch {
            databaseError = String(describing: error)
            do {
                return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true,
                                                                                         cloudKitDatabase: .none))
            } catch {
                fatalError("Could not open the database: \(error)")
            }
        }
    }

    /// Set when the database could not be opened; the app then runs on an empty temporary store.
    nonisolated(unsafe) static var databaseError: String?

    /// Persian and Arabic titles use Vazirmatn instead of the system's Arabic font.
    static func styleNavigationTitles(language: String) {
        let bar = UINavigationBar.appearance()
        guard ["fa", "ar", "ur", "ps"].contains(language),
              let large = UIFont(name: "Vazirmatn-Bold", size: 32),
              let inline = UIFont(name: "Vazirmatn-Bold", size: 17) else {
            // After Persian: the system's own fonts again.
            bar.largeTitleTextAttributes = nil
            bar.titleTextAttributes = nil
            UITabBarItem.appearance().setTitleTextAttributes(nil, for: .normal)
            return
        }
        let metrics = UIFontMetrics(forTextStyle: .largeTitle)
        bar.largeTitleTextAttributes = [.font: metrics.scaledFont(for: large)]
        bar.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)]
        if let tab = UIFont(name: "Vazirmatn-Regular", size: 10) {
            UITabBarItem.appearance().setTitleTextAttributes([.font: tab], for: .normal)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(mail)
                .environment(calendar)
                .environment(mcp)
                .environment(\.locale, settings.locale)
                .modifier(LanguageDirectionModifier(language: settings.data.appLanguage))
                .preferredColorScheme(settings.data.appearance.colorScheme)
                // Links from widgets, Live Activities and the assistant (nameh://…).
                .onOpenURL { url in NotificationRouter.shared.open(url) }
        }
        .modelContainer(container)
        .commands { NamehCommands(language: settings.data.appLanguage) }

        // On the Mac a double click opens an e-mail in a window of its own.
        WindowGroup(id: MessageWindow.sceneID, for: String.self) { $uid in
            MessageWindow(uid: uid)
                .environment(settings)
                .environment(mail)
                .environment(calendar)
                .environment(mcp)
                .environment(\.locale, settings.locale)
                .modifier(LanguageDirectionModifier(language: settings.data.appLanguage))
                .preferredColorScheme(settings.data.appearance.colorScheme)
                .onOpenURL { url in NotificationRouter.shared.open(url) }
        }
        .modelContainer(container)
        .defaultSize(width: 920, height: 820)
        // Freely resizable (wider too); only the content's minimum size counts.
        .windowResizability(.contentMinSize)

        // … and a note as well.
        WindowGroup(id: NoteWindow.sceneID, for: UUID.self) { $id in
            NoteWindow(id: id)
                .environment(settings)
                .environment(mail)
                .environment(calendar)
                .environment(mcp)
                .environment(\.locale, settings.locale)
                .modifier(LanguageDirectionModifier(language: settings.data.appLanguage))
                .preferredColorScheme(settings.data.appearance.colorScheme)
                .onOpenURL { url in NotificationRouter.shared.open(url) }
        }
        .modelContainer(container)
        .defaultSize(width: 720, height: 760)
        .windowResizability(.contentMinSize)

        // On the Mac each new message gets a window of its own.
        WindowGroup(id: ComposeWindow.sceneID, for: UUID.self) { $id in
            ComposeWindow(id: id)
                .environment(settings)
                .environment(mail)
                .environment(calendar)
                .environment(mcp)
                .environment(\.locale, settings.locale)
                .modifier(LanguageDirectionModifier(language: settings.data.appLanguage))
                .preferredColorScheme(settings.data.appearance.colorScheme)
                .onOpenURL { url in NotificationRouter.shared.open(url) }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            // The scripted CI run works offline with sample data.
            if DemoRun.isOn { mail.attach(container.mainContext); return }
            if phase == .active {
                ReportTimers.shared.syncActivities { id in
                    SettingsStore.shared.data.journalCategories.first { $0.id == id }?.colorHex ?? "#4C6EF5"
                }
                mail.attach(container.mainContext)
                mail.startLiveUpdates()
                // What could not be sent goes out again.
                Outbox.shared.start(mail: mail)
                Trash.purge(container.mainContext)
                // iCloud (Apple's service; Nameh has no server): the Drive folder for backups, and sync when it is on.
                CloudDrive.shared.start()
                CloudSync.shared.start(context: container.mainContext, mail: mail)
                Task {
                    // Give the mail refresh a head start; the review only reads what is already on the device.
                    try? await Task.sleep(for: .seconds(8))
                    await MemoryService.shared.runIfDue(context: container.mainContext, calendar: calendar)
                }
                Task { await PushService.shared.registerIfEnabled(context: container.mainContext) }
                if !Onboarding.shared.coversApp { Task { await NotificationService.shared.askOnce() } }
                // Ticks made in a widget while the app was closed, then a fresh copy for the widgets.
                WidgetBridge.catchUp()
            }
            guard phase == .background else { return }
            mail.flushPending()
            WidgetBridge.publish()
            CloudSync.shared.pause()
            mail.stopLiveUpdates()
            mail.closeConnections()
            NotificationService.scheduleBackgroundRefresh()
            mail.attach(container.mainContext)
            Task {
                await NotificationService.shared.rescheduleAll(context: container.mainContext, calendar: calendar)
            }
            Task { await BackupService.shared.autoBackupIfDue(context: container.mainContext) }
        }
        .backgroundTask(.appRefresh(NotificationService.refreshTaskID)) {
            NotificationService.scheduleBackgroundRefresh()
            await backgroundCheck()
        }
    }

    /// New mail check while the app is in the background.
    @MainActor private func backgroundCheck() async {
        mail.attach(container.mainContext)
        Outbox.shared.start(mail: mail)
        await NotificationService.shared.refreshStatus()
        await mail.refreshAll()
        await NotificationService.shared.rescheduleAll(context: container.mainContext, calendar: calendar)
        await BackupService.shared.autoBackupIfDue(context: container.mainContext)
        await MemoryService.shared.runIfDue(context: container.mainContext, calendar: calendar)
        WidgetBridge.publish()
    }
}

/// Forces RTL/LTR layout when the user picked an in-app language different from the system one.
struct LanguageDirectionModifier: ViewModifier {
    let language: AppLanguage
    func body(content: Content) -> some View {
        // In another language the screen is built anew: views that make their texts in code would keep the old ones, and
        // lists drawn by UIKit the old mirroring. The module on screen stays (`RootView.keptModule`).
        // The swap is never animated: together with an animation that runs in the same moment (the tour, a sheet) the
        // old screens stayed alive under the new ones, and both answered to commands.
        let key = language == .system ? AppStrings.systemLanguage : language.rawValue
        content.environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
            // Mac: sheets and panels do not take the direction from the view that opens them, but from the window.
            .background {
                if Platform.isMac {
                    WindowSceneReader {
                        $0.traitOverrides.layoutDirection = language.isRTL ? .rightToLeft : .leftToRight
                        WindowDirection.shared.set(rtl: language.isRTL)
                    }
                }
            }
            .id(key)
            .transition(.identity)
            .transaction(value: key) { t in
                t.animation = nil
                t.disablesAnimations = true
            }
    }
}

/// Mac: every sheet is a window of its own, which knows neither the direction of the view that opened it nor that of
/// its window scene. Each window gets the direction of the app's language when it appears.
@MainActor
final class WindowDirection {
    static let shared = WindowDirection()
    private let windows = NSHashTable<UIWindow>.weakObjects()
    private var direction: UITraitEnvironmentLayoutDirection?
    private var watch: NSObjectProtocol?

    func set(rtl: Bool) {
        direction = rtl ? .rightToLeft : .leftToRight
        if watch == nil {
            watch = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: nil) { note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? UIWindow else { return }
                    WindowDirection.shared.apply(to: window)
                }
            }
        }
        windows.allObjects.forEach(apply)
    }

    private func apply(to window: UIWindow) {
        // Not the system's own windows (text input).
        let name = String(describing: type(of: window))
        guard let direction, !name.contains("Input"), !name.contains("TextEffects"), !name.contains("Keyboard") else { return }
        windows.add(window)
        window.traitOverrides.layoutDirection = direction
        window.rootViewController?.traitOverrides.layoutDirection = direction
    }
}

enum AppTab: Hashable { case mail, calendar, contacts, tasks, assistant, settings }

/// A module: a tab of the tab bar on iPhone and iPad, a button of the side rail on the Mac.
/// Tasks, notes and reports each have their own (menu commands know them as AppTab.tasks with a section).
enum PhoneTab: String, CaseIterable, Identifiable {
    case mail, calendar, contacts, tasks, notes, reports, assistant, settings, more
    var id: String { rawValue }

    static let modules: [PhoneTab] = [.mail, .calendar, .contacts, .tasks, .notes, .reports, .assistant, .settings]

    /// The modules in the order the user put them (the rail on the Mac, the tab bar elsewhere), for ⌘1 … ⌘9.
    @MainActor static func shortcutOrder(_ d: SettingsData) -> [PhoneTab] {
        var seen = Set<PhoneTab>()
        var list = (Platform.isMac ? d.macRail : d.tabBarOrder).compactMap(PhoneTab.init(rawValue:))
            .filter { startChoices.contains($0) && seen.insert($0).inserted }
        list += startChoices.filter { !seen.contains($0) }
        return Array(list.prefix(9))
    }

    var goCommand: AppCommand? {
        switch self {
        case .mail: .goMail
        case .calendar: .goCalendar
        case .contacts: .goContacts
        case .tasks: .goTasks
        case .notes: .goNotes
        case .reports: .goReports
        case .assistant: .goAssistant
        case .settings: .goSettings
        case .more: nil
        }
    }
    /// What the app can open with.
    static let startChoices: [PhoneTab] = [.mail, .calendar, .contacts, .tasks, .notes, .reports, .assistant]

    var title: LocalizedStringKey {
        switch self {
        case .mail: "Mail"
        case .calendar: "Calendar"
        case .contacts: "Contacts"
        case .tasks: "Tasks"
        case .notes: "Notes"
        case .reports: "Reports"
        case .assistant: "Assistant"
        case .settings: "Settings"
        case .more: "More"
        }
    }

    var titleText: String {
        switch self {
        case .mail: String(app: "Mail")
        case .calendar: String(app: "Calendar")
        case .contacts: String(app: "Contacts")
        case .tasks: String(app: "Tasks")
        case .notes: String(app: "Notes")
        case .reports: String(app: "Reports")
        case .assistant: String(app: "Assistant")
        case .settings: String(app: "Settings")
        case .more: String(app: "More")
        }
    }

    var icon: String {
        switch self {
        case .mail: "envelope"
        case .calendar: "calendar"
        case .contacts: "person.2"
        case .tasks: "checklist"
        case .notes: "note.text"
        case .reports: "chart.pie"
        case .assistant: "sparkles"
        case .settings: "gearshape"
        case .more: "ellipsis"
        }
    }

    /// The module behind the tab (menu commands and the Mac know five).
    var module: AppTab {
        switch self {
        case .mail, .more: .mail
        case .calendar: .calendar
        case .contacts: .contacts
        case .tasks, .notes, .reports: .tasks
        case .assistant: .assistant
        case .settings: .settings
        }
    }

    /// The section of "Tasks & notes" on the Mac.
    var section: String? {
        switch self {
        case .tasks: "tasks"
        case .notes: "notes"
        case .reports: "reports"
        default: nil
        }
    }

    static func target(_ module: AppTab, section: String?) -> PhoneTab {
        switch module {
        case .mail: return .mail
        case .calendar: return .calendar
        case .contacts: return .contacts
        case .assistant: return .assistant
        case .settings: return .settings
        case .tasks: return section.flatMap(PhoneTab.init(rawValue:)).flatMap { $0.module == .tasks ? $0 : nil } ?? .tasks
        }
    }

    /// The modules in the order the user chose (modules added in later versions at the end).
    static func ordered(_ d: SettingsData) -> [PhoneTab] {
        var order = d.tabBarOrder.compactMap(PhoneTab.init(rawValue:)).filter { $0 != .more }
        for m in modules where !order.contains(m) { order.append(m) }
        return order
    }

    /// The tab bar from the settings: what sits in the bar, and what is under More.
    /// A compact width holds five items; when more are wanted the fifth becomes More.
    static func layout(_ d: SettingsData, compact: Bool) -> (bar: [PhoneTab], more: [PhoneTab]) {
        let order = ordered(d)
        let hidden = Set(d.tabBarHidden)
        var bar = order.filter { !hidden.contains($0.rawValue) }
        var more = order.filter { hidden.contains($0.rawValue) }
        if bar.isEmpty {
            bar = [.mail]
            more.removeAll { $0 == .mail }
        }
        let limit = compact ? 5 : 8
        if bar.count + (more.isEmpty ? 0 : 1) > limit {
            let keep = limit - 1
            more = Array(bar[keep...]) + more
            bar = Array(bar[..<keep])
        }
        return (bar, more)
    }
}

/// One module as the content of a tab.
struct PhoneModuleView: View {
    let tab: PhoneTab

    var body: some View {
        switch tab {
        case .mail: MailRootView()
        case .calendar: CalendarScreen()
        case .contacts: ContactsScreen()
        case .tasks: TasksScreen()
        case .notes: NotesScreen()
        case .reports: ReportsScreen()
        case .assistant: AssistantScreen()
        case .settings: SettingsScreen()
        case .more: EmptyView()
        }
    }
}

/// The "More" tab: the modules that do not fit in the tab bar or were taken out of it.
/// The chosen module takes the tab's place; tapping the tab again shows the list.
struct MoreTabView: View {
    let items: [PhoneTab]
    @Binding var current: PhoneTab?
    @Environment(\.theme) private var theme

    var body: some View {
        if let current, items.contains(current) {
            PhoneModuleView(tab: current)
        } else {
            NavigationStack {
                List {
                    Section {
                        ForEach(items) { item in
                            Button { current = item } label: {
                                Label { Text(item.title).foregroundStyle(theme.text) } icon: {
                                    Image(systemName: item.icon).foregroundStyle(theme.accent)
                                }
                            }
                        }
                    } footer: {
                        Text("Tap the tab again to come back to this list. Settings › Tab bar & start chooses what sits in the tab bar.")
                    }
                    .listRowBackground(theme.surface)
                }
                .themedList(theme)
                .navigationTitle("More")
            }
        }
    }
}

struct RootView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @Environment(CalendarService.self) private var calendarService
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var lookup = LookupCoordinator()
    /// The module on screen as menu commands know it (follows `phoneTab`).
    @State private var tab: AppTab
    /// The module on screen: the tab on iPhone and iPad, the rail's choice on the Mac.
    @State private var phoneTab: PhoneTab
    /// The module shown in the More tab, if one was picked there.
    @State private var moreCurrent: PhoneTab?
    @State private var started = false
    #if NAMEH_DEMO
    @State private var probe = DemoProbe("RootView")
    #endif
    private var router: NotificationRouter { .shared }
    /// The module on screen while the app runs: when the window is built anew (a change of writing direction
    /// in Settings), it opens there again instead of at the start module.
    nonisolated(unsafe) private static var keptModule: PhoneTab?

    init() {
        let start = Self.keptModule ?? PhoneTab(rawValue: SettingsStore.shared.data.startModule) ?? .mail
        _tab = State(initialValue: start.module)
        _phoneTab = State(initialValue: start)
    }

    private var layout: (bar: [PhoneTab], more: [PhoneTab]) {
        PhoneTab.layout(settings.data, compact: sizeClass != .regular)
    }

    /// The tab on screen, with More resolved to the module picked there.
    private var shownTab: PhoneTab { phoneTab == .more ? (moreCurrent ?? .more) : phoneTab }

    /// Shows a module: in the tab bar, or under More.
    private func show(_ target: PhoneTab) {
        if layout.bar.contains(target) {
            phoneTab = target
        } else {
            moreCurrent = target
            phoneTab = .more
        }
    }

    /// Goes to a module from a notification, a link or a menu command.
    private func go(_ module: AppTab, section: String? = nil) {
        if Platform.isMac {
            phoneTab = PhoneTab.target(module, section: section)
        } else {
            show(PhoneTab.target(module, section: section))
        }
    }

    /// The tab bar's selection; tapping the More tab while it is shown goes back to its list.
    private var phoneSelection: Binding<PhoneTab> {
        Binding(get: { phoneTab }, set: { new in
            if new == .more && phoneTab == .more { moreCurrent = nil }
            phoneTab = new
            // Mail tapped twice: the next inbox (all, each account, recent e-mails).
            if new == .mail { MailStore.tappedMail() }
        })
    }

    /// iPhone and iPad: a tab bar. Mac: one module fills the window, the rail at the side switches modules
    /// (like desktop mail programs) and the window toolbar holds the module's buttons.
    @ViewBuilder
    private var modules: some View {
        if Platform.isMac {
            MacWindowShell(tab: $phoneTab) {
                PhoneModuleView(tab: phoneTab)
            }
            .background(WindowSceneReader { scene in MacChrome.show(phoneTab, in: scene) })
            .onChange(of: phoneTab, initial: true) { _, new in
                tab = new.module
                Self.keptModule = new
                MacChrome.show(new, in: nil)
            }
        } else {
            let tabs = layout
            TabView(selection: phoneSelection) {
                ForEach(tabs.bar) { item in
                    PhoneModuleView(tab: item)
                        .tag(item)
                        .tabItem { Label(item.title, systemImage: item.icon) }
                }
                if !tabs.more.isEmpty {
                    MoreTabView(items: tabs.more, current: $moreCurrent)
                        .tag(PhoneTab.more)
                        .tabItem {
                            Label(moreCurrent?.title ?? PhoneTab.more.title, systemImage: moreCurrent?.icon ?? PhoneTab.more.icon)
                        }
                }
            }
            .onAppear {
                // The start module may be under More.
                guard !started else { return }
                started = true
                show(phoneTab)
            }
            .onChange(of: shownTab) { _, new in
                tab = new.module
                if new != .more { Self.keptModule = new }
            }
        }
    }

    var body: some View {
        let theme = settings.theme(for: colorScheme)
        modules
        .composer(item: Bindable(mail).reopenCompose)
        .environment(\.theme, theme)
        .environment(\.calendar, settings.calendar)
        .environment(lookup)
        .tint(theme.accent)
        .overlay(alignment: .bottom) {
            SpeechPlayerBar()
                .environment(\.theme, theme)
                .padding(.bottom, Platform.isMac ? 16 : 84)
                .animation(.spring(duration: 0.3), value: SpeechReader.shared.isActive)
        }
        .sheet(item: Bindable(lookup).request) { request in
            DictionaryLookupView(request: request)
                .environment(\.theme, theme)
                .environment(\.calendar, settings.calendar)
                .environment(settings)
                .environment(lookup)
        }
        .sheet(isPresented: Bindable(router).showOutbox) {
            OutboxView()
                .environment(\.theme, theme)
                .environment(settings)
                .environment(mail)
        }
        .sheet(item: Bindable(router).helpModule) { module in
            ModuleHelpView(module: module)
                .environment(\.theme, theme)
                .environment(settings)
        }
        .sheet(isPresented: Bindable(router).showUniversalSearch) {
            UniversalSearchSheet(text: UniversalSearch.consumePending())
                .environment(\.theme, theme)
                .environment(\.calendar, settings.calendar)
                .environment(settings)
                .environment(calendarService)
        }
        .overlay(alignment: .bottom) {
            if let banner = mail.undoBanner {
                UndoBar(banner: banner) { mail.undoBanner = nil }
                    .environment(\.theme, theme)
                    .padding(.horizontal, 16)
                    .padding(.bottom, Platform.isMac ? 16 : 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(banner.id)
            }
        }
        .animation(.spring(duration: 0.3), value: mail.undoBanner?.id)
        .safeAreaInset(edge: .top) {
            if NamehApp.databaseError != nil {
                Label("Nameh could not open its data on this device and is running with an empty, temporary store. Nothing was deleted. Please restart the app; if this stays, send the developer a crash report from Settings › Help.",
                      systemImage: "exclamationmark.octagon.fill")
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red)
            }
        }
        .modifier(SuggestionsNoteModifier(theme: theme))
        // The first start (terms, first account, tour) and the tour when it is replayed: over everything else.
        .overlay {
            let tabs = layout
            OnboardingLayer(select: { target in
                if Platform.isMac { phoneTab = target } else { show(target) }
            }, tabBar: tabs.bar, hasMore: !tabs.more.isEmpty)
            .environment(\.theme, theme)
        }
        .sheet(item: Binding(get: { router.accountSettingsID.map(AccountRef.init) },
                             set: { router.accountSettingsID = $0?.id })) { ref in
            AccountSettingsSheet(accountID: ref.id).environment(\.theme, theme)
        }
        // A password the server did not take: asked for once per start (see SignInProblemHost).
        .background { SignInProblemHost().environment(\.theme, theme) }
        .onAppCommand { command in
            // The Mac has the search over everything in the band at the top of the window (it answers there).
            if command == .searchEverything && !Platform.isMac {
                UniversalSearch.shared.clear()
                router.showUniversalSearch = true
                return
            }
            // Commands for another module switch to it first; that module picks the command up when it appears.
            guard let module = command.module else { return }
            if Platform.isMac {
                let target = PhoneTab.target(module, section: Self.section(for: command))
                guard target != phoneTab else { return }
                CommandCenter.shared.handOver(command)
                phoneTab = target
                return
            }
            let target = PhoneTab.target(module, section: Self.section(for: command))
            guard target != shownTab else { return }
            // Tabs in the bar stay alive and get the command themselves; a module under More is made anew.
            if !layout.bar.contains(target) { CommandCenter.shared.handOver(command) }
            show(target)
        }
        .onChange(of: tab, initial: true) { _, new in CommandCenter.shared.currentTab = new }
        // Kept out of RootView itself: a change here must not redraw the whole app.
        .background { if Platform.isMac { MacToolbarSync() } }
        .onChange(of: settings.data.undoSeconds, initial: true) { _, new in mail.undoSeconds = new }
        // `initial`: a notification tapped while the app was closed sets the tab before this window exists.
        .onChange(of: router.tab, initial: true) { _, new in
            guard let new else { return }
            go(new, section: router.tabSection ?? (new == .tasks ? "tasks" : nil))
            if new == .tasks && router.tabSection != "notes" { router.openSuggestions = false }
            router.tabSection = nil
            router.tab = nil
        }
        .task {
            AppObjects.mail = mail
            AppObjects.calendar = calendarService
            mail.attach(context); AIService.shared.mail = mail
            #if NAMEH_DEMO
            if DemoRun.isOn {
                // A task of its own: this one ends when the window is built anew (a change of writing direction).
                let mail = mail
                Task { if DemoRun.languageOnly { await DemoRun.runLanguage(mail: mail) } else if DemoRun.phone { await DemoRun.runPhone(mail: mail) } else { await DemoRun.run(mail: mail) } }
                return
            }
            #endif
            BackupService.shared.removeDuplicateAccounts(context: context, mail: mail)
            await mail.refreshAll()
            // Names for the addresses in Sent and Drafts.
            ContactBook.shared.loadIfNeeded(context: context)
            NotificationService.shared.updateBadge(context: context)
            if settings.data.davAccounts.contains(where: { $0.service == .contacts }) {
                await DavStore.shared.refreshContacts()
                ContactBook.shared.reload(context: context)
            }
        }
    }
}

extension RootView {
    fileprivate static func section(for command: AppCommand) -> String? {
        switch command {
        case .newNote, .goNotes: "notes"
        case .newTask, .goTasks: "tasks"
        case .goReports, .newReport, .startTimer: "reports"
        default: nil
        }
    }
}

/// When the app opens and the AI has task suggestions waiting, a small note offers them.
/// A modifier of its own, so a change here does not redraw the whole app.
@MainActor
private struct SuggestionsNoteModifier: ViewModifier {
    let theme: Theme
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context
    @Environment(SettingsStore.self) private var settings
    @State private var visible = false
    @State private var count = 0
    @State private var showSheet = false
    @State private var token = UUID()
    @AppStorage("suggestions.noteShownAt") private var shownAt: Double = 0

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if visible {
                    SuggestionsNote(count: count, open: { visible = false; showSheet = true }, close: { visible = false })
                        .environment(\.theme, theme)
                        .padding(.horizontal, 16)
                        .padding(.bottom, Platform.isMac ? 16 : 64)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: visible)
            .sheet(isPresented: $showSheet) {
                SuggestionsSheet()
                    .environment(\.theme, theme)
                    .environment(settings)
                    .presentationDetents([.medium, .large])
            }
            .onChange(of: phase, initial: true) { _, new in
                guard new == .active else { return }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    show(force: false)
                }
            }
            .onChange(of: MemoryService.shared.lastFound) { _, found in
                if (found ?? 0) > 0 { show(force: true) }
            }
    }

    private func show(force: Bool) {
        guard settings.data.memoryEnabled, !showSheet else { return }
        let n = MemoryService.shared.pendingCount(context: context)
        guard n > 0 else { visible = false; return }
        // Every time the app is opened, but not again when it comes back within a few minutes.
        guard force || Date.now.timeIntervalSince1970 - shownAt > 300 else { return }
        count = n
        visible = true
        shownAt = Date.now.timeIntervalSince1970
        let current = UUID()
        token = current
        Task {
            try? await Task.sleep(for: .seconds(30))
            if token == current { visible = false }
        }
    }
}

/// Updates the Mac toolbar when the open e-mail or the calendar view changes.
private struct MacToolbarSync: View {
    @AppStorage("calendar.mode") private var calendarModeRaw = CalendarMode.day.rawValue

    var body: some View {
        Color.clear
            .onChange(of: CommandCenter.shared.openMessage) { MacChrome.refresh() }
            .onChange(of: calendarModeRaw) { MacChrome.refresh() }
    }
}

struct AccountRef: Identifiable { let id: UUID }

/// One account's settings, opened from a "no access" link.
struct AccountSettingsSheet: View {
    let accountID: UUID
    @Query private var accounts: [MailAccount]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let account = accounts.first(where: { $0.id == accountID }) {
                    AccountEditView(account: account)
                } else {
                    ContentUnavailableView("Account not found", systemImage: "person.crop.circle.badge.questionmark")
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
