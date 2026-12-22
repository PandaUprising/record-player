import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SpotifyiOS
import UIKit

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
            throw PlayerError.message("Could not create a secure Spotify login request.")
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

@MainActor
protocol SpotifyAuthorizing: AnyObject {
    var hasStoredAuthorization: Bool { get }
    var requiresScopeUpgrade: Bool { get }
    func authorize(clientID: String) async throws -> String
    func validAccessToken(clientID: String) async throws -> String
    func invalidateAccessToken()
    func clear()
}

@MainActor
final class SpotifyAuthorizationService: NSObject, SpotifyAuthorizing, ASWebAuthenticationPresentationContextProviding {
    static let redirectURI = URL(string: "record-player-login://spotify-callback")!
    static let scopes = [
        "app-remote-control",
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-read-currently-playing",
        "user-read-playback-state",
        "user-library-read",
        "user-read-private"
    ]

    private let session: URLSession
    private var token: SpotifyToken?
    private var webSession: ASWebAuthenticationSession?
    private let keychain = SpotifyKeychain()
    private(set) var requiresScopeUpgrade = false

    init(session: URLSession = .shared) {
        self.session = session
        let restoredToken = keychain.load()
        if restoredToken?.scopes?.isSuperset(of: Set(Self.scopes)) == true {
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
        guard let authorizationURL = components.url else { throw PlayerError.invalidResponse }
        requiresScopeUpgrade = false

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: authorizationURL, callbackURLScheme: "record-player-login") { url, error in
                if let error { continuation.resume(throwing: error) }
                else if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: PlayerError.invalidResponse) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            guard session.start() else {
                continuation.resume(throwing: PlayerError.message("Spotify login could not be opened."))
                return
            }
        }
        webSession = nil

