import SwiftUI
import UIKit
import WebKit
import AVFoundation
import Translation

// MARK: - Dictionary sources

struct DictionarySource: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// URL with `{q}` where the word goes.
    var urlTemplate: String
    /// Language code of the words it handles, or "*" for any.
    var language: String
    var enabled = true

    func url(for term: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?/#")
        guard let q = term.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: urlTemplate.replacingOccurrences(of: "{q}", with: q))
    }

    static let defaults: [DictionarySource] = [
        .init(name: "واژه‌یاب", urlTemplate: "https://vajehyab.com/?q={q}", language: "fa"),
        .init(name: "آبادیس", urlTemplate: "https://abadis.ir/fatofa/{q}/", language: "fa"),
        .init(name: "ویکی‌واژه", urlTemplate: "https://fa.wiktionary.org/wiki/{q}", language: "fa"),
        .init(name: "Cambridge", urlTemplate: "https://dictionary.cambridge.org/dictionary/english/{q}", language: "en"),
        .init(name: "Wiktionary", urlTemplate: "https://en.wiktionary.org/wiki/{q}", language: "*"),
        .init(name: "Wort", urlTemplate: "https://wort.app/fa/woerterbuch/deutsch-persisch/{q}", language: "de"),
        .init(name: "Duden", urlTemplate: "https://www.duden.de/suchen/dudenonline/{q}", language: "de"),
        .init(name: "Larousse", urlTemplate: "https://www.larousse.fr/dictionnaires/francais/{q}", language: "fr"),
        .init(name: "RAE", urlTemplate: "https://dle.rae.es/{q}", language: "es"),
        .init(name: "Google Translate", urlTemplate: "https://translate.google.com/?sl=auto&tl=fa&text={q}", language: "*"),
    ]
}

extension DictionarySource {
    /// Dictionaries added to the defaults in later versions; existing users get them once.
    static let addedLater: Set<String> = ["https://wort.app/fa/woerterbuch/deutsch-persisch/{q}"]

    /// Adds default dictionaries this user has never been offered (but not ones they removed after seeing them).
    static func addNewDefaults(to list: inout [DictionarySource], seen: inout [String]) {
        for (i, source) in defaults.enumerated() where !seen.contains(source.urlTemplate) {
            seen.append(source.urlTemplate)
            guard !list.contains(where: { $0.urlTemplate == source.urlTemplate }) else { continue }
            // Next to the default that follows it, if the user still has that one.
            let nextTemplate = defaults.dropFirst(i + 1).first?.urlTemplate
            if let next = nextTemplate, let at = list.firstIndex(where: { $0.urlTemplate == next }) {
                list.insert(source, at: at)
            } else {
                list.append(source)
            }
        }
    }
}

// MARK: - Lookup coordination (selection → dictionary / translation sheet)

struct LookupRequest: Identifiable {
    enum Mode { case dictionary, translate }
    let id = UUID()
    let term: String
    let context: String?
    let mode: Mode
}

@Observable
@MainActor
final class LookupCoordinator {
    var request: LookupRequest?

    func lookup(_ selection: String, context: String? = nil) {
        let term = selection.count > 60 ? selection.trimmed : selection.normalizedForLookup
        guard !term.isEmpty else { return }
        request = LookupRequest(term: term, context: context, mode: .dictionary)
    }

    func translate(_ selection: String) {
        let text = selection.trimmed
        guard !text.isEmpty else { return }
        request = LookupRequest(term: text, context: nil, mode: .translate)
    }
}

enum SelectionAction: CaseIterable {
    case dictionary, translate, speak

    var title: String {
        switch self {
        case .dictionary: String(app: "Dictionary")
        case .translate: String(app: "Translate")
        case .speak: String(app: "Speak")
        }
    }
    var symbol: String {
        switch self {
        case .dictionary: "character.book.closed"
        case .translate: "translate"
        case .speak: "speaker.wave.2"
        }
    }
}

// MARK: - Apple on-device translation (iOS 18+)

struct AppleTranslationRequest: Equatable {
    let id = UUID()
    let text: String
    let target: String
}

extension View {
    func appleTranslation(_ request: Binding<AppleTranslationRequest?>,
                          onResult: @escaping (Result<String, Error>) -> Void) -> some View {
        modifier(AppleTranslationModifier(request: request, onResult: onResult))
    }
}

