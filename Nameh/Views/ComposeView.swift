import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

struct ComposeContext: Identifiable {
    let id = UUID()
    var accountID: UUID?
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var body = ""
    var inReplyTo: String?
    /// Open the "Write with AI" sheet as soon as the composer appears.
    var startWithAI = false
    /// The message being answered or forwarded, given to the AI as context.
    var originalText: String?
    /// Files already attached (when a message comes back after Undo send).
    var attachments: [OutgoingPart] = []
    /// Came back after Undo send: the text already has its signature.
    var restored = false
    /// A forward; with `aiForward` the AI writes the note once recipients are entered.
    var isForward = false
    var aiForward = false

    @MainActor static func reply(to m: MailMessage, all: Bool, account: MailAccount?) -> ComposeContext {
        var c = ComposeContext()
        c.accountID = m.accountID
        c.to = m.fromAddress
        if all {
            let me = account?.email.lowercased() ?? ""
            c.cc = (m.toAddresses + m.ccAddresses)
                .filter { $0.lowercased() != me && $0.lowercased() != m.fromAddress.lowercased() }
                .joined(separator: ", ")
        }
        c.subject = m.subject.lowercased().hasPrefix("re:") ? m.subject : "Re: \(m.subject)"
        c.inReplyTo = m.messageIDHeader
        c.body = "\n\n" + quote(m)
        c.originalText = AIService.describe(m)
        return c
    }

    @MainActor static func forward(_ m: MailMessage, account: MailAccount?) -> ComposeContext {
        var c = ComposeContext()
        c.accountID = m.accountID
        c.subject = m.subject.lowercased().hasPrefix("fwd:") ? m.subject : "Fwd: \(m.subject)"
        c.body = "\n\n" + QuoteHeader(for: m).forward(m) + "\n\n" + m.bodyText
        c.originalText = AIService.describe(m)
        c.isForward = true
        return c
    }

    /// Continue editing a message from the Drafts folder.
    static func editDraft(_ m: MailMessage) -> ComposeContext {
        var c = ComposeContext()
        c.accountID = m.accountID
        c.to = m.toAddresses.joined(separator: ", ")
        c.cc = m.ccAddresses.joined(separator: ", ")
        c.subject = m.subject
        c.body = m.bodyText
        return c
    }

    private static func quote(_ m: MailMessage) -> String {
        let header = QuoteHeader(for: m).reply(m)
        let quoted = m.bodyText.components(separatedBy: "\n").prefix(200).map { "> " + $0 }.joined(separator: "\n")
        return header + "\n" + quoted
    }
}

/// "On … wrote:" and the forwarded-message header in the language of the e-mail itself
/// (English, German, French, Spanish, Persian, Arabic); any other language gets the usual English form.
struct QuoteHeader {
    let lang: String

    init(for m: MailMessage) {
        let detected = m.bodyText.dominantLanguageCode ?? "en"
        lang = ["en", "de", "fr", "es", "fa", "ar"].contains(detected) ? detected : "en"
    }

    private var locale: Locale {
        Locale(identifier: ["en": "en_US", "de": "de_DE", "fr": "fr_FR", "es": "es_ES", "fa": "fa_IR", "ar": "ar"][lang] ?? "en_US")
    }

