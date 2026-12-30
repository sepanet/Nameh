import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ChatEntry: Identifiable, Codable {
    enum Kind: String, Codable { case user, assistant, tool, error }
    var id = UUID()
    let kind: Kind
    let text: String
    /// Names of files and pictures sent with a user message.
    var files: [String]? = nil
}

/// A file or picture waiting to be sent to the assistant.
struct ChatAttachment: Identifiable {
    let id = UUID()
    var name: String
    var mimeType: String
    var data: Data
    var isImage: Bool { mimeType.hasPrefix("image/") }
}

/// A saved conversation with the assistant.
struct SavedChat: Identifiable, Codable {
    var id = UUID()
    var title: String
    var updated: Date
    var entries: [ChatEntry]
    /// The e-mail this chat is about (opened with the AI button of an e-mail).
    var messageUID: String? = nil
}

/// Keeps past conversations in a JSON file in Application Support.
@MainActor @Observable
final class ChatArchive {
    static let shared = ChatArchive()
    private(set) var chats: [SavedChat] = []

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("assistant-chats.json")
    }

    init() {
        if let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([SavedChat].self, from: data) {
            chats = list
        }
    }

    func save(_ chat: SavedChat) {
        chats.removeAll { $0.id == chat.id }
        chats.insert(chat, at: 0)
        if chats.count > 200 { chats.removeLast(chats.count - 200) }
        persist()
    }

    func delete(_ ids: [UUID]) {
        chats.removeAll { ids.contains($0.id) }
        persist()
    }

    func deleteAll() { chats = []; persist() }

    /// A chat from another device (iCloud sync): added or replaced, the list stays newest first.
    func merge(_ chat: SavedChat) {
        chats.removeAll { $0.id == chat.id }
        chats.append(chat)
        chats.sort { $0.updated > $1.updated }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(chats) { try? data.write(to: url, options: .atomic) }
        CloudSync.shared.noteLocalChange([.chat])
    }
}

