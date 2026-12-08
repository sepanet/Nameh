import Foundation

actor POP3Client {
    private let connection: LineConnection
    private let security: ConnectionSecurity

    init(host: String, port: Int, security: ConnectionSecurity) {
        connection = LineConnection(host: host, port: port)
        self.security = security
    }

    func connect(username: String, password: String) async throws {
        await connection.open(implicitTLS: security == .ssl)
        try await expectOK()
        if security == .startTLS {
            try await command("STLS")
            await connection.upgradeToTLS()
        }
        try await command("USER \(username)")
        try await command("PASS \(password)")
    }

    func quit() async {
        _ = try? await command("QUIT")
        await connection.close()
    }

    @discardableResult
    func command(_ cmd: String) async throws -> String {
        try await connection.send(cmd + "\r\n")
        return try await expectOK()
    }

    @discardableResult
    private func expectOK() async throws -> String {
        let line = try await connection.readLine()
        guard line.hasPrefix("+OK") else { throw MailError.server(line) }
        return line
    }

    /// Multi-line response as raw bytes (keeps legacy 8-bit charsets intact), dot-unstuffed.
    func multiline(_ cmd: String) async throws -> Data {
        try await command(cmd)
        var out = Data()
        while true {
            var line = try await connection.readLineData()
            if line == Data([0x2E]) { break }
            if line.starts(with: [0x2E, 0x2E]) { line = Data(line.dropFirst()) }
            out.append(line)
            out.append(contentsOf: [0x0D, 0x0A])
        }
        return out
    }

    func uidl() async throws -> [(number: Int, uid: String)] {
        let text = String(decoding: try await multiline("UIDL"), as: UTF8.self)
        return text.components(separatedBy: "\r\n").compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let n = Int(parts[0]) else { return nil }
            return (n, String(parts[1]))
        }
    }

    func headers(_ number: Int) async throws -> Data { try await multiline("TOP \(number) 0") }
    func retrieve(_ number: Int) async throws -> Data { try await multiline("RETR \(number)") }
    func delete(_ number: Int) async throws { try await command("DELE \(number)") }
}

/// POP3 only knows a single inbox; read/flag state is kept locally.
actor POP3Provider: MailProvider {
    let account: AccountSnapshot
    init(account: AccountSnapshot) { self.account = account }

    private func withConnection<T>(_ body: (POP3Client) async throws -> T) async throws -> T {
        guard let secret = account.secret else { throw MailError.missingCredentials }
        let client = POP3Client(host: account.incomingHost, port: account.incomingPort, security: account.incomingSecurity)
        try await client.connect(username: account.username, password: secret)
        do {
            let result = try await body(client)
            await client.quit()
            return result
        } catch {
            await client.quit()
            throw error
        }
    }

    func mailboxes() async throws -> [RemoteMailbox] {
        [RemoteMailbox(id: "INBOX", name: "Inbox", role: .inbox)]
    }

    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage] {
        try await withConnection { c in
            var result: [RemoteMessage] = []
            for item in try await c.uidl().dropLast(offset).suffix(limit) {
                let h = MIME.parseHeaders(String(decoding: try await c.headers(item.number), as: UTF8.self))
                let from = MIME.parseAddresses(h["from"] ?? "").first
                result.append(RemoteMessage(
                    remoteID: item.uid, mailbox: mailbox,
                    fromAddress: from?.email ?? "", fromName: from?.name ?? "",
                    to: MIME.parseAddresses(h["to"] ?? "").map(\.email),
                    cc: MIME.parseAddresses(h["cc"] ?? "").map(\.email),
                    subject: MIME.decodeHeader(h["subject"] ?? ""),
                    date: MIME.parseDate(h["date"]) ?? .now,
                    isRead: false, isFlagged: false,
                    messageID: h["message-id"]))
            }
            return result.sorted { $0.date > $1.date }
        }
    }

    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody {
        try await withConnection { c in
            guard let n = try await c.uidl().first(where: { $0.uid == remoteID })?.number else {
                throw MailError.parse(String(localized: "Message not found on server."))
            }
            let raw = try await c.retrieve(n)
            var body = MessageBody(parsed: MIME.parse(raw))
            body.raw = raw
            return body
        }
    }

    /// Every message still on the server, as (UIDL, source), over one connection.
    func downloadAll(skipping skip: Set<String>, progress: @Sendable (Int, Int) async -> Void,
                     each: @Sendable (String, Data) async throws -> Void) async throws {
        try await withConnection { c in
            let list = try await c.uidl().filter { !skip.contains($0.uid) }
            for (i, item) in list.enumerated() {
                try Task.checkCancellation()
                try await each(item.uid, try await c.retrieve(item.number))
                await progress(i + 1, list.count)
            }
        }
    }

    func remoteIDs() async throws -> [String] {
        try await withConnection { c in try await c.uidl().map(\.uid) }
    }

    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws {}

    func move(_ remoteID: String, from: String, to: String) async throws {
        throw MailError.unsupported(String(localized: "POP3 does not support folders."))
    }

    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws {
        try await withConnection { c in
            if let n = try await c.uidl().first(where: { $0.uid == remoteID })?.number {
                try await c.delete(n)
            }
        }
    }

    func send(_ message: OutgoingMessage) async throws {
        guard let secret = account.secret else { throw MailError.missingCredentials }
        try await SMTPClient(host: account.outgoingHost, port: account.outgoingPort, security: account.outgoingSecurity)
            .send(raw: MIMEBuilder.build(message), from: message.from, recipients: message.allRecipients,
                  username: account.username, password: secret)
    }
}
