import SwiftUI
import SwiftData
import PhotosUI

// MARK: - Tasks and notes share one tab

struct TasksAndNotesScreen: View {
    @AppStorage("tasksTab.section") private var section = "tasks"

    var body: some View {
        Group {
            if section == "notes" {
                NotesScreen(section: $section)
            } else if section == "reports" {
                ReportsScreen(section: $section)
            } else {
                TasksScreen(section: $section)
            }
        }
        // A link to a task (notification, assistant) shows the task list.
        .onChange(of: NotificationRouter.shared.taskID, initial: true) { _, id in if id != nil { section = "tasks" } }
        .onChange(of: NotificationRouter.shared.openSuggestions, initial: true) { _, on in
            guard on else { return }
            section = "tasks"
            NotificationRouter.shared.openSuggestions = false
        }
    }
}

/// The "Tasks | Notes" switch at the top of the tab.
struct TasksNotesPicker: View {
    @Binding var section: String

    var body: some View {
        Picker("Section", selection: $section) {
            Text("Tasks").tag("tasks")
            Text("Notes").tag("notes")
            Text("Reports").tag("reports")
        }
        .pickerStyle(.segmented)
        .frame(width: 270)
    }
}

// MARK: - List

struct NotesScreen: View {
    @Binding var section: String
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var search = ""
    @State private var opened: Note?
    @State private var showTrash = false

    private var active: [Note] { notes.filter { $0.deletedAt == nil } }
    private var trashed: [Note] { notes.filter { $0.deletedAt != nil } }

