import SwiftUI
import SwiftData
import CryptoKit
import LocalAuthentication
import Security

// MARK: - Note style

/// Which way the text of a note runs.
enum NoteDirection: String, Codable, CaseIterable, Identifiable {
    /// Each paragraph follows its first letter: Persian right to left, Latin left to right.
    case automatic, rightToLeft, leftToRight
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic"
        case .rightToLeft: "Right to left"
        case .leftToRight: "Left to right"
        }
    }
}

/// How a note is written: the defaults from Settings › Notes, or a note's own style.
struct NoteStyle: Codable, Equatable {
    var font: ComposeFont = .system
    /// For Persian and Arabic letters, which the main font usually does not have.
    var persianFont: ComposeFont = .vazirmatn
    var size: Double = 17
    /// Line height as a multiple of the font's own (1 = as the font is).
    var lineSpacing: Double = 1.2
    var direction: NoteDirection = .automatic

    static let sizes: [Double] = [13, 14, 15, 16, 17, 18, 20, 22, 24, 28]
    static let spacings: [Double] = [1, 1.1, 1.2, 1.35, 1.5, 1.75, 2]

    /// How notes were written before they had styles (Nameh 14 and earlier).
    static let legacy = NoteStyle(font: .system, persianFont: .system, size: 17, lineSpacing: 1, direction: .automatic)

    @MainActor static var defaults: NoteStyle {
        let d = SettingsStore.shared.data
        return NoteStyle(font: d.noteFont, persianFont: d.notePersianFont, size: d.noteFontSize,
                         lineSpacing: d.noteLineSpacing, direction: d.noteDirection)
    }
}

/// What `Note.styleRaw` holds: the style the note was last written with, and whether it is the note's own.
struct NoteStyleRecord: Codable {
    var custom: Bool
    var style: NoteStyle
}

extension Note {
    var styleRecord: NoteStyleRecord? {
        guard !styleRaw.isEmpty else { return nil }
        return try? JSONDecoder().decode(NoteStyleRecord.self, from: Data(styleRaw.utf8))
    }

    var hasOwnStyle: Bool { styleRecord?.custom == true }

    /// The style to show the note in: its own, or the current defaults.
    @MainActor var effectiveStyle: NoteStyle {
        if let r = styleRecord, r.custom { return r.style }
        return .defaults
    }

    /// The style the saved text was laid out with (to bring it up to date when the defaults changed).
    var savedStyle: NoteStyle { styleRecord?.style ?? .legacy }

    func setStyle(_ style: NoteStyle, custom: Bool) {
        guard let data = try? JSONEncoder().encode(NoteStyleRecord(custom: custom, style: style)) else { return }
        let raw = String(decoding: data, as: UTF8.self)
        if raw != styleRaw { styleRaw = raw }
    }
}

// MARK: - Locked notes

/// Locked notes: the text of a locked note is sealed with AES-GCM under a key made from the notes password
/// (PBKDF2, as for encrypted backups). The password itself is never stored, only a value that tells whether a password
/// is the right one. Nameh cannot open locked notes without the password.
@MainActor @Observable
final class NoteLock {
    static let shared = NoteLock()

    /// The key while locked notes are open; forgotten when the app goes to the background.
    private(set) var key: SymmetricKey?

