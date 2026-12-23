import SwiftUI
import SwiftData
import Charts

/// The span a report covers.
enum ReportPeriod: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        }
    }
    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

extension SettingsStore {
    /// The category of a report entry (the first category when none is set or it was removed).
    /// The tag new entries get (Settings › Reports), or the first.
    var defaultJournalCategoryID: UUID? {
        let list = data.journalCategories
        if let id = data.journalDefaultCategory, list.contains(where: { $0.id == id }) { return id }
        return list.first?.id
    }

    func journalCategory(_ id: UUID?) -> JournalCategory {
        let list = data.journalCategories
        return list.first { $0.id == id } ?? list.first { $0.id == defaultJournalCategoryID } ?? list.first
            ?? JournalCategory(name: String(app: "Default"), colorHex: "#868E96", kind: .other)
    }

    /// "2h 30m" in the app's language.
    func durationText(minutes: Double) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = minutes >= 60 ? [.hour, .minute] : [.minute]
        // The shortest units of Persian are the Latin letters "h" and "m": the words instead.
        f.unitsStyle = locale.language.languageCode == .persian ? .short : .abbreviated
        var cal = calendar
        cal.locale = locale
        f.calendar = cal
        return f.string(from: max(0, minutes) * 60) ?? "\(Int(minutes))m"
    }

    func percentText(_ part: Double) -> String {
        part.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}

/// What the logged time in a period says: totals, hours of the day, focus and scattered stretches.
struct ReportStats {
    struct Slice: Identifiable {
        let id = UUID()
        let category: JournalCategory
        let minutes: Double
    }
    struct HourSlice: Identifiable {
        let id = UUID()
        let hour: Int
        let category: JournalCategory
        let minutes: Double
    }
    struct Scatter: Identifiable {
        let id = UUID()
        let interval: DateInterval
        let switches: Int
    }

    /// Points in time with the same title ("Arrived at work"): when they usually happen.
    struct Moment: Identifiable {
        var id: String
        let title: String
        let categoryID: UUID?
        /// Newest first.
        let entries: [JournalEntry]
        /// Minutes after midnight.
        let average: Int
        let earliest: Int
        let latest: Int
    }

    var moments: [Moment] = []
    var total: Double = 0
    var byCategory: [Slice] = []
    var byHour: [HourSlice] = []
    var scattered: [Scatter] = []
    var longest: JournalEntry?
    var workPeak: Int?
    var funPeak: Int?
    var workMinutes: Double = 0
    var funMinutes: Double = 0

    init(entries: [JournalEntry], range: DateInterval, settings: SettingsStore, calendar cal: Calendar) {
        var catMinutes: [UUID: Double] = [:]
        var hourMinutes: [String: (Int, JournalCategory, Double)] = [:]
        var workByHour = [Double](repeating: 0, count: 24)
        var funByHour = [Double](repeating: 0, count: 24)
        let known = Set(settings.data.journalCategories.map(\.id))
        for e in entries {
            let cat = settings.journalCategory(e.categoryID)
            // Further tags count in the tag chart too (the total and the kind follow the first tag).
            let extra = e.moreTags.filter { known.contains($0) && $0 != cat.id }
            var s = max(e.start, range.start)
            let end = min(e.end, range.end, e.start.addingTimeInterval(86400))
            while s < end {
                let hourStart = cal.dateInterval(of: .hour, for: s)?.start ?? s
                let next = min(end, hourStart.addingTimeInterval(3600))
                let minutes = next.timeIntervalSince(s) / 60
                let hour = cal.component(.hour, from: s)
                total += minutes
                catMinutes[cat.id, default: 0] += minutes
                for t in extra { catMinutes[t, default: 0] += minutes }
                let key = "\(hour)|\(cat.id)"
                hourMinutes[key] = (hour, cat, (hourMinutes[key]?.2 ?? 0) + minutes)
                switch cat.kind {
                case .work: workByHour[hour] += minutes; workMinutes += minutes
                case .leisure, .personal: funByHour[hour] += minutes; funMinutes += minutes
                case .other: break
                }
                s = next
            }
        }
        let cats = settings.data.journalCategories
        byCategory = catMinutes.map { id, m in Slice(category: cats.first { $0.id == id } ?? settings.journalCategory(id), minutes: m) }
            .sorted { $0.minutes > $1.minutes }
        byHour = hourMinutes.values.map { HourSlice(hour: $0.0, category: $0.1, minutes: $0.2) }.sorted { $0.hour < $1.hour }
        workPeak = Self.peak(workByHour)
        funPeak = Self.peak(funByHour)
        longest = entries.filter { settings.journalCategory($0.categoryID).kind == .work }.max { $0.duration < $1.duration }
        scattered = Self.scatter(entries.filter { !$0.isPoint }.sorted { $0.start < $1.start }, settings: settings)
        moments = Self.moments(entries.filter { $0.isPoint && $0.start >= range.start && $0.start < range.end }, calendar: cal)
    }

