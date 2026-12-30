import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Pictures and files inside the text of a note, an e-mail or a signature.

// MARK: - What sits in the text

/// The name a picture or file is saved under in the text. It carries what saved text does not keep by itself (the width
/// a picture was given, the file's own name) in plain letters.
enum EmbeddedName {
    private static let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")

    static func picture(width: CGFloat?, id: String, ext: String) -> String {
        "nameh-picture-w\(Int((width ?? 0).rounded()))-\(id.prefix(8)).\(ext)"
    }

    static func file(_ name: String, id: String) -> String {
        "nameh-file-\(id.prefix(8))-\(name.addingPercentEncoding(withAllowedCharacters: safe) ?? "file")"
    }

    /// The width in the name of a saved picture.
    static func width(in name: String) -> CGFloat? {
        guard let r = name.range(of: "nameh-picture-w"), let n = Int(name[r.upperBound...].prefix { $0.isNumber }), n > 0 else { return nil }
        return CGFloat(n)
    }

    /// The file's own name, as it was before it went into the text.
    static func original(_ name: String) -> String {
        guard let r = name.range(of: "nameh-file-") else {
            // Two files with the same name: the system puts a mark in front of the second.
            return name.replacingOccurrences(of: #"^\d+__#\$!@%!#__"#, with: "", options: .regularExpression)
        }
        let rest = name[r.upperBound...].dropFirst(9)
        return String(rest).removingPercentEncoding ?? String(rest)
    }
}

/// A picture in the text. It keeps the width the user gave it, and is shown smaller where the page is narrower.
final class MailImageAttachment: NSTextAttachment {
    private(set) var bytes = Data()
    private(set) var picture = UIImage()
    var contentID = UUID().uuidString.lowercased() + "@nameh"
    /// The width in points; nil shows the picture in its own size.
    var width: CGFloat? { didSet { rename() } }

    convenience init?(bytes: Data, width: CGFloat?) {
        guard let picture = UIImage(data: bytes), picture.size.width > 0, picture.size.height > 0 else { return nil }
        self.init(data: nil, ofType: nil)
        self.bytes = bytes
        self.picture = picture
        self.width = width
        allowsTextAttachmentView = false
        fileWrapper = FileWrapper(regularFileWithContents: bytes)
        rename()
    }

    var isJPEG: Bool { bytes.starts(with: [0xFF, 0xD8]) }

    private func rename() {
        fileWrapper?.preferredFilename = EmbeddedName.picture(width: width, id: contentID, ext: isJPEG ? "jpg" : "png")
    }

    func size(within available: CGFloat) -> CGSize {
        let w = max(1, min(width ?? picture.size.width, available))
        return CGSize(width: w, height: w * picture.size.height / picture.size.width)
    }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        CGRect(origin: .zero, size: size(within: Self.room(textContainer, lineFrag)))
    }

    override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? { picture }

    /// The width a line has for one thing.
    static func room(_ container: NSTextContainer?, _ line: CGRect) -> CGFloat {
        guard let container, container.size.width > 40, container.size.width < 100_000 else { return max(40, line.width) }
        return container.size.width - 2 * container.lineFragmentPadding
    }
}

/// Any other file in the text of a note (PDF, Word …): a small card with its name; a click opens it.
final class NoteFileAttachment: NSTextAttachment {
    static let maxBytes = 20_000_000
    private(set) var name = ""
    private(set) var bytes = Data()

