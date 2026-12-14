import Foundation
import Network
import Observation

/// E-mails on their way out. Each one is written to this device before it is sent and removed only once the
/// server has taken it, so nothing is lost when the connection fails or the app is closed while sending.
/// What could not be sent stays here with the reason and a log of every try; it is tried again by itself every few
/// minutes, when the network comes back and when the app opens, and can be sent again, edited or deleted by hand.
/// E-mails that went out but whose copy in Sent could not be saved also wait here (only the copy is tried again,
/// the e-mail is never sent twice).
/// E-mails still being written (`unfinished`) are kept on the device by the composer while it is open, so nothing is
/// lost when the app closes or stops. They never show in the outbox: when the composer closes without a decision,
/// or at the next start, they are saved in the account's Drafts folder; until that works they show at the top of Drafts.
/// E-mails are never synced through iCloud; the outbox is part of the backup.
@MainActor @Observable
final class Outbox {
    static let shared = Outbox()

    struct Item: Codable, Identifiable, Equatable {
        var id: UUID
        var accountID: UUID
        var message: OutgoingMessage
        var created: Date
        var attempts = 0
        var lastAttempt: Date?
        var lastError: String?
        /// Set while it is being sent; still set when the app starts again, the sending was cut off.
        var inFlight = false
        /// Cut off while sending: it may already have gone out, so it is not sent again by itself.
        var interrupted = false
        /// The server took it; only its copy in Sent is still missing, and only that is tried again.
        var sent = false
        /// Still being written (kept by the composer); never sent by itself.
        var unfinished = false
        /// When an unfinished e-mail was last kept.
        var saved: Date?
        /// Every try and what came of it (the newest last, at most 30).
        var log: [LogEntry] = []
        /// Only sent by hand (added from a backup: it may have gone out elsewhere since).
        var manual = false

        struct LogEntry: Codable, Equatable {
            var date: Date
            var text: String
        }

        static func == (a: Item, b: Item) -> Bool {
            a.id == b.id && a.attempts == b.attempts && a.lastError == b.lastError && a.inFlight == b.inFlight
                && a.interrupted == b.interrupted && a.sent == b.sent && a.unfinished == b.unfinished && a.saved == b.saved
                && a.log == b.log && a.manual == b.manual
        }

        var recipients: String { message.allRecipients.joined(separator: ", ") }
    }

    private(set) var items: [Item] = []
    /// Being sent right now.
    private(set) var sending: Set<UUID> = []
    /// Unfinished e-mails whose composer is open right now: they are not shown in the outbox meanwhile.
    private(set) var open: Set<UUID> = []

    /// What the outbox shows: e-mails that did not go out yet (or whose copy in Sent is missing).
    var waiting: [Item] { items.filter { !$0.unfinished } }
    /// E-mails that were being written and could not be saved in Drafts on the server yet (not those open right now).
    var deviceDrafts: [Item] { items.filter { $0.unfinished && !open.contains($0.id) } }

    var failedCount: Int { waiting.filter { $0.lastError != nil && !sending.contains($0.id) }.count }

    /// The newest problem of any e-mail in the outbox, for the top of the outbox.
    var latestProblem: (date: Date, text: String)? {
        waiting.filter { $0.lastError != nil }.compactMap { item in item.log.last.map { ($0.date, $0.text) } }
            .max { $0.0 < $1.0 }.map { (date: $0.0, text: $0.1) }
    }

    /// When an e-mail is tried again by itself (nil: only by hand).
    func nextTry(_ item: Item) -> Date? {
        guard Self.retriesByItself(item), item.lastError != nil else { return nil }
        return (item.lastAttempt ?? .now).addingTimeInterval(Self.pause(after: item.attempts))
    }

    var isOnline: Bool { online }

