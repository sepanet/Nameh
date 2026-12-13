import SwiftUI
import SwiftData

// MARK: - Floating bars for Tasks and Reports

/// Buttons that can sit in the floating bar of Tasks.
enum TaskBarAction: String, CaseIterable, Identifiable {
    case add, search, suggest, select, trash, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .add: String(localized: "New task")
        case .search: String(localized: "Search")
        case .suggest: String(localized: "Suggest tasks")
        case .select: String(localized: "Select tasks")
        case .trash: String(localized: "Recently deleted")
        case .settings: String(localized: "Settings")
        }
    }

    var icon: String {
        switch self {
        case .add: "plus"
        case .search: "magnifyingglass"
        case .suggest: "sparkles"
        case .select: "checkmark.circle"
        case .trash: "trash"
        case .settings: "gearshape"
        }
    }
}

/// Buttons that can sit in the floating bar of Reports.
enum ReportBarAction: String, CaseIterable, Identifiable {
    case add, timer, search, describe, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .add: String(localized: "New entry")
        case .timer: String(localized: "Start work")
        case .search: String(localized: "Search")
        case .describe: String(localized: "Describe my day")
        case .settings: String(localized: "Settings")
        }
    }

    var icon: String {
        switch self {
        case .add: "plus"
        case .timer: "timer"
        case .search: "magnifyingglass"
        case .describe: "text.bubble"
        case .settings: "gearshape"
        }
    }
}

/// A small bar floating above the list, with the buttons chosen in Settings.
/// Holding any button opens the bar's settings.
struct WorkFloatingBar: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let icon: String
    }
    let items: [Item]
    let action: (String) -> Void
    let customize: () -> Void
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        HStack(spacing: settings.data.detailStyle == .icons ? 4 : 8) {
            ForEach(items) { item in
                Menu {
                    Button(action: customize) { Label("Customize buttons…", systemImage: "slider.horizontal.3") }
                } label: {
                    Group {
                        if settings.data.detailStyle == .icons {
                            Image(systemName: item.icon)
                        } else if settings.data.detailStyle == .text {
                            Text(verbatim: item.title)
                        } else {
                            VStack(spacing: 2) {
                                Image(systemName: item.icon)
                                Text(verbatim: item.title).font(.caption2).lineLimit(1)
                            }
                        }
                    }
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(minWidth: 40, minHeight: 36)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                } primaryAction: {
                    action(item.id)
                }
                .accessibilityLabel(Text(verbatim: item.title))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.secondaryText.opacity(0.15)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        .padding(.bottom, 10)
    }
}

/// Mac: the floating bar as a row of large, coloured buttons with icon and title at the bottom of the page,
/// within easy reach (the same buttons as on iPhone, chosen in Settings).
struct MacWorkBar: View {
    let items: [WorkFloatingBar.Item]
    let action: (String) -> Void
    let customize: () -> Void
    @Environment(\.theme) private var theme

    private static let colours: [Color] = [
        Color(red: 0.18, green: 0.62, blue: 0.36), Color(red: 0.91, green: 0.51, blue: 0.23),
        Color(red: 0.56, green: 0.36, blue: 0.85), Color(red: 0.42, green: 0.45, blue: 0.50),
    ]

    private func colour(_ index: Int) -> Color {
        index == 0 ? theme.accent : Self.colours[(index - 1) % Self.colours.count]
    }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                MacWorkBarButton(item: item, colour: colour(index)) { action(item.id) }
                    .contextMenu {
                        Button(action: customize) { Label("Customize buttons…", systemImage: "slider.horizontal.3") }
                    }
            }
        }
        .padding(8)
        .background(theme.background.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(theme.secondaryText.opacity(0.18)))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .padding(.bottom, 18)
    }
}

private struct MacWorkBarButton: View {
    let item: WorkFloatingBar.Item
    let colour: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 17, weight: .bold))
                Text(verbatim: item.title)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Capsule().fill(colour.opacity(hovering ? 0.85 : 1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(verbatim: item.title))
        .accessibilityLabel(Text(verbatim: item.title))
    }
}

