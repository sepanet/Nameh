import SwiftUI
import EventKit

/// The ways the Calendar tab can show time: one day, a few days or a week on an hour grid,
/// a month grid with everything in that month listed below, an upcoming list, and a year overview.
enum CalendarMode: String, CaseIterable, Identifiable {
    case day, threeDay, week, month, schedule, year
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .day: "Day"
        case .threeDay: "3 days"
        case .week: "Week"
        case .month: "Month"
        case .schedule: "Schedule"
        case .year: "Year"
        }
    }

    var titleText: String {
        switch self {
        case .day: String(localized: "Day")
        case .threeDay: String(localized: "3 days")
        case .week: String(localized: "Week")
        case .month: String(localized: "Month")
        case .schedule: String(localized: "Schedule")
        case .year: String(localized: "Year")
        }
    }

    var icon: String {
        switch self {
        case .day: "calendar.day.timeline.left"
        case .threeDay: "rectangle.split.3x1"
        case .week: "rectangle.split.3x3"
        case .month: "calendar"
        case .schedule: "list.bullet.below.rectangle"
        case .year: "square.grid.3x3"
        }
    }

    /// The span of time loaded for this mode around `date`.
    func interval(for date: Date, calendar cal: Calendar) -> DateInterval {
        let day = cal.startOfDay(for: date)
        func days(_ n: Int) -> DateInterval {
            DateInterval(start: day, end: cal.date(byAdding: .day, value: n, to: day) ?? day.addingTimeInterval(Double(n) * 86400))
        }
        switch self {
        case .day: return days(1)
        case .threeDay: return days(3)
        case .schedule: return days(60)
        case .week: return cal.dateInterval(of: .weekOfYear, for: date) ?? days(7)
        case .year: return cal.dateInterval(of: .year, for: date) ?? days(365)
        case .month:
            guard let month = cal.dateInterval(of: .month, for: date),
                  let first = cal.dateInterval(of: .weekOfYear, for: month.start),
                  let last = cal.dateInterval(of: .weekOfYear, for: month.end.addingTimeInterval(-1)) else { return days(31) }
            return DateInterval(start: first.start, end: last.end)
        }
    }

    /// Moves `date` one page forwards or backwards.
    func step(_ date: Date, by n: Int, calendar cal: Calendar) -> Date {
        let result: Date?
        switch self {
        case .day: result = cal.date(byAdding: .day, value: n, to: date)
        case .threeDay: result = cal.date(byAdding: .day, value: 3 * n, to: date)
        case .week: result = cal.date(byAdding: .weekOfYear, value: n, to: date)
        case .month: result = cal.date(byAdding: .month, value: n, to: date)
        case .schedule: result = cal.date(byAdding: .day, value: 30 * n, to: date)
        case .year: result = cal.date(byAdding: .year, value: n, to: date)
        }
        return result ?? date
    }
}

extension SettingsStore {
    /// A date format in the app's language and calendar, to add fields to.
    var dateStyle: Date.FormatStyle { Date.FormatStyle(locale: locale, calendar: calendar) }
}

extension AgendaItem {
    /// Items that touch the day starting at `day`.
    static func on(_ day: Date, in items: [AgendaItem], calendar cal: Calendar) -> [AgendaItem] {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        return items.filter { item in
            item.allDay ? (item.start < end && max(item.end, item.start.addingTimeInterval(1)) > start)
                        : (item.start < end && item.end > start) || item.start == start
        }
        .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }
}

/// "‹  May 2026  ›" above the non-day views.
struct CalendarPager: View {
    let title: String
    var back: () -> Void
    var forward: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            Button(action: back) { Image(systemName: "chevron.backward").frame(width: 36, height: 32) }
            Spacer()
            Text(verbatim: title).appFont(.headline)
            Spacer()
            Button(action: forward) { Image(systemName: "chevron.forward").frame(width: 36, height: 32) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(theme.surface)
    }
}

// MARK: - Hour grid (3 days, week)

