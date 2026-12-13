import Foundation

// MARK: - Gmail REST API

actor GmailProvider: MailProvider {
    let account: AccountSnapshot
    private let base = "https://gmail.googleapis.com/gmail/v1/users/me/"

    /// User label id → name, for tags.
    private var labelNames: [String: String] = [:]

    init(account: AccountSnapshot) { self.account = account }

    private func loadLabels() async throws {
        guard labelNames.isEmpty else { return }
        for label in try await call("labels").arr("labels") where label.str("type") == "user" {
            if let id = label.str("id"), let name = label.str("name") { labelNames[id] = name }
        }
    }

    /// Tags are Gmail labels with the tag's name; a missing label is created.
    func setTag(_ remoteID: String, in mailbox: String, tag: MailTag, on: Bool, all: [String]) async throws {
        try await loadLabels()
        var id = labelNames.first { $0.value.caseInsensitiveCompare(tag.name) == .orderedSame }?.key
        if id == nil, on {
            let created = try await call("labels", method: "POST",
                                         body: ["name": tag.name, "labelListVisibility": "labelShow", "messageListVisibility": "show"])
            id = created.str("id")
            if let id { labelNames[id] = tag.name }
        }
        guard let id else { return }
        try await modify(remoteID, add: on ? [id] : [], remove: on ? [] : [id])
    }

    private func call(_ path: String, method: String = "GET", query: [URLQueryItem] = [],
                      body: [String: Any]? = nil) async throws -> [String: Any] {
        let token = try await OAuthManager.shared.accessToken(for: account.id, provider: .google)
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty { comps.queryItems = query }
        return try await HTTP.json(try HTTP.request(comps.url!, method: method, bearer: token, json: body))
    }

    func mailboxes() async throws -> [RemoteMailbox] {
        try await call("labels").arr("labels").compactMap { label in
            guard let id = label.str("id"), let name = label.str("name") else { return nil }
            if id.hasPrefix("CATEGORY_") || ["UNREAD", "CHAT", "IMPORTANT"].contains(id) { return nil }
            let role: MailboxRole = switch id {
            case "INBOX": .inbox
            case "SENT": .sent
            case "DRAFT": .drafts
            case "TRASH": .trash
            case "SPAM": .junk
            case "STARRED": .starred
            default: .other
            }
            return RemoteMailbox(id: id, name: name, role: role, delimiter: "/", roleFromServer: role != .other)
        }
    }

    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage] {
        var query: [URLQueryItem] = [.init(name: "labelIds", value: mailbox), .init(name: "maxResults", value: String(limit))]
        if let before { query.append(.init(name: "q", value: "before:\(Int(before.timeIntervalSince1970))")) }
        return try await list(query, mailbox: mailbox)
    }

    func search(from address: String, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        try await list([.init(name: "q", value: "from:\(address)"), .init(name: "maxResults", value: String(limit))], mailbox: nil)
    }

    func search(_ q: RemoteSearch, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        var parts: [String] = []
        if let after = q.after { parts.append("after:\(Int(after.timeIntervalSince1970))") }
        if let before = q.before { parts.append("before:\(Int(before.timeIntervalSince1970))") }
        if let from = q.from, !from.isEmpty { parts.append("from:(\(from))") }
        if let text = q.text, !text.isEmpty { parts.append(text) }
        return try await list([.init(name: "q", value: parts.joined(separator: " ")), .init(name: "maxResults", value: String(limit))], mailbox: nil)
    }

    private func list(_ query: [URLQueryItem], mailbox: String?) async throws -> [RemoteMessage] {
        let list = try await call("messages", query: query)
        try? await loadLabels()
        let ids = list.arr("messages").compactMap { $0.str("id") }
        return try await withThrowingTaskGroup(of: RemoteMessage?.self) { group in
            for id in ids { group.addTask { try await self.metadata(id, mailbox: mailbox) } }
            var out: [RemoteMessage] = []
            for try await m in group { if let m { out.append(m) } }
            return out.sorted { $0.date > $1.date }
        }
    }

    private func metadata(_ id: String, mailbox fixedMailbox: String?) async throws -> RemoteMessage? {
        let wanted = ["From", "To", "Cc", "Subject", "Date", "Message-ID"]
        let query = [URLQueryItem(name: "format", value: "metadata")]
            + wanted.map { URLQueryItem(name: "metadataHeaders", value: $0) }
        let m = try await call("messages/\(id)", query: query)
        var h: [String: String] = [:]
        for header in m.dict("payload")?.arr("headers") ?? [] {
            if let n = header.str("name"), let v = header.str("value") { h[n.lowercased()] = v }
        }
        let labels = m["labelIds"] as? [String] ?? []
        let mailbox = fixedMailbox ?? (labels.contains("INBOX") ? "INBOX" : labels.contains("SENT") ? "SENT"
            : labels.first { !["UNREAD", "IMPORTANT", "STARRED"].contains($0) && !$0.hasPrefix("CATEGORY_") } ?? "")
        let payload = m.dict("payload")
        let attached = payload?.str("mimeType")?.lowercased() == "multipart/mixed"
            || (payload?.arr("parts") ?? []).contains { !($0.str("filename") ?? "").isEmpty }
        let from = MIME.parseAddresses(h["from"] ?? "").first
        let date = m.str("internalDate").flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        return RemoteMessage(
            remoteID: id, mailbox: mailbox,
            fromAddress: from?.email ?? "", fromName: from?.name ?? "",
            to: MIME.parseAddresses(h["to"] ?? "").map(\.email),
            cc: MIME.parseAddresses(h["cc"] ?? "").map(\.email),
            subject: MIME.decodeHeader(h["subject"] ?? ""),
            date: date ?? MIME.parseDate(h["date"]) ?? .now,
            preview: (m.str("snippet") ?? "").decodingHTMLEntities,
            isRead: !labels.contains("UNREAD"),
            isFlagged: labels.contains("STARRED"),
            messageID: h["message-id"],
            hasAttachments: attached,
            keywords: labels.compactMap { labelNames[$0] })
    }

    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody {
        let m = try await call("messages/\(remoteID)", query: [.init(name: "format", value: "raw")])
        guard let raw = m.str("raw").flatMap(Data.init(base64URLEncoded:)) else {
            throw MailError.parse(String(localized: "Message not found on server."))
        }
        return MessageBody(parsed: MIME.parse(raw))
    }

    private func modify(_ id: String, add: [String], remove: [String]) async throws {
        _ = try await call("messages/\(id)/modify", method: "POST",
                           body: ["addLabelIds": add, "removeLabelIds": remove])
    }

    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws {
        var add: [String] = [], remove: [String] = []
        if let read { read ? remove.append("UNREAD") : add.append("UNREAD") }
        if let flagged { flagged ? add.append("STARRED") : remove.append("STARRED") }
        try await modify(remoteID, add: add, remove: remove)
    }

    /// Gmail has labels, not folders. Moving to "" means "archive" (just remove the current label).
    func move(_ remoteID: String, from: String, to: String) async throws {
        try await modify(remoteID, add: to.isEmpty ? [] : [to], remove: from == to ? [] : [from])
    }

    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws {
        _ = try await call("messages/\(remoteID)/trash", method: "POST")
    }

    func send(_ message: OutgoingMessage) async throws {
        let raw = MIMEBuilder.build(message).base64URLEncodedString()
        _ = try await call("messages/send", method: "POST", body: ["raw": raw])
    }

    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws {
        let raw = MIMEBuilder.build(message).base64URLEncodedString()
        _ = try await call("drafts", method: "POST", body: ["message": ["raw": raw]])
    }
}

