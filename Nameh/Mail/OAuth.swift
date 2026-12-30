import Foundation
import AuthenticationServices
import CryptoKit
import UIKit

enum OAuthProvider: String, Codable {
    case google, microsoft
    /// Google Calendar (CalDAV) and Contacts (CardDAV).
    case googleDAV
}

struct OAuthToken: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var email: String?
    var name: String?
}

/// OAuth 2.0 Authorization Code + PKCE for Gmail and Microsoft 365. Tokens live in the Keychain.
@MainActor
final class OAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthManager()

    struct Config {
        var authURL: String
        var tokenURL: String
        var clientID: String
        var redirectURI: String
        var scopes: [String]
        var extra: [String: String] = [:]
        var callbackScheme: String { URL(string: redirectURI)?.scheme ?? "" }
    }

    private var currentSession: ASWebAuthenticationSession?
    private var refreshTasks: [String: Task<String, Error>] = [:]

    /// Nameh's own Microsoft app registration (a public client ID, not a secret). A value typed in Settings wins.
    static let builtInMicrosoftClientID = "88ddb907-3f50-4b0e-a1a2-17e3f0e130d6"
    /// Nameh's own Google OAuth client (type iOS, bundle ID app.nameh.ios). Public, not a secret; its reversed form
    /// is registered as a URL scheme in project.yml. A value typed in Settings wins.
    static let builtInGoogleClientID = "409055167067-epj98f2su4o4k43mv4d8uk5848of5b20.apps.googleusercontent.com"

    func config(for provider: OAuthProvider) throws -> Config {
        var s = SettingsStore.shared.data
        if s.microsoftClientID.trimmingCharacters(in: .whitespaces).isEmpty { s.microsoftClientID = Self.builtInMicrosoftClientID }
        s.microsoftClientID = s.microsoftClientID.trimmingCharacters(in: .whitespaces)
        s.googleClientID = s.googleClientID.trimmingCharacters(in: .whitespaces)
        if s.googleClientID.isEmpty { s.googleClientID = Self.builtInGoogleClientID }
        if s.microsoftRedirectURI.trimmingCharacters(in: .whitespaces).isEmpty { s.microsoftRedirectURI = "nameh://oauth" }
        switch provider {
        case .google, .googleDAV:
            guard !s.googleClientID.isEmpty else {
                throw MailError.auth(String(app: "Add your Google OAuth client ID in Settings › Accounts › Advanced."))
            }
            // iOS client IDs use the reversed client ID as redirect scheme.
            let reversed = s.googleClientID.components(separatedBy: ".").reversed().joined(separator: ".")
            return Config(authURL: "https://accounts.google.com/o/oauth2/v2/auth",
                          tokenURL: "https://oauth2.googleapis.com/token",
                          clientID: s.googleClientID,
                          redirectURI: "\(reversed):/oauth2redirect",
                          scopes: provider == .googleDAV
                            ? ["openid", "email", "profile",
                               "https://www.googleapis.com/auth/calendar",
                               "https://www.googleapis.com/auth/carddav"]
                            : ["openid", "email", "profile",
                               "https://www.googleapis.com/auth/gmail.modify",
                               "https://www.googleapis.com/auth/gmail.send"],
                          extra: ["access_type": "offline", "prompt": "consent"])
        case .microsoft:
            guard !s.microsoftClientID.isEmpty else {
                throw MailError.auth(String(app: "Add your Microsoft application (client) ID in Settings › Accounts › Advanced."))
            }
            return Config(authURL: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
                          tokenURL: "https://login.microsoftonline.com/common/oauth2/v2.0/token",
                          clientID: s.microsoftClientID,
                          redirectURI: s.microsoftRedirectURI,
                          scopes: ["openid", "email", "profile", "offline_access",
                                   "https://graph.microsoft.com/Mail.ReadWrite",
                                   "https://graph.microsoft.com/Mail.Send",
                                   "https://graph.microsoft.com/User.Read"])
        }
    }

    /// Runs the browser sign-in flow and returns a token (not yet stored).
    func signIn(_ provider: OAuthProvider) async throws -> OAuthToken {
        let cfg = try config(for: provider)
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        let state = UUID().uuidString

        var comps = URLComponents(string: cfg.authURL)!
        comps.queryItems = [
            .init(name: "client_id", value: cfg.clientID),
            .init(name: "redirect_uri", value: cfg.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: cfg.scopes.joined(separator: " ")),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ] + cfg.extra.map { URLQueryItem(name: $0.key, value: $0.value) }

        let once = ResumeOnce()
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: cfg.callbackScheme) { url, error in
                guard once.claim() else { return }
                if let url { cont.resume(returning: url) }
                else { cont.resume(throwing: error ?? MailError.auth(String(app: "Sign-in was cancelled."))) }
            }
            session.presentationContextProvider = self
            currentSession = session
            session.start()
        }
        currentSession = nil

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            let reason = items.first(where: { $0.name == "error_description" || $0.name == "error" })?.value
            throw MailError.auth(reason ?? String(app: "Sign-in failed."))
        }
        return try await Self.exchange(cfg, [
            "grant_type": "authorization_code",
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": cfg.redirectURI,
            "client_id": cfg.clientID,
        ], previous: nil)
    }

    /// OpenRouter "Sign in" (OAuth PKCE): the user logs in on openrouter.ai and the app receives
    /// an API key for that account. Free models (names ending in ":free") then work without paying.
    func openRouterKey() async throws -> String {
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        var comps = URLComponents(string: "https://openrouter.ai/auth")!
        comps.queryItems = [
            URLQueryItem(name: "callback_url", value: "nameh://openrouter"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        let once = ResumeOnce()
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: "nameh") { url, error in
                guard once.claim() else { return }
                if let url { cont.resume(returning: url) }
                else { cont.resume(throwing: error ?? MailError.auth(String(app: "Sign-in was cancelled."))) }
            }
            session.presentationContextProvider = self
            currentSession = session
            session.start()
        }
        currentSession = nil
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else {
            throw MailError.auth(String(app: "Sign-in failed."))
        }
        let body: [String: Any] = ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"]
        let json = try await HTTP.json(try HTTP.request(URL(string: "https://openrouter.ai/api/v1/auth/keys")!,
                                                        method: "POST", json: body))
        guard let key = json.str("key") else { throw MailError.auth(String(app: "Sign-in failed.")) }
        return key
    }

    func save(_ token: OAuthToken, for accountID: UUID) {
        save(token, key: AccountSnapshot.secretKey(for: accountID))
    }

    func save(_ token: OAuthToken, key: String) {
        if let data = try? JSONEncoder().encode(token) {
            Keychain.set(String(decoding: data, as: UTF8.self), for: key)
        }
    }

    private func load(_ key: String) -> OAuthToken? {
        guard let raw = Keychain.get(key) else { return nil }
        return try? JSONDecoder().decode(OAuthToken.self, from: Data(raw.utf8))
    }

    /// A valid access token, refreshed transparently when it is about to expire.
    func accessToken(for accountID: UUID, provider: OAuthProvider) async throws -> String {
        try await accessToken(key: AccountSnapshot.secretKey(for: accountID), provider: provider)
    }

    func accessToken(key: String, provider: OAuthProvider) async throws -> String {
        guard let token = load(key) else { throw MailError.missingCredentials }
        if token.expiresAt > Date().addingTimeInterval(90) { return token.accessToken }
        if let running = refreshTasks[key] { return try await running.value }

        let task = Task<String, Error> {
            guard let refresh = token.refreshToken else {
                throw MailError.auth(String(app: "Your session expired. Please sign in again."))
            }
            let cfg = try self.config(for: provider)
            let fresh = try await Self.exchange(cfg, ["grant_type": "refresh_token",
                                                      "refresh_token": refresh,
                                                      "client_id": cfg.clientID], previous: token)
            self.save(fresh, key: key)
            return fresh.accessToken
        }
        refreshTasks[key] = task
        defer { refreshTasks[key] = nil }
        return try await task.value
    }

    nonisolated private static func exchange(_ cfg: Config, _ form: [String: String], previous: OAuthToken?) async throws -> OAuthToken {
        var req = URLRequest(url: URL(string: cfg.tokenURL)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").utf8)
        let json = try await HTTP.json(req)
        guard let access = json.str("access_token") else {
            throw MailError.auth(json.str("error_description") ?? json.str("error") ?? "Token exchange failed")
        }
        var token = OAuthToken(accessToken: access,
                               refreshToken: json.str("refresh_token") ?? previous?.refreshToken,
                               expiresAt: Date().addingTimeInterval(TimeInterval(json.int("expires_in") ?? 3600)),
                               email: previous?.email, name: previous?.name)
        if let idToken = json.str("id_token") {
            let claims = decodeJWT(idToken)
            token.email = claims.str("email") ?? claims.str("preferred_username") ?? token.email
            token.name = claims.str("name") ?? token.name
        }
        return token
    }

    nonisolated private static func decodeJWT(_ jwt: String) -> [String: Any] {
        let parts = jwt.split(separator: ".")
        guard parts.count > 1, let data = Data(base64URLEncoded: String(parts[1])),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    nonisolated private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}
