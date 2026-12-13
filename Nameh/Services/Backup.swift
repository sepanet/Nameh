import Foundation
import SwiftData
import CryptoKit
import CommonCrypto
import Security
import UIKit

enum AutoBackupInterval: String, Codable, CaseIterable, Identifiable {
    case off, daily, weekly
    var id: String { rawValue }
    var seconds: TimeInterval? {
        switch self {
        case .off: nil
        case .daily: 86400
        case .weekly: 7 * 86400
        }
    }
}

// MARK: - File contents

struct BackupFile: Codable {
    var format = "nameh-backup"
    var version = 1
    var created = Date()
    var appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    var device = ""
    var settings: SettingsData
    var accounts: [AccountRecord]
    var tasks: [TaskRecord]
    /// Messages with notes, translations or summaries (all mail lives on the server), plus every POP3 message.
    var messages: [MessageRecord]
    var chats: [SavedChat]
    var notes: [NoteRecord]? = nil
    /// Report entries.
    var journal: [JournalRecord]? = nil
    /// The AI memory: what it knows about the user and the open task suggestions.
    var memory: MemoryState? = nil
    /// Report timers that were running (not logged as an entry yet).
    var timers: [ReportTimer]? = nil
    /// Passwords and API keys; only written into password-protected backups.
    var secrets: [String: String]?

    struct NoteRecord: Codable {
        var id: UUID
        var title, plainText: String
        var content: Data?
        var createdAt, updatedAt: Date
        var pinned: Bool
        var folder: String? = nil
        var deletedAt: Date? = nil
    }

    struct JournalRecord: Codable {
        var id: UUID
        var start, end: Date
        var title, note: String
        var categoryID: UUID?
        var links: String? = nil
        var createdAt: Date? = nil
    }

    struct AccountRecord: Codable {
        var id: UUID
        var displayName, email, username, kind: String
        var incomingHost: String, incomingPort: Int, incomingSecurity: String
        var outgoingHost: String, outgoingPort: Int, outgoingSecurity: String
        var jmapSessionURL, signature, colorHex: String
        var sortOrder: Int
    }

    struct TaskRecord: Codable {
        var id: UUID
        var title, notes: String
        var dueDate: Date?
        var isDone: Bool
        var priority: Int
        var createdAt: Date
        var sourceMessageUID, sourceSubject: String?
        var category: String
        var isCancelled: Bool? = nil
        var importance: Double? = nil
        var completedAt: Date? = nil
        var deletedAt: Date? = nil
    }

    struct CommentRecord: Codable {
        var id: UUID
        var text: String
        var createdAt: Date
        var deletedAt: Date? = nil
    }

    struct MessageRecord: Codable {
        var uid: String
        var accountID: UUID
        var remoteID, mailbox, mailboxRole, fromAddress, fromName: String
        var to, cc: [String]
        var subject, preview: String
        var date: Date
        var isRead, isFlagged, hasAttachments: Bool
        var messageID: String?
        var translatedText, translatedLanguage, aiSummary: String?
        var comments: [CommentRecord]
        var plainBody, htmlBody: String?
        var raw: Data?
        var tags: [String]? = nil
        var translatedHTML: String? = nil
    }
}

enum BackupError: LocalizedError {
    case notABackup, wrongPassword, needsPassword
    var errorDescription: String? {
        switch self {
        case .notABackup: String(localized: "This file is not a Nameh backup.")
        case .wrongPassword: String(localized: "The password is not correct.")
        case .needsPassword: String(localized: "This backup is protected with a password.")
        }
    }
}

// MARK: - Service

@MainActor @Observable
final class BackupService {
    static let shared = BackupService()

    var busy = false
    var progress: Double?
    var status = ""

    static let fileExtension = "nameh"
    private static let magic = Data("NAMEHENC1".utf8)

