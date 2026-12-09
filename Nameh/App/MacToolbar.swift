import SwiftUI
import UIKit

/// The window chrome of the Mac app: a real Mac toolbar with one set of buttons per module.
/// On iPhone and iPad every call does nothing.
@MainActor
enum MacChrome {
    /// Remembers the main window and shows the toolbar of `module` in it.
    static func show(_ module: AppTab, in scene: UIWindowScene?) {
        #if targetEnvironment(macCatalyst)
        MacToolbar.shared.show(module, in: scene)
        #endif
    }

    /// Updates enabled buttons and icons (flag, read aloud …) after the open e-mail changed.
    static func refresh() {
        #if targetEnvironment(macCatalyst)
        MacToolbar.shared.refresh()
        #endif
    }

    /// Icons and titles, icons only, or titles only.
    static var style: DetailStyle {
        get {
            #if targetEnvironment(macCatalyst)
            return MacToolbar.shared.style
            #else
            return .both
            #endif
        }
        set {
            #if targetEnvironment(macCatalyst)
            MacToolbar.shared.style = newValue
            #endif
        }
    }

    /// Puts the buttons of every module back to how they came.
    static func resetToolbars() {
        #if targetEnvironment(macCatalyst)
        MacToolbar.shared.reset()
        #endif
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

/// A Mac toolbar (NSToolbar) for the main window. Right-click it, or use View › Customize Toolbar…,
/// to add, remove and arrange buttons; the Mac remembers the layout per module.
@MainActor
final class MacToolbar: NSObject, NSToolbarDelegate {
    static let shared = MacToolbar()

    private weak var scene: UIWindowScene?
    private var module: AppTab = .mail
    private var toolbars: [AppTab: NSToolbar] = [:]

    private static func id(_ name: String) -> NSToolbarItem.Identifier { NSToolbarItem.Identifier("nameh." + name) }
    private static func id(_ action: MessageAction) -> NSToolbarItem.Identifier { id("message." + action.rawValue) }

    private static let newMessage = id("newMessage")
    private static let newWithAI = id("newWithAI")
    private static let refreshMail = id("refresh")
    private static let aiMenu = id("aiMenu")
    private static let newEvent = id("newEvent")
    private static let today = id("today")
    private static let calendarBack = id("calendarBack")
    private static let calendarForward = id("calendarForward")
    private static let calendarMode = id("calendarMode")
    private static let newTask = id("newTask")
    private static let newNote = id("newNote")
    private static let newChat = id("newChat")
    private static let chatHistory = id("chatHistory")

    /// Buttons for the open e-mail that the toolbar can hold (AI has its own menu button).
    private static let messageActions: [MessageAction] = [
        .reply, .replyAll, .forward, .archive, .delete, .move, .flag, .markUnread, .tags,
        .translate, .readAloud, .summarize, .readingMode, .readingStyle, .essence, .conversation, .defaultView,
        .comments, .task, .calendar, .print, .previous, .next,
    ]

    private func defaults(_ module: AppTab) -> [NSToolbarItem.Identifier] {
        switch module {
        case .mail:
            [Self.newMessage, Self.refreshMail, .space,
             Self.id(.reply), Self.id(.replyAll), Self.id(.forward), .space,
             Self.id(.archive), Self.id(.delete), Self.id(.move), Self.id(.flag), .flexibleSpace,
             Self.id(.translate), Self.aiMenu, Self.id(.readAloud), Self.id(.comments), .space,
             Self.id(.previous), Self.id(.next)]
        case .calendar:
            [Self.newEvent, .space, Self.today, Self.calendarBack, Self.calendarForward, .flexibleSpace, Self.calendarMode, .flexibleSpace]
        case .tasks:
            [Self.newTask, Self.newNote, .flexibleSpace]
        case .assistant:
            [Self.newChat, Self.chatHistory, .flexibleSpace]
        case .settings:
            [.flexibleSpace]
        }
    }

    private func allowed(_ module: AppTab) -> [NSToolbarItem.Identifier] {
        let spaces: [NSToolbarItem.Identifier] = [.space, .flexibleSpace]
        switch module {
        case .mail:
            return [Self.newMessage, Self.newWithAI, Self.refreshMail, Self.aiMenu] + Self.messageActions.map { Self.id($0) } + spaces
        case .calendar:
            return [Self.newEvent, Self.today, Self.calendarBack, Self.calendarForward, Self.calendarMode] + spaces
        case .tasks:
            return [Self.newTask, Self.newNote] + spaces
        case .assistant:
            return [Self.newChat, Self.chatHistory] + spaces
        case .settings:
            return spaces
        }
    }

    // MARK: Showing

    func show(_ module: AppTab, in scene: UIWindowScene?) {
        if let scene { self.scene = scene }
        self.module = module
        guard let scene = self.scene, let titlebar = scene.titlebar else { return }
        scene.sizeRestrictions?.minimumSize = CGSize(width: 960, height: 620)
        titlebar.titleVisibility = .hidden
        titlebar.toolbarStyle = .unified
        let toolbar = toolbar(for: module)
        if titlebar.toolbar !== toolbar { titlebar.toolbar = toolbar }
        refresh()
    }

    private func toolbar(for module: AppTab) -> NSToolbar {
        if let existing = toolbars[module] { return existing }
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("nameh.toolbar." + name(of: module)))
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = module != .settings
        toolbar.autosavesConfiguration = true
        toolbars[module] = toolbar
        return toolbar
    }

    private func name(of module: AppTab) -> String {
        switch module {
        case .mail: "mail"
        case .calendar: "calendar"
        case .tasks: "tasks"
        case .assistant: "assistant"
        case .settings: "settings"
        }
    }

    private func moduleOf(_ toolbar: NSToolbar) -> AppTab {
        toolbars.first { $0.value === toolbar }?.key ?? module
    }

    var style: DetailStyle {
        get {
            switch toolbars[module]?.displayMode ?? .iconAndLabel {
            case .iconOnly: .icons
            case .labelOnly: .text
            default: .both
            }
        }
        set {
            let mode: NSToolbar.DisplayMode = switch newValue {
            case .icons: .iconOnly
            case .text: .labelOnly
            case .both: .iconAndLabel
            }
            for toolbar in toolbars.values { toolbar.displayMode = mode }
        }
    }

    /// Forgets the saved layouts; the next toolbar shown starts from the default buttons.
    func reset() {
        for module in toolbars.keys {
            UserDefaults.standard.removeObject(forKey: "NSToolbar Configuration nameh.toolbar." + name(of: module))
        }
        toolbars = [:]
        show(module, in: nil)
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        defaults(moduleOf(toolbar))
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        allowed(moduleOf(toolbar))
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.newMessage:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            configure(item, title: String(localized: "New message"), icon: "square.and.pencil")
            item.itemMenu = UIMenu(children: [
                UIAction(title: String(localized: "New message"), image: UIImage(systemName: "square.and.pencil")) { _ in
                    CommandCenter.shared.send(.newMessage)
                },
                UIAction(title: String(localized: "New with AI"), image: UIImage(systemName: "sparkles")) { _ in
                    CommandCenter.shared.send(.newMessageAI)
                },
            ])
            item.showsIndicator = true
            return item
        case Self.newWithAI: return button(itemIdentifier, String(localized: "New with AI"), "wand.and.stars")
        case Self.refreshMail: return button(itemIdentifier, String(localized: "Check for new mail"), "arrow.clockwise",
                                             label: String(localized: "Refresh"))
        case Self.aiMenu:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            configure(item, title: String(localized: "AI"), icon: "sparkles")
            item.itemMenu = aiMenu()
            item.showsIndicator = true
            return item
        case Self.newEvent: return button(itemIdentifier, String(localized: "New event"), "calendar.badge.plus")
        case Self.today: return button(itemIdentifier, String(localized: "Today"), "calendar.circle")
        case Self.calendarBack: return button(itemIdentifier, String(localized: "Previous"), "chevron.backward")
        case Self.calendarForward: return button(itemIdentifier, String(localized: "Next"), "chevron.forward")
        case Self.calendarMode:
            let modes = CalendarMode.allCases
            let group = NSToolbarItemGroup(itemIdentifier: itemIdentifier,
                                           titles: modes.map { $0.titleText },
                                           selectionMode: .selectOne,
                                           labels: modes.map { $0.titleText },
                                           target: self,
                                           action: #selector(modePicked(_:)))
            group.label = String(localized: "View")
            group.paletteLabel = String(localized: "View")
            group.selectedIndex = modes.firstIndex { $0.rawValue == currentCalendarMode } ?? 0
            return group
        case Self.newTask: return button(itemIdentifier, String(localized: "New task"), "checklist")
        case Self.newNote: return button(itemIdentifier, String(localized: "New note"), "note.text.badge.plus")
        case Self.newChat: return button(itemIdentifier, String(localized: "New chat"), "square.and.pencil")
        case Self.chatHistory: return button(itemIdentifier, String(localized: "Chat history"), "clock.arrow.circlepath")
        default:
            guard let action = messageAction(itemIdentifier) else { return nil }
            return button(itemIdentifier, action.titleText, action.icon)
        }
    }

    // MARK: Items

    private func configure(_ item: NSToolbarItem, title: String, icon: String, label: String? = nil) {
        item.label = label ?? title
        item.paletteLabel = title
        item.toolTip = title
        item.image = UIImage(systemName: icon)
        item.isBordered = true
    }

    private func button(_ id: NSToolbarItem.Identifier, _ title: String, _ icon: String, label: String? = nil) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        configure(item, title: title, icon: icon, label: label)
        item.target = self
        item.action = #selector(tapped(_:))
        item.autovalidates = false
        return item
    }