    private static func moments(_ points: [JournalEntry], calendar cal: Calendar) -> [Moment] {
        Dictionary(grouping: points) { $0.title.lowercased().trimmed }.map { key, list in
            let sorted = list.sorted { $0.start > $1.start }
            let minutes = sorted.map { cal.component(.hour, from: $0.start) * 60 + cal.component(.minute, from: $0.start) }
            // The mean on the clock's circle, so 23:50 and 00:10 give midnight and not noon.
            let angles = minutes.map { Double($0) / 1440 * 2 * .pi }
            let mean = atan2(angles.reduce(0) { $0 + sin($1) }, angles.reduce(0) { $0 + cos($1) })
            let average = Int(((mean < 0 ? mean + 2 * .pi : mean) / (2 * .pi) * 1440).rounded()) % 1440
            return Moment(id: key, title: sorted.first?.title ?? key, categoryID: sorted.first?.categoryID, entries: sorted,
                          average: average, earliest: minutes.min() ?? 0, latest: minutes.max() ?? 0)
        }
        .sorted { ($0.average, $0.id) < ($1.average, $1.id) }
    }

    /// Start of the two-hour window with the most minutes.
    private static func peak(_ hours: [Double]) -> Int? {
        var best: (Int, Double)?
        for h in 0..<24 {
            let sum = hours[h] + hours[(h + 1) % 24]
            if sum > (best?.1 ?? 0) { best = (h, sum) }
        }
        return (best?.1 ?? 0) >= 30 ? best?.0 : nil
    }

    /// Two-hour windows with many short entries or frequent category switches.
    private static func scatter(_ list: [JournalEntry], settings: SettingsStore) -> [Scatter] {
        var found: [Scatter] = []
        for (i, first) in list.enumerated() {
            let window = list[i...].prefix { $0.start < first.start.addingTimeInterval(7200) }
            guard window.count >= 4 else { continue }
            var switches = 0
            var previous: UUID?
            for e in window {
                let c = settings.journalCategory(e.categoryID).id
                if let previous, previous != c { switches += 1 }
                previous = c
            }
            let average = window.reduce(0) { $0 + $1.duration } / Double(window.count)
            guard switches >= 2 || average < 20 * 60 else { continue }
            let interval = DateInterval(start: first.start, end: max(first.start, window.map(\.end).max() ?? first.end))
            if let last = found.last, last.interval.end >= interval.start {
                found[found.count - 1] = Scatter(interval: DateInterval(start: last.interval.start, end: max(last.interval.end, interval.end)),
                                                 switches: max(last.switches, switches))
            } else {
                found.append(Scatter(interval: interval, switches: switches))
            }
        }
        return found
    }
}

// MARK: - Screen

struct ReportsScreen: View {
    #if NAMEH_DEMO
    @State private var probe = DemoProbe("ReportsScreen")
    #endif
    var section: Binding<String>? = nil
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal
    @Environment(CalendarService.self) private var calendarStore
    @Environment(\.modelContext) private var context
    @Query(sort: \JournalEntry.start) private var entries: [JournalEntry]
    @AppStorage("reports.period") private var periodRaw = ReportPeriod.day.rawValue
    @State private var anchor = Date()
    /// Reports opens on today each time (17.0); the period can still be changed while it is open.
    @State private var openedOnToday = false
    @State private var editing: JournalEntry?
    @State private var creating = false
    @State private var quickText = ""
    @State private var quickCategory: UUID?
    @AppStorage("reports.lastMinutes") private var quickMinutes = 30
    @State private var askMinutes = false
    @State private var customMinutes = ""
    @State private var describing = false
    @State private var showSettings = false
    @State private var showAI = false
    @State private var aiText: String?
    @State private var aiBusy = false
    @State private var aiError: String?
    @FocusState private var quickFocused: Bool
    @State private var startingTimer = false
    @State private var query = ""
    @State private var searching = false
    @State private var showBarSettings = false
    @State private var ended: JournalEntry?

    private var period: ReportPeriod { ReportPeriod(rawValue: periodRaw) ?? .week }
    /// The next quick entry is a moment, not a stretch of time.
    @State private var quickPoint = false
    private var range: DateInterval {
        cal.dateInterval(of: period.component, for: anchor) ?? DateInterval(start: cal.startOfDay(for: anchor), duration: 86400)
    }
    private var shown: [JournalEntry] { entries.filter { $0.end >= range.start && $0.start < range.end } }

    var body: some View {
        content.onAppear {
            // Reports opens on today.
            guard !openedOnToday else { return }
            openedOnToday = true
            periodRaw = ReportPeriod.day.rawValue
            anchor = .now
        }
    }

