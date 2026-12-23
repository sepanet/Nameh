import SwiftUI
import SwiftData

// MARK: - Entry modes

/// How much the new-entry sheet asks for. The floating button switches between them.
enum ReportEntryMode: Int, CaseIterable {
    case simple, medium, detailed

    var title: String {
        switch self {
        case .simple: return String(app: "Simple")
        case .medium: return String(app: "Medium")
        case .detailed: return String(app: "Detailed")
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
        case .now: return String(app: "Just now")
        case .morning: return String(app: "Morning")
        case .noon: return String(app: "Noon")
        case .afternoon: return String(app: "Afternoon")
        case .evening: return String(app: "Evening")
        case .night: return String(app: "Night")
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

/// The days an entry can be on, as days before today: today, then "1 d ago" … "3 d ago".
enum ReportDay {
    static let choices = [0, 1, 2, 3]

    static func title(_ offset: Int) -> String {
        offset == 0 ? String(app: "Today") : String(app: "\(offset) d ago")
    }
}

// MARK: - Timing and guesses

enum ReportTiming {
    static let presets = [5, 10, 15, 30, 60, 120, 180]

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

/// Values a new entry starts with (for example a task added to the report).
struct ReportPrefill: Identifiable {
    var id = UUID()
    var title: String
    var note = ""
    var links: [ReportLink] = []
    /// When it ended.
    var end = Date()
    /// How long it took, when known (an event of the calendar).
    var minutes: Int? = nil
}

/// A new report entry in one of three modes. Simple: the day and a timeline to drag the start on, plus how long.
/// Medium: the day, when it finished (five-minute steps), how long, a description and links.
/// Detailed: day, start and end, a description and links. The floating button switches the mode; the choice is kept.
/// "Point in time" is a switch inside each of them: the entry is then a moment (arriving, leaving) without a length.
struct ReportEntrySheet: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(ReportEntrySheet.recentDescriptor) private var recent: [JournalEntry]
    @AppStorage("reports.entryMode") private var modeRaw = ReportEntryMode.simple.rawValue
    private let prefilled: Bool
    @State private var minutes: Int
    @State private var title: String
    @State private var titleEdited = false
    @State private var note: String
    @State private var links: [ReportLink]
    /// The suggestion the arrow keys are on (Return takes it).
    @State private var highlightedHabit = 0
    /// The suggested tag (from the title or a habit), shown until tags are chosen.
    @State private var category: UUID?
    @State private var categoryTouched = false
    /// Tags chosen by the user (several at once).
    @State private var tags: [UUID] = []
    @State private var dayOffset: Int
    /// Simple: when it started, in minutes after midnight.
    @State private var startMinute: Int
    @State private var sliderTouched = false
    /// Medium: when it finished.
    @State private var endTime: Date
    /// Detailed: the day, start and end.
    @State private var day: Date
    @State private var startTime: Date
    @State private var finishTime: Date
    /// A moment instead of a stretch of time; it has no length and does not count in the totals.
    @State private var isPoint = false
    /// The end the sheet opened with: while it is unchanged, a point is set to now.
    private let openedEnd: Date
    @State private var understood = ReportTextParser.Result()
    @State private var customOpen = false
    @State private var customText = ""
    @FocusState private var titleFocused: Bool

    static var recentDescriptor: FetchDescriptor<JournalEntry> {
        var d = FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.start, order: .reverse)])
        d.fetchLimit = 300
        return d
    }

    init(prefill: ReportPrefill? = nil) {
        let cal = Calendar.current
        let now = Date.now
        let end = TimeStep.rounded(min(prefill?.end ?? now, now))
        let last = (UserDefaults.standard.object(forKey: "reports.lastMinutes") as? Int) ?? 30
        let length = prefill?.minutes ?? (last > 0 ? last : 30)
        openedEnd = end
        let offset = max(0, cal.dateComponents([.day], from: cal.startOfDay(for: end), to: cal.startOfDay(for: now)).day ?? 0)
        prefilled = prefill != nil
        _minutes = State(initialValue: length)
        _title = State(initialValue: prefill?.title ?? "")
        _note = State(initialValue: prefill?.note ?? "")
        _links = State(initialValue: prefill?.links ?? [])
        _dayOffset = State(initialValue: offset)
        _startMinute = State(initialValue: max(0, Self.minuteOfDay(end) - length))
        _endTime = State(initialValue: end)
        _day = State(initialValue: end)
        _startTime = State(initialValue: max(cal.startOfDay(for: end), end.addingTimeInterval(-Double(length) * 60)))
        _finishTime = State(initialValue: end)
    }

    private var mode: ReportEntryMode { ReportEntryMode(rawValue: modeRaw) ?? .simple }
    /// The title without what the text parser took out of it ("2h", "yesterday" …); a given title stays as it is.
    private var cleanTitle: String { titleEdited ? ReportTextParser.parse(title).title : title.trimmed }

