import Foundation
import SwiftData
import UserNotifications
import UIKit
import BackgroundTasks

/// What the user wants to be told about. Stored inside SettingsData.
struct NotificationSettings: Codable, Equatable {
    var mail = true
    /// Accounts that never notify.
    var mutedAccounts: [UUID] = []
    var showPreview = true
    var sound = true
    /// Unread messages in the inboxes as the app icon badge.
    var badge = true
    var events = false
    /// Minutes before an event starts (0 = at start).
    var eventLead = 10
    var tasks = true
    /// Minutes before a task is due (0 = at the due time).
    var taskLead = 0
    /// Tasks with only a date (00:00) are announced at this hour.
    var taskDayHour = 9

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var d = NotificationSettings()
        d.mail = c.value(.mail) ?? d.mail
        d.mutedAccounts = c.value(.mutedAccounts) ?? d.mutedAccounts
        d.showPreview = c.value(.showPreview) ?? d.showPreview
        d.sound = c.value(.sound) ?? d.sound
        d.badge = c.value(.badge) ?? d.badge
        d.events = c.value(.events) ?? d.events
        d.eventLead = c.value(.eventLead) ?? d.eventLead
        d.tasks = c.value(.tasks) ?? d.tasks
        d.taskLead = c.value(.taskLead) ?? d.taskLead
        d.taskDayHour = c.value(.taskDayHour) ?? d.taskDayHour
        self = d
    }

    static let leadChoices = [0, 5, 10, 15, 30, 60, 120, 1440]
}

/// Where a tapped notification should take the user.
@MainActor @Observable
final class NotificationRouter {
    static let shared = NotificationRouter()
    var tab: AppTab?
    var messageUID: String?
    /// Subject of the linked e-mail, to find it again when its id changed (moved to another folder).
    var messageSubject: String?
    /// Set while a mail link opens, so switching tabs does not reset the mailbox.
    var keepMailbox = false
    var taskID: UUID?
    var noteID: UUID?
    /// With `tab`: which of Tasks, Notes and Reports to show.
    var tabSection: String?
    var eventDate: Date?
    /// Account whose settings should open (e.g. to allow the AI to read its e-mails).
    var accountSettingsID: UUID?
    /// Show the task list with the AI's suggestions.
    var openSuggestions = false
    /// An e-mail to talk about in the assistant (its chat opens, or a new one starts).
    var assistantMessageUID: String?
    /// Open Reports with the Start work sheet.
    var startTimer = false
    /// Open Tasks with a new task, or Reports with a new entry (from a widget).
    var newTask = false
    var newReport = false
    /// A report entry to open (from the search over everything).
    var reportEntryID: UUID?
    /// An assistant chat to open (from the search over everything).
    var assistantChatID: UUID?
    /// Text for the mail search ("from:address" shows a contact's e-mails).
    var mailSearch: String?
    /// iPhone and iPad: open the search over everything.
    var showUniversalSearch = false
    /// Show the e-mails that are waiting to be sent.
    var showOutbox = false
    /// The help of a part of the app (••• › Help, or the Help menu on the Mac).
    var helpModule: PhoneTab?
    /// From a push notification: the account and the server's number of the new e-mail (it may not be on the device yet).
    var messageHint: MessageHint?

    struct MessageHint: Equatable {
        var account: UUID
        var remoteID: String?
    }

    /// Opens an in-app link (`nameh://mail?id=…`, `nameh://task?id=…`, `nameh://calendar?date=…`).
    /// Returns false for any other URL.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard url.scheme == DeepLink.scheme, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let value = comps.queryItems?.first { $0.name == "id" || $0.name == "date" }?.value ?? ""
        switch url.host {
        case "mail":
            keepMailbox = true
            messageSubject = comps.queryItems?.first { $0.name == "s" }?.value
            messageUID = value
            tab = .mail
        case "task": taskID = UUID(uuidString: value); tabSection = "tasks"; tab = .tasks
        case "note": noteID = UUID(uuidString: value); tabSection = "notes"; tab = .tasks
        case "calendar": eventDate = FlexibleDate.parse(value) ?? .now; tab = .calendar
        case "account": accountSettingsID = UUID(uuidString: value)
        case "reports":
            tabSection = "reports"
            tab = .tasks
            if comps.queryItems?.contains(where: { $0.name == "start" }) == true { startTimer = true }
            if comps.queryItems?.contains(where: { $0.name == "new" }) == true { newReport = true }
        case "tasks":
            tabSection = "tasks"
            tab = .tasks
            if comps.queryItems?.contains(where: { $0.name == "new" }) == true { newTask = true }
        default: return false
        }
        return true
    }
}

