import SwiftUI
import SwiftData
import QuickLook
import CryptoKit

// MARK: - Tasks, notes and reports

/// The "Tasks | Notes | Reports" switch.
struct TasksNotesPicker: View {
    @Binding var section: String
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        Picker("Section", selection: $section) {
            item("Tasks", "checklist").tag("tasks")
            item("Notes", "note.text").tag("notes")
            item("Reports", "chart.pie").tag("reports")
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 320)
    }

    /// A segment shows either an icon or a word, so "both" uses the word.
    @ViewBuilder
    private func item(_ title: LocalizedStringKey, _ icon: String) -> some View {
        if settings.data.detailStyle == .icons {
            Image(systemName: icon).accessibilityLabel(Text(title))
        } else {
            Text(title)
        }
    }
}

/// The section switch floating at the bottom, above the tab bar (like the e-mail button bar).
struct SectionSwitcherBar: View {
    @Binding var section: String
    @Environment(\.theme) private var theme

    var body: some View {
        TasksNotesPicker(section: $section)
            .padding(5)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(theme.separator.opacity(0.5), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
    }
}

extension View {
    /// Adds the floating Tasks | Notes | Reports switch at the bottom when the screen is part of that tab.
    func sectionSwitcher(_ section: Binding<String>?, hidden: Bool = false) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            // On a Mac the sections are in the sidebar.
            if let section, !hidden, !Platform.isMac { SectionSwitcherBar(section: section) }
        }
    }
}

