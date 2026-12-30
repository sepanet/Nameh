import SwiftUI
import SwiftData
import UIKit

/// A scripted run of the Mac app for the "Mac UI check" workflow: sample data, then a walk through the screens
/// with a screenshot of each step. Only builds made with the NAMEH_DEMO flag have it; TestFlight and the
/// App Store builds never do, so `isOn` is a constant false there and every demo branch is left out.
enum DemoRun {
    /// A line for the log of the scripted run; nothing in the app itself.
    static func note(_ text: @autoclosure () -> String) {
        #if NAMEH_DEMO
        print("DEMO \(text())")
        #endif
    }
    #if NAMEH_DEMO
    static let isOn = ProcessInfo.processInfo.arguments.contains("-NamehDemo")
    /// First launch: sample data and a first sync from the sample mail server, then the app quits.
    /// The second launch reads it all from the store, like a real start of the app.
    static let preparing = ProcessInfo.processInfo.arguments.contains("-NamehDemoPrepare")
    /// iPhone simulator: a short walk through the first start and the tour instead of the Mac walk.
    static let phone = ProcessInfo.processInfo.arguments.contains("-NamehDemoPhone")
    /// Prepare step: also a full inbox, for the speed measurement.
    static let many = ProcessInfo.processInfo.arguments.contains("-NamehDemoMany")
    /// iPhone simulator: only the change of language while the app runs.
    static let languageOnly = ProcessInfo.processInfo.arguments.contains("-NamehDemoLanguage")
    /// With `languageOnly`: many changes in a row, each together with another change on the screen.
    static let languageStress = ProcessInfo.processInfo.arguments.contains("-NamehDemoStress")
    /// With `languageOnly`, instead of it: opens e-mails and takes two pictures of each, to see whether the text is there.
    static let paintOnly = ProcessInfo.processInfo.arguments.contains("-NamehDemoPaint")
    /// With `languageOnly`: the language changes in the middle of the tour, as in the whole walk.
    static let languageInTour = ProcessInfo.processInfo.arguments.contains("-NamehDemoTour")
    /// Mac: only the notes with their pictures, files and windows (and the assistant's buttons).
    static let notesOnly = ProcessInfo.processInfo.arguments.contains("-NamehDemoNotes")
    #else
    static let isOn = false
    static let preparing = false
    static let phone = false
    static let many = false
    static let languageOnly = false
    static let notesOnly = false
    #endif

    /// The walk runs once, even if the root view starts its task again.
    @MainActor static var started = false
    /// Selects the first e-mail of the list, as a click on it would.
    static let selectFirst = Notification.Name("nameh.demo.selectFirst")
    /// Selects the second e-mail of the list.
    static let selectSecond = Notification.Name("nameh.demo.selectSecond")
    /// Opens the "Details" of the open e-mail.
    static let expandDetails = Notification.Name("nameh.demo.expandDetails")
    /// Opens the selected e-mail in a window of its own, as a double click would.
    static let openWindow = Notification.Name("nameh.demo.openWindow")
    /// Scrolls the e-mail list down.
    static let scrollList = Notification.Name("nameh.demo.scrollList")
    /// Picks e-mails as holding an avatar would: the first two, or all with userInfo["all"] = true.
    static let selectSome = Notification.Name("nameh.demo.selectSome")
    /// Shows one sender's e-mails, as "Messages from …" in an e-mail's menu does (userInfo["address"]).
    static let senderSearch = Notification.Name("nameh.demo.senderSearch")
    /// Opens (or, with userInfo["show"] = false, closes) the technical details (</>) of the e-mail in the window
    /// whose scope is the notification's object ("main" when there is none).
    static let showTechnical = Notification.Name("nameh.demo.showTechnical")
    /// Opens the e-mail in userInfo["row"] (counted from the top of the list) or with userInfo["uid"]; without either
    /// the open e-mail closes.
    static let openRow = Notification.Name("nameh.demo.openRow")
    /// Opens the sheet that changes the template in the notification's object; without one it closes.
    static let editTemplate = Notification.Name("nameh.demo.editTemplate")
    /// Opens the note in userInfo["row"] of the notes list, as a tap on it does.
    static let openNote = Notification.Name("nameh.demo.openNote")
    /// Asks for a file as the picture ("pictures") and paperclip ("files") buttons of a note do.
    static let askFiles = Notification.Name("nameh.demo.askFiles")
    /// Puts a sample question and answer into the assistant.
    static let fillChat = Notification.Name("nameh.demo.fillChat")
    /// The note's own window.
    nonisolated(unsafe) static weak var noteScene: UIWindowScene?
    /// When the page of an open e-mail last reported its height (it is on screen then).
    @MainActor static var pageShown: CFTimeInterval = 0
    /// An e-mail was opened from the list.
    @MainActor static var selected = false
    /// Switches "Point in time" in the new-entry sheet (userInfo["on"]); without it the sheet closes.
    static let pointInTime = Notification.Name("nameh.demo.pointInTime")
    /// Types userInfo["text"] into the search over everything in the band at the top of the Mac window.
    static let searchText = Notification.Name("nameh.demo.searchText")
}

#if NAMEH_DEMO
extension DemoRun {
    static let folder = URL(fileURLWithPath: "/tmp/namehdemo", isDirectory: true)
    static let accountID = UUID(uuidString: "6D3C1F00-0000-4000-8000-00000000DE70")!

    /// Fills the store with an account, e-mails, tasks, notes and report entries. Runs in a context of its own,
    /// so the screens later read everything from the store, as they do with real mail.
    static func seed(_ container: ModelContainer) {
        let context = ModelContext(container)
        try? context.delete(model: MailComment.self)
        try? context.delete(model: MailMessage.self)
        try? context.delete(model: MailAccount.self)
        try? context.delete(model: TaskItem.self)
        try? context.delete(model: Note.self)
        try? context.delete(model: JournalEntry.self)
        try? context.save()

        context.insert(MailAccount(id: accountID, displayName: "Demo", email: "me@example.com", kind: .imap,
                                   incomingHost: host, incomingPort: 993, outgoingHost: host, outgoingPort: 465))
        for (i, title) in ["Send the report draft", "Book flights for the conference", "Call the bank", "Prepare slides"].enumerated() {
            let t = TaskItem(title: title, notes: "", dueDate: Date.now.addingTimeInterval(Double(i) * 86_400))
            t.heat = Double(3 - i) / 3
            context.insert(t)
        }
        context.insert(Note(title: "Ideas for the newsletter", plainText: "A short list of ideas for next month."))
        context.insert(Note(title: "Packing list", plainText: "Passport, charger, umbrella."))
        // Long notes in Persian, one with an invisible character that forces left to right.
        context.insert(Note(title: "فهرست کارهای خانه", plainText: longPersian))
        context.insert(Note(title: "یادداشت سفر", plainText: "\u{202D}چمدان را شب قبل ببندیم و بلیت‌ها را چاپ کنیم. " + longPersian))
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(JournalEntry(start: day.addingTimeInterval(9 * 3600), end: day.addingTimeInterval(10.5 * 3600), title: "Planning meeting"))
        context.insert(JournalEntry(start: day.addingTimeInterval(11 * 3600), end: day.addingTimeInterval(12 * 3600), title: "E-mails"))
        if many { DemoSamples.fill(context) }
        try? context.save()
    }