    private func date(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: locale.calendar))
    }

    func reply(_ m: MailMessage) -> String {
        let d = date(m.date), n = m.senderDisplay
        switch lang {
        case "de": return "Am \(d) schrieb \(n):"
        case "fr": return "Le \(d), \(n) a écrit :"
        case "es": return "El \(d), \(n) escribió:"
        case "fa": return "در \(d)، \(n) نوشت:"
        case "ar": return "في \(d)، كتب \(n):"
        default: return "On \(d), \(n) wrote:"
        }
    }

    func forward(_ m: MailMessage) -> String {
        let labels: (title: String, from: String, date: String, subject: String, to: String)
        switch lang {
        case "de": labels = ("Weitergeleitete Nachricht", "Von", "Datum", "Betreff", "An")
        case "fr": labels = ("Message transféré", "De", "Date", "Objet", "À")
        case "es": labels = ("Mensaje reenviado", "De", "Fecha", "Asunto", "Para")
        case "fa": labels = ("پیام بازارسال‌شده", "از", "تاریخ", "موضوع", "به")
        case "ar": labels = ("رسالة معاد توجيهها", "من", "التاريخ", "الموضوع", "إلى")
        default: labels = ("Forwarded message", "From", "Date", "Subject", "To")
        }
        var lines = ["---------- \(labels.title) ---------",
                     "\(labels.from): \(m.senderDisplay) <\(m.fromAddress)>",
                     "\(labels.date): \(date(m.date))",
                     "\(labels.subject): \(m.subject)"]
        if !m.toAddresses.isEmpty { lines.append("\(labels.to): \(m.toAddresses.prefix(10).joined(separator: ", "))") }
        return lines.joined(separator: "\n")
    }
}

