import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Fonts offered in the composer

enum ComposeFont: String, CaseIterable, Identifiable, Codable {
    case system, serif, rounded, vazirmatn, tahoma, atkinson, openDyslexic, mono
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .serif: "Serif"
        case .rounded: "Rounded"
        case .vazirmatn: "Vazirmatn"
        case .tahoma: "Tahoma / Arial"
        case .atkinson: "Atkinson Hyperlegible"
        case .openDyslexic: "OpenDyslexic"
        case .mono: "Monospace"
        }
    }

    /// What the recipient's mail program uses (they may not have our bundled fonts).
    var cssStack: String {
        switch self {
        case .system: "-apple-system, 'Segoe UI', Roboto, Tahoma, Arial, sans-serif"
        case .serif: "Georgia, 'Times New Roman', serif"
        case .rounded: "ui-rounded, 'Arial Rounded MT Bold', Arial, sans-serif"
        case .vazirmatn: "Vazirmatn, Vazir, Tahoma, Arial, sans-serif"
        case .tahoma: "Tahoma, Arial, sans-serif"
        case .atkinson: "'Atkinson Hyperlegible', Verdana, Arial, sans-serif"
        case .openDyslexic: "OpenDyslexic, 'Comic Sans MS', Verdana, sans-serif"
        case .mono: "Menlo, Consolas, 'Courier New', monospace"
        }
    }

    func font(size: CGFloat, traits: UIFontDescriptor.SymbolicTraits = []) -> UIFont {
        let base: UIFontDescriptor
        switch self {
        case .system: base = UIFont.systemFont(ofSize: size).fontDescriptor
        case .serif: base = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif) ?? UIFont.systemFont(ofSize: size).fontDescriptor
        case .rounded: base = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.rounded) ?? UIFont.systemFont(ofSize: size).fontDescriptor
        case .mono: base = UIFont.monospacedSystemFont(ofSize: size, weight: .regular).fontDescriptor
        case .vazirmatn: base = UIFontDescriptor(fontAttributes: [.family: "Vazirmatn"])
        case .tahoma: base = UIFontDescriptor(fontAttributes: [.family: "Arial"])
        case .atkinson: base = UIFontDescriptor(fontAttributes: [.family: "Atkinson Hyperlegible"])
        case .openDyslexic: base = UIFontDescriptor(fontAttributes: [.family: "OpenDyslexic"])
        }
        let styled = base.withSymbolicTraits(traits) ?? base
        return UIFont(descriptor: styled, size: size)
    }

    /// `font` with `persian` for the Persian and Arabic letters it does not have itself.
    static func withPersian(_ font: UIFont, _ persian: ComposeFont?) -> UIFont {
        guard let persian, persian != .system, detect(font) != persian,
              font.fontDescriptor.object(forKey: .cascadeList) == nil else { return font }
        let traits = font.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
        let fallback = persian.font(size: font.pointSize, traits: traits).fontDescriptor
        return UIFont(descriptor: font.fontDescriptor.addingAttributes([.cascadeList: [fallback]]), size: font.pointSize)
    }

    static func detect(_ font: UIFont) -> ComposeFont {
        let family = font.familyName.lowercased()
        let design = font.fontDescriptor.object(forKey: .family) as? String ?? ""
        if family.contains("vazir") { return .vazirmatn }
        if family.contains("atkinson") { return .atkinson }
        if family.contains("dyslexic") { return .openDyslexic }
        if family.contains("arial") || family.contains("tahoma") { return .tahoma }
        if family.contains("mono") || family.contains("courier") || family.contains("menlo") { return .mono }
        if family.contains("new york") || design.lowercased().contains("serif") { return .serif }
        if family.contains("rounded") { return .rounded }
        return .system
    }
}

// MARK: - Controller

@MainActor @Observable
final class RichTextController {
    static let baseSize: CGFloat = 17
    static let colors: [(name: LocalizedStringKey, color: UIColor?)] = [
        ("Default", nil), ("Red", .systemRed), ("Orange", .systemOrange), ("Green", .systemGreen),
        ("Blue", .systemBlue), ("Purple", .systemPurple), ("Grey", .systemGray),
    ]

    weak var textView: UITextView?
    /// Files that are not pictures, dropped on the text: the composer attaches them. Notes keep them in the text.
    @ObservationIgnored var onDropFiles: (([DroppedFiles.File]) -> Void)?
    /// Dropped files that were too large for a note.
    @ObservationIgnored var onTooLarge: (([String]) -> Void)?
    /// The widest a dropped picture may start (signatures).
    @ObservationIgnored var dropWidth: CGFloat?
    /// The file of a card that was clicked, to be shown.
    var openedFile: URL?
    @ObservationIgnored let filesFolder = UUID().uuidString
    /// The picture that was clicked: it has a frame with corners to drag.
    @ObservationIgnored var selectedPicture: MailImageAttachment? {
        didSet {
            guard selectedPicture !== oldValue else { return }
            pictureFrame?.removeFromSuperview()
            pictureFrame = nil
            guard let selectedPicture, let tv = textView else { return }
            let style: ColorScheme = tv.traitCollection.userInterfaceStyle == .dark ? .dark : .light
            let view = PictureFrameView(selectedPicture, controller: self, accent: UIColor(SettingsStore.shared.theme(for: style).accent))
            tv.addSubview(view)
            pictureFrame = view
            view.place()
        }
    }
    @ObservationIgnored private(set) var pictureFrame: PictureFrameView?
    var isFocused = false
    /// Bumped on every edit so SwiftUI can react (empty check, autosave…).
    var revision = 0
    var defaultFont: ComposeFont = .system
    /// The size of text in the default style (notes have their own).
    @ObservationIgnored var fontSize: CGFloat = baseSize
    /// Line height as a multiple of the font's; 0 leaves it as the font is.
    @ObservationIgnored var lineSpacing: CGFloat = 0
    /// Notes: direction per paragraph, clickable links, the Persian font, "---" lines.
    @ObservationIgnored var noteRules = false
    @ObservationIgnored var direction: NoteDirection = .automatic
    /// The font for Persian and Arabic letters (nil: the system's).
    @ObservationIgnored var persianFont: ComposeFont?

    // Current formatting at the cursor, for highlighting toolbar buttons.
    var isBold = false
    var isItalic = false
    var isUnderline = false
    var isStrike = false
    var currentFont: ComposeFont = .system
    var currentSize: CGFloat = baseSize
    /// The direction the paragraph at the cursor runs in, and the side it sits on (natural: nothing to tell it by).
    var currentDirection: NSWritingDirection = .natural
    var currentAlignment: NSTextAlignment = .natural
    /// The side was chosen, it does not just follow the direction.
    private(set) var alignmentChosen = false
    /// Notes: the template the paragraph at the cursor looks like.
    var currentTemplate: UUID?

