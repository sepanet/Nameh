import Foundation

/// Everything the reading page needs to know about an e-mail's text, worked out once and off the main thread:
/// the HTML with its pictures put in, whether it quotes earlier e-mails, its language and direction. For a long
/// newsletter this takes long enough to be felt, so it must not happen while a page slides in or a list scrolls.
struct PreparedMail: Sendable {
    let uid: String
    let key: String
    /// The HTML ready for the web view; empty for a plain-text e-mail.
    let html: String
    let hasQuoted: Bool
    let remoteImages: Bool
    let pictures: Bool
    let isRTL: Bool
    let language: String?
    /// Content-IDs of the pictures the text shows. These parts belong to the text and are not listed as files.
    let shownInText: Set<String>
    let invitation: Invitation?
    /// The "Unsubscribe" link of its text, if it has one.
    let unsubscribe: URL?

    /// The files of the e-mail without the pictures its text shows.
    func files(_ all: [MailAttachment]) -> [MailAttachment] {
        all.filter { !Self.isShown($0, in: shownInText) }
    }

    static func isShown(_ file: MailAttachment, in references: Set<String>) -> Bool {
        guard let id = file.contentID, !id.isEmpty else { return false }
        return references.contains(id.lowercased())
    }

    private static let reference = try? NSRegularExpression(pattern: #"cid:([^"'\s<>)]+)"#, options: .caseInsensitive)

    /// The `cid:` references as they are written in the HTML, each with the Content-ID it names.
    private static func references(_ html: String) -> [(written: String, id: String)] {
        guard html.range(of: "cid:", options: .caseInsensitive) != nil, let reference else { return [] }
        let text = html as NSString
        var seen = Set<String>()
        return reference.matches(in: html, range: NSRange(location: 0, length: text.length)).compactMap { m in
            let whole = text.substring(with: m.range), raw = text.substring(with: m.range(at: 1))
            guard seen.insert(whole).inserted else { return nil }
            let plain = raw.replacingOccurrences(of: "&amp;", with: "&")
            return (whole, (plain.removingPercentEncoding ?? plain).lowercased())
        }
    }

    static func shownInText(_ html: String?) -> Set<String> {
        Set(references(html ?? "").map(\.id))
    }

    static func make(uid: String, key: String, html stored: String?, text: String, files: [MailAttachment]) -> PreparedMail {
        let source = stored ?? ""
        let found = references(source)
        // Pictures attached inside the e-mail (cid:) become data: URLs so the web view can show them.
        // Longer names first: "cid:image1" is also the beginning of "cid:image10".
        var html = source
        var placed = Set<String>()
        for (written, id) in found.sorted(by: { $0.written.count > $1.written.count }) {
            guard let a = files.first(where: { $0.contentID?.lowercased() == id }), a.data.count < 8_000_000 else { continue }
            let mime = a.mimeType.hasPrefix("image/") ? a.mimeType : "image/png"
            html = html.replacingOccurrences(of: written, with: "data:\(mime);base64,\(a.data.base64EncodedString())")
            placed.insert(id)
        }
        html = HTMLComposer.revealStandaloneCites(html)
        func has(_ pattern: String) -> Bool { source.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        let plain = text.isEmpty ? source.strippedHTML : text
        return PreparedMail(
            uid: uid, key: key, html: html,
            hasQuoted: HTMLComposer.hasQuotedParts(source),
            remoteImages: has(#"<img[^>]+src\s*=\s*["']?https?:"#) || has(#"url\(\s*["']?https?:"#) || has(#"background\s*=\s*["']?https?:"#),
            pictures: has(#"<img[^>]+src\s*=\s*["']?(https?:|cid:|data:image)"#),
            isRTL: plain.isRTL, language: plain.dominantLanguageCode,
            shownInText: placed, invitation: Invitation.find(in: files), unsubscribe: Unsubscribe.link(in: source))
    }
}

/// The e-mails prepared last, so going back and forth between them is instant.
@MainActor
enum PreparedMails {
    private static var cache: [String: PreparedMail] = [:]
    private static var order: [String] = []

    static func key(_ m: MailMessage, html: String?, files: [MailAttachment]?) -> String {
        "\(m.uid)|\(files?.count ?? -1)|\(html?.utf8.count ?? -1)|\(m.plainBody?.utf8.count ?? -1)"
    }

    static func cached(_ key: String) -> PreparedMail? { cache[key] }

    @discardableResult
    static func prepare(_ m: MailMessage, html: String?, files: [MailAttachment]?) async -> PreparedMail? {
        guard m.isLive else { return nil }
        let key = Self.key(m, html: html, files: files)
        if let hit = cache[key] { return hit }
        let uid = m.uid
        // The text the e-mail brings along; without one the HTML's own text is used.
        var text = m.plainBody ?? ""
        if text.trimmed.isEmpty { text = html == nil ? m.preview : "" }
        let (plain, attached) = (text, files ?? [])
        let made = await Task.detached(priority: .userInitiated) {
            PreparedMail.make(uid: uid, key: key, html: html, text: plain, files: attached)
        }.value
        if cache[key] == nil { order.append(key) }
        cache[key] = made
        while order.count > 24 { cache[order.removeFirst()] = nil }
        return made
    }
}