struct AppleTranslationModifier: ViewModifier {
    @Binding var request: AppleTranslationRequest?
    let onResult: (Result<String, Error>) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macCatalyst 26.0, *) {
            content.modifier(AppleTranslationModifier18(request: $request, onResult: onResult))
        } else {
            content.onChange(of: request) { _, new in
                guard new != nil else { return }
                request = nil
                onResult(.failure(MailError.unsupported(String(app: "On-device translation needs iOS 18."))))
            }
        }
    }
}

@available(iOS 18.0, macCatalyst 26.0, *)
private struct AppleTranslationModifier18: ViewModifier {
    @Binding var request: AppleTranslationRequest?
    let onResult: (Result<String, Error>) -> Void
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                guard let new else { return }
                let target = Locale.Language(identifier: new.target)
                if configuration?.target == target {
                    configuration?.invalidate()
                } else {
                    configuration = .init(source: nil, target: target)
                }
            }
            .translationTask(configuration) { session in
                guard let current = request else { return }
                let lines = current.text.components(separatedBy: "\n")
                let requests = lines.enumerated()
                    .filter { !$0.element.trimmed.isEmpty }
                    .map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
                do {
                    let responses = try await session.translations(from: requests)
                    var output = lines
                    for r in responses {
                        if let i = r.clientIdentifier.flatMap(Int.init) { output[i] = r.targetText }
                    }
                    onResult(.success(output.joined(separator: "\n")))
                } catch {
                    onResult(.failure(error))
                }
                request = nil
            }
    }
}

// MARK: - Reading-mode typography

enum ReadingFormatter {
    /// Builds the attributed body. Each paragraph gets its own base direction, so Persian and
    /// English paragraphs inside one e-mail are both aligned and punctuated correctly.
    static func attributed(_ text: String, settings r: ReadingSettings, theme: Theme) -> NSAttributedString {
        let size = HTMLComposer.baseSize(r)
        let font = r.font.uiFont(size: size)
        let boldFont = r.font.uiFont(size: size, bold: true)
        let color = UIColor(theme.text)
        let output = NSMutableAttributedString()
        let paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let bionic = try? NSRegularExpression(pattern: "\\b\\p{Latin}{3,}")

        for (index, paragraph) in paragraphs.enumerated() {
            let rtl = paragraph.isRTL
            let style = NSMutableParagraphStyle()
            style.lineHeightMultiple = r.lineSpacing
            style.paragraphSpacing = size * r.paragraphSpacing
            style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            style.alignment = rtl ? .right : .left
            style.lineBreakStrategy = .standard
            style.hyphenationFactor = rtl ? 0 : 0.2

            let piece = paragraph + (index < paragraphs.count - 1 ? "\n" : "")
            let ns = piece as NSString
            let full = NSRange(location: 0, length: ns.length)
            let s = NSMutableAttributedString(string: piece, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style,
            ])
            // Letter spacing breaks the joining of Persian/Arabic letters, so it's Latin-only.
            if !rtl, r.letterSpacing > 0 {
                s.addAttribute(.kern, value: size * r.letterSpacing, range: full)
            }
            if r.wordSpacing > 0 {
                let extra = size * r.wordSpacing + (rtl ? 0 : size * r.letterSpacing)
                var search = full
                while true {
                    let found = ns.range(of: " ", options: [], range: search)
                    if found.location == NSNotFound { break }
                    s.addAttribute(.kern, value: extra, range: found)
                    let next = found.location + 1
                    search = NSRange(location: next, length: ns.length - next)
                }
            }
            if r.boldWordStarts, !rtl, let bionic {
                for m in bionic.matches(in: piece, range: full) {
                    let length = Int((Double(m.range.length) / 2).rounded(.up))
                    s.addAttribute(.font, value: boldFont, range: NSRange(location: m.range.location, length: length))
                }
            }
            output.append(s)
        }
        return output
    }
}

// MARK: - HTML mail rendering

enum HTMLComposer {
    /// Elements that mail programs use for quoted history and signatures.
    static let quotedSelectors = [
        ".gmail_quote", ".gmail_extra", "blockquote[type=cite]", ".moz-cite-prefix", "#divRplyFwdMsg", "#divRplyFwdMsg ~ *",
        "#appendonsend ~ *", "hr#stopSpelling ~ *", ".OutlookMessageHeader", ".OutlookMessageHeader ~ *", ".yahoo_quoted",
        "#mail-editor-reference-message-container", ".protonmail_quote", "#isForwardContent", "div[id^=reply-intro] ~ *",
    ].joined(separator: ", ")
    static let signatureSelectors = [".gmail_signature", ".moz-signature", "#Signature", "#signature", ".signature"]
        .joined(separator: ", ")

