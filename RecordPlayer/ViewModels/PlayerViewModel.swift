import Foundation
import Observation

@Observable
@MainActor
final class PlayerViewModel {
    private var playbackController: any PlaybackControlling
    private var libraryService: any PersonalLibraryServicing
    private var currentPlaybackService: (any CurrentPlaybackServicing)?
    private var queueService: any PlaybackQueueServicing
    static let defaultVinylStyle: VinylStyle = .translucent
    static let defaultVinylColour: VinylColourChoice = .automatic
    static let defaultPlinthFinish: PlinthFinish = .midnight
    private let cracklePlayer: any VinylEffectPlaying
    private let authorization: (any SpotifyAuthorizing)?
    private let defaults: UserDefaults
    private let isDemo: Bool
    var savedSpotifyPlaylists: [SavedSpotifyPlaylist] = []
    private var snapshotTask: Task<Void, Never>?
    private var disconnectTask: Task<Void, Never>?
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
    var plinthFinish: PlinthFinish {
        didSet { defaults.set(plinthFinish.rawValue, forKey: Keys.plinthFinish) }
    }
    var showsNextUp: Bool {
        didSet { defaults.set(showsNextUp, forKey: Keys.showsNextUp) }
    }
    private(set) var pinnedItemIDs: [String] {
        didSet { persist(pinnedItemIDs, key: Keys.pinnedItemIDs) }
    }

    var isPlaying: Bool { phase == .playing }
    var isArmOnRecord: Bool { phase == .playing || phase == .pendingCrackle }
    var progress: Double { currentTrack.duration > 0 ? min(max(elapsedTime / currentTrack.duration, 0), 1) : 0 }
    var tonearmProgress: Double {
        selectedLibraryItem != nil && !selectedContextHasStarted ? 0 : progress
    }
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
    var upcomingTrack: QueueTrack? {
        if isDemo {
            let tracks = DemoCatalog.tracks
            guard let index = tracks.firstIndex(where: { $0.id == currentTrack.id }) else { return nil }
            let next = tracks[(index + 1) % tracks.count]
            return QueueTrack(id: next.id, title: next.title, artist: next.artist, album: next.album, artworkURL: next.artworkURL, spotifyURI: next.id, duration: next.duration)
        }
        return queueTracks.first { $0.spotifyURI != currentTrack.id }
    }
    /// The next song to show during the final 10 seconds of the current song.
    var nextUpPreview: QueueTrack? {
        guard showsNextUp, isPlaying, repeatMode != .track else { return nil }
        let remaining = currentTrack.duration - elapsedTime
        guard remaining >= 0, remaining <= 10 else { return nil }
        return upcomingTrack
    }

    /// Saved playlists owned by Spotify that Spotify returns through its Web API.
    var madeForYouPlaylists: [LibraryItem] {
        playlists
            .filter { $0.ownerID.lowercased() == "spotify" || $0.ownerName.lowercased() == "spotify" }
            .map(LibraryItem.init(playlist:))
    }

    /// The Made for You shelf: link-saved Spotify playlists first, then any Spotify playlists from the API.
    var madeForYouShelfItems: [LibraryItem] {
        savedSpotifyPlaylists.map(\.libraryItem) + madeForYouPlaylists
    }

    func isSavedSpotifyPlaylist(_ item: LibraryItem) -> Bool {
        item.id.hasPrefix("saved:")
    }

    /// Adds or renames a Spotify playlist from a copied link. Works for Spotify-owned playlists the API hides.
    @discardableResult
    func addSavedSpotifyPlaylist(link: String, name: String) -> Bool {
        guard let id = SpotifyPlaylistLink.playlistID(from: link) else { return false }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmedName.isEmpty ? "Spotify Playlist" : trimmedName
        if let index = savedSpotifyPlaylists.firstIndex(where: { $0.id == id }) {
            savedSpotifyPlaylists[index].title = title
        } else {
            savedSpotifyPlaylists.append(SavedSpotifyPlaylist(id: id, title: title, spotifyURI: "spotify:playlist:\(id)"))
        }
        persist(savedSpotifyPlaylists, key: Keys.savedSpotifyPlaylists)
        return true
    }

    func removeSavedSpotifyPlaylist(_ item: LibraryItem) {
        savedSpotifyPlaylists.removeAll { $0.libraryItem.id == item.id }
        persist(savedSpotifyPlaylists, key: Keys.savedSpotifyPlaylists)
    }

