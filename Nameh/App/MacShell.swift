import SwiftUI
import SwiftData
import UIKit

// MARK: - Window frame (Mac)

/// The colour of the Mac window's frame: the strip under the window toolbar and the module rail.
struct MacFrameBackground: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.frame
    }
}

/// Mac: a solid strip where the window toolbar sits, so its buttons float on the app's own colour and nothing
/// scrolls under them; the content starts below the toolbar. iPhone and iPad: the content as it is.
struct MacSolidTop<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme
    /// The height of the title bar and toolbar as the window reports it (used when SwiftUI reports none).
    @State private var windowTop: CGFloat = 0

    var body: some View {
        if Platform.isMac {
            // The reader keeps the safe area, so it can tell how tall the toolbar is; only the stack inside
            // reaches up behind the toolbar.
            GeometryReader { geo in
                let top = max(geo.safeAreaInsets.top, windowTop)
                VStack(spacing: 0) {
                    MacFrameBackground()
                        .frame(height: top)
                        .overlay(alignment: .bottom) { theme.separator.frame(height: 0.5) }
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .ignoresSafeArea(.container, edges: .top)
                #if NAMEH_DEMO
                .onChange(of: geo.safeAreaInsets.top, initial: true) { _, value in print("DEMO safe area top \(value)") }
                #endif
            }
            .background(WindowTopReader { windowTop = $0 })
        } else {
            content
        }
    }
}

/// Reports how far the window's title bar and toolbar reach into the window (its top safe area).
struct WindowTopReader: UIViewRepresentable {
    var onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: ((CGFloat) -> Void)?
        private var reported: CGFloat = -1

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func report() {
            guard let window else { return }
            let top = window.safeAreaInsets.top
            guard abs(top - reported) > 0.5 else { return }
            reported = top
            #if NAMEH_DEMO
            print("DEMO window top \(top)")
            #endif
            // Never during SwiftUI's own update of the view.
            DispatchQueue.main.async { [weak self] in self?.onChange?(top) }
        }
    }
}

extension View {
    /// Mac: the bar above a column (title, search, buttons) is solid in the app's colour, so nothing shows
    /// through it while the list scrolls. Nothing changes on iPhone and iPad.
    @ViewBuilder
    func macSolidBars(_ theme: Theme, color: Color? = nil) -> some View {
        if Platform.isMac {
            let fill = color ?? theme.background
            if #available(iOS 26.0, *) {
                // Newer systems blur what scrolls under a bar instead of covering it: a hard edge, nothing shows through.
                toolbarBackground(fill, for: .navigationBar)
                    .toolbarBackgroundVisibility(.visible, for: .navigationBar)
                    .scrollEdgeEffectStyle(.hard, for: .top)
            } else if #available(iOS 18.0, *) {
                toolbarBackground(fill, for: .navigationBar)
                    .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            } else {
                toolbarBackground(fill, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            }
        } else {
            self
        }
    }
}

