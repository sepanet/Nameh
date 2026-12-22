import SwiftUI
import SwiftData
import UIKit

// MARK: - Time picker in five-minute steps

enum TimeStep {
    /// `date` with the minutes rounded down to the step.
    static func rounded(_ date: Date, step: Int = 5) -> Date {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        var r = c
        r.minute = ((c.minute ?? 0) / step) * step
        r.second = 0
        return cal.date(from: r) ?? date
    }
}

/// A row with a title and, on the other side, the day or the time – hours and minutes in five-minute steps.
/// Plain SwiftUI menus, so it shows the same on the iPhone, the iPad and the Mac.
struct StepDateRow: View {
    let title: LocalizedStringKey
    @Binding var date: Date
    var mode: Mode = .time
    var step = 5
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale

    enum Mode { case date, time }

    var body: some View {
        switch mode {
        case .date:
            DatePicker(title, selection: $date, displayedComponents: .date)
        case .time:
            HStack {
                Text(title)
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    Picker(selection: hour) {
                        ForEach(0..<24, id: \.self) { Text(verbatim: number($0)).tag($0) }
                    } label: { Text(title) }
                    Text(verbatim: ":").foregroundStyle(.secondary)
                    Picker(selection: minute) {
                        ForEach(minutes, id: \.self) { Text(verbatim: number($0)).tag($0) }
                    } label: { Text(title) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                // Hours stay on the left of the minutes in right-to-left languages too.
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize()
            }
        }
    }

    private var hour: Binding<Int> {
        Binding(
            get: { calendar.component(.hour, from: date) },
            set: { set(hour: $0, minute: calendar.component(.minute, from: date)) }
        )
    }

    private var minute: Binding<Int> {
        Binding(
            get: { calendar.component(.minute, from: date) },
            set: { set(hour: calendar.component(.hour, from: date), minute: $0) }
        )
    }

    /// The steps, plus the minute already set when it is between them (an older entry), so it still shows.
    private var minutes: [Int] {
        var list = Array(stride(from: 0, to: 60, by: step))
        let current = calendar.component(.minute, from: date)
        if !list.contains(current) {
            list.append(current)
            list.sort()
        }
        return list
    }

    private func set(hour: Int, minute: Int) {
        if let d = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) { date = d }
    }

    private func number(_ value: Int) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.minimumIntegerDigits = 2
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }
}

// MARK: - Timeline

/// A day from morning to evening: drag the clock to when it started; the band shows how long it took.
/// Minutes are counted from midnight; the clock snaps to five minutes.
struct TimelineSlider: View {
    @Binding var start: Int
    let length: Int
    let lower: Int
    let upper: Int
    /// Today: nothing may end after now.
    let latestEnd: Int?
    let hourLabel: (Int) -> String
    var onTouch: () -> Void = {}
    @Environment(\.theme) private var theme

    private var span: Double { Double(max(upper - lower, 60)) }

    private func x(_ minute: Int, _ width: CGFloat) -> CGFloat {
        CGFloat(Double(minute - lower) / span) * width
    }

    private var hours: [Int] {
        let first = Int((Double(lower) / 60).rounded(.up))
        let last = upper / 60
        guard first <= last else { return [] }
        return Array(first...last)
    }

    private var labelHours: [Int] {
        let step = hours.count > 13 ? 3 : 2
        return hours.filter { ($0 - (hours.first ?? 0)) % step == 0 }
    }

