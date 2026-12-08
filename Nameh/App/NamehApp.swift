import SwiftUI
import SwiftData

@main
struct NamehApp: App {
    @State private var settings = SettingsStore.shared
    @State private var mail = MailStore()
    @State private var calendar = CalendarService()
    @State private var mcp = MCPManager.shared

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
        .modelContainer(for: [MailAccount.self, MailMessage.self, MailComment.self, TaskItem.self])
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

    var body: some View {
        let theme = settings.theme(for: colorScheme)
        TabView(selection: $tab) {
            MailRootView()
                .tag(AppTab.mail)
                .tabItem { Label("Mail", systemImage: "envelope") }
            CalendarScreen()
                .tag(AppTab.calendar)
                .tabItem { Label("Calendar", systemImage: "calendar") }
            TasksScreen()
                .tag(AppTab.tasks)
                .tabItem { Label("Tasks", systemImage: "checklist") }
            AssistantScreen()
                .tag(AppTab.assistant)
                .tabItem { Label("Assistant", systemImage: "sparkles") }
            SettingsScreen()
                .tag(AppTab.settings)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .environment(\.theme, theme)
        .environment(\.calendar, settings.calendar)
        .environment(lookup)
        .tint(theme.accent)
        .overlay(alignment: .bottom) {
            SpeechPlayerBar()
                .environment(\.theme, theme)
                .padding(.bottom, 84)
                .animation(.spring(duration: 0.3), value: SpeechReader.shared.isActive)
        }
        .sheet(item: Bindable(lookup).request) { request in
            DictionaryLookupView(request: request)
                .environment(\.theme, theme)
                .environment(\.calendar, settings.calendar)
                .environment(settings)
                .environment(lookup)
        }
        .task {
            mail.attach(context); AIService.shared.mail = mail
            await mail.refreshAll()
        }
    }
}
