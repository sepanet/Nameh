import SwiftUI
import NaturalLanguage
import Security

// MARK: - Color

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 6 { s += "FF" }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(.sRGB,
                  red: Double((v >> 24) & 0xFF) / 255,
                  green: Double((v >> 16) & 0xFF) / 255,
                  blue: Double((v >> 8) & 0xFF) / 255,
                  opacity: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}

// MARK: - Text direction & language

extension String {
    /// Whether the text should run right to left. When its first and last letters agree, they decide; when they
    /// differ (a Persian sentence that starts with an English name, an English one that ends with a Persian word),
    /// the script with clearly more letters does, so one foreign word at either end never turns a paragraph around.
    var isRTL: Bool { Self.paragraphDirection(self) ?? false }

    /// "rtl" or "ltr" for an HTML `dir` attribute; "auto" when the text has no letters.
    var htmlDirection: String {
        guard let rtl = Self.paragraphDirection(self) else { return "auto" }
        return rtl ? "rtl" : "ltr"
    }

    static func isRTLScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x0590...0x08FF).contains(v) || (0xFB1D...0xFDFF).contains(v)
            || (0xFE70...0xFEFF).contains(v) || (0x10800...0x10FFF).contains(v)
            || (0x1E800...0x1EFFF).contains(v)
    }

    /// true: right to left, false: left to right, nil: no letters at all.
    static func paragraphDirection(_ text: String) -> Bool? {
        var first: Bool?
        var rtl = 0, ltr = 0
        // Long texts: counting the first few thousand letters is plenty.
        for scalar in text.unicodeScalars.prefix(4000) where scalar.properties.isAlphabetic {
            let r = isRTLScalar(scalar)
            if first == nil { first = r }
            if r { rtl += 1 } else { ltr += 1 }
        }
        guard let first else { return nil }
        var last = first
        for scalar in text.unicodeScalars.reversed() where scalar.properties.isAlphabetic {
            last = isRTLScalar(scalar)
            break
        }
        if first == last { return first }
        // Persian words are written with fewer letters than English ones, so they count double.
        return rtl * 2 >= ltr
    }

    /// Wraps the string in Unicode LTR isolates so e-mail addresses never get scrambled inside RTL text.
    var isolatedLTR: String { "\u{2066}" + self + "\u{2069}" }

    /// Without the invisible characters that force a direction (pasted from other apps): the text decides by itself.
    var withoutDirectionMarks: String {
        guard unicodeScalars.contains(where: { Self.isDirectionControl($0) }) else { return self }
        return String(String.UnicodeScalarView(unicodeScalars.filter { !Self.isDirectionControl($0) }))
    }

    private static func isDirectionControl(_ s: Unicode.Scalar) -> Bool {
        (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value)
    }

    var dominantLanguageCode: String? {
        let sample = String(prefix(3000))
        // Persian and Arabic share a script and the system recognizer often confuses them,
        // so letters that exist in only one of the two languages decide.
        var persian = 0, arabic = 0, arabicScript = 0
        for scalar in sample.unicodeScalars {
            switch scalar.value {
            case 0x067E, 0x0686, 0x0698, 0x06AF, 0x06A9, 0x06CC, 0x06F0...0x06F9, 0x200C: persian += 1   // پ چ ژ گ ک ی ۰-۹ ZWNJ
            case 0x0629, 0x064A, 0x0643, 0x0649, 0x0623, 0x0625, 0x0660...0x0669: arabic += 1               // ة ي ك ى أ إ ٠-٩
            default: break
            }
            if (0x0600...0x06FF).contains(scalar.value) { arabicScript += 1 }
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageHints = [.persian: 0.5, .arabic: 0.2, .english: 0.1, .german: 0.1, .french: 0.05, .spanish: 0.05]
        recognizer.processString(sample)
        let lang = recognizer.dominantLanguage
        if arabicScript > 0, lang == nil || lang == .undetermined || lang == .arabic || lang == .urdu || lang == .persian {
            if persian > 0 && persian >= arabic { return "fa" }
            if arabic > persian { return "ar" }
            if lang == nil || lang == .undetermined { return "fa" }
        }
        guard let lang, lang != .undetermined else { return nil }
        return lang.rawValue
    }

    /// Arabic-keyboard characters → standard Persian ones.
    var persianNormalized: String {
        replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ى", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
    }

    /// Prepares a selected word for dictionary lookup: Persian normalisation, removes harakat,
    /// tatweel, direction marks and surrounding punctuation.
    var normalizedForLookup: String {
        let filtered = persianNormalized.unicodeScalars.filter {
            !(0x064B...0x065F).contains($0.value) && $0.value != 0x0670 && $0.value != 0x0640
        }
        let s = String(String.UnicodeScalarView(filtered))
        let trim = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
            .union(CharacterSet(charactersIn: "\u{200C}\u{200E}\u{200F}«»؛،؟"))
        return s.trimmingCharacters(in: trim)
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var collapsedWhitespace: String {
        components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var padBase64: String {
        var s = self
        while s.count % 4 != 0 { s += "=" }
        return s
    }

    /// Regex capture groups of the first match (group 0 = whole match). Unmatched groups are "".
    func captures(_ pattern: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: self) else { return "" }
            return String(self[r])
        }
    }

    /// Lightweight HTML → text conversion that keeps paragraph structure.
    var strippedHTML: String {
        var s = self
        let rules: [(String, String)] = [
            ("(?is)<(script|style|head|title)[^>]*>.*?</\\1>", ""),
            ("(?is)<!--.*?-->", ""),
            ("(?i)<br\\s*/?>", "\n"),
            ("(?i)</(p|div|tr|li|h[1-6]|blockquote|table|section|article)>", "\n"),
            ("(?i)<li[^>]*>", "• "),
            ("(?s)<[^>]+>", ""),
        ]
        for (pattern, replacement) in rules {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        s = s.decodingHTMLEntities
        s = s.replacingOccurrences(of: "[ \\t\\u00A0]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: " *\\n *", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmed
    }

    var decodingHTMLEntities: String {
        guard contains("&") else { return self }
        var s = self
        if let re = try? NSRegularExpression(pattern: "&#([xX]?)([0-9a-fA-F]+);") {
            let ns = s as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let isHex = m.range(at: 1).length > 0
                let digits = ns.substring(with: m.range(at: 2))
                if let v = UInt32(digits, radix: isHex ? 16 : 10), let scalar = Unicode.Scalar(v) {
                    result.unicodeScalars.append(scalar)
                } else {
                    result += ns.substring(with: m.range)
                }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            s = result
        }
        let named: [String: String] = [
            "&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'",
            "&zwnj;": "\u{200C}", "&zwj;": "\u{200D}", "&rlm;": "\u{200F}", "&lrm;": "\u{200E}",
            "&hellip;": "…", "&mdash;": "—", "&ndash;": "–", "&laquo;": "«", "&raquo;": "»",
            "&copy;": "©", "&reg;": "®", "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“",
        ]
        for (entity, value) in named { s = s.replacingOccurrences(of: entity, with: value) }
        return s.replacingOccurrences(of: "&amp;", with: "&")
    }

    var htmlEscaped: String {
        replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Data

extension Data {
    init?(base64URLEncoded s: String) {
        let b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").padBase64
        self.init(base64Encoded: b, options: .ignoreUnknownCharacters)
    }

    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - JSON helpers

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String? { self[key] as? String }
    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func bool(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    func arr(_ key: String) -> [[String: Any]] { self[key] as? [[String: Any]] ?? [] }
}

// MARK: - Dates

enum FlexibleDate {
    private static let iso = ISO8601DateFormatter()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let fallbacks: [DateFormatter] = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = $0
        return f
    }

    static func parse(_ string: String?) -> Date? {
        guard let s = string?.trimmed, !s.isEmpty, s.lowercased() != "null" else { return nil }
        if let d = iso.date(from: s) ?? isoFractional.date(from: s) { return d }
        for f in fallbacks { if let d = f.date(from: s) { return d } }
        return nil
    }

    static func string(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        return f.string(from: date)
    }
}

extension Date {
    /// The label of an e-mail in a list. The default (smart, time today only, system clock): the time today,
    /// Yesterday, the weekday within the last week, otherwise the numeric date.
    func mailListLabel(locale: Locale, calendar: Calendar, style: ListDateStyle = .smart,
                       time: ListTimeShown = .today, clock: ClockStyle = .system) -> String {
        let isToday = calendar.isDateInToday(self)
        if style == .relative {
            let seconds = Date.now.timeIntervalSince(self)
            if seconds >= 0, seconds < 7 * 86400 {
                return ListDateText.relative(self, locale: locale, calendar: calendar)
            }
            return ListDateText.join(ListDateText.numeric(self, locale: locale, calendar: calendar),
                                     time == .always ? ListDateText.time(self, clock, locale: locale, calendar: calendar) : nil)
        }
        let clockText = ListDateText.time(self, clock, locale: locale, calendar: calendar)
        if isToday && time != .never && (time == .today || style == .smart || style == .compact) {
            return clockText
        }
        let day: String
        switch style {
        case .smart:
            if isToday {
                day = String(localized: "Today")
            } else if calendar.isDateInYesterday(self) {
                day = String(localized: "Yesterday")
            } else if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: self),
                                                         to: calendar.startOfDay(for: .now)).day, days >= 0, days < 7 {
                day = ListDateText.format(self, time == .always ? "EEE" : "EEEE", locale: locale, calendar: calendar)
            } else {
                day = ListDateText.numeric(self, locale: locale, calendar: calendar)
            }
        case .compact:
            if isToday {
                day = String(localized: "Today")
            } else if calendar.component(.year, from: self) == calendar.component(.year, from: .now) {
                day = ListDateText.format(self, "dMMM", locale: locale, calendar: calendar)
            } else {
                day = ListDateText.numeric(self, locale: locale, calendar: calendar)
            }
        case .numeric, .relative:
            day = ListDateText.numeric(self, locale: locale, calendar: calendar)
        case .medium:
            day = ListDateText.format(self, "dMMMy", locale: locale, calendar: calendar)
        case .weekday:
            day = ListDateText.format(self, "EEEdMMMy", locale: locale, calendar: calendar)
        }
        return ListDateText.join(day, time == .always ? clockText : nil)
    }
}

/// Formatters for list dates; making them is slow, so each kind is made once.
enum ListDateText {
    private static var formatters: [String: DateFormatter] = [:]
    private static var relativeFormatters: [String: RelativeDateTimeFormatter] = [:]
    private static let lock = NSLock()

    private static func key(_ template: String, _ locale: Locale, _ calendar: Calendar) -> String {
        "\(template)|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)"
    }

    /// A date from a template ("EEEdMMMy"): the order and punctuation follow the language.
    static func format(_ date: Date, _ template: String, locale: Locale, calendar: Calendar) -> String {
        let k = key(template, locale, calendar)
        lock.lock()
        defer { lock.unlock() }
        let f: DateFormatter
        if let cached = formatters[k] {
            f = cached
        } else {
            f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate(template)
            if formatters.count > 64 { formatters.removeAll() }
            formatters[k] = f
        }
        return f.string(from: date)
    }

    static func numeric(_ date: Date, locale: Locale, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar))
    }

    static func time(_ date: Date, _ clock: ClockStyle, locale: Locale, calendar: Calendar) -> String {
        switch clock {
        case .system: date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar))
        case .h24: format(date, "Hm", locale: locale, calendar: calendar)
        case .h12: format(date, "hm", locale: locale, calendar: calendar)
        }
    }

    static func relative(_ date: Date, locale: Locale, calendar: Calendar) -> String {
        if Date.now.timeIntervalSince(date) < 60 { return String(localized: "Now") }
        let k = key("relative", locale, calendar)
        lock.lock()
        defer { lock.unlock() }
        let f: RelativeDateTimeFormatter
        if let cached = relativeFormatters[k] {
            f = cached
        } else {
            f = RelativeDateTimeFormatter()
            f.locale = locale
            f.calendar = calendar
            f.unitsStyle = .short
            f.dateTimeStyle = .named
            relativeFormatters[k] = f
        }
        return f.localizedString(for: date, relativeTo: .now)
    }

    static func join(_ day: String, _ time: String?) -> String {
        guard let time else { return day }
        return day + " " + time
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "app.nameh.secrets"
    private static let syncKey = "icloud.keychain"

    /// Passwords and API keys go into iCloud Keychain, Apple's end-to-end encrypted keychain sync, when this is on
    /// (Settings › iCloud). Off: they stay in the keychain of this device only.
    static var syncsWithICloud: Bool { UserDefaults.standard.bool(forKey: syncKey) }

    private static func query(_ key: String?, synced: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrSynchronizable as String: synced ? kCFBooleanTrue! : kCFBooleanFalse!]
        if let key { q[kSecAttrAccount as String] = key }
        return q
    }

    static func set(_ value: String?, for key: String) {
        let synced = syncsWithICloud
        SecItemDelete(query(key, synced: false) as CFDictionary)
        if synced { SecItemDelete(query(key, synced: true) as CFDictionary) }
        guard let value, !value.isEmpty else { return }
        add(value, for: key, synced: synced)
    }

    private static func add(_ value: String, for key: String, synced: Bool) {
        var add = query(key, synced: synced)
        add[kSecValueData as String] = Data(value.utf8)
        // Items that sync cannot be tied to this device.
        add[kSecAttrAccessible as String] = synced ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    /// The copy kept on this device comes first; then the one from iCloud Keychain.
    static func get(_ key: String) -> String? {
        read(key, synced: false) ?? read(key, synced: true)
    }

    private static func read(_ key: String, synced: Bool) -> String? {
        var q = query(key, synced: synced)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// With iCloud Keychain off, only the copy on this device is removed: other devices may still use theirs.
    static func delete(_ key: String) {
        SecItemDelete(query(key, synced: false) as CFDictionary)
        if syncsWithICloud { SecItemDelete(query(key, synced: true) as CFDictionary) }
    }

    /// The names of the stored items and when each was last changed.
    private static func items(synced: Bool) -> [(key: String, changed: Date?)] {
        var q = query(nil, synced: synced)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let list = result as? [[String: Any]] else { return [] }
        return list.compactMap { a in
            (a[kSecAttrAccount as String] as? String).map { ($0, a[kSecAttrModificationDate as String] as? Date) }
        }
    }

    /// Turns iCloud Keychain on or off for Nameh's passwords and keys.
    /// On: each one moves into iCloud Keychain (where both exist, the newer copy wins).
    /// Off: each one from iCloud Keychain is copied to this device; the copies in iCloud Keychain stay for the other devices.
    static func setSyncsWithICloud(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: syncKey)
        if on {
            let remote = Dictionary(items(synced: true).map { ($0.key, $0.changed) }, uniquingKeysWith: { a, _ in a })
            for item in items(synced: false) {
                guard let value = read(item.key, synced: false) else { continue }
                let theirs = remote[item.key]
                if theirs == nil || (item.changed ?? .distantPast) > (theirs! ?? .distantPast) {
                    SecItemDelete(query(item.key, synced: true) as CFDictionary)
                    add(value, for: item.key, synced: true)
                }
                SecItemDelete(query(item.key, synced: false) as CFDictionary)
            }
        } else {
            for item in items(synced: true) where read(item.key, synced: false) == nil {
                if let value = read(item.key, synced: true) { add(value, for: item.key, synced: false) }
            }
        }
    }
}

