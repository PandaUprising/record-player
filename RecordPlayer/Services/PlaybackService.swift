import AVFoundation
import Foundation

enum PlayerError: LocalizedError, Equatable {
    case notConnected, spotifyNotInstalled, authorizationRequired, invalidResponse, rateLimited, forbidden, offline, noActiveDevice
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: "Spotify is not connected."
        case .spotifyNotInstalled: "Install the Spotify app on this iPhone, then try again."
        case .authorizationRequired: "Connect Spotify again to continue."
        case .invalidResponse: "Spotify returned an unexpected response."
        case .rateLimited: "Spotify is busy. Please wait a moment and try again."
        case .forbidden: "Spotify Premium is required for remote playback."
        case .offline: "You appear to be offline."
        case .noActiveDevice: "Spotify has no active device. Open Spotify on this iPhone, then try again."
        case .message(let message): message
        }
    }
}

@MainActor
protocol PlaybackControlling: AnyObject {
    var snapshots: AsyncStream<PlaybackSnapshot> { get }
    var disconnects: AsyncStream<Void> { get }
    func connect(accessToken: String) async throws
    func handleOpenURL(_ url: URL) -> Bool
    func disconnect()
    func play(contextURI: String?) async throws
    func pause() async throws
    func skipForward() async throws
    func skipBackward() async throws
    func seek(to progress: Double) async throws
    func setShuffle(_ enabled: Bool) async throws
    func setRepeat(_ mode: RepeatMode) async throws
    func playTrack(uri: String) async throws
    /// Opens Spotify and starts the given playlist, album or track. Used only when
    /// playback is started on purpose and Spotify has no active device for the Web API.
    func openAndPlay(uri: String) async throws
}

/// Controls the Spotify session that is already active through the Web API. Used when
/// App Remote is not connected. Resume and pause keep the current session (for example
/// Spotify DJ) instead of starting a new context.
@MainActor
protocol WebPlaybackControlling: AnyObject {
    func resume() async throws
    func pause() async throws
    func skipForward() async throws
    func skipBackward() async throws
    func seek(to progress: Double) async throws
    func setShuffle(_ enabled: Bool) async throws
    func setRepeat(_ mode: RepeatMode) async throws
    func play(contextURI: String) async throws
    func playTrack(uri: String) async throws
}

@MainActor
protocol PersonalLibraryServicing {
    func playlists() async throws -> [SpotifyPlaylist]
    func savedAlbums() async throws -> [SpotifyAlbum]
    func likedSongs() async throws -> LibraryItem
}

@MainActor
protocol CurrentPlaybackServicing {
    func currentPlayback() async throws -> PlaybackSnapshot?
}

@MainActor
protocol PlaybackQueueServicing {
    func queue() async throws -> [QueueTrack]
}

@MainActor
protocol VinylEffectPlaying: AnyObject {
    func play() async
    func stop()
}

struct DemoPersonalLibraryService: PersonalLibraryServicing {
    func playlists() async throws -> [SpotifyPlaylist] { DemoCatalog.playlists }
    func savedAlbums() async throws -> [SpotifyAlbum] { DemoCatalog.albums }
    func likedSongs() async throws -> LibraryItem { .likedSongs(count: 84) }
}

struct DemoPlaybackQueueService: PlaybackQueueServicing {
    func queue() async throws -> [QueueTrack] {
        DemoCatalog.tracks.map {
            QueueTrack(id: $0.id, title: $0.title, artist: $0.artist, album: $0.album, artworkURL: $0.artworkURL, spotifyURI: $0.id, duration: $0.duration)
        }
    }
}

@MainActor
final class DemoPlaybackController: PlaybackControlling {
    private let tracks: [PlayerTrack]
    private var currentIndex = 0
    private var isPlaying = false
    private var elapsedTime: TimeInterval = 38
    private var shuffleEnabled = false
    private var repeatMode: RepeatMode = .off
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?

    lazy var snapshots: AsyncStream<PlaybackSnapshot> = AsyncStream { continuation in
        self.continuation = continuation
        continuation.yield(self.snapshot)
    }
    lazy var disconnects: AsyncStream<Void> = AsyncStream { _ in }

    init(tracks: [PlayerTrack] = DemoCatalog.tracks) { self.tracks = tracks }

    func connect(accessToken: String) async throws { continuation?.yield(snapshot) }
    func handleOpenURL(_ url: URL) -> Bool { false }
    func disconnect() {}

    func play(contextURI: String?) async throws {
        isPlaying = true
        continuation?.yield(snapshot)
    }

    func pause() async throws {
        isPlaying = false
        continuation?.yield(snapshot)
    }

    func skipForward() async throws {
        currentIndex = (currentIndex + 1) % tracks.count
        elapsedTime = 0
        continuation?.yield(snapshot)
    }