extension View {
    /// Mac: no blur or fade where the list meets the bars above it; rows stay sharp however they are scrolled.
    @ViewBuilder
    func macNoScrollEdgeEffect() -> some View {
        if Platform.isMac, #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}

/// The main window on a Mac: the coloured band with the search at the top, the module rail at the side,
/// the module's buttons in a row and the module itself as a card on the window's gray.
struct MacWindowShell<Content: View>: View {
    @Binding var tab: PhoneTab
    @ViewBuilder var content: Content
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.layoutDirection) private var direction

    /// The rail comes first in the row when it is on the left (or on the right in a right-to-left layout).
    private var railFirst: Bool { settings.data.macRailOnRight == (direction == .rightToLeft) }

    var body: some View {
        MacTopBand {
            HStack(spacing: 0) {
                if railFirst { MacRail(tab: $tab) }
                VStack(spacing: 0) {
                    MacActionBar(module: tab, tab: $tab)
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Mail has a card per column (folders on the gray, then the list and the e-mail).
                        .modifier(MacModuleCard(enabled: tab != .mail))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !railFirst { MacRail(tab: $tab) }
            }
            .background(theme.frame.ignoresSafeArea())
        }
    }
}

// MARK: - Module rail (Mac)

/// All modules as a column of buttons at the side of the window, like the rail in desktop mail programs.
/// Which modules, their order, the side and the direction are set in Settings › Toolbar & shortcuts
/// (or with a right click on the rail).
struct MacRail: View {
    @Binding var tab: PhoneTab
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    /// The modules in the rail, in their order (at least Mail).
    static func items(_ d: SettingsData) -> [PhoneTab] {
        var seen = Set<PhoneTab>()
        let items = d.macRail.compactMap(PhoneTab.init(rawValue:))
            .filter { PhoneTab.modules.contains($0) && seen.insert($0).inserted }
        return items.isEmpty ? [.mail] : items
    }

    /// ⌘1 … ⌘9 in the order of the rail, and ⌘, as in the Go menu.
    @MainActor static func shortcut(_ item: PhoneTab) -> String {
        if item == .settings { return "⌘," }
        guard let i = PhoneTab.shortcutOrder(SettingsStore.shared.data).firstIndex(of: item) else { return "" }
        return "⌘\(i + 1)"
    }

    var body: some View {
        @Bindable var s = settings
        let items = Self.items(settings.data)
        let titles = settings.data.macRailTitles
        let fromBottom = settings.data.macRailFromBottom
        VStack(spacing: titles ? 4 : 6) {
            if fromBottom { Spacer(minLength: 0) }
            ForEach(fromBottom ? Array(items.reversed()) : items) { item in
                MacRailButton(item: item, selected: tab == item, titles: titles) {
                    tab = item
                    // Mail clicked twice: the next inbox (all, each account, recent e-mails).
                    if item == .mail { MailStore.tappedMail() }
                }
                    .tourTarget(item)
            }
            if !fromBottom { Spacer(minLength: 0) }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: titles ? 76 : 54)
        .frame(maxHeight: .infinity)
        // A rounded panel a shade lighter than the gray around it, as in desktop mail programs.
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.rail)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.separator.opacity(0.8), lineWidth: 0.5)
                )
        )
        .padding(.top, 6)
        .padding(.bottom, 8)
        .padding(.horizontal, 5)
        .contentShape(Rectangle())
        .contextMenu {
            Picker(selection: $s.data.macRailOnRight) {
                Text("Left").tag(false)
                Text("Right").tag(true)
            } label: {
                Label("Side", systemImage: "sidebar.left")
            }
            Picker(selection: $s.data.macRailFromBottom) {
                Text("Top to bottom").tag(false)
                Text("Bottom to top").tag(true)
            } label: {
                Label("Order", systemImage: "arrow.up.arrow.down")
            }
            Toggle(isOn: $s.data.macRailTitles) { Label("Show titles", systemImage: "textformat") }
            Divider()
            Button {
                UserDefaults.standard.set(SettingsTopic.buttons.rawValue, forKey: MacSettingsScreen.pageKey)
                tab = .settings
            } label: {
                Label("Customize…", systemImage: "slider.horizontal.3")
            }
        }
    }
}

