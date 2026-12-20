import Foundation
import Observation

@Observable
@MainActor
final class PlayerViewModel {
    private var playbackController: any PlaybackControlling
    private var libraryService: any PersonalLibraryServicing
    private var currentPlaybackService: (any CurrentPlaybackServicing)?
    private var queueService: any PlaybackQueueServicing
    private let cracklePlayer: any VinylEffectPlaying
    private let authorization: SpotifyAuthorizationService?
    private let defaults: UserDefaults
    private let isDemo: Bool
    private var snapshotTask: Task<Void, Never>?
    private var pendingPlayTask: Task<Void, Never>?
    private var queuePlayTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var externalSyncTask: Task<Void, Never>?
    private var webPlaybackTask: Task<Void, Never>?
    private var selectedContextHasStarted = false
    private var hasRemotePlaybackContext = false
    private(set) var isUsingWebPlaybackFallback = false

    private(set) var playlists: [SpotifyPlaylist] = []
    private(set) var albums: [SpotifyAlbum] = []
    private(set) var likedSongs = LibraryItem.likedSongs(count: 0)
    private(set) var selectedLibraryItem: LibraryItem?
    private(set) var queueTracks: [QueueTrack] = []
    private(set) var isQueueLoading = false
    private(set) var queueErrorMessage: String?
    private(set) var repeatMode: RepeatMode = .off
    private(set) var lastSuccessfulSync: Date?
    private(set) var lastLibraryRefresh: Date?
    private var libraryRefreshCount = 0
    private(set) var connectionTransport: ConnectionTransport
    private(set) var currentTrack = DemoCatalog.tracks[0]
    private(set) var currentContextName: String?
    private(set) var elapsedTime: TimeInterval = 38
    private(set) var phase: PlaybackPhase = .ready
    private(set) var connectionState: ConnectionState
    private(set) var isLoading = true
    var isRefreshingLibrary: Bool { libraryRefreshCount > 0 }
    private(set) var errorMessage: String?
    var selectedTab: AppTab = .library
    var librarySection: LibrarySection {
        didSet { defaults.set(librarySection.rawValue, forKey: Keys.librarySection) }
    }
    var clientID: String {
        didSet { defaults.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.clientID) }
    }
    var shuffleEnabled: Bool {
        didSet {
            defaults.set(shuffleEnabled, forKey: Keys.shuffle)
            Task { await applyShuffle() }
        }
    }
    var crackleEnabled: Bool {
        didSet { defaults.set(crackleEnabled, forKey: Keys.crackle) }
    }
    var preventScreenSleep: Bool {
        didSet { defaults.set(preventScreenSleep, forKey: Keys.preventScreenSleep) }
    }
    var vinylStyle: VinylStyle {
        didSet { defaults.set(vinylStyle.rawValue, forKey: Keys.vinylStyle) }
    }
    var vinylColourChoice: VinylColourChoice {
        didSet { defaults.set(vinylColourChoice.rawValue, forKey: Keys.vinylColourChoice) }
    }
    private(set) var pinnedItemIDs: [String] {
        didSet { persist(pinnedItemIDs, key: Keys.pinnedItemIDs) }
    }

    var isPlaying: Bool { phase == .playing }
    var isArmOnRecord: Bool { phase == .playing || phase == .pendingCrackle }
    var progress: Double { currentTrack.duration > 0 ? min(max(elapsedTime / currentTrack.duration, 0), 1) : 0 }
    var isConfigured: Bool { isDemo || !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var modeLabel: String {
        connectionTransport.rawValue
    }
    var hasSpotifyAuthorization: Bool { isDemo || authorization?.hasStoredAuthorization == true }
    var isFollowingSpotifyPlayback: Bool { !isDemo && hasRemotePlaybackContext && selectedLibraryItem == nil }
    var authorizationNeedsUpgrade: Bool { authorization?.requiresScopeUpgrade == true }
    var allLibraryItems: [LibraryItem] {
        playlists.map(LibraryItem.init(playlist:)) + albums.map(LibraryItem.init(album:)) + [likedSongs]
    }
    var visibleLibraryItems: [LibraryItem] {
        switch librarySection {
        case .playlists: playlists.map(LibraryItem.init(playlist:))
        case .albums: albums.map(LibraryItem.init(album:))
        case .likedSongs: [likedSongs]
        }
    }
    var quickPicks: [LibraryItem] {
        let lookup = Dictionary(uniqueKeysWithValues: allLibraryItems.map { ($0.id, $0) })
        return pinnedItemIDs.compactMap { lookup[$0] }.filter { $0.kind != .likedSongs }
    }
    var diagnosticsText: String {
        let sync = lastSuccessfulSync?.formatted(date: .abbreviated, time: .standard) ?? "Not yet"
        return "Connection: \(connectionTransport.rawValue)\nLast sync: \(sync)\nAuthorized: \(hasSpotifyAuthorization ? "Yes" : "No")\nLibrary: \(playlists.count) playlists, \(albums.count) albums, \(likedSongs.itemCount) liked songs\nLast error: \(errorMessage ?? "None")"
    }

    init(
        playbackController: (any PlaybackControlling)? = nil,
        libraryService: (any PersonalLibraryServicing)? = nil,
        currentPlaybackService: (any CurrentPlaybackServicing)? = nil,
        queueService: (any PlaybackQueueServicing)? = nil,
        cracklePlayer: (any VinylEffectPlaying)? = nil,
        authorization: SpotifyAuthorizationService? = nil,
        defaults: UserDefaults = .standard,
        forceDemo: Bool? = nil
    ) {
        #if targetEnvironment(simulator)
        let defaultDemo = true
        #else
        let defaultDemo = false
        #endif
        isDemo = forceDemo ?? defaultDemo
        self.playbackController = playbackController ?? DemoPlaybackController()
        self.libraryService = libraryService ?? DemoPersonalLibraryService()
        self.currentPlaybackService = currentPlaybackService
        self.queueService = queueService ?? DemoPlaybackQueueService()
        self.cracklePlayer = cracklePlayer ?? VinylCracklePlayer()
        self.authorization = authorization ?? (isDemo ? nil : SpotifyAuthorizationService())
        self.defaults = defaults
        clientID = defaults.string(forKey: Keys.clientID) ?? ""
        shuffleEnabled = defaults.object(forKey: Keys.shuffle) as? Bool ?? false
        crackleEnabled = defaults.object(forKey: Keys.crackle) as? Bool ?? true
        preventScreenSleep = defaults.object(forKey: Keys.preventScreenSleep) as? Bool ?? false
        vinylStyle = VinylStyle(rawValue: defaults.string(forKey: Keys.vinylStyle) ?? "") ?? .translucent
        vinylColourChoice = VinylColourChoice(rawValue: defaults.string(forKey: Keys.vinylColourChoice) ?? "") ?? .automatic
        librarySection = LibrarySection(rawValue: defaults.string(forKey: Keys.librarySection) ?? "") ?? .playlists
        pinnedItemIDs = Self.restore([String].self, from: defaults, key: Keys.pinnedItemIDs) ?? []
        connectionState = isDemo ? .demo : .needsAuthorization
        connectionTransport = isDemo ? .demo : .offline
    }

    func load() async {
        listenForSnapshots()
        if isDemo {
            await reloadLibrary()
            try? await playbackController.connect(accessToken: "demo", wakeURI: nil)
        } else if isConfigured, authorization?.hasStoredAuthorization == true {
            await restoreSpotifySession()
        } else if authorization?.requiresScopeUpgrade == true {
            errorMessage = "Reconnect Spotify once to allow read-only access to your saved albums and Liked Songs."
        }
        isLoading = false
    }

    func connectSpotify() async {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty, let authorization else {
            errorMessage = "Enter the Client ID from your Spotify developer app first."
            return
        }
        connectionState = .connecting
        errorMessage = nil
        do {
            let token = try await authorization.authorize(clientID: trimmedClientID)
            try await configureLiveServices(clientID: trimmedClientID, accessToken: token, authorization: authorization)
        } catch {
            connectionState = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    func disconnectSpotify() {
        externalSyncTask?.cancel()
        webPlaybackTask?.cancel()
        progressTask?.cancel()
        progressTask = nil
        cancelPendingPlay()
        playbackController.disconnect()
        authorization?.clear()
        playlists = []
        albums = []
        likedSongs = .likedSongs(count: 0)
        selectedLibraryItem = nil
        queueTracks = []
        currentContextName = nil
        hasRemotePlaybackContext = false
        isUsingWebPlaybackFallback = false
        connectionState = .needsAuthorization
        connectionTransport = .offline
        phase = .ready
    }

    func reloadLibrary() async {
        let tracksRefresh = !isLoading
        if tracksRefresh { libraryRefreshCount += 1 }
        defer { if tracksRefresh { libraryRefreshCount -= 1 } }
        errorMessage = nil
        var failures: [String] = []
        async let loadedPlaylists = loadPlaylists()
        async let loadedAlbums = loadSavedAlbums()
        async let loadedLikedSongs = loadLikedSongs()
        do { playlists = try await loadedPlaylists }
        catch { failures.append("Playlists: \(error.localizedDescription)") }
        do { albums = try await loadedAlbums }
        catch { failures.append("Albums: \(error.localizedDescription)") }
        do { likedSongs = try await loadedLikedSongs }
        catch { failures.append("Liked Songs: \(error.localizedDescription)") }
        if failures.count < 3 {
            let now = Date()
            lastSuccessfulSync = now
            lastLibraryRefresh = now
        }
        if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
            if failures.count == 3 && !isDemo { connectionState = .failed("Library refresh failed") }
        }
    }

    private func loadPlaylists() async throws -> [SpotifyPlaylist] { try await libraryService.playlists() }
    private func loadSavedAlbums() async throws -> [SpotifyAlbum] { try await libraryService.savedAlbums() }
    private func loadLikedSongs() async throws -> LibraryItem { try await libraryService.likedSongs() }

    func select(_ playlist: SpotifyPlaylist) {
        select(LibraryItem(playlist: playlist))
    }

    func select(_ item: LibraryItem) {
        Task {
            cancelPendingPlay()
            if isPlaying { try? await playbackController.pause() }
            selectedLibraryItem = item
            selectedContextHasStarted = false
            phase = .ready
            selectedTab = .turntable
        }
    }

    func isPinned(_ item: LibraryItem) -> Bool { pinnedItemIDs.contains(item.id) }

    func togglePin(_ item: LibraryItem) {
        guard item.kind != .likedSongs else { return }
        if let index = pinnedItemIDs.firstIndex(of: item.id) { pinnedItemIDs.remove(at: index) }
        else { pinnedItemIDs.insert(item.id, at: 0) }
    }

    func togglePlayback() {
        isArmOnRecord ? requestPause() : requestPlay()
    }

    func setTonearm(onRecord: Bool) {
        onRecord ? requestPlay() : requestPause()
    }

    func requestPlay() {
        guard pendingPlayTask == nil, phase != .playing else { return }
        guard selectedLibraryItem != nil || hasRemotePlaybackContext || isDemo else {
            errorMessage = "Choose something from your Library first."
            selectedTab = .library
            return
        }
        phase = crackleEnabled ? .pendingCrackle : .ready
        pendingPlayTask = Task { [weak self] in
            guard let self else { return }
            if crackleEnabled { await cracklePlayer.play() }
            guard !Task.isCancelled else { return }
            do {
                let context = selectedContextHasStarted ? nil : selectedLibraryItem?.spotifyURI
                try await ensurePlaybackConnection(wakeURI: context ?? playbackWakeURI)
                try await playbackController.setShuffle(shuffleEnabled)
                try await playbackController.play(contextURI: context)
                selectedContextHasStarted = true
                phase = .playing
            } catch {
                phase = .paused
                errorMessage = error.localizedDescription
            }
            pendingPlayTask = nil
        }
    }

    func requestPause() {
        let wasPending = pendingPlayTask != nil
        cancelPendingPlay()
        phase = .paused
        guard !wasPending else { return }
        Task {
            do {
                try await ensurePlaybackConnection(wakeURI: playbackWakeURI)
                try await playbackController.pause()
            }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func next() {
        Task {
            do {
                try await ensurePlaybackConnection(wakeURI: playbackWakeURI)
                try await playbackController.skipForward()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func previous() {
        Task {
            do {
                try await ensurePlaybackConnection(wakeURI: playbackWakeURI)
                try await playbackController.skipBackward()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func seek(to progress: Double) {
        Task {
            do {
                try await ensurePlaybackConnection(wakeURI: playbackWakeURI)
                try await playbackController.seek(to: progress)
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func cycleRepeatMode() {
        let nextMode = repeatMode.next
        Task {
            do {
                try await ensurePlaybackConnection(wakeURI: playbackWakeURI)
                try await playbackController.setRepeat(nextMode)
                repeatMode = nextMode
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func loadQueue() async {
        isQueueLoading = true
        queueErrorMessage = nil
        do { queueTracks = try await queueService.queue() }
        catch { queueErrorMessage = error.localizedDescription }
        isQueueLoading = false
    }

    func playQueueTrack(_ track: QueueTrack) {
        let wasPlaying = isPlaying
        cancelPendingPlay()
        if !wasPlaying { phase = crackleEnabled ? .pendingCrackle : .ready }
        queuePlayTask = Task {
            do {
                if !wasPlaying, crackleEnabled { await cracklePlayer.play() }
                guard !Task.isCancelled else { return }
                try await ensurePlaybackConnection(wakeURI: track.spotifyURI)
                try await playbackController.playTrack(uri: track.spotifyURI)
                selectedLibraryItem = nil
                selectedContextHasStarted = false
                phase = .playing
                await loadQueue()
            } catch {
                if !Task.isCancelled { phase = .paused; errorMessage = error.localizedDescription }
            }
            queuePlayTask = nil
        }
    }

    func applicationWillResignActive() {
        externalSyncTask?.cancel()
        webPlaybackTask?.cancel()
        guard connectionState == .connected else { return }
        playbackController.disconnect()
        connectionState = .disconnected
        connectionTransport = .reconnecting
    }

    func applicationDidBecomeActive() {
        guard !isDemo, isConfigured, authorization?.hasStoredAuthorization == true else { return }
        scheduleExternalSpotifySync()
        Task { [weak self] in
            guard let self else { return }
            let isStale = lastLibraryRefresh.map { Date().timeIntervalSince($0) > 60 } ?? true
            if isStale { await reloadLibrary() }
        }
    }

    func handleOpenURL(_ url: URL) {
        _ = playbackController.handleOpenURL(url)
    }

    func clearError() { errorMessage = nil }

    private func restoreSpotifySession() async {
        guard let authorization else { return }
        connectionState = .connecting
        do {
            let token = try await authorization.validAccessToken(clientID: clientID)
            try await configureLiveServices(clientID: clientID, accessToken: token, authorization: authorization)
        } catch {
            connectionState = .needsAuthorization
            errorMessage = error.localizedDescription
        }
    }

    private func configureLiveServices(clientID: String, accessToken: String, authorization: SpotifyAuthorizationService) async throws {
        let livePlayback = SpotifyPlaybackController(clientID: clientID)
        let liveLibrary = SpotifyPersonalLibraryService(authorization: authorization, clientID: clientID)
        let webPlayback = SpotifyCurrentPlaybackService(authorization: authorization, clientID: clientID)
        let liveQueue = SpotifyPlaybackQueueService(authorization: authorization, clientID: clientID)
        snapshotTask?.cancel()
        playbackController.disconnect()
        playbackController = livePlayback
        libraryService = liveLibrary
        currentPlaybackService = webPlayback
        queueService = liveQueue
        listenForSnapshots()
        connectionState = .connecting
        await reloadLibrary()
        do {
            try await livePlayback.connect(accessToken: accessToken, wakeURI: nil)
            connectionState = .connected
            connectionTransport = .appRemote
        } catch {
            connectionState = .disconnected
            connectionTransport = .reconnecting
            scheduleExternalSpotifySync()
        }
    }

    private func listenForSnapshots() {
        snapshotTask?.cancel()
        let stream = playbackController.snapshots
        snapshotTask = Task { [weak self] in
            for await snapshot in stream {
                guard let self, !Task.isCancelled else { return }
                if !isDemo {
                    webPlaybackTask?.cancel()
                    isUsingWebPlaybackFallback = false
                    connectionState = .connected
                    connectionTransport = .appRemote
                }
                apply(snapshot)
            }
        }
    }

    private func apply(_ snapshot: PlaybackSnapshot) {
        let trackChanged = currentTrack.id != snapshot.track.id
        if let selectedLibraryItem, selectedContextHasStarted {
            let contextChanged = snapshot.contextURI.map { $0 != selectedLibraryItem.spotifyURI }
                ?? trackChanged
            if contextChanged {
                self.selectedLibraryItem = nil
                selectedContextHasStarted = false
            }
        }
        hasRemotePlaybackContext = true
        currentTrack = snapshot.track
        currentContextName = snapshot.contextName
            ?? snapshot.contextURI.flatMap { uri in allLibraryItems.first(where: { $0.spotifyURI == uri })?.title }
        elapsedTime = snapshot.elapsedTime
        repeatMode = snapshot.repeatMode
        lastSuccessfulSync = Date()
        if trackChanged { Task { await loadQueue() } }
        if pendingPlayTask == nil { phase = snapshot.isPlaying ? .playing : .paused }
        updateProgressTimer()
    }

    private func applyShuffle() async {
        guard isPlaying else { return }
        do {
            try await ensurePlaybackConnection(wakeURI: playbackWakeURI)
            try await playbackController.setShuffle(shuffleEnabled)
        }
        catch { if connectionState == .connected { errorMessage = error.localizedDescription } }
    }

    private func ensurePlaybackConnection(wakeURI: String? = nil) async throws {
        guard !isDemo else { return }
        guard let authorization else { throw PlayerError.authorizationRequired }
        let token = try await authorization.validAccessToken(clientID: clientID)
        connectionState = .connecting
        connectionTransport = .reconnecting
        do {
            try await playbackController.connect(accessToken: token, wakeURI: wakeURI)
            connectionState = .connected
            connectionTransport = .appRemote
        } catch {
            connectionState = .failed(error.localizedDescription)
            connectionTransport = .offline
            throw error
        }
    }

    private func scheduleExternalSpotifySync() {
        externalSyncTask?.cancel()
        externalSyncTask = Task { [weak self] in
            guard let self else { return }
            let retryDelays: [Duration] = [.zero, .milliseconds(500)]
            for delay in retryDelays {
                if delay != .zero {
                    try? await Task.sleep(for: delay)
                }
                guard !Task.isCancelled else { return }
                if await connectToRunningSpotifyIfAvailable() { return }
            }
            guard !Task.isCancelled else { return }
            startWebPlaybackFallback()
        }
    }

    private func connectToRunningSpotifyIfAvailable() async -> Bool {
        guard let authorization else { return false }
        do {
            let token = try await authorization.validAccessToken(clientID: clientID)
            try await playbackController.connect(accessToken: token, wakeURI: nil)
            connectionState = .connected
            connectionTransport = .appRemote
            webPlaybackTask?.cancel()
            isUsingWebPlaybackFallback = false
            return true
        } catch {
            // Spotify may not be running. Keep this background probe silent;
            // an explicit Play action will wake Spotify with a playable URI.
            return false
        }
    }

    private func startWebPlaybackFallback() {
        guard let currentPlaybackService else { return }
        webPlaybackTask?.cancel()
        webPlaybackTask = Task { [weak self] in
            guard let self else { return }
            var pollSeconds: Double = 3
            while !Task.isCancelled {
                do {
                    if let snapshot = try await currentPlaybackService.currentPlayback() {
                        isUsingWebPlaybackFallback = true
                        connectionTransport = .webSync
                        apply(snapshot)
                        pollSeconds = snapshot.isPlaying ? 3 : 10
                    }
                } catch PlayerError.authorizationRequired {
                    isUsingWebPlaybackFallback = false
                    connectionState = .needsAuthorization
                    connectionTransport = .offline
                    return
                } catch {
                    // Keep fallback failures quiet; slow down to avoid rate limits.
                    pollSeconds = min(pollSeconds * 2, 30)
                }
                try? await Task.sleep(for: .seconds(pollSeconds))
            }
        }
    }

    private var playbackWakeURI: String? {
        if let contextURI = selectedLibraryItem?.spotifyURI { return contextURI }
        return hasRemotePlaybackContext ? currentTrack.id : nil
    }

    private func cancelPendingPlay() {
        guard pendingPlayTask != nil || queuePlayTask != nil else { return }
        pendingPlayTask?.cancel()
        pendingPlayTask = nil
        queuePlayTask?.cancel()
        queuePlayTask = nil
        cracklePlayer.stop()
    }

    private func updateProgressTimer() {
        progressTask?.cancel()
        guard isPlaying else { return }
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                elapsedTime = min(elapsedTime + 1, currentTrack.duration)
                if isDemo, elapsedTime >= currentTrack.duration {
                    elapsedTime = 0
                    if repeatMode == .track { try? await playbackController.seek(to: 0) }
                    else { try? await playbackController.skipForward() }
                }
            }
        }
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func restore<T: Decodable>(_ type: T.Type, from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private enum Keys {
        static let clientID = "spotifyClientID"
        static let shuffle = "shuffleEnabled"
        static let crackle = "vinylCrackleEnabled"
        static let preventScreenSleep = "preventScreenSleep"
        static let vinylStyle = "vinylStyle"
        static let vinylColourChoice = "vinylColourChoice"
        static let librarySection = "librarySection"
        static let pinnedItemIDs = "pinnedLibraryItemIDs"
    }
}