    static let longPersian = (1...160).map { "\($0). وقتی وارد خانه می‌شویم چراغ‌ها را روشن کنیم و گلدان‌های کنار پنجره را آب بدهیم." }
        .joined(separator: "\n")

    /// Opens a note, goes back with the navigation bar's own back action, and opens another one.
    @MainActor static func walkNotes(_ prefix: String) async {
        func open(_ row: Int) { NotificationCenter.default.post(name: openNote, object: nil, userInfo: ["row": row]) }
        CommandCenter.shared.send(.goNotes)
        await step(prefix + "a-notes", wait: 2)
        for (round, row) in [0, 1, 0].enumerated() {
            open(row)
            try? await Task.sleep(for: .seconds(1.5))
            let shown = navigationDepth()
            if round == 1 { await step(prefix + "b-note-open", wait: 0.5) }
            goBack()
            try? await Task.sleep(for: .seconds(1.5))
            print("DEMO notes round \(round + 1): \(shown > 1 ? "opened" : "DID NOT OPEN"), back: \(navigationDepth() == 1 ? "ok" : "STILL OPEN")")
        }
        await step(prefix + "c-notes-after", wait: 0.5)
    }

    /// Writes in a note: pastes text that brings a look of its own, uses the templates, and prints what became of it.
    @MainActor static func walkWriting(_ prefix: String) async {
        let settings = SettingsStore.shared
        CommandCenter.shared.send(.goNotes)
        try? await Task.sleep(for: .seconds(1.5))
        NotificationCenter.default.post(name: openNote, object: nil, userInfo: ["row": 0])
        try? await Task.sleep(for: .seconds(2))
        func find(_ view: UIView) -> NoteTextView? {
            if let v = view as? NoteTextView { return v }
            for sub in view.subviews { if let v = find(sub) { return v } }
            return nil
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let tv = windows.lazy.compactMap(find).first, let editor = tv.controller else { print("DEMO writing: NO NOTE OPEN"); return }
        tv.becomeFirstResponder()
        let old = tv.attributedText
        tv.attributedText = NSAttributedString(string: "")
        editor.changed()
        func look(_ at: Int, _ s: NSAttributedString? = nil) -> String {
            let text = s ?? tv.attributedText ?? NSAttributedString()
            guard at < text.length else { return "nothing at \(at)" }
            let a = text.attributes(at: at, effectiveRange: nil)
            let font = a[.font] as? UIFont
            let p = a[.paragraphStyle] as? NSParagraphStyle
            let color = a[.foregroundColor] as? UIColor
            return "\(font?.fontName ?? "-") \(font?.pointSize ?? 0), colour \(color == .label ? "default" : color.map { Color(uiColor: $0).hexString } ?? "none"), "
                + "back \((a[.backgroundColor] as? UIColor).map { Color(uiColor: $0).hexString } ?? "none"), lines \(p?.lineHeightMultiple ?? -1), "
                + "side \(p?.alignment.rawValue ?? -1), direction \(p?.baseWritingDirection.rawValue ?? -9)"
        }
        // As a browser puts it there: black letters on white, in another font.
        let persian = "یادداشت جلسه", latin = "A second line in English, see https://example.com"
        let body = "متن این بند از یک صفحهٔ وب آمده است و رنگ و قلم آن صفحه را با خود داشت."
        let source = NSAttributedString(string: [persian, body, latin].joined(separator: "\n"),
                                        attributes: [.font: UIFont(name: "Courier", size: 9) ?? .systemFont(ofSize: 9),
                                                     .foregroundColor: UIColor.black, .backgroundColor: UIColor.white])
        let rtf = try? source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        UIPasteboard.general.items = [["public.rtf": rtf ?? Data(), "public.utf8-plain-text": source.string]]
        tv.paste(nil)
        try? await Task.sleep(for: .seconds(1))
        print("DEMO paste, \(tv.attributedText.length) of \(source.length) letters")
        print("DEMO paste first: \(look(2))")
        print("DEMO paste last: \(look(tv.attributedText.length - 45))")
        // The templates on two paragraphs, then Return and a word after the title.
        let templates = settings.data.noteTemplates
        tv.selectedRange = NSRange(location: 2, length: 0)
        if let title = templates.first(where: { $0.builtIn == .title }) { editor.apply(title) }
        print("DEMO template title: \(look(2)), shown as chosen: \(editor.currentTemplate == templates.first { $0.builtIn == .title }?.id)")
        tv.undoManager?.undo()
        print("DEMO template after undo: \(look(2))")
        tv.undoManager?.redo()
        print("DEMO template after redo: \(look(2))")
        tv.selectedRange = NSRange(location: (persian as NSString).length, length: 0)
        editor.updateState()
        if let delegate = tv.delegate, delegate.textView?(tv, shouldChangeTextIn: tv.selectedRange, replacementText: "\n") == true {
            tv.insertText("\n")
        }
        tv.insertText("سطر تازه")
        print("DEMO after the title: \(look((persian as NSString).length + 3))")
        tv.selectedRange = NSRange(location: (tv.text as NSString).range(of: body).location + 3, length: 0)
        if let quote = templates.first(where: { $0.builtIn == .quote }) { editor.apply(quote) }
        let quoteAt = tv.selectedRange.location
        print("DEMO template quote: \(look(quoteAt))")
        // Saved and read again: line spacing, colour and size have to survive.
        if let data = editor.rtfd, let back = RichTextController.attributed(fromRTFD: data) {
            print("DEMO read from file quote: \(look(quoteAt, back))")
            print("DEMO read from file text: \(look((persian as NSString).length + 3, back))")
            editor.setAttributed(back)
            tv.selectedRange = NSRange(location: quoteAt, length: 0)
            editor.updateState()
            print("DEMO loaded again quote: \(look(quoteAt)), shown as chosen: \(editor.currentTemplate == templates.first { $0.builtIn == .quote }?.id)")
            print("DEMO loaded again text: \(look((persian as NSString).length + 3))")
        }
        // Old notes: black text on white that was saved with its colours.
        let ink = NSMutableAttributedString(attributedString: tv.attributedText)
        ink.append(NSAttributedString(string: "\nOld black text", attributes: [.font: UIFont.systemFont(ofSize: 17), .foregroundColor: UIColor(white: 0.2, alpha: 1), .backgroundColor: UIColor.white]))
        editor.setAttributed(ink)
        print("DEMO old black text: \(look(ink.length - 3))")
        tv.selectedRange = NSRange(location: quoteAt, length: 0)
        editor.updateState()
        // The separate buttons for direction and side.
        editor.pressDirection(.leftToRight)
        print("DEMO left to right: \(look(quoteAt))")
        editor.pressDirection(.leftToRight)
        print("DEMO automatic again: \(look(quoteAt))")
        editor.pressAlignment(.center)
        await step(prefix + "a-writing", wait: 1.5)
        windows.forEach { $0.overrideUserInterfaceStyle = .dark }
        await step(prefix + "b-writing-dark", wait: 1.5)
        windows.forEach { $0.overrideUserInterfaceStyle = .unspecified }
        NotificationCenter.default.post(name: editTemplate, object: templates.first { $0.builtIn == .quote })
        await step(prefix + "c-template", wait: 2)
        NotificationCenter.default.post(name: editTemplate, object: nil)
        try? await Task.sleep(for: .seconds(1.5))
        if let old { editor.setAttributed(old) }
        editor.markLoaded()
        goBack()
        try? await Task.sleep(for: .seconds(1))
    }

    /// Where the scroll bars of the lists stand (Mac).
    @MainActor static func printScrollBars(_ name: String) {
        func walk(_ v: UIView) {
            if let list = v as? UICollectionView, list.window != nil, list.contentSize.height > list.bounds.height {
                list.flashScrollIndicators()
                let place = list.convert(list.bounds, to: nil)
                let bars = list.subviews.filter { String(describing: type(of: $0)).contains("Scroller") || String(describing: type(of: $0)).contains("ScrollIndicator") }
                    .map { Int($0.convert($0.bounds, to: nil).minX - place.minX) }
                print("DEMO scroll bar \(name): list \(Int(place.width)) wide, bar \(bars) from its left")
            }
            v.subviews.forEach(walk)
        }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).forEach(walk)
    }

