import Foundation
import SwiftData
import UIKit

/// Instant new-mail notifications through the user's own push relay (server/ in the repository).
/// The relay keeps IMAP IDLE connections open and sends Apple push notifications.
@MainActor @Observable
final class PushService {
    static let shared = PushService()
    static let tokenKey = "push.secret"

    private(set) var deviceToken: String? = UserDefaults.standard.string(forKey: "push.deviceToken")
    private(set) var lastError: String?
    private(set) var lastRegistered: Date? = UserDefaults.standard.object(forKey: "push.lastRegistered") as? Date
    private(set) var registeredAccounts = 0
    private(set) var working = false
    @ObservationIgnored private weak var context: ModelContext?

    var serverURL: String { SettingsStore.shared.data.pushServerURL.trimmed }
    var enabled: Bool { !serverURL.isEmpty }

    /// Accounts the relay watches; local background notifications skip them to avoid duplicates.
    var coveredAccounts: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: "push.covered") ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "push.covered") }
    }

    /// Development builds (run from Xcode) use Apple's sandbox push servers.
    private var sandbox: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    func registerIfEnabled(context: ModelContext) async {
        self.context = context
        guard enabled else { return }
        if deviceToken == nil {
            UIApplication.shared.registerForRemoteNotifications()
        } else {
            await register()
        }
    }

    /// Called from Settings: asks for permission, gets a device token and registers.
    func connect(context: ModelContext) async {
        self.context = context
        lastError = nil
        if NotificationService.shared.status != .authorized {
            await NotificationService.shared.requestPermission()
        }
        UIApplication.shared.registerForRemoteNotifications()
        if deviceToken != nil { await register() }
    }

    func didRegister(token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        deviceToken = hex
        UserDefaults.standard.set(hex, forKey: "push.deviceToken")
        Task { await register() }
    }

    func didFail(_ error: Error) {
        let text = error.localizedDescription
        lastError = text.contains("aps-environment")
            ? String(localized: "This build of Nameh has no push permission. Build it with push enabled (update.sh --enable-push, or ENABLE_PUSH for TestFlight).")
            : text
    }

    private func endpoint(_ path: String) -> URL? {
        var base = serverURL
        if !base.contains("://") { base = "https://" + base }
        return URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)
    }

    func register() async {
        guard enabled, let token = deviceToken, let url = endpoint("/v1/register"), let context else { return }
        working = true
        defer { working = false }
        let settings = SettingsStore.shared.data
        let accounts = ((try? context.fetch(FetchDescriptor<MailAccount>())) ?? []).filter {
            $0.kind == .imap && settings.notifications.mail
                && !settings.notifications.mutedAccounts.contains($0.id)
                && !SettingsStore.shared.isHidden(account: $0.id)
        }
        let payload: [String: Any] = [
            "device_token": token,
            "sandbox": sandbox,
            "show_preview": settings.notifications.showPreview,
            "sound": settings.notifications.sound,
            "accounts": accounts.compactMap { a -> [String: Any]? in
                guard let secret = a.snapshot.secret else { return nil }
                return ["id": a.id.uuidString, "name": a.displayName, "email": a.email, "host": a.incomingHost,
                        "port": a.incomingPort, "security": a.incomingSecurityRaw, "username": a.username, "password": secret]
            },
        ]
        do {
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(Keychain.get(Self.tokenKey) ?? "")", forHTTPHeaderField: "Authorization")
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                throw MailError.server(status == 401 ? String(localized: "The server did not accept the secret.")
                                                     : "HTTP \(status): \(HTTP.readableErrorBody(data))")
            }
            registeredAccounts = accounts.count
            coveredAccounts = Set(accounts.map(\.id))
            lastRegistered = .now
            UserDefaults.standard.set(lastRegistered, forKey: "push.lastRegistered")
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func disconnect() async {
        if let token = deviceToken, let url = endpoint("/v1/unregister") {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "POST"
            req.setValue("Bearer \(Keychain.get(Self.tokenKey) ?? "")", forHTTPHeaderField: "Authorization")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["device_token": token])
            _ = try? await URLSession.shared.data(for: req)
        }
        coveredAccounts = []
        lastRegistered = nil
        UserDefaults.standard.removeObject(forKey: "push.lastRegistered")
        SettingsStore.shared.data.pushServerURL = ""
    }
}

/// Receives the device token from iOS.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated { KeyboardDismisser.shared.start() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in PushService.shared.didRegister(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushService.shared.didFail(error) }
    }
}
