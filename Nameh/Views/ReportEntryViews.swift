import SwiftUI
import SwiftData

// MARK: - Entry modes

/// How much the new-entry sheet asks for. The floating button switches between them.
enum ReportEntryMode: Int, CaseIterable {
    case simple, medium, detailed

    var title: String {
        switch self {
        case .simple: return String(localized: "Simple")
        case .medium: return String(localized: "Medium")
        case .detailed: return String(localized: "Detailed")
        }
    }

    var icon: String {
        switch self {
        case .simple: return "hare"
        case .medium: return "gauge.medium"
        case .detailed: return "calendar.badge.clock"
        }
    }

    var next: ReportEntryMode { ReportEntryMode(rawValue: (rawValue + 1) % ReportEntryMode.allCases.count) ?? .simple }
}

/// A rough time of day for simple entries.
enum DayPart: Int, CaseIterable, Identifiable {
    case now, morning, noon, afternoon, evening, night
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .now: return String(localized: "Just now")
        case .morning: return String(localized: "Morning")
        case .noon: return String(localized: "Noon")
        case .afternoon: return String(localized: "Afternoon")
        case .evening: return String(localized: "Evening")
        case .night: return String(localized: "Night")
        }
    }

    var icon: String {
        switch self {
        case .now: return "clock"
        case .morning: return "sunrise"
        case .noon: return "sun.max"
        case .afternoon: return "sun.min"
        case .evening: return "sunset"
        case .night: return "moon.stars"
        }
    }

    /// When something done in this part of the day starts.
    var hour: Int {
        switch self {
        case .now: return 0
        case .morning: return 9
        case .noon: return 12
        case .afternoon: return 15
        case .evening: return 19
        case .night: return 22
        }
    }

    static func current(_ date: Date = .now) -> DayPart {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: return .morning
        case 11..<14: return .noon
        case 14..<18: return .afternoon
        case 18..<22: return .evening
        default: return .night
        }
    }
}

/// The days a simple entry can be on, as days before today.
enum ReportDay {
    static let simple = [0, 1, 2, 7]
    static let medium = [0, 1, 2]

    static func title(_ offset: Int) -> String {
        switch offset {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Yesterday")
        case 2: return String(localized: "Day before yesterday")
        default: return String(localized: "Last week")
        }
    }
}

// MARK: - Timing and guesses

enum ReportTiming {
    static let presets = [5, 10, 30, 60, 120, 180, 300]

    /// Simple entries: "just now" ends now; a part of the day sets the start. Nothing ends in the future.
    static func simple(minutes: Int, dayOffset: Int, part: DayPart, now: Date = .now) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let length = Double(max(minutes, 1)) * 60
        let day = cal.date(byAdding: .day, value: -dayOffset, to: now) ?? now
        let p = (part == .now && dayOffset != 0) ? DayPart.current(now) : part
        if p == .now { return (now.addingTimeInterval(-length), now) }
        let start = cal.date(bySettingHour: p.hour, minute: 0, second: 0, of: day) ?? now
        let end = start.addingTimeInterval(length)
        if end > now { return (now.addingTimeInterval(-length), now) }
        return (start, end)
    }

    /// The category last used for the same title, or for the title sharing the most words.
    static func guessCategory(_ title: String, in entries: [JournalEntry]) -> UUID? {
        let t = title.lowercased().trimmed
        guard t.count >= 3 else { return nil }
        if let same = entries.first(where: { $0.title.lowercased().trimmed == t }) { return same.categoryID }
        let words = Set(t.split(separator: " ").map(String.init).filter { $0.count > 2 })
        guard !words.isEmpty else { return nil }
        var bestScore = 0
        var best: UUID?
        for e in entries.prefix(200) {
            let score = words.intersection(Set(e.title.lowercased().split(separator: " ").map(String.init))).count
            if score > bestScore {
                bestScore = score
                best = e.categoryID
            }
        }
        return best
    }
}

