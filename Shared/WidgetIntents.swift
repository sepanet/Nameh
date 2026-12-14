import AppIntents
import Foundation

// Buttons in the widgets. They are part of both the app and the widget extension: the system runs the tick and the
// stop button inside the app when it can (live activity intents run there), so the task is ticked off in Nameh at
// once; when it runs them in the widget instead, the change waits in the shared folder until the app opens.

/// Ticks a task off in the widget (or on again).
struct ToggleTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Tick off task"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Task") var taskID: String

    init() {}
    init(id: UUID) { taskID = id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: taskID) else { return .result() }
        let done = WidgetShare.toggleTask(id)
        let action = WidgetAction(kind: .setDone, id: id, done: done)
        if WidgetHooks.perform?(action) != true { WidgetShare.enqueue(action) }
        WidgetShare.reload()
        return .result()
    }
}

/// Ends a running report timer from the widget; it is logged as an entry, as in the app.
struct FinishTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "End timer"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Timer") var timerID: String

    init() {}
    init(id: UUID) { timerID = id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: timerID) else { return .result() }
        let action = WidgetAction(kind: .finishTimer, id: id, date: .now)
        WidgetShare.finishTimer(id, at: action.date)
        if WidgetHooks.perform?(action) != true { WidgetShare.enqueue(action) }
        WidgetShare.reload()
        return .result()
    }
}

#if !targetEnvironment(macCatalyst)
extension ToggleTaskIntent: LiveActivityIntent {}
extension FinishTimerIntent: LiveActivityIntent {}
#endif

/// Opens Nameh at a new task, a new report entry or the start of a timer (the small widget's + button).
struct OpenNewIntent: AppIntent {
    static var title: LocalizedStringResource = "New in Nameh"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = true

    /// "task", "report" or "timer".
    @Parameter(title: "What") var what: String

    init() {}
    init(_ what: String) { self.what = what }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let open = WidgetHooks.open { open(what) } else { WidgetShare.requestOpen(what) }
        return .result()
    }
}
