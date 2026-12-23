import SwiftUI
import SwiftData
import EventKit
import EventKitUI

struct MessageDetailView: View {
    @Bindable var message: MailMessage
    var onClose: () -> Void = {}
    /// The message before (-1) or after (+1) this one in the list.
    var neighbor: (Int) -> MailMessage? = { _ in nil }
    /// Whether there is an e-mail before (-1) or after (+1), without loading it (buttons ask this on every redraw).
    var canStep: (Int) -> Bool = { _ in false }
    var onNavigate: (MailMessage) -> Void = { _ in }
    /// Mac: "main" for the e-mail in the main window, or the scope of an e-mail window. Toolbar orders carry it,
    /// so a button reaches only the e-mail of its own window.
    var scope = "main"
    /// Mac, e-mail windows: the state their own toolbar shows (the main window's toolbar reads CommandCenter).
    var onState: ((OpenMessageState) -> Void)? = nil

    @Environment(MailStore.self) private var mail
    @Environment(\.openWindow) private var openWindow
    /// Mac: menu commands go to the e-mail in the front window only.
    @State private var windowIsKey = true
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(LookupCoordinator.self) private var lookup
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context

    enum BodyMode { case reading, original, essence, conversation }
    @State private var bodyMode: BodyMode?
    @State private var showQuoted = false
    /// Translation in three steps: in the e-mail's own layout, then as large plain text, then the original again.
    @State private var showTranslation = false
    @State private var showLayoutTranslation = false
    /// The pieces of the HTML sent to Apple's translator, to put back into the layout.
    @State private var pendingSegments: HTMLTranslation.Segments?
    /// The translated text of this e-mail while the earlier e-mails below it are still being translated. It stays on
    /// screen until those are unfolded, so the page is not loaded a second time while someone reads it.
    @State private var early: EarlyTranslation?

    private struct EarlyTranslation {
        let uid: String
        let target: String
        let html: String
        let text: String
    }
    private var earlyTranslation: EarlyTranslation? { early?.uid == message.uid ? early : nil }
    private var translatedHTML: String? {
        showQuoted ? message.translatedHTML ?? earlyTranslation?.html : earlyTranslation?.html ?? message.translatedHTML
    }
    private var translatedText: String { message.translatedText ?? earlyTranslation?.text ?? "" }
    @State private var appleRequest: AppleTranslationRequest?
    @State private var busy: LocalizedStringKey?
    @State private var errorText: String?
    /// The AI may not read this account's e-mails: show a short note with a link to its settings.
    @State private var aiBlocked = false
    @State private var toast: String?
    @State private var askUnsubscribe = false
    /// E-mails whose list was left just now.
    @State private var unsubscribed: Set<String> = []
    @State private var composing: ComposeContext?
    @State private var showComments = false
    @State private var showDetails = false
    @State private var showTechnical = false
    @State private var taskDraft: TaskDraft?
    @State private var reportPrefill: ReportPrefill?
    @State private var showEventEditor = false
    @State private var webHeight: CGFloat = 300
    @State private var allowImagesOnce = false
    @State private var showMove = false
    @State private var moveTarget: MailMessage?
    @State private var showTags = false
    @State private var settingsPage: SettingsPage?
    @AppStorage("readingStyle") private var readingStyleRaw = 0
    /// "Original view": the e-mail as the sender made it, without the reading settings (font, sizes, colours) and
    /// shrunk as a whole when it is wider than the screen.
    @State private var standardView = false
    /// The layout of this e-mail was changed to fit the screen.
    @State private var reflowed = false
    /// The e-mail opened last, in the main window and in each e-mail window.
    @MainActor private static var latest: [String: String] = [:]
    /// The e-mail's text, worked out off the main thread.
    @State private var page: PreparedMail?

    private var readingStyle: ReadingStyle { ReadingStyle(rawValue: readingStyleRaw) ?? .mine }
    /// The saved reading settings, or the style picked with "Switch reading style".
    private var reading: ReadingSettings {
        if standardView {
            var plain = ReadingSettings()
            plain.overrideEmailFonts = false
            plain.evenTextSize = false
            plain.forceThemeColors = false
            return plain
        }
        return readingStyle.apply(to: settings.data.reading)
    }

    /// HTML e-mails always show in their own layout; plain text and a plain translation as text.
    private var effectiveMode: BodyMode {
        if bodyMode == .conversation { return .conversation }
        if showLayoutTranslation, translatedHTML != nil { return .original }
        if showTranslation || message.htmlBody == nil { return .reading }
        return .original
    }

    /// The HTML on screen: the sender's, or its translation in the same layout.
    private var storedHTML: String? { showLayoutTranslation ? (translatedHTML ?? message.htmlBody) : message.htmlBody }
    private var preparedKey: String { PreparedMails.key(message, html: storedHTML, files: mail.attachments[message.uid]) }
    /// nil for the moment it takes to prepare the e-mail. While its files arrive, the version without them stays.
    private var ready: PreparedMail? {
        PreparedMails.cached(preparedKey) ?? (page?.uid == message.uid ? page : nil)
    }

    private var detectedLanguage: String? { ready?.language }

    /// On a Mac the bottom bar and the menu bar carry the actions; a floating bar would only cover the text.
    private var showsFloatingBar: Bool { !Platform.isMac && settings.data.showFloatingToolbar && !floatingActions.isEmpty }

    /// The user lets this e-mail load pictures from the web.
    private var imagesAllowed: Bool {
        settings.data.loadRemoteImages || allowImagesOnce
            || settings.data.trustedImageSenders.contains(message.fromAddress.lowercased())
    }

    /// Remote pictures are off and this e-mail has some.
    private var blocksImages: Bool {
        effectiveMode == .original && !imagesAllowed && ready?.remoteImages == true
    }

    /// The HTML has pictures (from the web or attached inside the e-mail).
    private var hasPictures: Bool { message.htmlBody != nil && ready?.pictures == true }

