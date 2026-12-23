import Foundation
import SwiftData
import UIKit
import Observation

/// What the technical details show about an e-mail: its headers and its digital signature.
struct MessageTechnical {
    var headerText: String?
    var signature: SignatureCheck?
    var encrypted = false
}

enum MailboxSelection: Hashable {
    case allInboxes
    /// Today's e-mails, and older ones that still need attention (see `RecentMailRules`).
    case recent
    case flagged
    case mailbox(account: UUID, id: String, role: MailboxRole)
    /// Every message carrying this tag (by MailTag id).
    case tag(UUID)
}

extension MailboxSelection {
    /// For remembering the folder between launches.
    var stored: String {
        switch self {
        case .allInboxes: "all"
        case .recent: "recent"
        case .flagged: "flagged"
        case .tag(let id): "tag\u{1F}" + id.uuidString
        case .mailbox(let account, let id, let role): ["box", account.uuidString, role.rawValue, id].joined(separator: "\u{1F}")
        }
    }

    init?(stored: String) {
        let parts = stored.components(separatedBy: "\u{1F}")
        switch parts.first {
        case "all": self = .allInboxes
        case "recent": self = .recent
        case "flagged": self = .flagged
        case "tag": guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return nil }; self = .tag(id)
        case "box":
            guard parts.count >= 4, let account = UUID(uuidString: parts[1]), let role = MailboxRole(rawValue: parts[2]) else { return nil }
            self = .mailbox(account: account, id: parts[3...].joined(separator: "\u{1F}"), role: role)
        default: return nil
        }
    }
}

/// Owns providers, syncs remote mailboxes into SwiftData and performs user actions optimistically.
@Observable
@MainActor
final class MailStore {
    var selection: MailboxSelection? = .allInboxes {
        didSet { if let selection, !visiting { UserDefaults.standard.set(selection.stored, forKey: Self.selectionKey) } }
    }
    static let selectionKey = "mail.selection"
    @ObservationIgnored private var visiting = false

    /// Shows another folder for a moment (an e-mail opened from a notification, the drafts): the view the user chose
    /// stays the one the app opens with.
    func visit(_ selection: MailboxSelection) {
        visiting = true
        self.selection = selection
        visiting = false
    }

    /// The folder open when the app was last used (an account that is gone gives All Inboxes).
    func restoreSelection(in context: ModelContext) {
        // The list can be there before the app has handed over the database.
        if self.context == nil { attach(context) }
        guard let raw = UserDefaults.standard.string(forKey: Self.selectionKey), let saved = MailboxSelection(stored: raw) else { return }
        if case .mailbox(let account, _, _) = saved, !accounts().contains(where: { $0.id == account }) { return }
        selection = saved
    }

    /// The views a double tap on Mail goes through: all inboxes, each account that is shown, Recent e-mails.
    func inboxStops() -> [MailboxSelection] {
        let shown = accounts().filter { !SettingsStore.shared.isHidden(account: $0.id) }
        // With one account its inbox is what "All Inboxes" shows already.
        let own = shown.count < 2 ? [] : shown.compactMap { account in
            inboxID(account.id).map { MailboxSelection.mailbox(account: account.id, id: $0, role: .inbox) }
        }
        return [.allInboxes] + own + [.recent]
    }

