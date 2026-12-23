import SwiftUI

// MARK: - Typography

struct AppFontModifier: ViewModifier {
    @Environment(SettingsStore.self) private var settings
    let style: Font.TextStyle
    let weight: Font.Weight

    func body(content: Content) -> some View {
        let font: Font = settings.data.useReadingFontInUI
            ? settings.data.reading.font.font(style, weight: weight)
            : .system(style, weight: weight)
        content.font(font)
    }
}

extension View {
    /// Uses the user's reading font across the UI when enabled in Settings.
    func appFont(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> some View {
        modifier(AppFontModifier(style: style, weight: weight))
    }

    /// `bars`: also colour the top bar (off where a Mac card around the list colours it).
    /// `macWidth`: how wide the list may grow in a wide Mac window.
    @ViewBuilder
    func themedList(_ theme: Theme, bars: Bool = true, macWidth: CGFloat = 780) -> some View {
        if bars {
            scrollContentBackground(.hidden)
                .background(theme.background.ignoresSafeArea())
                .modifier(MacReadableWidth(maxWidth: macWidth))
                .macSolidBars(theme)
        } else {
            scrollContentBackground(.hidden)
                .background(theme.background.ignoresSafeArea())
                .modifier(MacReadableWidth(maxWidth: macWidth))
        }
    }

    /// On a Mac: lets the user resize this split-view column between `min` and `max`.
    @ViewBuilder
    func macColumnWidth(min: CGFloat, ideal: CGFloat, max: CGFloat) -> some View {
        if Platform.isMac {
            navigationSplitViewColumnWidth(min: min, ideal: ideal, max: max)
        } else {
            self
        }
    }
}

/// On a wide Mac window, lists and forms stay a readable width in the middle
/// instead of spreading their labels and values to both edges.
struct MacReadableWidth: ViewModifier {
    var maxWidth: CGFloat = 780

    func body(content: Content) -> some View {
        if Platform.isMac {
            GeometryReader { g in
                content.contentMargins(.horizontal, Swift.max(0, (g.size.width - maxWidth) / 2), for: .scrollContent)
            }
        } else {
            content
        }
    }
}

// MARK: - Bidirectional text

/// Text whose alignment and base direction follow its own content (Persian → right, English → left),
/// independent of the UI language.
struct BidiText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, text.isRTL ? .rightToLeft : .leftToRight)
    }
}

// MARK: - Avatar

struct Avatar: View {
    let name: String
    let email: String
    var size: CGFloat = 40

    private static let palettes: [(Color, Color)] = [
        (Color(hex: "#5B8DEF"), Color(hex: "#3B5BDB")), (Color(hex: "#F59F00"), Color(hex: "#E8590C")),
        (Color(hex: "#40C057"), Color(hex: "#2B8A3E")), (Color(hex: "#CC5DE8"), Color(hex: "#862E9C")),
        (Color(hex: "#FF6B6B"), Color(hex: "#C92A2A")), (Color(hex: "#22B8CF"), Color(hex: "#0B7285")),
        (Color(hex: "#FAB005"), Color(hex: "#F08C00")), (Color(hex: "#845EF7"), Color(hex: "#5F3DC4")),
    ]

    private var initials: String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "\u{200C}" }).filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap(\.first).map(String.init)
        if !letters.isEmpty { return letters.joined().uppercased() }
        return email.first.map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        let seed = email.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFFFFFF }
        let palette = Self.palettes[seed % Self.palettes.count]
        Circle()
            .fill(LinearGradient(colors: [palette.0, palette.1], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Text(verbatim: initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Card

struct Card<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(theme.separator, lineWidth: 0.5))
    }
}

// MARK: - Mailbox role titles

extension MailboxRole {
    var titleKey: LocalizedStringKey? {
        switch self {
        case .inbox: "Inbox"
        case .starred: "Starred"
        case .drafts: "Drafts"
        case .sent: "Sent"
        case .archive: "Archive"
        case .all: "All Mail"
        case .junk: "Junk"
        case .trash: "Trash"
        case .other: nil
        }
    }
}

