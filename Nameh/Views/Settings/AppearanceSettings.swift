import SwiftUI

// MARK: - Themes

struct ThemeSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: Theme?

    private let columns = [GridItem(.adaptive(minimum: 120), spacing: 14)]

    var body: some View {
        @Bindable var s = settings
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Picker("Appearance", selection: $s.data.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                themeGrid(title: "Light theme", dark: false, selection: $s.data.lightThemeID)
                themeGrid(title: "Dark theme", dark: true, selection: $s.data.darkThemeID)

                if Platform.isMac {
                    // The band at the top of the window, with the search over everything (⌘K).
                    HStack {
                        Label("Top bar colour", systemImage: "paintpalette")
                        Spacer()
                        Picker("Top bar colour", selection: $s.data.macBandColor) {
                            ForEach(MacBandColor.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    .padding(14)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                }

                Toggle("Use reading font across the app", isOn: $s.data.useReadingFontInUI)
                    .padding(14)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))

                Button {
                    editing = theme.copy(named: String(localized: "My theme"))
                } label: {
                    Label("Create custom theme", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding()
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("Themes")
        .sheet(item: $editing) { ThemeEditorView(theme: $0).appObjects() }
    }

    private func themeGrid(title: LocalizedStringKey, dark: Bool, selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(settings.allThemes.filter { $0.isDark == dark }) { t in
                    Button { selection.wrappedValue = t.id } label: {
                        ThemePreviewCard(theme: t, selected: selection.wrappedValue == t.id)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if !t.isBuiltIn {
                            Button { editing = t } label: { Label("Edit", systemImage: "pencil") }
                            Button(role: .destructive) {
                                settings.data.customThemes.removeAll { $0.id == t.id }
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                        Button { editing = t.copy(named: t.name + " 2") } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    }
                }
            }
        }
    }
}

struct ThemePreviewCard: View {
    let theme: Theme
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.background)
                .overlay(alignment: .top) {
                    VStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { i in
                            HStack(spacing: 6) {
                                Circle().fill(theme.accent.opacity(i == 0 ? 1 : 0.35)).frame(width: 12, height: 12)
                                VStack(alignment: .leading, spacing: 3) {
                                    Capsule().fill(theme.text).frame(width: 44, height: 4)
                                    Capsule().fill(theme.secondaryText.opacity(0.6)).frame(width: 62, height: 3)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(6)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(8)
                }
                .frame(height: 112)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(selected ? theme.accent : Color.secondary.opacity(0.25), lineWidth: selected ? 3 : 1)
                )
            Text(LocalizedStringKey(theme.name))
                .font(.footnote.weight(selected ? .semibold : .regular))
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(theme.name)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ThemeEditorView: View {
    @State var theme: Theme
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private func color(_ keyPath: WritableKeyPath<Theme, String>) -> Binding<Color> {
        Binding(get: { Color(hex: theme[keyPath: keyPath]) },
                set: { theme[keyPath: keyPath] = $0.hexString })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ThemePreviewCard(theme: theme, selected: true).frame(maxWidth: 220).frame(maxWidth: .infinity)
                }
                Section {
                    TextField("Name", text: $theme.name)
                    Toggle("Dark theme", isOn: $theme.isDark)
                }
                Section("Colors") {
                    ColorPicker("Background", selection: color(\.backgroundHex), supportsOpacity: false)
                    ColorPicker("Cards & lists", selection: color(\.surfaceHex), supportsOpacity: false)
                    ColorPicker("Reading background", selection: color(\.readingBackgroundHex), supportsOpacity: false)
                    ColorPicker("Text", selection: color(\.textHex), supportsOpacity: false)
                    ColorPicker("Secondary text", selection: color(\.secondaryTextHex), supportsOpacity: false)
                    ColorPicker("Accent", selection: color(\.accentHex), supportsOpacity: false)
                    ColorPicker("Separators", selection: color(\.separatorHex), supportsOpacity: false)
                }
            }
            .navigationTitle("Custom theme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        theme.isBuiltIn = false
                        if let i = settings.data.customThemes.firstIndex(where: { $0.id == theme.id }) {
                            settings.data.customThemes[i] = theme
                        } else {
                            settings.data.customThemes.append(theme)
                        }
                        if theme.isDark { settings.data.darkThemeID = theme.id } else { settings.data.lightThemeID = theme.id }
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Reading & accessibility

struct ReadingSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    /// In the app's language.
    private var sample: String {
        String(localized: "A message that is easy to read is already half answered. Adjust spacing, size and colours until reading feels effortless.")
    }

    var body: some View {
        @Bindable var s = settings
        List {
            Section {
                ReadingView(text: sample)
                    .padding(.vertical, 8)
                    .listRowBackground(theme.readingBackground)
            } header: { Text("Preview") }

            Section("Presets") {
                HStack(spacing: 10) {
                    presetButton("Standard", icon: "textformat", .standard)
                    presetButton("Dyslexia", icon: "eye", .dyslexiaFriendly, theme: Theme.sepia.id)
                    presetButton("Low vision", icon: "plus.magnifyingglass", .lowVision, theme: Theme.highContrastLight.id)
                }
                .buttonStyle(.bordered)
            }
            .listRowBackground(theme.surface)

            Section("Font") {
                Picker("Font", selection: $s.data.reading.font) {
                    ForEach(ReadingFont.allCases) { font in
                        Text(font.title).tag(font)
                    }
                }
                if !settings.data.reading.font.isInstalled {
                    Text("This font is not bundled yet – see README › Fonts. The system font is used meanwhile.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                slider("Text size", value: $s.data.reading.textScale, range: 0.8...2.4, step: 0.05, format: .percent)
            }
            .listRowBackground(theme.surface)

            Section {
                slider("Line spacing", value: $s.data.reading.lineSpacing, range: 1.0...2.4, step: 0.05, format: .multiplier)
                slider("Letter spacing", value: $s.data.reading.letterSpacing, range: 0...0.2, step: 0.01, format: .em)
                slider("Word spacing", value: $s.data.reading.wordSpacing, range: 0...0.8, step: 0.05, format: .em)
                slider("Paragraph spacing", value: $s.data.reading.paragraphSpacing, range: 0...2, step: 0.1, format: .em)
                slider("Line width", value: $s.data.reading.maxLineWidth, range: 360...1200, step: 20, format: .points)
            } header: {
                Text("Spacing")
            } footer: {
                Text("Letter spacing is applied only to Latin text: in Persian it would break the joining of letters.")
            }
            .listRowBackground(theme.surface)

            Section("Reading aids") {
                Toggle("Reading ruler (tap a line to highlight it)", isOn: $s.data.reading.readingRuler)
                Toggle("Bold word beginnings (Latin text)", isOn: $s.data.reading.boldWordStarts)
                Toggle("Use my font in HTML e-mails", isOn: $s.data.reading.overrideEmailFonts)
                Toggle("Same text size in every e-mail", isOn: $s.data.reading.evenTextSize)
                Toggle("Use theme colours in HTML e-mails", isOn: $s.data.reading.forceThemeColors)
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Reading & accessibility")
    }

    enum ValueFormat { case percent, multiplier, em, points }

    private func slider(_ title: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double, format: ValueFormat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: formatted(value.wrappedValue, format))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
            Slider(value: value, in: range, step: step) { Text(title) }
        }
    }

    private func formatted(_ v: Double, _ f: ValueFormat) -> String {
        let locale = settings.locale
        switch f {
        case .percent: return v.formatted(.percent.precision(.fractionLength(0)).locale(locale))
        case .multiplier: return "×" + v.formatted(.number.precision(.fractionLength(2)).locale(locale))
        case .em: return v.formatted(.number.precision(.fractionLength(2)).locale(locale)) + " em"
        case .points: return v.formatted(.number.precision(.fractionLength(0)).locale(locale)) + " pt"
        }
    }

    private func presetButton(_ title: LocalizedStringKey, icon: String, _ preset: ReadingSettings, theme themeID: String? = nil) -> some View {
        Button {
            withAnimation {
                settings.data.reading = preset
                if let themeID { settings.data.lightThemeID = themeID }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Read aloud

struct SpeechSettingsView: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Form {
            SpeechSettingsSection().listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("Read aloud")
    }
}

struct SpeechSettingsSection: View {
    @Environment(SettingsStore.self) private var settings
    @State private var azureKey = SpeechEngine.azure.apiKey
    @State private var openAIKey = SpeechEngine.openAI.apiKey

    var body: some View {
        @Bindable var s = settings
        Section {
            Picker("Voice", selection: $s.data.speechEngine) {
                ForEach(SpeechEngine.allCases) { Text($0.title).tag($0) }
            }
            Picker("Reading language", selection: $s.data.speechLanguage) {
                Text("Automatic").tag("auto")
                ForEach(translationLanguages, id: \.self) { Text(verbatim: settings.languageName($0)).tag($0) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Speech rate – online services")
                Slider(value: $s.data.speechRateRTL, in: 0.2...1.4, step: 0.02) { Text("Speech rate – online services") }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Speech rate – other languages")
                Slider(value: $s.data.speechRate, in: 0.2...1.0, step: 0.02) { Text("Speech rate – other languages") }
            }
            if settings.data.speechEngine == .azure || settings.data.speechEngine == .automatic {
                Group {
                    SecureField("Azure Speech key", text: $azureKey)
                    TextField("Azure region (e.g. westeurope)", text: $s.data.azureSpeechRegion)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .environment(\.layoutDirection, .leftToRight)
                let region = settings.data.azureSpeechRegion.trimmed
                if !region.isEmpty, SpeechReader.azureRegion(region) == nil {
                    Label(SpeechReader.azureRegionProblem(region), systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            if settings.data.speechEngine == .openAI || settings.data.speechEngine == .automatic {
                SecureField("OpenAI key (for voices)", text: $openAIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
            }
            Button {
                SpeechReader.shared.speak(String(localized: "Hello! This is a voice test."))
            } label: {
                Label("Test voice", systemImage: "speaker.wave.2")
            }
        } header: {
            Text("Read aloud")
        } footer: {
            Text("iOS has no Persian voice. Automatic uses the iOS voice when one exists, otherwise Azure or OpenAI if you added a key (an OpenAI key from AI providers also works), otherwise Microsoft Edge's free neural voices, which include Persian. Google's free voice has no Persian.")
        }
        Section {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("1. Open the Azure portal (link below) and sign in or create a free account.")
                    Text("2. Create a resource: search for “Speech”, choose Speech service and press Create.")
                    Text("3. Pick a region close to you (for example “West Europe”; its short name westeurope is what you enter here), give it a name and choose the free tier F0 – half a million characters a month cost nothing.")
                    Text("4. When it is ready, open the resource › Keys and Endpoint. Copy KEY 1 and the Location/Region (for example westeurope).")
                    Text("5. Paste the key and the region above and choose Azure (or Automatic) as the voice.")
                    Link(destination: URL(string: "https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices")!) {
                        Label("Azure portal – Speech service", systemImage: "arrow.up.right.square")
                    }
                }
                .font(.footnote)
                .padding(.vertical, 4)
            } label: {
                Label("How to add Azure Speech", systemImage: "questionmark.circle")
            }
        } footer: {
            Text("Azure Speech gives very natural voices, also in Persian, with your own key. Nameh sends only the text being read, straight to Microsoft.")
        }
        .onChange(of: azureKey) { _, v in save(v, .azure) }
        .onChange(of: openAIKey) { _, v in save(v, .openAI) }
    }

    private func save(_ value: String, _ engine: SpeechEngine) {
        let v = value.trimmed
        if v.isEmpty { Keychain.delete(engine.keychainKey) } else { Keychain.set(v, for: engine.keychainKey) }
    }
}