struct ComposeView: View {
    @State private var draft: ComposeContext
    @Query(sort: \MailAccount.sortOrder) private var accounts: [MailAccount]
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeComposer) private var closeComposer
    @Environment(\.layoutDirection) private var layoutDirection

    @State private var editor = RichTextController()
    @State private var showCc = false
    @State private var sending = false
    @State private var savingDraft = false
    @State private var draftSaved = false
    @State private var errorText: String?
    @State private var aiBusy = false
    @State private var showAISheet = false
    @State private var undoSnapshot: NSAttributedString?
    @State private var confirmCancel = false
    @State private var attachments: [OutgoingPart] = []
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var pickContactsFor: Field?
    /// The signature block currently in the text ("-- \n…"), so another one can replace it.
    @State private var insertedSignature: String?
    @State private var managingSignatures = false
    @Environment(\.modelContext) private var modelContext
    @FocusState private var focus: Field?

    enum Field { case to, cc, bcc, subject }

    init(context: ComposeContext) {
        _draft = State(initialValue: context)
        _attachments = State(initialValue: context.attachments)
    }

    private var account: MailAccount? {
        accounts.first { $0.id == draft.accountID } ?? accounts.first
    }

    /// True while the user has not written anything of their own yet.
    private var ownTextEmpty: Bool {
        _ = editor.revision
        return splitBody().own.trimmed.isEmpty && !editor.hasImages
    }

    private var hasContent: Bool {
        _ = editor.revision
        return !draft.to.trimmed.isEmpty || !draft.subject.trimmed.isEmpty || !ownTextEmpty || !attachments.isEmpty
    }

    var body: some View {
        composer.countsAsComposer()
    }

    /// Closes the sheet, or the window on the Mac.
    private func close() {
        if let closeComposer { closeComposer() } else { dismiss() }
    }

    private var composer: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    if ownTextEmpty && !aiBusy { if draft.isForward { forwardAICard } else { startWithAICard } }
                    if aiBusy {
                        HStack(spacing: 10) { ProgressView(); Text("Writing…").foregroundStyle(theme.secondaryText) }
                            .padding()
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange).padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !attachments.isEmpty { attachmentList }
                    RichTextEditor(controller: editor, initialText: draft.body)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.readingBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    if editor.isFocused {
                        FormattingBar(controller: editor, onPhoto: { showPhotos = true }, onAttach: { showFiles = true }) {
                            aiMenu
                            signatureMenu
                        }
                    } else {
                        bottomBar
                    }
                }
            }
            .navigationTitle(draft.subject.isEmpty ? Text("New message") : Text(verbatim: draft.subject))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasContent { confirmCancel = true } else { close() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView()
                    } else {
                        Button { Task { await send() } } label: { Image(systemName: "paperplane.fill") }
                            .disabled(draft.to.trimmed.isEmpty || account == nil)
                            .accessibilityLabel(Text("Send"))
                    }
                }
            }
            .confirmationDialog("Save this message as a draft?", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Save draft") { Task { if await saveDraft() { close() } } }
                Button("Delete", role: .destructive) { close() }
                Button("Keep editing", role: .cancel) {}
            }
            .sheet(isPresented: $showAISheet) {
                AIWriteSheet(hasDraft: !ownTextEmpty, isReply: draft.originalText != nil) { description, tone, language in
                    runCompose(description: description, tone: tone, language: language)
                }
                .presentationDetents([.medium, .large])
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                            editor.insertImage(image)
                        }
                    }
                    photoItems = []
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { addFiles(urls) }
            }
            .sheet(isPresented: Binding(get: { pickContactsFor != nil }, set: { if !$0 { pickContactsFor = nil } })) {
                ContactPicker { emails in
                    if let field = pickContactsFor { addPicked(emails, to: field) }
                    pickContactsFor = nil
                }
                .ignoresSafeArea()
            }
            .task {
                if ContactBook.shared.authorization == .notDetermined {
                    await ContactBook.shared.requestAccess(context: modelContext)
                } else {
                    ContactBook.shared.loadIfNeeded(context: modelContext)
                }
            }
            .onAppear {
                // New messages, replies and forwards get the signature; drafts being continued already have theirs.
                if !draft.restored, let signature = automaticSignature,
                   draft.body.isEmpty || (settings.data.signatureInReplies && draft.originalText != nil) {
                    DispatchQueue.main.async { insertSignature(signature) }
                }
                if draft.aiForward {
                    focus = .to
                } else if draft.startWithAI {
                    draft.startWithAI = false
                    showAISheet = true
                } else if draft.to.isEmpty {
                    focus = .to
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editor.textView?.becomeFirstResponder() }
                }
            }
            .onChange(of: editor.revision) { draftSaved = false }
            // Forward with AI: write the note when the user leaves the To field with recipients in it.
            .onChange(of: focus) { old, new in
                if draft.aiForward, old == .to, new != .to, draft.to.contains("@"), ownTextEmpty, !aiBusy { runForwardNote() }
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        VStack(spacing: 0) {
            if accounts.count > 1 {
                row("From") {
                    Picker("From", selection: Binding(get: { account?.id }, set: { draft.accountID = $0 })) {
                        ForEach(accounts) { Text(verbatim: $0.email).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            row("To") {
                addressField($draft.to, .to)
                contactButton(.to)
                Button { withAnimation { showCc.toggle() } } label: {
                    Image(systemName: showCc ? "chevron.up" : "chevron.down").font(.footnote)
                }
                .accessibilityLabel(Text("Cc and Bcc"))
            }
            AddressField(text: $draft.to, focused: focus == .to)
            if showCc {
                row("Cc") { addressField($draft.cc, .cc); contactButton(.cc) }
                AddressField(text: $draft.cc, focused: focus == .cc)
                row("Bcc") { addressField($draft.bcc, .bcc); contactButton(.bcc) }
                AddressField(text: $draft.bcc, focused: focus == .bcc)
            }
            row("Subject") {
                TextField("", text: $draft.subject)
                    .focused($focus, equals: .subject)
                    .environment(\.layoutDirection, draft.subject.isEmpty ? layoutDirection : (draft.subject.isRTL ? .rightToLeft : .leftToRight))
            }
        }
    }

    /// Forward with AI: a note for the recipients, written from who they are and what is forwarded.
    private var forwardAICard: some View {
        Button {
            if draft.to.trimmed.isEmpty {
                draft.aiForward = true
                focus = .to
                errorText = String(localized: "Add the recipients first; the note is written as soon as you leave the To field.")
            } else {
                runForwardNote()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Forward with AI").font(.headline).foregroundStyle(theme.text)
                    Text("Writes a short note for the recipients, based on who they are and what you forward.")
                        .font(.caption).foregroundStyle(theme.secondaryText)
                }
                Spacer()
            }
            .padding(14)
            .background(theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .buttonStyle(.plain)
    }

    /// What is known about each recipient: name, organisation (domain) and the language of earlier e-mails.
    private func recipientInfo() -> String {
        let addresses = (draft.to + "," + draft.cc).split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " })
            .map { String($0).trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "<>")) }
            .filter { $0.contains("@") }
        let mine = account?.email.lowercased() ?? ""
        return addresses.prefix(8).map { addr -> String in
            let lower = addr.lowercased()
            var line = "- \(addr)"
            if let entry = ContactBook.shared.entries.first(where: { $0.email.lowercased() == lower }), !entry.name.isEmpty {
                line += " — name: \(entry.name)"
            }
            if let domain = lower.split(separator: "@").last {
                line += mine.hasSuffix("@" + domain) ? " — same organisation as the user" : " — organisation domain: \(domain)"
            }
            var d = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.fromAddress == lower },
                                                 sortBy: [SortDescriptor(\.date, order: .reverse)])
            d.fetchLimit = 3
            let earlier = (try? modelContext.fetch(d)) ?? []
            if let last = earlier.first {
                let name = last.senderDisplay
                if !name.isEmpty, !name.contains("@") { line += " — signs as: \(name)" }
                if let lang = last.bodyText.dominantLanguageCode { line += " — writes to the user in: \(Prompts.languageName(lang))" }
                line += " — recent subjects: " + earlier.map(\.subject).joined(separator: " | ")
            }
            return line
        }.joined(separator: "\n")
    }

    private func runForwardNote(instruction: String = "") {
        guard let original = draft.originalText else { return }
        let (_, tail) = splitBody()
        let recipients = recipientInfo()
        let subject = draft.subject
        draft.aiForward = false
        aiBusy = true
        errorText = nil
        Task {
            do {
                let note = try await AIService.shared.forwardNote(original: original, subject: subject,
                                                                  recipients: recipients, instruction: instruction)
                replaceOwnText(note, tail: tail)
            } catch {
                errorText = error.localizedDescription
            }
            aiBusy = false
        }
    }

    private var startWithAICard: some View {
        Button { showAISheet = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.originalText == nil ? "Start with AI" : "Reply with AI").font(.headline).foregroundStyle(theme.text)
                    Text("Say or type what you want; the AI writes the e-mail.")
                        .font(.caption).foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Image(systemName: "mic.fill").foregroundStyle(theme.secondaryText)
            }
            .padding(14)
            .background(theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .buttonStyle(.plain)
    }

    private var attachmentList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { file in
                    HStack(spacing: 6) {
                        Image(systemName: "doc").foregroundStyle(theme.accent)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: file.filename).font(.caption).lineLimit(1)
                            Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))
                                .font(.caption2).foregroundStyle(theme.secondaryText)
                        }
                        Button { attachments.removeAll { $0.id == file.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryText)
                        }
                        .accessibilityLabel(Text("Remove"))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(theme.surface, in: Capsule())
                }
            }
            .padding(.horizontal, 16).padding(.top, 10)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: settings.data.detailStyle == .icons ? 18 : 10) {
            aiMenu
            signatureMenu
            Button { showPhotos = true } label: { Label("Picture", systemImage: "photo") }
                .accessibilityLabel(Text("Insert picture"))
            Button { showFiles = true } label: { Label("File", systemImage: "paperclip") }
                .accessibilityLabel(Text("Attach file"))
            Button { editor.textView?.becomeFirstResponder() } label: { Label("Format", systemImage: "textformat") }
                .accessibilityLabel(Text("Formatting"))
            Spacer()
            if let undoSnapshot {
                Button { editor.restore(undoSnapshot); self.undoSnapshot = nil } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .accessibilityLabel(Text("Undo"))
            }
            Button { Task { await saveDraft() } } label: {
                if savingDraft {
                    ProgressView()
                } else {
                    Label(draftSaved ? "Saved" : "Save draft", systemImage: draftSaved ? "checkmark" : "square.and.arrow.down")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline)
                }
            }
            .disabled(savingDraft || account == nil)
        }
        .labelStyle(.detailStacked)
        .font(.system(size: 19))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var aiMenu: some View {
        Menu {
            Button { showAISheet = true } label: {
                Label(ownTextEmpty ? "Write with AI…" : "Tell the AI what to change…", systemImage: "wand.and.stars")
            }
            Divider()
            Button { runAI("Improve clarity and flow without changing the meaning.") } label: {
                Label("Improve writing", systemImage: "text.badge.checkmark")
            }
            Button { runAI("Fix spelling, grammar and punctuation only.") } label: {
                Label("Fix spelling & grammar", systemImage: "checkmark.seal")
            }
            Button { runAI("Make it more formal and polite.") } label: { Label("More formal", systemImage: "briefcase") }
            Button { runAI("Make it friendlier and warmer.") } label: { Label("Friendlier", systemImage: "face.smiling") }
            Button { runAI("Make it shorter and more direct.") } label: { Label("Shorter", systemImage: "arrow.down.right.and.arrow.up.left") }
            Button { runAI("Make it a little longer and more detailed, without inventing facts.") } label: {
                Label("Longer", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            Button { runAI("Make it more confident and persuasive, still polite.") } label: { Label("More confident", systemImage: "hand.thumbsup") }
            Button { runAI("Make it sound more apologetic and understanding.") } label: { Label("Apologetic", systemImage: "heart") }
            Menu {
                ForEach(translationLanguages, id: \.self) { code in
                    Button(settings.languageName(code)) { runAI("Translate the whole text into \(Prompts.languageName(code)).") }
                }
            } label: { Label("Translate to", systemImage: "translate") }
        } label: {
            Label("AI", systemImage: "sparkles")
        }
        .accessibilityLabel(Text("AI"))
        .disabled(aiBusy)
    }

    // MARK: Signatures

    /// The account's own signature, or the default one from the library.
    private var automaticSignature: NSAttributedString? {
        if let own = account?.signature.trimmed, !own.isEmpty { return plainSignature(own) }
        if let id = settings.data.defaultSignatureID, let sig = settings.data.signatures.first(where: { $0.id == id }),
           !sig.text.trimmed.isEmpty || sig.rich != nil {
            return formatted(sig)
        }
        return nil
    }

    private func plainSignature(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: editor.baseAttributes)
    }

    /// A library signature with its formatting and pictures.
    private func formatted(_ sig: Signature) -> NSAttributedString {
        if let data = sig.rich, let rich = RichTextController.attributed(fromRTFD: data), rich.length > 0 { return rich }
        return plainSignature(sig.text)
    }

    /// The first line of the quoted or forwarded history ("On … wrote:", "---------- Forwarded message").
    private var quoteAnchor: String {
        let lines = draft.body.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { $0.hasPrefix(">") }) {
            return i > 0 && !lines[i - 1].trimmed.isEmpty ? lines[i - 1] : lines[i]
        }
        return lines.first { $0.hasPrefix("---------- ") } ?? ""
    }

    private var signatureMenu: some View {
        Menu {
            ForEach(settings.data.signatures) { sig in
                Button { insertSignature(formatted(sig)) } label: { Text(verbatim: sig.name) }
            }
            if let own = account?.signature.trimmed, !own.isEmpty {
                Button { insertSignature(plainSignature(own)) } label: { Label("Account signature", systemImage: "person.crop.circle") }
            }
            if insertedSignature != nil {
                Button(role: .destructive) { insertSignature(nil) } label: { Label("Remove signature", systemImage: "xmark") }
            }
            Divider()
            Button { managingSignatures = true } label: { Label("Edit signatures…", systemImage: "pencil") }
        } label: {
            Label("Signature", systemImage: "signature")
        }
        .accessibilityLabel(Text("Signature"))
        .sheet(isPresented: $managingSignatures) {
            NavigationStack {
                SignaturesSettingsView()
                    .toolbar { Button("Done") { managingSignatures = false } }
            }
            .environment(settings)
            .environment(\.theme, theme)
        }
    }

    /// Puts `text` as the signature: replaces the one already there, or goes after the user's text
    /// and before quoted or forwarded history.
    private func insertSignature(_ signature: NSAttributedString?) {
        let current = editor.fullText as NSString
        let block: NSAttributedString? = signature.map { sig in
            let m = NSMutableAttributedString(string: "-- \n", attributes: editor.baseAttributes)
            m.append(sig)
            return m
        }
        if let old = insertedSignature {
            let r = current.range(of: old)
            if r.location != NSNotFound {
                if let block {
                    editor.replace(r, withAttributed: block)
                } else {
                    // Also take away the blank lines before it.
                    var start = r.location
                    while start > 0, current.character(at: start - 1) == 10 { start -= 1 }
                    editor.replace(NSRange(location: start, length: r.location + r.length - start), with: "")
                }
                insertedSignature = block?.string
                return
            }
        }
        guard let block else { insertedSignature = nil; return }
        let gap = NSAttributedString(string: "\n\n", attributes: editor.baseAttributes)
        // Before the quoted/forwarded part if there is one.
        let anchor = quoteAnchor
        let at = anchor.isEmpty ? NSNotFound : current.range(of: anchor).location
        if at != NSNotFound {
            let m = NSMutableAttributedString(attributedString: block)
            m.append(gap)
            editor.replace(NSRange(location: at, length: 0), withAttributed: m)
        } else {
            let trimmed = (current as String).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let m = NSMutableAttributedString(attributedString: gap)
            m.append(block)
            editor.replace(NSRange(location: (trimmed as NSString).length, length: current.length - (trimmed as NSString).length),
                           withAttributed: m)
        }
        insertedSignature = block.string
    }

    private func row<Content: View>(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(label).foregroundStyle(theme.secondaryText).frame(minWidth: 56, alignment: .leading)
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider().overlay(theme.separator)
        }
    }

    private func contactButton(_ field: Field) -> some View {
        Button { pickContactsFor = field } label: { Image(systemName: "person.crop.circle.badge.plus") }
            .accessibilityLabel(Text("Choose from contacts"))
    }

    private func addPicked(_ emails: [String], to field: Field) {
        func append(_ s: inout String) {
            var parts = s.components(separatedBy: CharacterSet(charactersIn: ",;")).map(\.trimmed).filter { !$0.isEmpty }
            parts += emails.filter { e in !parts.contains { $0.lowercased() == e.lowercased() } }
            s = parts.joined(separator: ", ")
        }
        switch field {
        case .to: append(&draft.to)
        case .cc: append(&draft.cc)
        case .bcc: append(&draft.bcc)
        case .subject: break
        }
    }

    private func addressField(_ text: Binding<String>, _ field: Field) -> some View {
        TextField("", text: text)
            .keyboardType(.emailAddress)
            .textContentType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: field)
            .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: AI

    /// The user's own text, and what follows it (signature, quoted history) which the AI must not touch.
    private func splitBody() -> (own: String, tail: String) {
        let content = MailContent(editor.plainText)
        let tail = [content.signature, content.quoted].compactMap { $0 }.joined(separator: "\n\n")
        let own = content.main.trimmed.hasPrefix("-- ") ? "" : content.main
        return (own, tail)
    }

    private func replaceOwnText(_ text: String, tail: String) {
        undoSnapshot = editor.snapshot()
        editor.setText(tail.isEmpty ? text : text + "\n\n" + tail)
    }

    private func runAI(_ instruction: String) {
        let (own, tail) = splitBody()
        guard !own.trimmed.isEmpty else { showAISheet = true; return }
        aiBusy = true
        errorText = nil
        Task {
            do {
                let result = try await AIService.shared.rewrite(own, instruction: instruction)
                replaceOwnText(result, tail: tail)
            } catch {
                errorText = error.localizedDescription
            }
            aiBusy = false
        }
    }

    private func runCompose(description: String, tone: String, language: String?) {
        let (own, tail) = splitBody()
        aiBusy = true
        errorText = nil
        Task {
            do {
                let result = try await AIService.shared.composeEmail(description: description, tone: tone, language: language,
                                                                     context: draft.originalText, existing: own)
                if draft.subject.trimmed.isEmpty, !result.subject.isEmpty { draft.subject = result.subject }
                replaceOwnText(result.body, tail: tail)
            } catch {
                errorText = error.localizedDescription
            }
            aiBusy = false
        }
    }

    // MARK: Files

    private func addFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            attachments.append(OutgoingPart(filename: url.lastPathComponent, mimeType: mime, data: data))
        }
        let total = attachments.reduce(0) { $0 + $1.data.count }
        if total > 20_000_000 {
            errorText = String(localized: "Attachments are larger than 20 MB; many mail servers will reject the message.")
        }
    }

    // MARK: Send / save

    private func buildMessage(_ account: MailAccount) -> OutgoingMessage {
        func list(_ s: String) -> [String] {
            s.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }).map { String($0).trimmed }.filter { $0.contains("@") }
        }
        let (html, images) = editor.export()
        var message = OutgoingMessage(from: account.email, fromName: account.displayName,
                                      to: list(draft.to), cc: list(draft.cc), bcc: list(draft.bcc),
                                      subject: draft.subject, body: editor.plainText,
                                      inReplyTo: draft.inReplyTo, references: draft.inReplyTo)
        message.htmlBody = html.isEmpty ? nil : html
        message.inlineImages = images
        message.attachments = attachments
        return message
    }

    @discardableResult
    private func saveDraft() async -> Bool {
        guard let account else { return false }
        savingDraft = true
        errorText = nil
        defer { savingDraft = false }
        do {
            try await mail.saveDraft(buildMessage(account), accountID: account.id)
            draftSaved = true
            return true
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    private func send() async {
        guard let account else { return }
        let delay = settings.data.sendDelay
        if delay > 0 {
            // Waits with a countdown so the user can take it back.
            var again = draft
            again.body = editor.plainText
            again.attachments = attachments
            again.startWithAI = false
            again.restored = true
            again.accountID = account.id
            mail.scheduleSend(buildMessage(account), accountID: account.id, delay: delay, reopen: again)
            close()
            return
        }
        sending = true
        errorText = nil
        do {
            try await mail.send(buildMessage(account), accountID: account.id)
            close()
        } catch {
            errorText = error.localizedDescription
        }
        sending = false
    }
}

// MARK: - "Write with AI" sheet

struct AIWriteSheet: View {
    var hasDraft: Bool
    var isReply: Bool
    var onWrite: (_ description: String, _ tone: String, _ language: String?) -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage("compose.aiTone") private var tone = "neutral"
    @AppStorage("compose.aiLanguage") private var language = ""
    @State private var text = ""
    @FocusState private var focused: Bool

    private static let tones: [(id: String, title: LocalizedStringKey, prompt: String)] = [
        ("neutral", "Neutral", "clear and natural"),
        ("formal", "Formal", "formal and polite"),
        ("friendly", "Friendly", "warm and friendly"),
        ("short", "Short", "brief and direct"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(isReply ? "e.g. Thank them and say I can come on Tuesday" : "e.g. Ask Sara for the March invoice, politely")
                                .foregroundStyle(theme.secondaryText)
                                .padding(.top, 8).padding(.horizontal, 5)
                        }
                        TextEditor(text: $text)
                            .focused($focused)
                            .frame(minHeight: 110)
                            .scrollContentBackground(.hidden)
                            .environment(\.layoutDirection, text.isEmpty ? (settings.data.appLanguage.isRTL ? .rightToLeft : .leftToRight)
                                                                         : (text.isRTL ? .rightToLeft : .leftToRight))
                    }
                    HStack {
                        DictationButton(text: $text, size: 26)
                        Text("Tap the microphone and speak").font(.caption).foregroundStyle(theme.secondaryText)
                    }
                } header: {
                    Text(isReply ? "What should the reply say?" : "What should the e-mail say?")
                } footer: {
                    if hasDraft { Text("The AI also uses what you have already written.") }
                }
                Section {
                    Picker("Tone", selection: $tone) {
                        ForEach(Self.tones, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    Picker("Language", selection: $language) {
                        Text("Same as my description").tag("")
                        ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                    }
                }
            }
            .navigationTitle("Write with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { Dictation.shared.stop(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Write") {
                        Dictation.shared.stop()
                        let t = Self.tones.first { $0.id == tone }?.prompt ?? "clear and natural"
                        onWrite(text.trimmed, t, language.isEmpty ? nil : language)
                        dismiss()
                    }
                    .disabled(text.trimmed.isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}