struct TimeGridView: View {
    let days: [Date]
    let items: [AgendaItem]
    var onOpenDay: (Date) -> Void
    var onTap: (AgendaItem) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal
    @Environment(SettingsStore.self) private var settings
    // The Mac has room for taller hours and larger text.
    private let hourHeight: CGFloat = Platform.isMac ? 58 : 46
    private let gutter: CGFloat = Platform.isMac ? 54 : 40
    private let small: CGFloat = Platform.isMac ? 11 : 10
    private let titleSize: CGFloat = Platform.isMac ? 12.5 : 10

    struct Block: Identifiable {
        let item: AgendaItem
        let top: CGFloat
        let height: CGFloat
        let lane: Int
        var lanes: Int
        var id: String { item.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // A fixed-height spacer: a bare Color.clear would grow and push the hours down half the screen.
                Color.clear.frame(width: gutter, height: 1)
                ForEach(days, id: \.self) { day in
                    Button { onOpenDay(day) } label: { dayHeader(day) }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
            if days.contains(where: { !allDay($0).isEmpty }) {
                HStack(alignment: .top, spacing: 0) {
                    Image(systemName: "sun.max").font(.caption2).foregroundStyle(theme.secondaryText).frame(width: gutter)
                    ForEach(days, id: \.self) { day in
                        VStack(spacing: 2) {
                            ForEach(allDay(day).prefix(3)) { item in
                                Button { onTap(item) } label: { chip(item) }.buttonStyle(.plain).eventMenu(item)
                            }
                            if allDay(day).count > 3 {
                                Text(verbatim: "+\(allDay(day).count - 3)").font(.caption2).foregroundStyle(theme.secondaryText)
                            }
                        }
                        .padding(.horizontal, 1)
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { hour in
                                HStack(alignment: .top, spacing: 0) {
                                    Text(verbatim: hourLabel(hour))
                                        .font(.system(size: small))
                                        .foregroundStyle(theme.secondaryText)
                                        .frame(width: gutter - 4, alignment: .trailing)
                                        .padding(.trailing, 4)
                                        .offset(y: -6)
                                        .opacity(hour == 0 ? 0 : 1)
                                    Rectangle().fill(theme.separator.opacity(0.6)).frame(height: 0.5)
                                }
                                .frame(height: hourHeight, alignment: .top)
                                .id(hour)
                            }
                        }
                        HStack(spacing: 0) {
                            Color.clear.frame(width: gutter)
                            ForEach(days, id: \.self) { day in
                                column(day)
                                    .overlay(alignment: .leading) {
                                        Rectangle().fill(theme.separator.opacity(0.6)).frame(width: 0.5)
                                    }
                            }
                        }
                        .frame(height: hourHeight * 24)
                    }
                    .padding(.top, 8)
                }
                .onAppear {
                    let hour = cal.component(.hour, from: .now)
                    proxy.scrollTo(max(0, min(hour, 20) - 1), anchor: .top)
                }
            }
        }
    }