/// Reads durations, days and parts of the day out of what the user typed:
/// "gym 2h yesterday evening", "۳۰ دقیقه پیاده‌روی دیشب", "Einkaufen gestern nachmittag 45 min".
enum ReportTextParser {
    struct Result: Equatable {
        var title = ""
        var minutes: Int?
        var dayOffset: Int?
        var part: DayPart?
        var isEmpty: Bool { minutes == nil && dayOffset == nil && part == nil }
    }

    private static let hourUnits = ["hours", "hour", "hrs", "hr", "h", "stunden", "stunde", "std", "ساعت", "heures", "heure",
                                    "horas", "hora"]
    private static let minuteUnits = ["minutes", "minute", "minuten", "mins", "min", "m", "دقیقه", "minutos", "minuto"]
    private static let wordDurations: [(String, Int)] = [
        ("half an hour", 30), ("eine halbe stunde", 30), ("halbe stunde", 30), ("نیم ساعت", 30), ("une demi-heure", 30),
        ("media hora", 30), ("an hour", 60), ("one hour", 60), ("eine stunde", 60), ("یک ساعت", 60), ("une heure", 60),
        ("una hora", 60),
    ]
    private static let dayWords: [(String, Int, DayPart?)] = [
        ("day before yesterday", 2, nil), ("vorgestern", 2, nil), ("پریروز", 2, nil), ("avant-hier", 2, nil), ("anteayer", 2, nil),
        ("last night", 1, .night), ("دیشب", 1, .night), ("gestern morgen", 1, .morning), ("gestern früh", 1, .morning),
        ("yesterday", 1, nil), ("gestern", 1, nil), ("دیروز", 1, nil), ("ayer", 1, nil),
        ("last week", 7, nil), ("letzte woche", 7, nil), ("vorige woche", 7, nil), ("letzter woche", 7, nil),
        ("هفته پیش", 7, nil), ("هفته قبل", 7, nil), ("هفته گذشته", 7, nil), ("la semaine dernière", 7, nil),
        ("la semana pasada", 7, nil),
        ("this morning", 0, .morning), ("heute morgen", 0, .morning), ("heute früh", 0, .morning), ("tonight", 0, .evening),
        ("امشب", 0, .night), ("hier soir", 1, .evening), ("hier matin", 1, .morning), ("hier après-midi", 1, .afternoon),
        ("ce soir", 0, .evening), ("ce matin", 0, .morning), ("anoche", 1, .night), ("esta mañana", 0, .morning),
        ("esta tarde", 0, .afternoon), ("esta noche", 0, .night), ("today", 0, nil), ("heute", 0, nil), ("امروز", 0, nil), ("aujourd'hui", 0, nil), ("hoy", 0, nil),
    ]
    private static let partWords: [(String, DayPart)] = [
        ("morning", .morning), ("vormittags", .morning), ("vormittag", .morning), ("morgens", .morning), ("صبح", .morning),
        ("matin", .morning), ("por la mañana", .morning), ("por la tarde", .afternoon), ("por la noche", .night),
        ("midday", .noon), ("noon", .noon), ("mittags", .noon), ("mittag", .noon), ("ظهر", .noon),
        ("midi", .noon), ("mediodía", .noon), ("afternoon", .afternoon), ("nachmittags", .afternoon), ("nachmittag", .afternoon),
        ("بعدازظهر", .afternoon), ("بعد از ظهر", .afternoon), ("عصر", .afternoon), ("après-midi", .afternoon),
        ("tarde", .afternoon), ("evening", .evening), ("abends", .evening), ("abend", .evening), ("غروب", .evening),
        ("soirée", .evening), ("soir", .evening), ("night", .night), ("nachts", .night), ("nacht", .night), ("شب", .night),
        ("nuit", .night), ("noche", .night),
    ]
    private static let connectors: Set<String> = ["for", "für", "about", "around", "ca", "ca.", "etwa", "at", "von", "and", "und",
                                                  "برای", "حدود", "و", "pendant", "durante", "por", "-", "–", ","]