extension View {
    /// The floating bar of Tasks or Reports, at the bottom of the list (on the Mac as large coloured buttons).
    @ViewBuilder
    func workFloatingBar(show: Bool, items: [WorkFloatingBar.Item], action: @escaping (String) -> Void,
                         customize: @escaping () -> Void) -> some View {
        if Platform.isMac {
            contentMargins(.bottom, show && !items.isEmpty ? 84 : 0, for: .scrollContent)
                .overlay(alignment: .bottom) {
                    if show && !items.isEmpty {
                        MacWorkBar(items: items, action: action, customize: customize)
                    }
                }
        } else {
            overlay(alignment: .bottom) {
                if show && !items.isEmpty {
                    WorkFloatingBar(items: items, action: action, customize: customize)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }
}

// MARK: - Settings: Tasks

/// Settings › Tasks: the floating bar, sizes and Reminders. Reports have a page of their own (`ReportSettingsView`).
struct TaskSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Toggle("Show the floating bar", isOn: $s.data.showTasksBar)
                if settings.data.showTasksBar {
                    ButtonListEditor(items: $s.data.tasksBar, allowed: TaskBarAction.allCases.map(\.rawValue)) { id in
                        let a = TaskBarAction(rawValue: id) ?? .add
                        return (a.title, a.icon)
                    }
                }
            } header: {
                Text("Floating bar")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker(selection: $s.data.tasksSizeByImportance) {
                    Text("Off").tag(0)
                    Text("Long lists").tag(1)
                    Text("Always").tag(2)
                } label: {
                    Label("Size tasks by importance", systemImage: "textformat.size")
                }
                Toggle(isOn: $s.data.syncTasksToReminders) {
                    Label("Sync tasks with Reminders", systemImage: "checklist")
                }
                Toggle(isOn: $s.data.finishedTasksToReports) {
                    Label("Finished tasks go into Reports", systemImage: "chart.bar.xaxis")
                }
            } footer: {
                Text("A task you tick off is also logged in Reports, with a link to the task.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Tasks")
    }
}

/// The settings of Tasks or of Reports as a sheet, opened by holding a button of a floating bar.
struct WorkSettingsSheet: View {
    enum Page { case tasks, reports }
    var page: Page = .tasks
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                switch page {
                case .tasks: TaskSettingsView()
                case .reports: ReportSettingsView()
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Finished tasks logged in Reports

enum TaskReportLog {
    /// Logs a task that was just ticked off as a report entry, when the setting is on.
    /// The entry ends now and lasts 15 minutes unless the task carried a different length.
    static func logIfWanted(_ task: TaskItem, context: ModelContext) {
        let settings = SettingsStore.shared
        guard settings.data.finishedTasksToReports, task.isDone, !task.isCancelled else { return }
        let ref = task.id.uuidString
        // Once per task, even if it is ticked off again later.
        let existing = (try? context.fetch(FetchDescriptor<JournalEntry>())) ?? []
        if existing.contains(where: { $0.linksJSON.contains(ref) }) { return }
        let end = task.completedAt ?? .now
        let entry = JournalEntry(start: end.addingTimeInterval(-15 * 60), end: end, title: task.title, note: task.notes,
                                 categoryID: ReportTiming.guessCategory(task.title, in: Array(existing.reversed()))
                                     ?? settings.data.journalCategories.first?.id)
        var links = [ReportLink(kind: .task, ref: ref, title: task.title, date: end)]
        if let uid = task.sourceMessageUID {
            links.append(ReportLink(kind: .email, ref: uid, title: task.sourceSubject ?? String(localized: "E-mail")))
        }
        entry.links = links
        context.insert(entry)
    }
}

// MARK: - Report timers

/// Starts work: what, which category, optional notes. A timer runs until End is tapped (several can run at once).
struct StartTimerSheet: View {
    var prefill: ReportPrefill? = nil
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \JournalEntry.start, order: .reverse) private var entries: [JournalEntry]
    @State private var title = ""
    @State private var note = ""
    @State private var tags: [UUID] = []
    @State private var startedAgo = 0
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What are you working on?", text: $title)
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(start)
                        .environment(\.layoutDirection, title.isRTL ? .rightToLeft : .leftToRight)
                        .dictation($title)
                    ReportTagChips(tags: $tags, automatic: guessed)
                    Picker("Started", selection: $startedAgo) {
                        Text("Just now").tag(0)
                        ForEach([5, 10, 15, 30, 60], id: \.self) { m in
                            Text(verbatim: String(localized: "\(settings.durationText(minutes: Double(m))) ago")).tag(m)
                        }
                    }
                }
                .listRowBackground(theme.surface)
                Section("Description") {
                    TextField("Optional", text: $note, axis: .vertical)
                        .lineLimit(2...6)
                        .environment(\.layoutDirection, note.isRTL ? .rightToLeft : .leftToRight)
                        .dictation($note)
                }
                .listRowBackground(theme.surface)
                Section {
                    Button(action: start) {
                        Label("Start", systemImage: "play.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(title.trimmed.isEmpty)
                } footer: {
                    Text("The time runs on the lock screen and in the Dynamic Island. Tap End when you are done and the entry is logged.")
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Start work")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                if let prefill {
                    title = prefill.title
                    note = prefill.note
                }
                if title.isEmpty { focused = true }
            }
        }
    }

