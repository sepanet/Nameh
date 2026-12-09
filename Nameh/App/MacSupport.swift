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
    case goMail, goCalendar, goTasks, goAssistant, goSettings
    case newEvent, calendarToday, calendarBack, calendarForward
    case newTask, newNote, newChat, chatHistory
    case zoomIn, zoomOut, zoomReset

    /// The module that carries out this command; the app switches to it first.
    var module: AppTab? {
        switch self {
        case .goMail, .newMessage, .newMessageAI, .refresh: .mail
        case .goCalendar, .newEvent, .calendarToday, .calendarBack, .calendarForward: .calendar
        case .goTasks, .newTask, .newNote: .tasks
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
    case replyAI, replyAllAI, forwardAI, findTasks

    var raw: String {
        switch self {
        case .action(let a): "action." + a.rawValue
        case .replyAI: "replyAI"
        case .replyAllAI: "replyAllAI"
        case .forwardAI: "forwardAI"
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
        case "replyAI": self = .replyAI
        case "replyAllAI": self = .replyAllAI
        case "forwardAI": self = .forwardAI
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
        NotificationCenter.default.post(name: Self.note, object: nil, userInfo: ["command": command.rawValue])
    }

    func send(_ command: MessageCommand) {
        NotificationCenter.default.post(name: Self.messageNote, object: nil, userInfo: ["command": command.raw])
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

    /// Runs `action` for each order the Mac toolbar sends to the open e-mail.
    func onMessageCommand(_ action: @escaping (MessageCommand) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: CommandCenter.messageNote)) { n in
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
struct NamehCommands: Commands {
    private var center: CommandCenter { .shared }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New message") { center.send(.newMessage) }
                .keyboardShortcut("n")
            Button("New with AI") { center.send(.newMessageAI) }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Check for new mail") { center.send(.refresh) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { center.send(.goSettings) }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { center.send(.print) }
                .keyboardShortcut("p")
                .disabled(!center.messageCommandsEnabled)
        }
        CommandMenu("Message") {
            Group {
                Button("Reply") { center.send(.reply) }
                    .keyboardShortcut("r")
                Button("Reply all") { center.send(.replyAll) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Forward") { center.send(.forward) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
                Button("Flag") { center.send(.flag) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Mark as unread") { center.send(.markUnread) }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Archive") { center.send(.archive) }
                    .keyboardShortcut("a", modifiers: [.command, .control])
                Button("Delete") { center.send(.delete) }
                    .keyboardShortcut(.delete)
                Divider()
                Button("Previous e-mail") { center.send(.previous) }
                    .keyboardShortcut("[")
                Button("Next e-mail") { center.send(.next) }
                    .keyboardShortcut("]")
            }
            .disabled(!center.messageCommandsEnabled)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            Button("Bigger text") { center.zoom(.zoomIn) }
                .keyboardShortcut("+")
            Button("Smaller text") { center.zoom(.zoomOut) }
                .keyboardShortcut("-")
            Button("Actual size") { center.zoom(.zoomReset) }
                .keyboardShortcut("0")
        }
        CommandMenu("Go") {
            Button("Mail") { center.send(.goMail) }.keyboardShortcut("1")
            Button("Calendar") { center.send(.goCalendar) }.keyboardShortcut("2")
            Button("Tasks & notes") { center.send(.goTasks) }.keyboardShortcut("3")
            Button("Assistant") { center.send(.goAssistant) }.keyboardShortcut("4")
            Divider()
            Button("Today") { center.send(.calendarToday) }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("New event") { center.send(.newEvent) }.keyboardShortcut("e", modifiers: [.command, .shift])
            Button("New task") { center.send(.newTask) }.keyboardShortcut("k", modifiers: [.command, .shift])
            Button("New note") { center.send(.newNote) }.keyboardShortcut("j", modifiers: [.command, .shift])
        }
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let f = pow(10, Double(places))
        return (self * f).rounded() / f
    }
}

// MARK: - Module switch (Mac)

/// The module switch at the bottom of every sidebar on the Mac, like desktop mail programs:
/// Mail, Calendar, Tasks & notes, Assistant and Settings as a row of icons.
struct MacModuleBar: View {
    @Environment(\.theme) private var theme
    private var center: CommandCenter { .shared }

    private struct Module: Identifiable {
        let tab: AppTab
        let title: LocalizedStringKey
        let icon: String
        let command: AppCommand
        var id: AppTab { tab }
    }

    private let modules = [
        Module(tab: .mail, title: "Mail", icon: "envelope", command: .goMail),
        Module(tab: .calendar, title: "Calendar", icon: "calendar", command: .goCalendar),
        Module(tab: .tasks, title: "Tasks & notes", icon: "checklist", command: .goTasks),
        Module(tab: .assistant, title: "Assistant", icon: "sparkles", command: .goAssistant),
        Module(tab: .settings, title: "Settings", icon: "gearshape", command: .goSettings),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 4) {
                ForEach(modules) { module in
                    ModuleButton(title: module.title, icon: module.icon, selected: center.currentTab == module.tab) {
                        center.send(module.command)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
        .background(.bar)
    }

    private struct ModuleButton: View {
        let title: LocalizedStringKey
        let icon: String
        let selected: Bool
        let action: () -> Void
        @State private var hovering = false
        @Environment(\.theme) private var theme

        var body: some View {
            Button(action: action) {
                Image(systemName: icon)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 16, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.accent : theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selected ? theme.accent.opacity(0.15) : theme.text.opacity(hovering ? 0.07 : 0))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(Text(title))
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

extension View {
    /// Puts the module switch under a sidebar on the Mac; nothing on iPhone and iPad.
    func macModuleBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if Platform.isMac { MacModuleBar() }
        }
    }
}