    @ObservationIgnored private weak var mail: MailStore?
    @ObservationIgnored private var monitor: NWPathMonitor?
    private(set) var online = true
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// The "you were writing an e-mail" note is shown once per start.
    @ObservationIgnored private var toldAboutUnfinished = false

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Outbox", isDirectory: true)
    }

    private init() {
        load()
    }

    /// Starts watching the network and sends what is waiting.
    func start(mail: MailStore) {
        self.mail = mail
        if monitor == nil {
            let m = NWPathMonitor()
            m.pathUpdateHandler = { path in
                let up = path.status == .satisfied
                Task { @MainActor in
                    let cameBack = up && !Outbox.shared.online
                    Outbox.shared.online = up
                    if cameBack { await Outbox.shared.retryDue() }
                }
            }
            m.start(queue: DispatchQueue(label: "app.nameh.outbox.network"))
            monitor = m
        }
        if !toldAboutUnfinished {
            toldAboutUnfinished = true
            let left = deviceDrafts
            if !left.isEmpty {
                // What was being written when the app last stopped goes to Drafts on the server.
                Task {
                    var saved = 0
                    for item in left where await saveToDrafts(item.id) { saved += 1 }
                    mail.unfinishedFound(left, savedInDrafts: saved == left.count)
                }
            }
        }
        Task { await retryDue() }
    }

    // MARK: Sending

    /// Sends an e-mail through the outbox. When it fails it stays in the outbox and the error is thrown.
    /// `id`: the composer's unfinished copy of this e-mail, which this replaces.
    func send(_ message: OutgoingMessage, accountID: UUID, id: UUID? = nil) async throws {
        let item = Item(id: id ?? UUID(), accountID: accountID, message: message, created: .now)
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.append(item) }
        open.remove(item.id)
        save(item)
        try await attempt(item.id)
    }

    /// One try for one e-mail: sending it, or (when it already went out) saving its copy in Sent.
    func attempt(_ id: UUID) async throws {
        guard var item = items.first(where: { $0.id == id }), !item.unfinished, !sending.contains(id) else { return }
        guard let mail else { throw MailError.server(String(localized: "Not connected yet. Nameh tries again shortly.")) }
        sending.insert(id)
        defer { sending.remove(id) }
        item.attempts += 1
        item.lastAttempt = .now
        if !online {
            // No connection: nothing is tried; it goes out as soon as the connection is back.
            let text = String(localized: "No internet connection. It goes out by itself as soon as the connection is back.")
            item.lastError = text
            Self.addLog(&item, text)
            update(item)
            scheduleRetry()
            throw MailError.server(text)
        }
        item.inFlight = true
        item.interrupted = false
        if !item.sent {
            // The same Message-ID on every try, so the copy in Sent and any second try are the same e-mail.
            if item.message.messageID == nil { item.message.messageID = "<\(UUID().uuidString)@nameh.app>" }
            item.message.date = .now
        }
        update(item)
        do {
            if item.sent {
                try await mail.saveSentCopy(item.message, accountID: item.accountID)
            } else {
                try await mail.send(item.message, accountID: item.accountID)
            }
            remove(id)
            // Its drafts (saved while it was written) are not needed any more.
            if !item.sent, let messageID = item.message.messageID {
                await mail.removeDrafts(messageID: messageID, accountID: item.accountID)
            }
        } catch let error as SentCopyError {
            // It went out; from now on only the copy is tried again.
            item.inFlight = false
            item.sent = true
            item.lastError = error.localizedDescription
            Self.addLog(&item, error.localizedDescription)
            update(item)
            if let messageID = item.message.messageID {
                await mail.removeDrafts(messageID: messageID, accountID: item.accountID)
            }
            scheduleRetry()
            throw error
        } catch {
            item.inFlight = false
            item.lastError = item.sent
                ? SentCopyError(reason: error.localizedDescription).localizedDescription
                : error.localizedDescription
            Self.addLog(&item, item.lastError ?? "")
            update(item)
            scheduleRetry()
            throw error
        }
    }

    private static func addLog(_ item: inout Item, _ text: String) {
        item.log.append(Item.LogEntry(date: .now, text: text))
        if item.log.count > 30 { item.log.removeFirst(item.log.count - 30) }
    }

    /// Sends everything that is due again (every few minutes), except what may already have gone out;
    /// e-mails that were being written are saved in Drafts.
    func retryDue() async {
        guard mail != nil else { return }
        for item in items where Self.retriesByItself(item) && !sending.contains(item.id) {
            if let last = item.lastAttempt, Date.now.timeIntervalSince(last) < Self.pause(after: item.attempts) { continue }
            try? await attempt(item.id)
        }
        for item in deviceDrafts where online {
            if let last = item.lastAttempt, Date.now.timeIntervalSince(last) < Self.draftPause { continue }
            await saveToDrafts(item.id)
        }
        scheduleRetry()
    }

    private static func retriesByItself(_ item: Item) -> Bool {
        !item.unfinished && !item.interrupted && !item.manual
    }

    /// Sends one again now (the user asked).
    func sendAgain(_ id: UUID) {
        Task { try? await attempt(id) }
    }

    func delete(_ id: UUID) {
        remove(id)
    }

    /// The e-mail goes back to the composer; it leaves the outbox (the composer offers to keep it as a draft).
    func takeForEditing(_ id: UUID) -> ComposeContext? {
        guard let item = items.first(where: { $0.id == id }), !sending.contains(id) else { return nil }
        var c = ComposeContext()
        c.accountID = item.accountID
        c.to = item.message.to.joined(separator: ", ")
        c.cc = item.message.cc.joined(separator: ", ")
        c.bcc = item.message.bcc.joined(separator: ", ")
        c.subject = item.message.subject
        c.body = item.message.body
        c.inReplyTo = item.message.inReplyTo
        c.messageID = item.message.messageID
        // Pictures that were in the text come back as attached files, so none is lost.
        c.attachments = item.message.attachments + item.message.inlineImages.map {
            OutgoingPart(filename: $0.filename, mimeType: $0.mimeType, data: $0.data)
        }
        // Its signature is already in the text.
        c.restored = true
        remove(id)
        return c
    }

    // MARK: E-mails being written

    /// The composer keeps what is being written (called while typing and when the app goes to the background).
    func keepUnfinished(_ message: OutgoingMessage, accountID: UUID, id: UUID) {
        if let existing = items.first(where: { $0.id == id }), !existing.unfinished { return }
        var item = items.first(where: { $0.id == id })
            ?? Item(id: id, accountID: accountID, message: message, created: .now)
        item.accountID = accountID
        item.message = message
        item.unfinished = true
        item.saved = .now
        open.insert(id)
        if let i = items.firstIndex(where: { $0.id == id }) { items[i] = item } else { items.append(item) }
        save(item)
    }

    /// The composer closed: sent, saved as a draft or thrown away, so its kept copy goes.
    func dropUnfinished(_ id: UUID) {
        open.remove(id)
        guard items.first(where: { $0.id == id })?.unfinished == true else { return }
        remove(id)
    }

    /// The composer closed without a decision (e.g. its window was closed): what it kept goes to Drafts.
    func composerClosed(_ id: UUID) {
        open.remove(id)
        guard items.contains(where: { $0.id == id && $0.unfinished }) else { return }
        Task { await saveToDrafts(id) }
    }

    /// Saves an e-mail that was being written in the account's Drafts folder; it leaves this device once that worked.
    @discardableResult
    func saveToDrafts(_ id: UUID) async -> Bool {
        guard let mail, var item = items.first(where: { $0.id == id }), item.unfinished, !open.contains(id),
              !sending.contains(id) else { return false }
        sending.insert(id)
        defer { sending.remove(id) }
        item.lastAttempt = .now
        // One Message-ID for all its copies, so a later save replaces the earlier one.
        if item.message.messageID == nil { item.message.messageID = "<\(UUID().uuidString)@nameh.app>" }
        do {
            try await mail.saveDraft(item.message, accountID: item.accountID)
            // Opened again meanwhile: the composer keeps it from here on.
            if !open.contains(id) { remove(id) }
            return true
        } catch {
            item.lastError = error.localizedDescription
            Self.addLog(&item, error.localizedDescription)
            update(item)
            scheduleRetry()
            return false
        }
    }

    /// 1 minute, 2 minutes, then every 5 minutes.
    private static func pause(after attempts: Int) -> TimeInterval {
        [60, 120, 300][min(max(attempts - 1, 0), 2)]
    }

    private static let draftPause: TimeInterval = 300

    private func scheduleRetry() {
        retryTask?.cancel()
        var waits = items.filter(Self.retriesByItself).map { item in
            (item.lastAttempt ?? .distantPast).addingTimeInterval(Self.pause(after: item.attempts)).timeIntervalSinceNow
        }
        waits += deviceDrafts.map { ($0.lastAttempt ?? .distantPast).addingTimeInterval(Self.draftPause).timeIntervalSinceNow }
        guard let next = waits.min() else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(next, 5) + 1))
            guard !Task.isCancelled else { return }
            await self?.retryDue()
        }
    }

    // MARK: Backup

    /// Adds e-mails from a backup that are not here yet; nothing here is removed.
    func restore(_ restored: [Item]) {
        let known = Set(items.map(\.id))
        for var item in restored where !known.contains(item.id) {
            item.inFlight = false
            item.interrupted = false
            // Not sent by itself: the user decides in the outbox (it may have been sent elsewhere since).
            if !item.unfinished { item.manual = true }
            items.append(item)
            save(item)
        }
        items.sort { $0.created < $1.created }
    }

    // MARK: Storage (one file per e-mail, attachments included)

    private func load() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let files = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        var loaded: [Item] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), var item = try? decoder.decode(Item.self, from: data) else { continue }
            if item.inFlight {
                item.inFlight = false
                if !item.sent {
                    // The app was closed while this was being sent.
                    item.interrupted = true
                    item.lastError = String(localized: "Sending was interrupted. It may already have been sent – look in Sent before sending it again.")
                }
                save(item)
            }
            loaded.append(item)
        }
        items = loaded.sorted { $0.created < $1.created }
    }

    private func update(_ item: Item) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item }
        save(item)
    }

    private func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.file(id))
    }

    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    private func save(_ item: Item) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(item) else { return }
        try? data.write(to: Self.file(item.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

extension Outbox.Item {
    private enum CodingKeys: String, CodingKey {
        case id, accountID, message, created, attempts, lastAttempt, lastError, inFlight, interrupted, sent, unfinished, saved
        case log, manual
    }

    /// Tolerant: fields added later are missing in older files and backups.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        accountID = try c.decode(UUID.self, forKey: .accountID)
        message = try c.decode(OutgoingMessage.self, forKey: .message)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? .now
        attempts = try c.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        lastAttempt = try c.decodeIfPresent(Date.self, forKey: .lastAttempt)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        inFlight = try c.decodeIfPresent(Bool.self, forKey: .inFlight) ?? false
        interrupted = try c.decodeIfPresent(Bool.self, forKey: .interrupted) ?? false
        sent = try c.decodeIfPresent(Bool.self, forKey: .sent) ?? false
        unfinished = try c.decodeIfPresent(Bool.self, forKey: .unfinished) ?? false
        saved = try c.decodeIfPresent(Date.self, forKey: .saved)
        log = try c.decodeIfPresent([LogEntry].self, forKey: .log) ?? []
        // Before 15.0 an e-mail was tried six times by itself, then only by hand (also those added from a backup).
        manual = try c.decodeIfPresent(Bool.self, forKey: .manual) ?? (attempts >= 6)
    }
}
