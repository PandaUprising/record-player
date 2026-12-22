import AppKit
import Foundation

/// Spotify Web API for the Mac app: library, queue, current playback and playback commands.
@MainActor
final class MacSpotifyWebAPI {
    struct Device: Decodable, Equatable, Sendable {
        let id: String?
        let isActive: Bool?
        let name: String?
        let type: String?
    }

    /// Playback plus whether the device Spotify is using is the Mac app.
    struct PlaybackInfo {
        let snapshot: PlaybackSnapshot
        /// True when the device playing is the Spotify app on this Mac.
        let isOnThisMac: Bool
    }

    private struct Page: Decodable { let items: [SpotifyPlaylist]; let next: URL? }
    private struct SavedAlbumPage: Decodable {
        struct Item: Decodable { let album: SpotifyAlbum }
        let items: [Item]
        let next: URL?
    }
    private struct SavedTracksPage: Decodable { let total: Int }
    private struct Profile: Decodable { let id: String }
    private struct DevicesResponse: Decodable { let devices: [Device] }

    private struct CurrentPlayback: Decodable {
        let isPlaying: Bool
        let progressMs: Int?
        let shuffleState: Bool?
        let repeatState: String?
        let item: Item?
        let context: Context?
        let device: Device?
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

    private struct QueueResponse: Decodable { let queue: [QueueItem] }
    private struct QueueItem: Decodable {
        let id: String?
        let uri: String
        let name: String
        let durationMs: Int
        let artists: [Artist]?
        let album: Album?
    }

    private struct CachedArtwork {
        let data: Data
        let colours: [ArtworkColour]
    }

    private let authorization: MacSpotifyAuth
    private let clientID: String
    private let session: URLSession
    private var artworkCache: [URL: CachedArtwork] = [:]
    /// The device Spotify reported as active most recently, used to resume there
    /// when Spotify no longer has an active device.
    private var lastActiveDeviceID: String?
    /// True when the device in `lastActiveDeviceID` is this Mac.
    private var lastActiveDeviceIsOnThisMac = false

    init(authorization: MacSpotifyAuth, clientID: String, session: URLSession = .shared) {
        self.authorization = authorization
        self.clientID = clientID
        self.session = session
    }

    // MARK: - Library

    func playlists() async throws -> [SpotifyPlaylist] {
        var result: [SpotifyPlaylist] = []
        var next: URL? = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50")
        while let url = next {
            let data = try await authorizedData(method: "GET", url: url)
            let page = try decode(Page.self, from: data)
            result.append(contentsOf: page.items)
            next = page.next
        }
        return result
    }

    func savedAlbums() async throws -> [SpotifyAlbum] {
        var result: [SpotifyAlbum] = []
        var next: URL? = URL(string: "https://api.spotify.com/v1/me/albums?limit=50")
        while let url = next {
            let data = try await authorizedData(method: "GET", url: url)
            let page = try decode(SavedAlbumPage.self, from: data)
            result.append(contentsOf: page.items.map(\.album))
            next = page.next
        }
        return result
    }

    func likedSongs() async throws -> LibraryItem {
        let countData = try await authorizedData(method: "GET", url: URL(string: "https://api.spotify.com/v1/me/tracks?limit=1")!)
        let count = try decode(SavedTracksPage.self, from: countData).total
        let profileData = try await authorizedData(method: "GET", url: URL(string: "https://api.spotify.com/v1/me")!)
        let userID = try decode(Profile.self, from: profileData).id
        return .likedSongs(count: count, userID: userID)
    }

    // MARK: - Now playing and queue

    func currentPlayback() async throws -> PlaybackInfo? {
        let data = try await authorizedData(method: "GET", url: URL(string: "https://api.spotify.com/v1/me/player")!)
        guard !data.isEmpty else { return nil }
        let playback = try decode(CurrentPlayback.self, from: data)
        guard let item = playback.item else { return nil }
        if playback.device?.isActive == true, let id = playback.device?.id {
            lastActiveDeviceID = id
            lastActiveDeviceIsOnThisMac = Self.isThisMac(playback.device)
        }

        let artworkURL = item.album.images.first?.url
        let artwork = await artwork(for: artworkURL)
        let paletteIndex = item.uri.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % ArtworkPalette.allCases.count }
        let track = PlayerTrack(
            id: item.uri,
            title: item.name,
            artist: item.artists.map(\.name).joined(separator: ", "),
            album: item.album.name,
            duration: TimeInterval(item.durationMs) / 1_000,
            artworkURL: artworkURL,
            artworkIdentifier: artworkURL?.absoluteString,
            artworkData: artwork?.data,
            artworkColours: artwork?.colours ?? [],
            palette: ArtworkPalette.allCases[paletteIndex]
        )
        let snapshot = PlaybackSnapshot(
            track: track,
            isPlaying: playback.isPlaying,
            elapsedTime: TimeInterval(playback.progressMs ?? 0) / 1_000,
            shuffleEnabled: playback.shuffleState ?? false,
            contextURI: playback.context?.uri,
            repeatMode: RepeatMode(rawValue: playback.repeatState ?? "off") ?? .off
        )
        return PlaybackInfo(
            snapshot: snapshot,
            isOnThisMac: Self.isThisMac(playback.device)
        )
    }