    var plainText: String {
        (textView?.text ?? "").replacingOccurrences(of: "\u{FFFC}", with: "")
    }
    var isEmpty: Bool { plainText.trimmed.isEmpty && !hasImages }
    var hasImages: Bool {
        guard let s = textView?.attributedText, s.length > 0 else { return false }
        var found = false
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, _, stop in
            if v != nil { found = true; stop.pointee = true }
        }
        return found
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: makeFont(defaultFont, size: fontSize), .foregroundColor: UIColor.label, .paragraphStyle: baseParagraph()]
    }

    /// A font of the editor: with the Persian font for Persian letters, when one is set.
    func makeFont(_ choice: ComposeFont, size: CGFloat, traits: UIFontDescriptor.SymbolicTraits = []) -> UIFont {
        ComposeFont.withPersian(choice.font(size: size, traits: traits), persianFont)
    }

    private func baseParagraph() -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.baseWritingDirection = .natural
        p.alignment = .natural
        p.paragraphSpacing = 4
        if lineSpacing > 0 { p.lineHeightMultiple = lineSpacing }
        if noteRules {
            switch direction {
            case .rightToLeft: p.baseWritingDirection = .rightToLeft; p.alignment = .right
            case .leftToRight: p.baseWritingDirection = .leftToRight; p.alignment = .left
            case .automatic: break
            }
        }
        return p
    }

    func setText(_ text: String) {
        guard let tv = textView else { return }
        selectedPicture = nil
        let s = NSMutableAttributedString(string: text, attributes: baseAttributes)
        if noteRules { layOutNote(s) }
        // Quoted history in grey so the new text stands out.
        let ns = text as NSString
        var start = 0
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix(">") {
                s.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: NSRange(location: start, length: (line as NSString).length))
            }
            start += (line as NSString).length + 1
            if start > ns.length { break }
        }
        tv.attributedText = s
        tv.typingAttributes = baseAttributes
        tv.selectedRange = NSRange(location: 0, length: 0)
        changed()
    }

    /// Replaces part of the text with plain text in the default style.
    func replace(_ range: NSRange, with text: String) {
        guard let tv = textView else { return }
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        let safe = NSRange(location: min(range.location, s.length), length: min(range.length, max(0, s.length - range.location)))
        s.replaceCharacters(in: safe, with: NSAttributedString(string: text, attributes: baseAttributes))
        tv.attributedText = s
        tv.selectedRange = NSRange(location: safe.location, length: 0)
        changed()
    }

    /// The text as stored, with U+FFFC where pictures are (ranges match the formatted text).
    var fullText: String { textView?.attributedText.string ?? "" }

    /// Replaces part of the text with formatted text (a signature with pictures).
    func replace(_ range: NSRange, withAttributed text: NSAttributedString) {
        guard let tv = textView else { return }
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        let safe = NSRange(location: min(range.location, s.length), length: min(range.length, max(0, s.length - range.location)))
        let own = NSMutableAttributedString(attributedString: text)
        adoptAttachments(own)
        s.replaceCharacters(in: safe, with: own)
        tv.attributedText = s
        tv.typingAttributes = baseAttributes
        tv.selectedRange = NSRange(location: safe.location, length: 0)
        changed()
    }

    /// Formatted text from HTML (signature source), with pictures that are embedded as data: URLs.
    static func attributed(fromHTML html: String) -> NSAttributedString? {
        guard let data = html.data(using: .utf8) else { return nil }
        return try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                             .characterEncoding: String.Encoding.utf8.rawValue],
                                       documentAttributes: nil)
    }

    /// Reads saved formatted text (RTFD).
    static func attributed(fromRTFD data: Data) -> NSAttributedString? {
        try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
    }

    func snapshot() -> NSAttributedString? { textView?.attributedText.copy() as? NSAttributedString }
    func restore(_ s: NSAttributedString) { textView?.attributedText = s; changed() }

    func changed() {
        revision += 1
        updateState()
    }

    func updateState() {
        guard let tv = textView else { return }
        let attrs: [NSAttributedString.Key: Any]
        if tv.selectedRange.length > 0, tv.selectedRange.location < tv.attributedText.length {
            attrs = tv.attributedText.attributes(at: tv.selectedRange.location, effectiveRange: nil)
        } else {
            attrs = tv.typingAttributes
        }
        let font = attrs[.font] as? UIFont ?? makeFont(defaultFont, size: fontSize)
        let traits = font.fontDescriptor.symbolicTraits
        isBold = traits.contains(.traitBold)
        isItalic = traits.contains(.traitItalic)
        isUnderline = (attrs[.underlineStyle] as? Int ?? 0) != 0
        isStrike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
        currentFont = ComposeFont.detect(font)
        currentSize = font.pointSize
        updateParagraphState(tv, attrs)
    }

    private func updateParagraphState(_ tv: UITextView, _ typing: [NSAttributedString.Key: Any]) {
        var attrs = typing
        // At a cursor in written text the text itself is asked: what would be typed next can still be the style before.
        let whole = tv.textStorage.string as NSString
        if tv.selectedRange.length == 0, whole.length > 0 {
            let at = min(tv.selectedRange.location, whole.length)
            let line = whole.paragraphRange(for: NSRange(location: at, length: 0))
            if line.length > 1 || (line.length == 1 && whole.character(at: line.location) != 10) {
                attrs = tv.textStorage.attributes(at: at > line.location ? at - 1 : at, effectiveRange: nil)
            }
        }
        let p = attrs[.paragraphStyle] as? NSParagraphStyle ?? .default
        var direction = p.baseWritingDirection
        if direction == .natural {
            let ns = tv.textStorage.string as NSString
            let range = ns.paragraphRange(for: NSRange(location: min(tv.selectedRange.location, ns.length), length: 0))
            direction = Self.writingDirection(of: ns.substring(with: NSRange(location: range.location, length: min(range.length, 400)))) ?? .natural
        }
        let chosen = p.alignment != .natural && p.alignment != .justified
        let side: NSTextAlignment = chosen ? p.alignment
            : direction == .rightToLeft ? .right : direction == .leftToRight ? .left : .natural
        if currentDirection != direction { currentDirection = direction }
        if currentAlignment != side { currentAlignment = side }
        if alignmentChosen != chosen { alignmentChosen = chosen }
        guard noteRules else { return }
        let found = SettingsStore.shared.data.noteTemplates.first { matches($0, attrs) }?.id
        if currentTemplate != found { currentTemplate = found }
    }

    // MARK: Formatting

    /// Applies `change` to the selection, or to what will be typed next when nothing is selected.
    private func apply(_ change: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let tv = textView else { return }
        let range = tv.selectedRange
        if range.length == 0 {
            var t = tv.typingAttributes
            change(&t)
            tv.typingAttributes = t
        } else {
            let s = NSMutableAttributedString(attributedString: tv.attributedText)
            s.enumerateAttributes(in: range) { attrs, sub, _ in
                var a = attrs
                change(&a)
                s.setAttributes(a, range: sub)
            }
            tv.attributedText = s
            tv.selectedRange = range
        }
        changed()
    }

    private func setTrait(_ trait: UIFontDescriptor.SymbolicTraits, on: Bool) {
        apply { a in
            let font = a[.font] as? UIFont ?? self.makeFont(self.defaultFont, size: self.fontSize)
            var traits = font.fontDescriptor.symbolicTraits
            if on { traits.insert(trait) } else { traits.remove(trait) }
            a[.font] = self.makeFont(ComposeFont.detect(font), size: font.pointSize, traits: traits.intersection([.traitBold, .traitItalic]))
        }
    }

    func toggleBold() { setTrait(.traitBold, on: !isBold) }
    func toggleItalic() { setTrait(.traitItalic, on: !isItalic) }
    func toggleUnderline() {
        let on = !isUnderline
        apply { $0[.underlineStyle] = on ? NSUnderlineStyle.single.rawValue : nil }
    }
    func toggleStrike() {
        let on = !isStrike
        apply { $0[.strikethroughStyle] = on ? NSUnderlineStyle.single.rawValue : nil }
    }

    func setFont(_ choice: ComposeFont) {
        apply { a in
            let font = a[.font] as? UIFont ?? self.makeFont(self.defaultFont, size: self.fontSize)
            let traits = font.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
            a[.font] = self.makeFont(choice, size: font.pointSize, traits: traits)
        }
    }

    func setSize(_ size: CGFloat) {
        apply { a in
            let font = a[.font] as? UIFont ?? self.makeFont(self.defaultFont, size: self.fontSize)
            let traits = font.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
            a[.font] = self.makeFont(ComposeFont.detect(font), size: size, traits: traits)
        }
    }

    func setColor(_ color: UIColor?) {
        apply { $0[.foregroundColor] = color ?? UIColor.label }
    }

    func setHighlight(_ on: Bool) {
        apply { $0[.backgroundColor] = on ? UIColor.systemYellow.withAlphaComponent(0.45) : nil }
    }

    func setAlignment(_ alignment: NSTextAlignment) {
        guard let tv = textView else { return }
        let ns = tv.text as NSString
        let range = ns.paragraphRange(for: tv.selectedRange)
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        let apply: (NSMutableAttributedString, NSRange) -> Void = { s, r in
            s.enumerateAttribute(.paragraphStyle, in: r) { v, sub, _ in
                let p = ((v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                p.alignment = alignment
                s.addAttribute(.paragraphStyle, value: p, range: sub)
            }
        }
        if range.length > 0 { apply(s, range) }
        if noteRules, range.length > 0 { fixParagraphs(s, in: range, loading: false) }
        let sel = tv.selectedRange
        tv.attributedText = s
        tv.selectedRange = sel
        var t = tv.typingAttributes
        let p = ((t[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        p.alignment = alignment
        t[.paragraphStyle] = p
        tv.typingAttributes = t
        changed()
    }

    /// Right-to-left or left-to-right for the selected paragraphs (and what is typed next).
    func setDirection(_ direction: NSWritingDirection) {
        guard let tv = textView else { return }
        let ns = tv.text as NSString
        let range = ns.paragraphRange(for: tv.selectedRange)
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        if range.length > 0 {
            s.enumerateAttribute(.paragraphStyle, in: range) { v, sub, _ in
                let p = ((v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                self.turn(p, to: direction)
                s.addAttribute(.paragraphStyle, value: p, range: sub)
            }
        }
        if noteRules, range.length > 0 { fixParagraphs(s, in: range, loading: false) }
        let sel = tv.selectedRange
        tv.attributedText = s
        tv.selectedRange = sel
        var t = tv.typingAttributes
        let p = ((t[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        turn(p, to: direction)
        t[.paragraphStyle] = p
        tv.typingAttributes = t
        changed()
    }

    private func turn(_ p: NSMutableParagraphStyle, to direction: NSWritingDirection) {
        p.baseWritingDirection = direction
        // An explicit side: saved text keeps its alignment but forgets its direction. Centred text stays centred.
        if p.alignment != .center {
            p.alignment = direction == .rightToLeft ? .right : direction == .leftToRight ? .left : .natural
        }
    }

    /// The direction buttons: a second press on the one that is on goes back to automatic.
    func pressDirection(_ direction: NSWritingDirection) {
        let side: NSTextAlignment = direction == .rightToLeft ? .right : .left
        let on = currentDirection == direction && alignmentChosen && (currentAlignment == side || currentAlignment == .center)
        setDirection(on ? .natural : direction)
    }

    /// The alignment buttons, the same way.
    func pressAlignment(_ alignment: NSTextAlignment) {
        setAlignment(alignmentChosen && currentAlignment == alignment ? .natural : alignment)
    }

    /// Loads formatted text (a saved note).
    func setAttributed(_ text: NSAttributedString) {
        guard let tv = textView else { return }
        selectedPicture = nil
        let s = NSMutableAttributedString(attributedString: text)
        adoptAttachments(s)
        if noteRules { layOutNote(s) }
        tv.attributedText = s
        tv.typingAttributes = baseAttributes
        changed()
        if noteRules, let old = savedStyle {
            savedStyle = nil
            if old != style { restyle(to: style, from: old) }
        }
    }

    // MARK: Notes

    /// Notes: line height, direction, Persian font, links and drawn lines over the whole text (after loading it).
    func layOutNote(_ s: NSMutableAttributedString) {
        let full = NSRange(location: 0, length: s.length)
        guard full.length > 0 else { return }
        s.enumerateAttribute(.font, in: full) { v, r, _ in
            if let f = v as? UIFont { s.addAttribute(.font, value: ComposeFont.withPersian(f, self.persianFont), range: r) }
        }
        freeColors(s, in: full)
        fixParagraphs(s, in: full, loading: true)
        detectLinks(s, in: full)
    }

    /// Notes: black or white text that was pasted with its colour vanishes when the system changes between light and
    /// dark. It gets the default colour, which changes with them; so does what stood on a white or black background.
    /// Real colours stay.
    private func freeColors(_ s: NSMutableAttributedString, in range: NSRange) {
        s.enumerateAttribute(.foregroundColor, in: range) { v, r, _ in
            guard let c = v as? UIColor else { s.addAttribute(.foregroundColor, value: UIColor.label, range: r); return }
            if c != .label, Self.isPaperOrInk(c) { s.addAttribute(.foregroundColor, value: UIColor.label, range: r) }
        }
        s.enumerateAttribute(.backgroundColor, in: range) { v, r, _ in
            if let c = v as? UIColor, Self.isPaperOrInk(c) { s.removeAttribute(.backgroundColor, range: r) }
        }
    }

    /// Black, white, or so close to them that it only reads on one kind of page (#333333 on a dark one).
    static func isPaperOrInk(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.9 else { return false }
        let (low, high) = (min(r, g, b), max(r, g, b))
        return high - low < 0.06 && (high <= 0.22 || low >= 0.9)
    }

    /// Notes: the style the editor writes in.
    var style: NoteStyle {
        NoteStyle(font: defaultFont, persianFont: persianFont ?? .system, size: Double(fontSize),
                  lineSpacing: lineSpacing > 0 ? Double(lineSpacing) : 1, direction: direction)
    }

    /// Scrolls the page around a text view (notes) so its cursor is in sight.
    static func reveal(_ tv: UITextView) {
        var view = tv.superview
        while let v = view, !(v is UIScrollView) { view = v.superview }
        guard let scroll = view as? UIScrollView, let end = tv.selectedTextRange?.end else { return }
        tv.layoutIfNeeded()
        let caret = tv.caretRect(for: end)
        guard caret.origin.y.isFinite, caret.height > 0 else { return }
        scroll.scrollRectToVisible(tv.convert(caret, to: scroll).insetBy(dx: 0, dy: -80), animated: false)
    }

    /// Notes: the style was changed while writing (it becomes the note's own).
    @ObservationIgnored var styleChangedHere = false

    /// Notes: a new space between lines for the whole note.
    func setLineSpacing(_ value: Double) {
        var new = style
        new.lineSpacing = value
        restyle(to: new, from: style)
        styleChangedHere = true
    }

    /// Notes: writes new text in `style` (before the text is loaded).
    func use(_ style: NoteStyle) {
        noteRules = true
        defaultFont = style.font
        fontSize = CGFloat(style.size)
        lineSpacing = CGFloat(style.lineSpacing)
        persianFont = style.persianFont
        direction = style.direction
    }

    /// Notes: the style the loaded text was saved in; it is brought up to `style` when they differ.
    @ObservationIgnored var savedStyle: NoteStyle?
    /// The revision once the text is loaded: later ones are the user's changes.
    @ObservationIgnored private(set) var loadedRevision = 0
    var hasUserChanges: Bool { revision != loadedRevision }
    func markLoaded() { loadedRevision = revision }

    /// Notes: gives the note a new style. Text in the old default font or size takes the new one;
    /// text the user styled differently keeps its look. A new direction applies to every paragraph.
    func restyle(to style: NoteStyle, from old: NoteStyle) {
        use(style)
        guard let tv = textView else { return }
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        let full = NSRange(location: 0, length: s.length)
        if full.length > 0 {
            s.enumerateAttribute(.font, in: full) { v, r, _ in
                guard let f = v as? UIFont else { return }
                let text = (s.string as NSString).substring(with: r)
                if Self.isDrawnLine(text) { return }
                var family = ComposeFont.detect(f)
                if family == old.font { family = style.font }
                let size = abs(f.pointSize - CGFloat(old.size)) < 0.5 ? CGFloat(style.size) : f.pointSize
                let traits = f.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
                s.addAttribute(.font, value: self.makeFont(family, size: size, traits: traits), range: r)
            }
            let ns = s.string as NSString
            var location = 0
            while location < ns.length {
                let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
                let text = ns.substring(with: range)
                if Self.isPictureLine(text) { location = NSMaxRange(range); continue }
                let found = Self.writingDirection(of: text)
                s.enumerateAttribute(.paragraphStyle, in: range) { v, sub, _ in
                    let p = ((v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? self.baseParagraph()
                    // A paragraph with a spacing of its own (from a template) keeps it.
                    if p.lineHeightMultiple == 0 || abs(p.lineHeightMultiple - CGFloat(old.lineSpacing)) < 0.03 {
                        p.lineHeightMultiple = self.lineSpacing > 0 ? self.lineSpacing : 0
                    }
                    if style.direction != old.direction, p.alignment != .center, p.alignment != .justified {
                        switch style.direction {
                        case .rightToLeft: p.alignment = .right; p.baseWritingDirection = .rightToLeft
                        case .leftToRight: p.alignment = .left; p.baseWritingDirection = .leftToRight
                        case .automatic: p.alignment = .natural; p.baseWritingDirection = found ?? .natural
                        }
                    }
                    s.addAttribute(.paragraphStyle, value: p, range: sub)
                }
                location = NSMaxRange(range)
            }
        }
        let sel = tv.selectedRange
        tv.attributedText = s
        tv.selectedRange = NSRange(location: min(sel.location, s.length), length: 0)
        tv.typingAttributes = baseAttributes
        changed()
    }

    /// Direction and line height of the paragraphs in `range`.
    /// A paragraph with automatic alignment runs the way its first letter does. One aligned to a side by the user keeps
    /// that side; after loading, it also gets the direction back (saved text keeps alignment but not direction).
    func fixParagraphs(_ s: NSMutableAttributedString, in range: NSRange, loading: Bool) {
        let ns = s.string as NSString
        var location = range.location
        while location < NSMaxRange(range), location < ns.length {
            let paragraph = ns.paragraphRange(for: NSRange(location: location, length: 0))
            let text = ns.substring(with: paragraph)
            let found = Self.writingDirection(of: text)
            let hasRTL = text.unicodeScalars.contains { Self.isRTLLetter($0) }
            let line = Self.isDrawnLine(text), picture = Self.isPictureLine(text)
            s.enumerateAttribute(.paragraphStyle, in: paragraph) { v, sub, _ in
                let p = ((v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? self.baseParagraph()
                if picture {
                    // The space between lines would be a part of the picture's height.
                    p.lineHeightMultiple = 1
                } else if self.lineSpacing > 0, p.lineHeightMultiple == 0 { p.lineHeightMultiple = self.lineSpacing }
                switch p.alignment {
                case .right:
                    if loading, hasRTL || self.direction == .rightToLeft { p.baseWritingDirection = .rightToLeft }
                case .left:
                    if loading, !hasRTL || self.direction == .leftToRight { p.baseWritingDirection = .leftToRight }
                case .natural where loading && self.direction != .automatic:
                    // Text from before the note had a direction of its own.
                    p.alignment = self.direction == .rightToLeft ? .right : .left
                    p.baseWritingDirection = self.direction == .rightToLeft ? .rightToLeft : .leftToRight
                default:
                    if loading {
                        if let found { p.baseWritingDirection = found }
                    } else if p.baseWritingDirection == .natural, let found {
                        // Decided once, as in Word: the first paragraph by its first letter; a new paragraph takes the
                        // direction of the one before it, and typing never turns a paragraph around.
                        p.baseWritingDirection = found
                    }
                }
                p.lineBreakMode = line ? .byClipping : .byWordWrapping
                s.addAttribute(.paragraphStyle, value: p, range: sub)
            }
            location = NSMaxRange(paragraph)
        }
    }

    // MARK: Templates (notes)

    private func characters(_ t: NoteTemplate) -> [NSAttributedString.Key: Any] {
        let font = makeFont(t.font ?? defaultFont, size: t.size.map { CGFloat($0) } ?? fontSize, traits: t.traits)
        return [.font: font, .foregroundColor: t.uiColor]
    }

    /// The paragraph of a template for `text`, whose letters decide what the template leaves open.
    private func paragraph(_ t: NoteTemplate, for text: String) -> NSMutableParagraphStyle {
        let p = baseParagraph()
        if let spacing = t.lineSpacing { p.lineHeightMultiple = CGFloat(spacing) }
        switch t.direction {
        case .rightToLeft: turn(p, to: .rightToLeft)
        case .leftToRight: turn(p, to: .leftToRight)
        case .automatic: if p.baseWritingDirection == .natural, let found = Self.writingDirection(of: text) { p.baseWritingDirection = found }
        }
        switch t.alignment {
        case .automatic: break
        case .right: p.alignment = .right
        case .center: p.alignment = .center
        case .left: p.alignment = .left
        }
        return p
    }

    /// Gives the selected paragraphs (or the one at the cursor) the look of `t`, and what is typed next.
    func apply(_ t: NoteTemplate) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let ns = storage.string as NSString
        let sel = tv.selectedRange
        let range = ns.paragraphRange(for: NSRange(location: min(sel.location, ns.length), length: min(sel.length, ns.length - min(sel.location, ns.length))))
        let look = characters(t)
        if range.length > 0 {
            let before = storage.attributedSubstring(from: range)
            storage.beginEditing()
            var location = range.location
            while location < NSMaxRange(range) {
                let one = ns.paragraphRange(for: NSRange(location: location, length: 0))
                let text = ns.substring(with: one)
                if !Self.isDrawnLine(text), !Self.isPictureLine(text) {
                    for key in [NSAttributedString.Key.backgroundColor, .underlineStyle, .strikethroughStyle] { storage.removeAttribute(key, range: one) }
                    storage.addAttributes(look, range: one)
                    storage.addAttribute(.paragraphStyle, value: paragraph(t, for: text), range: one)
                }
                location = NSMaxRange(one)
            }
            storage.endEditing()
            newUndoStep()
            registerUndo(of: before, at: range)
        }
        tv.selectedRange = sel
        var typing = look
        typing[.paragraphStyle] = paragraph(t, for: ns.substring(with: range))
        tv.typingAttributes = typing
        tv.invalidateIntrinsicContentSize()
        changed()
    }

    /// What follows is a step of its own for ⌘Z, and never takes back what was typed or pasted just before it.
    func newUndoStep() {
        guard let undo = textView?.undoManager, undo.groupsByEvent, undo.groupingLevel == 1, !undo.isUndoing, !undo.isRedoing else { return }
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
    }

    /// ⌘Z after a template: the look from before, as long as the text is still the same.
    private func registerUndo(of before: NSAttributedString, at range: NSRange) {
        textView?.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                guard let tv = controller.textView, NSMaxRange(range) <= tv.textStorage.length,
                      (tv.textStorage.string as NSString).substring(with: range) == before.string else { return }
                let now = tv.textStorage.attributedSubstring(from: range)
                let sel = tv.selectedRange
                tv.textStorage.replaceCharacters(in: range, with: before)
                tv.selectedRange = sel
                controller.registerUndo(of: now, at: range)
                tv.invalidateIntrinsicContentSize()
                controller.changed()
            }
        }
    }

    private func matches(_ t: NoteTemplate, _ attrs: [NSAttributedString.Key: Any]) -> Bool {
        guard let font = attrs[.font] as? UIFont else { return false }
        let traits = font.fontDescriptor.symbolicTraits
        let family = ComposeFont.detect(font), wanted = ComposeFont.detect((t.font ?? defaultFont).font(size: font.pointSize))
        // Persian letters stand in the font for Persian, which has no italics of its own.
        let standIn = family != wanted && family == persianFont
        guard family == wanted || standIn,
              abs(font.pointSize - (t.size.map { CGFloat($0) } ?? fontSize)) < 0.5,
              traits.contains(.traitBold) == t.bold,
              standIn || traits.contains(.traitItalic) == t.italic else { return false }
        let color = attrs[.foregroundColor] as? UIColor ?? .label
        guard Self.sameColor(color, t.uiColor) else { return false }
        let p = attrs[.paragraphStyle] as? NSParagraphStyle ?? .default
        let spacing = t.lineSpacing.map { CGFloat($0) } ?? lineSpacing
        if spacing > 0, p.lineHeightMultiple > 0, abs(p.lineHeightMultiple - spacing) > 0.03 { return false }
        switch t.alignment {
        case .automatic: return true
        case .right: return p.alignment == .right
        case .center: return p.alignment == .center
        case .left: return p.alignment == .left
        }
    }

    /// The same colour, also after saving, which keeps only its value in light or in dark.
    private static func sameColor(_ a: UIColor, _ b: UIColor) -> Bool {
        if a == b { return true }
        if b == .label { return isPaperOrInk(a) }
        func parts(_ c: UIColor) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b]
        }
        return [UIUserInterfaceStyle.light, .dark].contains { style in
            let trait = UITraitCollection(userInterfaceStyle: style)
            return zip(parts(a.resolvedColor(with: trait)), parts(b.resolvedColor(with: trait))).allSatisfy { abs($0 - $1) < 0.03 }
        }
    }

    /// Return at the end of a title or heading: the next paragraph is normal text, as in Word.
    func endsHeading(at range: NSRange) -> Bool {
        guard noteRules, range.length == 0, let tv = textView,
              let t = SettingsStore.shared.data.noteTemplates.first(where: { $0.id == currentTemplate }),
              let size = t.size, CGFloat(size) > fontSize + 1 else { return false }
        let ns = tv.textStorage.string as NSString
        let atEnd = range.location == ns.length || ns.character(at: range.location) == 10
        return atEnd && range.location > 0 && ns.character(at: range.location - 1) != 10
    }

    /// What is typed next is normal text, in the direction of the paragraph before it.
    func continueInNormalText() {
        guard let tv = textView else { return }
        let before = (tv.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.baseWritingDirection ?? .natural
        var typing = baseAttributes
        let p = baseParagraph()
        if p.baseWritingDirection == .natural { p.baseWritingDirection = before }
        typing[.paragraphStyle] = p
        tv.typingAttributes = typing
        updateState()
    }

    // MARK: Pasting (notes)

    /// Text from the clipboard without anything of its source: line ends of other systems and picture marks go too.
    nonisolated static func cleanPaste(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{0}", with: "")
    }

    /// Writes `raw` in the note's default style. A few words pasted into a line that already has text look like that line.
    func pastePlain(_ raw: String) {
        guard let tv = textView else { return }
        let text = Self.cleanPaste(raw)
        guard !text.isEmpty else { return }
        let ns = tv.textStorage.string as NSString
        let sel = tv.selectedRange
        let around = ns.paragraphRange(for: sel)
        let rest = ns.substring(with: NSRange(location: around.location, length: sel.location - around.location))
            + ns.substring(with: NSRange(location: NSMaxRange(sel), length: NSMaxRange(around) - NSMaxRange(sel)))
        var attrs = baseAttributes
        if !text.contains("\n"), !rest.trimmed.isEmpty {
            attrs = tv.typingAttributes
            for key in [NSAttributedString.Key.link, .backgroundColor, .attachment] { attrs[key] = nil }
        }
        tv.typingAttributes = attrs
        // Through the text view itself, so ⌘Z takes it back.
        tv.insertText(text)
        let storage = tv.textStorage
        let written = NSRange(location: sel.location, length: (text as NSString).length)
        guard NSMaxRange(written) <= storage.length, (storage.string as NSString).substring(with: written) == text else { return }
        storage.beginEditing()
        storage.setAttributes(attrs, range: written)
        let paragraphs = (storage.string as NSString).paragraphRange(for: written)
        fixParagraphs(storage, in: paragraphs, loading: false)
        detectLinks(storage, in: paragraphs)
        storage.endEditing()
        noteEdited()
        tv.invalidateIntrinsicContentSize()
        changed()
    }

    /// Notes: after each edit, the paragraph at the cursor gets its direction and its links.
    func noteEdited() {
        guard noteRules, let tv = textView, tv.markedTextRange == nil else { return }
        let storage = tv.textStorage
        let ns = storage.string as NSString
        let at = min(tv.selectedRange.location, ns.length)
        guard ns.length > 0 else { return }
        var paragraph = ns.paragraphRange(for: NSRange(location: at, length: 0))
        if paragraph.length == 0, at > 0 { paragraph = ns.paragraphRange(for: NSRange(location: at - 1, length: 0)) }
        guard paragraph.length > 0 else { return }
        let sel = tv.selectedRange
        storage.beginEditing()
        fixParagraphs(storage, in: paragraph, loading: false)
        detectLinks(storage, in: paragraph)
        storage.endEditing()
        if tv.selectedRange != sel { tv.selectedRange = sel }
        var t = tv.typingAttributes
        t[.link] = nil
        let probe = min(at, storage.length - 1)
        if probe >= paragraph.location, probe < NSMaxRange(paragraph),
           let p = storage.attribute(.paragraphStyle, at: probe, effectiveRange: nil) as? NSParagraphStyle {
            t[.paragraphStyle] = p
        }
        tv.typingAttributes = t
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Web and e-mail addresses become links; links with words of their own (pasted ones) stay as they are.
    func detectLinks(_ s: NSMutableAttributedString, in range: NSRange) {
        let ns = s.string as NSString
        guard let detector = Self.linkDetector, range.length > 0, NSMaxRange(range) <= ns.length else { return }
        s.enumerateAttribute(.link, in: range) { v, r, _ in
            guard v != nil else { return }
            let text = ns.substring(with: r)
            if detector.firstMatch(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length)) != nil {
                s.removeAttribute(.link, range: r)
            }
        }
        detector.enumerateMatches(in: s.string, options: [], range: range) { m, _, _ in
            guard let m, let url = m.url, m.range.length > 0 else { return }
            s.addAttribute(.link, value: url, range: m.range)
        }
    }

    /// Turns the paragraph `content` (a row of dashes) into a line across the page, and starts a new paragraph.
    func drawLine(replacing content: NSRange) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let p = baseParagraph()
        p.alignment = .left
        p.baseWritingDirection = .leftToRight
        p.lineBreakMode = .byClipping
        var attrs = baseAttributes
        attrs[.font] = UIFont(name: "Menlo-Regular", size: fontSize) ?? UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        attrs[.foregroundColor] = UIColor.tertiaryLabel
        attrs[.paragraphStyle] = p
        let line = NSAttributedString(string: String(repeating: Self.lineCharacter, count: 200) + "\n", attributes: attrs)
        storage.beginEditing()
        storage.replaceCharacters(in: content, with: line)
        storage.endEditing()
        tv.selectedRange = NSRange(location: content.location + line.length, length: 0)
        tv.typingAttributes = baseAttributes
        changed()
        tv.invalidateIntrinsicContentSize()
    }

    nonisolated static let lineCharacter: Character = "─"

    nonisolated static func isDrawnLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 3 && t.allSatisfy { $0 == lineCharacter }
    }

    /// Pictures or files and nothing else.
    nonisolated static func isPictureLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && t.allSatisfy { $0 == "\u{FFFC}" }
    }

    /// Three or more dashes (or kashida) and nothing else.
    nonisolated static func isDashes(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 3 && t.allSatisfy { "-–—ـ".contains($0) }
    }

    nonisolated static func isRTLLetter(_ u: Unicode.Scalar) -> Bool {
        let v = u.value
        let rtlBlock = (0x0590...0x08FF).contains(v) || (0xFB1D...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v)
        return rtlBlock && u.properties.isAlphabetic
    }

    /// The direction of a paragraph from its letters (digits and signs do not count): one English word at the start
    /// of a Persian sentence keeps it right to left. nil when there is no letter.
    nonisolated static func writingDirection(of text: String) -> NSWritingDirection? {
        guard let rtl = String.paragraphDirection(text) else { return nil }
        return rtl ? .rightToLeft : .leftToRight
    }

    /// The whole text with formatting and pictures, for saving.
    var rtfd: Data? {
        guard let s = textView?.attributedText, s.length > 0 else { return nil }
        return try? s.data(from: NSRange(location: 0, length: s.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    }

    /// Live dictation: where the spoken text sits in the text, and the space put before it.
    @ObservationIgnored private var liveRange: NSRange?
    @ObservationIgnored private var livePrefix = ""

    /// Writes the spoken text so far at the cursor (at the end when the text is not being edited), replacing what
    /// was written for this recording before.
    func liveDictation(_ text: String) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        if liveRange == nil || NSMaxRange(liveRange!) > storage.length {
            let at = tv.isFirstResponder ? min(tv.selectedRange.location, storage.length) : storage.length
            let before = at > 0 ? (storage.string as NSString).substring(with: NSRange(location: at - 1, length: 1)) : "\n"
            livePrefix = before == " " || before == "\n" ? "" : " "
            liveRange = NSRange(location: at, length: 0)
        }
        guard let range = liveRange else { return }
        let piece = livePrefix + text
        storage.replaceCharacters(in: range, with: NSAttributedString(string: piece, attributes: tv.typingAttributes))
        let written = NSRange(location: range.location, length: (piece as NSString).length)
        liveRange = written
        tv.selectedRange = NSRange(location: NSMaxRange(written), length: 0)
        tv.invalidateIntrinsicContentSize()
        changed()
    }

    /// The recording ended: the next one starts at the cursor again.
    func endLiveDictation() {
        liveRange = nil
        livePrefix = ""
    }

    /// Types `text` at the cursor (dictation).
    func insertAtCursor(_ text: String) {
        guard let tv = textView, !text.isEmpty else { return }
        let range = tv.selectedRange
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        let safe = NSRange(location: min(range.location, s.length), length: min(range.length, max(0, s.length - range.location)))
        s.replaceCharacters(in: safe, with: NSAttributedString(string: text, attributes: tv.typingAttributes))
        tv.attributedText = s
        tv.selectedRange = NSRange(location: safe.location + (text as NSString).length, length: 0)
        changed()
    }

    /// Prefixes the selected paragraphs with "• " (or removes it).
    func toggleList(numbered: Bool) {
        guard let tv = textView else { return }
        let ns = tv.text as NSString
        let range = ns.paragraphRange(for: tv.selectedRange)
        let paragraphs = ns.substring(with: range).components(separatedBy: "\n")
        let allListed = paragraphs.filter { !$0.isEmpty }.allSatisfy { Self.listPrefix($0) != nil }
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        var location = range.location
        var n = 1
        for p in paragraphs {
            let len = (p as NSString).length
            if p.isEmpty && paragraphs.count > 1 { location += 1; continue }
            let attrs = location < s.length ? s.attributes(at: location, effectiveRange: nil) : tv.typingAttributes
            if let prefix = Self.listPrefix(p) {
                let plen = (prefix as NSString).length
                s.deleteCharacters(in: NSRange(location: location, length: plen))
                location += len - plen + 1
                if !allListed {
                    let add = numbered ? "\(n). " : "• "
                    s.insert(NSAttributedString(string: add, attributes: attrs), at: location - (len - plen + 1))
                    location += (add as NSString).length
                }
            } else if !allListed {
                let add = numbered ? "\(n). " : "• "
                s.insert(NSAttributedString(string: add, attributes: attrs), at: location)
                location += (add as NSString).length + len + 1
            } else {
                location += len + 1
            }
            n += 1
        }
        tv.attributedText = s
        tv.selectedRange = NSRange(location: min(location, s.length), length: 0)
        changed()
    }

    nonisolated static func listPrefix(_ line: String) -> String? {
        if line.hasPrefix("• ") { return "• " }
        if let r = line.range(of: #"^[0-9۰-۹]{1,3}[.)] "#, options: .regularExpression) { return String(line[r]) }
        return nil
    }

    // MARK: HTML export

    /// HTML body plus the pictures it references.
    /// `inlineImages` puts pictures in the HTML itself (data: URLs) instead of separate parts.
    func export(inlineImages: Bool = false) -> (html: String, images: [OutgoingPart]) {
        guard let s = textView?.attributedText, s.length > 0 else { return ("", []) }
        var images: [OutgoingPart] = []
        var html = "<div dir=\"auto\" style=\"font-family: \(defaultFont.cssStack); font-size: 15px; line-height: 1.6;\">\n"
        let ns = s.string as NSString
        var location = 0
        while location <= ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            var content = lineRange
            if content.length > 0, ns.character(at: NSMaxRange(content) - 1) == 10 { content.length -= 1 }

            var inner = ""
            var align = ""
            if content.length > 0 {
                if let p = s.attribute(.paragraphStyle, at: content.location, effectiveRange: nil) as? NSParagraphStyle {
                    switch p.alignment {
                    case .center: align = " text-align: center;"
                    case .right: align = " text-align: right;"
                    case .left: align = " text-align: left;"
                    case .justified: align = " text-align: justify;"
                    default: break
                    }
                }
                s.enumerateAttributes(in: content) { attrs, range, _ in
                    if let a = attrs[.attachment] as? NSTextAttachment {
                        if let part = Self.part(for: a) {
                            let width = (a as? MailImageAttachment)?.width ?? a.bounds.width
                            let w = width > 0 ? " width=\"\(Int(width))\"" : ""
                            if inlineImages {
                                inner += "<img src=\"data:\(part.mimeType);base64,\(part.data.base64EncodedString())\"\(w) alt=\"\">"
                                return
                            }
                            images.append(part)
                            inner += "<img src=\"cid:\(part.contentID ?? "")\"\(w) alt=\"\" style=\"max-width: 100%; height: auto;\">"
                        }
                        return
                    }
                    inner += Self.span(ns.substring(with: range), attrs, defaultFont: defaultFont)
                }
            }
            // Each paragraph says its own direction, so no recipient's program lays it out by its first word.
            let dir = content.length > 0 ? ns.substring(with: content).htmlDirection : "auto"
            html += "<div dir=\"\(dir)\"\(align.isEmpty ? "" : " style=\"\(align.trimmed)\"")>\(inner.isEmpty ? "<br>" : inner)</div>\n"
            if lineRange.length == 0 || NSMaxRange(lineRange) >= ns.length { break }
            location = NSMaxRange(lineRange)
        }
        html += "</div>"
        return (html, images)
    }

    private static func part(for a: NSTextAttachment) -> OutgoingPart? {
        if a is NoteFileAttachment { return nil }
        if let m = a as? MailImageAttachment, m.isJPEG {
            return OutgoingPart(filename: "image-\(m.contentID.prefix(8)).jpg", mimeType: "image/jpeg", data: m.bytes, contentID: m.contentID)
        }
        let image = (a as? MailImageAttachment)?.picture ?? a.image ?? a.fileWrapper?.regularFileContents.flatMap(UIImage.init(data:))
        guard let data = image?.scaledDown(maxDimension: 1600).jpegData(compressionQuality: 0.8) else { return nil }
        let cid = UUID().uuidString.lowercased() + "@nameh"
        return OutgoingPart(filename: "image-\(cid.prefix(8)).jpg", mimeType: "image/jpeg", data: data, contentID: cid)
    }

    private static func span(_ text: String, _ attrs: [NSAttributedString.Key: Any], defaultFont: ComposeFont) -> String {
        var t = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        t = t.replacingOccurrences(of: "  ", with: " &nbsp;")
        var css: [String] = []
        if let font = attrs[.font] as? UIFont {
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.traitBold) { t = "<b>\(t)</b>" }
            if traits.contains(.traitItalic) { t = "<i>\(t)</i>" }
            let family = ComposeFont.detect(font)
            if family != defaultFont { css.append("font-family: \(family.cssStack)") }
            if abs(font.pointSize - baseSize) >= 1 {
                css.append("font-size: \(Int((font.pointSize * 15 / baseSize).rounded()))px")
            }
        }
        if (attrs[.underlineStyle] as? Int ?? 0) != 0 { t = "<u>\(t)</u>" }
        if (attrs[.strikethroughStyle] as? Int ?? 0) != 0 { t = "<s>\(t)</s>" }
        if let color = attrs[.foregroundColor] as? UIColor, color != .label, let hex = color.hexString {
            css.append("color: \(hex)")
        }
        if let bg = attrs[.backgroundColor] as? UIColor, let hex = bg.withAlphaComponent(1).hexString {
            css.append("background-color: \(hex)")
        }
        if let link = attrs[.link] {
            let href = (link as? URL)?.absoluteString ?? "\(link)"
            t = "<a href=\"\(href.replacingOccurrences(of: "\"", with: "%22"))\">\(t)</a>"
        }
        return css.isEmpty ? t : "<span style=\"\(css.joined(separator: "; "))\">\(t)</span>"
    }
}

private extension UIColor {
    var hexString: String? {
        let resolved = resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

extension UIImage {
    func scaledDown(maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return self }
        let scale = maxDimension / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

// MARK: - The editor view

struct RichTextEditor: UIViewRepresentable {
    let controller: RichTextController
    var initialText: String
    var minHeight: CGFloat = 320
    /// Formatted text to start with instead of `initialText`.
    var initialAttributed: NSAttributedString? = nil

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1: lines drawn across the page ("---") are clipped at the edge there, and it tells exactly where a
        // picture stands.
        let tv = NoteTextView(usingTextLayoutManager: false)
        tv.delegate = context.coordinator
        tv.textDropDelegate = context.coordinator
        tv.isScrollEnabled = false
        tv.allowsEditingTextAttributes = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 24, right: 12)
        tv.dataDetectorTypes = []
        tv.adjustsFontForContentSizeCategory = true
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if controller.noteRules {
            // Links keep the colour of their text and are only underlined; a tap opens them.
            tv.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue]
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.openLink(_:)))
            tap.delegate = context.coordinator
            tv.addGestureRecognizer(tap)
        }
        let press = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapAttachment(_:)))
        press.delegate = context.coordinator
        press.name = Coordinator.attachmentTap
        tv.addGestureRecognizer(press)
        tv.controller = controller
        controller.textView = tv
        if let initialAttributed, initialAttributed.length > 0 {
            controller.setAttributed(initialAttributed)
        } else {
            controller.setText(initialText)
        }
        controller.markLoaded()
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        if controller.textView !== tv { controller.textView = tv }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIScreen.main.bounds.width
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(minHeight, fit.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    final class Coordinator: NSObject, UITextViewDelegate, UITextDropDelegate, UIGestureRecognizerDelegate {
        let controller: RichTextController
        init(_ c: RichTextController) { controller = c }

        /// The link under `point`, if the point is on its letters.
        @MainActor private func link(at point: CGPoint, in tv: UITextView) -> URL? {
            guard let position = tv.closestPosition(to: point) else { return nil }
            let index = tv.offset(from: tv.beginningOfDocument, to: position)
            let text = tv.attributedText ?? NSAttributedString()
            for i in [index, index - 1] where i >= 0 && i < text.length {
                let value = text.attribute(.link, at: i, effectiveRange: nil)
                guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)) else { continue }
                guard let start = tv.position(from: tv.beginningOfDocument, offset: i),
                      let end = tv.position(from: start, offset: 1),
                      let range = tv.textRange(from: start, to: end) else { continue }
                if tv.firstRect(for: range).insetBy(dx: -6, dy: -6).contains(point) { return url }
            }
            return nil
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let tv = g.view as? UITextView else { return false }
            if g.name == Self.attachmentTap {
                // A click anywhere else takes the frame off the picture.
                if controller.attachment(at: g.location(in: tv)) != nil { return true }
                controller.selectedPicture = nil
                return false
            }
            return link(at: g.location(in: tv), in: tv) != nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        static let attachmentTap = "nameh.attachment"

        /// A picture gets its frame, a file opens.
        @MainActor @objc func tapAttachment(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let tv = g.view as? UITextView else { return }
            DemoRun.note("tap on an attachment")
            clicked(controller.attachment(at: g.location(in: tv)))
        }

        private var lastOpened = Date.distantPast

        /// Reached by the tap and by the system's own action for a picture in the text, whichever comes; twice does no harm.
        @MainActor private func clicked(_ attachment: NSTextAttachment?) {
            switch attachment {
            case let picture as MailImageAttachment: controller.selectedPicture = picture
            case let file as NoteFileAttachment:
                guard lastOpened.timeIntervalSinceNow < -1 else { return }
                lastOpened = .now
                controller.open(file)
            default: break
            }
        }

        /// The menu of a picture or a file (right-click, or holding it).
        @MainActor func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            guard case .textAttachment(let attachment) = textItem.content else { return UITextItem.MenuConfiguration(menu: defaultMenu) }
            var actions: [UIAction] = []
            if let file = attachment as? NoteFileAttachment {
                actions.append(UIAction(title: String(app: "Open"), image: UIImage(systemName: "eye")) { [weak controller] _ in controller?.open(file) })
                actions.append(UIAction(title: String(app: "Save…"), image: UIImage(systemName: "square.and.arrow.down")) { [weak controller] _ in
                    if let url = controller?.write(file) { FileExporter.present([url]) }
                })
            }
            actions.append(UIAction(title: String(app: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak controller] _ in
                controller?.remove(attachment)
            })
            return UITextItem.MenuConfiguration(menu: UIMenu(children: actions))
        }

        /// The buttons and corners around a picture take their own clicks.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let frame = controller.pictureFrame, let view = touch.view else { return true }
            return !view.isDescendant(of: frame)
        }

        /// The system's click on a picture or a file does the same as `tapAttachment`.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            if case .textAttachment(let attachment) = textItem.content {
                return UIAction { [weak self] _ in
                    MainActor.assumeIsolated {
                        DemoRun.note("system action on an attachment")
                        self?.clicked(attachment)
                    }
                }
            }
            return defaultAction
        }

        @MainActor @objc func openLink(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let tv = g.view as? UITextView, let url = link(at: g.location(in: tv), in: tv) else { return }
            UIApplication.shared.open(url)
        }

        /// True when files are dragged in from outside: pictures go into the text, other files to a card or the attachments.
        /// Moving a picture inside the text is left to the system.
        private func carriesFiles(_ drop: UITextDropRequest) -> Bool {
            !drop.isSameView && DroppedFiles.hasFiles(drop.dropSession.items.map(\.itemProvider))
        }

        /// Notes: text dragged in from somewhere else comes without its look, like pasted text. Moving text inside the
        /// note keeps it, and pictures are left to the system.
        private func droppedText(_ drop: UITextDropRequest) -> NSItemProvider? {
            guard !drop.isSameView, MainActor.assumeIsolated({ controller.noteRules }), drop.dropSession.items.count == 1,
                  let provider = drop.dropSession.items.first?.itemProvider,
                  !provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                  !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                  provider.canLoadObject(ofClass: NSString.self) else { return nil }
            return provider
        }

        func textDroppableView(_ textDroppableView: UIView & UITextDroppable,
                               proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
            if droppedText(drop) != nil {
                let proposal = UITextDropProposal(operation: .copy)
                proposal.dropPerformer = .delegate
                return proposal
            }
            guard carriesFiles(drop) else { return drop.suggestedProposal }
            let proposal = UITextDropProposal(operation: .copy)
            proposal.dropPerformer = .delegate
            return proposal
        }

        func textDroppableView(_ textDroppableView: UIView & UITextDroppable, willPerformDrop drop: UITextDropRequest) {
            if let provider = droppedText(drop) {
                let position = drop.dropPosition
                _ = provider.loadObject(ofClass: NSString.self) { [weak controller] text, _ in
                    guard let text = (text as? NSString) as String? else { return }
                    DispatchQueue.main.async {
                        guard let controller, let tv = controller.textView else { return }
                        tv.selectedTextRange = tv.textRange(from: position, to: position)
                        controller.pastePlain(text)
                    }
                }
                return
            }
            guard carriesFiles(drop) else { return }
            let providers = drop.dropSession.items.map(\.itemProvider)
            MainActor.assumeIsolated {
                guard let tv = controller.textView else { return }
                let at = tv.offset(from: tv.beginningOfDocument, to: drop.dropPosition)
                controller.drop(providers, at: at)
            }
        }

        /// Return was pressed at the end of a heading.
        private var leavesHeading = false
        /// Where the page was scrolled before the last edit (notes).
        private var offsetBeforeEdit: CGPoint?

        func textViewDidChange(_ textView: UITextView) {
            MainActor.assumeIsolated {
                controller.adoptPasted()
                controller.noteEdited()
                if leavesHeading { leavesHeading = false; controller.continueInNormalText() }
                controller.changed()
                textView.invalidateIntrinsicContentSize()
                if controller.noteRules { keepCaretInView(textView) }
            }
        }

        /// The page around a note could jump to its top after Return (the caret of the new empty last line was taken
        /// to be at the top). Once the layout has settled, the page goes back to where it was, or just far enough
        /// to show the caret.
        @MainActor private func keepCaretInView(_ textView: UITextView) {
            var view = textView.superview
            while let v = view, !(v is UIScrollView) { view = v.superview }
            guard let scroll = view as? UIScrollView else { return }
            let before = offsetBeforeEdit ?? scroll.contentOffset
            offsetBeforeEdit = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak textView, weak scroll] in
                guard let textView, let scroll, let end = textView.selectedTextRange?.end else { return }
                textView.layoutIfNeeded()
                let caret = textView.caretRect(for: end)
                guard caret.origin.y.isFinite, caret.height > 0 else { return }
                let rect = textView.convert(caret, to: scroll).insetBy(dx: 0, dy: -28)
                let maxY = max(0, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
                let kept = CGPoint(x: before.x, y: min(max(before.y, -scroll.adjustedContentInset.top), maxY))
                // Only a real jump upwards is undone; the page's own small moves (a new line, the keyboard) stay.
                guard scroll.contentOffset.y < kept.y - 60 else { return }
                let visibleThen = CGRect(origin: kept, size: scroll.bounds.size)
                    .inset(by: UIEdgeInsets(top: scroll.adjustedContentInset.top, left: 0,
                                            bottom: scroll.adjustedContentInset.bottom, right: 0))
                if visibleThen.contains(CGPoint(x: visibleThen.midX, y: rect.midY)) {
                    scroll.setContentOffset(kept, animated: false)
                } else {
                    scroll.scrollRectToVisible(rect, animated: false)
                }
            }
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            MainActor.assumeIsolated {
                // What is typed after a link is not part of it.
                if controller.noteRules, textView.typingAttributes[.link] != nil { textView.typingAttributes[.link] = nil }
                controller.updateState()
                // The cursor went somewhere else: the frame comes off the picture.
                if let picture = controller.selectedPicture {
                    let sel = textView.selectedRange
                    if let at = controller.location(of: picture), sel.length <= 1, abs(sel.location - at) <= 1 { return }
                    DemoRun.note("frame off, selection \(sel)")
                    controller.selectedPicture = nil
                }
            }
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            MainActor.assumeIsolated { controller.isFocused = true }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            MainActor.assumeIsolated { controller.isFocused = false }
        }

        /// Continue "• " and "1. " lists when Return is pressed.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if MainActor.assumeIsolated({ controller.noteRules }) {
                var view = textView.superview
                while let v = view, !(v is UIScrollView) { view = v.superview }
                offsetBeforeEdit = (view as? UIScrollView)?.contentOffset
            }
            leavesHeading = false
            guard text == "\n" else { return true }
            let ns = textView.text as NSString
            let paragraph = ns.substring(with: ns.paragraphRange(for: NSRange(location: range.location, length: 0)))
                .trimmingCharacters(in: .newlines)
            // Notes: "---" and Return draw a line across the page.
            if range.length == 0, RichTextController.isDashes(paragraph), MainActor.assumeIsolated({ controller.noteRules }) {
                var content = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
                if content.length > 0, ns.character(at: NSMaxRange(content) - 1) == 10 { content.length -= 1 }
                MainActor.assumeIsolated { controller.drawLine(replacing: content) }
                return false
            }
            guard let prefix = RichTextController.listPrefix(paragraph) else {
                leavesHeading = MainActor.assumeIsolated { controller.endsHeading(at: range) }
                return true
            }
            if paragraph == prefix {
                // Empty item: end the list.
                let start = ns.paragraphRange(for: NSRange(location: range.location, length: 0)).location
                textView.textStorage.deleteCharacters(in: NSRange(location: start, length: (prefix as NSString).length))
                textView.selectedRange = NSRange(location: start, length: 0)
                MainActor.assumeIsolated { controller.changed() }
                return false
            }
            var next = "• "
            if prefix != "• ", let n = Int(prefix.filter(\.isASCII).filter(\.isNumber)) { next = "\(n + 1). " }
            textView.insertText("\n" + next)
            return false
        }
    }
}

