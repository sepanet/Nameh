import SwiftUI
import UIKit

extension SettingsStore {
    /// Puts a changed template back in its place, a new one at the end.
    func save(_ template: NoteTemplate) {
        if let i = data.noteTemplates.firstIndex(where: { $0.id == template.id }) {
            if data.noteTemplates[i] != template { data.noteTemplates[i] = template }
        } else {
            data.noteTemplates.append(template)
        }
    }

    func delete(_ template: NoteTemplate) {
        data.noteTemplates.removeAll { $0.id == template.id }
    }
}

/// The templates in a row above the formatting bar of a note: a tap gives the paragraph that look. Right-click (Mac) or
/// hold (iPhone, iPad) to change one.
struct NoteTemplateBar: View {
    let controller: RichTextController
    var onEdit: (NoteTemplate) -> Void
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(settings.data.noteTemplates) { template in
                    if Platform.isMac {
                        Button { controller.apply(template) } label: { chip(template) }
                            .buttonStyle(.plain)
                            .contextMenu { menu(template) }
                            .help(Text("Right-click to change this template"))
                    } else {
                        chip(template)
                            .onTapGesture { controller.apply(template) }
                            .onLongPressGesture {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                onEdit(template)
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { controller.apply(template) }
                            .accessibilityAction(named: Text("Edit")) { onEdit(template) }
                    }
                }
                Button { onEdit(NoteTemplate()) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("New template"))
                .accessibilityLabel(Text("New template"))
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
        .background(.bar)
    }

    @ViewBuilder
    private func menu(_ template: NoteTemplate) -> some View {
        Button { onEdit(template) } label: { Label("Edit", systemImage: "pencil") }
        if let i = settings.data.noteTemplates.firstIndex(of: template) {
            if i > 0 {
                Button { settings.data.noteTemplates.swapAt(i, i - 1) } label: { Label("Move forward", systemImage: "arrow.up") }
            }
            if i < settings.data.noteTemplates.count - 1 {
                Button { settings.data.noteTemplates.swapAt(i, i + 1) } label: { Label("Move back", systemImage: "arrow.down") }
            }
        }
        Divider()
        Button(role: .destructive) { settings.delete(template) } label: { Label("Delete", systemImage: "trash") }
    }

    private func chip(_ template: NoteTemplate) -> some View {
        let on = controller.currentTemplate == template.id
        return NoteTemplateName(template: template, size: 14)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(on ? theme.accent.opacity(0.18) : theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(on ? theme.accent : theme.separator, lineWidth: on ? 1.5 : 0.5))
            .contentShape(Rectangle())
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The name of a template, written the way it looks (at one size, so the names fit a row).
struct NoteTemplateName: View {
    let template: NoteTemplate
    var size: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        let style = NoteStyle.defaults
        Text(verbatim: template.displayName)
            .font(Font(ComposeFont.withPersian((template.font ?? style.font).font(size: size, traits: template.traits), style.persianFont)))
            .foregroundStyle(template.color.isEmpty ? theme.text : Color(uiColor: template.uiColor))
            .lineLimit(1)
    }
}

/// Changes one template. Text already written with it stays as it is.
struct NoteTemplateEditor: View {
    @State var template: NoteTemplate
    /// Takes this sheet away. Not `dismiss`: on the Mac that left the note behind the sheet instead.
    var onClose: () -> Void
    @Environment(SettingsStore.self) private var settings
    @State private var closer = SheetCloser()
    @Environment(\.theme) private var theme

    private var exists: Bool { settings.data.noteTemplates.contains { $0.id == template.id } }

    private var colorChoice: Binding<String> {
        Binding(get: { template.color.hasPrefix("#") ? "own" : template.color },
                set: { template.color = $0 == "own" ? Color(uiColor: template.uiColor).hexString : $0 })
    }

    private var ownColor: Binding<Color> {
        Binding(get: { Color(hex: template.color) }, set: { template.color = $0.hexString })
    }

    private func close() { closer.close(onClose) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(template.displayName, text: $template.name)
                } header: {
                    Text("Name")
                }
                .listRowBackground(theme.surface)

                Section {
                    Picker(selection: $template.font) {
                        Text("As in the note").tag(ComposeFont?.none)
                        ForEach(ComposeFont.allCases) { Text($0.title).tag(ComposeFont?.some($0)) }
                    } label: { Label("Font", systemImage: "textformat") }
                    Picker(selection: $template.size) {
                        Text("As in the note").tag(Double?.none)
                        ForEach(NoteTemplate.sizes, id: \.self) { Text(verbatim: "\(Int($0))").tag(Double?.some($0)) }
                    } label: { Label("Size", systemImage: "textformat.size") }
                    Toggle(isOn: $template.bold) { Label("Bold", systemImage: "bold") }
                    Toggle(isOn: $template.italic) { Label("Italic", systemImage: "italic") }
                    Picker(selection: colorChoice) {
                        Text("Default").tag("")
                        ForEach(NoteTemplate.palette, id: \.id) { c in
                            Label { Text(c.name) } icon: { Image.swatch(c.color) }.tag(c.id)
                        }
                        Text("Own colour").tag("own")
                    } label: { Label("Colour", systemImage: "paintpalette") }
                    if template.color.hasPrefix("#") {
                        ColorPicker("Own colour", selection: ownColor, supportsOpacity: false)
                    }
                } header: {
                    Text("Text")
                } footer: {
                    Text("The default colour changes with light and dark.")
                }
                .listRowBackground(theme.surface)