/// AI settings in one sheet, opened from the ••• menus of Tasks, Notes and Reports.
struct AISettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            List {
                NavigationLink { AIProvidersView() } label: { Label("AI providers", systemImage: "sparkles") }
                NavigationLink { AIProfileView() } label: { Label("About me (for the AI)", systemImage: "person.text.rectangle") }
                NavigationLink { AIMemoryView() } label: { Label("AI memory & suggestions", systemImage: "brain") }
                NavigationLink { ReportSettingsView() } label: { Label("Reports", systemImage: "chart.bar.xaxis") }
            }
            .listRowBackground(theme.surface)
            .themedList(theme)
            .navigationTitle("AI settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - List

struct NotesScreen: View {
    var section: Binding<String>? = nil
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var search = ""
    @State private var searchActive = false
    /// The open note, as the path of the navigation: "back" empties it, so the list and the screen always agree.
    /// It starts with the note that was open when the module was left (the Mac shows one module at a time; More on
    /// iPhone too). Until 17.1 the note was opened again whenever the list appeared, which is also the moment of going
    /// back: the app then believed that a note was open, and tapping notes did nothing.
    @State private var path: [UUID] = NotesScreen.lastOpened.map { [$0] } ?? []
    @MainActor static var lastOpened: UUID?
    @State private var showTrash = false
    @State private var showAI = false
    @State private var showSettings = false
    @State private var folder = ""
    @State private var newFolderName = ""
    @State private var addingFolder = false
    @State private var renaming: String?
    @State private var properties: Note?
    @Environment(\.openWindow) private var openWindow
    /// The note clicked last in the list, and when (Mac: a second click right after it is a double click).
    @State private var clicked: (id: UUID, at: Date)?

    private var active: [Note] { notes.filter { $0.deletedAt == nil } }
    private var trashed: [Note] { notes.filter { $0.deletedAt != nil } }

    private var shown: [Note] {
        let q = search.trimmed.persianNormalized
        let inFolder = folder.isEmpty ? active : active.filter { $0.folder == folder }
        let list = q.isEmpty ? inFolder : inFolder.filter {
            $0.displayTitle.persianNormalized.localizedCaseInsensitiveContains(q) || $0.plainText.persianNormalized.localizedCaseInsensitiveContains(q)
        }
        return list.filter(\.pinned) + list.filter { !$0.pinned }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !settings.data.noteFolders.isEmpty || !active.isEmpty {
                    folderChips
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                ForEach(shown) { note in
                    Button { clicked = (note.id, .now); open(note) } label: { row(note) }
                        .listRowBackground(theme.surface)
                        .contextMenu {
                            if Platform.isMac {
                                Button { openInWindow(note) } label: { Label("Open in new window", systemImage: "arrow.up.forward.square") }
                            }
                            Button { note.pinned.toggle(); try? context.save() } label: {
                                Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                            }
                            folderMenu(note)
                            Button { properties = note } label: { Label("Properties", systemImage: "info.circle") }
                            Button(role: .destructive) { withAnimation { note.deletedAt = .now }; try? context.save() } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { withAnimation { note.deletedAt = .now }; try? context.save() } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button { note.pinned.toggle(); try? context.save() } label: {
                                Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                            }
                            .tint(.orange)
                        }
                }
            }
            .themedList(theme)
            .background {
                // The first click already opens the note here; the second one moves it to a window of its own.
                if Platform.isMac {
                    WindowDoubleClick {
                        guard let last = clicked, last.at.timeIntervalSinceNow > -1.2, let note = stored(last.id) else { return }
                        clicked = nil
                        openInWindow(note)
                    }
                }
            }
            .overlay {
                if active.isEmpty {
                    ContentUnavailableView {
                        Label("No notes yet", systemImage: "note.text")
                    } description: {
                        Text("Write, dictate in Persian or any language, format, translate and let the AI help.")
                    } actions: {
                        Button("New note") { newNote() }.buttonStyle(.borderedProminent)
                    }
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchableWithCancel(text: $search, isPresented: $searchActive, prompt: Text("Search notes"))
            .navigationTitle(folder.isEmpty ? String(app: "Notes") : folder)
            .navigationBarTitleDisplayMode(.inline)
            .sectionSwitcher(section)
            .onAppCommand(pending: [.newNote]) { if $0 == .newNote { newNote() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showTrash = true } label: {
                        Label("Deleted", systemImage: trashed.isEmpty ? "trash" : "trash.fill").labelStyle(.detail)
                    }
                    .accessibilityLabel(Text("Recently deleted"))
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { newNote() } label: { Image(systemName: "plus") }
                        .accessibilityLabel(Text("New note"))
                    Menu {
                        Button { addingFolder = true } label: { Label("New folder", systemImage: "folder.badge.plus") }
                        Button { showTrash = true } label: {
                            Label(trashed.isEmpty ? "Recently deleted" : "Recently deleted (\(trashed.count))", systemImage: "trash")
                        }
                        Divider()
                        Button { showSettings = true } label: { Label("Notes settings", systemImage: "gearshape") }
                        Button { showAI = true } label: { Label("AI settings", systemImage: "sparkles") }
                        ModuleHelpButton(module: .notes)
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel(Text("More"))
                }
            }
            .sheet(isPresented: $showAI) { AISettingsSheet().environment(\.theme, theme).environment(settings) }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    NoteSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
                }
                .environment(\.theme, theme).environment(settings)
            }
            .sheet(item: $properties) { note in
                NotePropertiesView(note: note, onClose: { properties = nil }).environment(\.theme, theme).environment(settings)
            }
            .alert("New folder", isPresented: $addingFolder) {
                TextField("Name", text: $newFolderName)
                Button("Add") { addFolder() }
                Button("Cancel", role: .cancel) { newFolderName = "" }
            }
            .alert("Rename folder", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newFolderName)
                Button("Save") { renameFolder() }
                Button("Cancel", role: .cancel) { renaming = nil; newFolderName = "" }
            }
            .sheet(isPresented: $showTrash) {
                NotesTrashView(notes: trashed)
                    .environment(\.theme, theme)
            }
            .onAppear(perform: purgeTrash)
            .navigationDestination(for: UUID.self) { id in
                if let note = stored(id) {
                    NoteEditorView(note: note,
                                   neighbor: { step in neighbor(of: note, step: step) },
                                   onNavigate: { open($0) },
                                   onClose: { path = [] },
                                   onOpenWindow: { openInWindow(note) })
                        .id(id)
                } else {
                    // Deleted in the meantime (here or on another device).
                    Color.clear.onAppear { path = [] }
                }
            }
            .onChange(of: NotificationRouter.shared.noteID, initial: true) { _, id in
                // A link to a note (from a report entry) opens it.
                guard let id else { return }
                NotificationRouter.shared.noteID = nil
                if let note = stored(id), note.deletedAt == nil { open(note) }
            }
            .onChange(of: path) { old, new in
                Self.lastOpened = new.last
                // A note left empty is not kept.
                guard let id = old.last, id != new.last, let left = stored(id) else { return }
                if !left.locked, left.plainText.trimmed.isEmpty, left.title.trimmed.isEmpty, left.content == nil, !NoteWindow.open.contains(id) {
                    context.delete(left)
                    try? context.save()
                }
            }
            #if NAMEH_DEMO
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.openNote)) { n in
                guard let row = n.userInfo?["row"] as? Int else { return }
                if row < 0 { path = [] } else if let note = shown.dropFirst(row).first { open(note) }
            }
            .onChange(of: path, initial: true) { _, new in print("DEMO notes: \(new.isEmpty ? "list" : "note open")") }
            #endif
        }
    }

    private func open(_ note: Note) { path = [note.id] }

    /// Mac: a window of its own; the main window shows the list again.
    private func openInWindow(_ note: Note) {
        NoteWindow.open.insert(note.id)
        openWindow(id: NoteWindow.sceneID, value: note.id)
        path = []
    }

    /// The note with this id; asked from the store too, because the list hears of a new note a moment later.
    private func stored(_ id: UUID) -> Note? {
        if let note = notes.first(where: { $0.id == id }) { return note.isLive ? note : nil }
        return try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first
    }

    private func row(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if note.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange) }
                if note.locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(theme.secondaryText) }
                BidiText(note.displayTitle.isEmpty ? (note.locked ? String(app: "Locked note") : String(app: "New note")) : note.displayTitle)
                    .appFont(.headline)
                    .lineLimit(1)
                Text(settings.listDate(note.updatedAt))
                    .font(.system(size: 10)).foregroundStyle(theme.secondaryText.opacity(0.8))
                Spacer(minLength: 0)
                if folder.isEmpty && !note.folder.isEmpty {
                    Label(note.folder, systemImage: "folder").font(.caption2).foregroundStyle(theme.accent).lineLimit(1)
                }
            }
            let body = note.previewText
            if note.locked {
                Text("Locked").appFont(.subheadline).foregroundStyle(theme.secondaryText)
            } else if !body.isEmpty {
                BidiText(body).appFont(.subheadline).foregroundStyle(theme.secondaryText).lineLimit(2)
            }
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 4)
    }

    private var folderChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                folderChip(String(app: "All"), icon: "tray", value: "", count: active.count)
                ForEach(settings.data.noteFolders, id: \.self) { f in
                    folderChip(f, icon: "folder", value: f, count: active.filter { $0.folder == f }.count)
                        .contextMenu {
                            Button { newFolderName = f; renaming = f } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { deleteFolder(f) } label: { Label("Delete folder", systemImage: "trash") }
                        }
                }
                Button { addingFolder = true } label: { Image(systemName: "folder.badge.plus").padding(8) }
                    .accessibilityLabel(Text("New folder"))
            }
            .padding(.horizontal, 16)
        }
    }

    private func folderChip(_ title: String, icon: String, value: String, count: Int) -> some View {
        let selected = folder == value
        return Button { withAnimation { folder = value } } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(verbatim: title)
                if count > 0 { Text(count, format: .number).foregroundStyle(selected ? .white.opacity(0.8) : theme.secondaryText) }
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? .white : theme.text)
            .background(selected ? theme.accent : theme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func folderMenu(_ note: Note) -> some View {
        if !settings.data.noteFolders.isEmpty {
            Menu {
                ForEach(settings.data.noteFolders, id: \.self) { f in
                    Button { note.folder = f; try? context.save() } label: {
                        if note.folder == f { Label(f, systemImage: "checkmark") } else { Text(verbatim: f) }
                    }
                }
                Button("No folder") { note.folder = ""; try? context.save() }
            } label: { Label("Move to folder", systemImage: "folder") }
        }
    }

    private func addFolder() {
        let name = newFolderName.trimmed
        newFolderName = ""
        guard !name.isEmpty else { return }
        if !settings.data.noteFolders.contains(name) { settings.data.noteFolders.append(name) }
        folder = name
    }

    private func renameFolder() {
        guard let old = renaming else { return }
        let name = newFolderName.trimmed
        renaming = nil
        newFolderName = ""
        guard !name.isEmpty, name != old else { return }
        if let i = settings.data.noteFolders.firstIndex(of: old) { settings.data.noteFolders[i] = name }
        for n in notes where n.folder == old { n.folder = name }
        try? context.save()
        if folder == old { folder = name }
    }

    /// Deleting a folder keeps its notes; they just have no folder any more.
    private func deleteFolder(_ name: String) {
        settings.data.noteFolders.removeAll { $0 == name }
        for n in notes where n.folder == name { n.folder = "" }
        try? context.save()
        if folder == name { folder = "" }
    }

    private func newNote() {
        let note = Note()
        note.folder = folder
        context.insert(note)
        try? context.save()
        open(note)
    }

    /// Notes deleted longer ago than the chosen number of days are removed for good.
    private func purgeTrash() {
        let limit = Calendar.current.date(byAdding: .day, value: -max(1, settings.data.noteTrashDays), to: .now) ?? .now
        var changed = false
        for note in trashed where (note.deletedAt ?? .now) < limit {
            context.delete(note)
            changed = true
        }
        if changed { try? context.save() }
    }

    private func neighbor(of note: Note, step: Int) -> Note? {
        let list = shown
        guard let i = list.firstIndex(where: { $0.id == note.id }), list.indices.contains(i + step) else { return nil }
        return list[i + step]
    }
}

