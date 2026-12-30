import Foundation

/// The server took the e-mail, but keeping a copy of it in the Sent folder did not work.
/// The e-mail itself went out: it must never be sent again because of this, only the copy is tried again.
struct SentCopyError: LocalizedError {
    let reason: String
    var errorDescription: String? {
        String(app: "Sent, but the copy in Sent could not be saved: \(reason)")
    }
}

extension MailError {
    /// The server did not take the password or sign-in, or none is stored on this device.
    static func isSignIn(_ error: Error) -> Bool {
        if let e = error as? MailError {
            switch e {
            case .missingCredentials, .auth: return true
            case .http(let code, let text): return code == 401 || looksLikeSignIn(text)
            case .server(let text): return looksLikeSignIn(text)
            default: return false
            }
        }
        return looksLikeSignIn(error.localizedDescription)
    }

    /// Answers of IMAP, POP3, SMTP and web mail servers to a wrong password or an expired sign-in.
    static func looksLikeSignIn(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["authenticationfailed", "authentication failed", "authentication unsuccessful", "invalid credentials",
                "login failed", "logon failure", "login incorrect", "incorrect password", "wrong password",
                "password incorrect", "username and password not accepted", "invalid login", "auth failed",
                "bad credentials", "invalid_grant", "unauthorized", "authorizationfailed", "-err [auth]",
                "535 ", "535-"].contains { t.contains($0) }
    }
}

enum MailError: LocalizedError {
    case connectionClosed
    case server(String)
    case http(Int, String)
    case auth(String)
    case missingCredentials
    case unsupported(String)
    case parse(String)
    case timeout(Int)

    var errorDescription: String? {
        switch self {
        case .connectionClosed: String(app: "The server closed the connection.")
        case .server(let m): m
        case .http(let code, let body): "HTTP \(code): \(body.prefix(300))"
        case .auth(let m): m
        case .missingCredentials: String(app: "Missing password or sign-in. Edit the account in Settings.")
        case .unsupported(let m): m
        case .parse(let m): m
        case .timeout(let seconds):
            String(app: "The server did not answer within \(seconds) seconds. Check the server address, port and security.")
        }
    }
}

// MARK: - Timeout

/// Lets exactly one of several racing tasks resume a continuation.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