/// Chat with the selected AI model. It can search/read mail, manage tasks and the calendar,
/// and use every tool exposed by the user's MCP servers.
struct AssistantScreen: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(MCPManager.self) private var mcp
    @Environment(\.modelContext) private var context
    @Environment(MailStore.self) private var mail
    @Environment(\.theme) private var theme
    @State private var chatID = UUID()
    @State private var showHistory = false
    @State private var composing: ComposeContext?

    @State private var history: [AIMessage] = []
    @State private var entries: [ChatEntry] = []
    @State private var input = ""
    @State private var busy = false
    @State private var providerID: UUID?
    @FocusState private var inputFocused: Bool
    @State private var pendingFiles: [ChatAttachment] = []
    @State private var files = FileRequest()
    /// The message whose text was just copied (its button shows a tick for a moment).
    @State private var copied: UUID?
    /// Files are being dragged over the chat.
    @State private var dropTargeted = false
    /// The e-mail this chat is about, if it was opened from one.
    @State private var linkedUID: String?

    private var suggestions: [String] {
        if linkedUID != nil {
            return [String(app: "Summarize this e-mail"),
                    String(app: "What does the sender want from me?"),
                    String(app: "Are there dates, deadlines or tasks in it?"),
                    String(app: "Write a reply that says yes")]
        }
        return [String(app: "Summarize my unread e-mails from today"),
                String(app: "Which e-mails need a reply from me?"),
                String(app: "What's on my calendar tomorrow?"),
                String(app: "Suggest tasks from today's e-mails from my colleagues")]
    }

    /// The linked e-mail, looked up by its id.
    private var linkedMessage: MailMessage? {
        guard let uid = linkedUID else { return nil }
        var d = FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == uid })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    /// Opens a chat found by the search over everything.
    private func openRoutedChat() {
        let router = NotificationRouter.shared
        guard let id = router.assistantChatID else { return }
        router.assistantChatID = nil
        if let saved = ChatArchive.shared.chats.first(where: { $0.id == id }) { open(saved) }
    }

    /// Opens the chat about the e-mail the AI button was pressed on, or starts it.
    private func openPendingEmailChat() {
        let router = NotificationRouter.shared
        guard let uid = router.assistantMessageUID else { return }
        router.assistantMessageUID = nil
        if let saved = ChatArchive.shared.chats.first(where: { $0.messageUID == uid }) {
            open(saved)
        } else {
            newChat()
            linkedUID = uid
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { inputFocused = true }
    }

    var body: some View {
        Group {
            if Platform.isMac {
                // Mac: saved chats in a sidebar, the conversation beside them.
                NavigationSplitView {
                    macChatList
                        .macSolidBars(theme)
                        .macColumnWidth(min: 220, ideal: 260, max: 340)
                } detail: {
                    chat
                }
            } else {
                chat
            }
        }
        .onAppCommand(pending: [.newChat, .chatHistory]) { command in
            switch command {
            case .newChat: newChat()
            case .chatHistory: showHistory = true
            default: break
            }
        }
        .onAppear { openPendingEmailChat(); openRoutedChat() }
        .onChange(of: NotificationRouter.shared.assistantMessageUID) { openPendingEmailChat() }
        .onChange(of: NotificationRouter.shared.assistantChatID) { openRoutedChat() }
    }

    private var macChatList: some View {
        let archive = ChatArchive.shared
        return List(selection: Binding<UUID?>(get: { chatID }, set: { id in
            if let id, let saved = archive.chats.first(where: { $0.id == id }) { open(saved) }
        })) {
            Section {
                Button { newChat() } label: { Label("New chat", systemImage: "square.and.pencil") }
            }
            Section("Chat history") {
                ForEach(archive.chats) { saved in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if saved.messageUID != nil { Image(systemName: "envelope").font(.caption).foregroundStyle(theme.secondaryText) }
                            Text(verbatim: saved.title).lineLimit(2)
                        }
                        Text(saved.updated, format: .relative(presentation: .named))
                            .font(.caption).foregroundStyle(theme.secondaryText)
                    }
                    .padding(.vertical, 2)
                    .tag(saved.id)
                    .contextMenu {
                        Button(role: .destructive) {
                            archive.delete([saved.id])
                            if saved.id == chatID { newChat() }
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Assistant")
    }

    private var chat: some View {
        @Bindable var s = settings
        return NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if let m = linkedMessage { emailCard(m) }
                        if entries.isEmpty { emptyState }
                        ForEach(chatItems) { item in
                            switch item {
                            case .entry(let entry): bubble(entry).id(entry.id)
                            case .tools(let run): toolRun(run).id(run.id)
                            }
                        }
                        if busy {
                            HStack { ProgressView(); Spacer() }.padding(.horizontal).id("busy")
                        }
                    }
                    .padding()
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onTapGesture { inputFocused = false }
                .onChange(of: entries.count) {
                    if let last = entries.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }
            .background(theme.background.ignoresSafeArea())
            #if NAMEH_DEMO
            .onReceive(NotificationCenter.default.publisher(for: DemoRun.fillChat)) { n in
                entries = n.object == nil ? [] : [
                    ChatEntry(kind: .user, text: "برای جلسهٔ فردا سه نکتهٔ کوتاه بنویس."),
                    ChatEntry(kind: .assistant, text: "۱. **زمان** را از اول معلوم کنید.\n۲. برای هر موضوع یک نفر مسئول باشد.\n۳. در پایان، تصمیم‌ها را بنویسید."),
                    ChatEntry(kind: .user, text: "And in English, please."),
                    ChatEntry(kind: .assistant, text: "Start with the time you have, name one person per topic, and write down the decisions."),
                ]
            }
            #endif
            .safeAreaInset(edge: .bottom) { inputBar }
            // Files dragged onto the chat go along with the next question.
            .onDrop(of: DroppedFiles.types, isTargeted: $dropTargeted) { providers in
                guard DroppedFiles.hasFiles(providers) else { return false }
                Task {
                    for file in await DroppedFiles.load(providers) { addChatFile(name: file.name, mimeType: file.mimeType, data: file.data) }
                }
                return true
            }
            .modifier(DropHighlight(active: dropTargeted, title: "Drop to add to the question"))
            .navigationTitle("Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Model", selection: Binding(get: { providerID ?? settings.defaultAIProvider?.id },
                                                           set: { providerID = $0 })) {
                            ForEach(settings.data.aiProviders) { p in
                                Text(verbatim: "\(p.name) · \(p.model)").tag(Optional(p.id))
                            }
                        }
                        Toggle(isOn: $s.data.useMCPInAssistant) { Label("Use MCP tools", systemImage: "point.3.connected.trianglepath.dotted") }
                        Divider()
                        ModuleHelpButton(module: .assistant)
                    } label: {
                        Label("Model", systemImage: "cpu")
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel(Text("Chat history"))
                    Button { newChat() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel(Text("New chat"))
                        .disabled(entries.isEmpty)
                }
            }
            .sheet(isPresented: $showHistory) {
                ChatHistoryView(currentID: chatID) { open($0) }
            }
            .composer(item: $composing)
        }
    }

    private func newChat() {
        history = []
        entries = []
        chatID = UUID()
        linkedUID = nil
    }

    /// The e-mail this chat is about; tap to open it.
    private func emailCard(_ m: MailMessage) -> some View {
        Button {
            if let url = URL(string: DeepLink.mail(m.uid, subject: m.subject)) { NotificationRouter.shared.open(url) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "envelope.open").font(.title3).foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("About this e-mail").font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryText)
                    BidiText(m.subject.isEmpty ? String(app: "(no subject)") : m.subject)
                        .font(.callout.weight(.semibold)).foregroundStyle(theme.text).lineLimit(2)
                    Text(verbatim: m.senderDisplay).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(theme.secondaryText)
            }
            .padding(12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func open(_ chat: SavedChat) {
        chatID = chat.id
        linkedUID = chat.messageUID
        entries = chat.entries
        history = chat.entries.compactMap { e in
            switch e.kind {
            case .user: .user(e.text)
            case .assistant: AIMessage(role: .assistant, blocks: [.text(e.text)])
            default: nil
            }
        }
    }

    private func persist() {
        guard let first = entries.first(where: { $0.kind == .user }) else { return }
        let title = linkedMessage.map { $0.subject.isEmpty ? String(app: "(no subject)") : $0.subject } ?? first.text
        ChatArchive.shared.save(SavedChat(id: chatID, title: String(title.prefix(80)), updated: .now, entries: entries,
                                          messageUID: linkedUID))
    }

    /// The linked e-mail for the model: questions refer to it unless the user says otherwise.
    private var emailContext: String {
        guard let uid = linkedUID, let m = linkedMessage else { return "" }
        guard settings.aiAllowed(m.accountID) else {
            return "\nThis chat was opened from an e-mail of an account whose e-mails you may not read; say so briefly if asked about it."
        }
        return """

        This chat is about one e-mail the user opened (id \(uid), link \(DeepLink.mail(uid, subject: m.subject))). \
        Unless the user says otherwise, every question refers to it. Answer from its content; use read_email with its id \
        for the text of its attachments, and the other tools for anything beyond it.
        <email>
        \(AIService.describe(m))
        </email>
        """
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(theme.accent.gradient)
                .padding(.top, 40)
            Text("How can I help?").appFont(.title2, weight: .semibold)
            if settings.data.aiProviders.isEmpty {
                Text("Add an AI provider in Settings › AI providers.")
                    .font(.callout).foregroundStyle(theme.secondaryText)
            }
            VStack(spacing: 10) {
                ForEach(Array(suggestions.enumerated()), id: \.offset) { _, s in
                    Button {
                        input = s
                        inputFocused = true
                    } label: {
                        Text(verbatim: s).font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Tool calls in a row are shown as one line with counts ("Reading e-mail ×18") instead of a long list.
    private struct ToolRun {
        let id: UUID
        var counts: [(label: String, count: Int)]
    }

    private enum ChatItem: Identifiable {
        case entry(ChatEntry)
        case tools(ToolRun)
        var id: UUID {
            switch self {
            case .entry(let e): e.id
            case .tools(let r): r.id
            }
        }
    }

    private var chatItems: [ChatItem] {
        var out: [ChatItem] = []
        for e in entries {
            guard e.kind == .tool else { out.append(.entry(e)); continue }
            if case .tools(var run) = out.last {
                if let i = run.counts.firstIndex(where: { $0.label == e.text }) {
                    run.counts[i].count += 1
                } else {
                    run.counts.append((e.text, 1))
                }
                // The id follows the newest entry, so scrolling to the last entry still works.
                out[out.count - 1] = .tools(ToolRun(id: e.id, counts: run.counts))
            } else {
                out.append(.tools(ToolRun(id: e.id, counts: [(e.text, 1)])))
            }
        }
        return out
    }

    private func toolRun(_ run: ToolRun) -> some View {
        Label {
            Text(verbatim: run.counts.map { $0.count > 1 ? "\($0.label) ×\($0.count.formatted(.number.locale(SettingsStore.shared.locale)))" : $0.label }
                .joined(separator: " · "))
        } icon: {
            Image(systemName: "wrench.and.screwdriver")
        }
        .font(.caption)
        .foregroundStyle(theme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func bubble(_ entry: ChatEntry) -> some View {
        switch entry.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    ForEach(entry.files ?? [], id: \.self) { name in
                        Label(name, systemImage: "paperclip").font(.caption).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(theme.surface, in: Capsule())
                    }
                    if !entry.text.isEmpty {
                        Text(verbatim: entry.text)
                            .padding(12)
                            .foregroundStyle(.white)
                            .background(theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .environment(\.layoutDirection, entry.text.isRTL ? .rightToLeft : .leftToRight)
                            .textSelection(.enabled)
                        messageButtons(entry)
                    }
                }
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.markdown(entry.text))
                    .appFont(.body)
                    .lineSpacing(5)
                    .foregroundStyle(theme.text)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, entry.text.isRTL ? .rightToLeft : .leftToRight)
                    .padding(14)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .environment(\.openURL, OpenURLAction { url in
                        NotificationRouter.shared.open(url) ? .handled : .systemAction
                    })
                    .contextMenu {
                        Button { copy(entry) } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { readAloud(entry) } label: { Label("Read aloud", systemImage: "speaker.wave.2") }
                    }
                if !entry.text.trimmed.isEmpty { messageButtons(entry) }
            }
        case .tool:
            Label(entry.text, systemImage: "wrench.and.screwdriver")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .error:
            Label(entry.text, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Under each message: copy it, have it read (and stop that).
    private func messageButtons(_ entry: ChatEntry) -> some View {
        let reader = SpeechReader.shared
        let reading = reader.isActive && reader.reading == entry.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                Button { copy(entry) } label: {
                    Label(copied == entry.id ? "Copied" : "Copy", systemImage: copied == entry.id ? "checkmark" : "doc.on.doc")
                }
                Button { readAloud(entry) } label: {
                    Label(reading ? "Stop" : "Read aloud", systemImage: reading ? "stop.circle" : "speaker.wave.2")
                }
            }
            if !reader.isActive, reader.reading == entry.id, let problem = reader.lastError {
                Text(verbatim: problem).foregroundStyle(.orange)
            }
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    /// The words of an entry without the marks of its formatting.
    private func words(_ entry: ChatEntry) -> String {
        entry.kind == .assistant ? String(Self.markdown(entry.text).characters) : entry.text
    }

    private func copy(_ entry: ChatEntry) {
        UIPasteboard.general.string = words(entry)
        copied = entry.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copied == entry.id { copied = nil }
        }
    }

    private func readAloud(_ entry: ChatEntry) {
        let reader = SpeechReader.shared
        if reader.isActive, reader.reading == entry.id { reader.stop() } else { reader.speak(words(entry), as: entry.id) }
    }

    /// Renders the model's Markdown (bold, lists, links) without block layout surprises.
    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    private var attachMenu: some View {
        Menu {
            Button { files.ask(.pictures) } label: { Label(Platform.isMac ? "Picture" : "Photos", systemImage: "photo") }
            Button { files.ask(.files) } label: { Label("Files", systemImage: "doc") }
        } label: {
            Image(systemName: "paperclip").font(.system(size: 22))
        }
        .accessibilityLabel(Text("Attach file"))
        .padding(.bottom, 6)
        .modifier(FilePicking(request: $files, limit: 5) { chosen in
            for file in chosen { addChatFile(name: file.name, mimeType: file.mimeType, data: file.data) }
        })
    }

    /// Adds a file to the next question; pictures are made smaller for the AI.
    private func addChatFile(name: String, mimeType: String, data: Data) {
        if mimeType.hasPrefix("image/"), let image = UIImage(data: data), let jpeg = image.resizedForAI().jpegData(compressionQuality: 0.8) {
            pendingFiles.append(ChatAttachment(name: name, mimeType: "image/jpeg", data: jpeg))
        } else {
            pendingFiles.append(ChatAttachment(name: name, mimeType: mimeType, data: data))
        }
    }

    private var pendingStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingFiles) { file in
                    HStack(spacing: 6) {
                        if file.isImage, let image = UIImage(data: file.data) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
                        } else {
                            Image(systemName: "doc").foregroundStyle(theme.accent)
                        }
                        Text(verbatim: file.name).font(.caption).lineLimit(1)
                        Button { pendingFiles.removeAll { $0.id == file.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryText)
                        }
                        .accessibilityLabel(Text("Remove"))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(theme.surface, in: Capsule())
                }
            }
            .padding(.horizontal)
        }
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            if !pendingFiles.isEmpty { pendingStrip.padding(.top, 6) }
            inputRow
        }
        .background(.bar)
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 10) {
            attachMenu
            TextField("Ask anything…", text: $input, axis: .vertical)
                .lineLimit(1...6)
                .focused($inputFocused)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .environment(\.layoutDirection, input.isEmpty ? (settings.data.appLanguage.isRTL ? .rightToLeft : .leftToRight)
                                                              : (input.isRTL ? .rightToLeft : .leftToRight))
                .onSubmit(send)
            DictationButton(text: $input, size: 24)
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
            }
            .disabled((input.trimmed.isEmpty && pendingFiles.isEmpty) || busy)
            .accessibilityLabel(Text("Send"))
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var systemPrompt: String {
        let accounts = mail.accounts().map { "\($0.displayName) <\($0.email)>" }.joined(separator: ", ")
        let blocked = mail.accounts().filter { !settings.aiAllowed($0.id) }
        let blockedNote = blocked.isEmpty ? "" : "\nYou may NOT read e-mails of these accounts (the user turned it off): "
            + blocked.map { "\($0.email) – settings link \(DeepLink.account($0.id))" }.joined(separator: "; ")
            + ". If a request needs them, say in one short sentence that you have no access and add the settings link as a small Markdown link."
        return """
        You are Nameh's assistant inside the user's e-mail app. Current local time: \(Prompts.now()) (time zone \(TimeZone.current.identifier)).
        The user's accounts: \(accounts.isEmpty ? "none" : accounts).\(blockedNote)
        The user's interface language is \(Prompts.languageName(settings.uiLanguageCode)); reply in the language the user writes in.
        You can act, not only talk. Always use the tools:
        • To find e-mails use search_emails (with after/before for dates, folder, from, unread_only); then read_email for the full text and the content of its attachments (PDF, Word, Excel, PowerPoint, pictures); read_attachment gives one attachment in full.
        • To write a new e-mail call compose_email with the complete text; to answer one call reply_to_email. Look up addresses with search_contacts. The user reviews and sends.
        • Mark, flag or move e-mails with update_email.
        • Tasks: list_tasks, create_task, update_task (complete or delete). Calendar: list_events, create_calendar_event.
        • Tool results give each e-mail, task and event a `link` (nameh://…). Whenever your answer mentions one of them, make it a Markdown link with exactly that URL, e.g. [Invoice from Acme](nameh://mail?id=…), so the user can tap to open it. Never invent or alter links.
        • When asked to find the user's tasks in e-mails: only real action items for this user (not newsletters, ads, webinars, automatic notifications or work assigned to others). When you create a task from an e-mail, always pass its email_id so the task links back to it.
        Never invent e-mail content. After using tools, always finish with a short answer to the user.
        For Persian text use correct ی/ک, zero-width non-joiners and Persian punctuation.\(Prompts.profile(.tasks, .summaries, .writing))\(emailContext)
        """
    }

    private func send() {
        let text = input.trimmed
        let files = pendingFiles
        guard !text.isEmpty || !files.isEmpty, !busy else { return }
        input = ""
        pendingFiles = []
        entries.append(ChatEntry(kind: .user, text: text, files: files.isEmpty ? nil : files.map(\.name)))
        busy = true
        Task {
            // Pictures go to the model as images; other files as their text (PDF, Word, Excel …).
            var blocks: [AIBlock] = []
            var body = text.isEmpty ? String(app: "Look at the attached files.") : text
            for f in files {
                if f.isImage {
                    blocks.append(.image(data: f.data, mimeType: f.mimeType))
                } else if let extracted = await AttachmentText.extract(MailAttachment(filename: f.name, mimeType: f.mimeType, data: f.data),
                                                                        maxCharacters: 30_000) {
                    body += "\n\n--- Attached file: \(f.name) ---\n" + extracted
                } else {
                    body += "\n\n(Attached file \(f.name) could not be read.)"
                }
            }
            blocks.insert(.text(body), at: 0)
            history.append(AIMessage(role: .user, blocks: blocks))
            do {
                var handlers = LocalTools.handlers(context: context, calendar: calendar, settings: settings, mail: mail) { c in
                    composing = c
                }
                if settings.data.useMCPInAssistant {
                    handlers += await mcp.toolHandlers(for: settings.data.mcpServers)
                }
                let updated = try await AIService.shared.converse(history: history, system: systemPrompt,
                                                                  handlers: handlers, providerID: providerID) { label in
                    entries.append(ChatEntry(kind: .tool, text: label))
                }
                history = updated
                if let reply = updated.last, reply.role == .assistant, !reply.text.trimmed.isEmpty {
                    entries.append(ChatEntry(kind: .assistant, text: reply.text))
                } else if composing == nil {
                    entries.append(ChatEntry(kind: .error, text: String(app: "The model gave no answer. Try again, or choose another model with the chip button (models that support tools work best: Claude, GPT, Gemini).")))
                }
            } catch {
                entries.append(ChatEntry(kind: .error, text: error.localizedDescription))
                history.removeLast()
            }
            busy = false
            persist()
        }
    }
}

