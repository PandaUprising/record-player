import XCTest
import UIKit
@testable import RecordPlayer

@MainActor
final class PlayerViewModelTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: "PlayerViewModelTests")!
        defaults.removePersistentDomain(forName: "PlayerViewModelTests")
    }

    func testPlaylistSelectionLoadsWithoutStartingPlaybackAndOpensTurntable() async {
        let playback = PlaybackSpy()
        let viewModel = makeViewModel(playback: playback)
        await viewModel.load()

        viewModel.select(DemoCatalog.playlists[1])
        await settle()

        XCTAssertEqual(playback.actions, [.connect])
        XCTAssertEqual(viewModel.selectedLibraryItem, LibraryItem(playlist: DemoCatalog.playlists[1]))
        XCTAssertEqual(viewModel.phase, .ready)
        XCTAssertEqual(viewModel.selectedTab, .turntable)
        XCTAssertFalse(viewModel.isArmOnRecord)
    }

    func testPlayButtonAndTonearmUseSameStartPath() async {
        let buttonPlayback = PlaybackSpy()
        let buttonEffect = CrackleSpy()
        let buttonModel = makeViewModel(playback: buttonPlayback, effect: buttonEffect)
        await buttonModel.load()
        buttonModel.select(DemoCatalog.playlists[0])
        await settle()
        buttonModel.togglePlayback()
        await settle(milliseconds: 20)

        let armPlayback = PlaybackSpy()
        let armEffect = CrackleSpy()
        let armModel = makeViewModel(playback: armPlayback, effect: armEffect)
        await armModel.load()
        armModel.select(DemoCatalog.playlists[0])
        await settle()
        armModel.setTonearm(onRecord: true)
        await settle(milliseconds: 20)

        XCTAssertEqual(buttonPlayback.actions, armPlayback.actions)
        XCTAssertEqual(buttonEffect.playCount, 1)
        XCTAssertEqual(armEffect.playCount, 1)
    }

    func testPauseDuringCrackleCancelsSpotifyStart() async {
        let playback = PlaybackSpy()
        let effect = CrackleSpy(delay: .seconds(2))
        let viewModel = makeViewModel(playback: playback, effect: effect)
        await viewModel.load()
        viewModel.select(DemoCatalog.playlists[0])
        await settle()

        viewModel.requestPlay()
        await settle()
        XCTAssertEqual(viewModel.phase, .pendingCrackle)
        viewModel.requestPause()
        await settle(milliseconds: 20)

        XCTAssertFalse(playback.actions.contains { if case .play = $0 { true } else { false } })
        XCTAssertEqual(effect.stopCount, 1)
        XCTAssertEqual(viewModel.phase, .paused)
    }

    func testSkipIsSilent() async {
        let playback = PlaybackSpy()
        let effect = CrackleSpy()
        let viewModel = makeViewModel(playback: playback, effect: effect)
        await viewModel.load()

        viewModel.next()
        viewModel.previous()
        await settle()

        XCTAssertEqual(effect.playCount, 0)
        XCTAssertTrue(playback.actions.contains(.next))
        XCTAssertTrue(playback.actions.contains(.previous))
    }

    func testExternalSpotifyContextClearsPreviouslyLoadedPlaylist() async {
        let playback = PlaybackSpy()
        let viewModel = makeViewModel(playback: playback)
        await viewModel.load()
        viewModel.select(DemoCatalog.playlists[0])
        await settle()
        viewModel.requestPlay()
        await settle(milliseconds: 20)

        playback.send(PlaybackSnapshot(
            track: DemoCatalog.tracks[1],
            isPlaying: true,
            elapsedTime: 12,
            shuffleEnabled: false,
            contextURI: "spotify:playlist:external",
            contextName: "Another Playlist"
        ))
        await settle()

        XCTAssertNil(viewModel.selectedLibraryItem)
        XCTAssertEqual(viewModel.currentContextName, "Another Playlist")
    }

    func testShufflePersistsAcrossViewModels() {
        let first = makeViewModel(playback: PlaybackSpy())
        first.shuffleEnabled = true

        let restored = makeViewModel(playback: PlaybackSpy())

        XCTAssertTrue(restored.shuffleEnabled)
    }

    func testAppearanceDefaults() {
        let viewModel = makeViewModel(playback: PlaybackSpy())

        XCTAssertEqual(viewModel.vinylStyle, .translucent)
        XCTAssertEqual(viewModel.vinylColourChoice, .automatic)
    }

    func testAppearanceAndLibrarySectionPreferencesPersist() {
        let first = makeViewModel(playback: PlaybackSpy())
        first.vinylStyle = .splatter
        first.vinylColourChoice = .cobalt
        first.librarySection = .albums

        let restored = makeViewModel(playback: PlaybackSpy())

        XCTAssertEqual(restored.vinylStyle, .splatter)
        XCTAssertEqual(restored.vinylColourChoice, .cobalt)
        XCTAssertEqual(restored.librarySection, .albums)
    }

    func testAlbumsAndLikedSongsLoadAndSelectThroughSharedPath() async {
        let viewModel = makeViewModel(playback: PlaybackSpy())
        await viewModel.load()

        XCTAssertEqual(viewModel.albums, DemoCatalog.albums)
        XCTAssertEqual(viewModel.likedSongs.itemCount, 84)

        viewModel.select(LibraryItem(album: DemoCatalog.albums[0]))
        await settle()
        XCTAssertEqual(viewModel.selectedLibraryItem?.kind, .album)

        viewModel.select(viewModel.likedSongs)
        await settle()
        XCTAssertEqual(viewModel.selectedLibraryItem?.spotifyURI, "spotify:user:demo:collection")
    }

    func testQuickPicksContainOnlyManualPlaylistAndAlbumPins() async {
        let first = makeViewModel(playback: PlaybackSpy(), effect: CrackleSpy())
        await first.load()
        let item = LibraryItem(album: DemoCatalog.albums[0])
        first.select(item)
        await settle()
        first.requestPlay()
        await settle(milliseconds: 20)
        XCTAssertTrue(first.quickPicks.isEmpty)

        first.togglePin(item)

        let restored = makeViewModel(playback: PlaybackSpy())
        await restored.load()
        XCTAssertTrue(restored.isPinned(item))
        XCTAssertEqual(restored.quickPicks.first, item)

        restored.togglePin(restored.likedSongs)
        XCTAssertFalse(restored.isPinned(restored.likedSongs))
        XCTAssertFalse(restored.quickPicks.contains(restored.likedSongs))

        restored.togglePin(item)
        XCTAssertFalse(restored.isPinned(item))
        XCTAssertTrue(restored.quickPicks.isEmpty)
    }

    func testLikedSongsUsesAccountSpecificSpotifyContext() {
        let likedSongs = LibraryItem.likedSongs(count: 42, userID: "spotify-user")

        XCTAssertEqual(likedSongs.spotifyURI, "spotify:user:spotify-user:collection")
    }

    func testRepeatCyclesAndQueueJumpUsesPlaybackController() async throws {
        let playback = PlaybackSpy()
        let effect = CrackleSpy()
        let viewModel = makeViewModel(playback: playback, effect: effect)
        await viewModel.load()

        viewModel.select(DemoCatalog.playlists[0])
        await settle()
        viewModel.cycleRepeatMode()
        await settle(milliseconds: 20)
        XCTAssertTrue(playback.actions.contains(.repeatMode(.context)))

        let demoQueue = try await DemoPlaybackQueueService().queue()
        let queued = try XCTUnwrap(demoQueue.first)
        viewModel.playQueueTrack(queued)
        await settle(milliseconds: 20)
        XCTAssertTrue(playback.actions.contains(.playTrack(queued.spotifyURI)))
        XCTAssertEqual(effect.playCount, 1)
    }

    func testKeepScreenAwakeDefaultsOffAndPersists() {
        let initial = makeViewModel(playback: PlaybackSpy())
        XCTAssertFalse(initial.preventScreenSleep)

        initial.preventScreenSleep = true
        let restored = makeViewModel(playback: PlaybackSpy())

        XCTAssertTrue(restored.preventScreenSleep)
    }

    func testArtworkCacheRejectsAnOlderTrackRequest() {
        let cache = TrackArtworkCache()
        let oldArtwork = Data([1, 2, 3])
        let currentArtwork = Data([4, 5, 6])

        _ = cache.begin(trackID: "old-track", imageIdentifier: "old-image")
        _ = cache.begin(trackID: "current-track", imageIdentifier: "current-image")

        XCTAssertFalse(cache.store(oldArtwork, imageIdentifier: "old-image", trackID: "old-track"))
        XCTAssertTrue(cache.store(currentArtwork, imageIdentifier: "current-image", trackID: "current-track"))
        XCTAssertEqual(cache.begin(trackID: "current-track", imageIdentifier: "current-image"), currentArtwork)
    }

    func testArtworkCacheSeparatesTracksWithEmptyImageIdentifier() {
        let cache = TrackArtworkCache()

        _ = cache.begin(trackID: "track-a", imageIdentifier: "")
        XCTAssertTrue(cache.store(Data([1, 2, 3]), imageIdentifier: "", trackID: "track-a"))
        XCTAssertNil(cache.begin(trackID: "track-b", imageIdentifier: ""))
        XCTAssertEqual(cache.begin(trackID: "track-a", imageIdentifier: ""), Data([1, 2, 3]))
    }

    func testArtworkColourAnalyzerExtractsAUsableAccent() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor(red: 0.9, green: 0.12, blue: 0.08, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }

        let colour = try XCTUnwrap(ArtworkColourAnalyzer.dominantColour(from: image))

        XCTAssertGreaterThan(colour.red, colour.green)
        XCTAssertGreaterThan(colour.red, colour.blue)
    }

    func testArtworkColourAnalyzerKeepsDistinctAlbumColours() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 10)).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 10, y: 0, width: 10, height: 10))
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 20, y: 0, width: 10, height: 10))
        }

        let colours = ArtworkColourAnalyzer.colours(from: image)

        XCTAssertGreaterThanOrEqual(colours.count, 3)
    }

    func testPKCEGeneratesUniqueVerifierStateAndS256Challenge() throws {
        let first = try SpotifyPKCE.make()
        let second = try SpotifyPKCE.make()

        XCTAssertNotEqual(first.verifier, second.verifier)
        XCTAssertNotEqual(first.state, second.state)
        XCTAssertFalse(first.challenge.contains("="))
        XCTAssertGreaterThan(first.verifier.count, 42)
    }

    func testVinylAcceleratesToComfortableVisualSpeed() {
        let controller = VinylRotationController()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let targetVelocity = 360 / VinylRotationController.revolutionDuration

        controller.setPlaying(true, at: start)

        XCTAssertEqual(controller.velocity(at: start), 0, accuracy: 0.001)
        XCTAssertEqual(
            controller.velocity(at: start.addingTimeInterval(VinylRotationController.accelerationDuration)),
            targetVelocity,
            accuracy: 0.001
        )
        XCTAssertEqual(
            controller.angle(at: start.addingTimeInterval(VinylRotationController.accelerationDuration)),
            0.5 * targetVelocity * VinylRotationController.accelerationDuration,
            accuracy: 0.001
        )
    }

    func testVinylCoastsAndKeepsItsRestingAngle() {
        let controller = VinylRotationController()
        let start = Date(timeIntervalSinceReferenceDate: 2_000)
        controller.setPlaying(true, at: start)
        let targetVelocity = 360 / VinylRotationController.revolutionDuration
        let pauseDate = start.addingTimeInterval(2)
        controller.setPlaying(false, at: pauseDate)
        let stoppedDate = pauseDate.addingTimeInterval(VinylRotationController.decelerationDuration)
        let restingAngle = controller.angle(at: stoppedDate)

        XCTAssertEqual(controller.velocity(at: pauseDate), targetVelocity, accuracy: 0.001)
        XCTAssertEqual(controller.velocity(at: stoppedDate), 0, accuracy: 0.001)
        XCTAssertEqual(controller.angle(at: stoppedDate.addingTimeInterval(20)), restingAngle, accuracy: 0.001)

        controller.setPlaying(true, at: stoppedDate.addingTimeInterval(20))
        XCTAssertEqual(controller.angle(at: stoppedDate.addingTimeInterval(20)), restingAngle, accuracy: 0.001)
    }

    func testTonearmGeometryRecognizesRecordAndRestDrops() {
        let geometry = TonearmGeometry.portrait(size: 400)

        XCTAssertEqual(geometry.destination(for: geometry.recordCenter), .record)
        XCTAssertEqual(geometry.destination(for: geometry.pivot), .rest)
        XCTAssertGreaterThanOrEqual(geometry.clampedAngle(for: geometry.recordCenter), geometry.minimumRecordAngle)
        XCTAssertLessThanOrEqual(geometry.clampedAngle(for: geometry.recordCenter), geometry.maximumRecordAngle)
    }

    func testTonearmBaseStaysClearOfRecord() {
        for geometry in [TonearmGeometry.portrait(size: 400), .landscape(size: 400)] {
            let pivotDistance = hypot(
                geometry.pivot.x - geometry.recordCenter.x,
                geometry.pivot.y - geometry.recordCenter.y
            )
            let baseRadius = geometry.size * 0.065

            XCTAssertGreaterThanOrEqual(pivotDistance - baseRadius, geometry.playableRadius)
        }
    }

    func testTonearmGroovePositionRoundTripsAcrossLayouts() {
        for geometry in [TonearmGeometry.portrait(size: 390), .landscape(size: 390)] {
            for position in [0.0, 0.25, 0.7, 1.0] {
                XCTAssertEqual(
                    geometry.groovePosition(for: geometry.recordAngle(for: position)),
                    position,
                    accuracy: 0.0001
                )
            }
        }
    }

    func testStableVinylSeedDoesNotChangeBetweenRenders() {
        XCTAssertEqual(StableVinylSeed.value(for: "spotify:track:one"), StableVinylSeed.value(for: "spotify:track:one"))
        XCTAssertNotEqual(StableVinylSeed.value(for: "spotify:track:one"), StableVinylSeed.value(for: "spotify:track:two"))
    }

    func testVinylRenderKeyChangesOnlyWhenStaticSurfaceChanges() {
        let track = DemoCatalog.tracks[0]
        let original = VinylRenderKey(
            track: track,
            fallbackArtworkURL: nil,
            style: .translucent,
            colourChoice: .automatic,
            labelStyle: .artwork
        )
        let identical = VinylRenderKey(
            track: track,
            fallbackArtworkURL: nil,
            style: .translucent,
            colourChoice: .automatic,
            labelStyle: .artwork
        )
        let changedStyle = VinylRenderKey(
            track: track,
            fallbackArtworkURL: nil,
            style: .splatter,
            colourChoice: .automatic,
            labelStyle: .artwork
        )

        XCTAssertEqual(original, identical)
        XCTAssertNotEqual(original, changedStyle)
    }

    func testVinylAnimationRunsOnlyWhileVisibleMovingAndMotionAllowed() {
        XCTAssertFalse(VinylAnimationPolicy.isPaused(reduceMotion: false, isVisible: true, isAnimating: true))
        XCTAssertTrue(VinylAnimationPolicy.isPaused(reduceMotion: true, isVisible: true, isAnimating: true))
        XCTAssertTrue(VinylAnimationPolicy.isPaused(reduceMotion: false, isVisible: false, isAnimating: true))
        XCTAssertTrue(VinylAnimationPolicy.isPaused(reduceMotion: false, isVisible: true, isAnimating: false))
    }

    func testArtworkImageStoreReusesDecodedImage() async throws {
        let sourceImage = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let data = try XCTUnwrap(sourceImage.pngData())
        let store = ArtworkImageStore()

        let first = await store.image(for: data, identifier: "artwork", targetSize: CGSize(width: 20, height: 20), scale: 2)
        let second = await store.image(for: data, identifier: "artwork", targetSize: CGSize(width: 20, height: 20), scale: 2)

        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    private func makeViewModel(playback: PlaybackSpy, effect: CrackleSpy = CrackleSpy()) -> PlayerViewModel {
        PlayerViewModel(
            playbackController: playback,
            libraryService: DemoPersonalLibraryService(),
            cracklePlayer: effect,
            authorization: nil,
            defaults: defaults,
            forceDemo: true
        )
    }

    private func settle(milliseconds: Int = 5) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}

