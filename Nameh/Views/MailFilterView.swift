import SwiftUI

/// Conditions for the mail list; empty conditions are ignored.
struct MailFilter: Equatable {
    var matchAll = true
    var hasAttachments = false
    var withNotes = false
    var unread = false
    var flagged = false
    var tagged = false
    var senders: [String] = []
    var year: Int?
    var months: Set<Int> = []
    var weeks: Set<Int> = []
    var hours: Set<Int> = []
    var weekdays: Set<Int> = []

    var isActive: Bool { self != MailFilter(matchAll: matchAll) }

    func matches(_ m: MailMessage, calendar: Calendar) -> Bool {
        var tests: [Bool] = []
        if hasAttachments { tests.append(m.hasAttachments) }
        if withNotes { tests.append(!m.liveComments.isEmpty) }
        if unread { tests.append(!m.isRead) }
        if flagged { tests.append(m.isFlagged) }
        if tagged { tests.append(!m.tags.isEmpty) }
        if !senders.isEmpty {
            let from = m.fromAddress.lowercased()
            let name = m.senderDisplay.lowercased()
            tests.append(senders.contains { s in from == s || from.contains(s) || name.contains(s) })
        }
        if let year { tests.append(calendar.component(.year, from: m.date) == year) }
        if !months.isEmpty { tests.append(months.contains(calendar.component(.month, from: m.date))) }
        if !weeks.isEmpty { tests.append(weeks.contains(Self.isoWeek(m.date, calendar: calendar))) }
        if !hours.isEmpty { tests.append(hours.contains(calendar.component(.hour, from: m.date))) }
        if !weekdays.isEmpty { tests.append(weekdays.contains(calendar.component(.weekday, from: m.date))) }
        guard !tests.isEmpty else { return true }
        return matchAll ? tests.allSatisfy { $0 } : tests.contains(true)
    }

    static func isoWeek(_ date: Date, calendar: Calendar) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return iso.component(.weekOfYear, from: date)
    }

    /// The oldest date the filter can match, when it is bounded by a year; older mail need not be loaded.
    func earliestDate(calendar: Calendar) -> Date? {
        guard let year else { return nil }
        var c = DateComponents()
        c.year = year
        c.month = months.min() ?? 1
        c.day = 1
        var date = calendar.date(from: c)
        if let week = weeks.min() {
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = calendar.timeZone
            let weekStart = iso.date(from: DateComponents(weekday: 2, weekOfYear: week, yearForWeekOfYear: year))
            if let weekStart, let d = date { date = min(d, weekStart) } else if let weekStart { date = weekStart }
        }
        return date
    }

    /// Whether loading older mail can help: a date bound, or a narrow condition.
    var wantsOlderMail: Bool { isActive }

    /// One short description, e.g. "With attachments · 2025 · Mar–May · 8–12 h".
    func summary(calendar: Calendar) -> String {
        var parts: [String] = []
        if hasAttachments { parts.append(String(app: "With attachments")) }
        if withNotes { parts.append(String(app: "With notes")) }
        if unread { parts.append(String(app: "Unread")) }
        if flagged { parts.append(String(app: "Flagged")) }
        if tagged { parts.append(String(app: "With tags")) }
        if !senders.isEmpty { parts.append(senders.joined(separator: ", ")) }
        if let year { parts.append(year.formatted(.number.grouping(.never).locale(SettingsStore.shared.locale))) }
        if !months.isEmpty {
            parts.append(Self.ranges(months).map { r in
                let a = calendar.shortStandaloneMonthSymbols[(r.lowerBound - 1) % 12]
                let b = calendar.shortStandaloneMonthSymbols[(r.upperBound - 1) % 12]
                return r.count == 1 ? a : "\(a)–\(b)"
            }.joined(separator: ", "))
        }
        if !weeks.isEmpty {
            let text = Self.ranges(weeks).map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
                .joined(separator: ", ")
            parts.append(String(app: "Week \(text)"))
        }
        if !hours.isEmpty {
            let text = Self.ranges(hours).map { "\($0.lowerBound)–\($0.upperBound + 1)" }.joined(separator: ", ")
            parts.append(String(app: "\(text) h"))
        }
        if !weekdays.isEmpty {
            parts.append(weekdays.sorted().map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", "))
        }
        return parts.joined(separator: matchAll ? " · " : String(app: " or "))
    }

    /// Consecutive runs, e.g. {1,2,3,7} → [1...3, 7...7].
    static func ranges(_ values: Set<Int>) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for v in values.sorted() {
            if let last = out.last, last.upperBound + 1 == v { out[out.count - 1] = last.lowerBound...v } else { out.append(v...v) }
        }
        return out
    }
}