    func queue() async throws -> [QueueTrack] {
        let data = try await authorizedData(method: "GET", url: URL(string: "https://api.spotify.com/v1/me/player/queue")!)
        let response = try decode(QueueResponse.self, from: data)
        return response.queue.compactMap { item in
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
    }

    // MARK: - Playback commands

    func devices() async throws -> [Device] {
        let data = try await authorizedData(method: "GET", url: URL(string: "https://api.spotify.com/v1/me/player/devices")!)
        return try decode(DevicesResponse.self, from: data).devices
    }

    /// The Spotify device that belongs to this Mac, when the desktop app is open.
    func macDeviceID() async -> String? {
        guard let devices = try? await devices() else { return nil }
        let computers = devices.filter { ($0.type ?? "").lowercased() == "computer" && $0.id != nil }
        guard !computers.isEmpty else { return nil }
        if let match = computers.first(where: { Self.isThisMac($0) }) { return match.id }
        if let active = computers.first(where: { $0.isActive == true }) { return active.id }
        return computers.first?.id
    }

    /// True when the device is a computer with this Mac's name.
    private static func isThisMac(_ device: Device?) -> Bool {
        guard let device, (device.type ?? "").lowercased() == "computer" else { return false }
        let name = normalizedName(device.name ?? "")
        guard !name.isEmpty else { return false }
        return thisMacNames().contains(name)
    }

    private static func thisMacNames() -> [String] {
        [Host.current().localizedName, ProcessInfo.processInfo.hostName]
            .compactMap { $0.map(normalizedName) }
            .filter { !$0.isEmpty }
    }

    /// Keeps only letters and numbers, so "iZac’s MacBook Pro", "iZac's MacBook Pro"
    /// and "izacs-macbook-pro.local" all compare equal.
    private static func normalizedName(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    func playContext(uri: String?, preferMacDevice: Bool = true) async throws {
        var body: [String: Any] = [:]
        if let uri {
            body["context_uri"] = uri
            body["offset"] = ["position": 0]
        }
        try await play(body: body, preferMacDevice: preferMacDevice && uri != nil)
    }

    func playTrack(uri: String, preferMacDevice: Bool) async throws {
        try await play(body: ["uris": [uri]], preferMacDevice: preferMacDevice)
    }

    /// True when the device recorded in `lastActiveDeviceID` is another device,
    /// for example an iPhone sending audio over AirPlay.
    var lastActiveDeviceIsRemote: Bool { lastActiveDeviceID != nil && !lastActiveDeviceIsOnThisMac }

    /// Resumes on whichever device Spotify is using, for example an iPhone that is
    /// sending audio over AirPlay. If Spotify lost the active device, or a phone
    /// refuses the plain resume, try the device that was active last: play on it by
    /// id, then ask Spotify to transfer playback there and start it. Fall back to
    /// the Mac Spotify app only when the last active device was this Mac or unknown.
    func resume() async throws {
        var failure: MacPlayerError = .noActiveDevice
        do {
            try await command("PUT", path: "/me/player/play", body: [:])
            return
        } catch let error as MacPlayerError where Self.shouldRetryResume(error) {
            failure = error
        }

        if let targetID = lastActiveDeviceID, !lastActiveDeviceIsOnThisMac {
            do {
                try await command("PUT", path: "/me/player/play", query: [URLQueryItem(name: "device_id", value: targetID)], body: [:])
                return
            } catch MacPlayerError.forbidden {
                throw MacPlayerError.forbidden
            } catch let error as MacPlayerError where Self.isFatalResumeError(error) {
                throw error
            } catch {
                // Try the transfer below.
            }
            do {
                // Some phones refuse both a plain resume and play by id, but accept
                // a transfer that starts playback on the device.
                try await command("PUT", path: "/me/player", body: ["device_ids": [targetID], "play": true])
                return
            } catch MacPlayerError.forbidden {
                throw MacPlayerError.forbidden
            } catch let error as MacPlayerError where Self.isFatalResumeError(error) {
                throw error
            } catch { }
            throw MacPlayerError.message("Spotify could not resume on the device that was playing. Open Spotify on that device, then try again.")
        }

        guard let deviceID = await macDeviceID() else { throw failure }
        try await command("PUT", path: "/me/player/play", query: [URLQueryItem(name: "device_id", value: deviceID)], body: [:])
    }

    /// True when a failed resume may still work on the device that was active last.
    private static func shouldRetryResume(_ error: MacPlayerError) -> Bool {
        switch error {
        case .noActiveDevice, .restricted, .serverError, .unexpectedStatus(_):
            return true
        default:
            return false
        }
    }

    /// True when trying another device or request shape cannot help.
    private static func isFatalResumeError(_ error: MacPlayerError) -> Bool {
        switch error {
        case .authorizationRequired, .rateLimited, .offline:
            return true
        default:
            return false
        }
    }

    func pause() async throws {
        try await command("PUT", path: "/me/player/pause", body: [:])
    }

    func next() async throws {
        try await command("POST", path: "/me/player/next")
    }

    func previous() async throws {
        try await command("POST", path: "/me/player/previous")
    }

    func seek(toMilliseconds position: Int) async throws {
        try await command("PUT", path: "/me/player/seek", query: [URLQueryItem(name: "position_ms", value: String(max(0, position)))])
    }

    func setShuffle(_ enabled: Bool) async throws {
        try await command("PUT", path: "/me/player/shuffle", query: [URLQueryItem(name: "state", value: enabled ? "true" : "false")])
    }

    func setRepeat(_ mode: RepeatMode) async throws {
        try await command("PUT", path: "/me/player/repeat", query: [URLQueryItem(name: "state", value: mode.rawValue)])
    }

    // MARK: - Networking helpers

    private func play(body: [String: Any], preferMacDevice: Bool) async throws {
        if preferMacDevice, let deviceID = await macDeviceID() {
            do {
                try await command("PUT", path: "/me/player/play", query: [URLQueryItem(name: "device_id", value: deviceID)], body: body)
                return
            } catch MacPlayerError.noActiveDevice {
                // The remembered device may be stale. Try the active device instead.
            }
        }
        try await command("PUT", path: "/me/player/play", body: body)
    }

    private func command(_ method: String, path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws {
        var components = URLComponents(string: "https://api.spotify.com/v1\(path)")!
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw MacPlayerError.invalidResponse }
        var retries = 0
        while true {
            do {
                _ = try await authorizedData(method: method, url: url, json: body)
                return
            } catch MacPlayerError.serverError where method == "PUT" && retries < 2 {
                // Spotify's player commands sometimes answer with a server error
                // once. Try again before giving up.
                retries += 1
                try? await Task.sleep(for: .milliseconds(retries == 1 ? 250 : 600))
            }
        }
    }

    private func authorizedData(method: String, url: URL, json: [String: Any]? = nil) async throws -> Data {
        var retriedAuthorization = false
        while true {
            let token = try await authorization.validAccessToken(clientID: clientID)
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let json {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: json)
            }
            let data: Data
            let response: URLResponse
            do { (data, response) = try await session.data(for: request) }
            catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw MacPlayerError.offline
            }
            guard let http = response as? HTTPURLResponse else { throw MacPlayerError.invalidResponse }
            switch http.statusCode {
            case 200..<300:
                return data
            case 401 where !retriedAuthorization:
                retriedAuthorization = true
                authorization.invalidateAccessToken()
            case 401:
                throw MacPlayerError.authorizationRequired
            case 403:
                // Spotify uses 403 for Premium limits and for devices that refuse
                // the command (some phones do this for a plain resume).
                let message = Self.spotifyErrorMessage(from: data).lowercased()
                if message.contains("premium") || message.contains("allowlist") {
                    throw MacPlayerError.forbidden
                }
                throw MacPlayerError.restricted
            case 404:
                throw MacPlayerError.noActiveDevice
            case 429:
                throw MacPlayerError.rateLimited
            case 500..<600:
                throw MacPlayerError.serverError
            default:
                throw MacPlayerError.unexpectedStatus(http.statusCode)
            }
        }
    }

    /// The `error.message` text from a Spotify error response, when there is one.
    private static func spotifyErrorMessage(from data: Data) -> String {
        struct ErrorResponse: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
        }
        guard let response = try? JSONDecoder().decode(ErrorResponse.self, from: data) else { return "" }
        return response.error?.message ?? ""
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }

    private func artwork(for url: URL?) async -> CachedArtwork? {
        guard let url else { return nil }
        if let cached = artworkCache[url] { return cached }
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else { return nil }
        let colours = NSImage(data: data).map { ArtworkColourAnalyzer.colours(from: $0) } ?? []
        let cached = CachedArtwork(data: data, colours: colours)
        if artworkCache.count >= 24, let key = artworkCache.keys.first {
            artworkCache.removeValue(forKey: key)
        }
        artworkCache[url] = cached
        return cached
    }
}
