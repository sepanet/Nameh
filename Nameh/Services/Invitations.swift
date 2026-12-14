import Foundation
import EventKit

/// A meeting invitation (iCalendar, RFC 5545/5546) sent with an e-mail: Outlook, Teams, Google Calendar, iCloud, Zoom …
struct Invitation: Equatable {
    enum Method: String { case request = "REQUEST", cancel = "CANCEL", reply = "REPLY", publish = "PUBLISH", other }

    /// The answer of a person: ACCEPTED, TENTATIVE, DECLINED or NEEDS-ACTION.
    enum Answer: String, CaseIterable {
        case accepted = "ACCEPTED", tentative = "TENTATIVE", declined = "DECLINED", none = "NEEDS-ACTION"
    }

    struct Person: Equatable, Hashable {
        var name: String
        var email: String
        var answer: Answer
        /// OPT-PARTICIPANT for optional attendees.
        var optional: Bool
        var display: String { name.isEmpty ? email : name }
    }

    var method: Method
    var uid: String
    var recurrenceID: String?
    var sequence: Int
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String
    var notes: String
    var organizer: Person?
    var attendees: [Person]
    var onlineURL: URL?
    var repeats: Bool
    var cancelled: Bool

    // MARK: Reading

    /// The first event of an iCalendar file, or nil when it has none.
    static func parse(_ data: Data) -> Invitation? {
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var method = Method.other
        var depth = 0
        var inEvent = false
        var found = false
        var inv = Invitation(method: .other, uid: "", recurrenceID: nil, sequence: 0, title: "", start: .now, end: .now,
                             allDay: false, location: "", notes: "", organizer: nil, attendees: [], onlineURL: nil,
                             repeats: false, cancelled: false)
        var hasStart = false
        var hasEnd = false
        var duration: TimeInterval?
        var urls: [String] = []
        for line in ICS.unfold(text) {
            guard let (name, params, value) = ICS.property(line) else { continue }
            switch name {
            case "BEGIN":
                if value.uppercased() == "VEVENT" && !found { inEvent = true; depth = 0 } else if inEvent { depth += 1 }
                continue
            case "END":
                if inEvent {
                    if depth == 0 && value.uppercased() == "VEVENT" { inEvent = false; found = true } else { depth -= 1 }
                }
                continue
            case "METHOD":
                method = Method(rawValue: value.uppercased().trimmed) ?? .other
                continue
            default: break
            }
            guard inEvent, depth == 0 else { continue }
            switch name {
            case "UID": inv.uid = value.trimmed
            case "RECURRENCE-ID": inv.recurrenceID = String(line.dropFirst("RECURRENCE-ID".count))
            case "SEQUENCE": inv.sequence = Int(value.trimmed) ?? 0
            case "SUMMARY": inv.title = ICS.unescape(value).trimmed
            case "LOCATION": inv.location = ICS.unescape(value).trimmed
            case "DESCRIPTION": inv.notes = ICS.unescape(value)
            case "STATUS": inv.cancelled = value.uppercased().contains("CANCELLED")
            case "RRULE": inv.repeats = true
            case "DTSTART":
                if let (d, allDay) = ICS.date(value, params) { inv.start = d; inv.allDay = allDay; hasStart = true }
            case "DTEND":
                if let (d, _) = ICS.date(value, params) { inv.end = d; hasEnd = true }
            case "DURATION": duration = ICS.duration(value)
            case "ORGANIZER": inv.organizer = person(params, value)
            case "ATTENDEE":
                if let p = person(params, value) { inv.attendees.append(p) }
            case "URL", "X-MICROSOFT-ONLINEMEETINGURL", "X-MICROSOFT-SKYPETEAMSMEETINGURL", "X-GOOGLE-CONFERENCE":
                urls.insert(value.trimmed, at: name == "URL" ? urls.count : 0)
            default: break
            }
        }
        guard found || hasStart, hasStart else { return nil }
        if !hasEnd { inv.end = inv.start.addingTimeInterval(duration ?? (inv.allDay ? 86_400 : 3_600)) }
        inv.method = method
        if method == .cancel { inv.cancelled = true }
        inv.onlineURL = (urls + meetingLinks(in: inv.notes + " " + inv.location)).lazy.compactMap { URL(string: $0) }
            .first { $0.scheme?.hasPrefix("http") == true }
        if inv.title.isEmpty { inv.title = String(localized: "Meeting") }
        return inv
    }