    /// The list of all inboxes, of one account and "Recent e-mails" in turn, as a double tap on Mail shows them;
    /// then the first e-mail with its Unsubscribe link and the message about the reading style.
    @MainActor static func walkInboxes(_ prefix: String, mail: MailStore) async {
        CommandCenter.shared.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        // A second account, so there is more than one inbox to go through.
        mail.addDemoAccount(MailAccount(id: UUID(), displayName: "Work", email: "work@example.com", kind: .imap,
                                        incomingHost: host, incomingPort: 993, outgoingHost: host, outgoingPort: 465))
        await mail.refreshAll()
        print("DEMO inbox stops: \(mail.inboxStops().count)")
        for part in ["a", "b", "c", "d"] {
            await step("\(prefix)\(part)-inbox", wait: 1.5)
            print("DEMO inbox \(part): \(String(describing: mail.selection))")
            MailStore.nextInbox()
        }
        pageShown = 0
        let asked = CACurrentMediaTime()
        NotificationCenter.default.post(name: selectFirst, object: nil)
        for _ in 0..<80 where pageShown == 0 { try? await Task.sleep(for: .milliseconds(100)) }
        print("DEMO reader: text after \(pageShown == 0 ? "MORE THAN 8 s" : "\(Int((pageShown - asked) * 1000)) ms")")
        await step(prefix + "e-reader", wait: 1)
        CommandCenter.shared.send(.action(.readingStyle), scope: "main")
        await step(prefix + "f-reading-style", wait: 0.4)
        for _ in 1..<ReadingStyle.allCases.count {
            CommandCenter.shared.send(.action(.readingStyle), scope: "main")
            try? await Task.sleep(for: .milliseconds(200))
        }
        NotificationCenter.default.post(name: openRow, object: nil)
        try? await Task.sleep(for: .seconds(1))
    }

    /// Changes the language while every tab is open, then looks whether the old screens are gone and a sheet still opens.
    @MainActor static func runLanguage(mail: MailStore) async {
        guard !started else { return }
        started = true
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await mail.refreshAll()
        let settings = SettingsStore.shared
        for command in [AppCommand.goMail, .goCalendar, .goTasks, .goReports, .goSettings] {
            CommandCenter.shared.send(command)
            try? await Task.sleep(for: .seconds(1.2))
        }
        if paintOnly {
            await openAndLook(mail: mail)
        } else if languageStress {
            await stressLanguage()
        } else if languageInTour {
            await walkReportEntry("tour-0")
            let onboarding = Onboarding.shared
            onboarding.demoPhase = .tour
            for index in [0, 1, 5, 6, 7, 9] {
                onboarding.tourStep = index
                await step("tour-1-step\(index)", wait: 1.5)
            }
            settings.data.appLanguage = .fa
            onboarding.tourStep = 1
            await step("tour-2-fa-mail")
            onboarding.tourStep = 6
            await step("tour-3-fa-assistant")
            onboarding.tourStep = nil
            onboarding.demoPhase = .terms
            await step("tour-4-fa-terms", wait: 1.5)
            settings.data.appLanguage = .system
            onboarding.demoPhase = nil
            await step("tour-5-after", wait: 1.5)
            CommandCenter.shared.send(.goMail)
            await step("tour-6-mail", wait: 1.5)
            await walkReportEntry("tour-7")
        } else {
            for language in [AppLanguage.fa, .de, .system] {
                settings.data.appLanguage = language
                try? await Task.sleep(for: .seconds(3))
                CommandCenter.shared.send(.goReports)
                try? await Task.sleep(for: .seconds(1.5))
                NotificationRouter.shared.newReport = true
                try? await Task.sleep(for: .seconds(1.5))
                print("DEMO \(language) sheet: \(presented())")
                await step("plain-\(language)-entry", wait: 0.5)
                NotificationCenter.default.post(name: pointInTime, object: nil)
                try? await Task.sleep(for: .seconds(1))
                CommandCenter.shared.send(.goSettings)
                await step("plain-\(language)-settings", wait: 1.5)
            }
        }
        settings.data.appLanguage = .system
        stage("done")
        try? await Task.sleep(for: .seconds(3))
        exit(0)
    }