    private func clamp(_ m: Int) -> Int {
        var maxStart = (latestEnd ?? upper) - length
        if maxStart < lower { maxStart = lower }
        return min(max(m, lower), maxStart)
    }

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let knob: CGFloat = 34
                let x0 = x(start, w)
                let x1 = x(start + length, w)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.separator.opacity(0.35))
                        .frame(height: 8)
                    ForEach(hours, id: \.self) { h in
                        Rectangle()
                            .fill(theme.secondaryText.opacity(0.35))
                            .frame(width: 1, height: 12)
                            .offset(x: x(h * 60, w))
                    }
                    if let latestEnd, latestEnd < upper {
                        Rectangle()
                            .fill(Color.red.opacity(0.7))
                            .frame(width: 2, height: 22)
                            .offset(x: x(latestEnd, w) - 1)
                    }
                    // A point in time (length 0) has only the clock.
                    if length > 0 {
                        Capsule()
                            .fill(theme.accent.opacity(0.35))
                            .frame(width: max(8, min(x1, w) - max(x0, 0)), height: 16)
                            .offset(x: max(x0, 0))
                    }
                    ZStack {
                        Circle().fill(theme.accent)
                        Image(systemName: "clock")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                    .offset(x: min(max(x0 - knob / 2, -knob / 2), w - knob / 2))
                    .allowsHitTesting(false)
                }
                .frame(width: w, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let raw = Double(lower) + Double(g.location.x / w) * span
                    let m = clamp(Int((raw / 5).rounded()) * 5)
                    if m != start { start = m }
                    onTouch()
                })
            }
            .frame(height: 42)
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                ZStack(alignment: .topLeading) {
                    ForEach(labelHours, id: \.self) { h in
                        Text(verbatim: hourLabel(h))
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                            .fixedSize()
                            .position(x: x(h * 60, w), y: 7)
                    }
                }
            }
            .frame(height: 16)
        }
        .padding(.horizontal, 6)
        // Morning on the left, evening on the right, in every language.
        .environment(\.layoutDirection, .leftToRight)
        .sensoryFeedback(.selection, trigger: start / 15)
        .accessibilityElement()
        .accessibilityLabel(Text("Start"))
        .accessibilityValue(Text(verbatim: hourLabel(start / 60)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: start = clamp(start + 15)
            case .decrement: start = clamp(start - 15)
            @unknown default: break
            }
            onTouch()
        }
    }
}

// MARK: - Links

/// The links of a report entry: shown, removed, added from e-mails, tasks, events and notes.
struct ReportLinksSection: View {
    @Binding var links: [ReportLink]
    /// The day of the entry (events around it are offered).
    let around: Date
    /// Set when the entry already exists: tapping a link opens what it points to.
    var open: ((ReportLink) -> Void)?
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @State private var picking: ReportLink.Kind?

