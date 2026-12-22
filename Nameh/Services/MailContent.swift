import Foundation

/// Splits a plain-text e-mail into what the sender actually wrote, their signature,
/// and the quoted history of earlier replies / forwards.
struct MailContent {
    var main: String
    var signature: String?
    var quoted: String?

    init(_ text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let quoteStart = Self.quoteStart(lines)
        var body = Array(lines[..<quoteStart])
        let rest = Array(lines[quoteStart...])
        quoted = Self.joined(rest)

        if let sig = Self.signatureStart(body) {
            signature = Self.joined(Array(body[sig...]))
            body = Array(body[..<sig])
        }
        main = Self.joined(body) ?? text.trimmed
    }

    @MainActor private static var last: (text: String, content: MailContent)?

    /// The same text is asked for on every redraw of an open e-mail; finding quotes and signatures takes many searches.
    @MainActor static func cached(_ text: String) -> MailContent {
        if let last, last.text == text { return last.content }
        let content = MailContent(text)
        last = (text, content)
        return content
    }

    var hasExtras: Bool { signature != nil || quoted != nil }
    var full: String { [main, signature, quoted].compactMap { $0 }.joined(separator: "\n\n") }

    private static func joined(_ lines: [String]) -> String? {
        let text = lines.joined(separator: "\n").trimmed
        return text.isEmpty ? nil : text
    }

    // MARK: Quoted history

    private static let headerStarts = [
        "-----original message-----", "----- original message -----", "-----ursprüngliche nachricht-----",
        "----- ursprüngliche nachricht -----", "-----message d'origine-----", "-----mensaje original-----",
        "---------- forwarded message", "-------- forwarded message", "begin forwarded message:",
        "---------- weitergeleitete nachricht", "-------- weitergeleitete nachricht", "-------- message transféré",
        "---------- mensaje reenviado", "________________________________",
    ]
    private static let wrotePatterns = [
        #"^on .{6,200} wrote:?$"#, #"^am .{6,200} schrieb .{1,200}:?$"#, #"^le .{6,200} a écrit ?:?$"#,
        #"^el .{6,200} escribió:?$"#, #"^.{3,200} (نوشت|نوشته است|نوشت:)\s*:?$"#,
    ]
    private static let fromLabels = ["from:", "von:", "de :", "de:", "از:"]
    private static let dateLabels = ["sent:", "date:", "gesendet:", "datum:", "envoyé :", "envoyé:", "enviado:", "fecha:", "تاریخ:"]

    private static func quoteStart(_ lines: [String]) -> Int {
        let own = simpleQuoteStart(lines)
        // The thread parser knows more markers (all languages, wrapped attributions, header blocks after rules).
        // Bare "> " blocks stay with the rule below, which keeps answers written between quotes.
        if let b = QuoteMarkers.firstBoundary(lines), b.author != nil || !b.quoted { return min(own, b.start) }
        return own
    }

    private static func simpleQuoteStart(_ lines: [String]) -> Int {
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmed.lowercased()
            guard !line.isEmpty else { continue }
            if headerStarts.contains(where: { line.hasPrefix($0) }) { return i }
            if wrotePatterns.contains(where: { line.range(of: $0, options: .regularExpression) != nil }) { return i }
            // Outlook style: "From: …" followed by "Sent: …" a few lines below.
            if fromLabels.contains(where: { line.hasPrefix($0) }) {
                let next = lines[(i + 1)..<min(lines.count, i + 5)].map { $0.trimmed.lowercased() }
                if next.contains(where: { l in dateLabels.contains(where: { l.hasPrefix($0) }) }) { return i }
            }
            // A block of "> " lines that runs to the end (or nearly) is quoted history, unless the line
            // before it introduces it as content ("Information:" in ticket notifications).
            if line.hasPrefix(">"), !introducedAsContent(lines, before: i) {
                let tail = lines[i...].filter { !$0.trimmed.isEmpty }
                if tail.filter({ $0.trimmed.hasPrefix(">") }).count * 10 >= tail.count * 7 { return i }
            }
        }
        return lines.count
    }

    /// True when the last text line before `index` ends with a colon: "Information:", "Details:" …
    /// ("… wrote:" lines never get here: they already started the quote).
    private static func introducedAsContent(_ lines: [String], before index: Int) -> Bool {
        guard let prev = lines[..<index].last(where: { !$0.trimmed.isEmpty && !$0.trimmed.hasPrefix(">") }) else { return false }
        let t = prev.trimmed
        return t.hasSuffix(":") || t.hasSuffix("：")
    }

    // MARK: Signature

    private static let signOffs = [
        "best regards", "kind regards", "regards", "best,", "thanks,", "thank you,", "cheers", "sincerely",
        "mit freundlichen grüßen", "mit freundlichen grüssen", "freundliche grüße", "viele grüße", "beste grüße",
        "liebe grüße", "lg", "mfg", "cordialement", "bien à vous", "salutations", "saludos", "atentamente",
        "un saludo", "با احترام", "با سپاس", "با تشکر", "ارادتمند", "سپاس",
    ]

    private static func signatureStart(_ lines: [String]) -> Int? {
        // Standard delimiter "-- "
        if let i = lines.lastIndex(where: { $0 == "-- " || $0.trimmed == "--" }) { return i }
        // Otherwise: what follows the last sign-off and the sender's name (only near the end, and only if it is long).
        let searchFrom = max(0, lines.count - 25)
        guard let off = lines[searchFrom...].lastIndex(where: { raw in
            let l = raw.trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.!،"))
            return !l.isEmpty && l.count < 40 && signOffs.contains(where: { l == $0 || l.hasPrefix($0 + " ") })
        }) else { return nil }
        var nameLine = off + 1
        while nameLine < lines.count, lines[nameLine].trimmed.isEmpty { nameLine += 1 }
        let cut = nameLine + 1
        let remaining = lines[min(cut, lines.count)...].filter { !$0.trimmed.isEmpty }
        return remaining.count >= 2 ? cut : nil
    }

    // MARK: Speech

    /// Text to read aloud: no links, addresses, separators or bracketed image placeholders.
    static func speakable(_ text: String) -> String {
        var s = text
        let patterns = [
            #"<?(https?://|www\.)[^\s>]+>?"#, #"<?mailto:[^\s>]+>?"#, #"[\w.+-]+@[\w-]+(\.[\w-]+)+"#,
            #"\[(image|cid|bild|imagen)[^\]]*\]"#, #"[-_=*~]{4,}"#,
        ]
        for p in patterns {
            s = s.replacingOccurrences(of: p, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        return s.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    }
}
