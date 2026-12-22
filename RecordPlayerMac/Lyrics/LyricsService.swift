import Foundation
import Observation

enum LyricsStatus: Equatable, Sendable {
    case idle, loading, found, notFound, failed
}

@Observable
@MainActor
final class LyricsService {
    private(set) var status: LyricsStatus = .idle
    private(set) var lines: [LyricLine] = []
    private(set) var isSynced = false
    private(set) var plainText = ""
    private(set) var loadedTrackID: String?
    private(set) var lastError: String?

    @ObservationIgnored private var cache: [String: CachedLyrics] = [:]
    @ObservationIgnored private var cacheLoaded = false
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var requestID = 0
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let cacheURL: URL?

    private struct CachedLyrics: Codable {
        let lines: [LyricLine]
        let plainText: String
        let isSynced: Bool
        let savedAt: Date
    }

    init(session: URLSession = .shared) {
        self.session = session
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let directory = base?.appendingPathComponent("Record Player", isDirectory: true)
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        cacheURL = directory?.appendingPathComponent("lyrics-cache.json")
    }

    static func cacheKey(title: String, artist: String) -> String {
        LyricsTextCleanup.cacheKey(title: title, artist: artist)
    }

    func currentLineIndex(at elapsed: TimeInterval) -> Int? {
        guard isSynced else { return nil }
        return LyricTimeline.index(at: elapsed, in: lines)
    }

    /// Clears the panel without a lookup. Used in demo mode.
    func clear() {
        loadTask?.cancel()
        requestID &+= 1
        status = .idle
        lines = []
        plainText = ""
        isSynced = false
        loadedTrackID = nil
        lastError = nil
    }

    /// Looks up lyrics for a new song. Cached songs show at once. Older lookups are cancelled.
    func load(trackID: String, title: String, artist: String, album: String, duration: TimeInterval) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            clear()
            return
        }

        loadCacheIfNeeded()
        requestID &+= 1
        let currentRequest = requestID
        loadTask?.cancel()
        loadedTrackID = trackID
        let key = Self.cacheKey(title: cleanTitle, artist: cleanArtist)

        if let cached = cache[key] {
            apply(cached)
            status = .found
            return
        }

        status = .loading
        lines = []
        plainText = ""
        isSynced = false
        lastError = nil

        let session = self.session
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let match = try await Self.fetch(title: cleanTitle, artist: cleanArtist, duration: duration, session: session)
                guard !Task.isCancelled, requestID == currentRequest else { return }
                if let match {
                    let cached = CachedLyrics(lines: match.lines, plainText: match.plainText, isSynced: match.isSynced, savedAt: .now)
                    apply(cached)
                    status = .found
                    cache[key] = cached
                    saveCache()
                } else {
                    status = .notFound
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, requestID == currentRequest else { return }
                lastError = error.localizedDescription
                status = .failed
            }
        }
    }

    /// Searches LRCLIB. Returns nil when no matching song has lyrics. Throws on network errors.
    static func fetch(title: String, artist: String, duration: TimeInterval, session: URLSession) async throws -> LyricsMatch? {
        let cleaned = LyricsTextCleanup.cleanedTitle(title)
        var entries = try await search(trackName: cleaned, artistName: artist, session: session)
        if entries.isEmpty, LyricsTextCleanup.normalized(cleaned) != LyricsTextCleanup.normalized(title) {
            entries = try await search(trackName: title, artistName: artist, session: session)
        }
        guard let entry = LRCLIBMatcher.bestEntry(for: title, artist: artist, duration: duration, in: entries) else { return nil }
        return LRCLIBMatcher.resolve(entry: entry)
    }

    private static func search(trackName: String, artistName: String, session: URLSession) async throws -> [LRCLIBEntry] {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        var items = [URLQueryItem(name: "track_name", value: trackName)]
        if !artistName.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artistName)) }
        components.queryItems = items
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("RecordPlayerMac/1.0 (personal Spotify remote)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return [] }
        guard 200..<300 ~= http.statusCode else { throw URLError(.badServerResponse) }
        return (try? JSONDecoder().decode([LRCLIBEntry].self, from: data)) ?? []
    }

    private func apply(_ cached: CachedLyrics) {
        lines = cached.lines
        plainText = cached.plainText
        isSynced = cached.isSynced
    }

    private func loadCacheIfNeeded() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL) else { return }
        cache = (try? JSONDecoder().decode([String: CachedLyrics].self, from: data)) ?? [:]
    }

    private func saveCache() {
        guard let cacheURL else { return }
        if cache.count > 150 {
            let newest = cache.sorted { $0.value.savedAt > $1.value.savedAt }.prefix(120)
            cache = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
