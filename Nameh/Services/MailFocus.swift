import Foundation

/// "Just the point": an e-mail without greeting, sign-off, signature, contact details and quoted history.
enum MailEssence {
    private static let greetings = [
        "hi", "hello", "hey", "dear", "good morning", "good afternoon", "good evening", "greetings",
        "hallo", "liebe", "lieber", "liebe grüße", "sehr geehrte", "sehr geehrter", "guten tag", "guten morgen", "moin", "servus",
        "bonjour", "bonsoir", "salut", "cher", "chère", "madame", "monsieur",
        "hola", "estimado", "estimada", "buenos días", "buenas tardes",
        "سلام", "درود", "با سلام", "سلام و احترام", "سلام و وقت بخیر", "عرض سلام", "جناب", "سرکار", "همکار گرامی", "دوست عزیز",
    ]
    private static let closings = [
        "best regards", "kind regards", "warm regards", "regards", "best wishes", "best,", "best", "cheers", "sincerely",
        "thanks", "thank you", "many thanks", "thanks in advance", "thx", "talk soon", "see you",
        "mit freundlichen grüßen", "mit freundlichen grüssen", "freundliche grüße", "viele grüße", "beste grüße", "liebe grüße",
        "herzliche grüße", "schöne grüße", "grüße", "gruß", "lg", "vg", "mfg", "danke", "vielen dank", "danke im voraus",
        "cordialement", "bien à vous", "salutations", "merci", "bonne journée",
        "saludos", "atentamente", "un saludo", "gracias", "muchas gracias",
        "با احترام", "با سپاس", "با تشکر", "ارادتمند", "سپاس", "سپاسگزارم", "ممنون", "مرسی", "قربان شما", "خدانگهدار", "موفق باشید", "پیروز باشید",
    ]
    /// Lines that only carry contact details.
    private static let contactPatterns = [
        #"^(tel|phone|fon|telefon|mobil|mobile|handy|fax|cell|تلفن|موبایل|همراه|فکس)\.?\s*[:.]?\s*[+\d(]"#,
        #"^[+\d][\d\s()/.-]{6,}$"#,
        #"^(e-?mail|mail|web|www|url|ایمیل|وب)\s*[:.]"#,
        #"^(https?://|www\.)\S+$"#,
        #"^[\w.+-]+@[\w-]+(\.[\w-]+)+$"#,
        #"^\d{4,5}\s+\p{L}+"#, // postcode + city
        #"^\p{L}+(straße|strasse|str\.|weg|platz|allee|gasse)\s*\d"#,
        #"^(sent from my|gesendet von meinem|envoyé de mon|enviado desde mi|von meinem iphone)"#,
    ]

    static func extract(_ text: String) -> String {
        var lines = MailContent(text).main.components(separatedBy: "\n")
        // Greeting: the first non-empty line, when it is short and starts like a greeting.
        if let first = lines.firstIndex(where: { !$0.trimmed.isEmpty }) {
            let l = normalized(lines[first])
            if l.count < 70, greetings.contains(where: { l == $0 || l.hasPrefix($0 + " ") || l.hasPrefix($0 + ",") }) {
                lines.remove(at: first)
            }
        }
        // Closing: the last short sign-off and everything after it.
        if let off = lines.lastIndex(where: { raw in
            let l = normalized(raw)
            return !l.isEmpty && l.count < 45 && closings.contains(where: { l == $0 || l.hasPrefix($0 + " ") })
        }), lines[off...].filter({ !$0.trimmed.isEmpty }).count <= 12 {
            lines = Array(lines[..<off])
        }
        lines = lines.filter { raw in
            let l = raw.trimmed.lowercased()
            return !contactPatterns.contains { l.range(of: $0, options: .regularExpression) != nil }
        }
        return collapse(lines)
    }

    static func normalized(_ line: String) -> String {
        line.trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.!،:;-–—"))
    }

    static func collapse(_ lines: [String]) -> String {
        var out: [String] = []
        for line in lines {
            if line.trimmed.isEmpty, out.last?.trimmed.isEmpty ?? true { continue }
            out.append(line.trimmingCharacters(in: .whitespaces))
        }
        while out.last?.trimmed.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }
}

