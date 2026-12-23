import SwiftUI
import PhotosUI

// MARK: - Signatures

struct SignaturesSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: Signature?

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ForEach(settings.data.signatures) { sig in
                    Button { editing = sig } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: sig.name).foregroundStyle(theme.text)
                                if settings.data.defaultSignatureID == sig.id {
                                    Text("Default").font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(theme.accent.opacity(0.15), in: Capsule())
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            Text(verbatim: sig.text).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(2)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            settings.data.defaultSignatureID = settings.data.defaultSignatureID == sig.id ? nil : sig.id
                        } label: { Label("Default", systemImage: "star") }
                        .tint(.orange)
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.map { settings.data.signatures[$0].id }
                    settings.data.signatures.remove(atOffsets: offsets)
                    if let d = settings.data.defaultSignatureID, ids.contains(d) { settings.data.defaultSignatureID = nil }
                }
                .onMove { settings.data.signatures.move(fromOffsets: $0, toOffset: $1) }
                Button { editing = Signature(name: "", text: "") } label: { Label("New signature", systemImage: "plus") }
            } footer: {
                Text("While writing, tap the signature button to add one at the end of the e-mail. Swipe right to make a signature the default; it is added automatically when the account has no signature of its own.")
            }
            .listRowBackground(theme.surface)

            Section {
                Toggle("Also in replies and forwards", isOn: $s.data.signatureInReplies)
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Signatures")
        .toolbar { EditButton() }
        .sheet(item: $editing) { sig in
            SignatureEditor(signature: sig) { saved in
                if let i = settings.data.signatures.firstIndex(where: { $0.id == saved.id }) {
                    settings.data.signatures[i] = saved
                } else {
                    settings.data.signatures.append(saved)
                }
            }
            .environment(\.theme, theme)
        }
    }
}

private struct SignatureEditor: View {
    @State var signature: Signature
    var onSave: (Signature) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var editor = RichTextController()
    @State private var mode = Mode.formatted
    @State private var htmlSource = ""
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var htmlError = false

    enum Mode { case formatted, html }

    private var initial: NSAttributedString? { signature.rich.flatMap(RichTextController.attributed(fromRTFD:)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Name, e.g. Work, Short, English", text: $signature.name)
                        .padding(12)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    Picker("Editor", selection: $mode) {
                        Text("Formatted").tag(Mode.formatted)
                        Text("HTML").tag(Mode.html)
                    }
                    .pickerStyle(.segmented)
                    if mode == .formatted {
                        RichTextEditor(controller: editor, initialText: signature.text, minHeight: 220, initialAttributed: initial)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        Text("Use the bar above the keyboard for bold, colours, size, alignment and pictures (a logo, for example).")
                            .font(.footnote).foregroundStyle(theme.secondaryText)
                    } else {
                        TextEditor(text: $htmlSource)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 220)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                            .environment(\.layoutDirection, .leftToRight)
                        Text("Paste or write HTML (for example a signature from Outlook or a website). Pictures must be embedded (data:) or added in the formatted editor; links to pictures on the internet are not loaded. Switch back to Formatted to see the result.")
                            .font(.footnote).foregroundStyle(theme.secondaryText)
                    }
                }
                .padding()
            }
            .background(theme.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if mode == .formatted && editor.isFocused {
                    VStack(spacing: 0) {
                        Divider()
                        FormattingBar(controller: editor, onPhoto: { showPhotos = true }, onAttach: { showPhotos = true }) { EmptyView() }
                    }
                }
            }
            .onChange(of: mode) { _, new in
                if new == .html {
                    htmlSource = editor.export(inlineImages: true).html
                } else if let attributed = RichTextController.attributed(fromHTML: htmlSource) {
                    DispatchQueue.main.async { editor.setAttributed(attributed) }
                } else {
                    htmlError = true
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 2, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                            editor.insertImage(image.scaledDown(maxDimension: 600), maxWidth: 220)
                        }
                    }
                    photoItems = []
                }
            }
            .alert("This HTML could not be read.", isPresented: $htmlError) { Button("OK", role: .cancel) {} }
            .navigationTitle(signature.name.isEmpty ? Text("New signature") : Text(verbatim: signature.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(editor.revision >= 0 && editor.isEmpty && htmlSource.trimmed.isEmpty)
                }
            }
        }
    }

    private func save() {
        if mode == .html, let attributed = RichTextController.attributed(fromHTML: htmlSource) {
            editor.setAttributed(attributed)
        }
        signature.text = editor.plainText.trimmed
        signature.rich = editor.hasImages || hasFormatting ? editor.rtfd : nil
        if signature.name.trimmed.isEmpty {
            signature.name = String(signature.text.components(separatedBy: "\n").first?.prefix(30) ?? "")
        }
        onSave(signature)
        dismiss()
    }

    /// Anything beyond plain text in the default style (bold, colour, size, another font…).
    private var hasFormatting: Bool {
        guard let s = editor.textView?.attributedText, s.length > 0 else { return false }
        let base = editor.baseAttributes
        var found = false
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { attrs, _, stop in
            let font = attrs[.font] as? UIFont
            let baseFont = base[.font] as? UIFont
            let color = attrs[.foregroundColor] as? UIColor
            if font?.fontName != baseFont?.fontName || font?.pointSize != baseFont?.pointSize
                || (color != nil && color != UIColor.label) || attrs[.backgroundColor] != nil
                || attrs[.underlineStyle] != nil || attrs[.strikethroughStyle] != nil || attrs[.link] != nil {
                found = true; stop.pointee = true
            }
        }
        return found
    }
}

