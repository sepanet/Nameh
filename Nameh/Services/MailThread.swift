import Foundation

/// A long reply / forward chain split into one entry per message, like a chat.
struct ThreadPart: Identifiable {
    let id: Int
    var author: String
    var date: String?
    var text: String
}

/// Where earlier messages start inside an e-mail: the lines that mail programs put before a quoted reply or a
/// forwarded message, in the languages and layouts they use.
///
/// - Attribution lines: "On Wed, 3 Dec 2025, Max <max@x.de> wrote:", "Am 03.12.2025 um 10:00 schrieb Max:",
///   "Max schrieb am 03.12.2025:", "Le … a écrit :", "El … escribió:", "Il … ha scritto:", "Op … schreef …:",
///   "در … نوشت:" …, also when the line was wrapped over two or three lines.
/// - Separators: "-----Original Message-----", "-----Ursprüngliche Nachricht-----", "-------- Original-Nachricht --------"
///   (GMX, web.de), "---------- Forwarded message ---------", "-------- Weitergeleitete Nachricht --------"
///   (Thunderbird), "Begin forwarded message:" / "Anfang der weitergeleiteten Nachricht:" (Apple Mail), a line of
///   underscores (Outlook) – each usually followed by a header block.
/// - Header blocks without a separator (Outlook, web.de): "Von: … / Gesendet: … / An: … / Betreff: …" in any order,
///   labels possibly in bold ("*From:*").
/// - Quoted lines ("> ") that no attribution introduces.
enum QuoteMarkers {
    struct Boundary {
        /// First line of the marker.
        var start: Int
        /// First line of the earlier message's own text.
        var contentStart: Int
        var author: String?
        var date: String?
        /// The earlier message is the block of "> " lines that follows (one quote level is removed from it).
        var quoted: Bool
    }

    private static let separatorWords = [
        "original message", "original-nachricht", "originalnachricht", "original nachricht", "ursprüngliche nachricht",
        "forwarded message", "weitergeleitete nachricht", "weitergeleitete e-mail", "message d'origine", "message d’origine",
        "message original", "message transféré", "mensaje original", "mensaje reenviado", "messaggio originale",
        "messaggio inoltrato", "oorspronkelijk bericht", "doorgestuurd bericht", "mensagem original", "mensagem encaminhada",
        "پیام اصلی", "پیام هدایت‌شده", "پیام هدایت شده", "پیام ارسال‌شده", "پیام بازارسال‌شده", "الرسالة الأصلية",
        "رسالة معاد توجيهها", "исходное сообщение", "пересланное сообщение",
    ]
    private static let forwardIntros = [
        "begin forwarded message", "anfang der weitergeleiteten nachricht", "beginn der weitergeleiteten nachricht",
        "début du message réexpédié", "début du message transféré", "inicio del mensaje reenviado",
        "inizio messaggio inoltrato", "begin doorgestuurd bericht", "início da mensagem reencaminhada",
    ]