    static func parse(_ text: String) -> Result {
        var s = text
        var r = Result()
        // Longer phrases first, so "بعد از ظهر" is taken before "ظهر" and "day before yesterday" before "yesterday".
        for (phrase, m) in wordDurations.sorted(by: { $0.0.count > $1.0.count }) where r.minutes == nil {
            if let range = find(phrase, in: s) {
                r.minutes = m
                s.removeSubrange(range)
            }
        }
        if r.minutes == nil, let found = numberDuration(in: s) {
            r.minutes = found.minutes
            s.removeSubrange(found.range)
        }
        for (phrase, offset, part) in dayWords.sorted(by: { $0.0.count > $1.0.count }) where r.dayOffset == nil {
            if let range = find(phrase, in: s) {
                r.dayOffset = offset
                if let part { r.part = part }
                s.removeSubrange(range)
            }
        }
        for (phrase, part) in partWords.sorted(by: { $0.0.count > $1.0.count }) where r.part == nil {
            if let range = find(phrase, in: s) {
                r.part = part
                s.removeSubrange(range)
            }
        }
        r.title = tidy(s)
        return r
    }

    /// "45", "1.5h", "۹۰ دقیقه" → minutes; a bare number counts as minutes.
    static func minutes(in text: String) -> Int? {
        let t = text.trimmed
        if let found = numberDuration(in: t) { return found.minutes }
        if let v = number(t), v > 0, v <= 24 * 60 { return Int(v.rounded()) }
        return nil
    }

    private static func find(_ phrase: String, in s: String) -> Range<String.Index>? {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: phrase) + "(?![\\p{L}\\p{N}])"
        return s.range(of: pattern, options: [.regularExpression, .caseInsensitive])
    }

    private static func numberDuration(in s: String) -> (minutes: Int, range: Range<String.Index>)? {
        let units = (hourUnits + minuteUnits).sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let digits = "[0-9\u{06F0}-\u{06F9}\u{0660}-\u{0669}]"
        let pattern = "(?<![\\p{L}\\p{N}])(\(digits)+(?:[.,/\u{066B}]\(digits)+)?)\\s*(\(units))(?![\\p{L}])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let all = Range(m.range, in: s), let numberRange = Range(m.range(at: 1), in: s),
              let unitRange = Range(m.range(at: 2), in: s),
              let value = number(String(s[numberRange])) else { return nil }
        let factor = hourUnits.contains(s[unitRange].lowercased()) ? 60.0 : 1.0
        let minutes = Int((value * factor).rounded())
        guard minutes > 0, minutes <= 24 * 60 else { return nil }
        return (minutes, all)
    }

    /// Persian and Arabic digits and decimal separators read as numbers.
    static func number(_ s: String) -> Double? {
        var ascii = ""
        for ch in s {
            if ch.isNumber, let d = ch.wholeNumberValue {
                ascii += String(d)
            } else if ch == "," || ch == "/" || ch == "\u{066B}" {
                ascii += "."
            } else {
                ascii.append(ch)
            }
        }
        return Double(ascii)
    }

    private static func tidy(_ s: String) -> String {
        var words = s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        while let first = words.first, connectors.contains(first.lowercased()) { words.removeFirst() }
        while let last = words.last, connectors.contains(last.lowercased()) { words.removeLast() }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-–"))
    }
}

// MARK: - New entry

