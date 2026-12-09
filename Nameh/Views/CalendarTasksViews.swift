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
    @State private var davTarget: DavTarget?
    @State private var davEvents: [DavEvent] = []
    @State private var loadingDav = false
    private var dav: DavStore { .shared }

    /// Events from iOS calendars and from calendars added in Nameh, in one list.
    private var items: [AgendaItem] {
        let ek = service.eventsAccess ? service.events.map(AgendaItem.init) : []
        return (ek + davEvents.map(AgendaItem.init)).sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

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
                    }
                    if items.isEmpty {
                        if loadingDav { ProgressView() } else if service.eventsAccess || dav.hasCalendars {
                            Text("No events").foregroundStyle(theme.secondaryText)
                        }
                    } else {
                        ForEach(items) { item in
                            EventRow(item: item)
                                .swipeActions {
                                    if let event = item.dav {
                                        Button(role: .destructive) {
                                            Task { try? await dav.deleteEvent(event); reload() }
                                        } label: { Label("Delete", systemImage: "trash") }
                                    }
                                }
                        }
                    }
                } header: {
                    Text(settings.format(date, date: .complete, time: .omitted))
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .refreshable { dav.invalidate(); reload() }
            .navigationTitle("Calendar")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") { date = .now }
                }
                ToolbarItem(placement: .primaryAction) {
                    if dav.writableCalendars.isEmpty {
                        Button { showEditor = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel(Text("New event"))
                            .disabled(!service.eventsAccess)
                    } else {
                        Menu {
                            if service.eventsAccess {
                                Button { showEditor = true } label: { Label("iOS calendars", systemImage: "calendar") }
                            }
                            ForEach(dav.writableCalendars, id: \.1.url) { account, collection in
                                Button { davTarget = DavTarget(account: account, collection: collection, date: date) } label: {
                                    Text(verbatim: collection.name)
                                }
                            }
                        } label: { Image(systemName: "plus") }
                        .accessibilityLabel(Text("New event"))
                    }
                }
            }
            .sheet(isPresented: $showEditor) {
                EventEditView(store: service.store, title: "") { showEditor = false; reload() }
                    .ignoresSafeArea()
            }
            .sheet(item: $davTarget) { target in
                DavEventEditor(target: target) { reload() }
                    .environment(\.theme, theme)
                    .environment(settings)
            }
            .task { service.refreshStatus(); reload() }
            .onChange(of: date) { reload() }
            .onChange(of: NotificationRouter.shared.eventDate, initial: true) { _, new in
                guard let new else { return }
                NotificationRouter.shared.eventDate = nil
                date = new
            }
        }
    }

    private func reload() {
        service.loadEvents(on: date, calendar: calendar)
        guard dav.hasCalendars else { davEvents = []; return }
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        Task {
            loadingDav = true
            let list = await dav.events(from: start, to: end)
            davEvents = list.filter { $0.end > start || ($0.allDay && $0.start == start) }
            loadingDav = false
        }
    }
}

/// One row in the day list, from EventKit or CalDAV.
struct AgendaItem: Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
    var color: Color
    var calendarName: String
    var dav: DavEvent?

    init(_ e: EKEvent) {
        id = (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)"
        title = e.title ?? ""
        start = e.startDate
        end = e.endDate
        allDay = e.isAllDay
        location = e.location
        color = Color(cgColor: e.calendar.cgColor)
        calendarName = e.calendar.title
    }

    init(_ e: DavEvent) {
        id = e.id
        title = e.title
        start = e.start
        end = e.end
        allDay = e.allDay
        location = e.location
        color = Color(hex: e.colorHex)
        calendarName = e.calendarName
        dav = e
    }
}

private struct EventRow: View {
    let item: AgendaItem
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(item.color)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                BidiText(item.title).appFont(.body, weight: .medium)
                if item.allDay {
                    Text("All day").font(.footnote).foregroundStyle(theme.secondaryText)
                } else {
                    Text(verbatim: "\(settings.format(item.start, date: .omitted, time: .shortened)) – \(settings.format(item.end, date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(theme.secondaryText)
                }
                if let location = item.location, !location.isEmpty {
                    Label(location, systemImage: "mappin").font(.caption).foregroundStyle(theme.secondaryText)
                }
                Text(verbatim: item.calendarName).font(.caption2).foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.vertical, 2)
    }
}