        let values = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard values.first(where: { $0.name == "state" })?.value == pkce.state else {
            throw PlayerError.message("Spotify login state did not match. Please try again.")
        }
        if let message = values.first(where: { $0.name == "error" })?.value {
            throw PlayerError.message("Spotify login failed: \(message)")
        }
        guard let code = values.first(where: { $0.name == "code" })?.value else { throw PlayerError.invalidResponse }
        return try await exchange(code: code, verifier: pkce.verifier, clientID: clientID)
    }

    func validAccessToken(clientID: String) async throws -> String {
        guard let token else { throw PlayerError.authorizationRequired }
        if token.isFresh { return token.accessToken }
        guard let refreshToken = token.refreshToken else {
            clear()
            throw PlayerError.authorizationRequired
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
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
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
            throw PlayerError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw PlayerError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            if http.statusCode == 400 || http.statusCode == 401 { clear(); throw PlayerError.authorizationRequired }
            throw PlayerError.invalidResponse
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

@MainActor
final class SpotifyCurrentPlaybackService: CurrentPlaybackServicing, WebPlaybackControlling {
    private struct Response: Decodable {
        let isPlaying: Bool
        let progressMs: Int?
        let shuffleState: Bool
        let repeatState: String
        let item: Item?
        let context: Context?
    }

    private struct Item: Decodable {
        let uri: String
        let name: String
        let durationMs: Int
        let artists: [Artist]
        let album: Album
    }

    private struct Artist: Decodable { let name: String }
    private struct Album: Decodable { let name: String; let images: [Image] }
    private struct Image: Decodable { let url: URL }
    private struct Context: Decodable { let uri: String }

    private let authorization: any SpotifyAuthorizing
    private let clientID: String
    private let session: URLSession
    private struct CachedArtwork {
        let data: Data
        let colours: [ArtworkColour]
    }

    private var artworkCache: [URL: CachedArtwork] = [:]
    private var currentDurationMilliseconds = 0

    init(authorization: any SpotifyAuthorizing, clientID: String, session: URLSession = .shared) {
        self.authorization = authorization
        self.clientID = clientID
        self.session = session
    }

    func currentPlayback() async throws -> PlaybackSnapshot? {
        var retriedAuthorization = false
        while true {
            let token = try await authorization.validAccessToken(clientID: clientID)
            var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let data: Data
            let response: URLResponse
            do { (data, response) = try await session.data(for: request) }
            catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw PlayerError.offline
            }
            guard let http = response as? HTTPURLResponse else { throw PlayerError.invalidResponse }
            switch http.statusCode {
            case 204:
                return nil
            case 200..<300:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                let playback = try decoder.decode(Response.self, from: data)
                guard let item = playback.item else { return nil }
                currentDurationMilliseconds = item.durationMs
                let artworkURL = item.album.images.first?.url
                let artwork = try await artwork(for: artworkURL)
                let artworkData = artwork?.data
                let artworkColours = artwork?.colours ?? []
                let paletteIndex = item.uri.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % ArtworkPalette.allCases.count }
                return PlaybackSnapshot(
                    track: PlayerTrack(
                        id: item.uri,
                        title: item.name,
                        artist: item.artists.map(\.name).joined(separator: ", "),
                        album: item.album.name,
                        duration: TimeInterval(item.durationMs) / 1_000,
                        artworkURL: artworkURL,
                        artworkIdentifier: artworkURL?.absoluteString,
                        artworkData: artworkData,
                        artworkColours: artworkColours,
                        palette: ArtworkPalette.allCases[paletteIndex]
                    ),
                    isPlaying: playback.isPlaying,
                    elapsedTime: TimeInterval(playback.progressMs ?? 0) / 1_000,
                    shuffleEnabled: playback.shuffleState,
                    contextURI: playback.context?.uri,
                    repeatMode: RepeatMode(rawValue: playback.repeatState) ?? .off
                )
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401:
                throw PlayerError.authorizationRequired
            case 403:
                throw PlayerError.forbidden
            case 429:
                throw PlayerError.rateLimited
            default:
                throw PlayerError.invalidResponse
            }
        }
    }

    // MARK: Web playback control

    func resume() async throws {
        try await control(method: "PUT", path: "/v1/me/player/play")
    }

    func pause() async throws {
        try await control(method: "PUT", path: "/v1/me/player/pause")
    }

    func skipForward() async throws {
        try await control(method: "POST", path: "/v1/me/player/next")
    }

    func skipBackward() async throws {
        try await control(method: "POST", path: "/v1/me/player/previous")
    }

    func seek(to progress: Double) async throws {
        let position = Int(Double(currentDurationMilliseconds) * min(max(progress, 0), 1))
        try await control(method: "PUT", path: "/v1/me/player/seek?position_ms=\(position)")
    }

    func setShuffle(_ enabled: Bool) async throws {
        try await control(method: "PUT", path: "/v1/me/player/shuffle?state=\(enabled)")
    }

    func setRepeat(_ mode: RepeatMode) async throws {
        let state: String = switch mode {
        case .off: "off"
        case .context: "context"
        case .track: "track"
        }
        try await control(method: "PUT", path: "/v1/me/player/repeat?state=\(state)")
    }

    func play(contextURI: String) async throws {
        try await control(method: "PUT", path: "/v1/me/player/play", body: ["context_uri": contextURI])
    }

    func playTrack(uri: String) async throws {
        try await control(method: "PUT", path: "/v1/me/player/play", body: ["uris": [uri]])
    }

    /// Sends a Spotify player command. A resume with no body keeps the current context,
    /// so a paused session such as Spotify DJ continues where it stopped.
    private func control(method: String, path: String, body: [String: Any]? = nil) async throws {
        var retriedAuthorization = false
        while true {
            let token = try await authorization.validAccessToken(clientID: clientID)
            var request = URLRequest(url: URL(string: "https://api.spotify.com\(path)")!)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let data: Data
            let response: URLResponse
            do { (data, response) = try await session.data(for: request) }
            catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw PlayerError.offline
            }
            guard let http = response as? HTTPURLResponse else { throw PlayerError.invalidResponse }
            switch http.statusCode {
            case 200..<300:
                return
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401: throw PlayerError.authorizationRequired
            case 403: throw PlayerError.forbidden
            case 404: throw PlayerError.noActiveDevice
            case 429: throw PlayerError.rateLimited
            default: throw PlayerError.invalidResponse
            }
        }
    }

    private func artwork(for url: URL?) async throws -> CachedArtwork? {
        guard let url else { return nil }
        if let cached = artworkCache[url] { return cached }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else { return nil }
        let colours = UIImage(data: data).map { ArtworkColourAnalyzer.colours(from: $0) } ?? []
        let cached = CachedArtwork(data: data, colours: colours)
        if artworkCache.count >= 16, let existingKey = artworkCache.keys.first {
            artworkCache.removeValue(forKey: existingKey)
        }
        artworkCache[url] = cached
        return cached
    }
}

