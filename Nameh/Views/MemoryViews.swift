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
                    Button { memory.add(newItem); newItem = "" } label: { Image(systemName: "plus.circle.fill") }
                        .disabled(newItem.trimmed.isEmpty)
                        .buttonStyle(.borderless)
                }
                if memory.items.isEmpty {
                    Text("Nothing remembered yet.").foregroundStyle(theme.secondaryText)
                }
                ForEach(memory.items) { item in
                    Button { editing = item } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: item.pinned ? "pin.fill" : "sparkle")
                                .font(.caption)
                                .foregroundStyle(item.pinned ? theme.accent : theme.secondaryText)
                                .padding(.top, 3)
                            BidiText(item.text).font(.callout).foregroundStyle(theme.text)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in memory.remove(offsets.map { memory.items[$0].id }) }
            } header: {
                Text("What the AI remembers (\(memory.items.count))")
            } footer: {
                Text("Tap to edit, swipe to delete. Items you write or edit are pinned and the AI never changes them.")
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

/// The AI's task suggestions and its advice on the open tasks, at the top of the task list.
struct TaskSuggestionsSection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var openTasks: [TaskItem]
    private var memory: MemoryService { .shared }

    private var advice: [TaskAdvice] { memory.currentAdvice(openTasks: openTasks.filter { $0.deletedAt == nil }) }

    var body: some View {
        if !settings.data.memoryEnabled && !memory.running {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    FlameView(heat: 0.8, size: 22)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Smart suggestions").appFont(.body, weight: .semibold)
                        Text("The AI learns your habits from your reports, reads your personal e-mails without marking them as read, and suggests tasks – and which ones you can skip.")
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
        } else if memory.suggestions.isEmpty && advice.isEmpty, let found = memory.lastFound {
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
        let focus = advice.filter { $0.kind == .focus }
        let skip = advice.filter { $0.kind == .skip }
        if !focus.isEmpty {
            Section {
                ForEach(focus) { a in
                    HStack(alignment: .top, spacing: 10) {
                        FlameView(heat: liveTask(a.taskID)?.heat ?? 1, size: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            BidiText(a.title).appFont(.body, weight: .medium)
                            if !a.reason.isEmpty {
                                BidiText(a.reason).font(.caption).foregroundStyle(theme.secondaryText)
                            }
                        }
                        Spacer(minLength: 4)
                        Button { withAnimation { memory.dismiss(a) } } label: {
                            Image(systemName: "xmark.circle").font(.title3).foregroundStyle(theme.secondaryText)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Dismiss"))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { NotificationRouter.shared.taskID = a.taskID }
                    .selectionDisabled()
                }
            } header: {
                Label("Do first", systemImage: "flame")
            }
            .listRowBackground(Color.orange.opacity(0.07))
        }
        if !skip.isEmpty {
            Section {
                ForEach(skip) { a in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 10) {
                            FlameView(heat: liveTask(a.taskID)?.heat ?? 0, size: 18)
                            VStack(alignment: .leading, spacing: 3) {
                                BidiText(a.title).appFont(.body, weight: .medium)
                                if !a.reason.isEmpty {
                                    BidiText(a.reason).font(.caption).foregroundStyle(theme.secondaryText)
                                }
                                if let instead = a.insteadTitle {
                                    Label {
                                        Text("Instead: \(instead)")
                                    } icon: {
                                        Image(systemName: "arrow.uturn.right")
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(theme.accent)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 8) {
                            Spacer()
                            Button { withAnimation { memory.dismiss(a) } } label: {
                                Text("Keep it").font(.subheadline)
                            }
                            .buttonStyle(.bordered)
                            Button { withAnimation { memory.skip(a, context: context, calendar: calendar) } } label: {
                                Label("Skip it", systemImage: "xmark").font(.subheadline)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(theme.secondaryText)
                        }
                    }
                    .selectionDisabled()
                }
            } header: {
                Label("Better skip", systemImage: "wind")
            } footer: {
                Text("Less important tasks the AI thinks you can leave out, so there is time for what matters more.")
            }
            .listRowBackground(theme.surface)
        }
        if !memory.suggestions.isEmpty {
            Section {
                ForEach(memory.suggestions) { s in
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
                        Spacer(minLength: 4)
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
                }
            } header: {
                Label("Suggested by AI", systemImage: "sparkles")
            }
            .listRowBackground(theme.accent.opacity(0.07))
        }
    }

    private func liveTask(_ id: UUID) -> TaskItem? { openTasks.first { $0.id == id } }
}

/// A small note that shows when the app opens and the AI has suggestions or advice waiting.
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
                Text("\(count) waiting – tasks to add, to do first or to skip").font(.caption).foregroundStyle(theme.secondaryText)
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

/// All suggestions and advice in a sheet (from the note shown when the app opens).
struct SuggestionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            List { TaskSuggestionsSection() }
                .themedList(theme)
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