/// Runs `operation`, but gives up after `seconds` (a wrong server address otherwise waits for minutes).
func withTimeout<T>(_ seconds: Int, _ operation: @escaping () async throws -> T) async throws -> T {
    let once = ResumeOnce()
    return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let work = Task {
            do {
                let value = try await operation()
                if once.claim() { cont.resume(returning: value) }
            } catch {
                if once.claim() { cont.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if once.claim() {
                work.cancel()
                cont.resume(throwing: MailError.timeout(seconds))
            }
        }
    }
}

// MARK: - Line based TCP connection (IMAP, SMTP, POP3)

/// A buffered TCP connection with TLS and STARTTLS support, built on URLSessionStreamTask.
actor LineConnection {
    private let task: URLSessionStreamTask
    private var buffer = Data()
    private var timeout: TimeInterval = 30

    /// Longer reads are needed while waiting in IMAP IDLE.
    func setReadTimeout(_ seconds: TimeInterval) { timeout = seconds }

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
        // The system can answer twice (a connection cut while the app is in the background): the second answer is ignored.
        let once = ResumeOnce()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            task.write(data, timeout: timeout) { error in
                guard once.claim() else { return }
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }
    }

    private func fill() async throws {
        let task = self.task
        let timeout = self.timeout
        let once = ResumeOnce()
        let (data, atEOF): (Data?, Bool) = try await withCheckedThrowingContinuation { cont in
            task.readData(ofMinLength: 1, maxLength: 128 * 1024, timeout: timeout) { data, eof, error in
                guard once.claim() else { return }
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

    /// Guesses a folder's role from its own name (last path component) in the languages users are likely to have.
    static func guess(from name: String) -> MailboxRole {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        func matches(_ names: [String]) -> Bool { names.contains(n) }
        if n == "inbox" { return .inbox }
        if matches(["sent", "sent items", "sent mail", "sent messages", "gesendet", "gesendete elemente",
                    "gesendete objekte", "gesendete nachrichten", "envoyés", "éléments envoyés", "messages envoyés",
                    "enviados", "elementos enviados", "ارسال‌شده", "ارسال شده"]) { return .sent }
        if matches(["drafts", "draft", "entwürfe", "brouillons", "borradores", "پیش‌نویس‌ها", "پیش‌نویس"]) { return .drafts }
        if matches(["trash", "deleted", "deleted items", "deleted messages", "bin", "papierkorb", "gelöscht",
                    "gelöschte elemente", "gelöschte objekte", "corbeille", "éléments supprimés", "papelera",
                    "elementos eliminados", "حذف‌شده", "زباله‌دان"]) { return .trash }
        if matches(["junk", "junk e-mail", "junk email", "spam", "bulk mail", "spamverdacht", "courrier indésirable",
                    "correo no deseado", "هرزنامه"]) { return .junk }
        if matches(["archive", "archives", "archiv", "archivo", "بایگانی"]) { return .archive }
        if matches(["all mail", "alle nachrichten"]) { return .all }
        return .other
    }
}

struct RemoteMailbox: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var role: MailboxRole
    var unread: Int = 0
    /// Hierarchy separator reported by the server ("/" or "."), nil if unknown.
    var delimiter: String? = nil
    /// True when the server itself marked the role (IMAP SPECIAL-USE, Gmail/Graph system folders).
    var roleFromServer = false
    /// A second folder for sent mail besides the account's "Sent" (many Linux servers have "Sent" and "Sent Messages",
    /// and mail programs differ in which one they use). It stays an ordinary folder, and Sent shows its e-mails too.
    var alsoSent = false

    /// The role its e-mails are stored with.
    var messageRole: MailboxRole { alsoSent ? .sent : role }

    var path: [String] {
        let sep = delimiter ?? "/"
        guard !sep.isEmpty else { return [name] }
        let parts = name.components(separatedBy: sep).filter { !$0.isEmpty }
        return parts.isEmpty ? [name] : parts
    }
    var depth: Int { path.count - 1 }
    var displayName: String { path.last ?? name }

    /// Keeps one folder per special role (so there is a single "Sent", "Archive" …),
    /// and orders everything as a tree: special folders first, children right under their parent.
    static func organize(_ boxes: [RemoteMailbox]) -> [RemoteMailbox] {
        var result = boxes
        var keeper: [MailboxRole: Int] = [:]
        let ranked = result.indices.sorted { a, b in
            let x = result[a], y = result[b]
            return (x.roleFromServer ? 0 : 1, x.depth, x.name.count) < (y.roleFromServer ? 0 : 1, y.depth, y.name.count)
        }
        for i in ranked where result[i].role != .other {
            if keeper[result[i].role] == nil {
                keeper[result[i].role] = i
            } else {
                result[i].alsoSent = result[i].role == .sent
                result[i].role = .other
            }
        }
        // Rank of each top-level folder: its role order, plain folders after the special ones.
        var rootRank: [String: Int] = [:]
        for box in result where box.depth == 0 { rootRank[box.name.lowercased()] = box.role.sortOrder }
        func key(_ box: RemoteMailbox) -> (Int, [String]) {
            let lower = box.path.map { $0.lowercased() }
            return (rootRank[lower[0]] ?? box.role.sortOrder, lower)
        }
        return result.sorted { a, b in
            let ka = key(a), kb = key(b)
            if ka.0 != kb.0 { return ka.0 < kb.0 }
            return ka.1.lexicographicallyPrecedes(kb.1)
        }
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
    var hasAttachments = false
    /// Tags on the server (IMAP/JMAP keywords, Gmail label names, Outlook categories); nil when the provider has none.
    var keywords: [String]? = nil
}

/// Keywords servers set themselves; they are not tags the user chose.
enum SystemKeywords {
    static let ignored: Set<String> = ["$forwarded", "$mdnsent", "$junk", "$notjunk", "junk", "nonjunk", "notjunk", "$phishing",
                                       "$submitpending", "$submitted", "$hasattachment", "$hasnoattachment", "$seen", "$flagged",
                                       "$answered", "$draft", "$recent", "$important", "$autosent", "$unsubscribed", "$muted",
                                       "$followed", "$memo", "$hasmemo", "$imported", "$istrusted", "$notify", "$canunsubscribe"]
    static func filter(_ words: [String]) -> [String] {
        words.filter { !$0.hasPrefix("\\") && !$0.isEmpty && !ignored.contains($0.lowercased()) }
    }
}

struct MailAttachment: Identifiable, Sendable {
    let id = UUID()
    var filename: String
    var mimeType: String
    var data: Data
    var fileURL: URL?
    /// Set for a picture shown inside the e-mail (cid: reference in the HTML).
    var contentID: String? = nil
}

struct MessageBody: Sendable {
    var plain: String?
    var html: String?
    var attachments: [MailAttachment] = []
    /// Original message source, when the provider downloads it whole (POP3).
    var raw: Data? = nil
    /// The header block, when the provider downloads the whole message (IMAP, Gmail, POP3).
    var headerText: String? = nil
    var signature: SignatureCheck? = nil
    var encrypted = false

    init(plain: String?, html: String?, attachments: [MailAttachment] = []) {
        self.plain = plain
        self.html = html
        self.attachments = attachments
    }

    init(parsed: ParsedEmail) {
        plain = parsed.plain
        html = parsed.html
        attachments = parsed.attachments.map { MailAttachment(filename: $0.filename, mimeType: $0.mimeType, data: $0.data, contentID: $0.contentID) }
        headerText = parsed.headerText.isEmpty ? nil : parsed.headerText
        signature = parsed.signature
        encrypted = parsed.encrypted
        if encrypted, plain == nil, html == nil {
            plain = String(app: "This e-mail is encrypted (S/MIME). Nameh cannot open encrypted e-mails yet.")
        }
    }
}

/// A file sent with a message; `contentID` makes it an inline image referenced as cid: in the HTML.
struct OutgoingPart: Sendable, Identifiable, Codable {
    var id = UUID()
    var filename: String
    var mimeType: String
    var data: Data
    var contentID: String?
}

struct OutgoingMessage: Sendable, Codable {
    var from: String
    var fromName: String
    var to: [String]
    var cc: [String] = []
    var bcc: [String] = []
    var subject: String
    var body: String
    var inReplyTo: String?
    var references: String?
    /// Formatted body from the rich editor; nil means plain text.
    var htmlBody: String? = nil
    var inlineImages: [OutgoingPart] = []
    var attachments: [OutgoingPart] = []
    /// Used when rebuilding a stored message for export; new mail gets the current time and a fresh ID.
    var date: Date? = nil
    var messageID: String? = nil
    /// An iCalendar answer to a meeting invitation (METHOD:REPLY), sent as a text/calendar alternative.
    var calendarReply: String? = nil

    var allRecipients: [String] { to + cc + bcc }
    /// HTML alternative with dir="auto" so Persian text renders right-to-left in every recipient's client.
    var html: String { htmlBody ?? MIMEBuilder.autoDirectionHTML(body) }
    var hasFiles: Bool { !inlineImages.isEmpty || !attachments.isEmpty }
}

/// What to look for on the server when the mail is not on the device (the assistant's search, e.g. "a year ago").
struct RemoteSearch: Sendable {
    var text: String?
    var from: String?
    var after: Date?
    var before: Date?

    var isEmpty: Bool { (text ?? "").isEmpty && (from ?? "").isEmpty && after == nil && before == nil }
}

protocol MailProvider: Sendable {
    func mailboxes() async throws -> [RemoteMailbox]
    /// Newest first. `offset` skips that many of the newest messages; `before` returns only older ones.
    /// Providers use whichever of the two suits their API.
    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage]
    /// Messages from one sender across the given mailboxes (or the whole account where the server can).
    func search(from address: String, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage]
    /// Messages matching text, sender and date range, newest first (in the given mailboxes or the whole account).
    func search(_ query: RemoteSearch, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage]
    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody
    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws
    func move(_ remoteID: String, from: String, to: String) async throws
    /// Moves to `trash` when given (and different), otherwise deletes permanently.
    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws
    func send(_ message: OutgoingMessage) async throws
    /// Puts a copy of an e-mail that was already sent into the Sent folder (where the server does not do it itself).
    func saveSentCopy(_ message: OutgoingMessage) async throws
    /// Stores the message in the server's Drafts folder.
    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws
    /// Adds or removes a tag on the server. `all` is the message's full tag list after the change.
    func setTag(_ remoteID: String, in mailbox: String, tag: MailTag, on: Bool, all: [String]) async throws
    /// The message's header block, for providers whose body does not include it (nil when unknown).
    func headerText(of remoteID: String, in mailbox: String) async throws -> String?
    func close() async
}

extension MailProvider {
    func headerText(of remoteID: String, in mailbox: String) async throws -> String? { nil }

    /// Most servers keep the copy of sent mail themselves.
    func saveSentCopy(_ message: OutgoingMessage) async throws {}

    /// Ends the provider's open connection, if it keeps one (IMAP). The next call connects again.
    func close() async {}

    /// POP3 has no tags on the server; they stay on this device.
    func setTag(_ remoteID: String, in mailbox: String, tag: MailTag, on: Bool, all: [String]) async throws {}

    func messages(in mailbox: String, limit: Int) async throws -> [RemoteMessage] {
        try await messages(in: mailbox, limit: limit, offset: 0, before: nil)
    }

    func search(from address: String, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        throw MailError.unsupported("search")
    }

    func search(_ query: RemoteSearch, in mailboxes: [RemoteMailbox], limit: Int) async throws -> [RemoteMessage] {
        throw MailError.unsupported("search")
    }

    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws {
        throw MailError.unsupported(String(app: "This account type cannot store drafts on the server."))
    }
}

enum MailProviderFactory {
    static func make(_ account: AccountSnapshot) -> any MailProvider {
        #if NAMEH_DEMO
        if account.incomingHost == DemoRun.host { return DemoMailProvider() }
        #endif
        return switch account.kind {
        case .imap: IMAPProvider(account: account)
        case .pop3: POP3Provider(account: account)
        case .jmap: JMAPProvider(account: account)
        case .gmail: GmailProvider(account: account)
        case .microsoft: GraphProvider(account: account)
        }
    }
}
