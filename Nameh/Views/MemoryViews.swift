import SwiftUI
import SwiftData

/// Settings › AI memory: what the AI remembers (editable), how often it reviews, and from which sources.
struct AIMemoryView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @State private var newItem = ""
    @State private var editing: MemoryItem?
    @State private var confirmReset = false
    private var memory: MemoryService { .shared }

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                Toggle("Let the AI build a memory", isOn: $s.data.memoryEnabled)
                if settings.data.memoryEnabled {
                    Picker("Review", selection: $s.data.memoryIntervalHours) {
                        Text("Only when the app opens").tag(0)
                        ForEach([3, 4, 5], id: \.self) { Text("Every \($0) hours").tag($0) }
                    }
                    Toggle("Notify me about task suggestions", isOn: $s.data.memoryNotify)
                }
            } footer: {
                Text("The first review looks at the last two weeks. After that only what changed since the previous review is read, and nothing is sent when nothing changed – so it stays light on battery and data. E-mails are read by subject and preview only.")
            }
            .listRowBackground(theme.surface)

            if settings.data.memoryEnabled {
                Section("Sources") {
                    Toggle(isOn: $s.data.memoryUseMail) { Label("E-mail", systemImage: "envelope") }
                    Toggle(isOn: $s.data.memoryUseCalendar) { Label("Calendar", systemImage: "calendar") }
                    Toggle(isOn: $s.data.memoryUseNotes) { Label("Notes", systemImage: "note.text") }
                    Toggle(isOn: $s.data.memoryUseTasks) { Label("Tasks", systemImage: "checklist") }
                }
                .listRowBackground(theme.surface)

                Section {
                    Button {
                        Task { await memory.run(context: context, calendar: calendar) }
                    } label: {
                        HStack {
                            Label("Review now", systemImage: "arrow.clockwise")
                            Spacer()
                            if memory.running { ProgressView() }
                        }
                    }
                    .disabled(memory.running)
                    if let last = memory.state.lastScan {
                        LabeledContent("Last review", value: settings.format(last))
                    }
                    if let error = memory.state.lastError {
                        Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                    }
                } footer: {
                    Text("Accounts where the AI may not read e-mails are always skipped.")
                }
                .listRowBackground(theme.surface)
            }

            Section {
                HStack {
                    TextField("Add something the AI should know", text: $newItem, axis: .vertical)
                        .dictation($newItem)
                    Button { memory.add(newItem); newItem = "" } label: { Image(systemName: "plus.circle.fill") }
                        .disabled(newItem.trimmed.isEmpty)
                        .buttonStyle(.borderless)
                }
                if memory.items.isEmpty {
                    Text("Nothing remembered yet.").foregroundStyle(theme.secondaryText)
                }
                ForEach(memory.items) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Button { editing = item } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: item.pinned ? "pin.fill" : "sparkle")
                                    .font(.caption)
                                    .foregroundStyle(item.pinned ? theme.accent : theme.secondaryText)
                                    .padding(.top, 3)
                                BidiText(item.text).font(.callout).foregroundStyle(theme.text)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if Platform.isMac {
                            // A mouse cannot swipe.
                            Button(role: .destructive) { memory.remove([item.id]) } label: {
                                Image(systemName: "trash").foregroundStyle(theme.secondaryText)
                            }
                            .buttonStyle(.borderless)
                            .help(Text("Delete"))
                        }
                    }
                    .contextMenu {
                        Button { editing = item } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { memory.remove([item.id]) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
                .onDelete { offsets in memory.remove(offsets.map { memory.items[$0].id }) }
            } header: {
                Text("What the AI remembers (\(memory.items.count))")
            } footer: {
                Text(Platform.isMac
                     ? "Click to edit; the bin or a right click deletes. Items you write or edit are pinned and the AI never changes them."
                     : "Tap to edit, swipe to delete. Items you write or edit are pinned and the AI never changes them.")
            }
            .listRowBackground(theme.surface)

            if !memory.items.isEmpty || memory.state.lastScan != nil {
                Section {
                    Button("Forget everything", role: .destructive) { confirmReset = true }
                }
                .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .navigationTitle("AI memory")
        .sheet(item: $editing) { item in
            MemoryItemEditor(item: item).environment(\.theme, theme)
        }
        .confirmationDialog("Forget everything the AI remembers?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Forget everything", role: .destructive) { memory.reset() }
        }
    }
}

