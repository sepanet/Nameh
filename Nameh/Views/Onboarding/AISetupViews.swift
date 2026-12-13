import SwiftUI
import UIKit

// MARK: - Opening the guide from anywhere

/// Opens the AI set-up guide when an AI feature is used before any AI is set up (or without a key).
/// It is shown over whatever is on screen, so it also works from inside a sheet (the composer, a note …).
@MainActor
enum AISetupCenter {
    /// Above zero while work runs that nobody asked for right now (the daily review): it never opens the guide.
    static var quiet = 0
    /// Guides on screen (opened here, from the start of the app or from Settings).
    static var visible = 0
    private static weak var shown: UIViewController?

    static func request() {
        guard quiet == 0, visible == 0, !DemoRun.isOn, shown == nil else { return }
        present()
    }

    /// Shows the guide on top of the front window.
    static func present(guide: AIGuide? = nil) {
        guard shown == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let settings = SettingsStore.shared
        let scheme: ColorScheme = window.traitCollection.userInterfaceStyle == .dark ? .dark : .light
        let theme = settings.theme(for: scheme)
        // Weak: the guide holds this closure, and the closure must not keep the guide alive once it is closed.
        weak var controller: UIViewController?
        let root = AISetupView(start: guide) { controller?.dismiss(animated: true) }
            .environment(settings)
            .environment(\.theme, theme)
            .environment(\.locale, settings.locale)
            .modifier(LanguageDirectionModifier(language: settings.data.appLanguage))
            .tint(theme.accent)
        let host = UIHostingController(rootView: root)
        host.modalPresentationStyle = .formSheet
        if Platform.isMac { host.preferredContentSize = CGSize(width: 640, height: 760) }
        controller = host
        shown = host
        top.present(host, animated: true)
    }

    /// Closes the guide opened here.
    static func dismiss() {
        shown?.dismiss(animated: true)
    }
}

// MARK: - The guide

/// "Set up AI": what the AI does in Nameh, the providers with what each costs, and a step-by-step guide for each.
struct AISetupView: View {
    var start: AIGuide? = nil
    var onClose: () -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var path: [AIGuide] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 34))
                            .foregroundStyle(theme.accent)
                        Text(verbatim: AIGuide.Copy.intro.text)
                            .font(.callout)
                            .foregroundStyle(theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(theme.surface)

                if !settings.data.aiProviders.isEmpty {
                    Section {
                        ForEach(settings.data.aiProviders) { p in
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: p.name).foregroundStyle(theme.text)
                                    Text(verbatim: p.model).font(.caption).foregroundStyle(theme.secondaryText)
                                }
                                Spacer()
                                if p.id == settings.defaultAIProvider?.id {
                                    Text("Default").font(.caption).foregroundStyle(theme.secondaryText)
                                }
                            }
                        }
                    } header: {
                        Text("Set up")
                    }
                    .listRowBackground(theme.surface)
                }

                Section {
                    ForEach(AIGuide.all) { guide in
                        NavigationLink(value: guide) { GuideRow(guide: guide) }
                    }
                } header: {
                    Text("Choose a provider")
                } footer: {
                    Text(verbatim: AIGuide.Copy.subscriptions.text)
                }
                .listRowBackground(theme.surface)

                Section {
                    NavigationLink {
                        AIProvidersView()
                    } label: {
                        Label("All AI settings", systemImage: "slider.horizontal.3")
                    }
                } footer: {
                    Text("Any other server that speaks the OpenAI chat API can be added there by hand.")
                }
                .listRowBackground(theme.surface)
            }
            .themedList(theme)
            .navigationTitle("Set up AI")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: AIGuide.self) { guide in
                AIGuideView(guide: guide, onFinished: onClose)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settings.data.aiProviders.isEmpty ? "Later" : "Done") { onClose() }
                }
            }
            .onAppear { if let start, path.isEmpty { path = [start] } }
        }
        .onAppear { AISetupCenter.visible += 1 }
        .onDisappear { AISetupCenter.visible -= 1 }
    }
}

private struct GuideRow: View {
    let guide: AIGuide
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: guide.icon)
                .font(.title3)
                .foregroundStyle(theme.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: guide.name).font(.headline).foregroundStyle(theme.text)
                Text(verbatim: guide.summary.text)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                BadgeRow(badges: guide.badges)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct BadgeRow: View {
    let badges: [AIGuide.Badge]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(badges, id: \.self) { badge in
                Text(badge.title)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .foregroundStyle(badge.color)
                    .background(badge.color.opacity(0.13), in: Capsule())
            }
        }
    }
}

/// One provider: the steps, the links to its pages, and the place to paste the key. "Connect" checks the key,
/// picks a current model and saves everything.
struct AIGuideView: View {
    let guide: AIGuide
    var onFinished: () -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var baseURL = ""
    @State private var model = ""
    @State private var working = false
    @State private var error: String?
    @State private var connected: AIProviderConfig?

