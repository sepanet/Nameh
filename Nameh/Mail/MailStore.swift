import Foundation
import SwiftData
import Observation

enum MailboxSelection: Hashable {
    case allInboxes
    case flagged
    case mailbox(account: UUID, id: String, role: MailboxRole)
}

/// Owns providers, syncs remote mailboxes into SwiftData and performs user actions optimistically.
@Observable
@MainActor
final class MailStore {
    var selection: MailboxSelection? = .allInboxes
    var mailboxes: [UUID: [RemoteMailbox]] = [:]
    var syncing: Set<UUID> = []
    var errors: [UUID: String] = [:]
    var attachments: [String: [MailAttachment]] = [:]

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var providers: [UUID: any MailProvider] = [:]
    private let pageSize = 60

    func attach(_ context: ModelContext) {
        self.context = context
    }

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
        providers[accountID] = nil
        errors[accountID] = nil
    }

    func removeAccount(_ account: MailAccount) {
        guard let context else { return }
        let id = account.id
        Keychain.delete(account.secretKey)
        if let messages = try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.accountID == id })) {
            messages.forEach(context.delete)
        }
        context.delete(account)
        try? context.save()
        providers[id] = nil
        mailboxes[id] = nil
        errors[id] = nil
    }

    // MARK: Sync

    func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for account in accounts() {
                let id = account.id
                group.addTask { await self.refresh(accountID: id) }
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
        guard case .mailbox(let accountID, let id, _) = selection,
              let box = mailboxes[accountID]?.first(where: { $0.id == id }),
              let provider = provider(for: accountID) else { return }
        do { try await sync(accountID: accountID, mailbox: box, provider: provider) }
        catch { errors[accountID] = error.localizedDescription }
    }

    func refresh(accountID: UUID) async {
        guard let provider = provider(for: accountID) else { return }
        syncing.insert(accountID)
        defer { syncing.remove(accountID) }
        do {
            let boxes = RemoteMailbox.organize(try await provider.mailboxes())
            mailboxes[accountID] = boxes
            var targets = boxes.filter { $0.role == .inbox }
            if case .mailbox(let a, let id, _) = selection, a == accountID,
               let box = boxes.first(where: { $0.id == id }), box.role != .inbox {
                targets.append(box)
            }
            for box in targets { try await sync(accountID: accountID, mailbox: box, provider: provider) }
            errors[accountID] = nil
        } catch {
            errors[accountID] = error.localizedDescription
        }
    }

    private func sync(accountID: UUID, mailbox: RemoteMailbox, provider: any MailProvider) async throws {
        let remote = try await provider.messages(in: mailbox.id, limit: pageSize)
        guard let context else { return }
        let prefix = "\(accountID.uuidString)|\(mailbox.id)|"
        let uids = remote.map { prefix + $0.remoteID }
        let existing = try context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { uids.contains($0.uid) }))
        var byUID = Dictionary(existing.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })

        for (r, uid) in zip(remote, uids) {
            if let m = byUID[uid] {
                m.isRead = r.isRead
                m.isFlagged = r.isFlagged
                if !m.hasBody, !r.preview.isEmpty { m.preview = r.preview }
            } else {
                let m = MailMessage(uid: uid, accountID: accountID, remoteID: r.remoteID, mailbox: mailbox.id,
                                    mailboxRole: mailbox.role.rawValue, fromAddress: r.fromAddress, fromName: r.fromName,
                                    toAddresses: r.to, ccAddresses: r.cc, subject: r.subject, preview: r.preview,
                                    date: r.date, isRead: r.isRead, isFlagged: r.isFlagged, messageIDHeader: r.messageID)
                context.insert(m)
                byUID[uid] = m
            }
        }

        // Remove messages deleted on the server (only inside the window we just fetched).
        let keep = Set(uids)
        let oldest = remote.map(\.date).min() ?? .distantPast
        let boxID = mailbox.id
        let local = try context.fetch(FetchDescriptor<MailMessage>(
            predicate: #Predicate { $0.accountID == accountID && $0.mailbox == boxID }))
        for m in local where !keep.contains(m.uid) && m.date >= oldest {
            context.delete(m)
        }
        try context.save()

        // Prefetch the newest bodies so previews, translation and AI work instantly.
        let needBodies = uids.prefix(12).compactMap { byUID[$0] }.filter { !$0.hasBody && $0.preview.isEmpty }
        for m in needBodies { await loadBody(m) }
    }

    func loadBody(_ m: MailMessage) async {
        guard let provider = provider(for: m.accountID) else { return }
        do {
            var body = try await provider.body(of: m.remoteID, in: m.mailbox)
            m.plainBody = body.plain
            m.htmlBody = body.html
            if m.preview.isEmpty { m.preview = String(m.bodyText.collapsedWhitespace.prefix(220)) }
            body.attachments = body.attachments.map { Self.writeTemporary($0, uid: m.uid) }
            attachments[m.uid] = body.attachments
            try? context?.save()
        } catch {
            errors[m.accountID] = error.localizedDescription
        }
    }

    private static func writeTemporary(_ attachment: MailAttachment, uid: String) -> MailAttachment {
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

    func delete(_ m: MailMessage) {
        let trash = mailboxes[m.accountID]?.first { $0.role == .trash }?.id
        let (id, box) = (m.remoteID, m.mailbox)
        remote(m) { try await $0.delete(id, in: box, trash: trash) }
        context?.delete(m)
        try? context?.save()
    }

    func archive(_ m: MailMessage) {
        let isGmail = account(m.accountID)?.kind == .gmail
        let target = isGmail ? "" : mailboxes[m.accountID]?.first { $0.role == .archive || $0.role == .all }?.id
        guard let target else {
            errors[m.accountID] = String(localized: "This account has no Archive folder.")
            return
        }
        move(m, to: target)
    }

    func move(_ m: MailMessage, to destination: String) {
        let (id, box) = (m.remoteID, m.mailbox)
        remote(m) { try await $0.move(id, from: box, to: destination) }
        context?.delete(m)
        try? context?.save()
    }

    func send(_ message: OutgoingMessage, accountID: UUID) async throws {
        guard let provider = provider(for: accountID) else { throw MailError.missingCredentials }
        try await provider.send(message)
    }

    func saveDraft(_ message: OutgoingMessage, accountID: UUID) async throws {
        guard let provider = provider(for: accountID) else { throw MailError.missingCredentials }
        if mailboxes[accountID] == nil { await refresh(accountID: accountID) }
        let drafts = mailboxes[accountID]?.first { $0.role == .drafts }?.id
        try await provider.saveDraft(message, draftsMailbox: drafts)
        if let drafts, let box = mailboxes[accountID]?.first(where: { $0.id == drafts }) {
            try? await sync(accountID: accountID, mailbox: box, provider: provider)
        }
    }

    /// Verifies credentials before an account is saved.
    static func testConnection(_ snapshot: AccountSnapshot) async throws {
        try await withTimeout(15) { _ = try await MailProviderFactory.make(snapshot).mailboxes() }
    }
}
