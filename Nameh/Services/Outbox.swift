import Foundation
import Network
import Observation

/// E-mails on their way out. Each one is written to this device before it is sent and removed only once the
/// server has taken it, so nothing is lost when the connection fails or the app is closed while sending.
/// What could not be sent stays here with the reason; it is tried again by itself (when the network comes back and
/// when the app opens) and can be sent again, edited or deleted by hand. Two more kinds wait here:
/// e-mails that went out but whose copy in Sent could not be saved (only the copy is tried again, the e-mail is never
/// sent twice), and e-mails still being written (`unfinished`): the composer keeps them here while it is open, so an
/// e-mail survives the app being closed or stopping, and they are never sent by themselves.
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

        static func == (a: Item, b: Item) -> Bool {
            a.id == b.id && a.attempts == b.attempts && a.lastError == b.lastError && a.inFlight == b.inFlight
                && a.interrupted == b.interrupted && a.sent == b.sent && a.unfinished == b.unfinished && a.saved == b.saved
        }

        var recipients: String { message.allRecipients.joined(separator: ", ") }
    }

    private(set) var items: [Item] = []
    /// Being sent right now.
    private(set) var sending: Set<UUID> = []
    /// Unfinished e-mails whose composer is open right now: they are not shown in the outbox meanwhile.
    private(set) var open: Set<UUID> = []

    /// What the outbox shows (not the e-mails being written at this moment).
    var visible: [Item] { items.filter { !($0.unfinished && open.contains($0.id)) } }
    var waiting: [Item] { visible.filter { !$0.unfinished } }
    var unfinished: [Item] { visible.filter(\.unfinished) }

    var failedCount: Int { waiting.filter { $0.lastError != nil && !sending.contains($0.id) }.count }

    @ObservationIgnored private weak var mail: MailStore?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var online = true
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// The "you were writing an e-mail" note is shown once per start.
    @ObservationIgnored private var toldAboutUnfinished = false

    /// Tries by itself this many times; after that only by hand.
    nonisolated static let automaticAttempts = 6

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
            if !unfinished.isEmpty { mail.unfinishedFound(unfinished) }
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
        } catch let error as SentCopyError {
            // It went out; from now on only the copy is tried again.
            item.inFlight = false
            item.sent = true
            item.lastError = error.localizedDescription
            update(item)
            scheduleRetry()
            throw error
        } catch {
            item.inFlight = false
            item.lastError = item.sent
                ? SentCopyError(reason: error.localizedDescription).localizedDescription
                : error.localizedDescription
            update(item)
            scheduleRetry()
            throw error
        }
    }

    /// Sends everything that is due again (with growing pauses between tries), except what may already have gone out.
    func retryDue() async {
        guard mail != nil else { return }
        for item in items where Self.retriesByItself(item) && !sending.contains(item.id) {
            if let last = item.lastAttempt, Date.now.timeIntervalSince(last) < Self.pause(after: item.attempts) { continue }
            try? await attempt(item.id)
        }
    }

    private static func retriesByItself(_ item: Item) -> Bool {
        !item.unfinished && !item.interrupted && item.attempts < automaticAttempts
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

    /// The composer closed without a decision (e.g. its window was closed): what it kept stays in the outbox.
    func composerClosed(_ id: UUID) {
        open.remove(id)
    }

    /// 30 s, 1, 2, 4, 8 … minutes, at most 30 minutes.
    private static func pause(after attempts: Int) -> TimeInterval {
        min(30 * pow(2, Double(max(attempts - 1, 0))), 30 * 60)
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        let due = items.filter(Self.retriesByItself)
        guard let next = due.map({ Self.pause(after: $0.attempts) }).min() else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next + 1))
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
    }
}
