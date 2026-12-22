import Foundation

// MARK: - IMAP client (RFC 3501 subset)

actor IMAPClient {
    struct Response {
        var text: String
        var literals: [Data]
    }

    private let connection: LineConnection
    private let security: ConnectionSecurity
    private var tagCounter = 0
    private(set) var selectedMailbox: String?

    init(host: String, port: Int, security: ConnectionSecurity) {
        connection = LineConnection(host: host, port: port)
        self.security = security
    }

    func connect(username: String, password: String) async throws {
        await connection.open(implicitTLS: security == .ssl)
        let greeting = try await connection.readLine()
        guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else { throw MailError.server(greeting) }
        if security == .startTLS {
            try await command("STARTTLS")
            await connection.upgradeToTLS()
        }
        try await command("LOGIN \(Self.quote(username)) \(Self.quote(password))")
    }

    func logout() async {
        _ = try? await command("LOGOUT")
        await connection.close()
    }

    /// Drops the connection at once (used to end IDLE when the app leaves the foreground).
    func disconnect() async {
        await connection.close()
    }

    /// IMAP IDLE (RFC 2177): waits until the selected mailbox changes or `seconds` pass. Returns true on a change.
    func idle(seconds: TimeInterval = 25 * 60) async throws -> Bool {
        tagCounter += 1
        let tag = "N\(tagCounter)"
        try await connection.send("\(tag) IDLE\r\n")
        let first = try await connection.readLine()
        guard first.hasPrefix("+") else { throw MailError.unsupported("IDLE") }
        await connection.setReadTimeout(seconds)
        var changed = false
        do {
            while !changed {
                let line = try await connection.readLine().uppercased()
                if line.hasPrefix("* ") && (line.hasSuffix(" EXISTS") || line.hasSuffix(" EXPUNGE") || line.contains(" FETCH ")) {
                    changed = true
                }
            }
        } catch let error as URLError where error.code == .timedOut {
            // No change within the period: renew IDLE, as servers drop idle connections after ~30 minutes.
        }
        await connection.setReadTimeout(30)
        try await connection.send("DONE\r\n")
        while true {
            let line = try await connection.readLine()
            if line.hasPrefix(tag + " ") { break }
        }
        return changed
    }

    @discardableResult
    func command(_ cmd: String) async throws -> [Response] {
        tagCounter += 1
        let tag = "N\(tagCounter)"
        try await connection.send("\(tag) \(cmd)\r\n")
        var responses: [Response] = []
        var current: Response?
        while true {
            let line = try await connection.readLine()
            if current == nil, line.hasPrefix(tag + " ") {
                let status = String(line.dropFirst(tag.count + 1))
                if status.uppercased().hasPrefix("OK") { return responses }
                throw MailError.server(status)
            }
            var response = current ?? Response(text: "", literals: [])
            if let size = Self.literalSize(line) {
                response.text += line + " "
                response.literals.append(try await connection.readBytes(size))
                current = response
                continue
            }
            response.text += line
            responses.append(response)
            current = nil
        }
    }

    // MARK: Mailboxes

    func listMailboxes() async throws -> [RemoteMailbox] {
        let responses = try await command("LIST \"\" \"*\"")
        var result: [RemoteMailbox] = []
        for r in responses where r.text.hasPrefix("* LIST") {
            guard let c = r.text.captures(#"^\* LIST \(([^)]*)\) (NIL|"(?:[^"\\]|\\.)*") (.*)$"#) else { continue }
            let flags = c[1].lowercased()
            if flags.contains("\\noselect") || flags.contains("\\nonexistent") { continue }
            let rawName: String
            if let literal = r.literals.first {
                rawName = String(decoding: literal, as: UTF8.self)
            } else {
                rawName = Self.unquote(c[3].trimmed)
            }
            let name = Self.decodeModifiedUTF7(rawName)
            let delimiterField = c[2].trimmed
            let delimiter: String? = delimiterField.uppercased() == "NIL" ? nil : Self.unquote(delimiterField)
            let words = Set(flags.split(separator: " ").map(String.init))
            var role: MailboxRole = .other
            var fromServer = true
            if rawName.uppercased() == "INBOX" { role = .inbox }
            else if words.contains("\\sent") { role = .sent }
            else if words.contains("\\drafts") { role = .drafts }
            else if words.contains("\\trash") { role = .trash }
            else if words.contains("\\junk") { role = .junk }
            else if words.contains("\\archive") { role = .archive }
            else if words.contains("\\all") { role = .all }
            else if words.contains("\\flagged") { role = .starred }
            else {
                fromServer = false
                let last = delimiter.flatMap { d in name.components(separatedBy: d).last(where: { !$0.isEmpty }) } ?? name
                role = MailboxRole.guess(from: last)
            }
            result.append(RemoteMailbox(id: rawName, name: name, role: role, delimiter: delimiter, roleFromServer: fromServer))
        }
        return result
    }

    @discardableResult
    func select(_ mailbox: String) async throws -> Int {
        let responses = try await command("SELECT \(Self.quote(mailbox))")
        selectedMailbox = mailbox
        var exists = 0
        for r in responses {
            if let c = r.text.captures(#"^\* (\d+) EXISTS"#), let n = Int(c[1]) { exists = n }
        }
        return exists
    }

    // MARK: Messages

    private static let headerFetch = "(UID FLAGS INTERNALDATE BODYSTRUCTURE BODY.PEEK[HEADER.FIELDS (FROM TO CC SUBJECT DATE MESSAGE-ID)])"

    func fetchRecent(mailbox: String, limit: Int, offset: Int = 0) async throws -> [RemoteMessage] {
        let exists = try await select(mailbox)
        let end = exists - offset
        guard end > 0 else { return [] }
        let start = max(1, end - limit + 1)
        return parseFetch(try await command("FETCH \(start):\(end) \(Self.headerFetch)"), mailbox: mailbox)
    }

    /// UIDs of messages from `address` in `mailbox` (newest last).
    func searchFrom(_ address: String, mailbox: String, limit: Int) async throws -> [RemoteMessage] {
        try await search(criteria: "FROM \(Self.quote(address))", mailbox: mailbox, limit: limit)
    }

    /// The newest `limit` messages matching an IMAP SEARCH criteria string.
    func search(criteria: String, mailbox: String, limit: Int) async throws -> [RemoteMessage] {
        _ = try await select(mailbox)
        let charset = criteria.unicodeScalars.contains { !$0.isASCII } ? "CHARSET UTF-8 " : ""
        let responses = try await command("UID SEARCH \(charset)\(criteria)")
        let uids = responses.flatMap { r -> [String] in
            guard let range = r.text.range(of: "* SEARCH") else { return [] }
            return r.text[range.upperBound...].split(separator: " ").map(String.init).filter { Int($0) != nil }
        }
        guard !uids.isEmpty else { return [] }
        let set = uids.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.suffix(limit).joined(separator: ",")
        return parseFetch(try await command("UID FETCH \(set) \(Self.headerFetch)"), mailbox: mailbox)
    }

    private func parseFetch(_ responses: [Response], mailbox: String) -> [RemoteMessage] {
        responses.compactMap { r -> RemoteMessage? in
            guard r.text.contains("FETCH"), let uid = r.text.captures(#"UID (\d+)"#)?[1] else { return nil }
            let flags = r.text.captures(#"FLAGS \(([^)]*)\)"#)?[1] ?? ""
            let headerText = r.literals.last.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let h = MIME.parseHeaders(headerText)
            var date = MIME.parseDate(h["date"])
            if date == nil, let internalDate = r.text.captures(#"INTERNALDATE "([^"]+)""#)?[1] {
                date = MIME.parseInternalDate(internalDate)
            }
            let from = MIME.parseAddresses(h["from"] ?? "").first
            let structure = r.text.lowercased()
            let attached = structure.contains("\"attachment\"")
                || (structure.contains("\"mixed\"") && (structure.contains("\"name\"") || structure.contains("\"filename\"")))
            return RemoteMessage(
                remoteID: uid, mailbox: mailbox,
                fromAddress: from?.email ?? "", fromName: from?.name ?? "",
                to: MIME.parseAddresses(h["to"] ?? "").map(\.email),
                cc: MIME.parseAddresses(h["cc"] ?? "").map(\.email),
                subject: MIME.decodeHeader(h["subject"] ?? ""),
                date: date ?? .now,
                isRead: flags.contains("\\Seen"),
                isFlagged: flags.contains("\\Flagged"),
                messageID: h["message-id"],
                hasAttachments: attached,
                keywords: SystemKeywords.filter(flags.split(separator: " ").map(String.init)))
        }
        .sorted { $0.date > $1.date }
    }

    func fetchRaw(uid: String, mailbox: String) async throws -> Data {
        if selectedMailbox != mailbox { try await select(mailbox) }
        let responses = try await command("UID FETCH \(uid) BODY.PEEK[]")
        guard let data = responses.first(where: { !$0.literals.isEmpty })?.literals.first else {
            throw MailError.parse(String(localized: "Message not found on server."))
        }
        return data
    }

    func store(uid: String, mailbox: String, flag: String, add: Bool) async throws {
        if selectedMailbox != mailbox { try await select(mailbox) }
        try await command("UID STORE \(uid) \(add ? "+" : "-")FLAGS.SILENT (\(flag))")
    }

    func move(uid: String, from: String, to: String) async throws {
        if selectedMailbox != from { try await select(from) }
        do {
            try await command("UID MOVE \(uid) \(Self.quote(to))")
        } catch {
            // Servers without RFC 6851
            try await command("UID COPY \(uid) \(Self.quote(to))")
            try await command("UID STORE \(uid) +FLAGS.SILENT (\\Deleted)")
            try await command("EXPUNGE")
        }
    }

    func expungeDelete(uid: String, mailbox: String) async throws {
        try await store(uid: uid, mailbox: mailbox, flag: "\\Deleted", add: true)
        try await command("EXPUNGE")
    }

    func create(_ mailbox: String) async throws {
        try await command("CREATE \(Self.quote(mailbox))")
        // Other mail programs show only subscribed folders.
        _ = try? await command("SUBSCRIBE \(Self.quote(mailbox))")
    }

    /// Saves a sent message into the Sent folder (most servers except Gmail don't do it for us).
    func append(_ data: Data, to mailbox: String, flags: String = "\\Seen") async throws {
        tagCounter += 1
        let tag = "N\(tagCounter)"
        try await connection.send("\(tag) APPEND \(Self.quote(mailbox)) (\(flags)) {\(data.count)}\r\n")
        // The server may report other things first (new mail in the open folder) before it asks for the text.
        while true {
            let line = try await connection.readLine()
            if line.hasPrefix("+") { break }
            guard line.hasPrefix("* ") else { throw MailError.server(line) }
        }
        try await connection.send(data)
        try await connection.send("\r\n")
        while true {
            let line = try await connection.readLine()
            if line.hasPrefix(tag + " ") {
                if line.dropFirst(tag.count + 1).uppercased().hasPrefix("OK") { return }
                throw MailError.server(line)
            }
        }
    }

    // MARK: Helpers

    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func unquote(_ s: String) -> String {
        guard s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2 else { return s }
        return String(s.dropFirst().dropLast())
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    static func literalSize(_ line: String) -> Int? {
        guard line.hasSuffix("}"), let open = line.lastIndex(of: "{") else { return nil }
        let inner = line[line.index(after: open)..<line.index(before: line.endIndex)]
        return Int(inner.trimmingCharacters(in: CharacterSet(charactersIn: "+")))
    }

    /// IMAP folder names are "modified UTF-7" (RFC 3501 §5.1.3) – needed for Persian folder names.
    static func decodeModifiedUTF7(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            guard c == "&", let end = s[i...].firstIndex(of: "-") else {
                out.append(c)
                i = s.index(after: i)
                continue
            }
            let chunk = s[s.index(after: i)..<end]
            if chunk.isEmpty {
                out.append("&")
            } else if let data = Data(base64Encoded: chunk.replacingOccurrences(of: ",", with: "/").padBase64),
                      let decoded = String(data: data, encoding: .utf16BigEndian) {
                out += decoded
            } else {
                out += s[i...end]
            }
            i = s.index(after: end)
        }
        return out
    }
}

// MARK: - IMAP provider

actor IMAPProvider: MailProvider {
    let account: AccountSnapshot
    private var client: IMAPClient?
    private var sentMailbox: String?
    /// One operation at a time: IMAP commands on one connection must not interleave. Before this, a sync,
    /// an opened e-mail and a search could mix their commands, fail, and each retry left a connection
    /// logged in on the server – until it answered "Too many simultaneous connections".
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Counts `close()` calls: an operation whose connection was closed under it does not reconnect.
    private var closings = 0

    init(account: AccountSnapshot) { self.account = account }

    private func enter() async {
        guard busy else { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func leave() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }

    private func session() async throws -> IMAPClient {
        if let client { return client }
        guard let secret = account.secret else { throw MailError.missingCredentials }
        let c = IMAPClient(host: account.incomingHost, port: account.incomingPort, security: account.incomingSecurity)
        let closingsBefore = closings
        do {
            try await c.connect(username: account.username, password: secret)
        } catch {
            await c.disconnect()
            throw error
        }
        // Closed while this connection was being opened: it must not stay logged in.
        if closings != closingsBefore {
            await c.disconnect()
            throw MailError.connectionClosed
        }
        client = c
        return c
    }

    /// Runs an operation, reconnecting once if the connection dropped (idle timeouts are common on mobile).
    private func withSession<T>(_ body: (IMAPClient) async throws -> T) async throws -> T {
        await enter()
        defer { leave() }
        let closingsBefore = closings
        do {
            return try await body(try await session())
        } catch MailError.server(let message) {
            throw MailError.server(message)
        } catch {
            // The old connection is closed before a new one is opened, so none stays logged in on the server.
            if let old = client {
                client = nil
                await old.disconnect()
            }
            if closings != closingsBefore { throw error }
            return try await body(try await session())
        }
    }

    /// Logs out at once (the app goes to the background, the account was changed or removed).
    func close() async {
        closings += 1
        guard let old = client else { return }
        client = nil
        await old.disconnect()
    }

    func mailboxes() async throws -> [RemoteMailbox] {
        let boxes = try await withSession { try await $0.listMailboxes() }
        // The same choice as in the folder list. A server with "Sent" and "Sent Messages" can name either one first,
        // and the copies went into a folder other than the one shown as Sent.
        sentMailbox = RemoteMailbox.organize(boxes).first { $0.role == .sent }?.id
        return boxes
    }

    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage] {
        try await withSession { try await $0.fetchRecent(mailbox: mailbox, limit: limit, offset: offset) }
    }

    func search(from address: String, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        var out: [RemoteMessage] = []
        for box in mailboxes {
            if let found = try? await withSession({ try await $0.searchFrom(address, mailbox: box.id, limit: limit) }) {
                out += found
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    func search(_ query: RemoteSearch, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        var out: [RemoteMessage] = []
        for box in mailboxes {
            if let found = try? await withSession({ try await $0.search(criteria: Self.criteria(query, text: true), mailbox: box.id, limit: limit) }) {
                out += found
            } else if !(query.text ?? "").isEmpty,
                      // Some servers refuse non-English search words: then only the dates and sender are asked.
                      let found = try? await withSession({ try await $0.search(criteria: Self.criteria(query, text: false), mailbox: box.id, limit: limit) }) {
                out += found
            }
        }
        return Array(out.sorted { $0.date > $1.date }.prefix(limit))
    }

    static func criteria(_ q: RemoteSearch, text: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "d-MMM-yyyy"
        var parts: [String] = []
        if let after = q.after { parts.append("SINCE \(f.string(from: after))") }
        // BEFORE compares whole days; one day later keeps messages from the day itself.
        if let before = q.before { parts.append("BEFORE \(f.string(from: before.addingTimeInterval(86_400)))") }
        if let from = q.from, !from.isEmpty { parts.append("FROM \(IMAPClient.quote(from))") }
        if text, let words = q.text, !words.isEmpty { parts.append("TEXT \(IMAPClient.quote(words))") }
        return parts.isEmpty ? "ALL" : parts.joined(separator: " ")
    }

    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody {
        let raw = try await withSession { try await $0.fetchRaw(uid: remoteID, mailbox: mailbox) }
        return MessageBody(parsed: MIME.parse(raw))
    }

    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws {
        try await withSession { c in
            if let read { try await c.store(uid: remoteID, mailbox: mailbox, flag: "\\Seen", add: read) }
            if let flagged { try await c.store(uid: remoteID, mailbox: mailbox, flag: "\\Flagged", add: flagged) }
        }
    }

    func move(_ remoteID: String, from: String, to: String) async throws {
        try await withSession { try await $0.move(uid: remoteID, from: from, to: to) }
    }

    func setTag(_ remoteID: String, in mailbox: String, tag: MailTag, on: Bool, all: [String]) async throws {
        try await withSession { try await $0.store(uid: remoteID, mailbox: mailbox, flag: tag.keyword, add: on) }
    }

    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws {
        if let trash, trash != mailbox {
            try await move(remoteID, from: mailbox, to: trash)
        } else {
            try await withSession { try await $0.expungeDelete(uid: remoteID, mailbox: mailbox) }
        }
    }

    func send(_ message: OutgoingMessage) async throws {
        guard let secret = account.secret else { throw MailError.missingCredentials }
        let raw = MIMEBuilder.build(message)
        try await SMTPClient(host: account.outgoingHost, port: account.outgoingPort, security: account.outgoingSecurity)
            .send(raw: raw, from: message.from, recipients: message.allRecipients,
                  username: account.username, password: secret)
        try await appendToSent(raw)
    }

    func saveSentCopy(_ message: OutgoingMessage) async throws {
        try await appendToSent(MIMEBuilder.build(message))
    }

    /// The copy in Sent, after the e-mail went out. Gmail and Outlook store sent mail themselves.
    /// When it fails the e-mail was still sent: `SentCopyError` says so, and only the copy is tried again.
    private func appendToSent(_ raw: Data) async throws {
        let host = account.incomingHost.lowercased()
        let storesItself = ["gmail.com", "googlemail.com", "office365.com", "outlook.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        guard !storesItself else { return }
        var lastError: Error?
        for round in 0..<2 {
            if round > 0 { try? await Task.sleep(for: .seconds(2)) }
            if sentMailbox == nil, let boxes = try? await mailboxes(), sentMailbox == nil {
                // No folder for sent mail yet: other mail programs make one with the first e-mail too.
                let inside = boxes.contains { $0.id.uppercased().hasPrefix("INBOX.") } && !boxes.contains { $0.role != .inbox && !$0.id.uppercased().hasPrefix("INBOX.") }
                try? await withSession { try await $0.create(inside ? "INBOX.Sent" : "Sent") }
                _ = try? await mailboxes()
            }
            guard let sent = sentMailbox else {
                lastError = MailError.unsupported(String(localized: "No Sent folder was found on the server."))
                continue
            }
            do {
                try await withSession { try await $0.append(raw, to: sent) }
                return
            } catch {
                lastError = error
            }
        }
        throw SentCopyError(reason: lastError?.localizedDescription ?? "")
    }

    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws {
        guard let drafts = draftsMailbox else {
            throw MailError.unsupported(String(localized: "No Drafts folder was found on the server."))
        }
        let raw = MIMEBuilder.build(message)
        try await withSession { try await $0.append(raw, to: drafts, flags: "\\Seen \\Draft") }
    }
}

// MARK: - SMTP (RFC 5321) with SSL or STARTTLS

struct SMTPClient {
    let host: String
    let port: Int
    let security: ConnectionSecurity

    func send(raw: Data, from: String, recipients: [String], username: String, password: String) async throws {
        let c = LineConnection(host: host, port: port)
        await c.open(implicitTLS: security == .ssl)
        do {
            try await expect(c, [220])
            try await c.send("EHLO nameh.app\r\n")
            try await expect(c, [250])
            if security == .startTLS {
                try await c.send("STARTTLS\r\n")
                try await expect(c, [220])
                await c.upgradeToTLS()
                try await c.send("EHLO nameh.app\r\n")
                try await expect(c, [250])
            }
            let token = Data("\u{0}\(username)\u{0}\(password)".utf8).base64EncodedString()
            try await c.send("AUTH PLAIN \(token)\r\n")
            try await expect(c, [235])
            try await c.send("MAIL FROM:<\(from)>\r\n")
            try await expect(c, [250])
            for r in recipients {
                try await c.send("RCPT TO:<\(r)>\r\n")
                try await expect(c, [250, 251])
            }
            try await c.send("DATA\r\n")
            try await expect(c, [354])
            let stuffed = String(decoding: raw, as: UTF8.self)
                .components(separatedBy: "\r\n")
                .map { $0.hasPrefix(".") ? "." + $0 : $0 }
                .joined(separator: "\r\n")
            try await c.send(stuffed + "\r\n.\r\n")
            try await expect(c, [250])
            try? await c.send("QUIT\r\n")
            await c.close()
        } catch {
            await c.close()
            throw error
        }
    }

    private func expect(_ c: LineConnection, _ codes: [Int]) async throws {
        while true {
            let line = try await c.readLine()
            let code = Int(line.prefix(3)) ?? 0
            if line.count > 3, line[line.index(line.startIndex, offsetBy: 3)] == "-" { continue }
            guard codes.contains(code) else { throw MailError.server(line) }
            return
        }
    }
}
