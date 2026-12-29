import SwiftUI
import UIKit

/// The side a paragraph sits on; automatic follows its direction.
enum NoteAlignment: String, Codable, CaseIterable, Identifiable {
    case automatic, right, center, left
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic"
        case .right: "Right"
        case .center: "Center"
        case .left: "Left"
        }
    }
}

/// A ready-made look for a paragraph, one tap away above the formatting bar of a note (like the styles in Word).
/// What is nil comes from the note's own style, so the templates fit every note.
struct NoteTemplate: Codable, Equatable, Identifiable {
    var id = UUID()
    /// The user's name for it; empty for one that came with the app and was not renamed (`builtIn` names it then, in
    /// the language of the app).
    var name = ""
    var builtIn: BuiltIn?
    var font: ComposeFont?
    var size: Double?
    var bold = false
    var italic = false
    /// A name from `palette`, "#RRGGBB", or empty: the default colour, which changes with light and dark.
    var color = ""
    var lineSpacing: Double?
    var direction: NoteDirection = .automatic
    var alignment: NoteAlignment = .automatic

    enum BuiltIn: String, Codable, CaseIterable { case text, title, heading, quote, important }

    static let sizes: [Double] = [12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 26, 28, 32, 36]

    /// The colours that adapt to light and dark.
    static let palette: [(id: String, name: LocalizedStringKey, color: UIColor)] = [
        ("red", "Red", .systemRed), ("orange", "Orange", .systemOrange), ("green", "Green", .systemGreen),
        ("blue", "Blue", .systemBlue), ("purple", "Purple", .systemPurple), ("grey", "Grey", .systemGray),
    ]

    var displayName: String {
        guard name.trimmed.isEmpty else { return name }
        return switch builtIn {
        case .text: String(app: "Normal text")
        case .title: String(app: "Title")
        case .heading: String(app: "Heading")
        case .quote: String(app: "Quote")
        case .important: String(app: "Important")
        case nil: String(app: "New template")
        }
    }

    var uiColor: UIColor {
        if color.hasPrefix("#") { return UIColor(Color(hex: color)) }
        return Self.palette.first { $0.id == color }?.color ?? .label
    }

    var traits: UIFontDescriptor.SymbolicTraits {
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        return traits
    }

    /// The templates the app comes with. Their ids are fixed, so they are the same ones on every device.
    static let defaults: [NoteTemplate] = BuiltIn.allCases.map(original)

    static func original(_ kind: BuiltIn) -> NoteTemplate {
        func id(_ n: Int) -> UUID { UUID(uuidString: "4E4F5445-0000-4000-8000-00000000000\(n)")! }
        return switch kind {
        case .text: NoteTemplate(id: id(1), builtIn: kind)
        case .title: NoteTemplate(id: id(2), builtIn: kind, size: 28, bold: true)
        case .heading: NoteTemplate(id: id(3), builtIn: kind, size: 22, bold: true)
        case .quote: NoteTemplate(id: id(4), builtIn: kind, italic: true, color: "grey", lineSpacing: 1.5)
        case .important: NoteTemplate(id: id(5), builtIn: kind, bold: true, color: "red")
        }
    }
}

extension NoteTemplate {
    /// Tolerant, like the settings it is stored in: a field from a newer version does not lose the template.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        id = c.value(.id) ?? id
        name = c.value(.name) ?? ""
        builtIn = c.value(.builtIn)
        font = c.value(.font)
        size = c.value(.size)
        bold = c.value(.bold) ?? false
        italic = c.value(.italic) ?? false
        color = c.value(.color) ?? ""
        lineSpacing = c.value(.lineSpacing)
        direction = c.value(.direction) ?? .automatic
        alignment = c.value(.alignment) ?? .automatic
    }
}
