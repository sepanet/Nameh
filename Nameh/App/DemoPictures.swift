#if NAMEH_DEMO
import SwiftUI
import UIKit

/// The scripted run: pictures and files in a note, its own window, the sheet of a template and the assistant's buttons.
extension DemoRun {
    @MainActor private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }

    @MainActor private static func editor(in list: [UIWindow]) -> NoteTextView? {
        func find(_ view: UIView) -> NoteTextView? {
            if let v = view as? NoteTextView { return v }
            for sub in view.subviews { if let v = find(sub) { return v } }
            return nil
        }
        return list.lazy.compactMap(find).first
    }

    /// 1200 × 800 with a mark in each corner, so a picture that is cut or turned is seen.
    static func samplePicture(_ color: UIColor = .systemTeal, size: CGSize = CGSize(width: 1200, height: 800)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { c in
            color.setFill(); c.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            for x in [0, size.width - 90] { for y in [0, size.height - 90] { c.fill(CGRect(x: x, y: y, width: 90, height: 90)) } }
        }
    }

    static func samplePDF() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { c in
            c.beginPage()
            ("Plan" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40)])
        }
    }

    @MainActor static func walkPictures(_ prefix: String) async {
        let settings = SettingsStore.shared
        let language = settings.data.appLanguage
        if Platform.isMac, language != .fa { settings.data.appLanguage = .fa; try? await Task.sleep(for: .seconds(2)) }
        CommandCenter.shared.send(.goNotes)
        try? await Task.sleep(for: .seconds(1.5))
        NotificationCenter.default.post(name: openNote, object: nil, userInfo: ["row": 0])
        try? await Task.sleep(for: .seconds(2))
        guard let tv = editor(in: windows), let c = tv.controller, let window = tv.window else { print("DEMO pictures: NO NOTE OPEN"); return }
        let old = tv.attributedText
        let first = "این بند بالای عکس است و عکس باید درست زیر همین بند بیاید."
        tv.becomeFirstResponder()
        c.setText(first + "\nبند دوم، زیر عکس.\nA third line in English.")
        func frame(_ a: NSTextAttachment) -> String {
            guard let r = c.frame(of: a) else { return "nowhere" }
            return "\(Int(r.width))x\(Int(r.height)) at \(Int(r.minX)),\(Int(r.minY)) of \(Int(tv.bounds.width))"
        }
        func pictures(_ s: NSAttributedString) -> String {
            var list: [String] = []
            s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, r, _ in
                let p = s.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
                switch v {
                case let m as MailImageAttachment: list.append("picture w\(Int(m.width ?? 0)) side \(p?.alignment.rawValue ?? -1) line \(p?.lineHeightMultiple ?? -1) @\(r.location)")
                case let f as NoteFileAttachment: list.append("file \(f.name) \(f.bytes.count) @\(r.location)")
                case let a as NSTextAttachment: list.append("PLAIN \(a.fileWrapper?.preferredFilename ?? "no name")")
                default: break
                }
            }
            return list.isEmpty ? "none" : list.joined(separator: " | ")
        }
        // Read as a drop from another app is read, and put where it was dropped: after the first paragraph.
        try? FileManager.default.createDirectory(atPath: "/tmp/namehdrop", withIntermediateDirectories: true)
        let picture = URL(fileURLWithPath: "/tmp/namehdrop/picture.png"), plan = URL(fileURLWithPath: "/tmp/namehdrop/Plan.pdf")
        try? samplePicture(.systemOrange, size: CGSize(width: 900, height: 600)).write(to: picture)
        try? samplePDF().write(to: plan)
        c.insert([.init(name: "beach.png", mimeType: "image/png", data: samplePicture())], at: (first as NSString).length + 1)
        c.insert([.init(name: "برنامهٔ سفر.pdf", mimeType: "application/pdf", data: samplePDF())], at: tv.textStorage.length)
        try? await Task.sleep(for: .seconds(1))
        print("DEMO pictures put in: \(pictures(tv.attributedText))")
        var attachment: MailImageAttachment?, card: NoteFileAttachment?
        func look() {
            tv.textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: tv.textStorage.length)) { v, _, _ in
                if attachment == nil { attachment = v as? MailImageAttachment }
                if card == nil { card = v as? NoteFileAttachment }
            }
        }
        look()
        guard let a = attachment, let f = card else { print("DEMO pictures: MISSING"); return }
        print("DEMO picture stands \(frame(a)), card \(frame(f))")
        // Each step of the run is one step for undo, as separate clicks are.
        func single(_ work: () -> Void) {
            tv.undoManager?.groupsByEvent = false
            tv.undoManager?.beginUndoGrouping(); work(); tv.undoManager?.endUndoGrouping()
            tv.undoManager?.groupsByEvent = true
        }
        tv.undoManager?.removeAllActions()
        single { c.resize(a, to: 300); c.resized(a, from: 700) }
        single { c.align(a, .center) }
        if !Platform.isMac { c.selectedPicture = a }
        try? await Task.sleep(for: .seconds(1))
        print("DEMO picture smaller and centred: \(frame(a)), found under its middle: \(c.frame(of: a).map { c.attachment(at: CGPoint(x: $0.midX, y: $0.midY)) === a } ?? false)")
        if !Platform.isMac { await step(prefix + "a-picture", wait: 0.5) }
        if Platform.isMac, let r = c.frame(of: a) {
            // With the mouse: the corner on the lower right is pulled out by 60 points, a click on the first line takes the frame off.
            func at(_ p: CGPoint) -> String { onScreen(tv.convert(p, to: nil), window) }
            let corner = CGPoint(x: r.maxX, y: r.maxY)
            // The first click of the run only brings the app forward.
            await hands("c:\(onScreen(CGPoint(x: window.bounds.midX, y: 20), window))")
            try? await Task.sleep(for: .seconds(1))
            for n in 1...2 where c.selectedPicture !== a {
                await hands("c:\(at(CGPoint(x: r.midX, y: r.midY)))")
                try? await Task.sleep(for: .seconds(1))
                print("DEMO clicked picture has its frame, click \(n): \(c.selectedPicture === a), cursor \(tv.selectedRange), app in front \(UIApplication.shared.applicationState == .active)")
            }
            await hands("dd:\(at(corner)) dm:\(at(CGPoint(x: corner.x + 20, y: corner.y + 10))) dm:\(at(CGPoint(x: corner.x + 40, y: corner.y + 20))) dm:\(at(CGPoint(x: corner.x + 60, y: corner.y + 30))) du:\(at(CGPoint(x: corner.x + 60, y: corner.y + 30)))")
            try? await Task.sleep(for: .seconds(1))
            print("DEMO corner pulled with the mouse: \(frame(a)), width \(Int(a.width ?? 0))")
            await step(prefix + "b-pulled", wait: 0.3)
            tv.undoManager?.undo()
            print("DEMO undone: width \(Int(a.width ?? 0))")
            await hands("c:\(at(CGPoint(x: tv.bounds.width - 80, y: 22)))")
            try? await Task.sleep(for: .seconds(1))
            print("DEMO click on the text takes the frame off: \(c.selectedPicture == nil)")
            // A real drag from a Finder window, dropped at the start of the text.
            await hands("finder")
            try? await Task.sleep(for: .seconds(1))
            for (name, x) in [("picture", 1500), ("pdf", 1660)] {
                // In the middle of the first line, nearer to its end: the picture goes below that line.
                let end = CGPoint(x: tv.bounds.width - 300, y: 24)
                let to = tv.convert(end, to: nil)
                await hands("dd:\(x),218 dm:\(x - 20),240 dm:\(x - 60),260 dm:\(onScreen(CGPoint(x: to.x - 60, y: to.y + 60), window)) dm:\(onScreen(CGPoint(x: to.x - 10, y: to.y + 6), window)) dm:\(onScreen(to, window)) w:600 du:\(onScreen(to, window))")
                try? await Task.sleep(for: .seconds(2.5))
                print("DEMO dragged \(name) from the Finder: \(pictures(tv.attributedText))")
                await step(prefix + "c-dropped-" + name, wait: 0.3)
            }
        }
        // Saved and read again.
        if let data = c.rtfd, let back = RichTextController.attributed(fromRTFD: data) {
            print("DEMO saved \(data.count) bytes")
            c.setAttributed(back)
            print("DEMO read again: \(pictures(tv.attributedText))")
            attachment = nil; card = nil
            look()
        }
        try? await Task.sleep(for: .seconds(1))
        if let card { c.open(card); print("DEMO card opens: \(c.openedFile?.lastPathComponent ?? "NOTHING")") }
        await step(prefix + "d-file-open", wait: 2)
        c.openedFile = nil
        try? await Task.sleep(for: .seconds(1.5))
        if let attachment {
            c.remove(attachment)
            let gone = pictures(tv.attributedText)
            tv.undoManager?.undo()
            print("DEMO removed: \(gone); back with undo: \(pictures(tv.attributedText))")
        }
        await step(prefix + "e-read-again", wait: 0.5)
        if Platform.isMac {
            for kind in ["pictures", "files"] {
                NotificationCenter.default.post(name: askFiles, object: kind)
                await step(prefix + "f-panel-" + kind, wait: 2)
                // The panel's own Cancel button (the panel is always this size on the runner).
                await hands("c:500,640 w:300 kp:esc")
                try? await Task.sleep(for: .seconds(1.5))
                print("DEMO panel \(kind): \(window.rootViewController?.presentedViewController == nil ? "closed" : "STILL OPEN")")
            }
            await hands("c:\(onScreen(CGPoint(x: window.bounds.midX, y: 20), window))")
            await templateSheet(prefix, window: window)
            await noteWindow(prefix, window: window)
        }
        if let old, let now = editor(in: windows), let c = now.controller {
            c.setAttributed(old)
            c.markLoaded()
        }
        settings.data.appLanguage = language
        try? await Task.sleep(for: .seconds(1.5))
    }

    /// As the user does it: right-click on a template, Edit, then the Cancel button, all with the mouse.
    @MainActor private static func templateSheet(_ prefix: String, window: UIWindow) async {
        guard let tv = editor(in: [window]) else { print("DEMO sheet: no note"); return }
        tv.becomeFirstResponder()
        try? await Task.sleep(for: .seconds(1))
        let chip = CGPoint(x: window.bounds.width - 127, y: window.bounds.height - 69)
        for button in ["cancel", "save"] {
            await hands("rc:\(onScreen(chip, window)) w:900 kp:arrow-down w:300 kp:return")
            await step(prefix + "g-sheet-" + button, wait: 1.5)
            guard let sheet = window.rootViewController?.presentedViewController else { print("DEMO sheet: did not open for \(button)"); continue }
            func bar(_ v: UIView) -> UINavigationBar? {
                if let b = v as? UINavigationBar { return b }
                return v.subviews.lazy.compactMap(bar).first
            }
            guard let b = bar(sheet.view) else { print("DEMO sheet: no bar"); continue }
            let rtl = sheet.traitCollection.layoutDirection == .rightToLeft
            let place = b.convert(b.bounds, to: nil)
            let right = (button == "cancel") == rtl
            print("DEMO sheet runs \(rtl ? "right to left" : "LEFT TO RIGHT"), \(button) at the \(right ? "right" : "left")")
            var point = CGPoint(x: right ? place.maxX - 40 : place.minX + 40, y: place.midY)
            if let own = b.window, own !== window {
                // The sheet is a window of its own, in the middle of the window it belongs to.
                point.x += window.bounds.midX - own.bounds.midX
                point.y += window.bounds.midY - own.bounds.midY
                print("DEMO sheet window \(type(of: own)) \(own.bounds.size), direction \(own.traitCollection.layoutDirection.rawValue), scene \(own.windowScene?.traitCollection.layoutDirection.rawValue ?? -9), same scene \(own.windowScene === window.windowScene)")
            }
            await hands("c:\(onScreen(point, window))")
            try? await Task.sleep(for: .seconds(2))
            print("DEMO sheet after \(button): \(window.rootViewController?.presentedViewController == nil ? "gone" : "STILL ON SCREEN"), note \(editor(in: [window]) != nil ? "open" : "LEFT"), writing \(tv.isFirstResponder)")
            await step(prefix + "g-sheet-after-" + button, wait: 0.3)
        }
    }

    /// Double click on a note in the list; then the same note in both windows.
    @MainActor private static func noteWindow(_ prefix: String, window: UIWindow) async {
        editor(in: [window])?.controller?.markLoaded()
        NotificationCenter.default.post(name: openNote, object: nil, userInfo: ["row": -1])
        try? await Task.sleep(for: .seconds(1.5))
        var cells: [UICollectionViewCell] = []
        func walk(_ v: UIView) {
            if let cell = v as? UICollectionViewCell, cell.window != nil { cells.append(cell) }
            v.subviews.forEach(walk)
        }
        walk(window)
        cells.sort { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }
        for c in cells.prefix(3) { print("DEMO row \(c.convert(c.bounds, to: nil))") }
        guard cells.count > 1 else { print("DEMO note window: no rows"); return }
        let row = cells[1].convert(cells[1].bounds, to: nil)
        // The Finder was in front: the first click only brings the app forward.
        await hands("c:\(onScreen(CGPoint(x: window.bounds.midX, y: 20), window)) w:800 dc:\(onScreen(CGPoint(x: row.midX, y: row.midY), window))")
        try? await Task.sleep(for: .seconds(3))
        guard let scene = noteScene else { print("DEMO note window: DID NOT OPEN"); await step(prefix + "h-window", wait: 0.5); return }
        print("DEMO note window: open, \"\(scene.title ?? "")\"")
        scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 1100, y: 60, width: 720, height: 760)))
        await step(prefix + "h-window", wait: 1.5)
        NotificationCenter.default.post(name: openNote, object: nil, userInfo: ["row": 0])
        try? await Task.sleep(for: .seconds(2))
        guard let mine = editor(in: [window]), let other = editor(in: scene.windows) else { print("DEMO note window: not both open"); return }
        other.becomeFirstResponder()
        other.selectedRange = NSRange(location: 0, length: 0)
        other.insertText("نوشته در پنجره. ")
        try? await Task.sleep(for: .seconds(2.5))
        print("DEMO written in the window shows in the main window: \(mine.text.hasPrefix("نوشته در پنجره."))")
        mine.becomeFirstResponder()
        mine.selectedRange = NSRange(location: 0, length: 0)
        mine.insertText("و اینجا. ")
        try? await Task.sleep(for: .seconds(2.5))
        print("DEMO written in the main window shows in the window: \(other.text.hasPrefix("و اینجا."))")
        await step(prefix + "i-both", wait: 0.3)
        UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil, errorHandler: nil)
        try? await Task.sleep(for: .seconds(1.5))
    }

    @MainActor static func walkAssistant(_ prefix: String) async {
        CommandCenter.shared.send(.goAssistant)
        try? await Task.sleep(for: .seconds(1.5))
        NotificationCenter.default.post(name: fillChat, object: "fill")
        await step(prefix + "j-assistant", wait: 1)
        NotificationCenter.default.post(name: fillChat, object: nil)
    }
}
#endif
