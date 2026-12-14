import SwiftUI
import UIKit

/// The window chrome of the Mac app: the coloured band at the top (with the search over everything) and, under it,
/// a bar with the buttons of the module on screen (`MacActionBar`). Both are drawn by the app itself: a system window
/// toolbar let the content show through on newer systems and crowded its buttons into an overflow menu in
/// right-to-left languages. On iPhone and iPad every call does nothing.
@MainActor
enum MacChrome {
    #if targetEnvironment(macCatalyst)
    private static weak var mainScene: UIWindowScene?
    #endif

    /// The main window: no system title or toolbar; the app draws its own band and buttons.
    static func show(_ module: PhoneTab, in scene: UIWindowScene?) {
        #if targetEnvironment(macCatalyst)
        if let scene { mainScene = scene }
        guard let scene = scene ?? mainScene else { return }
        scene.sizeRestrictions?.minimumSize = CGSize(width: 960, height: 620)
        guard let titlebar = scene.titlebar else { return }
        titlebar.titleVisibility = .hidden
        if titlebar.toolbar != nil { titlebar.toolbar = nil }
        #endif
    }

    /// The first start's terms and account step: the bar hides itself while they cover the window.
    static func cover(_ covered: Bool) {}

    /// The bar follows the open e-mail by itself.
    static func refresh() {}

    static let styleKey = "mac.toolbarStyle"

    /// Icons and titles, icons only, or titles only.
    static var style: DetailStyle {
        get { DetailStyle(rawValue: UserDefaults.standard.string(forKey: styleKey) ?? "") ?? .both }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: styleKey) }
    }

    /// Puts the buttons of every module back to how they came.
    static func resetToolbars() {
        SettingsStore.shared.data.macToolbars = [:]
    }

    /// The bar shows changes made in Settings at once.
    static func rebuildToolbars() {}

    /// One button the Mac toolbar of a module can hold.
    struct Item: Identifiable, Hashable {
        let id: String
        let title: String
        let icon: String
    }

    /// The modules with buttons of their own in the window toolbar.
    static let modules: [PhoneTab] = [.mail, .calendar, .contacts, .tasks, .notes, .reports, .assistant]

    static func key(_ module: PhoneTab) -> String { module.rawValue }

    static let messageActions: [MessageAction] = [
        .reply, .replyAll, .forward, .archive, .delete, .move, .flag, .markUnread, .tags,
        .translate, .readAloud, .summarize, .readingMode, .readingStyle, .essence, .conversation, .defaultView,
        .comments, .task, .report, .calendar, .print, .previous, .next,
    ]

    /// Buttons that come with each toolbar.
    static func defaultItems(_ module: PhoneTab) -> [String] {
        switch module {
        case .mail:
            ["newMessage", "refresh", "space", "message.reply", "message.replyAll", "message.forward", "space",
             "message.archive", "message.delete", "message.move", "message.flag", "flexibleSpace",
             "message.translate", "aiMenu", "message.readAloud", "message.comments", "space",
             "message.previous", "message.next"]
        // The calendar's own header has the calendars, previous / today / next and the view picker.
        case .calendar: ["newEvent", "flexibleSpace"]
        case .contacts: ["newMessage", "flexibleSpace"]
        case .tasks: ["newTask", "flexibleSpace"]
        case .notes: ["newNote", "flexibleSpace"]
        case .reports: ["newReport", "startTimer", "flexibleSpace"]
        case .assistant: ["newChat", "chatHistory", "flexibleSpace"]
        case .settings, .more: ["flexibleSpace"]
        }
    }

    /// The buttons chosen in Settings (or the default set).
    static func items(_ module: PhoneTab) -> [String] {
        let allowed = Set(allowedItems(module))
        return (SettingsStore.shared.data.macToolbars[key(module)] ?? defaultItems(module)).filter { allowed.contains($0) }
    }

    /// Everything a module's toolbar may hold.
    static func allowedItems(_ module: PhoneTab) -> [String] {
        let spaces = ["space", "flexibleSpace"]
        switch module {
        case .mail: return ["newMessage", "newWithAI", "refresh", "aiMenu"] + messageActions.map { "message." + $0.rawValue } + spaces
        case .calendar: return ["newEvent", "today", "calendarBack", "calendarForward", "calendarMode"] + spaces
        case .contacts: return ["newMessage", "newEvent", "newTask"] + spaces
        case .tasks: return ["newTask", "newNote", "newReport", "startTimer"] + spaces
        case .notes: return ["newNote", "newTask"] + spaces
        case .reports: return ["newReport", "startTimer", "newTask"] + spaces
        case .assistant: return ["newChat", "chatHistory"] + spaces
        case .settings, .more: return spaces
        }
    }

    static func info(_ id: String) -> Item {
        if id.hasPrefix("message."), let action = MessageAction(rawValue: String(id.dropFirst(8))) {
            return Item(id: id, title: action.titleText, icon: action.icon)
        }
        let (title, icon): (String, String) = switch id {
        case "newMessage": (String(localized: "New message"), "square.and.pencil")
        case "newWithAI": (String(localized: "New with AI"), "wand.and.stars")
        case "refresh": (String(localized: "Check for new mail"), "arrow.clockwise")
        case "aiMenu": (String(localized: "Ask AI about this e-mail"), "sparkles")
        case "newEvent": (String(localized: "New event"), "calendar.badge.plus")
        case "today": (String(localized: "Today"), "calendar.circle")
        case "calendarBack": (String(localized: "Previous"), "chevron.backward")
        case "calendarForward": (String(localized: "Next"), "chevron.forward")
        case "calendarMode": (String(localized: "View"), "rectangle.split.3x1")
        case "newTask": (String(localized: "New task"), "checklist")
        case "newNote": (String(localized: "New note"), "note.text.badge.plus")
        case "newReport": (String(localized: "New entry"), "plus.circle")
        case "startTimer": (String(localized: "Start timer"), "timer")
        case "newChat": (String(localized: "New chat"), "square.and.pencil")
        case "chatHistory": (String(localized: "Chat history"), "clock.arrow.circlepath")
        case "space": (String(localized: "Space"), "space")
        default: (String(localized: "Flexible space"), "arrow.left.and.right")
        }
        return Item(id: id, title: title, icon: icon)
    }
}

/// Finds the window scene a SwiftUI view lives in.
struct WindowSceneReader: UIViewRepresentable {
    var onScene: (UIWindowScene) -> Void

    func makeUIView(context: Context) -> SceneView {
        let view = SceneView()
        view.onScene = onScene
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SceneView, context: Context) { view.onScene = onScene }

    final class SceneView: UIView {
        var onScene: ((UIWindowScene) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { onScene?(scene) }
        }
    }
}

#if targetEnvironment(macCatalyst)

extension MacChrome {
    /// Enables a button of an e-mail window's toolbar and shows its current icon and title (flag, read aloud …).
    static func apply(_ state: OpenMessageState?, to item: NSToolbarItem, action: MessageAction) {
        let look = MacActionBar.look(action, state: state)
        item.isEnabled = look.enabled
        item.image = UIImage(systemName: look.icon)
        item.label = look.label
    }
}

#endif