    private var guessed: UUID? {
        ReportTiming.guessCategory(title, in: entries) ?? settings.data.journalCategories.first?.id
    }

    private func start() {
        let t = title.trimmed
        guard !t.isEmpty else { return }
        let chosen = tags.isEmpty ? [guessed].compactMap { $0 } : tags
        let cat = chosen.first
        let timer = ReportTimer(title: t, categoryID: cat, moreTags: chosen.count > 1 ? Array(chosen.dropFirst()) : nil,
                                note: note.trimmed, links: prefill?.links ?? [],
                                start: Date.now.addingTimeInterval(-Double(startedAgo) * 60))
        let hex = settings.data.journalCategories.first { $0.id == cat }?.colorHex ?? "#4C6EF5"
        ReportTimers.shared.start(timer, colorHex: hex)
        dismiss()
    }
}

/// The work that is running now, with its time and an End button. Shown at the top of Reports.
struct RunningTimersSection: View {
    let onEnded: (JournalEntry) -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context
    private var timers: ReportTimers { .shared }

    var body: some View {
        if !timers.running.isEmpty {
            Section {
                ForEach(timers.running) { t in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(color(t))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            BidiText(t.title).font(.body.weight(.semibold))
                            Text(t.start, style: .timer)
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(theme.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        Spacer()
                        Button {
                            if let entry = timers.finish(t.id, context: context) { onEnded(entry) }
                        } label: {
                            Label("End", systemImage: "stop.circle.fill")
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(Color.red.opacity(0.15)))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                    .contextMenu {
                        Button(role: .destructive) { timers.discard(t.id) } label: {
                            Label("Discard without logging", systemImage: "xmark.circle")
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { timers.discard(t.id) } label: { Label("Discard", systemImage: "xmark.circle") }
                    }
                }
            } header: {
                Label("Running", systemImage: "timer")
            }
            .listRowBackground(theme.surface)
        }
    }

    private func color(_ t: ReportTimer) -> Color {
        Color(hex: settings.data.journalCategories.first { $0.id == t.categoryID }?.colorHex ?? "#4C6EF5")
    }
}

// MARK: - Finished tasks archive

/// Finished tasks older than the most recent ones, month by month, with search – so the main list stays short.
struct FinishedTasksArchive: View {
    let tasks: [TaskItem]
    let open: (TaskItem) -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var query = ""

    private var groups: [(month: Date, items: [TaskItem])] {
        let cal = settings.calendar
        let list = query.trimmed.isEmpty ? tasks : tasks.filter { $0.matches(query) }
        let grouped = Dictionary(grouping: list) { t in
            cal.dateInterval(of: .month, for: t.completedAt ?? t.createdAt)?.start ?? .distantPast
        }
        return grouped.keys.sorted(by: >).map { (month: $0, items: grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            ForEach(groups, id: \.month) { group in
                Section {
                    ForEach(group.items) { t in
                        Button { open(t) } label: {
                            HStack {
                                Image(systemName: t.isCancelled ? "xmark.circle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(t.isCancelled ? theme.secondaryText : theme.accent)
                                BidiText(t.title).foregroundStyle(theme.text)
                                Spacer()
                                if let at = t.completedAt {
                                    Text(at.formatted(settings.dateStyle.day().month(.abbreviated)))
                                        .font(.caption).foregroundStyle(theme.secondaryText)
                                }
                            }
                        }
                    }
                } header: {
                    Text(group.month.formatted(settings.dateStyle.month(.wide).year()))
                }
                .listRowBackground(theme.surface)
            }
        }
        .themedList(theme)
        .searchable(text: $query)
        .navigationTitle("Older tasks")
        .overlay {
            if groups.isEmpty { ContentUnavailableView.search(text: query) }
        }
    }
}

extension TaskItem {
    /// Search in title and notes, ignoring case and Persian/Arabic letter forms.
    func matches(_ query: String) -> Bool {
        let q = query.trimmed.searchFolded
        guard !q.isEmpty else { return true }
        return title.searchFolded.contains(q) || notes.searchFolded.contains(q) || (sourceSubject ?? "").searchFolded.contains(q)
    }
}

extension JournalEntry {
    func matches(_ query: String) -> Bool {
        let q = query.trimmed.searchFolded
        guard !q.isEmpty else { return true }
        return title.searchFolded.contains(q) || note.searchFolded.contains(q)
    }
}

extension String {
    /// Lower case, no diacritics, Arabic ي/ك as Persian ی/ک – so searches find what was meant.
    var searchFolded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
    }
}
