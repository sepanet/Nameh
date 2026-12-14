import Foundation
import SwiftData
import SwiftUI

/// The app's side of the widgets: writes what they show into the shared folder and carries out what was done in them
/// (ticked tasks, ended timers). See `WidgetShare` for the shared folder.
@MainActor
enum WidgetBridge {
    private static var container: ModelContainer?

    /// Called when the app starts (also when the system starts it in the background to run a widget button).
    static func start(container: ModelContainer) {
        self.container = container
        WidgetHooks.perform = { action in
            guard let context = Self.container?.mainContext else { return false }
            apply(action, context: context)
            publish()
            return true
        }
        WidgetHooks.open = { what in open(what) }
    }

    /// When the app comes to the front: what was done in the widget while it was closed, then a fresh copy.
    static func catchUp() {
        guard WidgetShare.available, let context = container?.mainContext else { return }
        for action in WidgetShare.takeActions() { apply(action, context: context) }
        if let what = WidgetShare.takeOpenRequest() { open(what) }
        publish()
    }

    /// Opens a "new …" screen asked for by the widget.
    static func open(_ what: String) {
        let router = NotificationRouter.shared
        switch what {
        case "report": router.newReport = true; router.tabSection = "reports"
        case "timer": router.startTimer = true; router.tabSection = "reports"
        default: router.newTask = true; router.tabSection = "tasks"
        }
        router.tab = .tasks
    }

    private static func apply(_ action: WidgetAction, context: ModelContext) {
        switch action.kind {
        case .setDone:
            let id = action.id
            var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
            d.fetchLimit = 1
            guard let task = try? context.fetch(d).first, task.isDone != action.done else { return }
            task.isDone = action.done
            task.isCancelled = false
            task.completedAt = action.done ? action.date : nil
            TaskReportLog.logIfWanted(task, context: context)
            if let rid = task.reminderID { AppObjects.calendar?.setReminder(id: rid, completed: action.done) }
            try? context.save()
            Task { await NotificationService.shared.rescheduleTasks(context: context) }
        case .finishTimer:
            ReportTimers.shared.finish(action.id, context: context, at: action.date)
        }
    }

    /// Writes what the widgets show; they are redrawn only when something changed.
    static func publish() {
        guard WidgetShare.available, let context = container?.mainContext else { return }
        let settings = SettingsStore.shared
        let categories = settings.data.journalCategories
        func color(_ id: UUID?) -> String {
            (categories.first { $0.id == id } ?? categories.first)?.colorHex ?? "#4C6EF5"
        }

        var s = WidgetSnapshot()
        s.language = settings.uiLanguageCode
        s.localeID = settings.locale.identifier
        s.firstWeekday = settings.calendar.firstWeekday
        s.accentHex = settings.theme(for: .light).accentHex

        let open = ((try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone == false }))) ?? [])
            .filter { $0.deletedAt == nil }
            .sorted { a, b in
                if a.priority != b.priority { return a.priority > b.priority }
                let dueA = a.dueDate ?? .distantFuture, dueB = b.dueDate ?? .distantFuture
                if dueA != dueB { return dueA < dueB }
                return a.heat > b.heat
            }
        s.tasks = open.prefix(40).map { WidgetTask(id: $0.id, title: $0.title, due: $0.dueDate, heat: $0.heat) }

        let since = Calendar.current.date(byAdding: .day, value: -8, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let entries = (try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.start >= since },
                                                                         sortBy: [SortDescriptor(\.start)]))) ?? []
        s.entries = entries.map {
            WidgetEntry(id: $0.id, title: $0.title, start: $0.start, end: $0.end, colorHex: color($0.categoryID))
        }
        s.timers = ReportTimers.shared.running.map {
            WidgetTimer(id: $0.id, title: $0.title, start: $0.start, colorHex: color($0.categoryID))
        }

        guard !s.sameContent(as: WidgetShare.read()) else { return }
        WidgetShare.write(s)
        WidgetShare.reload()
    }
}
