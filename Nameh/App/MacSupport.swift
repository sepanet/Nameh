import SwiftUI
import UIKit

/// Where the app runs. On a Mac (Mac Catalyst) the app adapts itself: menu bar, keyboard shortcuts,
/// a resizable window, and no touch-only gestures or floating bars.
enum Platform {
    static let isMac = ProcessInfo.processInfo.isMacCatalystApp
}

/// A command from the menu bar or a keyboard shortcut (Mac, or an iPad with a keyboard).
enum AppCommand: String {
    case newMessage, newMessageAI, refresh
    case reply, replyAll, forward, delete, archive, flag, markUnread, next, previous, print
    case goMail, goCalendar, goContacts, goTasks, goNotes, goReports, goAssistant, goSettings
    case newEvent, calendarToday, calendarBack, calendarForward
    case newTask, newNote, newChat, chatHistory, newReport, startTimer
    case zoomIn, zoomOut, zoomReset
    case searchEverything

    /// The module that carries out this command; the app switches to it first.
    var module: AppTab? {
        switch self {
        case .goMail, .newMessage, .newMessageAI, .refresh: .mail
        case .goCalendar, .newEvent, .calendarToday, .calendarBack, .calendarForward: .calendar
        case .goContacts: .contacts
        case .goTasks, .goNotes, .goReports, .newTask, .newNote, .newReport, .startTimer: .tasks
        case .goAssistant, .newChat, .chatHistory: .assistant
        case .goSettings: .settings
        default: nil
        }
    }
}

/// What the open e-mail looks like right now, so the Mac toolbar can show the right buttons.
struct OpenMessageState: Equatable {
    var uid = ""
    var isFlagged = false
    var isDraft = false
    var readingMode = false
    var canSwitchLayout = false
    var translated = false
    var speaking = false
    var hasPrevious = false
    var hasNext = false
    var hasNotes = false
}

/// An order for the open e-mail from the Mac toolbar.
enum MessageCommand: Equatable {
    case action(MessageAction)
    case findTasks

    var raw: String {
        switch self {
        case .action(let a): "action." + a.rawValue
        case .findTasks: "findTasks"
        }
    }

    init?(raw: String) {
        if raw.hasPrefix("action.") {
            guard let a = MessageAction(rawValue: String(raw.dropFirst(7))) else { return nil }
            self = .action(a)
            return
        }
        switch raw {
        case "findTasks": self = .findTasks
        default: return nil
        }
    }
}

/// Sends menu commands to the screen that can carry them out.
@Observable @MainActor
final class CommandCenter {
    static let shared = CommandCenter()
    static let note = Notification.Name("nameh.command")

    /// Open e-mails on screen; the Message menu works only when there is one.
    var openMessages = 0
    /// Open composers; while one is open the Message menu is off, so ⌘⌫ never deletes the e-mail behind it.
    var openComposers = 0

    /// A composer window is in front (Mac): keyboard shortcuts for the e-mail behind it are off.
    var composerIsKey = false
    /// The module on screen (Mac shows one at a time).
    var currentTab: AppTab = .mail
    /// The e-mail open on screen, for the Mac toolbar.
    var openMessage: OpenMessageState?

    var messageCommandsEnabled: Bool {
        openMessages > 0 && (Platform.isMac ? !composerIsKey : openComposers == 0)
    }

    static let messageNote = Notification.Name("nameh.messageCommand")

    /// A command for a module that is not on screen yet; the module runs it as soon as it appears.
    private(set) var pending: (command: AppCommand, time: Date)?

    func handOver(_ command: AppCommand) {
        pending = (command, .now)
    }

    /// The handed-over command, if it is fresh (a module that appears later must not run it again).
    var freshPending: AppCommand? {
        guard let pending, Date.now.timeIntervalSince(pending.time) < 1.5 else { return nil }
        return pending.command
    }

    func clearPending() { pending = nil }

    func send(_ command: AppCommand) {
        guard !Onboarding.shared.coversApp else { return }
        NotificationCenter.default.post(name: Self.note, object: nil, userInfo: ["command": command.rawValue])
    }

    /// `scope`: the e-mail the order is for: "main" for the main window, or an e-mail window's own scope.
    func send(_ command: MessageCommand, scope: String = "main") {
        guard !Onboarding.shared.coversApp else { return }
        NotificationCenter.default.post(name: Self.messageNote, object: nil, userInfo: ["command": command.raw, "scope": scope])
    }

    /// Bigger or smaller e-mail text (⌘+ / ⌘− / ⌘0).
    func zoom(_ command: AppCommand) {
        let settings = SettingsStore.shared
        let scale = settings.data.reading.textScale
        switch command {
        case .zoomIn: settings.data.reading.textScale = min(2.4, (scale + 0.1).rounded(toPlaces: 2))
        case .zoomOut: settings.data.reading.textScale = max(0.7, (scale - 0.1).rounded(toPlaces: 2))
        case .zoomReset: settings.data.reading.textScale = 1
        default: break
        }
    }

    static func command(from n: Notification) -> AppCommand? {
        (n.userInfo?["command"] as? String).flatMap(AppCommand.init(rawValue:))
    }
}

