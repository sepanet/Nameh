import SwiftUI
import SwiftData
import UIKit

/// A scripted run of the Mac app for the "Mac UI check" workflow: sample data, then a walk through the screens
/// with a screenshot of each step. Only builds made with the NAMEH_DEMO flag have it; TestFlight and the
/// App Store builds never do, so `isOn` is a constant false there and every demo branch is left out.
enum DemoRun {
    #if NAMEH_DEMO
    static let isOn = ProcessInfo.processInfo.arguments.contains("-NamehDemo")
    #else
    static let isOn = false
    #endif

    /// Selects the first e-mail of the list, as a click on it would.
    static let selectFirst = Notification.Name("nameh.demo.selectFirst")
    /// Opens the "Details" of the open e-mail.
    static let expandDetails = Notification.Name("nameh.demo.expandDetails")
    /// Opens the selected e-mail in a window of its own, as a double click would.
    static let openWindow = Notification.Name("nameh.demo.openWindow")
    /// Scrolls the e-mail list down.
    static let scrollList = Notification.Name("nameh.demo.scrollList")
}

#if NAMEH_DEMO
extension DemoRun {
    static let folder = URL(fileURLWithPath: "/tmp/namehdemo", isDirectory: true)
    static let accountID = UUID(uuidString: "6D3C1F00-0000-4000-8000-00000000DE70")!

    /// Fills the store with an account, e-mails, tasks, notes and report entries. Runs in a context of its own,
    /// so the screens later read everything from the store, as they do with real mail.
    static func seed(_ container: ModelContainer) {
        let context = ModelContext(container)
        try? context.delete(model: MailComment.self)
        try? context.delete(model: MailMessage.self)
        try? context.delete(model: MailAccount.self)
        try? context.delete(model: TaskItem.self)
        try? context.delete(model: Note.self)
        try? context.delete(model: JournalEntry.self)
        try? context.save()

        context.insert(MailAccount(id: accountID, displayName: "Demo", email: "me@example.com", kind: .imap,
                                   incomingHost: "127.0.0.1", incomingPort: 9, outgoingHost: "127.0.0.1", outgoingPort: 9))
        let senders: [(String, String)] = [
            ("Anna Berg", "anna.berg@example.org"), ("Team Calendar", "calendar@example.com"),
            ("Jonas Weber", "jonas@example.net"), ("Sara Karimi", "sara.karimi@example.org"),
            ("Billing", "billing@example.com"), ("Lea Fischer", "lea@example.net"),
            ("Project Bot", "bot@example.com"), ("Maryam Ahmadi", "maryam@example.org"),
        ]
        let subjects = [
            "Agenda for Monday's planning meeting", "Your invoice for December", "Re: Draft of the annual report",
            "Photos from the trip", "Server maintenance on Saturday", "Lunch next week?",
            "Build 214 passed", "Re: Contract renewal – questions", "New comment on your document",
            "Welcome to the team!", "Reminder: dentist appointment", "Weekly summary",
            "Fwd: Conference tickets", "Quarterly numbers",
        ]
        for i in subjects.indices {
            let sender = senders[i % senders.count]
            let text = """
            Hello,

            this is e-mail number \(i + 1) of the demo mailbox. It has a few lines of text so the reading pane has something to show.

            The next steps are in the attached plan; please have a look before Friday and send me your comments.

            Best regards,
            \(sender.0)
            """
            let m = MailMessage(uid: "\(accountID.uuidString)|INBOX|\(i)", accountID: accountID, remoteID: "\(i + 1)",
                                mailbox: "INBOX", mailboxRole: MailboxRole.inbox.rawValue,
                                fromAddress: sender.1, fromName: sender.0,
                                toAddresses: ["me@example.com", "team@example.org"],
                                ccAddresses: i % 3 == 0 ? ["office@example.org"] : [],
                                subject: subjects[i], preview: String(text.collapsedWhitespace.prefix(200)),
                                date: Date.now.addingTimeInterval(-Double(i) * 3600 * 19 - 600),
                                isRead: i > 3, isFlagged: i == 2, messageIDHeader: "<demo\(i)@example.org>")
            m.plainBody = text
            if i % 2 == 0 {
                m.htmlBody = "<html><body><h2>\(subjects[i])</h2>"
                    + text.components(separatedBy: "\n\n").map { "<p>\($0.replacingOccurrences(of: "\n", with: "<br>"))</p>" }.joined()
                    + "</body></html>"
            }
            context.insert(m)
        }
        for (i, title) in ["Send the report draft", "Book flights for the conference", "Call the bank", "Prepare slides"].enumerated() {
            let t = TaskItem(title: title, notes: "", dueDate: Date.now.addingTimeInterval(Double(i) * 86_400))
            t.heat = Double(3 - i) / 3
            context.insert(t)
        }
        context.insert(Note(title: "Ideas for the newsletter", plainText: "A short list of ideas for next month."))
        context.insert(Note(title: "Packing list", plainText: "Passport, charger, umbrella."))
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(JournalEntry(start: day.addingTimeInterval(9 * 3600), end: day.addingTimeInterval(10.5 * 3600), title: "Planning meeting"))
        context.insert(JournalEntry(start: day.addingTimeInterval(11 * 3600), end: day.addingTimeInterval(12 * 3600), title: "E-mails"))
        try? context.save()
    }

    static var mailboxes: [RemoteMailbox] {
        [
            RemoteMailbox(id: "INBOX", name: "Inbox", role: .inbox, unread: 4, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Drafts", name: "Drafts", role: .drafts, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Sent", name: "Sent", role: .sent, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Archive", name: "Archive", role: .archive, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Junk", name: "Junk", role: .junk, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Trash", name: "Trash", role: .trash, delimiter: "/", roleFromServer: true),
        ]
    }

    /// Walks through the screens. Each step waits until the screen has settled, then names it in
    /// /tmp/namehdemo/stage, where the workflow picks the name up for its screenshot.
    @MainActor
    static func run(mail: MailStore) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        mail.mailboxes[accountID] = mailboxes
        let center = CommandCenter.shared
        func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: nil) }

        await step("01-mail", wait: 5)
        post(selectFirst)
        await step("02-message")
        post(expandDetails)
        await step("03-details")
        post(scrollList)
        await step("04-scrolled")
        post(openWindow)
        await step("05-window", wait: 4)
        for (name, command) in [("06-calendar", AppCommand.goCalendar), ("07-tasks", .goTasks), ("08-notes", .newNote),
                                ("09-assistant", .goAssistant), ("10-settings", .goSettings), ("11-mail", .goMail)] {
            center.send(command)
            await step(name)
        }
        stage("done")
        try? await Task.sleep(for: .seconds(3))
        exit(0)
    }

    @MainActor
    private static func step(_ name: String, wait: Double = 3) async {
        try? await Task.sleep(for: .seconds(wait))
        print("DEMO step \(name)")
        stage(name)
        snapshot(name)
        try? await Task.sleep(for: .seconds(2.5))
    }

    static func stage(_ name: String) {
        try? name.write(to: folder.appendingPathComponent("stage"), atomically: true, encoding: .utf8)
    }

    /// The app's own picture of each window (the workflow's screenshot also shows the window toolbar).
    @MainActor
    private static func snapshot(_ name: String) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for (i, window) in windows.enumerated() where window.bounds.width > 100 {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: folder.appendingPathComponent("\(name)-app\(i).png"))
        }
    }
}
#endif