private struct MacRailButton: View {
    let item: PhoneTab
    let selected: Bool
    let titles: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: titles ? 17 : 19, weight: selected ? .semibold : .regular))
                    .frame(height: 22)
                if titles {
                    Text(item.title)
                        .font(.system(size: 10, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .foregroundStyle(selected ? theme.accent : theme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, titles ? 7 : 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? theme.accent.opacity(0.15) : theme.text.opacity(hovering ? 0.07 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(item.title) + Text(verbatim: "  " + MacRail.shortcut(item)))
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - An e-mail in its own window (Mac)

/// An e-mail in a window of its own: a double click in the list, or "Open in new window".
/// It has its own toolbar (Settings › Toolbar & shortcuts › E-mail window) and steps through the list like the main window.
struct MessageWindow: View {
    let uid: String?
    @Environment(SettingsStore.self) private var settings
    @Environment(MailStore.self) private var mail
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var context
    @Environment(\.dismissWindow) private var dismissWindow
    /// The e-mail on screen; previous / next change it inside the window.
    @State private var shown: String?
    @State private var message: MailMessage?
    @State private var loaded = false
    @State private var lookup = LookupCoordinator()
    @State private var chrome = MessageWindowChrome()

    static let sceneID = "message"

    var body: some View {
        let theme = settings.theme(for: colorScheme)
        MacSolidTop {
            if let message, message.isLive {
                MessageDetailView(message: message, onClose: close,
                                  neighbor: { step in neighbor(of: message.uid, step: step) },
                                  canStep: { step in
                                      guard let i = mail.listOrder.firstIndex(of: message.uid) else { return false }
                                      return mail.listOrder.indices.contains(i + step)
                                  },
                                  onNavigate: { shown = $0.uid },
                                  scope: chrome.scope,
                                  onState: { chrome.update($0) })
                    .id(message.uid)
            } else if loaded {
                ContentUnavailableView("This e-mail is no longer here", systemImage: "envelope.badge.shield.half.filled")
            } else {
                Color.clear
            }
        }
        .environment(\.theme, theme)
        .environment(\.calendar, settings.calendar)
        .environment(lookup)
        .tint(theme.accent)
        .background(theme.readingBackground.ignoresSafeArea())
        .background(WindowSceneReader { scene in chrome.attach(to: scene, title: title) })
        .task(id: shown ?? uid) { load() }
        .onChange(of: title) { _, new in chrome.setTitle(new) }
        .sheet(item: Bindable(lookup).request) { request in
            DictionaryLookupView(request: request)
                .environment(\.theme, theme)
                .environment(\.calendar, settings.calendar)
                .environment(settings)
                .environment(lookup)
        }
    }

    /// The window's title: the subject of the e-mail on screen.
    private var title: String {
        guard let message, message.isLive else { return "" }
        return message.subject
    }

    private func load() {
        guard let id = shown ?? uid else { loaded = true; return }
        var d = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == id })
        d.fetchLimit = 1
        message = try? context.fetch(d).first
        loaded = true
    }

    /// The e-mail before (-1) or after (+1) this one in the main window's list.
    private func neighbor(of uid: String, step: Int) -> MailMessage? {
        let order = mail.listOrder
        guard let i = order.firstIndex(of: uid), order.indices.contains(i + step) else { return nil }
        let next = order[i + step]
        var d = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == next })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func close() {
        if let uid { dismissWindow(id: Self.sceneID, value: uid) } else { dismissWindow() }
    }
}

#if targetEnvironment(macCatalyst)

/// The toolbar of an e-mail window: the buttons chosen in Settings, then previous / next.
/// Its buttons reach only the e-mail in this window.
@MainActor
final class MessageWindowChrome: NSObject, NSToolbarDelegate {
    let scope = "window." + UUID().uuidString
    private weak var scene: UIWindowScene?
    private var windowToolbar: NSToolbar?
    private var state: OpenMessageState?

    private static let previous = NSToolbarItem.Identifier("nameh.window.previous")
    private static let next = NSToolbarItem.Identifier("nameh.window.next")

    private var actions: [MessageAction] {
        var seen = Set<MessageAction>()
        return SettingsStore.shared.data.macMessageBar.filter {
            $0 != .previous && $0 != .next && !MessageAction.retired.contains($0) && seen.insert($0).inserted
        }
    }

    func attach(to scene: UIWindowScene, title: String) {
        self.scene = scene
        #if NAMEH_DEMO
        print("DEMO message window max size before \(scene.sizeRestrictions?.maximumSize ?? .zero)")
        #endif
        scene.sizeRestrictions?.minimumSize = CGSize(width: 560, height: 440)
        // The window could not be made wider than it opened: its maximum followed the width the e-mail was first
        // laid out at. Any width (and full screen) is allowed.
        scene.sizeRestrictions?.maximumSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        #if NAMEH_DEMO
        if DemoRun.isOn { DemoRun.placeMessageWindow(scene, scope: scope) }
        #endif
        setTitle(title)
        guard let titlebar = scene.titlebar else { return }
        titlebar.titleVisibility = .visible
        titlebar.toolbarStyle = .expanded
        if windowToolbar == nil {
            let bar = NSToolbar(identifier: NSToolbar.Identifier("nameh.messageWindow." + scope))
            bar.delegate = self
            bar.allowsUserCustomization = false
            bar.autosavesConfiguration = false
            bar.displayMode = switch MacChrome.style {
            case .icons: .iconOnly
            case .text: .labelOnly
            case .both: .iconAndLabel
            }
            windowToolbar = bar
        }
        if titlebar.toolbar !== windowToolbar { titlebar.toolbar = windowToolbar }
        refresh()
    }

    func setTitle(_ title: String) {
        scene?.title = title.isEmpty ? String(app: "(no subject)") : title
    }

    func update(_ state: OpenMessageState) {
        self.state = state
        refresh()
    }

    private func identifier(for action: MessageAction) -> NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("nameh.window.message." + action.rawValue)
    }

    private func messageAction(of id: NSToolbarItem.Identifier) -> MessageAction? {
        let prefix = "nameh.window.message."
        guard id.rawValue.hasPrefix(prefix) else { return nil }
        return MessageAction(rawValue: String(id.rawValue.dropFirst(prefix.count)))
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        actions.map { identifier(for: $0) } + [.flexibleSpace, Self.previous, Self.next]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        let info: (title: String, icon: String, label: String)
        switch itemIdentifier {
        case Self.previous: info = (String(app: "Previous e-mail"), "chevron.up", String(app: "Previous"))
        case Self.next: info = (String(app: "Next e-mail"), "chevron.down", String(app: "Next"))
        default:
            guard let act = messageAction(of: itemIdentifier) else { return nil }
            info = (act.titleText, act.icon, act.shortLabel)
        }
        item.label = info.label
        item.paletteLabel = info.title
        item.toolTip = info.title
        item.image = UIImage(systemName: info.icon)
        item.isBordered = true
        item.target = self
        item.action = #selector(tapped(_:))
        item.autovalidates = false
        return item
    }

    @objc private func tapped(_ sender: NSToolbarItem) {
        let center = CommandCenter.shared
        switch sender.itemIdentifier {
        case Self.previous: center.send(.action(.previous), scope: scope)
        case Self.next: center.send(.action(.next), scope: scope)
        default:
            if let act = messageAction(of: sender.itemIdentifier) { center.send(.action(act), scope: scope) }
        }
    }

    private func refresh() {
        guard let bar = windowToolbar else { return }
        for item in bar.items {
            switch item.itemIdentifier {
            case Self.previous: item.isEnabled = state?.hasPrevious ?? false
            case Self.next: item.isEnabled = state?.hasNext ?? false
            default:
                guard let act = messageAction(of: item.itemIdentifier) else { continue }
                MacChrome.apply(state, to: item, action: act)
            }
        }
    }
}