    /// Reading mode shows only text: a small line offers the original with its pictures.
    private var picturesNote: some View {
        Button { withAnimation { bodyMode = .original } } label: {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                Text("This e-mail has pictures. Tap to show the original.")
                Spacer(minLength: 0)
            }
            .font(.footnote)
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var imagesBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "photo.badge.exclamationmark").font(.title3).foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 6) {
                Text("Pictures are hidden to protect your privacy. Show them?").font(.footnote)
                HStack(spacing: 8) {
                    Button("Show pictures") { withAnimation { allowImagesOnce = true } }
                        .buttonStyle(.borderedProminent)
                    Button("Always from this sender") {
                        withAnimation { settings.data.trustedImageSenders.append(message.fromAddress.lowercased()) }
                    }
                    .buttonStyle(.bordered)
                }
                .font(.footnote)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var shouldOfferTranslation: Bool {
        guard settings.data.offerTranslation, !isTranslated, let lang = detectedLanguage else { return false }
        return !lang.hasPrefix(settings.data.translationTarget)
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.layoutDirection) private var layoutDirection

    /// A small coloured heading so summary, notes and the e-mail itself are easy to tell apart.
    private func sectionHeader(_ title: LocalizedStringKey, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title).textCase(.uppercase)
            Rectangle().fill(color.opacity(0.3)).frame(height: 1)
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(color)
        .padding(.top, 4)
    }

    var body: some View {
        // The e-mail can be removed while it is open (deleted elsewhere, or on the server).
        if message.isLive {
            content
        } else {
            ContentUnavailableView("No message selected", systemImage: "envelope.open")
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PullToCloseMarker(space: "detailScroll", enabled: settings.data.pullDownToClose && !Platform.isMac) { onClose() }
                if Platform.isMac, let inbox = restoreTarget { restoreBanner(inbox) }
                if Platform.isMac {
                    // The header in the same tint as behind the subject on the iPhone, from edge to edge.
                    macHeader
                        .padding(.horizontal, 32).padding(.top, 16)
                        .background(theme.readerPage)
                        .padding(.horizontal, -32).padding(.top, -12)
                    messageParts
                } else {
                    // Like Gmail: the subject above, the e-mail itself in a rounded card with a thin margin.
                    subjectHeader.padding(.horizontal, 10)
                    VStack(alignment: .leading, spacing: 16) {
                        senderBlock
                        messageParts
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .background(theme.readingBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(theme.separator.opacity(0.6), lineWidth: 0.5))
                }
            }
            .padding(.horizontal, Platform.isMac ? 32 : 6)
            .padding(.vertical, 12)
            // On a Mac the e-mail grows with the window.
            .frame(maxWidth: Platform.isMac ? .infinity : 860)
            .frame(maxWidth: .infinity)
            // E-mails are laid out left to right whatever the language of the app (texts in Persian or Arabic
            // still run right to left inside their own lines).
            .environment(\.layoutDirection, .leftToRight)
        }
        .coordinateSpace(name: "detailScroll")
        .pageSwipe(enabled: settings.data.swipeBetweenMessages && !Platform.isMac, reverse: settings.data.reverseSwipe,
                   rtl: layoutDirection == .rightToLeft) { forward in perform(forward ? .next : .previous) }
        // A sideways swipe moves between e-mails only; at the first or last one it stays put.
        .blocksSwipeBack(settings.data.swipeBetweenMessages && !Platform.isMac)
        .countsAsOpenMessage()
        .onAppCommand { command in
            // Only when nothing is open on top of the e-mail, and (Mac) only in the front window.
            guard CommandCenter.shared.messageCommandsEnabled, composing == nil, settingsPage == nil,
                  !Platform.isMac || windowIsKey else { return }
            switch command {
            case .reply: perform(.reply)
            case .replyAll: perform(.replyAll)
            case .forward: perform(.forward)
            case .delete: perform(.delete)
            case .archive: perform(.archive)
            case .flag: perform(.flag)
            case .markUnread: perform(.markUnread)
            case .next: perform(.next)
            case .previous: perform(.previous)
            case .print: perform(.print)
            default: break
            }
        }
        .overlay {
            if showsFloatingBar {
                DraggableDock(storageKey: "messageDock") { floatingBar }
            }
        }
        // Behind the subject and around the card a little different from the card itself.
        .background((Platform.isMac ? theme.readingBackground : theme.readerPage).ignoresSafeArea())
        .foregroundStyle(theme.text)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        // The message's own bottom bar sits above the app's tab bar, so both stay reachable.
        .safeAreaInset(edge: .bottom, spacing: 0) { if !Platform.isMac { bottomBar } }
        // On a Mac the actions live in the window toolbar, the header and the menu bar; the e-mail gets the whole column.
        .toolbar(Platform.isMac ? .hidden : .automatic, for: .navigationBar)
        .onChange(of: Platform.isMac ? toolbarState : nil, initial: true) { _, state in
            guard let state else { return }
            if scope == "main" { CommandCenter.shared.openMessage = state } else { onState?(state) }
        }
        .onDisappear {
            if scope == "main", CommandCenter.shared.openMessage?.uid == message.uid { CommandCenter.shared.openMessage = nil }
        }
        .background {
            if Platform.isMac { KeyWindowReader { key in DispatchQueue.main.async { windowIsKey = key } } }
        }
        .onMessageCommand(scope: scope) { command in
            guard composing == nil, settingsPage == nil else { return }
            switch command {
            case .action(let action): perform(action)
            case .findTasks: extractTasks()
            }
        }
        .toolbar(sizeClass == .compact && !settings.data.tabBarInMessage ? .hidden : .automatic, for: .tabBar)
        .task(id: message.uid) {
            // Marked as read once the opening animation is over, so the list does not change in the middle of it.
            let (opened, uid) = (message, message.uid)
            Self.latest[scope] = uid
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                if opened.isLive { mail.setRead(opened, true) }
            }
            // In a task of its own: on the iPhone this one is cancelled while the page slides in.
            Task {
                // A stored text without files is shown as it is: no new download each time the app was restarted.
                if mail.needsDownload(opened) {
                    // Going quickly through the list: only the e-mail one stops at is fetched, not all on the way.
                    if mail.isDownloading {
                        try? await Task.sleep(for: .milliseconds(150))
                        guard Self.latest[scope] == uid else { return }
                    }
                    await mail.loadBody(opened)
                }
                // The previous and next e-mails are fetched quietly, so stepping through the list is instant.
                // Not when another e-mail was opened in the meantime, or this one was deleted.
                guard Self.latest[scope] == uid, opened.isLive else { return }
                await mail.loadUnsubscribe(opened)
                guard opened.isLive else { return }
                let near = [neighbor(1), neighbor(-1)].compactMap { $0 }
                await mail.prefetch(near)
                for m in near where m.isLive && m.hasBody {
                    await PreparedMails.prepare(m, html: m.htmlBody, files: mail.attachments[m.uid])
                }
            }
        }
        // Not a task of the view: that one can be cancelled while the page slides in, and the text would never appear.
        .onChange(of: preparedKey, initial: true) {
            Task {
                if let made = await PreparedMails.prepare(message, html: storedHTML, files: mail.attachments[message.uid]) { page = made }
            }
        }
        .composer(item: $composing)
        .sheet(isPresented: $showMove) { carried(MoveToFolderSheet(messages: [message]) { go(to: moveTarget) }) }
        .sheet(isPresented: $showComments) { carried(CommentsSheet(message: message)) }
        .sheet(isPresented: $showTechnical) { carried(TechnicalDetailsSheet(message: message)) }
        .sheet(isPresented: $showTags) { carried(TagPickerSheet(message: message)) }
        .sheet(item: $settingsPage) { page in
            carried(NavigationStack {
                page.view
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { settingsPage = nil } } }
            })
        }
        .sheet(item: $taskDraft) { carried(TaskEditorSheet(draft: $0)) }
        .sheet(item: $reportPrefill) { prefill in
            carried(ReportEntrySheet(prefill: prefill))
        }
        .sheet(isPresented: $showEventEditor) {
            EventEditView(store: calendar.store, title: message.subject, notes: message.bodyText) {
                showEventEditor = false
            }
            .ignoresSafeArea()
        }
        .appleTranslation($appleRequest) { result in
            busy = nil
            switch result {
            case .success(let text): appleTranslated(text)
            case .failure(let error):
                pendingSegments = nil
                errorText = error.localizedDescription
            }
        }
        .toast($toast, bottom: Platform.isMac ? 24 : barHeight + 20)
        #if NAMEH_DEMO
        .onReceive(NotificationCenter.default.publisher(for: DemoRun.expandDetails)) { _ in showDetails = true }
        .onReceive(NotificationCenter.default.publisher(for: DemoRun.showTechnical)) { note in
            if (note.object as? String ?? "main") == scope { showTechnical = (note.userInfo?["show"] as? Bool) ?? true }
        }
        #endif
    }

    // MARK: Header

    /// Everything below the header: notices, summary, invitation, the body and the files.
    @ViewBuilder
    private var messageParts: some View {
        if blocksImages { imagesBanner }
        if let busy { busyRow(busy) }
        if let errorText {
            Label(errorText, systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(.orange)
        }
        if aiBlocked { aiBlockedNote }
        if let summary = message.aiSummary { summaryCard(summary) }
        if !message.liveComments.isEmpty { commentsPreview }
        if let invitation = ready?.invitation {
            InvitationCard(invitation: invitation, message: message)
        }
        if isTranslated { translatedLabel }
        bodyContent
        attachments
    }

    /// iPhone and iPad: the subject and the tags, above the card.
    private var subjectHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            BidiText(message.subject.isEmpty ? String(localized: "(no subject)") : message.subject)
                .appFont(.title2, weight: .regular)
                .textSelection(.enabled)
            let tags = settings.data.tags(of: message)
            if !tags.isEmpty {
                Button { showTags = true } label: { TagChips(tags: tags, small: false) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
    }

    /// iPhone and iPad: who wrote it, inside the card.
    private var senderBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Names and addresses are mostly Latin: sender and addresses run left to right in every language.
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Avatar(name: message.senderDisplay, email: message.fromAddress, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: message.senderDisplay).appFont(.headline)
                        Text(verbatim: message.fromAddress)
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(settings.format(message.date, date: .abbreviated, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                            .multilineTextAlignment(.trailing)
                        unsubscribeLink
                    }
                }

                HStack(alignment: .top, spacing: 8) {
                    DisclosureGroup(isExpanded: $showDetails) {
                        VStack(alignment: .leading, spacing: 6) {
                            addressRow("From", ["\(message.senderDisplay) <\(message.fromAddress)>"])
                            addressRow("To", message.toAddresses)
                            if !message.ccAddresses.isEmpty { addressRow("Cc", message.ccAddresses) }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text(verbatim: "Details").font(.footnote).foregroundStyle(theme.secondaryText)
                    }
                    .tint(theme.secondaryText)
                    headerBadges
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// A sheet gets the app's objects by hand. On the Mac a sheet does not always get them from this view,
    /// and a view that reads a missing one stops the app: that was the crash on the </> button.
    private func carried(_ content: some View) -> some View {
        content
            .environment(\.theme, theme)
            .environment(\.calendar, settings.calendar)
            .environment(\.locale, settings.locale)
            .environment(\.modelContext, context)
            .environment(mail)
            .environment(settings)
            .environment(calendar)
            .environment(lookup)
    }

    // MARK: Unsubscribe

    /// The way out of the sender's list, when the e-mail offers one. Not in Junk: an answer only tells a stranger that
    /// the address is read.
    private var unsubscribe: Unsubscribe? {
        guard !message.isOutgoing, message.mailboxRole != MailboxRole.junk.rawValue else { return nil }
        if let stored = message.unsubscribe, let list = Unsubscribe(stored: stored) { return list }
        return ready?.unsubscribe.map { Unsubscribe(way: .page($0), page: $0) }
    }

    @ViewBuilder
    private var unsubscribeLink: some View {
        if let list = unsubscribe {
            if unsubscribed.contains(message.uid) {
                Label("Unsubscribed", systemImage: "checkmark")
                    .font(.footnote).foregroundStyle(theme.secondaryText)
            } else {
                Button { askUnsubscribe = true } label: {
                    Text("Unsubscribe").font(.footnote.weight(.medium)).foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
                .lineLimit(1)
                .fixedSize()
                .confirmationDialog(Text("Unsubscribe from “\(message.senderDisplay)”?"), isPresented: $askUnsubscribe,
                                    titleVisibility: .visible) {
                    Button("Unsubscribe") { leaveList(list) }
                } message: {
                    switch list.way {
                    case .oneClick: Text("Nameh asks the sender's server (\(list.target)) to take you off the list.")
                    case .mail: Text("Nameh sends a short e-mail to \(list.target) from this account.")
                    case .page: Text("The sender's page (\(list.target)) opens in the browser. Finish there.")
                    }
                }
            }
        }
    }

    private func leaveList(_ list: Unsubscribe) {
        let (uid, accountID) = (message.uid, message.accountID)
        func open(_ page: URL?) {
            guard let page else { toast = String(localized: "The sender did not accept the request."); return }
            UIApplication.shared.open(page)
        }
        switch list.way {
        case .page(let page): open(page)
        case .oneClick(let url):
            Task {
                if await Unsubscribe.post(to: url) {
                    unsubscribed.insert(uid)
                    toast = String(localized: "You are off the list. It can take a few days until no more e-mails come.")
                } else {
                    // Some servers only have the page.
                    open(list.page)
                }
            }
        case .mail(let to, let subject, let body):
            guard let account = mail.accounts().first(where: { $0.id == accountID }) else { return }
            let out = OutgoingMessage(from: account.email, fromName: account.displayName, to: [to], subject: subject, body: body)
            Task {
                do {
                    try await mail.send(out, accountID: accountID)
                    unsubscribed.insert(uid)
                    toast = String(localized: "You are off the list. It can take a few days until no more e-mails come.")
                } catch {
                    errorText = error.localizedDescription
                }
            }
        }
    }

    /// Signature state and the button for the technical details, small and out of the way.
    @ViewBuilder
    private var headerBadges: some View {
        let info = mail.technical[message.uid]
        if let signature = info?.signature {
            Button { showTechnical = true } label: {
                Image(systemName: signature.symbol)
                    .font(.footnote)
                    .foregroundStyle(signature.color)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(signature.title))
            .help(Text(signature.title))
        }
        if info?.encrypted == true {
            Image(systemName: "lock.fill").font(.footnote).foregroundStyle(theme.secondaryText)
                .accessibilityLabel(Text("Encrypted"))
        }
        Button { showTechnical = true } label: {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.caption2.weight(.semibold))
                .padding(5)
                .background(theme.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.secondaryText)
        .accessibilityLabel(Text("Technical details"))
        .help(Text("Technical details"))
    }

    private func addressRow(_ label: String, _ addresses: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: label).font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
                .frame(minWidth: 34, alignment: .leading)
            Text(verbatim: addresses.joined(separator: ", "))
                .font(.footnote)
                .textSelection(.enabled)
        }
    }

    // MARK: Cards

    private var translatedLabel: some View {
        HStack {
            Label("Translated", systemImage: "translate")
                .font(.footnote.weight(.medium))
                .foregroundStyle(theme.accent)
            Spacer()
            Button("Show original") { withAnimation { showTranslation = false; showLayoutTranslation = false } }
                .font(.footnote)
        }
    }

    private func summaryCard(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("AI summary", systemImage: "sparkles").font(.caption.weight(.bold)).textCase(.uppercase)
                Spacer()
                Button { message.aiSummary = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(Self.summaryColor.opacity(0.7))
                    .accessibilityLabel(Text("Close"))
            }
            .foregroundStyle(Self.summaryColor)
            BidiText(summary).appFont(.callout).textSelection(.enabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.summaryColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16).fill(Self.summaryColor).frame(width: 4)
        }
    }

    static let summaryColor = Color(red: 0.55, green: 0.36, blue: 0.96)
    static let notesColor = Color(red: 0.93, green: 0.66, blue: 0.0)

    private func busyRow(_ label: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(label).font(.footnote).foregroundStyle(theme.secondaryText)
        }
    }

    @ViewBuilder
    private var bodyContent: some View {
        if !message.hasBody && message.preview.isEmpty {
            HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 40)
        } else if effectiveMode == .essence {
            focusNotice("Just the point: greeting, sign-off, signature, contact details and earlier messages are hidden.")
            ReadingView(text: MailEssence.extract(sourceText), reading: reading)
        } else if effectiveMode == .conversation {
            focusNotice("Conversation view: every message of the chain in its own box.")
            ConversationView(parts: MailThread.parse(conversationSource, firstAuthor: message.senderDisplay,
                                                     firstDate: settings.format(message.date)),
                             myNames: myNames, reading: reading)
        } else if effectiveMode == .reading {
            if !showTranslation && hasPictures { picturesNote }
            let content = MailContent.cached(sourceText)
            ReadingView(text: showQuoted ? content.full : content.main, reading: reading)
            if content.hasExtras { quotedToggle(signature: content.signature != nil, quoted: content.quoted != nil) }
        } else if let ready {
            let rtl = showLayoutTranslation ? Self.rtlLanguages.contains(earlyTranslation?.target ?? message.translatedLanguage ?? "") : ready.isRTL
            if standardView || reflowed { originalViewButton }
            HTMLMessageView(html: ready.html, reading: reading, theme: theme,
                            dominantRTL: rtl, allowRemoteContent: imagesAllowed,
                            height: $webHeight, hideQuoted: ready.hasQuoted && !showQuoted,
                            layout: standardView ? .original : .reflow,
                            onReflow: { if reflowed != $0 { reflowed = $0 } }) { action, selection in
                switch action {
                case .dictionary: lookup.lookup(selection, context: message.bodyText)
                case .translate: lookup.translate(selection)
                case .speak: SpeechReader.shared.speak(selection)
                }
            }
            .frame(height: webHeight)
            if ready.hasQuoted { quotedToggle(signature: false, quoted: true) }
        } else {
            Color.clear.frame(height: 240)
        }
    }

    /// An e-mail made for a wide screen was laid out anew for this one: one tap shows it as the sender made it.
    private var originalViewButton: some View {
        Button { standardView.toggle() } label: {
            Label(standardView ? "Readable view" : "Original view",
                  systemImage: standardView ? "text.justify.leading" : "rectangle.arrowtriangle.2.inward")
                .font(.footnote.weight(.medium))
        }
        .buttonStyle(.borderless)
        .tint(theme.accent)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var isDefaultView: Bool { bodyMode == nil && readingStyleRaw == 0 && !isTranslated && !showQuoted && !standardView }

    private var isTranslated: Bool { showTranslation || showLayoutTranslation }

    private var sourceText: String { isTranslated ? translatedText : message.bodyText }
    /// The HTML keeps the chain's structure (quote levels, rules, header blocks), so the conversation view reads it first.
    private var conversationSource: String {
        if !isTranslated, let html = message.htmlBody {
            let text = MailThread.text(fromHTML: html)
            if !text.isEmpty { return text }
        }
        return sourceText
    }

    /// The account's own name and address, so my messages sit on the other side in the conversation view.
    private var myNames: [String] {
        guard let account = mail.account(message.accountID) else { return [] }
        return [account.displayName, account.email].filter { !$0.isEmpty }.map { $0.lowercased() }
    }

    private func focusNotice(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "eye")
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            Button("Show all") { withAnimation { bodyMode = nil } }.font(.footnote.weight(.semibold))
        }
        .font(.footnote)
        .foregroundStyle(theme.secondaryText)
        .padding(10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Earlier messages and the signature are folded away; one tap shows them.
    private func quotedToggle(signature: Bool, quoted: Bool) -> some View {
        Button {
            withAnimation { showQuoted.toggle() }
        } label: {
            let title: LocalizedStringKey = showQuoted ? "Hide earlier messages and signature"
                : (quoted ? "Show earlier messages" : "Show signature")
            Label(title, systemImage: showQuoted ? "chevron.up" : "ellipsis.circle")
                .font(.footnote)
        }
        .buttonStyle(.bordered)
        .tint(theme.secondaryText)
    }

    @ViewBuilder
    private var attachments: some View {
        // Pictures that are part of the text are not files the sender attached (answers and forwards still carry them).
        if let ready, let files = mail.attachments[message.uid].map({ ready.files($0) }), !files.isEmpty {
            AttachmentList(files: files)
        }
    }

    private var commentsPreview: some View {
        Button { showComments = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Your notes", systemImage: "square.and.pencil").font(.caption.weight(.bold)).textCase(.uppercase)
                    Spacer()
                    Text(message.liveComments.count, format: .number).font(.caption.weight(.bold))
                }
                .foregroundStyle(Self.notesColor)
                ForEach(message.liveComments.sorted { $0.createdAt < $1.createdAt }.suffix(2)) { comment in
                    BidiText(comment.text).font(.callout).lineLimit(2).foregroundStyle(theme.text)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.notesColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16).fill(Self.notesColor).frame(width: 4)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { showComments = true } label: { Label("Edit notes", systemImage: "pencil") }
            Button(role: .destructive) {
                for comment in Array(message.liveComments) { comment.deletedAt = .now }
                try? context.save()
            } label: { Label("Delete all notes", systemImage: "trash") }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            ForEach(Platform.isMac ? [] : settings.data.messageToolbar.filter(isAvailable)) { action in
                actionButton(action, bar: .top)
            }
        }
    }

    /// What the Mac toolbar needs to know about this e-mail.
    private var toolbarState: OpenMessageState {
        OpenMessageState(uid: message.uid,
                         isFlagged: message.isFlagged,
                         isDraft: message.mailboxRole == MailboxRole.drafts.rawValue,
                         readingMode: effectiveMode == .reading,
                         canSwitchLayout: message.htmlBody != nil && !isTranslated,
                         translated: isTranslated,
                         speaking: SpeechReader.shared.isActive,
                         hasPrevious: canStep(-1),
                         hasNext: canStep(1),
                         hasNotes: !message.liveComments.isEmpty)
    }

    /// The inbox to move an e-mail back to, when it sits in Trash or Junk.
    private var restoreTarget: RemoteMailbox? {
        guard [MailboxRole.trash.rawValue, MailboxRole.junk.rawValue].contains(message.mailboxRole) else { return nil }
        return mail.mailboxes[message.accountID]?.first { $0.role == .inbox }
    }

    private func restoreBanner(_ inbox: RemoteMailbox) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash").foregroundStyle(theme.secondaryText)
            Text(message.mailboxRole == MailboxRole.junk.rawValue
                 ? LocalizedStringKey("This e-mail is in Junk.") : LocalizedStringKey("This e-mail is in the trash."))
                .font(.callout)
            Spacer()
            Button { leave { mail.move(message, to: inbox.id) } } label: {
                Label("Move to Inbox", systemImage: "tray.and.arrow.down")
            }
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(theme.secondaryText.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var barHeight: CGFloat { settings.data.detailStyle == .both ? 54 : 50 }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            if [MailboxRole.trash.rawValue, MailboxRole.junk.rawValue].contains(message.mailboxRole),
               let inbox = mail.mailboxes[message.accountID]?.first(where: { $0.role == .inbox }) {
                Button { leave { mail.move(message, to: inbox.id) } } label: {
                    Label("Move to Inbox", systemImage: "tray.and.arrow.down")
                }
                .frame(maxWidth: .infinity)
            }
            ForEach(settings.data.bottomToolbar.filter(isAvailable)) { action in
                actionButton(action, bar: .bottom).frame(maxWidth: .infinity)
            }
            Menu {
                moreMenu
                Section {
                    Button { settingsPage = .buttons(.bottom) } label: { Label("Customize buttons…", systemImage: "slider.horizontal.3") }
                }
            } label: { Label("More", systemImage: "ellipsis.circle") }
            .frame(maxWidth: .infinity)
        }
        .labelStyle(.detailStacked)
        .font(.title3)
        .tint(theme.accent)
        .frame(height: barHeight)
        .padding(.horizontal, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// Buttons that make no sense for this message are left out.
    private func isAvailable(_ action: MessageAction) -> Bool {
        switch action {
        case .readingMode, .essence: false
        case .tags: !settings.data.mailTags.isEmpty
        case .summarize, .ai: settings.data.aiInMail
        default: true
        }
    }

    private func title(for action: MessageAction) -> LocalizedStringKey {
        if action == .reply && message.mailboxRole == MailboxRole.drafts.rawValue { return "Edit draft" }
        return action.title
    }

    /// Tap runs the action; holding the button opens its settings.
    @ViewBuilder
    private func actionButton(_ action: MessageAction, bar: MessageBar) -> some View {
        Menu {
            if let page = SettingsPage.for(action) {
                Button { settingsPage = page } label: { Label(page.title, systemImage: "gearshape") }
            }
            Button { settingsPage = .buttons(bar) } label: { Label("Customize buttons…", systemImage: "slider.horizontal.3") }
        } label: {
            Label { Text(title(for: action)) } icon: { Image(systemName: icon(for: action)) }
        } primaryAction: {
            perform(action)
        }
        .disabled((action == .previous || action == .next) && !canStep(action == .previous ? -1 : 1))
        .accessibilityLabel(Text(title(for: action)))
    }

    // MARK: Mac header

    /// Mac: the subject with reply, reply all, forward and more beside it; sender, date, To and Cc below it,
    /// all visible at once as in desktop mail programs.
    private var macHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                BidiText(message.subject.isEmpty ? String(localized: "(no subject)") : message.subject)
                    .appFont(.title2, weight: .bold)
                    .textSelection(.enabled)
                macHeaderButtons
            }
            let tags = settings.data.tags(of: message)
            if !tags.isEmpty {
                Button { showTags = true } label: { TagChips(tags: tags, small: false) }
                    .buttonStyle(.plain)
            }
            // Names and addresses are mostly Latin: they run left to right in every language.
            HStack(alignment: .top, spacing: 12) {
                Avatar(name: message.senderDisplay, email: message.fromAddress, size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: message.senderDisplay)
                            .appFont(.headline)
                            .lineLimit(1)
                        Text(verbatim: "<\(message.fromAddress)>")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .contextMenu {
                                Button { UIPasteboard.general.string = message.fromAddress } label: {
                                    Label("Copy address", systemImage: "doc.on.doc")
                                }
                            }
                        Spacer(minLength: 8)
                        unsubscribeLink
                        Text(settings.format(message.date, date: .abbreviated, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                            .fixedSize()
                        HStack(spacing: 6) { headerBadges }
                    }
                    addressLine(String(localized: "To"), message.toAddresses)
                    let cc = message.ccAddresses
                    if !cc.isEmpty { addressLine(String(localized: "Cc"), cc) }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            Divider().overlay(theme.separator).padding(.horizontal, -32)
        }
    }

    /// Reply, reply all, forward, open in a window of its own (main window only) and everything else under •••.
    private var macHeaderButtons: some View {
        HStack(spacing: 2) {
            macIconButton(message.mailboxRole == MailboxRole.drafts.rawValue ? "square.and.pencil" : "arrowshape.turn.up.left",
                          title(for: .reply)) { perform(.reply) }
            macIconButton("arrowshape.turn.up.left.2", "Reply all") { perform(.replyAll) }
            macIconButton("arrowshape.turn.up.right", "Forward") { perform(.forward) }
            if scope == "main" {
                macIconButton("arrow.up.forward.square", "Open in new window") {
                    openWindow(id: MessageWindow.sceneID, value: message.uid)
                }
            }
            Menu { moreMenu } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: 30, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("More"))
            .accessibilityLabel(Text("More"))
        }
        .font(.system(size: 15))
        .foregroundStyle(theme.accent)
        .fixedSize()
    }

    private func macIconButton(_ icon: String, _ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(Text(title))
        .accessibilityLabel(Text(title))
    }

    /// "To:" or "Cc:" with the addresses on up to two lines; the whole list in the tooltip and to copy.
    private func addressLine(_ label: String, _ addresses: [String]) -> some View {
        let all = addresses.joined(separator: ", ")
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: label + ":")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
            Text(verbatim: all.isEmpty ? "–" : all)
                .font(.footnote)
                .lineLimit(2)
                .truncationMode(.tail)
        }
        .help(Text(verbatim: all))
        .contextMenu {
            Button { UIPasteboard.general.string = all } label: { Label("Copy addresses", systemImage: "doc.on.doc") }
        }
    }

    // MARK: Floating bar

    /// Buttons shown in the floating bar right now (translate only for mail in another language).
    private var floatingActions: [MessageAction] {
        settings.data.floatingToolbar.filter(isAvailable).filter { action in
            switch action {
            case .translate: isTranslated || shouldOfferTranslation || (detectedLanguage.map { !$0.hasPrefix(settings.data.translationTarget) } ?? false)
            case .previous, .next: canStep(-1) || canStep(1)
            default: true
            }
        }
    }

    private var floatingBar: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.caption2.weight(.bold))
                .foregroundStyle(theme.secondaryText)
                .accessibilityHidden(true)
            ForEach(floatingActions) { action in
                Menu {
                    if let page = SettingsPage.for(action) {
                        Button { settingsPage = page } label: { Label(page.title, systemImage: "gearshape") }
                    }
                    Button { settingsPage = .buttons(.floating) } label: {
                        Label("Customize buttons…", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    VStack(spacing: 1) {
                        let style = settings.data.detailStyle
                        if style != .text { Image(systemName: icon(for: action)) }
                        // Language-aware: shows which language the e-mail is in.
                        if style == .icons, action == .translate, let lang = detectedLanguage, !isTranslated {
                            Text(verbatim: String(lang.prefix(2)).uppercased()).font(.caption2.weight(.bold))
                        }
                        if style != .icons {
                            Text(title(for: action))
                                .font(.system(size: style == .text ? 11 : 9, weight: .semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(width: floatingWidth, height: floatingHeight)
                    .contentShape(Rectangle())
                } primaryAction: {
                    perform(action)
                }
                .disabled((action == .previous || action == .next) && !canStep(action == .previous ? -1 : 1))
                .accessibilityLabel(Text(title(for: action)))
            }
        }
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 5)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(theme.separator.opacity(0.5), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private var floatingWidth: CGFloat { settings.data.detailStyle == .icons ? 46 : 62 }
    private var floatingHeight: CGFloat { settings.data.detailStyle == .text ? 38 : 46 }

    @ViewBuilder
    private var moreMenu: some View {
        Section {
            if message.mailboxRole == MailboxRole.drafts.rawValue {
                Button { composing = .editDraft(message) } label: { Label("Edit draft", systemImage: "square.and.pencil") }
            }
            Button { reply(all: false) } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
            Button { reply(all: true) } label: {
                Label("Reply all", systemImage: "arrowshape.turn.up.left.2")
            }
            Button { forward() } label: {
                Label("Forward", systemImage: "arrowshape.turn.up.right")
            }
        }
        Section {
            Button { askAI() } label: { Label("Ask AI about this e-mail", systemImage: "sparkles") }
            Button { summarize() } label: { Label("Summarize", systemImage: "text.badge.star") }
            Button { extractTasks() } label: { Label("Find tasks", systemImage: "checklist") }
        }
        Section {
            Button { mail.toggleFlag(message) } label: {
                Label(message.isFlagged ? "Unflag" : "Flag", systemImage: message.isFlagged ? "flag.slash" : "flag")
            }
            if canStep(-1) || canStep(1) {
                Button { perform(.previous) } label: { Label("Previous e-mail", systemImage: "chevron.up") }
                    .disabled(!canStep(-1))
                Button { perform(.next) } label: { Label("Next e-mail", systemImage: "chevron.down") }
                    .disabled(!canStep(1))
            }
        }
        Section {
            Button {
                taskDraft = TaskDraft(title: message.subject, notes: String(message.bodyText.prefix(500)),
                                      sourceUID: message.uid, sourceSubject: message.subject)
            } label: { Label("Add to tasks", systemImage: "checkmark.circle") }
            Button { perform(.report) } label: { Label("Add to report", systemImage: "chart.pie") }
            Button {
                Task { await calendar.requestAccess(); showEventEditor = true }
            } label: { Label("Add to calendar", systemImage: "calendar.badge.plus") }
            Button { showComments = true } label: { Label("Add comment", systemImage: "square.and.pencil") }
            Button { printMessage() } label: { Label("Print", systemImage: "printer") }
            Button { showTags = true } label: { Label("Tags", systemImage: "tag") }
        }
        Section {
            Button {
                let content = MailContent(isTranslated ? translatedText : message.bodyText)
                SpeechReader.shared.toggle(showQuoted ? content.full : content.main)
            } label: {
                Label("Read aloud", systemImage: "speaker.wave.2")
            }
            Button { perform(.readingStyle) } label: {
                Label("Switch reading style", systemImage: "textformat.size")
            }
            if !isDefaultView {
                Button { perform(.defaultView) } label: { Label("Default view", systemImage: "arrow.counterclockwise") }
            }
            Button { perform(.conversation) } label: {
                Label(bodyMode == .conversation ? "Show all" : "Conversation view", systemImage: "bubble.left.and.bubble.right")
            }
            if message.htmlBody != nil {
                Button { standardView.toggle() } label: {
                    Label(standardView ? "Readable view" : "Original view",
                          systemImage: standardView ? "text.justify.leading" : "rectangle.arrowtriangle.2.inward")
                }
            }
            Button { reloadStandard() } label: {
                Label("Reload in standard view", systemImage: "arrow.clockwise")
            }
        }
        Section {
            Button { mail.setRead(message, false) } label: { Label("Mark as unread", systemImage: "envelope.badge") }
            if let boxes = mail.mailboxes[message.accountID], !boxes.isEmpty {
                Menu {
                    ForEach(boxes.filter { $0.id != message.mailbox }) { box in
                        Button { leave { mail.move(message, to: box.id) } } label: { box.title }
                    }
                } label: { Label("Move to…", systemImage: "folder") }
            }
            Button { leave { mail.archive(message) } } label: { Label("Archive", systemImage: "archivebox") }
            Button(role: .destructive) { leave { mail.delete(message) } } label: { Label("Delete", systemImage: "trash") }
            Picker(selection: Binding(get: { settings.data.afterRemoval }, set: { settings.data.afterRemoval = $0 })) {
                ForEach(AfterRemoval.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("After deleting", systemImage: "arrow.turn.down.right")
            }
            .pickerStyle(.menu)
        }
    }

    // MARK: Actions

    private func icon(for action: MessageAction) -> String {
        switch action {
        case .flag: message.isFlagged ? "flag.fill" : "flag"
        case .comments: message.liveComments.isEmpty ? "square.and.pencil" : "square.and.pencil.circle.fill"
        case .readAloud: SpeechReader.shared.isActive ? "stop.circle" : "speaker.wave.2"
        case .readingMode: effectiveMode == .reading ? "doc.richtext" : "text.magnifyingglass"
        case .translate: "translate"
        case .essence: bodyMode == .essence ? "scope" : action.icon
        default: action.icon
        }
    }

    private func perform(_ action: MessageAction) {
        switch action {
        case .readAloud:
            if SpeechReader.shared.isActive { SpeechReader.shared.stop(); return }
            if bodyMode == .essence { SpeechReader.shared.speak(MailEssence.extract(sourceText)); return }
            let content = MailContent(sourceText)
            SpeechReader.shared.speak(showQuoted ? content.full : content.main)
        case .readingMode:
            bodyMode = effectiveMode == .reading ? .original : .reading
        case .translate: toggleTranslation()
        case .summarize: summarize()
        case .flag: mail.toggleFlag(message)
        case .comments: showComments = true
        case .markUnread: mail.setRead(message, false); onClose()
        case .archive: leave { mail.archive(message) }
        case .delete: leave { mail.delete(message) }
        case .move: moveTarget = removalTarget(); showMove = true
        case .task:
            taskDraft = TaskDraft(title: message.subject, notes: String(message.bodyText.prefix(500)),
                                  sourceUID: message.uid, sourceSubject: message.subject)
        case .replyAll: reply(all: true)
        case .forward: forward()
        case .reply:
            if message.mailboxRole == MailboxRole.drafts.rawValue { composing = .editDraft(message) } else { reply(all: false) }
        case .calendar: Task { await calendar.requestAccess(); showEventEditor = true }
        case .tags: showTags = true
        case .print: printMessage()
        case .readingStyle:
            readingStyleRaw = readingStyle.next.rawValue
            toast = readingStyle.title
        case .defaultView:
            withAnimation {
                bodyMode = nil
                readingStyleRaw = 0
                standardView = false
                showTranslation = false
                showLayoutTranslation = false
                showQuoted = false
            }
            toast = String(localized: "Default view")
        case .essence: withAnimation { bodyMode = bodyMode == .essence ? nil : .essence }
        case .conversation: withAnimation { bodyMode = bodyMode == .conversation ? nil : .conversation }
        case .previous: if let m = neighbor(-1) { onNavigate(m) }
        case .next: if let m = neighbor(1) { onNavigate(m) }
        case .ai: askAI()
        case .report:
            let link = ReportLink(kind: .email, ref: message.uid, title: message.subject, date: message.date, detail: message.fromName)
            reportPrefill = ReportPrefill(title: message.subject, links: [link])
        }
    }

    /// The original's pictures go with the quote; a forward also sends its files.
    private func reply(all: Bool) {
        composing = .reply(to: message, all: all, account: mail.account(message.accountID),
                           attachments: mail.attachments[message.uid] ?? [])
    }

    private func forward() {
        composing = .forward(message, account: mail.account(message.accountID), attachments: mail.attachments[message.uid] ?? [])
    }

    /// Opens a chat in the assistant about this e-mail (the same chat again next time).
    private func askAI() {
        errorText = nil
        guard aiAccess() else { return }
        NotificationRouter.shared.assistantMessageUID = message.uid
        NotificationRouter.shared.tab = .assistant
    }

    /// Prints the e-mail (or its translation) with a short header, via the system print dialog.
    private func printMessage() {
        let date = message.date.formatted(date: .long, time: .shortened)
        var header = "<h2>\(message.subject.htmlEscaped)</h2><p style='color:#555'>"
        header += "<b>\(String(localized: "From")):</b> \(message.senderDisplay.htmlEscaped) &lt;\(message.fromAddress.htmlEscaped)&gt;<br>"
        if !message.toAddresses.isEmpty {
            header += "<b>\(String(localized: "To")):</b> \(message.toAddresses.joined(separator: ", ").htmlEscaped)<br>"
        }
        header += "<b>\(String(localized: "Date")):</b> \(date.htmlEscaped)</p><hr>"
        let body: String
        if showLayoutTranslation, let html = message.translatedHTML ?? earlyTranslation?.html {
            body = html
        } else if showTranslation, let t = message.translatedText {
            body = "<div style='white-space:pre-wrap'>\(t.htmlEscaped)</div>"
        } else if let html = message.htmlBody {
            body = html
        } else {
            body = "<div style='white-space:pre-wrap'>\(message.bodyText.htmlEscaped)</div>"
        }
        let page = "<html><head><meta charset='utf-8'><style>body{font-family:-apple-system,'Vazirmatn',sans-serif;font-size:12pt}</style></head><body dir='auto'>\(header)\(body)</body></html>"
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = message.subject.isEmpty ? "Nameh" : message.subject
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printFormatter = UIMarkupTextPrintFormatter(markupText: page)
        controller.present(animated: true)
    }

    static let rtlLanguages: Set<String> = ["fa", "ar", "he", "ur", "ps", "ku"]

    /// Loads the e-mail again from the server and shows it as its sender made it: no reading settings, no
    /// translation, nothing folded away.
    private func reloadStandard() {
        withAnimation {
            standardView = true
            bodyMode = nil
            readingStyleRaw = 0
            showTranslation = false
            showLayoutTranslation = false
            showQuoted = true
        }
        Task { await mail.loadBody(message) }
        toast = String(localized: "Standard view")
    }

    /// First tap: the translation (in the e-mail's own layout when it has one). Second: the original again.
    private func toggleTranslation() {
        if showTranslation || showLayoutTranslation {
            withAnimation { showTranslation = false; showLayoutTranslation = false }
            return
        }
        let target = settings.data.translationTarget
        if message.htmlBody != nil {
            if message.translatedHTML != nil && message.translatedLanguage == target || earlyTranslation?.target == target {
                withAnimation { showLayoutTranslation = true }
            } else {
                translateLayout(to: target)
            }
            return
        }
        if message.translatedText != nil, message.translatedLanguage == target { withAnimation { showTranslation = true }; return }
        translatePlain(to: target)
    }

    /// Translates only the text between the HTML tags, so tables, colours and pictures stay where they were.
    /// The e-mail itself comes first and is shown at once; the earlier e-mails folded away below it follow.
    private func translateLayout(to target: String) {
        guard let html = message.htmlBody else { return }
        errorText = nil
        early = nil
        busy = "Translating…"
        let translator = TranslationService.shared.defaultTranslator
        let message = message
        Task {
            let segments = await Task.detached(priority: .userInitiated) { HTMLTranslation.segments(html) }.value
            guard message.isLive else { return }
            guard !segments.isEmpty else { translatePlain(to: target); return }
            if translator?.kind == .apple {
                pendingSegments = segments
                appleRequest = AppleTranslationRequest(text: HTMLTranslation.joined(segments), target: target)
                return
            }
            var pieces = segments.texts
            let first = showQuoted ? pieces.count : HTMLTranslation.visibleCount(segments)
            do {
                let text = try await TranslationService.shared.translate(pieces: Array(segments.texts[..<first]), to: target, using: translator)
                pieces = text + segments.texts[first...]
                guard let page = await translatedPage(segments, pieces, target: target), message.isLive else { return }
                if first < pieces.count {
                    early = EarlyTranslation(uid: message.uid, target: target, html: page.html, text: page.text)
                    withAnimation { showLayoutTranslation = true }
                    busy = "Translating the earlier messages…"
                    if message.translatedLanguage != target { message.translatedHTML = nil; message.translatedText = nil }
                    let rest = try await TranslationService.shared.translate(pieces: Array(segments.texts[first...]), to: target, using: translator)
                    pieces = text + rest
                    guard let whole = await translatedPage(segments, pieces, target: target), message.isLive else { return }
                    store(whole, target: target, in: message)
                } else {
                    store(page, target: target, in: message)
                    withAnimation { showLayoutTranslation = true }
                }
                busy = nil
            } catch HTMLTranslation.Failure.mismatch where earlyTranslation == nil {
                // The service gave back more or fewer texts than it got: the plain translation still works.
                translatePlain(to: target)
            } catch {
                errorText = error.localizedDescription
                busy = nil
            }
        }
    }

    /// Puts the translated pieces into the layout, off the main thread. Pieces that do not fit give nil.
    private func translatedPage(_ segments: HTMLTranslation.Segments, _ pieces: [String],
                                target: String) async -> (html: String, text: String)? {
        await Task.detached(priority: .userInitiated) {
            guard let html = try? HTMLTranslation.rebuild(segments, translated: pieces) else { return nil }
            let styled = HTMLTranslation.styled(html, target: target)
            return (html: styled, text: styled.strippedHTML)
        }.value
    }

    private func translatePlain(to target: String) {
        errorText = nil
        busy = "Translating…"
        let translator = TranslationService.shared.defaultTranslator
        if translator?.kind == .apple {
            appleRequest = AppleTranslationRequest(text: message.bodyText, target: target)
        } else {
            let text = message.bodyText
            Task {
                do { storeTranslation(try await TranslationService.shared.translate(text, to: target, using: translator)) }
                catch { errorText = error.localizedDescription }
                busy = nil
            }
        }
    }

    /// Apple's translator answered: put the pieces back into the layout, or show the plain translation.
    private func appleTranslated(_ text: String) {
        guard let segments = pendingSegments else { storeTranslation(text); return }
        pendingSegments = nil
        let target = settings.data.translationTarget
        let message = message
        Task {
            if let lines = HTMLTranslation.split(text, count: segments.texts.count),
               let page = await translatedPage(segments, lines, target: target) {
                guard message.isLive else { return }
                store(page, target: target, in: message)
                withAnimation { showLayoutTranslation = true }
            } else {
                translatePlain(to: target)
            }
        }
    }

    private func store(_ page: (html: String, text: String), target: String, in message: MailMessage) {
        message.translatedHTML = page.html
        message.translatedText = page.text
        message.translatedLanguage = target
        try? context.save()
    }

    private func storeTranslation(_ text: String) {
        message.translatedText = text
        message.translatedHTML = nil
        message.translatedLanguage = settings.data.translationTarget
        try? context.save()
        withAnimation { showTranslation = true }
    }

    /// False (and shows the no-access note) when the AI may not read this account's e-mails.
    private func aiAccess() -> Bool {
        let allowed = settings.aiAllowed(message.accountID)
        withAnimation { aiBlocked = !allowed }
        return allowed
    }

    private var aiBlockedNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text("AI has no access to this account's e-mails.")
            Spacer(minLength: 4)
            Button("Settings") { NotificationRouter.shared.accountSettingsID = message.accountID }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.accent)
            Button { withAnimation { aiBlocked = false } } label: { Image(systemName: "xmark") }
                .foregroundStyle(theme.secondaryText)
        }
        .font(.footnote)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
        .buttonStyle(.plain)
    }

    private func summarize() {
        errorText = nil
        guard aiAccess() else { return }
        busy = "Summarizing…"
        Task {
            do { message.aiSummary = try await AIService.shared.summarize(message, language: settings.summaryLanguageCode) }
            catch { errorText = error.localizedDescription }
            busy = nil
        }
    }

    /// The e-mail to show once this one leaves the list (delete, archive, move), as chosen in the menu.
    private func removalTarget() -> MailMessage? {
        switch settings.data.afterRemoval {
        case .previous: neighbor(-1) ?? neighbor(1)
        case .next: neighbor(1) ?? neighbor(-1)
        case .list: nil
        }
    }

    private func go(to target: MailMessage?) {
        if let target { onNavigate(target) } else { onClose() }
    }

    /// Removes the e-mail from the list and opens the previous / next one instead of going back to the list.
    private func leave(_ remove: () -> Void) {
        let target = removalTarget()
        remove()
        go(to: target)
    }

    private func extractTasks() {
        errorText = nil
        guard aiAccess() else { return }
        busy = "Looking for tasks…"
        Task {
            do {
                let found = try await AIService.shared.extractTasks(from: message, language: settings.workLanguageCode)
                for item in found {
                    let task = TaskItem(title: item.title, notes: item.notes ?? "", dueDate: item.due,
                                        sourceMessageUID: message.uid, sourceSubject: message.subject)
                    context.insert(task)
                    if settings.data.syncTasksToReminders {
                        task.reminderID = try? calendar.addReminder(title: task.title, notes: task.notes, due: task.dueDate)
                    }
                }
                try? context.save()
                toast = found.isEmpty ? String(localized: "No tasks found") : String(localized: "\(found.count) tasks added")
            } catch { errorText = error.localizedDescription }
            busy = nil
        }
    }
}

// MARK: - Comments

struct CommentsSheet: View {
    @Bindable var message: MailMessage
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(SettingsStore.self) private var settings
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        if message.isLive { content } else { GoneMessageView() }
    }

    private var content: some View {
        NavigationStack {
            List {
                if message.liveComments.isEmpty {
                    Text("Private notes about this e-mail. Only you can see them.")
                        .font(.footnote).foregroundStyle(theme.secondaryText)
                }
                ForEach(message.liveComments.sorted { $0.createdAt < $1.createdAt }) { comment in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            BidiText(comment.text)
                            Text(settings.format(comment.createdAt)).font(.caption).foregroundStyle(theme.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button(role: .destructive) { delete(comment) } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Delete"))
                    }
                    .listRowBackground(theme.surface)
                    .contextMenu {
                        Button { UIPasteboard.general.string = comment.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { draft = comment.text; context.delete(comment); try? context.save(); focused = true } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { delete(comment) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions {
                        Button(role: .destructive) { delete(comment) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
                let deleted = message.comments.filter { $0.deletedAt != nil }.sorted { ($0.deletedAt ?? .now) > ($1.deletedAt ?? .now) }
                if !deleted.isEmpty {
                    Section {
                        ForEach(deleted) { comment in
                            HStack {
                                BidiText(comment.text).foregroundStyle(theme.secondaryText).lineLimit(2)
                                Button {
                                    withAnimation { comment.deletedAt = nil }
                                    try? context.save()
                                } label: { Image(systemName: "arrow.uturn.backward.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(Text("Restore"))
                            }
                            .listRowBackground(theme.surface)
                            .swipeActions {
                                Button(role: .destructive) { context.delete(comment); try? context.save() } label: {
                                    Label("Delete for good", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("Recently deleted")
                    }
                }
            }
            .themedList(theme)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    TextField("Write a comment", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(10)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        .environment(\.layoutDirection, draft.isRTL ? .rightToLeft : .leftToRight)
                    if settings.data.dictationEnabled { DictationButton(text: $draft, size: 20) }
                    Button { add() } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(draft.trimmed.isEmpty)
                        .accessibilityLabel(Text("Add comment"))
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { focused = message.liveComments.isEmpty }
        }
        .presentationDetents([.medium, .large])
    }

    /// Moves the note to Recently deleted; it is removed for good after the days chosen for notes.
    private func delete(_ comment: MailComment) {
        withAnimation { comment.deletedAt = .now }
        try? context.save()
    }

    private func add() {
        let comment = MailComment(text: draft.trimmed, message: message)
        context.insert(comment)
        try? context.save()
        draft = ""
    }
}

// MARK: - System event editor

struct EventEditView: UIViewControllerRepresentable {
    let store: EKEventStore
    var title: String
    var notes: String?
    /// An existing event to change (or delete) instead of a new one.
    var event: EKEvent? = nil
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.editViewDelegate = context.coordinator
        if let existing = self.event {
            controller.event = existing
            return controller
        }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.notes = notes.map { String($0.prefix(2000)) }
        let start = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
        event.startDate = start
        event.endDate = start.addingTimeInterval(3600)
        event.calendar = store.defaultCalendarForNewEvents
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onDone()
        }
    }
}

// MARK: - Settings reached by holding a button

enum SettingsPage: Identifiable {
    case translation, speech, ai, tags, undo, reading, signatures
    case buttons(MessageBar)

    var id: String {
        if case .buttons(let bar) = self { return "buttons-\(bar.rawValue)" }
        return String(describing: self)
    }

    var title: LocalizedStringKey {
        switch self {
        case .translation: "Translation settings"
        case .speech: "Read aloud settings"
        case .ai: "AI providers"
        case .tags: "Edit tags…"
        case .undo: "Undo settings"
        case .reading: "Reading settings"
        case .signatures: "Signatures"
        case .buttons: "Customize buttons…"
        }
    }

    static func `for`(_ action: MessageAction) -> SettingsPage? {
        switch action {
        case .translate: .translation
        case .readAloud: .speech
        case .summarize, .ai: .ai
        case .tags: .tags
        case .delete, .archive, .move: .undo
        case .readingMode, .readingStyle, .essence, .conversation, .defaultView: .reading
        case .reply, .replyAll, .forward: .signatures
        default: nil
        }
    }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .translation: TranslationSettingsView()
        case .speech: SpeechSettingsView()
        case .ai: AIProvidersView()
        case .tags: TagSettingsView()
        case .undo: UndoSettingsView()
        case .reading: ReadingSettingsView()
        case .signatures: SignaturesSettingsView()
        case .buttons(let bar): MessageToolbarSettingsView(bar: bar)
        }
    }
}
