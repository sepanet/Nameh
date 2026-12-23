import Foundation
import SwiftData
import UIKit

enum MailProtocolKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case imap, pop3, jmap, gmail, microsoft
    var id: String { rawValue }
    var title: String {
        switch self {
        case .imap: "IMAP / SMTP"
        case .pop3: "POP3 / SMTP"
        case .jmap: "JMAP"
        case .gmail: "Gmail API"
        case .microsoft: "Microsoft Graph (Outlook / 365)"
        }
    }
    var usesOAuth: Bool { self == .gmail || self == .microsoft }
}

enum ConnectionSecurity: String, Codable, CaseIterable, Identifiable, Sendable {
    case ssl, startTLS, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ssl: "SSL/TLS"
        case .startTLS: "STARTTLS"
        case .none: "None"
        }
    }
}

// MARK: - Account

@Model
final class MailAccount {
    @Attribute(.unique) var id: UUID
    var displayName: String
    var email: String
    var username: String
    var kindRaw: String
    var incomingHost: String
    var incomingPort: Int
    var incomingSecurityRaw: String
    var outgoingHost: String
    var outgoingPort: Int
    var outgoingSecurityRaw: String
    var jmapSessionURL: String
    var signature: String
    var colorHex: String
    var sortOrder: Int
    var createdAt: Date

    init(id: UUID = UUID(), displayName: String, email: String, username: String? = nil,
         kind: MailProtocolKind,
         incomingHost: String = "", incomingPort: Int = 993, incomingSecurity: ConnectionSecurity = .ssl,
         outgoingHost: String = "", outgoingPort: Int = 465, outgoingSecurity: ConnectionSecurity = .ssl,
         jmapSessionURL: String = "", signature: String = "", colorHex: String = "#3B5BDB", sortOrder: Int = 0) {
        self.id = id
        self.displayName = displayName
        self.email = email
        self.username = username ?? email
        self.kindRaw = kind.rawValue
        self.incomingHost = incomingHost
        self.incomingPort = incomingPort
        self.incomingSecurityRaw = incomingSecurity.rawValue
        self.outgoingHost = outgoingHost
        self.outgoingPort = outgoingPort
        self.outgoingSecurityRaw = outgoingSecurity.rawValue
        self.jmapSessionURL = jmapSessionURL
        self.signature = signature
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.createdAt = .now
    }

    var kind: MailProtocolKind {
        get { MailProtocolKind(rawValue: kindRaw) ?? .imap }
        set { kindRaw = newValue.rawValue }
    }
    var incomingSecurity: ConnectionSecurity {
        get { ConnectionSecurity(rawValue: incomingSecurityRaw) ?? .ssl }
        set { incomingSecurityRaw = newValue.rawValue }
    }
    var outgoingSecurity: ConnectionSecurity {
        get { ConnectionSecurity(rawValue: outgoingSecurityRaw) ?? .ssl }
        set { outgoingSecurityRaw = newValue.rawValue }
    }
    var secretKey: String { AccountSnapshot.secretKey(for: id) }

    var snapshot: AccountSnapshot {
        AccountSnapshot(id: id, displayName: displayName, email: email, username: username, kind: kind,
                        incomingHost: incomingHost, incomingPort: incomingPort, incomingSecurity: incomingSecurity,
                        outgoingHost: outgoingHost, outgoingPort: outgoingPort, outgoingSecurity: outgoingSecurity,
                        jmapSessionURL: jmapSessionURL)
    }
}

/// Thread-safe copy of an account used by the network layer (SwiftData models must stay on their context).
struct AccountSnapshot: Sendable {
    var id: UUID
    var displayName: String
    var email: String
    var username: String
    var kind: MailProtocolKind
    var incomingHost: String
    var incomingPort: Int
    var incomingSecurity: ConnectionSecurity
    var outgoingHost: String
    var outgoingPort: Int
    var outgoingSecurity: ConnectionSecurity
    var jmapSessionURL: String

    static func secretKey(for id: UUID) -> String { "account.\(id.uuidString)" }
    /// Password, app password or API token stored in the Keychain.
    var secret: String? { Keychain.get(Self.secretKey(for: id)) }
}

// MARK: - Message

@Model
final class MailMessage {
    /// accountID|mailbox|remoteID
    @Attribute(.unique) var uid: String
    var accountID: UUID
    var remoteID: String
    var mailbox: String
    var mailboxRole: String
    var fromAddress: String
    var fromName: String
    var toAddresses: [String]
    var ccAddresses: [String]
    var subject: String
    var preview: String
    var hasAttachments: Bool = false
    /// Original RFC 822 source. Kept for POP3 mail, which may exist only on this device (used for mbox export and backups).
    @Attribute(.externalStorage) var rawSource: Data? = nil
    var plainBody: String?
    var htmlBody: String?
    var date: Date
    var isRead: Bool
    var isFlagged: Bool
    var messageIDHeader: String?
    var translatedText: String?
    var translatedLanguage: String?
    /// The HTML e-mail translated in its own layout (same language as `translatedText`).
    var translatedHTML: String? = nil
    var aiSummary: String?
    /// How to leave the mailing list, from the headers (see `Unsubscribe`). Empty: no list. nil: the headers are not known.
    var unsubscribe: String? = nil
    /// Tags as the server stores them (keywords, label or category names).
    var tags: [String] = []
    @Relationship(deleteRule: .cascade, inverse: \MailComment.message) var comments: [MailComment] = []