    private static func person(_ params: [String: String], _ value: String) -> Person? {
        var email = value.trimmed
        if email.lowercased().hasPrefix("mailto:") { email = String(email.dropFirst(7)) }
        guard !email.isEmpty else { return nil }
        return Person(name: ICS.unescape(params["CN"] ?? ""), email: email,
                      answer: Answer(rawValue: (params["PARTSTAT"] ?? "").uppercased()) ?? .none,
                      optional: (params["ROLE"] ?? "").uppercased() == "OPT-PARTICIPANT")
    }

    /// Links to online meetings in the text (Teams, Zoom, Google Meet, Webex, Skype, Jitsi).
    private static func meetingLinks(in text: String) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let hosts = ["teams.microsoft.com", "teams.live.com", "zoom.us", "meet.google.com", "webex.com", "skype.com", "meet.jit.si", "whereby.com"]
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { $0.url?.absoluteString }
            .filter { link in hosts.contains { link.lowercased().contains($0) } }
    }

    /// The invitation sent with a message, if one of its parts is an iCalendar file.
    static func find(in attachments: [MailAttachment]) -> Invitation? {
        for a in attachments {
            let type = a.mimeType.lowercased()
            guard type.contains("calendar") || type.contains("ics") || a.filename.lowercased().hasSuffix(".ics") else { continue }
            if let inv = parse(a.data) { return inv }
        }
        return nil
    }

    /// The attendee this account answers for (its address, or one it was invited under).
    func me(_ addresses: [String]) -> Person? {
        let mine = Set(addresses.map { $0.lowercased() })
        return attendees.first { mine.contains($0.email.lowercased()) }
    }

    // MARK: Answering

    /// The iCalendar reply (METHOD:REPLY) the organizer's calendar reads to update the attendee's answer.
    func reply(_ answer: Answer, as attendee: Person) -> String {
        var lines = [
            "BEGIN:VCALENDAR", "PRODID:-//Nameh//Nameh Mail//EN", "VERSION:2.0", "METHOD:REPLY",
            "BEGIN:VEVENT",
            "UID:\(uid)",
            "SEQUENCE:\(sequence)",
            "DTSTAMP:\(ICS.utcStamp(.now))",
        ]
        if let recurrenceID { lines.append("RECURRENCE-ID\(recurrenceID)") }
        if allDay {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd"
            lines += ["DTSTART;VALUE=DATE:\(f.string(from: start))", "DTEND;VALUE=DATE:\(f.string(from: end))"]
        } else {
            lines += ["DTSTART:\(ICS.utcStamp(start))", "DTEND:\(ICS.utcStamp(end))"]
        }
        lines.append("SUMMARY:\(ICS.escape(title))")
        if let organizer {
            lines.append("ORGANIZER\(organizer.name.isEmpty ? "" : ";CN=\"\(organizer.name)\""):mailto:\(organizer.email)")
        }
        lines.append("ATTENDEE;PARTSTAT=\(answer.rawValue)\(attendee.name.isEmpty ? "" : ";CN=\"\(attendee.name)\""):mailto:\(attendee.email)")
        lines += ["END:VEVENT", "END:VCALENDAR"]
        return lines.map(Self.fold).joined(separator: "\r\n") + "\r\n"
    }

    /// Lines longer than 75 octets continue on the next line after a space (RFC 5545 3.1).
    private static func fold(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var out = ""
        var current = ""
        for ch in line {
            if (current + String(ch)).utf8.count > (out.isEmpty ? 75 : 74) {
                out += (out.isEmpty ? "" : "\r\n ") + current
                current = ""
            }
            current.append(ch)
        }
        return out + "\r\n " + current
    }
}

