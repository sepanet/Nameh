import Foundation
import Observation

// MARK: - Accounts

/// A calendar (CalDAV) or address book (CardDAV) account. Stored in SettingsData; the password or token is in the Keychain.
struct DavAccount: Codable, Identifiable, Equatable, Hashable {
    /// Task lists are CalDAV calendars that hold to-dos (VTODO).
    enum Service: String, Codable { case calendar, contacts, tasks }

    enum Provider: String, Codable, CaseIterable, Identifiable {
        case google, yahoo, icloud, fruux, fastmail, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .google: "Google"
            case .yahoo: "Yahoo!"
            case .icloud: "iCloud"
            case .fruux: "Fruux"
            case .fastmail: "Fastmail"
            case .custom: "CalDAV / CardDAV"
            }
        }
        func server(_ service: Service) -> String {
            let service: Service = service == .tasks ? .calendar : service
            return switch (self, service) {
            case (.google, .calendar): "https://apidata.googleusercontent.com/caldav/v2/"
            case (.google, .contacts): "https://www.googleapis.com/.well-known/carddav"
            case (.yahoo, .calendar): "https://caldav.calendar.yahoo.com"
            case (.yahoo, .contacts): "https://carddav.address.yahoo.com"
            case (.icloud, .calendar): "https://caldav.icloud.com"
            case (.icloud, .contacts): "https://contacts.icloud.com"
            case (.fruux, _): "https://dav.fruux.com"
            case (.fastmail, .calendar): "https://caldav.fastmail.com"
            case (.fastmail, .contacts): "https://carddav.fastmail.com"
            case (.custom, _): ""
            case (_, .tasks): ""
            }
        }
        /// Where the user creates the app-specific password these services require.
        var passwordHelpURL: URL? {
            switch self {
            case .icloud: URL(string: "https://account.apple.com")
            case .yahoo: URL(string: "https://login.yahoo.com/account/security")
            case .fruux: URL(string: "https://fruux.com")
            case .fastmail: URL(string: "https://app.fastmail.com/settings/security/apps")
            default: nil
            }
        }
    }

    var id = UUID()
    var service: Service
    var provider: Provider
    var name: String
    var serverURL: String
    var username: String
    var collections: [DavCollection] = []
    var colorHex = "#2B8A3E"

    var secretKey: String { "dav.\(id.uuidString)" }
    var usesOAuth: Bool { provider == .google }
}

struct DavCollection: Codable, Identifiable, Equatable, Hashable {
    var url: String
    var name: String
    var colorHex: String?
    var enabled = true
    var id: String { url }
}

struct DavEvent: Identifiable, Hashable {
    var id: String
    var uid: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
    var notes: String?
    var href: String?
    var calendarName: String
    var colorHex: String
    var accountID: UUID
}

struct DavContact: Codable, Hashable {
    var name: String
    var emails: [String]
    var phones: [String]
    var organization: String
    /// The CardDAV account it came from (missing in lists saved before Nameh 15).
    var accountID: UUID? = nil
}

/// A to-do of a CalDAV task list.
struct DavTask: Identifiable, Hashable {
    var id: String { href }
    var href: String
    var uid: String
    var title: String
    var due: Date?
    var done: Bool
    var notes: String?
    var listName: String
    var listURL: String
    var colorHex: String
    var accountID: UUID
}

// MARK: - XML

/// Small DOM for WebDAV responses. Element names are local names (namespaces stripped).
final class XNode {
    let name: String
    var attributes: [String: String]
    var children: [XNode] = []
    var text = ""
    init(_ name: String, _ attributes: [String: String] = [:]) { self.name = name; self.attributes = attributes }

    func child(_ n: String) -> XNode? { children.first { $0.name == n } }
    func first(_ n: String) -> XNode? {
        for c in children {
            if c.name == n { return c }
            if let f = c.first(n) { return f }
        }
        return nil
    }
    func all(_ n: String) -> [XNode] { children.flatMap { ($0.name == n ? [$0] : []) + $0.all(n) } }
    var value: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func parse(_ data: Data) -> XNode? {
        let p = XMLParser(data: data)
        let d = Builder()
        p.shouldProcessNamespaces = true
        p.delegate = d
        return p.parse() ? d.root : d.root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XNode?
        var stack: [XNode] = []
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            let n = XNode(local, attributes)
            stack.last?.children.append(n)
            if root == nil { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            _ = stack.popLast()
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { stack.last?.text += String(decoding: CDATABlock, as: UTF8.self) }
    }
}

// MARK: - Client

/// Keeps method, body and credentials when a DAV server redirects (iCloud and Google do).
private final class RedirectKeeper: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var r = request
        if let original = task.originalRequest {
            r.httpMethod = original.httpMethod
            r.httpBody = original.httpBody
            for (k, v) in original.allHTTPHeaderFields ?? [:] { r.setValue(v, forHTTPHeaderField: k) }
        }
        completionHandler(r)
    }
}

struct DAVClient {
    struct Response { var href: String; var prop: XNode; var url: URL }

    let account: DavAccount
    /// Password for basic auth; nil means "read from the Keychain".
    var password: String?

