import SwiftUI
import SwiftData
import UIKit

// MARK: - Colours (Mac)

extension Theme {
    /// Mac: the gray of the window around the white cards (list, e-mail, module), like desktop mail programs.
    var frame: Color {
        isDark ? Self.mix(backgroundHex, "#000000", 0.32) : Self.mix(backgroundHex, textHex, 0.055)
    }

    /// Mac: the module rail, a shade lighter than the window's gray around it.
    var rail: Color {
        isDark ? Self.mix(backgroundHex, surfaceHex, 0.55) : Self.mix(backgroundHex, surfaceHex, 0.6)
    }

    /// Mac: the colour of the band at the top of the main window.
    func band(_ choice: MacBandColor) -> Color {
        switch choice {
        case .accent: accent
        case .blue: Color(red: 0.06, green: 0.42, blue: 0.74)
        case .graphite: Color(red: 0.23, green: 0.25, blue: 0.28)
        case .plain: frame
        }
    }

    private static func mix(_ a: String, _ b: String, _ t: Double) -> Color {
        let x = rgb(a), y = rgb(b)
        return Color(red: x.0 + (y.0 - x.0) * t, green: x.1 + (y.1 - x.1) * t, blue: x.2 + (y.2 - x.2) * t)
    }

    private static func rgb(_ hex: String) -> (Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count >= 6, let v = UInt64(s.prefix(6), radix: 16) else { return (1, 1, 1) }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

extension View {
    /// Mac: a column of the mail window as a card – rounded, on the window's gray, with a gap to the next column.
    /// Its top bar takes the gray of the window, so the card starts under it and nothing scrolls behind the bar.
    @ViewBuilder
    func macColumnCard(_ theme: Theme, fill: Color? = nil) -> some View {
        if Platform.isMac {
            background(fill ?? theme.background)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.separator.opacity(0.7), lineWidth: 0.5)
                )
                .padding(.horizontal, 5)
                .padding(.top, 2)
                .padding(.bottom, 8)
                .background(theme.frame.ignoresSafeArea())
                .macSolidBars(theme, color: theme.frame)
        } else {
            self
        }
    }
}

extension View {
    /// Mac: the folder list sits on the window's gray, without white rows; iPhone and iPad: as every list.
    @ViewBuilder
    func macSidebarList(_ theme: Theme) -> some View {
        if Platform.isMac {
            scrollContentBackground(.hidden)
                .background(theme.frame.ignoresSafeArea())
                .macSolidBars(theme, color: theme.frame)
        } else {
            themedList(theme)
        }
    }
}

/// Mac: a module (everything except Mail, which has a card per column) as one card on the window's gray.
struct MacModuleCard: ViewModifier {
    var enabled: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if enabled {
            content
                .background(theme.background)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.separator.opacity(0.7), lineWidth: 0.5)
                )
                .padding(.horizontal, 8)
                .padding(.top, 2)
                .padding(.bottom, 8)
        } else {
            content
        }
    }
}

// MARK: - The band at the top (Mac)

