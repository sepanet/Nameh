import Foundation

/// "Just the point": an e-mail without greeting, sign-off, signature, contact details and quoted history.
enum MailEssence {
    private static let greetings = [
        "hi", "hello", "hey", "dear", "good morning", "good afternoon", "good evening", "greetings",
        "hallo", "liebe", "lieber", "liebe grüße", "sehr geehrte", "sehr geehrter", "guten tag", "guten morgen", "moin", "servus",
        "bonjour", "bonsoir", "salut", "cher", "chère", "madame", "monsieur",
        "hola", "estimado", "estimada", "buenos días", "buenas tardes",
        "سلام", "درود", "با سلام", "سلام و احترام", "سلام و وقت بخیر", "عرض سلام", "جناب", "سرکار", "همکار گرامی", "دوست عزیز",
    ]
    private static let closings = [
        "best regards", "kind regards", "warm regards", "regards", "best wishes", "best,", "best", "cheers", "sincerely",
        "thanks", "thank you", "many thanks", "thanks in advance", "thx", "talk soon", "see you",
        "mit freundlichen grüßen", "mit freundlichen grüssen", "freundliche grüße", "viele grüße", "beste grüße", "liebe grüße",
        "herzliche grüße", "schöne grüße", "grüße", "gruß", "lg", "vg", "mfg", "danke", "vielen dank", "danke im voraus",
        "cordialement", "bien à vous", "salutations", "merci", "bonne journée",
        "saludos", "atentamente", "un saludo", "gracias", "muchas gracias",
        "با احترام", "با سپاس", "با تشکر", "ارادتمند", "سپاس", "سپاسگزارم", "ممنون", "مرسی", "قربان شما", "خدانگهدار", "موفق باشید", "پیروز باشید",
    ]
    /// Lines that only carry contact details.
    private static let contactPatterns = [
        #"^(tel|phone|fon|telefon|mobil|mobile|handy|fax|cell|تلفن|موبایل|همراه|فکس)\.?\s*[:.]?\s*[+\d(]"#,
        #"^[+\d][\d\s()/.-]{6,}$"#,
        #"^(e-?mail|mail|web|www|url|ایمیل|وب)\s*[:.]"#,
        #"^(https?://|www\.)\S+$"#,
        #"^[\w.+-]+@[\w-]+(\.[\w-]+)+$"#,
        #"^\d{4,5}\s+\p{L}+"#, // postcode + city
        #"^\p{L}+(straße|strasse|str\.|weg|platz|allee|gasse)\s*\d"#,
        #"^(sent from my|gesendet von meinem|envoyé de mon|enviado desde mi|von meinem iphone)"#,
    ]

    static func extract(_ text: String) -> String {
        var lines = MailContent(text).main.components(separatedBy: "\n")
        // Greeting: the first non-empty line, when it is short and starts like a greeting.
        if let first = lines.firstIndex(where: { !$0.trimmed.isEmpty }) {
            let l = normalized(lines[first])
            if l.count < 70, greetings.contains(where: { l == $0 || l.hasPrefix($0 + " ") || l.hasPrefix($0 + ",") }) {
                lines.remove(at: first)
            }
        }
        // Closing: the last short sign-off and everything after it.
        if let off = lines.lastIndex(where: { raw in
            let l = normalized(raw)
            return !l.isEmpty && l.count < 45 && closings.contains(where: { l == $0 || l.hasPrefix($0 + " ") })
        }), lines[off...].filter({ !$0.trimmed.isEmpty }).count <= 12 {
            lines = Array(lines[..<off])
        }
        lines = lines.filter { raw in
            let l = raw.trimmed.lowercased()
            return !contactPatterns.contains { l.range(of: $0, options: .regularExpression) != nil }
        }
        return collapse(lines)
    }

    static func normalized(_ line: String) -> String {
        line.trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.!،:;-–—"))
    }

    static func collapse(_ lines: [String]) -> String {
        var out: [String] = []
        for line in lines {
            if line.trimmed.isEmpty, out.last?.trimmed.isEmpty ?? true { continue }
            out.append(line.trimmingCharacters(in: .whitespaces))
        }
        while out.last?.trimmed.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }
}

/// A long reply / forward chain split into one entry per message, like a chat.
struct ThreadPart: Identifiable {
    let id: Int
    var author: String
    var date: String?
    var text: String
}

