import SwiftUI
import UIKit

/// The window chrome of the Mac app: a real Mac toolbar with one set of buttons per module.
/// On iPhone and iPad every call does nothing.
@MainActor
enum MacChrome {
    /// Remembers the main window and shows the toolbar of `module` in it.
    static func show(_ module: PhoneTab, in scene: UIWindowScene?) {
        #if targetEnvironment(macCatalyst)
        MacToolbar.shared.show(module, in: scene)
        #endif
    }

    /// The first start's terms and account step: the toolbar is empty until they are done.
    static func cover(_ covered: Bool) {
        #if targetEnvironment(macCatalyst)
        MacToolbar.shared.covered = covered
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
        SettingsStore.shared.data.macToolbars = [:]
        rebuildToolbars()
    }

    /// Draws the toolbars again after their buttons were changed in Settings.
    static func rebuildToolbars() {
        #if targetEnvironment(macCatalyst)
        MacToolbar.shared.reset()
        #endif
    }

    /// One button the Mac toolbar of a module can hold.
    struct Item: Identifiable, Hashable {
        let id: String
        let title: String
        let icon: String
    }

    /// The modules with buttons of their own in the window toolbar.
    static let modules: [PhoneTab] = [.mail, .calendar, .tasks, .notes, .reports, .assistant]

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
        case .calendar: ["newEvent", "space", "today", "calendarBack", "calendarForward", "flexibleSpace", "calendarMode", "flexibleSpace"]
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

/// A Mac toolbar (NSToolbar) for the main window. Right-click it, or use View › Customize Toolbar…,
/// to add, remove and arrange buttons; the Mac remembers the layout per module.
@MainActor
final class MacToolbar: NSObject, NSToolbarDelegate {
    static let shared = MacToolbar()

    private weak var scene: UIWindowScene?
    private var module: PhoneTab = .mail
    private var toolbars: [PhoneTab: NSToolbar] = [:]
    /// The first start covers the window: the toolbar of Settings (no buttons) stands in.
    var covered = false {
        didSet { if covered != oldValue { show(module, in: nil) } }
    }
    /// The toolbar in the window.
    private var shown: PhoneTab { covered ? .settings : module }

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
    private static let newReport = id("newReport")
    private static let startTimer = id("startTimer")
    private static let newChat = id("newChat")
    private static let chatHistory = id("chatHistory")

    private static func identifier(_ item: String) -> NSToolbarItem.Identifier {
        switch item {
        case "space": .space
        case "flexibleSpace": .flexibleSpace
        default: id(item)
        }
    }

    private func defaults(_ module: PhoneTab) -> [NSToolbarItem.Identifier] {
        MacChrome.items(module).map(Self.identifier)
    }

    private func allowed(_ module: PhoneTab) -> [NSToolbarItem.Identifier] {
        MacChrome.allowedItems(module).map(Self.identifier)
    }

    // MARK: Showing

    func show(_ module: PhoneTab, in scene: UIWindowScene?) {
        if let scene { self.scene = scene }
        self.module = module
        guard let scene = self.scene, let titlebar = scene.titlebar else { return }
        scene.sizeRestrictions?.minimumSize = CGSize(width: 960, height: 620)
        titlebar.titleVisibility = .hidden
        titlebar.toolbarStyle = .unified
        let bar = toolbar(for: shown)
        if titlebar.toolbar !== bar { titlebar.toolbar = bar }
        refresh()
    }

    private func toolbar(for module: PhoneTab) -> NSToolbar {
        if let existing = toolbars[module] { return existing }
        let bar = NSToolbar(identifier: NSToolbar.Identifier("nameh.toolbar." + name(of: module)))
        bar.delegate = self
        bar.displayMode = .iconAndLabel
        // Right-click › Customize Toolbar… adds, removes and moves buttons; the result is kept in Settings
        // (Settings › Toolbar & shortcuts shows the same list), not in the toolbar's own saved layout.
        bar.allowsUserCustomization = true
        bar.autosavesConfiguration = false
        toolbars[module] = bar
        return bar
    }