/// The text view of notes (TextKit 1). After a Return at the very end, the caret sits on the "extra line" below the
/// text, for which TextKit 1 can report the top of the text; the page around it then scrolled to the top.
final class NoteTextView: UITextView {
    weak var controller: RichTextController?

    /// Only the words are pasted, in the note's own style. A picture on its own still goes in as a picture (browsers put
    /// its address beside it).
    override func paste(_ sender: Any?) {
        let board = UIPasteboard.general
        guard let controller, controller.noteRules, let text = board.string, !RichTextController.cleanPaste(text).trimmed.isEmpty,
              !(board.hasImages && URL(string: text.trimmed)?.scheme?.hasPrefix("http") == true) else {
            super.paste(sender)
            return
        }
        controller.pastePlain(text)
    }

    override func pasteAndMatchStyle(_ sender: Any?) {
        if controller?.noteRules == true { paste(sender) } else { super.pasteAndMatchStyle(sender) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The frame around a picture moves with it.
        if let frame = controller?.pictureFrame, !frame.place() { controller?.selectedPicture = nil }
    }

    /// The corners and buttons of the frame come before the text under them.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let frame = controller?.pictureFrame, let hit = frame.hitTest(convert(point, to: frame), with: event) { return hit }
        return super.hitTest(point, with: event)
    }

    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = super.caretRect(for: position)
        let length = textStorage.length
        // Beside a picture the caret is as high as a line, not as the picture.
        let tall = (font?.lineHeight ?? 20) * 2.5
        if rect.height > tall {
            rect.origin.y = rect.maxY - tall
            rect.size.height = tall
        }
        guard length > 0, offset(from: beginningOfDocument, to: position) == length,
              (textStorage.string as NSString).character(at: length - 1) == 10 else { return rect }
        layoutManager.ensureLayout(for: textContainer)
        let extra = layoutManager.extraLineFragmentRect
        guard !extra.isEmpty else { return rect }
        let y = extra.minY + textContainerInset.top
        if abs(rect.minY - y) > 1 {
            rect.origin.y = y
            rect.size.height = max(rect.height, min(extra.height, 60))
        }
        return rect
    }
}