    /// Opens e-mails one after the other, some in the moment the list changes, and names two steps for each: after two
    /// seconds and a few seconds later, with nothing touched in between.
    @MainActor private static func openAndLook(mail: MailStore) async {
        CommandCenter.shared.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        mail.addDemoAccount(MailAccount(id: UUID(), displayName: "Work", email: "work@example.com", kind: .imap,
                                        incomingHost: host, incomingPort: 993, outgoingHost: host, outgoingPort: 465))
        await mail.refreshAll()
        for n in 0..<12 {
            // Every other one while the list changes to the next inbox, as in the walk through the inboxes.
            if n % 2 == 0 { MailStore.nextInbox() }
            pageShown = 0
            let from = CACurrentMediaTime()
            NotificationCenter.default.post(name: openRow, object: nil, userInfo: ["row": n])
            try? await Task.sleep(for: .seconds(2))
            let ready = pageShown > 0 ? "\(Int((pageShown - from) * 1000)) ms" : "NOT YET"
            print("DEMO paint \(n): page ready after \(ready)")
            await step("paint-\(n)-a", wait: 0)
            await step("paint-\(n)-b", wait: 3)
            NotificationCenter.default.post(name: openRow, object: nil)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The language changes in the same moment as something else on the screen; afterwards one copy of each screen may be alive.
    @MainActor private static func stressLanguage() async {
        let settings = SettingsStore.shared
        let onboarding = Onboarding.shared
        // E-mails opened before, as in the whole walk.
        CommandCenter.shared.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        for i in 0..<2 {
            NotificationCenter.default.post(name: openRow, object: nil, userInfo: ["uid": DemoSamples.uid("many\(i)")])
            try? await Task.sleep(for: .seconds(2))
            NotificationCenter.default.post(name: openRow, object: nil)
            try? await Task.sleep(for: .seconds(1))
        }
        var bad = 0, all = 0
        func check(_ name: String) async {
            try? await Task.sleep(for: .seconds(2.5))
            all += 1
            if DemoProbe.count("RootView") != 1 { bad += 1 }
            print("DEMO swap \(name): \(DemoProbe.text)")
        }
        for round in 1...3 {
            onboarding.demoPhase = .tour
            onboarding.tourStep = 9
            try? await Task.sleep(for: .seconds(1.5))
            settings.data.appLanguage = .fa
            onboarding.tourStep = 1
            await check("\(round) in the tour")
            onboarding.tourStep = nil
            onboarding.demoPhase = .account
            try? await Task.sleep(for: .seconds(1.5))
            settings.data.appLanguage = .system
            onboarding.demoPhase = nil
            await check("\(round) as the account step closes")
            CommandCenter.shared.send(.goSettings)
            try? await Task.sleep(for: .seconds(1))
            withAnimation { settings.data.appLanguage = .de }
            await check("\(round) animated, in Settings")
            CommandCenter.shared.send(.goMail)
            settings.data.appLanguage = .fa
            await check("\(round) while the tab changes")
            settings.data.appLanguage = .de
            try? await Task.sleep(for: .milliseconds(120))
            settings.data.appLanguage = .system
            await check("\(round) twice in a row")
        }
        print("DEMO swap result: \(bad) of \(all) left old screens alive")
        CommandCenter.shared.send(.goReports)
        try? await Task.sleep(for: .seconds(1.5))
        NotificationRouter.shared.newReport = true
        try? await Task.sleep(for: .seconds(1.5))
        await step("swap-entry", wait: 0.5)
    }

    /// The sheets on screen, from the bottom to the top.
    @MainActor private static func presented() -> String {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).map { window in
            var names: [String] = []
            var next = window.rootViewController
            while let c = next {
                let kind = String(String(describing: type(of: c)).prefix(28))
                let place = c.viewIfLoaded?.window == nil ? "NOT IN A WINDOW" : "y=\(Int(c.view.convert(CGPoint.zero, to: nil).y))"
                names.append("\(kind) \(place)\(c.isBeingDismissed ? " closing" : "")")
                next = c.presentedViewController
            }
            return names.joined(separator: " > ")
        }.joined(separator: " | ")
    }

    /// A new report entry in its three views, each as a span and as a point in time.
    @MainActor static func walkReportEntry(_ prefix: String) async {
        let key = "reports.entryMode"
        let before = UserDefaults.standard.integer(forKey: key)
        CommandCenter.shared.send(.goReports)
        try? await Task.sleep(for: .seconds(1))
        UserDefaults.standard.set(ReportEntryMode.simple.rawValue, forKey: key)
        print("DEMO on screen before: \(presented())")
        NotificationRouter.shared.newReport = true
        try? await Task.sleep(for: .seconds(1))
        print("DEMO on screen after: \(presented())")
        for mode in ReportEntryMode.allCases {
            UserDefaults.standard.set(mode.rawValue, forKey: key)
            await step("\(prefix)-entry-\(mode)", wait: 2)
            NotificationCenter.default.post(name: pointInTime, object: nil, userInfo: ["on": true])
            await step("\(prefix)-entry-\(mode)-point", wait: 1)
            NotificationCenter.default.post(name: pointInTime, object: nil, userInfo: ["on": false])
        }
        UserDefaults.standard.set(before, forKey: key)
        NotificationCenter.default.post(name: pointInTime, object: nil)
        try? await Task.sleep(for: .seconds(1.5))
    }

    /// Other languages while the app runs: every text has to follow at once.
    @MainActor static func walkLanguage(_ prefix: String) async {
        let settings = SettingsStore.shared
        for language in [AppLanguage.fa, .de, .system] {
            settings.data.appLanguage = language
            // The screens are built anew; an order sent in the same moment would go to the old ones.
            try? await Task.sleep(for: .seconds(1))
            let sample = [String(app: "Mail list"), String(app: "All Inboxes"), String(app: "Simple"), Locale.current.identifier]
            print("DEMO language \(language): \(sample.joined(separator: " | ")), week starts on \(settings.calendar.firstWeekday), \(settings.durationText(minutes: 150)), \(settings.sizeText(120_000)), \(settings.percentText(0.42))")
            for (name, command) in [("mail", AppCommand.goMail), ("calendar", .goCalendar), ("reports", .goReports), ("settings", .goSettings)] {
                CommandCenter.shared.send(command)
                await step("\(prefix)-\(language)-\(name)", wait: 1.5)
            }
        }
        CommandCenter.shared.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
    }

    /// The deepest navigation stack on screen.
    @MainActor private static func navigation() -> UINavigationController? {
        var best: UINavigationController?
        func walk(_ c: UIViewController) {
            if let n = c as? UINavigationController, n.viewIfLoaded?.window != nil,
               n.viewControllers.count >= (best?.viewControllers.count ?? 0) { best = n }
            c.children.forEach(walk)
        }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .compactMap(\.rootViewController).forEach(walk)
        return best
    }
    @MainActor private static func navigationDepth() -> Int { navigation()?.viewControllers.count ?? 0 }
    @MainActor private static func goBack() { navigation()?.popViewController(animated: true) }

    /// The same Persian text as a list row would show it: whole (thousands of letters in one line) and cut short.
    @MainActor static func textSamples() {
        let whole = longPersian.replacingOccurrences(of: "\n", with: " ")
        for (name, text) in [("text-whole", whole), ("text-cut", String(whole.prefix(240)))] {
            let renderer = ImageRenderer(content: BidiText(text).lineLimit(2).frame(width: 420).padding().background(Color.white))
            renderer.scale = 2
            try? renderer.uiImage?.pngData()?.write(to: folder.appendingPathComponent(name + ".png"))
        }
    }

    /// Accounts on this host talk to `DemoMailProvider` instead of a real server.
    static let host = "demo.nameh.invalid"

    static let senders: [(String, String)] = [
        ("Anna Berg", "anna.berg@example.org"), ("Team Calendar", "calendar@example.com"),
        ("Jonas Weber", "jonas@example.net"), ("Sara Karimi", "sara.karimi@example.org"),
        ("Billing", "billing@example.com"), ("Lea Fischer", "lea@example.net"),
        ("Project Bot", "bot@example.com"), ("Maryam Ahmadi", "maryam@example.org"),
    ]
    static let subjects = [
        "Agenda for Monday's planning meeting", "Your invoice for December", "Re: Draft of the annual report",
        "Photos from the trip", "Server maintenance on Saturday", "Lunch next week?",
        "Build 214 passed", "Re: Contract renewal – questions", "New comment on your document",
        "Welcome to the team!", "Reminder: dentist appointment", "Weekly summary",
        "Fwd: Conference tickets", "Quarterly numbers", "Re: Re: Office move", "Newsletter – December",
    ]

    static func text(_ i: Int) -> String {
        """
        Hello,

        this is e-mail number \(i + 1) of the demo mailbox. It has a few lines of text so the reading pane has something to show.

        The next steps are in the attached plan; please have a look before Friday and send me your comments.

        Best regards,
        \(senders[i % senders.count].0)
        """
    }

    static func html(_ i: Int) -> String {
        if i == 14 { return letter }
        if i == 15 { return newsletter }
        return plainHTML(i)
    }

    /// A letter in a column of 600 px at the left, as many services send them.
    /// It starts with a logo that has a height only: it must not be shown in its full size.
    static let letter = "<html><body><div style=\"max-width:600px;padding:24px\"><center><img height=\"44\" src=\"data:image/png;base64,"
        + samplePicture(.darkGray, size: CGSize(width: 1000, height: 1200)).base64EncodedString() + "\"></center><h2>Office move</h2>"
        + String(repeating: "<p>The boxes arrive on Monday morning. Please label everything that goes to the second floor, and keep the way to the lift free until noon.</p>", count: 5)
        + "<p><a href=\"https://example.com\" style=\"display:inline-block;border:1px solid #99a;padding:10px 16px\">Open the plan</a></p></div></body></html>"

    /// A newsletter with pictures in a table of 600 px.
    static let newsletter: String = {
        func box(_ w: Int, _ h: Int, _ color: UIColor) -> String {
            let image = UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).pngData { c in color.setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
            return "<img width=\"\(w)\" height=\"\(h)\" src=\"data:image/png;base64,\(image.base64EncodedString())\">"
        }
        let cells = [UIColor.systemOrange, .systemGreen, .systemPurple].map { "<td width=\"200\">\(box(180, 120, $0))<br>An evening of music</td>" }.joined()
        return "<html><body><table width=\"600\" align=\"left\"><tr><td colspan=\"3\">\(box(600, 140, .systemPink))</td></tr><tr><td colspan=\"3\"><h2>Shows near you</h2></td></tr><tr>\(cells)</tr><tr>\(cells)</tr></table></body></html>"
    }()

    static func plainHTML(_ i: Int) -> String {
        "<html><body><h2>\(subjects[i])</h2>"
            + text(i).components(separatedBy: "\n\n").map { "<p>\($0.replacingOccurrences(of: "\n", with: "<br>"))</p>" }.joined()
            + "</body></html>"
    }

    /// The sample server's e-mails as a sync sees them. `round` counts the syncs, so later ones change a few things.
    static func remote(_ i: Int, round: Int) -> RemoteMessage {
        let sender = senders[i % senders.count]
        var r = RemoteMessage(remoteID: "\(i + 1)", mailbox: "INBOX", fromAddress: sender.1, fromName: sender.0,
                              to: ["me@example.com", "team@example.org"], cc: i % 3 == 0 ? ["office@example.org"] : [],
                              subject: subjects[i], date: Date.now.addingTimeInterval(-Double(i) * 3600 * 19 - 600),
                              preview: String(text(i).collapsedWhitespace.prefix(200)),
                              isRead: DemoMailProvider.read["\(i + 1)"] ?? (i > 3),
                              isFlagged: i == 2 || (round > 1 && i == 5), messageID: "<demo\(i)@example.org>")
        r.hasAttachments = i % 3 == 0
        r.keywords = i == 4 ? ["Work"] : []
        return r
    }

    static var mailboxes: [RemoteMailbox] {
        [
            RemoteMailbox(id: "INBOX", name: "Inbox", role: .inbox, unread: 4, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Drafts", name: "Drafts", role: .drafts, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Sent", name: "Sent", role: .sent, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Archive", name: "Archive", role: .archive, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Junk", name: "Junk", role: .junk, delimiter: "/", roleFromServer: true),
            RemoteMailbox(id: "Trash", name: "Trash", role: .trash, delimiter: "/", roleFromServer: true),
        ]
    }

    /// Walks through the screens. Each step waits until the screen has settled, then names it in
    /// /tmp/namehdemo/stage, where the workflow picks the name up for its screenshot.
    @MainActor
    static func run(mail: MailStore) async {
        guard !started else { return }
        started = true
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let center = CommandCenter.shared
        func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: nil) }
        if preparing {
            await mail.refreshAll()
            print("DEMO prepared: \(mail.errors)")
            try? await Task.sleep(for: .seconds(1))
            exit(0)
        }
        fitWindow()
        if notesOnly {
            await mail.refreshAll()
            await walkPictures("n")
            await walkAssistant("n")
            stage("done")
            try? await Task.sleep(for: .seconds(3))
            exit(0)
        }
        // As at a real start: folders and new mail come from the (sample) server.
        await mail.refreshAll()