// MARK: - Editor

struct NoteEditorView: View {
    @Bindable var note: Note
    var neighbor: (Int) -> Note? = { _ in nil }
    var onNavigate: (Note) -> Void = { _ in }
    var onClose: () -> Void = {}
    /// Mac: opens this note in a window of its own.
    var onOpenWindow: (() -> Void)?
    /// Already in a window of its own.
    var inWindow = false

    @Environment(\.modelContext) private var context
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var editor = RichTextController()
    @State private var saveTask: Task<Void, Never>?
    /// When this editor last saved the note: a later change came from another device.
    @State private var lastSavedAt: Date?
    /// Typed here and not saved yet.
    @State private var dirty = false

    /// Where the cursor was in each note when it was left, so a note opens again where the writing was.
    @MainActor static var positions: [UUID: (location: Int, editing: Bool)] = [:]

    /// The title in the note's own font, a size larger.
    private var titleFont: Font {
        let s = editor.style
        let size = CGFloat(s.size) * 1.3
        return Font(ComposeFont.withPersian(s.font.font(size: size, traits: .traitBold), s.persianFont))
    }
    @State private var aiBusy = false
    @State private var errorText: String?
    @State private var undoSnapshot: NSAttributedString?
    @State private var askingAI = false
    @State private var aiPrompt = ""
    @State private var translation: String?
    @State private var translating = false
    @State private var appleRequest: AppleTranslationRequest?
    @State private var confirmDelete = false
    @State private var showProperties = false
    @State private var files = FileRequest()
    @State private var showStyle = false
    /// The template being changed, and whether the note was being written in then.
    @State private var editingTemplate: NoteTemplate?
    @State private var writingBefore = false
    /// Locked notes: open (decrypted) in this editor, the text as last saved, and the key to save with.
    @State private var unlocked: Bool
    @State private var loaded: LoadedText
    @State private var savedText: String?
    @State private var savedData: Data?
    @State private var lockProblem: String?
    /// The note was locked with the old notes password (before 16.0), which is asked for once.
    @State private var needsOldPassword = false
    @State private var authenticating = false
    @Environment(\.scenePhase) private var scenePhase