@MainActor
final class SpotifyPersonalLibraryService: PersonalLibraryServicing {
    private struct Page: Decodable { let items: [SpotifyPlaylist]; let next: URL? }
    private struct SavedAlbumPage: Decodable {
        struct Item: Decodable { let album: SpotifyAlbum }
        let items: [Item]
        let next: URL?
    }
    private struct SavedTracksPage: Decodable { let total: Int }
    private struct Profile: Decodable { let id: String }
    private let authorization: any SpotifyAuthorizing
    private let clientID: String
    private let session: URLSession

    init(authorization: any SpotifyAuthorizing, clientID: String, session: URLSession = .shared) {
        self.authorization = authorization
        self.clientID = clientID
        self.session = session
    }

    func playlists() async throws -> [SpotifyPlaylist] {
        var result: [SpotifyPlaylist] = []
        var next: URL? = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50")
        var retriedAuthorization = false
        while let url = next {
            let token = try await authorization.validAccessToken(clientID: clientID)
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let data: Data
            let response: URLResponse
            do { (data, response) = try await session.data(for: request) }
            catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw PlayerError.offline
            }
            guard let http = response as? HTTPURLResponse else { throw PlayerError.invalidResponse }
            switch http.statusCode {
            case 200..<300:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                let page = try decoder.decode(Page.self, from: data)
                result.append(contentsOf: page.items)
                next = page.next
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401: throw PlayerError.authorizationRequired
            case 403: throw PlayerError.forbidden
            case 429: throw PlayerError.rateLimited
            default: throw PlayerError.invalidResponse
            }
        }
        return result
    }

    func savedAlbums() async throws -> [SpotifyAlbum] {
        var result: [SpotifyAlbum] = []
        var next: URL? = URL(string: "https://api.spotify.com/v1/me/albums?limit=50")
        var retriedAuthorization = false
        while let url = next {
            let (data, response) = try await response(for: url)
            switch response.statusCode {
            case 200..<300:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                let page = try decoder.decode(SavedAlbumPage.self, from: data)
                result.append(contentsOf: page.items.map(\.album))
                next = page.next
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401: throw PlayerError.authorizationRequired
            case 403: throw PlayerError.forbidden
            case 429: throw PlayerError.rateLimited
            default: throw PlayerError.invalidResponse
            }
        }
        return result
    }

    func likedSongs() async throws -> LibraryItem {
        let count = try await likedSongsCount()
        let userID: String = try await decode(Profile.self, from: URL(string: "https://api.spotify.com/v1/me")!).id
        return .likedSongs(count: count, userID: userID)
    }

    private func likedSongsCount() async throws -> Int {
        var retriedAuthorization = false
        while true {
            let (data, response) = try await response(for: URL(string: "https://api.spotify.com/v1/me/tracks?limit=1")!)
            switch response.statusCode {
            case 200..<300:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                return try decoder.decode(SavedTracksPage.self, from: data).total
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401: throw PlayerError.authorizationRequired
            case 403: throw PlayerError.forbidden
            case 429: throw PlayerError.rateLimited
            default: throw PlayerError.invalidResponse
            }
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from url: URL) async throws -> Value {
        var retriedAuthorization = false
        while true {
            let (data, response) = try await response(for: url)
            switch response.statusCode {
            case 200..<300:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                return try decoder.decode(Value.self, from: data)
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401: throw PlayerError.authorizationRequired
            case 403: throw PlayerError.forbidden
            case 429: throw PlayerError.rateLimited
            default: throw PlayerError.invalidResponse
            }
        }
    }

    private func response(for url: URL) async throws -> (Data, HTTPURLResponse) {
        let token = try await authorization.validAccessToken(clientID: clientID)
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw PlayerError.invalidResponse }
            return (data, http)
        } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
            throw PlayerError.offline
        }
    }
}

