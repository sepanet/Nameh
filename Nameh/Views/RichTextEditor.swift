import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Fonts offered in the composer

enum ComposeFont: String, CaseIterable, Identifiable {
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

/// An image the user put into the message; becomes an inline `cid:` part.
final class MailImageAttachment: NSTextAttachment {
    var jpeg = Data()
    var contentID = UUID().uuidString.lowercased() + "@nameh"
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
    /// Files (not text or pictures) dropped on the text: the composer attaches them instead of putting them in the text.
    @ObservationIgnored var onDropFiles: (([NSItemProvider]) -> Void)?
    var isFocused = false
    /// Bumped on every edit so SwiftUI can react (empty check, autosave…).
    var revision = 0
    var defaultFont: ComposeFont = .system

    // Current formatting at the cursor, for highlighting toolbar buttons.
    var isBold = false
    var isItalic = false
    var isUnderline = false
    var isStrike = false
    var currentFont: ComposeFont = .system
    var currentSize: CGFloat = baseSize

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
        let p = NSMutableParagraphStyle()
        p.baseWritingDirection = .natural
        p.alignment = .natural
        p.paragraphSpacing = 4
        return [.font: defaultFont.font(size: Self.baseSize), .foregroundColor: UIColor.label, .paragraphStyle: p]
    }

