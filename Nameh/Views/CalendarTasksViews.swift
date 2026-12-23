import SwiftUI
import SwiftData
import EventKit

// MARK: - Calendar

struct CalendarScreen: View {
    @Environment(CalendarService.self) private var service
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var calendar
    @Environment(\.layoutDirection) private var layoutDirection
    @Query(sort: \TaskItem.createdAt) private var allTasks: [TaskItem]
    @AppStorage("calendar.mode") private var modeRaw = CalendarMode.day.rawValue
    @State private var date = Date()
    @State private var showEditor = false
    @State private var davTarget: DavTarget?
    @State private var davEvents: [DavEvent] = []
    @State private var loadingDav = false
    @State private var rangeItems: [AgendaItem] = []
    @State private var selectedDay: Date?
    @State private var choosingCalendar = false
    /// An iOS calendar event being edited in the system editor.
    @State private var editingEvent: EventRef?
    /// A CalDAV event being edited.
    @State private var editingDav: DavEdit?
    @State private var reporting: ReportPrefill?
    @State private var addedTask: String?
    @Environment(\.modelContext) private var context
    private var dav: DavStore { .shared }
    private var mode: CalendarMode { CalendarMode(rawValue: modeRaw) ?? .day }

    /// Tasks with a due date in a span of time, shown next to events.
    private func tasks(in range: DateInterval) -> [AgendaItem] {
        allTasks.filter { task in
            guard task.deletedAt == nil, let due = task.dueDate else { return false }
            return due >= range.start && due < range.end
        }
        .map { AgendaItem(task: $0, calendar: calendar) }
    }