// MARK: - HTTP

enum HTTP {
    /// Error pages are often full HTML documents; keep just their title or text.
    static func readableErrorBody(_ data: Data) -> String {
        let raw = String(decoding: data.prefix(20000), as: UTF8.self)
        guard raw.range(of: "<html", options: .caseInsensitive) != nil else { return String(raw.prefix(400)) }
        if let r = raw.range(of: #"(?is)<title>(.*?)</title>"#, options: .regularExpression) {
            let title = raw[r].replacingOccurrences(of: #"(?i)</?title>"#, with: "", options: .regularExpression).trimmed
            if !title.isEmpty { return title }
        }
        let text = raw.replacingOccurrences(of: #"(?is)<(script|style)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed
        return String(text.prefix(300))
    }

    static func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw MailError.http(http.statusCode, readableErrorBody(data))
        }
        return data
    }

    static func jsonObject(_ request: URLRequest) async throws -> Any {
        let d = try await data(request)
        if d.isEmpty { return [String: Any]() }
        return try JSONSerialization.jsonObject(with: d)
    }

    static func json(_ request: URLRequest) async throws -> [String: Any] {
        try await jsonObject(request) as? [String: Any] ?? [:]
    }

    static func request(_ url: URL, method: String = "GET", bearer: String? = nil,
                        json body: Any? = nil, timeout: TimeInterval = 60) throws -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }
}

