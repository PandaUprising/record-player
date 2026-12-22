import AppKit
import AVFoundation
import Foundation

/// Controls the Spotify desktop app on this Mac through AppleScript.
/// Reads the current track and position, and sends play, pause, skip, seek, shuffle and repeat.
@MainActor
final class SpotifyDesktopController {
    static let bundleID = "com.spotify.client"

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
    }

    /// Current playback from the Spotify app, or nil when the app is closed or stopped.
    func fetchState() throws -> PlaybackSnapshot? {
        let source = """
        tell application "Spotify"
            if it is not running then return {"", 0, "", "", "", 0, 0, false, false, "", ""}
            try
                set st to player state
                if st is stopped then return {"stopped", 0, "", "", "", 0, 0, false, false, "", ""}
                set isPlaying to (st is playing)
                set tName to name of current track
                set tArtist to artist of current track
                set tAlbum to album of current track
                set tPos to player position
                set tDur to duration of current track
                set tShuf to shuffling
                set tRep to repeating
                set tArt to ""
                try
                    set tArt to artwork url of current track
                end try
                set tURL to ""
                try
                    set tURL to (spotify url of current track) as text
                end try
                return {"ok", isPlaying, tName, tArtist, tAlbum, tPos, tDur, tShuf, tRep, tArt, tURL}
            on error
                return {"error", 0, "", "", "", 0, 0, false, false, "", ""}
            end try
        end tell
        """
        let result = try execute(source)
        guard result.numberOfItems >= 11, (result.atIndex(1)?.stringValue ?? "") == "ok" else { return nil }

        let isPlaying = result.atIndex(2)?.booleanValue ?? false
        let name = result.atIndex(3)?.stringValue ?? ""
        let artist = result.atIndex(4)?.stringValue ?? ""
        let album = result.atIndex(5)?.stringValue ?? ""
        let position = result.atIndex(6)?.doubleValue ?? 0
        let durationMilliseconds = result.atIndex(7)?.doubleValue ?? 0
        let shuffling = result.atIndex(8)?.booleanValue ?? false
        let repeating = result.atIndex(9)?.booleanValue ?? false
        let artworkString = result.atIndex(10)?.stringValue ?? ""
        let urlString = result.atIndex(11)?.stringValue ?? ""
        guard !name.isEmpty else { return nil }

        let uri = urlString.isEmpty ? "spotify:track:\(name)|\(artist)" : urlString
        let artworkURL = artworkString.isEmpty ? nil : URL(string: artworkString)
        let track = PlayerTrack(
            id: uri,
            title: name,
            artist: artist.isEmpty ? "Unknown Artist" : artist,
            album: album.isEmpty ? "Unknown Album" : album,
            duration: max(durationMilliseconds / 1000, 0),
            artworkURL: artworkURL,
            artworkIdentifier: artworkURL?.absoluteString,
            palette: MacAppModel.palette(for: uri)
        )
        return PlaybackSnapshot(
            track: track,
            isPlaying: isPlaying,
            elapsedTime: max(position, 0),
            shuffleEnabled: shuffling,
            contextURI: nil,
            contextName: nil,
            repeatMode: repeating ? .context : .off
        )
    }

    func play() throws { try run("play") }
    func pause() throws { try run("pause") }
    func next() throws { try run("next track") }
    func previous() throws { try run("previous track") }

    func seek(to seconds: TimeInterval) throws {
        try run("set player position to \(max(0, Int(seconds)))")
    }

    func setShuffle(_ enabled: Bool) throws {
        try run("set shuffling to \(enabled ? "true" : "false")")
    }

    /// Spotify AppleScript has one repeat switch: off or repeat all. Repeat One uses the Web API.
    func setRepeatContext(_ enabled: Bool) throws {
        try run("set repeating to \(enabled ? "true" : "false")")
    }

    func playTrack(uri: String) throws {
        let safeURI = uri.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\\", with: "")
        _ = try execute("tell application \"Spotify\" to play track \"\(safeURI)\"")
    }

    func openSpotify() -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        Task { try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration) }
        return true
    }

    static func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    private func run(_ command: String) throws {
        _ = try execute("tell application \"Spotify\" to \(command)")
    }

    private func execute(_ source: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else {
            throw MacPlayerError.message("Could not build the Spotify command.")
        }
        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = errorInfo["NSAppleScriptErrorNumber"] as? Int ?? 0
            if code == -1743 { throw MacPlayerError.automationDenied }
            if code == -600 || code == -609 { throw MacPlayerError.spotifyNotRunning }
            let message = errorInfo["NSAppleScriptErrorMessage"] as? String ?? "Spotify did not respond."
            throw MacPlayerError.message(message)
        }
        return result
    }
}

/// A short vinyl crackle that plays on this Mac before a start you trigger.
@MainActor
final class MacCracklePlayer {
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
        stop()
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
            try engine.start()
            node.play()
            node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            try? await Task.sleep(for: .seconds(profile.duration + 0.05))
        } catch {
        }
        stop()
    }

    func stop() {
        node.stop()
        if engine.isRunning { engine.stop() }
    }
}