    static func hasQuotedParts(_ html: String) -> Bool {
        ["gmail_quote", "type=\"cite\"", "type=cite", "divRplyFwdMsg", "appendonsend", "stopSpelling", "OutlookMessageHeader",
         "yahoo_quoted", "moz-cite-prefix", "protonmail_quote", "gmail_signature", "moz-signature"]
            .contains { html.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Where the earlier e-mails begin in the HTML (UTF-16), by the marks mail programs put there.
    static func quoteStart(_ html: String) -> Int? {
        guard hasQuotedParts(html), let quoteTag else { return nil }
        let r = quoteTag.rangeOfFirstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length))
        return r.location == NSNotFound ? nil : r.location
    }

    private static let quoteTag = try? NSRegularExpression(
        pattern: #"<(?:blockquote\b[^>]*\btype\s*=\s*["']?cite|[a-z]+\b[^>]*\b(?:class|id)\s*=\s*["']?[^"'>]*(?:gmail_quote|divRplyFwdMsg|appendonsend|stopSpelling|OutlookMessageHeader|yahoo_quoted|moz-cite-prefix|protonmail_quote|mail-editor-reference-message-container|isForwardContent))"#,
        options: .caseInsensitive)

    /// Words that introduce quoted history ("… wrote:", "-----Original Message-----", "From:" …).
    private static let attributionWords = [
        "wrote", "writes", "schrieb", "a écrit", "a ecrit", "escribió", "escribio", "scrisse", "schreef", "نوشت", "نوشته",
        "original message", "ursprüngliche nachricht", "message d'origine", "mensaje original", "forwarded message",
        "weitergeleitete nachricht", "message transféré", "mensaje reenviado", "from:", "von:", "de:", "sent:", "gesendet:",
        "envoyé :", "enviado:", "-----",
    ]