// MARK: - Tags

struct TagSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: MailTag?

    var body: some View {
        List {
            Section {
                ForEach(settings.data.mailTags) { tag in
                    Button { editing = tag } label: {
                        HStack {
                            Circle().fill(tag.color).frame(width: 14, height: 14)
                            Text(verbatim: tag.name).foregroundStyle(theme.text)
                            Spacer()
                            Text(verbatim: tag.keyword).font(.caption.monospaced()).foregroundStyle(theme.secondaryText)
                        }
                    }
                }
                .onDelete { settings.data.mailTags.remove(atOffsets: $0) }
                .onMove { settings.data.mailTags.move(fromOffsets: $0, toOffset: $1) }
                Button { editing = MailTag(name: "", keyword: "", colorHex: MailTag.palette[settings.data.mailTags.count % MailTag.palette.count]) } label: {
                    Label("New tag", systemImage: "plus")
                }
            } footer: {
                Text("Tags are saved on the mail server, so other devices and mail programs see them too: IMAP keywords (the first five match Thunderbird), Gmail labels, Outlook categories. POP3 accounts keep tags only on this device.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Tags")
        .toolbar { EditButton() }
        .sheet(item: $editing) { tag in
            TagEditor(tag: tag) { saved in
                if let i = settings.data.mailTags.firstIndex(where: { $0.id == saved.id }) {
                    settings.data.mailTags[i] = saved
                } else {
                    settings.data.mailTags.append(saved)
                }
            }
            .environment(\.theme, theme)
        }
    }
}

private struct TagEditor: View {
    @State var tag: MailTag
    var onSave: (MailTag) -> Void
    @Environment(\.dismiss) private var dismiss
    private var isNew: Bool { tag.keyword.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Tag name", text: $tag.name) }
                Section("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(MailTag.palette, id: \.self) { hex in
                            Circle().fill(Color(hex: hex)).frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color.primary, lineWidth: tag.colorHex == hex ? 3 : 0))
                                .onTapGesture { tag.colorHex = hex }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle(isNew ? Text("New tag") : Text(verbatim: tag.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        // The server keyword stays the same after a rename, so mail already tagged keeps its tag.
                        if isNew { tag.keyword = MailTag.keyword(for: tag.name) }
                        onSave(tag)
                        dismiss()
                    }
                    .disabled(tag.name.trimmed.isEmpty)
                }
            }
        }
    }
}