    private static let checkText = Data("nameh-notes".utf8)
    private static let keychainService = "app.nameh.notes"
    private static let keychainAccount = "notes-key"

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NoteLock.shared.close() }
        }
    }

    var hasPassword: Bool { !SettingsStore.shared.data.noteLockCheck.isEmpty }

    /// Locked notes need the password (or Face ID) again.
    func close() { key = nil }

    // MARK: Password

    private func derive(_ password: String) -> SymmetricKey? {
        guard let salt = Data(base64Encoded: SettingsStore.shared.data.noteLockSalt) else { return nil }
        return BackupService.key(password, salt: salt)
    }

    private func fits(_ key: SymmetricKey) -> Bool {
        guard let check = Data(base64Encoded: SettingsStore.shared.data.noteLockCheck),
              let box = try? AES.GCM.SealedBox(combined: check),
              let text = try? AES.GCM.open(box, using: key) else { return false }
        return text == Self.checkText
    }

    /// Opens locked notes with the password. False: wrong password.
    @discardableResult
    func unlock(_ password: String) -> Bool {
        guard let k = derive(password), fits(k) else { return false }
        key = k
        if SettingsStore.shared.data.noteLockBiometrics { Self.storeKey(k) }
        return true
    }

    /// Sets the notes password, or changes it: every locked note is sealed again with the new one.
    /// `old` is needed when there is a password already.
    func setPassword(_ new: String, old: String?, context: ModelContext) -> Bool {
        var oldKey: SymmetricKey?
        if hasPassword {
            guard let old, let k = derive(old), fits(k) else { return false }
            oldKey = k
        }
        var salt = Data(count: 16)
        let ok = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard ok == errSecSuccess else { return false }
        let newKey = BackupService.key(new, salt: salt)
        guard let check = try? AES.GCM.seal(Self.checkText, using: newKey).combined else { return false }
        if let oldKey {
            let notes = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter(\.locked)
            for note in notes {
                guard let content = note.content, let opened = Self.open(content, key: oldKey),
                      let sealed = Self.seal(text: opened.text, rtfd: opened.rtfd, key: newKey) else { continue }
                note.content = sealed
            }
            try? context.save()
        }
        SettingsStore.shared.data.noteLockSalt = salt.base64EncodedString()
        SettingsStore.shared.data.noteLockCheck = check.base64EncodedString()
        key = newKey
        Self.removeStoredKey()
        if SettingsStore.shared.data.noteLockBiometrics { Self.storeKey(newKey) }
        return true
    }

    // MARK: Sealing

    private struct Sealed: Codable {
        var text: String
        var rtfd: Data?
    }

    static func seal(text: String, rtfd: Data?, key: SymmetricKey) -> Data? {
        guard let json = try? JSONEncoder().encode(Sealed(text: text, rtfd: rtfd)) else { return nil }
        return try? AES.GCM.seal(json, using: key).combined
    }

    static func open(_ data: Data, key: SymmetricKey) -> (text: String, rtfd: Data?)? {
        guard let box = try? AES.GCM.SealedBox(combined: data),
              let json = try? AES.GCM.open(box, using: key),
              let s = try? JSONDecoder().decode(Sealed.self, from: json) else { return nil }
        return (s.text, s.rtfd)
    }

    // MARK: Face ID / Touch ID

    /// "Face ID", "Touch ID" or "Optic ID"; nil when the device has none set up.
    var biometryName: String? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return nil
        }
    }

    var biometryIcon: String {
        switch LAContext().biometryType {
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "faceid"
        }
    }

    /// True when Face ID can open the notes here (it was turned on and the password was typed once on this device).
    var canUseBiometrics: Bool {
        SettingsStore.shared.data.noteLockBiometrics && hasPassword && biometryName != nil && Self.storedKey() != nil
    }

    func unlockWithBiometrics() async -> Bool {
        guard canUseBiometrics else { return false }
        let context = LAContext()
        let reason = String(localized: "Open your locked notes")
        guard (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) == true,
              let k = Self.storedKey(), fits(k) else { return false }
        key = k
        return true
    }

    func biometricsChanged(_ on: Bool) {
        if !on { Self.removeStoredKey() } else if let key { Self.storeKey(key) }
    }

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: keychainAccount]
    }

    private static func storeKey(_ key: SymmetricKey) {
        removeStoredKey()
        var add = query()
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        // Stays on this device: never in iCloud Keychain, never in device backups.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func storedKey() -> SymmetricKey? {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data, data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    private static func removeStoredKey() {
        SecItemDelete(query() as CFDictionary)
    }
}