    private var shown: [Note] {
        let q = search.trimmed.persianNormalized
        let list = q.isEmpty ? active : active.filter {
            $0.displayTitle.persianNormalized.localizedCaseInsensitiveContains(q) || $0.plainText.persianNormalized.localizedCaseInsensitiveContains(q)
        }
        return list.filter(\.pinned) + list.filter { !$0.pinned }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(shown) { note in
                    Button { opened = note } label: { row(note) }
                        .listRowBackground(theme.surface)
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
            .searchable(text: $search, prompt: Text("Search notes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { TasksNotesPicker(section: $section) }
                ToolbarItem(placement: .primaryAction) {
                    Button { newNote() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel(Text("New note"))
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { showTrash = true } label: {
                        Image(systemName: trashed.isEmpty ? "trash" : "trash.fill")
                    }
                    .accessibilityLabel(Text("Recently deleted"))
                }
            }
            .sheet(isPresented: $showTrash) {
                NotesTrashView(notes: trashed)
                    .environment(\.theme, theme)
            }
            .onAppear(perform: purgeTrash)
            .navigationDestination(item: $opened) { note in
                NoteEditorView(note: note,
                               neighbor: { step in neighbor(of: note, step: step) },
                               onNavigate: { opened = $0 },
                               onClose: { opened = nil })
                    .id(note.id)
            }
            .onChange(of: opened) { old, _ in
                // A note left empty is not kept.
                if let old, old.plainText.trimmed.isEmpty, old.title.trimmed.isEmpty, old.content == nil || old.plainText.isEmpty {
                    context.delete(old)
                    try? context.save()
                }
            }
        }
    }

    private func row(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if note.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange) }
                BidiText(note.displayTitle.isEmpty ? String(localized: "New note") : note.displayTitle)
                    .appFont(.headline)
                    .lineLimit(1)
                Spacer()
                Text(note.updatedAt.mailListLabel(locale: settings.locale, calendar: settings.calendar))
                    .font(.caption).foregroundStyle(theme.secondaryText)
            }
            let body = note.plainText.trimmed.components(separatedBy: "\n").dropFirst(note.title.trimmed.isEmpty ? 1 : 0)
                .joined(separator: " ").trimmed
            if !body.isEmpty {
                BidiText(body).appFont(.subheadline).foregroundStyle(theme.secondaryText).lineLimit(2)
            }
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 4)
    }

    private func newNote() {
        let note = Note()
        context.insert(note)
        try? context.save()
        opened = note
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

    @Environment(\.modelContext) private var context
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var editor = RichTextController()
    @State private var saveTask: Task<Void, Never>?
    @State private var aiBusy = false
    @State private var errorText: String?
    @State private var undoSnapshot: NSAttributedString?
    @State private var askingAI = false
    @State private var aiPrompt = ""
    @State private var dictated = ""
    @State private var translation: String?
    @State private var translating = false
    @State private var appleRequest: AppleTranslationRequest?
    @State private var confirmDelete = false
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PullToCloseMarker(space: "noteScroll", enabled: settings.data.pullDownToClose) { save(); onClose() }
                TextField("Title", text: $note.title, axis: .vertical)
                    .appFont(.title2, weight: .bold)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .environment(\.layoutDirection, note.title.isEmpty ? layoutDirection : (note.title.isRTL ? .rightToLeft : .leftToRight))
                    .onChange(of: note.title) { scheduleSave() }
                Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 16).padding(.top, 2)
                if aiBusy || translating {
                    HStack(spacing: 8) { ProgressView(); Text(aiBusy ? "Writing…" : "Translating…").foregroundStyle(theme.secondaryText) }
                        .padding(16)
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange).padding(16)
                }
                if Dictation.shared.isRecording || !dictated.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "waveform").foregroundStyle(.red).symbolEffect(.variableColor, isActive: Dictation.shared.isRecording)
                        BidiText(dictated.isEmpty ? String(localized: "Listening…") : dictated).font(.callout)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16).padding(.top, 8)
                }
                if let translation { translationCard(translation) }
                RichTextEditor(controller: editor, initialText: note.plainText, minHeight: 420, initialAttributed: note.attributed)
            }
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: "noteScroll")
        .scrollDismissesKeyboard(.interactively)
        .pageSwipe(enabled: settings.data.swipeBetweenMessages && !editor.isFocused, reverse: settings.data.reverseSwipe,
                   rtl: layoutDirection == .rightToLeft) { forward in
            if let n = neighbor(forward ? 1 : -1) { save(); onNavigate(n) }
        }
        .background(theme.readingBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                if editor.isFocused {
                    FormattingBar(controller: editor, onPhoto: { showPhotos = true }, onAttach: { showPhotos = true }) {
                        aiMenu
                        DictationButton(text: $dictated, size: 18)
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
                Menu {
                    Button { note.pinned.toggle(); save() } label: {
                        Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                    }
                    ShareLink(item: editor.plainText.isEmpty ? note.plainText : editor.plainText) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button { UIPasteboard.general.string = editor.plainText } label: { Label("Copy text", systemImage: "doc.on.doc") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete note", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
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
        .onChange(of: editor.revision) { scheduleSave() }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        editor.insertImage(image)
                    }
                }
                photoItems = []
            }
        }
        .onChange(of: Dictation.shared.isRecording) { _, recording in
            // When the speaker stops, the spoken text goes in at the cursor.
            if !recording, !Dictation.shared.isTranscribing { commitDictation() }
        }
        .onChange(of: Dictation.shared.isTranscribing) { _, busy in if !busy { commitDictation() } }
        .onDisappear { save(); SpeechReader.shared.stop() }
    }

    // MARK: Bars

    private var bottomBar: some View {
        HStack(spacing: 22) {
            Button {
                SpeechReader.shared.toggle(editor.plainText)
            } label: {
                Image(systemName: SpeechReader.shared.isActive ? "stop.circle" : "speaker.wave.2")
            }
            .accessibilityLabel(Text("Read aloud"))
            Menu {
                ForEach(translationLanguages, id: \.self) { code in
                    Button(settings.languageName(code)) { translate(to: code) }
                }
            } label: {
                Image(systemName: "translate")
            } primaryAction: {
                translate(to: settings.data.translationTarget)
            }
            .accessibilityLabel(Text("Translate"))
            aiMenu
            DictationButton(text: $dictated, size: 21)
            Spacer()
            Button { editor.textView?.becomeFirstResponder() } label: { Image(systemName: "textformat") }
                .accessibilityLabel(Text("Formatting"))
        }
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
            Image(systemName: "sparkles")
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
                    editor.setText(text)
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

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func save() {
        guard !note.isDeleted, editor.textView != nil else { return }
        let text = editor.plainText
        let data = editor.rtfd
        guard text != note.plainText || data != note.content else {
            try? context.save()
            return
        }
        note.plainText = text
        note.content = data
        note.updatedAt = .now
        try? context.save()
    }

    private func commitDictation() {
        let text = dictated.trimmed
        guard !text.isEmpty else { return }
        editor.insertAtCursor((editor.plainText.isEmpty || editor.plainText.hasSuffix("\n") ? "" : " ") + text)
        dictated = ""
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
                editor.setText(result)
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
                            BidiText(note.displayTitle.isEmpty ? String(localized: "New note") : note.displayTitle)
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
        return String(localized: "Deleted for good in \(days) days")
    }
}