extension RemoteMailbox {
    var title: Text { role.titleKey.map { Text($0) } ?? Text(verbatim: displayName) }
}

// MARK: - Toast

struct ToastModifier: ViewModifier {
    @Binding var message: String?
    /// How far above the bottom: more than the height of the buttons there.
    var bottom: CGFloat = 24
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.bottom, bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.5))
                        if !Task.isCancelled { withAnimation { self.message = nil } }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>, bottom: CGFloat = 24) -> some View {
        modifier(ToastModifier(message: message, bottom: bottom))
    }
}

// MARK: - Tags

extension MailTag {
    func matches(_ value: String) -> Bool {
        value.caseInsensitiveCompare(keyword) == .orderedSame || value.caseInsensitiveCompare(name) == .orderedSame
    }
}

extension SettingsData {
    /// The defined tags this message carries, in the user's order.
    func tags(of message: MailMessage) -> [MailTag] {
        guard !message.tags.isEmpty else { return [] }
        return mailTags.filter { t in message.tags.contains { t.matches($0) } }
    }
}

/// Small coloured labels shown under a message's subject.
struct TagChips: View {
    let tags: [MailTag]
    var small = true

    var body: some View {
        HStack(spacing: 5) {
            ForEach(tags) { tag in
                HStack(spacing: 4) {
                    Circle().fill(tag.color).frame(width: small ? 6 : 8, height: small ? 6 : 8)
                    Text(verbatim: tag.name).lineLimit(1)
                }
                .font(small ? .caption2.weight(.medium) : .caption.weight(.medium))
                .padding(.horizontal, small ? 6 : 8).padding(.vertical, small ? 2 : 3)
                .background(tag.color.opacity(0.15), in: Capsule())
                .foregroundStyle(tag.color)
            }
        }
    }
}

/// iOS paints every menu icon in the tint colour; a pre-rendered image keeps its own colour.
extension Image {
    static func swatch(_ color: UIColor, checked: Bool = false, size: CGFloat = 20) -> Image {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let image = UIGraphicsImageRenderer(size: rect.size).image { _ in
            color.setFill()
            UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            if checked {
                let check = UIImage(systemName: "checkmark",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.5, weight: .bold))?
                    .withTintColor(.white, renderingMode: .alwaysOriginal)
                if let check {
                    check.draw(at: CGPoint(x: (size - check.size.width) / 2, y: (size - check.size.height) / 2))
                }
            }
        }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal))
    }
}

/// Toggles for every tag, for context menus.
struct TagMenuItems: View {
    private let source: [MailMessage]
    private var messages: [MailMessage] { source.filter(\.isLive) }
    init(messages: [MailMessage]) { source = messages }
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        ForEach(settings.data.mailTags) { tag in
            let on = !messages.isEmpty && messages.allSatisfy { mail.hasTag($0, tag) }
            Button {
                for m in messages { mail.setTag(tag, on: !on, for: m) }
            } label: {
                Label { Text(verbatim: tag.name) } icon: { Image.swatch(UIColor(tag.color), checked: on) }
            }
        }
    }
}

