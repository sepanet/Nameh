import Foundation

/// The e-mail being answered or forwarded. It is not put into the editor as text: it keeps its own HTML,
/// so the sender's layout (tables, colours, fonts, pictures) reaches the recipients as it was written.
struct QuotedOriginal: Sendable {
    enum Kind: Sendable { case reply, forward }

    var kind: Kind
    /// "On …, X wrote:" or the lines of the forwarded-message header.
    var headerLines: [String]
    /// The original body as HTML: the content of its <body>, with its own styles.
    var html: String
    var plain: String
    var rtl: Bool
    /// Pictures shown inside the original (cid:), sent along so the quote still shows them.
    var inlineParts: [OutgoingPart]
    /// Forward only: the original's attached files.
    var files: [OutgoingPart]

    @MainActor init(_ m: MailMessage, kind: Kind, attachments: [MailAttachment]) {
        self.kind = kind
        let header = QuoteHeader(for: m)
        headerLines = kind == .reply ? [header.reply(m)] : header.forward(m).components(separatedBy: "\n")
        plain = m.bodyText
        rtl = m.bodyText.isRTL
        let body: String
        if let source = m.htmlBody, !source.trimmed.isEmpty {
            body = Self.bodyHTML(source)
        } else {
            body = "<div dir=\"auto\" style=\"white-space: pre-wrap;\">\(m.bodyText.htmlEscaped)</div>"
        }
        html = body
        var inline: [OutgoingPart] = []
        var files: [OutgoingPart] = []
        for a in attachments {
            // A signature only proves the original message; it means nothing next to a new one.
            if a.mimeType.lowercased().contains("pkcs7-signature") || a.filename.lowercased().hasSuffix(".p7s") { continue }
            var part = OutgoingPart(filename: a.filename, mimeType: a.mimeType, data: a.data, contentID: nil)
            if let cid = a.contentID, !cid.isEmpty, body.range(of: "cid:" + cid, options: .caseInsensitive) != nil {
                part.contentID = cid
                inline.append(part)
            } else if kind == .forward {
                files.append(part)
            }
        }
        inlineParts = inline
        self.files = files
    }

    // MARK: What is sent

    /// Goes after the user's own text in the HTML part.
    var outgoingHTML: String {
        let head = headerLines.map(\.htmlEscaped).joined(separator: "<br>")
        let dir = rtl ? "rtl" : "ltr"
        switch kind {
        case .reply:
            let side = rtl ? "right" : "left"
            return """
            <br><div class="nameh_quote"><div dir="auto">\(head)</div>\
            <blockquote type="cite" dir="\(dir)" style="margin: 0; margin-\(side): 0.8ex; border-\(side): 1px solid #ccc; padding-\(side): 1ex;">\
            \(html)</blockquote></div>
            """
        case .forward:
            return """
            <br><div class="nameh_forward"><div dir="auto" style="color: #555;">\(head)</div><br>\
            <div dir="\(dir)">\(html)</div></div>
            """
        }
    }

    /// Goes after the user's own text in the plain-text part.
    var outgoingPlain: String {
        let head = headerLines.joined(separator: "\n")
        switch kind {
        case .reply:
            return head + "\n" + plain.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        case .forward:
            return head + "\n\n" + plain
        }
    }

    /// The quote as the composer shows it: pictures inside it become data: URLs the web view can load.
    var previewHTML: String {
        var out = outgoingHTML
        for p in inlineParts {
            guard let cid = p.contentID, p.data.count < 8_000_000 else { continue }
            let mime = p.mimeType.hasPrefix("image/") ? p.mimeType : "image/png"
            out = out.replacingOccurrences(of: "cid:" + cid, with: "data:\(mime);base64,\(p.data.base64EncodedString())",
                                           options: .caseInsensitive)
        }
        return out
    }

    // MARK: Taking the body out of a whole HTML document

    /// The part of an HTML e-mail inside <body>, plus the styles from its <head>, without scripts.
    /// The body's own look (background, text colour, direction) moves to a wrapping <div>.
    static func bodyHTML(_ source: String) -> String {
        let s = source.replacingOccurrences(of: #"(?is)<script\b.*?</script\s*>"#, with: "", options: .regularExpression)
        let ns = s as NSString
        let all = NSRange(location: 0, length: ns.length)

        var headStyles = ""
        if let headRE = try? NSRegularExpression(pattern: #"(?is)<head\b[^>]*>(.*?)</head\s*>"#),
           let head = headRE.firstMatch(in: s, range: all),
           let styleRE = try? NSRegularExpression(pattern: #"(?is)<style\b[^>]*>.*?</style\s*>"#) {
            let headText = ns.substring(with: head.range(at: 1))
            let hns = headText as NSString
            for m in styleRE.matches(in: headText, range: NSRange(location: 0, length: hns.length)) {
                headStyles += hns.substring(with: m.range)
            }
        }

        if let bodyRE = try? NSRegularExpression(pattern: #"(?is)<body\b([^>]*)>(.*?)(?:</body\s*>|\z)"#),
           let m = bodyRE.firstMatch(in: s, range: all) {
            let attributes = ns.substring(with: m.range(at: 1))
            let inner = ns.substring(with: m.range(at: 2))
            return "<div\(wrapperAttributes(attributes))>\(headStyles)\(inner)</div>"
        }
        // No <body>: a fragment, or a document without one.
        var inner = s.replacingOccurrences(of: #"(?is)<head\b.*?</head\s*>"#, with: "", options: .regularExpression)
        inner = inner.replacingOccurrences(of: #"(?is)<!doctype[^>]*>|</?html\b[^>]*>"#, with: "", options: .regularExpression)
        return "<div>\(headStyles)\(inner)</div>"
    }

    /// Keeps what <body> said about colours, background and direction, as attributes of the wrapping <div>.
    private static func wrapperAttributes(_ attributes: String) -> String {
        func value(_ name: String) -> String? {
            let pattern = "(?i)\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
            guard let c = attributes.captures(pattern) else { return nil }
            let v = c.dropFirst().first { !$0.isEmpty } ?? ""
            return v.isEmpty ? nil : v
        }
        var css: [String] = []
        if let style = value("style") { css.append(style.trimmingCharacters(in: CharacterSet(charactersIn: "; "))) }
        if let bg = value("bgcolor") { css.append("background-color: \(bg)") }
        if let text = value("text") { css.append("color: \(text)") }
        var out = ""
        if !css.isEmpty { out += " style=\"\(css.joined(separator: "; ").replacingOccurrences(of: "\"", with: "'"))\"" }
        if let dir = value("dir"), ["rtl", "ltr", "auto"].contains(dir.lowercased()) { out += " dir=\"\(dir.lowercased())\"" }
        return out
    }
}
