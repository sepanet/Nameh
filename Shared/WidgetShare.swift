import Foundation
import Security
#if canImport(WidgetKit)
import WidgetKit
#endif

// The Home Screen and Lock Screen widgets (NamehLive extension) and the app share a small keychain group
// (TEAMID.app.nameh.shared, set by testflight.yml), which every provisioning profile allows without any set-up.
// The app writes a small copy of the open tasks and the recent report entries there whenever it goes to the
// background; the widget only reads it. The items stay on this device (never in iCloud Keychain or backups). A tick in the widget changes that copy at once and is handed to the app:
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

/// Reads and writes what the app and the widget share.
enum WidgetShare {
    static let kind = "NamehBoard"
    private static let service = "app.nameh.widget"

    /// The shared keychain group, "TEAMID.app.nameh.shared"; nil when the build has none (unsigned builds,
    /// the Mac) or the keychain cannot be read yet (before the first unlock after a restart).
    private static var group: String? {
        #if targetEnvironment(macCatalyst)
        return nil
        #else
        if let found = cachedGroup { return found }
        guard let prefix = teamPrefix() else { return nil }
        let candidate = prefix + "app.nameh.shared"
        // Can this process use the group? (No entitlement: errSecMissingEntitlement.)
        var q = query("widget-snapshot.json", in: candidate)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(q as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecItemNotFound else { return nil }
        cachedGroup = candidate
        return candidate
        #endif
    }

    private static var cachedGroup: String?

    /// "TEAMID." – from the Info.plist when the build filled it in, otherwise from where the keychain puts a
    /// small item of this process by default (its first keychain group always starts with the team ID).
    private static func teamPrefix() -> String? {
        if let value = Bundle.main.object(forInfoDictionaryKey: "NamehAppIdentifierPrefix") as? String,
           value.count == 11, value.hasSuffix("."), value.dropLast().allSatisfy({ $0.isLetter || $0.isNumber }) {
            return value
        }
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service + ".probe",
                                    kSecAttrAccount as String: "probe"]
        var lookup = probe
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        var status = SecItemCopyMatching(lookup as CFDictionary, &out)
        if status == errSecItemNotFound {
            var add = probe
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecReturnAttributes as String] = true
            status = SecItemAdd(add as CFDictionary, &out)
        }
        guard status == errSecSuccess, let attributes = out as? [String: Any],
              let owner = attributes[kSecAttrAccessGroup as String] as? String,
              let dot = owner.firstIndex(of: "."), owner.distance(from: owner.startIndex, to: dot) == 10 else { return nil }
        return String(owner[...dot])
    }

    private static func query(_ name: String, in group: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name,
         kSecAttrAccessGroup as String: group]
    }

    /// False when the build has nothing to share through (then the widget asks to open the app).
    static var available: Bool { group != nil }

    private static func load(_ name: String) -> Data? {
        guard let group else { return nil }
        var q = query(name, in: group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    private static func save(_ data: Data, as name: String) {
        guard let group else { return }
        let q = query(name, in: group)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var add = q
        add[kSecValueData as String] = data
        // Readable by the widget while the phone is locked; never leaves this device.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func remove(_ name: String) {
        guard let group else { return }
        SecItemDelete(query(name, in: group) as CFDictionary)
    }

    // MARK: The copy

    static func read() -> WidgetSnapshot? {
        guard let data = load("widget-snapshot.json") else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func write(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        save(data, as: "widget-snapshot.json")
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
        guard let data = try? JSONEncoder().encode(list) else { return }
        save(data, as: "widget-actions.json")
    }

    static func pendingActions() -> [WidgetAction] {
        guard let data = load("widget-actions.json") else { return [] }
        return (try? JSONDecoder().decode([WidgetAction].self, from: data)) ?? []
    }

    /// The waiting actions, oldest first; the list is emptied.
    static func takeActions() -> [WidgetAction] {
        let list = pendingActions()
        if !list.isEmpty { remove("widget-actions.json") }
        return list
    }

    // MARK: Opening the app at a "new …" screen

    private struct OpenRequest: Codable { var what: String; var date: Date }

    static func requestOpen(_ what: String) {
        guard let data = try? JSONEncoder().encode(OpenRequest(what: what, date: .now)) else { return }
        save(data, as: "widget-open.json")
    }

    /// A fresh request from the widget (at most a minute old); it is removed.
    static func takeOpenRequest() -> String? {
        guard let data = load("widget-open.json") else { return nil }
        remove("widget-open.json")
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