    convenience init(name: String, bytes: Data) {
        self.init(data: nil, ofType: nil)
        self.name = name
        self.bytes = bytes
        allowsTextAttachmentView = false
        let wrapper = FileWrapper(regularFileWithContents: bytes)
        wrapper.preferredFilename = EmbeddedName.file(name, id: UUID().uuidString.lowercased())
        fileWrapper = wrapper
    }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        CGRect(x: 0, y: 0, width: min(300, MailImageAttachment.room(textContainer, lineFrag)), height: 54)
    }

    override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? {
        MainActor.assumeIsolated { card(imageBounds.size) }
    }

    @MainActor private func card(_ size: CGSize) -> UIImage {
        let traits = UITraitCollection.current
        let accent = UIColor(SettingsStore.shared.theme(for: traits.userInterfaceStyle == .dark ? .dark : .light).accent)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 2)
            let shape = UIBezierPath(roundedRect: box, cornerRadius: 10)
            UIColor.secondarySystemBackground.resolvedColor(with: traits).setFill()
            shape.fill()
            UIColor.separator.resolvedColor(with: traits).setStroke()
            shape.stroke()
            // The symbol stands where the name begins: a Persian name on the right.
            let rtl = name.isRTL
            let icon = CGRect(x: rtl ? box.maxX - 42 : box.minX + 10, y: box.midY - 15, width: 32, height: 30)
            if let symbol = UIImage(systemName: Self.symbol(for: name), withConfiguration: UIImage.SymbolConfiguration(pointSize: 21))?
                .withTintColor(accent, renderingMode: .alwaysOriginal) {
                symbol.draw(at: CGPoint(x: icon.midX - symbol.size.width / 2, y: icon.midY - symbol.size.height / 2))
            }
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingMiddle
            p.alignment = rtl ? .right : .left
            p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            let words = CGRect(x: rtl ? box.minX + 10 : icon.maxX + 8, y: box.minY + 7, width: box.width - 60, height: 20)
            (name as NSString).draw(in: words, withAttributes: [.font: UIFont.systemFont(ofSize: 14, weight: .medium), .paragraphStyle: p,
                                                                .foregroundColor: UIColor.label.resolvedColor(with: traits)])
            (SettingsStore.shared.sizeText(bytes.count) as NSString)
                .draw(in: words.offsetBy(dx: 0, dy: 19), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .paragraphStyle: p,
                                                                         .foregroundColor: UIColor.secondaryLabel.resolvedColor(with: traits)])
        }
    }

    static func symbol(for name: String) -> String {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .spreadsheet) { return "tablecells" }
        if type.conforms(to: .presentation) { return "rectangle.on.rectangle" }
        if type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}

// MARK: - Putting them in, changing them

