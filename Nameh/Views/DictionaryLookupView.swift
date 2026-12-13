import SwiftUI
import UIKit

/// Opens for a selected word: AI explanation / translation, the user's dictionary sites
/// (in-app, switchable with one tap) and the iOS system dictionary.
struct DictionaryLookupView: View {
    let request: LookupRequest
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    enum Tab: Hashable { case ai, source(UUID), system }
    @State private var tab: Tab = .ai
    @State private var aiText: String?
    @State private var aiError: String?
    @State private var aiLoading = false
    @State private var webLoading = false
    @State private var showSettings = false

    private var language: String { request.term.dominantLanguageCode ?? (request.term.isRTL ? "fa" : "en") }

    /// Every enabled dictionary (for lookups by id).
    private var allSources: [DictionarySource] { settings.data.dictionarySources.filter(\.enabled) }

    /// Shown as chips: the dictionaries for the word's language, then universal ones;
    /// the one used last for this language comes first.
    private var sources: [DictionarySource] {
        let fits = allSources.filter { Self.fits($0, language) }
        let last = Self.lastUsed(for: language)
        let ordered = fits.filter { $0.language != "*" } + fits.filter { $0.language == "*" }
        guard let last, let i = ordered.firstIndex(where: { $0.id == last }) else { return ordered }
        var list = ordered
        list.insert(list.remove(at: i), at: 0)
        return list
    }

    /// Dictionaries for other languages, behind “More”.
    private var otherSources: [DictionarySource] { allSources.filter { !Self.fits($0, language) } }

    private static func fits(_ source: DictionarySource, _ language: String) -> Bool {
        let code = source.language.lowercased()
        return code == "*" || code.isEmpty || language.lowercased().hasPrefix(code) || code.hasPrefix(language.lowercased())
    }

    private static func lastUsed(for language: String) -> UUID? {
        UserDefaults.standard.string(forKey: "dictionary.last.\(language)").flatMap(UUID.init(uuidString:))
    }

    private func remember(_ id: UUID) {
        UserDefaults.standard.set(id.uuidString, forKey: "dictionary.last.\(language)")
    }

    /// Text already in the target language is translated into the UI language (or English) instead.
    private var translationTarget: String {
        let target = settings.data.translationTarget
        guard language.hasPrefix(target) else { return target }
        return settings.uiLanguageCode == target ? "en" : settings.uiLanguageCode
    }

    private var hasSystemDefinition: Bool { UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: request.term) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    BidiText(request.term)
                        .appFont(request.term.count > 40 ? .body : .title, weight: .bold)
                        .lineLimit(4)
                        .textSelection(.enabled)
                    chips
                }
                .padding()
                .background(theme.surface)
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(theme.readingBackground.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { SpeechReader.shared.speak(request.term) } label: { Image(systemName: "speaker.wave.2") }
                        .accessibilityLabel(Text("Speak"))
                    if case .source(let id) = tab, let source = allSources.first(where: { $0.id == id }),
                       let url = source.url(for: request.term) {
                        Link(destination: url) { Image(systemName: "safari") }
                            .accessibilityLabel(Text("Open in Safari"))
                    }
                    Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel(Text("Dictionaries"))
                }
            }
            .sheet(isPresented: $showSettings) { NavigationStack { DictionarySettingsView() } }
            .task(id: request.id) {
                if request.mode == .translate {
                    tab = .ai
                } else if settings.data.aiProviders.isEmpty, let first = sources.first {
                    tab = .source(first.id)
                } else {
                    await runAI()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(request.mode == .translate ? Text("Translation") : Text("AI explain"), icon: "sparkles", tab: .ai)
                ForEach(sources) { source in
                    chip(Text(verbatim: source.name), icon: "book", tab: .source(source.id))
                }
                if hasSystemDefinition {
                    chip(Text("iOS Dictionary"), icon: "character.book.closed", tab: .system)
                }
                // A dictionary of another language picked from “More” stays visible as a chip.
                if case .source(let id) = tab, let picked = otherSources.first(where: { $0.id == id }) {
                    chip(Text(verbatim: picked.name), icon: "book", tab: .source(picked.id))
                }
                if !otherSources.isEmpty {
                    Menu {
                        ForEach(otherSources) { source in
                            Button { tab = .source(source.id) } label: {
                                Text(verbatim: "\(source.name) · \(source.language.uppercased())")
                            }
                        }
                        Divider()
                        Button { showSettings = true } label: { Label("Edit dictionaries…", systemImage: "slider.horizontal.3") }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                            .font(.subheadline)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(theme.text)
                            .background(theme.background, in: Capsule())
                    }
                }
            }
        }
    }

    private func chip(_ label: Text, icon: String, tab target: Tab) -> some View {
        let selected = tab == target
        return Button {
            tab = target
            if case .source(let id) = target, sources.contains(where: { $0.id == id }) { remember(id) }
            if target == .ai, request.mode == .dictionary, aiText == nil, !aiLoading { Task { await runAI() } }
        } label: {
            Label { label } icon: { Image(systemName: icon) }
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(selected ? .white : theme.text)
                .background(selected ? theme.accent : theme.background, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .ai where request.mode == .translate:
            MultiTranslationView(text: request.term, target: translationTarget)
        case .ai:
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if aiLoading { ProgressView().frame(maxWidth: .infinity).padding(.top, 30) }
                    if let aiError {
                        Label(aiError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                    }
                    if let aiText { ReadingView(text: aiText) }
                }
                .padding()
            }
        case .source(let id):
            if let source = allSources.first(where: { $0.id == id }), let url = source.url(for: request.term) {
                WebView(url: url, isLoading: $webLoading)
                    .overlay(alignment: .top) { if webLoading { ProgressView().padding() } }
            } else {
                ContentUnavailableView("Invalid dictionary address", systemImage: "link")
            }
        case .system:
            SystemDictionaryView(term: request.term)
        }
    }

    private func runAI() async {
        aiLoading = true
        aiError = nil
        do {
            switch request.mode {
            case .translate:
                aiText = try await AIService.shared.translate(request.term, to: translationTarget)
            case .dictionary:
                aiText = try await AIService.shared.explain(word: request.term, context: request.context,
                                                            language: settings.dictionaryLanguageCode)
            }
        } catch {
            aiError = error.localizedDescription
        }
        aiLoading = false
    }
}