        await step("01-mail", wait: 4)
        post(selectFirst)
        // While the e-mail is open its text is downloaded and saved, it is marked as read,
        // and the inbox is synced again in the background (as new mail arrives).
        try? await Task.sleep(for: .seconds(2))
        await mail.refreshAll()
        await step("02-message")
        post(expandDetails)
        await step("03-details")
        await mail.refreshAll()
        post(selectSecond)
        try? await Task.sleep(for: .seconds(1))
        post(expandDetails)
        await step("03b-details-second")
        // The technical details (</>): opened over the list, while a sync changes the list behind them,
        // then for an e-mail whose headers come on their own (as with Outlook).
        func technical(_ show: Bool, scope: String = "main") {
            NotificationCenter.default.post(name: showTechnical, object: scope, userInfo: ["show": show])
        }
        technical(true)
        await step("03c-technical")
        await mail.refreshAll()
        await step("03d-technical-after-sync", wait: 2)
        technical(false)
        try? await Task.sleep(for: .seconds(1.5))
        post(selectFirst)
        try? await Task.sleep(for: .seconds(1))
        post(selectSecond)
        try? await Task.sleep(for: .milliseconds(300))
        technical(true)
        await step("03e-technical-headers")
        technical(false)
        try? await Task.sleep(for: .seconds(1.5))
        print("DEMO technical details: no crash")
        post(scrollList)
        await step("04-scrolled")
        // Real clicks with the mouse (made by the workflow): one click on a row only shows it beside the list,
        // a double click opens that e-mail in a window of its own.
        let scenes = UIApplication.shared.connectedScenes.count
        if let point = middleRow() {
            // First a click on the reading pane: the window comes to the front (that click is not passed on).
            _ = await mouse("c", at: CGPoint(x: point.x + 500, y: point.y))
            try? await Task.sleep(for: .seconds(1.5))
            let clicked = await mouse("c", at: point)
            try? await Task.sleep(for: .seconds(2))
            print("DEMO single click: \(clicked ? "made" : "not made"), \(UIApplication.shared.connectedScenes.count > scenes ? "a window opened" : "no new window")")
            await step("04b-click", wait: 1)
            let doubled = await mouse("dc", at: point)
            try? await Task.sleep(for: .seconds(3))
            print("DEMO double click: \(doubled ? "made" : "not made"), \(UIApplication.shared.connectedScenes.count > scenes ? "a window opened" : "no new window")")
            await step("04c-double-click", wait: 1)
        }
        closeMessageWindow()
        try? await Task.sleep(for: .seconds(1))
        // "Open in new window" (header button, context menu) does the same.
        post(openWindow)
        await step("05-window", wait: 4)
        center.send(.action(.flag), scope: messageScope ?? "")
        await step("05b-window-flagged")
        technical(true, scope: messageScope ?? "")
        await step("05c-window-technical")
        technical(false, scope: messageScope ?? "")
        try? await Task.sleep(for: .seconds(1.5))
        print("DEMO technical details in the e-mail window: no crash")
        closeMessageWindow()
        for (name, command) in [("06-calendar", AppCommand.goCalendar), ("07-tasks", .goTasks), ("08-notes", .goNotes),
                                ("09-reports", .goReports), ("10-assistant", .goAssistant), ("11-settings", .goSettings)] {
            center.send(command)
            await step(name)
        }
        // The page with the rail's settings (what "Customize…" on the rail opens).
        UserDefaults.standard.set(SettingsTopic.buttons.rawValue, forKey: MacSettingsScreen.pageKey)
        await step("11b-rail-settings")
        UserDefaults.standard.set(SettingsTopic.general.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        await step("12-mail")
        // The rail on the other side, from the bottom up, without titles.
        let settings = SettingsStore.shared
        settings.data.macRailOnRight = true
        settings.data.macRailFromBottom = true
        settings.data.macRailTitles = false
        await step("13-rail-right")
        settings.data.macRailOnRight = false
        settings.data.macRailFromBottom = false
        settings.data.macRailTitles = true
        // The search over everything in the band: e-mails, contacts, tasks, notes … in one panel.
        NotificationCenter.default.post(name: searchText, object: nil, userInfo: ["text": "report"])
        await step("13b-search", wait: 4)
        NotificationCenter.default.post(name: searchText, object: nil, userInfo: ["text": ""])
        try? await Task.sleep(for: .seconds(1))
        // Right to left: the row of buttons starts at the right and every button is in view.
        settings.data.appLanguage = .fa
        try? await Task.sleep(for: .seconds(2))
        center.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        post(selectFirst)
        await step("13c-mail-fa", wait: 4)
        printScrollBars("fa")
        // E-mails made 600 px wide: a letter and a newsletter with pictures use the room of the window.
        for (name, row) in [("letter", 13), ("newsletter", 14)] {
            NotificationCenter.default.post(name: openRow, object: nil, userInfo: ["row": row])
            post(scrollList)
            try? await Task.sleep(for: .seconds(2))
            printScrollBars("fa " + name)
            await step("13c-mail-fa-" + name, wait: 0.2)
        }
        await walkWriting("13w")
        await walkPictures("13x")
        await walkAssistant("13y")
        center.send(.goReports)
        await step("13d-reports-fa")
        settings.data.macBandColor = .graphite
        center.send(.goMail)
        await step("13e-mail-fa-graphite")
        settings.data.macBandColor = .accent
        settings.data.appLanguage = .system
        try? await Task.sleep(for: .seconds(2))
        // The first start: the terms, the first account, the tour; then the AI set-up guide and Settings › Help.
        let onboarding = Onboarding.shared
        onboarding.demoPhase = .terms
        await step("14-terms")
        onboarding.demoPhase = .icloud
        await step("14b-icloud")
        onboarding.demoPhase = .account
        await step("15-account")
        onboarding.demoPhase = .tour
        for (name, index) in [("16-tour-start", 0), ("17-tour-mail", 1), ("17b-tour-reports", 5), ("18-tour-assistant", 6), ("19-tour-settings", 7), ("19a-tour-menus", 8)] {
            onboarding.tourStep = index
            await step(name)
        }
        // Right to left: the ring must still sit on the button, the card beside it.
        settings.data.appLanguage = .fa
        onboarding.tourStep = 1
        await step("19b-tour-mail-fa")
        onboarding.tourStep = nil
        onboarding.demoPhase = .terms
        await step("19c-terms-fa")
        onboarding.demoPhase = .icloud
        await step("19d-icloud-fa")
        settings.data.appLanguage = .system
        onboarding.demoPhase = nil
        center.send(.goMail)
        AISetupCenter.present()
        await step("20-ai-setup")
        AISetupCenter.dismiss()
        try? await Task.sleep(for: .seconds(1.5))
        AISetupCenter.present(guide: AIGuide.all.first)
        await step("21-ai-guide")
        AISetupCenter.dismiss()
        try? await Task.sleep(for: .seconds(1.5))
        UserDefaults.standard.set(SettingsTopic.help.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goSettings)
        await step("22-help")
        UserDefaults.standard.set(SettingsTopic.icloud.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        center.send(.goSettings)
        await step("23-icloud")
        UserDefaults.standard.set(SettingsTopic.backup.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        center.send(.goSettings)
        await step("24-backup")
        // Settings › Language: how dates show in the lists.
        UserDefaults.standard.set(SettingsTopic.language.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        center.send(.goSettings)
        await step("25-language-dates")
        UserDefaults.standard.set(SettingsTopic.general.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        // The pink and purple themes.
        for (name, id) in [("26-mail-rose", Theme.rose.id), ("27-mail-orchid", Theme.orchid.id)] {
            settings.data.lightThemeID = id
            await step(name)
        }
        settings.data.lightThemeID = Theme.paper.id
        // An e-mail that could not be sent: the Outbox row in the folder list, then the Outbox itself.
        // Added like from a backup, so it is not sent again by itself during the walk.
        Outbox.shared.restore([Outbox.Item(
            id: UUID(), accountID: accountID,
            message: OutgoingMessage(from: "me@example.com", fromName: "Demo", to: ["sara@example.com"],
                                     subject: "Quarterly numbers", body: "Here they are."),
            created: .now.addingTimeInterval(-600), attempts: 3,
            lastAttempt: .now.addingTimeInterval(-60), lastError: "The server did not answer.",
            log: [.init(date: .now.addingTimeInterval(-540), text: String(app: "No internet connection. It goes out by itself as soon as the connection is back.")),
                  .init(date: .now.addingTimeInterval(-300), text: "The server did not answer."),
                  .init(date: .now.addingTimeInterval(-60), text: "The server did not answer.")]),
            // Sent, but the copy in Sent is missing; and one that was being written when the app stopped
            // (it shows at the top of Drafts, not in the Outbox).
            Outbox.Item(
                id: UUID(), accountID: accountID,
                message: OutgoingMessage(from: "me@example.com", fromName: "Demo", to: ["jonas@example.com"],
                                         subject: "Re: Draft of the annual report", body: "Looks good to me."),
                created: .now.addingTimeInterval(-1_800), attempts: 2,
                lastAttempt: .now.addingTimeInterval(-120),
                lastError: SentCopyError(reason: "The server did not answer.").localizedDescription, sent: true),
            Outbox.Item(
                id: UUID(), accountID: accountID,
                message: OutgoingMessage(from: "me@example.com", fromName: "Demo", to: ["lea@example.com"],
                                         subject: "Lunch next week?", body: "Tuesday works for me, shall we say 12:30 at"),
                created: .now.addingTimeInterval(-300), unfinished: true, saved: .now.addingTimeInterval(-240))])
        await step("28-outbox-row")
        NotificationRouter.shared.showOutbox = true
        await step("29-outbox")
        NotificationRouter.shared.showOutbox = false
        // 15.0: Contacts, its settings, and the notes' writing style and lock.
        center.send(.goContacts)
        await step("30-contacts", wait: 2)
        for (name, topic) in [("31-settings-contacts", SettingsTopic.contacts), ("32-settings-notes", SettingsTopic.notes)] {
            UserDefaults.standard.set(topic.rawValue, forKey: MacSettingsScreen.pageKey)
            center.send(.goMail)
            try? await Task.sleep(for: .seconds(1))
            center.send(.goSettings)
            await step(name)
        }
        UserDefaults.standard.set(SettingsTopic.general.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goNotes)
        textSamples()
        await walkNotes("33")
        // 16.0: the help of a part of the app, Settings › Calendar, and the mail list's Favourites.
        NotificationRouter.shared.helpModule = .notes
        await step("34-help-notes", wait: 2)
        NotificationRouter.shared.helpModule = nil
        try? await Task.sleep(for: .seconds(1))
        UserDefaults.standard.set(SettingsTopic.calendar.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        center.send(.goSettings)
        await step("35-settings-calendar")
        UserDefaults.standard.set(SettingsTopic.general.rawValue, forKey: MacSettingsScreen.pageKey)
        center.send(.goMail)
        await step("36-mail-favourites", wait: 2)
        await walkInboxes("37", mail: mail)
        await walkReportEntry("38")
        await walkLanguage("39")
        stage("done")
        try? await Task.sleep(for: .seconds(3))
        exit(0)
    }

    /// iPhone simulator: the screens of the first start, the tour (also right to left) and the AI set-up guide.
    @MainActor
    static func runPhone(mail: MailStore) async {
        guard !started else { return }
        started = true
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await mail.refreshAll()
        await step("p00-mail", wait: 4)
        await DemoSpeed.measure(mail: mail)
        await DemoSamples.show()
        await walkReportEntry("p00r")
        await walkNotes("p00n-")
        await walkWriting("p00w-")
        await walkPictures("p00x-")
        await walkAssistant("p00y-")
        CommandCenter.shared.send(.goMail)
        try? await Task.sleep(for: .seconds(1))
        let onboarding = Onboarding.shared
        let settings = SettingsStore.shared
        onboarding.demoPhase = .terms
        await step("p01-terms")
        onboarding.demoPhase = .icloud
        await step("p01b-icloud")
        onboarding.demoPhase = .account
        await step("p02-account")
        onboarding.demoPhase = .tour
        for (name, index) in [("p03-tour-start", 0), ("p04-tour-mail", 1), ("p05-tour-calendar", 2), ("p06-tour-notes", 4),
                              ("p06b-tour-reports", 5),
                              ("p07-tour-assistant", 6), ("p08-tour-settings", 7), ("p08b-tour-menus", 8), ("p09-tour-end", 9)] {
            onboarding.tourStep = index
            await step(name)
            if index == 1 {
                print("DEMO tab bar:\n" + TabBarLocator.describe())
                print("DEMO tab frames: \(String(describing: TabBarLocator.frames(count: 5)))")
            }
        }
        settings.data.appLanguage = .fa
        onboarding.tourStep = 1
        await step("p10-tour-mail-fa")
        onboarding.tourStep = 6
        await step("p11-tour-assistant-fa")
        onboarding.tourStep = nil
        onboarding.demoPhase = .terms
        await step("p12-terms-fa")
        onboarding.demoPhase = .icloud
        await step("p12b-icloud-fa")
        onboarding.demoPhase = .account
        await step("p13-account-fa")
        settings.data.appLanguage = .system
        onboarding.demoPhase = nil
        try? await Task.sleep(for: .seconds(1))
        AISetupCenter.present()
        await step("p14-ai-setup")
        AISetupCenter.dismiss()
        try? await Task.sleep(for: .seconds(1.5))
        AISetupCenter.present(guide: AIGuide.all.first { $0.id == "openai" })
        await step("p15-ai-guide-openai")
        AISetupCenter.dismiss()
        // The tour ended on another tab: back to the e-mail list.
        CommandCenter.shared.send(.goMail)
        try? await Task.sleep(for: .seconds(2))
        // Picking e-mails like Gmail: the count and the actions in the top bar, "Select all" under it.
        NotificationCenter.default.post(name: selectSome, object: nil)
        await step("p16-select")
        NotificationCenter.default.post(name: senderSearch, object: nil, userInfo: ["address": senders[0].1])
        await step("p17-sender", wait: 4)
        NotificationCenter.default.post(name: selectSome, object: nil, userInfo: ["all": true])
        await step("p18-sender-select-all")
        NotificationCenter.default.post(name: selectSome, object: nil, userInfo: ["none": true])
        NotificationCenter.default.post(name: senderSearch, object: nil, userInfo: ["address": ""])
        try? await Task.sleep(for: .seconds(2))
        await walkInboxes("p19", mail: mail)
        await walkReportEntry("p20")
        await walkLanguage("p21")
        stage("done")
        try? await Task.sleep(for: .seconds(3))
        exit(0)
    }

    @MainActor
    static func step(_ name: String, wait: Double = 3) async {
        try? await Task.sleep(for: .seconds(wait))
        print("DEMO step \(name)")
        print("DEMO alive at \(name): \(DemoProbe.text)")
        stage(name)
        snapshot(name)
        if phone {
            // A simulator screenshot takes a few seconds: wait until the workflow says it has it (at most 15 s).
            let file = folder.appendingPathComponent("stage")
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(250))
                if (try? String(contentsOf: file, encoding: .utf8)) == "shot:" + name { break }
            }
        } else {
            try? await Task.sleep(for: .seconds(2.5))
        }
        // Between steps: no screenshot, so the next action does not end up in this step's picture.
        stage("_")
    }

    /// The screen point of a row in the middle of the e-mail list (rows are found by their double-click catchers).
    @MainActor
    private static func middleRow() -> CGPoint? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: { $0.bounds.width > 600 }), let scene = window.windowScene else { return nil }
        var rows: [UIView] = []
        func walk(_ view: UIView) {
            if view is DoubleClickCatcher.CatcherView { rows.append(view) }
            view.subviews.forEach(walk)
        }
        walk(window)
        let bottom: CGFloat = window.bounds.height - 60
        var visible: [CGPoint] = []
        for row in rows {
            let center = CGPoint(x: row.bounds.midX, y: row.bounds.midY)
            let point: CGPoint = row.convert(center, to: window)
            if point.y > 160 && point.y < bottom { visible.append(point) }
        }
        visible.sort { (a: CGPoint, b: CGPoint) -> Bool in a.y < b.y }
        guard !visible.isEmpty else { print("DEMO no list rows found"); return nil }
        let point = visible[visible.count / 2]
        #if targetEnvironment(macCatalyst)
        let frame = scene.effectiveGeometry.systemFrame
        #else
        let frame = scene.screen.bounds
        #endif
        // The Mac shows the app's points smaller (77 %).
        let scale = frame.width / max(1, window.bounds.width)
        return CGPoint(x: frame.minX + point.x * scale, y: frame.minY + point.y * scale)
    }

    /// Asks the workflow for a real mouse click ("c") or double click ("dc") at a screen point and waits
    /// until it was made (at most 10 s).
    @MainActor
    private static func mouse(_ kind: String, at point: CGPoint) async -> Bool {
        let file = folder.appendingPathComponent("click")
        try? "\(kind) \(Int(point.x)),\(Int(point.y))".write(to: file, atomically: true, encoding: .utf8)
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            if !FileManager.default.fileExists(atPath: file.path) { return true }
        }
        try? FileManager.default.removeItem(at: file)
        return false
    }

