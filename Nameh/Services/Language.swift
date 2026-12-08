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
        .init(name: "Duden", urlTemplate: "https://www.duden.de/suchen/dudenonline/{q}", language: "de"),
        .init(name: "Larousse", urlTemplate: "https://www.larousse.fr/dictionnaires/francais/{q}", language: "fr"),
        .init(name: "RAE", urlTemplate: "https://dle.rae.es/{q}", language: "es"),
        .init(name: "Google Translate", urlTemplate: "https://translate.google.com/?sl=auto&tl=fa&text={q}", language: "*"),
    ]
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
        case .dictionary: String(localized: "Dictionary")
        case .translate: String(localized: "Translate")
        case .speak: String(localized: "Speak")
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

// MARK: - Text to speech

@Observable
@MainActor
final class SpeechReader: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechReader()
    var isSpeaking = false
    var lastError: String?
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(_ text: String) {
        if isSpeaking { stop() } else { speak(text) }
    }

    func speak(_ text: String) {
        stop()
        let language = text.dominantLanguageCode ?? "en"
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language) }
        guard let voice = candidates.max(by: { $0.quality.rawValue < $1.quality.rawValue })
                ?? AVSpeechSynthesisVoice(language: language) else {
            lastError = String(localized: "No voice is installed for this language. Add one in iOS Settings › Accessibility › Spoken Content › Voices.")
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = Float(SettingsStore.shared.data.speechRate) * AVSpeechUtteranceDefaultSpeechRate * 2
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        synthesizer.speak(utterance)
        isSpeaking = true
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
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
        if #available(iOS 18.0, *) {
            content.modifier(AppleTranslationModifier18(request: $request, onResult: onResult))
        } else {
            content.onChange(of: request) { _, new in
                guard new != nil else { return }
                request = nil
                onResult(.failure(MailError.unsupported(String(localized: "On-device translation needs iOS 18."))))
            }
        }
    }
}

@available(iOS 18.0, *)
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
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17) * r.textScale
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
    static func document(_ html: String, reading r: ReadingSettings, theme: Theme, dominantRTL: Bool) -> String {
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17) * r.textScale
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
        <!doctype html>
        <html dir="auto">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        \(fontFaces)
        html { -webkit-text-size-adjust: none; }
        body {
          margin: 0; padding: 0;
          font-family: \(r.font.cssFamily);
          font-size: \(Int(size))px;
          line-height: \(r.lineSpacing);
          word-spacing: \(r.wordSpacing)em;
          letter-spacing: \(letter)em;
          color: \(theme.textHex);
          background: transparent;
          overflow-wrap: anywhere;
        }
        body * { \(fontRule) }
        /* Every block decides its own direction from its first strong letter. */
        p, div, td, th, li, blockquote, h1, h2, h3, h4, h5, h6, pre, dd, dt, section, article {
          unicode-bidi: plaintext; text-align: start;
        }
        p { margin: 0 0 \(r.paragraphSpacing)em; }
        img, video { max-width: 100% !important; height: auto !important; }
        table { max-width: 100% !important; }
        pre { white-space: pre-wrap; }
        blockquote { margin-inline: 0; padding-inline-start: 12px; border-inline-start: 3px solid \(theme.accentHex); opacity: .85; }
        a { color: \(theme.accentHex); }
        \(colorRules)
        </style>
        </head>
        <body>
        \(html)
        </body>
        </html>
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