    private func dayHeader(_ day: Date) -> some View {
        let today = cal.isDateInToday(day)
        return VStack(spacing: 2) {
            Text(verbatim: day.formatted(settings.dateStyle.weekday(Platform.isMac ? .wide : .abbreviated)))
                .font(Platform.isMac ? .callout : .caption2).foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            Text(verbatim: day.formatted(settings.dateStyle.day()))
                .font((Platform.isMac ? Font.title3 : .callout).weight(today ? .bold : .regular))
                .foregroundStyle(today ? Color.white : theme.text)
                .frame(width: Platform.isMac ? 34 : 28, height: Platform.isMac ? 34 : 28)
                .background(Circle().fill(today ? theme.accent : .clear))
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = cal.date(bySettingHour: hour, minute: 0, second: 0, of: days.first ?? .now) ?? .now
        return date.formatted(settings.dateStyle.hour())
    }

    private func allDay(_ day: Date) -> [AgendaItem] {
        AgendaItem.on(day, in: items, calendar: cal).filter(\.allDay)
    }

    private func chip(_ item: AgendaItem) -> some View {
        HStack(spacing: 2) {
            if item.taskID != nil { Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 8)) }
            Text(verbatim: item.title).lineLimit(1)
        }
        .font(.system(size: small, weight: .medium))
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4).fill(item.color.opacity(0.25)))
        .foregroundStyle(theme.text)
    }

    private func column(_ day: Date) -> some View {
        let blocks = layout(day)
        return GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(blocks) { block in
                    let w = width / CGFloat(max(1, block.lanes))
                    Button { onTap(block.item) } label: { blockView(block.item, height: block.height) }
                        .buttonStyle(.plain)
                        .eventMenu(block.item)
                        .frame(width: max(0, w - 2), height: block.height)
                        .offset(x: w * CGFloat(block.lane) + 1, y: block.top)
                }
                if cal.isDateInToday(day) {
                    let now = Date.now.timeIntervalSince(cal.startOfDay(for: day)) / 3600
                    Rectangle().fill(Color.red).frame(height: 1.5)
                        .overlay(alignment: .leading) { Circle().fill(Color.red).frame(width: 7, height: 7).offset(x: -3) }
                        .offset(y: CGFloat(now) * hourHeight)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func blockView(_ item: AgendaItem, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(item.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 2) {
                    if item.taskID != nil { Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 8)) }
                    Text(verbatim: item.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(height > 36 ? 3 : 1)
                }
                if height > 34 {
                    Text(verbatim: item.start.formatted(settings.dateStyle.hour().minute()))
                        .font(.system(size: small - 1)).foregroundStyle(theme.secondaryText)
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(item.color.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .foregroundStyle(theme.text)
    }

    /// Places the timed items of one day, putting overlapping ones side by side.
    private func layout(_ day: Date) -> [Block] {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        let timed = items.filter { !$0.allDay && $0.start < end && $0.end > start }.sorted { $0.start < $1.start }
        var blocks: [Block] = []
        var cluster: [Int] = []
        var laneEnds: [Date] = []
        var clusterEnd = Date.distantPast
        func close() {
            for i in cluster { blocks[i].lanes = laneEnds.count }
            cluster = []
            laneEnds = []
        }
        for item in timed {
            let s = max(item.start, start)
            let e = min(max(item.end, item.start.addingTimeInterval(1200)), end)
            if s >= clusterEnd { close() }
            let lane = laneEnds.firstIndex { $0 <= s } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(e) } else { laneEnds[lane] = e }
            clusterEnd = max(clusterEnd, e)
            let top = CGFloat(s.timeIntervalSince(start) / 3600) * hourHeight
            let height = max(18, CGFloat(e.timeIntervalSince(s) / 3600) * hourHeight - 1)
            blocks.append(Block(item: item, top: top, height: height, lane: lane, lanes: 1))
            cluster.append(blocks.count - 1)
        }
        close()
        return blocks
    }
}

// MARK: - Month

/// Weeks of one month; each day shows up to three coloured titles.
struct MonthGridView: View {
    let month: Date
    let items: [AgendaItem]
    var selected: Date?
    var onSelect: (Date) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal
    @Environment(SettingsStore.self) private var settings

    private var weeks: [[Date]] {
        let range = CalendarMode.month.interval(for: month, calendar: cal)
        var days: [Date] = []
        var d = range.start
        while d < range.end, days.count < 42 {
            days.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d.addingTimeInterval(86400)
        }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
    }

    private var symbols: [String] {
        let s = cal.veryShortWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Text(verbatim: s).font(.caption2.weight(.semibold)).foregroundStyle(theme.secondaryText).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 4)
            ForEach(weeks, id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { day in
                        Button { onSelect(day) } label: { cell(day) }.buttonStyle(.plain)
                    }
                }
                Divider()
            }
        }
    }

    private func cell(_ day: Date) -> some View {
        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
        let today = cal.isDateInToday(day)
        let isSelected = selected.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let list = AgendaItem.on(day, in: items, calendar: cal)
        return VStack(spacing: 2) {
            Text(verbatim: day.formatted(settings.dateStyle.day()))
                .font(.caption.weight(today ? .bold : .regular))
                .foregroundStyle(today ? Color.white : (inMonth ? theme.text : theme.secondaryText.opacity(0.6)))
                .frame(width: 22, height: 22)
                .background(Circle().fill(today ? theme.accent : .clear))
            ForEach(list.prefix(3)) { item in
                Text(verbatim: item.title)
                    .font(.system(size: 8.5, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 2).fill(item.color.opacity(item.allDay ? 0.35 : 0.18)))
                    .strikethrough(item.done)
            }
            if list.count > 3 {
                Text(verbatim: "+\(list.count - 3)").font(.system(size: 8)).foregroundStyle(theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(1)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 6).stroke(isSelected ? theme.accent : .clear, lineWidth: 1.5))
        .opacity(inMonth ? 1 : 0.55)
        .contentShape(Rectangle())
    }
}