extension RichTextController {
    /// Saved or pasted text brings the system's own attachments: they become pictures that can be resized and file cards.
    func adoptAttachments(_ s: NSMutableAttributedString) {
        guard s.length > 0 else { return }
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, range, _ in
            guard let old = v as? NSTextAttachment, !(old is MailImageAttachment), !(old is NoteFileAttachment) else { return }
            let name = old.fileWrapper?.preferredFilename ?? old.fileWrapper?.filename ?? ""
            let data = old.fileWrapper?.regularFileContents ?? old.contents
            let own: NSTextAttachment?
            if let data, !name.contains("nameh-file-"),
               let picture = MailImageAttachment(bytes: data, width: EmbeddedName.width(in: name) ?? (old.bounds.width > 0 ? old.bounds.width : nil)) {
                own = picture
            } else if let data, !name.isEmpty {
                own = NoteFileAttachment(name: EmbeddedName.original(name), bytes: data)
            } else if let jpeg = old.image?.scaledDown(maxDimension: 1600).jpegData(compressionQuality: 0.8) {
                own = MailImageAttachment(bytes: jpeg, width: old.bounds.width > 0 ? old.bounds.width : nil)
            } else {
                own = nil
            }
            if let own { s.addAttribute(.attachment, value: own, range: range) }
        }
    }

    /// The width of the text on screen.
    private var textRoom: CGFloat {
        guard let tv = textView else { return 300 }
        return max(120, tv.bounds.width - tv.textContainerInset.left - tv.textContainerInset.right - 2 * tv.textContainer.lineFragmentPadding)
    }

    func insertImage(_ image: UIImage, maxWidth: CGFloat? = nil, at location: Int? = nil) {
        let resized = image.scaledDown(maxDimension: 1600)
        guard let jpeg = resized.jpegData(compressionQuality: 0.8) else { return }
        guard let attachment = MailImageAttachment(bytes: jpeg, width: min(resized.size.width, textRoom, maxWidth ?? .infinity)) else { return }
        insert(attachment, at: location)
    }

    /// Files from the file panel or dropped on the text: pictures into the text, the others where `keepFiles` says
    /// (cards in a note). Returns those that were too large.
    @discardableResult
    func insert(_ files: [DroppedFiles.File], at location: Int? = nil, maxWidth: CGFloat? = nil) -> [String] {
        var tooLarge: [String] = []
        var at = location
        for file in files {
            if file.mimeType.hasPrefix("image/"), let image = UIImage(data: file.data) {
                insertImage(image, maxWidth: maxWidth, at: at)
            } else if !noteRules {
                continue
            } else if file.data.count > NoteFileAttachment.maxBytes {
                tooLarge.append(file.name)
                continue
            } else {
                insert(NoteFileAttachment(name: file.name, bytes: file.data), at: at)
            }
            // The next one goes below.
            if at != nil { at = textView?.selectedRange.location }
        }
        return tooLarge
    }

    /// Files dropped on the text at `location`.
    func drop(_ providers: [NSItemProvider], at location: Int) {
        Task { @MainActor in
            let files = await DroppedFiles.load(providers)
            guard textView != nil, !files.isEmpty else { return }
            let location = edge(near: location)
            if noteRules {
                let tooLarge = insert(files, at: location)
                if !tooLarge.isEmpty { onTooLarge?(tooLarge) }
            } else {
                let isPicture = { (f: DroppedFiles.File) in f.mimeType.hasPrefix("image/") && UIImage(data: f.data) != nil }
                insert(files.filter(isPicture), at: location, maxWidth: dropWidth)
                let others = files.filter { !isPicture($0) }
                if !others.isEmpty { onDropFiles?(others) }
            }
        }
    }

    /// A drop in the middle of a line goes before or after that line, whichever is nearer: no sentence is cut in two.
    private func edge(near location: Int) -> Int {
        guard let tv = textView, location > 0, location < tv.textStorage.length else { return location }
        var glyphs = NSRange()
        _ = tv.layoutManager.lineFragmentRect(forGlyphAt: tv.layoutManager.glyphIndexForCharacter(at: location), effectiveRange: &glyphs)
        let line = tv.layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard line.length > 0, NSLocationInRange(location, line) else { return location }
        var end = NSMaxRange(line)
        if (tv.textStorage.string as NSString).character(at: end - 1) == 10 { end -= 1 }
        return location - line.location <= end - location ? line.location : end
    }

    /// After an edit: a picture that was pasted or moved by the system can be resized like the others.
    func adoptPasted() {
        guard let storage = textView?.textStorage, storage.length > 0 else { return }
        var foreign = false
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { v, _, stop in
            if let v, !(v is MailImageAttachment), !(v is NoteFileAttachment) { foreign = true; stop.pointee = true }
        }
        if foreign { adoptAttachments(storage) }
    }

    /// Puts a picture or a file on a line of its own at `location` (the cursor when nil), on the side the text there starts.
    private func insert(_ attachment: NSTextAttachment, at location: Int?) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let ns = storage.string as NSString
        var range = tv.selectedRange
        if let location { range = NSRange(location: location, length: 0) }
        range.location = min(max(0, range.location), ns.length)
        range.length = min(range.length, ns.length - range.location)
        let line = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
        let style = (line.length > 0 ? storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil)
                        : tv.typingAttributes[.paragraphStyle]) as? NSParagraphStyle
        let rtl: Bool = switch style?.baseWritingDirection ?? .natural {
        case .rightToLeft: true
        case .leftToRight: false
        default: Self.writingDirection(of: ns.substring(with: line)).map { $0 == .rightToLeft }
            ?? (tv.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        }
        let p = NSMutableParagraphStyle()
        p.alignment = rtl ? .right : .left
        p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        p.paragraphSpacing = 4
        p.lineHeightMultiple = 1
        let piece = NSMutableAttributedString()
        // At the end of a line the picture takes over its line break: no empty line is left below it.
        if range.length == 0, range.location > line.location, range.location < ns.length, ns.character(at: range.location) == 10 { range.length = 1 }
        if range.location > line.location { piece.append(NSAttributedString(string: "\n", attributes: baseAttributes)) }
        var look = baseAttributes
        look[.paragraphStyle] = p
        look[.attachment] = attachment
        piece.append(NSAttributedString(string: "\u{FFFC}", attributes: look))
        look[.attachment] = nil
        piece.append(NSAttributedString(string: "\n", attributes: look))
        replaceWithUndo(range, with: piece)
        // Writing goes on below the picture.
        tv.selectedRange = NSRange(location: range.location + piece.length, length: 0)
        var typing = baseAttributes
        if let style, !style.isEqual(p) { typing[.paragraphStyle] = style }
        tv.typingAttributes = typing
        tv.invalidateIntrinsicContentSize()
        changed()
    }

    /// Changes the text so that ⌘Z takes it back.
    private func replaceWithUndo(_ range: NSRange, with text: NSAttributedString) {
        guard let tv = textView, NSMaxRange(range) <= tv.textStorage.length else { return }
        let before = tv.textStorage.attributedSubstring(from: range)
        newUndoStep()
        tv.textStorage.replaceCharacters(in: range, with: text)
        let now = NSRange(location: range.location, length: text.length)
        tv.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                controller.selectedPicture = nil
                controller.replaceWithUndo(now, with: before)
                controller.textView?.selectedRange = NSRange(location: now.location + before.length, length: 0)
                controller.textView?.invalidateIntrinsicContentSize()
                controller.changed()
            }
        }
    }

    // MARK: The picture that was clicked

    func location(of attachment: NSTextAttachment) -> Int? {
        guard let storage = textView?.textStorage, storage.length > 0 else { return nil }
        var found: Int?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { v, r, stop in
            if (v as? NSTextAttachment) === attachment { found = r.location; stop.pointee = true }
        }
        return found
    }

    /// Where a picture or a card stands in the text view.
    func frame(of attachment: NSTextAttachment) -> CGRect? {
        guard let tv = textView, let at = location(of: attachment),
              let start = tv.position(from: tv.beginningOfDocument, offset: at),
              let end = tv.position(from: start, offset: 1), let range = tv.textRange(from: start, to: end) else { return nil }
        var rect = tv.firstRect(for: range)
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width > 0 else { return nil }
        // The line can be a little higher than the picture, which stands at its bottom.
        if let picture = attachment as? MailImageAttachment {
            let size = picture.size(within: textRoom)
            let glyph = tv.layoutManager.glyphIndexForCharacter(at: at)
            let line = tv.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let spot = tv.layoutManager.location(forGlyphAt: glyph)
            rect = CGRect(x: line.minX + spot.x + tv.textContainerInset.left, y: line.minY + spot.y - size.height + tv.textContainerInset.top,
                          width: size.width, height: size.height)
        }
        return rect
    }

    /// The picture or card under a point of the text view.
    func attachment(at point: CGPoint) -> NSTextAttachment? {
        guard let tv = textView, let position = tv.closestPosition(to: point) else { return nil }
        let index = tv.offset(from: tv.beginningOfDocument, to: position)
        for i in [index, index - 1, index + 1] where i >= 0 && i < tv.textStorage.length {
            if let a = tv.textStorage.attribute(.attachment, at: i, effectiveRange: nil) as? NSTextAttachment,
               frame(of: a)?.contains(point) == true { return a }
        }
        return nil
    }

    /// A new width while a corner is dragged.
    func resize(_ picture: MailImageAttachment, to width: CGFloat) {
        guard let tv = textView, let at = location(of: picture) else { return }
        picture.width = max(40, min(width, textRoom)).rounded()
        let range = NSRange(location: at, length: 1)
        tv.layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        tv.layoutManager.invalidateDisplay(forCharacterRange: range)
        tv.invalidateIntrinsicContentSize()
        tv.setNeedsLayout()
    }

    /// The corner was let go: the size counts, and ⌘Z brings the old one back.
    func resized(_ picture: MailImageAttachment, from old: CGFloat?) {
        guard old != picture.width else { return }
        let now = picture.width
        newUndoStep()
        textView?.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                if let old { controller.resize(picture, to: old) } else { picture.width = nil; controller.resize(picture, to: picture.picture.size.width) }
                controller.resized(picture, from: now)
            }
        }
        changed()
    }

    func align(_ picture: NSTextAttachment, _ side: NSTextAlignment) {
        guard let tv = textView, let at = location(of: picture) else { return }
        let storage = tv.textStorage
        let range = (storage.string as NSString).paragraphRange(for: NSRange(location: at, length: 1))
        let p = ((storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle)
            ?? NSMutableParagraphStyle()
        p.alignment = side
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        text.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: text.length))
        let sel = tv.selectedRange
        replaceWithUndo(range, with: text)
        tv.selectedRange = sel
        tv.setNeedsLayout()
        changed()
    }

    func alignment(of picture: NSTextAttachment) -> NSTextAlignment {
        guard let tv = textView, let at = location(of: picture) else { return .natural }
        return (tv.textStorage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.alignment ?? .natural
    }

    /// Takes a picture or a card out of the text, with the line it stood on alone.
    func remove(_ attachment: NSTextAttachment) {
        guard let tv = textView, let at = location(of: attachment) else { return }
        selectedPicture = nil
        let ns = tv.textStorage.string as NSString
        let line = ns.paragraphRange(for: NSRange(location: at, length: 1))
        let alone = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) == "\u{FFFC}"
        let range = alone ? line : NSRange(location: at, length: 1)
        replaceWithUndo(range, with: NSAttributedString())
        tv.selectedRange = NSRange(location: min(range.location, tv.textStorage.length), length: 0)
        tv.typingAttributes = baseAttributes
        tv.invalidateIntrinsicContentSize()
        changed()
    }

    /// Writes a card's file where it can be shown and opened, and shows it.
    func open(_ file: NoteFileAttachment) {
        openedFile = write(file)
    }

    func write(_ file: NoteFileAttachment) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NoteFiles", isDirectory: true)
            .appendingPathComponent(filesFolder, isDirectory: true)
        let name = file.name.replacingOccurrences(of: "/", with: "-")
        let url = folder.appendingPathComponent(name.isEmpty || name.hasPrefix(".") ? "file" + name : name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try file.bytes.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            return url
        } catch { return nil }
    }

    /// The copies made for opening files; a locked note leaves none behind.
    func removeOpenedFiles() {
        openedFile = nil
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteFiles", isDirectory: true).appendingPathComponent(filesFolder, isDirectory: true))
    }

    /// New text for the whole page (from the AI, a translation). Pictures and files stay, below it.
    func setTextKeepingAttachments(_ text: String) {
        var kept: [NSTextAttachment] = []
        if let s = textView?.textStorage, s.length > 0 {
            s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, _, _ in
                if let a = v as? NSTextAttachment { kept.append(a) }
            }
        }
        setText(text)
        guard let tv = textView else { return }
        for a in kept { insert(a, at: tv.textStorage.length) }
    }
}

