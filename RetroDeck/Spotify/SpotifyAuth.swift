import Foundation
import CryptoKit
import Security

struct SpotifyTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
}

private enum Keychain {
    private static let service = "dev.retrodeck.spotify"
    private static let account = "tokens"

    static func save(_ tokens: SpotifyTokens) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> SpotifyTokens? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(SpotifyTokens.self, from: data)
    }

    static func delete() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

/// Authorization Code + PKCE (no client secret ships in the app).
@MainActor
final class SpotifyAuth: ObservableObject {
    static let redirectURI = "retrodeck://callback"
    static let callbackScheme = "retrodeck"
    static let scopes = [
        "user-read-playback-state", "user-modify-playback-state", "user-read-currently-playing",
        "playlist-read-private", "playlist-read-collaborative",
        "user-library-read", "user-library-modify",
    ]

    /// Baked in via SPOTIFY_CLIENT_ID, or pasted on the sign-in screen (kept in UserDefaults; a Client ID is public).
    @Published private(set) var clientID: String
    @Published private(set) var isSignedIn: Bool

    private var tokens: SpotifyTokens?
    private var verifier: String?
    private var expectedState: String?
    private var refreshTask: Task<SpotifyTokens, Error>?

    init() {
        let baked = (Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = UserDefaults.standard.string(forKey: "spotify.clientID") ?? ""
        clientID = baked.isEmpty || baked.hasPrefix("$(") ? stored : baked
        tokens = Keychain.load()
        isSignedIn = tokens != nil
    }

    func setClientID(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(trimmed, forKey: "spotify.clientID")
        clientID = trimmed
    }

    var isConfigured: Bool { !clientID.isEmpty && !clientID.hasPrefix("$(") }

    enum LoginRoute {
        /// Spotify's own login page (email, Facebook, Google, Apple, phone).
        case spotify
        /// Skips Spotify's chooser and goes straight to Facebook; the account must be linked to Facebook.
        case facebook
    }

    func authorizationURL(via route: LoginRoute = .spotify) throws -> URL {
        guard isConfigured else { throw ServiceError.notConfigured }
        let verifier = Self.randomString(64)
        let state = Self.randomString(16)
        self.verifier = verifier
        expectedState = state
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: clientID),
            .init(name: "scope", value: Self.scopes.joined(separator: " ")),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(for: verifier)),
            .init(name: "state", value: state),
        ]
        let authorize = c.url!
        switch route {
        case .spotify:
            return authorize
        case .facebook:
            // Spotify's login page links its "Continue with Facebook" button to this route; after Facebook
            // confirms who you are, Spotify resumes the normal OAuth flow at `continue` and returns our code.
            var login = URLComponents(string: "https://accounts.spotify.com/login/facebook")!
            login.queryItems = [.init(name: "continue", value: authorize.absoluteString)]
            return login.url!
        }
    }

    func complete(callback: URL) async throws {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let error = value("error") { throw ServiceError.http(400, error) }
        guard let code = value("code"), value("state") == expectedState, let verifier else {
            throw ServiceError.http(400, "Invalid authorization response")
        }
        let new = try await tokenRequest([
            "grant_type": "authorization_code", "code": code,
            "redirect_uri": Self.redirectURI, "client_id": clientID, "code_verifier": verifier,
        ], previousRefresh: nil)
        store(new)
        self.verifier = nil
        expectedState = nil
    }

    func validToken() async throws -> String {
        guard let current = tokens else { throw ServiceError.unauthorized }
        if current.expiresAt.timeIntervalSinceNow > 60 { return current.accessToken }
        guard let refresh = current.refreshToken else { throw ServiceError.unauthorized }
        if let task = refreshTask { return try await task.value.accessToken }
        let task = Task { [clientID] in
            try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh,
                                    "client_id": clientID], previousRefresh: refresh)
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let new = try await task.value
            store(new)
            return new.accessToken
        } catch {
            if case ServiceError.http(400, _) = error { signOut() }   // refresh token revoked
            throw error
        }
    }

    /// Force the next `validToken()` to refresh (called after a 401).
    func expireAccessToken() {
        tokens?.expiresAt = .distantPast
    }

    func signOut() {
        tokens = nil
        Keychain.delete()
        isSignedIn = false
    }

    // MARK: - Internals

    private func store(_ new: SpotifyTokens) {
        tokens = new
        Keychain.save(new)
        isSignedIn = true
    }

    private nonisolated func tokenRequest(_ form: [String: String], previousRefresh: String?) async throws -> SpotifyTokens {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct Body: Decodable { let access_token: String; let refresh_token: String?; let expires_in: Double }
        guard (200..<300).contains(status), let body = try? JSONDecoder().decode(Body.self, from: data) else {
            throw ServiceError.http(status, String(data: data, encoding: .utf8))
        }
        return SpotifyTokens(accessToken: body.access_token,
                             refreshToken: body.refresh_token ?? previousRefresh,
                             expiresAt: Date().addingTimeInterval(body.expires_in))
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars.randomElement(using: &rng)! })
    }

    private static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
