import SwiftUI
import SwiftData

/// A note in a window of its own (Mac): a double click in the list, or the button above the note. Several can be open,
/// also the same note as in the main window; what is written in one shows in the other.
struct NoteWindow: View {
    let id: UUID?
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var context
    @Environment(\.dismissWindow) private var dismissWindow
    @Query private var notes: [Note]
    @State private var lookup = LookupCoordinator()
    @State private var scene: UIWindowScene?

    static let sceneID = "note"
    /// The notes that are open in windows: an empty one is not thrown away when the main window leaves it.
    @MainActor static var open: Set<UUID> = []

    init(id: UUID?) {
        self.id = id
        let wanted = id ?? UUID()
        _notes = Query(filter: #Predicate<Note> { $0.id == wanted })
    }

    private var note: Note? { notes.first { $0.isLive && $0.deletedAt == nil } }

    private var title: String {
        guard let note else { return "" }
        if !note.displayTitle.isEmpty { return note.displayTitle }
        return note.locked ? String(app: "Locked note") : String(app: "New note")
    }

    var body: some View {
        let theme = settings.theme(for: colorScheme)
        NavigationStack {
            if let note {
                NoteEditorView(note: note, onClose: close, inWindow: true).id(note.id)
            } else {
                ContentUnavailableView("This note is no longer here", systemImage: "note.text")
            }
        }
        .environment(\.theme, theme)
        .environment(\.calendar, settings.calendar)
        .environment(lookup)
        .tint(theme.accent)
        .background(theme.readingBackground.ignoresSafeArea())
        .background(WindowSceneReader { scene in
            self.scene = scene
            scene.sizeRestrictions?.minimumSize = CGSize(width: 480, height: 420)
            scene.sizeRestrictions?.maximumSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            scene.title = title
            #if NAMEH_DEMO
            DemoRun.noteScene = scene
            #endif
        })
        .onChange(of: title) { _, new in scene?.title = new }
        .onAppear { if let id { Self.open.insert(id) } }
        .onDisappear {
            guard let id else { return }
            Self.open.remove(id)
            // Left empty, and not open in the main window: not kept.
            if let note, !note.locked, NotesScreen.lastOpened != id, note.title.trimmed.isEmpty, note.plainText.trimmed.isEmpty, note.content == nil {
                context.delete(note)
                try? context.save()
            }
        }
    }

    private func close() {
        if let id { dismissWindow(id: Self.sceneID, value: id) } else { dismissWindow() }
    }
}
