#if NAMEH_DEMO
import SwiftUI
import SwiftData
import UIKit

/// Sample e-mails for the "Mac UI check" workflow: a full inbox, and the kinds of HTML that are hard to show on a phone.
/// Only in builds made with the NAMEH_DEMO flag.
enum DemoSamples {
    static let count = 2500

    /// The e-mails that get a screenshot of their own: a short name, the subject and the HTML.
    static var special: [(name: String, subject: String, html: String)] {
        [("wide-newsletter", "Winter offers – fixed 700 px layout", newsletter(0, width: 700)),
         ("wide-order", "Your order has been shipped", order),
         ("wide-persian", "گزارش ماهانه و خلاصه جلسه", persian),
         ("wide-table", "Meeting room bookings (wide table)", bookings),
         ("inline-picture", "Logo inside the text", picture)]
    }

    static func uid(_ remoteID: String) -> String { "\(DemoRun.accountID.uuidString)|INBOX|\(remoteID)" }

    static func fill(_ context: ModelContext) {
        // Older than everything the sample server reports, so a sync leaves them alone.
        let start = Date.now.addingTimeInterval(-15 * 86_400)
        for i in 0..<count {
            let sender = DemoRun.senders[i % DemoRun.senders.count]
            let fixed = i < special.count ? special[i] : nil
            let subject = fixed?.subject ?? "\(DemoRun.subjects[i % DemoRun.subjects.count]) #\(i / 3)"
            let m = MailMessage(uid: uid("many\(i)"), accountID: DemoRun.accountID, remoteID: "many\(i)", mailbox: "INBOX",
                                mailboxRole: "inbox", fromAddress: sender.1, fromName: sender.0,
                                toAddresses: ["me@example.com", "team@example.org"], ccAddresses: [],
                                subject: subject,
                                preview: String(DemoRun.text(i % 16).collapsedWhitespace.prefix(200)),
                                date: start.addingTimeInterval(-Double(i) * 1500), isRead: i % 9 != 0, isFlagged: i % 31 == 0,
                                messageIDHeader: "<many\(i)@example.org>")
            m.hasAttachments = (i % 7 == 0 && fixed == nil) || fixed?.name == "inline-picture"
            m.plainBody = nil
            // The last special one is not downloaded yet: its text and its picture come when it is opened.
            m.htmlBody = fixed?.name == "inline-picture" ? nil : fixed?.html ?? newsletter(i, width: 600)
            context.insert(m)
            if i % 500 == 499 { try? context.save() }
        }
    }

    /// Opens each special e-mail and names the step for the screenshot.
    @MainActor static func show() async {
        for (i, item) in special.enumerated() {
            NotificationCenter.default.post(name: DemoRun.openRow, object: nil, userInfo: ["uid": uid("many\(i)")])
            await DemoRun.step("p00-" + item.name, wait: 3)
            NotificationCenter.default.post(name: DemoRun.openRow, object: nil)
            try? await Task.sleep(for: .seconds(1.2))
        }
    }

    /// About 45 KB of tables and inline styles, as marketing e-mails have.
    static func newsletter(_ i: Int, width: Int) -> String {
        let half = width / 2 - 20
        var html = """
        <html><head><style>.wrap{width:\(width)px;background:#f4f6fb}.btn{background:#2f5bea;color:#fff;padding:12px 28px;border-radius:6px}</style></head>
        <body style="margin:0;font-size:13px;font-family:Arial">
        <table class="wrap" width="\(width)" cellpadding="0" cellspacing="0" border="0" align="center"><tr><td style="padding:24px 32px">
        <h1 style="font-size:26px">Issue \(i + 1): what is new</h1>
        """
        for n in 0..<14 {
            html += """
            <table width="\(width - 64)" cellpadding="0" cellspacing="0" border="0" style="margin-bottom:18px;background:#ffffff"><tr>
            <td width="\(half)" valign="top" style="width:\(half)px;padding:12px;font-size:13px;line-height:18px;color:#333333"><strong>Story \(n + 1)</strong><br>
            Our team looked at how people read long e-mails on small screens and what helps them to find the important part first.
            Short paragraphs, clear headings and one button are enough in most cases. <a href="https://example.com/\(n)">Read on</a></td>
            <td width="\(half)" valign="top" style="width:\(half)px;padding:12px;font-size:12px;line-height:17px;color:#666666">
            Second column with details about story \(n + 1): place, time, price and how to register for it before the end of the month.
            <br><br><span class="btn" style="display:inline-block;font-size:14px">Register</span></td>
            </tr></table>
            """
        }
        // Filler like the style blocks and hidden parts of real newsletters.
        html += "<div style=\"display:none;max-height:0;overflow:hidden\">" + String(repeating: "<span style=\"font-size:1px\">&nbsp;&zwnj;</span>", count: 500) + "</div>"
        return html + "<p style=\"font-size:10px;color:#999999\">You receive this e-mail because you subscribed.</p></td></tr></table></body></html>"
    }