    var body: some View {
        Section {
            ForEach(links) { link in
                HStack(spacing: 10) {
                    Image(systemName: link.icon).foregroundStyle(theme.accent).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        BidiText(link.title).lineLimit(2)
                        let sub = [link.detail, link.date.map { settings.format($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !sub.isEmpty {
                            Text(verbatim: sub).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                        }
                    }
                    if let open {
                        Spacer(minLength: 4)
                        Button { open(link) } label: { Image(systemName: "arrow.up.forward.square") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Open"))
                    }
                }
            }
            .onDelete { links.remove(atOffsets: $0) }
            Menu {
                Button { picking = .email } label: { Label("E-mail", systemImage: "envelope") }
                Button { picking = .task } label: { Label("Task", systemImage: "checklist") }
                Button { picking = .event } label: { Label("Event", systemImage: "calendar") }
                Button { picking = .note } label: { Label("Note", systemImage: "note.text") }
            } label: {
                Label("Link…", systemImage: "link")
            }
        } header: {
            Text("Links")
        } footer: {
            if !links.isEmpty {
                Text("The entry keeps the title of what it links to, so it still opens when that was deleted.")
            }
        }
        .listRowBackground(theme.surface)
        .sheet(item: $picking) { kind in
            ReportLinkPicker(kind: kind, around: around) { link in
                if !links.contains(where: { $0.kind == link.kind && $0.ref == link.ref }) { links.append(link) }
            }
            .environment(\.theme, theme)
            .environment(settings)
            .environment(calendar)
        }
    }
}

extension ReportLink.Kind: Identifiable {
    var id: String { rawValue }
}

/// Picks an e-mail, task, event or note to link a report entry to.
struct ReportLinkPicker: View {
    let kind: ReportLink.Kind
    let around: Date
    var pick: (ReportLink) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @State private var items: [ReportLink] = []
    @State private var search = ""
    @State private var loaded = false

    private var shown: [ReportLink] {
        let q = search.trimmed.lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { $0.title.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .email: "Link an e-mail"
        case .task: "Link a task"
        case .event: "Link an event"
        case .note: "Link a note"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if loaded && shown.isEmpty {
                    Text("Nothing found.").foregroundStyle(theme.secondaryText)
                }
                ForEach(shown) { item in
                    Button {
                        pick(item)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon).foregroundStyle(theme.accent).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                BidiText(item.title).foregroundStyle(theme.text).lineLimit(2)
                                let sub = [item.detail, item.date.map { settings.format($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !sub.isEmpty {
                                    Text(verbatim: sub).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .searchable(text: $search)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                await load()
                loaded = true
            }
        }
    }

    private func load() async {
        switch kind {
        case .email:
            var d = FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            d.fetchLimit = 400
            let list = ((try? context.fetch(d)) ?? []).filter { !settings.isHidden($0) }
            items = list.map {
                ReportLink(kind: .email, ref: $0.uid, title: $0.subject.isEmpty ? String(localized: "(no subject)") : $0.subject,
                           date: $0.date, detail: $0.senderDisplay)
            }
        case .task:
            let list = ((try? context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? [])
                .filter { $0.deletedAt == nil }
            items = list.prefix(400).map {
                ReportLink(kind: .task, ref: $0.id.uuidString, title: $0.title, date: $0.completedAt ?? $0.dueDate,
                           detail: $0.isCancelled ? String(localized: "Cancelled") : ($0.isDone ? String(localized: "Done") : ""))
            }
        case .note:
            let list = ((try? context.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? [])
                .filter { $0.deletedAt == nil }
            items = list.prefix(400).map {
                let name = $0.title.trimmed.isEmpty ? String($0.plainText.collapsedWhitespace.prefix(60)) : $0.title
                return ReportLink(kind: .note, ref: $0.id.uuidString, title: name.isEmpty ? String(localized: "Note") : name, date: $0.updatedAt)
            }
        case .event:
            let cal = Calendar.current
            let from = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: around)) ?? around
            let to = cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: around)) ?? around
            var list: [ReportLink] = calendar.events(from: from, to: to).map { e in
                ReportLink(kind: .event, ref: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "",
                           date: e.startDate, detail: e.calendar?.title ?? "")
            }
            list += await DavStore.shared.events(from: from, to: to).map { e in
                ReportLink(kind: .event, ref: e.id, title: e.title, date: e.start, detail: e.calendarName)
            }
            // The day of the entry first, then the closest days.
            items = list.filter { !$0.title.isEmpty }.sorted {
                abs(($0.date ?? around).timeIntervalSince(around)) < abs(($1.date ?? around).timeIntervalSince(around))
            }
        }
    }
}

extension ReportLink {
    /// Opens what the link points to (nothing happens when it is gone).
    @MainActor func open() {
        let link: String?
        switch kind {
        case .email: link = DeepLink.mail(ref, subject: title)
        case .task: link = UUID(uuidString: ref).map(DeepLink.task)
        case .note: link = UUID(uuidString: ref).map(DeepLink.note)
        case .event: link = date.map(DeepLink.calendar)
        }
        if let link, let url = URL(string: link) { NotificationRouter.shared.open(url) }
    }
}


// MARK: - Tags of a report entry

/// The tags of a report entry: tap to add or remove one, several can be chosen. Until one is tapped the
/// suggested tag (from the title, or the first tag) is shown; the first tap replaces it. The first tag of an
/// entry gives its colour and tells the report whether it is work or life.
struct ReportTagChips: View {
    @Binding var tags: [UUID]
    /// Shown while nothing was chosen.
    var automatic: UUID?
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        let shown = tags.isEmpty ? (automatic.map { [$0] } ?? []) : tags
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(settings.data.journalCategories) { c in
                    let on = shown.contains(c.id)
                    Button { toggle(c.id) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: on ? "checkmark" : "tag")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color(hex: c.colorHex))
                            Text(verbatim: c.name)
                        }
                        .font(.footnote.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(on ? Color(hex: c.colorHex).opacity(0.25) : theme.separator.opacity(0.2)))
                        .overlay(Capsule().strokeBorder(on ? Color(hex: c.colorHex) : .clear, lineWidth: 1))
                        .foregroundStyle(theme.text)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func toggle(_ id: UUID) {
        if tags.isEmpty {
            tags = [id]
        } else if let i = tags.firstIndex(of: id) {
            if tags.count > 1 { tags.remove(at: i) }
        } else {
            tags.append(id)
        }
    }
}

extension SettingsStore {
    /// The names of an entry's tags, for lists.
    func tagNames(_ entry: JournalEntry) -> String {
        let ids = entry.tagIDs.isEmpty ? [journalCategory(nil).id] : entry.tagIDs
        return ids.map { journalCategory($0).name }.joined(separator: ", ")
    }
}