    private var isLocal: Bool { guide.id == "local" }
    private var isApple: Bool { guide.id == "apple" }
    /// Every cloud provider needs a key (OpenAI, DeepSeek … are "OpenAI-compatible", where a key is optional in general).
    private var needsKey: Bool { !isLocal && !isApple }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: guide.summary.text)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    BadgeRow(badges: guide.badges)
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(theme.surface)

            Section("Step by step") {
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(index + 1, format: .number)
                            .font(.footnote.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(theme.accent, in: Circle())
                        Text(verbatim: step.text)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listRowBackground(theme.surface)

            Section {
                ForEach(guide.links, id: \.url) { link in
                    Button {
                        if let url = URL(string: link.url) { openURL(url) }
                    } label: {
                        HStack {
                            Label { Text(verbatim: link.title.text) } icon: { Image(systemName: "safari") }
                            Spacer()
                            Image(systemName: "arrow.up.forward").font(.caption).foregroundStyle(theme.secondaryText)
                        }
                    }
                }
            } header: {
                Text("Pages of the provider")
            } footer: {
                if let note = guide.note { Text(verbatim: note.text) }
            }
            .listRowBackground(theme.surface)

            connectSection
        }
        .themedList(theme)
        .navigationTitle(Text(verbatim: guide.name))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if baseURL.isEmpty { baseURL = guide.config?.baseURL ?? "" }
            if model.isEmpty { model = guide.config?.model ?? "" }
        }
    }

    @ViewBuilder
    private var connectSection: some View {
        Section {
            if let connected {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connected")
                        Text(verbatim: connected.model).font(.caption).foregroundStyle(theme.secondaryText)
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Button {
                    onFinished()
                } label: {
                    Text("Done").frame(maxWidth: .infinity).fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
            } else {
                if guide.id == "openrouter" {
                    Button {
                        Task { await signInOpenRouter() }
                    } label: {
                        Label("Sign in with OpenRouter", systemImage: "person.crop.circle.badge.checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(working)
                }
                if isLocal {
                    TextField("Base URL", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Model", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if needsKey || isLocal {
                    HStack {
                        SecureField(isLocal ? "API key (optional)" : "API key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            if let text = UIPasteboard.general.string { key = text.trimmed }
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    if let prefix = guide.keyPrefix, !key.trimmed.isEmpty, !key.trimmed.hasPrefix(prefix) {
                        Text(verbatim: String(format: String(localized: "Keys of %@ usually start with “%@”. Check that you copied the whole key."),
                                              guide.name, prefix))
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                Button {
                    Task { await connect(key: key.trimmed) }
                } label: {
                    HStack {
                        Spacer()
                        if working { ProgressView().padding(.trailing, 6) }
                        Text(isApple ? "Use Apple Intelligence" : "Connect").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(working || (needsKey && key.trimmed.isEmpty) || (isLocal && baseURL.trimmed.isEmpty))
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text(isApple ? "Turn on" : "Connect")
        } footer: {
            if needsKey { Text(verbatim: AIGuide.Copy.keySafety.text) }
        }
        .listRowBackground(theme.surface)
    }

    private func signInOpenRouter() async {
        error = nil
        do {
            let received = try await OAuthManager.shared.openRouterKey()
            key = received
            await connect(key: received)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Saves the provider, reads the models the key may use, picks a current one and makes a short test call.
    private func connect(key: String) async {
        guard var config = guide.config else { return }
        working = true
        error = nil
        defer { working = false }
        config.id = UUID()
        if isLocal {
            config.baseURL = baseURL.trimmed
            config.model = model.trimmed
        }
        // The key is needed by the calls below; it is removed again if the connection fails.
        if !key.isEmpty { Keychain.set(key, for: config.keychainKey) }
        // Apple Intelligence that is still downloading: kept, it works by itself once the model is on the device.
        if config.kind == .appleIntelligence && AppleIntelligenceState.current == .downloading {
            settings.data.aiProviders.append(config)
            if settings.data.defaultAIProviderID == nil { settings.data.defaultAIProviderID = config.id }
            connected = config
            error = String(localized: "Apple Intelligence is still being downloaded to this device. Keep it on Wi-Fi and charging; this can take a while. Nameh uses it as soon as it is ready.")
            return
        }
        do {
            if config.kind != .appleIntelligence {
                let models = try await AIModelCatalog.list(config, key: key)
                if let pick = AIModelCatalog.suggested(models, for: config) { config.model = pick }
            }
            settings.data.aiProviders.append(config)
            _ = try await AIService.shared.ask("Reply with the single word: OK", system: "You are a connection test.",
                                               maxTokens: 20, providerID: config.id)
            // A working provider becomes the one the app uses, unless another one was chosen before.
            let previous = settings.data.defaultAIProviderID
            if previous == nil || !settings.data.aiProviders.contains(where: { $0.id == previous }) {
                settings.data.defaultAIProviderID = config.id
            }
            connected = config
        } catch {
            settings.data.aiProviders.removeAll { $0.id == config.id }
            Keychain.delete(config.keychainKey)
            self.error = Self.explain(error)
        }
    }

    private static func explain(_ error: Error) -> String {
        if case MailError.http(let code, _) = error, code == 401 || code == 403 {
            return String(localized: "The provider did not accept the key. Check that you copied all of it, and that the account has credit if the provider needs it.")
        }
        if case MailError.http(let code, _) = error, code == 402 || code == 429 {
            return String(localized: "The key works, but the account has no credit left or has reached its limit. Add credit on the provider’s website.")
        }
        return error.localizedDescription
    }
}

/// A row for Settings: opens the guide.
struct AISetupGuideLink: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            AISetupCenter.present()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set-up guide").foregroundStyle(theme.text)
                    Text("Step by step: get a key from OpenAI, Gemini, Claude, DeepSeek, OpenRouter and others")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            } icon: {
                Image(systemName: "wand.and.stars").foregroundStyle(theme.accent)
            }
        }
    }
}
