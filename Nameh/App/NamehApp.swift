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
        do {
            container = try ModelContainer(for: MailAccount.self, MailMessage.self, MailComment.self, TaskItem.self, Note.self, JournalEntry.self)
        } catch {
            fatalError("Could not open the database: \(error)")
        }
        NotificationService.shared.start()
        CrashReports.shared.start()
        Self.styleNavigationTitles(language: SettingsStore.shared.uiLanguageCode)
    }

    /// Persian and Arabic titles use Vazirmatn instead of the system's Arabic font.
    static func styleNavigationTitles(language: String) {
        guard ["fa", "ar", "ur", "ps"].contains(language),
              let large = UIFont(name: "Vazirmatn-Bold", size: 32),
              let inline = UIFont(name: "Vazirmatn-Bold", size: 17) else { return }
        let metrics = UIFontMetrics(forTextStyle: .largeTitle)
        let bar = UINavigationBar.appearance()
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
        }
        .modelContainer(container)
        .commands { NamehCommands() }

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
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                mail.attach(container.mainContext)
                mail.startLiveUpdates()
                Trash.purge(container.mainContext)
                Task {
                    // Give the mail refresh a head start; the review only reads what is already on the device.
                    try? await Task.sleep(for: .seconds(8))
                    await MemoryService.shared.runIfDue(context: container.mainContext, calendar: calendar)
                }
                Task { await PushService.shared.registerIfEnabled(context: container.mainContext) }
            }
            guard phase == .background else { return }
            mail.flushPending()
            mail.stopLiveUpdates()
            NotificationService.scheduleBackgroundRefresh()
            mail.attach(container.mainContext)
            Task {
                await NotificationService.shared.rescheduleAll(context: container.mainContext, calendar: calendar)
            }
            BackupService.shared.autoBackupIfDue(context: container.mainContext)
        }
        .backgroundTask(.appRefresh(NotificationService.refreshTaskID)) {
            NotificationService.scheduleBackgroundRefresh()
            await backgroundCheck()
        }
    }

    /// New mail check while the app is in the background.
    @MainActor private func backgroundCheck() async {
        mail.attach(container.mainContext)
        await NotificationService.shared.refreshStatus()
        await mail.refreshAll()
        await NotificationService.shared.rescheduleAll(context: container.mainContext, calendar: calendar)
        BackupService.shared.autoBackupIfDue(context: container.mainContext)
        await MemoryService.shared.runIfDue(context: container.mainContext, calendar: calendar)
    }
}

/// Forces RTL/LTR layout when the user picked an in-app language different from the system one.
struct LanguageDirectionModifier: ViewModifier {
    let language: AppLanguage
    func body(content: Content) -> some View {
        if language == .system {
            content
        } else {
            content.environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
        }
    }
}

enum AppTab: Hashable { case mail, calendar, tasks, assistant, settings }

struct RootView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @State private var lookup = LookupCoordinator()
    @State private var tab: AppTab = .mail
    private var router: NotificationRouter { .shared }

    /// iPhone and iPad: a tab bar. Mac: one module fills the window; the module switch sits under each sidebar
    /// (like desktop mail programs) and the window toolbar holds the module's buttons.
    @ViewBuilder
    private var modules: some View {
        if Platform.isMac {
            Group {
                switch tab {
                case .mail: MailRootView()
                case .calendar: CalendarScreen()
                case .tasks: TasksAndNotesScreen()
                case .assistant: AssistantScreen()
                case .settings: SettingsScreen()
                }
            }
            .background(WindowSceneReader { scene in MacChrome.show(tab, in: scene) })
        } else {
            TabView(selection: $tab) {
                MailRootView()
                    .tag(AppTab.mail)
                    .tabItem { Label("Mail", systemImage: "envelope") }
                CalendarScreen()
                    .tag(AppTab.calendar)
                    .tabItem { Label("Calendar", systemImage: "calendar") }
                TasksAndNotesScreen()
                    .tag(AppTab.tasks)
                    .tabItem { Label("Tasks & notes", systemImage: "checklist") }
                AssistantScreen()
                    .tag(AppTab.assistant)
                    .tabItem { Label("Assistant", systemImage: "sparkles") }
                SettingsScreen()
                    .tag(AppTab.settings)
                    .tabItem { Label("Settings", systemImage: "gearshape") }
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
        .modifier(SuggestionsNoteModifier(theme: theme))
        .sheet(item: Binding(get: { router.accountSettingsID.map(AccountRef.init) },
                             set: { router.accountSettingsID = $0?.id })) { ref in
            AccountSettingsSheet(accountID: ref.id).environment(\.theme, theme)
        }
        .onAppCommand { command in
            // Commands for another module switch to it first; that module picks the command up when it appears.
            guard let module = command.module, module != tab else { return }
            // On iPhone and iPad every tab stays alive and gets the command itself.
            if Platform.isMac { CommandCenter.shared.handOver(command) }
            tab = module
        }
        .onChange(of: tab, initial: true) { _, new in
            CommandCenter.shared.currentTab = new
            MacChrome.show(new, in: nil)
        }
        // Kept out of RootView itself: a change here must not redraw the whole app.
        .background { if Platform.isMac { MacToolbarSync() } }
        .onChange(of: settings.data.undoSeconds, initial: true) { _, new in mail.undoSeconds = new }
        .onChange(of: router.tab) { _, new in
            guard let new else { return }
            tab = new
            if new == .mail && !router.keepMailbox { mail.selection = .allInboxes }
            router.keepMailbox = false
            router.tab = nil
        }
        .task {
            mail.attach(context); AIService.shared.mail = mail
            BackupService.shared.removeDuplicateAccounts(context: context, mail: mail)
            await mail.refreshAll()
            NotificationService.shared.updateBadge(context: context)
            if settings.data.davAccounts.contains(where: { $0.service == .contacts }) {
                await DavStore.shared.refreshContacts()
                ContactBook.shared.reload(context: context)
            }
        }
    }
}

/// When the app opens and the AI has task suggestions or advice waiting, a small note offers them.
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
