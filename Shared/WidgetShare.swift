import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// The Home Screen and Lock Screen widgets (NamehLive extension) and the app share a folder (App Group).
// The app writes a small copy of the open tasks and the recent report entries there whenever it goes to the
// background; the widget only reads it. A tick in the widget changes that copy at once and is handed to the app:
// directly when the system runs it in the app, otherwise the next time the app opens. Nothing leaves the device.

/// What the widgets show.
struct WidgetSnapshot: Codable, Equatable {
    var updated: Date = .now
    /// The app's language ("fa", "en" …) and locale, so the widget speaks the same language as the app.
    var language: String = "en"
    var localeID: String = "en"
    var firstWeekday: Int = 1
    var accentHex: String = "#2F6FDE"
    /// Open tasks, hottest first (at most 40).
    var tasks: [WidgetTask] = []
    /// Report entries of the last eight days.
    var entries: [WidgetEntry] = []
    /// Report timers that are running.
    var timers: [WidgetTimer] = []

    /// The same content, whenever it was written.
    func sameContent(as other: WidgetSnapshot?) -> Bool {
        guard var other else { return false }
        other.updated = updated
        return other == self
    }
}

struct WidgetTask: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var title: String
    var due: Date?
    /// Importance 0…1 (the flame).
    var heat: Double
    var done: Bool = false
}

struct WidgetEntry: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var title: String
    var start: Date
    var end: Date
    var colorHex: String
}

struct WidgetTimer: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var title: String
    var start: Date
    var colorHex: String
}

/// Something done in the widget, for the app to carry out.
struct WidgetAction: Codable, Equatable {
    enum Kind: String, Codable { case setDone, finishTimer }
    var kind: Kind
    var id: UUID
    var done: Bool = true
    var date: Date = .now
}

/// Hooks the app sets when it starts, so a widget button the system runs inside the app acts at once.
@MainActor
enum WidgetHooks {
    /// Carries out an action in the app's database; false when it could not (it is then kept for later).
    static var perform: (@MainActor (WidgetAction) -> Bool)?
    /// Opens a "new …" screen: "task", "report" or "timer".
    static var open: (@MainActor (String) -> Void)?
}

/// Reads and writes the shared folder.
enum WidgetShare {
    static let group = "group.app.nameh.ios"
    static let kind = "NamehBoard"

    private static var folder: URL? {
        #if targetEnvironment(macCatalyst)
        return nil
        #else
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        #endif
    }

    /// False when the build has no shared folder (then the widget asks to open the app).
    static var available: Bool { folder != nil }

    private static func file(_ name: String) -> URL? { folder?.appendingPathComponent(name) }

    // MARK: The copy

    static func read() -> WidgetSnapshot? {
        guard let url = file("widget-snapshot.json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func write(_ snapshot: WidgetSnapshot) {
        guard let url = file("widget-snapshot.json"), let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Ticks a task off (or on again) in the copy; returns whether it is now done.
    @discardableResult
    static func toggleTask(_ id: UUID) -> Bool {
        guard var s = read(), let i = s.tasks.firstIndex(where: { $0.id == id }) else { return true }
        s.tasks[i].done.toggle()
        write(s)
        return s.tasks[i].done
    }

    /// Ends a timer in the copy; the time until now is added to today's entries.
    static func finishTimer(_ id: UUID, at end: Date) {
        guard var s = read(), let timer = s.timers.first(where: { $0.id == id }) else { return }
        s.timers.removeAll { $0.id == id }
        s.entries.append(WidgetEntry(id: timer.id, title: timer.title, start: timer.start,
                                     end: max(end, timer.start.addingTimeInterval(60)), colorHex: timer.colorHex))
        write(s)
    }

    // MARK: Actions waiting for the app

    static func enqueue(_ action: WidgetAction) {
        var list = pendingActions()
        list.removeAll { $0.kind == action.kind && $0.id == action.id }
        list.append(action)
        guard let url = file("widget-actions.json"), let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func pendingActions() -> [WidgetAction] {
        guard let url = file("widget-actions.json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WidgetAction].self, from: data)) ?? []
    }

    /// The waiting actions, oldest first; the list is emptied.
    static func takeActions() -> [WidgetAction] {
        let list = pendingActions()
        if !list.isEmpty, let url = file("widget-actions.json") { try? FileManager.default.removeItem(at: url) }
        return list
    }

    // MARK: Opening the app at a "new …" screen

    private struct OpenRequest: Codable { var what: String; var date: Date }

    static func requestOpen(_ what: String) {
        guard let url = file("widget-open.json"),
              let data = try? JSONEncoder().encode(OpenRequest(what: what, date: .now)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// A fresh request from the widget (at most a minute old); it is removed.
    static func takeOpenRequest() -> String? {
        guard let url = file("widget-open.json"), let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        guard let request = try? JSONDecoder().decode(OpenRequest.self, from: data),
              Date.now.timeIntervalSince(request.date) < 60 else { return nil }
        return request.what
    }

    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
        #endif
    }
}