    static let order = """
    <html><body style="margin:0;padding:0"><center><table width="640" cellpadding="0" cellspacing="0" style="width:640px;min-width:640px"><tr><td style="padding:0 40px">
    <p style="font-size:15px;white-space:nowrap">Hello, your order number 4711-0815-2026 has been handed over to the parcel service today.</p>
    <table width="560" border="0" cellpadding="8" style="border-collapse:collapse;font-size:12px"><tr style="background:#eef1f6"><th align="left">Article</th><th>Qty</th><th align="right">Price</th></tr>
    <tr><td>Desk lamp, white, with dimmer</td><td align="center">1</td><td align="right">39.90 €</td></tr>
    <tr><td>Extension cable 5 m</td><td align="center">2</td><td align="right">15.80 €</td></tr>
    <tr><td><b>Total</b></td><td></td><td align="right"><b>55.70 €</b></td></tr></table>
    <table width="560"><tr><td width="270" style="padding:10px;background:#f7f7f7;font-size:12px">Delivery address<br>Anna Berg<br>12 Sample Street<br>12345 Exampletown</td><td width="20"></td>
    <td width="270" style="padding:10px;background:#f7f7f7;font-size:12px">Payment<br>Invoice, payable within 14 days without deduction. Please use the order number as the reference.</td></tr></table>
    </td></tr></table></center></body></html>
    """

    static let persian = """
    <html><body style="margin:0"><div style="width:720px;margin:0 auto;direction:rtl;font-family:Tahoma;font-size:12px"><table width="720" dir="rtl"><tr><td width="480" style="padding:16px;font-size:12px;line-height:20px">
    <h2>خلاصه جلسه</h2><p>در این جلسه درباره برنامه ماه آینده صحبت شد و قرار شد هر گروه گزارش کوتاهی از کارهای انجام شده آماده کند. متن کامل گزارش تا پایان هفته برای همه فرستاده می‌شود.</p>
    <p>لطفاً پیش از روز پنجشنبه نظر خود را بفرستید تا در نسخه نهایی بیاید.</p></td>
    <td width="240" style="padding:16px;background:#f3f6ff;font-size:11px"><b>کارهای بعدی</b><br>۱. فهرست پرسش‌ها<br>۲. زمان جلسه بعد<br>۳. تقسیم کارها میان گروه‌ها</td></tr></table></div></body></html>
    """

    static let bookings: String = {
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri"]
        var rows = "<tr><th>Room</th>" + days.map { "<th width=\"140\">\($0)</th>" }.joined() + "</tr>"
        for room in ["Oslo", "Lisbon", "Shiraz", "Vienna"] {
            rows += "<tr><td><b>\(room)</b></td>" + days.map { _ in "<td width=\"140\" style=\"white-space:nowrap\">09:00–11:30 team</td>" }.joined() + "</tr>"
        }
        return "<html><body><p>The bookings of next week:</p><table border=\"1\" cellpadding=\"6\" style=\"border-collapse:collapse;font-size:12px\">\(rows)</table><p>Changes until Friday, please.</p></body></html>"
    }()

    static let picture = """
    <html><body><p>The new logo:</p><p><img src="cid:logo@demo" width="320" height="120" alt="Logo"></p><p>What do you think?</p></body></html>
    """

    /// The file parts of the e-mail with a picture inside its text: the picture and a real attachment.
    @MainActor static var pictureFiles: [MailAttachment] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 120)).image { c in
            UIColor.systemIndigo.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 320, height: 120))
            ("Logo" as NSString).draw(at: CGPoint(x: 110, y: 38), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 36), .foregroundColor: UIColor.white])
        }
        return [MailAttachment(filename: "logo.png", mimeType: "image/png", data: image.pngData() ?? Data(), contentID: "logo@demo"),
                MailAttachment(filename: "plan.txt", mimeType: "text/plain", data: Data("The plan".utf8))]
    }
}