    /// Documents/Backups – visible in the Files app under On My iPhone › Nameh.
    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var savedBackups: [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension == fileExtension }
            .sorted { (date($0) ?? .distantPast) > (date($1) ?? .distantPast) }
    }

    static func date(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    var lastAutoBackup: Date? {
        get { UserDefaults.standard.object(forKey: "backup.lastAuto") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "backup.lastAuto") }
    }

    // MARK: Create

    func makeFile(context: ModelContext, includeSecrets: Bool) -> BackupFile {
        let settings = SettingsStore.shared.data
        let accounts = (try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let pop3 = Set(accounts.filter { $0.kind == .pop3 }.map(\.id))
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>())) ?? []
        let messages = ((try? context.fetch(FetchDescriptor<MailMessage>())) ?? []).filter {
            pop3.contains($0.accountID) || !$0.comments.isEmpty || $0.translatedText != nil || $0.translatedHTML != nil
                || $0.aiSummary != nil || !$0.tags.isEmpty
        }

        var secrets: [String: String]?
        if includeSecrets {
            var keys = accounts.map(\.secretKey)
            keys += settings.aiProviders.map(\.keychainKey)
            keys += settings.mcpServers.map(\.tokenKey)
            keys += settings.translators.map(\.keychainKey)
            keys += SpeechEngine.allCases.map(\.keychainKey)
            keys += settings.davAccounts.map(\.secretKey)
            keys.append(PushService.tokenKey)
            secrets = Dictionary(keys.compactMap { k in Keychain.get(k).map { (k, $0) } }, uniquingKeysWith: { a, _ in a })
        }

        var file = BackupFile(
            settings: settings,
            accounts: accounts.map {
                .init(id: $0.id, displayName: $0.displayName, email: $0.email, username: $0.username, kind: $0.kindRaw,
                      incomingHost: $0.incomingHost, incomingPort: $0.incomingPort, incomingSecurity: $0.incomingSecurityRaw,
                      outgoingHost: $0.outgoingHost, outgoingPort: $0.outgoingPort, outgoingSecurity: $0.outgoingSecurityRaw,
                      jmapSessionURL: $0.jmapSessionURL, signature: $0.signature, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
            },
            tasks: tasks.map {
                .init(id: $0.id, title: $0.title, notes: $0.notes, dueDate: $0.dueDate, isDone: $0.isDone, priority: $0.priority,
                      createdAt: $0.createdAt, sourceMessageUID: $0.sourceMessageUID, sourceSubject: $0.sourceSubject, category: $0.category,
                      isCancelled: $0.isCancelled ? true : nil, importance: $0.importance, completedAt: $0.completedAt,
                      deletedAt: $0.deletedAt)
            },
            messages: messages.map { m in
                let full = pop3.contains(m.accountID)
                return .init(uid: m.uid, accountID: m.accountID, remoteID: m.remoteID, mailbox: m.mailbox, mailboxRole: m.mailboxRole,
                             fromAddress: m.fromAddress, fromName: m.fromName, to: m.toAddresses, cc: m.ccAddresses,
                             subject: m.subject, preview: m.preview, date: m.date, isRead: m.isRead, isFlagged: m.isFlagged,
                             hasAttachments: m.hasAttachments, messageID: m.messageIDHeader,
                             translatedText: m.translatedText, translatedLanguage: m.translatedLanguage, aiSummary: m.aiSummary,
                             comments: m.comments.map { .init(id: $0.id, text: $0.text, createdAt: $0.createdAt, deletedAt: $0.deletedAt) },
                             plainBody: full ? m.plainBody : nil, htmlBody: full ? m.htmlBody : nil, raw: full ? m.rawSource : nil,
                             tags: m.tags.isEmpty ? nil : m.tags, translatedHTML: m.translatedHTML)
            },
            chats: ChatArchive.shared.chats,
            secrets: secrets)
        file.device = UIDevice.current.name
        file.notes = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).map {
            .init(id: $0.id, title: $0.title, plainText: $0.plainText, content: $0.content,
                  createdAt: $0.createdAt, updatedAt: $0.updatedAt, pinned: $0.pinned, folder: $0.folder.isEmpty ? nil : $0.folder,
                  deletedAt: $0.deletedAt)
        }
        file.journal = ((try? context.fetch(FetchDescriptor<JournalEntry>())) ?? []).map {
            .init(id: $0.id, start: $0.start, end: $0.end, title: $0.title, note: $0.note, categoryID: $0.categoryID,
                  links: $0.linksJSON.isEmpty ? nil : $0.linksJSON, createdAt: $0.createdAt)
        }
        file.memory = MemoryService.shared.state
        file.timers = ReportTimers.shared.running
        // When something new is stored on the device, it is added here and in `restore` (see CLAUDE.md).
        return file
    }

    /// Writes a backup to Documents/Backups and returns its URL. A password encrypts the whole file (AES-256-GCM).
    func create(context: ModelContext, password: String?, includeSecrets: Bool, automatic: Bool = false) throws -> URL {
        let file = makeFile(context: context, includeSecrets: includeSecrets && !(password ?? "").isEmpty)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(file)
        if let password, !password.isEmpty { data = try Self.encrypt(data, password: password) }

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = f.string(from: .now)
        let name = "Nameh-\(automatic ? "auto" : "backup")-\(stamp).\(Self.fileExtension)"
        let url = Self.folder.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    /// Runs when the chosen interval has passed. Automatic backups never contain passwords; the newest 5 are kept.
    func autoBackupIfDue(context: ModelContext?) {
        guard let context, let interval = SettingsStore.shared.data.autoBackup.seconds else { return }
        if let last = lastAutoBackup, Date.now.timeIntervalSince(last) < interval { return }
        guard (try? create(context: context, password: nil, includeSecrets: false, automatic: true)) != nil else { return }
        lastAutoBackup = .now
        let autos = Self.savedBackups.filter { $0.lastPathComponent.hasPrefix("Nameh-auto-") }
        for old in autos.dropFirst(5) { try? FileManager.default.removeItem(at: old) }
    }

    // MARK: Read & restore

    static func isEncrypted(_ data: Data) -> Bool { data.starts(with: magic) }

    static func read(_ url: URL, password: String?) throws -> BackupFile {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var data = try Data(contentsOf: url)
        if isEncrypted(data) {
            guard let password, !password.isEmpty else { throw BackupError.needsPassword }
            data = try decrypt(data, password: password)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(BackupFile.self, from: data), file.format == "nameh-backup" else {
            throw BackupError.notABackup
        }
        return file
    }

    struct RestoreOptions {
        var settings = true
        var accounts = true
        var tasks = true
        var notes = true
        var reports = true
        var messages = true
        var chats = true
        var memory = true
    }

    /// Adds what is missing and updates what exists; nothing on the device is deleted.
    /// Keeps one account per login (same protocol, address and username); the copy with the most downloaded mail stays.
    func removeDuplicateAccounts(context: ModelContext, mail: MailStore) {
        let accounts = (try? context.fetch(FetchDescriptor<MailAccount>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let groups = Dictionary(grouping: accounts) { "\($0.kindRaw)|\($0.email.lowercased())|\($0.username.lowercased())" }
        for (_, list) in groups where list.count > 1 {
            func count(_ a: MailAccount) -> Int {
                let id = a.id
                return (try? context.fetchCount(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.accountID == id }))) ?? 0
            }
            let keep = list.max { count($0) < count($1) } ?? list[0]
            for extra in list where extra.id != keep.id { mail.removeAccount(extra) }
        }
    }

    func restore(_ file: BackupFile, options: RestoreOptions, context: ModelContext, mail: MailStore) {
        if options.settings {
            SettingsStore.shared.data = file.settings
        }
        if let secrets = file.secrets {
            for (k, v) in secrets { Keychain.set(v, for: k) }
        }

        if options.accounts {
            let existing = (try? context.fetch(FetchDescriptor<MailAccount>())) ?? []
            func same(_ a: MailAccount, _ r: BackupFile.AccountRecord) -> Bool {
                a.kindRaw == r.kind && a.email.lowercased() == r.email.lowercased() && a.username.lowercased() == r.username.lowercased()
            }
            for r in file.accounts {
                // The same account added again on this device has another id: update it instead of adding a copy.
                let a = existing.first { $0.id == r.id } ?? existing.first { same($0, r) } ?? { () -> MailAccount in
                    let a = MailAccount(id: r.id, displayName: r.displayName, email: r.email, kind: .imap)
                    context.insert(a)
                    return a
                }()
                a.displayName = r.displayName; a.email = r.email; a.username = r.username; a.kindRaw = r.kind
                a.incomingHost = r.incomingHost; a.incomingPort = r.incomingPort; a.incomingSecurityRaw = r.incomingSecurity
                a.outgoingHost = r.outgoingHost; a.outgoingPort = r.outgoingPort; a.outgoingSecurityRaw = r.outgoingSecurity
                a.jmapSessionURL = r.jmapSessionURL; a.signature = r.signature; a.colorHex = r.colorHex; a.sortOrder = r.sortOrder
                mail.resetProvider(a.id)
            }
            try? context.save()
            removeDuplicateAccounts(context: context, mail: mail)
        }

        if options.tasks {
            let existing = Dictionary(((try? context.fetch(FetchDescriptor<TaskItem>())) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for r in file.tasks {
                let t = existing[r.id] ?? { () -> TaskItem in
                    let t = TaskItem(title: r.title)
                    t.id = r.id
                    context.insert(t)
                    return t
                }()
                t.title = r.title; t.notes = r.notes; t.dueDate = r.dueDate; t.isDone = r.isDone; t.priority = r.priority
                t.createdAt = r.createdAt; t.sourceMessageUID = r.sourceMessageUID; t.sourceSubject = r.sourceSubject; t.category = r.category; t.isCancelled = r.isCancelled ?? false
                if let v = r.importance { t.importance = v }
                if let v = r.completedAt { t.completedAt = v }
                t.deletedAt = r.deletedAt
            }
        }

        if options.notes {
            let notes = Dictionary(((try? context.fetch(FetchDescriptor<Note>())) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for r in file.notes ?? [] {
                let n = notes[r.id] ?? { () -> Note in
                    let n = Note()
                    n.id = r.id
                    context.insert(n)
                    return n
                }()
                // Merge: the newer version wins.
                guard notes[r.id] == nil || r.updatedAt > n.updatedAt else { continue }
                n.title = r.title; n.plainText = r.plainText; n.content = r.content
                n.createdAt = r.createdAt; n.updatedAt = r.updatedAt; n.pinned = r.pinned; n.folder = r.folder ?? ""
                n.deletedAt = r.deletedAt
            }
        }

        if options.reports {
            let entries = Set(((try? context.fetch(FetchDescriptor<JournalEntry>())) ?? []).map(\.id))
            for r in file.journal ?? [] where !entries.contains(r.id) {
                let e = JournalEntry(start: r.start, end: r.end, title: r.title, note: r.note, categoryID: r.categoryID)
                e.id = r.id
                e.linksJSON = r.links ?? ""
                if let created = r.createdAt { e.createdAt = created }
                context.insert(e)
            }
            // Entries whose category is not in the restored list fall back to the first category; keep theirs if known.
            let known = Set(SettingsStore.shared.data.journalCategories.map(\.id))
            let missing = Set((file.journal ?? []).compactMap(\.categoryID)).subtracting(known)
            if !missing.isEmpty {
                let fromBackup = file.settings.journalCategories.filter { missing.contains($0.id) }
                SettingsStore.shared.data.journalCategories += fromBackup
            }
            for t in file.timers ?? [] {
                ReportTimers.shared.restore(t, colorHex: SettingsStore.shared.journalCategory(t.categoryID).colorHex)
            }
        }

        if options.messages {
            let uids = file.messages.map(\.uid)
            let existing = Dictionary(((try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { uids.contains($0.uid) }))) ?? [])
                .map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            for r in file.messages {
                let m = existing[r.uid] ?? { () -> MailMessage in
                    let m = MailMessage(uid: r.uid, accountID: r.accountID, remoteID: r.remoteID, mailbox: r.mailbox, mailboxRole: r.mailboxRole,
                                        fromAddress: r.fromAddress, fromName: r.fromName, toAddresses: r.to, ccAddresses: r.cc,
                                        subject: r.subject, preview: r.preview, date: r.date, isRead: r.isRead, isFlagged: r.isFlagged,
                                        messageIDHeader: r.messageID)
                    m.hasAttachments = r.hasAttachments
                    context.insert(m)
                    return m
                }()
                if m.translatedText == nil { m.translatedText = r.translatedText; m.translatedLanguage = r.translatedLanguage }
                if m.aiSummary == nil { m.aiSummary = r.aiSummary }
                if m.plainBody == nil, m.htmlBody == nil { m.plainBody = r.plainBody; m.htmlBody = r.htmlBody }
                if m.rawSource == nil { m.rawSource = r.raw }
                if m.translatedHTML == nil { m.translatedHTML = r.translatedHTML }
                if m.tags.isEmpty, let tags = r.tags { m.tags = tags }
                let have = Set(m.comments.map(\.id))
                for c in r.comments where !have.contains(c.id) {
                    let comment = MailComment(text: c.text, message: m)
                    comment.id = c.id
                    comment.createdAt = c.createdAt
                    comment.deletedAt = c.deletedAt
                    context.insert(comment)
                }
            }
        }

        if options.chats {
            for chat in file.chats.reversed() where !ChatArchive.shared.chats.contains(where: { $0.id == chat.id }) {
                ChatArchive.shared.save(chat)
            }
        }

        if options.memory, let memory = file.memory {
            MemoryService.shared.merge(memory)
        }
        try? context.save()
    }

    // MARK: Encryption

    private static func key(_ password: String, salt: Data) -> SymmetricKey {
        var key = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.utf8)
        _ = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, pw.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 200_000, &key, key.count)
        }
        return SymmetricKey(data: key)
    }

    static func encrypt(_ data: Data, password: String) throws -> Data {
        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let sealed = try AES.GCM.seal(data, using: key(password, salt: salt))
        guard let combined = sealed.combined else { throw BackupError.notABackup }
        return magic + salt + combined
    }

    static func decrypt(_ data: Data, password: String) throws -> Data {
        let body = data.dropFirst(magic.count)
        guard body.count > 16 + 28 else { throw BackupError.notABackup }
        let salt = Data(body.prefix(16))
        do {
            return try AES.GCM.open(try AES.GCM.SealedBox(combined: Data(body.dropFirst(16))), using: key(password, salt: salt))
        } catch {
            throw BackupError.wrongPassword
        }
    }

    // MARK: mbox export (POP3)

    /// Writes every message of a POP3 account – those kept on this device and those still on the server – as one
    /// mbox file, which Thunderbird, Apple Mail (File › Import Mailboxes) and most other mail programs can open.
    func exportMbox(account: MailAccount, mail: MailStore) async throws -> URL {
        guard let context = mail.modelContext else { throw BackupError.notABackup }
        busy = true; progress = 0; status = String(localized: "Preparing…")
        defer { busy = false; progress = nil; status = "" }

        let accountID = account.id
        let local = ((try? context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.accountID == accountID },
                                                                     sortBy: [SortDescriptor(\.date)])))) ?? []
        let safe = (account.email.isEmpty ? "mail" : account.email).replacingOccurrences(of: "/", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).mbox")
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        // Messages already on the device, from their original source where we have it.
        var written = Set<String>()
        for (i, m) in local.enumerated() {
            let source = m.rawSource ?? Self.rebuild(m, account: account)
            try handle.write(contentsOf: Mbox.entry(source, from: m.fromAddress, date: m.date))
            written.insert(m.remoteID)
            progress = Double(i + 1) / Double(max(local.count, 1)) * 0.3
        }

        // Then whatever is still on the server and not downloaded yet; it also gets saved on the device.
        if let pop = mail.provider(for: account.id) as? POP3Provider {
            status = String(localized: "Downloading from the server…")
            let missingRaw = Set(local.filter { $0.rawSource == nil }.map(\.remoteID))
            let alreadyWritten = written
            try? await pop.downloadAll(skipping: written.subtracting(missingRaw), progress: { done, total in
                await MainActor.run { self.progress = 0.3 + 0.7 * Double(done) / Double(max(total, 1)) }
            }, each: { uid, raw in
                await MainActor.run {
                    if let m = local.first(where: { $0.remoteID == uid }) { m.rawSource = raw }
                }
                if !alreadyWritten.contains(uid) {
                    let parsed = MIME.parseHeaders(String(decoding: raw.prefix(16000), as: UTF8.self))
                    let from = MIME.parseAddresses(parsed["from"] ?? "").first?.email ?? "MAILER-DAEMON"
                    try handle.write(contentsOf: Mbox.entry(raw, from: from, date: MIME.parseDate(parsed["date"]) ?? .now))
                }
            })
            try? context.save()
        }
        return url
    }

    /// A stored message without its original source, rebuilt as a standard MIME message (attachments not included).
    static func rebuild(_ m: MailMessage, account: MailAccount) -> Data {
        var out = OutgoingMessage(from: m.fromAddress, fromName: m.fromName, to: m.toAddresses, cc: m.ccAddresses,
                                  subject: m.subject, body: m.bodyText, htmlBody: m.htmlBody)
        out.date = m.date
        out.messageID = m.messageIDHeader
        return MIMEBuilder.build(out)
    }
}

enum Mbox {
    private static let asctime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE MMM dd HH:mm:ss yyyy"
        return f
    }()

    /// mboxrd: "From " separator line, LF line endings, body lines starting with ">*From " get one more ">".
    static func entry(_ raw: Data, from: String, date: Date) -> Data {
        let sender = from.isEmpty ? "MAILER-DAEMON" : from.replacingOccurrences(of: " ", with: "")
        var out = Data("From \(sender) \(asctime.string(from: date))\n".utf8)
        let lines = raw.split(separator: 0x0A, omittingEmptySubsequences: false)
        let fromPrefix = Array("From ".utf8)
        for (i, var line) in lines.enumerated() {
            if i == lines.count - 1 && line.isEmpty { break }
            if line.last == 0x0D { line = line.dropLast() }
            let stripped = line.drop { $0 == UInt8(ascii: ">") }
            if stripped.starts(with: fromPrefix) { out.append(UInt8(ascii: ">")) }
            out.append(contentsOf: line)
            out.append(0x0A)
        }
        out.append(0x0A)
        return out
    }
}