/// Sheet to pick tags for one message.
struct TagPickerSheet: View {
    let message: MailMessage
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if message.isLive { content } else { GoneMessageView() }
    }

    private var content: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(settings.data.mailTags) { tag in
                        let on = mail.hasTag(message, tag)
                        Button { mail.setTag(tag, on: !on, for: message) } label: {
                            HStack {
                                Circle().fill(tag.color).frame(width: 14, height: 14)
                                Text(verbatim: tag.name).foregroundStyle(theme.text)
                                Spacer()
                                if on { Image(systemName: "checkmark").foregroundStyle(theme.accent) }
                            }
                        }
                    }
                }
                .listRowBackground(theme.surface)
                Section {
                    NavigationLink { TagSettingsView() } label: { Label("Edit tags…", systemImage: "pencil") }
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Undo bar

/// "Deleted · Undo" / "Sending… 4 · Undo" at the bottom of the screen, with a countdown.
struct UndoBar: View {
    let banner: UndoBanner
    var onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let left = max(0, banner.deadline.timeIntervalSince(context.date))
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.25), lineWidth: 3)
                    Text(verbatim: "\(Int(left.rounded(.up)))").font(.caption.weight(.bold).monospacedDigit())
                }
                .frame(width: 26, height: 26)
                Text(verbatim: banner.title).font(.subheadline).lineLimit(2)
                Spacer(minLength: 8)
                Button {
                    banner.action()
                    onClose()
                } label: {
                    Text(verbatim: banner.actionTitle).font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(theme.accent.opacity(0.9))
                .tint(.white)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(radius: 8, y: 3)
            .onChange(of: left <= 0) { _, done in if done { onClose() } }
        }
        .frame(maxWidth: 520)
    }
}

// MARK: - Floating, draggable bar (like AssistiveTouch)

/// Holds `content` at the left or right edge; drag it anywhere, it snaps to the nearer side and stays there.
struct DraggableDock<Content: View>: View {
    var storageKey: String
    @ViewBuilder var content: Content
    @AppStorage private var side: String
    @AppStorage private var yFraction: Double
    @GestureState private var drag: CGSize = .zero
    @State private var size: CGSize = CGSize(width: 56, height: 200)
    @Environment(\.layoutDirection) private var direction

    init(storageKey: String, @ViewBuilder content: () -> Content) {
        self.storageKey = storageKey
        self.content = content()
        _side = AppStorage(wrappedValue: "", "\(storageKey).side")
        _yFraction = AppStorage(wrappedValue: 0.55, "\(storageKey).y")
    }

    var body: some View {
        let rtl = direction == .rightToLeft
        GeometryReader { geo in
            let onLeft = side.isEmpty ? rtl : side == "left"
            let margin: CGFloat = 8
            let x = onLeft ? margin + size.width / 2 : geo.size.width - margin - size.width / 2
            let half = size.height / 2
            let y = min(max(geo.size.height * yFraction, half + 8), max(half + 8, geo.size.height - half - 8))
            content
                .environment(\.layoutDirection, direction)
                .fixedSize()
                .background(GeometryReader { g in Color.clear.onAppear { size = g.size }.onChange(of: g.size) { _, s in size = s } })
                .scaleEffect(drag == .zero ? 1 : 1.06)
                .opacity(drag == .zero ? 0.92 : 1)
                .position(x: x + drag.width, y: y + drag.height)
                .animation(.spring(duration: 0.35), value: side)
                .animation(.spring(duration: 0.35), value: yFraction)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 10, coordinateSpace: .named("dock"))
                        .updating($drag) { v, state, _ in state = v.translation }
                        .onEnded { v in
                            side = (x + v.translation.width) < geo.size.width / 2 ? "left" : "right"
                            yFraction = min(0.92, max(0.08, (y + v.translation.height) / max(geo.size.height, 1)))
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                )
        }
        .coordinateSpace(name: "dock")
        // Physical left/right, whatever the reading direction.
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Page gestures (next / previous / back to list)

extension View {
    /// Horizontal swipe to the next or previous item. `forward` is true for "next".
    func pageSwipe(enabled: Bool, reverse: Bool, rtl: Bool, onSwipe: @escaping (_ forward: Bool) -> Void) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { v in
                    guard enabled else { return }
                    let dx = v.translation.width, dy = v.translation.height
                    guard abs(dx) > 90, abs(dx) > abs(dy) * 2 else { return }
                    // Left-to-right languages: swipe left for the next one. Right-to-left: the other way.
                    var forward = dx < 0
                    if rtl { forward.toggle() }
                    if reverse { forward.toggle() }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onSwipe(forward)
                },
            including: enabled ? .all : .subviews
        )
    }
}