    /// Events from iOS calendars and from calendars added in Nameh, in one list (without hidden calendars).
    private var items: [AgendaItem] {
        let ek = service.eventsAccess ? visible(service.events).map(AgendaItem.init) : []
        let day = CalendarMode.day.interval(for: date, calendar: calendar)
        return (ek + visible(davEvents).map(AgendaItem.init) + tasks(in: day))
            .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    /// Leaves out the calendars unticked in the Calendars list.
    private func visible(_ events: [EKEvent]) -> [EKEvent] {
        guard !settings.data.hiddenCalendars.isEmpty else { return events }
        return events.filter { !settings.isHidden(calendarID: $0.calendar?.calendarIdentifier) }
    }

    private func visible(_ events: [DavEvent]) -> [DavEvent] {
        guard !settings.data.hiddenCalendars.isEmpty else { return events }
        return events.filter { !settings.isHidden(calendarID: DavCalendarKey.key($0)) }
    }

    @State private var showCalendars = false

    var body: some View {
        Group {
            if Platform.isMac { macLayout } else { phoneLayout }
        }
        .sheet(isPresented: $showCalendars) {
            CalendarVisibilitySheet()
                .environment(\.theme, theme)
                .environment(settings)
                .environment(service)
        }
        .onChange(of: settings.data.hiddenCalendars) { reload() }
        .sheet(isPresented: $showEditor) {
            EventEditView(store: service.store, title: "") { showEditor = false; reload() }
                .ignoresSafeArea()
        }
        .sheet(item: $davTarget) { target in
            DavEventEditor(target: target) { reload() }
                .environment(\.theme, theme)
                .environment(settings)
        }
        .sheet(item: $editingEvent) { ref in
            EventEditView(store: service.store, title: ref.event.title ?? "", event: ref.event) { editingEvent = nil; reload() }
                .ignoresSafeArea()
        }
        .sheet(item: $editingDav) { edit in
            DavEventEditor(target: edit.target, editing: edit.event) { reload() }
                .environment(\.theme, theme)
                .environment(settings)
        }
        .sheet(item: $reporting) { prefill in
            ReportEntrySheet(prefill: prefill)
                .environment(\.theme, theme)
                .environment(settings)
                .environment(service)
        }
        .overlay(alignment: .bottom) {
            if let addedTask {
                Label(addedTask, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task { try? await Task.sleep(for: .seconds(2)); withAnimation { self.addedTask = nil } }
            }
        }
        .environment(\.eventAction, handle)
        .confirmationDialog("New event", isPresented: $choosingCalendar, titleVisibility: .visible) {
            if service.eventsAccess {
                Button("iOS calendars") { showEditor = true }
            }
            ForEach(dav.writableCalendars, id: \.1.url) { account, collection in
                Button(collection.name) { davTarget = DavTarget(account: account, collection: collection, date: selectedDay ?? date) }
            }
        }
        .task { service.refreshStatus(); reload() }
        .onChange(of: date) { reload() }
        .onChange(of: modeRaw) { reload() }
        .onChange(of: NotificationRouter.shared.eventDate, initial: true) { _, new in
            guard let new else { return }
            NotificationRouter.shared.eventDate = nil
            date = new
            modeRaw = CalendarMode.day.rawValue
        }
        .onAppCommand(pending: [.newEvent, .calendarToday, .calendarBack, .calendarForward]) { command in
            switch command {
            case .newEvent: newEvent()
            case .calendarToday: withAnimation { date = .now; selectedDay = nil }
            case .calendarBack: withAnimation { date = mode.step(date, by: -1, calendar: calendar); selectedDay = nil }
            case .calendarForward: withAnimation { date = mode.step(date, by: 1, calendar: calendar); selectedDay = nil }
            default: break
            }
        }
    }

    /// iPhone and iPad.
    private var phoneLayout: some View {
        NavigationStack {
            Group {
                if mode == .day {
                    dayList
                } else {
                    VStack(spacing: 0) {
                        CalendarPager(title: pageTitle,
                                      back: { withAnimation { date = mode.step(date, by: -1, calendar: calendar) } },
                                      forward: { withAnimation { date = mode.step(date, by: 1, calendar: calendar) } })
                        rangeView
                    }
                    .background(theme.background)
                    .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
                        let forward = (value.translation.width < 0) != (layoutDirection == .rightToLeft)
                        withAnimation { date = mode.step(date, by: forward ? 1 : -1, calendar: calendar) }
                    })
                }
            }
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(mode == .day ? .automatic : .inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Today") { date = .now; selectedDay = nil }
                    // Like Apple's Calendar: tick which calendars show.
                    Button { showCalendars = true } label: { Text("Calendars") }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("View", selection: $modeRaw) {
                            ForEach(CalendarMode.allCases) { m in
                                Label(m.title, systemImage: m.icon).tag(m.rawValue)
                            }
                        }
                        Divider()
                        FirstWeekdayPicker().pickerStyle(.menu)
                        Divider()
                        ModuleHelpButton(module: .calendar)
                    } label: { Image(systemName: mode.icon) }
                    .accessibilityLabel(Text("View"))
                }
                ToolbarItem(placement: .primaryAction) { addButton }
            }
        }
    }

    /// New event: straight into the only calendar there is, or a choice of calendars.
    private func newEvent() {
        if dav.writableCalendars.isEmpty {
            if service.eventsAccess { showEditor = true } else { Task { await service.requestAccess(); reload() } }
        } else {
            choosingCalendar = true
        }
    }

    // MARK: Mac

    /// Mac: a sidebar with a small month and the chosen day's agenda; the calendar itself fills the window.
    private var macLayout: some View {
        NavigationSplitView {
            macSidebar
                .macSolidBars(theme)
                .macColumnWidth(min: 230, ideal: 270, max: 340)
        } detail: {
            VStack(spacing: 0) {
                macHeader
                Divider()
                macContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(theme.background)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var macSidebar: some View {
        let day = selectedDay ?? date
        let agenda = AgendaItem.on(day, in: rangeItems, calendar: calendar)
        return List {
            Section {
                DatePicker("Date", selection: Binding(get: { selectedDay ?? date }, set: { date = $0; selectedDay = nil }),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
            }
            Section {
                accessPrompt
                if agenda.isEmpty {
                    Text("No events").foregroundStyle(theme.secondaryText)
                } else {
                    ForEach(agenda) { item in
                        Button { open(item) } label: { EventRow(item: item) }
                            .buttonStyle(.plain)
                            .eventMenu(item)
                    }
                }
            } header: {
                Text(settings.format(day, date: .complete, time: .omitted))
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Calendar")
    }

    private var macHeader: some View {
        HStack(spacing: 14) {
            Text(verbatim: macTitle)
                .font(.system(size: 22, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 12)
            Button { showCalendars = true } label: {
                Label("Calendars", systemImage: "checklist")
            }
            .buttonStyle(.bordered)
            .help(Text("Choose which calendars show"))
            HStack(spacing: 2) {
                Button { withAnimation { date = mode.step(date, by: -1, calendar: calendar); selectedDay = nil } } label: {
                    Image(systemName: "chevron.backward").frame(width: 28, height: 24)
                }
                .help(Text("Previous"))
                Button("Today") { withAnimation { date = .now; selectedDay = nil } }
                Button { withAnimation { date = mode.step(date, by: 1, calendar: calendar); selectedDay = nil } } label: {
                    Image(systemName: "chevron.forward").frame(width: 28, height: 24)
                }
                .help(Text("Next"))
            }
            .buttonStyle(.bordered)
            Picker("View", selection: $modeRaw) {
                ForEach(CalendarMode.allCases) { m in Text(m.title).tag(m.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var macTitle: String {
        switch mode {
        case .day: return settings.format(date, date: .complete, time: .omitted)
        default: return pageTitle
        }
    }

    @ViewBuilder private var macContent: some View {
        let range = mode.interval(for: date, calendar: calendar)
        switch mode {
        case .day:
            TimeGridView(days: [calendar.startOfDay(for: date)], items: rangeItems, onOpenDay: { _ in }, onTap: open)
        case .threeDay, .week:
            TimeGridView(days: days(in: range), items: rangeItems, onOpenDay: openDay, onTap: open)
        case .month:
            MacMonthGrid(month: date, items: rangeItems, selected: selectedDay,
                         onSelect: { selectedDay = $0 }, onOpen: openDay, onTap: open)
        case .schedule:
            List {
                accessPrompt.listRowBackground(theme.surface)
                AgendaDaySections(range: range, items: rangeItems, onOpenDay: openDay, onTap: open)
            }
            .themedList(theme)
        case .year:
            YearHeatmapView(year: date, items: rangeItems) { month in
                date = month
                modeRaw = CalendarMode.month.rawValue
            }
        }
    }

    @ViewBuilder private var addButton: some View {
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
                    Button { davTarget = DavTarget(account: account, collection: collection, date: selectedDay ?? date) } label: {
                        Text(verbatim: collection.name)
                    }
                }
            } label: { Image(systemName: "plus") }
            .accessibilityLabel(Text("New event"))
        }
    }

    private var dayList: some View {
        List {
            // One compact row instead of a month that fills half the screen; tap the date for the month.
            Section {
                HStack {
                    Button { withAnimation { date = calendar.date(byAdding: .day, value: -1, to: date) ?? date } } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(Text("Previous"))
                    Spacer()
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                    Spacer()
                    Button { withAnimation { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date } } label: {
                        Image(systemName: "chevron.forward")
                    }
                    .accessibilityLabel(Text("Next"))
                }
                .buttonStyle(.borderless)
            }
            .listRowBackground(theme.surface)

            Section {
                accessPrompt
                if items.isEmpty {
                    if loadingDav { ProgressView() } else if service.eventsAccess || dav.hasCalendars {
                        Text("No events").foregroundStyle(theme.secondaryText)
                    }
                } else {
                    ForEach(items) { item in
                        Button { open(item) } label: { EventRow(item: item) }
                            .buttonStyle(.plain)
                            .eventMenu(item)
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
    }

    @ViewBuilder private var accessPrompt: some View {
        if !service.eventsAccess {
            VStack(alignment: .leading, spacing: 8) {
                Text("Allow calendar access to see events from iCloud, Google, Exchange and CalDAV accounts.")
                    .font(.callout)
                Button("Allow access") { Task { await service.requestAccess(); reload() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private var rangeView: some View {
        let range = mode.interval(for: date, calendar: calendar)
        switch mode {
        case .day:
            EmptyView()
        case .threeDay, .week:
            TimeGridView(days: days(in: range), items: rangeItems, onOpenDay: openDay, onTap: open)
        case .month:
            ScrollViewReader { proxy in
                List {
                    Section {
                        MonthGridView(month: date, items: rangeItems, selected: selectedDay) { day in
                            // A second tap on the chosen day shows the whole month again.
                            withAnimation {
                                if let selected = selectedDay, calendar.isDate(selected, inSameDayAs: day) {
                                    selectedDay = nil
                                } else {
                                    selectedDay = day
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        // The month opens on a day (today, or the day shown before), with that day's events below.
                        .onAppear {
                            guard selectedDay == nil else { return }
                            selectedDay = calendar.isDate(date, equalTo: .now, toGranularity: .month) ? calendar.startOfDay(for: .now) : date
                        }
                    }
                    .listRowBackground(theme.surface)
                    accessPrompt.listRowBackground(theme.surface)
                    if let selected = selectedDay, let dayRange = calendar.dateInterval(of: .day, for: selected) {
                        // Only the chosen day.
                        let entries = AgendaItem.on(selected, in: rangeItems, calendar: calendar)
                        Section {
                            if entries.isEmpty {
                                Text("Nothing planned on this day.").foregroundStyle(theme.secondaryText)
                            }
                            ForEach(entries) { item in
                                Button { open(item) } label: { EventRow(item: item) }
                                    .buttonStyle(.plain)
                                    .eventMenu(item)
                            }
                            Button { withAnimation { selectedDay = nil } } label: {
                                Label("Show the whole month", systemImage: "list.bullet")
                            }
                        } header: {
                            Button { openDay(dayRange.start) } label: {
                                HStack {
                                    Text(verbatim: settings.format(selected, date: .complete, time: .omitted))
                                    if calendar.isDateInToday(selected) { Text("Today").foregroundStyle(theme.accent) }
                                }
                            }
                        }
                        .listRowBackground(theme.surface)
                        .id(dayRange.start)
                    } else {
                        AgendaDaySections(range: calendar.dateInterval(of: .month, for: date) ?? range,
                                          items: rangeItems, onOpenDay: openDay, onTap: open)
                    }
                }
                .themedList(theme)
                .refreshable { dav.invalidate(); reload() }
            }
        case .schedule:
            List {
                accessPrompt.listRowBackground(theme.surface)
                AgendaDaySections(range: range, items: rangeItems, onOpenDay: openDay, onTap: open)
            }
            .themedList(theme)
            .refreshable { dav.invalidate(); reload() }
        case .year:
            YearHeatmapView(year: date, items: rangeItems) { month in
                date = month
                modeRaw = CalendarMode.month.rawValue
            }
        }
    }

    private var pageTitle: String {
        let range = mode.interval(for: date, calendar: calendar)
        let last = range.end.addingTimeInterval(-1)
        switch mode {
        case .month: return date.formatted(settings.dateStyle.month(.wide).year())
        case .year: return date.formatted(settings.dateStyle.year())
        case .schedule:
            return String(app: "From \(settings.format(range.start, date: .abbreviated, time: .omitted))")
        default:
            return "\(range.start.formatted(settings.dateStyle.day().month(.abbreviated))) – \(last.formatted(settings.dateStyle.day().month(.abbreviated).year()))"
        }
    }

    private func days(in range: DateInterval) -> [Date] {
        var list: [Date] = []
        var d = range.start
        while d < range.end, list.count < 7 {
            list.append(d)
            d = calendar.date(byAdding: .day, value: 1, to: d) ?? range.end
        }
        return list
    }

    private func openDay(_ day: Date) {
        date = day
        modeRaw = CalendarMode.day.rawValue
    }

    private func open(_ item: AgendaItem) {
        if let id = item.taskID, let url = URL(string: DeepLink.task(id)) {
            _ = NotificationRouter.shared.open(url)
        } else if Platform.isMac {
            // The sidebar lists the day with the event's details.
            if selectedDay.map({ calendar.isDate($0, inSameDayAs: item.start) }) == true && item.canEdit {
                handle(item, .edit)
            } else {
                selectedDay = item.start
            }
        } else if mode != .day {
            openDay(item.start)
        } else if item.canEdit {
            handle(item, .edit)
        }
    }

    /// Edit, add to tasks, add to report or delete an event (from its context menu).
    private func handle(_ item: AgendaItem, _ action: EventAction) {
        switch action {
        case .edit:
            if let ek = item.ek {
                editingEvent = EventRef(event: ek)
            } else if let event = item.dav,
                      let account = dav.accounts.first(where: { $0.id == event.accountID }),
                      let collection = account.collections.first(where: { $0.name == event.calendarName }) ?? account.collections.first {
                editingDav = DavEdit(target: DavTarget(account: account, collection: collection, date: event.start), event: event)
            }
        case .task:
            var notes: [String] = []
            notes.append(item.allDay ? settings.format(item.start, date: .complete, time: .omitted)
                                     : "\(settings.format(item.start, date: .complete, time: .shortened)) – \(settings.format(item.end, date: .omitted, time: .shortened))")
            if let location = item.location, !location.isEmpty { notes.append(location) }
            let task = TaskItem(title: item.title, notes: notes.joined(separator: "\n"), dueDate: calendar.startOfDay(for: item.start))
            context.insert(task)
            try? context.save()
            withAnimation { addedTask = String(app: "Added to tasks") }
        case .report:
            let minutes = max(5, Int(item.end.timeIntervalSince(item.start) / 60))
            let link = ReportLink(kind: .event, ref: item.ek?.eventIdentifier ?? item.dav?.uid ?? item.id, title: item.title,
                                  date: item.start, detail: item.calendarName)
            reporting = ReportPrefill(title: item.title, note: item.location ?? "", links: [link],
                                      end: item.allDay ? .now : item.end, minutes: item.allDay ? nil : min(minutes, 24 * 60))
        case .delete:
            if let ek = item.ek {
                try? service.store.remove(ek, span: .thisEvent, commit: true)
                reload()
            } else if let event = item.dav {
                Task { try? await dav.deleteEvent(event); reload() }
            }
        }
    }

    private func reload() {
        // The Mac shows the day on an hour grid too, so it loads it like the other views.
        if mode == .day && !Platform.isMac {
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
        } else {
            let range = mode.interval(for: date, calendar: calendar)
            let ek = visible(service.events(from: range.start, to: range.end)).map(AgendaItem.init)
            let local = ek + tasks(in: range)
            rangeItems = local
            guard dav.hasCalendars else { return }
            let requested = (modeRaw, date)
            Task {
                let list = await dav.events(from: range.start, to: range.end)
                guard requested == (modeRaw, date) else { return }
                rangeItems = local + visible(list).filter { $0.end > range.start }.map(AgendaItem.init)
            }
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
    /// The event of an iOS calendar (iCloud, Google, Exchange … added in the system Settings).
    var ek: EKEvent?
    /// Set for a task shown at its due date.
    var taskID: UUID?
    var done = false

    init(_ e: EKEvent) {
        id = (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)"
        title = e.title ?? ""
        start = e.startDate
        end = e.endDate
        allDay = e.isAllDay
        location = e.location
        color = Color(cgColor: e.calendar.cgColor)
        calendarName = e.calendar.title
        ek = e
    }

    /// Events of a calendar that can be changed (not birthdays, holidays or subscribed calendars).
    var canEdit: Bool {
        if dav != nil { return true }
        return ek?.calendar.allowsContentModifications == true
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

    init(task: TaskItem, calendar cal: Calendar) {
        let due = task.dueDate ?? .now
        id = "task-" + task.id.uuidString
        title = task.title
        let midnight = cal.startOfDay(for: due) == due
        allDay = midnight
        start = midnight ? due : due
        end = midnight ? (cal.date(byAdding: .day, value: 1, to: due) ?? due) : due.addingTimeInterval(1800)
        location = nil
        color = .orange
        calendarName = String(app: "Task")
        taskID = task.id
        done = task.isDone
    }
}

struct EventRow: View {
    let item: AgendaItem
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(item.color)
                .frame(width: 4)
            if item.taskID != nil {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").foregroundStyle(item.color)
            }
            VStack(alignment: .leading, spacing: 3) {
                BidiText(item.title).appFont(.body, weight: .medium)
                    .strikethrough(item.done)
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

/// An EKEvent for `.sheet(item:)`.
struct EventRef: Identifiable {
    let event: EKEvent
    var id: ObjectIdentifier { ObjectIdentifier(event) }
}

struct DavEdit: Identifiable {
    let target: DavTarget
    let event: DavEvent
    var id: String { event.id }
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
    /// An event to change instead of a new one.
    var editing: DavEvent? = nil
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
                    TextField("Title", text: $title).dictation($title)
                    TextField("Location", text: $location).dictation($location)
                }
                .listRowBackground(theme.surface)
                Section {
                    Toggle("All day", isOn: $allDay)
                    DatePicker("Starts", selection: $start, displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                }
                .listRowBackground(theme.surface)
                Section("Notes") {
                    TextEditor(text: $notes).frame(minHeight: 80).dictation($notes)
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
                        Button(editing == nil ? "Add" : "Save") { Task { await save() } }.disabled(title.trimmed.isEmpty)
                    }
                }
            }
            .onAppear {
                if let editing {
                    title = editing.title
                    location = editing.location ?? ""
                    notes = editing.notes ?? ""
                    allDay = editing.allDay
                    start = editing.start
                    // All-day events end at midnight after their last day.
                    end = editing.allDay ? max(editing.start, editing.end.addingTimeInterval(-1)) : editing.end
                    return
                }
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
            if let editing {
                try await DavStore.shared.updateEvent(editing, title: title.trimmed, start: s, end: e, allDay: allDay,
                                                      location: location, notes: notes)
            } else {
                try await DavStore.shared.createEvent(account: target.account, collection: target.collection, title: title.trimmed,
                                                      start: s, end: e, allDay: allDay, location: location, notes: notes)
            }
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
    var heat = 0.0
    var hasReminder = false
    var remindAt: Date = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now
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
        hasReminder = task.remindAt != nil
        remindAt = task.remindAt ?? remindAt
        heat = task.heat
        sourceUID = task.sourceMessageUID
        sourceSubject = task.sourceSubject
        existing = task
    }
}

/// Smart lists shown as chips above the task list.
enum TaskFilter: Hashable {
    case all, today, upcoming, overdue, important, fromMail
}

struct TasksScreen: View {
    var section: Binding<String>? = nil
    @Query(sort: \TaskItem.createdAt, order: .reverse) private var tasks: [TaskItem]
    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendar
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var newTitle = ""
    @FocusState private var quickFocused: Bool
    @State private var editing: TaskDraft?
    @State private var showDone = false
    @State private var showCancelled = false
    @State private var reporting: ReportPrefill?
    @State private var filter: TaskFilter = .all
    @State private var selection = Set<UUID>()
    @State private var editMode: EditMode = .inactive
    @State private var showTrash = false
    @State private var showAI = false
    @State private var query = ""
    @State private var searching = false
    @State private var showBarSettings = false
    /// Finished tasks shown in the list; older ones are on their own page, month by month.
    private let recentDone = 15

    private func matches(_ t: TaskItem) -> Bool {
        if !query.trimmed.isEmpty && !t.matches(query) { return false }
        let cal = Calendar.current
        switch filter {
        case .all: return true
        case .today: return t.dueDate.map { cal.isDateInToday($0) || $0 < .now } ?? false
        case .upcoming: return t.dueDate.map { $0 > .now } ?? false
        case .overdue: return t.dueDate.map { $0 < .now } ?? false
        case .important: return t.heat >= 0.45
        case .fromMail: return t.sourceMessageUID != nil
        }
    }

    /// Tasks that are not in Recently deleted.
    private var live: [TaskItem] { tasks.filter { $0.deletedAt == nil } }
    private var trashed: [TaskItem] { tasks.filter { $0.deletedAt != nil } }

    /// Hottest flame first; within the same level the earliest due date.
    private var open: [TaskItem] {
        live.filter { !$0.isDone && matches($0) }.sorted(by: Self.hotterFirst)
    }
    /// Finished tasks, the last finished first; cancelled ones (double-tap) have their own list.
    private var done: [TaskItem] { finished(live.filter { $0.isDone && !$0.isCancelled && matches($0) }) }
    private var cancelled: [TaskItem] { finished(live.filter { $0.isCancelled && matches($0) }) }

    private func finished(_ list: [TaskItem]) -> [TaskItem] {
        list.sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    private static func hotterFirst(_ a: TaskItem, _ b: TaskItem) -> Bool {
        if a.priority != b.priority { return a.priority > b.priority }
        let dueA = a.dueDate ?? .distantFuture, dueB = b.dueDate ?? .distantFuture
        if dueA != dueB { return dueA < dueB }
        return a.heat > b.heat
    }

    @AppStorage(SuggestionVisibility.key) private var hiddenSuggestionsRaw = ""
    private var hiddenSuggestions: Int {
        let hidden = SuggestionVisibility.ids(hiddenSuggestionsRaw)
        return MemoryService.shared.suggestions.filter { hidden.contains($0.id) }.count
    }

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            List(selection: $selection) {
                Section {
                    filterChips
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                if filter == .all && !editMode.isEditing && settings.data.aiInTasks { TaskSuggestionsSection() }

                Section {
                    HStack {
                        // Adds what was typed; with nothing typed it puts the cursor into the field.
                        Button {
                            if newTitle.trimmed.isEmpty { quickFocused = true } else { addQuick() }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(theme.accent)
                                .frame(minWidth: 30, minHeight: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Add task"))
                        TextField("New task", text: $newTitle)
                            .focused($quickFocused)
                            .onSubmit(addQuick)
                            .submitLabel(.done)
                            .dictation($newTitle)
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

                if !editMode.isEditing { ServerTaskSections(query: query) }

                if !done.isEmpty {
                    Section(isExpanded: searching || !query.isEmpty ? .constant(true) : $showDone) {
                        let shownDone = query.isEmpty ? Array(done.prefix(recentDone)) : done
                        ForEach(shownDone) { row($0).tag($0.id) }
                            .onDelete { delete(shownDone, at: $0) }
                        if shownDone.count < done.count {
                            NavigationLink {
                                FinishedTasksArchive(tasks: Array(done.dropFirst(recentDone))) { editing = TaskDraft(editing: $0) }
                            } label: {
                                Label("Older completed tasks (\(done.count - recentDone))", systemImage: "archivebox")
                            }
                        }
                        Button(role: .destructive) { remove(done) } label: {
                            Label("Delete completed tasks", systemImage: "trash")
                        }
                    } header: { Text("Completed") }
                    .listRowBackground(theme.surface)
                }

                if !cancelled.isEmpty {
                    Section(isExpanded: $showCancelled) {
                        ForEach(cancelled) { row($0).tag($0.id) }
                            .onDelete { delete(cancelled, at: $0) }
                        Button(role: .destructive) { remove(cancelled) } label: {
                            Label("Delete cancelled tasks", systemImage: "trash")
                        }
                    } header: { Text("Cancelled") }
                    .listRowBackground(theme.surface)
                }
            }
            .listStyle(.sidebar)
            .themedList(theme)
            .scrollDismissesKeyboard(.interactively)
            .searchableWithCancel(text: $query, isPresented: $searching, prompt: Text("Search tasks"))
            .workFloatingBar(show: settings.data.showTasksBar && !editMode.isEditing && !searching,
                             items: settings.data.tasksBar.compactMap(TaskBarAction.init(rawValue:))
                                .filter { $0 != .suggest || settings.data.aiInTasks }
                                .map { WorkFloatingBar.Item(id: $0.rawValue, title: $0.title, icon: $0.icon) },
                             action: barAction, customize: { showBarSettings = true })
            .environment(\.editMode, $editMode)
            .navigationTitle("Tasks")
            .navigationBarTitleDisplayMode(section == nil ? .automatic : .inline)
            .sectionSwitcher(section, hidden: editMode.isEditing)
            .onAppCommand(pending: [.newTask]) { if $0 == .newTask { editing = TaskDraft() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if editMode.isEditing {
                        Button("Done") { withAnimation { editMode = .inactive; selection = [] } }
                    } else {
                        Button { showTrash = true } label: { Label("Deleted", systemImage: trashed.isEmpty ? "trash" : "trash.fill").labelStyle(.detail) }
                            .accessibilityLabel(Text("Recently deleted"))
                    }
                }
                if !editMode.isEditing {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { editing = TaskDraft() } label: { Image(systemName: "plus") }
                            .accessibilityLabel(Text("New task"))
                        Menu {
                            if settings.data.aiInTasks {
                                Button {
                                    Task { await MemoryService.shared.run(context: context, calendar: calendar, force: true) }
                                } label: { Label("Suggest tasks", systemImage: "sparkles") }
                                .disabled(MemoryService.shared.running)
                                // Brings back the suggestions put away with "Hide all".
                                if hiddenSuggestions > 0 {
                                    Button {
                                        withAnimation { SuggestionVisibility.showAll(); hiddenSuggestionsRaw = "" }
                                    } label: {
                                        Label("Show AI suggestions (\(hiddenSuggestions))", systemImage: "eye")
                                    }
                                }
                            }
                            Button { showBarSettings = true } label: { Label("Floating bar…", systemImage: "capsule") }
                            Button { withAnimation { editMode = .active; selection = [] } } label: {
                                Label("Select tasks", systemImage: "checkmark.circle")
                            }
                            Button { showTrash = true } label: {
                                Label(trashed.isEmpty ? "Recently deleted" : "Recently deleted (\(trashed.count))", systemImage: "trash")
                            }
                            Picker(selection: $s.data.tasksSizeByImportance) {
                                Text("Off").tag(0)
                                Text("Long lists").tag(1)
                                Text("Always").tag(2)
                            } label: {
                                Label("Size tasks by importance", systemImage: "textformat.size")
                            }
                            .pickerStyle(.menu)
                            Divider()
                            Button { showAI = true } label: { Label("AI settings", systemImage: "gearshape") }
                            ModuleHelpButton(module: .tasks)
                        } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel(Text("More"))
                    }
                }
                if editMode.isEditing {
                    ToolbarItemGroup(placement: .bottomBar) {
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
            .suggestionPreviews()
            .sheet(item: $editing) { TaskEditorSheet(draft: $0) }
            .sheet(item: $reporting) { prefill in
                ReportEntrySheet(prefill: prefill)
                    .environment(\.theme, theme)
                    .environment(settings)
                    .environment(calendar)
            }
            // The widget's + button.
            .onChange(of: NotificationRouter.shared.newTask, initial: true) { _, new in
                guard new else { return }
                NotificationRouter.shared.newTask = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editing = TaskDraft() }
            }
            .onChange(of: NotificationRouter.shared.taskID, initial: true) { _, id in
                guard let id else { return }
                NotificationRouter.shared.taskID = nil
                if let task = tasks.first(where: { $0.id == id }) {
                    if task.isCancelled { showCancelled = true } else if task.isDone { showDone = true }
                    filter = .all
                    editing = TaskDraft(editing: task)
                }
            }
            .sheet(isPresented: $showAI) { AISettingsSheet().environment(\.theme, theme).environment(settings) }
            .sheet(isPresented: $showBarSettings) { WorkSettingsSheet(page: .tasks).environment(\.theme, theme).environment(settings) }
            .sheet(isPresented: $showTrash) {
                TrashListView(items: trashed.map { TrashItem(id: $0.id, title: $0.title, deletedAt: $0.deletedAt ?? .now) },
                              restore: { id in tasks.first { $0.id == id }?.deletedAt = nil; try? context.save() },
                              purge: { id in if let t = tasks.first(where: { $0.id == id }) { context.delete(t) }; try? context.save() })
                    .environment(\.theme, theme)
            }
        }
    }

    private func barAction(_ id: String) {
        switch TaskBarAction(rawValue: id) {
        case .add: editing = TaskDraft()
        case .search: searching = true
        case .suggest: Task { await MemoryService.shared.run(context: context, calendar: calendar, force: true) }
        case .select: withAnimation { editMode = .active; selection = [] }
        case .trash: showTrash = true
        case .settings: showBarSettings = true
        case nil: break
        }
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

    private func setReminder(_ task: TaskItem, _ date: Date?) {
        task.remindAt = date
        try? context.save()
        TaskReminders.changed(context: context)
    }

    private func row(_ task: TaskItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // One tap: done. Two taps: cancelled. Tapping a finished task opens it again.
            Image(systemName: task.isCancelled ? "xmark.circle.fill" : (task.isDone ? "checkmark.circle.fill" : "circle"))
                .font(.title3)
                .foregroundStyle(task.isCancelled || !task.isDone ? theme.secondaryText : theme.accent)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
                .gesture(TapGesture(count: 2).onEnded { cancel(task) }.exclusively(before: TapGesture().onEnded { toggle(task) }))
                .accessibilityElement()
                .accessibilityLabel(task.isDone ? Text("Mark as not done") : Text("Mark as done"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { toggle(task) }
                .accessibilityAction(named: Text("Cancel task")) { cancel(task) }

            VStack(alignment: .leading, spacing: 3) {
                BidiText(task.title)
                    .font(titleFont(task))
                    .strikethrough(task.isDone)
                    .italic(task.isCancelled)
                    .foregroundStyle(task.isDone || (sizeByImportance && task.heat < 0.15) ? theme.secondaryText : theme.text)
                HStack(spacing: 10) {
                    if let due = task.dueDate, !task.isDone {
                        Label(settings.format(due, time: .omitted), systemImage: "calendar")
                            .foregroundStyle(due < Calendar.current.startOfDay(for: .now) ? .red : theme.secondaryText)
                    }
                    if let at = task.remindAt, !task.isDone, at > .now {
                        Label(settings.format(at, date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated),
                              systemImage: "bell.fill")
                            .foregroundStyle(theme.accent)
                    }
                }
                .font(.caption)
                if task.isDone {
                    // Finished tasks: when they were added and when they were done or cancelled.
                    let short = settings.dateStyle.day().month(.abbreviated)
                    HStack(spacing: 10) {
                        Label(task.createdAt.formatted(short), systemImage: "plus.circle")
                        if let at = task.completedAt {
                            Label(at.formatted(short), systemImage: task.isCancelled ? "xmark.circle" : "checkmark.circle")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityElement(children: .combine)
                }
                if let subject = task.sourceSubject {
                    if let uid = task.sourceMessageUID, let url = URL(string: DeepLink.mail(uid, subject: task.sourceSubject)) {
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
            if !editMode.isEditing && !task.isDone {
                // The small bell: a reminder that rings at the chosen time.
                Menu {
                    ForEach(ReminderPreset.allCases) { preset in
                        Button(preset.title) { setReminder(task, preset.date) }
                    }
                    Button("Choose time…") { var d = TaskDraft(editing: task); d.hasReminder = true; editing = d }
                    if task.remindAt != nil {
                        Button("No reminder", role: .destructive) { setReminder(task, nil) }
                    }
                } label: {
                    let on = (task.remindAt ?? .distantPast) > .now
                    Image(systemName: on ? "bell.fill" : "bell")
                        .font(.subheadline)
                        .foregroundStyle(on ? theme.accent : theme.secondaryText.opacity(0.6))
                        .frame(width: 28, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Reminder"))
            }
            if !editMode.isEditing {
                FlameKnob(heat: task.heat, enabled: !task.isDone) { value in
                    withAnimation(.spring(duration: 0.35)) { task.heat = value }
                    try? context.save()
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if !editMode.isEditing { editing = TaskDraft(editing: task) } }
        .swipeActions {
            Button(role: .destructive) { remove([task]) } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            Button { editing = TaskDraft(editing: task) } label: { Label("Edit", systemImage: "pencil") }
            Menu {
                ForEach([1.0, 0.6, 0.3, 0.0], id: \.self) { level in
                    Button { withAnimation { task.heat = level }; try? context.save() } label: {
                        Label(FlameView.label(level), systemImage: task.heat == level ? "checkmark" : "flame")
                    }
                }
            } label: { Label("Importance", systemImage: "flame") }
            if !task.isDone {
                Menu {
                    ForEach(ReminderPreset.allCases) { preset in
                        Button(preset.title) { setReminder(task, preset.date) }
                    }
                    Button("Choose time…") { var d = TaskDraft(editing: task); d.hasReminder = true; editing = d }
                    if task.remindAt != nil {
                        Button("No reminder", role: .destructive) { setReminder(task, nil) }
                    }
                } label: { Label("Remind me", systemImage: "bell") }
            }
            Button { reporting = Self.prefill(task) } label: { Label("Add to report", systemImage: "chart.pie") }
            Button(role: .destructive) { remove([task]) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// The setting "Size tasks by importance": on always, or once the open list is long.
    private var sizeByImportance: Bool {
        switch settings.data.tasksSizeByImportance {
        case 2: return true
        case 1: return open.count >= 8
        default: return false
        }
    }

    /// Burning tasks large and bold, tasks that can wait small – one look shows what matters.
    private func titleFont(_ task: TaskItem) -> Font? {
        guard sizeByImportance, !task.isDone else { return nil }
        switch task.heat {
        case 0.75...: return .title3.weight(.bold)
        case 0.45..<0.75: return .body.weight(.semibold)
        case 0.15..<0.45: return .body
        default: return .subheadline
        }
    }

    /// A task as a report entry: its title, its notes as the description, and links to it and its e-mail.
    static func prefill(_ task: TaskItem) -> ReportPrefill {
        var links = [ReportLink(kind: .task, ref: task.id.uuidString, title: task.title, date: task.completedAt ?? task.dueDate)]
        if let uid = task.sourceMessageUID {
            links.append(ReportLink(kind: .email, ref: uid, title: task.sourceSubject ?? String(app: "E-mail")))
        }
        return ReportPrefill(title: task.title, note: task.notes, links: links, end: task.completedAt ?? .now)
    }

    private func toggle(_ task: TaskItem) {
        withAnimation {
            if task.isDone || task.isCancelled {
                task.isDone = false
                task.isCancelled = false
                task.completedAt = nil
            } else {
                task.isDone = true
                task.completedAt = .now
            }
        }
        TaskReportLog.logIfWanted(task, context: context)
        if let id = task.reminderID { calendar.setReminder(id: id, completed: task.isDone) }
        try? context.save()
    }

    /// Double-tap: the task will not be done; it moves to the list of cancelled tasks.
    private func cancel(_ task: TaskItem) {
        withAnimation {
            task.isCancelled = true
            task.isDone = true
            task.completedAt = .now
        }
        if let id = task.reminderID { calendar.setReminder(id: id, completed: true) }
        try? context.save()
        Task { await NotificationService.shared.rescheduleTasks(context: context) }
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
                        .dictation($draft.title)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...8)
                        .environment(\.layoutDirection, draft.notes.isRTL ? .rightToLeft : .leftToRight)
                        .dictation($draft.notes)
                }
                .listRowBackground(theme.surface)
                Section {
                    Toggle("Due date", isOn: $draft.hasDue.animation())
                    if draft.hasDue {
                        DatePicker("Due", selection: $draft.due, displayedComponents: .date)
                    }
                }
                .listRowBackground(theme.surface)
                Section {
                    Toggle(isOn: $draft.hasReminder.animation()) {
                        Label("Reminder", systemImage: "bell")
                    }
                    if draft.hasReminder {
                        DatePicker("Remind me", selection: $draft.remindAt)
                        HStack {
                            ForEach(ReminderPreset.allCases) { preset in
                                Button(preset.title) { draft.remindAt = preset.date }
                                    .buttonStyle(.bordered)
                                    .font(.caption)
                            }
                        }
                    }
                } footer: {
                    Text("At that time Nameh rings and shows the task, like a calendar alert.")
                }
                .listRowBackground(theme.surface)
                Section {
                    FlameSlider(heat: $draft.heat)
                        .padding(.vertical, 4)
                } footer: {
                    Text("Hotter tasks come first in the list.")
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
                        if let uid = draft.sourceUID, let url = URL(string: DeepLink.mail(uid, subject: draft.sourceSubject)) {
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
        task.dueDate = draft.hasDue ? Calendar.current.startOfDay(for: draft.due) : nil
        task.remindAt = draft.hasReminder ? draft.remindAt : nil
        if draft.existing == nil || abs(draft.heat - task.heat) > 0.001 { task.heat = draft.heat }
        task.sourceMessageUID = draft.sourceUID
        task.sourceSubject = draft.sourceSubject
        if draft.existing == nil {
            context.insert(task)
            if settings.data.syncTasksToReminders {
                task.reminderID = try? calendar.addReminder(title: task.title, notes: task.notes, due: task.dueDate)
            }
        }
        try? context.save()
        if task.remindAt != nil { TaskReminders.changed(context: context) }
        dismiss()
    }
}

/// Quick times for a task's reminder.
enum ReminderPreset: String, CaseIterable, Identifiable {
    case hour, evening, tomorrow
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .hour: "In 1 hour"
        case .evening: "This evening"
        case .tomorrow: "Tomorrow morning"
        }
    }
    var date: Date {
        let cal = Calendar.current
        switch self {
        case .hour: return Date.now.addingTimeInterval(3600)
        case .evening:
            let e = cal.date(bySettingHour: 18, minute: 0, second: 0, of: .now) ?? .now
            return e > .now ? e : Date.now.addingTimeInterval(3600)
        case .tomorrow:
            let t = cal.date(byAdding: .day, value: 1, to: .now) ?? .now
            return cal.date(bySettingHour: 9, minute: 0, second: 0, of: t) ?? t
        }
    }
}

/// Asks for permission when needed and plans the reminders again after a change.
@MainActor
enum TaskReminders {
    static func changed(context: ModelContext) {
        Task {
            let service = NotificationService.shared
            await service.refreshStatus()
            if service.status == .notDetermined { await service.requestPermission() }
            await service.rescheduleTasks(context: context)
        }
    }
}

// MARK: - Task lists on a server (CalDAV)

/// To-dos of CalDAV task lists (SOGo, Nextcloud, Fastmail …). They stay on the server: ticking one off or adding one
/// changes it there, so other programs see it too.
struct ServerTaskSections: View {
    var query: String = ""
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var newTitles: [String: String] = [:]
    @State private var showDone: Set<String> = []

    var body: some View {
        let store = DavStore.shared
        Group {
            ForEach(store.taskLists, id: \.1.id) { account, list in
                let q = query.trimmed.persianNormalized
                let all = store.tasks.filter { $0.accountID == account.id && $0.listURL == list.url }
                    .filter { q.isEmpty || $0.title.persianNormalized.localizedCaseInsensitiveContains(q) }
                let open = all.filter { !$0.done }
                let done = all.filter(\.done)
                Section {
                    ForEach(open) { row($0) }
                    if q.isEmpty {
                        HStack {
                            Image(systemName: "plus.circle").foregroundStyle(theme.accent)
                            TextField("New task", text: Binding(get: { newTitles[list.url] ?? "" }, set: { newTitles[list.url] = $0 }))
                                .onSubmit { add(to: (account, list)) }
                                .submitLabel(.done)
                        }
                    }
                    if !done.isEmpty {
                        Button {
                            withAnimation { if showDone.contains(list.url) { showDone.remove(list.url) } else { showDone.insert(list.url) } }
                        } label: {
                            Label(showDone.contains(list.url) ? String(app: "Hide completed") : String(app: "Completed (\(done.count))"),
                                  systemImage: showDone.contains(list.url) ? "chevron.up" : "chevron.down")
                                .font(.footnote)
                        }
                        if showDone.contains(list.url) { ForEach(done.prefix(30)) { row($0) } }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: list.colorHex ?? account.colorHex)).frame(width: 8, height: 8)
                        Text(verbatim: list.name)
                        if let error = store.errors[account.id] {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(Text(verbatim: error))
                        }
                    }
                } footer: {
                    Text(verbatim: account.name.isEmpty ? account.username : account.name)
                }
                .listRowBackground(theme.surface)
            }
        }
        .task { await DavStore.shared.refreshTasks() }
    }

    private func row(_ t: DavTask) -> some View {
        HStack(spacing: 12) {
            Button { Task { await DavStore.shared.setDone(t, !t.done) } } label: {
                Image(systemName: t.done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(t.done ? theme.accent : theme.secondaryText)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(t.done ? Text("Mark as not done") : Text("Mark as done"))
            VStack(alignment: .leading, spacing: 2) {
                BidiText(t.title.isEmpty ? String(app: "Untitled") : t.title)
                    .strikethrough(t.done)
                    .foregroundStyle(t.done ? theme.secondaryText : theme.text)
                if let due = t.due {
                    Text(settings.format(due, date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(!t.done && due < .now ? Color.red : theme.secondaryText)
                }
            }
        }
    }

    private func add(to list: (DavAccount, DavCollection)) {
        let title = (newTitles[list.1.url] ?? "").trimmed
        guard !title.isEmpty else { return }
        newTitles[list.1.url] = ""
        Task {
            do { try await DavStore.shared.addTask(title, due: nil, to: list) }
            catch { DavStore.shared.errors[list.0.id] = error.localizedDescription }
        }
    }
}
