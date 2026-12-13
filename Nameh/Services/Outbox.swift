import Foundation
import Network
import Observation

/// E-mails on their way out. Each one is written to this device before it is sent and removed only once the
/// server has taken it, so nothing is lost when the connection fails or the app is closed while sending.
/// What could not be sent stays here with the reason; it is tried again by itself (when the network comes back and
/// when the app opens) and can be sent again, edited or deleted by hand. E-mails are never synced through iCloud;
/// the outbox is part of the backup.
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

        static func == (a: Item, b: Item) -> Bool {
            a.id == b.id && a.attempts == b.attempts && a.lastError == b.lastError && a.inFlight == b.inFlight
                && a.interrupted == b.interrupted
        }

        var recipients: String { message.allRecipients.joined(separator: ", ") }
    }

    private(set) var items: [Item] = []
    /// Being sent right now.
    private(set) var sending: Set<UUID> = []

    var failedCount: Int { items.filter { $0.lastError != nil && !sending.contains($0.id) }.count }

    @ObservationIgnored private weak var mail: MailStore?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var online = true
    @ObservationIgnored private var retryTask: Task<Void, Never>?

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
        Task { await retryDue() }
    }

    // MARK: Sending

    /// Sends an e-mail through the outbox. When it fails it stays in the outbox and the error is thrown.
    func send(_ message: OutgoingMessage, accountID: UUID) async throws {
        let item = Item(id: UUID(), accountID: accountID, message: message, created: .now)
        items.append(item)
        save(item)
        try await attempt(item.id)
    }

    /// One try for one e-mail.
    func attempt(_ id: UUID) async throws {
        guard var item = items.first(where: { $0.id == id }), !sending.contains(id) else { return }
        guard let mail else { throw MailError.server(String(localized: "Not connected yet. Nameh tries again shortly.")) }
        sending.insert(id)
        defer { sending.remove(id) }
        item.attempts += 1
        item.lastAttempt = .now
        item.inFlight = true
        item.interrupted = false
        update(item)
        do {
            try await mail.send(item.message, accountID: item.accountID)
            remove(id)
        } catch {
            item.inFlight = false
            item.lastError = error.localizedDescription
            update(item)
            scheduleRetry()
            throw error
        }
    }

    /// Sends everything that is due again (with growing pauses between tries), except what may already have gone out.
    func retryDue() async {
        guard mail != nil else { return }
        for item in items where !sending.contains(item.id) && !item.interrupted && item.attempts < Self.automaticAttempts {
            if let last = item.lastAttempt, Date.now.timeIntervalSince(last) < Self.pause(after: item.attempts) { continue }
            try? await attempt(item.id)
        }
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
        c.attachments = item.message.attachments
        // Its signature is already in the text.
        c.restored = true
        remove(id)
        return c
    }

    /// 30 s, 1, 2, 4, 8 … minutes, at most 30 minutes.
    private static func pause(after attempts: Int) -> TimeInterval {
        min(30 * pow(2, Double(max(attempts - 1, 0))), 30 * 60)
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        let waiting = items.filter { !$0.interrupted && $0.attempts < Self.automaticAttempts }
        guard let next = waiting.map({ Self.pause(after: $0.attempts) }).min() else { return }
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
                // The app was closed while this was being sent.
                item.inFlight = false
                item.interrupted = true
                item.lastError = String(localized: "Sending was interrupted. It may already have been sent – look in Sent before sending it again.")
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