extension MailTag {
    static let palette = ["#E03131", "#F08C00", "#FCC419", "#2F9E44", "#0CA678", "#1971C2",
                          "#4263EB", "#9C36B5", "#D6336C", "#868E96", "#5C940D", "#E8590C"]
}

// MARK: - Undo

struct UndoSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker("Undo send", selection: $s.data.sendDelay) {
                    Text("Off").tag(0)
                    ForEach([5, 10, 20, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            } footer: {
                Text("A sent message waits this long before it really goes out, with a countdown and an Undo button.")
            }
            .listRowBackground(theme.surface)
            Section {
                Picker("Undo delete, archive and move", selection: $s.data.undoSeconds) {
                    Text("Off").tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            } footer: {
                Text("The message disappears at once, but the server is only changed when the time is up.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Undo")
    }
}

// MARK: - Mail list and gestures

struct MailListSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    /// A combined mailbox at the top of the folder list (a folder joins Favourites from its menu, by holding or a right click).
    private func smart(_ key: String) -> Binding<Bool> {
        Binding(get: { !settings.data.sidebarHiddenSmart.contains(key) }, set: { on in
            settings.data.sidebarHiddenSmart.removeAll { $0 == key }
            if !on { settings.data.sidebarHiddenSmart.append(key) }
        })
    }

    var body: some View {
        @Bindable var s = settings
        Form {
            Section("Message list") {
                Picker("Unread mark", selection: $s.data.unreadMark) {
                    ForEach(UnreadMark.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show tags on each e-mail", isOn: $s.data.showTagsInList)
                Toggle("Show tags in the folder list", isOn: $s.data.showTagsInSidebar)
                Toggle("All Inboxes in Favourites", isOn: smart("allInboxes"))
                Toggle("Recent e-mails in Favourites", isOn: smart("recent"))
                Toggle("Flagged in Favourites", isOn: smart("flagged"))
                Picker("Preview", selection: $s.data.listPreviewLines) {
                    Text("None").tag(0)
                    Text("1 line").tag(1)
                    Text("2 lines").tag(2)
                    Text("3 lines").tag(3)
                }
            }
            .listRowBackground(theme.surface)

            Section {
                NavigationLink { RecentMailSettingsView() } label: { Label("Recent e-mails", systemImage: "clock") }
            } footer: {
                Text("One view with today's e-mails and the older ones that still need you: unread, flagged or tagged. You decide what belongs in it.")
            }
            .listRowBackground(theme.surface)

            if Platform.isMac {
                // No touch gestures on a Mac: only what happens after deleting.
                Section {
                    Picker("After deleting an e-mail", selection: $s.data.afterRemoval) {
                        ForEach(AfterRemoval.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("After deleting, archiving or moving, the previous or next e-mail opens instead of the list.")
                }
                .listRowBackground(theme.surface)
            } else {
            Section {
                Toggle("Swipe left/right for next and previous", isOn: $s.data.swipeBetweenMessages)
                if settings.data.swipeBetweenMessages {
                    Toggle("Reverse swipe direction", isOn: $s.data.reverseSwipe)
                }
                Toggle("Pull down far to go back to the list", isOn: $s.data.pullDownToClose)
                Picker("After deleting an e-mail", selection: $s.data.afterRemoval) {
                    ForEach(AfterRemoval.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Keep the tab bar while reading", isOn: $s.data.tabBarInMessage)
            } header: {
                Text("Gestures")
            } footer: {
                Text("Works in an open e-mail and in notes. Pull down at the top of the page until you feel a tap. While swiping between e-mails is on, a sideways swipe never closes the e-mail; use the back button. After deleting, archiving or moving, the previous or next e-mail opens instead of the list.")
            }
            .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle(Platform.isMac ? LocalizedStringKey("Mail list") : LocalizedStringKey("Mail list & gestures"))
    }
}