/// Links the assistant puts in its answers so the user can jump to an e-mail, task or event.
enum DeepLink {
    static let scheme = "nameh"
    private static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }
    static func mail(_ uid: String, subject: String? = nil) -> String {
        var link = "\(scheme)://mail?id=\(encode(uid))"
        if let subject, !subject.isEmpty { link += "&s=\(encode(String(subject.prefix(120))))" }
        return link
    }
    static func task(_ id: UUID) -> String { "\(scheme)://task?id=\(id.uuidString)" }
    static func note(_ id: UUID) -> String { "\(scheme)://note?id=\(id.uuidString)" }
    static func account(_ id: UUID) -> String { "\(scheme)://account?id=\(id.uuidString)" }
    static func calendar(_ date: Date) -> String { "\(scheme)://calendar?date=\(encode(FlexibleDate.string(date)))" }
}

/// Local notifications for new mail, upcoming events and due tasks, plus the background check that finds new mail.
@MainActor @Observable
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()
    static let refreshTaskID = "app.nameh.refresh"

    private(set) var status: UNAuthorizationStatus = .notDetermined
    private var center: UNUserNotificationCenter { .current() }
    private var settings: NotificationSettings { SettingsStore.shared.data.notifications }

    func start() {
        center.delegate = self
        Task { await refreshStatus() }
    }

    func refreshStatus() async {
        status = await center.notificationSettings().authorizationStatus
    }

    @discardableResult
    func requestPermission() async -> Bool {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        await refreshStatus()
        return ok
    }

    /// Asks once for permission (after the first start's terms and account step), and turns calendar reminders on
    /// for everyone who never chose (they were off before 12.1). Without permission nothing can be announced at all.
    func askOnce() async {
        let migrated = "notify.v121"
        if !UserDefaults.standard.bool(forKey: migrated) {
            UserDefaults.standard.set(true, forKey: migrated)
            SettingsStore.shared.data.notifications.events = true
        }
        await refreshStatus()
        guard status == .notDetermined, !UserDefaults.standard.bool(forKey: "notify.asked") else { return }
        UserDefaults.standard.set(true, forKey: "notify.asked")
        _ = await requestPermission()
    }

    var allowed: Bool { status == .authorized || status == .provisional || status == .ephemeral }

    // MARK: Mail

    private func seenKey(_ id: UUID) -> String { "notify.seen.\(id.uuidString)" }

    /// Called after every inbox sync with the messages that were not stored before.
    func newMessages(_ inserted: [MailMessage], account: MailAccount?) {
        guard let account, !inserted.isEmpty else { return }
        let key = seenKey(account.id)
        let newest = inserted.map(\.date).max() ?? .now
        let last = UserDefaults.standard.object(forKey: key) as? Date
        UserDefaults.standard.set(max(newest, last ?? .distantPast), forKey: key)
        // The first sync of an account fills the list with old mail: nothing to announce.
        guard let last else { return }
        let fresh = inserted.filter { $0.date > last && !$0.isRead }.sorted { $0.date > $1.date }
        guard !fresh.isEmpty, settings.mail, allowed,
              !settings.mutedAccounts.contains(account.id),
              !SettingsStore.shared.isHidden(account: account.id),
              !(PushService.shared.enabled && PushService.shared.coveredAccounts.contains(account.id)),
              !Self.appInFront else { return }

        for m in fresh.prefix(fresh.count > 4 ? 0 : 4) {
            let content = UNMutableNotificationContent()
            content.title = m.senderDisplay
            content.subtitle = m.subject
            if settings.showPreview { content.body = String(m.preview.collapsedWhitespace.prefix(180)) }
            content.threadIdentifier = account.id.uuidString
            content.sound = settings.sound ? .default : nil
            content.userInfo = ["kind": "mail", "uid": m.uid]
            post("mail.\(m.uid)", content)
        }
        if fresh.count > 4 {
            let content = UNMutableNotificationContent()
            content.title = account.displayName.isEmpty ? account.email : account.displayName
            content.body = String(localized: "\(fresh.count) new messages")
            if settings.showPreview {
                content.body += "\n" + fresh.prefix(3).map { "\($0.senderDisplay): \($0.subject)" }.joined(separator: "\n")
            }
            content.threadIdentifier = account.id.uuidString
            content.sound = settings.sound ? .default : nil
            content.userInfo = ["kind": "mail", "account": account.id.uuidString]
            post("mail.batch.\(account.id.uuidString)", content)
        }
    }

    /// A window of Nameh is in front and active (on the Mac: Nameh is the frontmost app).
    static var appInFront: Bool {
        UIApplication.shared.connectedScenes.contains { $0.activationState == .foregroundActive }
    }

    /// "The AI has new task suggestions" after a memory review.
    func postSuggestions(_ titles: [String]) {
        guard allowed, !titles.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Task suggestions")
        content.body = titles.prefix(3).map { "• \($0)" }.joined(separator: "\n")
        content.userInfo = ["kind": "suggestion"]
        content.sound = settings.sound ? .default : nil
        post("memory.suggestions", content)
    }

    private func post(_ id: String, _ content: UNMutableNotificationContent, trigger: UNNotificationTrigger? = nil) {
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func updateBadge(context: ModelContext?) {
        guard let context else { return }
        guard settings.badge, allowed else { center.setBadgeCount(0); return }
        let inbox = MailboxRole.inbox.rawValue
        let unread = (try? context.fetch(FetchDescriptor<MailMessage>(
            predicate: #Predicate { !$0.isRead && $0.mailboxRole == inbox }))) ?? []
        center.setBadgeCount(unread.filter { !SettingsStore.shared.isHidden($0) }.count)
    }

    // MARK: Tasks and events

    private func removePending(prefix: String) async {
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    private func calendarTrigger(_ date: Date) -> UNCalendarNotificationTrigger {
        UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                                      repeats: false)
    }

    /// iOS keeps at most 64 scheduled notifications per app, so tasks and events get 30 each.
    func rescheduleTasks(context: ModelContext?) async {
        await removePending(prefix: "task.")
        guard allowed, let context else { return }
        // The bell on a task: always rings at the chosen time, whatever the settings for due tasks say.
        let open = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        let reminders = open.filter { $0.deletedAt == nil && ($0.remindAt ?? .distantPast) > .now }
            .sorted { ($0.remindAt ?? .now) < ($1.remindAt ?? .now) }.prefix(30)
        for t in reminders {
            guard let at = t.remindAt else { continue }
            let content = UNMutableNotificationContent()
            content.title = t.title.isEmpty ? String(localized: "Task") : t.title
            var body = String(localized: "Reminder")
            if let due = t.dueDate { body += " · " + String(localized: "Due \(due.formatted(date: .abbreviated, time: .omitted))") }
            if !t.notes.trimmed.isEmpty { body += " · " + String(t.notes.trimmed.prefix(120)) }
            content.body = body
            content.sound = .default
            content.userInfo = ["kind": "task", "id": t.id.uuidString]
            post("task.remind.\(t.id.uuidString)", content, trigger: calendarTrigger(at))
        }
        guard settings.tasks else { return }
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone && $0.dueDate != nil },
                                                                   sortBy: [SortDescriptor(\.dueDate)]))) ?? []
        let cal = Calendar.current
        var count = 0
        for t in tasks where t.deletedAt == nil {
            guard var due = t.dueDate else { continue }
            let parts = cal.dateComponents([.hour, .minute], from: due)
            if parts.hour == 0 && parts.minute == 0 {
                due = cal.date(bySettingHour: settings.taskDayHour, minute: 0, second: 0, of: due) ?? due
            }
            let fire = due.addingTimeInterval(-Double(settings.taskLead) * 60)
            guard fire > .now else { continue }
            let content = UNMutableNotificationContent()
            content.title = t.title.isEmpty ? String(localized: "Task") : t.title
            content.body = cal.isDate(fire, inSameDayAs: due) ? String(localized: "Due today")
                : String(localized: "Due \(due.formatted(date: .abbreviated, time: .omitted))")
            if !t.notes.trimmed.isEmpty { content.body += " · " + String(t.notes.trimmed.prefix(120)) }
            content.sound = settings.sound ? .default : nil
            content.userInfo = ["kind": "task", "id": t.id.uuidString]
            post("task.\(t.id.uuidString)", content, trigger: calendarTrigger(fire))
            count += 1
            if count >= 30 { break }
        }
    }

    func rescheduleEvents(calendar: CalendarService) async {
        await removePending(prefix: "event.")
        guard settings.events, allowed else { return }
        let lead = Double(settings.eventLead) * 60
        let range = (Date.now, Date.now.addingTimeInterval(8 * 86400))
        var upcoming: [(id: String, title: String, start: Date, location: String?)] = []
        if calendar.eventsAccess {
            upcoming += calendar.events(from: range.0, to: range.1).filter { !$0.isAllDay }
                .map { ($0.eventIdentifier ?? UUID().uuidString, $0.title ?? "", $0.startDate, $0.location) }
        }
        if DavStore.shared.hasCalendars {
            upcoming += await DavStore.shared.events(from: range.0, to: range.1).filter { !$0.allDay }
                .map { ($0.uid, $0.title, $0.start, $0.location) }
        }
        let due = upcoming.filter { $0.start.addingTimeInterval(-lead) > .now }.sorted { $0.start < $1.start }.prefix(30)
        for e in due {
            let content = UNMutableNotificationContent()
            content.title = e.title.isEmpty ? String(localized: "Event") : e.title
            var body = settings.eventLead == 0 ? String(localized: "Starting now")
                : String(localized: "Starts at \(e.start.formatted(date: .omitted, time: .shortened))")
            if let place = e.location, !place.isEmpty { body += " · " + place }
            content.body = body
            content.sound = settings.sound ? .default : nil
            content.userInfo = ["kind": "event", "date": FlexibleDate.string(e.start)]
            post("event.\(e.id).\(Int(e.start.timeIntervalSince1970))", content, trigger: calendarTrigger(e.start.addingTimeInterval(-lead)))
        }
    }

    /// Re-plans everything; called when the app goes to the background, after a background check and when settings change.
    func rescheduleAll(context: ModelContext?, calendar: CalendarService) async {
        await refreshStatus()
        await rescheduleTasks(context: context)
        await rescheduleEvents(calendar: calendar)
        updateBadge(context: context)
    }

    // MARK: Background mail check

    /// iOS decides when this runs (usually every 15 minutes to a few hours, depending on how often the app is used).
    nonisolated static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: Delegate

    // The completion-handler forms, answered on the main thread: with the `async` forms iOS answered from a
    // background thread after a tap on a notification, and UIKit stops the app for that (12.3).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let isMail = notification.request.content.userInfo["kind"] as? String == "mail"
        DispatchQueue.main.async {
            // New mail is already on screen while the app is open (live updates); keep it in Notification Center only.
            let inFront = MainActor.assumeIsolated { Self.appInFront }
            completionHandler(isMail && inFront ? [.list] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let kind = info["kind"] as? String
        let uid = info["uid"] as? String
        let taskID = (info["id"] as? String).flatMap(UUID.init(uuidString:))
        // Push notifications from the push server name the account and the server's number of the e-mail.
        let account = (info["account"] as? String).flatMap(UUID.init(uuidString:))
        let hint = info["uid_hint"] as? String
        let date = FlexibleDate.parse(info["date"] as? String)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let router = NotificationRouter.shared
                switch kind {
                case "task": router.taskID = taskID; router.tabSection = "tasks"; router.tab = .tasks
                case "suggestion": router.tab = .tasks; router.openSuggestions = true
                case "event": router.eventDate = date ?? .now; router.tab = .calendar
                default:
                    router.keepMailbox = uid != nil || account != nil
                    if uid == nil, let account { router.messageHint = .init(account: account, remoteID: hint) }
                    router.tab = .mail
                    router.messageUID = uid
                }
            }
            completionHandler()
        }
    }
}
