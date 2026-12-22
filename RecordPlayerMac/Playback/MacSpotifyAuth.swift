import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import Security

enum MacPlayerError: LocalizedError, Equatable {
    case authorizationRequired
    case loginCancelled
    case invalidResponse
    case unexpectedStatus(Int)
    case rateLimited
    case forbidden
    case restricted
    case serverError
    case offline
    case premiumRequired
    case noActiveDevice
    case automationDenied
    case spotifyNotRunning
    case spotifyNotInstalled
    case message(String)

    var errorDescription: String? {
        switch self {
        case .authorizationRequired:
            "Connect Spotify again to continue."
        case .loginCancelled:
            "Spotify login was cancelled. Click Connect Spotify to try again."
        case .invalidResponse:
            "Spotify returned an unexpected response."
        case .unexpectedStatus(let code):
            "Spotify returned an unexpected response (HTTP \(code))."
        case .rateLimited:
            "Spotify is busy. Please wait a moment and try again."
        case .forbidden:
            "Spotify Premium is required to control playback."
        case .restricted:
            "Spotify would not run that command on that device."
        case .serverError:
            "Spotify had a temporary problem. Try again in a moment."
        case .offline:
            "You appear to be offline."
        case .premiumRequired:
            "Spotify Premium is required to control playback."
        case .noActiveDevice:
            "Spotify has no active player. Open Spotify on a device and try again."
        case .automationDenied:
            "Record Player is not allowed to control Spotify. Turn it on in System Settings > Privacy & Security > Automation."
        case .spotifyNotRunning:
            "The Spotify app is not open. Open it, then try again."
        case .spotifyNotInstalled:
            "Install the Spotify app for Mac, then try again."
        case .message(let message):
            message
        }
    }

}

struct SpotifyPKCE: Equatable, Sendable {
    let verifier: String
    let challenge: String
    let state: String

    static func make() throws -> SpotifyPKCE {
        let verifier = try randomURLSafeString(byteCount: 64)
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return SpotifyPKCE(verifier: verifier, challenge: Data(digest).base64URLEncoded, state: try randomURLSafeString(byteCount: 24))
    }

    private static func randomURLSafeString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else {
            throw MacPlayerError.message("Could not create a secure Spotify login request.")
        }
        return Data(bytes).base64URLEncoded
    }
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private struct SpotifyToken: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var scopes: Set<String>?

    var isFresh: Bool { expiresAt.timeIntervalSinceNow > 60 }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval
    let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scope
    }
}

