import Foundation
import SwiftData
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
import ActivityKit
#endif

/// Work that is still going on: started from Reports, logged as a finished entry when it is ended.
struct ReportTimer: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var categoryID: UUID?
    /// Further tags after the first (optional so timers saved by older versions still load).
    var moreTags: [UUID]? = nil
    var note: String = ""
    var links: [ReportLink] = []
    var start: Date
}

/// The running timers (several at once), kept across launches, each shown as a Live Activity on the iPhone.
@MainActor @Observable
final class ReportTimers {
    static let shared = ReportTimers()
    private static let key = "reports.timers"

    private(set) var running: [ReportTimer] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let list = try? JSONDecoder().decode([ReportTimer].self, from: data) {
            running = list
        }
    }

    func start(_ timer: ReportTimer, colorHex: String) {
        running.append(timer)
        persist()
        LiveTimers.start(timer, colorHex: colorHex)
    }

    func update(_ timer: ReportTimer) {
        guard let i = running.firstIndex(where: { $0.id == timer.id }) else { return }
        running[i] = timer
        persist()
        LiveTimers.update(timer)
    }

    /// Ends the timer now and logs it as a finished report entry.
    @discardableResult
    func finish(_ id: UUID, context: ModelContext, at end: Date = .now) -> JournalEntry? {
        guard let timer = running.first(where: { $0.id == id }) else { return nil }
        let entry = JournalEntry(start: timer.start, end: max(end, timer.start.addingTimeInterval(60)),
                                 title: timer.title, note: timer.note, categoryID: timer.categoryID)
        entry.moreTags = timer.moreTags ?? []
        entry.links = timer.links
        context.insert(entry)
        try? context.save()
        remove(id)
        return entry
    }

    /// Stops the timer without logging anything.
    func discard(_ id: UUID) { remove(id) }

    private func remove(_ id: UUID) {
        running.removeAll { $0.id == id }
        persist()
        LiveTimers.end(id)
    }

    /// Brings the Live Activities in line with the timers (after a launch, or when the system ended one).
    func syncActivities(colorHex: (UUID?) -> String) {
        LiveTimers.sync(running, colorHex: colorHex)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(running) { UserDefaults.standard.set(data, forKey: Self.key) }
        CloudSync.shared.noteLocalChange([.timer])
    }

    /// Restore from a backup: a timer that is not running here starts again from its original start time.
    func restore(_ timer: ReportTimer, colorHex: String) {
        guard !running.contains(where: { $0.id == timer.id }) else { return }
        start(timer, colorHex: colorHex)
    }
}

/// Live Activities for the timers. Nothing happens on the Mac or where Live Activities are switched off.
@MainActor
enum LiveTimers {
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
    private static func state(_ t: ReportTimer) -> ReportTimerAttributes.ContentState {
        ReportTimerAttributes.ContentState(title: t.title, start: t.start)
    }

    private static func activities(_ id: UUID) -> [Activity<ReportTimerAttributes>] {
        Activity<ReportTimerAttributes>.activities.filter { $0.attributes.timerID == id.uuidString }
    }

    static func start(_ t: ReportTimer, colorHex: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, activities(t.id).isEmpty else { return }
        let attributes = ReportTimerAttributes(timerID: t.id.uuidString, colorHex: colorHex)
        _ = try? Activity.request(attributes: attributes, content: ActivityContent(state: state(t), staleDate: nil), pushType: nil)
    }

    static func update(_ t: ReportTimer) {
        for a in activities(t.id) {
            Task { await a.update(ActivityContent(state: state(t), staleDate: nil)) }
        }
    }

    static func end(_ id: UUID) {
        for a in activities(id) {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    static func sync(_ timers: [ReportTimer], colorHex: (UUID?) -> String) {
        let ids = Set(timers.map(\.id.uuidString))
        for a in Activity<ReportTimerAttributes>.activities where !ids.contains(a.attributes.timerID) {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        for t in timers { start(t, colorHex: colorHex(t.categoryID)) }
    }
#else
    static func start(_ t: ReportTimer, colorHex: String) {}
    static func update(_ t: ReportTimer) {}
    static func end(_ id: UUID) {}
    static func sync(_ timers: [ReportTimer], colorHex: (UUID?) -> String) {}
#endif
}
