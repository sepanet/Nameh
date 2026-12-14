import AppIntents
import SwiftUI
import WidgetKit

// MARK: - What the widget shows (chosen with "Edit widget")

enum BoardContent: String, AppEnum {
    case tasks, reports

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static var caseDisplayRepresentations: [BoardContent: DisplayRepresentation] = [
        .tasks: "Tasks",
        .reports: "Work reports",
    ]
}

enum BoardTaskChoice: String, AppEnum {
    case open, today, important

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Which tasks"
    static var caseDisplayRepresentations: [BoardTaskChoice: DisplayRepresentation] = [
        .open: "All open tasks",
        .today: "Due today",
        .important: "Important",
    ]
}

struct BoardConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Nameh"
    static var description = IntentDescription("Your tasks or your work reports.")

    @Parameter(title: "Show", default: .tasks) var content: BoardContent
    @Parameter(title: "Which tasks", default: .open) var tasks: BoardTaskChoice

    init() {}
}

// MARK: - Timeline

struct BoardEntry: TimelineEntry {
    let date: Date
    let content: BoardContent
    let taskChoice: BoardTaskChoice
    let snapshot: WidgetSnapshot?
}

struct BoardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        BoardEntry(date: .now, content: .tasks, taskChoice: .open, snapshot: .sample)
    }

    func snapshot(for configuration: BoardConfiguration, in context: Context) async -> BoardEntry {
        let data = WidgetShare.read() ?? (context.isPreview ? .sample : nil)
        return BoardEntry(date: .now, content: configuration.content, taskChoice: configuration.tasks, snapshot: data)
    }

    func timeline(for configuration: BoardConfiguration, in context: Context) async -> Timeline<BoardEntry> {
        let data = WidgetShare.read()
        let now = Date.now
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
        // Today's totals start again at midnight; due times that pass turn red. While a timer runs, the totals
        // are drawn anew every quarter of an hour.
        var dates: Set<Date> = [now, midnight]
        for task in data?.tasks ?? [] {
            if let due = task.due, due > now, due < midnight { dates.insert(due) }
        }
        if data?.timers.isEmpty == false {
            var t = now.addingTimeInterval(900)
            while t < midnight && dates.count < 40 { dates.insert(t); t.addTimeInterval(900) }
        }
        let entries = dates.sorted().map {
            BoardEntry(date: $0, content: configuration.content, taskChoice: configuration.tasks, snapshot: data)
        }
        return Timeline(entries: entries, policy: .after(midnight.addingTimeInterval(60)))
    }
}

// MARK: - Widget

struct BoardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetShare.kind, intent: BoardConfiguration.self, provider: BoardProvider()) { entry in
            BoardView(entry: entry)
                .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
        }
        .configurationDisplayName("Nameh")
        .description("Your tasks or your work reports. Tick tasks off right here; + adds a new one.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Language

/// The widget speaks the app's language (Settings › Language), not only the system's.
struct BoardLanguage {
    let code: String
    let locale: Locale
    private let bundle: Bundle

    init(_ snapshot: WidgetSnapshot?) {
        let code = snapshot?.language ?? String((Locale.preferredLanguages.first ?? "en").prefix(2))
        self.code = code
        locale = Locale(identifier: snapshot?.localeID ?? code)
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let b = Bundle(path: path) {
            bundle = b
        } else {
            bundle = .main
        }
    }

    var isRTL: Bool { ["fa", "ar", "ur", "ps", "he"].contains(code) }
    var isPersian: Bool { ["fa", "ar", "ur", "ps"].contains(code) }

    func callAsFunction(_ key: String) -> String { bundle.localizedString(forKey: key, value: key, table: nil) }

    /// A text with one number in it ("%@ open").
    func callAsFunction(_ key: String, _ number: Int) -> String {
        callAsFunction(key).replacingOccurrences(of: "%@", with: number.formatted(.number.locale(locale)))
    }

    func font(_ size: CGFloat, bold: Bool = false) -> Font {
        if isPersian { return .custom(bold ? "Vazirmatn-Bold" : "Vazirmatn-Regular", size: size) }
        return .system(size: size, weight: bold ? .semibold : .regular)
    }

    /// "2 h 15 min", "45 min".
    func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .narrow).locale(locale)
        return Duration.seconds(Int64(max(minutes, 0) * 60)).formatted(style)
    }

    func time(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)) }

    func dueText(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return time(date) }
        return date.formatted(Date.FormatStyle().day().month(.abbreviated).locale(locale))
    }
}

// MARK: - Views