    /// Ticket systems and notification mails put the real message in a `<blockquote type="cite">` right after
    /// "Information:" or similar. A quote that no "… wrote:" line introduces is content, not history:
    /// it is relabelled so hiding earlier messages leaves it visible.
    static func revealStandaloneCites(_ html: String) -> String {
        guard html.range(of: "cite", options: .caseInsensitive) != nil else { return html }
        guard let tagPattern = try? NSRegularExpression(
            pattern: #"<blockquote\b[^>]*\btype\s*=\s*["']?cite["']?[^>]*>"#, options: [.caseInsensitive]),
              let typePattern = try? NSRegularExpression(pattern: #"\btype\s*=\s*["']?cite["']?"#, options: [.caseInsensitive]),
              let tags = try? NSRegularExpression(pattern: "<[^>]*>")
        else { return html }
        let ns = html as NSString
        var result = html
        for match in tagPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed() {
            let start = max(0, match.range.location - 1200)
            let before = ns.substring(with: NSRange(location: start, length: match.range.location - start))
            let text = tags.stringByReplacingMatches(in: before, range: NSRange(location: 0, length: (before as NSString).length),
                                                     withTemplate: " ")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&lt;", with: "<")
                .lowercased()
            let recent = " " + String(text.suffix(220))
            // "From:", "De:" … count only as whole words ("mode:" is not "de:").
            guard !attributionWords.contains(where: { word in
                word.hasSuffix(":") ? (recent.contains(" " + word) || recent.contains("\n" + word)) : recent.contains(word)
            }) else { continue }
            let tag = ns.substring(with: match.range)
            let relabelled = typePattern.stringByReplacingMatches(in: tag, range: NSRange(location: 0, length: (tag as NSString).length),
                                                                 withTemplate: "data-cite=\"content\"")
            if let r = Range(match.range, in: result) { result.replaceSubrange(r, with: relabelled) }
        }
        return result
    }

    /// The base text size of e-mails. The Mac reads from further away and its body style is small, so it starts larger.
    static func baseSize(_ r: ReadingSettings) -> CGFloat {
        let base = Platform.isMac ? 16 : UIFontMetrics(forTextStyle: .body).scaledValue(for: 17)
        return base * r.textScale
    }

    /// `size`: from `baseSize`, which has to be asked on the main thread. `layout`: see `HTMLMessageView.fitScript`.
    static func document(_ html: String, reading r: ReadingSettings, theme: Theme, size: CGFloat, dominantRTL: Bool,
                         hideQuoted: Bool = false, layout: String) -> String {
        """
        <!doctype html>
        <html dir="auto" data-nameh="\(layout)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style id="nameh-style">
        \(css(reading: r, theme: theme, size: size, dominantRTL: dominantRTL, hideQuoted: hideQuoted))
        </style>
        </head>
        <body>
        \(html)
        </body>
        </html>
        """
    }

    /// The reader's own style sheet. It has everything the reading settings decide, so a page on screen changes its
    /// style by getting a new one (see `namehRestyle` in `HTMLMessageView.fitScript`) and is not loaded again.
    static func css(reading r: ReadingSettings, theme: Theme, size: CGFloat, dominantRTL: Bool, hideQuoted: Bool) -> String {
        let fontFaces = ReadingFont.allCases.compactMap { font -> String? in
            guard let file = font.fileName else { return nil }
            let family = font.cssFamily.components(separatedBy: ",").first ?? ""
            return "@font-face { font-family: \(family); src: url('\(file)'); }"
        }.joined(separator: "\n")
        let fontRule = r.overrideEmailFonts ? "font-family: \(r.font.cssFamily) !important;" : ""
        let letter = dominantRTL ? 0 : r.letterSpacing
        // E-mails are designed for white paper: their dark text would vanish on a dark theme,
        // so dark themes always repaint text and backgrounds with the theme's colours.
        let colorRules = (r.forceThemeColors || theme.isDark) ? """
            * { color: \(theme.textHex) !important; background-color: transparent !important; border-color: \(theme.separatorHex) !important; }
            a, a * { color: \(theme.accentHex) !important; }
            """ : ""

        return """
        \(fontFaces)
        html { -webkit-text-size-adjust: none; }
        body {
          margin: 0; padding: 0;
          font-family: \(r.font.cssFamily);
          /* Many mails set a tiny size on <body> (12px is common): the reader's size wins. */
          font-size: \(Int(size))px !important;
          line-height: \(r.lineSpacing);
          word-spacing: \(r.wordSpacing)em;
          letter-spacing: \(letter)em;
          color: \(theme.textHex);
          background: transparent;
          overflow-wrap: anywhere;
        }
        body * { \(fontRule) }
        \(r.evenTextSize ? "body :not(h1,h2,h3,h4,h5,h6,small,sub,sup,small *) { font-size: inherit !important; } h1,h2,h3 { font-size: 1.25em !important; } h4,h5,h6 { font-size: 1.1em !important; }" : "")
        /* Every block decides its own direction from its first strong letter. */
        p, div, td, th, li, blockquote, h1, h2, h3, h4, h5, h6, pre, dd, dt, section, article {
          unicode-bidi: plaintext; text-align: start;
        }
        p { margin: 0 0 \(r.paragraphSpacing)em; }
        /* Pictures that come with a height only (many logos) are marked by the page's script and keep it. */
        img, video { max-width: 100% !important; }
        img:not([data-nameh-tall]), video { height: auto !important; }
        img[data-nameh-tall] { object-fit: contain; }
        table { max-width: 100% !important; }
        pre { white-space: pre-wrap; }
        blockquote { margin-inline: 0; padding-inline-start: 12px; border-inline-start: 3px solid \(theme.accentHex); opacity: .85; }
        a { color: \(theme.accentHex); }
        \(colorRules)
        \(hideQuoted ? "\(quotedSelectors), \(signatureSelectors) { display: none !important; }" : "")
        """
    }
}

/// Blocks every remote resource (tracking pixels, remote images) until the user allows it.
@MainActor
enum RemoteContentBlocker {
    private static var cached: WKContentRuleList?

    static func ruleList() async -> WKContentRuleList? {
        if let cached { return cached }
        let rules = #"[{"trigger":{"url-filter":"^https?://.*"},"action":{"type":"block"}}]"#
        let list: WKContentRuleList? = await withCheckedContinuation { cont in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "nameh-block-remote",
                                                                    encodedContentRuleList: rules) { list, _ in
                cont.resume(returning: list)
            }
        }
        cached = list
        return list
    }
}