    struct LoadedText {
        var text: String
        var attributed: NSAttributedString?
    }

    init(note: Note, neighbor: @escaping (Int) -> Note? = { _ in nil }, onNavigate: @escaping (Note) -> Void = { _ in },
         onClose: @escaping () -> Void = {}, onOpenWindow: (() -> Void)? = nil, inWindow: Bool = false) {
        _note = Bindable(note)
        self.neighbor = neighbor
        self.onNavigate = onNavigate
        self.onClose = onClose
        self.onOpenWindow = onOpenWindow
        self.inWindow = inWindow
        let controller = RichTextController()
        controller.use(note.effectiveStyle)
        controller.savedStyle = note.savedStyle
        _editor = State(initialValue: controller)
        _unlocked = State(initialValue: !note.locked)
        _loaded = State(initialValue: note.locked ? LoadedText(text: "", attributed: nil) : LoadedText(text: note.plainText, attributed: note.attributed))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PullToCloseMarker(space: "noteScroll", enabled: settings.data.pullDownToClose && !Platform.isMac) { save(); onClose() }
                TextField("Title", text: $note.title, axis: .vertical)
                    .font(titleFont)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .environment(\.layoutDirection, note.title.isEmpty ? layoutDirection : (note.title.isRTL ? .rightToLeft : .leftToRight))
                    .onChange(of: note.title) { scheduleSave() }
                    .dictation($note.title)
                Text(settings.format(note.updatedAt))
                    .font(.caption2).foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 16).padding(.top, 2)
                if unlocked && (aiBusy || translating) {
                    HStack(spacing: 8) { ProgressView(); Text(aiBusy ? "Writing…" : "Translating…").foregroundStyle(theme.secondaryText) }
                        .padding(16)
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange).padding(16)
                }
                if unlocked && (Dictation.shared.isRecording || Dictation.shared.isTranscribing) {
                    // What is said is written into the note itself while speaking.
                    HStack(alignment: .center, spacing: 8) {
                        if Dictation.shared.isRecording { DictationLevelBar() } else { ProgressView() }
                        Text(Dictation.shared.isRecording ? "Listening…" : "Writing…").font(.callout)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16).padding(.top, 8)
                }
                if unlocked, let translation { translationCard(translation) }
                if unlocked {
                    RichTextEditor(controller: editor, initialText: loaded.text, minHeight: 420, initialAttributed: loaded.attributed)
                } else {
                    // Nothing of the text is shown or kept while the note is locked.
                    LockedNoteView(problem: lockProblem, needsOldPassword: needsOldPassword, working: authenticating,
                                   onOpen: { openLocked() },
                                   onOldPassword: { password in
                                       guard NoteLock.shared.unlock(password) else { return false }
                                       needsOldPassword = false
                                       openLocked(authenticated: true)
                                       return true
                                   })
                }
            }
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: "noteScroll")
        .scrollDismissesKeyboard(.interactively)
        .pageSwipe(enabled: settings.data.swipeBetweenMessages && !editor.isFocused && !Platform.isMac, reverse: settings.data.reverseSwipe,
                   rtl: layoutDirection == .rightToLeft) { forward in
            if let n = neighbor(forward ? 1 : -1) { save(); onNavigate(n) }
        }
        .background(theme.readingBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                if !unlocked {
                    EmptyView()
                } else if editor.isFocused || showsBars {
                    NoteTemplateBar(controller: editor) { template in
                        writingBefore = true
                        editingTemplate = template
                    }
                    FormattingBar(controller: editor, onPhoto: { files.ask(.pictures) }, onAttach: { files.ask(.files) }) {
                        if settings.data.aiInNotes { aiMenu }
                        if settings.data.dictationEnabled { DictationLiveButton(size: 18, editor: editor) }
                    }
                } else {
                    bottomBar
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let undoSnapshot {
                    Button { editor.restore(undoSnapshot); self.undoSnapshot = nil } label: { Image(systemName: "arrow.uturn.backward") }
                        .accessibilityLabel(Text("Undo"))
                }
                if Platform.isMac, !inWindow, let onOpenWindow {
                    Button { save(); onOpenWindow() } label: { Image(systemName: "arrow.up.forward.square") }
                        .help(Text("Open in new window"))
                        .accessibilityLabel(Text("Open in new window"))
                }
                Menu {
                    Button { note.pinned.toggle(); save() } label: {
                        Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                    }
                    if unlocked {
                        ShareLink(item: editor.plainText.isEmpty ? note.plainText : editor.plainText) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Button { UIPasteboard.general.string = editor.plainText } label: { Label("Copy text", systemImage: "doc.on.doc") }
                    }
                    if !settings.data.noteFolders.isEmpty {
                        Menu {
                            ForEach(settings.data.noteFolders, id: \.self) { f in
                                Button { note.folder = f; save() } label: {
                                    if note.folder == f { Label(f, systemImage: "checkmark") } else { Text(verbatim: f) }
                                }
                            }
                            Button("No folder") { note.folder = ""; save() }
                        } label: { Label("Move to folder", systemImage: "folder") }
                    }
                    Button { showProperties = true } label: { Label("Properties", systemImage: "info.circle") }
                    if unlocked {
                        Button { showStyle = true } label: { Label("Note style", systemImage: "textformat") }
                        if note.locked {
                            Button { removeLock() } label: { Label("Remove lock", systemImage: "lock.open") }
                        } else {
                            Button { lockTapped() } label: { Label("Lock note", systemImage: "lock") }
                        }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete note", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $showProperties) {
            NotePropertiesView(note: note, onClose: { showProperties = false }).environment(\.theme, theme).environment(settings)
        }
        #if NAMEH_DEMO
        .onReceive(NotificationCenter.default.publisher(for: DemoRun.editTemplate)) { n in
            editingTemplate = n.object as? NoteTemplate
        }
        .onReceive(NotificationCenter.default.publisher(for: DemoRun.askFiles)) { n in
            files.ask(n.object as? String == "files" ? .files : .pictures)
        }
        #endif
        .sheet(item: $editingTemplate, onDismiss: {
            // Back to writing where the cursor was.
            if writingBefore { writingBefore = false; editor.updateState(); editor.textView?.becomeFirstResponder() }
        }) { template in
            NoteTemplateEditor(template: template, onClose: { editingTemplate = nil }).environment(\.theme, theme).environment(settings)
        }
        .sheet(isPresented: $showStyle) {
            NoteStyleSheet(style: editor.style, custom: note.hasOwnStyle) { style, custom in
                note.setStyle(style, custom: custom)
                editor.restyle(to: style, from: editor.style)
                save()
            } onClose: { showStyle = false }
            .environment(\.theme, theme)
        }
        .onDisappear {
            // Leaving a locked note locks it again: coming back asks for Face ID, Touch ID or the device code.
            if note.locked && unlocked { save(); relock() }
        }
        .onChange(of: scenePhase) { old, phase in
            if phase == .background, note.locked, unlocked {
                save()
                relock()
            } else if phase == .active, old == .background, note.locked, !unlocked {
                openLocked()
            }
        }
        .onChange(of: note.locked) { _, locked in
            // Locked or unlocked on another device meanwhile.
            if locked, unlocked { relock() }
            if !locked, !unlocked {
                loaded = LoadedText(text: note.plainText, attributed: note.attributed)
                lockProblem = nil
                unlocked = true
            }
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                save()
                note.deletedAt = .now
                try? context.save()
                onClose()
            }
        } message: {
            Text("It goes to Recently deleted and can be restored there.")
        }
        .alert("Ask the AI", isPresented: $askingAI) {
            TextField("e.g. Make a shopping list from this", text: $aiPrompt)
            Button("Write") { runAI(aiPrompt); aiPrompt = "" }
            Button("Cancel", role: .cancel) { aiPrompt = "" }
        } message: {
            Text("The AI uses your note and your request together.")
        }
        .appleTranslation($appleRequest) { result in
            translating = false
            switch result {
            case .success(let text): translation = text
            case .failure(let error): errorText = error.localizedDescription
            }
        }
        .onChange(of: editor.revision) { if editor.hasUserChanges { dirty = true; scheduleSave() } }
        .modifier(FilePicking(request: $files) { add($0) })
        // Dropped beside the text: at the end of the note. On the text itself: exactly there (see `RichTextEditor`).
        .onDrop(of: DroppedFiles.types, isTargeted: nil) { providers in
            guard unlocked, DroppedFiles.hasFiles(providers), let tv = editor.textView else { return false }
            editor.drop(providers, at: tv.textStorage.length)
            return true
        }
        .quickLookPreview(Binding(get: { editor.openedFile }, set: { editor.openedFile = $0 }))
        .onAppear { editor.onTooLarge = { tooLarge($0) } }
        .onDisappear { save(); SpeechReader.shared.stop() }
        .onAppear {
            lastSavedAt = note.updatedAt
            CloudSync.shared.catchUp()
        }
        // Back in a note: the cursor and the page are where the writing was.
        .task(id: unlocked) {
            guard unlocked, let place = Self.positions[note.id] else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard let tv = editor.textView else { return }
            let location = min(place.location, tv.textStorage.length)
            tv.selectedRange = NSRange(location: location, length: 0)
            if place.editing { tv.becomeFirstResponder() }
            RichTextController.reveal(tv)
        }
        // Changed on another device while open here (and nothing typed here meanwhile): the new text is shown.
        .onChange(of: note.updatedAt) { _, new in
            guard unlocked, !dirty, new != lastSavedAt, let tv = editor.textView else { return }
            lastSavedAt = new
            let at = tv.selectedRange.location
            if note.locked {
                // Written in another window (or on another device) while it is open here.
                guard let content = note.content, case .opened(let text, let rtfd) = NoteLock.shared.open(content) else { return }
                savedText = text
                savedData = rtfd
                if let attributed = rtfd.flatMap(RichTextController.attributed(fromRTFD:)), attributed.length > 0 {
                    editor.setAttributed(attributed)
                } else {
                    editor.setText(text)
                }
            } else if let attributed = note.attributed, attributed.length > 0 {
                editor.setAttributed(attributed)
            } else {
                editor.setText(note.plainText)
            }
            editor.markLoaded()
            tv.selectedRange = NSRange(location: min(at, tv.textStorage.length), length: 0)
        }
    }

    // MARK: Bars

    /// The formatting bars stay under the sheet of a template, which is opened from them.
    private var showsBars: Bool { editingTemplate != nil }

    private var bottomBar: some View {
        HStack(spacing: 22) {
            Button {
                SpeechReader.shared.toggle(editor.plainText)
            } label: {
                Label(SpeechReader.shared.isActive ? "Stop" : "Listen", systemImage: SpeechReader.shared.isActive ? "stop.circle" : "speaker.wave.2")
            }
            .accessibilityLabel(Text("Read aloud"))
            Menu {
                ForEach(translationLanguages, id: \.self) { code in
                    Button(settings.languageName(code)) { translate(to: code) }
                }
            } label: {
                Label("Translate", systemImage: "translate")
            } primaryAction: {
                translate(to: settings.data.translationTarget)
            }
            .accessibilityLabel(Text("Translate"))
            if settings.data.aiInNotes { aiMenu }
            if settings.data.dictationEnabled { DictationLiveButton(size: 21, editor: editor) }
            Spacer()
            Button { editor.textView?.becomeFirstResponder() } label: { Label("Format", systemImage: "textformat") }
                .accessibilityLabel(Text("Formatting"))
        }
        .labelStyle(.detailStacked)
        .font(.system(size: 20))
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var aiMenu: some View {
        Menu {
            Button { askingAI = true } label: { Label("Ask the AI…", systemImage: "wand.and.stars") }
            Divider()
            Button { runAI("Continue writing this naturally, in the same language and style. Return the whole text including the continuation.") } label: {
                Label("Continue writing", systemImage: "text.append")
            }
            Button { runAI("Improve clarity and flow without changing the meaning.") } label: { Label("Improve writing", systemImage: "text.badge.checkmark") }
            Button { runAI("Fix spelling, grammar and punctuation only.") } label: { Label("Fix spelling & grammar", systemImage: "checkmark.seal") }
            Button { runAI("Make it shorter and clearer.") } label: { Label("Shorter", systemImage: "arrow.down.right.and.arrow.up.left") }
            Button { runAI("Make it longer and more detailed, without inventing facts.") } label: {
                Label("Longer", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            Button { runAI("Turn it into a clear bulleted list with '• ' at the start of each item.") } label: { Label("Make a list", systemImage: "list.bullet") }
            Button { runAI("Put a short summary (2–4 lines) at the top, then a blank line, then the original text unchanged.") } label: {
                Label("Add a summary", systemImage: "text.badge.star")
            }
        } label: {
            Label("AI", systemImage: "sparkles")
        }
        .accessibilityLabel(Text("AI"))
        .disabled(aiBusy)
    }

    private func translationCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Translation", systemImage: "translate").font(.caption.weight(.bold)).textCase(.uppercase)
                Spacer()
                Button { translation = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel(Text("Close"))
            }
            .foregroundStyle(theme.accent)
            BidiText(text).appFont(.callout).textSelection(.enabled)
            HStack {
                Button("Replace note") {
                    undoSnapshot = editor.snapshot()
                    editor.setTextKeepingAttachments(text)
                    translation = nil
                }
                Button("Add below") {
                    undoSnapshot = editor.snapshot()
                    editor.textView?.selectedRange = NSRange(location: (editor.plainText as NSString).length, length: 0)
                    editor.insertAtCursor("\n\n" + text)
                    translation = nil
                }
                Button { SpeechReader.shared.toggle(text) } label: { Image(systemName: "speaker.wave.2") }
            }
            .buttonStyle(.bordered)
            .font(.footnote)
        }
        .padding(14)
        .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: Actions

    private func add(_ files: [DroppedFiles.File]) {
        let left = editor.insert(files)
        if !left.isEmpty { tooLarge(left) }
    }

    private func tooLarge(_ names: [String]) {
        errorText = String(app: "Larger than 20 MB, not added: \(names.joined(separator: ", "))")
    }

    private func scheduleSave() {
        saveTask?.cancel()
        // A note with large files is written less often.
        let wait = (note.content?.count ?? 0) > 3_000_000 ? 3_000 : 800
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func save() {
        dirty = false
        if let tv = editor.textView, unlocked {
            Self.positions[note.id] = (tv.selectedRange.location, tv.isFirstResponder)
        }
        guard !note.isDeleted, unlocked, editor.textView != nil, editor.hasUserChanges else {
            try? context.save()
            return
        }
        let text = editor.plainText
        let data = editor.rtfd
        if note.locked {
            guard text != savedText || data != savedData else { try? context.save(); return }
            guard let sealed = NoteLock.sealForDevice(text: text, rtfd: data) else { return }
            note.content = sealed
            note.plainText = ""
            savedText = text
            savedData = data
        } else {
            guard text != note.plainText || data != note.content else { try? context.save(); return }
            note.plainText = text
            note.content = data
        }
        note.setStyle(editor.style, custom: note.hasOwnStyle || editor.styleChangedHere)
        note.updatedAt = .now
        lastSavedAt = note.updatedAt
        try? context.save()
    }

    // MARK: Lock

    private func lockTapped() { lockNow() }

    /// Seals the note's text; only the title stays readable. The note is shown locked at once.
    private func lockNow() {
        let text = editor.plainText
        let data = editor.rtfd
        guard let sealed = NoteLock.sealForDevice(text: text, rtfd: data) else {
            errorText = String(app: "The note could not be locked.")
            return
        }
        note.setStyle(editor.style, custom: note.hasOwnStyle)
        note.content = sealed
        note.plainText = ""
        note.locked = true
        note.updatedAt = .now
        try? context.save()
        relock()
    }

    /// Hides the text again and forgets it.
    private func relock() {
        unlocked = false
        editor.removeOpenedFiles()
        loaded = LoadedText(text: "", attributed: nil)
        savedText = nil
        savedData = nil
        translation = nil
        lockProblem = nil
    }

    private func removeLock() {
        note.locked = false
        note.plainText = editor.plainText
        note.content = editor.rtfd
        note.setStyle(editor.style, custom: note.hasOwnStyle)
        note.updatedAt = .now
        try? context.save()
    }

    /// Opens a locked note after Face ID, Touch ID or the device code.
    private func openLocked(authenticated: Bool = false) {
        guard !unlocked, !authenticating else { return }
        authenticating = true
        Task {
            defer { authenticating = false }
            if !authenticated, note.content != nil {
                guard await NoteLock.shared.authenticate() else { return }
            }
            guard let content = note.content else {
                loaded = LoadedText(text: "", attributed: nil)
                savedText = ""
                unlocked = true
                return
            }
            switch NoteLock.shared.open(content) {
            case .opened(let text, let rtfd):
                loaded = LoadedText(text: text, attributed: rtfd.flatMap(RichTextController.attributed(fromRTFD:)))
                savedText = text
                savedData = rtfd
                lockProblem = nil
                needsOldPassword = false
                unlocked = true
                // Sealed with the old notes password: from now on the device lock opens it (and all others).
                if !NoteLock.isDeviceSealed(content) { NoteLock.shared.moveToDeviceLock(context: context) }
            case .needsPassword:
                needsOldPassword = true
            case .missingKey:
                lockProblem = String(app: "This note was locked on another device. Turn on iCloud Keychain on both devices (system Settings › your name › iCloud › Passwords) to open it here too.")
            case .damaged:
                lockProblem = String(app: "This note could not be opened.")
            }
        }
    }

    private func runAI(_ instruction: String) {
        let text = editor.plainText
        aiBusy = true
        errorText = nil
        Task {
            do {
                let result: String
                if text.trimmed.isEmpty {
                    result = try await AIService.shared.ask(instruction, system: """
                    You write notes for the user. Answer with the note text only, no preface.
                    Write in the language of the request. For Persian use correct ی/ک, zero-width non-joiners and Persian punctuation.
                    """, maxTokens: 3000)
                } else {
                    result = try await AIService.shared.rewrite(text, instruction: instruction + " (This is a personal note, not an e-mail.)")
                }
                undoSnapshot = editor.snapshot()
                editor.setTextKeepingAttachments(result)
                if note.title.trimmed.isEmpty, let first = result.trimmed.components(separatedBy: "\n").first, text.trimmed.isEmpty {
                    note.title = String(first.prefix(60))
                }
                save()
            } catch {
                errorText = error.localizedDescription
            }
            aiBusy = false
        }
    }

    private func translate(to target: String) {
        let text = editor.plainText
        guard !text.trimmed.isEmpty else { return }
        errorText = nil
        translating = true
        let translator = TranslationService.shared.defaultTranslator
        if translator?.kind == .apple {
            appleRequest = AppleTranslationRequest(text: text, target: target)
            return
        }
        Task {
            do { translation = try await TranslationService.shared.translate(text, to: target, using: translator) }
            catch { errorText = error.localizedDescription }
            translating = false
        }
    }
}


// MARK: - Recently deleted

struct NotesTrashView: View {
    let notes: [Note]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var confirmEmpty = false

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            List {
                Section {
                    Picker("Delete for good after", selection: $s.data.noteTrashDays) {
                        ForEach([7, 15, 30, 60], id: \.self) { Text("\($0) days").tag($0) }
                    }
                }
                .listRowBackground(theme.surface)
                Section {
                    if notes.isEmpty {
                        Text("Nothing here.").foregroundStyle(theme.secondaryText)
                    }
                    ForEach(notes.sorted { ($0.deletedAt ?? .now) > ($1.deletedAt ?? .now) }) { note in
                        VStack(alignment: .leading, spacing: 3) {
                            BidiText(note.displayTitle.isEmpty ? String(app: "New note") : note.displayTitle)
                                .appFont(.headline).lineLimit(1)
                            Text(daysLeft(note)).font(.caption).foregroundStyle(theme.secondaryText)
                        }
                        .swipeActions(edge: .leading) {
                            Button { restore(note) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                                .tint(.green)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { context.delete(note); try? context.save() } label: {
                                Label("Delete for good", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button { restore(note) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                            Button(role: .destructive) { context.delete(note); try? context.save() } label: {
                                Label("Delete for good", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("Swipe right to restore, left to delete for good.")
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Recently deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Empty", role: .destructive) { confirmEmpty = true }.disabled(notes.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete all these notes for good?", isPresented: $confirmEmpty, titleVisibility: .visible) {
                Button("Delete for good", role: .destructive) {
                    for note in notes { context.delete(note) }
                    try? context.save()
                }
            }
        }
    }

    private func restore(_ note: Note) {
        withAnimation { note.deletedAt = nil }
        try? context.save()
    }

    private func daysLeft(_ note: Note) -> String {
        let end = Calendar.current.date(byAdding: .day, value: settings.data.noteTrashDays, to: note.deletedAt ?? .now) ?? .now
        let days = max(0, Calendar.current.dateComponents([.day], from: .now, to: end).day ?? 0)
        return String(app: "Deleted for good in \(days) days")
    }
}

/// Details of a note: folder, when it was created and last edited, size.
struct NotePropertiesView: View {
    @Bindable var note: Note
    var onClose: () -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var closer = SheetCloser()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Title", value: note.displayTitle.isEmpty ? String(app: "New note") : note.displayTitle)
                    Picker("Folder", selection: $note.folder) {
                        Text("No folder").tag("")
                        ForEach(settings.data.noteFolders, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    Toggle("Pinned", isOn: $note.pinned)
                }
                .listRowBackground(theme.surface)
                Section {
                    LabeledContent("Created", value: settings.format(note.createdAt, date: .complete, time: .shortened))
                    LabeledContent("Last edited", value: settings.format(note.updatedAt, date: .complete, time: .shortened))
                }
                .listRowBackground(theme.surface)
                Section {
                    let words = note.plainText.split { $0.isWhitespace || $0.isNewline }.count
                    LabeledContent("Words", value: words.formatted(.number.locale(settings.locale)))
                    LabeledContent("Characters", value: note.plainText.count.formatted(.number.locale(settings.locale)))
                    if let size = note.content?.count {
                        LabeledContent("Size", value: SettingsStore.shared.sizeText(Int(size)))
                    }
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .background(SheetCloserAnchor(closer: closer))
            .navigationTitle("Properties")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { closer.close(onClose) } } }
        }
    }
}