#else

/// iPhone and iPad have no e-mail windows.
@MainActor
final class MessageWindowChrome {
    let scope = "window." + UUID().uuidString
    func attach(to scene: UIWindowScene, title: String) {}
    func setTitle(_ title: String) {}
    func update(_ state: OpenMessageState) {}
}

#endif

// MARK: - The scroll bar of a list (Mac)

extension View {
    /// Mac: the scroll bar of this list stands at the end of the rows, also from right to left. A list keeps it on the
    /// right in every language, where in Persian it lay over the senders' pictures.
    @ViewBuilder
    func macScrollBarAtEnd() -> some View {
        if Platform.isMac { background(ListScrollBarSide()) } else { self }
    }
}

struct ListScrollBarSide: UIViewRepresentable {
    @Environment(\.layoutDirection) private var direction

    func makeUIView(context: Context) -> SideView {
        let view = SideView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SideView, context: Context) {
        view.atLeft = direction == .rightToLeft
        view.place()
    }

    /// Lies behind the list, as large as it, so it is told when the column gets another width.
    final class SideView: UIView {
        var atLeft = false
        private weak var list: UIScrollView?
        /// The room a scroll bar takes.
        private static let room: CGFloat = 15

        override func didMoveToWindow() {
            super.didMoveToWindow()
            place()
            // The list itself can come into the window a moment later.
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            place()
        }

        func place() {
            guard window != nil, bounds.width > 60 else { return }
            if list?.window == nil { list = find() }
            guard let list else { return }
            // SwiftUI turns the whole list around for right to left (its zero is at the right), and the system then puts
            // the bar at that zero. So it is asked where the bar would stand, and pushed across when it is not the left.
            var (left, right) = (CGFloat(0), CGFloat(0))
            if atLeft {
                let turned = list.convert(CGPoint.zero, to: nil).x > list.convert(CGPoint(x: list.bounds.width, y: 0), to: nil).x
                let startsAtZero = list.effectiveUserInterfaceLayoutDirection == .rightToLeft
                if startsAtZero == turned {
                    let across = max(0, list.bounds.width - Self.room)
                    if startsAtZero { left = across } else { right = across }
                }
            }
            let now = list.verticalScrollIndicatorInsets
            if abs(now.left - left) > 0.5 || abs(now.right - right) > 0.5 {
                list.verticalScrollIndicatorInsets = UIEdgeInsets(top: now.top, left: left, bottom: now.bottom, right: right)
            }
        }

        /// The list that covers the same place on the window.
        private func find() -> UIScrollView? {
            let mine = convert(bounds, to: nil)
            func search(_ view: UIView) -> UIScrollView? {
                if view is UICollectionView || view is UITableView, let scroll = view as? UIScrollView {
                    let its = scroll.convert(scroll.bounds, to: nil)
                    let shared = its.intersection(mine)
                    if !shared.isNull, shared.width > mine.width * 0.8, shared.height > mine.height * 0.5 { return scroll }
                }
                for sub in view.subviews { if let hit = search(sub) { return hit } }
                return nil
            }
            var parent = superview
            while let p = parent {
                if let hit = search(p) { return hit }
                parent = p.superview
            }
            return nil
        }
    }
}

// MARK: - Double click (Mac)

/// Mac: runs `action` on a double click on the list row it sits in; a single click still selects the row.
/// One recogniser sits on the list itself; at a double click it looks for the row under the pointer,
/// so rows that SwiftUI moves from one cell to another still answer correctly.
struct DoubleClickCatcher: UIViewRepresentable {
    var action: () -> Void

