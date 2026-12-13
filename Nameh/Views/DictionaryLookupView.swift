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

    /// Sources for the detected language first, then universal ones.
    private var sources: [DictionarySource] {
        let enabled = settings.data.dictionarySources.filter(\.enabled)
        let matching = enabled.filter { $0.language.hasPrefix(language) }
        return matching + enabled.filter { !$0.language.hasPrefix(language) }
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
                    if case .source(let id) = tab, let source = sources.first(where: { $0.id == id }),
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
            }
        }
    }

    private func chip(_ label: Text, icon: String, tab target: Tab) -> some View {
        let selected = tab == target
        return Button {
            tab = target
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
            if let source = sources.first(where: { $0.id == id }), let url = source.url(for: request.term) {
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