    init(uid: String, accountID: UUID, remoteID: String, mailbox: String, mailboxRole: String,
         fromAddress: String, fromName: String, toAddresses: [String], ccAddresses: [String],
         subject: String, preview: String, date: Date, isRead: Bool, isFlagged: Bool, messageIDHeader: String?) {
        self.uid = uid
        self.accountID = accountID
        self.remoteID = remoteID
        self.mailbox = mailbox
        self.mailboxRole = mailboxRole
        self.fromAddress = fromAddress
        self.fromName = fromName
        self.toAddresses = toAddresses
        self.ccAddresses = ccAddresses
        self.subject = subject
        self.preview = preview
        self.date = date
        self.isRead = isRead
        self.isFlagged = isFlagged
        self.messageIDHeader = messageIDHeader
    }

    var senderDisplay: String { fromName.isEmpty ? fromAddress : fromName }
    /// Written by the user (Sent, Drafts): lists show who it went to instead of the user's own name.
    var isOutgoing: Bool { mailboxRole == MailboxRole.sent.rawValue || mailboxRole == MailboxRole.drafts.rawValue }
    /// The first recipient's address (the sender's for e-mails that came in).
    var counterpartAddress: String { isOutgoing ? (toAddresses.first ?? ccAddresses.first ?? fromAddress) : fromAddress }
    /// Notes on this e-mail that are not in Recently deleted.
    var liveComments: [MailComment] { comments.filter { $0.deletedAt == nil } }
    var hasBody: Bool { plainBody != nil || htmlBody != nil }
    /// Best plain-text representation of the body (used for reading mode, translation and AI).
    var bodyText: String {
        if let plainBody, !plainBody.trimmed.isEmpty { return plainBody }
        if let htmlBody { return htmlBody.strippedHTML }
        return preview
    }

    /// The same from the parts of an e-mail that is not stored yet (works off the main thread).
    nonisolated static func text(plain: String?, html: String?) -> String {
        if let plain, !plain.trimmed.isEmpty { return plain }
        return html?.strippedHTML ?? ""
    }
}

@Model
final class MailComment {
    @Attribute(.unique) var id: UUID
    var text: String
    var createdAt: Date
    var message: MailMessage?
    /// Set when moved to Recently deleted.
    var deletedAt: Date? = nil

    init(text: String, message: MailMessage?) {
        self.id = UUID()
        self.text = text
        self.createdAt = .now
        self.message = message
    }
}

// MARK: - Task

@Model
final class TaskItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var notes: String
    var dueDate: Date?
    var isDone: Bool
    /// 0 none, 1 low, 2 medium, 3 high
    var priority: Int
    var createdAt: Date
    var sourceMessageUID: String?
    var sourceSubject: String?
    var reminderID: String?
    /// User category ("Work", "Personal" …); empty means none.
    var category: String = ""
    /// Set when moved to Recently deleted.
    var deletedAt: Date? = nil
    /// Cancelled instead of done (double-tap on the circle). A cancelled task also has `isDone`.
    var isCancelled: Bool = false
    /// How important the task is, 0…1, set with the flame. Nil for tasks from before the flame: then `priority` counts.
    var importance: Double? = nil
    /// When the task was done or cancelled (nil for tasks finished before this was kept).
    var completedAt: Date? = nil
    /// When to ring and show a reminder for this task (the bell); nil for none.
    var remindAt: Date? = nil

    init(title: String, notes: String = "", dueDate: Date? = nil, priority: Int = 0,
         sourceMessageUID: String? = nil, sourceSubject: String? = nil) {
        self.id = UUID()
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.isDone = false
        self.priority = priority
        self.createdAt = .now
        self.sourceMessageUID = sourceMessageUID
        self.sourceSubject = sourceSubject
    }
}

extension TaskItem {
    /// Importance 0…1 (the flame). Setting it also keeps `priority` (0–3) in step for the filters and Reminders.
    var heat: Double {
        get { min(max(importance ?? Double(priority) / 3, 0), 1) }
        set {
            let v = min(max(newValue, 0), 1)
            importance = v
            priority = v < 0.15 ? 0 : v < 0.45 ? 1 : v < 0.75 ? 2 : 3
        }
    }
}

/// A note written in Nameh (formatted text, kept on this device and in backups).
@Model
final class Note {
    @Attribute(.unique) var id: UUID
    var title: String
    /// Plain text, for the list, search, reading aloud and the AI.
    var plainText: String
    /// The formatted text (RTFD, may include pictures).
    @Attribute(.externalStorage) var content: Data?
    var createdAt: Date
    var updatedAt: Date
    var pinned: Bool = false
    /// Set when the note is moved to Recently deleted; it is removed for good after a few days.
    var deletedAt: Date? = nil
    /// Folder name; empty means no folder.
    var folder: String = ""
    /// The note's own style (JSON of `NoteStyle`); empty: the defaults from Settings › Notes.
    var styleRaw: String = ""
    /// Locked with the notes password: `content` holds the text encrypted and `plainText` is empty (see `NoteLock`).
    var locked: Bool = false

