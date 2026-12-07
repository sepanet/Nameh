import Foundation
import EventKit
import Observation

/// Calendars and reminders through EventKit. This covers every account configured in iOS
/// (iCloud, Google, Exchange/Microsoft 365, any CalDAV server, subscribed .ics calendars).
@Observable
@MainActor
final class CalendarService {
    @ObservationIgnored let store = EKEventStore()
    var eventsAccess = false
    var remindersAccess = false
    var events: [EKEvent] = []
    var reminders: [EKReminder] = []

    init() { refreshStatus() }

    func refreshStatus() {
        eventsAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        remindersAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func requestAccess() async {
        eventsAccess = (try? await store.requestFullAccessToEvents()) ?? false
        remindersAccess = (try? await store.requestFullAccessToReminders()) ?? false
    }

    func loadEvents(on date: Date, calendar: Calendar) {
        guard eventsAccess else { events = []; return }
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
    }

    func events(from start: Date, to end: Date) -> [EKEvent] {
        guard eventsAccess else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
    }

    func loadReminders() async {
        guard remindersAccess else { return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let store = self.store
        reminders = await withCheckedContinuation { cont in
            store.fetchReminders(matching: predicate) { cont.resume(returning: $0 ?? []) }
        }
    }

    @discardableResult
    func addEvent(title: String, start: Date, end: Date, notes: String? = nil, location: String? = nil) throws -> String {
        guard eventsAccess else { throw MailError.unsupported(String(localized: "Calendar access is not allowed.")) }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = max(end, start.addingTimeInterval(15 * 60))
        event.notes = notes
        event.location = location
        event.calendar = store.defaultCalendarForNewEvents
        try store.save(event, span: .thisEvent)
        return event.eventIdentifier ?? ""
    }

    @discardableResult
    func addReminder(title: String, notes: String?, due: Date?) throws -> String {
        guard remindersAccess else { throw MailError.unsupported(String(localized: "Reminders access is not allowed.")) }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.notes = notes
        reminder.calendar = store.defaultCalendarForNewReminders()
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        }
        try store.save(reminder, commit: true)
        return reminder.calendarItemIdentifier
    }

    func setReminder(id: String, completed: Bool) {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        reminder.isCompleted = completed
        try? store.save(reminder, commit: true)
    }
}
