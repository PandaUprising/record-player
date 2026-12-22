import XCTest

final class LyricsTests: XCTestCase {
    // MARK: - LRC parsing

    func testLRCParserReadsCentisecondTimestamps() {
        let lines = LRCParser.parse("[00:12.34] First line\n[00:15.60] Second line")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 12.34, accuracy: 0.001)
        XCTAssertEqual(lines[0].text, "First line")
        XCTAssertEqual(lines[1].time, 15.60, accuracy: 0.001)
    }

    func testLRCParserHandlesMillisecondsAndColonFraction() {
        let lines = LRCParser.parse("[01:02.345] Milli\n[01:03:50] Colon")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 62.345, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 63.5, accuracy: 0.001)
    }

    func testLRCParserExpandsRepeatedStampsAndSkipsMetadata() {
        let raw = """
        [ar:Artist]
        [ti:Title]
        [00:01.00][00:10.00] Chorus
        [00:05.00] Verse
        [00:20.00]
        plain words with no time
        """
        let lines = LRCParser.parse(raw)
        XCTAssertEqual(lines.map(\.text), ["Chorus", "Verse", "Chorus"])
        XCTAssertEqual(lines[0].time, 1, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 5, accuracy: 0.001)
        XCTAssertEqual(lines[2].time, 10, accuracy: 0.001)
    }

    func testLRCParserAppliesOffset() {
        let lines = LRCParser.parse("[offset:500]\n[00:10.00] Shifted")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].time, 10.5, accuracy: 0.001)
    }

    func testLRCParserReturnsNothingForPlainText() {
        XCTAssertTrue(LRCParser.parse("Just some words\nand more words").isEmpty)
        XCTAssertTrue(LRCParser.parse("").isEmpty)
    }

    // MARK: - Timeline

    func testLyricTimelineFindsActiveLine() {
        let lines = [
            LyricLine(time: 1, text: "a"),
            LyricLine(time: 5, text: "b"),
            LyricLine(time: 9, text: "c")
        ]
        XCTAssertNil(LyricTimeline.index(at: 0.5, in: lines))
        XCTAssertEqual(LyricTimeline.index(at: 1, in: lines), 0)
        XCTAssertEqual(LyricTimeline.index(at: 4.9, in: lines), 0)
        XCTAssertEqual(LyricTimeline.index(at: 5, in: lines), 1)
        XCTAssertEqual(LyricTimeline.index(at: 8.99, in: lines), 1)
        XCTAssertEqual(LyricTimeline.index(at: 9, in: lines), 2)
        XCTAssertEqual(LyricTimeline.index(at: 500, in: lines), 2)
        XCTAssertNil(LyricTimeline.index(at: 0, in: []))
    }

    // MARK: - Text cleanup

    func testCleanedTitleRemovesVersionTags() {
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("Afterglow (Remastered 2011)"), "Afterglow")
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("Blue Hours - Live"), "Blue Hours")
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("Half Awake (feat. Someone)"), "Half Awake")
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("Afterglow [Slowed]"), "Afterglow")
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("Afterglow (Sped Up)"), "Afterglow")
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("Afterglow"), "Afterglow")
        XCTAssertEqual(LyricsTextCleanup.cleanedTitle("  Afterglow  "), "Afterglow")
    }

    func testNormalizedFoldsCaseAccentsAndPunctuation() {
        XCTAssertEqual(LyricsTextCleanup.normalized("Café  Déjà-Vu!"), "cafe deja vu")
        XCTAssertEqual(LyricsTextCleanup.normalized("The Night Lines"), "the night lines")
        XCTAssertEqual(LyricsTextCleanup.normalized("  "), "")
    }

    // MARK: - Matching

    private func entry(
        id: Int,
        title: String,
        artist: String = "The Night Lines",
        duration: Double? = 270,
        synced: String? = nil,
        plain: String? = nil,
        instrumental: Bool? = false
    ) -> LRCLIBEntry {
        LRCLIBEntry(
            id: id,
            trackName: title,
            artistName: artist,
            albumName: "Last Light",
            duration: duration,
            instrumental: instrumental,
            plainLyrics: plain,
            syncedLyrics: synced
        )
    }

    func testMatcherPrefersSyncedLyricsOverPlain() {
        let plain = entry(id: 1, title: "Afterglow", duration: 271, plain: "Hello there")
        let synced = entry(id: 2, title: "Afterglow", duration: 270, synced: "[00:01.00] Hello", plain: "Hello there")
        let best = LRCLIBMatcher.bestEntry(for: "Afterglow", artist: "The Night Lines", duration: 271, in: [plain, synced])
        XCTAssertEqual(best?.id, 2)
    }

    func testMatcherMatchesCleanedTitle() {
        let synced = entry(id: 1, title: "Afterglow", duration: 270, synced: "[00:01.00] Hello")
        let best = LRCLIBMatcher.bestEntry(
            for: "Afterglow (Remastered 2011)",
            artist: "The Night Lines",
            duration: 270,
            in: [synced]
        )
        XCTAssertEqual(best?.id, 1)
    }

    func testMatcherChoosesClosestDuration() {
        let close = entry(id: 1, title: "Afterglow", duration: 270.5, synced: "[00:01.00] Hello")
        let far = entry(id: 2, title: "Afterglow", duration: 273, synced: "[00:01.00] Hello")
        let best = LRCLIBMatcher.bestEntry(for: "Afterglow", artist: "The Night Lines", duration: 271, in: [far, close])
        XCTAssertEqual(best?.id, 1)
    }

    func testMatcherFallsBackToPlainLyrics() {
        let plain = entry(id: 1, title: "Afterglow", duration: 271, plain: "Hello there")
        let best = LRCLIBMatcher.bestEntry(for: "Afterglow", artist: "The Night Lines", duration: 271, in: [plain])
        XCTAssertEqual(best?.id, 1)
        let match = best.flatMap(LRCLIBMatcher.resolve(entry:))
        XCTAssertEqual(match?.isSynced, false)
        XCTAssertTrue(match?.lines.isEmpty == true)
        XCTAssertEqual(match?.plainText, "Hello there")
    }

    func testMatcherRejectsDifferentSongs() {
        let other = entry(id: 1, title: "Blue Hours", duration: 270, synced: "[00:01.00] Hello")
        let best = LRCLIBMatcher.bestEntry(for: "Afterglow", artist: "The Night Lines", duration: 270, in: [other])
        XCTAssertNil(best)
    }

    func testResolverParsesSyncedLines() {
        let match = LRCLIBMatcher.resolve(entry: entry(
            id: 1,
            title: "Afterglow",
            synced: "[00:01.00] First\n[00:05.50] Second\n[00:09.00] Third",
            plain: "Plain copy"
        ))
        XCTAssertEqual(match?.isSynced, true)
        XCTAssertEqual(match?.lines.map(\.text), ["First", "Second", "Third"])
        XCTAssertEqual(match?.lines.last?.time ?? 0, 9, accuracy: 0.001)
        XCTAssertEqual(match?.plainText, "Plain copy")
    }

    func testResolverUsesInstrumentalMarker() {
        let match = LRCLIBMatcher.resolve(entry: entry(id: 1, title: "Afterglow", instrumental: true))
        XCTAssertEqual(match?.isSynced, false)
        XCTAssertTrue(match?.lines.isEmpty == true)
        XCTAssertEqual(match?.plainText, "Instrumental")
    }

    func testResolverReturnsNilWhenEntryHasNoLyrics() {
        XCTAssertNil(LRCLIBMatcher.resolve(entry: entry(id: 1, title: "Afterglow")))
    }

    func testCacheKeyNormalizesTitleAndArtist() {
        let first = LyricsTextCleanup.cacheKey(title: "Café (Remastered)", artist: "The Night Lines")
        let second = LyricsTextCleanup.cacheKey(title: "cafe", artist: "the night lines")
        XCTAssertEqual(first, second)
    }
}
