import SwiftUI

/// Part of the day an e-mail was sent in.
enum DayPart: String, CaseIterable, Identifiable, Codable {
    case morning, noon, afternoon, evening, night
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .morning: "Morning (5–12)"
        case .noon: "Noon (12–14)"
        case .afternoon: "Afternoon (14–18)"
        case .evening: "Evening (18–22)"
        case .night: "Night (22–5)"
        }
    }
    var shortTitle: LocalizedStringKey {
        switch self {
        case .morning: "Morning"
        case .noon: "Noon"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        case .night: "Night"
        }
    }
    static func of(hour: Int) -> DayPart {
        switch hour {
        case 5..<12: .morning
        case 12..<14: .noon
        case 14..<18: .afternoon
        case 18..<22: .evening
        default: .night
        }
    }
}

/// Conditions for the mail list; empty conditions are ignored.
struct MailFilter: Equatable {
    var matchAll = true
    var hasAttachments = false
    var withNotes = false
    var unread = false
    var flagged = false
    var tagged = false
    var senders: [String] = []
    var week: Int?
    var month: Int?
    var year: Int?
    var dayParts: Set<DayPart> = []
    var weekdays: Set<Int> = []

    var isActive: Bool { self != MailFilter(matchAll: matchAll) }

    func matches(_ m: MailMessage, calendar: Calendar) -> Bool {
        var tests: [Bool] = []
        if hasAttachments { tests.append(m.hasAttachments) }
        if withNotes { tests.append(!m.comments.isEmpty) }
        if unread { tests.append(!m.isRead) }
        if flagged { tests.append(m.isFlagged) }
        if tagged { tests.append(!m.tags.isEmpty) }
        if !senders.isEmpty {
            let from = m.fromAddress.lowercased()
            let name = m.senderDisplay.lowercased()
            tests.append(senders.contains { s in from == s || from.contains(s) || name.contains(s) })
        }
        if let week {
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = calendar.timeZone
            tests.append(iso.component(.weekOfYear, from: m.date) == week)
        }
        if let month { tests.append(calendar.component(.month, from: m.date) == month) }
        if let year { tests.append(calendar.component(.year, from: m.date) == year) }
        if !dayParts.isEmpty { tests.append(dayParts.contains(.of(hour: calendar.component(.hour, from: m.date)))) }
        if !weekdays.isEmpty { tests.append(weekdays.contains(calendar.component(.weekday, from: m.date))) }
        guard !tests.isEmpty else { return true }
        return matchAll ? tests.allSatisfy { $0 } : tests.contains(true)
    }

    /// Short labels for the bar above the list, each with a way to remove it.
    func chips(calendar: Calendar) -> [(label: String, remove: (inout MailFilter) -> Void)] {
        var out: [(String, (inout MailFilter) -> Void)] = []
        if hasAttachments { out.append((String(localized: "With attachments"), { $0.hasAttachments = false })) }
        if withNotes { out.append((String(localized: "With notes"), { $0.withNotes = false })) }
        if unread { out.append((String(localized: "Unread"), { $0.unread = false })) }
        if flagged { out.append((String(localized: "Flagged"), { $0.flagged = false })) }
        if tagged { out.append((String(localized: "With tags"), { $0.tagged = false })) }
        for s in senders { out.append((s, { $0.senders.removeAll { $0 == s } })) }
        if let week { out.append((String(localized: "Week \(week)"), { $0.week = nil })) }
        if let month { out.append((calendar.standaloneMonthSymbols[(month - 1) % 12], { $0.month = nil })) }
        if let year { out.append((String(year), { $0.year = nil })) }
        for p in DayPart.allCases where dayParts.contains(p) {
            out.append((String(localized: String.LocalizationValue(p.rawValue.capitalized)), { $0.dayParts.remove(p) }))
        }
        for d in weekdays.sorted() { out.append((calendar.weekdaySymbols[d - 1], { $0.weekdays.remove(d) })) }
        return out
    }
}

/// The bar of active filters above the list.
struct MailFilterBar: View {
    @Binding var filter: MailFilter
    let calendar: Calendar
    var onEdit: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button(action: onEdit) {
                    Label(filter.matchAll ? "All of" : "Any of", systemImage: "line.3.horizontal.decrease.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                let chips = filter.chips(calendar: calendar)
                ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                    Button { chip.remove(&filter) } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: chip.label).lineLimit(1)
                            Image(systemName: "xmark").font(.caption2.weight(.bold))
                        }
                        .font(.caption)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(theme.accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                Button("Clear") { filter = MailFilter() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(.red)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
        .background(.bar)
    }
}

struct SenderCount: Identifiable {
    var address: String
    var name: String
    var count: Int
    var id: String { address }
}

/// Sheet to build a filter.
struct MailFilterSheet: View {
    @Binding var filter: MailFilter
    /// Senders in the current list, most frequent first.
    let knownSenders: [SenderCount]
    let calendar: Calendar
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var senderText = ""

