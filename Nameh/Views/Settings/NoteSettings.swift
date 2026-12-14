import SwiftUI
import SwiftData

/// Settings › Notes: how notes are written unless a note has a style of its own, the notes password, the bin.
struct NoteSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var settingPassword = false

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

            Section {
                if NoteLock.shared.hasPassword {
                    Button { settingPassword = true } label: { Label("Change notes password", systemImage: "key") }
                } else {
                    Button { settingPassword = true } label: { Label("Set a notes password", systemImage: "lock") }
                }
                if let name = NoteLock.shared.biometryName {
                    Toggle(isOn: Binding(get: { settings.data.noteLockBiometrics }, set: { on in
                        settings.data.noteLockBiometrics = on
                        NoteLock.shared.biometricsChanged(on)
                    })) {
                        Label(String(localized: "Open with \(name)"), systemImage: NoteLock.shared.biometryIcon)
                    }
                }
            } header: {
                Text("Locked notes")
            } footer: {
                Text("Lock a note from its ••• menu. Its text is encrypted on the device with this password. If you forget the password, nobody can open these notes, not even Nameh.")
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
        .sheet(isPresented: $settingPassword) {
            NoteLockPasswordSheet().environment(\.theme, theme).environment(settings)
        }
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
        line(String(localized: "This is a note, with a second line\nto show the space between lines."), spacing)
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
    @Environment(\.dismiss) private var dismiss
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
                            dismiss()
                        } label: { Label("Use the default style", systemImage: "arrow.uturn.backward") }
                    } footer: {
                        Text("The style from Settings › Notes.")
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle("Note style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: style) { _, new in onChange(new, true) }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Sets the notes password the first time, or changes it.
struct NoteLockPasswordSheet: View {
    var onDone: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var problem: String?
    private var changing: Bool { NoteLock.shared.hasPassword }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if changing { SecureField("Current password", text: $old) }
                    SecureField("New password", text: $new)
                    SecureField("Repeat the new password", text: $again)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        Text("One password for all locked notes, on all your devices. If you forget it, nobody can open these notes, not even Nameh.")
                    }
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle(changing ? "Change notes password" : "Notes password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(new.count < 4 || (changing && old.isEmpty))
                }
            }
        }
    }

    private func save() {
        guard new == again else { problem = String(localized: "The two new passwords are not the same."); return }
        guard NoteLock.shared.setPassword(new, old: changing ? old : nil, context: context) else {
            problem = String(localized: "The current password is not right.")
            return
        }
        dismiss()
        onDone()
    }
}

/// What a locked note shows until it is opened.
struct LockedNoteView: View {
    var problem: String?
    var onOpen: () -> Void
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
            SecureField("Notes password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
                .focused($focused)
                .onSubmit(open)
            if wrong {
                Text("Wrong password").font(.footnote).foregroundStyle(.red)
            } else if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Button("Open", action: open)
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty)
            if NoteLock.shared.canUseBiometrics, let name = NoteLock.shared.biometryName {
                Button { Task { await biometrics() } } label: {
                    Label(String(localized: "Open with \(name)"), systemImage: NoteLock.shared.biometryIcon)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .task {
            if NoteLock.shared.canUseBiometrics { await biometrics() } else { focused = true }
        }
    }

    private func open() {
        guard !password.isEmpty else { return }
        if NoteLock.shared.unlock(password) {
            wrong = false
            password = ""
            onOpen()
        } else {
            wrong = true
        }
    }

    private func biometrics() async {
        if await NoteLock.shared.unlockWithBiometrics() { onOpen() } else { focused = true }
    }
}