    private var content: some View {
        NavigationStack {
            List {
                RunningTimersSection { entry in ended = entry; anchor = .now }
                if !query.trimmed.isEmpty {
                    let found = entries.filter { $0.isLive && $0.matches(query) }
                    if found.isEmpty {
                        Section { Text("No entries found").foregroundStyle(theme.secondaryText) }
                            .listRowBackground(theme.surface)
                    } else {
                        entriesSection(found)
                    }
                } else {
                quickLog
                Section {
                    Picker("Period", selection: $periodRaw) {
                        ForEach(ReportPeriod.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Button { anchor = cal.date(byAdding: period.component, value: -1, to: anchor) ?? anchor } label: {
                            Image(systemName: "chevron.backward")
                        }
                        Spacer()
                        Text(verbatim: rangeTitle).appFont(.headline)
                        Spacer()
                        Button { anchor = cal.date(byAdding: period.component, value: 1, to: anchor) ?? anchor } label: {
                            Image(systemName: "chevron.forward")
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .listRowBackground(theme.surface)

                let list = shown
                if list.isEmpty {
                    Section {
                        Text("Nothing logged in this period yet. Write above what you did – a few words are enough.")
                            .foregroundStyle(theme.secondaryText)
                    }
                    .listRowBackground(theme.surface)
                } else {
                    let stats = ReportStats(entries: list, range: range, settings: settings, calendar: cal)
                    timelineSection(list)
                    momentsSection(stats)
                    // Only points in time: there are no hours to show.
                    if stats.total > 0 {
                        categorySection(stats)
                        hoursSection(stats)
                    }
                    entriesSection(list)
                }
                }
            }
            // Mac: the page uses more of a wide window (charts and the timeline get the room).
            .themedList(theme, macWidth: 1400)
            .scrollDismissesKeyboard(.interactively)
            .searchableWithCancel(text: $query, isPresented: $searching, prompt: Text("Search reports"))
            .workFloatingBar(show: settings.data.showReportsBar && !searching && !quickFocused,
                             items: settings.data.reportsBar.compactMap(ReportBarAction.init(rawValue:))
                                .filter { $0 != .describe || (settings.data.journalAIParse && settings.data.aiInReports) }
                                .map { WorkFloatingBar.Item(id: $0.rawValue, title: $0.title, icon: $0.icon) },
                             action: barAction, customize: { showBarSettings = true })
            .navigationTitle("Reports")
            .navigationBarTitleDisplayMode(.inline)
            .sectionSwitcher(section, hidden: quickFocused)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if settings.data.journalAIParse && settings.data.aiInReports {
                        Button { describing = true } label: { Label("Describe my day", systemImage: "text.bubble").labelStyle(.detail) }
                            .accessibilityLabel(Text("Describe my day"))
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { creating = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel(Text("New entry"))
                    Menu {
                        Button { startingTimer = true } label: { Label("Start work", systemImage: "timer") }
                        Button { showBarSettings = true } label: { Label("Floating bar…", systemImage: "capsule") }
                        if settings.data.journalAIParse && settings.data.aiInReports {
                            Button { describing = true } label: { Label("Describe my day", systemImage: "text.bubble") }
                        }
                        Button { showSettings = true } label: { Label("Categories & settings", systemImage: "slider.horizontal.3") }
                        Divider()
                        Button { showAI = true } label: { Label("AI settings", systemImage: "gearshape") }
                        ModuleHelpButton(module: .reports)
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel(Text("More"))
                }
            }
            .sheet(isPresented: $showAI) { AISettingsSheet().environment(\.theme, theme).environment(settings) }
            .sheet(isPresented: $showBarSettings) { WorkSettingsSheet(page: .reports).environment(\.theme, theme).environment(settings) }
            .sheet(isPresented: $startingTimer) { StartTimerSheet().environment(\.theme, theme).environment(settings) }
            .alert("Logged", isPresented: Binding(get: { ended != nil }, set: { if !$0 { ended = nil } })) {
                Button("Edit") { editing = ended; ended = nil }
                Button("OK", role: .cancel) { ended = nil }
            } message: {
                if let ended {
                    Text(verbatim: "\(ended.title) · \(settings.durationText(minutes: ended.duration / 60))")
                }
            }
            .onChange(of: NotificationRouter.shared.startTimer, initial: true) { _, start in
                guard start else { return }
                NotificationRouter.shared.startTimer = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { startingTimer = true }
            }
            // The widget's + button.
            .onChange(of: NotificationRouter.shared.newReport, initial: true) { _, new in
                guard new else { return }
                NotificationRouter.shared.newReport = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { creating = true }
            }
            // An entry found by the search over everything opens in its editor.
            .onChange(of: NotificationRouter.shared.reportEntryID, initial: true) { _, id in
                guard let id else { return }
                NotificationRouter.shared.reportEntryID = nil
                var d = FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.id == id })
                d.fetchLimit = 1
                if let entry = try? context.fetch(d).first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editing = entry }
                }
            }
            // Mac: the toolbar's "New entry" and "Start timer", and the Go menu.
            .onAppCommand(pending: [.newReport, .startTimer]) { command in
                switch command {
                case .newReport: creating = true
                case .startTimer: startingTimer = true
                default: break
                }
            }
            .sheet(item: $editing) { entry in
                JournalEditor(entry: entry, start: entry.start).environment(\.theme, theme).environment(settings).environment(calendarStore)
            }
            #if NAMEH_DEMO
            .onChange(of: creating) { _, new in print("DEMO new entry sheet: \(new)") }
            #endif
            .sheet(isPresented: $creating) {
                ReportEntrySheet().environment(\.theme, theme).environment(settings).environment(calendarStore)
            }
            .alert("Time spent", isPresented: $askMinutes) {
                TextField("Minutes, e.g. 45 or 1.5h", text: $customMinutes)
                Button("OK") {
                    if let m = ReportTextParser.minutes(in: customMinutes) { quickMinutes = m }
                    customMinutes = ""
                }
                Button("Cancel", role: .cancel) { customMinutes = "" }
            }
            .sheet(isPresented: $describing) {
                DescribeDayView(day: cal.isDate(anchor, equalTo: .now, toGranularity: period.component) ? .now : anchor)
                    .environment(\.theme, theme).environment(settings)
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    ReportSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
                }
                .environment(\.theme, theme).environment(settings)
            }
            .onChange(of: periodRaw) { aiText = nil }
            .onChange(of: anchor) { aiText = nil }
        }
    }

