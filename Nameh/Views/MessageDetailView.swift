import SwiftUI
import SwiftData
import EventKit
import EventKitUI

struct MessageDetailView: View {
    @Bindable var message: MailMessage
    var onClose: () -> Void = {}

    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(LookupCoordinator.self) private var lookup
    @Environment(\.theme) private var theme
    @Environment(\.modelContext) private var context

    enum BodyMode { case reading, original }
    @State private var bodyMode: BodyMode?
    @State private var showQuoted = false
    @State private var showTranslation = false
    @State private var appleRequest: AppleTranslationRequest?
    @State private var busy: LocalizedStringKey?
    @State private var errorText: String?
    @State private var toast: String?
    @State private var composing: ComposeContext?
    @State private var showComments = false
    @State private var showDetails = false
    @State private var taskDraft: TaskDraft?
    @State private var showEventEditor = false
    @State private var showReplyPrompt = false
    @State private var replyInstruction = ""
    @State private var webHeight: CGFloat = 300
    @State private var allowImagesOnce = false
    @State private var showMove = false

    private var effectiveMode: BodyMode {
        if showTranslation || message.htmlBody == nil { return .reading }
        if let bodyMode { return bodyMode }
        return settings.data.reading.alwaysReadingMode ? .reading : .original
    }

    private var detectedLanguage: String? { message.bodyText.dominantLanguageCode }

    private var shouldOfferTranslation: Bool {
        guard settings.data.offerTranslation, !showTranslation, let lang = detectedLanguage else { return false }
        return !lang.hasPrefix(settings.data.translationTarget)
    }

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if shouldOfferTranslation, let lang = detectedLanguage { translationBanner(lang) }
                if let busy { busyRow(busy) }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if let summary = message.aiSummary { summaryCard(summary) }
                if showTranslation { translatedLabel }
                bodyContent
                attachments
                if !message.comments.isEmpty { commentsPreview }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .background(theme.readingBackground.ignoresSafeArea())
        .foregroundStyle(theme.text)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .toolbarBackground(theme.surface, for: .bottomBar)
        // On iPhone the app's tab bar would cover the message toolbar, so it hides while a message is open.
        .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        .task(id: message.uid) {
            mail.setRead(message, true)
            if !message.hasBody || mail.attachments[message.uid] == nil { await mail.loadBody(message) }
        }
        .sheet(item: $composing) { ComposeView(context: $0) }
        .sheet(isPresented: $showMove) { MoveToFolderSheet(messages: [message]) { onClose() } }
        .sheet(isPresented: $showComments) { CommentsSheet(message: message) }
        .sheet(item: $taskDraft) { TaskEditorSheet(draft: $0) }
        .sheet(isPresented: $showEventEditor) {
            EventEditView(store: calendar.store, title: message.subject, notes: message.bodyText) {
                showEventEditor = false
            }
            .ignoresSafeArea()
        }
        .alert("Reply with AI", isPresented: $showReplyPrompt) {
            TextField("What should the reply say?", text: $replyInstruction)
            Button("Write") { draftReply() }
            Button("Cancel", role: .cancel) {}
        }
        .appleTranslation($appleRequest) { result in
            busy = nil
            switch result {
            case .success(let text): storeTranslation(text)
            case .failure(let error): errorText = error.localizedDescription
            }
        }
        .toast($toast)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            BidiText(message.subject.isEmpty ? String(localized: "(no subject)") : message.subject)
                .appFont(.title2, weight: .bold)
                .textSelection(.enabled)