    private var currentYear: Int { calendar.component(.year, from: .now) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Show e-mails that match", selection: $filter.matchAll) {
                        Text("All conditions").tag(true)
                        Text("Any condition").tag(false)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("“All” narrows the list with every condition; “any” shows e-mails that meet at least one.")
                }
                .listRowBackground(theme.surface)

                Section("Content") {
                    Toggle(isOn: $filter.hasAttachments) { Label("With attachments", systemImage: "paperclip") }
                    Toggle(isOn: $filter.withNotes) { Label("With notes", systemImage: "text.bubble") }
                    Toggle(isOn: $filter.unread) { Label("Unread", systemImage: "envelope.badge") }
                    Toggle(isOn: $filter.flagged) { Label("Flagged", systemImage: "flag") }
                    Toggle(isOn: $filter.tagged) { Label("With tags", systemImage: "tag") }
                }
                .listRowBackground(theme.surface)

                Section("Senders") {
                    ForEach(filter.senders, id: \.self) { s in
                        Text(verbatim: s)
                    }
                    .onDelete { filter.senders.remove(atOffsets: $0) }
                    HStack {
                        TextField("Name or address", text: $senderText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(addSender)
                        Button(action: addSender) { Image(systemName: "plus.circle.fill") }
                            .disabled(senderText.trimmed.isEmpty)
                    }
                    let suggestions = knownSenders.filter { s in
                        !filter.senders.contains(s.address.lowercased())
                            && (senderText.isEmpty || s.name.localizedCaseInsensitiveContains(senderText)
                                || s.address.localizedCaseInsensitiveContains(senderText))
                    }.prefix(8)
                    ForEach(Array(suggestions)) { s in
                        Button { filter.senders.append(s.address.lowercased()); senderText = "" } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(verbatim: s.name.isEmpty ? s.address : s.name).foregroundStyle(theme.text)
                                    if !s.name.isEmpty { Text(verbatim: s.address).font(.caption).foregroundStyle(theme.secondaryText) }
                                }
                                Spacer()
                                Text(s.count, format: .number).font(.caption).foregroundStyle(theme.secondaryText)
                            }
                        }
                    }
                }
                .listRowBackground(theme.surface)

                Section("Date") {
                    Picker("Week of the year", selection: $filter.week) {
                        Text("Any").tag(Int?.none)
                        ForEach(1...53, id: \.self) { Text(verbatim: "\($0)").tag(Int?.some($0)) }
                    }
                    Picker("Month", selection: $filter.month) {
                        Text("Any").tag(Int?.none)
                        ForEach(1...calendar.monthSymbols.count, id: \.self) { m in
                            Text(verbatim: calendar.standaloneMonthSymbols[m - 1]).tag(Int?.some(m))
                        }
                    }
                    Picker("Year", selection: $filter.year) {
                        Text("Any").tag(Int?.none)
                        ForEach((currentYear - 15...currentYear).reversed(), id: \.self) { Text(verbatim: "\($0)").tag(Int?.some($0)) }
                    }
                }
                .listRowBackground(theme.surface)

                Section("Time sent") {
                    ForEach(DayPart.allCases) { part in
                        Toggle(part.title, isOn: Binding(
                            get: { filter.dayParts.contains(part) },
                            set: { on in if on { filter.dayParts.insert(part) } else { filter.dayParts.remove(part) } }))
                    }
                }
                .listRowBackground(theme.surface)

                Section("Day of the week") {
                    let first = calendar.firstWeekday
                    ForEach(0..<7, id: \.self) { i in
                        let day = (first - 1 + i) % 7 + 1
                        Toggle(calendar.weekdaySymbols[day - 1], isOn: Binding(
                            get: { filter.weekdays.contains(day) },
                            set: { on in if on { filter.weekdays.insert(day) } else { filter.weekdays.remove(day) } }))
                    }
                }
                .listRowBackground(theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { filter = MailFilter() }.disabled(!filter.isActive)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func addSender() {
        let s = senderText.trimmed.lowercased()
        guard !s.isEmpty, !filter.senders.contains(s) else { return }
        filter.senders.append(s)
        senderText = ""
    }
}