    private func authorization() async throws -> String {
        if account.usesOAuth {
            return "Bearer " + (try await OAuthManager.shared.accessToken(key: account.secretKey, provider: .googleDAV))
        }
        guard let secret = password ?? Keychain.get(account.secretKey) else { throw MailError.missingCredentials }
        return "Basic " + Data("\(account.username):\(secret)".utf8).base64EncodedString()
    }

    func send(_ method: String, _ url: URL, depth: String? = nil, body: String? = nil,
              contentType: String = "application/xml; charset=utf-8", headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url, timeoutInterval: 40)
        req.httpMethod = method
        req.setValue(try await authorization(), forHTTPHeaderField: "Authorization")
        if let depth { req.setValue(depth, forHTTPHeaderField: "Depth") }
        if let body { req.httpBody = Data(body.utf8); req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req, delegate: RedirectKeeper())
        guard let http = response as? HTTPURLResponse else { throw MailError.server("No response") }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw MailError.auth(String(localized: "The server did not accept the user name or password. Many services need an app-specific password."))
        }
        if http.statusCode >= 400 {
            throw MailError.server("HTTP \(http.statusCode): \(HTTP.readableErrorBody(data))")
        }
        return (data, http)
    }

    /// PROPFIND/REPORT returning one entry per <response> with all successful properties merged.
    func multistatus(_ method: String, _ url: URL, depth: String, body: String) async throws -> [Response] {
        let (data, http) = try await send(method, url, depth: depth, body: body)
        let base = http.url ?? url
        guard let root = XNode.parse(data) else { return [] }
        return root.all("response").compactMap { r in
            guard let href = r.child("href")?.value else { return nil }
            let prop = XNode("prop")
            for ps in r.all("propstat") {
                let status = ps.child("status")?.value ?? "200"
                if status.contains(" 200") || status == "200", let p = ps.child("prop") { prop.children += p.children }
            }
            let resolved = URL(string: href.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(["%"])) ?? href, relativeTo: base)?.absoluteURL ?? base
            return Response(href: href, prop: prop, url: resolved)
        }
    }

    private static let header = #"<?xml version="1.0" encoding="utf-8"?>"#

    // MARK: Discovery

    func discover() async throws -> [DavCollection] {
        let isCal = account.service != .contacts
        let raw = account.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var base = URL(string: raw.contains("://") ? raw : "https://" + raw) else { throw MailError.server("URL") }
        if base.path.isEmpty || base.path == "/" {
            base = URL(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/.well-known/" + (isCal ? "caldav" : "carddav"))!
        }

        var principal: URL?
        var lastError: Error?
        for candidate in [base, URL(string: raw.contains("://") ? raw : "https://" + raw)!] {
            do {
                let r = try await multistatus("PROPFIND", candidate, depth: "0", body: Self.header +
                    #"<D:propfind xmlns:D="DAV:"><D:prop><D:current-user-principal/></D:prop></D:propfind>"#)
                if let first = r.first, let href = first.prop.first("current-user-principal")?.child("href")?.value {
                    principal = URL(string: href, relativeTo: first.url)?.absoluteURL
                    break
                }
            } catch { lastError = error }
        }

        var homes: [URL] = []
        if let principal {
            let homeProp = isCal ? #"<C:calendar-home-set/>"# : #"<C:addressbook-home-set/>"#
            let ns = isCal ? "urn:ietf:params:xml:ns:caldav" : "urn:ietf:params:xml:ns:carddav"
            let r = try await multistatus("PROPFIND", principal, depth: "0", body: Self.header +
                #"<D:propfind xmlns:D="DAV:" xmlns:C="\#(ns)"><D:prop>\#(homeProp)</D:prop></D:propfind>"#)
            for resp in r {
                let set = resp.prop.first(isCal ? "calendar-home-set" : "addressbook-home-set")
                for h in set?.all("href") ?? [] {
                    if let u = URL(string: h.value, relativeTo: resp.url)?.absoluteURL { homes.append(u) }
                }
            }
        }
        if homes.isEmpty { homes = [base] }

        var found: [DavCollection] = []
        for home in homes {
            guard let list = try? await multistatus("PROPFIND", home, depth: "1", body: Self.header + """
                <D:propfind xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:A="http://apple.com/ns/ical/">\
                <D:prop><D:resourcetype/><D:displayname/><A:calendar-color/><C:supported-calendar-component-set/></D:prop></D:propfind>
                """) else { continue }
            for r in list {
                guard let type = r.prop.child("resourcetype") else { continue }
                let match = isCal ? type.child("calendar") != nil : type.child("addressbook") != nil
                guard match else { continue }
                let wanted = account.service == .tasks ? "VTODO" : "VEVENT"
                if isCal, let comps = r.prop.child("supported-calendar-component-set"),
                   !comps.children.isEmpty, !comps.children.contains(where: { $0.attributes["name"] == wanted }) { continue }
                var color = r.prop.child("calendar-color")?.value
                if let c = color, c.count == 9 { color = String(c.prefix(7)) }
                let name = r.prop.child("displayname")?.value ?? ""
                found.append(DavCollection(url: r.url.absoluteString,
                                           name: name.isEmpty ? r.url.lastPathComponent : name, colorHex: color))
            }
        }

        // Google does not always answer discovery the standard way: fall back to the primary calendar / contacts.
        if found.isEmpty, account.provider == .google, !account.username.isEmpty {
            let user = account.username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? account.username
            found = [isCal
                ? DavCollection(url: "https://apidata.googleusercontent.com/caldav/v2/\(user)/events/", name: account.username)
                : DavCollection(url: "https://www.googleapis.com/carddav/v1/principals/\(user)/lists/default/", name: account.username)]
        }
        if found.isEmpty, let lastError, principal == nil { throw lastError }
        return found
    }

    // MARK: Events

    func events(in collection: DavCollection, from: Date, to: Date) async throws -> [DavEvent] {
        guard let url = URL(string: collection.url) else { return [] }
        let range = #"start="\#(ICS.utcStamp(from))" end="\#(ICS.utcStamp(to))""#
        func body(expand: Bool) -> String {
            Self.header + """
            <C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:prop><D:getetag/>\
            <C:calendar-data>\(expand ? "<C:expand \(range)/>" : "")</C:calendar-data></D:prop>\
            <C:filter><C:comp-filter name="VCALENDAR"><C:comp-filter name="VEVENT"><C:time-range \(range)/>\
            </C:comp-filter></C:comp-filter></C:filter></C:calendar-query>
            """
        }
        let responses: [Response]
        do { responses = try await multistatus("REPORT", url, depth: "1", body: body(expand: true)) }
        catch MailError.server { responses = try await multistatus("REPORT", url, depth: "1", body: body(expand: false)) }

        var result: [DavEvent] = []
        for r in responses {
            guard let ics = r.prop.child("calendar-data")?.text, !ics.isEmpty else { continue }
            for e in ICS.events(ics, from: from, to: to) {
                result.append(DavEvent(id: "\(r.url.absoluteString)|\(e.start.timeIntervalSince1970)", uid: e.uid, title: e.title,
                                       start: e.start, end: e.end, allDay: e.allDay, location: e.location, notes: e.notes,
                                       href: r.url.absoluteString, calendarName: collection.name,
                                       colorHex: collection.colorHex ?? account.colorHex, accountID: account.id))
            }
        }
        return result
    }

    func createEvent(in collection: DavCollection, title: String, start: Date, end: Date, allDay: Bool,
                     location: String?, notes: String?) async throws {
        let uid = UUID().uuidString
        guard let base = URL(string: collection.url.hasSuffix("/") ? collection.url : collection.url + "/") else { return }
        let ics = ICS.build(uid: uid, title: title, start: start, end: end, allDay: allDay, location: location, notes: notes)
        _ = try await send("PUT", base.appendingPathComponent("\(uid).ics"), body: ics,
                           contentType: "text/calendar; charset=utf-8", headers: ["If-None-Match": "*"])
    }

    /// Replaces an event that is not repeating (a repeating one is changed in its own calendar app, so its
    /// other dates and exceptions are not lost).
    func updateEvent(href: String, uid: String, title: String, start: Date, end: Date, allDay: Bool,
                     location: String?, notes: String?) async throws {
        guard let url = URL(string: href) else { return }
        let (old, _) = try await send("GET", url)
        if String(decoding: old, as: UTF8.self).contains("RRULE") {
            throw MailError.server(String(localized: "This event repeats. Change it in the app of its calendar, so its other dates are kept."))
        }
        let ics = ICS.build(uid: uid, title: title, start: start, end: end, allDay: allDay, location: location, notes: notes)
        _ = try await send("PUT", url, body: ics, contentType: "text/calendar; charset=utf-8")
    }

    func deleteEvent(href: String) async throws {
        guard let url = URL(string: href) else { return }
        _ = try await send("DELETE", url)
    }

    // MARK: Tasks

    func tasks(in collection: DavCollection) async throws -> [DavTask] {
        guard let url = URL(string: collection.url) else { return [] }
        let body = Self.header + """
            <C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:prop><D:getetag/><C:calendar-data/></D:prop>\
            <C:filter><C:comp-filter name="VCALENDAR"><C:comp-filter name="VTODO"/></C:comp-filter></C:filter></C:calendar-query>
            """
        var result: [DavTask] = []
        for r in try await multistatus("REPORT", url, depth: "1", body: body) {
            guard let ics = r.prop.child("calendar-data")?.text, let t = ICS.todos(ics).first, !t.cancelled else { continue }
            result.append(DavTask(href: r.url.absoluteString, uid: t.uid, title: t.title, due: t.due, done: t.done, notes: t.notes,
                                  listName: collection.name, listURL: collection.url, colorHex: collection.colorHex ?? account.colorHex,
                                  accountID: account.id))
        }
        return result
    }

    /// Ticks a to-do off (or on again). The newest copy is changed, so what was changed elsewhere stays.
    func setDone(_ task: DavTask, _ done: Bool) async throws {
        guard let url = URL(string: task.href) else { return }
        let (data, _) = try await send("GET", url)
        let ics = ICS.settingDone(String(decoding: data, as: UTF8.self), done: done)
        _ = try await send("PUT", url, body: ics, contentType: "text/calendar; charset=utf-8")
    }

    func createTask(in collection: DavCollection, title: String, due: Date?) async throws {
        let uid = UUID().uuidString
        guard let base = URL(string: collection.url.hasSuffix("/") ? collection.url : collection.url + "/") else { return }
        _ = try await send("PUT", base.appendingPathComponent("\(uid).ics"), body: ICS.buildTodo(uid: uid, title: title, due: due),
                           contentType: "text/calendar; charset=utf-8", headers: ["If-None-Match": "*"])
    }

    // MARK: Contacts

    func contacts(in collection: DavCollection) async throws -> [DavContact] {
        guard let url = URL(string: collection.url) else { return [] }
        var cards: [String] = []
        let query = Self.header + #"<C:addressbook-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:carddav"><D:prop><D:getetag/><C:address-data/></D:prop></C:addressbook-query>"#
        if let r = try? await multistatus("REPORT", url, depth: "1", body: query) {
            cards = r.compactMap { $0.prop.child("address-data")?.text }
        }
        if cards.isEmpty {
            // Some servers (Google) want the list first and then the cards by name.
            let list = try await multistatus("PROPFIND", url, depth: "1", body: Self.header +
                #"<D:propfind xmlns:D="DAV:"><D:prop><D:getetag/><D:resourcetype/></D:prop></D:propfind>"#)
            let hrefs = list.filter { $0.prop.child("resourcetype")?.children.isEmpty ?? true }.map(\.href)
            for chunk in stride(from: 0, to: hrefs.count, by: 80).map({ Array(hrefs[$0..<min($0 + 80, hrefs.count)]) }) {
                let items = chunk.map { "<D:href>\($0.xmlEscaped)</D:href>" }.joined()
                let r = try await multistatus("REPORT", url, depth: "1", body: Self.header +
                    #"<C:addressbook-multiget xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:carddav"><D:prop><D:getetag/><C:address-data/></D:prop>"# + items + "</C:addressbook-multiget>")
                cards += r.compactMap { $0.prop.child("address-data")?.text }
            }
        }
        return cards.flatMap(VCard.parse)
    }
}

private extension String {
    var xmlEscaped: String {
        replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - iCalendar

enum ICS {
    struct Event { var uid, title: String; var start, end: Date; var allDay: Bool; var location, notes: String? }

    private static let utc: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    static func utcStamp(_ d: Date) -> String { utc.string(from: d) }

    static func unfold(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
            .components(separatedBy: "\n")
    }

    /// "NAME;P1=a;P2=b:value" → (NAME, [P1: a, P2: b], value). A leading "group." is dropped.
    static func property(_ line: String) -> (String, [String: String], String)? {
        var inQuote = false
        var colon: String.Index?
        for i in line.indices {
            if line[i] == "\"" { inQuote.toggle() }
            if line[i] == ":" && !inQuote { colon = i; break }
        }
        guard let colon else { return nil }
        let head = line[..<colon].split(separator: ";").map(String.init)
        guard var name = head.first?.uppercased() else { return nil }
        if let dot = name.lastIndex(of: ".") { name = String(name[name.index(after: dot)...]) }
        var params: [String: String] = [:]
        for p in head.dropFirst() {
            let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        return (name, params, String(line[line.index(after: colon)...]))
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n")
    }

    /// Returns the date and whether it is a date without time.
    static func date(_ value: String, _ params: [String: String]) -> (Date, Bool)? {
        let v = value.trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if v.count == 8 || params["VALUE"] == "DATE" {
            f.timeZone = .current
            f.dateFormat = "yyyyMMdd"
            return f.date(from: String(v.prefix(8))).map { ($0, true) }
        }
        if v.hasSuffix("Z") {
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        } else {
            f.timeZone = params["TZID"].flatMap { TimeZone(identifier: $0) ?? windowsZone($0) } ?? .current
            f.dateFormat = "yyyyMMdd'T'HHmmss"
        }
        return f.date(from: v).map { ($0, false) }
    }

    private static func windowsZone(_ id: String) -> TimeZone? {
        let map = ["Iran Standard Time": "Asia/Tehran", "W. Europe Standard Time": "Europe/Berlin",
                   "Central European Standard Time": "Europe/Warsaw", "GMT Standard Time": "Europe/London",
                   "Pacific Standard Time": "America/Los_Angeles", "Eastern Standard Time": "America/New_York",
                   "Romance Standard Time": "Europe/Paris", "UTC": "UTC", "Coordinated Universal Time": "UTC",
                   "Central Europe Standard Time": "Europe/Budapest", "E. Europe Standard Time": "Europe/Chisinau",
                   "FLE Standard Time": "Europe/Kiev", "GTB Standard Time": "Europe/Bucharest",
                   "Turkey Standard Time": "Europe/Istanbul", "Russian Standard Time": "Europe/Moscow",
                   "Arabian Standard Time": "Asia/Dubai", "Arab Standard Time": "Asia/Riyadh",
                   "India Standard Time": "Asia/Kolkata", "China Standard Time": "Asia/Shanghai",
                   "Tokyo Standard Time": "Asia/Tokyo", "AUS Eastern Standard Time": "Australia/Sydney",
                   "Central Standard Time": "America/Chicago", "Mountain Standard Time": "America/Denver",
                   "Afghanistan Standard Time": "Asia/Kabul", "Pakistan Standard Time": "Asia/Karachi",
                   "W. Central Africa Standard Time": "Africa/Lagos", "Egypt Standard Time": "Africa/Cairo"]
        return map[id].flatMap(TimeZone.init(identifier:))
    }

    static func duration(_ s: String) -> TimeInterval? {
        var total: TimeInterval = 0, number = "", inTime = false, sign: Double = 1
        for ch in s {
            switch ch {
            case "-": sign = -1
            case "P", "+": break
            case "T": inTime = true
            case "0"..."9": number.append(ch)
            default:
                let n = Double(number) ?? 0
                number = ""
                switch ch {
                case "W": total += n * 604800
                case "D": total += n * 86400
                case "H": total += n * 3600
                case "M": total += inTime ? n * 60 : n * 2_592_000
                case "S": total += n
                default: return nil
                }
            }
        }
        return total * sign
    }

    /// Every event occurrence in [from, to]. Recurring events are expanded here when the server did not do it.
    static func events(_ text: String, from: Date, to: Date) -> [Event] {
        struct Raw { var props: [(String, [String: String], String)] = [] }
        var raws: [Raw] = []
        var current: Raw?
        var nested = 0
        for line in unfold(text) {
            let upper = line.uppercased()
            if upper == "BEGIN:VEVENT" { current = Raw(); nested = 0; continue }
            if upper == "END:VEVENT" { if let c = current { raws.append(c) }; current = nil; continue }
            guard current != nil else { continue }
            if upper.hasPrefix("BEGIN:") { nested += 1; continue }
            if upper.hasPrefix("END:") { nested -= 1; continue }
            if nested == 0, let p = property(line) { current?.props.append(p) }
        }

        var overrides: [String: Set<Date>] = [:]
        var out: [Event] = []
        var masters: [(Event, [String: String], TimeInterval, [Date], String)] = []
        for raw in raws {
            func get(_ n: String) -> (String, [String: String], String)? { raw.props.first { $0.0 == n } }
            guard let ds = get("DTSTART"), case let (start, allDay)? = date(ds.2, ds.1) else { continue }
            var end = start.addingTimeInterval(allDay ? 86400 : 3600)
            if let de = get("DTEND"), case let (e, _)? = date(de.2, de.1) { end = e }
            else if let du = get("DURATION"), let d = duration(du.2) { end = start.addingTimeInterval(d) }
            let uid = get("UID")?.2 ?? UUID().uuidString
            let event = Event(uid: uid, title: unescape(get("SUMMARY")?.2 ?? ""), start: start, end: max(end, start), allDay: allDay,
                              location: get("LOCATION").map { unescape($0.2) }, notes: get("DESCRIPTION").map { unescape($0.2) })
            if let rid = get("RECURRENCE-ID"), case let (d, _)? = date(rid.2, rid.1) {
                overrides[uid, default: []].insert(d)
            }
            if let rule = get("RRULE"), get("RECURRENCE-ID") == nil {
                var params: [String: String] = [:]
                for part in rule.2.split(separator: ";") {
                    let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
                    if kv.count == 2 { params[kv[0].uppercased()] = kv[1] }
                }
                let ex = raw.props.filter { $0.0 == "EXDATE" }.flatMap { p in
                    p.2.split(separator: ",").compactMap { date(String($0), p.1)?.0 }
                }
                masters.append((event, params, end.timeIntervalSince(start), ex, uid))
            } else if event.end >= from && event.start <= to {
                out.append(event)
            }
        }

        let cal = Calendar.current
        for (event, rule, length, exdates, uid) in masters {
            let interval = max(Int(rule["INTERVAL"] ?? "1") ?? 1, 1)
            let count = rule["COUNT"].flatMap(Int.init)
            let until = rule["UNTIL"].flatMap { date($0, [:])?.0 }
            let days = (rule["BYDAY"] ?? "").split(separator: ",").compactMap { code -> Int? in
                ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7][String(code.suffix(2))]
            }
            let unit: Calendar.Component
            switch rule["FREQ"] {
            case "DAILY": unit = .day
            case "WEEKLY": unit = .weekOfYear
            case "MONTHLY": unit = .month
            case "YEARLY": unit = .year
            default: continue
            }
            let skip = Set(exdates).union(overrides[uid] ?? [])
            var produced = 0
            var step = 0
            outer: while step < 2000 {
                guard let periodStart = cal.date(byAdding: unit, value: step * interval, to: event.start) else { break }
                var starts = [periodStart]
                if unit == .weekOfYear, !days.isEmpty {
                    let weekStart = cal.date(byAdding: .day, value: -(cal.component(.weekday, from: periodStart) - 1), to: periodStart)!
                    starts = days.sorted().compactMap { cal.date(byAdding: .day, value: $0 - 1, to: weekStart) }
                        .filter { $0 >= event.start }
                }
                for s in starts {
                    if let until, s > until { break outer }
                    if let count, produced >= count { break outer }
                    if s > to { break outer }
                    produced += 1
                    if skip.contains(s) { continue }
                    if s.addingTimeInterval(length) >= from {
                        var e = event
                        e.start = s
                        e.end = s.addingTimeInterval(length)
                        out.append(e)
                    }
                }
                step += 1
            }
        }
        return out
    }

    static func build(uid: String, title: String, start: Date, end: Date, allDay: Bool, location: String?, notes: String?) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyyMMdd"
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Nameh//iOS//EN", "BEGIN:VEVENT",
                     "UID:\(uid)", "DTSTAMP:\(utcStamp(.now))"]
        if allDay {
            lines += ["DTSTART;VALUE=DATE:\(day.string(from: start))",
                      "DTEND;VALUE=DATE:\(day.string(from: max(end, start.addingTimeInterval(86400))))"]
        } else {
            lines += ["DTSTART:\(utcStamp(start))", "DTEND:\(utcStamp(max(end, start)))"]
        }
        lines.append("SUMMARY:\(escape(title))")
        if let location, !location.isEmpty { lines.append("LOCATION:\(escape(location))") }
        if let notes, !notes.isEmpty { lines.append("DESCRIPTION:\(escape(notes))") }
        lines += ["END:VEVENT", "END:VCALENDAR"]
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    struct Todo { var uid, title: String; var due: Date?; var done, cancelled: Bool; var notes: String? }

    /// The to-dos (VTODO) of a calendar file.
    static func todos(_ text: String) -> [Todo] {
        var out: [Todo] = []
        var props: [(String, [String: String], String)]?
        for line in unfold(text) {
            if line.uppercased() == "BEGIN:VTODO" { props = []; continue }
            if line.uppercased() == "END:VTODO" {
                if let p = props {
                    func get(_ n: String) -> (String, [String: String], String)? { p.first { $0.0 == n } }
                    let status = get("STATUS")?.2.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
                    var due: Date?
                    if let d = get("DUE"), case let (when, _)? = date(d.2, d.1) { due = when }
                    out.append(Todo(uid: get("UID")?.2 ?? UUID().uuidString,
                                    title: unescape(get("SUMMARY")?.2 ?? "").trimmingCharacters(in: .whitespaces),
                                    due: due, done: status == "COMPLETED" || get("COMPLETED") != nil,
                                    cancelled: status == "CANCELLED", notes: get("DESCRIPTION").map { unescape($0.2) }))
                }
                props = nil
                continue
            }
            if props != nil, let p = property(line) { props?.append(p) }
        }
        return out
    }

    /// The same calendar file with its to-do marked done or not done.
    static func settingDone(_ ics: String, done: Bool) -> String {
        var out: [String] = []
        var inTodo = false
        for line in unfold(ics) where !line.isEmpty {
            let upper = line.uppercased()
            if upper == "BEGIN:VTODO" { inTodo = true }
            if upper == "END:VTODO" {
                if done { out += ["STATUS:COMPLETED", "COMPLETED:\(utcStamp(.now))", "PERCENT-COMPLETE:100"] }
                else { out.append("STATUS:NEEDS-ACTION") }
                out.append("LAST-MODIFIED:\(utcStamp(.now))")
                inTodo = false
            }
            if inTodo, let name = property(line)?.0, ["STATUS", "COMPLETED", "PERCENT-COMPLETE", "LAST-MODIFIED"].contains(name) { continue }
            out.append(line)
        }
        return out.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    static func buildTodo(uid: String, title: String, due: Date?) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Nameh//iOS//EN", "BEGIN:VTODO",
                     "UID:\(uid)", "DTSTAMP:\(utcStamp(.now))", "SUMMARY:\(escape(title))", "STATUS:NEEDS-ACTION"]
        if let due { lines.append("DUE:\(utcStamp(due))") }
        lines += ["END:VTODO", "END:VCALENDAR"]
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    /// Lines longer than 75 bytes are continued on the next line after a space.
    static func fold(_ line: String) -> String {
        var out = "", count = 0
        for ch in line {
            let n = String(ch).utf8.count
            if count + n > 74 { out += "\r\n "; count = 1 }
            out.append(ch)
            count += n
        }
        return out
    }
}

// MARK: - vCard

enum VCard {
    static func parse(_ text: String) -> [DavContact] {
        var result: [DavContact] = []
        var current: DavContact?
        var structured = ""
        for line in ICS.unfold(text) {
            let upper = line.uppercased()
            if upper == "BEGIN:VCARD" { current = DavContact(name: "", emails: [], phones: [], organization: ""); structured = ""; continue }
            if upper == "END:VCARD" {
                if var c = current {
                    if c.name.isEmpty { c.name = structured }
                    if !c.emails.isEmpty || !c.phones.isEmpty { result.append(c) }
                }
                current = nil
                continue
            }
            guard current != nil, case let (name, _, value)? = ICS.property(line) else { continue }
            switch name {
            case "FN": current?.name = ICS.unescape(value).trimmingCharacters(in: .whitespaces)
            case "N":
                let parts = value.split(separator: ";", omittingEmptySubsequences: false).map { ICS.unescape(String($0)) }
                structured = [parts.count > 1 ? parts[1] : "", parts.first ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            case "EMAIL": current?.emails.append(value.trimmingCharacters(in: .whitespaces))
            case "TEL": current?.phones.append(value.trimmingCharacters(in: .whitespaces))
            case "ORG": current?.organization = ICS.unescape(value.replacingOccurrences(of: ";", with: " ")).trimmingCharacters(in: .whitespaces)
            default: break
            }
        }
        return result
    }
}

// MARK: - Store

/// Events and contacts from CalDAV/CardDAV accounts added in Nameh (next to the iOS accounts read through EventKit).
@MainActor @Observable
final class DavStore {
    static let shared = DavStore()

    private(set) var contacts: [DavContact] = []
    var errors: [UUID: String] = [:]
    private var cache: [String: (Date, [DavEvent])] = [:]

    private var contactsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("dav-contacts.json")
    }

    init() {
        if let data = try? Data(contentsOf: contactsURL), let list = try? JSONDecoder().decode([DavContact].self, from: data) {
            contacts = list
        }
    }

    var accounts: [DavAccount] { SettingsStore.shared.data.davAccounts }
    var calendarAccounts: [DavAccount] { accounts.filter { $0.service == .calendar } }
    var taskAccounts: [DavAccount] { accounts.filter { $0.service == .tasks } }

    /// To-dos of the CalDAV task lists (they stay on the server; ticking one off changes it there).
    private(set) var tasks: [DavTask] = []
    private var tasksLoadedAt: Date?

    /// Lists new to-dos can be added to, as (account, list).
    var taskLists: [(DavAccount, DavCollection)] {
        taskAccounts.flatMap { a in a.collections.filter(\.enabled).map { (a, $0) } }
    }
    var hasCalendars: Bool { calendarAccounts.contains { $0.collections.contains(where: \.enabled) } }

    func add(_ account: DavAccount) {
        SettingsStore.shared.data.davAccounts.removeAll { $0.id == account.id }
        SettingsStore.shared.data.davAccounts.append(account)
        invalidate()
        if account.service == .contacts { Task { await refreshContacts() } }
        if account.service == .tasks { Task { await refreshTasks(force: true) } }
    }

    func remove(_ account: DavAccount) {
        SettingsStore.shared.data.davAccounts.removeAll { $0.id == account.id }
        Keychain.delete(account.secretKey)
        invalidate()
        if account.service == .contacts { Task { await refreshContacts() } }
        if account.service == .tasks { tasks.removeAll { $0.accountID == account.id } }
    }

    func update(_ account: DavAccount) {
        guard let i = SettingsStore.shared.data.davAccounts.firstIndex(where: { $0.id == account.id }) else { return }
        SettingsStore.shared.data.davAccounts[i] = account
        invalidate()
    }

    func invalidate() { cache = [:] }

    /// Events of every enabled CalDAV calendar between the two dates (cached for five minutes).
    func events(from: Date, to: Date) async -> [DavEvent] {
        let key = "\(from.timeIntervalSince1970)-\(to.timeIntervalSince1970)"
        if case let (time, list)? = cache[key], Date.now.timeIntervalSince(time) < 300 { return list }
        var all: [DavEvent] = []
        await withTaskGroup(of: (UUID, [DavEvent], String?).self) { group in
            for account in calendarAccounts {
                for c in account.collections where c.enabled {
                    group.addTask {
                        do { return (account.id, try await DAVClient(account: account).events(in: c, from: from, to: to), nil) }
                        catch { return (account.id, [], error.localizedDescription) }
                    }
                }
            }
            for await (id, list, error) in group {
                all += list
                errors[id] = error
            }
        }
        all.sort { $0.start < $1.start }
        cache[key] = (.now, all)
        return all
    }

    /// Calendars events can be added to, as (account, calendar).
    var writableCalendars: [(DavAccount, DavCollection)] {
        calendarAccounts.flatMap { a in a.collections.filter(\.enabled).map { (a, $0) } }
    }

    func createEvent(account: DavAccount, collection: DavCollection, title: String, start: Date, end: Date,
                     allDay: Bool, location: String?, notes: String?) async throws {
        try await DAVClient(account: account).createEvent(in: collection, title: title, start: start, end: end,
                                                          allDay: allDay, location: location, notes: notes)
        invalidate()
    }

    func updateEvent(_ event: DavEvent, title: String, start: Date, end: Date, allDay: Bool,
                     location: String?, notes: String?) async throws {
        guard let href = event.href, let account = accounts.first(where: { $0.id == event.accountID }) else { return }
        try await DAVClient(account: account).updateEvent(href: href, uid: event.uid, title: title, start: start, end: end,
                                                          allDay: allDay, location: location, notes: notes)
        invalidate()
    }

    func deleteEvent(_ event: DavEvent) async throws {
        guard let href = event.href, let account = accounts.first(where: { $0.id == event.accountID }) else { return }
        try await DAVClient(account: account).deleteEvent(href: href)
        invalidate()
    }

    func refreshContacts() async {
        var all: [DavContact] = []
        for account in accounts where account.service == .contacts {
            for c in account.collections where c.enabled {
                do {
                    all += try await DAVClient(account: account).contacts(in: c).map { var x = $0; x.accountID = account.id; return x }
                    errors[account.id] = nil
                }
                catch { errors[account.id] = error.localizedDescription }
            }
        }
        contacts = all
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: contactsURL, options: .atomic) }
    }

    /// Loads the to-dos of every task list (at most every two minutes unless forced).
    func refreshTasks(force: Bool = false) async {
        if !force, let tasksLoadedAt, Date.now.timeIntervalSince(tasksLoadedAt) < 120 { return }
        tasksLoadedAt = .now
        var all: [DavTask] = []
        for account in taskAccounts {
            for c in account.collections where c.enabled {
                do { all += try await DAVClient(account: account).tasks(in: c); errors[account.id] = nil }
                catch { errors[account.id] = error.localizedDescription }
            }
        }
        tasks = all.sorted { a, b in
            if a.done != b.done { return !a.done }
            return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        }
    }

    func setDone(_ task: DavTask, _ done: Bool) async {
        guard let account = accounts.first(where: { $0.id == task.accountID }) else { return }
        if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i].done = done }
        do {
            try await DAVClient(account: account).setDone(task, done)
        } catch {
            errors[account.id] = error.localizedDescription
            if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i].done = !done }
        }
    }

    func addTask(_ title: String, due: Date?, to list: (DavAccount, DavCollection)) async throws {
        try await DAVClient(account: list.0).createTask(in: list.1, title: title, due: due)
        await refreshTasks(force: true)
    }
}