/// A new report entry in one of three modes: simple (day and part of the day), medium (day, end time, duration)
/// or detailed (exact start and end, note). The floating button switches the mode; the choice is kept.
struct ReportEntrySheet: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(ReportEntrySheet.recentDescriptor) private var recent: [JournalEntry]
    @AppStorage("reports.entryMode") private var modeRaw = ReportEntryMode.simple.rawValue
    @AppStorage("reports.lastMinutes") private var minutes = 30
    @State private var title = ""
    @State private var note = ""
    @State private var category: UUID?
    @State private var categoryTouched = false
    @State private var dayOffset = 0
    @State private var part: DayPart = .now
    @State private var endTime = Date()
    @State private var start = Date().addingTimeInterval(-1800)
    @State private var end = Date()
    @State private var understood = ReportTextParser.Result()
    @State private var customOpen = false
    @State private var customText = ""
    @FocusState private var titleFocused: Bool

    static var recentDescriptor: FetchDescriptor<JournalEntry> {
        var d = FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.start, order: .reverse)])
        d.fetchLimit = 300
        return d
    }

    private var mode: ReportEntryMode { ReportEntryMode(rawValue: modeRaw) ?? .simple }
    private var cleanTitle: String { ReportTextParser.parse(title).title }

    var body: some View {
        NavigationStack {
            Form {
                whatSection
                if mode == .simple {
                    simpleWhen
                } else if mode == .medium {
                    mediumWhen
                } else {
                    detailedWhen
                }
                durationSection
                if mode == .detailed {
                    Section("Note") {
                        TextField("Optional", text: $note, axis: .vertical).lineLimit(2...6)
                    }
                    .listRowBackground(theme.surface)
                }
                Color.clear.frame(height: 50).listRowBackground(Color.clear)
            }
            .themedList(theme)
            .navigationTitle("New entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(cleanTitle.isEmpty)
                }
            }
            .overlay(alignment: .bottomTrailing) { modeButton.padding(18) }
            .onChange(of: title) { _, new in understand(new) }
            .onChange(of: modeRaw) { old, new in
                // The detailed mode starts from the time the other mode would have logged.
                if new == ReportEntryMode.detailed.rawValue {
                    let span = interval(for: ReportEntryMode(rawValue: old) ?? .simple)
                    start = span.start
                    end = span.end
                }
            }
            .onAppear {
                if mode == .detailed {
                    end = .now
                    start = end.addingTimeInterval(-Double(minutes) * 60)
                }
                titleFocused = true
            }
        }
    }

    // MARK: What

    private var whatSection: some View {
        Section {
            TextField("What did you do?", text: $title)
                .focused($titleFocused)
                .submitLabel(.done)
                .onSubmit { if !cleanTitle.isEmpty { save() } }
                .environment(\.layoutDirection, title.isRTL ? .rightToLeft : .leftToRight)
            if !understood.isEmpty {
                Label(understoodText, systemImage: "wand.and.stars")
                    .font(.caption)
                    .foregroundStyle(theme.accent)
            }
            let often = habits
            if !often.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(often, id: \.title) { h in
                            Button { pick(h) } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(Color(hex: settings.journalCategory(h.category).colorHex)).frame(width: 7, height: 7)
                                    Text(verbatim: h.title).lineLimit(1)
                                    Text(verbatim: settings.durationText(minutes: Double(h.minutes)))
                                        .foregroundStyle(theme.secondaryText)
                                }
                                .font(.footnote)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(theme.separator.opacity(0.25)))
                                .foregroundStyle(theme.text)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            categoryChips
        } footer: {
            Text(verbatim: modeHint)
        }
        .listRowBackground(theme.surface)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(settings.data.journalCategories) { c in
                    let on = (category ?? settings.data.journalCategories.first?.id) == c.id
                    Button {
                        category = c.id
                        categoryTouched = true
                    } label: {
                        HStack(spacing: 4) {
                            Circle().fill(Color(hex: c.colorHex)).frame(width: 8, height: 8)
                            Text(verbatim: c.name)
                        }
                        .font(.footnote.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(on ? Color(hex: c.colorHex).opacity(0.25) : theme.separator.opacity(0.2)))
                        .foregroundStyle(theme.text)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var modeHint: String {
        switch mode {
        case .simple:
            return String(localized: "Simple: what, which day, which part of the day. Tip: “gym 2h yesterday evening” fills everything in.")
        case .medium:
            return String(localized: "Medium: the day, when you finished and how long it took.")
        case .detailed:
            return String(localized: "Detailed: exact start and end, and a note.")
        }
    }

    private var understoodText: String {
        var parts: [String] = []
        if let m = understood.minutes { parts.append(settings.durationText(minutes: Double(m))) }
        if let d = understood.dayOffset { parts.append(ReportDay.title(d)) }
        if let p = understood.part { parts.append(p.title) }
        return parts.joined(separator: " · ")
    }

    // MARK: When

    private var simpleWhen: some View {
        Section {
            chipRow(ReportDay.simple.map { ChipItem(id: $0, text: ReportDay.title($0)) }, selected: dayOffset) { dayOffset = $0 }
            let parts = DayPart.allCases.filter { $0 != .now || dayOffset == 0 }
            chipRow(parts.map { ChipItem(id: $0.rawValue, text: $0.title, icon: $0.icon) }, selected: shownPart.rawValue) {
                part = DayPart(rawValue: $0) ?? .now
            }
        } header: {
            Text("When")
        } footer: {
            Text(verbatim: spanText)
        }
        .listRowBackground(theme.surface)
    }

    /// "Just now" only exists today; on other days the current part of the day stands in for it.
    private var shownPart: DayPart { part == .now && dayOffset != 0 ? DayPart.current() : part }

    private var mediumWhen: some View {
        Section {
            chipRow(ReportDay.medium.map { ChipItem(id: $0, text: ReportDay.title($0)) }, selected: dayOffset) { dayOffset = $0 }
            DatePicker("Finished at", selection: $endTime, displayedComponents: .hourAndMinute)
        } header: {
            Text("When")
        } footer: {
            Text(verbatim: spanText)
        }
        .listRowBackground(theme.surface)
    }

    private var detailedWhen: some View {
        Section {
            DatePicker("Starts", selection: $start)
            DatePicker("Ends", selection: $end, in: start...)
        } header: {
            Text("When")
        } footer: {
            Text(verbatim: settings.durationText(minutes: end.timeIntervalSince(start) / 60))
        }
        .listRowBackground(theme.surface)
        .onChange(of: start) { _, new in if end <= new { end = new.addingTimeInterval(1800) } }
    }

    private var spanText: String {
        let span = interval(for: mode)
        let time = settings.dateStyle.hour().minute()
        let day = Calendar.current.isDateInToday(span.start) ? "" : span.start.formatted(settings.dateStyle.weekday(.wide).day().month(.abbreviated)) + ", "
        return String(localized: "Logged as \(day + span.start.formatted(time)) – \(span.end.formatted(time)).")
    }

    // MARK: Duration

    /// The time spent: presets, or a number the user types.
    private var shownMinutes: Int {
        mode == .detailed ? Int((end.timeIntervalSince(start) / 60).rounded()) : minutes
    }

    private func setMinutes(_ m: Int) {
        minutes = m
        if mode == .detailed { start = end.addingTimeInterval(-Double(m) * 60) }
    }

    private var durationSection: some View {
        Section {
            let custom = !ReportTiming.presets.contains(shownMinutes)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ReportTiming.presets, id: \.self) { m in
                        chip(settings.durationText(minutes: Double(m)), icon: nil, on: shownMinutes == m && !customOpen) {
                            customOpen = false
                            setMinutes(m)
                        }
                    }
                    chip(custom && !customOpen ? settings.durationText(minutes: Double(shownMinutes)) : String(localized: "Other…"),
                         icon: "pencil", on: custom || customOpen) {
                        customOpen.toggle()
                    }
                }
            }
            if customOpen {
                HStack {
                    TextField("Minutes, e.g. 45 or 1.5h", text: $customText)
                        .keyboardType(.numbersAndPunctuation)
                        .onChange(of: customText) { _, new in if let m = ReportTextParser.minutes(in: new) { setMinutes(m) } }
                    Text(verbatim: settings.durationText(minutes: Double(shownMinutes))).foregroundStyle(theme.secondaryText)
                }
            }
        } header: {
            Text("Time spent")
        }
        .listRowBackground(theme.surface)
    }

    // MARK: Chips and the mode button

    private struct ChipItem: Identifiable {
        var id: Int
        var text: String
        var icon: String?
    }

    private func chipRow(_ items: [ChipItem], selected: Int, action: @escaping (Int) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items) { item in
                    chip(item.text, icon: item.icon, on: item.id == selected) { action(item.id) }
                }
            }
        }
    }

    private func chip(_ text: String, icon: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
        } label: {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(verbatim: text)
            }
            .font(.subheadline.weight(on ? .semibold : .regular))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(on ? .white : theme.text)
            .background(on ? theme.accent : theme.separator.opacity(0.2), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var modeButton: some View {
        Button {
            withAnimation(.snappy) { modeRaw = mode.next.rawValue }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.icon)
                Text(verbatim: mode.title)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(theme.accent.opacity(0.35)))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accent)
        .contextMenu {
            ForEach(ReportEntryMode.allCases, id: \.rawValue) { m in
                Button { modeRaw = m.rawValue } label: { Label(m.title, systemImage: m.icon) }
            }
        }
        .accessibilityLabel(Text("Entry mode: \(mode.title)"))
        .accessibilityHint(Text("Switches between simple, medium and detailed entry"))
    }

    // MARK: Smart bits

    private struct Habit {
        var title: String
        var category: UUID?
        var minutes: Int
        var count: Int
    }

    /// What the user logs often (or what matches what they started typing), with its usual length.
    private var habits: [Habit] {
        let typed = cleanTitle.lowercased()
        var order: [String] = []
        var found: [String: (title: String, category: UUID?, durations: [Double])] = [:]
        for e in recent {
            let key = e.title.lowercased().trimmed
            guard !key.isEmpty, typed.isEmpty || (key.contains(typed) && key != typed) else { continue }
            if found[key] == nil {
                order.append(key)
                found[key] = (e.title, e.categoryID, [])
            }
            found[key]?.durations.append(e.duration / 60)
        }
        let list: [Habit] = order.compactMap { key in
            guard let v = found[key], !v.durations.isEmpty else { return nil }
            let sorted = v.durations.sorted()
            let median = sorted[sorted.count / 2]
            return Habit(title: v.title, category: v.category, minutes: max(5, Int((median / 5).rounded()) * 5), count: sorted.count)
        }
        return Array(list.sorted { $0.count > $1.count }.prefix(8))
    }

    private func pick(_ h: Habit) {
        title = h.title
        if let c = h.category {
            category = c
            categoryTouched = true
        }
        setMinutes(h.minutes)
    }

    private func understand(_ text: String) {
        let r = ReportTextParser.parse(text)
        understood = r
        if let m = r.minutes { setMinutes(m) }
        if let d = r.dayOffset { dayOffset = d }
        if let p = r.part {
            part = p
            if mode == .medium, p != .now,
               let e = Calendar.current.date(bySettingHour: p.hour, minute: 0, second: 0, of: .now) {
                endTime = e.addingTimeInterval(Double(minutes) * 60)
            }
        }
        if !categoryTouched, let guess = ReportTiming.guessCategory(r.title, in: Array(recent)) { category = guess }
    }

    // MARK: Saving

    private func interval(for mode: ReportEntryMode) -> (start: Date, end: Date) {
        let now = Date.now
        switch mode {
        case .detailed:
            return (start, max(end, start))
        case .medium:
            let cal = Calendar.current
            let day = cal.date(byAdding: .day, value: -dayOffset, to: now) ?? now
            let hm = cal.dateComponents([.hour, .minute], from: endTime)
            let e = cal.date(bySettingHour: hm.hour ?? 0, minute: hm.minute ?? 0, second: 0, of: day) ?? now
            return (e.addingTimeInterval(-Double(max(minutes, 1)) * 60), e)
        case .simple:
            return ReportTiming.simple(minutes: minutes, dayOffset: dayOffset, part: part, now: now)
        }
    }

    private func save() {
        let text = cleanTitle
        guard !text.isEmpty else { return }
        let span = interval(for: mode)
        let entry = JournalEntry(start: span.start, end: span.end, title: text, note: mode == .detailed ? note.trimmed : "",
                                 categoryID: category ?? settings.data.journalCategories.first?.id)
        context.insert(entry)
        try? context.save()
        dismiss()
    }
}