    /// (pattern, name group, date group) – matched against one (possibly re-joined) line, case-insensitive.
    private static let attributions: [(String, Int, Int?)] = [
        (#"^on (.{4,200}?),? (.{1,160}?) wrote\s*:?$"#, 2, 1),
        (#"^am (.{4,200}?) schrieb (.{1,160}?)\s*:?$"#, 2, 1),
        (#"^(.{1,160}?) schrieb am (.{4,200}?)\s*:$"#, 1, 2),
        (#"^(.{1,160}?) hat am (.{4,200}?) geschrieben\s*:$"#, 1, 2),
        (#"^le (.{4,200}?),? (.{1,160}?) a [ée]crit\s*:?$"#, 2, 1),
        (#"^el (.{4,200}?),? (.{1,160}?) escribi[óo]\s*:?$"#, 2, 1),
        (#"^il (.{4,200}?),? (.{1,160}?) ha scritto\s*:?$"#, 2, 1),
        (#"^op (.{4,200}?) (?:schreef|heeft) (.{1,160}?)(?: het volgende geschreven)?\s*:?$"#, 2, 1),
        (#"^em (.{4,200}?),? (.{1,160}?) escreveu\s*:?$"#, 2, 1),
        (#"^(?:در تاریخ|در|تاریخ) (.{4,200}?)[،,]?\s+(.{1,160}?)\s*نوشت(?:ه است)?\s*:$"#, 2, 1),
        (#"^في (.{4,200}?)[،,]?\s*(?:كتب|كتبت) (.{1,160}?)\s*:$"#, 2, 1),
        (#"^(?:quoting|zitat von|citation de|cita de) (.{1,160}?)\s*:$"#, 1, nil),
        // Name only: "Max Mustermann <max@x.de> wrote:" – the name must look like one (an address or a few words).
        (#"^(.{1,100}?) (?:wrote|schrieb|a [ée]crit|escribi[óo]|ha scritto|schreef|escreveu|نوشت|كتب)\s*:$"#, 1, nil),
    ]
    private static let attributionStarts = ["on ", "am ", "le ", "el ", "il ", "op ", "em ", "در ", "في ", "quoting ", "zitat "]

    enum Field { case from, date, to, cc, subject, other }
    private static let labels: [(String, Field)] = {
        var out: [(String, Field)] = []
        func add(_ words: [String], _ f: Field) { out += words.map { ($0, f) } }
        add(["from", "von", "de", "da", "van", "absender", "expéditeur", "remitente", "از", "فرستنده", "من", "от"], .from)
        add(["sent", "date", "gesendet", "datum", "envoyé", "enviado", "fecha", "inviato", "data", "verzonden", "verstuurd",
             "تاریخ", "ارسال شده", "ارسال‌شده", "التاريخ", "أرسل", "отправлено", "дата"], .date)
        add(["to", "an", "à", "a", "para", "aan", "empfänger", "به", "گیرنده", "إلى", "кому"], .to)
        add(["cc", "kopie", "copie", "cópia", "رونوشت", "نسخة"], .cc)
        add(["subject", "betreff", "objet", "asunto", "oggetto", "onderwerp", "assunto", "موضوع", "الموضوع", "тема"], .subject)
        add(["reply-to", "antwort an", "répondre à", "responder a", "importance", "wichtigkeit", "priority", "priorität"], .other)
        return out.sorted { $0.0.count > $1.0.count }
    }()

    /// A line without direction marks, non-breaking spaces and bold markers, for matching.
    static func clean(_ line: String) -> String {
        var s = line.unicodeScalars.filter { !(0x200E...0x200F).contains($0.value) && !(0x202A...0x202E).contains($0.value)
            && !(0x2066...0x2069).contains($0.value) && $0.value != 0xFEFF }
        .map(String.init).joined()
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\t", with: " ")
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// "From: Max" → (.from, "Max"); also "*Von:* Max", "De : Max", "**Subject:** x".
    static func field(_ line: String) -> (Field, String)? {
        let s = clean(line).replacingOccurrences(of: "*", with: "")
        let lower = s.lowercased()
        for (label, f) in labels where lower.hasPrefix(label) {
            var rest = lower.dropFirst(label.count)
            while rest.first == " " { rest = rest.dropFirst() }
            guard rest.first == ":" || rest.first == "：" else { continue }
            let valueStart = s.index(s.startIndex, offsetBy: lower.count - rest.count + 1)
            return (f, String(s[valueStart...]).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func isQuoted(_ line: String) -> Bool { clean(line).hasPrefix(">") }

    /// Removes one level of "> " from the line.
    static func unquote(_ line: String) -> String {
        let s = clean(line)
        guard s.hasPrefix(">") else { return line }
        var rest = s.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return String(rest)
    }

    private static func isSeparator(_ line: String) -> Bool {
        let s = clean(line).lowercased()
        guard !s.isEmpty, s.count < 90 else { return false }
        let core = s.trimmingCharacters(in: CharacterSet(charactersIn: "-_=*~ :<>[]()."))
        let decorated = s.hasPrefix("--") || s.hasPrefix("__") || s.hasPrefix("==") || s.hasPrefix("**")
        if separatorWords.contains(core) { return decorated || s.hasSuffix(":") || s.count < 40 }
        if forwardIntros.contains(where: { core.hasPrefix($0) }) { return true }
        return false
    }

    /// A line of underscores or dashes only (Outlook's "________________________________").
    private static func isRule(_ line: String) -> Bool {
        let s = clean(line)
        return s.count >= 10 && s.allSatisfy { $0 == "_" || $0 == "-" || $0 == "=" }
    }

    /// Reads a header block starting at `i`: needs a sender and a date or subject.
    private static func headerBlock(_ lines: [String], at i: Int) -> (end: Int, author: String?, date: String?)? {
        var j = i
        var found: [Field: String] = [:]
        var last: Field?
        var count = 0
        while j < lines.count, j < i + 14 {
            let line = clean(lines[j])
            if line.isEmpty {
                if count == 0 { j += 1; continue }
                break
            }
            if let (f, value) = field(line) {
                if found[f] == nil { found[f] = value }
                last = f
                count += 1
            } else if (last == .to || last == .cc), line.contains("@") || line.contains(";") {
                // A long recipient list wrapped onto the next line.
            } else {
                break
            }
            j += 1
        }
        guard count >= 2, let from = found[.from], found[.date] != nil || found[.subject] != nil else { return nil }
        // Skip the blank lines after the block.
        while j < lines.count, clean(lines[j]).isEmpty { j += 1 }
        return (j, MailThread.displayName(from), found[.date])
    }

    private static func attribution(_ text: String) -> (author: String, date: String?)? {
        let line = clean(text)
        guard line.count < 400, line.hasSuffix(":") || line.hasSuffix("：") || line.lowercased().hasSuffix("wrote")
                || line.lowercased().hasSuffix("schrieb") else { return nil }
        for (pattern, nameGroup, dateGroup) in attributions {
            guard let m = line.captures(pattern, options: [.caseInsensitive]) else { continue }
            let name = m[nameGroup].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            // The name-only form: an address or a few words, not a sentence that happens to end in "wrote:".
            if dateGroup == nil, !name.contains("@"), name.split(separator: " ").count > 5 { continue }
            var date = dateGroup.map { m[$0].trimmingCharacters(in: CharacterSet(charactersIn: " ,،")) }
            var author = name
            if let d = dateGroup, d < nameGroup {
                // "On Tue, Dec 2, 2026 at 10:00 AM John Smith": the lazy date group stops at the first comma.
                (date, author) = splitDate(m[d] + " " + m[nameGroup], date: date, name: name)
            }
            return (MailThread.displayName(author), date?.isEmpty == true ? nil : date)
        }
        return nil
    }

    private static let timePattern = #"\d{1,2}:\d{2}(?::\d{2})?(?:\s?(?:[AaPp]\.?\s?[Mm]\.?|Uhr|[Hh]))?"#
        + #"(?:\s?\(?(?:(?:GMT|UTC)\s?[+-]?\d{0,2}:?\d{0,2}|[+-]\d{2}:?\d{2}|MEZ|MESZ|CET|CEST|EST|EDT|PST|PDT|CST|CDT|BST|IRST)\)?)?"#

    /// Date and name written one after the other: the name starts after the time, or after the last comma.
    private static func splitDate(_ full: String, date: String?, name: String) -> (String?, String) {
        let trim = CharacterSet(charactersIn: " ,،")
        if let regex = try? NSRegularExpression(pattern: timePattern),
           let last = regex.matches(in: full, range: NSRange(full.startIndex..., in: full)).last,
           let r = Range(last.range, in: full) {
            let rest = full[r.upperBound...].trimmingCharacters(in: trim)
            if !rest.isEmpty { return (full[..<r.upperBound].trimmingCharacters(in: trim), rest) }
        }
        for sep in [", ", "، "] {
            if let k = full.range(of: sep, options: .backwards), k.lowerBound > full.startIndex {
                let left = full[..<k.lowerBound]
                let rest = full[k.upperBound...].trimmed
                if !rest.isEmpty, left.contains(where: { $0.isNumber }) {
                    return (left.trimmingCharacters(in: trim), rest)
                }
            }
        }
        return (date, name)
    }

    /// The first place in `lines` where an earlier message starts.
    static func firstBoundary(_ lines: [String], from start: Int = 0) -> Boundary? {
        var i = start
        while i < lines.count {
            let line = clean(lines[i])
            if line.isEmpty { i += 1; continue }
            let lower = line.lowercased()

            // Attribution, possibly wrapped over up to three lines.
            var joined = line
            for extra in 0..<3 {
                if extra > 0 {
                    guard i + extra < lines.count else { break }
                    let next = clean(lines[i + extra])
                    guard !next.isEmpty, next.count < 160,
                          attributionStarts.contains(where: { lower.hasPrefix($0) }) || lower.contains("@") else { break }
                    joined += " " + next
                }
                if let a = attribution(joined) {
                    let after = i + extra + 1
                    return Boundary(start: i, contentStart: after, author: a.author, date: a.date, quoted: true)
                }
                if joined.hasSuffix(":") { break }
            }

            if isSeparator(line) || isRule(line) {
                var k = i + 1
                while k < lines.count, clean(lines[k]).isEmpty { k += 1 }
                if let h = headerBlock(lines, at: k) {
                    return Boundary(start: i, contentStart: h.end, author: h.author, date: h.date, quoted: false)
                }
                if isSeparator(line) {
                    // A separator without readable headers ("-----Original Message-----" and the text right away).
                    return Boundary(start: i, contentStart: k, author: nil, date: nil, quoted: false)
                }
            }

            if field(line) != nil, let h = headerBlock(lines, at: i) {
                return Boundary(start: i, contentStart: h.end, author: h.author, date: h.date, quoted: false)
            }

            // Two or more "> " lines that nothing introduced: an earlier message by someone unknown,
            // unless the line before presents them as content ("Information:" in ticket mails).
            if isQuoted(line) {
                let block = lines[i...].prefix { isQuoted($0) || clean($0).isEmpty }
                if block.filter({ isQuoted($0) }).count >= 2, !introducedAsContent(lines, before: i) {
                    return Boundary(start: i, contentStart: i, author: nil, date: nil, quoted: true)
                }
            }
            i += 1
        }
        return nil
    }

    /// True when the last text line before `index` ends with a colon: "Information:", "Details:" …
    static func introducedAsContent(_ lines: [String], before index: Int) -> Bool {
        guard let prev = lines[..<index].last(where: { !clean($0).isEmpty && !isQuoted($0) }) else { return false }
        let t = clean(prev)
        return (t.hasSuffix(":") || t.hasSuffix("：")) && attribution(t) == nil && field(t) == nil
    }
}

enum MailThread {
    private static var cache: (key: Int, parts: [ThreadPart])?

    /// `firstAuthor` names the sender of the newest message (the e-mail itself). Newest first.
    static func parse(_ text: String, firstAuthor: String, firstDate: String?) -> [ThreadPart] {
        var hasher = Hasher()
        hasher.combine(text)
        hasher.combine(firstAuthor)
        let key = hasher.finalize()
        if let cache, cache.key == key { return cache.parts }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var raw: [(author: String, date: String?, text: String)] = []
        split(lines[...], author: firstAuthor, date: firstDate, into: &raw, depth: 0)
        let parts = raw.enumerated().map { ThreadPart(id: $0.offset, author: $0.element.author, date: $0.element.date, text: $0.element.text) }
        cache = (key, parts)
        return parts
    }

    /// Splits off the message at the top, then works through what it quotes – the innermost message last.
    private static func split(_ lines: ArraySlice<String>, author: String, date: String?,
                              into out: inout [(author: String, date: String?, text: String)], depth: Int) {
        let array = Array(lines)
        guard depth < 60, let b = QuoteMarkers.firstBoundary(array) else {
            append(array, author: author, date: date, into: &out)
            return
        }
        append(Array(array[..<b.start]), author: author, date: date, into: &out)
        let earlier = b.author ?? String(localized: "Earlier message")
        var rest = Array(array[min(b.contentStart, array.count)...])
        if b.quoted {
            // The quoted block is the earlier message; text after it (answers below a quote) belongs to the writer.
            let blockEnd = rest.firstIndex { !QuoteMarkers.isQuoted($0) && !QuoteMarkers.clean($0).isEmpty
                && rest.contains(where: QuoteMarkers.isQuoted) } ?? rest.count
            let hasQuotes = rest[..<blockEnd].contains(where: QuoteMarkers.isQuoted)
            if hasQuotes {
                let block = rest[..<blockEnd].map(QuoteMarkers.unquote)
                let after = Array(rest[blockEnd...])
                split(block[...], author: earlier, date: b.date, into: &out, depth: depth + 1)
                if after.contains(where: { !QuoteMarkers.clean($0).isEmpty }) {
                    split(after[...], author: author, date: nil, into: &out, depth: depth + 1)
                }
                return
            }
            // An attribution without "> " (HTML mail turned into text): everything after it is the earlier message.
            rest = rest.map(QuoteMarkers.unquote)
        }
        split(rest[...], author: earlier, date: b.date, into: &out, depth: depth + 1)
    }

    private static func append(_ lines: [String], author: String, date: String?,
                               into out: inout [(author: String, date: String?, text: String)]) {
        let text = lines.joined(separator: "\n")
        guard !text.trimmed.isEmpty else { return }
        var body = MailEssence.extract(text)
        if body.trimmed.isEmpty { body = MailEssence.collapse(text.components(separatedBy: "\n")) }
        guard !body.trimmed.isEmpty else { return }
        out.append((author, date, body))
    }

    /// HTML → text for the conversation view: quotes (`<blockquote>`) become "> " lines, one ">" per level,
    /// and rules (`<hr>`) a line of underscores, so the chain's structure survives.
    private static var htmlCache: (key: Int, text: String)?

    static func text(fromHTML html: String) -> String {
        let key = html.hashValue
        if let htmlCache, htmlCache.key == key { return htmlCache.text }
        let text = convert(html)
        htmlCache = (key, text)
        return text
    }

    private static func convert(_ html: String) -> String {
        var s = html
        for pattern in ["(?is)<(script|style|head|title)[^>]*>.*?</\\1>", "(?is)<!--.*?-->"] {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        guard let tokens = try? NSRegularExpression(pattern: "<[^>]*>|[^<]+") else { return html.strippedHTML }
        let ns = s as NSString
        var out = ""
        var depth = 0
        var lineStart = true
        func newline() {
            out += "\n"
            lineStart = true
        }
        func emit(_ text: String) {
            if lineStart {
                out += String(repeating: "> ", count: depth)
                lineStart = false
            }
            out += text
        }
        let blocks: Set<String> = ["p", "div", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6", "table", "ul", "ol",
                                   "section", "article", "header", "footer", "pre"]
        for m in tokens.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: m.range)
            if token.hasPrefix("<") {
                let closing = token.hasPrefix("</")
                let name = token.dropFirst(closing ? 2 : 1).prefix { $0.isLetter || $0.isNumber }.lowercased()
                switch name {
                case "blockquote":
                    if !lineStart { newline() }
                    depth = max(0, depth + (closing ? -1 : 1))
                case "br":
                    newline()
                case "hr":
                    if !lineStart { newline() }
                    emit("________________________________")
                    newline()
                default:
                    if blocks.contains(name), !lineStart { newline() }
                }
            } else {
                let text = token.decodingHTMLEntities
                    .replacingOccurrences(of: "[\\s\\u00A0]+", with: " ", options: .regularExpression)
                let piece = lineStart ? text.trimmingCharacters(in: .whitespaces) : text
                if !piece.isEmpty { emit(piece) }
            }
        }
        // Lines that are only quote marks count as empty; no more than one empty line in a row.
        var lines: [String] = []
        for line in out.components(separatedBy: "\n") {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            let empty = trimmedLine.allSatisfy { $0 == ">" || $0 == " " }
            if empty, let last = lines.last, last.trimmingCharacters(in: CharacterSet(charactersIn: "> ")).isEmpty { continue }
            lines.append(trimmedLine)
        }
        return lines.joined(separator: "\n").trimmed
    }

    /// "Anna Fleck <anna@x.de>" → "Anna Fleck"; a bare address stays as it is.
    static func displayName(_ value: String) -> String {
        var v = QuoteMarkers.clean(value)
        if let lt = v.firstIndex(of: "<") {
            let name = v[..<lt].trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !name.isEmpty { return name }
            v = String(v[v.index(after: lt)...]).trimmingCharacters(in: CharacterSet(charactersIn: ">"))
        }
        if let bracket = v.range(of: " [mailto:") { v = String(v[..<bracket.lowerBound]) }
        if let paren = v.range(of: " (<") { v = String(v[..<paren.lowerBound]) }
        return v.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")).trimmed
    }
}