                Section {
                    Picker(selection: $template.lineSpacing) {
                        Text("As in the note").tag(Double?.none)
                        ForEach(NoteStyle.spacings, id: \.self) {
                            Text($0, format: .number.precision(.fractionLength(0...2))).tag(Double?.some($0))
                        }
                    } label: { Label("Line spacing", systemImage: "arrow.up.and.down.text.horizontal") }
                    Picker(selection: $template.direction) {
                        ForEach(NoteDirection.allCases) { Text($0.title).tag($0) }
                    } label: { Label("Direction", systemImage: "arrow.left.arrow.right") }
                    Picker(selection: $template.alignment) {
                        ForEach(NoteAlignment.allCases) { Text($0.title).tag($0) }
                    } label: { Label("Alignment", systemImage: "text.justify") }
                } header: {
                    Text("Paragraph")
                }
                .listRowBackground(theme.surface)

                Section {
                    NoteTemplatePreview(template: template)
                } header: {
                    Text("Preview")
                } footer: {
                    Text("Text already written with this template stays as it is.")
                }
                .listRowBackground(theme.surface)

                if exists {
                    Section {
                        if let kind = template.builtIn, template != NoteTemplate.original(kind) {
                            Button { template = NoteTemplate.original(kind) } label: {
                                Label("Back to the original", systemImage: "arrow.uturn.backward")
                            }
                        }
                        Button(role: .destructive) {
                            settings.delete(template)
                            close()
                        } label: { Label("Delete template", systemImage: "trash") }
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .themedList(theme)
            .background(SheetCloserAnchor(closer: closer))
            .navigationTitle(exists ? Text("Edit template") : Text("New template"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        settings.save(template)
                        close()
                    }
                }
            }
        }
    }
}

/// Two lines in the look of a template, in the app's language.
struct NoteTemplatePreview: View {
    let template: NoteTemplate
    @Environment(\.theme) private var theme

    var body: some View {
        let style = NoteStyle.defaults
        let size = template.size ?? style.size
        let text = String(app: "This is a note, with a second line\nto show the space between lines.")
        let direction = template.direction == .automatic ? style.direction : template.direction
        let rtl = direction == .automatic ? text.isRTL : direction == .rightToLeft
        // The page is set left to right here, so left and right mean what they say.
        let side: NoteAlignment = template.alignment == .automatic ? (rtl ? .right : .left) : template.alignment
        Text(verbatim: text)
            .font(font(style, size))
            .foregroundStyle(template.color.isEmpty ? theme.text : Color(uiColor: template.uiColor))
            .lineSpacing(max(0, ((template.lineSpacing ?? style.lineSpacing) - 1) * size))
            .multilineTextAlignment(side == .center ? .center : side == .right ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: side == .center ? .center : side == .right ? .trailing : .leading)
            .environment(\.layoutDirection, .leftToRight)
            .padding(.vertical, 4)
    }

    private func font(_ style: NoteStyle, _ size: Double) -> Font {
        Font(ComposeFont.withPersian((template.font ?? style.font).font(size: CGFloat(size), traits: template.traits), style.persianFont))
    }
}

/// Settings › Notes: all templates, to change, sort, add and remove.
struct NoteTemplateSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var editing: NoteTemplate?

    /// Templates of the app that were deleted.
    private var missing: [NoteTemplate] {
        NoteTemplate.defaults.filter { original in !settings.data.noteTemplates.contains { $0.id == original.id } }
    }

    var body: some View {
        @Bindable var s = settings
        Section {
            ForEach(settings.data.noteTemplates) { template in
                Button { editing = template } label: {
                    HStack {
                        NoteTemplateName(template: template, size: 17)
                        Spacer()
                        Image(systemName: "pencil").font(.footnote).foregroundStyle(theme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { editing = template } label: { Label("Edit", systemImage: "pencil") }
                    Button(role: .destructive) { settings.delete(template) } label: { Label("Delete", systemImage: "trash") }
                }
            }
            .onMove { s.data.noteTemplates.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { s.data.noteTemplates.remove(atOffsets: $0) }
            Button { editing = NoteTemplate() } label: { Label("New template", systemImage: "plus") }
            if !missing.isEmpty {
                Button { s.data.noteTemplates += missing } label: {
                    Label("Bring back the deleted templates", systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            Text("Templates")
        } footer: {
            Text("Ready-made looks above the formatting bar of a note. Tap one to use it for the paragraph; hold it, or right-click it on the Mac, to change it. Drag to sort.")
        }
        .listRowBackground(theme.surface)
        .sheet(item: $editing) { template in
            NoteTemplateEditor(template: template, onClose: { editing = nil }).environment(\.theme, theme).environment(settings)
        }
    }
}