    /// The account's inbox; before the folders were read, as the e-mails on the device name it.
    private func inboxID(_ accountID: UUID) -> String? {
        if let box = mailboxes[accountID]?.first(where: { $0.role == .inbox }) { return box.id }
        let inbox = MailboxRole.inbox.rawValue
        var one = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.accountID == accountID && $0.mailboxRole == inbox })
        one.fetchLimit = 1
        one.propertiesToFetch = Self.listProperties
        return (try? context?.fetch(one))?.first?.mailbox
    }

    /// Mail tapped (Mac: clicked) twice: the next inbox. From any other folder it starts with all inboxes.
    static func nextInbox() {
        guard let mail = AppObjects.mail else { return }
        let stops = mail.inboxStops()
        let at = mail.selection.flatMap { stops.firstIndex(of: $0) }
        mail.selection = at.map { stops[($0 + 1) % stops.count] } ?? .allInboxes
        UISelectionFeedbackGenerator().selectionChanged()
    }

    #if NAMEH_DEMO
    func addDemoAccount(_ account: MailAccount) {
        context?.insert(account)
        try? context?.save()
    }
    #endif

    @ObservationIgnored private static var lastTap = Date.distantPast

    /// Called for every tap on Mail; two of them close together switch the inbox. One alone only shows Mail.
    static func tappedMail() {
        let now = Date.now
        if now.timeIntervalSince(lastTap) < 0.45 {
            lastTap = .distantPast
            nextInbox()
        } else {
            lastTap = now
        }
    }
    var mailboxes: [UUID: [RemoteMailbox]] = [:]
    var syncing: Set<UUID> = []
    var errors: [UUID: String] = [:]
    /// Accounts whose server did not take the password or sign-in (the reason as the server gave it).
    var signInProblems: [UUID: String] = [:]
    var attachments: [String: [MailAttachment]] = [:]
    /// Header block and signature of e-mails opened in this session, by uid.
    var technical: [String: MessageTechnical] = [:]
    /// Mailboxes ("account|mailbox") whose oldest message has been reached.
    var exhausted: Set<String> = []
    var loadingOlder = false

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var providers: [UUID: any MailProvider] = [:]
    @ObservationIgnored private var pendingTags: Set<String> = []
    @ObservationIgnored private var prefetching: Set<String> = []
    /// How far back an account's inbox was read for "Recent e-mails" since the app started.
    @ObservationIgnored private var recentSince: [UUID: Date] = [:]
    /// Downloads under way, by e-mail.
    @ObservationIgnored private var loading: [String: Task<Void, Never>] = [:]

    // MARK: Undo
    /// The bar at the bottom of the screen ("Deleted · Undo", "Sending… · Undo").
    var undoBanner: UndoBanner?
    /// Messages already gone from the lists whose server change waits for the undo time.
    var hiddenUIDs: Set<String> = []
    /// Message uids in the order the list shows them.
    @ObservationIgnored var listOrder: [String] = []
    /// A message whose sending was undone, to reopen in the composer.
    var reopenCompose: ComposeContext?
    @ObservationIgnored private var pending: [UUID: PendingChange] = [:]
    /// Seconds to wait; set from the settings.
    @ObservationIgnored var undoSeconds = 5
    private let pageSize = 60

    func attach(_ context: ModelContext) {
        self.context = context
    }

    var modelContext: ModelContext? { context }

    func accounts() -> [MailAccount] {
        (try? context?.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
    }

    func account(_ id: UUID) -> MailAccount? { accounts().first { $0.id == id } }

    func provider(for accountID: UUID) -> (any MailProvider)? {
        if let p = providers[accountID] { return p }
        guard let account = account(accountID) else { return nil }
        let p = MailProviderFactory.make(account.snapshot)
        providers[accountID] = p
        return p
    }

    /// Call after editing account settings or credentials.
    func resetProvider(_ accountID: UUID) {
        if let old = providers[accountID] { Task { await old.close() } }
        providers[accountID] = nil
        errors[accountID] = nil
        // The live connection still uses the old settings: start it again with the new ones.
        let wasLive = liveTasks[accountID] != nil
        stopLiveUpdates(accountID)
        if wasLive { startLiveUpdates() }
    }

    /// The app leaves the foreground: every open mail connection is closed (they reconnect when needed),
    /// so none stays logged in on the server while iOS suspends the app.
    func closeConnections() {
        let open = Array(providers.values)
        Task { for provider in open { await provider.close() } }
    }

    func removeAccount(_ account: MailAccount) {
        guard let context else { return }
        let id = account.id
        Keychain.delete(account.secretKey)
        if let messages = try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.accountID == id })) {
            messages.forEach { $0.resolveFaults(); context.delete($0) }
        }
        context.delete(account)
        try? context.save()
        if let old = providers[id] { Task { await old.close() } }
        providers[id] = nil
        stopLiveUpdates(id)
        mailboxes[id] = nil
        errors[id] = nil
    }

    // MARK: Live updates (IMAP IDLE while the app is open)

    @ObservationIgnored private var liveTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var liveClients: [UUID: IMAPClient] = [:]

    /// Keeps one IDLE connection per IMAP inbox, so new mail appears within seconds while Nameh is open.
    func startLiveUpdates() {
        for account in accounts() where account.kind == .imap && !SettingsStore.shared.isHidden(account: account.id) {
            let id = account.id
            guard liveTasks[id] == nil else { continue }
            let snap = account.snapshot
            liveTasks[id] = Task { [weak self] in
                var failures = 0
                while !Task.isCancelled {
                    guard let secret = snap.secret else { return }
                    let client = IMAPClient(host: snap.incomingHost, port: snap.incomingPort, security: snap.incomingSecurity)
                    self?.liveClients[id] = client
                    do {
                        try await client.connect(username: snap.username, password: secret)
                        // Stopped while connecting: this connection must not stay open in IDLE.
                        try Task.checkCancellation()
                        _ = try await client.select("INBOX")
                        failures = 0
                        while !Task.isCancelled {
                            if try await client.idle() { await self?.refresh(accountID: id) }
                        }
                    } catch MailError.unsupported {
                        await client.disconnect()
                        return
                    } catch {
                        await client.disconnect()
                        if Task.isCancelled { return }
                        failures += 1
                        try? await Task.sleep(for: .seconds(min(300, 15 * failures)))
                    }
                }
            }
        }
    }

    func stopLiveUpdates() {
        liveTasks.values.forEach { $0.cancel() }
        liveTasks = [:]
        let clients = liveClients.values
        liveClients = [:]
        Task { for c in clients { await c.disconnect() } }
    }

    /// Ends one account's live connection (the account was changed or removed).
    private func stopLiveUpdates(_ accountID: UUID) {
        liveTasks.removeValue(forKey: accountID)?.cancel()
        if let client = liveClients.removeValue(forKey: accountID) { Task { await client.disconnect() } }
    }

    // MARK: Sync

    func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for account in accounts() {
                let id = account.id
                if SettingsStore.shared.isHidden(account: id) {
                    // Hidden accounts keep their folder list but are not synced.
                    if self.mailboxes[id] == nil { group.addTask { await self.refreshFolders(accountID: id) } }
                } else {
                    group.addTask { await self.refresh(accountID: id) }
                }
            }
        }
    }

    func refreshCurrent() async {
        if case .mailbox(let accountID, _, _) = selection {
            await refresh(accountID: accountID)
        } else {
            await refreshAll()
        }
    }

    func selectionChanged(_ selection: MailboxSelection) async {
        if selection == .recent { await completeRecent(); return }
        guard case .mailbox(let accountID, let id, _) = selection,
              let box = mailboxes[accountID]?.first(where: { $0.id == id }),
              let provider = provider(for: accountID) else { return }
        do { for folder in folders(of: box, accountID: accountID) { try await sync(accountID: accountID, mailbox: folder, provider: provider) } }
        catch { errors[accountID] = error.localizedDescription }
    }

    /// The server folders behind a folder of the list: Sent also stands for a second folder of sent mail.
    private func folders(of box: RemoteMailbox, accountID: UUID) -> [RemoteMailbox] {
        box.role == .sent ? [box] + (mailboxes[accountID] ?? []).filter(\.alsoSent) : [box]
    }

    /// Shows an e-mail in Sent right after it went out, not only when Sent is opened the next time.
    private func refreshSent(accountID: UUID) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard let provider = provider(for: accountID) else { return }
            if mailboxes[accountID]?.contains(where: { $0.role == .sent }) != true { await refreshFolders(accountID: accountID) }
            guard let box = mailboxes[accountID]?.first(where: { $0.role == .sent }) else { return }
            try? await sync(accountID: accountID, mailbox: box, provider: provider)
        }
    }

    func refreshFolders(accountID: UUID) async {
        guard let provider = provider(for: accountID) else { return }
        if let boxes = try? await provider.mailboxes() { mailboxes[accountID] = RemoteMailbox.organize(boxes) }
    }

    func refresh(accountID: UUID) async {
        guard let provider = provider(for: accountID) else { return }
        syncing.insert(accountID)
        defer { syncing.remove(accountID) }
        do {
            let boxes = RemoteMailbox.organize(try await provider.mailboxes())
            // Every write here redraws the folder list and the e-mail list, so only news is written.
            if mailboxes[accountID] != boxes { mailboxes[accountID] = boxes }
            var targets = boxes.filter { $0.role == .inbox }
            if case .mailbox(let a, let id, _) = selection, a == accountID,
               let box = boxes.first(where: { $0.id == id }), box.role != .inbox {
                targets += folders(of: box, accountID: accountID)
            }
            for box in targets { try await sync(accountID: accountID, mailbox: box, provider: provider) }
            if selection == .recent { await completeRecent(accountID: accountID) }
            if errors[accountID] != nil { errors[accountID] = nil }
            if signInProblems[accountID] != nil { signInProblems[accountID] = nil }
        } catch {
            errors[accountID] = error.localizedDescription
            if MailError.isSignIn(error) { signInProblems[accountID] = error.localizedDescription }
        }
    }

    /// What the sync and the list need of an e-mail; the texts (often large HTML) stay in the store.
    private static let listProperties: [PartialKeyPath<MailMessage>] = [
        \.uid, \.accountID, \.remoteID, \.mailbox, \.mailboxRole, \.fromAddress, \.fromName, \.toAddresses, \.ccAddresses,
        \.subject, \.preview, \.hasAttachments, \.date, \.isRead, \.isFlagged, \.tags, \.translatedText, \.messageIDHeader,
    ]

    private func sync(accountID: UUID, mailbox: RemoteMailbox, provider: any MailProvider) async throws {
        let remote = try await provider.messages(in: mailbox.id, limit: pageSize)
        guard let context else { return }
        let prefix = "\(accountID.uuidString)|\(mailbox.id)|"
        let uids = remote.map { prefix + $0.remoteID }
        var known = FetchDescriptor<MailMessage>(predicate: #Predicate { uids.contains($0.uid) })
        known.propertiesToFetch = Self.listProperties
        let existing = try context.fetch(known)
        var byUID = Dictionary(existing.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var inserted: [MailMessage] = []
        var changed = false

        let role = mailbox.messageRole.rawValue
        for (r, uid) in zip(remote, uids) {
            if let m = byUID[uid] {
                if m.mailboxRole != role { m.mailboxRole = role; changed = true }
                // Writing a value redraws the row and marks the e-mail as changed even when it is the same value,
                // so only differences are written. Most syncs then change nothing at all.
                if m.isRead != r.isRead { m.isRead = r.isRead; changed = true }
                if m.isFlagged != r.isFlagged { m.isFlagged = r.isFlagged; changed = true }
                if let k = r.keywords, !pendingTags.contains(uid), m.tags != k { m.tags = k; changed = true }
                // Once the e-mail is here, its content decides (pictures inside the text are no attachments).
                if r.hasAttachments, !m.hasAttachments, !m.hasBody { m.hasAttachments = true; changed = true }
                if !r.preview.isEmpty, m.preview != r.preview, !m.hasBody { m.preview = r.preview; changed = true }
            } else {
                let m = MailMessage(uid: uid, accountID: accountID, remoteID: r.remoteID, mailbox: mailbox.id,
                                    mailboxRole: role, fromAddress: r.fromAddress, fromName: r.fromName,
                                    toAddresses: r.to, ccAddresses: r.cc, subject: r.subject, preview: r.preview,
                                    date: r.date, isRead: r.isRead, isFlagged: r.isFlagged, messageIDHeader: r.messageID)
                m.hasAttachments = r.hasAttachments
                m.tags = r.keywords ?? []
                context.insert(m)
                byUID[uid] = m
                inserted.append(m)
            }
        }

        // Remove messages deleted on the server (only inside the window we just fetched).
        let keep = Set(uids)
        let oldest = remote.map(\.date).min() ?? .distantPast
        let boxID = mailbox.id
        var window = FetchDescriptor<MailMessage>(
            predicate: #Predicate { $0.accountID == accountID && $0.mailbox == boxID && $0.date >= oldest })
        window.propertiesToFetch = Self.listProperties
        for m in try context.fetch(window) where !keep.contains(m.uid) {
            m.resolveFaults()
            context.delete(m)
            changed = true
        }
        if changed || !inserted.isEmpty { try context.save() }

        if mailbox.role == .inbox {
            NotificationService.shared.newMessages(inserted, account: account(accountID))
        }

        // Prefetch the newest bodies so opening them, previews, translation and AI work instantly.
        // POP3 mail is downloaded whole, because the server may not keep it.
        let isPOP3 = provider is POP3Provider
        if isPOP3 {
            for m in uids.compactMap({ byUID[$0] }) where m.rawSource == nil { await loadBody(m) }
        } else {
            // Without a preview: fetch them now. Otherwise only the newest small inbox mail, in the background.
            for m in uids.prefix(12).compactMap({ byUID[$0] }) where !m.hasBody && m.preview.isEmpty { await loadBody(m) }
            if mailbox.role == .inbox { await prefetch(Array(uids.prefix(15).compactMap { byUID[$0] })) }
        }
    }

    // MARK: Older messages and sender search

    private func mailboxesToPage(_ selection: MailboxSelection) -> [(UUID, RemoteMailbox)] {
        switch selection {
        case .allInboxes:
            return accounts().compactMap { a in mailboxes[a.id]?.first { $0.role == .inbox }.map { (a.id, $0) } }
        case .recent, .flagged, .tag:
            return []
        case .mailbox(let accountID, let id, _):
            guard let box = mailboxes[accountID]?.first(where: { $0.id == id }) else { return [] }
            return folders(of: box, accountID: accountID).map { (accountID, $0) }
        }
    }

    func canLoadOlder(_ selection: MailboxSelection) -> Bool {
        let boxes = mailboxesToPage(selection)
        return !boxes.isEmpty && boxes.contains { !exhausted.contains("\($0.0)|\($0.1.id)") }
    }

    /// Fetches the next page of older messages for what is on screen.
    func loadOlder(_ selection: MailboxSelection) async {
        guard !loadingOlder, let context else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        for (accountID, box) in mailboxesToPage(selection) {
            let key = "\(accountID)|\(box.id)"
            guard !exhausted.contains(key), let provider = provider(for: accountID) else { continue }
            let boxID = box.id
            let inBox = #Predicate<MailMessage> { $0.accountID == accountID && $0.mailbox == boxID }
            let count = (try? context.fetchCount(FetchDescriptor<MailMessage>(predicate: inBox))) ?? 0
            var first = FetchDescriptor<MailMessage>(predicate: inBox, sortBy: [SortDescriptor(\.date)])
            first.fetchLimit = 1
            first.propertiesToFetch = Self.listProperties
            let oldest = (try? context.fetch(first))?.first?.date
            do {
                let remote = try await provider.messages(in: box.id, limit: pageSize, offset: count, before: oldest)
                let added = insert(remote, accountID: accountID)
                if remote.count < pageSize || added == 0 { exhausted.insert(key) }
            } catch {
                errors[accountID] = error.localizedDescription
            }
        }
        try? context.save()
    }

    /// "Recent e-mails" looks back a number of days. A sync brings the newest e-mails only, so an account that gets
    /// many of them is read further back, page by page, until the days are complete.
    func completeRecent(accountID only: UUID? = nil) async {
        let rules = SettingsStore.shared.data.recentMail
        let from = rules.earliest(SettingsStore.shared.calendar)
        for account in accounts() where only == nil || account.id == only {
            let id = account.id
            guard !SettingsStore.shared.isHidden(account: id), !rules.withoutAccounts.contains(id),
                  recentSince[id].map({ $0 <= from }) != true,
                  let box = mailboxes[id]?.first(where: { $0.role == .inbox }), let provider = provider(for: id) else { continue }
            // Set now: a second call while this one waits for the server has nothing to do.
            let before = recentSince[id]
            recentSince[id] = from
            do { try await readBack(to: from, accountID: id, box: box.id, provider: provider) }
            catch { recentSince[id] = before }
        }
    }

    private func readBack(to from: Date, accountID: UUID, box: String, provider: any MailProvider) async throws {
        guard let context else { return }
        let newer = #Predicate<MailMessage> { $0.accountID == accountID && $0.mailbox == box && $0.date >= from }
        for _ in 0..<15 {
            // Fewer than a sync brings: the sync reached further back than the days asked for.
            let count = try context.fetchCount(FetchDescriptor<MailMessage>(predicate: newer))
            guard count >= pageSize else { return }
            var first = FetchDescriptor<MailMessage>(predicate: newer, sortBy: [SortDescriptor(\.date)])
            first.fetchLimit = 1
            first.propertiesToFetch = Self.listProperties
            let oldest = try context.fetch(first).first?.date
            let remote = try await provider.messages(in: box, limit: pageSize, offset: count, before: oldest)
            let added = insert(remote, accountID: accountID)
            if added > 0 { try context.save() }
            guard added > 0, remote.count >= pageSize, let last = remote.map(\.date).min(), last >= from else { return }
        }
    }

    /// The assistant's search on the servers, for mail that is not on the device (older than what was synced).
    /// Stores what is found and returns the ids of the found messages. POP3 cannot search; it is skipped.
    func searchServers(_ query: RemoteSearch, roles: Set<MailboxRole>?, accountIDs: [UUID], limit: Int) async -> [String] {
        guard !query.isEmpty else { return [] }
        var uids: [String] = []
        for account in accounts() where accountIDs.contains(account.id) {
            guard let provider = provider(for: account.id) else { continue }
            if mailboxes[account.id] == nil { await refresh(accountID: account.id) }
            let all = mailboxes[account.id] ?? []
            let boxes = roles.map { r in all.filter { r.contains($0.role) } }
                ?? all.filter { [.inbox, .archive, .all, .sent].contains($0.role) }
            guard let found = try? await provider.search(query, in: boxes, limit: limit) else { continue }
            insert(found, accountID: account.id)
            uids += found.map { "\(account.id.uuidString)|\($0.mailbox)|\($0.remoteID)" }
        }
        try? context?.save()
        return uids
    }

    /// Looks for every message from `address` on the servers and stores what is found.
    func searchSender(_ address: String) async {
        for account in accounts() where !SettingsStore.shared.isHidden(account: account.id) {
            guard let provider = provider(for: account.id) else { continue }
            if mailboxes[account.id] == nil { await refresh(accountID: account.id) }
            if Task.isCancelled { break }
            let boxes = (mailboxes[account.id] ?? []).filter { [.inbox, .archive, .all].contains($0.role) }
            // A slow or stuck server must not keep the search running forever.
            if let found = try? await withTimeout(40, { try await provider.search(from: address, in: boxes, limit: 100) }) {
                insert(found, accountID: account.id)
            }
        }
        try? context?.save()
    }

    /// Adds messages that are not stored yet; returns how many were new.
    @discardableResult
    private func insert(_ remote: [RemoteMessage], accountID: UUID) -> Int {
        guard let context, !remote.isEmpty else { return 0 }
        let uids = remote.map { "\(accountID.uuidString)|\($0.mailbox)|\($0.remoteID)" }
        let existing = Set(((try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { uids.contains($0.uid) }))) ?? []).map(\.uid))
        let roles = Dictionary((mailboxes[accountID] ?? []).map { ($0.id, $0.messageRole) }, uniquingKeysWith: { a, _ in a })
        var added = 0
        for (r, uid) in zip(remote, uids) where !existing.contains(uid) {
            let m = MailMessage(uid: uid, accountID: accountID, remoteID: r.remoteID, mailbox: r.mailbox,
                                mailboxRole: (roles[r.mailbox] ?? .other).rawValue, fromAddress: r.fromAddress, fromName: r.fromName,
                                toAddresses: r.to, ccAddresses: r.cc, subject: r.subject, preview: r.preview,
                                date: r.date, isRead: r.isRead, isFlagged: r.isFlagged, messageIDHeader: r.messageID)
            m.hasAttachments = r.hasAttachments
            m.tags = r.keywords ?? []
            context.insert(m)
            added += 1
        }
        return added
    }

    /// An e-mail is being downloaded right now.
    var isDownloading: Bool { !loading.isEmpty }

    /// Whether opening the e-mail has to download it: no stored text yet, or files that are not in memory.
    func needsDownload(_ m: MailMessage) -> Bool {
        if !m.hasBody { return true }
        guard attachments[m.uid] == nil else { return false }
        // Also for pictures inside the text, which do not count as attachments.
        return m.hasAttachments || m.htmlBody?.range(of: "cid:", options: .caseInsensitive) != nil
    }

    /// Quietly downloads e-mails that are likely to be opened next (small ones only; files come when opened).
    func prefetch(_ messages: [MailMessage]) async {
        var ready: [(MailMessage, Download)] = []
        for m in messages where m.isLive && !m.hasBody && !m.hasAttachments && !prefetching.contains(m.uid) {
            let uid = m.uid
            prefetching.insert(uid)
            if let got = await download(m, quiet: true) { ready.append((m, got)) }
            prefetching.remove(uid)
        }
        // Written and saved together, so the list updates once for the whole batch.
        guard !ready.isEmpty else { return }
        for (m, got) in ready { store(got, in: m, quiet: true) }
        try? context?.save()
    }

    /// Downloads an e-mail. `quiet` (prefetch, background reading): files and headers are kept only when there are any,
    /// nothing is saved yet and errors are not shown, so open screens are not redrawn for it.
    /// The download goes on when the caller is cancelled: on the iPhone the page's own task is cancelled while the page
    /// slides in and does not start again, which left e-mails without their text or pictures.
    func loadBody(_ m: MailMessage, quiet: Bool = false) async {
        guard m.isLive else { return }
        let uid = m.uid
        if let running = loading[uid] {
            await running.value
            // A quiet download keeps less; it is enough when it brought the text and the files.
            if quiet || attachments[uid] != nil { return }
        }
        let task = Task {
            if let got = await download(m, quiet: quiet) {
                store(got, in: m, quiet: quiet)
                if !quiet { try? context?.save() }
                #if NAMEH_DEMO
                print("DEMO download \(uid.suffix(6)): \(got.body.attachments.count) files")
                #endif
            }
            loading[uid] = nil
        }
        loading[uid] = task
        await task.value
    }

    /// The e-mail from the server. Its files are written and its preview text is made off the main thread:
    /// for a long HTML e-mail or a large file that takes long enough to stop a scrolling list.
    private func download(_ m: MailMessage, quiet: Bool) async -> Download? {
        guard m.isLive, let provider = provider(for: m.accountID) else { return nil }
        let (accountID, uid, needsPreview) = (m.accountID, m.uid, m.preview.isEmpty)
        do {
            let fetched = try await provider.body(of: m.remoteID, in: m.mailbox)
            return await Task.detached(priority: .userInitiated) {
                var body = fetched
                body.attachments = body.attachments.map { Self.writeTemporary($0, uid: uid) }
                let preview = needsPreview ? String(MailMessage.text(plain: body.plain, html: body.html).collapsedWhitespace.prefix(220)) : ""
                let shown = PreparedMail.shownInText(body.html)
                return Download(body: body, preview: preview,
                                hasFiles: body.attachments.contains { !PreparedMail.isShown($0, in: shown) },
                                unsubscribe: body.headerText.map(Unsubscribe.stored(fromHeaders:)))
            }.value
        } catch is CancellationError {
            return nil
        } catch {
            if !quiet { errors[accountID] = error.localizedDescription }
            return nil
        }
    }

    private struct Download: Sendable {
        var body: MessageBody
        var preview: String
        /// It has files besides the pictures its text shows.
        var hasFiles: Bool
        /// How to leave its mailing list; nil when the headers did not come along.
        var unsubscribe: String?
    }

    private func store(_ got: Download, in m: MailMessage, quiet: Bool) {
        let (body, preview, hasFiles) = (got.body, got.preview, got.hasFiles)
        // A sync may have removed the e-mail while its body was loading.
        guard m.isLive else { return }
        let uid = m.uid
        // Unchanged text is not written again, so an open e-mail does not reload its page.
        if m.plainBody != body.plain { m.plainBody = body.plain }
        if m.htmlBody != body.html { m.htmlBody = body.html }
        if let raw = body.raw { m.rawSource = raw }
        // Pictures that are part of the text do not make it an e-mail with attachments.
        if !body.attachments.isEmpty, m.hasAttachments != hasFiles { m.hasAttachments = hasFiles }
        if m.preview.isEmpty, !preview.isEmpty { m.preview = preview }
        if let list = got.unsubscribe, m.unsubscribe != list { m.unsubscribe = list }
        if !quiet || !body.attachments.isEmpty { attachments[uid] = body.attachments }
        if !quiet || body.signature != nil || body.encrypted {
            technical[uid] = MessageTechnical(headerText: body.headerText, signature: body.signature, encrypted: body.encrypted)
        }
    }

    /// Loads the header block for the technical details when the body did not bring it (Outlook, JMAP).
    func loadHeaders(_ m: MailMessage) async {
        if technical[m.uid]?.headerText != nil { return }
        guard let provider = provider(for: m.accountID) else { return }
        do {
            let text = try await provider.headerText(of: m.remoteID, in: m.mailbox)
            // IMAP, Gmail and POP3 bring the headers with the whole message: fetch it when it was shown from storage.
            if text == nil { await loadBody(m); return }
            var info = technical[m.uid] ?? MessageTechnical()
            info.headerText = text
            technical[m.uid] = info
        } catch {
            errors[m.accountID] = error.localizedDescription
        }
    }

    /// Asks for the headers once when the text came without them (Outlook, JMAP), to know whether the e-mail belongs to
    /// a list. Other servers send them with the text; nothing is downloaded again for this.
    func loadUnsubscribe(_ m: MailMessage) async {
        guard m.isLive, m.unsubscribe == nil, !m.isOutgoing, let provider = provider(for: m.accountID),
              let text = try? await provider.headerText(of: m.remoteID, in: m.mailbox), m.isLive else { return }
        m.unsubscribe = Unsubscribe.stored(fromHeaders: text)
        var info = technical[m.uid] ?? MessageTechnical()
        info.headerText = text
        technical[m.uid] = info
    }

    private nonisolated static func writeTemporary(_ attachment: MailAttachment, uid: String) -> MailAttachment {
        var a = attachment
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("attachments", isDirectory: true)
            .appendingPathComponent(String(uid.hashValue.magnitude), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safeName = a.filename.replacingOccurrences(of: "/", with: "_")
        let url = folder.appendingPathComponent(safeName.isEmpty ? "attachment" : safeName)
        if (try? a.data.write(to: url)) != nil { a.fileURL = url }
        return a
    }

    // MARK: Actions (optimistic: local change first, server in background)

    private func remote(_ m: MailMessage, _ action: @escaping (any MailProvider) async throws -> Void) {
        guard let provider = provider(for: m.accountID) else { return }
        let accountID = m.accountID
        Task {
            do { try await action(provider) }
            catch { self.errors[accountID] = error.localizedDescription }
        }
    }

    func setRead(_ m: MailMessage, _ read: Bool) {
        guard m.isRead != read else { return }
        m.isRead = read
        try? context?.save()
        let (id, box) = (m.remoteID, m.mailbox)
        remote(m) { try await $0.setFlags(id, in: box, read: read, flagged: nil) }
    }

    func toggleFlag(_ m: MailMessage) {
        m.isFlagged.toggle()
        try? context?.save()
        let (id, box, flagged) = (m.remoteID, m.mailbox, m.isFlagged)
        remote(m) { try await $0.setFlags(id, in: box, read: nil, flagged: flagged) }
    }

    /// What the server stores for a tag: Gmail labels and Outlook categories use the name, IMAP/JMAP the keyword.
    func tagValue(_ tag: MailTag, accountID: UUID) -> String {
        switch account(accountID)?.kind {
        case .gmail, .microsoft: tag.name
        default: tag.keyword
        }
    }

    func hasTag(_ m: MailMessage, _ tag: MailTag) -> Bool {
        m.tags.contains { $0.caseInsensitiveCompare(tag.keyword) == .orderedSame || $0.caseInsensitiveCompare(tag.name) == .orderedSame }
    }

    func setTag(_ tag: MailTag, on: Bool, for m: MailMessage) {
        let value = tagValue(tag, accountID: m.accountID)
        m.tags.removeAll { $0.caseInsensitiveCompare(tag.keyword) == .orderedSame || $0.caseInsensitiveCompare(tag.name) == .orderedSame }
        if on { m.tags.append(value) }
        try? context?.save()
        let (id, box, all, uid) = (m.remoteID, m.mailbox, m.tags, m.uid)
        // A sync that started before the change must not put the old tags back.
        pendingTags.insert(uid)
        guard let provider = provider(for: m.accountID) else { pendingTags.remove(uid); return }
        let accountID = m.accountID
        Task {
            do { try await provider.setTag(id, in: box, tag: tag, on: on, all: all) }
            catch { self.errors[accountID] = error.localizedDescription }
            self.pendingTags.remove(uid)
        }
    }

    func delete(_ m: MailMessage) { delete([m]) }
    func archive(_ m: MailMessage) { archive([m]) }
    func move(_ m: MailMessage, to destination: String) { move([m], to: destination) }

    func delete(_ list: [MailMessage]) {
        let title = list.count == 1 ? String(app: "Deleted") : String(app: "\(list.count) messages deleted")
        withUndo(list, title: title) { store, m in
            let trash = store.mailboxes[m.accountID]?.first { $0.role == .trash }?.id
            let (id, box) = (m.remoteID, m.mailbox)
            store.remote(m) { try await $0.delete(id, in: box, trash: trash) }
        }
    }

    func archive(_ list: [MailMessage]) {
        var ok: [MailMessage] = []
        for m in list {
            if archiveTarget(m.accountID) != nil { ok.append(m) }
            else { errors[m.accountID] = String(app: "This account has no Archive folder.") }
        }
        let title = ok.count == 1 ? String(app: "Archived") : String(app: "\(ok.count) messages archived")
        withUndo(ok, title: title) { store, m in
            guard let target = store.archiveTarget(m.accountID) else { return }
            let (id, box) = (m.remoteID, m.mailbox)
            store.remote(m) { try await $0.move(id, from: box, to: target) }
        }
    }

    func move(_ list: [MailMessage], to destination: String) {
        let title = list.count == 1 ? String(app: "Moved") : String(app: "\(list.count) messages moved")
        withUndo(list, title: title) { store, m in
            let (id, box) = (m.remoteID, m.mailbox)
            store.remote(m) { try await $0.move(id, from: box, to: destination) }
        }
    }

    private func archiveTarget(_ accountID: UUID) -> String? {
        account(accountID)?.kind == .gmail ? "" : mailboxes[accountID]?.first { $0.role == .archive || $0.role == .all }?.id
    }

    /// Hides the messages at once; the server is changed (and the local copies removed) when the undo time is over.
    private func withUndo(_ list: [MailMessage], title: String, commit: @escaping (MailStore, MailMessage) -> Void) {
        guard !list.isEmpty else { return }
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            for m in list where m.isLive {
                commit(self, m)
                self.hiddenUIDs.remove(m.uid)
                self.context?.delete(m)
            }
            try? self.context?.save()
        }
        guard undoSeconds > 0 else { finish(); return }
        let uids = list.map(\.uid)
        hiddenUIDs.formUnion(uids)
        let id = UUID()
        let seconds = undoSeconds
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.commitPending(id)
        }
        pending[id] = PendingChange(finish: finish, task: task)
        undoBanner = UndoBanner(id: id, title: title, deadline: .now.addingTimeInterval(TimeInterval(seconds))) { [weak self] in
            guard let self, let change = self.pending.removeValue(forKey: id) else { return }
            change.task.cancel()
            self.hiddenUIDs.subtract(uids)
        }
    }

    private func commitPending(_ id: UUID) {
        guard let change = pending.removeValue(forKey: id) else { return }
        change.finish()
        if undoBanner?.id == id { undoBanner = nil }
    }

    /// Carries out everything still waiting (the app is going to the background).
    func flushPending() {
        for id in Array(pending.keys) {
            pending[id]?.task.cancel()
            commitPending(id)
        }
        undoBanner = nil
    }

    /// Sends after `delay` seconds unless the user taps Undo; then the message reopens in the composer.
    /// `outboxID`: the composer's kept copy of the e-mail; it stays on the device during the wait (so the e-mail
    /// survives the app stopping) and becomes the outbox entry when it is sent.
    func scheduleSend(_ message: OutgoingMessage, accountID: UUID, delay: Int, reopen: ComposeContext, outboxID: UUID? = nil) {
        let id = UUID()
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.pending.removeValue(forKey: id)
            if self.undoBanner?.id == id { self.undoBanner = nil }
            do {
                try await Outbox.shared.send(message, accountID: accountID, id: outboxID)
            } catch {
                self.sendFailed(error)
            }
        }
        pending[id] = PendingChange(finish: {
            // Leaving the app: it goes out now, and stays in the outbox if that fails.
            Task { try? await Outbox.shared.send(message, accountID: accountID, id: outboxID) }
        }, task: task)
        undoBanner = UndoBanner(id: id, title: String(app: "Sending…"), deadline: .now.addingTimeInterval(TimeInterval(delay))) { [weak self] in
            guard let self, let change = self.pending.removeValue(forKey: id) else { return }
            change.task.cancel()
            // The composer opens again and keeps its own copy from here on.
            if let outboxID { Outbox.shared.dropUnfinished(outboxID) }
            self.reopenCompose = reopen
        }
    }

    /// E-mails that were being written when the app last stopped (now in Drafts, or still on this device when that
    /// did not work): the bar offers to go on writing (one e-mail) or opens Drafts (several).
    func unfinishedFound(_ items: [Outbox.Item], savedInDrafts: Bool) {
        guard let first = items.first else { return }
        let one = items.count == 1 ? first : nil
        let title: String
        if savedInDrafts {
            title = one != nil ? String(app: "An e-mail you were writing was saved in Drafts.")
                               : String(app: "\(items.count) e-mails you were writing were saved in Drafts.")
        } else {
            title = one != nil ? String(app: "An e-mail you were writing was kept.")
                               : String(app: "\(items.count) e-mails you were writing were kept.")
        }
        var context: ComposeContext?
        if let one {
            var c = ComposeContext()
            c.accountID = one.accountID
            c.to = one.message.to.joined(separator: ", ")
            c.cc = one.message.cc.joined(separator: ", ")
            c.bcc = one.message.bcc.joined(separator: ", ")
            c.subject = one.message.subject
            c.body = one.message.body
            c.inReplyTo = one.message.inReplyTo
            c.messageID = one.message.messageID
            c.attachments = one.message.attachments + one.message.inlineImages.map {
                OutgoingPart(filename: $0.filename, mimeType: $0.mimeType, data: $0.data)
            }
            c.restored = true
            context = c
        }
        undoBanner = UndoBanner(id: UUID(), title: title, deadline: .now.addingTimeInterval(30),
                                actionTitle: one != nil ? String(app: "Continue writing") : String(app: "Drafts")) { [weak self] in
            guard let self else { return }
            if let context {
                // Taken from this device too, when it is still here (the composer keeps it from now on).
                if let one { Outbox.shared.dropUnfinished(one.id) }
                self.reopenCompose = context
            } else {
                self.showDrafts(accountID: first.accountID)
            }
        }
    }

    /// Opens the account's Drafts folder.
    func showDrafts(accountID: UUID) {
        guard let box = mailboxes[accountID]?.first(where: { $0.role == .drafts }) else { return }
        NotificationRouter.shared.tab = .mail
        visit(.mailbox(account: accountID, id: box.id, role: .drafts))
    }

    /// A message could not be sent: it waits in the outbox; the bar says why and opens the outbox.
    func sendFailed(_ error: Error) {
        undoBanner = UndoBanner(id: UUID(),
                                title: String(app: "Not sent: \(error.localizedDescription) It is waiting in the Outbox."),
                                deadline: .now.addingTimeInterval(20), actionTitle: String(app: "Outbox")) {
            NotificationRouter.shared.showOutbox = true
        }
    }

    /// Sends right away, without the outbox (meeting answers; the composer goes through `Outbox`).
    func send(_ message: OutgoingMessage, accountID: UUID) async throws {
        guard let provider = provider(for: accountID) else { throw MailError.missingCredentials }
        try await provider.send(message)
        refreshSent(accountID: accountID)
    }

    /// Puts the copy of an e-mail that already went out into Sent (see `SentCopyError`).
    func saveSentCopy(_ message: OutgoingMessage, accountID: UUID) async throws {
        guard let provider = provider(for: accountID) else { throw MailError.missingCredentials }
        try await provider.saveSentCopy(message)
        refreshSent(accountID: accountID)
    }

    /// Account and Message-ID of the drafts being uploaded right now.
    @ObservationIgnored private var draftsBeingSaved: Set<String> = []

    /// Saves the e-mail in the account's Drafts folder. An earlier copy of the same e-mail (same Message-ID) is
    /// removed once the new one is there, so saving again replaces it instead of adding another draft.
    func saveDraft(_ message: OutgoingMessage, accountID: UUID) async throws {
        // Two saves of the same e-mail at once (closing the Mac window both leaves the scene and closes the composer)
        // would each upload a copy before seeing the other's. They wait for each other, so the later one replaces
        // the earlier.
        let key = message.messageID.map { "\(accountID.uuidString) \($0)" }
        if let key {
            while draftsBeingSaved.contains(key) { try? await Task.sleep(for: .milliseconds(150)) }
            draftsBeingSaved.insert(key)
        }
        defer { if let key { draftsBeingSaved.remove(key) } }
        guard let provider = provider(for: accountID) else { throw MailError.missingCredentials }
        if mailboxes[accountID] == nil { await refresh(accountID: accountID) }
        let drafts = mailboxes[accountID]?.first { $0.role == .drafts }
        let earlier = message.messageID.map { draftCopies(of: $0, accountID: accountID) } ?? []
        try await provider.saveDraft(message, draftsMailbox: drafts?.id)
        await removeQuietly(earlier, provider: provider)
        if let drafts { try? await sync(accountID: accountID, mailbox: drafts, provider: provider) }
    }

    /// Removes the drafts of an e-mail (it was sent, or the user threw it away).
    func removeDrafts(messageID: String, accountID: UUID) async {
        let copies = draftCopies(of: messageID, accountID: accountID)
        guard !copies.isEmpty, let provider = provider(for: accountID) else { return }
        await removeQuietly(copies, provider: provider)
    }

    /// The copies of a draft on this device (same Message-ID) in the account's Drafts folder.
    private func draftCopies(of messageID: String, accountID: UUID) -> [MailMessage] {
        guard let context else { return [] }
        let role = MailboxRole.drafts.rawValue
        let bare = messageID.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        guard !bare.isEmpty else { return [] }
        let found = (try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate {
            $0.accountID == accountID && $0.mailboxRole == role }))) ?? []
        return found.filter { ($0.messageIDHeader ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) == bare }
    }

    /// Deletes for good, on the server and here, without an undo bar (copies of drafts).
    private func removeQuietly(_ list: [MailMessage], provider: any MailProvider) async {
        guard let context, !list.isEmpty else { return }
        for m in list {
            let remoteID = m.remoteID, box = m.mailbox
            try? await provider.delete(remoteID, in: box, trash: nil)
            context.delete(m)
        }
        try? context.save()
    }

    /// Verifies credentials before an account is saved.
    static func testConnection(_ snapshot: AccountSnapshot) async throws {
        let provider = MailProviderFactory.make(snapshot)
        defer { Task { await provider.close() } }
        try await withTimeout(15) { _ = try await provider.mailboxes() }
    }
}

/// What the undo bar shows. `action` runs when its button is tapped.
struct UndoBanner: Identifiable {
    let id: UUID
    var title: String
    var deadline: Date
    var actionTitle = String(app: "Undo")
    var action: () -> Void
}

private struct PendingChange {
    var finish: () -> Void
    var task: Task<Void, Never>
}
