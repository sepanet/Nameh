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

    var messageCommandsEnabled: Bool { openMessages > 0 && openComposers == 0 }

    func send(_ command: AppCommand) {
        NotificationCenter.default.post(name: Self.note, object: nil, userInfo: ["command": command.rawValue])
    }

    static func command(from n: Notification) -> AppCommand? {
        (n.userInfo?["command"] as? String).flatMap(AppCommand.init(rawValue:))
    }
}

extension View {
    /// Runs `action` for each menu command sent while this view is on screen.
    func onAppCommand(_ action: @escaping (AppCommand) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: CommandCenter.note)) { n in
            if let c = CommandCenter.command(from: n) { action(c) }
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
        CommandMenu("Go") {
            Button("Mail") { center.send(.goMail) }.keyboardShortcut("1")
            Button("Calendar") { center.send(.goCalendar) }.keyboardShortcut("2")
            Button("Tasks & notes") { center.send(.goTasks) }.keyboardShortcut("3")
            Button("Assistant") { center.send(.goAssistant) }.keyboardShortcut("4")
        }
    }
}

/// Window size and title bar on a Mac.
enum MacWindow {
    @MainActor static func configure() {
        guard Platform.isMac else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 600)
            #if targetEnvironment(macCatalyst)
            scene.titlebar?.titleVisibility = .hidden
            #endif
        }
    }
}