// MARK: - History

struct ChatHistoryView: View {
    let currentID: UUID
    var onOpen: (SavedChat) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var confirmClear = false
    private var archive: ChatArchive { .shared }

    private var chats: [SavedChat] {
        let q = query.trimmed.lowercased().persianNormalized
        guard !q.isEmpty else { return archive.chats }
        return archive.chats.filter { c in c.entries.contains { $0.text.lowercased().persianNormalized.contains(q) } }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(chats) { chat in
                    Button { onOpen(chat); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            BidiText(chat.title).font(.body.weight(chat.id == currentID ? .semibold : .regular))
                                .foregroundStyle(theme.text).lineLimit(2)
                            HStack {
                                Text(chat.updated, format: .relative(presentation: .named))
                                Text(verbatim: "·")
                                Text("\(chat.entries.filter { $0.kind == .user }.count) questions")
                            }
                            .font(.caption).foregroundStyle(theme.secondaryText)
                        }
                    }
                    .listRowBackground(theme.surface)
                }
                .onDelete { offsets in archive.delete(offsets.map { chats[$0].id }) }
            }
            .themedList(theme)
            .searchable(text: $query, prompt: Text("Search chats"))
            .overlay {
                if archive.chats.isEmpty {
                    ContentUnavailableView("No saved chats", systemImage: "bubble.left.and.bubble.right")
                }
            }
            .navigationTitle("Chat history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Delete all", role: .destructive) { confirmClear = true }
                        .disabled(archive.chats.isEmpty)
                }
            }
            .confirmationDialog("Delete all saved chats?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete all", role: .destructive) { archive.deleteAll() }
            }
        }
    }
}