    /// Library items that are not in Quick Picks or the Made for You shelf.
    var remainderLibraryItems: [LibraryItem] {
        let shelfIDs = Set(madeForYouPlaylists.map(\.id))
        return visibleLibraryItems.filter { !isPinned($0) && !shelfIDs.contains($0.id) }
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
        authorization: (any SpotifyAuthorizing)? = nil,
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
        // The app passes the real authorization service; nil means no Spotify login.
        self.authorization = isDemo ? nil : authorization
        self.defaults = defaults
        clientID = defaults.string(forKey: Keys.clientID) ?? ""
        shuffleEnabled = defaults.object(forKey: Keys.shuffle) as? Bool ?? false
        crackleEnabled = defaults.object(forKey: Keys.crackle) as? Bool ?? true
        preventScreenSleep = defaults.object(forKey: Keys.preventScreenSleep) as? Bool ?? false
        vinylStyle = VinylStyle(rawValue: defaults.string(forKey: Keys.vinylStyle) ?? "") ?? Self.defaultVinylStyle
        vinylColourChoice = VinylColourChoice(rawValue: defaults.string(forKey: Keys.vinylColourChoice) ?? "") ?? Self.defaultVinylColour
        plinthFinish = PlinthFinish(rawValue: defaults.string(forKey: Keys.plinthFinish) ?? "") ?? Self.defaultPlinthFinish
        showsNextUp = defaults.object(forKey: Keys.showsNextUp) as? Bool ?? true
        librarySection = LibrarySection(rawValue: defaults.string(forKey: Keys.librarySection) ?? "") ?? .playlists
        pinnedItemIDs = Self.restore([String].self, from: defaults, key: Keys.pinnedItemIDs) ?? []
        savedSpotifyPlaylists = Self.restore([SavedSpotifyPlaylist].self, from: defaults, key: Keys.savedSpotifyPlaylists) ?? []
        connectionState = isDemo ? .demo : .needsAuthorization
        connectionTransport = isDemo ? .demo : .offline
        if !isDemo, let cached = Self.restore(CachedLibrary.self, from: defaults, key: Keys.cachedLibrary) {
            playlists = cached.playlists.map(\.playlist)
            albums = cached.albums.map(\.album)
            likedSongs = cached.likedSongs
        }
    }