    func makeUIView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.isUserInteractionEnabled = false
        view.action = action
        return view
    }

    func updateUIView(_ view: CatcherView, context: Context) {
        view.action = action
        view.install()
    }

    final class CatcherView: UIView {
        var action: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            install()
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            install()
        }

        /// Puts the recogniser on the list that holds this row (once per list).
        func install() {
            guard window != nil else { return }
            var view = superview
            while let current = view, !(current is UICollectionView), !(current is UITableView) {
                view = current.superview
            }
            guard let list = view else {
                #if NAMEH_DEMO
                DemoLog.once("dblclick no list above the row: " + Self.ancestors(of: self))
                #endif
                return
            }
            if objc_getAssociatedObject(list, &doubleClickKey) != nil { return }
            let handler = DoubleClickHandler()
            let recognizer = UITapGestureRecognizer(target: handler, action: #selector(DoubleClickHandler.fired(_:)))
            recognizer.numberOfTapsRequired = 2
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = handler
            list.addGestureRecognizer(recognizer)
            // The list keeps the handler (a recogniser does not keep its target or delegate).
            objc_setAssociatedObject(list, &doubleClickKey, handler, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            #if NAMEH_DEMO
            DemoLog.once("dblclick recogniser on " + String(describing: type(of: list)))
            #endif
        }

        #if NAMEH_DEMO
        static func ancestors(of view: UIView) -> String {
            var names: [String] = []
            var current: UIView? = view.superview
            while let v = current, names.count < 14 {
                names.append(String(describing: type(of: v)))
                current = v.superview
            }
            return names.joined(separator: " < ")
        }
        #endif
    }
}

nonisolated(unsafe) private var doubleClickKey: UInt8 = 0

/// Two clicks in a row on the list. It never holds back or cancels the clicks, so the list still selects
/// on the first one; then it finds the row under the pointer and runs its action.
/// The clicks are also counted here, by time and place, because the list can take the first click for
/// itself (selection), which makes the tap recogniser start counting again.
@MainActor
final class DoubleClickHandler: NSObject, UIGestureRecognizerDelegate {
    private var lastTime: TimeInterval = 0
    private var lastPoint: CGPoint = .zero
    private var lastFired: TimeInterval = 0

    @objc func fired(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let list = recognizer.view else { return }
        #if NAMEH_DEMO
        DemoLog.line("dblclick recogniser fired")
        #endif
        open(at: recognizer.location(in: list), in: list)
    }

    /// The row under `point` (in `list`) runs its action – at most once per double click.
    private func open(at point: CGPoint, in list: UIView) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFired > 0.6 else { return }
        var hit: DoubleClickCatcher.CatcherView?
        func find(_ view: UIView) {
            if hit != nil { return }
            if let catcher = view as? DoubleClickCatcher.CatcherView, catcher.window != nil,
               catcher.bounds.contains(list.convert(point, to: catcher)) {
                hit = catcher
                return
            }
            for sub in view.subviews { find(sub) }
        }
        find(list)
        #if NAMEH_DEMO
        DemoLog.line("dblclick open, row found: \(hit != nil)")
        #endif
        guard let hit else { return }
        lastFired = now
        hit.action?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    /// Every new click passes here first: a second one soon after the first, at about the same place, is a double click.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let list = gestureRecognizer.view else { return true }
        let point = touch.location(in: list)
        let time = touch.timestamp
        #if NAMEH_DEMO
        DemoLog.line("dblclick touch type \(touch.type.rawValue) taps \(touch.tapCount) at \(Int(point.x)),\(Int(point.y)) t \(String(format: "%.3f", time))")
        #endif
        let quick = time - lastTime < 0.5
        let near = abs(point.x - lastPoint.x) < 8 && abs(point.y - lastPoint.y) < 8
        if touch.tapCount >= 2 || (quick && near) {
            lastTime = 0
            // After the click has been handled by the list (selection), not in the middle of it.
            DispatchQueue.main.async { [weak self, weak list] in
                guard let self, let list else { return }
                self.open(at: point, in: list)
            }
        } else {
            lastTime = time
            lastPoint = point
        }
        return true
    }
}

#if NAMEH_DEMO
/// Lines for the Mac UI check's log.
enum DemoLog {
    private static var seen = Set<String>()
    static func line(_ text: String) { print("DEMO " + text) }
    /// Each text once, so the log stays short.
    static func once(_ text: String) {
        guard seen.insert(text).inserted else { return }
        print("DEMO " + text)
    }
}
#endif