struct DavTarget: Identifiable {
    let account: DavAccount
    let collection: DavCollection
    var date: Date
    var id: String { collection.url }
}

/// New event in a CalDAV calendar.
struct DavEventEditor: View {
    let target: DavTarget
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var title = ""
    @State private var location = ""
    @State private var notes = ""
    @State private var allDay = false
    @State private var start = Date()
    @State private var end = Date()
    @State private var saving = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    TextField("Location", text: $location)
                }
                .listRowBackground(theme.surface)
                Section {
                    Toggle("All day", isOn: $allDay)
                    DatePicker("Starts", selection: $start, displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                }
                .listRowBackground(theme.surface)
                Section("Notes") {
                    TextEditor(text: $notes).frame(minHeight: 80)
                }
                .listRowBackground(theme.surface)
                if let errorText {
                    Section { Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                        .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle(Text(verbatim: target.collection.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Add") { Task { await save() } }.disabled(title.trimmed.isEmpty)
                    }
                }
            }
            .onAppear {
                let cal = Calendar.current
                let hour = cal.component(.hour, from: .now) + 1
                start = cal.date(bySettingHour: min(hour, 23), minute: 0, second: 0, of: target.date) ?? target.date
                end = start.addingTimeInterval(3600)
            }
            .onChange(of: start) { _, new in if end <= new { end = new.addingTimeInterval(3600) } }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var s = start, e = end
        if allDay {
            s = Calendar.current.startOfDay(for: start)
            e = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end)) ?? s
        }
        do {
            try await DavStore.shared.createEvent(account: target.account, collection: target.collection, title: title.trimmed,
                                                  start: s, end: e, allDay: allDay, location: location, notes: notes)
            onSaved()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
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
    var category = ""
    var sourceUID: String?
    var sourceSubject: String?
    var existing: TaskItem?

    init(title: String = "", notes: String = "", category: String = "", sourceUID: String? = nil, sourceSubject: String? = nil) {
        self.title = title
        self.category = category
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
        category = task.category
        sourceUID = task.sourceMessageUID
        sourceSubject = task.sourceSubject
        existing = task
    }
}

/// Smart lists and the user's categories shown as chips above the task list.
enum TaskFilter: Hashable {
    case all, today, upcoming, overdue, important, fromMail, category(String)
}

struct TasksScreen: View {
    var section: Binding<String>? = nil
    @Query(sort: \TaskItem.createdAt, order: .reverse) private var tasks: [TaskItem]
    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendar
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var newTitle = ""
    @State private var editing: TaskDraft?
    @State private var showDone = false
    @State private var filter: TaskFilter = .all
    @State private var selection = Set<UUID>()
    @State private var editMode: EditMode = .inactive
    @State private var managingCategories = false
    @State private var showTrash = false

    private func matches(_ t: TaskItem) -> Bool {
        let cal = Calendar.current
        switch filter {
        case .all: return true
        case .today: return t.dueDate.map { cal.isDateInToday($0) || $0 < .now } ?? false
        case .upcoming: return t.dueDate.map { $0 > .now } ?? false
        case .overdue: return t.dueDate.map { $0 < .now } ?? false
        case .important: return t.priority >= 2
        case .fromMail: return t.sourceMessageUID != nil
        case .category(let c): return t.category == c
        }
    }

    /// Tasks that are not in Recently deleted.
    private var live: [TaskItem] { tasks.filter { $0.deletedAt == nil } }
    private var trashed: [TaskItem] { tasks.filter { $0.deletedAt != nil } }

