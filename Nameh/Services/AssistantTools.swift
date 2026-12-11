import Foundation
import SwiftData

/// Built-in tools the assistant can call: mail, contacts, tasks and calendar.
@MainActor
enum LocalTools {
    /// A number from a tool argument (models send 7, 7.0 or "7").
    static func number(_ value: Any?) -> Double? {
        switch value {
        case let n as NSNumber: n.doubleValue
        case let s as String: Double(s.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    /// `compose` opens the composer so the user reviews and sends what the assistant wrote.
    static func handlers(context: ModelContext, calendar: CalendarService, settings: SettingsStore,
                         mail: MailStore, compose: @escaping (ComposeContext) -> Void) -> [ToolHandler] {
        func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
            ["type": "object", "properties": properties, "required": required]
        }
        func str(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
        let bool: [String: Any] = ["type": "boolean"]
        let int: [String: Any] = ["type": "integer"]

        func message(_ id: String) throws -> MailMessage? {
            try context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == id })).first
        }
        func line(_ m: MailMessage) -> String {
            var s = "id: \(m.uid)\nfolder: \(m.mailboxRole)\ndate: \(FlexibleDate.string(m.date))\nfrom: \(m.senderDisplay) <\(m.fromAddress)>"
            if !m.toAddresses.isEmpty { s += "\nto: \(m.toAddresses.prefix(5).joined(separator: ", "))" }
            s += "\nsubject: \(m.subject)\nread: \(m.isRead)"
            if m.isFlagged { s += "\nflagged: true" }
            if m.hasAttachments { s += "\nattachments: yes" }
            let preview = m.preview.isEmpty ? String(m.bodyText.collapsedWhitespace.prefix(200)) : String(m.preview.prefix(200))
            if !preview.isEmpty { s += "\npreview: \(preview)" }
            s += "\nlink: \(DeepLink.mail(m.uid, subject: m.subject))"
            return s
        }
        func addresses(_ any: Any?) -> String {
            if let list = any as? [String] { return list.joined(separator: ", ") }
            return any as? String ?? ""
        }
        func folderID(for name: String, account: UUID) -> String? {
            let boxes = mail.mailboxes[account] ?? []
            let n = name.lowercased()
            if let role = MailboxRole(rawValue: n), let box = boxes.first(where: { $0.role == role }) { return box.id }
            return boxes.first { $0.name.lowercased() == n || $0.path.joined(separator: "/").lowercased() == n }?.id
        }
        /// What the model gets when an e-mail's account is closed to the AI.
        func noAccess(_ m: MailMessage) -> String {
            let email = mail.account(m.accountID)?.email ?? "?"
            return "NO ACCESS: the user has not allowed the AI to read e-mails of the account \(email). Tell the user in one short sentence that you have no access to this account, and give this link so they can allow it: [\(String(localized: "Account settings"))](\(DeepLink.account(m.accountID)))"
        }
        func task(_ id: String) throws -> TaskItem? {
            guard let uuid = UUID(uuidString: id) else { return nil }
            return try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == uuid })).first
        }

        return [
            // MARK: Mail
            ToolHandler(tool: AITool(name: "search_emails",
                                     description: """
                                     Find e-mails stored in the app. All filters are optional and combine; with none, returns the newest e-mails.
                                     Use after/before for questions like "yesterday" or "this week" (compute the dates from the current time).
                                     folder is one of inbox, sent, drafts, archive, junk, trash, any (default inbox).
                                     "from" means the SENDER of the e-mail, never the user's own account. Put only real keywords in query, not words like "yesterday".
                                     """,
                                     schema: object(["query": str("Words to look for in subject, sender or text"),
                                                     "from": str("Sender name or address"),
                                                     "after": str("ISO-8601 date-time; only e-mails on/after it"),
                                                     "before": str("ISO-8601 date-time; only e-mails before it"),
                                                     "folder": str("inbox, sent, drafts, archive, junk, trash or any"),
                                                     "unread_only": bool, "flagged_only": bool, "limit": int])),
                        label: String(localized: "Searching mail")) { args in
                let query = (args["query"] as? String ?? "").lowercased().persianNormalized.trimmed
                let from = (args["from"] as? String ?? "").lowercased().persianNormalized.trimmed
                let after = FlexibleDate.parse(args["after"] as? String)
                let before = FlexibleDate.parse(args["before"] as? String)
                let folder = (args["folder"] as? String ?? "inbox").lowercased().trimmed
                let unread = args["unread_only"] as? Bool ?? false
                let flagged = args["flagged_only"] as? Bool ?? false
                let limit = min((args["limit"] as? NSNumber)?.intValue ?? 20, 60)

                var descriptor = FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.date, order: .reverse)])
                descriptor.fetchLimit = 5000
                let everything = try context.fetch(descriptor).filter { !settings.isHidden($0) }
                let all = everything.filter { settings.aiAllowed($0.accountID) }
                let ownAddresses = Set(mail.accounts().map { $0.email.lowercased() })
                let words = query.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init).filter { $0.count > 1 }

                func run(query useQuery: Bool, from useFrom: Bool, folder useFolder: Bool) -> [MailMessage] {
                    var seen = Set<String>()
                    return Array(all.filter { m in
                        if useFolder, !["any", "all", ""].contains(folder), m.mailboxRole != folder { return false }
                        if let after, m.date < after { return false }
                        if let before, m.date >= before { return false }
                        if unread, m.isRead { return false }
                        if flagged, !m.isFlagged { return false }
                        if useFrom, !from.isEmpty,
                           !(m.senderDisplay.lowercased().persianNormalized.contains(from) || m.fromAddress.lowercased().contains(from)) { return false }
                        if useQuery, !words.isEmpty {
                            let hay = [m.subject, m.senderDisplay, m.fromAddress, m.preview, String((m.plainBody ?? "").prefix(4000))]
                                .joined(separator: " ").lowercased().persianNormalized
                            if !words.contains(where: { hay.contains($0) }) { return false }
                        }
                        return seen.insert(m.messageIDHeader ?? m.uid).inserted
                    }.prefix(limit))
                }

                // Try the exact request first, then loosen it so a wrong guess (e.g. the user's own
                // address as "from", or a word like "yesterday" as query) still finds the mail.
                let fromIsOwn = ownAddresses.contains { $0.contains(from) } && !from.isEmpty
                var note = ""
                var hits = run(query: true, from: !fromIsOwn, folder: true)
                if fromIsOwn { note = "(Ignored from=\(from): that is the user's own account.) " }

                // Few results, or dates older than what is on the device: ask the mail servers too,
                // so e.g. "e-mails from a year ago" also finds mail that was never synced.
                let oldestLocal = all.last?.date
                let wantsOlder = [after, before].compactMap { $0 }.contains { d in oldestLocal.map { d < $0 } ?? true }
                if hits.count < 3 || wantsOlder {
                    let rawQuery = (args["query"] as? String ?? "").trimmed
                    let rawFrom = (args["from"] as? String ?? "").trimmed
                    let remote = RemoteSearch(text: words.isEmpty ? nil : rawQuery,
                                              from: fromIsOwn || rawFrom.isEmpty ? nil : rawFrom,
                                              after: after, before: before)
                    let roles: Set<MailboxRole>? = ["any", "all", ""].contains(folder) ? nil : MailboxRole(rawValue: folder).map { Set([$0]) }
                    let allowed = mail.accounts().filter { settings.aiAllowed($0.id) }.map(\.id)
                    let ids = await mail.searchServers(remote, roles: roles, accountIDs: allowed, limit: 40)
                    if !ids.isEmpty {
                        let found = try context.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { ids.contains($0.uid) }))
                        var seen = Set(hits.map { $0.messageIDHeader ?? $0.uid })
                        // The server already matched the words and the sender; the other filters still apply.
                        let extra = found.filter { m in
                            if settings.isHidden(m) { return false }
                            if let after, m.date < after { return false }
                            if let before, m.date >= before { return false }
                            if unread, m.isRead { return false }
                            if flagged, !m.isFlagged { return false }
                            return seen.insert(m.messageIDHeader ?? m.uid).inserted
                        }
                        if !extra.isEmpty {
                            hits = Array((hits + extra).sorted { $0.date > $1.date }.prefix(limit))
                            note += "(Also searched the mail server: \(extra.count) e-mail(s) found that were not on the device yet.) "
                        }
                    }
                }
                if hits.isEmpty, !words.isEmpty { hits = run(query: false, from: !fromIsOwn, folder: true); if !hits.isEmpty { note += "(No e-mail contains “\(query)”; showing all e-mails matching the other filters.) " } }
                if hits.isEmpty, !from.isEmpty, !fromIsOwn { hits = run(query: false, from: false, folder: true); if !hits.isEmpty { note += "(Nothing from “\(from)”; showing all e-mails in the range.) " } }
                if hits.isEmpty { hits = run(query: false, from: false, folder: false); if !hits.isEmpty { note += "(Found in other folders.) " } }

                let blocked = mail.accounts().filter { !settings.aiAllowed($0.id) }
                if !blocked.isEmpty {
                    note += "(Not searched — the user has not allowed the AI to read these accounts: "
                        + blocked.map { "\($0.email) [\(String(localized: "Account settings"))](\(DeepLink.account($0.id)))" }.joined(separator: ", ")
                        + ". If the answer may be there, say briefly that you have no access and give the link.) "
                }
                guard !hits.isEmpty else {
                    if !note.isEmpty { return note + "No e-mails found in the allowed accounts." }
                    let newest = all.first.map { FlexibleDate.string($0.date) } ?? "none"
                    return "No e-mails in that range. The device has \(all.count) synced e-mails; the newest is from \(newest)."
                }
                return note + "\n" + hits.map(line).joined(separator: "\n---\n")
            },

            ToolHandler(tool: AITool(name: "read_email",
                                     description: "Read the full text of an e-mail by its id (from search_emails).",
                                     schema: object(["id": str("The e-mail id")], required: ["id"])),
                        label: String(localized: "Reading e-mail")) { args in
                guard let m = try message(args["id"] as? String ?? "") else { return "Not found." }
                guard settings.aiAllowed(m.accountID) else { return noAccess(m) }
                if !m.hasBody || (m.hasAttachments && mail.attachments[m.uid] == nil) { await mail.loadBody(m) }
                var out = AIService.describe(m)
                let files = mail.attachments[m.uid] ?? []
                if !files.isEmpty {
                    out += "\n\n=== Attachments (\(files.count)) ==="
                    var budget = 40_000
                    for f in files {
                        out += "\n\n--- \(f.filename) (\(f.mimeType), \(ByteCountFormatter.string(fromByteCount: Int64(f.data.count), countStyle: .file))) ---\n"
                        if budget > 500, let text = await AttachmentText.extract(f, maxCharacters: min(budget, 15_000)) {
                            out += text
                            budget -= text.count
                        } else if AttachmentText.isReadable(f) {
                            out += "[Not shown here; call read_attachment for its content.]"
                        } else {
                            out += "[This file type cannot be read.]"
                        }
                    }
                }
                return out
            },

            ToolHandler(tool: AITool(name: "read_attachment",
                                     description: "Read the full content of one attachment of an e-mail (PDF, Word, Excel, PowerPoint, picture text via OCR, text files).",
                                     schema: object(["email_id": str("The e-mail id"), "filename": str("Attachment file name")],
                                                    required: ["email_id", "filename"])),
                        label: String(localized: "Reading attachment")) { args in
                guard let m = try message(args["email_id"] as? String ?? "") else { return "E-mail not found." }
                guard settings.aiAllowed(m.accountID) else { return noAccess(m) }
                if mail.attachments[m.uid] == nil { await mail.loadBody(m) }
                let files = mail.attachments[m.uid] ?? []
                let wanted = (args["filename"] as? String ?? "").lowercased()
                guard let f = files.first(where: { $0.filename.lowercased() == wanted })
                        ?? files.first(where: { $0.filename.lowercased().contains(wanted) || wanted.contains($0.filename.lowercased()) }) else {
                    return "No attachment named “\(wanted)”. Attachments: " + files.map(\.filename).joined(separator: ", ")
                }
                return await AttachmentText.extract(f, maxCharacters: 60_000)
                    ?? "Could not read text from \(f.filename) (\(f.mimeType))."
            },

            ToolHandler(tool: AITool(name: "compose_email",
                                     description: """
                                     Write a new e-mail. It opens in the composer for the user to check and send; it is NOT sent automatically.
                                     Write the full body (greeting, text, sign-off) in the language the user wants.
                                     """,
                                     schema: object(["to": str("Comma-separated addresses (use search_contacts to find them)"),
                                                     "cc": str("Comma-separated addresses"),
                                                     "subject": str("Subject"), "body": str("Plain-text body")],
                                                    required: ["subject", "body"])),
                        label: String(localized: "Writing e-mail")) { args in
                var c = ComposeContext()
                c.to = addresses(args["to"])
                c.cc = addresses(args["cc"])
                c.subject = args["subject"] as? String ?? ""
                c.body = args["body"] as? String ?? ""
                compose(c)
                return "The composer is open with this e-mail; the user will review and send it."
            },

            ToolHandler(tool: AITool(name: "reply_to_email",
                                     description: "Reply to an e-mail by id. Opens the composer with your text above the quoted original; the user sends it.",
                                     schema: object(["id": str("The e-mail id"), "body": str("Reply text"),
                                                     "reply_all": bool], required: ["id", "body"])),
                        label: String(localized: "Writing reply")) { args in
                guard let m = try message(args["id"] as? String ?? "") else { return "Not found." }
                guard settings.aiAllowed(m.accountID) else { return noAccess(m) }
                if !m.hasBody { await mail.loadBody(m) }
                var c = ComposeContext.reply(to: m, all: args["reply_all"] as? Bool ?? false, account: mail.account(m.accountID),
                                             attachments: mail.attachments[m.uid] ?? [])
                c.body = args["body"] as? String ?? ""
                compose(c)
                return "The reply is open in the composer for the user to send."
            },

            ToolHandler(tool: AITool(name: "update_email",
                                     description: "Change an e-mail: mark read/unread, flag/unflag, or move it to a folder (inbox, archive, trash, junk or a folder name).",
                                     schema: object(["id": str("The e-mail id"), "read": bool, "flagged": bool,
                                                     "move_to": str("Destination folder")], required: ["id"])),
                        label: String(localized: "Updating e-mail")) { args in
                guard let m = try message(args["id"] as? String ?? "") else { return "Not found." }
                var done: [String] = []
                if let read = args["read"] as? Bool { mail.setRead(m, read); done.append(read ? "marked read" : "marked unread") }
                if let flagged = args["flagged"] as? Bool, flagged != m.isFlagged { mail.toggleFlag(m); done.append(flagged ? "flagged" : "unflagged") }
                if let dest = args["move_to"] as? String, !dest.isEmpty {
                    guard let id = folderID(for: dest, account: m.accountID) else { return "Folder “\(dest)” not found." }
                    mail.move(m, to: id)
                    done.append("moved to \(dest)")
                }
                return done.isEmpty ? "Nothing changed." : "Done: " + done.joined(separator: ", ")
            },

            ToolHandler(tool: AITool(name: "search_contacts",
                                     description: "Find people's e-mail addresses by name or address (address book and previous mail).",
                                     schema: object(["query": str("Name or part of an address")], required: ["query"])),
                        label: String(localized: "Searching contacts")) { args in
                ContactBook.shared.loadIfNeeded(context: context)
                let found = ContactBook.shared.search(args["query"] as? String ?? "", limit: 8)
                return found.isEmpty ? "No contact found." : found.map(\.display).joined(separator: "\n")
            },

            // MARK: Tasks
            ToolHandler(tool: AITool(name: "list_tasks",
                                     description: "List the user's tasks with their ids.",
                                     schema: object(["include_done": bool])),
                        label: String(localized: "Reading tasks")) { args in
                let includeDone = args["include_done"] as? Bool ?? false
                let tasks = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
                    .filter { $0.deletedAt == nil && (includeDone || !$0.isDone) }
                guard !tasks.isEmpty else { return "No tasks." }
                return tasks.prefix(60).map { t in
                    var s = "- id: \(t.id.uuidString) | \(t.title)"
                    if let due = t.dueDate { s += " | due \(FlexibleDate.string(due))" }
                    s += " | importance \(Int((t.heat * 10).rounded()))/10"
                    if t.isCancelled { s += " | skipped" } else if t.isDone { s += " | done" }
                    return s + " | link \(DeepLink.task(t.id))"
                }.joined(separator: "\n")
            },

            ToolHandler(tool: AITool(name: "create_task",
                                     description: "Create a task.",
                                     schema: object(["title": str("Title"), "notes": str("Notes"),
                                                     "due": str("ISO-8601 date-time"),
                                                     "importance": ["type": "integer", "description": "0 (can wait) to 10 (burning)"],
                                                     "email_id": str("Optional e-mail id the task comes from")], required: ["title"])),
                        label: String(localized: "Creating task")) { args in
                let task = TaskItem(title: args["title"] as? String ?? "", notes: args["notes"] as? String ?? "",
                                    dueDate: FlexibleDate.parse(args["due"] as? String))
                if let v = Self.number(args["importance"]) { task.heat = v / 10 }
                if let id = args["email_id"] as? String, let m = try message(id) {
                    task.sourceMessageUID = m.uid
                    task.sourceSubject = m.subject
                }
                context.insert(task)
                if settings.data.syncTasksToReminders {
                    task.reminderID = try? calendar.addReminder(title: task.title, notes: task.notes, due: task.dueDate)
                }
                try context.save()
                return "Task created (id \(task.id.uuidString), link \(DeepLink.task(task.id)))."
            },

            ToolHandler(tool: AITool(name: "update_task",
                                     description: "Complete, reopen, rename, re-date, change the importance of, or delete a task by id.",
                                     schema: object(["id": str("Task id"), "done": bool, "title": str("New title"),
                                                     "due": str("ISO-8601 date-time"),
                                                     "importance": ["type": "integer", "description": "0 (can wait) to 10 (burning)"],
                                                     "delete": bool], required: ["id"])),
                        label: String(localized: "Updating task")) { args in
                guard let t = try task(args["id"] as? String ?? "") else { return "Task not found." }
                if args["delete"] as? Bool == true {
                    t.deletedAt = .now
                    try context.save()
                    return "Task deleted."
                }
                if let done = args["done"] as? Bool {
                    t.isDone = done
                    t.completedAt = done ? .now : nil
                    if let rid = t.reminderID { calendar.setReminder(id: rid, completed: done) }
                }
                if let title = args["title"] as? String, !title.isEmpty { t.title = title }
                if let due = FlexibleDate.parse(args["due"] as? String) { t.dueDate = due }
                if let v = Self.number(args["importance"]) { t.heat = v / 10 }
                try context.save()
                return "Task updated."
            },

            // MARK: Calendar
            ToolHandler(tool: AITool(name: "list_events",
                                     description: "List calendar events between two dates.",
                                     schema: object(["from": str("ISO-8601"), "to": str("ISO-8601")], required: ["from"])),
                        label: String(localized: "Reading calendar")) { args in
                let dav = DavStore.shared
                if !calendar.eventsAccess && !dav.hasCalendars { await calendar.requestAccess(); if !calendar.eventsAccess { return "No calendar access. Ask the user to allow it in iOS Settings › Nameh." } }
                guard let from = FlexibleDate.parse(args["from"] as? String) else { return "Invalid date." }
                let to = FlexibleDate.parse(args["to"] as? String) ?? from.addingTimeInterval(86400)
                var lines = calendar.events(from: from, to: to).map { "- \($0.title ?? "") | \(FlexibleDate.string($0.startDate)) → \(FlexibleDate.string($0.endDate))" + (($0.location ?? "").isEmpty ? "" : " | \($0.location!)") + " | \($0.calendar.title) | link \(DeepLink.calendar($0.startDate))" }
                lines += await dav.events(from: from, to: to).map { "- \($0.title) | \(FlexibleDate.string($0.start)) → \(FlexibleDate.string($0.end))" + (($0.location ?? "").isEmpty ? "" : " | \($0.location!)") + " | \($0.calendarName) | link \(DeepLink.calendar($0.start))" }
                guard !lines.isEmpty else { return "No events." }
                return lines.joined(separator: "\n")
            },

            ToolHandler(tool: AITool(name: "create_calendar_event",
                                     description: "Create an event. Without `calendar` it goes to the user's default calendar. Calendars added in Nameh: \(DavStore.shared.writableCalendars.map(\.1.name).joined(separator: ", ")).",
                                     schema: object(["title": str("Title"), "start": str("ISO-8601"), "end": str("ISO-8601"),
                                                     "location": str("Place"), "notes": str("Notes"),
                                                     "calendar": str("Calendar name (optional)")], required: ["title", "start"])),
                        label: String(localized: "Adding to calendar")) { args in
                guard let start = FlexibleDate.parse(args["start"] as? String) else { return "Invalid start date." }
                let end = FlexibleDate.parse(args["end"] as? String) ?? start.addingTimeInterval(3600)
                let wanted = (args["calendar"] as? String)?.lowercased() ?? ""
                let davTargets = DavStore.shared.writableCalendars
                if case let (account, collection)? = davTargets.first(where: { !wanted.isEmpty && $0.1.name.lowercased().contains(wanted) })
                    ?? (calendar.eventsAccess ? nil : davTargets.first) {
                    try await DavStore.shared.createEvent(account: account, collection: collection, title: args["title"] as? String ?? "",
                                                          start: start, end: end, allDay: false,
                                                          location: args["location"] as? String, notes: args["notes"] as? String)
                    return "Event created in \(collection.name)."
                }
                if !calendar.eventsAccess { await calendar.requestAccess(); if !calendar.eventsAccess { return "No calendar access. Ask the user to allow it in iOS Settings › Nameh." } }
                _ = try calendar.addEvent(title: args["title"] as? String ?? "", start: start, end: end,
                                          notes: args["notes"] as? String, location: args["location"] as? String)
                return "Event created."
            },
        ]
    }
}
