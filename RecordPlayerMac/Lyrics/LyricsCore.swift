import Foundation

struct LyricLine: Equatable, Sendable, Codable {
    let time: TimeInterval
    let text: String
}

enum LyricTimeline {
    /// Index of the last line at or before `elapsed`, or nil before the first line.
    static func index(at elapsed: TimeInterval, in lines: [LyricLine]) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var answer: Int?
        while low <= high {
            let middle = (low + high) / 2
            if lines[middle].time <= elapsed + 0.0001 {
                answer = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return answer
    }
}

enum LRCParser {
    private static let timestampRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let offsetRegex = try? NSRegularExpression(pattern: #"^\[offset:\s*([+-]?\d+)\s*\]$"#, options: [.caseInsensitive])

    /// Reads LRC text (timed lines like `[00:35.66] Look at the stars`) into sorted lines.
    static func parse(_ raw: String) -> [LyricLine] {
        guard let timestampRegex else { return [] }
        var offsetSeconds: TimeInterval = 0
        var collected: [(time: TimeInterval, text: String, order: Int)] = []
        var order = 0

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)

            if let offsetMatch = offsetRegex?.firstMatch(in: line, options: [], range: full) {
                if let value = Double(ns.substring(with: offsetMatch.range(at: 1))) {
                    offsetSeconds = value / 1000
                }
                continue
            }

            let matches = timestampRegex.matches(in: line, options: [], range: full)
            guard !matches.isEmpty else { continue }
            let lastEnd = matches.map(\.range.upperBound).max() ?? 0
            let text = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }

            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
                var fraction = 0.0
                let fractionRange = match.range(at: 3)
                if fractionRange.location != NSNotFound {
                    let digits = ns.substring(with: fractionRange)
                    if let value = Double(digits) {
                        fraction = value / pow(10, Double(digits.count))
                    }
                }
                let time = max(0, minutes * 60 + seconds + fraction + offsetSeconds)
                collected.append((time: time, text: text, order: order))
                order += 1
            }
        }

        collected.sort { $0.time == $1.time ? $0.order < $1.order : $0.time < $1.time }
        return collected.map { LyricLine(time: $0.time, text: $0.text) }
    }
}

enum LyricsTextCleanup {
    private static let noiseWords = #"(?:remaster(?:ed)?(?:\s+\d{4})?|live|acoustic|radio edit|single version|album version|deluxe|mono|stereo|explicit|clean|slowed|reverb|sped[- ]?up|speed[- ]?up|nightcore|remix|edit|version|mix|demo|bonus|instrumental|unplugged|session|official (?:video|audio)|lyric video|feat\.?|ft\.?)"#
    private static let bracketedNoise = try? NSRegularExpression(pattern: #"\s*[\(\[][^\)\]]*"# + noiseWords + #"[^\)\]]*[\)\]]"#, options: [.caseInsensitive])
    private static let trailingNoise = try? NSRegularExpression(pattern: #"\s+[-–—]\s+[^\-–—]*"# + noiseWords + #"[^\-–—]*$"#, options: [.caseInsensitive])

    /// Removes version tags such as "(Remastered 2011)", "(Slowed)", "(feat. X)" or "- Live".
    static func cleanedTitle(_ title: String) -> String {
        let original = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = replacing(bracketedNoise, in: original)
        result = replacing(trailingNoise, in: result)
        result = result.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? original : result
    }

    /// Cache key for one song: cleaned, normalized title and normalized artist.
    static func cacheKey(title: String, artist: String) -> String {
        "\(normalized(cleanedTitle(title)))|\(normalized(artist))"
    }

    /// Lowercase letters and digits only, with single spaces between words.
    static func normalized(_ text: String) -> String {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    private static func replacing(_ regex: NSRegularExpression?, in text: String) -> String {
        guard let regex else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }
}

struct LRCLIBEntry: Decodable, Equatable, Sendable {
    let id: Int?
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
}

struct LyricsMatch: Equatable, Sendable {
    let lines: [LyricLine]
    let plainText: String
    let isSynced: Bool
}

enum LRCLIBMatcher {
    /// Picks the best LRCLIB search result for a song.
    static func bestEntry(for title: String, artist: String, duration: TimeInterval, in entries: [LRCLIBEntry]) -> LRCLIBEntry? {
        let wantedOriginal = LyricsTextCleanup.normalized(title)
        let wantedClean = LyricsTextCleanup.normalized(LyricsTextCleanup.cleanedTitle(title))
        let titleMatches = entries.filter { entry in
            let candidate = LyricsTextCleanup.normalized(entry.trackName ?? "")
            return !candidate.isEmpty && (candidate == wantedOriginal || candidate == wantedClean)
        }
        guard !titleMatches.isEmpty else { return nil }

        let withLength = titleMatches.filter { entry in
            guard duration > 1, let length = entry.duration, length > 1 else { return true }
            return abs(length - duration) <= 4
        }
        let pool = withLength.isEmpty ? titleMatches : withLength
        return pool.max { score($0, duration: duration, artist: artist) < score($1, duration: duration, artist: artist) }
    }

    /// The timed lines, or plain text, or the instrumental marker. Nil when the entry has no lyrics.
    static func resolve(entry: LRCLIBEntry) -> LyricsMatch? {
        let syncedRaw = (entry.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = (entry.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if !syncedRaw.isEmpty {
            let lines = LRCParser.parse(syncedRaw)
            if !lines.isEmpty {
                return LyricsMatch(
                    lines: lines,
                    plainText: plain.isEmpty ? lines.map(\.text).joined(separator: "\n") : plain,
                    isSynced: true
                )
            }
        }
        if !plain.isEmpty {
            return LyricsMatch(lines: [], plainText: plain, isSynced: false)
        }
        if entry.instrumental == true {
            return LyricsMatch(lines: [], plainText: "Instrumental", isSynced: false)
        }
        return nil
    }

    private static func score(_ entry: LRCLIBEntry, duration: TimeInterval, artist: String) -> Double {
        var score = 0.0
        let synced = !(entry.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let plain = !(entry.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if synced { score += 1000 } else if plain { score += 500 }
        if duration > 1, let length = entry.duration { score -= min(abs(length - duration), 30) }

        let wantedArtist = LyricsTextCleanup.normalized(artist)
        let candidateArtist = LyricsTextCleanup.normalized(entry.artistName ?? "")
        if !wantedArtist.isEmpty, !candidateArtist.isEmpty,
           candidateArtist.contains(wantedArtist) || wantedArtist.contains(candidateArtist) {
            score += 200
        }
        return score
    }
}