// MARK: - Month on the Mac

/// A month that fills the window: every day is a tall box with as many events as fit.
/// Click a day to see it in the sidebar, double-click to open it.
struct MacMonthGrid: View {
    let month: Date
    let items: [AgendaItem]
    var selected: Date?
    var onSelect: (Date) -> Void
    var onOpen: (Date) -> Void
    var onTap: (AgendaItem) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal
    @Environment(SettingsStore.self) private var settings

    private var weeks: [[Date]] {
        let range = CalendarMode.month.interval(for: month, calendar: cal)
        var days: [Date] = []
        var d = range.start
        while d < range.end, days.count < 42 {
            days.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d.addingTimeInterval(86400)
        }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
    }

    private var symbols: [String] {
        let s = cal.standaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Text(verbatim: s)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            Divider()
            GeometryReader { geo in
                let rows = weeks
                let height = geo.size.height / CGFloat(max(1, rows.count))
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(week, id: \.self) { day in cell(day, height: height) }
                        }
                        .frame(height: height)
                    }
                }
            }
        }
    }

    private func cell(_ day: Date, height: CGFloat) -> some View {
        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
        let today = cal.isDateInToday(day)
        let isSelected = selected.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let list = AgendaItem.on(day, in: items, calendar: cal)
        let room = max(0, Int((height - 34) / 20))
        let shown = list.count > room ? max(0, room - 1) : list.count
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Spacer()
                Text(verbatim: day.formatted(settings.dateStyle.day()))
                    .font(.callout.weight(today ? .bold : .medium))
                    .foregroundStyle(today ? Color.white : (inMonth ? theme.text : theme.secondaryText))
                    .frame(minWidth: 26, minHeight: 26)
                    .background(Circle().fill(today ? theme.accent : .clear))
            }
            ForEach(list.prefix(shown)) { item in
                Button { onTap(item) } label: { chip(item) }
                    .buttonStyle(.plain)
                    .eventMenu(item)
            }
            if list.count > shown {
                Text("+\(list.count - shown) more")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.secondaryText)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(isSelected ? theme.accent.opacity(0.10) : (inMonth ? Color.clear : theme.secondaryText.opacity(0.05)))
        .overlay(alignment: .trailing) { Rectangle().fill(theme.separator.opacity(0.6)).frame(width: 0.5) }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.separator.opacity(0.6)).frame(height: 0.5) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onOpen(day) }
        .onTapGesture { onSelect(day) }
    }

    private func chip(_ item: AgendaItem) -> some View {
        HStack(spacing: 5) {
            if item.taskID != nil {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 10))
            } else if !item.allDay {
                Circle().fill(item.color).frame(width: 7, height: 7)
            }
            if !item.allDay {
                Text(verbatim: item.start.formatted(settings.dateStyle.hour().minute()))
                    .foregroundStyle(theme.secondaryText)
            }
            Text(verbatim: item.title).lineLimit(1).strikethrough(item.done)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 5)
        .frame(height: 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4).fill(item.allDay ? item.color.opacity(0.3) : Color.clear))
        .foregroundStyle(theme.text)
        .contentShape(Rectangle())
    }
}

// MARK: - Year

/// Twelve small months; the darker a day, the busier it is.
struct YearHeatmapView: View {
    let year: Date
    let items: [AgendaItem]
    var onOpenMonth: (Date) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal
    @Environment(SettingsStore.self) private var settings

    private var months: [Date] {
        guard let range = cal.dateInterval(of: .year, for: year) else { return [] }
        var list: [Date] = []
        var d = range.start
        while d < range.end, list.count < 13 {
            list.append(d)
            d = cal.date(byAdding: .month, value: 1, to: d) ?? range.end
        }
        return list
    }

    /// Number of items per day, keyed by start of day.
    private var counts: [Date: Int] {
        var map: [Date: Int] = [:]
        for item in items {
            map[cal.startOfDay(for: item.start), default: 0] += 1
        }
        return map
    }