/// What this device remembers about invitations it answered: the answer and the calendar event it added.
@MainActor
enum InvitationStore {
    private static func key(_ inv: Invitation) -> String { "invite.\(inv.uid).\(inv.recurrenceID ?? "")" }

    static func answer(for inv: Invitation) -> Invitation.Answer? {
        UserDefaults.standard.string(forKey: key(inv) + ".answer").flatMap(Invitation.Answer.init(rawValue:))
    }

    /// A calendar an accepted invitation can go into: "ek:" and the identifier of a calendar of the device, or
    /// "dav:" and the address of a CalDAV calendar added in Nameh.
    struct CalendarTarget: Identifiable, Hashable {
        var id: String
        var title: String
        var account: String
        var label: String { account.isEmpty || account == title ? title : "\(title) – \(account)" }
    }

    /// Every calendar new events can go into.
    @MainActor static func targets(calendar: CalendarService) -> [CalendarTarget] {
        var list: [CalendarTarget] = []
        if calendar.eventsAccess {
            for c in calendar.store.calendars(for: .event) where c.allowsContentModifications {
                list.append(CalendarTarget(id: "ek:" + c.calendarIdentifier, title: c.title, account: c.source?.title ?? ""))
            }
        }
        for (account, collection) in DavStore.shared.writableCalendars {
            list.append(CalendarTarget(id: "dav:" + collection.url, title: collection.name,
                                       account: account.name.isEmpty ? account.username : account.name))
        }
        return list
    }

    /// Answers an invitation: puts it in (or takes it out of) the calendar and, when asked, tells the organizer.
    /// `target`: the calendar it goes into (see `CalendarTarget`); nil: the default calendar.
    static func respond(_ inv: Invitation, answer: Invitation.Answer, sendReply: Bool, message: MailMessage,
                        mail: MailStore, calendar: CalendarService, target: String? = nil) async throws {
        let k = key(inv)
        // The calendar: accepted or tentative → in it; declined → out of it.
        if answer == .declined {
            removeFromCalendar(inv, calendar: calendar)
        } else {
            try await addToCalendar(inv, tentative: answer == .tentative, calendar: calendar, target: target)
        }
        if sendReply, let organizer = inv.organizer, let account = mail.account(message.accountID) {
            let addresses = [account.email, account.username] + message.toAddresses + message.ccAddresses
            let me = inv.me(addresses) ?? Invitation.Person(name: account.displayName, email: account.email, answer: answer, optional: false)
            let verb: String
            switch answer {
            case .accepted: verb = String(localized: "Accepted")
            case .tentative: verb = String(localized: "Tentative")
            case .declined: verb = String(localized: "Declined")
            case .none: verb = ""
            }
            var out = OutgoingMessage(from: account.email, fromName: account.displayName, to: [organizer.email],
                                      subject: "\(verb): \(inv.title)",
                                      body: "\(me.display) – \(verb.lowercased()): \(inv.title)")
            out.inReplyTo = message.messageIDHeader
            out.calendarReply = inv.reply(answer, as: me)
            do {
                try await mail.send(out, accountID: account.id)
            } catch is SentCopyError {
                // The answer went out; only its copy in Sent is missing.
            }
        }
        UserDefaults.standard.set(answer.rawValue, forKey: k + ".answer")
    }

    /// Cancelled by the organizer: the event leaves the calendar.
    static func removeCancelled(_ inv: Invitation, calendar: CalendarService) {
        removeFromCalendar(inv, calendar: calendar)
        UserDefaults.standard.set(Invitation.Answer.declined.rawValue, forKey: key(inv) + ".answer")
    }

    static func isInCalendar(_ inv: Invitation, calendar: CalendarService) -> Bool {
        guard let id = UserDefaults.standard.string(forKey: key(inv) + ".event") else { return false }
        if id.hasPrefix("dav:") { return true }
        return calendar.store.event(withIdentifier: id) != nil
    }