struct BoardView: View {
    let entry: BoardEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let lang = BoardLanguage(entry.snapshot)
        content(lang)
            .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
            .environment(\.locale, lang.locale)
    }

    @ViewBuilder
    private func content(_ lang: BoardLanguage) -> some View {
        if let snapshot = entry.snapshot {
            switch entry.content {
            case .tasks: TasksBoard(entry: entry, snapshot: snapshot, lang: lang, family: family)
            case .reports: ReportsBoard(entry: entry, snapshot: snapshot, lang: lang, family: family)
            }
        } else {
            OpenAppBoard(lang: lang, family: family)
        }
    }
}

/// No data yet (the app has not run since the widget arrived).
private struct OpenAppBoard: View {
    let lang: BoardLanguage
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(verbatim: "Nameh")
        case .accessoryCircular:
            ZStack { AccessoryWidgetBackground(); Image(systemName: "checklist") }
        default:
            VStack(spacing: 6) {
                Image(systemName: "checklist").font(.title2)
                Text(verbatim: lang("Open Nameh once to show your tasks and reports here."))
                    .font(lang.font(13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .widgetURL(URL(string: "nameh://tasks"))
        }
    }
}

// MARK: Tasks

private struct TasksBoard: View {
    let entry: BoardEntry
    let snapshot: WidgetSnapshot
    let lang: BoardLanguage
    let family: WidgetFamily

    private var accent: Color { Color(liveHex: snapshot.accentHex) }

    private var tasks: [WidgetTask] {
        let cal = Calendar.current
        let now = entry.date
        return snapshot.tasks.filter { t in
            switch entry.taskChoice {
            case .open: return true
            case .today: return t.due.map { cal.isDate($0, inSameDayAs: now) || $0 < now } ?? false
            case .important: return t.heat >= 0.45
            }
        }
    }

    private var openCount: Int { tasks.filter { !$0.done }.count }

    private var inline: String {
        var text = "☑︎ " + lang("%@ open", openCount)
        if let first = tasks.first(where: { !$0.done }) { text += " · " + first.title }
        return text
    }

    private var title: String {
        switch entry.taskChoice {
        case .open: lang("Tasks")
        case .today: lang("Due today")
        case .important: lang("Important")
        }
    }

    private var rows: Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 4
        case .systemLarge: 9
        case .systemExtraLarge: 16
        default: 2
        }
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(verbatim: inline)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "checklist").font(.system(size: 13, weight: .semibold))
                    Text(verbatim: openCount.formatted(.number.locale(lang.locale))).font(.system(size: 17, weight: .bold))
                }
            }
            .widgetURL(URL(string: "nameh://tasks"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title + " · " + openCount.formatted(.number.locale(lang.locale)))
                    .font(lang.font(13, bold: true))
                ForEach(tasks.filter { !$0.done }.prefix(2)) { t in
                    Text(verbatim: t.title).font(lang.font(13)).lineLimit(1)
                }
                if openCount == 0 { Text(verbatim: lang("Nothing to do")).font(lang.font(13)).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(URL(string: "nameh://tasks"))
        default:
            board
        }
    }

    private var board: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
            BoardHeader(title: title, detail: openCount > 0 ? lang("%@ open", openCount) : nil, icon: "checklist",
                        accent: accent, lang: lang, family: family,
                        addLink: "nameh://tasks?new=1", addWhat: "task")
            if tasks.isEmpty {
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    Label {
                        Text(verbatim: lang("Nothing to do"))
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                    .font(lang.font(14))
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer(minLength: 0)
            } else {
                let shown = Array(tasks.prefix(rows))
                if family == .systemExtraLarge && shown.count > 4 {
                    HStack(alignment: .top, spacing: 16) {
                        list(Array(shown.prefix((shown.count + 1) / 2)))
                        list(Array(shown.dropFirst((shown.count + 1) / 2)))
                    }
                } else {
                    list(shown)
                }
                Spacer(minLength: 0)
                if tasks.count > rows && family != .systemSmall {
                    Text(verbatim: lang("%@ more", tasks.count - rows))
                        .font(lang.font(12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "nameh://tasks"))
    }

    private func list(_ items: [WidgetTask]) -> some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 7) {
            ForEach(items) { task in
                TaskLine(task: task, now: entry.date, accent: accent, lang: lang, compact: family == .systemSmall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct TaskLine: View {
    let task: WidgetTask
    let now: Date
    let accent: Color
    let lang: BoardLanguage
    let compact: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: ToggleTaskIntent(id: task.id)) {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: compact ? 16 : 18))
                    .foregroundStyle(task.done ? accent : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: lang("Tick off task")))

            label
        }
    }

    @ViewBuilder
    private var label: some View {
        let line = HStack(spacing: 4) {
            if task.heat >= 0.75 && !task.done {
                Image(systemName: "flame.fill").font(.system(size: 10)).foregroundStyle(.orange)
            }
            Text(verbatim: task.title)
                .font(lang.font(compact ? 13 : 14))
                .strikethrough(task.done)
                .foregroundStyle(task.done ? Color.secondary : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 2)
            if let due = task.due, !compact {
                Text(verbatim: lang.dueText(due, now: now))
                    .font(lang.font(11))
                    .foregroundStyle(due < now && !task.done ? Color.red : Color.secondary)
            }
        }
        if compact {
            line
        } else if let url = URL(string: "nameh://task?id=\(task.id.uuidString)") {
            Link(destination: url) { line }
        } else {
            line
        }
    }
}