// MARK: - Formatting bar

struct FormattingBar<Leading: View>: View {
    let controller: RichTextController
    var onPhoto: () -> Void
    var onAttach: () -> Void
    /// Extra buttons at the start (AI, signature).
    @ViewBuilder var leading: () -> Leading
    @Environment(\.theme) private var theme

    var body: some View {
        // iPhone and iPad: the keyboard button stays put at the end; the other buttons scroll beside it.
        // The Mac has no on-screen keyboard to hide.
        HStack(spacing: 0) {
            buttons
            if !Platform.isMac {
                Divider().frame(height: 26)
                Button { controller.textView?.resignFirstResponder() } label: { icon("keyboard.chevron.compact.down", "Hide keyboard") }
                    .padding(.horizontal, 6)
            }
        }
        .background(.bar)
        .buttonStyle(.plain)
    }

    private var buttons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Group { leading() }
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 38, height: 36)
                    .foregroundStyle(theme.accent)
                if Leading.self != EmptyView.self { divider }
                toggle("bold", controller.isBold, "Bold", controller.toggleBold)
                toggle("italic", controller.isItalic, "Italic", controller.toggleItalic)
                toggle("underline", controller.isUnderline, "Underline", controller.toggleUnderline)
                toggle("strikethrough", controller.isStrike, "Strikethrough", controller.toggleStrike)
                divider
                Menu {
                    Picker("Font", selection: Binding(get: { controller.currentFont }, set: { controller.setFont($0) })) {
                        ForEach(ComposeFont.allCases) { Text($0.title).tag($0) }
                    }
                } label: { icon("textformat", "Font") }
                Menu {
                    Picker("Size", selection: Binding(get: { Int(controller.currentSize.rounded()) },
                                                      set: { controller.setSize(CGFloat($0)) })) {
                        ForEach([12, 14, 17, 20, 24, 30], id: \.self) { Text(verbatim: "\($0)").tag($0) }
                    }
                } label: { icon("textformat.size", "Size") }
                Menu {
                    ForEach(Array(RichTextController.colors.enumerated()), id: \.offset) { _, c in
                        Button { controller.setColor(c.color) } label: {
                            Label { Text(c.name) } icon: {
                                Image.swatch((c.color ?? .label).resolvedColor(with: UITraitCollection.current))
                            }
                        }
                    }
                    Divider()
                    Button { controller.setHighlight(true) } label: { Label("Highlight", systemImage: "highlighter") }
                    Button { controller.setHighlight(false) } label: { Label("Remove highlight", systemImage: "eraser") }
                } label: { icon("paintpalette", "Colour") }
                divider
                Button { controller.toggleList(numbered: false) } label: { icon("list.bullet", "Bulleted list") }
                Button { controller.toggleList(numbered: true) } label: { icon("list.number", "Numbered list") }
                if Platform.isMac { paragraphButtons } else {
                Menu {
                    Button { controller.setAlignment(.natural) } label: { Label("Automatic", systemImage: "text.alignleft") }
                    Button { controller.setAlignment(.right) } label: { Label("Right", systemImage: "text.alignright") }
                    Button { controller.setAlignment(.center) } label: { Label("Center", systemImage: "text.aligncenter") }
                    Button { controller.setAlignment(.left) } label: { Label("Left", systemImage: "text.alignleft") }
                    Divider()
                    Button { controller.setDirection(.rightToLeft) } label: { Label("Right to left", systemImage: "arrow.left") }
                    Button { controller.setDirection(.leftToRight) } label: { Label("Left to right", systemImage: "arrow.right") }
                } label: { icon("text.justify", "Alignment") }
                }
                if controller.noteRules {
                    // Notes: the space between lines, for this note.
                    Menu {
                        Picker("Line spacing", selection: Binding(get: { controller.style.lineSpacing },
                                                                  set: { controller.setLineSpacing($0) })) {
                            ForEach(NoteStyle.spacings, id: \.self) { Text($0, format: .number.precision(.fractionLength(0...2))).tag($0) }
                        }
                    } label: { icon("arrow.up.and.down.text.horizontal", "Line spacing") }
                }
                divider
                Button(action: onPhoto) { icon("photo", "Insert picture") }
                Button(action: onAttach) { icon("paperclip", "Attach file") }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    /// Mac: a button of its own for each direction and each side. The order is the one on the page (left on the left)
    /// in every language.
    @ViewBuilder
    private var paragraphButtons: some View {
        divider
        HStack(spacing: 4) {
            directionButton(.leftToRight, "Left to right")
            directionButton(.rightToLeft, "Right to left")
        }
        .environment(\.layoutDirection, .leftToRight)
        divider
        HStack(spacing: 4) {
            alignmentButton(.left, "text.alignleft", "Align left")
            alignmentButton(.center, "text.aligncenter", "Center")
            alignmentButton(.right, "text.alignright", "Align right")
        }
        .environment(\.layoutDirection, .leftToRight)
        divider
    }

    private func directionButton(_ direction: NSWritingDirection, _ label: LocalizedStringKey) -> some View {
        let on = controller.currentDirection == direction
        return Button { controller.pressDirection(direction) } label: {
            HStack(spacing: 1) {
                if direction == .leftToRight { Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8)) }
                Image(systemName: "paragraphsign").font(.system(size: 16, weight: .semibold))
                if direction == .rightToLeft { Image(systemName: "arrowtriangle.left.fill").font(.system(size: 8)) }
            }
            .modifier(BarToggleLook(on: on, theme: theme))
        }
        .help(Text(label))
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func alignmentButton(_ alignment: NSTextAlignment, _ symbol: String, _ label: LocalizedStringKey) -> some View {
        toggle(symbol, controller.currentAlignment == alignment, label) { controller.pressAlignment(alignment) }
            .help(Text(label))
    }

    private var divider: some View {
        Divider().frame(height: 22).padding(.horizontal, 4)
    }

    private func icon(_ name: String, _ label: LocalizedStringKey) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .frame(width: 38, height: 36)
            .foregroundStyle(theme.text)
            .contentShape(Rectangle())
            .accessibilityLabel(Text(label))
    }

    private func toggle(_ name: String, _ on: Bool, _ label: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 17, weight: .semibold))
                .modifier(BarToggleLook(on: on, theme: theme))
        }
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A button of the formatting bar that is on or off.
private struct BarToggleLook: ViewModifier {
    let on: Bool
    let theme: Theme
    func body(content: Content) -> some View {
        content
            .frame(width: 38, height: 36)
            .foregroundStyle(on ? Color.white : theme.text)
            .background(on ? theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }
}