    func load() async {
        listenForSnapshots()
        if isDemo {
            await reloadLibrary()
            try? await playbackController.connect(accessToken: "demo")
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
        disconnectTask?.cancel()
        disconnectTask = nil
        progressTask?.cancel()
        progressTask = nil
        cancelPendingPlay()
        defaults.removeObject(forKey: Keys.cachedLibrary)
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
            if !isDemo {
                persist(CachedLibrary(playlists: playlists, albums: albums, likedSongs: likedSongs), key: Keys.cachedLibrary)
            }
        }
        if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
        }
        if tracksRefresh { refreshWebPlaybackIfNeeded() }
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
            let wasPlaying = isPlaying
            selectedLibraryItem = item
            selectedContextHasStarted = false
            phase = .ready
            selectedTab = .turntable
            if wasPlaying {
                try? await sendCommand(
                    appRemote: { controller in try await controller.pause() },
                    web: { service in try await service.pause() }
                )
            }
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
                let shuffle = shuffleEnabled
                do {
                    try await sendCommand(
                        appRemote: { controller in
                            if let context {
                                try await controller.setShuffle(shuffle)
                                try await controller.play(contextURI: context)
                            } else {
                                try await controller.play(contextURI: nil)
                            }
                        },
                        web: { service in
                            if let context {
                                try await service.play(contextURI: context)
                                if shuffle { try await service.setShuffle(true) }
                            } else {
                                // Resume keeps the current Spotify session, such as Spotify DJ.
                                try await service.resume()
                            }
                        }
                    )
                } catch PlayerError.noActiveDevice {
                    // Spotify is not running, so the Web API has no device to start on.
                    // Open Spotify with the chosen playlist or album instead. Pause and
                    // resume never take this path, so they cannot change the context.
                    guard let context else { throw PlayerError.noActiveDevice }
                    try await playbackController.openAndPlay(uri: context)
                    startWebPlaybackFallback()
                }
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
                try await sendCommand(
                    appRemote: { controller in try await controller.pause() },
                    web: { service in try await service.pause() }
                )
            }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func next() {
        Task {
            do {
                try await sendCommand(
                    appRemote: { controller in try await controller.skipForward() },
                    web: { service in try await service.skipForward() }
                )
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func previous() {
        Task {
            do {
                try await sendCommand(
                    appRemote: { controller in try await controller.skipBackward() },
                    web: { service in try await service.skipBackward() }
                )
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func seek(to progress: Double) {
        Task {
            do {
                try await sendCommand(
                    appRemote: { controller in try await controller.seek(to: progress) },
                    web: { service in try await service.seek(to: progress) }
                )
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func cycleRepeatMode() {
        let nextMode = repeatMode.next
        Task {
            do {
                try await sendCommand(
                    appRemote: { controller in try await controller.setRepeat(nextMode) },
                    web: { service in try await service.setRepeat(nextMode) }
                )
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
                do {
                    try await sendCommand(
                        appRemote: { controller in try await controller.playTrack(uri: track.spotifyURI) },
                        web: { service in try await service.playTrack(uri: track.spotifyURI) }
                    )
                } catch PlayerError.noActiveDevice {
                    try await playbackController.openAndPlay(uri: track.spotifyURI)
                    startWebPlaybackFallback()
                }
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

    private func configureLiveServices(clientID: String, accessToken: String, authorization: any SpotifyAuthorizing) async throws {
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
            try await livePlayback.connect(accessToken: accessToken)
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
        disconnectTask?.cancel()
        let disconnects = playbackController.disconnects
        disconnectTask = Task { [weak self] in
            for await _ in disconnects {
                guard let self, !Task.isCancelled else { return }
                handlePlaybackDisconnect()
            }
        }
    }

    private func handlePlaybackDisconnect() {
        guard !isDemo else { return }
        externalSyncTask?.cancel()
        webPlaybackTask?.cancel()
        isUsingWebPlaybackFallback = false
        connectionState = .disconnected
        connectionTransport = .reconnecting
        scheduleExternalSpotifySync()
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
            let shuffle = shuffleEnabled
            try await sendCommand(
                appRemote: { controller in try await controller.setShuffle(shuffle) },
                web: { service in try await service.setShuffle(shuffle) }
            )
        }
        catch { if connectionState == .connected { errorMessage = error.localizedDescription } }
    }

    /// Runs a playback command through App Remote when Spotify is reachable that way, or
    /// through the Web API when it is not. App Remote is only reconnected quietly here:
    /// nothing in this path opens Spotify or starts a different context.
    private func sendCommand(
        appRemote: @escaping (any PlaybackControlling) async throws -> Void,
        web: @escaping (any WebPlaybackControlling) async throws -> Void
    ) async throws {
        if isDemo {
            try await appRemote(playbackController)
            return
        }
        if await connectAppRemote() {
            do {
                try await appRemote(playbackController)
                return
            } catch {
                // App Remote can drop while Spotify is in the background. Try the Web API.
            }
        }
        try await sendWebCommand(web)
    }

    /// Tries to connect App Remote without opening Spotify or changing what it plays.
    private func connectAppRemote() async -> Bool {
        guard let authorization else { return false }
        do {
            let token = try await authorization.validAccessToken(clientID: clientID)
            connectionState = .connecting
            connectionTransport = .reconnecting
            try await playbackController.connect(accessToken: token)
            connectionState = .connected
            connectionTransport = .appRemote
            isUsingWebPlaybackFallback = false
            webPlaybackTask?.cancel()
            return true
        } catch {
            return false
        }
    }

    /// Sends a command through the Spotify Web API. This controls the device and session
    /// Spotify already has, so a resume keeps the current context (such as Spotify DJ).
    private func sendWebCommand(_ command: @escaping (any WebPlaybackControlling) async throws -> Void) async throws {
        guard let webService = currentPlaybackService as? any WebPlaybackControlling else {
            connectionState = .failed(PlayerError.notConnected.localizedDescription)
            connectionTransport = .offline
            throw PlayerError.notConnected
        }
        do {
            try await command(webService)
        } catch {
            connectionState = .failed(error.localizedDescription)
            connectionTransport = .offline
            throw error
        }
        isUsingWebPlaybackFallback = true
        connectionState = .connected
        connectionTransport = .webSync
        startWebPlaybackFallback()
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
            try await playbackController.connect(accessToken: token)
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

    private static let webPlaybackPlayingPollSeconds = 8.0
    private static let webPlaybackPausedPollSeconds = 20.0
    private static let maximumWebPlaybackRetrySeconds = 60.0

    private func startWebPlaybackFallback() {
        guard let currentPlaybackService else { return }
        webPlaybackTask?.cancel()
        webPlaybackTask = Task { [weak self] in
            guard let self else { return }
            var delay: Double = 0
            while !Task.isCancelled {
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                }
                do {
                    let snapshot = try await currentPlaybackService.currentPlayback()
                    guard !Task.isCancelled else { return }
                    isUsingWebPlaybackFallback = true
                    connectionTransport = .webSync
                    connectionState = .connected
                    if let snapshot {
                        apply(snapshot)
                        // Poll quickly while music plays and slowly while paused, so a
                        // resume from the Spotify app or Lock Screen still reaches here.
                        delay = snapshot.isPlaying ? Self.webPlaybackPlayingPollSeconds : Self.webPlaybackPausedPollSeconds
                    } else {
                        delay = Self.webPlaybackPausedPollSeconds
                    }
                } catch PlayerError.authorizationRequired {
                    isUsingWebPlaybackFallback = false
                    connectionState = .needsAuthorization
                    connectionTransport = .offline
                    return
                } catch {
                    // Keep fallback failures quiet; slow down to avoid rate limits.
                    delay = min(
                        max(delay * 2, Self.webPlaybackPlayingPollSeconds),
                        Self.maximumWebPlaybackRetrySeconds
                    )
                }
            }
        }
    }

    /// A manual library refresh checks the current state and restarts web sync if needed.
    private func refreshWebPlaybackIfNeeded() {
        guard !isDemo, currentPlaybackService != nil, connectionTransport == .webSync else { return }
        startWebPlaybackFallback()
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
        static let plinthFinish = "plinthFinish"
        static let showsNextUp = "showsNextUp"
        static let librarySection = "librarySection"
        static let pinnedItemIDs = "pinnedLibraryItemIDs"
        static let cachedLibrary = "cachedLibrary"
        static let savedSpotifyPlaylists = "savedSpotifyPlaylists"
    }
}
