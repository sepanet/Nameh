import Foundation

/// JMAP (RFC 8620 / 8621) – used by Fastmail, Stalwart, Cyrus, Apache James…
/// The account secret is an API token sent as a Bearer token.
actor JMAPProvider: MailProvider {
    let account: AccountSnapshot
    private var apiURL: URL?
    private var accountID: String?
    private var mailboxCache: [RemoteMailbox] = []
    private static let using = ["urn:ietf:params:jmap:core", "urn:ietf:params:jmap:mail", "urn:ietf:params:jmap:submission"]

    init(account: AccountSnapshot) { self.account = account }

    private func token() throws -> String {
        guard let s = account.secret, !s.isEmpty else { throw MailError.missingCredentials }
        return s
    }

    private func session() async throws -> (URL, String) {
        if let apiURL, let accountID { return (apiURL, accountID) }
        guard let url = URL(string: account.jmapSessionURL) else {
            throw MailError.unsupported(String(localized: "Invalid JMAP session URL."))
        }
        let json = try await HTTP.json(try HTTP.request(url, bearer: try token()))
        guard let api = json.str("apiUrl").flatMap(URL.init(string:)),
              let aid = (json["primaryAccounts"] as? [String: Any])?["urn:ietf:params:jmap:mail"] as? String else {
            throw MailError.parse("Invalid JMAP session")
        }
        apiURL = api
        accountID = aid
        return (api, aid)
    }

    private func call(_ methodCalls: [[Any]]) async throws -> [[Any]] {
        let (api, _) = try await session()
        let req = try HTTP.request(api, method: "POST", bearer: try token(),
                                   json: ["using": Self.using, "methodCalls": methodCalls])
        let json = try await HTTP.json(req)
        let responses = json["methodResponses"] as? [[Any]] ?? []
        for r in responses where (r.first as? String) == "error" {
            let detail = (r.count > 1 ? r[1] as? [String: Any] : nil)?.str("type") ?? "unknown"
            throw MailError.server("JMAP error: \(detail)")
        }
        return responses
    }

    private func result(_ responses: [[Any]], _ tag: String) -> [String: Any] {
        responses.first { $0.count == 3 && ($0[2] as? String) == tag }?[1] as? [String: Any] ?? [:]
    }

    private static let isoParser = ISO8601DateFormatter()

    func mailboxes() async throws -> [RemoteMailbox] {
        let (_, aid) = try await session()
        let r = try await call([["Mailbox/get", ["accountId": aid, "ids": NSNull()], "m"]])
        mailboxCache = result(r, "m").arr("list").map { m in
            let role: MailboxRole = switch m.str("role") {
            case "inbox": .inbox
            case "sent": .sent
            case "drafts": .drafts
            case "trash": .trash
            case "junk": .junk
            case "archive": .archive
            case "all": .all
            case "flagged": .starred
            default: MailboxRole.guess(from: m.str("name") ?? "")
            }
            return RemoteMailbox(id: m.str("id") ?? "", name: m.str("name") ?? "", role: role,
                                 unread: m.int("unreadEmails") ?? 0, delimiter: "",
                                 roleFromServer: m.str("role") != nil)
        }
        return mailboxCache
    }

    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage] {
        try await query(["inMailbox": mailbox], limit: limit, position: offset, mailbox: mailbox)
    }

    func search(from address: String, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        try await query(["from": address], limit: limit, position: 0, mailbox: nil)
    }

    func search(_ q: RemoteSearch, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        let iso = ISO8601DateFormatter()
        var filter: [String: Any] = [:]
        if let after = q.after { filter["after"] = iso.string(from: after) }
        if let before = q.before { filter["before"] = iso.string(from: before) }
        if let from = q.from, !from.isEmpty { filter["from"] = from }
        if let text = q.text, !text.isEmpty { filter["text"] = text }
        return try await query(filter, limit: limit, position: 0, mailbox: nil)
    }

    private func query(_ filter: [String: Any], limit: Int, position: Int, mailbox: String?) async throws -> [RemoteMessage] {
        let (_, aid) = try await session()
        let r = try await call([
            ["Email/query", ["accountId": aid, "filter": filter, "position": position,
                             "sort": [["property": "receivedAt", "isAscending": false]], "limit": limit], "q"],
            ["Email/get", ["accountId": aid,
                           "#ids": ["resultOf": "q", "name": "Email/query", "path": "/ids"],
                           "properties": ["id", "from", "to", "cc", "subject", "receivedAt", "preview", "keywords", "messageId",
                                          "hasAttachment", "mailboxIds"]], "g"],
        ])
        return result(r, "g").arr("list").map { e in
            let boxes = (e["mailboxIds"] as? [String: Any])?.keys.sorted() ?? []
            let mailbox = mailbox ?? boxes.first ?? ""
            let from = e.arr("from").first
            let keywords = e["keywords"] as? [String: Any] ?? [:]
            return RemoteMessage(
                remoteID: e.str("id") ?? "", mailbox: mailbox,
                fromAddress: from?.str("email") ?? "", fromName: from?.str("name") ?? "",
                to: e.arr("to").compactMap { $0.str("email") },
                cc: e.arr("cc").compactMap { $0.str("email") },
                subject: e.str("subject") ?? "",
                date: e.str("receivedAt").flatMap(Self.isoParser.date(from:)) ?? .now,
                preview: e.str("preview") ?? "",
                isRead: keywords["$seen"] != nil,
                isFlagged: keywords["$flagged"] != nil,
                messageID: (e["messageId"] as? [String])?.first.map { "<\($0)>" },
                hasAttachments: e.bool("hasAttachment") ?? false,
                keywords: SystemKeywords.filter(Array(keywords.keys)))
        }
    }

    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody {
        let (_, aid) = try await session()
        let r = try await call([["Email/get", ["accountId": aid, "ids": [remoteID],
                                               "properties": ["bodyValues", "textBody", "htmlBody"],
                                               "fetchTextBodyValues": true, "fetchHTMLBodyValues": true], "b"]])
        guard let email = result(r, "b").arr("list").first else {
            throw MailError.parse(String(localized: "Message not found on server."))
        }
        let values = email["bodyValues"] as? [String: [String: Any]] ?? [:]
        func join(_ parts: [[String: Any]], type: String) -> String? {
            let texts = parts.filter { $0.str("type") == type }.compactMap { $0.str("partId") }.compactMap { values[$0]?.str("value") }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")
        }
        return MessageBody(plain: join(email.arr("textBody"), type: "text/plain"),
                           html: join(email.arr("htmlBody"), type: "text/html"))
    }

    func headerText(of remoteID: String, in mailbox: String) async throws -> String? {
        let (_, aid) = try await session()
        let r = try await call([["Email/get", ["accountId": aid, "ids": [remoteID], "properties": ["headers"]], "h"]])
        let lines = (result(r, "h").arr("list").first?.arr("headers") ?? []).compactMap { h -> String? in
            guard let name = h.str("name") else { return nil }
            return "\(name):\(h.str("value") ?? "")"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func update(_ id: String, _ patch: [String: Any]) async throws {
        let (_, aid) = try await session()
        let r = try await call([["Email/set", ["accountId": aid, "update": [id: patch]], "u"]])
        if let failed = result(r, "u").dict("notUpdated"), !failed.isEmpty {
            throw MailError.server("JMAP update failed")
        }
    }

    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws {
        var patch: [String: Any] = [:]
        if let read { patch["keywords/$seen"] = read ? true : NSNull() }
        if let flagged { patch["keywords/$flagged"] = flagged ? true : NSNull() }
        try await update(remoteID, patch)
    }

    func move(_ remoteID: String, from: String, to: String) async throws {
        try await update(remoteID, ["mailboxIds": [to: true]])
    }

    func setTag(_ remoteID: String, in mailbox: String, tag: MailTag, on: Bool, all: [String]) async throws {
        try await update(remoteID, ["keywords/\(tag.keyword.lowercased())": on ? true : NSNull()])
    }

    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws {
        if let trash, trash != mailbox {
            try await move(remoteID, from: mailbox, to: trash)
        } else {
            let (_, aid) = try await session()
            _ = try await call([["Email/set", ["accountId": aid, "destroy": [remoteID]], "d"]])
        }
    }

    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws {
        guard !message.hasFiles else {
            throw MailError.unsupported(String(localized: "Attachments and pictures are not supported for JMAP accounts yet."))
        }
        let (_, aid) = try await session()
        if mailboxCache.isEmpty { _ = try await mailboxes() }
        guard let drafts = mailboxCache.first(where: { $0.role == .drafts })?.id else {
            throw MailError.unsupported("No Drafts mailbox")
        }
        var email: [String: Any] = [
            "from": [["name": message.fromName, "email": message.from]],
            "to": message.to.map { ["email": $0] },
            "subject": message.subject,
            "keywords": ["$draft": true, "$seen": true],
            "mailboxIds": [drafts: true],
            "bodyValues": ["t": ["value": message.body], "h": ["value": message.html]],
            "textBody": [["partId": "t", "type": "text/plain"]],
            "htmlBody": [["partId": "h", "type": "text/html"]],
        ]
        if !message.cc.isEmpty { email["cc"] = message.cc.map { ["email": $0] } }
        let r = try await call([["Email/set", ["accountId": aid, "create": ["draft": email]], "c"]])
        if let failed = result(r, "c").dict("notCreated"), !failed.isEmpty { throw MailError.server("JMAP: could not save draft") }
    }

    func send(_ message: OutgoingMessage) async throws {
        guard !message.hasFiles else {
            throw MailError.unsupported(String(localized: "Attachments and pictures are not supported for JMAP accounts yet."))
        }
        let (_, aid) = try await session()
        if mailboxCache.isEmpty { _ = try await mailboxes() }
        guard let drafts = mailboxCache.first(where: { $0.role == .drafts })?.id else {
            throw MailError.unsupported("No Drafts mailbox")
        }
        let sent = mailboxCache.first { $0.role == .sent }?.id

        let identities = result(try await call([["Identity/get", ["accountId": aid], "i"]]), "i").arr("list")
        let identity = identities.first { $0.str("email")?.lowercased() == message.from.lowercased() } ?? identities.first
        guard let identityID = identity?.str("id") else { throw MailError.unsupported("No sending identity") }

        var email: [String: Any] = [
            "from": [["name": message.fromName, "email": message.from]],
            "to": message.to.map { ["email": $0] },
            "subject": message.subject,
            "keywords": ["$draft": true, "$seen": true],
            "mailboxIds": [drafts: true],
            "bodyValues": ["t": ["value": message.body], "h": ["value": message.html]],
            "textBody": [["partId": "t", "type": "text/plain"]],
            "htmlBody": [["partId": "h", "type": "text/html"]],
        ]
        if !message.cc.isEmpty { email["cc"] = message.cc.map { ["email": $0] } }
        if !message.bcc.isEmpty { email["bcc"] = message.bcc.map { ["email": $0] } }
        if let reply = message.inReplyTo {
            email["inReplyTo"] = [reply.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))]
        }
        var onSuccess: [String: Any] = ["mailboxIds/\(drafts)": NSNull(), "keywords/$draft": NSNull()]
        if let sent { onSuccess["mailboxIds/\(sent)"] = true }

        let r = try await call([
            ["Email/set", ["accountId": aid, "create": ["draft": email]], "c"],
            ["EmailSubmission/set", ["accountId": aid,
                                     "create": ["sub": ["emailId": "#draft", "identityId": identityID]],
                                     "onSuccessUpdateEmail": ["#sub": onSuccess]], "s"],
        ])
        if let failed = result(r, "c").dict("notCreated"), !failed.isEmpty { throw MailError.server("JMAP: could not create email") }
        if let failed = result(r, "s").dict("notCreated"), !failed.isEmpty { throw MailError.server("JMAP: could not submit email") }
    }
}