    func setText(_ text: String) {
        guard let tv = textView else { return }
        let s = NSMutableAttributedString(string: text, attributes: baseAttributes)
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
        s.replaceCharacters(in: safe, with: text)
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
        let font = attrs[.font] as? UIFont ?? defaultFont.font(size: Self.baseSize)
        let traits = font.fontDescriptor.symbolicTraits
        isBold = traits.contains(.traitBold)
        isItalic = traits.contains(.traitItalic)
        isUnderline = (attrs[.underlineStyle] as? Int ?? 0) != 0
        isStrike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
        currentFont = ComposeFont.detect(font)
        currentSize = font.pointSize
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
            let font = a[.font] as? UIFont ?? self.defaultFont.font(size: Self.baseSize)
            var traits = font.fontDescriptor.symbolicTraits
            if on { traits.insert(trait) } else { traits.remove(trait) }
            a[.font] = ComposeFont.detect(font).font(size: font.pointSize, traits: traits.intersection([.traitBold, .traitItalic]))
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
            let font = a[.font] as? UIFont ?? self.defaultFont.font(size: Self.baseSize)
            let traits = font.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
            a[.font] = choice.font(size: font.pointSize, traits: traits)
        }
    }

    func setSize(_ size: CGFloat) {
        apply { a in
            let font = a[.font] as? UIFont ?? self.defaultFont.font(size: Self.baseSize)
            let traits = font.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
            a[.font] = ComposeFont.detect(font).font(size: size, traits: traits)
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
                p.baseWritingDirection = direction
                p.alignment = .natural
                s.addAttribute(.paragraphStyle, value: p, range: sub)
            }
        }
        let sel = tv.selectedRange
        tv.attributedText = s
        tv.selectedRange = sel
        var t = tv.typingAttributes
        let p = ((t[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        p.baseWritingDirection = direction
        p.alignment = .natural
        t[.paragraphStyle] = p
        tv.typingAttributes = t
        changed()
    }

    /// Loads formatted text (a saved note).
    func setAttributed(_ text: NSAttributedString) {
        guard let tv = textView else { return }
        tv.attributedText = text
        tv.typingAttributes = baseAttributes
        changed()
    }

    /// The whole text with formatting and pictures, for saving.
    var rtfd: Data? {
        guard let s = textView?.attributedText, s.length > 0 else { return nil }
        return try? s.data(from: NSRange(location: 0, length: s.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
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

    func insertImage(_ image: UIImage, maxWidth: CGFloat? = nil) {
        guard let tv = textView else { return }
        let resized = image.scaledDown(maxDimension: 1600)
        let attachment = MailImageAttachment()
        attachment.jpeg = resized.jpegData(compressionQuality: 0.8) ?? Data()
        attachment.image = resized
        var width = min(resized.size.width, max(120, tv.bounds.width - tv.textContainerInset.left - tv.textContainerInset.right - 12))
        if let maxWidth { width = min(width, maxWidth) }
        attachment.bounds = CGRect(x: 0, y: 0, width: width, height: width * resized.size.height / max(1, resized.size.width))
        let s = NSMutableAttributedString(attributedString: tv.attributedText)
        let insert = NSMutableAttributedString(string: "\n")
        insert.append(NSAttributedString(attachment: attachment))
        insert.append(NSAttributedString(string: "\n"))
        insert.addAttributes(baseAttributes, range: NSRange(location: 0, length: insert.length))
        let at = min(tv.selectedRange.location, s.length)
        s.replaceCharacters(in: NSRange(location: at, length: tv.selectedRange.length), with: insert)
        tv.attributedText = s
        tv.selectedRange = NSRange(location: at + insert.length, length: 0)
        tv.typingAttributes = baseAttributes
        changed()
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
                            let w = a.bounds.width > 0 ? " width=\"\(Int(a.bounds.width))\"" : ""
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
            let dir = s.string.isEmpty ? "auto" : "auto"
            html += "<div dir=\"\(dir)\"\(align.isEmpty ? "" : " style=\"\(align.trimmed)\"")>\(inner.isEmpty ? "<br>" : inner)</div>\n"
            if lineRange.length == 0 || NSMaxRange(lineRange) >= ns.length { break }
            location = NSMaxRange(lineRange)
        }
        html += "</div>"
        return (html, images)
    }

    private static func part(for a: NSTextAttachment) -> OutgoingPart? {
        if let m = a as? MailImageAttachment, !m.jpeg.isEmpty {
            return OutgoingPart(filename: "image-\(m.contentID.prefix(8)).jpg", mimeType: "image/jpeg", data: m.jpeg, contentID: m.contentID)
        }
        // Pasted pictures arrive as plain attachments.
        let image = a.image ?? a.fileWrapper?.regularFileContents.flatMap(UIImage.init(data:))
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
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.textDropDelegate = context.coordinator
        tv.isScrollEnabled = false
        tv.allowsEditingTextAttributes = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 24, right: 12)
        tv.dataDetectorTypes = []
        tv.adjustsFontForContentSizeCategory = true
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.textView = tv
        if let initialAttributed, initialAttributed.length > 0 {
            controller.setAttributed(initialAttributed)
        } else {
            controller.setText(initialText)
        }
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

    final class Coordinator: NSObject, UITextViewDelegate, UITextDropDelegate {
        let controller: RichTextController
        init(_ c: RichTextController) { controller = c }

        /// True when something dragged is a file other than a picture (pictures and text go into the text).
        private func carriesFiles(_ session: UIDropSession) -> Bool {
            session.items.contains { item in
                let p = item.itemProvider
                let isFile = p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || p.suggestedName != nil
                return isFile && !p.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                    && p.registeredTypeIdentifiers.contains { UTType($0)?.conforms(to: .data) == true }
            }
        }

        func textDroppableView(_ textDroppableView: UIView & UITextDroppable,
                               proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
            let handlesFiles = MainActor.assumeIsolated { controller.onDropFiles != nil }
            guard handlesFiles, carriesFiles(drop.dropSession) else { return drop.suggestedProposal }
            let proposal = UITextDropProposal(operation: .copy)
            proposal.dropPerformer = .delegate
            return proposal
        }

        func textDroppableView(_ textDroppableView: UIView & UITextDroppable, willPerformDrop drop: UITextDropRequest) {
            guard carriesFiles(drop.dropSession) else { return }
            let providers = drop.dropSession.items.map(\.itemProvider)
            MainActor.assumeIsolated { controller.onDropFiles?(providers) }
        }

        func textViewDidChange(_ textView: UITextView) {
            MainActor.assumeIsolated {
                controller.changed()
                textView.invalidateIntrinsicContentSize()
            }
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            MainActor.assumeIsolated { controller.updateState() }
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            MainActor.assumeIsolated { controller.isFocused = true }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            MainActor.assumeIsolated { controller.isFocused = false }
        }

        /// Continue "• " and "1. " lists when Return is pressed.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n" else { return true }
            let ns = textView.text as NSString
            let paragraph = ns.substring(with: ns.paragraphRange(for: NSRange(location: range.location, length: 0)))
                .trimmingCharacters(in: .newlines)
            guard let prefix = RichTextController.listPrefix(paragraph) else { return true }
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

// MARK: - Formatting bar

struct FormattingBar<Leading: View>: View {
    let controller: RichTextController
    var onPhoto: () -> Void
    var onAttach: () -> Void
    /// Extra buttons at the start (AI, signature).
    @ViewBuilder var leading: () -> Leading
    @Environment(\.theme) private var theme

    var body: some View {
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
                Menu {
                    Button { controller.setAlignment(.natural) } label: { Label("Automatic", systemImage: "text.alignleft") }
                    Button { controller.setAlignment(.right) } label: { Label("Right", systemImage: "text.alignright") }
                    Button { controller.setAlignment(.center) } label: { Label("Center", systemImage: "text.aligncenter") }
                    Button { controller.setAlignment(.left) } label: { Label("Left", systemImage: "text.alignleft") }
                    Divider()
                    Button { controller.setDirection(.rightToLeft) } label: { Label("Right to left", systemImage: "arrow.left") }
                    Button { controller.setDirection(.leftToRight) } label: { Label("Left to right", systemImage: "arrow.right") }
                } label: { icon("text.justify", "Alignment") }
                divider
                Button(action: onPhoto) { icon("photo", "Insert picture") }
                Button(action: onAttach) { icon("paperclip", "Attach file") }
                Button { controller.textView?.resignFirstResponder() } label: { icon("keyboard.chevron.compact.down", "Hide keyboard") }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(.bar)
        .buttonStyle(.plain)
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
                .frame(width: 38, height: 36)
                .foregroundStyle(on ? Color.white : theme.text)
                .background(on ? theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