    /// Several orders for the mouse and keyboard tool in one go (cliclick's own words), or "finder".
    @MainActor
    static func hands(_ orders: String) async {
        let file = folder.appendingPathComponent("click")
        try? "run \(orders)".write(to: file, atomically: true, encoding: .utf8)
        for _ in 0..<120 {
            try? await Task.sleep(for: .milliseconds(250))
            if !FileManager.default.fileExists(atPath: file.path) { return }
        }
        try? FileManager.default.removeItem(at: file)
        print("DEMO hands: nobody took \(orders)")
    }

    /// The point of a window on the screen, as the mouse tool wants it.
    @MainActor
    static func onScreen(_ p: CGPoint, _ window: UIWindow) -> String {
        #if targetEnvironment(macCatalyst)
        let frame = window.windowScene?.effectiveGeometry.systemFrame ?? .zero
        #else
        let frame = CGRect.zero
        #endif
        // The Mac shows the app's points a little smaller (77 %).
        let scale = frame.width > 0 && window.bounds.width > 0 ? frame.width / window.bounds.width : 1
        return "\(Int(frame.minX + p.x * scale)),\(Int(frame.minY + p.y * scale))"
    }

    /// The e-mail window of the run and the scope its toolbar sends with.
    nonisolated(unsafe) private static weak var messageScene: UIWindowScene?
    nonisolated(unsafe) static var messageScope: String?

