import SwiftUI
import SwiftData
import EventKit

// MARK: - Calendar

struct CalendarScreen: View {
    @Environment(CalendarService.self) private var service
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var calendar
    @State private var date = Date()
    @State private var showEditor = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                }
                .listRowBackground(theme.surface)

                Section {
                    if !service.eventsAccess {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Allow calendar access to see events from iCloud, Google, Exchange and CalDAV accounts.")
                                .font(.callout)
                            Button("Allow access") { Task { await service.requestAccess(); reload() } }
                                .buttonStyle(.borderedProminent)
                        }
                    } else if service.events.isEmpty {
                        Text("No events").foregroundStyle(theme.secondaryText)
                    } else {
                        ForEach(Array(service.events.enumerated()), id: \.offset) { _, event in
                            EventRow(event: event)
                        }
                    }
                } header: {
                    Text(settings.format(date, date: .complete, time: .omitted))
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Calendar")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") { date = .now }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showEditor = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel(Text("New event"))
                        .disabled(!service.eventsAccess)
                }
            }
            .sheet(isPresented: $showEditor) {
                EventEditView(store: service.store, title: "") { showEditor = false; reload() }
                    .ignoresSafeArea()
            }
            .task { service.refreshStatus(); reload() }
            .onChange(of: date) { reload() }
        }
    }

    private func reload() { service.loadEvents(on: date, calendar: calendar) }
}

private struct EventRow: View {
    let event: EKEvent
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(cgColor: event.calendar.cgColor))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                BidiText(event.title ?? "").appFont(.body, weight: .medium)
                if event.isAllDay {
                    Text("All day").font(.footnote).foregroundStyle(theme.secondaryText)
                } else {
                    Text(verbatim: "\(settings.format(event.startDate, date: .omitted, time: .shortened)) – \(settings.format(event.endDate, date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(theme.secondaryText)
                }
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin").font(.caption).foregroundStyle(theme.secondaryText)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Tasks

struct TaskDraft: Identifiable {
    let id = UUID()
    var title: String = ""
    var notes: String = ""
    var hasDue = false
    var due: Date = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    var priority = 0
    var sourceUID: String?
    var sourceSubject: String?
    var existing: TaskItem?

    init(title: String = "", notes: String = "", sourceUID: String? = nil, sourceSubject: String? = nil) {
        self.title = title
        self.notes = notes
        self.sourceUID = sourceUID
        self.sourceSubject = sourceSubject
    }

    init(editing task: TaskItem) {
        title = task.title
        notes = task.notes
        hasDue = task.dueDate != nil
        due = task.dueDate ?? due
        priority = task.priority
        sourceUID = task.sourceMessageUID
        sourceSubject = task.sourceSubject
        existing = task
    }
}

struct TasksScreen: View {
    @Query(sort: \TaskItem.createdAt, order: .reverse) private var tasks: [TaskItem]
    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendar
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var newTitle = ""
    @State private var editing: TaskDraft?
    @State private var showDone = false

    private var open: [TaskItem] {
        tasks.filter { !$0.isDone }.sorted {
            ($0.dueDate ?? .distantFuture, -$0.priority) < ($1.dueDate ?? .distantFuture, -$1.priority)
        }
    }
    private var done: [TaskItem] { tasks.filter(\.isDone) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "plus.circle.fill").foregroundStyle(theme.accent)
                        TextField("New task", text: $newTitle)
                            .onSubmit(addQuick)
                            .submitLabel(.done)
                    }
                }
                .listRowBackground(theme.surface)

                Section {
                    if open.isEmpty {
                        Text("Nothing to do – enjoy!").foregroundStyle(theme.secondaryText)
                    }
                    ForEach(open) { row($0) }
                } header: { Text("To do") }
                .listRowBackground(theme.surface)

                if !done.isEmpty {
                    Section(isExpanded: $showDone) {
                        ForEach(done) { row($0) }
                    } header: { Text("Completed") }
                    .listRowBackground(theme.surface)
                }
            }
            .listStyle(.sidebar)
            .themedList(theme)
            .navigationTitle("Tasks")
            .toolbar {
                Button { editing = TaskDraft() } label: { Image(systemName: "plus") }
                    .accessibilityLabel(Text("New task"))
            }
            .sheet(item: $editing) { TaskEditorSheet(draft: $0) }
        }
    }

    private func row(_ task: TaskItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { toggle(task) } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(task.isDone ? theme.accent : priorityColor(task.priority))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? Text("Mark as not done") : Text("Mark as done"))

            VStack(alignment: .leading, spacing: 3) {
                BidiText(task.title)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? theme.secondaryText : theme.text)
                if let due = task.dueDate {
                    Label(settings.format(due), systemImage: "calendar")
                        .font(.caption)
                        .foregroundStyle(due < .now && !task.isDone ? .red : theme.secondaryText)
                }
                if let subject = task.sourceSubject {
                    Label(subject, systemImage: "envelope")
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(theme.secondaryText)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = TaskDraft(editing: task) }
        .swipeActions {
            Button(role: .destructive) {
                context.delete(task)
                try? context.save()
            } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func priorityColor(_ p: Int) -> Color {
        switch p {
        case 3: .red
        case 2: .orange
        case 1: .blue
        default: theme.secondaryText
        }
    }

    private func toggle(_ task: TaskItem) {
        withAnimation { task.isDone.toggle() }
        if let id = task.reminderID { calendar.setReminder(id: id, completed: task.isDone) }
        try? context.save()
    }

    private func addQuick() {
        let title = newTitle.trimmed
        guard !title.isEmpty else { return }
        let task = TaskItem(title: title)
        context.insert(task)
        if settings.data.syncTasksToReminders {
            task.reminderID = try? calendar.addReminder(title: title, notes: nil, due: nil)
        }
        try? context.save()
        newTitle = ""
    }
}

struct TaskEditorSheet: View {
    @State var draft: TaskDraft
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarService.self) private var calendar
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title, axis: .vertical)
                        .environment(\.layoutDirection, draft.title.isRTL ? .rightToLeft : .leftToRight)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...8)
                        .environment(\.layoutDirection, draft.notes.isRTL ? .rightToLeft : .leftToRight)
                }
                .listRowBackground(theme.surface)
                Section {
                    Toggle("Due date", isOn: $draft.hasDue.animation())
                    if draft.hasDue {
                        DatePicker("Due", selection: $draft.due)
                    }
                    Picker("Priority", selection: $draft.priority) {
                        Text("None").tag(0)
                        Text("Low").tag(1)
                        Text("Medium").tag(2)
                        Text("High").tag(3)
                    }
                }
                .listRowBackground(theme.surface)
                if let subject = draft.sourceSubject {
                    Section("From e-mail") {
                        Label(subject, systemImage: "envelope")
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle(draft.existing == nil ? Text("New task") : Text("Edit task"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(draft.title.trimmed.isEmpty)
                }
            }
        }
    }

    private func save() {
        let task = draft.existing ?? TaskItem(title: "")
        task.title = draft.title.trimmed
        task.notes = draft.notes
        task.dueDate = draft.hasDue ? draft.due : nil
        task.priority = draft.priority
        task.sourceMessageUID = draft.sourceUID
        task.sourceSubject = draft.sourceSubject
        if draft.existing == nil {
            context.insert(task)
            if settings.data.syncTasksToReminders {
                task.reminderID = try? calendar.addReminder(title: task.title, notes: task.notes, due: task.dueDate)
            }
        }
        try? context.save()
        dismiss()
    }
}