    static func minuteOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func date(_ dayOffset: Int, minute: Int) -> Date {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: -dayOffset, to: cal.startOfDay(for: .now)) ?? .now
        return base.addingTimeInterval(Double(minute) * 60)
    }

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
                if mode != .detailed && !isPoint { durationSection }
                if mode != .simple {
                    Section("Description") {
                        TextField("Optional", text: $note, axis: .vertical)
                            .lineLimit(2...8)
                            .environment(\.layoutDirection, note.isRTL ? .rightToLeft : .leftToRight)
                            .dictation($note)
                    }
                    .listRowBackground(theme.surface)
                    ReportLinksSection(links: $links, around: interval(for: mode).start)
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
            .onChange(of: title) { _, new in
                titleEdited = true
                understand(new)
            }
            .onChange(of: modeRaw) { old, _ in
                // The new mode starts from the time the previous one would have logged.
                adopt(interval(for: ReportEntryMode(rawValue: old) ?? .simple))
            }
            .onAppear {
                if category == nil, let guess = ReportTiming.guessCategory(title, in: Array(recent)) { category = guess }
                if !prefilled { titleFocused = true }
            }
            #if NAMEH_DEMO
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.pointInTime)) { note in
                guard let on = note.userInfo?["on"] as? Bool else { dismiss(); return }
                titleFocused = false
                setPoint(on)
            }
            #endif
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
                .dictation($title)
            if !understood.isEmpty {
                Label(understoodText, systemImage: "wand.and.stars")
                    .font(.caption)
                    .foregroundStyle(theme.accent)
            }
            let often = prefilled || !titleFocused ? [] : Array(habits.prefix(6))
            if !often.isEmpty {
                // Like the address suggestions in the composer: a list under the field; with a keyboard
                // ↑ ↓ move through it and Return takes the marked one.
                let current = min(max(highlightedHabit, 0), often.count - 1)
                VStack(spacing: 0) {
                    ForEach(Array(often.enumerated()), id: \.element.title) { index, h in
                        Button { pick(h); highlightedHabit = 0 } label: {
                            HStack(spacing: 10) {
                                Circle().fill(Color(hex: settings.journalCategory(h.category).colorHex)).frame(width: 9, height: 9)
                                BidiText(h.title)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.text)
                                    .lineLimit(1)
                                if h.isPoint {
                                    Image(systemName: "mappin.and.ellipse").font(.caption).foregroundStyle(theme.secondaryText)
                                } else {
                                    Text(verbatim: settings.durationText(minutes: Double(h.minutes)))
                                        .font(.caption)
                                        .foregroundStyle(theme.secondaryText)
                                }
                            }
                            .padding(.horizontal, 4).padding(.vertical, 7)
                            .background(index == current && HardwareKeyboard.connected ? theme.accent.opacity(0.14) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < often.count - 1 { Divider().padding(.leading, 23) }
                    }
                }
                .background(SuggestionKeys(active: titleFocused) { key in
                    switch key {
                    case .up: highlightedHabit = current > 0 ? current - 1 : often.count - 1
                    case .down: highlightedHabit = current < often.count - 1 ? current + 1 : 0
                    case .enter: pick(often[current]); highlightedHabit = 0
                    case .escape: break
                    }
                })
                .onChange(of: title) { highlightedHabit = 0 }
            }
            ReportTagChips(tags: $tags, automatic: category ?? settings.defaultJournalCategoryID)
        } footer: {
            Text(verbatim: modeHint)
        }
        .listRowBackground(theme.surface)
    }

    private var modeHint: String {
        if isPoint {
            return String(app: "Point in time: a moment such as arriving or leaving. It is shown at its time and does not count in the totals.")
        }
        switch mode {
        case .simple:
            return String(app: "Simple: what, which day, and drag the clock to when it started. Tip: “gym 2h yesterday evening” fills everything in.")
        case .medium:
            return String(app: "Medium: the day, when you finished and how long it took, with a description and links.")
        case .detailed:
            return String(app: "Detailed: day, start and end, with a description and links.")
        }
    }

    private var understoodText: String {
        var parts: [String] = []
        if let m = understood.minutes, !isPoint { parts.append(settings.durationText(minutes: Double(m))) }
        if let d = understood.dayOffset { parts.append(ReportDay.title(d)) }
        if let p = understood.part { parts.append(p.title) }
        return parts.joined(separator: " · ")
    }

    // MARK: When

    private var dayChips: some View {
        var days = ReportDay.choices
        if !days.contains(dayOffset) { days.append(dayOffset) }
        return chipRow(days.map { ChipItem(id: $0, text: ReportDay.title($0)) }, selected: dayOffset) { dayOffset = $0 }
    }

    /// Morning to evening; wider when the chosen time or now lies outside.
    private var timelineRange: (lower: Int, upper: Int) {
        var lower = 7 * 60, upper = 19 * 60
        lower = min(lower, (startMinute / 60) * 60)
        upper = max(upper, Int((Double(startMinute + (isPoint ? 0 : minutes)) / 60).rounded(.up)) * 60)
        if dayOffset == 0 { upper = max(upper, Int((Double(Self.minuteOfDay(.now)) / 60).rounded(.up)) * 60) }
        return (lower, min(upper, 24 * 60))
    }

    /// In every mode: turns the stretch of time into a moment and back.
    @ViewBuilder private var pointSwitch: some View {
        Toggle(isOn: Binding(get: { isPoint }, set: { on in withAnimation(.snappy) { setPoint(on) } })) {
            Label("Point in time", systemImage: "mappin.and.ellipse")
        }
        if isPoint, let now = pointNow {
            Button { withAnimation(.snappy) { adopt((now, now)) } } label: { Label("Now", systemImage: "clock") }
        }
    }

    /// The present minute, offered while the point is set to another time.
    private var pointNow: Date? {
        let now = Date.now
        return abs(interval(for: mode).start.timeIntervalSince(now)) < 60 ? nil : now
    }

    private func setPoint(_ on: Bool) {
        guard on != isPoint else { return }
        let span = interval(for: mode)
        if on {
            // Untouched, it is about right now; otherwise the time on the screen stays: the start, or "Finished at".
            let untouched = span.end == openedEnd || (!sliderTouched && mode == .simple && dayOffset == 0)
            let time = untouched ? (prefilled ? openedEnd : Date.now) : (mode == .medium ? span.end : span.start)
            isPoint = true
            adopt((time, time))
        } else {
            isPoint = false
            let length = Double(max(minutes, 5)) * 60
            adopt(span.start.addingTimeInterval(length) <= .now ? (span.start, span.start.addingTimeInterval(length))
                  : (span.start.addingTimeInterval(-length), span.start))
        }
    }

    private var simpleWhen: some View {
        Section {
            pointSwitch
            dayChips
            let range = timelineRange
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(verbatim: spanText(short: true)).font(.headline)
                } icon: {
                    Image(systemName: "clock")
                }
                .foregroundStyle(theme.text)
                TimelineSlider(start: $startMinute, length: isPoint ? 0 : minutes, lower: range.lower, upper: range.upper,
                               latestEnd: dayOffset == 0 ? Self.minuteOfDay(.now) : nil,
                               hourLabel: { h in date(0, minute: h * 60).formatted(settings.dateStyle.hour()) },
                               onTouch: { sliderTouched = true })
            }
            .padding(.vertical, 4)
        } header: {
            Text("When")
        }
        .listRowBackground(theme.surface)
    }

    private var mediumWhen: some View {
        Section {
            pointSwitch
            dayChips
            StepDateRow(title: isPoint ? "Time" : "Finished at", date: $endTime)
        } header: {
            Text("When")
        } footer: {
            Text(verbatim: spanText(short: false))
        }
        .listRowBackground(theme.surface)
    }

    private var detailedWhen: some View {
        Section {
            pointSwitch
            StepDateRow(title: "Day", date: $day, mode: .date)
            StepDateRow(title: isPoint ? "Time" : "Starts", date: $startTime)
            if !isPoint { StepDateRow(title: "Ends", date: $finishTime) }
        } header: {
            Text("When")
        } footer: {
            let span = interval(for: .detailed)
            if !isPoint { Text(verbatim: settings.durationText(minutes: span.end.timeIntervalSince(span.start) / 60)) }
        }
        .listRowBackground(theme.surface)
    }

    private func spanText(short: Bool) -> String {
        let span = interval(for: mode)
        let time = settings.dateStyle.hour().minute()
        let text = isPoint ? span.start.formatted(time) : span.start.formatted(time) + " – " + span.end.formatted(time)
        if short { return text }
        let day = Calendar.current.isDateInToday(span.start) ? "" : span.start.formatted(settings.dateStyle.weekday(.wide).day().month(.abbreviated)) + ", "
        if isPoint { return String(app: "Logged at \(day + span.start.formatted(time)).") }
        return String(app: "Logged as \(day + span.start.formatted(time)) – \(span.end.formatted(time)).")
    }

    // MARK: Duration

    private func setMinutes(_ m: Int) {
        minutes = m
        // Untouched today: it still ends now.
        if mode == .simple, !sliderTouched, dayOffset == 0, !isPoint {
            startMinute = max(0, Self.minuteOfDay(.now) - m)
        }
    }

    private var durationSection: some View {
        Section {
            let custom = !ReportTiming.presets.contains(minutes)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ReportTiming.presets, id: \.self) { m in
                        chip(settings.durationText(minutes: Double(m)), icon: nil, on: minutes == m && !customOpen) {
                            customOpen = false
                            setMinutes(m)
                        }
                    }
                    chip(custom && !customOpen ? settings.durationText(minutes: Double(minutes)) : String(app: "Other…"),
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
                    Text(verbatim: settings.durationText(minutes: Double(minutes))).foregroundStyle(theme.secondaryText)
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
        /// Logged as a moment most of the time (arriving, leaving).
        var isPoint: Bool
    }

    /// What the user logs often (or what matches what they started typing), with its usual length.
    private var habits: [Habit] {
        let typed = cleanTitle.lowercased()
        var order: [String] = []
        var found: [String: (title: String, category: UUID?, points: Int, durations: [Double])] = [:]
        for e in recent {
            let key = e.title.lowercased().trimmed
            guard !key.isEmpty, typed.isEmpty || (key.contains(typed) && key != typed) else { continue }
            if found[key] == nil {
                order.append(key)
                found[key] = (e.title, e.categoryID, 0, [])
            }
            if e.isPoint { found[key]?.points += 1 } else { found[key]?.durations.append(e.duration / 60) }
        }
        let list: [Habit] = order.compactMap { key in
            guard let v = found[key] else { return nil }
            let sorted = v.durations.sorted()
            let median = sorted.isEmpty ? Double(minutes) : sorted[sorted.count / 2]
            return Habit(title: v.title, category: v.category, minutes: max(5, Int((median / 5).rounded()) * 5),
                         count: sorted.count + v.points, isPoint: v.points > sorted.count)
        }
        return Array(list.sorted { $0.count > $1.count }.prefix(8))
    }

    private func pick(_ h: Habit) {
        title = h.title
        if let c = h.category {
            category = c
            categoryTouched = true
        }
        setPoint(h.isPoint)
        if !h.isPoint { setMinutes(h.minutes) }
    }

    private func understand(_ text: String) {
        let r = ReportTextParser.parse(text)
        understood = r
        if let m = r.minutes { setMinutes(m) }
        if let d = r.dayOffset { dayOffset = d }
        if let p = r.part, p != .now {
            startMinute = p.hour * 60
            sliderTouched = true
            endTime = date(dayOffset, minute: p.hour * 60 + (isPoint ? 0 : minutes))
        }
        if !categoryTouched, let guess = ReportTiming.guessCategory(r.title, in: Array(recent)) { category = guess }
    }

    // MARK: Saving

    private func interval(for mode: ReportEntryMode) -> (start: Date, end: Date) {
        let cal = Calendar.current
        switch mode {
        case .detailed:
            let base = cal.startOfDay(for: day)
            let s = base.addingTimeInterval(Double(Self.minuteOfDay(startTime)) * 60)
            if isPoint { return (s, s) }
            var e = base.addingTimeInterval(Double(Self.minuteOfDay(finishTime)) * 60)
            // An end before the start is on the next day (work past midnight).
            if e <= s { e = e.addingTimeInterval(86400) }
            return (s, e)
        case .medium:
            let e = date(dayOffset, minute: Self.minuteOfDay(endTime))
            if isPoint { return (e, e) }
            return (e.addingTimeInterval(-Double(max(minutes, 1)) * 60), e)
        case .simple:
            let s = date(dayOffset, minute: startMinute)
            if isPoint { return (s, s) }
            return (s, s.addingTimeInterval(Double(max(minutes, 1)) * 60))
        }
    }

    /// Carries a time span over to the fields of the current mode.
    private func adopt(_ span: (start: Date, end: Date)) {
        let cal = Calendar.current
        let offset = max(0, cal.dateComponents([.day], from: cal.startOfDay(for: span.start), to: cal.startOfDay(for: .now)).day ?? 0)
        let length = max(5, Int((span.end.timeIntervalSince(span.start) / 60).rounded()))
        dayOffset = offset
        startMinute = Self.minuteOfDay(span.start)
        sliderTouched = true
        if length <= 24 * 60, !isPoint { minutes = length }
        endTime = span.end
        day = span.start
        startTime = span.start
        finishTime = span.end
    }

    private func save() {
        let text = cleanTitle
        guard !text.isEmpty else { return }
        let span = interval(for: mode)
        // Description and links are edited in Medium and Detailed; given ones (a task added to the report) are kept in Simple too.
        let entry = JournalEntry(start: span.start, end: span.end, title: text, note: note.trimmed,
                                 categoryID: category ?? settings.defaultJournalCategoryID)
        if !tags.isEmpty { entry.tagIDs = tags }
        entry.links = links
        context.insert(entry)
        try? context.save()
        if mode != .detailed && !isPoint { UserDefaults.standard.set(minutes, forKey: "reports.lastMinutes") }
        dismiss()
    }
}