    private static func addToCalendar(_ inv: Invitation, tentative: Bool, calendar: CalendarService,
                                      target: String? = nil) async throws {
        let k = key(inv) + ".event"
        var notes = inv.notes.trimmed
        if let url = inv.onlineURL, !notes.contains(url.absoluteString) { notes = url.absoluteString + "\n\n" + notes }
        // A CalDAV calendar added in Nameh was chosen.
        if let target, target.hasPrefix("dav:") {
            let url = String(target.dropFirst(4))
            guard UserDefaults.standard.string(forKey: k) == nil else { return }
            if let (account, collection) = DavStore.shared.writableCalendars.first(where: { $0.1.url == url }) {
                try await DavStore.shared.createEvent(account: account, collection: collection, title: inv.title, start: inv.start,
                                                      end: inv.end, allDay: inv.allDay, location: inv.location, notes: notes)
                UserDefaults.standard.set("dav:" + inv.uid, forKey: k)
                return
            }
        }
        if !calendar.eventsAccess { await calendar.requestAccess() }
        if calendar.eventsAccess {
            let store = calendar.store
            let event = UserDefaults.standard.string(forKey: k).flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
            if let target, target.hasPrefix("ek:"), let chosen = store.calendar(withIdentifier: String(target.dropFirst(3))) {
                event.calendar = chosen
            }
            if event.calendar == nil { event.calendar = store.defaultCalendarForNewEvents }
            event.title = inv.title
            event.startDate = inv.start
            event.endDate = max(inv.end, inv.start.addingTimeInterval(60))
            event.isAllDay = inv.allDay
            event.location = inv.location.isEmpty ? nil : inv.location
            event.notes = notes.isEmpty ? nil : notes
            event.url = inv.onlineURL
            event.availability = tentative ? .tentative : .busy
            try store.save(event, span: .thisEvent)
            if let id = event.eventIdentifier { UserDefaults.standard.set(id, forKey: k) }
            return
        }
        // No access to the system calendar: the first calendar of a CalDAV account added in Nameh.
        guard UserDefaults.standard.string(forKey: k) == nil else { return }
        guard let (account, collection) = DavStore.shared.writableCalendars.first else {
            throw MailError.unsupported(String(localized: "Allow Nameh to use your calendar (Settings › Privacy › Calendars) to add the meeting."))
        }
        try await DavStore.shared.createEvent(account: account, collection: collection, title: inv.title, start: inv.start,
                                              end: inv.end, allDay: inv.allDay, location: inv.location, notes: notes)
        UserDefaults.standard.set("dav:" + inv.uid, forKey: k)
    }

    private static func removeFromCalendar(_ inv: Invitation, calendar: CalendarService) {
        let k = key(inv) + ".event"
        guard let id = UserDefaults.standard.string(forKey: k) else { return }
        if !id.hasPrefix("dav:"), let event = calendar.store.event(withIdentifier: id) {
            try? calendar.store.remove(event, span: .thisEvent)
        }
        UserDefaults.standard.removeObject(forKey: k)
    }

    /// Events in the calendar at the same time (to tell whether the user is free).
    static func conflicts(_ inv: Invitation, calendar: CalendarService) async -> [String] {
        guard !inv.allDay else { return [] }
        var titles: [String] = []
        let own = UserDefaults.standard.string(forKey: key(inv) + ".event")
        if calendar.eventsAccess {
            titles += calendar.events(from: inv.start, to: inv.end)
                .filter { !$0.isAllDay && $0.eventIdentifier != own && $0.availability != .free && $0.title != inv.title }
                .map { $0.title ?? "" }
        }
        if DavStore.shared.hasCalendars {
            titles += await DavStore.shared.events(from: inv.start, to: inv.end)
                .filter { !$0.allDay && $0.uid != inv.uid && $0.title != inv.title && $0.start < inv.end && $0.end > inv.start }
                .map(\.title)
        }
        return titles
    }
}