private struct MemoryItemEditor: View {
    @State var item: MemoryItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                TextField("Memory", text: $item.text, axis: .vertical)
                    .lineLimit(3...10)
                    .environment(\.layoutDirection, item.text.isRTL ? .rightToLeft : .leftToRight)
                    .listRowBackground(theme.surface)
                Section {
                    Button("Delete", role: .destructive) {
                        MemoryService.shared.remove([item.id])
                        dismiss()
                    }
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Edit memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { MemoryService.shared.update(item); dismiss() }.disabled(item.text.trimmed.isEmpty)
                }
            }
        }
    }
}

/// The AI's task suggestions, at the top of the task list.
struct TaskSuggestionsSection: View {
    /// In the task list "Hide all" puts the suggestions away; the sheet opened from the note shows them all.
    var hideable = true
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    private var memory: MemoryService { .shared }

    var body: some View {
        if !settings.data.memoryEnabled && !memory.running {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    FlameView(heat: 0.8, size: 22)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Smart suggestions").appFont(.body, weight: .semibold)
                        Text("The AI learns your habits from your reports, reads your personal e-mails and your calendar without marking anything as read, and suggests tasks.")
                            .font(.caption).foregroundStyle(theme.secondaryText)
                        Button {
                            settings.data.memoryEnabled = true
                            Task { await memory.run(context: context, calendar: calendar) }
                        } label: { Label("Turn on", systemImage: "sparkles").font(.subheadline.weight(.medium)) }
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 2)
                    }
                }
                .selectionDisabled()
            }
            .listRowBackground(theme.accent.opacity(0.07))
        }
        if memory.running {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for tasks…").foregroundStyle(theme.secondaryText)
                }
            }
            .listRowBackground(theme.surface)
        } else if memory.suggestions.isEmpty, let found = memory.lastFound {
            Section {
                HStack {
                    Label(found == 0 ? "No new task suggestions." : "Done.", systemImage: "sparkles")
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Button { memory.lastFound = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).foregroundStyle(theme.secondaryText)
                }
                if let error = memory.state.lastError {
                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
            }
            .listRowBackground(theme.surface)
        }
        if !shown.isEmpty {
            Section {
                ForEach(shown) { s in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            BidiText(s.title).appFont(.body, weight: .medium)
                            if !s.notes.isEmpty {
                                BidiText(s.notes).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(3)
                            }
                            if let due = s.due {
                                Label(settings.format(due), systemImage: "calendar").font(.caption).foregroundStyle(theme.secondaryText)
                            }
                            if let uid = s.emailUID {
                                Button {
                                    if let url = URL(string: DeepLink.mail(uid, subject: s.emailSubject)) { NotificationRouter.shared.open(url) }
                                } label: {
                                    Label(s.emailSubject ?? String(localized: "E-mail"), systemImage: "envelope").font(.caption).lineLimit(1)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        // A tap opens the suggestion: read it in full, change it, then add it (or not).
                        .onTapGesture { memory.previewing = s }
                        Button { withAnimation { memory.accept(s, context: context) } } label: {
                            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(theme.accent)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Add task"))
                        Button { withAnimation { memory.dismiss(s) } } label: {
                            Image(systemName: "xmark.circle").font(.title3).foregroundStyle(theme.secondaryText)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Dismiss"))
                    }
                    .selectionDisabled()
                    .accessibilityAction(named: Text("Open")) { memory.previewing = s }
                }
            } header: {
                HStack {
                    Label("Suggested by AI", systemImage: "sparkles")
                    Spacer()
                    if hideable {
                        // Puts the whole list away; "Show AI suggestions" in the ⋯ menu brings it back.
                        Button {
                            withAnimation { SuggestionVisibility.hide(shown.map(\.id)) }
                        } label: {
                            Label("Hide all", systemImage: "eye.slash").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        .textCase(nil)
                        .accessibilityHint(Text("The suggestions can be shown again from the More menu."))
                    }
                }
            }
            .listRowBackground(theme.accent.opacity(0.07))
        }
    }

    @AppStorage(SuggestionVisibility.key) private var hiddenRaw = ""

    /// Hidden ones stay out of the task list; new suggestions show again.
    private var shown: [TaskSuggestion] {
        guard hideable else { return memory.suggestions }
        let hidden = SuggestionVisibility.ids(hiddenRaw)
        return memory.suggestions.filter { !hidden.contains($0.id) }
    }
}

extension View {
    /// The preview of a task suggestion tapped in the list (on the list's screen, not inside the list).
    func suggestionPreviews() -> some View { modifier(SuggestionPreviewHost()) }
}

private struct SuggestionPreviewHost: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings

    func body(content: Content) -> some View {
        content.sheet(item: Bindable(MemoryService.shared).previewing) { s in
            SuggestionPreview(suggestion: s)
                .environment(\.theme, theme)
                .environment(settings)
        }
    }
}

/// Suggestions put away with "Hide all" (on this device), until "Show AI suggestions" brings them back.
@MainActor
enum SuggestionVisibility {
    static let key = "tasks.hiddenSuggestions"

    static func ids(_ raw: String) -> Set<UUID> {
        Set(raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    static func hide(_ list: [UUID]) {
        let current = ids(UserDefaults.standard.string(forKey: key) ?? "")
        // Only suggestions that still exist are kept, so the list does not grow.
        let open = Set(MemoryService.shared.suggestions.map(\.id))
        let all = current.union(list).intersection(open)
        UserDefaults.standard.set(all.map(\.uuidString).sorted().joined(separator: ","), forKey: key)
    }

    static func showAll() { UserDefaults.standard.set("", forKey: key) }
}

/// One suggestion opened from the list: read in full, changed if needed, then added as a task or dismissed.
struct SuggestionPreview: View {
    @State private var draft: TaskSuggestion
    @State private var hasDue: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    private let original: TaskSuggestion

    init(suggestion: TaskSuggestion) {
        original = suggestion
        _draft = State(initialValue: suggestion)
        _hasDue = State(initialValue: suggestion.due != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title, axis: .vertical)
                        .appFont(.body, weight: .semibold)
                        .lineLimit(1...4)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...12)
                } footer: {
                    Text("Suggested by AI. Change anything before you add it.")
                }
                Section {
                    Toggle(isOn: $hasDue.animation()) { Label("Due date", systemImage: "calendar") }
                    if hasDue {
                        DatePicker("Due", selection: Binding(get: { draft.due ?? .now }, set: { draft.due = $0 }))
                            .labelsHidden()
                    }
                }
                if let uid = draft.emailUID {
                    Section {
                        Button {
                            dismiss()
                            if let url = URL(string: DeepLink.mail(uid, subject: draft.emailSubject)) { NotificationRouter.shared.open(url) }
                        } label: {
                            Label(draft.emailSubject ?? String(localized: "E-mail"), systemImage: "envelope").lineLimit(2)
                        }
                    } header: {
                        Text("From the e-mail")
                    }
                }
                Section {
                    Button {
                        var task = draft
                        task.due = hasDue ? (draft.due ?? .now) : nil
                        MemoryService.shared.accept(task, context: context)
                        dismiss()
                    } label: {
                        Label("Add task", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.title.trimmed.isEmpty)
                    .listRowBackground(Color.clear)
                    Button(role: .destructive) {
                        MemoryService.shared.dismiss(original)
                        dismiss()
                    } label: {
                        Label("Dismiss suggestion", systemImage: "xmark.circle").frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("Suggestion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A small note that shows when the app opens and the AI has suggestions waiting.
struct SuggestionsNote: View {
    let count: Int
    var open: () -> Void
    var close: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            FlameView(heat: 0.7, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text("Suggestions for your day").font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
                Text("\(count) task suggestions waiting").font(.caption).foregroundStyle(theme.secondaryText)
            }
            Spacer(minLength: 4)
            Button("Show", action: open)
                .buttonStyle(.borderedProminent)
                .font(.subheadline)
            Button(action: close) { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                .buttonStyle(.borderless)
                .foregroundStyle(theme.secondaryText)
                .accessibilityLabel(Text("Close"))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .frame(maxWidth: 520)
    }
}

/// All suggestions in a sheet (from the note shown when the app opens).
struct SuggestionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            List { TaskSuggestionsSection(hideable: false) }
                .themedList(theme)
                .suggestionPreviews()
                .navigationTitle("For your day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                            NotificationRouter.shared.tab = .tasks
                            NotificationRouter.shared.openSuggestions = true
                        } label: { Label("Tasks", systemImage: "checklist") }
                    }
                }
        }
    }
}
