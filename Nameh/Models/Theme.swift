import SwiftUI

struct Theme: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var isDark: Bool
    var backgroundHex: String
    var surfaceHex: String
    var textHex: String
    var secondaryTextHex: String
    var accentHex: String
    var separatorHex: String
    var readingBackgroundHex: String
    var isBuiltIn: Bool = true

    var background: Color { Color(hex: backgroundHex) }
    var surface: Color { Color(hex: surfaceHex) }
    var text: Color { Color(hex: textHex) }
    var secondaryText: Color { Color(hex: secondaryTextHex) }
    var accent: Color { Color(hex: accentHex) }
    var separator: Color { Color(hex: separatorHex) }
    var readingBackground: Color { Color(hex: readingBackgroundHex) }

    func copy(named newName: String) -> Theme {
        var t = self
        t.id = UUID().uuidString
        t.name = newName
        t.isBuiltIn = false
        return t
    }
}

extension Theme {
    static let paper = Theme(id: "paper", name: "Paper", isDark: false,
                             backgroundHex: "#F4F4F1", surfaceHex: "#FFFFFF", textHex: "#1C1C1E",
                             secondaryTextHex: "#6B6B70", accentHex: "#3B5BDB", separatorHex: "#E3E3E6",
                             readingBackgroundHex: "#FFFFFF")
    /// Cream background + dark brown text: reduces glare, often recommended for dyslexic readers.
    static let sepia = Theme(id: "sepia", name: "Sepia", isDark: false,
                             backgroundHex: "#EFE6D2", surfaceHex: "#F8F1E1", textHex: "#3B2F25",
                             secondaryTextHex: "#7A6A58", accentHex: "#A0522D", separatorHex: "#E0D3B8",
                             readingBackgroundHex: "#F8F1E1")
    static let forest = Theme(id: "forest", name: "Forest", isDark: false,
                              backgroundHex: "#EEF3EE", surfaceHex: "#FBFDFB", textHex: "#1E2B22",
                              secondaryTextHex: "#5E6F63", accentHex: "#2F7D4F", separatorHex: "#D8E3DA",
                              readingBackgroundHex: "#FBFDFB")
    static let lavender = Theme(id: "lavender", name: "Lavender", isDark: false,
                                backgroundHex: "#F3F0FA", surfaceHex: "#FDFCFF", textHex: "#211C2E",
                                secondaryTextHex: "#6B6480", accentHex: "#7048E8", separatorHex: "#E3DDF2",
                                readingBackgroundHex: "#FDFCFF")
    static let highContrastLight = Theme(id: "hc-light", name: "High contrast", isDark: false,
                                         backgroundHex: "#FFFFFF", surfaceHex: "#FFFFFF", textHex: "#000000",
                                         secondaryTextHex: "#2B2B2B", accentHex: "#0033CC", separatorHex: "#000000",
                                         readingBackgroundHex: "#FFFFFF")

    static let midnight = Theme(id: "midnight", name: "Midnight", isDark: true,
                                backgroundHex: "#0E1116", surfaceHex: "#171B22", textHex: "#E6EDF3",
                                secondaryTextHex: "#8B949E", accentHex: "#7AA2F7", separatorHex: "#262C36",
                                readingBackgroundHex: "#12161C")
    static let ocean = Theme(id: "ocean", name: "Ocean", isDark: true,
                             backgroundHex: "#0B1A2A", surfaceHex: "#11253B", textHex: "#DCEBFA",
                             secondaryTextHex: "#8FA7BF", accentHex: "#4FC3F7", separatorHex: "#1D3550",
                             readingBackgroundHex: "#0E2033")
    static let dusk = Theme(id: "dusk", name: "Dusk", isDark: true,
                            backgroundHex: "#1C1714", surfaceHex: "#26201B", textHex: "#EADFD3",
                            secondaryTextHex: "#A89684", accentHex: "#E8A15B", separatorHex: "#352C25",
                            readingBackgroundHex: "#221C17")
    static let highContrastDark = Theme(id: "hc-dark", name: "High contrast dark", isDark: true,
                                        backgroundHex: "#000000", surfaceHex: "#000000", textHex: "#FFFFFF",
                                        secondaryTextHex: "#E0E0E0", accentHex: "#FFD60A", separatorHex: "#FFFFFF",
                                        readingBackgroundHex: "#000000")

    static let builtIns: [Theme] = [paper, sepia, forest, lavender, highContrastLight,
                                     midnight, ocean, dusk, highContrastDark]
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue: Theme = .paper
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