@MainActor
final class SpotifyPlaybackQueueService: PlaybackQueueServicing {
    private struct Response: Decodable { let queue: [Item] }
    private struct Item: Decodable {
        let id: String?
        let uri: String
        let name: String
        let durationMs: Int
        let artists: [Artist]?
        let album: Album?
    }
    private struct Artist: Decodable { let name: String }
    private struct Album: Decodable { let name: String; let images: [Image] }
    private struct Image: Decodable { let url: URL }

    private let authorization: any SpotifyAuthorizing
    private let clientID: String
    private let session: URLSession

    init(authorization: any SpotifyAuthorizing, clientID: String, session: URLSession = .shared) {
        self.authorization = authorization
        self.clientID = clientID
        self.session = session
    }

    func queue() async throws -> [QueueTrack] {
        var retriedAuthorization = false
        while true {
            let token = try await authorization.validAccessToken(clientID: clientID)
            var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/queue")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let data: Data
            let response: URLResponse
            do { (data, response) = try await session.data(for: request) }
            catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw PlayerError.offline
            }
            guard let http = response as? HTTPURLResponse else { throw PlayerError.invalidResponse }
            switch http.statusCode {
            case 200..<300:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                return try decoder.decode(Response.self, from: data).queue.compactMap { item in
                    guard let artists = item.artists, let album = item.album else { return nil }
                    return QueueTrack(
                        id: item.id ?? item.uri,
                        title: item.name,
                        artist: artists.map(\.name).joined(separator: ", "),
                        album: album.name,
                        artworkURL: album.images.first?.url,
                        spotifyURI: item.uri,
                        duration: TimeInterval(item.durationMs) / 1_000
                    )
                }
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401: throw PlayerError.authorizationRequired
            case 403: throw PlayerError.forbidden
            case 429: throw PlayerError.rateLimited
            default: throw PlayerError.invalidResponse
            }
        }
    }
}

@MainActor
final class SpotifyPlaybackController: NSObject, PlaybackControlling, SPTAppRemoteDelegate, SPTAppRemotePlayerStateDelegate {
    private let appRemote: SPTAppRemote
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?
    private var connectionContinuations: [CheckedContinuation<Void, Error>] = []
    private var currentDurationMilliseconds = 0
    private var stateRefreshTask: Task<Void, Never>?
    private var connectionTimeoutTask: Task<Void, Never>?
    private var disconnectContinuation: AsyncStream<Void>.Continuation?
    private var isIntentionalDisconnect = false
    private let artworkCache = TrackArtworkCache()

    private final class CommandCompletion {
        private var continuation: CheckedContinuation<Void, Error>?
        private var timeoutTask: Task<Void, Never>?

        init(_ continuation: CheckedContinuation<Void, Error>) {
            self.continuation = continuation
        }

        func startTimeout() {
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                self?.finish(error: PlayerError.message("Spotify did not respond. Please try again."))
            }
        }