    private func name(of module: PhoneTab) -> String { module.rawValue }

    private func moduleOf(_ toolbar: NSToolbar) -> PhoneTab {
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

    /// Customize Toolbar…: keep what the user put together.
    @objc func toolbarWillAddItem(_ notification: Notification) {
        guard let toolbar = notification.object as? NSToolbar else { return }
        DispatchQueue.main.async { self.keepLayout(of: toolbar) }
    }

    @objc func toolbarDidRemoveItem(_ notification: Notification) {
        guard let toolbar = notification.object as? NSToolbar else { return }
        DispatchQueue.main.async { self.keepLayout(of: toolbar) }
    }

    /// Saves the buttons of a toolbar (after Customize Toolbar…) in Settings.
    private func keepLayout(of toolbar: NSToolbar) {
        guard toolbars.values.contains(where: { $0 === toolbar }) else { return }
        let module = moduleOf(toolbar)
        let ids: [String] = toolbar.items.map { item in
            switch item.itemIdentifier {
            case .space: "space"
            case .flexibleSpace: "flexibleSpace"
            default: String(item.itemIdentifier.rawValue.dropFirst("nameh.".count))
            }
        }
        let allowed = Set(MacChrome.allowedItems(module))
        let list = ids.filter { allowed.contains($0) }
        guard !list.isEmpty, list != MacChrome.items(module) else { return }
        SettingsStore.shared.data.macToolbars[MacChrome.key(module)] = list
        refresh()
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
            let item = button(itemIdentifier, String(localized: "Ask AI about this e-mail"), "sparkles", label: String(localized: "AI"))
            return item
        case Self.newEvent: return button(itemIdentifier, String(localized: "New event"), "calendar.badge.plus", label: String(localized: "New"))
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
        case Self.newReport: return button(itemIdentifier, String(localized: "New entry"), "plus.circle")
        case Self.startTimer: return button(itemIdentifier, String(localized: "Start timer"), "timer")
        case Self.newChat: return button(itemIdentifier, String(localized: "New chat"), "square.and.pencil")
        case Self.chatHistory: return button(itemIdentifier, String(localized: "Chat history"), "clock.arrow.circlepath")
        default:
            guard let action = messageAction(itemIdentifier) else { return nil }
            return button(itemIdentifier, action.titleText, action.icon, label: action.shortLabel)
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
        case Self.newReport: center.send(.newReport)
        case Self.startTimer: center.send(.startTimer)
        case Self.newChat: center.send(.newChat)
        case Self.chatHistory: center.send(.chatHistory)
        case Self.aiMenu: center.send(.action(.ai))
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
        guard let scene, let toolbar = scene.titlebar?.toolbar, toolbar === toolbars[shown] else {
            // Something else replaced the toolbar: put ours back.
            if let scene, let titlebar = scene.titlebar, let ours = toolbars[shown], titlebar.toolbar !== ours {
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
            if item.itemIdentifier == Self.aiMenu { item.isEnabled = state != nil; continue }
            guard let action = messageAction(item.itemIdentifier) else { continue }
            Self.apply(state, to: item, action: action)
        }
    }

    /// Enables an e-mail button and shows its current icon and title (flag, read aloud …).
    static func apply(_ state: OpenMessageState?, to item: NSToolbarItem, action: MessageAction) {
        guard let state else { item.isEnabled = false; return }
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
            item.label = state.speaking ? String(localized: "Stop") : String(localized: "Listen")
        case .readingMode:
            item.image = UIImage(systemName: state.readingMode ? "doc.richtext" : "text.magnifyingglass")
            item.label = state.readingMode ? String(localized: "Original") : String(localized: "Reading")
        case .translate:
            item.label = state.translated ? String(localized: "Original") : String(localized: "Translate")
        case .reply:
            item.label = state.isDraft ? String(localized: "Draft") : String(localized: "Reply")
        case .comments:
            item.image = UIImage(systemName: state.hasNotes ? "square.and.pencil.circle.fill" : "square.and.pencil")
        default: break
        }
    }
}

#endif