/// A small line under the title saying which filter is on; tap to change it, ✕ to remove it.
struct MailFilterBar: View {
    let summary: String
    var loading: Bool
    var onEdit: () -> Void
    var onClear: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onEdit) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    Text("Filter:").fontWeight(.semibold)
                    Text(verbatim: summary).lineLimit(1).truncationMode(.tail)
                    if loading {
                        ProgressView().controlSize(.mini)
                        Text("Looking in older e-mails…").foregroundStyle(theme.secondaryText).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Button { withAnimation { onClear() } } label: {
                Image(systemName: "xmark.circle.fill").font(.body)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove filter"))
        }
        .font(.footnote)
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 16).padding(.vertical, 7)
        .background(theme.accent.opacity(0.1))
        .overlay(alignment: .bottom) { Rectangle().fill(theme.accent.opacity(0.35)).frame(height: 1) }
    }
}

// MARK: - Drag to pick a range

/// A row of segments; drag across to pick a range, tap one to pick (or unpick) just that one.
struct RangeDragBar: View {
    let values: [Int]
    @Binding var selection: Set<Int>
    /// Optional bar heights (e.g. e-mails per month), 0…1.
    var levels: [Int: Double] = [:]
    var label: (Int) -> String?
    @Environment(\.theme) private var theme
    @State private var before: Set<Int>?

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = geo.size.width / CGFloat(max(1, values.count))
                HStack(alignment: .bottom, spacing: values.count > 30 ? 1 : 3) {
                    ForEach(values, id: \.self) { v in
                        let on = selection.contains(v)
                        let level = levels.isEmpty ? 1 : max(0.18, levels[v] ?? 0)
                        RoundedRectangle(cornerRadius: values.count > 30 ? 2 : 5, style: .continuous)
                            .fill(on ? theme.accent : theme.accent.opacity(0.16))
                            .frame(height: max(10, geo.size.height * level))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            if before == nil { before = selection }
                            let a = index(g.startLocation.x, width: width)
                            let b = index(g.location.x, width: width)
                            selection = Set(values[min(a, b)...max(a, b)])
                        }
                        .onEnded { g in
                            // A tap on the only selected segment clears it.
                            if abs(g.translation.width) < 6, let before, before.count == 1,
                               before == [values[index(g.location.x, width: width)]] {
                                selection = []
                            }
                            before = nil
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                )
            }
            .frame(height: 46)
            HStack(spacing: 0) {
                ForEach(values, id: \.self) { v in
                    Text(verbatim: label(v) ?? "")
                        .font(.system(size: 9))
                        .foregroundStyle(selection.contains(v) ? theme.accent : theme.secondaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        // Time runs left to right in every language, so dragging matches what is drawn.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func index(_ x: CGFloat, width: CGFloat) -> Int {
        min(values.count - 1, max(0, Int(x / max(1, width))))
    }
}

struct SenderCount: Identifiable {
    var address: String
    var name: String
    var count: Int
    var id: String { address }
}

// MARK: - Filter sheet

struct MailFilterSheet: View {
    @Binding var filter: MailFilter
    /// The e-mails in the current list (for suggestions, the month chart and the live count).
    private let source: [MailMessage]
    private var messages: [MailMessage] { source.filter(\.isLive) }
    let calendar: Calendar

    init(filter: Binding<MailFilter>, messages: [MailMessage], calendar: Calendar) {
        _filter = filter
        source = messages
        self.calendar = calendar
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var senderText = ""
    @FocusState private var senderFocused: Bool

    private var currentYear: Int { calendar.component(.year, from: .now) }

    private var matchCount: Int { messages.filter { filter.matches($0, calendar: calendar) }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Fewer, clearer conditions (17.0): the sender is in the search ("from:"), and the date, time and weekday
                // conditions are gone.
                VStack(alignment: .leading, spacing: 22) {
                    tiles
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear", role: .destructive) { withAnimation { filter = MailFilter() } }
                        .disabled(!filter.isActive)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Parts

    private func heading(_ title: LocalizedStringKey, _ icon: String, clear: (() -> Void)? = nil) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
            Spacer()
            if let clear {
                Button("Any", action: clear).font(.caption.weight(.semibold))
            }
        }
    }

    private var tiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Match", selection: $filter.matchAll) {
                Text("All conditions").tag(true)
                Text("Any condition").tag(false)
            }
            .pickerStyle(.segmented)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                tile("Attachment", "paperclip", "paperclip", $filter.hasAttachments)
                tile("Notes", "square.and.pencil", "square.and.pencil.circle.fill", $filter.withNotes)
                tile("Unread", "envelope.badge", "envelope.badge.fill", $filter.unread)
                tile("Flagged", "flag", "flag.fill", $filter.flagged)
                tile("Tags", "tag", "tag.fill", $filter.tagged)
            }
        }
    }

    private func tile(_ title: LocalizedStringKey, _ icon: String, _ onIcon: String, _ on: Binding<Bool>) -> some View {
        Button { withAnimation(.snappy) { on.wrappedValue.toggle() } } label: {
            VStack(spacing: 6) {
                Image(systemName: on.wrappedValue ? onIcon : icon)
                    .font(.system(size: 22))
                    .frame(height: 26)
                Text(title).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .foregroundStyle(on.wrappedValue ? Color.white : theme.accent)
            .background(on.wrappedValue ? theme.accent : theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }

    private var senders: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Sender", "person")
            if !filter.senders.isEmpty {
                FlowChips(items: filter.senders) { s in filter.senders.removeAll { $0 == s } }
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.secondaryText)
                TextField("Type a name or address", text: $senderText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($senderFocused)
                    .onSubmit { add(senderText) }
                if !senderText.isEmpty {
                    Button { add(senderText) } label: { Image(systemName: "plus.circle.fill") }
                }
            }
            .padding(10)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            // Suggestions only while typing, at most five.
            if senderText.trimmed.count >= 2 {
                ForEach(suggestions) { s in
                    Button { add(s.address) } label: {
                        HStack {
                            Avatar(name: s.name.isEmpty ? s.address : s.name, email: s.address, size: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: s.name.isEmpty ? s.address : s.name).foregroundStyle(theme.text).lineLimit(1)
                                if !s.name.isEmpty {
                                    Text(verbatim: s.address).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var suggestions: [SenderCount] {
        let q = senderText.trimmed.lowercased()
        var counts: [String: SenderCount] = [:]
        for m in messages {
            let address = m.fromAddress.lowercased()
            guard !address.isEmpty, !filter.senders.contains(address),
                  address.contains(q) || m.fromName.lowercased().contains(q) else { continue }
            counts[address, default: SenderCount(address: address, name: m.fromName, count: 0)].count += 1
        }
        return Array(counts.values.sorted { $0.count > $1.count }.prefix(5))
    }

    private func add(_ text: String) {
        let s = text.trimmed.lowercased()
        guard !s.isEmpty else { return }
        if !filter.senders.contains(s) { filter.senders.append(s) }
        senderText = ""
    }

    private var dates: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Date", "calendar") { filter.year = nil; filter.months = []; filter.weeks = [] }
            HStack {
                Button { filter.year = (filter.year ?? currentYear + 1) - 1 } label: { Image(systemName: "chevron.left.circle.fill") }
                Spacer()
                Button { filter.year = filter.year == nil ? currentYear : nil } label: {
                    Text(verbatim: filter.year.map { $0.formatted(.number.grouping(.never).locale(SettingsStore.shared.locale)) } ?? String(app: "Every year"))
                        .font(.title3.weight(.semibold).monospacedDigit())
                }
                Spacer()
                Button { filter.year = min(currentYear, (filter.year ?? currentYear - 1) + 1) } label: { Image(systemName: "chevron.right.circle.fill") }
                    .disabled(filter.year == currentYear)
            }
            .font(.title2)
            .environment(\.layoutDirection, .leftToRight)
            Text("Months – drag across to pick a range").font(.caption).foregroundStyle(theme.secondaryText)
            RangeDragBar(values: Array(1...12), selection: $filter.months, levels: monthLevels) { m in
                calendar.shortStandaloneMonthSymbols.indices.contains(m - 1) ? String(calendar.shortStandaloneMonthSymbols[m - 1].prefix(3)) : nil
            }
            Text("Weeks of the year").font(.caption).foregroundStyle(theme.secondaryText)
            RangeDragBar(values: Array(1...53), selection: $filter.weeks) { w in
                w == 1 || w % 5 == 0 ? "\(w)" : nil
            }
        }
    }

    /// E-mails per month in the chosen year (or all years), as bar heights.
    private var monthLevels: [Int: Double] {
        var counts: [Int: Int] = [:]
        for m in messages where filter.year == nil || calendar.component(.year, from: m.date) == filter.year {
            counts[calendar.component(.month, from: m.date), default: 0] += 1
        }
        let top = Double(counts.values.max() ?? 0)
        guard top > 0 else { return [:] }
        return counts.mapValues { Double($0) / top }
    }

    private var times: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Time sent", "clock") { filter.hours = [] }
            HStack(spacing: 8) {
                preset("Morning", "sunrise", Set(5..<12))
                preset("Noon", "sun.max", Set(12..<14))
                preset("Afternoon", "sun.haze", Set(14..<18))
                preset("Evening", "sunset", Set(18..<22))
                preset("Night", "moon.stars", Set([22, 23, 0, 1, 2, 3, 4]))
            }
            RangeDragBar(values: Array(0...23), selection: $filter.hours) { h in h % 3 == 0 ? "\(h)" : nil }
        }
    }

    private func preset(_ title: LocalizedStringKey, _ icon: String, _ hours: Set<Int>) -> some View {
        let on = !filter.hours.isEmpty && filter.hours == hours
        return Button { withAnimation(.snappy) { filter.hours = on ? [] : hours } } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(on ? Color.white : theme.accent)
            .background(on ? theme.accent : theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var days: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Day of the week", "calendar.day.timeline.left") { filter.weekdays = [] }
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    let day = (calendar.firstWeekday - 1 + i) % 7 + 1
                    let on = filter.weekdays.contains(day)
                    Button {
                        if on { filter.weekdays.remove(day) } else { filter.weekdays.insert(day) }
                    } label: {
                        Text(verbatim: calendar.veryShortWeekdaySymbols[day - 1])
                            .font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(on ? Color.white : theme.accent)
                            .background(on ? theme.accent : theme.surface, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if filter.isActive {
                Text("\(matchCount) e-mails loaded match").font(.footnote).foregroundStyle(theme.secondaryText)
            }
            Spacer()
            Button { dismiss() } label: {
                Text("Show").fontWeight(.semibold).padding(.horizontal, 22).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.accent)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}

/// Removable chips that wrap onto several lines.
struct FlowChips: View {
    let items: [String]
    var onRemove: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { chips } }
        }
    }

    private var chips: some View {
        ForEach(items, id: \.self) { item in
            Button { onRemove(item) } label: {
                HStack(spacing: 4) {
                    Text(verbatim: item).lineLimit(1)
                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                }
                .font(.caption)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.accent.opacity(0.14), in: Capsule())
                .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
        }
    }
}