    private func barAction(_ id: String) {
        switch ReportBarAction(rawValue: id) {
        case .add: creating = true
        case .timer: startingTimer = true
        case .search: searching = true
        case .describe: describing = true
        case .settings: showSettings = true
        case nil: break
        }
    }

    private var rangeTitle: String {
        switch period {
        case .day: return settings.format(anchor, date: .complete, time: .omitted)
        case .month: return anchor.formatted(settings.dateStyle.month(.wide).year())
        case .week:
            let last = range.end.addingTimeInterval(-1)
            return "\(range.start.formatted(settings.dateStyle.day().month(.abbreviated))) – \(last.formatted(settings.dateStyle.day().month(.abbreviated)))"
        }
    }

    // MARK: Quick log

    /// Where a quick entry starts: right after the last entry of today when that was recent, else `minutes` ago.
    private func suggestedStart(minutes: Int) -> Date {
        let now = Date.now
        if minutes == 0, let last = entries.last(where: { $0.end <= now && cal.isDateInToday($0.end) }),
           now.timeIntervalSince(last.end) < 4 * 3600 {
            return last.end
        }
        return now.addingTimeInterval(-Double(minutes == 0 ? 30 : minutes) * 60)
    }

    private var quickLog: some View {
        Section {
            HStack(spacing: 8) {
                TextField("What did you just do?", text: $quickText)
                    .focused($quickFocused)
                    .submitLabel(.done)
                    .onSubmit(addQuick)
                    .dictation($quickText)
                Menu {
                    Picker("Time spent", selection: $quickMinutes) {
                        ForEach(ReportTiming.presets, id: \.self) { m in
                            Text(verbatim: settings.durationText(minutes: Double(m))).tag(m)
                        }
                        if quickMinutes != 0 && !ReportTiming.presets.contains(quickMinutes) {
                            Text(verbatim: settings.durationText(minutes: Double(quickMinutes))).tag(quickMinutes)
                        }
                        Text("Since the last entry").tag(0)
                    }
                    Button { askMinutes = true } label: { Label("Other…", systemImage: "pencil") }
                    Divider()
                    Toggle(isOn: $quickPoint) { Label("Point in time", systemImage: "mappin.and.ellipse") }
                } label: {
                    Group {
                        if quickPoint {
                            Image(systemName: "mappin.and.ellipse")
                        } else {
                            Text(verbatim: quickMinutes == 0 ? "⟲" : settings.durationText(minutes: Double(quickMinutes)))
                        }
                    }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(theme.accent.opacity(0.12)))
                }
                Button(action: addQuick) { Image(systemName: "plus.circle.fill").font(.title2) }
                    .disabled(quickText.trimmed.isEmpty)
                    .buttonStyle(.borderless)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(settings.data.journalCategories) { c in
                        let on = (quickCategory ?? settings.defaultJournalCategoryID) == c.id
                        Button { quickCategory = c.id } label: {
                            HStack(spacing: 4) {
                                Circle().fill(Color(hex: c.colorHex)).frame(width: 8, height: 8)
                                Text(verbatim: c.name)
                            }
                            .font(.footnote)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(on ? Color(hex: c.colorHex).opacity(0.22) : theme.separator.opacity(0.25)))
                            .foregroundStyle(theme.text)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } footer: {
            let span = quickSpan
            if quickPoint {
                Text("Logged at \(span.start.formatted(settings.dateStyle.hour().minute())).")
            } else {
                Text("Logged as \(timeSpan(span.start, span.end)).")
            }
        }
        .listRowBackground(theme.surface)
    }

    private func timeSpan(_ a: Date, _ b: Date) -> String {
        "\(a.formatted(settings.dateStyle.hour().minute())) – \(b.formatted(settings.dateStyle.hour().minute()))"
    }

    /// Time spent ends now; words in the text ("2h", "yesterday evening") change it.
    private var quickSpan: (start: Date, end: Date) {
        let r = ReportTextParser.parse(quickText)
        if quickPoint {
            guard r.dayOffset != nil || r.part != nil else { return (.now, .now) }
            let at = ReportTiming.simple(minutes: 1, dayOffset: r.dayOffset ?? 0, part: r.part ?? .now).start
            return (at, at)
        }
        guard !r.isEmpty else { return (suggestedStart(minutes: quickMinutes), .now) }
        return ReportTiming.simple(minutes: r.minutes ?? (quickMinutes == 0 ? 30 : quickMinutes),
                                   dayOffset: r.dayOffset ?? 0, part: r.part ?? .now)
    }

    private func addQuick() {
        let title = ReportTextParser.parse(quickText).title
        guard !title.isEmpty else { return }
        let span = quickSpan
        let category = quickCategory ?? ReportTiming.guessCategory(title, in: Array(entries.reversed())) ?? settings.defaultJournalCategoryID
        let entry = JournalEntry(start: span.start, end: span.end, title: title, categoryID: category)
        context.insert(entry)
        try? context.save()
        quickText = ""
        quickPoint = false
        quickFocused = false
        anchor = .now
    }

    // MARK: Sections

    private func days(_ list: [JournalEntry]) -> [Date] {
        var out: [Date] = []
        var d = range.start
        while d < range.end, out.count < 31 {
            out.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? range.end
        }
        return out
    }

    private func timelineSection(_ list: [JournalEntry]) -> some View {
        Section {
            VStack(spacing: period == .month ? 3 : 6) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 34)
                    ForEach([0, 6, 12, 18], id: \.self) { h in
                        Text(verbatim: hourName(h)).font(.system(size: 9)).foregroundStyle(theme.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                ForEach(days(list), id: \.self) { day in
                    HStack(spacing: 4) {
                        Text(verbatim: period == .day ? "" : day.formatted(period == .month ? settings.dateStyle.day() : settings.dateStyle.weekday(.abbreviated)))
                            .font(.system(size: 10))
                            .foregroundStyle(cal.isDateInToday(day) ? theme.accent : theme.secondaryText)
                            .frame(width: 30, alignment: .trailing)
                        DayStrip(day: day, entries: list, height: period == .day ? 30 : (period == .month ? 8 : 14)) { editing = $0 }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("When")
        }
        .listRowBackground(theme.surface)
    }

    private func hourName(_ h: Int) -> String {
        (cal.date(bySettingHour: h, minute: 0, second: 0, of: range.start) ?? .now).formatted(settings.dateStyle.hour())
    }

    /// Points in time of the period: for each title its usual time, and each time it happened.
    @ViewBuilder private func momentsSection(_ stats: ReportStats) -> some View {
        if !stats.moments.isEmpty {
            Section {
                ForEach(stats.moments) { m in
                    if m.entries.count == 1, let only = m.entries.first {
                        Button { editing = only } label: { momentRow(m) }.buttonStyle(.plain)
                    } else {
                        DisclosureGroup {
                            ForEach(m.entries.filter(\.isLive)) { e in
                                Button { editing = e } label: {
                                    HStack {
                                        Text(verbatim: e.start.formatted(settings.dateStyle.weekday(.abbreviated).day().month(.abbreviated)))
                                        Spacer()
                                        Text(verbatim: e.start.formatted(settings.dateStyle.hour().minute())).monospacedDigit()
                                    }
                                    .font(.footnote).foregroundStyle(theme.text)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } label: {
                            momentRow(m)
                        }
                    }
                }
            } header: {
                Text("Points in time")
            }
            .listRowBackground(theme.surface)
        }
    }

    private func momentRow(_ m: ReportStats.Moment) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "mappin.and.ellipse")
                .foregroundStyle(Color(hex: settings.journalCategory(m.categoryID).colorHex))
            VStack(alignment: .leading, spacing: 2) {
                BidiText(m.title).appFont(.body).lineLimit(1)
                if m.entries.count > 1 {
                    Text("\(m.entries.count) times, between \(clock(m.earliest)) and \(clock(m.latest))")
                        .font(.caption).foregroundStyle(theme.secondaryText)
                }
            }
            Spacer(minLength: 4)
            Text(verbatim: (m.entries.count > 1 ? "≈ " : "") + clock(m.average))
                .font(.callout.weight(.semibold)).monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
        }
        .foregroundStyle(theme.text)
        .contentShape(Rectangle())
    }

    /// Minutes after midnight as a time of day.
    private func clock(_ minute: Int) -> String {
        cal.startOfDay(for: range.start).addingTimeInterval(Double(minute) * 60).formatted(settings.dateStyle.hour().minute())
    }

    private func categorySection(_ stats: ReportStats) -> some View {
        Section {
            HStack(spacing: 16) {
                Chart(stats.byCategory) { slice in
                    SectorMark(angle: .value("Minutes", slice.minutes), innerRadius: .ratio(0.62), angularInset: 1.5)
                        .foregroundStyle(Color(hex: slice.category.colorHex))
                        .cornerRadius(3)
                }
                .frame(width: 110, height: 110)
                .overlay {
                    VStack(spacing: 0) {
                        // Inside the ring there is room for about 60 points.
                        Text(verbatim: settings.durationText(minutes: stats.total)).font(.caption.weight(.bold))
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                            .frame(maxWidth: 62)
                        Text("logged").font(.system(size: 9)).foregroundStyle(theme.secondaryText)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(stats.byCategory) { slice in
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: slice.category.colorHex)).frame(width: 9, height: 9)
                            Text(verbatim: slice.category.name).font(.footnote).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(verbatim: "\(settings.durationText(minutes: slice.minutes)) · \(settings.percentText(slice.minutes / max(stats.total, 1)))")
                                .font(.caption).foregroundStyle(theme.secondaryText)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Tags")
        }
        .listRowBackground(theme.surface)
    }

    private func hoursSection(_ stats: ReportStats) -> some View {
        let cats = settings.data.journalCategories
        return Section {
            Chart(stats.byHour) { slice in
                BarMark(x: .value("Hour", slice.hour), y: .value("Minutes", slice.minutes))
                    .foregroundStyle(by: .value("Tag", slice.category.name))
            }
            .chartForegroundStyleScale(domain: cats.map(\.name), range: cats.map { Color(hex: $0.colorHex) })
            .chartXScale(domain: 0...23)
            .chartXAxis {
                AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) { value in
                    AxisGridLine()
                    AxisValueLabel { if let h = value.as(Int.self) { Text(verbatim: hourName(h)) } }
                }
            }
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .frame(height: 150)
            .environment(\.layoutDirection, .leftToRight)
            .padding(.vertical, 4)
        } header: {
            Text("Hours of the day")
        } footer: {
            Text("Which hours you spend on what, added up over the period.")
        }
        .listRowBackground(theme.surface)
    }

    private func insightsSection(_ stats: ReportStats, list: [JournalEntry]) -> some View {
        Section {
            if stats.workMinutes + stats.funMinutes > 0 {
                balanceBar(stats)
            }
            if let h = stats.workPeak {
                insight("briefcase.fill", .blue, String(app: "You work most between \(hourName(h)) and \(hourName((h + 2) % 24))."))
            }
            if let h = stats.funPeak {
                insight("face.smiling", .green, String(app: "Fun and rest mostly happen around \(hourName(h)) – \(hourName((h + 2) % 24))."))
            }
            if let e = stats.longest, e.duration >= 45 * 60 {
                insight("scope", .purple, String(app: "Longest focused stretch: \(e.title) (\(settings.durationText(minutes: e.duration / 60)))."))
            }
            if stats.scattered.isEmpty {
                insight("checkmark.seal", .teal, String(app: "No scattered stretches – your time came in calm blocks."))
            } else {
                ForEach(stats.scattered.prefix(4)) { s in
                    insight("tornado", .orange, String(app: "Scattered: \(settings.format(s.interval.start, date: .abbreviated, time: .shortened)) – \(s.interval.end.formatted(settings.dateStyle.hour().minute())), \(s.switches) switches between categories."))
                }
            }
            if settings.data.journalAIInsights && settings.data.aiInReports {
                if let aiText {
                    Text(LocalizedStringKey(aiText))
                        .font(.callout)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, aiText.isRTL ? .rightToLeft : .leftToRight)
                }
                if let aiError { Label(aiError, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
                Button { analyse(list) } label: {
                    HStack {
                        Label(aiText == nil ? "Analyse with AI" : "Analyse again", systemImage: "sparkles")
                        if aiBusy { Spacer(); ProgressView() }
                    }
                }
                .disabled(aiBusy)
            }
        } header: {
            Text("Insights")
        }
        .listRowBackground(theme.surface)
    }

    private func balanceBar(_ stats: ReportStats) -> some View {
        let total = max(1, stats.workMinutes + stats.funMinutes)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule().fill(Color.blue.opacity(0.8)).frame(width: max(4, geo.size.width * stats.workMinutes / total))
                    Capsule().fill(Color.green.opacity(0.8))
                }
            }
            .frame(height: 8)
            HStack {
                Text("Work \(settings.durationText(minutes: stats.workMinutes))")
                Spacer()
                Text("Life & fun \(settings.durationText(minutes: stats.funMinutes))")
            }
            .font(.caption).foregroundStyle(theme.secondaryText)
        }
        .padding(.vertical, 4)
    }

    private func insight(_ icon: String, _ color: Color, _ text: String) -> some View {
        Label {
            Text(verbatim: text).font(.callout)
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
    }

    private func entriesSection(_ list: [JournalEntry]) -> some View {
        let grouped = Dictionary(grouping: list.filter(\.isLive)) { cal.startOfDay(for: $0.start) }
        return ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
            Section {
                ForEach(grouped[day, default: []].sorted { $0.start > $1.start }) { entry in
                    let c = settings.journalCategory(entry.categoryID)
                    Button { editing = entry } label: {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(hex: c.colorHex)).frame(width: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                BidiText(entry.title).appFont(.body)
                                Text(verbatim: entry.isPoint
                                     ? "\(entry.start.formatted(settings.dateStyle.hour().minute())) · \(String(app: "Point in time")) · \(settings.tagNames(entry))"
                                     : "\(timeSpan(entry.start, entry.end)) · \(settings.durationText(minutes: entry.duration / 60)) · \(settings.tagNames(entry))")
                                    .font(.caption).foregroundStyle(theme.secondaryText)
                            }
                            Spacer(minLength: 0)
                            if !entry.linksJSON.isEmpty || !entry.note.isEmpty {
                                Image(systemName: entry.linksJSON.isEmpty ? "text.alignleft" : "link")
                                    .font(.caption).foregroundStyle(theme.secondaryText)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) { context.delete(entry); try? context.save() } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            } header: {
                Text(verbatim: settings.format(day, date: .complete, time: .omitted))
            }
            .listRowBackground(theme.surface)
        }
    }

    // MARK: AI

    private func analyse(_ list: [JournalEntry]) {
        aiBusy = true
        aiError = nil
        let lines = list.sorted { $0.start < $1.start }.prefix(400).map { e -> String in
            let c = settings.journalCategory(e.categoryID)
            return "\(FlexibleDate.string(e.start)) → \(e.end.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())) [\(c.name), \(c.kind.rawValue)] \(e.title)\(e.note.isEmpty ? "" : " – \(e.note.prefix(120))")"
        }
        let system = """
        You are a warm, perceptive coach with experience in personality psychology and time-use analysis.
        The user logged what they did and when. Look at the log and describe, concretely and kindly:
        when they work most and most productively, when they have fun or rest, which stretches were scattered (many short switches),
        their rhythm and energy across the day and week, what this suggests about their working style and personality (hedged, never a diagnosis),
        and 3 concrete, small suggestions. Use short Markdown bullet points under 3–4 bold headings, at most 220 words.
        Answer in \(Prompts.languageName(settings.workLanguageCode)). For Persian text use correct ی/ک and zero-width non-joiners.\(Prompts.profile())
        """
        Task {
            do {
                aiText = try await AIService.shared.ask("Period: \(rangeTitle)\n\n" + lines.joined(separator: "\n"), system: system, maxTokens: 1500)
            } catch {
                aiError = error.localizedDescription
            }
            aiBusy = false
        }
    }
}

/// One day as a 24-hour bar with a coloured block for each entry.
struct DayStrip: View {
    let day: Date
    let entries: [JournalEntry]
    var height: CGFloat
    var onTap: (JournalEntry) -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal

    var body: some View {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        let span = end.timeIntervalSince(start)
        let list = entries.filter { $0.end > start && $0.start < end }
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(theme.separator.opacity(0.25))
                ForEach(list.filter { !$0.isPoint }) { e in
                    let s = max(e.start, start).timeIntervalSince(start) / span
                    let w = (min(e.end, end).timeIntervalSince(start) / span) - s
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(hex: settings.journalCategory(e.categoryID).colorHex))
                        .frame(width: max(2, geo.size.width * w))
                        .offset(x: geo.size.width * s)
                        .onTapGesture { onTap(e) }
                }
                // Points in time: a dot at their time, over the blocks.
                ForEach(list.filter(\.isPoint)) { e in
                    let size = min(12, height)
                    Circle()
                        .fill(Color(hex: settings.journalCategory(e.categoryID).colorHex))
                        .overlay(Circle().stroke(theme.surface, lineWidth: 1.5))
                        .frame(width: size, height: size)
                        .offset(x: geo.size.width * (e.start.timeIntervalSince(start) / span) - size / 2)
                        .onTapGesture { onTap(e) }
                }
                if cal.isDateInToday(day) {
                    Rectangle().fill(Color.red).frame(width: 1.5)
                        .offset(x: geo.size.width * Date.now.timeIntervalSince(start) / span)
                }
            }
        }
        .frame(height: height)
    }
}