/// The main window on a Mac: a solid band across the top in the chosen colour (Settings › Toolbar & shortcuts),
/// with the search over everything in the middle; the window's own title bar and toolbar are gone, so nothing
/// scrolls under them. The results open in a panel under the band.
struct MacTopBand<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendarService
    /// The height of the title bar as the window reports it (used when SwiftUI reports none).
    @State private var windowTop: CGFloat = 0
    @State private var text = ""
    @State private var panelOpen = false
    @FocusState private var focused: Bool
    /// The result the arrow keys are on (its place in the list as shown); Return opens it.
    @State private var marked = 0

    /// The window's buttons (close, minimise, zoom) sit in this strip; the search field stays below it.
    private static var titleStrip: CGFloat { 28 }
    private static var fieldRow: CGFloat { 38 }

    var body: some View {
        GeometryReader { geo in
            let top = max(geo.safeAreaInsets.top, windowTop, Self.titleStrip)
            let height = top + Self.fieldRow
            VStack(spacing: 0) {
                band(top: top)
                    .frame(height: height)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.container, edges: .top)
            .overlay(alignment: .top) {
                if panelOpen {
                    panel(maxHeight: geo.size.height + geo.safeAreaInsets.top - height - 40)
                        .padding(.top, height)
                        .ignoresSafeArea(.container, edges: .top)
                }
            }
            #if NAMEH_DEMO
            .onChange(of: geo.safeAreaInsets.top, initial: true) { _, value in print("DEMO safe area top \(value)") }
            #endif
        }
        .background(WindowTopReader { windowTop = $0 })
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await UniversalSearch.shared.run(text, context: context, calendar: calendarService)
        }
        .onChange(of: focused) { _, new in if new { panelOpen = true } }
        .onChange(of: text) { _, new in if !new.isEmpty { panelOpen = true } }
        .onChange(of: UniversalSearch.shared.query) { marked = 0 }
        .onAppCommand { command in
            guard command == .searchEverything else { return }
            focused = true
            panelOpen = true
        }
        #if NAMEH_DEMO
        .onReceive(NotificationCenter.default.publisher(for: DemoRun.searchText)) { note in
            text = note.userInfo?["text"] as? String ?? ""
            panelOpen = !text.isEmpty
        }
        #endif
    }

    private var markedHit: UniversalSearch.Hit? {
        let list = UniversalSearch.shared.ordered
        return list.isEmpty ? nil : list[min(max(marked, 0), list.count - 1)]
    }

    private var choice: MacBandColor { settings.data.macBandColor }
    private var onColour: Bool { choice != .plain }

    private func band(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: top)
            HStack {
                Spacer(minLength: 90)
                field
                Spacer(minLength: 90)
            }
            .frame(height: Self.fieldRow - 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(theme.band(choice))
        .overlay(alignment: .bottom) {
            if !onColour { theme.separator.frame(height: 0.5) }
        }
    }

    private var field: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondaryText)
            TextField("Search everything", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(theme.text)
                .focused($focused)
                .autocorrectionDisabled()
                .onSubmit { if let hit = markedHit ?? UniversalSearch.shared.firstHit { open(hit) } }
                .onKeyPress(.escape) {
                    if text.isEmpty { close() } else { text = "" }
                    return .handled
                }
                // ↑ ↓ move through the results, Return opens the marked one.
                .background(SuggestionKeys(active: panelOpen && focused && !UniversalSearch.shared.isEmpty) { key in
                    let count = UniversalSearch.shared.ordered.count
                    guard count > 0 else { return }
                    switch key {
                    case .up: marked = marked > 0 ? min(marked, count) - 1 : count - 1
                    case .down: marked = marked < count - 1 ? marked + 1 : 0
                    case .enter: if let hit = markedHit { open(hit) }
                    case .escape: break
                    }
                })
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear"))
            } else if !focused {
                Text(verbatim: "⌘K")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.secondaryText.opacity(0.8))
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: 560)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.background.opacity(onColour ? 0.95 : 1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? theme.accent : theme.separator.opacity(onColour ? 0 : 1), lineWidth: focused ? 1.5 : 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .help(Text("Search everything") + Text(verbatim: "  ⌘K"))
    }

    private func panel(maxHeight: CGFloat) -> some View {
        ZStack(alignment: .top) {
            // A click anywhere else closes the panel.
            Color.black.opacity(0.06)
                .contentShape(Rectangle())
                .onTapGesture { close() }
            UniversalSearchResults(highlighted: markedHit?.id) { hit in open(hit) }
                .frame(width: 640, height: max(200, min(560, maxHeight)))
                .background(theme.background)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.separator, lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.2), radius: 18, y: 6)
                .padding(.top, 6)
        }
    }

    private func close() {
        panelOpen = false
        focused = false
    }

    private func open(_ hit: UniversalSearch.Hit) {
        close()
        UniversalSearch.open(hit)
    }
}

// MARK: - The module's buttons (Mac)

/// Mac: the buttons of the module on screen, in a row under the band. Which buttons and in which order is set in
/// Settings › Toolbar & shortcuts; buttons that do not fit the window go into a More menu at the end. The row follows
/// the writing direction, so in Persian it starts at the right like the rest of the window.
struct MacActionBar: View {
    let module: PhoneTab
    @Binding var tab: PhoneTab
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @AppStorage(MacChrome.styleKey) private var styleRaw = DetailStyle.both.rawValue
    @AppStorage("calendar.mode") private var calendarModeRaw = CalendarMode.day.rawValue

    private var style: DetailStyle { DetailStyle(rawValue: styleRaw) ?? .both }

    /// What a button shows.
    struct Look {
        var title: String
        var label: String
        var icon: String
        var enabled = true
    }

    /// One place in the row.
    struct Entry: Identifiable {
        let id: String
        let item: String
        let width: CGFloat
        var isSpace: Bool { item == "space" || item == "flexibleSpace" }
    }

