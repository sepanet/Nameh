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

    func themedList(_ theme: Theme) -> some View {
        scrollContentBackground(.hidden)
            .background(theme.background.ignoresSafeArea())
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
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 24)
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
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}