// MARK: - The frame around a clicked picture

/// Corners to drag (the proportions stay) and the buttons left, centre, right and delete.
final class PictureFrameView: UIView, UIGestureRecognizerDelegate {
    private weak var controller: RichTextController?
    let picture: MailImageAttachment
    private var corners: [UIView] = []
    private let bar = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private var sideButtons: [(NSTextAlignment, UIButton)] = []
    private var startWidth: CGFloat = 0
    private var oldWidth: CGFloat?
    private static let grip: CGFloat = 34

    init(_ picture: MailImageAttachment, controller: RichTextController, accent: UIColor) {
        self.picture = picture
        self.controller = controller
        super.init(frame: .zero)
        tintColor = accent
        layer.borderWidth = 2
        layer.borderColor = accent.cgColor
        for i in 0..<4 {
            let corner = UIView(frame: CGRect(x: 0, y: 0, width: Self.grip, height: Self.grip))
            let dot = UIView(frame: CGRect(x: 10, y: 10, width: 14, height: 14))
            dot.backgroundColor = accent
            dot.layer.cornerRadius = 7
            dot.layer.borderWidth = 2
            dot.layer.borderColor = UIColor.white.cgColor
            dot.isUserInteractionEnabled = false
            corner.addSubview(dot)
            corner.tag = i
            let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            pan.delegate = self
            corner.addGestureRecognizer(pan)
            corner.isAccessibilityElement = true
            corner.accessibilityLabel = String(app: "Resize picture")
            corner.accessibilityTraits = .adjustable
            addSubview(corner)
            corners.append(corner)
        }
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.semanticContentAttribute = .forceLeftToRight
        for (side, symbol, label) in [(NSTextAlignment.left, "text.alignleft", "Left"), (.center, "text.aligncenter", "Center"),
                                      (.right, "text.alignright", "Right")] as [(NSTextAlignment, String, String.LocalizationValue)] {
            let b = button(symbol, String(app: label)) { [weak self] in
                guard let self, let controller = self.controller else { return }
                controller.align(self.picture, side)
                self.place()
            }
            sideButtons.append((side, b))
            stack.addArrangedSubview(b)
        }
        let trash = button("trash", String(app: "Delete")) { [weak self] in
            guard let self else { return }
            self.controller?.remove(self.picture)
        }
        trash.tintColor = .systemRed
        stack.addArrangedSubview(trash)
        stack.frame = CGRect(x: 4, y: 2, width: 160, height: 34)
        stack.distribution = .fillEqually
        bar.contentView.addSubview(stack)
        bar.frame.size = CGSize(width: 168, height: 38)
        bar.layer.cornerRadius = 10
        bar.clipsToBounds = true
        addSubview(bar)
    }

