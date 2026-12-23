import Foundation

/// What "Recent e-mails" shows (Settings › Mail list › Recent e-mails): everything of the last day or days, and from a
/// longer time only what still needs attention.
struct RecentMailRules: Codable, Equatable, Hashable {
    /// Everything of this many days, today included (0: only what matches a condition below).
    var allDays = 1
    /// How many days back the conditions look, today included.
    var days = 10
    var unread = true
    var flagged = true
    var tagged = true
    var attachments = false
    var notes = false
    /// Accounts left out of this view (they stay everywhere else).
    var withoutAccounts: [UUID] = []

    static let allDayChoices = [0, 1, 2, 3, 7]
    static let dayChoices = [3, 5, 7, 10, 14, 21, 30, 60, 90]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var d = Self()
        d.allDays = max(0, c.value(.allDays) ?? d.allDays)
        d.days = max(1, c.value(.days) ?? d.days)
        d.unread = c.value(.unread) ?? d.unread
        d.flagged = c.value(.flagged) ?? d.flagged
        d.tagged = c.value(.tagged) ?? d.tagged
        d.attachments = c.value(.attachments) ?? d.attachments
        d.notes = c.value(.notes) ?? d.notes
        d.withoutAccounts = c.value(.withoutAccounts) ?? d.withoutAccounts
        self = d
    }

    private var hasConditions: Bool { unread || flagged || tagged || attachments || notes }

    private static func start(_ days: Int, _ calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: .now)
        return calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
    }

    /// Nothing older than this is in the view.
    func earliest(_ calendar: Calendar) -> Date {
        Self.start(max(allDays, hasConditions ? days : 0, 1), calendar)
    }

    /// The test for one e-mail, with the dates worked out once for the whole list.
    func test(_ calendar: Calendar) -> (MailMessage) -> Bool {
        let whole = allDays > 0 ? Self.start(allDays, calendar) : .distantFuture
        let from = Self.start(days, calendar)
        let without = Set(withoutAccounts)
        return { m in
            if !without.isEmpty, without.contains(m.accountID) { return false }
            let date = m.date
            if date >= whole { return true }
            guard date >= from else { return false }
            return unread && !m.isRead || flagged && m.isFlagged || tagged && !m.tags.isEmpty
                || attachments && m.hasAttachments || notes && !m.liveComments.isEmpty
        }
    }
}
