import SwiftUI
import SwiftData

struct ChatEntry: Identifiable, Codable {
    enum Kind: String, Codable { case user, assistant, tool, error }
    var id = UUID()
    let kind: Kind
    let text: String
}

/// A saved conversation with the assistant.
struct SavedChat: Identifiable, Codable {
    var id = UUID()
    var title: String
    var updated: Date
    var entries: [ChatEntry]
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

    private func persist() {
        if let data = try? JSONEncoder().encode(chats) { try? data.write(to: url, options: .atomic) }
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

    private var suggestions: [String] {
        [String(localized: "Summarize my unread e-mails from today"),
         String(localized: "Which e-mails need a reply from me?"),
         String(localized: "What's on my calendar tomorrow?"),
         String(localized: "Create tasks from the last e-mail from my manager")]
    }

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if entries.isEmpty { emptyState }
                        ForEach(entries) { bubble($0).id($0.id) }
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
            .safeAreaInset(edge: .bottom) { inputBar }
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
            .sheet(item: $composing) { ComposeView(context: $0) }
        }
    }

    private func newChat() {
        history = []
        entries = []
        chatID = UUID()
    }

    private func open(_ chat: SavedChat) {
        chatID = chat.id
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
        ChatArchive.shared.save(SavedChat(id: chatID, title: String(first.text.prefix(80)), updated: .now, entries: entries))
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

    @ViewBuilder
    private func bubble(_ entry: ChatEntry) -> some View {
        switch entry.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(verbatim: entry.text)
                    .padding(12)
                    .foregroundStyle(.white)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .environment(\.layoutDirection, entry.text.isRTL ? .rightToLeft : .leftToRight)
                    .textSelection(.enabled)
            }
        case .assistant:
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
                    Button { UIPasteboard.general.string = entry.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                    Button { SpeechReader.shared.speak(entry.text) } label: { Label("Read aloud", systemImage: "speaker.wave.2") }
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

    /// Renders the model's Markdown (bold, lists, links) without block layout surprises.
    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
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
            .disabled(input.trimmed.isEmpty || busy)
            .accessibilityLabel(Text("Send"))
            if inputFocused {
                Button { inputFocused = false } label: {
                    Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 20))
                }
                .padding(.bottom, 6)
                .accessibilityLabel(Text("Hide keyboard"))
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var systemPrompt: String {
        let accounts = mail.accounts().map { "\($0.displayName) <\($0.email)>" }.joined(separator: ", ")
        return """
        You are Nameh's assistant inside the user's e-mail app. Current local time: \(Prompts.now()) (time zone \(TimeZone.current.identifier)).
        The user's accounts: \(accounts.isEmpty ? "none" : accounts).
        The user's interface language is \(Prompts.languageName(settings.uiLanguageCode)); reply in the language the user writes in.
        You can act, not only talk. Always use the tools:
        • To find e-mails use search_emails (with after/before for dates, folder, from, unread_only); then read_email for the full text and the content of its attachments (PDF, Word, Excel, PowerPoint, pictures); read_attachment gives one attachment in full.
        • To write a new e-mail call compose_email with the complete text; to answer one call reply_to_email. Look up addresses with search_contacts. The user reviews and sends.
        • Mark, flag or move e-mails with update_email.
        • Tasks: list_tasks, create_task, update_task (complete or delete). Calendar: list_events, create_calendar_event.
        • Tool results give each e-mail, task and event a `link` (nameh://…). Whenever your answer mentions one of them, make it a Markdown link with exactly that URL, e.g. [Invoice from Acme](nameh://mail?id=…), so the user can tap to open it. Never invent or alter links.
        Never invent e-mail content. After using tools, always finish with a short answer to the user.
        For Persian text use correct ی/ک, zero-width non-joiners and Persian punctuation.
        """
    }

    private func send() {
        let text = input.trimmed
        guard !text.isEmpty, !busy else { return }
        input = ""
        entries.append(ChatEntry(kind: .user, text: text))
        history.append(.user(text))
        busy = true
        Task {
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
                    entries.append(ChatEntry(kind: .error, text: String(localized: "The model gave no answer. Try again, or choose another model with the chip button (models that support tools work best: Claude, GPT, Gemini).")))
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
