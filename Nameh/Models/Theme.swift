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

    /// Behind the open e-mail, whose own card has `readingBackground`: always a little different from it.
    var readerPage: Color {
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        if !same(backgroundHex, readingBackgroundHex) { return background }
        if !same(surfaceHex, readingBackgroundHex) { return surface }
        return Color(white: isDark ? 0.11 : 0.94)
    }

    func copy(named newName: String) -> Theme {
        var t = self
        t.id = UUID().uuidString
        t.name = newName
        t.isBuiltIn = false
        return t
    }
}

extension Theme {
    /// The default: white with a light, clear blue like desktop mail programs. (Its id stays "paper", the old default,
    /// so everyone who kept the default gets it.)
    static let paper = Theme(id: "paper", name: "Sky", isDark: false,
                             backgroundHex: "#F1F5FA", surfaceHex: "#FFFFFF", textHex: "#1B1F24",
                             secondaryTextHex: "#5F6873", accentHex: "#0F6CBD", separatorHex: "#DFE6EE",
                             readingBackgroundHex: "#FFFFFF")
    /// Soft blush with a raspberry rose.
    static let rose = Theme(id: "rose", name: "Rose", isDark: false,
                            backgroundHex: "#FCF0F4", surfaceHex: "#FFFFFF", textHex: "#2E1A23",
                            secondaryTextHex: "#8C6B7A", accentHex: "#D63F7A", separatorHex: "#F3D9E3",
                            readingBackgroundHex: "#FFF9FB")
    /// Pale lilac with a deep orchid purple.
    static let orchid = Theme(id: "orchid", name: "Orchid", isDark: false,
                              backgroundHex: "#F7F0FA", surfaceHex: "#FFFFFF", textHex: "#26182C",
                              secondaryTextHex: "#7A6585", accentHex: "#9C36B5", separatorHex: "#EADCF0",
                              readingBackgroundHex: "#FDFAFF")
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
    static let roseNight = Theme(id: "rose-night", name: "Rose night", isDark: true,
                                 backgroundHex: "#1C1217", surfaceHex: "#281A21", textHex: "#F8E8EF",
                                 secondaryTextHex: "#C29FAE", accentHex: "#FF8FB8", separatorHex: "#3B2630",
                                 readingBackgroundHex: "#21151B")
    static let velvet = Theme(id: "velvet", name: "Velvet", isDark: true,
                              backgroundHex: "#16111D", surfaceHex: "#211929", textHex: "#EFE5F7",
                              secondaryTextHex: "#AC9BBE", accentHex: "#C77DFF", separatorHex: "#322640",
                              readingBackgroundHex: "#1A1422")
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

    static let builtIns: [Theme] = [paper, rose, orchid, sepia, forest, lavender, highContrastLight,
                                     midnight, roseNight, velvet, ocean, dusk, highContrastDark]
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