// MARK: - One-step setup

/// Calendars, address books and task lists of a mail server with the same address and password, as desktop mail
/// programs find them (SOGo, Nextcloud, mailcow, Kerio, Zimbra, Fastmail …).
enum DavAutoSetup {
    struct Wanted: Equatable {
        var calendars = true
        var contacts = true
        var tasks = true
    }

    /// Where CalDAV and CardDAV usually live for a mail domain and its mail server.
    static func candidates(_ service: DavAccount.Service, known: String?, email: String, mailHost: String) -> [String] {
        let domain = email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        var hosts = [domain, mailHost.lowercased(), "mail.\(domain)", "dav.\(domain)"]
        for prefix in ["imap.", "pop.", "pop3.", "mail.", "smtp."] where mailHost.lowercased().hasPrefix(prefix) {
            hosts.append(String(mailHost.lowercased().dropFirst(prefix.count)))
        }
        let wellKnown = service == .contacts ? "carddav" : "caldav"
        var list: [String] = []
        if let known, !known.isEmpty { list.append(known) }
        for h in hosts where !h.isEmpty && h.contains(".") {
            list.append("https://\(h)/.well-known/\(wellKnown)")
            list.append("https://\(h)/SOGo/dav/")
            list.append("https://\(h)/remote.php/dav/")
        }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// The first candidate (in order) that has collections of this kind, tried all at once.
    static func find(_ service: DavAccount.Service, candidates: [String], username: String, password: String,
                     provider: DavAccount.Provider, name: String, colorHex: String) async -> DavAccount? {
        await withTaskGroup(of: (Int, DavAccount?).self) { group in
            for (i, url) in candidates.enumerated() {
                group.addTask {
                    var dav = DavAccount(service: service, provider: provider, name: name, serverURL: url, username: username, colorHex: colorHex)
                    guard let found = try? await DAVClient(account: dav, password: password).discover(), !found.isEmpty else { return (i, nil) }
                    dav.collections = found
                    return (i, dav)
                }
            }
            var results: [Int: DavAccount] = [:]
            for await (i, dav) in group { if let dav { results[i] = dav } }
            return results.keys.min().flatMap { results[$0] }
        }
    }

    /// Adds what is wanted and found; returns what was added (for a short note to the user).
    @MainActor
    static func setUp(_ wanted: Wanted, email: String, username: String, password: String, mailHost: String,
                      provider: DavAccount.Provider?, caldav: String?, carddav: String?, colorHex: String) async -> [DavAccount.Service] {
        let provider = provider ?? .custom
        var jobs: [(DavAccount.Service, [String])] = []
        if wanted.calendars { jobs.append((.calendar, candidates(.calendar, known: caldav, email: email, mailHost: mailHost))) }
        if wanted.contacts { jobs.append((.contacts, candidates(.contacts, known: carddav, email: email, mailHost: mailHost))) }
        if wanted.tasks { jobs.append((.tasks, candidates(.tasks, known: caldav, email: email, mailHost: mailHost))) }
        var added: [DavAccount.Service] = []
        for (service, list) in jobs {
            // Already there (added before): nothing to do.
            if DavStore.shared.accounts.contains(where: { $0.service == service && $0.username.lowercased() == username.lowercased() }) { continue }
            guard let dav = await find(service, candidates: list, username: username, password: password,
                                       provider: provider, name: email, colorHex: colorHex) else { continue }
            Keychain.set(password, for: dav.secretKey)
            DavStore.shared.add(dav)
            added.append(service)
        }
        return added
    }
}