// MARK: - Editor

struct JournalEditor: View {
    let entry: JournalEntry?
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var links: [ReportLink] = []
    @State private var tags: [UUID] = []
    @State private var day: Date
    @State private var start: Date
    @State private var end: Date
    /// A moment (arriving, leaving) without a length.
    @State private var isPoint: Bool

    init(entry: JournalEntry?, start: Date) {
        self.entry = entry
        let s = entry?.start ?? start
        _day = State(initialValue: s)
        _start = State(initialValue: s)
        _isPoint = State(initialValue: entry?.isPoint ?? false)
        _end = State(initialValue: entry.map { $0.isPoint ? $0.end.addingTimeInterval(1800) : $0.end } ?? max(start.addingTimeInterval(1800), min(.now, start.addingTimeInterval(3600))))
    }

    /// The day with the start and end times; an end before the start is on the next day.
    private var span: (start: Date, end: Date) {
        let base = Calendar.current.startOfDay(for: day)
        let s = base.addingTimeInterval(Double(ReportEntrySheet.minuteOfDay(start)) * 60)
        if isPoint { return (s, s) }
        var e = base.addingTimeInterval(Double(ReportEntrySheet.minuteOfDay(end)) * 60)
        if e <= s { e = e.addingTimeInterval(86400) }
        return (s, e)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What did you do?", text: $title).dictation($title)
                    ReportTagChips(tags: $tags, automatic: settings.defaultJournalCategoryID)
                } footer: {
                    Text("Tap tags to add or remove them; an entry can have several.")
                }
                .listRowBackground(theme.surface)
                Section {
                    Toggle(isOn: $isPoint.animation(.snappy)) { Label("Point in time", systemImage: "mappin.and.ellipse") }
                    StepDateRow(title: "Day", date: $day, mode: .date)
                    StepDateRow(title: isPoint ? "Time" : "Starts", date: $start)
                    if !isPoint { StepDateRow(title: "Ends", date: $end) }
                } footer: {
                    if isPoint {
                        Text("A moment, not a stretch of time – for example arriving or leaving. It does not count in the totals.")
                    } else {
                        Text(verbatim: settings.durationText(minutes: span.end.timeIntervalSince(span.start) / 60))
                    }
                }
                .listRowBackground(theme.surface)
                Section("Description") {
                    TextField("Optional", text: $note, axis: .vertical)
                        .lineLimit(2...8)
                        .environment(\.layoutDirection, note.isRTL ? .rightToLeft : .leftToRight)
                        .dictation($note)
                }
                .listRowBackground(theme.surface)
                ReportLinksSection(links: $links, around: span.start, open: entry == nil ? nil : { link in
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { link.open() }
                })
                if let entry {
                    Section {
                        Button("Delete entry", role: .destructive) {
                            context.delete(entry)
                            try? context.save()
                            dismiss()
                        }
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle(entry == nil ? "New entry" : "Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmed.isEmpty)
                }
            }
            .onAppear {
                guard let entry else { return }
                title = entry.title
                note = entry.note
                links = entry.links
                tags = entry.tagIDs
            }
        }
    }

    private func save() {
        let span = span
        let target = entry ?? JournalEntry(start: span.start, end: span.end, title: title.trimmed)
        target.title = title.trimmed
        target.note = note.trimmed
        target.links = links
        target.start = span.start
        target.end = span.end
        target.tagIDs = tags.isEmpty ? [settings.defaultJournalCategoryID].compactMap { $0 } : tags
        if entry == nil { context.insert(target) }
        try? context.save()
        dismiss()
    }
}