    var body: some View {
        let counts = counts
        let peak = max(1, counts.values.max() ?? 1)
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 18) {
                ForEach(months, id: \.self) { month in
                    Button { onOpenMonth(month) } label: { mini(month, counts: counts, peak: peak) }
                        .buttonStyle(.plain)
                }
            }
            .padding()
            HStack(spacing: 4) {
                Text("Less").font(.caption2)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { v in
                    RoundedRectangle(cornerRadius: 2).fill(heat(v)).frame(width: 12, height: 12)
                }
                Text("More").font(.caption2)
            }
            .foregroundStyle(theme.secondaryText)
            .padding(.bottom)
        }
    }

    private func heat(_ v: Double) -> Color {
        v <= 0 ? theme.separator.opacity(0.35) : theme.accent.opacity(0.2 + 0.8 * v)
    }

    private func mini(_ month: Date, counts: [Date: Int], peak: Int) -> some View {
        let range = CalendarMode.month.interval(for: month, calendar: cal)
        var days: [Date] = []
        var d = range.start
        while d < range.end, days.count < 42 {
            days.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? range.end
        }
        let total = days.filter { cal.isDate($0, equalTo: month, toGranularity: .month) }.reduce(0) { $0 + (counts[$1] ?? 0) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: month.formatted(settings.dateStyle.month(.wide)))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(cal.isDate(month, equalTo: .now, toGranularity: .month) ? theme.accent : theme.text)
                Spacer()
                if total > 0 { Text(verbatim: total.formatted(.number.locale(settings.locale))).font(.system(size: 9)).foregroundStyle(theme.secondaryText) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(days, id: \.self) { day in
                    let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(inMonth ? heat(Double(counts[day] ?? 0) / Double(peak)) : .clear)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            if inMonth && cal.isDateInToday(day) {
                                RoundedRectangle(cornerRadius: 1.5).stroke(Color.red, lineWidth: 1)
                            }
                        }
                }
            }
        }
    }
}

// MARK: - Lists (month below the grid, schedule)

/// Days with their items, one section per day; days without anything are left out.
struct AgendaDaySections: View {
    let range: DateInterval
    let items: [AgendaItem]
    var onOpenDay: (Date) -> Void
    var onTap: (AgendaItem) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.calendar) private var cal
    @Environment(SettingsStore.self) private var settings

    private var days: [(Date, [AgendaItem])] {
        var list: [(Date, [AgendaItem])] = []
        var d = cal.startOfDay(for: range.start)
        while d < range.end, list.count < 400 {
            let entries = AgendaItem.on(d, in: items, calendar: cal)
            if !entries.isEmpty { list.append((d, entries)) }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? range.end
        }
        return list
    }

    var body: some View {
        let days = days
        if days.isEmpty {
            Section {
                Text("Nothing planned in this period.").foregroundStyle(theme.secondaryText)
            }
            .listRowBackground(theme.surface)
        }
        ForEach(days, id: \.0) { day, entries in
            Section {
                ForEach(entries) { item in
                    Button { onTap(item) } label: { EventRow(item: item) }
                        .buttonStyle(.plain)
                        .eventMenu(item)
                }
            } header: {
                Button { onOpenDay(day) } label: {
                    HStack {
                        Text(verbatim: settings.format(day, date: .complete, time: .omitted))
                        if cal.isDateInToday(day) { Text("Today").foregroundStyle(theme.accent) }
                    }
                }
                .id(day)
            }
            .listRowBackground(theme.surface)
        }
    }
}


// MARK: - What can be done with an event (hold it, or right-click on the Mac)

enum EventAction { case edit, task, report, delete }

private struct EventActionKey: EnvironmentKey {
    static let defaultValue: ((AgendaItem, EventAction) -> Void)? = nil
}

extension EnvironmentValues {
    /// Set by the calendar screen; the event views offer its actions in a context menu.
    var eventAction: ((AgendaItem, EventAction) -> Void)? {
        get { self[EventActionKey.self] }
        set { self[EventActionKey.self] = newValue }
    }
}

private struct EventMenu: ViewModifier {
    let item: AgendaItem
    @Environment(\.eventAction) private var action