    /// An e-mail window goes to the right of the screen, small enough to be seen whole.
    @MainActor
    static func placeMessageWindow(_ scene: UIWindowScene, scope: String) {
        messageScene = scene
        messageScope = scope
        let screen = scene.screen.bounds.size
        let width = min(860, screen.width - 60), height = min(780, screen.height - 60)
        let frame = CGRect(x: screen.width - width - 10, y: 30, width: width, height: height)
        scene.requestGeometryUpdate(.Mac(systemFrame: frame))
        // Check that the window can be made wider than it opened, then put it back.
        #if targetEnvironment(macCatalyst)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            let before = scene.effectiveGeometry.systemFrame
            print("DEMO message window max size \(scene.sizeRestrictions?.maximumSize ?? .zero) frame \(before)")
            let wider = CGRect(x: max(0, before.minX - 250), y: before.minY, width: before.width + 250, height: before.height)
            scene.requestGeometryUpdate(.Mac(systemFrame: wider))
            try? await Task.sleep(for: .seconds(2))
            let after = scene.effectiveGeometry.systemFrame
            print("DEMO message window widen \(before.width) -> \(after.width) \(after.width > before.width + 100 ? "OK" : "FAILED")")
            scene.requestGeometryUpdate(.Mac(systemFrame: frame))
        }
        #endif
    }

    @MainActor
    static func closeMessageWindow() {
        guard let scene = messageScene else { return }
        UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil, errorHandler: nil)
    }

    /// The runner's screen can be small: the main window fits on it, so the workflow's screenshots show all of it.
    @MainActor
    static func fitWindow() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let screen = scene.screen.bounds.size
            scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 0, y: 0, width: min(1330, screen.width),
                                                                height: min(880, screen.height - 40))))
        }
    }

    static func stage(_ name: String) {
        try? name.write(to: folder.appendingPathComponent("stage"), atomically: true, encoding: .utf8)
    }

    /// The app's own picture of each window (the workflow's screenshot also shows the window toolbar).
    @MainActor
    private static func snapshot(_ name: String) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for (i, window) in windows.enumerated() where window.bounds.width > 100 {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: folder.appendingPathComponent("\(name)-app\(i).png"))
        }
    }
}
#endif