        func finish(error: Error? = nil) {
            guard let continuation else { return }
            self.continuation = nil
            timeoutTask?.cancel()
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume() }
        }
    }

    lazy var snapshots: AsyncStream<PlaybackSnapshot> = AsyncStream { self.continuation = $0 }
    lazy var disconnects: AsyncStream<Void> = AsyncStream { self.disconnectContinuation = $0 }

    init(clientID: String) {
        let configuration = SPTConfiguration(clientID: clientID, redirectURL: SpotifyAuthorizationService.redirectURI)
        configuration.playURI = nil
        appRemote = SPTAppRemote(configuration: configuration, logLevel: .none)
        super.init()
        appRemote.delegate = self
    }

    /// Connects App Remote without opening Spotify or changing what it plays.
    func connect(accessToken: String) async throws {
        if appRemote.isConnected {
            schedulePlayerStateRefresh()
            return
        }
        isIntentionalDisconnect = false
        guard UIApplication.shared.canOpenURL(URL(string: "spotify:")!) else { throw PlayerError.spotifyNotInstalled }
        try await withCheckedThrowingContinuation { continuation in
            connectionContinuations.append(continuation)
            guard connectionContinuations.count == 1 else { return }
            appRemote.connectionParameters.accessToken = accessToken
            appRemote.connect()
            // Spotify may not call back when it is not running. Stop waiting after a few
            // seconds so controls never hang, and let the caller use the Web API instead.
            connectionTimeoutTask?.cancel()
            connectionTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                self?.finishConnection(throwing: PlayerError.notConnected)
            }
        }
    }

    func handleOpenURL(_ url: URL) -> Bool {
        guard let parameters = appRemote.authorizationParameters(from: url) else { return false }
        if let accessToken = parameters[SPTAppRemoteAccessTokenKey] {
            appRemote.connectionParameters.accessToken = accessToken
            appRemote.connect()
        } else {
            let message = parameters[SPTAppRemoteErrorDescriptionKey] ?? "Spotify authorization did not complete."
            finishConnection(throwing: PlayerError.message(message))
        }
        return true
    }

    func disconnect() {
        stateRefreshTask?.cancel()
        isIntentionalDisconnect = true
        appRemote.disconnect()
    }

    func play(contextURI: String?) async throws {
        try await perform(contextURI.map(RemoteCommand.play) ?? .resume)
    }

    func pause() async throws { try await perform(.pause) }
    func skipForward() async throws { try await perform(.next) }
    func skipBackward() async throws { try await perform(.previous) }
    func seek(to progress: Double) async throws {
        let position = Int(Double(currentDurationMilliseconds) * min(max(progress, 0), 1))
        try await perform(.seek(position))
    }
    func setShuffle(_ enabled: Bool) async throws { try await perform(.shuffle(enabled)) }
    func setRepeat(_ mode: RepeatMode) async throws { try await perform(.repeatMode(mode)) }
    func playTrack(uri: String) async throws { try await perform(.play(uri)) }

    /// Opens Spotify and starts the chosen playlist, album or track. Used only when the
    /// Web API has no active device. Pause, resume and other controls never use this, so
    /// they cannot replace the session Spotify already has (such as Spotify DJ).
    func openAndPlay(uri: String) async throws {
        guard UIApplication.shared.canOpenURL(URL(string: "spotify:")!) else { throw PlayerError.spotifyNotInstalled }
        let opened = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            appRemote.authorizeAndPlayURI(uri, asRadio: false, additionalScopes: nil) { opened in
                continuation.resume(returning: opened)
            }
        }
        guard opened else { throw PlayerError.spotifyNotInstalled }
        isIntentionalDisconnect = false
    }

    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        isIntentionalDisconnect = false
        appRemote.playerAPI?.delegate = self
        appRemote.playerAPI?.subscribe(toPlayerState: { [weak self] _, _ in
            self?.schedulePlayerStateRefresh()
        })
        schedulePlayerStateRefresh()
        finishConnection()
    }

    private func schedulePlayerStateRefresh() {
        stateRefreshTask?.cancel()
        stateRefreshTask = Task { [weak self] in
            guard let self else { return }
            let delays: [Duration] = [.zero, .milliseconds(250), .milliseconds(750), .milliseconds(1_500)]
            for delay in delays {
                if delay != .zero {
                    try? await Task.sleep(for: delay)
                }
                guard !Task.isCancelled, appRemote.isConnected else { return }
                requestCurrentPlayerState()
            }
        }
    }

    private func requestCurrentPlayerState() {
        appRemote.playerAPI?.getPlayerState { [weak self] state, _ in
            guard let state = state as? SPTAppRemotePlayerState else { return }
            self?.playerStateDidChange(state)
        }
    }

    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        stateRefreshTask?.cancel()
        if !connectionContinuations.isEmpty {
            finishConnection(throwing: error ?? PlayerError.notConnected)
            return
        }
        if isIntentionalDisconnect {
            isIntentionalDisconnect = false
            return
        }
        disconnectContinuation?.yield(())
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        finishConnection(throwing: PlayerError.message("Open Spotify, then try that control again."))
    }

    func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
        let track = playerState.track
        currentDurationMilliseconds = Int(track.duration)
        let identifier = track.imageIdentifier
        let cachedArtwork = artworkCache.begin(trackID: track.uri, imageIdentifier: identifier)
        publish(playerState, artworkData: cachedArtwork)

        guard cachedArtwork == nil else { return }
        appRemote.imageAPI?.fetchImage(forItem: track, with: CGSize(width: 1_024, height: 1_024)) { [weak self] image, _ in
            guard let self,
                  let image = image as? UIImage,
                  let artworkData = image.jpegData(compressionQuality: 0.92),
                  self.artworkCache.store(artworkData, imageIdentifier: identifier, trackID: track.uri) else { return }
            self.publish(playerState, artworkData: artworkData)
        }
    }

    private func publish(_ playerState: SPTAppRemotePlayerState, artworkData: Data?) {
        let track = playerState.track
        let palette = ArtworkPalette.allCases[abs(track.uri.hashValue) % ArtworkPalette.allCases.count]
        let artworkColours = artworkData
            .flatMap(UIImage.init(data:))
            .map { ArtworkColourAnalyzer.colours(from: $0) } ?? []
        continuation?.yield(PlaybackSnapshot(
            track: PlayerTrack(
                id: track.uri,
                title: track.name,
                artist: track.artist.name,
                album: track.album.name,
                duration: TimeInterval(track.duration) / 1_000,
                artworkIdentifier: track.imageIdentifier,
                artworkData: artworkData,
                artworkColours: artworkColours,
                palette: palette
            ),
            isPlaying: !playerState.isPaused,
            elapsedTime: TimeInterval(playerState.playbackPosition) / 1_000,
            shuffleEnabled: playerState.playbackOptions.isShuffling,
            contextURI: playerState.contextURI.absoluteString,
            contextName: playerState.contextTitle.isEmpty ? nil : playerState.contextTitle,
            repeatMode: repeatMode(from: playerState.playbackOptions.repeatMode)
        ))
    }

    private enum RemoteCommand {
        case play(String), resume, pause, next, previous, seek(Int), shuffle(Bool), repeatMode(RepeatMode)
    }

    private func finishConnection(throwing error: Error? = nil) {
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        let continuations = connectionContinuations
        connectionContinuations.removeAll()
        for continuation in continuations {
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume() }
        }
    }

    private func perform(_ command: RemoteCommand) async throws {
        guard appRemote.isConnected else { throw PlayerError.notConnected }
        guard let playerAPI = appRemote.playerAPI else { throw PlayerError.notConnected }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let completion = CommandCompletion(continuation)
            completion.startTimeout()
            let callback: SPTAppRemoteCallback = { _, error in
                completion.finish(error: error)
            }
            switch command {
            case .play(let uri): playerAPI.play(uri, callback: callback)
            case .resume: playerAPI.resume(callback)
            case .pause: playerAPI.pause(callback)
            case .next: playerAPI.skip(toNext: callback)
            case .previous: playerAPI.skip(toPrevious: callback)
            case .seek(let position): playerAPI.seek(toPosition: position, callback: callback)
            case .shuffle(let enabled): playerAPI.setShuffle(enabled, callback: callback)
            case .repeatMode(let mode):
                let spotifyMode: SPTAppRemotePlaybackOptionsRepeatMode = switch mode {
                case .off: .off
                case .context: .context
                case .track: .track
                }
                playerAPI.setRepeatMode(spotifyMode, callback: callback)
            }
        }
    }

    private func repeatMode(from mode: SPTAppRemotePlaybackOptionsRepeatMode) -> RepeatMode {
        switch mode {
        case .track: .track
        case .context: .context
        default: .off
        }
    }

}

private struct SpotifyKeychain {
    private let service = "com.pandauprising.recordplayer.spotify"
    private let account = "oauth-token"

    func save(_ token: SpotifyToken) throws {
        let data = try JSONEncoder().encode(token)
        delete()
        let status = SecItemAdd([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecValueData: data] as CFDictionary, nil)
        guard status == errSecSuccess else { throw PlayerError.message("Spotify login could not be saved securely.") }
    }

    func load() -> SpotifyToken? {
        let query = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne] as CFDictionary
        var item: CFTypeRef?
        guard SecItemCopyMatching(query, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(SpotifyToken.self, from: data)
    }

    func delete() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account] as CFDictionary)
    }
}

private extension String {
    var formEncoded: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? self
    }
}
