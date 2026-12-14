import SwiftUI

// MARK: - AI providers

struct AIProvidersView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: AIProviderConfig?

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                AISetupGuideLink()
            }
            .listRowBackground(theme.surface)

            Section {
                ForEach(settings.data.aiProviders) { p in
                    Button { editing = p } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: p.name).foregroundStyle(theme.text)
                                Text(verbatim: "\(p.kind.title) · \(p.model)").font(.caption).foregroundStyle(theme.secondaryText)
                            }
                            Spacer()
                            if p.id == settings.defaultAIProvider?.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.accent)
                            }
                            if (p.apiKey ?? "").isEmpty && !p.kind.keyOptional {
                                Image(systemName: "key.slash").foregroundStyle(.orange)
                            }
                        }
                    }
                    .contextMenu {
                        Button { settings.data.defaultAIProviderID = p.id } label: { Label("Use as default", systemImage: "checkmark.circle") }
                        Button(role: .destructive) { remove(p.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions {
                        Button(role: .destructive) { remove(p.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
                .onMove { settings.data.aiProviders.move(fromOffsets: $0, toOffset: $1) }
                Menu {
                    Button {
                        editing = AIProviderConfig(name: String(localized: "My server"), kind: .openAICompatible,
                                                   baseURL: "https://", model: "")
                    } label: { Label("Custom server…", systemImage: "server.rack") }
                    Divider()
                    ForEach(AIProviderConfig.presets, id: \.name) { preset in
                        Button(preset.name) {
                            var copy = preset
                            copy.id = UUID()
                            editing = copy
                        }
                    }
                } label: {
                    Label("Add provider", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("API keys are stored in the Keychain of this device, or in Apple’s iCloud Keychain when it is on (Settings › iCloud). Without any key: Apple Intelligence (on-device), OpenRouter (sign in), or a local Ollama / LM Studio server. ChatGPT, Claude and Gemini subscriptions can't be used by other apps; they need an API key (Gemini's is free in Google AI Studio).")
            }
            .listRowBackground(theme.surface)

            if settings.data.aiProviders.count > 1 {
                Section {
                    Picker("Default model", selection: $s.data.defaultAIProviderID) {
                        ForEach(settings.data.aiProviders) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                    }
                }
                .listRowBackground(theme.surface)
            }

            Section {
                Toggle(isOn: $s.data.aiInMail) { Label("Mail", systemImage: "envelope") }
                Toggle(isOn: $s.data.aiInTasks) { Label("Tasks", systemImage: "checklist") }
                Toggle(isOn: $s.data.aiInReports) { Label("Reports", systemImage: "chart.bar.xaxis") }
                Toggle(isOn: $s.data.aiInCalendar) { Label("Calendar", systemImage: "calendar") }
                Toggle(isOn: $s.data.aiInNotes) { Label("Notes", systemImage: "note.text") }
            } header: {
                Text("Use AI in")
            } footer: {
                Text("Turned off, a section shows no AI buttons or suggestions and the AI does not read it. The assistant chat stays available.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker(selection: $s.data.summaryLanguage) {
                    Text("Same as the app").tag("")
                    ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                } label: {
                    Label("Summary language", systemImage: "text.badge.star")
                }
            } footer: {
                Text("E-mail summaries are written in this language, whatever the app's language is – for example an English app with Persian summaries.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker(selection: $s.data.dictionaryLanguage) {
                    Text("Same as the app").tag("")
                    ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                } label: {
                    Label("Dictionary language", systemImage: "character.book.closed")
                }
            } footer: {
                Text("When the AI explains a word like a dictionary, it writes in this language – for example a Persian app with explanations in German.")
            }
            .listRowBackground(theme.surface)

            Section {
                Picker(selection: $s.data.workLanguage) {
                    Text("Same as the app").tag("")
                    ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                } label: {
                    Label("Tasks & reports language", systemImage: "checklist")
                }
            } footer: {
                Text("Task suggestions, tasks taken from e-mails and the descriptions the AI writes for tasks and reports are in this language.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("AI providers")
        .toolbar { EditButton() }
        .sheet(item: $editing) { AIProviderEditor(config: $0).environment(\.theme, theme).appObjects() }
    }

    private func remove(_ id: UUID) {
        guard let i = settings.data.aiProviders.firstIndex(where: { $0.id == id }) else { return }
        Keychain.delete(settings.data.aiProviders[i].keychainKey)
        settings.data.aiProviders.remove(at: i)
        if settings.data.defaultAIProviderID == id { settings.data.defaultAIProviderID = settings.data.aiProviders.first?.id }
    }
}

struct AIProviderEditor: View {
    @State var config: AIProviderConfig
    @State private var apiKey = ""
    @State private var testResult: String?
    @State private var testing = false
    /// The models the provider offers for this key ("Choose model").
    @State private var models: [String] = []
    @State private var loadingModels = false
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $config.name)
                    Picker("Type", selection: $config.kind) {
                        ForEach(AIProviderKind.allCases) { Text(verbatim: $0.title).tag($0) }
                    }
                }
                if config.kind == .appleIntelligence {
                    Section {
                        Text("Runs Apple's language model on the device: free, private, no account and no key. Needs iOS 26 and an Apple Intelligence device. It may not understand Persian yet.")
                            .font(.footnote)
                    }
                } else {
                    Section {
                        TextField("Base URL", text: $config.baseURL)
                        HStack {
                            TextField("Model", text: $config.model)
                            Button {
                                Task { await loadModels() }
                            } label: {
                                if loadingModels { ProgressView() } else { Image(systemName: "list.bullet.rectangle") }
                            }
                            .buttonStyle(.borderless)
                            .disabled(loadingModels || config.baseURL.trimmed.isEmpty)
                            .accessibilityLabel(Text("Choose model"))
                            .help(Text("Choose model"))
                        }
                        if !models.isEmpty {
                            Picker("Choose model", selection: $config.model) {
                                if !models.contains(config.model) { Text(verbatim: config.model).tag(config.model) }
                                ForEach(models, id: \.self) { Text(verbatim: $0).tag($0) }
                            }
                        }
                        SecureField("API key", text: $apiKey)
                    } footer: {
                        if config.kind == .openAICompatible {
                            Text("Any server that speaks the OpenAI chat API works: vLLM, LiteLLM, LocalAI, Ollama, LM Studio, Together, Fireworks, Azure OpenAI… The base URL usually ends in /v1. The key may stay empty for local servers.")
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                }

                if config.baseURL.contains("openrouter.ai") {
                    Section {
                        Button {
                            Task { await signInOpenRouter() }
                        } label: {
                            Label("Sign in with OpenRouter (no key to copy)", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    } footer: {
                        Text("Log in with Google, GitHub or e-mail on openrouter.ai; the app receives a key for your account. Models whose name ends in “:free” cost nothing.")
                    }
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack { Text("Test connection"); Spacer(); if testing { ProgressView() } }
                    }
                    if let testResult { Text(verbatim: testResult).font(.footnote) }
                }

                if settings.data.aiProviders.contains(where: { $0.id == config.id }) {
                    Section {
                        Button("Delete this provider", role: .destructive) {
                            Keychain.delete(config.keychainKey)
                            settings.data.aiProviders.removeAll { $0.id == config.id }
                            if settings.data.defaultAIProviderID == config.id {
                                settings.data.defaultAIProviderID = settings.data.aiProviders.first?.id
                            }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(Text(verbatim: config.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() } }
            }
            .onAppear { apiKey = config.apiKey ?? "" }
        }
    }

    /// Reads the models the provider offers for this key, newest first, and picks a current one if the
    /// model typed in is not among them.
    private func loadModels() async {
        loadingModels = true
        defer { loadingModels = false }
        do {
            let found = try await AIModelCatalog.list(config, key: apiKey.trimmed)
            models = found
            if !found.contains(config.model), let pick = AIModelCatalog.suggested(found, for: config) { config.model = pick }
            testResult = found.isEmpty ? String(localized: "The provider lists no models for this key.") : nil
        } catch {
            testResult = error.localizedDescription
        }
    }

    private func save() {
        Keychain.set(apiKey.trimmed, for: config.keychainKey)
        if let i = settings.data.aiProviders.firstIndex(where: { $0.id == config.id }) {
            settings.data.aiProviders[i] = config
        } else {
            settings.data.aiProviders.append(config)
        }
        if settings.data.defaultAIProviderID == nil { settings.data.defaultAIProviderID = config.id }
    }

    private func signInOpenRouter() async {
        do {
            apiKey = try await OAuthManager.shared.openRouterKey()
            save()
            testResult = "✓ " + String(localized: "Signed in.")
        } catch {
            testResult = "✗ " + error.localizedDescription
        }
    }

    private func test() async {
        save()
        testing = true
        do {
            let reply = try await AIService.shared.ask("Reply with the single word: OK", system: "You are a connection test.",
                                                       maxTokens: 20, providerID: config.id)
            testResult = "✓ " + reply
        } catch {
            testResult = "✗ " + error.localizedDescription
        }
        testing = false
    }
}

// MARK: - MCP servers

struct MCPServersView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(MCPManager.self) private var mcp
    @Environment(\.theme) private var theme
    @State private var editing: MCPServerConfig?

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ForEach($s.data.mcpServers) { $server in
                    HStack {
                        Button { editing = server } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: server.name).foregroundStyle(theme.text)
                                Text(verbatim: server.url).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                                statusView(mcp.status[server.id] ?? .idle)
                            }
                        }
                        Spacer()
                        Toggle("", isOn: $server.enabled).labelsHidden()
                    }
                }
                .onDelete { offsets in
                    for i in offsets {
                        let server = settings.data.mcpServers[i]
                        Keychain.delete(server.tokenKey)
                        mcp.reset(server.id)
                    }
                    settings.data.mcpServers.remove(atOffsets: offsets)
                }
                Button { editing = MCPServerConfig(name: "", url: "https://") } label: {
                    Label("Add MCP server", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("Connect remote MCP servers (Streamable HTTP). Their tools become available to the assistant – for example your CRM, notes, issue tracker or company knowledge base.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("MCP servers")
        .sheet(item: $editing) { MCPServerEditor(server: $0).environment(\.theme, theme).appObjects() }
    }

    @ViewBuilder
    private func statusView(_ status: MCPManager.Status) -> some View {
        switch status {
        case .idle: EmptyView()
        case .connecting: Text("Connecting…").font(.caption2).foregroundStyle(theme.secondaryText)
        case .ready(let count): Text("Connected · \(count) tools").font(.caption2).foregroundStyle(.green)
        case .failed(let message): Text(verbatim: message).font(.caption2).foregroundStyle(.orange).lineLimit(2)
        }
    }
}

struct MCPServerEditor: View {
    @State var server: MCPServerConfig
    @State private var token = ""
    @State private var testing = false
    @Environment(SettingsStore.self) private var settings
    @Environment(MCPManager.self) private var mcp
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $server.name)
                    TextField("Server URL", text: $server.url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                    SecureField("Bearer token (optional)", text: $token)
                        .environment(\.layoutDirection, .leftToRight)
                    Toggle("Enabled", isOn: $server.enabled)
                }
                Section {
                    Button {
                        Task {
                            save()
                            testing = true
                            mcp.reset(server.id)
                            await mcp.connect(server)
                            testing = false
                        }
                    } label: {
                        HStack { Text("Test connection"); Spacer(); if testing { ProgressView() } }
                    }
                    if let tools = mcp.tools[server.id], !tools.isEmpty {
                        ForEach(tools, id: \.self) { Label($0, systemImage: "wrench.and.screwdriver").font(.footnote) }
                    }
                    if case .failed(let message) = mcp.status[server.id] ?? .idle {
                        Text(verbatim: message).font(.footnote).foregroundStyle(.orange)
                    }
                } header: { Text("Tools") }
            }
            .navigationTitle(server.name.isEmpty ? Text("New MCP server") : Text(verbatim: server.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }.disabled(server.name.isEmpty || URL(string: server.url) == nil)
                }
            }
            .onAppear { token = Keychain.get(server.tokenKey) ?? "" }
        }
    }

    private func save() {
        Keychain.set(token.trimmed, for: server.tokenKey)
        if let i = settings.data.mcpServers.firstIndex(where: { $0.id == server.id }) {
            settings.data.mcpServers[i] = server
        } else {
            settings.data.mcpServers.append(server)
        }
        mcp.reset(server.id)
    }
}

// MARK: - Dictionaries

struct DictionarySettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: DictionarySource?

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ForEach($s.data.dictionarySources) { $source in
                    HStack {
                        Button { editing = source } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: source.name).foregroundStyle(theme.text)
                                Text(verbatim: source.urlTemplate).font(.caption).foregroundStyle(theme.secondaryText).lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(verbatim: source.language == "*" ? "✱" : source.language.uppercased())
                            .font(.caption.monospaced()).foregroundStyle(theme.secondaryText)
                        Toggle("", isOn: $source.enabled).labelsHidden()
                    }
                }
                .onMove { settings.data.dictionarySources.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { settings.data.dictionarySources.remove(atOffsets: $0) }
                Button { editing = DictionarySource(name: "", urlTemplate: "https://", language: "fa") } label: {
                    Label("Add dictionary", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("Select a word in any e-mail and choose “Dictionary”. Sites are searched with the address below, where {q} is replaced by the word. Persian words are normalised first (ي→ی، ك→ک, diacritics removed).")
            }
            .listRowBackground(theme.surface)

            Section {
                Button("Restore default dictionaries") { settings.data.dictionarySources = DictionarySource.defaults }
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Dictionaries")
        .toolbar { EditButton() }
        .sheet(item: $editing) { DictionaryEditor(source: $0).environment(\.theme, theme).appObjects() }
    }
}

struct DictionaryEditor: View {
    @State var source: DictionarySource
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// A common word in the dictionary's language (or the app's), to try the address with.
    private var testWord: String {
        let code = source.language == "*" ? settings.uiLanguageCode : source.language
        return switch code {
        case "fa": "نامه"
        case "ar": "رسالة"
        case "de": "Brief"
        case "fr": "lettre"
        case "es": "carta"
        default: "letter"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $source.name)
                    TextField("Address with {q}", text: $source.urlTemplate)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                    Picker("Language", selection: $source.language) {
                        Text("Any").tag("*")
                        ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
                    }
                } footer: {
                    Text("Example: https://vajehyab.com/?q={q}")
                }
                if let url = source.url(for: testWord) {
                    Section("Test") { Link(destination: url) { Label("Try with “\(testWord)”", systemImage: "safari") } }
                }
            }
            .navigationTitle(source.name.isEmpty ? Text("New dictionary") : Text(verbatim: source.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let i = settings.data.dictionarySources.firstIndex(where: { $0.id == source.id }) {
                            settings.data.dictionarySources[i] = source
                        } else {
                            settings.data.dictionarySources.append(source)
                        }
                        dismiss()
                    }
                    .disabled(source.name.isEmpty || !source.urlTemplate.contains("{q}"))
                }
            }
        }
    }
}
