import AppKit
import Foundation
import Observation
import ServiceManagement

/// Shared state for the Mac app: library, playback, lyrics, lock screen options and settings.
@Observable
@MainActor
final class MacAppModel {
    // MARK: - Services

    @ObservationIgnored let auth = MacSpotifyAuth()
    @ObservationIgnored private(set) var web: MacSpotifyWebAPI?
    @ObservationIgnored let desktop = SpotifyDesktopController()
    @ObservationIgnored private let crackle = MacCracklePlayer()
    @ObservationIgnored private let defaults: UserDefaults
    let lyrics = LyricsService()
    static let defaultVinylStyle: VinylStyle = .translucent
    static let defaultVinylColour: VinylColourChoice = .automatic
    static let defaultPlinthFinish: PlinthFinish = .midnight

    // MARK: - Saved settings

    var clientID: String {
        didSet { defaults.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.clientID) }
    }
    var shuffleEnabled: Bool {
        didSet {
            defaults.set(shuffleEnabled, forKey: Keys.shuffle)
            if !isApplyingRemote, shuffleEnabled != oldValue {
                Task { await applyShuffle() }
            }
        }
    }
    var crackleEnabled: Bool {
        didSet { defaults.set(crackleEnabled, forKey: Keys.crackle) }
    }
    var preventDisplaySleep: Bool {
        didSet {
            defaults.set(preventDisplaySleep, forKey: Keys.preventSleep)
            applyIdleAssertion()
        }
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
    var showsLyrics: Bool {
        didSet { defaults.set(showsLyrics, forKey: Keys.showsLyrics) }
    }
    var lockScreenEnabled: Bool {
        didSet { defaults.set(lockScreenEnabled, forKey: Keys.lockScreenEnabled) }
    }
    /// Display that shows the lock screen player. Zero means the main display.
    var lockScreenDisplayID: UInt32 {
        didSet { defaults.set(Int(lockScreenDisplayID), forKey: Keys.lockScreenDisplayID) }
    }
    var librarySection: LibrarySection {
        didSet { defaults.set(librarySection.rawValue, forKey: Keys.librarySection) }
    }
    private(set) var pinnedItemIDs: [String] {
        didSet { persist(pinnedItemIDs, key: Keys.pinnedItemIDs) }
    }
    var savedSpotifyPlaylists: [SavedSpotifyPlaylist] {
        didSet { persist(savedSpotifyPlaylists, key: Keys.savedSpotifyPlaylists) }
    }
    private(set) var loginItemRefresh = 0

    // MARK: - State

    private(set) var playlists: [SpotifyPlaylist] = []
    private(set) var albums: [SpotifyAlbum] = []
    private(set) var likedSongs: LibraryItem = .likedSongs(count: 0)
    private(set) var selectedLibraryItem: LibraryItem?
    private(set) var isDemo = true
    private(set) var connectionState: ConnectionState = .demo
    private(set) var errorMessage: String?
    private(set) var isConnecting = false
    private(set) var isRefreshingLibrary = false
    private(set) var lastLibraryRefresh: Date?
    private(set) var lastSuccessfulSync: Date?
    private(set) var currentTrack = DemoCatalog.tracks[0]
    private(set) var currentContextName: String?
    private(set) var elapsedTime: TimeInterval = 0
    private(set) var phase: PlaybackPhase = .ready
    private(set) var repeatMode: RepeatMode = .off
    private(set) var queueTracks: [QueueTrack] = []
    private(set) var isQueueLoading = false
    private(set) var queueErrorMessage: String?
    private(set) var isLoading = true
    private(set) var hasMedia = false
    private(set) var isLocalSpotifySource = false
    private(set) var spotifyAppRunning = false
    var automationDenied = false

    // MARK: - Private playback state

    @ObservationIgnored private var selectedContextHasStarted = false
    @ObservationIgnored private var contextStartedAt = Date.distantPast
    @ObservationIgnored private var prefersTrackRepeatLocally = false
    @ObservationIgnored private var pendingPlayID = 0
    @ObservationIgnored private var lastContextCheck = Date.distantPast
    @ObservationIgnored private var demoLastTick = Date.distantPast
    @ObservationIgnored private var elapsedAnchor: TimeInterval = 0
    @ObservationIgnored private var anchorDate: Date = .now
    @ObservationIgnored private var isApplyingRemote = false
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var pendingActionTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var displayTask: Task<Void, Never>?
    @ObservationIgnored private var artworkColourTask: Task<Void, Never>?
    @ObservationIgnored private var sleepActivity: NSObjectProtocol?
    @ObservationIgnored private var demoIndex = 0
    @ObservationIgnored private var demoElapsed: TimeInterval = 0
    @ObservationIgnored private var demoHasStarted = false

    // MARK: - Init

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        clientID = defaults.string(forKey: Keys.clientID) ?? ""
        shuffleEnabled = defaults.object(forKey: Keys.shuffle) as? Bool ?? false
        crackleEnabled = defaults.object(forKey: Keys.crackle) as? Bool ?? false
        preventDisplaySleep = defaults.object(forKey: Keys.preventSleep) as? Bool ?? false
        vinylStyle = VinylStyle(rawValue: defaults.string(forKey: Keys.vinylStyle) ?? "") ?? Self.defaultVinylStyle
        vinylColourChoice = VinylColourChoice(rawValue: defaults.string(forKey: Keys.vinylColourChoice) ?? "") ?? Self.defaultVinylColour
        plinthFinish = PlinthFinish(rawValue: defaults.string(forKey: Keys.plinthFinish) ?? "") ?? Self.defaultPlinthFinish
        showsNextUp = defaults.object(forKey: Keys.showsNextUp) as? Bool ?? true
        showsLyrics = defaults.object(forKey: Keys.showsLyrics) as? Bool ?? true
        lockScreenEnabled = defaults.object(forKey: Keys.lockScreenEnabled) as? Bool ?? true
        lockScreenDisplayID = UInt32(clamping: defaults.integer(forKey: Keys.lockScreenDisplayID))
        librarySection = LibrarySection(rawValue: defaults.string(forKey: Keys.librarySection) ?? "") ?? .playlists
        pinnedItemIDs = Self.restore([String].self, from: defaults, key: Keys.pinnedItemIDs) ?? []
        savedSpotifyPlaylists = Self.restore([SavedSpotifyPlaylist].self, from: defaults, key: Keys.savedSpotifyPlaylists) ?? []
        // Start the sleep assertion at launch when the setting was saved on.
        applyIdleAssertion()
    }

    // MARK: - Computed state

    var isPlaying: Bool { phase == .playing }
    var isArmOnRecord: Bool { phase == .playing || phase == .pendingCrackle }
    var isConfigured: Bool { !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasSpotifyAuthorization: Bool { auth.hasStoredAuthorization }
    var authorizationNeedsUpgrade: Bool { auth.requiresScopeUpgrade }
    var displaysSelection: Bool { selectedLibraryItem != nil && !selectedContextHasStarted }
    var progress: Double {
        let duration = currentTrack.duration
        return duration > 0 ? min(max(elapsedTime / duration, 0), 1) : 0
    }
    var tonearmProgress: Double {
        displaysSelection ? 0 : progress
    }
    var labelOverrideURL: URL? {
        phase == .ready ? selectedLibraryItem?.artworkURL : nil
    }

    var displayedTitle: String {
        if displaysSelection, let item = selectedLibraryItem { return item.title }
        return currentTrack.title
    }

    var displayedSubtitle: String {
        if displaysSelection, let item = selectedLibraryItem {
            return item.subtitle.isEmpty ? "Ready to play" : "\(item.subtitle) · Ready to play"
        }
        return currentTrack.album.isEmpty ? currentTrack.artist : "\(currentTrack.artist)  ·  \(currentTrack.album)"
    }

    /// The lock screen player shows for the demo song, or when Spotify has a track loaded (playing or paused).
    var hasLockScreenContent: Bool { isDemo || hasMedia }

    var modeLabel: String {
        if isDemo { return "Demo Mode" }
        switch connectionState {
        case .connected: return isLocalSpotifySource ? "Spotify for Mac" : "Spotify"
        case .connecting: return "Connecting…"
        case .failed: return "Connection Problem"
        case .needsAuthorization: return "Sign In Needed"
        default: return "Spotify"
        }
    }

    var sourceDescription: String {
        if isDemo { return "Demo library" }
        if isLocalSpotifySource { return "Spotify for Mac (AppleScript)" }
        return "Spotify Web API"
    }

    var useDesktop: Bool {
        isLocalSpotifySource && desktop.isRunning && !automationDenied
    }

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

    /// Spotify-owned playlists returned by the Web API.
    var madeForYouPlaylists: [LibraryItem] {
        playlists
            .filter { $0.ownerID.lowercased() == "spotify" || $0.ownerName.lowercased() == "spotify" }
            .map(LibraryItem.init(playlist:))
    }

    /// Saved Spotify playlist links first, then any Spotify playlists from the API.
    var madeForYouShelfItems: [LibraryItem] {
        savedSpotifyPlaylists.map(\.libraryItem) + madeForYouPlaylists
    }

    /// Library items that are not in Quick Picks or the Made for You shelf.
    var remainderLibraryItems: [LibraryItem] {
        let shelfIDs = Set(madeForYouPlaylists.map(\.id))
        return visibleLibraryItems.filter { !isPinned($0) && !shelfIDs.contains($0.id) }
    }

    var upcomingTrack: QueueTrack? {
        if isDemo {
            let tracks = DemoCatalog.tracks
            guard let index = tracks.firstIndex(where: { $0.id == currentTrack.id }), tracks.count > 1 else { return nil }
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

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    var diagnosticsText: String {
        let sync = lastSuccessfulSync?.formatted(date: .abbreviated, time: .standard) ?? "Not yet"
        let refresh = lastLibraryRefresh?.formatted(date: .abbreviated, time: .standard) ?? "Not yet"
        return """
        Mode: \(isDemo ? "Demo" : "Spotify")
        Connection: \(modeLabel)
        Playback source: \(sourceDescription)
        Spotify app running: \(desktop.isRunning ? "Yes" : "No")
        Automation denied: \(automationDenied ? "Yes" : "No")
        Authorized: \(hasSpotifyAuthorization ? "Yes" : "No")
        Last sync: \(sync)
        Last library refresh: \(refresh)
        Library: \(playlists.count) playlists, \(albums.count) albums, \(likedSongs.itemCount) liked songs
        Lyrics: \(lyrics.status) (\(lyrics.lines.count) lines)
        Last error: \(errorMessage ?? "None")
        """
    }

    static func palette(for id: String) -> ArtworkPalette {
        let all = ArtworkPalette.allCases
        let sum = id.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % all.count }
        return all[sum]
    }

    // MARK: - Lifecycle

    func load() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        // The setting may already be on from a past launch, so start the sleep
        // assertion now instead of waiting for the toggle to change.
        applyIdleAssertion()
        isLoading = true
        if isConfigured, auth.hasStoredAuthorization {
            await activateLive()
        } else {
            activateDemo()
            if auth.requiresScopeUpgrade {
                errorMessage = "Reconnect Spotify in Settings to allow playback control on this Mac."
            }
        }
        isLoading = false
        startDisplayClock()
    }

    private func activateDemo() {
        isDemo = true
        connectionState = .demo
        playlists = DemoCatalog.playlists
        albums = DemoCatalog.albums
        likedSongs = .likedSongs(count: 84)
        selectedLibraryItem = nil
        selectedContextHasStarted = false
        queueTracks = []
        currentContextName = nil
        hasMedia = false
        isLocalSpotifySource = false
        phase = .ready
        elapsedTime = 0
        demoElapsed = 0
        demoHasStarted = false
        demoIndex = 0
        repeatMode = .off
        setShuffleWithoutApplying(false)
        setDemoTrack(DemoCatalog.tracks[0])
        Task { await loadQueue() }
    }

    private func activateLive() async {
        isDemo = false
        connectionState = .connecting
        web = MacSpotifyWebAPI(authorization: auth, clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines))
        if let cached = Self.restore(CachedLibrary.self, from: defaults, key: Keys.cachedLibrary) {
            playlists = cached.playlists.map(\.playlist)
            albums = cached.albums.map(\.album)
            likedSongs = cached.likedSongs
        }
        await reloadLibrary()
        if case .needsAuthorization = connectionState {
            // Stored login no longer works; stay usable in demo mode.
            activateDemo()
            return
        }
        connectionState = .connected
        spotifyAppRunning = desktop.isRunning
        startPolling()
    }

    // MARK: - Spotify account

    func connectSpotify() async {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Enter the Client ID from your Spotify developer app first."
            return
        }
        isConnecting = true
        errorMessage = nil
        connectionState = .connecting
        do {
            _ = try await auth.authorize(clientID: trimmed)
            clientID = trimmed
            web = MacSpotifyWebAPI(authorization: auth, clientID: trimmed)
            isDemo = false
            pendingPlayID &+= 1
            pendingActionTask?.cancel()
            pendingActionTask = nil
            selectedLibraryItem = nil
            selectedContextHasStarted = false
            phase = .ready
            hasMedia = false
            queueTracks = []
            currentContextName = nil
            await reloadLibrary()
            connectionState = .connected
            spotifyAppRunning = desktop.isRunning
            startPolling()
            await refreshNowPlaying()
        } catch {
            connectionState = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
        isConnecting = false
    }

    func disconnectSpotify() {
        pollTask?.cancel()
        pollTask = nil
        pendingPlayID &+= 1
        pendingActionTask?.cancel()
        pendingActionTask = nil
        crackle.stop()
        auth.clear()
        web = nil
        defaults.removeObject(forKey: Keys.cachedLibrary)
        playlists = []
        albums = []
        likedSongs = .likedSongs(count: 0)
        errorMessage = nil
        automationDenied = false
        activateDemo()
    }

    func reloadLibrary() async {
        guard !isDemo, let web else { return }
        isRefreshingLibrary = true
        defer { isRefreshingLibrary = false }
        var failures: [String] = []
        var authorizationFailed = false
        async let loadedPlaylists = web.playlists()
        async let loadedAlbums = web.savedAlbums()
        async let loadedLiked = web.likedSongs()
        do { playlists = try await loadedPlaylists }
        catch {
            failures.append("Playlists: \(error.localizedDescription)")
            if case MacPlayerError.authorizationRequired = error { authorizationFailed = true }
        }
        do { albums = try await loadedAlbums }
        catch {
            failures.append("Albums: \(error.localizedDescription)")
            if case MacPlayerError.authorizationRequired = error { authorizationFailed = true }
        }
        do { likedSongs = try await loadedLiked }
        catch {
            failures.append("Liked Songs: \(error.localizedDescription)")
            if case MacPlayerError.authorizationRequired = error { authorizationFailed = true }
        }
        if authorizationFailed {
            connectionState = .needsAuthorization
        }
        if failures.count < 3 {
            let now = Date()
            lastSuccessfulSync = now
            lastLibraryRefresh = now
            persist(CachedLibrary(playlists: playlists, albums: albums, likedSongs: likedSongs), key: Keys.cachedLibrary)
        }
        if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
        }
    }

    // MARK: - Library selection, pins and saved links

    func select(_ item: LibraryItem) {
        pendingPlayID &+= 1
        pendingActionTask?.cancel()
        pendingActionTask = nil
        crackle.stop()
        let wasLivePlaying = !isDemo && (phase == .playing || phase == .paused) && hasMedia
        selectedLibraryItem = item
        selectedContextHasStarted = false
        queueTracks = []
        currentContextName = nil
        errorMessage = nil

        if isDemo {
            phase = .ready
            elapsedTime = 0
            demoElapsed = 0
            demoHasStarted = false
            let tracks = DemoCatalog.tracks
            let seed = item.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
            demoIndex = seed % tracks.count
            setDemoTrack(tracks[demoIndex])
            Task { await loadQueue() }
            return
        }

        phase = .ready
        elapsedTime = 0
        hasMedia = false
        if wasLivePlaying {
            Task { [weak self] in
                guard let self else { return }
                do {
                    if self.useDesktop { try self.desktop.pause() }
                    else { try await self.web?.pause() }
                } catch { }
            }
        }
    }

    func isPinned(_ item: LibraryItem) -> Bool { pinnedItemIDs.contains(item.id) }

    func togglePin(_ item: LibraryItem) {
        guard item.kind != .likedSongs else { return }
        if let index = pinnedItemIDs.firstIndex(of: item.id) {
            pinnedItemIDs.remove(at: index)
        } else {
            pinnedItemIDs.insert(item.id, at: 0)
        }
    }

    func isSavedSpotifyPlaylist(_ item: LibraryItem) -> Bool {
        item.id.hasPrefix("saved:")
    }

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
        return true
    }

    func removeSavedSpotifyPlaylist(_ item: LibraryItem) {
        savedSpotifyPlaylists.removeAll { $0.libraryItem.id == item.id }
    }

    // MARK: - Polling and remote playback

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !Task.isCancelled else { return }
                await self.refreshNowPlaying()
                let delay: Double = self.phase == .playing ? 1.5 : 3.0
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func refreshNowPlaying() async {
        guard !isDemo, web != nil else { return }
        let running = desktop.isRunning
        if spotifyAppRunning != running { spotifyAppRunning = running }

        if running, !automationDenied {
            do {
                if let snapshot = try desktop.fetchState() {
                    if snapshot.isPlaying {
                        // AppleScript does not report the playlist. Ask the Web API now and then so a
                        // different playlist started inside Spotify clears the old library selection.
                        if let item = selectedLibraryItem, selectedContextHasStarted, let web = self.web,
                           Date().timeIntervalSince(lastContextCheck) > 6 {
                            lastContextCheck = Date()
                            if let remote = try? await web.currentPlayback(), remote.snapshot.isPlaying,
                               let uri = remote.snapshot.contextURI, !uri.isEmpty, uri != item.spotifyURI {
                                applyRemote(remote.snapshot, local: false)
                                return
                            }
                        }
                        applyRemote(snapshot, local: true)
                        return
                    }
                    // The desktop app is paused. Another device may be playing, or may hold
                    // a paused session (an iPhone on AirPlay, for example). Ask the Web API
                    // which device Spotify is using before treating this Mac as the source.
                    if let web = self.web {
                        do {
                            if let remote = try await web.currentPlayback() {
                                if remote.isOnThisMac {
                                    // Spotify confirms the Spotify app on this Mac is the active
                                    // device, so AppleScript is the right way to control it.
                                    applyRemote(remote.snapshot.isPlaying ? remote.snapshot : snapshot, local: true)
                                } else {
                                    // Another device holds the session, playing or paused (an
                                    // iPhone sending audio over AirPlay, for example).
                                    applyRemote(remote.snapshot, local: false)
                                }
                                return
                            }
                            // Spotify has no active device. Keep the paused desktop snapshot as
                            // remote only when the last active device was another device (the
                            // iPhone on AirPlay), so Play asks Spotify to resume there instead
                            // of starting the Mac Spotify app.
                            applyRemote(snapshot, local: !web.lastActiveDeviceIsRemote)
                            return
                        } catch MacPlayerError.authorizationRequired {
                            connectionState = .needsAuthorization
                            // Keep the last known source when Spotify cannot be asked.
                            applyRemote(snapshot, local: isLocalSpotifySource)
                            return
                        } catch {
                            // Spotify could not be reached. Keep the last known source so a
                            // paused iPhone session does not turn into Mac Spotify playback.
                            applyRemote(snapshot, local: isLocalSpotifySource)
                            return
                        }
                    }
                    applyRemote(snapshot, local: true)
                    return
                }
            } catch MacPlayerError.automationDenied {
                automationDenied = true
            } catch {
                // Spotify may be starting or quitting. The Web API check below covers it.
            }
        }

        guard let web else { return }
        do {
            if let remote = try await web.currentPlayback() {
                applyRemote(remote.snapshot, local: false)
            } else if hasMedia, !displaysSelection {
                if isLocalSpotifySource || !web.lastActiveDeviceIsRemote {
                    applyIdle()
                } else {
                    // Spotify has no active device. Keep a paused remote session (an
                    // iPhone on AirPlay, for example) on screen, so Play can ask
                    // Spotify to resume on that device again.
                    pauseRemoteSession()
                }
            }
        } catch MacPlayerError.authorizationRequired {
            connectionState = .needsAuthorization
        } catch {
            // Keep background polling quiet. Errors from explicit actions are shown instead.
        }
    }

    /// Shows a remote session as paused without clearing the track or interrupting
    /// a play command that is still running.
    private func pauseRemoteSession() {
        guard pendingActionTask == nil, phase == .playing else { return }
        phase = .paused
    }

    private func applyRemote(_ snapshot: PlaybackSnapshot, local: Bool) {
        let preparing = displaysSelection
        let changed = snapshot.track.id != currentTrack.id

        isApplyingRemote = true
        shuffleEnabled = snapshot.shuffleEnabled
        isApplyingRemote = false

        if local {
            // AppleScript has one repeat switch and cannot show Repeat One. Keep Repeat One that
            // was chosen for this Mac until the user picks another repeat mode.
            repeatMode = prefersTrackRepeatLocally ? .track : snapshot.repeatMode
        } else {
            prefersTrackRepeatLocally = false
            repeatMode = snapshot.repeatMode
        }

        var incoming = snapshot.track
        if !changed, incoming.artworkColours.isEmpty, !currentTrack.artworkColours.isEmpty {
            // AppleScript snapshots carry no artwork colours. Keep the ones already loaded.
            incoming = PlayerTrack(
                id: incoming.id,
                title: incoming.title,
                artist: incoming.artist,
                album: incoming.album,
                duration: incoming.duration,
                artworkURL: incoming.artworkURL,
                artworkIdentifier: incoming.artworkIdentifier,
                artworkData: incoming.artworkData ?? currentTrack.artworkData,
                artworkColours: currentTrack.artworkColours,
                palette: incoming.palette
            )
        }
        if currentTrack != incoming { currentTrack = incoming }
        isLocalSpotifySource = local
        elapsedAnchor = snapshot.elapsedTime
        anchorDate = .now
        elapsedTime = snapshot.elapsedTime
        hasMedia = !preparing
        lastSuccessfulSync = Date()

        if !preparing, pendingActionTask == nil {
            phase = snapshot.isPlaying ? .playing : .paused
        }

        if let name = snapshot.contextName {
            currentContextName = name
        } else if let uri = snapshot.contextURI {
            currentContextName = allLibraryItems.first { $0.spotifyURI == uri }?.title ?? snapshot.track.album
        } else if local, currentContextName == nil {
            currentContextName = snapshot.track.album
        }

        if selectedContextHasStarted, let item = selectedLibraryItem,
           Date().timeIntervalSince(contextStartedAt) > 3,
           let uri = snapshot.contextURI, !uri.isEmpty, uri != item.spotifyURI {
            selectedLibraryItem = nil
            selectedContextHasStarted = false
        }

        if changed {
            loadLyricsForCurrentTrack()
            loadArtworkColoursForCurrentTrack()
            Task { await loadQueue() }
        }
    }

    private func applyIdle() {
        pendingPlayID &+= 1
        pendingActionTask?.cancel()
        pendingActionTask = nil
        hasMedia = false
        phase = .ready
        elapsedTime = 0
        isLocalSpotifySource = false
        queueTracks = []
        currentContextName = nil
        selectedContextHasStarted = false
    }

    /// Clears the "Automation denied" state so the next poll asks macOS again.
    func retryAutomation() {
        automationDenied = false
        Task { await refreshNowPlaying() }
    }

    func openSpotify() {
        if !desktop.openSpotify() {
            errorMessage = "Install the Spotify app for Mac, then try again."
        }
    }

    func revealAutomationSettings() {
        SpotifyDesktopController.openAutomationSettings()
    }

    // MARK: - Playback controls

    func togglePlayback() {
        isArmOnRecord ? pause() : play()
    }

    func setTonearm(onRecord: Bool) {
        onRecord ? play() : pause()
    }

    func play() {
        guard pendingActionTask == nil, phase != .playing, phase != .pendingCrackle else { return }
        let crackleOn = crackleEnabled
        pendingPlayID &+= 1
        let playID = pendingPlayID

        if isDemo {
            let startingNew = selectedLibraryItem != nil && !selectedContextHasStarted
            guard startingNew || demoHasStarted else {
                phase = .ready
                errorMessage = "Choose a demo collection from the Library first."
                return
            }
            phase = crackleOn ? .pendingCrackle : .playing
            pendingActionTask = Task { [weak self] in
                guard let self else { return }
                if crackleOn { await self.crackle.play() }
                guard !Task.isCancelled, self.pendingPlayID == playID else { return }
                if startingNew {
                    self.selectedContextHasStarted = true
                    self.contextStartedAt = Date()
                    self.demoElapsed = 0
                    self.elapsedTime = 0
                }
                self.demoHasStarted = true
                self.demoLastTick = Date()
                self.phase = .playing
                if self.pendingPlayID == playID { self.pendingActionTask = nil }
                await self.loadQueue()
            }
            return
        }

        guard let web else {
            phase = .ready
            errorMessage = "Connect Spotify in Settings first."
            return
        }
        let contextItem = displaysSelection ? selectedLibraryItem : nil
        guard contextItem != nil || hasMedia || selectedLibraryItem != nil else {
            phase = .ready
            errorMessage = "Choose something from your Library first."
            return
        }
        // When another device holds the session (an iPhone sending audio over AirPlay,
        // for example), resume goes through the Web API so it plays on that device.
        // Only tell the Mac Spotify app to play when this Mac is the playing device.
        let resumeWithDesktop = useDesktop && contextItem == nil
        phase = crackleOn ? .pendingCrackle : .ready

        pendingActionTask = Task { [weak self] in
            guard let self else { return }
            if crackleOn { await self.crackle.play() }
            guard !Task.isCancelled, self.pendingPlayID == playID else { return }
            do {
                if let item = contextItem {
                    try await web.playContext(uri: item.spotifyURI, preferMacDevice: true)
                    guard self.pendingPlayID == playID else { return }
                    self.selectedContextHasStarted = true
                    self.contextStartedAt = Date()
                    self.phase = .playing
                    // Apply the saved Shuffle setting to the new playback context.
                    try? await web.setShuffle(self.shuffleEnabled)
                    try? await Task.sleep(for: .milliseconds(450))
                } else if resumeWithDesktop {
                    try self.desktop.play()
                    guard self.pendingPlayID == playID else { return }
                    self.phase = .playing
                    try? self.desktop.setShuffle(self.shuffleEnabled)
                    try? await Task.sleep(for: .milliseconds(200))
                } else {
                    try await web.resume()
                    guard self.pendingPlayID == playID else { return }
                    self.phase = .playing
                    try? await web.setShuffle(self.shuffleEnabled)
                    try? await Task.sleep(for: .milliseconds(450))
                }
                guard !Task.isCancelled, self.pendingPlayID == playID else { return }
                await self.refreshNowPlaying()
            } catch {
                guard self.pendingPlayID == playID else { return }
                self.phase = .paused
                self.errorMessage = error.localizedDescription
            }
            if self.pendingPlayID == playID { self.pendingActionTask = nil }
        }
    }

    func pause() {
        let hadPendingPlay = pendingActionTask != nil
        guard phase == .playing || phase == .pendingCrackle || hadPendingPlay else { return }
        pendingPlayID &+= 1
        pendingActionTask?.cancel()
        pendingActionTask = nil
        crackle.stop()

        if isDemo {
            let started = demoHasStarted || (selectedLibraryItem != nil && selectedContextHasStarted)
            phase = started ? .paused : .ready
            if !started { selectedContextHasStarted = false }
            return
        }
        phase = .paused
        Task { [weak self] in
            guard let self else { return }
            do {
                if self.useDesktop { try self.desktop.pause() }
                else if let web = self.web { try await web.pause() }
            } catch MacPlayerError.noActiveDevice {
                // Spotify has nothing playing, so there is nothing to pause.
            } catch {
                self.errorMessage = error.localizedDescription
            }
            try? await Task.sleep(for: .milliseconds(200))
            await self.refreshNowPlaying()
        }
    }

    func next() {
        if isDemo {
            demoIndex = (demoIndex + 1) % DemoCatalog.tracks.count
            demoElapsed = 0
            elapsedTime = 0
            setDemoTrack(DemoCatalog.tracks[demoIndex])
            if demoHasStarted { phase = .playing }
            Task { await loadQueue() }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                if self.useDesktop { try self.desktop.next() }
                else if let web = self.web { try await web.next() }
                try? await Task.sleep(for: .milliseconds(350))
                await self.refreshNowPlaying()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func previous() {
        if isDemo {
            if demoElapsed > 3 {
                demoElapsed = 0
                elapsedTime = 0
            } else {
                demoIndex = (demoIndex - 1 + DemoCatalog.tracks.count) % DemoCatalog.tracks.count
                demoElapsed = 0
                elapsedTime = 0
                setDemoTrack(DemoCatalog.tracks[demoIndex])
            }
            if demoHasStarted { phase = .playing }
            Task { await loadQueue() }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                if self.useDesktop { try self.desktop.previous() }
                else if let web = self.web { try await web.previous() }
                try? await Task.sleep(for: .milliseconds(350))
                await self.refreshNowPlaying()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func seek(to progress: Double) {
        let clamped = min(max(progress, 0), 1)
        let target = clamped * max(currentTrack.duration, 0)
        elapsedAnchor = target
        anchorDate = .now
        elapsedTime = target

        if isDemo {
            guard demoHasStarted else { return }
            demoElapsed = target
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                if self.useDesktop, self.hasMedia {
                    try self.desktop.seek(to: target)
                } else if let web = self.web {
                    try await web.seek(toMilliseconds: Int(target * 1000))
                }
                try? await Task.sleep(for: .milliseconds(250))
                await self.refreshNowPlaying()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func seek(toTime seconds: TimeInterval) {
        let duration = max(currentTrack.duration, 0)
        guard duration > 0 else { return }
        seek(to: seconds / duration)
    }

    func cycleRepeatMode() {
        let nextMode = repeatMode.next
        if isDemo {
            repeatMode = nextMode
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                if self.useDesktop, nextMode != .track {
                    try self.desktop.setRepeatContext(nextMode == .context)
                } else if let web = self.web {
                    try await web.setRepeat(nextMode)
                } else {
                    try self.desktop.setRepeatContext(nextMode == .context)
                }
                self.repeatMode = nextMode
                self.prefersTrackRepeatLocally = nextMode == .track && self.useDesktop
                try? await Task.sleep(for: .milliseconds(250))
                await self.refreshNowPlaying()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func setShuffleWithoutApplying(_ enabled: Bool) {
        isApplyingRemote = true
        shuffleEnabled = enabled
        isApplyingRemote = false
    }

    private func applyShuffle() async {
        guard !isDemo, hasMedia || phase == .playing || phase == .paused else { return }
        do {
            if useDesktop { try desktop.setShuffle(shuffleEnabled) }
            else if let web { try await web.setShuffle(shuffleEnabled) }
            try? await Task.sleep(for: .milliseconds(200))
            await refreshNowPlaying()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadQueue() async {
        if isDemo {
            queueTracks = DemoCatalog.tracks.enumerated().compactMap { offset, track in
                guard offset != demoIndex else { return nil }
                return QueueTrack(
                    id: track.id,
                    title: track.title,
                    artist: track.artist,
                    album: track.album,
                    artworkURL: track.artworkURL,
                    spotifyURI: track.id,
                    duration: track.duration
                )
            }
            queueErrorMessage = nil
            return
        }
        guard let web else { return }
        isQueueLoading = true
        queueErrorMessage = nil
        do { queueTracks = try await web.queue() }
        catch { queueErrorMessage = error.localizedDescription }
        isQueueLoading = false
    }

    func playQueueTrack(_ track: QueueTrack) {
        if isDemo {
            if let index = DemoCatalog.tracks.firstIndex(where: { $0.id == track.id }) {
                demoIndex = index
            }
            demoElapsed = 0
            elapsedTime = 0
            hasMedia = true
            setDemoTrack(DemoCatalog.tracks[demoIndex])
            demoHasStarted = true
            phase = .playing
            selectedLibraryItem = nil
            selectedContextHasStarted = false
            Task { await loadQueue() }
            return
        }
        guard let web else { return }
        pendingPlayID &+= 1
        pendingActionTask?.cancel()
        pendingActionTask = nil
        let preferMac = useDesktop
        phase = .playing
        Task { [weak self] in
            guard let self else { return }
            do {
                try await web.playTrack(uri: track.spotifyURI, preferMacDevice: preferMac)
                self.selectedLibraryItem = nil
                self.selectedContextHasStarted = false
                try? await Task.sleep(for: .milliseconds(450))
                await self.refreshNowPlaying()
                await self.loadQueue()
            } catch {
                self.phase = .paused
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Display clock

    private func startDisplayClock() {
        displayTask?.cancel()
        displayTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        if isDemo {
            guard phase == .playing else { return }
            let now = Date()
            guard now.timeIntervalSince(demoLastTick) >= 1 else { return }
            demoLastTick = now
            demoElapsed += 1
            if demoElapsed >= currentTrack.duration {
                if repeatMode == .track {
                    demoElapsed = 0
                } else {
                    demoIndex = (demoIndex + 1) % DemoCatalog.tracks.count
                    demoElapsed = 0
                    setDemoTrack(DemoCatalog.tracks[demoIndex])
                    Task { await loadQueue() }
                }
            }
            elapsedTime = demoElapsed
            return
        }
        guard hasMedia, !displaysSelection else { return }
        if phase == .playing {
            let value = elapsedAnchor + Date().timeIntervalSince(anchorDate)
            elapsedTime = min(max(value, 0), max(currentTrack.duration, 0))
        }
    }

    private func setDemoTrack(_ track: PlayerTrack) {
        guard track.id != currentTrack.id else { return }
        currentTrack = track
        loadLyricsForCurrentTrack()
        loadArtworkColoursForCurrentTrack()
    }

    // MARK: - Lyrics and artwork colours

    private func loadLyricsForCurrentTrack() {
        if isDemo {
            // Demo songs are fictional, so do not send lookups to LRCLIB.
            lyrics.clear()
            return
        }
        let track = currentTrack
        lyrics.load(trackID: track.id, title: track.title, artist: track.artist, album: track.album, duration: track.duration)
    }

    func retryLyrics() {
        guard !isDemo else { return }
        let track = currentTrack
        lyrics.load(trackID: "\(track.id)#\(UUID().uuidString)", title: track.title, artist: track.artist, album: track.album, duration: track.duration)
    }

    private func loadArtworkColoursForCurrentTrack() {
        artworkColourTask?.cancel()
        let track = currentTrack
        guard track.artworkColours.isEmpty, let url = track.artworkURL else { return }
        artworkColourTask = Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode,
                  let image = NSImage(data: data) else { return }
            guard !Task.isCancelled else { return }
            let colours = ArtworkColourAnalyzer.colours(from: image)
            guard !colours.isEmpty, let self, self.currentTrack.id == track.id else { return }
            let latest = self.currentTrack
            self.currentTrack = PlayerTrack(
                id: latest.id,
                title: latest.title,
                artist: latest.artist,
                album: latest.album,
                duration: latest.duration,
                artworkURL: latest.artworkURL,
                artworkIdentifier: latest.artworkIdentifier,
                artworkData: latest.artworkData,
                artworkColours: colours,
                palette: latest.palette
            )
        }
    }

    // MARK: - Settings helpers

    func clearError() { errorMessage = nil }

    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnosticsText, forType: .string)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Could not change the login item: \(error.localizedDescription)"
        }
        loginItemRefresh &+= 1
    }

    private func applyIdleAssertion() {
        if preventDisplaySleep {
            if sleepActivity == nil {
                sleepActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .userInitiated],
                    reason: "Keep the display awake for Record Player, including on the lock screen"
                )
            }
        } else if let activity = sleepActivity {
            ProcessInfo.processInfo.endActivity(activity)
            sleepActivity = nil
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
        static let preventSleep = "preventScreenSleep"
        static let vinylStyle = "vinylStyle"
        static let vinylColourChoice = "vinylColourChoice"
        static let plinthFinish = "plinthFinish"
        static let showsNextUp = "showsNextUp"
        static let showsLyrics = "showsLyrics"
        static let lockScreenEnabled = "lockScreenPlayerEnabled"
        static let lockScreenDisplayID = "lockScreenPlayerDisplayID"
        static let librarySection = "librarySection"
        static let pinnedItemIDs = "pinnedLibraryItemIDs"
        static let cachedLibrary = "cachedLibrary"
        static let savedSpotifyPlaylists = "savedSpotifyPlaylists"
    }
}