/// Spotify login for the Mac app: Authorization Code with PKCE, tokens in the macOS Keychain.
@MainActor
final class MacSpotifyAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let redirectURI = URL(string: "record-player-login://spotify-callback")!
    static let scopes = [
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-read-currently-playing",
        "user-read-playback-state",
        "user-library-read",
        "user-read-private",
        "user-modify-playback-state"
    ]

    private let session: URLSession
    private var token: SpotifyToken?
    private var webSession: ASWebAuthenticationSession?
    private let keychain = MacSpotifyKeychain()
    private(set) var requiresScopeUpgrade = false

    init(session: URLSession = .shared) {
        self.session = session
        super.init()
        let restoredToken = keychain.load()
        if let restoredToken, restoredToken.scopes?.isSuperset(of: Set(Self.scopes)) == true {
            token = restoredToken
        } else {
            token = nil
            if restoredToken != nil {
                requiresScopeUpgrade = true
                keychain.delete()
            }
        }
    }

    var hasStoredAuthorization: Bool { token != nil }

    func authorize(clientID: String) async throws -> String {
        let pkce = try SpotifyPKCE.make()
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI.absoluteString),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "state", value: pkce.state)
        ]
        guard let authorizationURL = components.url else { throw MacPlayerError.invalidResponse }
        requiresScopeUpgrade = false

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            // macOS delivers the login callback and cancel events through the Safari
            // login agent, which can call this handler on a background queue. Keep the
            // handler @Sendable so it stays nonisolated: a plain closure inherits
            // @MainActor from this method under default main-actor isolation, and the
            // runtime traps with a main-thread check when the system calls it off the
            // main thread.
            let login = SpotifyLoginCompletion(continuation)
            let session = ASWebAuthenticationSession(url: authorizationURL, callbackURLScheme: "record-player-login") { @Sendable url, error in
                if let error { login.finish(.failure(MacSpotifyAuth.loginError(from: error))) }
                else if let url { login.finish(.success(url)) }
                else { login.finish(.failure(MacPlayerError.invalidResponse)) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            guard session.start() else {
                login.finish(.failure(MacPlayerError.message("Spotify login could not be opened.")))
                return
            }
        }
        webSession = nil

        let values = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard values.first(where: { $0.name == "state" })?.value == pkce.state else {
            throw MacPlayerError.message("Spotify login state did not match. Please try again.")
        }
        if let message = values.first(where: { $0.name == "error" })?.value {
            throw MacPlayerError.message("Spotify login failed: \(message)")
        }
        guard let code = values.first(where: { $0.name == "code" })?.value else { throw MacPlayerError.invalidResponse }
        return try await exchange(code: code, verifier: pkce.verifier, clientID: clientID)
    }

    /// Turns the system cancel error from the login window into a clear message.
    private nonisolated static func loginError(from error: any Error) -> any Error {
        let nsError = error as NSError
        if nsError.domain == ASWebAuthenticationSessionError.errorDomain,
           nsError.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
            return MacPlayerError.loginCancelled
        }
        return error
    }

    func validAccessToken(clientID: String) async throws -> String {
        guard let token else { throw MacPlayerError.authorizationRequired }
        if token.isFresh { return token.accessToken }
        guard let refreshToken = token.refreshToken else {
            clear()
            throw MacPlayerError.authorizationRequired
        }
        return try await refresh(refreshToken: refreshToken, scopes: token.scopes, clientID: clientID)
    }

    func invalidateAccessToken() {
        token?.expiresAt = .distantPast
        if let token { try? keychain.save(token) }
    }

    func clear() {
        token = nil
        keychain.delete()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible } ?? NSWindow()
    }

    private func exchange(code: String, verifier: String, clientID: String) async throws -> String {
        try await requestToken([
            "grant_type": "authorization_code", "code": code,
            "redirect_uri": Self.redirectURI.absoluteString,
            "client_id": clientID, "code_verifier": verifier
        ], previousRefreshToken: nil, previousScopes: Set(Self.scopes))
    }

    private func refresh(refreshToken: String, scopes: Set<String>?, clientID: String) async throws -> String {
        try await requestToken([
            "grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID
        ], previousRefreshToken: refreshToken, previousScopes: scopes)
    }

    private func requestToken(
        _ fields: [String: String],
        previousRefreshToken: String?,
        previousScopes: Set<String>?
    ) async throws -> String {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = fields.map { "\($0.key.formEncoded)=\($0.value.formEncoded)" }.sorted().joined(separator: "&").data(using: .utf8)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
            throw MacPlayerError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw MacPlayerError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            if http.statusCode == 400 || http.statusCode == 401 { clear(); throw MacPlayerError.authorizationRequired }
            if http.statusCode == 429 { throw MacPlayerError.rateLimited }
            if (500..<600).contains(http.statusCode) { throw MacPlayerError.serverError }
            throw MacPlayerError.unexpectedStatus(http.statusCode)
        }
        let responseToken = try JSONDecoder().decode(TokenResponse.self, from: data)
        let saved = SpotifyToken(
            accessToken: responseToken.accessToken,
            refreshToken: responseToken.refreshToken ?? previousRefreshToken,
            expiresAt: Date().addingTimeInterval(responseToken.expiresIn),
            scopes: responseToken.scope.map { Set($0.split(separator: " ").map(String.init)) } ?? previousScopes
        )
        token = saved
        try keychain.save(saved)
        return saved.accessToken
    }
}

/// Finishes the Spotify login wait once, from any queue.
/// `ASWebAuthenticationSession` calls its handler on a background queue and can call it again.
private nonisolated final class SpotifyLoginCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, any Error>?

    init(_ continuation: CheckedContinuation<URL, any Error>) {
        self.continuation = continuation
    }

    func finish(_ result: Result<URL, any Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        guard let pending else { return }
        switch result {
        case .success(let url): pending.resume(returning: url)
        case .failure(let error): pending.resume(throwing: error)
        }
    }
}

private struct MacSpotifyKeychain {
    private let service = "com.pandauprising.recordplayer.mac.spotify"
    private let account = "oauth-token"

    func save(_ token: SpotifyToken) throws {
        let data = try JSONEncoder().encode(token)
        delete()
        let status = SecItemAdd([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: data
        ] as CFDictionary, nil)
        guard status == errSecSuccess else { throw MacPlayerError.message("Spotify login could not be saved securely.") }
    }

    func load() -> SpotifyToken? {
        let query = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary
        var item: CFTypeRef?
        guard SecItemCopyMatching(query, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(SpotifyToken.self, from: data)
    }

    func delete() {
        SecItemDelete([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ] as CFDictionary)
    }
}

private extension String {
    var formEncoded: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? self
    }
}