/// Title, a count and the + button.
private struct BoardHeader: View {
    let title: String
    let detail: String?
    let icon: String
    let accent: Color
    let lang: BoardLanguage
    let family: WidgetFamily
    let addLink: String
    let addWhat: String
    var extraLink: (url: String, icon: String)? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(accent)
            Text(verbatim: title).font(lang.font(family == .systemSmall ? 14 : 15, bold: true)).lineLimit(1)
            if let detail, family != .systemSmall {
                Text(verbatim: detail).font(lang.font(12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if family == .systemSmall {
                Button(intent: OpenNewIntent(addWhat)) { plus }
                    .buttonStyle(.plain)
            } else {
                if let extraLink, let url = URL(string: extraLink.url) {
                    Link(destination: url) { circle(extraLink.icon) }
                }
                if let url = URL(string: addLink) {
                    Link(destination: url) { plus }
                }
            }
        }
    }

    private var plus: some View { circle("plus") }

    private func circle(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(accent, in: Circle())
    }
}

// MARK: Reports

private struct ReportsBoard: View {
    let entry: BoardEntry
    let snapshot: WidgetSnapshot
    let lang: BoardLanguage
    let family: WidgetFamily

    private var accent: Color { Color(liveHex: snapshot.accentHex) }
    private var cal: Calendar {
        var c = Calendar.current
        c.firstWeekday = snapshot.firstWeekday
        return c
    }

    /// Seconds logged on a day, running timers included up to now.
    private func total(on day: Date) -> TimeInterval {
        let cal = self.cal
        var sum: TimeInterval = 0
        for e in snapshot.entries where cal.isDate(e.start, inSameDayAs: day) {
            sum += max(0, e.end.timeIntervalSince(e.start))
        }
        if cal.isDate(day, inSameDayAs: entry.date) {
            let midnight = cal.startOfDay(for: entry.date)
            for t in snapshot.timers {
                sum += max(0, entry.date.timeIntervalSince(max(t.start, midnight)))
            }
        }
        return sum
    }

    private var today: TimeInterval { total(on: entry.date) }

    private var week: TimeInterval {
        guard let start = cal.dateInterval(of: .weekOfYear, for: entry.date)?.start else { return today }
        var sum: TimeInterval = 0
        var day = start
        while day <= entry.date {
            sum += total(on: day)
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return sum
    }

    /// The last seven days, oldest first.
    private var days: [(day: Date, seconds: TimeInterval)] {
        let cal = self.cal
        let today = cal.startOfDay(for: entry.date)
        var list: [(day: Date, seconds: TimeInterval)] = []
        for back in (0..<7).reversed() {
            if let day = cal.date(byAdding: .day, value: -back, to: today) { list.append((day: day, seconds: total(on: day))) }
        }
        return list
    }

    private var todaysEntries: [WidgetEntry] {
        snapshot.entries.filter { cal.isDate($0.start, inSameDayAs: entry.date) }.sorted { $0.start > $1.start }
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(verbatim: lang("Today") + " " + lang.duration(today))
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: snapshot.timers.isEmpty ? "clock" : "timer").font(.system(size: 12, weight: .semibold))
                    Text(verbatim: lang.duration(today)).font(.system(size: 11, weight: .bold)).minimumScaleFactor(0.6)
                }
                .padding(4)
            }
            .widgetURL(URL(string: "nameh://reports"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: lang("Today") + " · " + lang.duration(today)).font(lang.font(13, bold: true))
                if let timer = snapshot.timers.first {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                        Text(timerInterval: timer.start...Date.distantFuture, countsDown: false).monospacedDigit()
                    }
                    .font(.system(size: 13))
                    Text(verbatim: timer.title).font(lang.font(12)).lineLimit(1)
                } else {
                    Text(verbatim: lang("This week") + " · " + lang.duration(week)).font(lang.font(13)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(URL(string: "nameh://reports"))
        case .systemSmall:
            small
        default:
            large
        }
    }