    private var open: [TaskItem] {
        live.filter { !$0.isDone && matches($0) }.sorted {
            ($0.dueDate ?? .distantFuture, -$0.priority) < ($1.dueDate ?? .distantFuture, -$1.priority)
        }
    }
    private var done: [TaskItem] { live.filter { $0.isDone && matches($0) } }

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                Section {
                    filterChips
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }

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
                    ForEach(open) { row($0).tag($0.id) }
                        .onDelete { delete(open, at: $0) }
                } header: { Text("To do") }
                .listRowBackground(theme.surface)

                if !done.isEmpty {
                    Section(isExpanded: $showDone) {
                        ForEach(done) { row($0).tag($0.id) }
                            .onDelete { delete(done, at: $0) }
                        Button(role: .destructive) { remove(done) } label: {
                            Label("Delete completed tasks", systemImage: "trash")
                        }
                    } header: { Text("Completed") }
                    .listRowBackground(theme.surface)
                }
            }
            .listStyle(.sidebar)
            .themedList(theme)
            .environment(\.editMode, $editMode)
            .navigationTitle("Tasks")
            .navigationBarTitleDisplayMode(section == nil ? .automatic : .inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode.isEditing ? LocalizedStringKey("Done") : LocalizedStringKey("Select")) {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active; selection = [] }
                    }
                }
                if let section {
                    ToolbarItem(placement: .principal) { TasksNotesPicker(section: section) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = TaskDraft(category: currentCategory) } label: { Image(systemName: "plus") }
                        .accessibilityLabel(Text("New task"))
                }
                if !editMode.isEditing {
                    ToolbarItem(placement: .secondaryAction) {
                        Button { showTrash = true } label: {
                            Label(trashed.isEmpty ? "Recently deleted" : "Recently deleted (\(trashed.count))", systemImage: "trash")
                        }
                    }
                }
                if editMode.isEditing {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Menu {
                            ForEach(settings.data.taskCategories, id: \.self) { c in
                                Button(c) { setCategory(c) }
                            }
                            Button("No category") { setCategory("") }
                        } label: { Label("Category", systemImage: "folder") }
                        .disabled(selection.isEmpty)
                        Spacer()
                        Button(role: .destructive) {
                            remove(tasks.filter { selection.contains($0.id) })
                            selection = []
                        } label: { Label("Delete", systemImage: "trash") }
                        .disabled(selection.isEmpty)
                    }
                }
            }
            .toolbar(editMode.isEditing ? .hidden : .automatic, for: .tabBar)
            .sheet(item: $editing) { TaskEditorSheet(draft: $0) }
            .onChange(of: NotificationRouter.shared.taskID, initial: true) { _, id in
                guard let id else { return }
                NotificationRouter.shared.taskID = nil
                if let task = tasks.first(where: { $0.id == id }) {
                    if task.isDone { showDone = true }
                    filter = .all
                    editing = TaskDraft(editing: task)
                }
            }
            .sheet(isPresented: $managingCategories) { NavigationStack { TaskCategoriesView() } }
            .sheet(isPresented: $showTrash) {
                TrashListView(items: trashed.map { TrashItem(id: $0.id, title: $0.title, deletedAt: $0.deletedAt ?? .now) },
                              restore: { id in tasks.first { $0.id == id }?.deletedAt = nil; try? context.save() },
                              purge: { id in if let t = tasks.first(where: { $0.id == id }) { context.delete(t) }; try? context.save() })
                    .environment(\.theme, theme)
            }
        }
    }

    private var currentCategory: String {
        if case .category(let c) = filter { return c }
        return ""
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", icon: "tray", .all)
                chip("Today", icon: "sun.max", .today)
                chip("Upcoming", icon: "calendar", .upcoming)
                chip("Overdue", icon: "exclamationmark.circle", .overdue)
                chip("Important", icon: "flag", .important)
                chip("From e-mail", icon: "envelope", .fromMail)
                ForEach(settings.data.taskCategories, id: \.self) { c in
                    chip(LocalizedStringKey(c), icon: "folder", .category(c), count: live.filter { !$0.isDone && $0.category == c }.count)
                }
                Button { managingCategories = true } label: {
                    Image(systemName: "slider.horizontal.3").padding(8)
                }
                .accessibilityLabel(Text("Categories"))
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(_ title: LocalizedStringKey, icon: String, _ value: TaskFilter, count: Int? = nil) -> some View {
        let selected = filter == value
        return Button { withAnimation { filter = value } } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
                if let count, count > 0 { Text(count, format: .number).foregroundStyle(selected ? .white.opacity(0.8) : theme.secondaryText) }
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? .white : theme.text)
            .background(selected ? theme.accent : theme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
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
                HStack(spacing: 10) {
                    if let due = task.dueDate {
                        Label(settings.format(due), systemImage: "calendar")
                            .foregroundStyle(due < .now && !task.isDone ? .red : theme.secondaryText)
                    }
                    if !task.category.isEmpty {
                        Label(task.category, systemImage: "folder").foregroundStyle(theme.accent)
                    }
                }
                .font(.caption)
                if let subject = task.sourceSubject {
                    if let uid = task.sourceMessageUID, let url = URL(string: DeepLink.mail(uid)) {
                        // Tapping the e-mail line opens the e-mail; the rest of the row opens the task.
                        Button { _ = NotificationRouter.shared.open(url) } label: {
                            Label(subject, systemImage: "envelope")
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(theme.accent)
                        }
                        .buttonStyle(.borderless)
                    } else {
                        Label(subject, systemImage: "envelope")
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(theme.secondaryText)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { if !editMode.isEditing { editing = TaskDraft(editing: task) } }
        .swipeActions {
            Button(role: .destructive) { remove([task]) } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            Button { editing = TaskDraft(editing: task) } label: { Label("Edit", systemImage: "pencil") }
            Menu {
                ForEach(settings.data.taskCategories, id: \.self) { c in
                    Button(c) { task.category = c; try? context.save() }
                }
                Button("No category") { task.category = ""; try? context.save() }
            } label: { Label("Category", systemImage: "folder") }
            Button(role: .destructive) { remove([task]) } label: { Label("Delete", systemImage: "trash") }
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

    private func delete(_ list: [TaskItem], at offsets: IndexSet) {
        remove(offsets.map { list[$0] })
    }

    /// Moves tasks to Recently deleted (removed for good after the chosen number of days).
    private func remove(_ items: [TaskItem]) {
        withAnimation {
            for t in items { t.deletedAt = .now }
        }
        try? context.save()
        Task { await NotificationService.shared.rescheduleTasks(context: context) }
    }

    private func setCategory(_ c: String) {
        for t in tasks where selection.contains(t.id) { t.category = c }
        try? context.save()
        editMode = .inactive
        selection = []
    }

    private func addQuick() {
        let title = newTitle.trimmed
        guard !title.isEmpty else { return }
        let task = TaskItem(title: title)
        task.category = currentCategory
        context.insert(task)
        if settings.data.syncTasksToReminders {
            task.reminderID = try? calendar.addReminder(title: title, notes: nil, due: nil)
        }
        try? context.save()
        newTitle = ""
    }
}

/// Add, rename, reorder and delete task categories.
struct TaskCategoriesView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ForEach(s.data.taskCategories.indices, id: \.self) { i in
                    TextField("Name", text: $s.data.taskCategories[i])
                }
                .onMove { s.data.taskCategories.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { s.data.taskCategories.remove(atOffsets: $0) }
                HStack {
                    TextField("New category", text: $newName).onSubmit(add)
                    Button(action: add) { Image(systemName: "plus.circle.fill") }.disabled(newName.trimmed.isEmpty)
                }
            } footer: {
                Text("Deleting a category keeps its tasks; they just lose the label.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { EditButton() }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }

    private func add() {
        let name = newName.trimmed
        guard !name.isEmpty, !settings.data.taskCategories.contains(name) else { return }
        settings.data.taskCategories.append(name)
        newName = ""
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
                    Picker("Category", selection: $draft.category) {
                        Text("No category").tag("")
                        ForEach(settings.data.taskCategories, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                }
                .listRowBackground(theme.surface)
                if let task = draft.existing {
                    Section {
                        Button("Delete task", role: .destructive) {
                            task.deletedAt = .now
                            try? context.save()
                            dismiss()
                        }
                    }
                    .listRowBackground(theme.surface)
                }
                if let subject = draft.sourceSubject {
                    Section("From e-mail") {
                        if let uid = draft.sourceUID, let url = URL(string: DeepLink.mail(uid)) {
                            Button {
                                dismiss()
                                // Open after the sheet has gone, so the mail tab can show it.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { _ = NotificationRouter.shared.open(url) }
                            } label: {
                                HStack {
                                    Label(subject, systemImage: "envelope").foregroundStyle(theme.accent)
                                    Spacer()
                                    Image(systemName: "arrow.up.forward.square").foregroundStyle(theme.accent)
                                }
                            }
                        } else {
                            Label(subject, systemImage: "envelope")
                        }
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
        task.category = draft.category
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
