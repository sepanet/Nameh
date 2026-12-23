import Foundation

/// Translates an HTML e-mail in place: only the text between the tags changes, so the layout
/// (tables, colours, pictures, links, buttons) stays exactly as the sender made it.
enum HTMLTranslation {
    struct Segments: Sendable {
        let html: String
        /// UTF-16 ranges of the text pieces, in document order.
        let ranges: [NSRange]
        /// The same pieces as plain text, one line each.
        let texts: [String]
        var isEmpty: Bool { texts.isEmpty }
    }

    enum Failure: LocalizedError {
        case mismatch
        var errorDescription: String? {
            String(localized: "The translation service changed the layout of the text, so the e-mail is shown as plain translated text.")
        }
    }

    /// Elements whose content is never shown as text, or must not be translated.
    private static let skipped = ["script", "style", "head", "title", "code", "pre", "textarea"]

    static func segments(_ html: String) -> Segments {
        let ns = html as NSString
        guard let re = try? NSRegularExpression(pattern: "(?s)<!--.*?-->|<[^>]+>") else {
            return Segments(html: html, ranges: [], texts: [])
        }
        var ranges: [NSRange] = []
        var texts: [String] = []
        var last = 0
        var skipping: String?

        func consider(_ r: NSRange) {
            guard r.length > 0, skipping == nil else { return }
            let raw = ns.substring(with: r)
            let text = raw.decodingHTMLEntities
                .replacingOccurrences(of: "[\\s\\u00A0]+", with: " ", options: .regularExpression).trimmed
            guard text.rangeOfCharacter(from: .letters) != nil,
                  text.range(of: "^(https?://\\S+|[^\\s@]+@[^\\s@]+\\.\\w+)$", options: .regularExpression) == nil else { return }
            // The spaces around the text stay where they are.
            let units = Array(raw.utf16)
            func isSpace(_ u: UInt16) -> Bool { u == 32 || u == 9 || u == 10 || u == 13 }
            var lead = 0
            while lead < units.count, isSpace(units[lead]) { lead += 1 }
            var trail = 0
            while trail < units.count - lead, isSpace(units[units.count - 1 - trail]) { trail += 1 }
            ranges.append(NSRange(location: r.location + lead, length: r.length - lead - trail))
            texts.append(text)
        }

        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            consider(NSRange(location: last, length: m.range.location - last))
            let tag = ns.substring(with: m.range).lowercased()
            if let name = skipping {
                if tag.hasPrefix("</" + name) { skipping = nil }
            } else if let name = skipped.first(where: { opens(tag, $0) }), !tag.hasSuffix("/>") {
                skipping = name
            }
            last = m.range.location + m.range.length
        }
        consider(NSRange(location: last, length: ns.length - last))
        return Segments(html: html, ranges: ranges, texts: texts)
    }

    private static func opens(_ tag: String, _ name: String) -> Bool {
        guard tag.hasPrefix("<" + name) else { return false }
        let rest = tag.dropFirst(name.count + 1)
        guard let next = rest.first else { return true }
        return !next.isLetter && !next.isNumber && next != "-"
    }

    /// Puts the translated pieces back where the originals were.
    static func rebuild(_ s: Segments, translated: [String]) throws -> String {
        guard translated.count == s.texts.count else { throw Failure.mismatch }
        let out = NSMutableString(string: s.html)
        for (range, text) in zip(s.ranges, translated).reversed() {
            let escaped = text.trimmed
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            out.replaceCharacters(in: range, with: escaped)
        }
        return out as String
    }

    /// Right-to-left languages get each paragraph's direction from its text; Persian is set in Vazirmatn.
    static func styled(_ html: String, target: String) -> String {
        var css = ""
        if ["fa", "ar", "he", "ur", "ps", "ku"].contains(target) {
            css += "p, div, td, th, li, dd, dt, h1, h2, h3, h4, h5, h6, blockquote, center { unicode-bidi: plaintext; }"
        }
        if target == "fa" {
            css += " body, body * { font-family: 'Vazirmatn', Tahoma, sans-serif !important; }"
        }
        return css.isEmpty ? html : "<style>\(css)</style>" + html
    }

    /// One piece per line, for translation services that keep lines (machine translation, Apple).
    static func joined(_ s: Segments) -> String { s.texts.joined(separator: "\n") }

    static func split(_ translated: String, count: Int) -> [String]? {
        let lines = translated.components(separatedBy: "\n")
        if lines.count == count { return lines }
        let nonEmpty = lines.filter { !$0.trimmed.isEmpty }
        return nonEmpty.count == count ? nonEmpty : nil
    }

    /// Where the earlier e-mails of the chain begin, as the number of the first piece that belongs to them.
    /// Nothing to split off: all pieces.
    static func visibleCount(_ s: Segments) -> Int {
        guard let start = HTMLComposer.quoteStart(s.html), let first = s.ranges.firstIndex(where: { $0.location >= start }),
              first > 0 else { return s.texts.count }
        return first
    }

    /// With the AI: numbered pieces in groups, so nothing shifts even when a model merges or splits lines.
    /// Several groups are asked at once.
    @MainActor
    static func translateWithAI(_ texts: [String], to target: String) async throws -> [String] {
        let system = Prompts.translator(target: target) + """

        The text is a list of pieces from one e-mail. Every line starts with a marker like ⟦12⟧.
        Translate the text after each marker. Keep every marker exactly once, in the same order, one line per marker.
        """
        func ask(_ indices: [Int]) async throws -> [Int: String] {
            let size = AIService.translationSize(indices.reduce(0) { $0 + texts[$1].count })
            let groups = TranslationGroups.make(indices.map { texts[$0] }, maxCharacters: size).map { Array(indices[$0]) }
            let answers = try await inParallel(groups, limit: AIService.shared.translationsAtOnce) { group in
                let input = group.map { "⟦\($0)⟧ \(texts[$0])" }.joined(separator: "\n")
                let output = try await patiently { try await AIService.shared.ask(input, system: system, maxTokens: 8000, quick: true) }
                let known = Set(group)
                return TranslationGroups.markedLines(output).filter { known.contains($0.key) }
            }
            return answers.reduce(into: [:]) { $0.merge($1) { $1 } }
        }
        var found = try await ask(Array(texts.indices))
        // A model sometimes leaves a line out: those are asked for once more.
        let missing = texts.indices.filter { found[$0] == nil }
        if !missing.isEmpty, missing.count < texts.count, let more = try? await ask(missing) { found.merge(more) { $1 } }
        guard !found.isEmpty else { throw AIError.emptyResponse }
        return texts.indices.map { i in
            guard let text = found[i] else { return texts[i] }
            return target == "fa" ? text.persianNormalized : text
        }
    }
}