            HStack(alignment: .center, spacing: 12) {
                Avatar(name: message.senderDisplay, email: message.fromAddress, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: message.senderDisplay).appFont(.headline)
                    Text(verbatim: message.fromAddress.isolatedLTR)
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                        .textSelection(.enabled)
                }
                Spacer()
                Text(settings.format(message.date, date: .abbreviated, time: .shortened))
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.trailing)
            }

            DisclosureGroup(isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: 6) {
                    addressRow("To", message.toAddresses)
                    if !message.ccAddresses.isEmpty { addressRow("Cc", message.ccAddresses) }
                }
                .padding(.top, 6)
            } label: {
                Text("Details").font(.footnote).foregroundStyle(theme.secondaryText)
            }
            .tint(theme.secondaryText)
            Divider().overlay(theme.separator)
        }
    }

    private func addressRow(_ label: LocalizedStringKey, _ addresses: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
            Text(verbatim: addresses.map(\.isolatedLTR).joined(separator: ", "))
                .font(.footnote)
                .textSelection(.enabled)
        }
    }

    // MARK: Cards

    private func translationBanner(_ language: String) -> some View {
        Card {
            HStack(spacing: 12) {
                Image(systemName: "translate").font(.title3).foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Written in \(settings.languageName(language))").font(.subheadline.weight(.semibold))
                    Text("Translate to \(settings.languageName(settings.data.translationTarget))?")
                        .font(.footnote).foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Button("Translate") { toggleTranslation() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private var translatedLabel: some View {
        HStack {
            Label("Translated", systemImage: "translate")
                .font(.footnote.weight(.medium))
                .foregroundStyle(theme.accent)
            Spacer()
            Button("Show original") { showTranslation = false }
                .font(.footnote)
        }
    }

    private func summaryCard(_ summary: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Summary", systemImage: "sparkles").font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                    Spacer()
                    Button { message.aiSummary = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(theme.secondaryText)
                        .accessibilityLabel(Text("Close"))
                }
                BidiText(summary).appFont(.callout).textSelection(.enabled)
            }
        }
    }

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
        } else if effectiveMode == .reading {
            let content = MailContent(showTranslation ? (message.translatedText ?? "") : message.bodyText)
            ReadingView(text: showQuoted ? content.full : content.main)
            if content.hasExtras { quotedToggle(signature: content.signature != nil, quoted: content.quoted != nil) }
        } else if let html = message.htmlBody {
            let allowRemote = settings.data.loadRemoteImages || allowImagesOnce
            let hasQuoted = HTMLComposer.hasQuotedParts(html)
            HTMLMessageView(html: html, reading: settings.data.reading, theme: theme,
                            dominantRTL: message.bodyText.isRTL, allowRemoteContent: allowRemote,
                            height: $webHeight, hideQuoted: hasQuoted && !showQuoted) { action, selection in
                switch action {
                case .dictionary: lookup.lookup(selection, context: message.bodyText)
                case .translate: lookup.translate(selection)
                case .speak: SpeechReader.shared.speak(selection)
                }
            }
            .frame(height: webHeight)
            if hasQuoted { quotedToggle(signature: false, quoted: true) }
            if !allowRemote, html.range(of: "<img", options: .caseInsensitive) != nil {
                Button { allowImagesOnce = true } label: {
                    Label("Load remote images", systemImage: "photo")
                }
                .font(.footnote)
                .buttonStyle(.bordered)
            }
        }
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
        if let files = mail.attachments[message.uid], !files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Attachments").font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
                ForEach(files) { file in
                    if let url = file.fileURL {
                        ShareLink(item: url) {
                            Label(file.filename, systemImage: "paperclip")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
        }
    }

    private var commentsPreview: some View {
        Button { showComments = true } label: {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Comments", systemImage: "text.bubble").font(.subheadline.weight(.semibold))
                    ForEach(message.comments.sorted { $0.createdAt < $1.createdAt }.suffix(2)) { comment in
                        BidiText(comment.text).font(.callout).lineLimit(2)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            ForEach(settings.data.messageToolbar) { action in
                if action != .readingMode || message.htmlBody != nil {
                    Button { perform(action) } label: { Image(systemName: icon(for: action)) }
                        .accessibilityLabel(Text(action.title))
                }
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if [MailboxRole.trash.rawValue, MailboxRole.junk.rawValue].contains(message.mailboxRole),
               let inbox = mail.mailboxes[message.accountID]?.first(where: { $0.role == .inbox }) {
                Button { mail.move(message, to: inbox.id); onClose() } label: {
                    Label("Move to Inbox", systemImage: "tray.and.arrow.down")
                }
                Spacer()
            }
            if message.mailboxRole == MailboxRole.drafts.rawValue {
                Button { composing = .editDraft(message) } label: {
                    Label("Edit draft", systemImage: "square.and.pencil")
                }
            } else {
                Button { composing = .reply(to: message, all: false, account: mail.account(message.accountID)) } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
            }
            Spacer()
            Button { toggleTranslation() } label: {
                Label("Translate", systemImage: "translate")
            }
            Spacer()
            Menu {
                Button { summarize() } label: { Label("Summarize", systemImage: "text.badge.star") }
                Button { showReplyPrompt = true } label: { Label("Reply with AI", systemImage: "wand.and.stars") }
                Button { extractTasks() } label: { Label("Find tasks", systemImage: "checklist") }
            } label: {
                Label("AI", systemImage: "sparkles")
            }
            Spacer()
            Menu { moreMenu } label: { Label("More", systemImage: "ellipsis.circle") }
        }
    }

    @ViewBuilder
    private var moreMenu: some View {
        Section {
            Button { composing = .reply(to: message, all: true, account: mail.account(message.accountID)) } label: {
                Label("Reply all", systemImage: "arrowshape.turn.up.left.2")
            }
            Button { composing = .forward(message, account: mail.account(message.accountID)) } label: {
                Label("Forward", systemImage: "arrowshape.turn.up.right")
            }
        }
        Section {
            Button {
                taskDraft = TaskDraft(title: message.subject, notes: String(message.bodyText.prefix(500)),
                                      sourceUID: message.uid, sourceSubject: message.subject)
            } label: { Label("Convert to task", systemImage: "checkmark.circle") }
            Button {
                Task { await calendar.requestAccess(); showEventEditor = true }
            } label: { Label("Add to calendar", systemImage: "calendar.badge.plus") }
            Button { showComments = true } label: { Label("Add comment", systemImage: "text.bubble") }
        }
        Section {
            Button {
                let content = MailContent(showTranslation ? (message.translatedText ?? "") : message.bodyText)
                SpeechReader.shared.toggle(showQuoted ? content.full : content.main)
            } label: {
                Label("Read aloud", systemImage: "speaker.wave.2")
            }
            if message.htmlBody != nil && !showTranslation {
                Button { bodyMode = effectiveMode == .reading ? .original : .reading } label: {
                    effectiveMode == .reading
                        ? Label("Original layout", systemImage: "doc.richtext")
                        : Label("Reading mode", systemImage: "text.alignright")
                }
            }
        }
        Section {
            Button { mail.setRead(message, false) } label: { Label("Mark as unread", systemImage: "envelope.badge") }
            if let boxes = mail.mailboxes[message.accountID], !boxes.isEmpty {
                Menu {
                    ForEach(boxes.filter { $0.id != message.mailbox }) { box in
                        Button { mail.move(message, to: box.id); onClose() } label: { box.title }
                    }
                } label: { Label("Move to…", systemImage: "folder") }
            }
            Button { mail.archive(message); onClose() } label: { Label("Archive", systemImage: "archivebox") }
            Button(role: .destructive) { mail.delete(message); onClose() } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: Actions

    private func icon(for action: MessageAction) -> String {
        switch action {
        case .flag: message.isFlagged ? "flag.fill" : "flag"
        case .comments: message.comments.isEmpty ? "text.bubble" : "text.bubble.fill"
        case .readAloud: SpeechReader.shared.isActive ? "stop.circle" : "speaker.wave.2"
        case .readingMode: effectiveMode == .reading ? "doc.richtext" : "text.alignright"
        case .translate: showTranslation ? "translate" : "character.bubble"
        default: action.icon
        }
    }

    private func perform(_ action: MessageAction) {
        switch action {
        case .readAloud:
            if SpeechReader.shared.isActive { SpeechReader.shared.stop(); return }
            let content = MailContent(showTranslation ? (message.translatedText ?? "") : message.bodyText)
            SpeechReader.shared.speak(showQuoted ? content.full : content.main)
        case .readingMode:
            bodyMode = effectiveMode == .reading ? .original : .reading
        case .translate: toggleTranslation()
        case .summarize: summarize()
        case .flag: mail.toggleFlag(message)
        case .comments: showComments = true
        case .markUnread: mail.setRead(message, false); onClose()
        case .archive: mail.archive(message); onClose()
        case .delete: mail.delete(message); onClose()
        case .move: showMove = true
        case .task:
            taskDraft = TaskDraft(title: message.subject, notes: String(message.bodyText.prefix(500)),
                                  sourceUID: message.uid, sourceSubject: message.subject)
        case .replyAll: composing = .reply(to: message, all: true, account: mail.account(message.accountID))
        case .forward: composing = .forward(message, account: mail.account(message.accountID))
        case .reply: composing = .reply(to: message, all: false, account: mail.account(message.accountID))
        case .calendar: Task { await calendar.requestAccess(); showEventEditor = true }
        case .ai, .previous, .next, .tags: break
        }
    }

    private func toggleTranslation() {
        if showTranslation { showTranslation = false; return }
        let target = settings.data.translationTarget
        if message.translatedText != nil, message.translatedLanguage == target { showTranslation = true; return }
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

    private func storeTranslation(_ text: String) {
        message.translatedText = text
        message.translatedLanguage = settings.data.translationTarget
        try? context.save()
        withAnimation { showTranslation = true }
    }

    private func summarize() {
        errorText = nil
        busy = "Summarizing…"
        Task {
            do { message.aiSummary = try await AIService.shared.summarize(message, language: settings.uiLanguageCode) }
            catch { errorText = error.localizedDescription }
            busy = nil
        }
    }

    private func draftReply() {
        errorText = nil
        busy = "Writing reply…"
        let instruction = replyInstruction
        Task {
            do {
                let text = try await AIService.shared.draftReply(to: message, instruction: instruction, language: nil)
                var ctx = ComposeContext.reply(to: message, all: false, account: mail.account(message.accountID))
                ctx.body = text + "\n\n" + ctx.body
                composing = ctx
                replyInstruction = ""
            } catch { errorText = error.localizedDescription }
            busy = nil
        }
    }

    private func extractTasks() {
        errorText = nil
        busy = "Looking for tasks…"
        Task {
            do {
                let found = try await AIService.shared.extractTasks(from: message, language: settings.uiLanguageCode)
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
        NavigationStack {
            List {
                if message.comments.isEmpty {
                    Text("Private notes about this e-mail. Only you can see them.")
                        .font(.footnote).foregroundStyle(theme.secondaryText)
                }
                ForEach(message.comments.sorted { $0.createdAt < $1.createdAt }) { comment in
                    VStack(alignment: .leading, spacing: 4) {
                        BidiText(comment.text)
                        Text(settings.format(comment.createdAt)).font(.caption).foregroundStyle(theme.secondaryText)
                    }
                    .listRowBackground(theme.surface)
                    .swipeActions {
                        Button(role: .destructive) {
                            context.delete(comment)
                            try? context.save()
                        } label: { Label("Delete", systemImage: "trash") }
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
            .onAppear { focused = message.comments.isEmpty }
        }
        .presentationDetents([.medium, .large])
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
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = store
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