// MARK: - Describe my day (AI)

/// The user writes or dictates how the day went; the AI turns it into entries.
struct DescribeDayView: View {
    @State var day: Date
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: $day, displayedComponents: .date)
                }
                .listRowBackground(theme.surface)
                Section {
                    TextField("e.g. Worked on the report from 9 to 12, lunch with Sara, then e-mails until 3, gym at 6…",
                              text: $text, axis: .vertical)
                        .lineLimit(6...14)
                        .dictation($text)
                } footer: {
                    Text("The AI turns this into entries with times and categories. You can edit them afterwards.")
                }
                .listRowBackground(theme.surface)
                if let errorText {
                    Section { Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                        .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle("Describe my day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Create") { Task { await run() } }.disabled(text.trimmed.isEmpty)
                    }
                }
            }
        }
    }

    private func run() async {
        busy = true
        errorText = nil
        defer { busy = false }
        let cats = settings.data.journalCategories
        let system = """
        Turn the user's description of their day into time entries. The day is \(FlexibleDate.string(Calendar.current.startOfDay(for: day))).
        Categories (use exactly one of these names): \(cats.map { "\($0.name) (\($0.kind.rawValue))" }.joined(separator: ", ")).
        Respond ONLY with a JSON array: [{"start": "HH:mm", "end": "HH:mm", "title": short text in the user's language, "category": category name}].
        Use 24-hour times; estimate sensible times when the user gives none. Do not invent activities.
        For a moment without a length (arriving, leaving, taking a pill) give "end" the same time as "start".
        """
        do {
            let reply = try await AIService.shared.ask(text, system: system, maxTokens: 2000)
            guard let a = reply.firstIndex(of: "["), let b = reply.lastIndex(of: "]"),
                  let array = try? JSONSerialization.jsonObject(with: Data(reply[a...b].utf8)) as? [[String: Any]] else {
                errorText = String(app: "The AI answer could not be read. Try again.")
                return
            }
            let cal = Calendar.current
            let base = cal.startOfDay(for: day)
            func time(_ s: String?) -> Date? {
                let parts = (s ?? "").split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                guard parts.count >= 2 else { return nil }
                return cal.date(bySettingHour: min(parts[0], 23), minute: min(parts[1], 59), second: 0, of: base)
            }
            var added = 0
            for item in array {
                guard let title = item.str("title"), !title.trimmed.isEmpty,
                      let s = time(item.str("start")), var e = time(item.str("end")) else { continue }
                if e < s { e = s.addingTimeInterval(1800) }
                let name = (item.str("category") ?? "").lowercased()
                let cat = cats.first { $0.name.lowercased() == name } ?? cats.first
                context.insert(JournalEntry(start: s, end: e, title: title.trimmed, categoryID: cat?.id))
                added += 1
            }
            try? context.save()
            if added == 0 { errorText = String(app: "No entries found in the text.") } else { dismiss() }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Settings

/// Settings › Reports: the floating bar, categories (name, colour, kind of time) and the AI switches.
struct ReportSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                Toggle("Show the floating bar", isOn: $s.data.showReportsBar)
                if settings.data.showReportsBar {
                    ButtonListEditor(items: $s.data.reportsBar, allowed: ReportBarAction.allCases.map(\.rawValue)) { id in
                        let a = ReportBarAction(rawValue: id) ?? .add
                        return (a.title, a.icon)
                    }
                }
            } header: {
                Text("Floating bar")
            }
            .listRowBackground(theme.surface)

            Section {
                ForEach($s.data.journalCategories) { $c in
                    HStack(spacing: 10) {
                        ColorPicker("", selection: Binding(get: { Color(hex: c.colorHex) }, set: { c.colorHex = $0.hexString }),
                                    supportsOpacity: false)
                            .labelsHidden()
                            .frame(width: 30)
                        TextField("Name", text: $c.name)
                        Picker("", selection: $c.kind) {
                            ForEach(JournalCategory.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                .onDelete { offsets in
                    guard s.data.journalCategories.count - offsets.count >= 1 else { return }
                    s.data.journalCategories.remove(atOffsets: offsets)
                }
                .onMove { s.data.journalCategories.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    s.data.journalCategories.append(JournalCategory(name: String(app: "New tag"),
                                                                    colorHex: ["#E8590C", "#AE3EC9", "#0CA678", "#F08C00", "#1098AD"].randomElement()!,
                                                                    kind: .other))
                } label: { Label("Add tag", systemImage: "plus.circle") }
                Picker(selection: Binding(get: { settings.defaultJournalCategoryID }, set: { s.data.journalDefaultCategory = $0 })) {
                    ForEach(settings.data.journalCategories) { c in Text(verbatim: c.name).tag(Optional(c.id)) }
                } label: {
                    Label("Default tag", systemImage: "tag")
                }
            } header: {
                Text("Tags")
            } footer: {
                Text("An entry can have several tags. New entries get the default tag unless you choose another; the kind tells the report what counts as work and what as life and fun.")
            }
            .listRowBackground(theme.surface)

            Section {
                Toggle("Finished tasks go into Reports", isOn: $s.data.finishedTasksToReports)
            } footer: {
                Text("A task you tick off is also logged in Reports, with a link to the task.")
            }
            .listRowBackground(theme.surface)

            Section {
                Toggle("Describe my day with AI", isOn: $s.data.journalAIParse)
            } header: {
                Text("AI")
            } footer: {
                Text("Only what you logged in Reports is sent, and only when you tap the button.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Reports")
        .toolbar { EditButton() }
    }
}