    required init?(coder: NSCoder) { nil }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)), for: .normal)
        b.accessibilityLabel = label
        b.toolTip = label
        b.layer.cornerRadius = 7
        return b
    }

    /// Puts the frame where the picture is now; false when the picture is gone.
    @discardableResult
    func place() -> Bool {
        guard let controller, let rect = controller.frame(of: picture), let page = superview else { return false }
        if frame != rect { frame = rect }
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: rect.width, y: 0), CGPoint(x: 0, y: rect.height), CGPoint(x: rect.width, y: rect.height)]
        for (corner, point) in zip(corners, points) { corner.center = point }
        // The buttons stand above the picture; at the top of the page below it. They never leave the page.
        let above = rect.minY > 50
        var x = rect.width / 2 - bar.bounds.width / 2
        x = min(max(x, 4 - rect.minX), page.bounds.width - rect.minX - bar.bounds.width - 4)
        bar.frame.origin = CGPoint(x: x, y: above ? -50 : rect.height + 12)
        let side = controller.alignment(of: picture)
        for (s, b) in sideButtons { b.backgroundColor = s == side ? tintColor.withAlphaComponent(0.2) : .clear }
        return true
    }

    /// The corners and buttons reach over the edge of the picture; the picture itself lets clicks through.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        (corners + [bar]).contains { $0.frame.contains(point) }
    }

    /// Dragging a corner neither scrolls the page nor selects text.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        guard let controller, let corner = g.view else { return }
        switch g.state {
        case .began:
            oldWidth = picture.width
            startWidth = bounds.width
        case .changed:
            let left = corner.tag % 2 == 0
            let moved = g.translation(in: window).x * (left ? -1 : 1)
            // A centred picture grows to both sides.
            controller.resize(picture, to: startWidth + moved * (controller.alignment(of: picture) == .center ? 2 : 1))
            place()
        case .ended, .cancelled, .failed:
            controller.resized(picture, from: oldWidth)
            place()
        default: break
        }
    }
}