extension Substring {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Keyboard

/// Hides the keyboard when the user taps anywhere outside the text being edited, on every screen.
/// (A screen without its own way out could leave the keyboard covering the tab bar for good.)
/// The rich text editors of notes and e-mails keep the keyboard: they have their own "hide keyboard" button
/// and taps on their formatting buttons must not end editing.
@MainActor
final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()
    private var installed = Set<ObjectIdentifier>()

    func start() {
        guard !Platform.isMac else { return }
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? UIWindow else { return }
            MainActor.assumeIsolated { KeyboardDismisser.shared.install(in: window) }
        }
    }

    private func install(in window: UIWindow) {
        guard !installed.contains(ObjectIdentifier(window)) else { return }
        installed.insert(ObjectIdentifier(window))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.requiresExclusiveTouchType = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        tap.view?.endEditing(true)
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            guard let window = gestureRecognizer.view, let editing = Self.firstResponder(in: window) else { return false }
            if let tv = editing as? UITextView, tv.allowsEditingTextAttributes { return false }
            // A tap on a text field or text view itself moves the cursor; it never closes the keyboard.
            var view: UIView? = touch.view
            while let v = view {
                if v is UITextField || v is UITextView { return false }
                view = v.superview
            }
            return true
        }
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for sub in view.subviews {
            if let found = firstResponder(in: sub) { return found }
        }
        return nil
    }
}
