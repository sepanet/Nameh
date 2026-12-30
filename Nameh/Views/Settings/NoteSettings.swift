import SwiftUI
import SwiftData

/// Settings › Notes: how notes are written unless a note has a style of its own, the notes password, the bin.
struct NoteSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    private var style: Binding<NoteStyle> {
        Binding(get: { NoteStyle.defaults }, set: { new in
            let d = settings.data
            if new.font != d.noteFont { settings.data.noteFont = new.font }
            if new.persianFont != d.notePersianFont { settings.data.notePersianFont = new.persianFont }
            if new.size != d.noteFontSize { settings.data.noteFontSize = new.size }
            if new.lineSpacing != d.noteLineSpacing { settings.data.noteLineSpacing = new.lineSpacing }
            if new.direction != d.noteDirection { settings.data.noteDirection = new.direction }
        })
    }

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                NoteStyleFields(style: style, isDefault: true)
                NoteStylePreview(style: NoteStyle.defaults)
            } header: {
                Text("Writing style")
            } footer: {
                Text("Every note is written like this, in every language, unless you give a note a style of its own (••• › Note style). Automatic picks the best-looking font for each script.")
            }
            .listRowBackground(theme.surface)

            NoteTemplateSection()

            Section {
                Label {
                    Text(NoteLock.shared.biometryName.map { String(app: "Locked notes open with \($0)") }
                         ?? String(app: "Locked notes open with the code of this device"))
                } icon: {
                    Image(systemName: NoteLock.shared.biometryName == nil ? "lock" : NoteLock.shared.biometryIcon)
                }
            } header: {
                Text("Locked notes")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lock a note from its ••• menu. Its text is encrypted and opens only with Face ID, Touch ID or the code of your device – there is no extra password to remember. Leaving the note locks it again.")
                    Text("The key stays in your iCloud Keychain, so your other devices with iCloud Keychain open your locked notes too.")
                    if NoteLock.shared.hasPassword {
                        Text("Notes locked with the old notes password ask for it once, then they switch to this lock.")
                    }
                }
            }
            .listRowBackground(theme.surface)

            Section {
                Picker("Delete for good after", selection: $s.data.noteTrashDays) {
                    ForEach([7, 15, 30, 60], id: \.self) { Text("\($0) days").tag($0) }
                }
            } header: {
                Text("Recently deleted")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Notes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The pickers for a note style (Settings › Notes, and a note's own style).
struct NoteStyleFields: View {
    @Binding var style: NoteStyle
    /// Settings › Notes: the font every note starts with.
    var isDefault = false

    /// One font for every language. Automatic: the system font, with Vazirmatn for the letters of right-to-left
    /// scripts, which reads best there.
    private var fontChoice: Binding<String> {
        Binding(get: {
            style.font == .system && style.persianFont == .vazirmatn ? "auto" : style.font.rawValue
        }, set: { value in
            if value == "auto" {
                style.font = .system
                style.persianFont = .vazirmatn
            } else if let font = ComposeFont(rawValue: value) {
                style.font = font
                style.persianFont = font
            }
        })
    }

    var body: some View {
        Picker(selection: fontChoice) {
            Text("Automatic").tag("auto")
            ForEach(ComposeFont.allCases) { Text($0.title).tag($0.rawValue) }
        } label: {
            Label { Text(isDefault ? "Default font" : "Font") } icon: { Image(systemName: "textformat") }
        }
        Picker(selection: $style.size) {
            ForEach(NoteStyle.sizes, id: \.self) { Text(verbatim: "\(Int($0))").tag($0) }
        } label: { Label("Size", systemImage: "textformat.size") }
        Picker(selection: $style.lineSpacing) {
            ForEach(NoteStyle.spacings, id: \.self) { Text($0, format: .number.precision(.fractionLength(0...2))).tag($0) }
        } label: { Label("Line spacing", systemImage: "arrow.up.and.down.text.horizontal") }
        Picker(selection: $style.direction) {
            ForEach(NoteDirection.allCases) { Text($0.title).tag($0) }
        } label: { Label("Direction", systemImage: "arrow.left.arrow.right") }
    }
}

/// A few lines in the style, in the app's language.
struct NoteStylePreview: View {
    let style: NoteStyle
    @Environment(\.theme) private var theme

    private var font: Font {
        Font(ComposeFont.withPersian(style.font.font(size: CGFloat(style.size)), style.persianFont))
    }

    var body: some View {
        let spacing = max(0, (style.lineSpacing - 1) * style.size)
        // In the app's language.
        line(String(app: "This is a note, with a second line\nto show the space between lines."), spacing)
        .foregroundStyle(theme.text)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func line(_ text: String, _ spacing: Double) -> some View {
        let rtl: Bool = {
            switch style.direction {
            case .rightToLeft: true
            case .leftToRight: false
            case .automatic: RichTextController.writingDirection(of: text) == .rightToLeft
            }
        }()
        Text(verbatim: text)
            .font(font)
            .lineSpacing(spacing)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

/// A note's own style, with the way back to the defaults.
struct NoteStyleSheet: View {
    @State var style: NoteStyle
    var custom: Bool
    /// The new style, and whether it is the note's own (false: the defaults again).
    var onChange: (NoteStyle, Bool) -> Void
    var onClose: () -> Void
    @State private var closer = SheetCloser()
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NoteStyleFields(style: $style)
                    NoteStylePreview(style: style)
                } footer: {
                    Text("Only this note. Text you formatted yourself keeps its look.")
                }
                .listRowBackground(theme.surface)
                if custom {
                    Section {
                        Button {
                            onChange(.defaults, false)
                            closer.close(onClose)
                        } label: { Label("Use the default style", systemImage: "arrow.uturn.backward") }
                    } footer: {
                        Text("The style from Settings › Notes.")
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .background(SheetCloserAnchor(closer: closer))
            .navigationTitle("Note style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { closer.close(onClose) } } }
            .onChange(of: style) { _, new in onChange(new, true) }
        }
        .presentationDetents([.medium, .large])
    }
}

/// What a locked note shows until it is opened: nothing of its text.
struct LockedNoteView: View {
    var problem: String?
    /// Locked with the old notes password (before 16.0): asked for once.
    var needsOldPassword: Bool
    var working: Bool
    var onOpen: () -> Void
    var onOldPassword: (String) -> Bool
    @Environment(\.theme) private var theme
    @State private var password = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(theme.accent)
                .padding(.top, 40)
            Text("This note is locked").font(.title3.weight(.semibold)).foregroundStyle(theme.text)
            if needsOldPassword {
                Text("It was locked with the old notes password. Enter it once – afterwards Face ID, Touch ID or the device code opens it.")
                    .font(.footnote).foregroundStyle(theme.secondaryText).multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                SecureField("Old notes password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)
                    .focused($focused)
                    .onSubmit(openWithPassword)
                if wrong { Text("Wrong password").font(.footnote).foregroundStyle(.red) }
                Button("Open", action: openWithPassword)
                    .buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty)
            } else {
                Button(action: onOpen) {
                    if let name = NoteLock.shared.biometryName {
                        Label(String(app: "Open with \(name)"), systemImage: NoteLock.shared.biometryIcon)
                    } else {
                        Label("Open", systemImage: "lock.open")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(working)
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center).frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        // Opening the note asks at once.
        .task { if !needsOldPassword { onOpen() } }
        .onChange(of: needsOldPassword) { _, on in if on { focused = true } }
    }

    private func openWithPassword() {
        guard !password.isEmpty else { return }
        if onOldPassword(password) {
            wrong = false
            password = ""
        } else {
            wrong = true
        }
    }
}
