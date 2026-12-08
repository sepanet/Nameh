import SwiftUI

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

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Work, Short, English", text: $signature.name)
                }
                Section("Signature") {
                    TextEditor(text: $signature.text)
                        .frame(minHeight: 160)
                        .environment(\.layoutDirection, signature.text.isRTL ? .rightToLeft : .leftToRight)
                }
            }
            .navigationTitle(signature.name.isEmpty ? Text("New signature") : Text(verbatim: signature.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if signature.name.trimmed.isEmpty {
                            signature.name = String(signature.text.trimmed.components(separatedBy: "\n").first?.prefix(30) ?? "")
                        }
                        onSave(signature)
                        dismiss()
                    }
                    .disabled(signature.text.trimmed.isEmpty)
                }
            }
        }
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

    var body: some View {
        @Bindable var s = settings
        Form {
            Section("Message list") {
                Picker("Unread mark", selection: $s.data.unreadMark) {
                    ForEach(UnreadMark.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show tags in the list", isOn: $s.data.showTagsInList)
                Picker("Preview", selection: $s.data.listPreviewLines) {
                    Text("None").tag(0)
                    Text("1 line").tag(1)
                    Text("2 lines").tag(2)
                    Text("3 lines").tag(3)
                }
            }
            .listRowBackground(theme.surface)

            Section {
                Toggle("Swipe left/right for next and previous", isOn: $s.data.swipeBetweenMessages)
                if settings.data.swipeBetweenMessages {
                    Toggle("Reverse swipe direction", isOn: $s.data.reverseSwipe)
                }
                Toggle("Pull down far to go back to the list", isOn: $s.data.pullDownToClose)
                Toggle("Keep the tab bar while reading", isOn: $s.data.tabBarInMessage)
            } header: {
                Text("Gestures")
            } footer: {
                Text("Works in an open e-mail and in notes. Pull down at the top of the page until you feel a tap.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Mail list & gestures")
    }
}
