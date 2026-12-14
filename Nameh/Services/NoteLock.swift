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

    // MARK: Device lock (16.0)

    // Locked notes need no password of their own: the text is sealed with a random key kept in the keychain, which
    // iCloud Keychain carries to the user's other devices, and a note opens only after Face ID, Touch ID or the code
    // of the device (the Mac's password). Notes sealed with the old notes password ask for it once and are then
    // sealed again with the device key.

    private static let deviceService = "app.nameh.notes.device"
    private static let sealMagic = Data("NL2".utf8)

    /// Sealed with a device key (16.0) rather than the old notes password.
    static func isDeviceSealed(_ data: Data) -> Bool { data.count > 11 && Data(data.prefix(3)) == sealMagic }

    private static func keyID(_ key: SymmetricKey) -> Data {
        Data(SHA256.hash(data: key.withUnsafeBytes { Data($0) }).prefix(8))
    }

    /// The device keys in the keychain, oldest first (so every device ends up sealing with the same one).
    private static func deviceKeys() -> [(id: Data, key: SymmetricKey)] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: deviceService,
                                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
                                kSecReturnData as String: true,
                                kSecReturnAttributes as String: true,
                                kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] else { return [] }
        return items
            .sorted { ($0[kSecAttrCreationDate as String] as? Date ?? .distantPast) < ($1[kSecAttrCreationDate as String] as? Date ?? .distantPast) }
            .compactMap { a in
                guard let data = a[kSecValueData as String] as? Data, data.count == 32 else { return nil }
                let key = SymmetricKey(data: data)
                return (keyID(key), key)
            }
    }

    /// The key new locks use; made the first time a note is locked.
    private static func currentDeviceKey() -> (id: Data, key: SymmetricKey)? {
        if let first = deviceKeys().first { return first }
        let key = SymmetricKey(size: .bits256)
        let id = keyID(key)
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: deviceService,
                                  kSecAttrAccount as String: id.map { String(format: "%02x", $0) }.joined(),
                                  kSecAttrSynchronizable as String: kCFBooleanTrue!,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                  kSecValueData as String: key.withUnsafeBytes { Data($0) }]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        return (id, key)
    }

    /// Seals a note's text with the device key.
    static func sealForDevice(text: String, rtfd: Data?) -> Data? {
        guard let (id, key) = currentDeviceKey(), let body = seal(text: text, rtfd: rtfd, key: key) else { return nil }
        return sealMagic + id + body
    }

    enum Opened {
        case opened(text: String, rtfd: Data?)
        /// Sealed with a device key this device does not have (iCloud Keychain is off on one of the devices).
        case missingKey
        /// Sealed with the old notes password, which is not known yet.
        case needsPassword
        case damaged
    }

    /// Opens a locked note's text (after `authenticate`).
    func open(_ data: Data) -> Opened {
        if Self.isDeviceSealed(data) {
            let id = Data(data.dropFirst(3).prefix(8))
            guard let key = Self.deviceKeys().first(where: { $0.id == id })?.key else { return .missingKey }
            guard let opened = Self.open(Data(data.dropFirst(11)), key: key) else { return .damaged }
            return .opened(text: opened.text, rtfd: opened.rtfd)
        }
        guard let key = key ?? (hasPassword ? Self.storedKey().flatMap { fits($0) ? $0 : nil } : nil) else { return .needsPassword }
        guard let opened = Self.open(data, key: key) else { return .needsPassword }
        self.key = key
        return .opened(text: opened.text, rtfd: opened.rtfd)
    }

    /// Face ID, Touch ID or the code of the device (the Mac's password). A device without any code has nothing to
    /// ask for, and opens.
    func authenticate() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return (error as? LAError)?.code == .passcodeNotSet
        }
        let reason = String(localized: "Open your locked notes")
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }

    /// Every note still sealed with the old notes password is sealed with the device key, and the password is
    /// forgotten. Needs the old key (the password was typed, or Face ID had kept it).
    func moveToDeviceLock(context: ModelContext) {
        guard let oldKey = key else { return }
        let notes = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter(\.locked)
        var left = 0
        for note in notes {
            guard let content = note.content, !Self.isDeviceSealed(content) else { continue }
            guard let opened = Self.open(content, key: oldKey),
                  let sealed = Self.sealForDevice(text: opened.text, rtfd: opened.rtfd) else { left += 1; continue }
            note.content = sealed
        }
        try? context.save()
        guard left == 0 else { return }
        SettingsStore.shared.data.noteLockSalt = ""
        SettingsStore.shared.data.noteLockCheck = ""
        Self.removeStoredKey()
        key = nil
    }
}