    func body(content: Content) -> some View {
        if let action, item.taskID == nil {
            content.contextMenu {
                if item.canEdit {
                    Button { action(item, .edit) } label: { Label("Edit", systemImage: "pencil") }
                }
                Button { action(item, .task) } label: { Label("Add to tasks", systemImage: "checkmark.circle") }
                Button { action(item, .report) } label: { Label("Add to report", systemImage: "chart.pie") }
                if item.canEdit {
                    Divider()
                    Button(role: .destructive) { action(item, .delete) } label: { Label("Delete", systemImage: "trash") }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Edit, add to tasks, add to report and delete, for an event of the calendar.
    func eventMenu(_ item: AgendaItem) -> some View { modifier(EventMenu(item: item)) }
}

// MARK: - Which calendars show

/// The calendars of the iPhone or Mac (iCloud, Google, Exchange …) and those added in Nameh, each with a tick:
/// untick one and its events leave the calendar, like the Calendars list of Apple's Calendar. Nothing is deleted.
struct CalendarVisibilitySheet: View {
    @Environment(CalendarService.self) private var service
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    /// iOS calendars by account (source), in the system's order.
    private var groups: [(title: String, calendars: [EKCalendar])] {
        guard service.eventsAccess else { return [] }
        let all = service.store.calendars(for: .event)
        var order: [String] = []
        var map: [String: [EKCalendar]] = [:]
        for c in all {
            let key = c.source?.title ?? ""
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(c)
        }
        return order.map { ($0, (map[$0] ?? []).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) }
    }

    private var davGroups: [(account: DavAccount, collections: [DavCollection])] {
        DavStore.shared.calendarAccounts.map { ($0, $0.collections.filter(\.enabled)) }.filter { !$0.collections.isEmpty }
    }

    private var allIDs: [String] {
        groups.flatMap { $0.calendars.map(\.calendarIdentifier) }
            + davGroups.flatMap { g in g.collections.map { DavCalendarKey.key(account: g.account.id, name: $0.name) } }
    }

    var body: some View {
        NavigationStack {
            List {
                if !service.eventsAccess && davGroups.isEmpty {
                    Text("Nameh has no access to your calendars yet.")
                        .foregroundStyle(theme.secondaryText)
                        .listRowBackground(theme.surface)
                }
                ForEach(groups, id: \.title) { group in
                    Section {
                        ForEach(group.calendars, id: \.calendarIdentifier) { c in
                            row(title: c.title, color: Color(cgColor: c.cgColor), id: c.calendarIdentifier)
                        }
                    } header: {
                        Text(verbatim: group.title.isEmpty ? String(localized: "Calendars") : group.title)
                    }
                    .listRowBackground(theme.surface)
                }
                ForEach(davGroups, id: \.account.id) { group in
                    Section {
                        ForEach(group.collections) { c in
                            row(title: c.name, color: Color(hex: c.colorHex ?? group.account.colorHex),
                                id: DavCalendarKey.key(account: group.account.id, name: c.name))
                        }
                    } header: {
                        Text(verbatim: group.account.name)
                    }
                    .listRowBackground(theme.surface)
                }
                if !allIDs.isEmpty {
                    Section {
                        let anyHidden = allIDs.contains { settings.data.hiddenCalendars.contains($0) }
                        Button(anyHidden ? "Show all" : "Hide all") {
                            // The list of calendars reads the settings (CalDAV accounts live there), so it is worked out
                            // before the settings change: reading them while they are being changed stops the app.
                            let ids = Set(allIDs)
                            var hidden = settings.data.hiddenCalendars
                            if anyHidden {
                                hidden.removeAll { ids.contains($0) }
                            } else {
                                hidden = Array(Set(hidden).union(ids))
                            }
                            withAnimation { settings.data.hiddenCalendars = hidden }
                        }
                    } footer: {
                        Text("Hidden calendars are only left out here; their events stay in the calendar app and on the server.")
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .navigationTitle("Calendars")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(title: String, color: Color, id: String) -> some View {
        let shown = !settings.data.hiddenCalendars.contains(id)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { settings.toggleCalendar(id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: shown ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(shown ? color : theme.secondaryText)
                Text(verbatim: title)
                    .foregroundStyle(shown ? theme.text : theme.secondaryText)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }
}
