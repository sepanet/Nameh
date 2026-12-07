import Foundation

enum MailError: LocalizedError {
    case connectionClosed
    case server(String)
    case http(Int, String)
    case auth(String)
    case missingCredentials
    case unsupported(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .connectionClosed: String(localized: "The server closed the connection.")
        case .server(let m): m
        case .http(let code, let body): "HTTP \(code): \(body.prefix(300))"
        case .auth(let m): m
        case .missingCredentials: String(localized: "Missing password or sign-in. Edit the account in Settings.")
        case .unsupported(let m): m
        case .parse(let m): m
        }
    }
}

// MARK: - Line based TCP connection (IMAP, SMTP, POP3)

/// A buffered TCP connection with TLS and STARTTLS support, built on URLSessionStreamTask.
actor LineConnection {
    private let task: URLSessionStreamTask
    private var buffer = Data()
    private let timeout: TimeInterval = 60

    init(host: String, port: Int) {
        task = URLSession.shared.streamTask(withHostName: host, port: port)
    }

    func open(implicitTLS: Bool) {
        task.resume()
        if implicitTLS { task.startSecureConnection() }
    }

    func upgradeToTLS() {
        buffer.removeAll()
        task.startSecureConnection()
    }

    func close() {
        task.closeWrite()
        task.closeRead()
        task.cancel()
    }

    func send(_ string: String) async throws { try await send(Data(string.utf8)) }

    func send(_ data: Data) async throws {
        let task = self.task
        let timeout = self.timeout
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            task.write(data, timeout: timeout) { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }
    }

    private func fill() async throws {
        let task = self.task
        let timeout = self.timeout
        let (data, atEOF): (Data?, Bool) = try await withCheckedThrowingContinuation { cont in
            task.readData(ofMinLength: 1, maxLength: 128 * 1024, timeout: timeout) { data, eof, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: (data, eof)) }
            }
        }
        if let data, !data.isEmpty { buffer.append(data); return }
        if atEOF { throw MailError.connectionClosed }
    }

    /// Reads one CRLF-terminated line as raw bytes (without the CRLF).
    func readLineData() async throws -> Data {
        let crlf = Data([0x0D, 0x0A])
        while true {
            if let r = buffer.range(of: crlf) {
                let line = buffer.subdata(in: buffer.startIndex..<r.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<r.upperBound)
                return line
            }
            try await fill()
        }
    }

    func readLine() async throws -> String {
        String(decoding: try await readLineData(), as: UTF8.self)
    }

    func readBytes(_ count: Int) async throws -> Data {
        while buffer.count < count { try await fill() }
        let chunk = buffer.subdata(in: buffer.startIndex..<(buffer.startIndex + count))
        buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + count))
        return chunk
    }
}

// MARK: - Provider abstraction

enum MailboxRole: String, Codable, Sendable {
    case inbox, starred, drafts, sent, archive, all, junk, trash, other

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .starred: "star"
        case .drafts: "doc"
        case .sent: "paperplane"
        case .archive: "archivebox"
        case .all: "tray.full"
        case .junk: "xmark.bin"
        case .trash: "trash"
        case .other: "folder"
        }
    }

    var sortOrder: Int {
        switch self {
        case .inbox: 0
        case .starred: 1
        case .drafts: 2
        case .sent: 3
        case .archive: 4
        case .all: 5
        case .junk: 6
        case .trash: 7
        case .other: 8
        }
    }

    static func guess(from name: String) -> MailboxRole {
        let n = name.lowercased()
        if n == "inbox" { return .inbox }
        if n.contains("sent") || n.contains("ارسال") { return .sent }
        if n.contains("draft") || n.contains("پیش‌نویس") { return .drafts }
        if n.contains("trash") || n.contains("deleted") || n.contains("bin") || n.contains("حذف") { return .trash }
        if n.contains("junk") || n.contains("spam") { return .junk }
        if n.contains("archive") || n.contains("بایگانی") { return .archive }
        if n.contains("all mail") { return .all }
        return .other
    }
}

struct RemoteMailbox: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var role: MailboxRole
    var unread: Int = 0

    /// Last path component for hierarchical IMAP names like "[Gmail]/Sent Mail".
    var displayName: String {
        name.split(whereSeparator: { $0 == "/" || $0 == "." }).last.map(String.init) ?? name
    }
}

struct RemoteMessage: Sendable {
    var remoteID: String
    var mailbox: String
    var fromAddress: String
    var fromName: String
    var to: [String] = []
    var cc: [String] = []
    var subject: String
    var date: Date
    var preview: String = ""
    var isRead: Bool
    var isFlagged: Bool
    var messageID: String?
}

struct MailAttachment: Identifiable, Sendable {
    let id = UUID()
    var filename: String
    var mimeType: String
    var data: Data
    var fileURL: URL?
}

struct MessageBody: Sendable {
    var plain: String?
    var html: String?
    var attachments: [MailAttachment] = []

    init(plain: String?, html: String?, attachments: [MailAttachment] = []) {
        self.plain = plain
        self.html = html
        self.attachments = attachments
    }

    init(parsed: ParsedEmail) {
        plain = parsed.plain
        html = parsed.html
        attachments = parsed.attachments.map { MailAttachment(filename: $0.filename, mimeType: $0.mimeType, data: $0.data) }
    }
}

struct OutgoingMessage: Sendable {
    var from: String
    var fromName: String
    var to: [String]
    var cc: [String] = []
    var bcc: [String] = []
    var subject: String
    var body: String
    var inReplyTo: String?
    var references: String?

    var allRecipients: [String] { to + cc + bcc }
    /// HTML alternative with dir="auto" so Persian text renders right-to-left in every recipient's client.
    var html: String { MIMEBuilder.autoDirectionHTML(body) }
}

protocol MailProvider: Sendable {
    func mailboxes() async throws -> [RemoteMailbox]
    func messages(in mailbox: String, limit: Int) async throws -> [RemoteMessage]
    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody
    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws
    func move(_ remoteID: String, from: String, to: String) async throws
    /// Moves to `trash` when given (and different), otherwise deletes permanently.
    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws
    func send(_ message: OutgoingMessage) async throws
}

enum MailProviderFactory {
    static func make(_ account: AccountSnapshot) -> any MailProvider {
        switch account.kind {
        case .imap: IMAPProvider(account: account)
        case .pop3: POP3Provider(account: account)
        case .jmap: JMAPProvider(account: account)
        case .gmail: GmailProvider(account: account)
        case .microsoft: GraphProvider(account: account)
        }
    }
}