@MainActor
private final class PlaybackSpy: PlaybackControlling {
    enum Action: Equatable { case connect, pause, play(String?), playTrack(String), next, previous, seek(Double), shuffle(Bool), repeatMode(RepeatMode) }
    var actions: [Action] = []
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?
    lazy var snapshots = AsyncStream<PlaybackSnapshot> { self.continuation = $0 }

    func connect(accessToken: String, wakeURI: String? = nil) async throws { actions.append(.connect) }
    func handleOpenURL(_ url: URL) -> Bool { false }
    func disconnect() {}
    func play(contextURI: String?) async throws { actions.append(.play(contextURI)) }
    func pause() async throws { actions.append(.pause) }
    func skipForward() async throws { actions.append(.next) }
    func skipBackward() async throws { actions.append(.previous) }
    func seek(to progress: Double) async throws { actions.append(.seek(progress)) }
    func setShuffle(_ enabled: Bool) async throws { actions.append(.shuffle(enabled)) }
    func setRepeat(_ mode: RepeatMode) async throws { actions.append(.repeatMode(mode)) }
    func playTrack(uri: String) async throws { actions.append(.playTrack(uri)) }
    func send(_ snapshot: PlaybackSnapshot) { continuation?.yield(snapshot) }
}

@MainActor
private final class CrackleSpy: VinylEffectPlaying {
    var playCount = 0
    var stopCount = 0
    let delay: Duration

    init(delay: Duration = .zero) { self.delay = delay }

    func play() async {
        playCount += 1
        if delay > .zero { try? await Task.sleep(for: delay) }
    }

    func stop() { stopCount += 1 }
}