    init(title: String = "", plainText: String = "", content: Data? = nil) {
        id = UUID()
        self.title = title
        self.plainText = plainText
        self.content = content
        createdAt = .now
        updatedAt = .now
    }

    var displayTitle: String {
        let t = title.trimmed
        if !t.isEmpty { return t }
        return plainText.prefix(2000).trimmed.components(separatedBy: "\n").first.map { String($0.prefix(60)).withoutDirectionMarks } ?? ""
    }

    /// The first words under the title in the list. Never the whole note: a long note joined into one line is more than
    /// the system's text layout takes on, and it then draws Persian letters one by one from left to right.
    var previewText: String {
        plainText.prefix(1500).trimmed.components(separatedBy: "\n").dropFirst(title.trimmed.isEmpty ? 1 : 0)
            .joined(separator: " ").withoutDirectionMarks.collapsedWhitespace.prefix(240).trimmed
    }

    var attributed: NSAttributedString? {
        guard let content, !locked else { return nil }
        return try? NSAttributedString(data: content, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
    }
}

// MARK: - Reports

/// One stretch of time the user logged in Reports: what they did and in which category.
@Model
final class JournalEntry {
    @Attribute(.unique) var id: UUID
    var start: Date
    var end: Date
    var title: String
    var note: String
    /// `JournalCategory.id` from settings; nil means the first (default) category.
    var categoryID: UUID?
    var createdAt: Date
    /// Links to e-mails, tasks, events and notes (JSON of [ReportLink]). Each keeps its own title and date,
    /// so the entry still reads well after the linked item was deleted.
    var linksJSON: String = ""
    /// Further tags after the first (`categoryID`), as comma-separated ids. An entry can carry several tags.
    var moreTagsRaw: String = ""

    init(start: Date, end: Date, title: String, note: String = "", categoryID: UUID? = nil) {
        self.id = UUID()
        self.start = start
        self.end = end
        self.title = title
        self.note = note
        self.categoryID = categoryID
        self.createdAt = .now
    }

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
    /// A moment (arriving, leaving) rather than a stretch of time: it counts nothing in the totals.
    var isPoint: Bool { end <= start }

    /// The tags after the first one.
    var moreTags: [UUID] {
        get { moreTagsRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) } }
        set { moreTagsRaw = newValue.map(\.uuidString).joined(separator: ",") }
    }

    /// All tags of the entry; the first one decides its colour and kind (work, life …).
    var tagIDs: [UUID] {
        get { (categoryID.map { [$0] } ?? []) + moreTags.filter { $0 != categoryID } }
        set {
            var seen = Set<UUID>()
            let list = newValue.filter { seen.insert($0).inserted }
            categoryID = list.first
            moreTags = Array(list.dropFirst())
        }
    }

    var links: [ReportLink] {
        get { ReportLink.decode(linksJSON) }
        set { linksJSON = ReportLink.encode(newValue) }
    }
}

/// Something a report entry points to. Only a copy of what is needed to show it is kept.
struct ReportLink: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case email, task, event, note }
    var id = UUID()
    var kind: Kind
    /// E-mail uid, task or note id, or event identifier.
    var ref: String
    var title: String
    var date: Date?
    /// Sender, calendar name …
    var detail: String = ""

    var icon: String {
        switch kind {
        case .email: "envelope"
        case .task: "checklist"
        case .event: "calendar"
        case .note: "note.text"
        }
    }

    static func decode(_ json: String) -> [ReportLink] {
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ReportLink].self, from: data)) ?? []
    }

    static func encode(_ links: [ReportLink]) -> String {
        guard !links.isEmpty, let data = try? JSONEncoder().encode(links) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

extension PersistentModel {
    /// False once the object was deleted (for example by a mail sync while it is still on screen).
    /// Its stored values must not be read any more: SwiftData stops the app when they are.
    var isLive: Bool { !isDeleted && modelContext != nil }
}

extension MailMessage {
    /// Reads the list attributes once before the e-mail is deleted, so a view still holding it
    /// finds values instead of an unresolved fault (which traps once the context let go of it).
    func resolveFaults() {
        _ = (tags, toAddresses, ccAddresses, subject, preview)
    }
}


extension MailMessage {
    /// Who the list names: the sender, or for the user's own e-mails (Sent, Drafts) the recipients
    /// ("To: Sara, Jonas +2"), by the name in the address book or in earlier e-mails when known.
    @MainActor var counterpartDisplay: String {
        guard isOutgoing else { return senderDisplay }
        let all = toAddresses + ccAddresses
        guard !all.isEmpty else { return String(localized: "(no recipient)") }
        let names = all.prefix(2).map { ContactBook.shared.name(for: $0) ?? $0 }
        var text = names.joined(separator: ", ")
        if all.count > 2 { text += " +\(all.count - 2)" }
        return String(localized: "To: \(text)")
    }
}
