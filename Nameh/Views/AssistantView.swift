import SwiftUI
import SwiftData

struct ChatEntry: Identifiable {
    enum Kind { case user, assistant, tool, error }
    let id = UUID()
    let kind: Kind
    let text: String
}

/// Chat with the selected AI model. It can search/read mail, manage tasks and the calendar,
/// and use every tool exposed by the user's MCP servers.
struct AssistantScreen: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(CalendarService.self) private var calendar
    @Environment(MCPManager.self) private var mcp
    @Environment(\.modelContext) private var context
    @Environment(\.theme) private var theme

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
                ToolbarItem(placement: .primaryAction) {
                    Button { history = []; entries = [] } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel(Text("New chat"))
                        .disabled(entries.isEmpty)
                }
            }
        }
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
            ReadingView(text: entry.text)
                .padding(14)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var systemPrompt: String {
        """
        You are Nameh's assistant inside the user's e-mail app. Current time: \(Prompts.now()).
        The user's interface language is \(Prompts.languageName(settings.uiLanguageCode)); reply in the language the user writes in.
        Use the available tools to search and read e-mails, manage tasks and the calendar, and any connected MCP tools.
        Be concise. When you create tasks or events, confirm what you did. Never invent e-mail content – read it with tools.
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
                var handlers = LocalTools.handlers(context: context, calendar: calendar, settings: settings)
                if settings.data.useMCPInAssistant {
                    handlers += await mcp.toolHandlers(for: settings.data.mcpServers)
                }
                let updated = try await AIService.shared.converse(history: history, system: systemPrompt,
                                                                  handlers: handlers, providerID: providerID) { label in
                    entries.append(ChatEntry(kind: .tool, text: label))
                }
                history = updated
                if let reply = updated.last, reply.role == .assistant, !reply.text.isEmpty {
                    entries.append(ChatEntry(kind: .assistant, text: reply.text))
                }
            } catch {
                entries.append(ChatEntry(kind: .error, text: error.localizedDescription))
                history.removeLast()
            }
            busy = false
        }
    }
}