    var body: some View {
        // Read here so the row is drawn again when the buttons change in Settings.
        let entries = MacChrome.items(module).enumerated().map { index, item in
            Entry(id: "\(index).\(item)", item: item, width: Self.width(of: item, style: style))
        }
        if entries.contains(where: { !$0.isSpace }) && !Onboarding.shared.coversApp {
            GeometryReader { geo in
                let split = Self.split(entries, width: geo.size.width - 20)
                HStack(spacing: Self.gap) {
                    ForEach(split.shown) { entry in place(entry) }
                    if !split.hidden.isEmpty {
                        moreMenu(split.hidden)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 10)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            }
            .frame(height: style == .both ? 54 : 40)
            .contentShape(Rectangle())
            .contextMenu { barMenu }
        }
    }

    // MARK: Layout

    private static let gap: CGFloat = 2

    /// The width a button takes, so the row knows how many fit.
    static func width(of item: String, style: DetailStyle) -> CGFloat {
        switch item {
        case "space": return 14
        case "flexibleSpace": return 10
        case "calendarMode":
            return CalendarMode.allCases.reduce(CGFloat(8)) { $0 + textWidth($1.titleText, size: 12) + 22 }
        default:
            let label = baseLabel(item)
            let width: CGFloat = switch style {
            case .icons: 34
            case .text: textWidth(label, size: 12) + 20
            case .both: max(48, min(textWidth(label, size: 11) + 14, 96))
            }
            return item == "newMessage" ? width + 16 : width
        }
    }

    private static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: size, weight: .medium)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// The buttons that fit, and the rest (for the More menu).
    static func split(_ entries: [Entry], width: CGFloat) -> (shown: [Entry], hidden: [Entry]) {
        let total = entries.reduce(CGFloat(0)) { $0 + $1.width + gap }
        guard total > width else { return (entries, []) }
        let room = width - 44
        var used: CGFloat = 0
        var shown: [Entry] = []
        var hidden: [Entry] = []
        for entry in entries {
            if hidden.isEmpty && used + entry.width + gap <= room {
                shown.append(entry)
                used += entry.width + gap
            } else if !entry.isSpace {
                hidden.append(entry)
            }
        }
        while shown.last?.isSpace == true { shown.removeLast() }
        return (shown, hidden)
    }

    // MARK: Buttons

    @ViewBuilder
    private func place(_ entry: Entry) -> some View {
        switch entry.item {
        case "space":
            Color.clear.frame(width: entry.width, height: 1)
        case "flexibleSpace":
            Spacer(minLength: entry.width)
        case "calendarMode":
            modePicker
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
        case "newMessage":
            HStack(spacing: 0) {
                button(entry.item, width: entry.width - 16)
                Menu {
                    Button { CommandCenter.shared.send(.newMessage) } label: {
                        Label("New message", systemImage: "square.and.pencil")
                    }
                    Button { CommandCenter.shared.send(.newMessageAI) } label: {
                        Label("New with AI", systemImage: "sparkles")
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 16, height: 24)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Text("New with AI"))
            }
        default:
            button(entry.item, width: entry.width)
        }
    }

    private func button(_ item: String, width: CGFloat) -> some View {
        let shown = look(item)
        return MacBarButton(look: shown, width: width, style: style) { perform(item) }
            .disabled(!shown.enabled)
    }

    private var modePicker: some View {
        Picker("View", selection: $calendarModeRaw) {
            ForEach(CalendarMode.allCases, id: \.rawValue) { mode in
                Text(mode.title).tag(mode.rawValue)
            }
        }
    }

    private func moreMenu(_ hidden: [Entry]) -> some View {
        Menu {
            ForEach(hidden) { entry in
                if entry.item == "calendarMode" {
                    modePicker.pickerStyle(.inline)
                } else {
                    let shown = look(entry.item)
                    Button { perform(entry.item) } label: { Label(shown.title, systemImage: shown.icon) }
                        .disabled(!shown.enabled)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16))
                .foregroundStyle(theme.accent)
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Text("More"))
        .accessibilityLabel(Text("More"))
    }

    @ViewBuilder
    private var barMenu: some View {
        Picker(selection: $styleRaw) {
            ForEach(DetailStyle.allCases) { Text($0.title).tag($0.rawValue) }
        } label: {
            Label("Toolbar shows", systemImage: "menubar.rectangle")
        }
        Divider()
        Button {
            UserDefaults.standard.set(SettingsTopic.buttons.rawValue, forKey: MacSettingsScreen.pageKey)
            tab = .settings
        } label: {
            Label("Customize toolbar…", systemImage: "slider.horizontal.3")
        }
    }