extension View {
    /// Runs `action` for each menu command sent while this view is on screen.
    /// `pending`: commands this view also runs when they switched to its module before it existed.
    func onAppCommand(pending kinds: Set<AppCommand> = [], _ action: @escaping (AppCommand) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: CommandCenter.note)) { n in
            if let c = CommandCenter.command(from: n) { action(c) }
        }
        .onAppear {
            let center = CommandCenter.shared
            guard let c = center.freshPending, kinds.contains(c) else { return }
            center.clearPending()
            DispatchQueue.main.async { action(c) }
        }
    }

    /// Runs `action` for each order a Mac toolbar sends to the open e-mail of its window (`scope`).
    func onMessageCommand(scope: String = "main", _ action: @escaping (MessageCommand) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: CommandCenter.messageNote)) { n in
            guard (n.userInfo?["scope"] as? String ?? "main") == scope else { return }
            if let raw = n.userInfo?["command"] as? String, let c = MessageCommand(raw: raw) { action(c) }
        }
    }

    /// Counts this view as an open composer (Message menu off) while it is on screen.
    func countsAsComposer() -> some View {
        onAppear { CommandCenter.shared.openComposers += 1 }
            .onDisappear { CommandCenter.shared.openComposers = max(0, CommandCenter.shared.openComposers - 1) }
    }

    /// Counts this view as an open e-mail (Message menu on) while it is on screen.
    func countsAsOpenMessage() -> some View {
        onAppear { CommandCenter.shared.openMessages += 1 }
            .onDisappear { CommandCenter.shared.openMessages = max(0, CommandCenter.shared.openMessages - 1) }
    }
}

/// The menu bar on a Mac; the same shortcuts work on an iPad with a keyboard (hold ⌘ to see them).
/// The texts are made in code: the menu bar does not follow the locale of the windows.
struct NamehCommands: Commands {
    /// Passed in so the menus are made again in a new language.
    let language: AppLanguage
    private var center: CommandCenter { .shared }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(String(app: "New message")) { center.send(.newMessage) }
                .keyboardShortcut("n")
            Button(String(app: "New with AI")) { center.send(.newMessageAI) }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button(String(app: "Check for new mail")) { center.send(.refresh) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .appSettings) {
            Button(String(app: "Settings…")) { center.send(.goSettings) }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .printItem) {
            Button(String(app: "Print…")) { center.send(.print) }
                .keyboardShortcut("p")
                .disabled(!center.messageCommandsEnabled)
        }
        CommandMenu(String(app: "Message")) {
            Group {
                Button(String(app: "Reply")) { center.send(.reply) }
                    .keyboardShortcut("r")
                Button(String(app: "Reply all")) { center.send(.replyAll) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button(String(app: "Forward")) { center.send(.forward) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
                Button(String(app: "Flag")) { center.send(.flag) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button(String(app: "Mark as unread")) { center.send(.markUnread) }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button(String(app: "Archive")) { center.send(.archive) }
                    .keyboardShortcut("a", modifiers: [.command, .control])
                Button(String(app: "Delete")) { center.send(.delete) }
                    .keyboardShortcut(.delete)
                Divider()
                Button(String(app: "Previous e-mail")) { center.send(.previous) }
                    .keyboardShortcut("[")
                Button(String(app: "Next e-mail")) { center.send(.next) }
                    .keyboardShortcut("]")
            }
            .disabled(!center.messageCommandsEnabled)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            Button(String(app: "Bigger text")) { center.zoom(.zoomIn) }
                .keyboardShortcut("+")
            Button(String(app: "Smaller text")) { center.zoom(.zoomOut) }
                .keyboardShortcut("-")
            Button(String(app: "Actual size")) { center.zoom(.zoomReset) }
                .keyboardShortcut("0")
        }
        CommandGroup(replacing: .help) {
            ForEach(PhoneTab.modules) { module in
                Button { NotificationRouter.shared.helpModule = module } label: { Text(verbatim: module.titleText) }
            }
        }
        CommandMenu(String(app: "Go")) {
            // ⌘1 … ⌘9 follow the order of the modules in the rail (Mac) or the tab bar (iPad).
            ForEach(Array(PhoneTab.shortcutOrder(SettingsStore.shared.data).enumerated()), id: \.element) { i, tab in
                Button(tab.titleText) { if let command = tab.goCommand { center.send(command) } }
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
            }
            Divider()
            Button(String(app: "Today")) { center.send(.calendarToday) }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button(String(app: "New event")) { center.send(.newEvent) }.keyboardShortcut("e", modifiers: [.command, .shift])
            Button(String(app: "New task")) { center.send(.newTask) }.keyboardShortcut("k", modifiers: [.command, .shift])
            Button(String(app: "New note")) { center.send(.newNote) }.keyboardShortcut("j", modifiers: [.command, .shift])
            Button(String(app: "New report entry")) { center.send(.newReport) }
            Button(String(app: "Start timer")) { center.send(.startTimer) }
            Divider()
            Button(String(app: "Search everything")) { center.send(.searchEverything) }.keyboardShortcut("k")
        }
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let f = pow(10, Double(places))
        return (self * f).rounded() / f
    }
}