    private var header: some View {
        BoardHeader(title: lang("Work reports"), detail: nil, icon: "chart.bar.doc.horizontal", accent: accent,
                    lang: lang, family: family, addLink: "nameh://reports?new=1", addWhat: "report",
                    extraLink: ("nameh://reports?start=1", "timer"))
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Spacer(minLength: 0)
            Text(verbatim: lang("Today")).font(lang.font(12)).foregroundStyle(.secondary)
            Text(verbatim: lang.duration(today)).font(.system(size: 26, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
            if let timer = snapshot.timers.first {
                TimerLine(timer: timer, lang: lang, compact: true)
            } else {
                Text(verbatim: lang("This week") + " " + lang.duration(week))
                    .font(lang.font(12)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "nameh://reports"))
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: lang("Today")).font(lang.font(12)).foregroundStyle(.secondary)
                    Text(verbatim: lang.duration(today)).font(.system(size: 24, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text(verbatim: lang("This week") + " " + lang.duration(week))
                        .font(lang.font(12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                WeekBars(days: days, accent: accent, lang: lang)
                    .frame(width: family == .systemMedium ? 150 : 190, height: family == .systemMedium ? 64 : 76)
            }
            ForEach(snapshot.timers.prefix(family == .systemMedium ? 1 : 3)) { timer in
                TimerLine(timer: timer, lang: lang, compact: false)
            }
            if family != .systemMedium {
                Divider()
                let rows = family == .systemExtraLarge ? 10 : 6
                if todaysEntries.isEmpty {
                    Text(verbatim: lang("Nothing logged today yet."))
                        .font(lang.font(13)).foregroundStyle(.secondary)
                } else {
                    ForEach(todaysEntries.prefix(rows)) { e in
                        EntryLine(entry: e, lang: lang)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "nameh://reports"))
    }
}

private struct TimerLine: View {
    let timer: WidgetTimer
    let lang: BoardLanguage
    let compact: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color(liveHex: timer.colorHex)).frame(width: 7, height: 7)
            if !compact {
                Text(verbatim: timer.title).font(lang.font(13)).lineLimit(1)
                Spacer(minLength: 4)
            }
            Text(timerInterval: timer.start...Date.distantFuture, countsDown: false)
                .font(.system(size: compact ? 12 : 13, weight: .semibold).monospacedDigit())
                .frame(maxWidth: compact ? 70 : 80, alignment: compact ? .leading : .trailing)
            if !compact {
                Button(intent: FinishTimerIntent(id: timer.id)) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color(liveHex: timer.colorHex))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: lang("End timer")))
            }
        }
    }
}

private struct EntryLine: View {
    let entry: WidgetEntry
    let lang: BoardLanguage

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Color(liveHex: entry.colorHex)).frame(width: 4, height: 16)
            Text(verbatim: entry.title).font(lang.font(13)).lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: lang.time(entry.start) + "–" + lang.time(entry.end))
                .font(lang.font(11))
                .foregroundStyle(.secondary)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

/// Bars for the last seven days, today last.
private struct WeekBars: View {
    let days: [(day: Date, seconds: TimeInterval)]
    let accent: Color
    let lang: BoardLanguage

    var body: some View {
        let most = max(days.map(\.seconds).max() ?? 0, 3600)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, item in
                VStack(spacing: 3) {
                    GeometryReader { geo in
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(index == days.count - 1 ? accent : accent.opacity(0.45))
                                .frame(height: max(2, geo.size.height * CGFloat(item.seconds / most)))
                        }
                    }
                    Text(verbatim: item.day.formatted(Date.FormatStyle().weekday(.narrow).locale(lang.locale)))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Sample (widget gallery)

extension WidgetSnapshot {
    static var sample: WidgetSnapshot {
        let lang = BoardLanguage(nil)
        let now = Date.now
        let cal = Calendar.current
        var s = WidgetSnapshot()
        s.language = lang.code
        s.localeID = lang.locale.identifier
        s.tasks = [
            WidgetTask(id: UUID(), title: lang("Plan the week"), due: cal.date(bySettingHour: 17, minute: 0, second: 0, of: now), heat: 0.8),
            WidgetTask(id: UUID(), title: lang("Answer the offer"), due: nil, heat: 0.5),
            WidgetTask(id: UUID(), title: lang("Call the dentist"), due: nil, heat: 0.2),
            WidgetTask(id: UUID(), title: lang("Buy a present"), due: nil, heat: 0.1),
        ]
        let start = cal.startOfDay(for: now)
        s.entries = (0..<7).flatMap { back -> [WidgetEntry] in
            guard let day = cal.date(byAdding: .day, value: -back, to: start) else { return [] }
            let hours = [3.5, 5, 2, 6, 4.5, 1, 2.5][back]
            let begin = day.addingTimeInterval(9 * 3600)
            return [WidgetEntry(id: UUID(), title: lang("Project work"), start: begin, end: begin.addingTimeInterval(hours * 3600),
                                colorHex: "#4C6EF5")]
        }
        return s
    }
}