    func skipBackward() async throws {
        currentIndex = elapsedTime > 3 ? currentIndex : (currentIndex - 1 + tracks.count) % tracks.count
        elapsedTime = 0
        continuation?.yield(snapshot)
    }

    func seek(to progress: Double) async throws {
        elapsedTime = tracks[currentIndex].duration * min(max(progress, 0), 1)
        continuation?.yield(snapshot)
    }

    func setShuffle(_ enabled: Bool) async throws {
        shuffleEnabled = enabled
        continuation?.yield(snapshot)
    }

    func setRepeat(_ mode: RepeatMode) async throws {
        repeatMode = mode
        continuation?.yield(snapshot)
    }

    func playTrack(uri: String) async throws {
        if let index = tracks.firstIndex(where: { $0.id == uri }) { currentIndex = index }
        elapsedTime = 0
        isPlaying = true
        continuation?.yield(snapshot)
    }

    func openAndPlay(uri: String) async throws { try await playTrack(uri: uri) }

    func advance(by seconds: TimeInterval) {
        guard isPlaying else { return }
        elapsedTime = min(elapsedTime + seconds, tracks[currentIndex].duration)
        continuation?.yield(snapshot)
    }

    private var snapshot: PlaybackSnapshot {
        PlaybackSnapshot(track: tracks[currentIndex], isPlaying: isPlaying, elapsedTime: elapsedTime, shuffleEnabled: shuffleEnabled, repeatMode: repeatMode)
    }
}

@MainActor
final class VinylCracklePlayer: VinylEffectPlaying {
    private struct CrackleProfile {
        let duration: TimeInterval
        let surfaceLevel: Float
        let dustProbability: Float
        let dustLevel: ClosedRange<Float>
        let decay: Float
        let warmth: Float
    }

    private static let profiles = [
        CrackleProfile(duration: 0.72, surfaceLevel: 0.075, dustProbability: 0.00055, dustLevel: 0.22...0.58, decay: 0.82, warmth: 0.975),
        CrackleProfile(duration: 0.84, surfaceLevel: 0.055, dustProbability: 0.00090, dustLevel: 0.16...0.46, decay: 0.76, warmth: 0.965),
        CrackleProfile(duration: 0.78, surfaceLevel: 0.065, dustProbability: 0.00038, dustLevel: 0.30...0.68, decay: 0.87, warmth: 0.982),
        CrackleProfile(duration: 0.90, surfaceLevel: 0.045, dustProbability: 0.00115, dustLevel: 0.12...0.38, decay: 0.72, warmth: 0.958)
    ]

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()

    init() {
        engine.attach(node)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.38
    }

    func play() async {
        stopEngine()
        var generator = SystemRandomNumberGenerator()
        let profile = Self.profiles.randomElement(using: &generator) ?? Self.profiles[0]
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let frameCount = AVAudioFrameCount(44_100 * profile.duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frameCount

        var warmNoise: Float = 0
        var impulse: Float = 0
        var nextCluster = Int.random(in: 4_000...13_000, using: &generator)
        var clusterTicks = 0
        for index in 0..<Int(frameCount) {
            let envelope = min(Float(index) / 1_000, Float(Int(frameCount) - index) / 2_500, 1)
            let rawNoise = Float.random(in: -1...1, using: &generator)
            warmNoise = warmNoise * profile.warmth + rawNoise * (1 - profile.warmth)

            if index >= nextCluster {
                clusterTicks = Int.random(in: 2...5, using: &generator)
                nextCluster += Int.random(in: 7_000...16_000, using: &generator)
            }
            let clusteredTick = clusterTicks > 0 && Int.random(in: 0..<500, using: &generator) == 0
            let dustTick = Float.random(in: 0...1, using: &generator) < profile.dustProbability
            if clusteredTick || dustTick {
                let strength = Float.random(in: profile.dustLevel, using: &generator)
                impulse += Bool.random(using: &generator) ? strength : -strength
                if clusteredTick { clusterTicks -= 1 }
            }
            impulse *= profile.decay

            let faintRumble = sin(Float(index) * 0.0017) * 0.012
            let sample = warmNoise * profile.surfaceLevel + impulse + faintRumble
            channel[index] = min(max(sample * max(envelope, 0), -0.92), 0.92)
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
                try session.setActive(true)
            }.value
            try engine.start()
            await withTaskCancellationHandler {
                node.play()
                await node.scheduleBuffer(buffer, at: nil, options: [])
            } onCancel: {
                Task { @MainActor [weak self] in self?.stopEngine() }
            }
            stopEngine()
            await deactivateAudioSession()
        } catch {
            stop()
        }
    }

    func stop() {
        stopEngine()
        Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func stopEngine() {
        node.stop()
        engine.stop()
    }

    private func deactivateAudioSession() async {
        await Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }.value
    }
}