/// Measures how smoothly the list scrolls and how fast e-mails open, with a full inbox. The numbers go to the app's log.
@MainActor
final class DemoSpeed: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var gaps: [Double] = []
    private var onFrame: (() -> Void)?

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append((now - last) * 1000) }
        last = now
        onFrame?()
    }

    private func start(_ onFrame: (() -> Void)? = nil) {
        gaps = []
        last = 0
        self.onFrame = onFrame
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Ends the measurement: how many frames were late, how much time was lost, and the longest pause.
    private func stop(_ name: String) {
        link?.invalidate()
        link = nil
        onFrame = nil
        let late = gaps.filter { $0 > 25 }
        let lost = late.reduce(0) { $0 + $1 - 16.7 }
        let total = gaps.reduce(0, +)
        print(String(format: "DEMO speed %@: %d frames in %.1f s, %d late, %.0f ms lost, longest pause %.0f ms",
                     name, gaps.count, total / 1000, late.count, lost, gaps.max() ?? 0))
    }

    private static func collection() -> UICollectionView? {
        var best: UICollectionView?
        func walk(_ v: UIView) {
            if let c = v as? UICollectionView, c.window != nil, c.bounds.height > 300,
               c.contentSize.height > (best?.contentSize.height ?? 0) { best = c }
            v.subviews.forEach(walk)
        }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).forEach(walk)
        return best
    }

    private func scroll(_ name: String, by step: CGFloat, seconds: Double) async {
        guard let list = Self.collection() else { print("DEMO speed \(name): no list found"); return }
        start {
            let end = max(0, list.contentSize.height - list.bounds.height)
            let y = min(end, max(-list.adjustedContentInset.top, list.contentOffset.y + step))
            list.contentOffset = CGPoint(x: list.contentOffset.x, y: y)
        }
        try? await Task.sleep(for: .seconds(seconds))
        stop(name)
        try? await Task.sleep(for: .seconds(0.7))
    }

    static func measure(mail: MailStore) async {
        let speed = DemoSpeed()
        try? await Task.sleep(for: .seconds(2))
        await speed.scroll("scroll down", by: 60, seconds: 6)
        // New mail and downloaded texts arrive while scrolling.
        let sync = Task { for _ in 0..<4 { await mail.refreshAll() } }
        await speed.scroll("scroll up during a sync", by: -60, seconds: 6)
        await sync.value
        await speed.scroll("back to the top", by: -400, seconds: 1.5)
        speed.start()
        await mail.refreshAll()
        speed.stop("one sync, nothing touched")

        var times: [Double] = []
        speed.start()
        for row in 18..<26 {
            DemoRun.pageShown = 0
            let from = CACurrentMediaTime()
            NotificationCenter.default.post(name: DemoRun.openRow, object: nil, userInfo: ["row": row])
            while DemoRun.pageShown == 0, CACurrentMediaTime() - from < 6 { try? await Task.sleep(for: .milliseconds(5)) }
            times.append((CACurrentMediaTime() - from) * 1000)
            try? await Task.sleep(for: .seconds(1.2))
            NotificationCenter.default.post(name: DemoRun.openRow, object: nil)
            try? await Task.sleep(for: .seconds(1))
        }
        speed.stop("opening 8 e-mails")
        print("DEMO speed e-mail on screen after (ms): " + times.map { String(Int($0)) }.joined(separator: ", "))
        // A real tap on a row goes through the list's own selection.
        if let list = collection(), let path = list.indexPathsForVisibleItems.sorted().dropFirst(3).first {
            DemoRun.pageShown = 0
            DemoRun.selected = false
            list.selectItem(at: path, animated: false, scrollPosition: [])
            list.delegate?.collectionView?(list, didSelectItemAt: path)
            try? await Task.sleep(for: .seconds(2.5))
            // (An e-mail without HTML has no page that could report itself.)
            print("DEMO tap on a row: \(DemoRun.selected || DemoRun.pageShown > 0 ? "an e-mail opened" : "NOTHING OPENED")")
            NotificationCenter.default.post(name: DemoRun.openRow, object: nil)
            try? await Task.sleep(for: .seconds(1.2))
        }
    }
}
#endif