enum MailThread {
    private static let separators = [
        "-----original message-----", "----- original message -----", "-----ursprüngliche nachricht-----",
        "----- ursprüngliche nachricht -----", "-----message d'origine-----", "-----mensaje original-----",
        "---------- forwarded message", "-------- forwarded message", "begin forwarded message",
        "---------- weitergeleitete nachricht", "-------- weitergeleitete nachricht", "-------- message transféré",
        "---------- mensaje reenviado", "________________________________",
    ]
    private static let wrote: [(pattern: String, name: Int)] = [
        (#"^on (.{4,200}?),? (.{1,120}?) wrote:?$"#, 2),
        (#"^am (.{4,200}?) schrieb (.{1,120}?):?$"#, 2),
        (#"^le (.{4,200}?),? (.{1,120}?) a écrit ?:?$"#, 2),
        (#"^el (.{4,200}?),? (.{1,120}?) escribió:?$"#, 2),
        (#"^(.{1,120}?) (?:در )?(.{0,80}?)\s*نوشت(?:ه است)?\s*:$"#, 1),
    ]
    private static let fromLabels = ["from:", "von:", "de:", "de :", "از:"]
    private static let dateLabels = ["sent:", "date:", "gesendet:", "datum:", "envoyé :", "envoyé:", "enviado:", "fecha:", "تاریخ:"]
    private static let headerLabels = fromLabels + dateLabels + ["to:", "an:", "à:", "à :", "para:", "cc:", "subject:", "betreff:",
                                                                  "objet :", "objet:", "asunto:", "به:", "موضوع:", "reply-to:"]

    /// `firstAuthor` names the sender of the newest message (the e-mail itself).
    static func parse(_ text: String, firstAuthor: String, firstDate: String?) -> [ThreadPart] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var parts: [ThreadPart] = []
        var author = firstAuthor
        var date = firstDate
        var current: [String] = []

        func flush() {
            let body = MailEssence.extract(current.joined(separator: "\n"))
            if !body.trimmed.isEmpty {
                parts.append(ThreadPart(id: parts.count, author: author, date: date, text: body))
            }
            current = []
        }

        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmed
            let lower = line.lowercased()

            // "On …, Name wrote:" — the rest is quoted, usually with "> ".
            if let match = wroteMatch(lower, original: line) {
                flush()
                author = match.name
                date = match.date
                // Remove one quote level from what follows.
                let rest = lines[(i + 1)...].map { l -> String in
                    var s = Substring(l)
                    if s.hasPrefix(">") { s = s.dropFirst(); if s.hasPrefix(" ") { s = s.dropFirst() } }
                    return String(s)
                }
                lines = Array(lines[...i]) + rest
                i += 1
                continue
            }
            // "----- Original Message -----" / forwarded block / Outlook "From: … Sent: …".
            let isSeparator = separators.contains { lower.hasPrefix($0) }
            let isOutlook = fromLabels.contains { lower.hasPrefix($0) }
                && lines[(i + 1)..<min(lines.count, i + 5)].contains { l in dateLabels.contains { l.trimmed.lowercased().hasPrefix($0) } }
            if isSeparator || isOutlook {
                flush()
                var j = isSeparator ? i + 1 : i
                var name: String?
                var when: String?
                // Read the header lines that follow.
                while j < lines.count {
                    let h = lines[j].trimmed
                    let hl = h.lowercased()
                    if h.isEmpty { if name != nil { j += 1; break }; j += 1; continue }
                    guard let label = headerLabels.first(where: { hl.hasPrefix($0) }) else { break }
                    let value = String(h.dropFirst(label.count)).trimmed
                    if fromLabels.contains(label) { name = displayName(value) }
                    if dateLabels.contains(label) { when = value }
                    j += 1
                }
                author = name ?? String(localized: "Earlier message")
                date = when
                i = j
                continue
            }
            current.append(raw)
            i += 1
        }
        flush()
        return parts
    }

    private static func wroteMatch(_ lower: String, original: String) -> (name: String, date: String?)? {
        guard lower.count < 300 else { return nil }
        for (pattern, nameGroup) in wrote {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = regex.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)) else { continue }
            func group(_ n: Int) -> String? {
                guard n < m.numberOfRanges, let r = Range(m.range(at: n), in: original) else { return nil }
                return String(original[r]).trimmed
            }
            guard let name = group(nameGroup), !name.isEmpty else { continue }
            let dateGroup = nameGroup == 1 ? 2 : 1
            return (displayName(name), group(dateGroup).flatMap { $0.isEmpty ? nil : $0 })
        }
        return nil
    }

    /// "Anna Fleck <anna@x.de>" → "Anna Fleck"; a bare address stays as it is.
    static func displayName(_ value: String) -> String {
        var v = value
        if let lt = v.firstIndex(of: "<") {
            let name = v[..<lt].trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !name.isEmpty { return name }
            v = String(v[v.index(after: lt)...]).trimmingCharacters(in: CharacterSet(charactersIn: ">"))
        }
        if let bracket = v.range(of: " [mailto:") { v = String(v[..<bracket.lowerBound]) }
        return v.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")).trimmed
    }
}