    private func aiMenu() -> UIMenu {
        func action(_ title: String, _ icon: String, _ command: MessageCommand) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: icon)) { _ in CommandCenter.shared.send(command) }
        }
        return UIMenu(children: [
            action(String(localized: "Summarize"), "text.badge.star", .action(.summarize)),
            action(String(localized: "Reply with AI"), "wand.and.stars", .replyAI),
            action(String(localized: "Reply all with AI"), "wand.and.stars.inverse", .replyAllAI),
            action(String(localized: "Forward with AI"), "arrowshape.turn.up.right.circle", .forwardAI),
            action(String(localized: "Find tasks"), "checklist", .findTasks),
            action(String(localized: "Translate"), "translate", .action(.translate)),
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "New with AI"), image: UIImage(systemName: "square.and.pencil")) { _ in
                    CommandCenter.shared.send(.newMessageAI)
                },
            ]),
        ])
    }

    private func messageAction(_ id: NSToolbarItem.Identifier) -> MessageAction? {
        let prefix = "nameh.message."
        guard id.rawValue.hasPrefix(prefix) else { return nil }
        return MessageAction(rawValue: String(id.rawValue.dropFirst(prefix.count)))
    }

    private var currentCalendarMode: String {
        UserDefaults.standard.string(forKey: "calendar.mode") ?? CalendarMode.day.rawValue
    }

    @objc private func tapped(_ sender: NSToolbarItem) {
        let center = CommandCenter.shared
        switch sender.itemIdentifier {
        case Self.newMessage: center.send(.newMessage)
        case Self.newWithAI: center.send(.newMessageAI)
        case Self.refreshMail: center.send(.refresh)
        case Self.newEvent: center.send(.newEvent)
        case Self.today: center.send(.calendarToday)
        case Self.calendarBack: center.send(.calendarBack)
        case Self.calendarForward: center.send(.calendarForward)
        case Self.newTask: center.send(.newTask)
        case Self.newNote: center.send(.newNote)
        case Self.newChat: center.send(.newChat)
        case Self.chatHistory: center.send(.chatHistory)
        default:
            if let action = messageAction(sender.itemIdentifier) { center.send(.action(action)) }
        }
    }

    @objc private func modePicked(_ sender: NSToolbarItemGroup) {
        let modes = CalendarMode.allCases
        guard modes.indices.contains(sender.selectedIndex) else { return }
        UserDefaults.standard.set(modes[sender.selectedIndex].rawValue, forKey: "calendar.mode")
    }

    // MARK: State

    func refresh() {
        guard let scene, let toolbar = scene.titlebar?.toolbar, toolbar === toolbars[module] else {
            // Something else replaced the toolbar: put ours back.
            if let scene, let titlebar = scene.titlebar, let ours = toolbars[module], titlebar.toolbar !== ours {
                titlebar.toolbar = ours
            }
            return
        }
        let state = CommandCenter.shared.openMessage
        for item in toolbar.items {
            if item.itemIdentifier == Self.calendarMode, let group = item as? NSToolbarItemGroup {
                let index = CalendarMode.allCases.firstIndex { $0.rawValue == currentCalendarMode } ?? 0
                if group.selectedIndex != index { group.selectedIndex = index }
                continue
            }
            if item.itemIdentifier == Self.aiMenu { item.isEnabled = true; continue }
            guard let action = messageAction(item.itemIdentifier) else { continue }
            guard let state else { item.isEnabled = false; continue }
            switch action {
            case .previous: item.isEnabled = state.hasPrevious
            case .next: item.isEnabled = state.hasNext
            case .readingMode: item.isEnabled = state.canSwitchLayout
            default: item.isEnabled = true
            }
            switch action {
            case .flag:
                item.image = UIImage(systemName: state.isFlagged ? "flag.fill" : "flag")
                item.label = state.isFlagged ? String(localized: "Unflag") : String(localized: "Flag")
            case .readAloud:
                item.image = UIImage(systemName: state.speaking ? "stop.circle" : "speaker.wave.2")
                item.label = state.speaking ? String(localized: "Stop") : String(localized: "Read aloud")
            case .readingMode:
                item.image = UIImage(systemName: state.readingMode ? "doc.richtext" : "text.magnifyingglass")
                item.label = state.readingMode ? String(localized: "Original layout") : String(localized: "Reading mode")
            case .translate:
                item.label = state.translated ? String(localized: "Original") : String(localized: "Translate")
            case .reply:
                item.label = state.isDraft ? String(localized: "Edit draft") : String(localized: "Reply")
            case .comments:
                item.image = UIImage(systemName: state.hasNotes ? "square.and.pencil.circle.fill" : "square.and.pencil")
            default: break
            }
        }
    }
}

#endif