// MARK: - Microsoft Graph (Outlook.com, Microsoft 365, Exchange Online)

actor GraphProvider: MailProvider {
    let account: AccountSnapshot
    private let base = "https://graph.microsoft.com/v1.0/me/"
    private var wellKnown: [String: MailboxRole] = [:]

    init(account: AccountSnapshot) { self.account = account }

    private static func escape(_ id: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~=")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }

    private func call(_ path: String, method: String = "GET", query: [URLQueryItem] = [],
                      body: [String: Any]? = nil) async throws -> [String: Any] {
        let token = try await OAuthManager.shared.accessToken(for: account.id, provider: .microsoft)
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty { comps.queryItems = query }
        return try await HTTP.json(try HTTP.request(comps.url!, method: method, bearer: token, json: body))
    }

    func mailboxes() async throws -> [RemoteMailbox] {
        if wellKnown.isEmpty {
            let names: [(String, MailboxRole)] = [("inbox", .inbox), ("sentitems", .sent), ("drafts", .drafts),
                                                  ("deleteditems", .trash), ("junkemail", .junk), ("archive", .archive)]
            for (name, role) in names {
                if let id = try? await call("mailFolders/\(name)", query: [.init(name: "$select", value: "id")]).str("id") {
                    wellKnown[id] = role
                }
            }
        }
        let json = try await call("mailFolders", query: [.init(name: "$top", value: "100")])
        return json.arr("value").compactMap { f in
            guard let id = f.str("id"), let name = f.str("displayName") else { return nil }
            return RemoteMailbox(id: id, name: name, role: wellKnown[id] ?? MailboxRole.guess(from: name),
                                 unread: f.int("unreadItemCount") ?? 0, delimiter: "", roleFromServer: wellKnown[id] != nil)
        }
    }

    private static let listFields = "id,subject,from,toRecipients,ccRecipients,receivedDateTime,bodyPreview,isRead,flag,internetMessageId,hasAttachments,parentFolderId,categories"

    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage] {
        var query: [URLQueryItem] = [
            .init(name: "$top", value: String(limit)),
            .init(name: "$orderby", value: "receivedDateTime desc"),
            .init(name: "$select", value: Self.listFields),
        ]
        if let before {
            let f = ISO8601DateFormatter()
            query.append(.init(name: "$filter", value: "receivedDateTime lt \(f.string(from: before))"))
        }
        return Self.parse(try await call("mailFolders/\(Self.escape(mailbox))/messages", query: query), mailbox: mailbox)
    }

    func search(from address: String, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        let json = try await call("messages", query: [
            .init(name: "$search", value: "\"from:\(address)\""),
            .init(name: "$top", value: String(limit)),
            .init(name: "$select", value: Self.listFields),
        ])
        return Self.parse(json, mailbox: nil).sorted { $0.date > $1.date }
    }

    func search(_ q: RemoteSearch, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        let iso = ISO8601DateFormatter()
        var query: [URLQueryItem] = [.init(name: "$top", value: String(limit)), .init(name: "$select", value: Self.listFields)]
        let text = (q.text ?? "").replacingOccurrences(of: "\"", with: "")
        let from = (q.from ?? "").replacingOccurrences(of: "\"", with: "")
        if text.isEmpty && from.isEmpty {
            // Only dates: a filter, newest first.
            var filter: [String] = []
            if let after = q.after { filter.append("receivedDateTime ge \(iso.string(from: after))") }
            if let before = q.before { filter.append("receivedDateTime lt \(iso.string(from: before))") }
            if !filter.isEmpty { query.append(.init(name: "$filter", value: filter.joined(separator: " and "))) }
            query.append(.init(name: "$orderby", value: "receivedDateTime desc"))
        } else {
            // $search cannot be combined with $filter; the dates go into the search words (KQL).
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            var kql: [String] = []
            if !from.isEmpty { kql.append("from:\(from)") }
            if !text.isEmpty { kql.append(text) }
            if let after = q.after { kql.append("received>=\(day.string(from: after))") }
            if let before = q.before { kql.append("received<=\(day.string(from: before))") }
            query.append(.init(name: "$search", value: "\"\(kql.joined(separator: " AND "))\""))
        }
        return Self.parse(try await call("messages", query: query), mailbox: nil).sorted { $0.date > $1.date }
    }

    private static func parse(_ json: [String: Any], mailbox: String?) -> [RemoteMessage] {
        let iso = ISO8601DateFormatter()
        return json.arr("value").map { m in
            let from = m.dict("from")?.dict("emailAddress")
            return RemoteMessage(
                remoteID: m.str("id") ?? "", mailbox: mailbox ?? m.str("parentFolderId") ?? "",
                fromAddress: from?.str("address") ?? "", fromName: from?.str("name") ?? "",
                to: m.arr("toRecipients").compactMap { $0.dict("emailAddress")?.str("address") },
                cc: m.arr("ccRecipients").compactMap { $0.dict("emailAddress")?.str("address") },
                subject: m.str("subject") ?? "",
                date: m.str("receivedDateTime").flatMap(iso.date(from:)) ?? .now,
                preview: m.str("bodyPreview") ?? "",
                isRead: m.bool("isRead") ?? false,
                isFlagged: m.dict("flag")?.str("flagStatus") == "flagged",
                messageID: m.str("internetMessageId"),
                hasAttachments: m.bool("hasAttachments") ?? false,
                keywords: m["categories"] as? [String] ?? [])
        }
    }

    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody {
        // The whole message as MIME keeps everything the JSON leaves out: meeting invitations (.ics), attachments, signatures.
        if let token = try? await OAuthManager.shared.accessToken(for: account.id, provider: .microsoft),
           let url = URL(string: base + "messages/\(Self.escape(remoteID))/$value"),
           let req = try? HTTP.request(url, bearer: token),
           let raw = try? await HTTP.data(req), !raw.isEmpty {
            let parsed = MIME.parse(raw)
            if parsed.plain != nil || parsed.html != nil { return MessageBody(parsed: parsed) }
        }
        let m = try await call("messages/\(Self.escape(remoteID))", query: [.init(name: "$select", value: "body")])
        let body = m.dict("body")
        let content = body?.str("content") ?? ""
        return body?.str("contentType")?.lowercased() == "html"
            ? MessageBody(plain: nil, html: content)
            : MessageBody(plain: content, html: nil)
    }

    func headerText(of remoteID: String, in mailbox: String) async throws -> String? {
        let m = try await call("messages/\(Self.escape(remoteID))", query: [.init(name: "$select", value: "internetMessageHeaders")])
        let lines = m.arr("internetMessageHeaders").compactMap { h -> String? in
            guard let name = h.str("name") else { return nil }
            return "\(name): \(h.str("value") ?? "")"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws {
        var patch: [String: Any] = [:]
        if let read { patch["isRead"] = read }
        if let flagged { patch["flag"] = ["flagStatus": flagged ? "flagged" : "notFlagged"] }
        _ = try await call("messages/\(Self.escape(remoteID))", method: "PATCH", body: patch)
    }

    func move(_ remoteID: String, from: String, to: String) async throws {
        _ = try await call("messages/\(Self.escape(remoteID))/move", method: "POST", body: ["destinationId": to])
    }

    /// Tags are Outlook categories (by name); the whole list is replaced.
    func setTag(_ remoteID: String, in mailbox: String, tag: MailTag, on: Bool, all: [String]) async throws {
        _ = try await call("messages/\(Self.escape(remoteID))", method: "PATCH", body: ["categories": all])
    }

    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws {
        if wellKnown[mailbox] == .trash {
            _ = try await call("messages/\(Self.escape(remoteID))", method: "DELETE")
        } else {
            try await move(remoteID, from: mailbox, to: "deleteditems")
        }
    }

    private static func graphMessage(_ message: OutgoingMessage) -> [String: Any] {
        func recipients(_ list: [String]) -> [[String: Any]] { list.map { ["emailAddress": ["address": $0]] } }
        var m: [String: Any] = [
            "subject": message.subject,
            "body": ["contentType": "HTML", "content": message.html],
            "toRecipients": recipients(message.to),
            "ccRecipients": recipients(message.cc),
            "bccRecipients": recipients(message.bcc),
        ]
        let files = message.inlineImages + message.attachments
        if !files.isEmpty {
            m["attachments"] = files.map { f -> [String: Any] in
                var a: [String: Any] = ["@odata.type": "#microsoft.graph.fileAttachment", "name": f.filename,
                                        "contentType": f.mimeType, "contentBytes": f.data.base64EncodedString()]
                if let cid = f.contentID { a["isInline"] = true; a["contentId"] = cid }
                return a
            }
        }
        return m
    }

    func send(_ message: OutgoingMessage) async throws {
        if message.calendarReply != nil {
            // Answers to invitations need their text/calendar part: Graph accepts the whole message as MIME (base64).
            let token = try await OAuthManager.shared.accessToken(for: account.id, provider: .microsoft)
            var req = try HTTP.request(URL(string: base + "sendMail")!, method: "POST", bearer: token)
            req.setValue("text/plain", forHTTPHeaderField: "Content-Type")
            req.httpBody = MIMEBuilder.build(message).base64EncodedData()
            _ = try await HTTP.data(req)
            return
        }
        _ = try await call("sendMail", method: "POST", body: ["message": Self.graphMessage(message), "saveToSentItems": true])
    }

    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws {
        _ = try await call("messages", method: "POST", body: Self.graphMessage(message))
    }
}
