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

/// Toggles for every tag, for context menus.
struct TagMenuItems: View {
    let messages: [MailMessage]
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        ForEach(settings.data.mailTags) { tag in
            let on = !messages.isEmpty && messages.allSatisfy { mail.hasTag($0, tag) }
            Button {
                for m in messages { mail.setTag(tag, on: !on, for: m) }
            } label: {
                Label { Text(verbatim: tag.name) } icon: { Image(systemName: on ? "checkmark.circle.fill" : "tag") }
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