    // MARK: What each button does

    /// The short word under a button.
    private static func baseLabel(_ item: String) -> String {
        if item.hasPrefix("message."), let action = MessageAction(rawValue: String(item.dropFirst(8))) {
            return action.shortLabel
        }
        switch item {
        case "refresh": return String(localized: "Refresh")
        case "aiMenu": return String(localized: "AI")
        case "newEvent": return String(localized: "New")
        default: return MacChrome.info(item).title
        }
    }

    private func look(_ item: String) -> Look {
        let state = CommandCenter.shared.openMessage
        if item.hasPrefix("message."), let action = MessageAction(rawValue: String(item.dropFirst(8))) {
            return Self.look(action, state: state)
        }
        let info = MacChrome.info(item)
        var result = Look(title: info.title, label: Self.baseLabel(item), icon: info.icon)
        if item == "aiMenu" { result.enabled = state != nil }
        return result
    }

    /// An e-mail button as the open e-mail needs it (flag or unflag, listen or stop …); off without an open e-mail.
    static func look(_ action: MessageAction, state: OpenMessageState?) -> Look {
        var result = Look(title: action.titleText, label: action.shortLabel, icon: action.icon)
        guard let state else {
            result.enabled = false
            return result
        }
        switch action {
        case .previous: result.enabled = state.hasPrevious
        case .next: result.enabled = state.hasNext
        case .readingMode: result.enabled = state.canSwitchLayout
        default: break
        }
        switch action {
        case .flag:
            result.icon = state.isFlagged ? "flag.fill" : "flag"
            result.label = state.isFlagged ? String(localized: "Unflag") : String(localized: "Flag")
        case .readAloud:
            result.icon = state.speaking ? "stop.circle" : "speaker.wave.2"
            result.label = state.speaking ? String(localized: "Stop") : String(localized: "Listen")
        case .readingMode:
            result.icon = state.readingMode ? "doc.richtext" : "text.magnifyingglass"
            result.label = state.readingMode ? String(localized: "Original") : String(localized: "Reading")
        case .translate:
            result.label = state.translated ? String(localized: "Original") : String(localized: "Translate")
        case .reply:
            result.label = state.isDraft ? String(localized: "Draft") : String(localized: "Reply")
        case .comments:
            result.icon = state.hasNotes ? "square.and.pencil.circle.fill" : "square.and.pencil"
        default: break
        }
        return result
    }

    private func perform(_ item: String) {
        let center = CommandCenter.shared
        if item.hasPrefix("message."), let action = MessageAction(rawValue: String(item.dropFirst(8))) {
            center.send(.action(action))
            return
        }
        switch item {
        case "newMessage": center.send(.newMessage)
        case "newWithAI": center.send(.newMessageAI)
        case "refresh": center.send(.refresh)
        case "aiMenu": center.send(.action(.ai))
        case "newEvent": center.send(.newEvent)
        case "today": center.send(.calendarToday)
        case "calendarBack": center.send(.calendarBack)
        case "calendarForward": center.send(.calendarForward)
        case "newTask": center.send(.newTask)
        case "newNote": center.send(.newNote)
        case "newReport": center.send(.newReport)
        case "startTimer": center.send(.startTimer)
        case "newChat": center.send(.newChat)
        case "chatHistory": center.send(.chatHistory)
        default: break
        }
    }
}

/// One button of the Mac's button row: icon over a short word (or one of them), lit up under the pointer.
private struct MacBarButton: View {
    let look: MacActionBar.Look
    let width: CGFloat
    let style: DetailStyle
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                if style != .text {
                    Image(systemName: look.icon)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(theme.accent.opacity(isEnabled ? 1 : 0.35))
                        .frame(height: 20)
                }
                if style != .icons {
                    Text(verbatim: look.label)
                        .font(.system(size: style == .text ? 12 : 11, weight: .medium))
                        .foregroundStyle(theme.text.opacity(isEnabled ? 0.85 : 0.35))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(width: width, height: style == .both ? 46 : 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(theme.text.opacity(hovering && isEnabled ? 0.08 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(verbatim: look.title))
        .accessibilityLabel(Text(verbatim: look.title))
    }
}