/// Put at the very top of a ScrollView's content (with `.coordinateSpace(name:)` on the ScrollView):
/// pulling down far past the top calls `onPull` once.
struct PullToCloseMarker: View {
    var space: String
    var enabled: Bool
    var onPull: () -> Void
    @State private var fired = false

    var body: some View {
        GeometryReader { g in
            Color.clear.onChange(of: g.frame(in: .named(space)).minY) { _, y in
                guard enabled else { return }
                if y > 130, !fired {
                    fired = true
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onPull()
                } else if y < 20 {
                    fired = false
                }
            }
        }
        .frame(height: 0)
    }
}

// MARK: - Icons, titles or both (Settings › Appearance › Buttons show)

/// Shows a Label as the user prefers: icon only, title only, or icon and title.
/// `stacked` puts a small title under the icon, for buttons in a bar.
struct DetailLabelStyle: LabelStyle {
    var stacked = false

    func makeBody(configuration: Configuration) -> some View {
        DetailLabelBody(configuration: configuration, stacked: stacked)
    }
}

private struct DetailLabelBody: View {
    let configuration: LabelStyleConfiguration
    let stacked: Bool
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        switch settings.data.detailStyle {
        case .icons:
            configuration.icon
        case .text:
            configuration.title
                .font(stacked ? .caption.weight(.semibold) : .subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        case .both:
            if stacked {
                VStack(spacing: 2) {
                    configuration.icon
                    configuration.title
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            } else {
                HStack(spacing: 5) {
                    configuration.icon
                    configuration.title.lineLimit(1)
                }
            }
        }
    }
}

extension LabelStyle where Self == DetailLabelStyle {
    /// Icon, title or both, as chosen in Settings.
    static var detail: DetailLabelStyle { DetailLabelStyle() }
    /// The same, with the title under the icon (bars along the bottom).
    static var detailStacked: DetailLabelStyle { DetailLabelStyle(stacked: true) }
}

// MARK: - Keep the system "swipe back" from closing a page

/// Turns off the navigation controller's swipe-back gestures while the page is on screen,
/// so a sideways swipe meant for "next / previous e-mail" never drops the user back in the list.
private struct PopGestureBlocker: UIViewControllerRepresentable {
    var blocked: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.blocked = blocked
        controller.apply()
    }

    final class Controller: UIViewController {
        var blocked = false
        private weak var nav: UINavigationController?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            set(enabled: true)
        }

        func apply() {
            if let n = navigationController { nav = n }
            set(enabled: !blocked)
        }

        private func set(enabled: Bool) {
            guard let nav else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = enabled
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) { nav.interactiveContentPopGestureRecognizer?.isEnabled = enabled }
            #endif
        }
    }
}

extension View {
    /// While `blocked`, swiping sideways does not go back to the previous screen (use the back button).
    func blocksSwipeBack(_ blocked: Bool) -> some View {
        background(PopGestureBlocker(blocked: blocked).frame(width: 0, height: 0).allowsHitTesting(false))
    }
}

/// Shown in place of a sheet whose e-mail was removed meanwhile (reading it would crash).
struct GoneMessageView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ContentUnavailableView {
            Label("This e-mail is no longer here", systemImage: "envelope.badge.shield.half.filled")
        } actions: {
            Button("Close") { dismiss() }
        }
    }
}

// MARK: - Search with Cancel

extension View {
    /// The system search field, with a visible Cancel while a search is going on (iPhone and iPad). Since iOS 26 the
    /// system shows only a small close mark there, which is easy to miss.
    func searchableWithCancel(text: Binding<String>, isPresented: Binding<Bool>, prompt: Text) -> some View {
        searchable(text: text, isPresented: isPresented, prompt: prompt)
            .modifier(SearchCancelButton(text: text, isPresented: isPresented))
    }
}

private struct SearchCancelButton: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.toolbar {
            if !Platform.isMac && (isPresented || !text.isEmpty) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") {
                        text = ""
                        isPresented = false
                    }
                }
            }
        }
    }
}
