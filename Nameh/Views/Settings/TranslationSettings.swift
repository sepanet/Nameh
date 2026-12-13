import SwiftUI

// MARK: - Translation services list

struct TranslatorsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: TranslatorConfig?

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ForEach($s.data.translators) { $t in
                    HStack(spacing: 12) {
                        Image(systemName: t.kind.icon)
                            .font(.title3)
                            .foregroundStyle(theme.accent)
                            .frame(width: 28)
                        Button { editing = t } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: t.name).foregroundStyle(theme.text)
                                accessLabel(t)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if !t.isReady {
                            Image(systemName: "key.slash").foregroundStyle(.orange)
                                .accessibilityLabel(Text("API key missing"))
                        }
                        Toggle("", isOn: $t.enabled).labelsHidden()
                    }
                }
                .onMove { settings.data.translators.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    for i in offsets { Keychain.delete(settings.data.translators[i].keychainKey) }
                    settings.data.translators.remove(atOffsets: offsets)
                }
                Menu {
                    ForEach(TranslatorKind.allCases) { kind in
                        Button(kind.defaultName) { editing = TranslatorConfig(kind: kind, enabled: true) }
                    }
                } label: {
                    Label("Add service", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("Turn on the services you want. When you select text and choose Translate, every enabled service answers side by side. Drag to change the order. Keys are stored in the iOS Keychain.")
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Translation services")
        .toolbar { EditButton() }
        .sheet(item: $editing) { TranslatorEditor(config: $0).environment(\.theme, theme).appObjects() }
    }

    @ViewBuilder
    private func accessLabel(_ t: TranslatorConfig) -> some View {
        let text: LocalizedStringKey = switch t.kind.access {
        case .builtIn: "Built in"
        case .free: "Free · no account"
        case .key: "API key"
        case .server: "Own server / API key"
        }
        Text(text).font(.caption).foregroundStyle(theme.secondaryText)
    }
}

// MARK: - Editor

struct TranslatorEditor: View {
    @State var config: TranslatorConfig
    @State private var apiKey = ""
    @State private var testResult: String?
    @State private var testing = false
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $config.name)
                    Toggle("Enabled", isOn: $config.enabled)
                } footer: {
                    Text(config.kind.note)
                }

                if config.kind.usesBaseURL || config.kind.needsKey || config.kind.usesRegion
                    || [.myMemory, .libreTranslate, .yandexCloud].contains(config.kind) {
                    Section {
                        if config.kind.usesBaseURL {
                            TextField("Server address", text: $config.baseURL)
                                .keyboardType(.URL)
                        }
                        if config.kind != .lingva {
                            SecureField(config.kind.keyLabel, text: $apiKey)
                        }
                        if config.kind.usesRegion || config.kind == .yandexCloud {
                            TextField(config.kind == .azure ? LocalizedStringKey("Region (e.g. westeurope)")
                                                                    : LocalizedStringKey("Folder ID (optional)"),
                                      text: $config.region)
                        }
                        if let url = config.kind.signUpURL {
                            Link(destination: url) { Label("Get a key", systemImage: "arrow.up.right.square") }
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                }

                if config.kind != .apple {
                    Section {
                        Button {
                            Task { await test() }
                        } label: {
                            HStack { Text("Test"); Spacer(); if testing { ProgressView() } }
                        }
                        if let testResult { BidiText(testResult).font(.footnote) }
                    } footer: {
                        Text("Translates a short sentence into your target language.")
                    }
                }
            }
            .navigationTitle(Text(verbatim: config.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() } }
            }
            .onAppear { apiKey = config.apiKey }
        }
    }

    private func save() {
        if apiKey.trimmed.isEmpty { Keychain.delete(config.keychainKey) } else { Keychain.set(apiKey.trimmed, for: config.keychainKey) }
        if let i = settings.data.translators.firstIndex(where: { $0.id == config.id }) {
            settings.data.translators[i] = config
        } else {
            settings.data.translators.append(config)
        }
    }

    private func test() async {
        save()
        testing = true
        testResult = nil
        let target = settings.data.translationTarget
        let sample = target == "en" ? "Guten Morgen! Wie geht es dir heute?" : "Good morning! How are you today?"
        do {
            testResult = "✓ " + (try await TranslationService.shared.translate(sample, to: target, using: config))
        } catch {
            testResult = "✗ " + error.localizedDescription
        }
        testing = false
    }
}

// MARK: - Side-by-side results (used by the lookup sheet)

struct MultiTranslationView: View {
    let text: String
    let target: String
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    enum Outcome { case loading, done(String), failed(String) }
    @State private var results: [UUID: Outcome] = [:]
    @State private var appleRequest: AppleTranslationRequest?
    @State private var appleID: UUID?

    private var translators: [TranslatorConfig] { settings.data.translators.filter(\.enabled) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text("Into \(settings.languageName(target))")
                } icon: { Image(systemName: "arrow.right") }
                .font(.caption)
                .foregroundStyle(theme.secondaryText)

                if translators.isEmpty {
                    ContentUnavailableView("No translation service is enabled", systemImage: "character.bubble")
                }
                ForEach(translators) { t in
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label { Text(verbatim: t.name) } icon: { Image(systemName: t.kind.icon) }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accent)
                                Spacer()
                                if case .done(let out) = results[t.id] {
                                    Button { UIPasteboard.general.string = out } label: { Image(systemName: "doc.on.doc") }
                                        .accessibilityLabel(Text("Copy"))
                                    Button { SpeechReader.shared.speak(out) } label: { Image(systemName: "speaker.wave.2") }
                                        .accessibilityLabel(Text("Speak"))
                                }
                            }
                            .buttonStyle(.borderless)
                            switch results[t.id] ?? .loading {
                            case .loading: ProgressView().frame(maxWidth: .infinity)
                            case .done(let out): BidiText(out).appFont(.body).textSelection(.enabled)
                            case .failed(let message):
                                Text(verbatim: message).font(.footnote).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .appleTranslation($appleRequest) { result in
            guard let id = appleID else { return }
            switch result {
            case .success(let out): results[id] = .done(out)
            case .failure(let error): results[id] = .failed(error.localizedDescription)
            }
        }
        .task(id: text + target) { await run() }
    }

    private func run() async {
        results = [:]
        await withTaskGroup(of: Void.self) { group in
            for t in translators {
                if t.kind == .apple {
                    appleID = t.id
                    appleRequest = AppleTranslationRequest(text: text, target: target)
                    continue
                }
                group.addTask { @MainActor in
                    do {
                        let out = try await TranslationService.shared.translate(text, to: target, using: t)
                        results[t.id] = .done(out)
                    } catch {
                        results[t.id] = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }
}