#if NAMEH_DEMO
/// Counts how many copies of a screen are alive (kept in a `@State`, it lives as long as the screen does).
final class DemoProbe {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var live: [String: Int] = [:]
    private let name: String

    init(_ name: String) {
        self.name = name
        Self.lock.withLock { Self.live[name, default: 0] += 1 }
    }

    deinit { Self.lock.withLock { Self.live[name, default: 0] -= 1 } }

    static func count(_ name: String) -> Int { lock.withLock { live[name] ?? 0 } }
    static var text: String { lock.withLock { live.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") } }
}

/// A mail server inside the app for the scripted run: folders, e-mails, texts and files, with short waits
/// like a network, so the app goes through the same steps as with a real account.
struct DemoMailProvider: MailProvider {
    /// Read state the "server" keeps after the app changed it.
    nonisolated(unsafe) static var read: [String: Bool] = [:]
    nonisolated(unsafe) static var round = 0

    func mailboxes() async throws -> [RemoteMailbox] {
        try await Task.sleep(for: .milliseconds(150))
        return DemoRun.mailboxes
    }

    func messages(in mailbox: String, limit: Int, offset: Int, before: Date?) async throws -> [RemoteMessage] {
        try await Task.sleep(for: .milliseconds(300))
        guard mailbox == "INBOX" else { return [] }
        Self.round += 1
        let round = Self.round
        // From the third sync on, one e-mail was deleted on the server.
        return DemoRun.subjects.indices.filter { !(round > 2 && $0 == 10) }.dropFirst(offset).prefix(limit)
            .map { DemoRun.remote($0, round: round) }
    }

    func body(of remoteID: String, in mailbox: String) async throws -> MessageBody {
        try await Task.sleep(for: .milliseconds(400))
        if remoteID.hasPrefix("many"), let i = Int(remoteID.dropFirst(4)) {
            let fixed = i < DemoSamples.special.count ? DemoSamples.special[i] : nil
            return MessageBody(plain: nil, html: fixed?.html ?? DemoSamples.newsletter(i, width: 600),
                               attachments: fixed?.name == "inline-picture" ? await DemoSamples.pictureFiles : [])
        }
        let i = max(0, (Int(remoteID) ?? 1) - 1) % DemoRun.subjects.count
        var body = MessageBody(plain: DemoRun.text(i), html: i % 2 == 0 || i == 15 ? DemoRun.html(i) : nil,
                               attachments: i % 3 == 0 ? [MailAttachment(filename: "plan.txt", mimeType: "text/plain",
                                                                          data: Data("The plan".utf8))] : [])
        // Odd e-mails bring no headers with the text: they come on their own, as with Outlook.
        if i % 2 == 0 { body.headerText = Self.headers(i) }
        return body
    }

    func headerText(of remoteID: String, in mailbox: String) async throws -> String? {
        try await Task.sleep(for: .milliseconds(300))
        let i = max(0, (Int(remoteID) ?? 1) - 1) % DemoRun.subjects.count
        return i % 2 == 0 ? nil : Self.headers(i)
    }

    static func headers(_ i: Int) -> String {
        let sender = DemoRun.senders[i % DemoRun.senders.count]
        return """
        Received: from mail.example.org (mail.example.org [192.0.2.10]) by mx.example.com with ESMTPS; Fri, 11 Dec 2026 09:00:00 +0000
        Authentication-Results: mx.example.com; spf=pass smtp.mailfrom=example.org; dkim=pass header.d=example.org; dmarc=pass
        From: \(sender.0) <\(sender.1)>
        To: me@example.com, team@example.org
        Subject: \(DemoRun.subjects[i])
        Message-ID: <demo\(i)@example.org>
        List-Unsubscribe: <mailto:leave@example.org?subject=unsubscribe>,
         <https://example.org/unsubscribe?id=\(i)>
        List-Unsubscribe-Post: List-Unsubscribe=One-Click
        Content-Type: text/plain; charset=utf-8
        """
    }

    func setFlags(_ remoteID: String, in mailbox: String, read: Bool?, flagged: Bool?) async throws {
        try await Task.sleep(for: .milliseconds(100))
        if let read { Self.read[remoteID] = read }
    }

    func move(_ remoteID: String, from: String, to: String) async throws {}
    func delete(_ remoteID: String, in mailbox: String, trash: String?) async throws {}
    func send(_ message: OutgoingMessage) async throws {}
    func saveDraft(_ message: OutgoingMessage, draftsMailbox: String?) async throws {}
}
#endif
