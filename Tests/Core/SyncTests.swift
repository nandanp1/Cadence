import XCTest
@testable import Cadence

final class SyncTests: XCTestCase {
    func testClockInterpolatesAndStopsAtDuration() {
        var clock = PlaybackClock()
        clock.update(trackID: "one", position: 8, duration: 10, playing: true, at: 100)
        XCTAssertEqual(clock.position(at: 100.125), 8.125, accuracy: 0.00001)
        XCTAssertEqual(clock.position(at: 110), 10)
    }

    func testSeekRepeatPauseResumeAndTrackChange() {
        var clock = PlaybackClock()
        clock.update(trackID: "one", position: 0, duration: 10, playing: true, at: 0)
        clock.update(trackID: "one", position: 1.125, duration: 10, playing: false, at: 1.125)
        XCTAssertEqual(clock.position(at: 80), 1.125)
        clock.update(trackID: "one", position: 1.125, duration: 10, playing: true, at: 80)
        XCTAssertEqual(clock.position(at: 81), 2.125)
        clock.update(trackID: "one", position: 8, duration: 10, playing: true, seek: true, at: 82)
        XCTAssertEqual(clock.position(at: 82), 8)
        clock.update(trackID: "one", position: 0.125, duration: 10, playing: true, at: 84.125)
        XCTAssertEqual(clock.position(at: 84.125), 0.125)
        clock.update(trackID: "two", position: 0, duration: 600, playing: true, at: 84.5)
        XCTAssertFalse(clock.update(trackID: "one", position: 10, duration: 10, playing: false, at: 84.4))
        XCTAssertEqual(clock.trackID, "two")
        XCTAssertEqual(clock.position(at: 85), 0.5)
        XCTAssertEqual(clock.lastDrift, 0)
    }

    func testDriftSlewsWithoutJumpAndRejectsStaleUpdates() {
        for drift in [-0.16, 0.16] {
            var clock = PlaybackClock()
            clock.update(trackID: "one", position: 0, duration: 200, playing: true, at: 100)
            let before = clock.position(at: 103)
            clock.update(trackID: "one", position: 3 + drift, duration: 200, playing: true, at: 103)
            XCTAssertEqual(clock.position(at: 103), before)
            XCTAssertEqual(clock.lastDrift, drift, accuracy: 0.000001)
            XCTAssertGreaterThan(clock.position(at: 103.1), before)
            XCTAssertEqual(clock.position(at: 104), 4 + drift, accuracy: 0.000001)
            clock.update(trackID: "one", position: 80, duration: 200, playing: false, at: 101)
            XCTAssertTrue(clock.playing)
        }
    }

    func testManualOffsetClampsAndDoesNotChangeClock() {
        var clock = PlaybackClock()
        clock.update(trackID: "offset", position: 1.5, duration: 5, playing: false, at: 0)
        XCTAssertEqual(clock.position(at: 9, offsetMS: 700), 2.2)
        XCTAssertEqual(clock.position(at: 9, offsetMS: -6000), 0.5)
        XCTAssertEqual(clock.position(at: 9, offsetMS: 9000), 2.5)
        XCTAssertEqual(clock.position(at: 9), 1.5)
    }

    func testEnhancedLRCUnicodeBoundariesAndInstrumentalRest() throws {
        let file = "[00:02.00]<00:02.00>naïve <00:02.18>星🌙<00:05.50>\n[00:08.00]<00:08.00>return<00:09.00>"
        let document = try LyricsParser.parse(file, format: "lrc", duration: 11)
        XCTAssertEqual(document.quality, .word)
        XCTAssertEqual(document.words.map(\.text), ["naïve", "星🌙", "return"])
        XCTAssertNil(document.sample(at: 1.99).wordIndex)
        XCTAssertEqual(document.sample(at: 2.1799).wordIndex, 0)
        XCTAssertEqual(document.sample(at: 2.18).wordIndex, 1)
        XCTAssertEqual(document.sample(at: 4.01), document.sample(at: 4.01))
        XCTAssertNil(document.sample(at: 5.5).lineIndex)
        XCTAssertNil(document.sample(at: 7).wordIndex)
        XCTAssertEqual(document.sample(at: 8).wordIndex, 2)
        XCTAssertNil(document.sample(at: 10).wordIndex)
    }

    func testLineOnlyRepeatedTimestampsOffsetAndBlankCue() throws {
        let document = try LyricsParser.parse("[offset:125]\n[00:02.00][00:12.00]spring orbit\n[00:04.00]", format: "lrc", duration: 15, estimate: false)
        XCTAssertEqual(document.quality, .line)
        XCTAssertEqual(document.lines.map(\.start), [1.875, 11.875])
        XCTAssertEqual(document.lines[0].end, 3.875)
        XCTAssertNil(document.sample(at: 4).lineIndex)
        XCTAssertNil(document.sample(at: 12).wordIndex)
        XCTAssertEqual(document.sample(at: 12).lineIndex, 1)
    }

    func testEstimatedSyllableWeightsPreserveLineDuration() throws {
        let document = try LyricsParser.parse("[00:01.00]a reverberation\n[00:04.00]Ö", format: "lrc", duration: 5)
        XCTAssertEqual(document.quality, .estimated)
        XCTAssertTrue(document.words.allSatisfy(\.estimated))
        XCTAssertEqual(document.words[1].end, 4)
        XCTAssertGreaterThan(document.words[1].end - document.words[1].start, document.words[0].end - document.words[0].start)
        XCTAssertEqual(document.sample(at: 4).wordIndex, 2)
    }

    func testTTMLParentRelativeTimesFramesTicksAndWordGaps() throws {
        let source = """
        <tt xmlns:ttp="http://www.w3.org/ns/ttml#parameter" ttp:frameRate="25" ttp:tickRate="100">
        <body><div begin="2s"><p begin="1s" end="4s">
        <span begin="10f" dur="10f">Un</span> <span begin="100t" dur="1.5s">destello</span>
        </p></div></body></tt>
        """
        let document = try LyricsParser.parse(source, format: "ttml", duration: 20)
        XCTAssertEqual(document.words.map(\.start), [3.4, 4])
        XCTAssertEqual(document.words.map(\.end), [3.8, 5.5])
        XCTAssertEqual(document.sample(at: 3.9).lineIndex, 0)
        XCTAssertNil(document.sample(at: 3.9).wordIndex)
        XCTAssertEqual(document.lines[0].text, "Un destello")
    }

    func testAppleMediaTimeAbsoluteAndPartialTiming() throws {
        let source = """
        <tt xmlns:itunes="http://itunes.apple.com/lyric-ttml-extensions"><body><div>
        <p begin="0:04.00" end="0:07.00"><span begin="0:04.10" end="0:06.90">Echo</span></p>
        <p begin="0:08.00" end="0:10.00">quiet now</p></div></body></tt>
        """
        let document = try LyricsParser.parse(source, format: "ttml", duration: 20)
        XCTAssertEqual(document.quality, .mixed)
        XCTAssertEqual(document.words[0].start, 4.1)
        XCTAssertFalse(document.words[0].estimated)
        XCTAssertTrue(document.words[1].estimated)
    }

    func testLyricsfileWordAndSegmentOverlap() throws {
        let source = """
        version: '1.0'
        metadata: {title: "Paper moon", artist: 'Cadence'}
        lines:
          - text: "今夜"
            start_ms: 1000
            end_ms: 6000
            words: [{text: '今', start_ms: 1500, end_ms: 5500}, {text: '夜', start_ms: 2000, end_ms: 2500}]
          - {text: "echo", start_ms: 3000, end_ms: 4000, words: [{text: echo, start_ms: 3000, end_ms: 4000}]}
        """
        let doc = try LyricsParser.parse(source, format: "lyricsfile.yaml", duration: 20)
        XCTAssertEqual(doc.quality, .word)
        XCTAssertEqual(doc.sample(at: 2.1).wordIndex, 1)
        XCTAssertEqual(doc.sample(at: 2.6).wordIndex, 0)
        XCTAssertEqual(doc.sample(at: 3.5).wordIndex, 2)
        XCTAssertEqual(doc.sample(at: 4.5).wordIndex, 0)
        XCTAssertNil(doc.sample(at: 5.7).wordIndex)
        XCTAssertEqual(doc.sample(at: 5.7).lineIndex, 0)
    }

    func testPlainBlockScalarAndOptionalEstimation() throws {
        let source = """
        version: '1.0'
        metadata: {title: 'Paper moon', artist: 'Cadence'}
        plain: |
          Drift
          beyond the pale
        """
        let doc = try LyricsParser.parse(source, format: "yaml", duration: 20, estimate: false)
        XCTAssertEqual(doc.quality, .plain)
        XCTAssertNil(doc.sample(at: 1).lineIndex)
        XCTAssertEqual(doc.lines.map(\.text), ["Drift", "beyond the pale"])
        let estimated = try LyricsParser.parse(source, format: "yaml", duration: 20)
        XCTAssertEqual(estimated.quality, .estimated)
        XCTAssertEqual(estimated.words.last?.end, 20)
    }

    func testSegmentedAndPartiallyTimedLinesReportTheirActualCoverage() throws {
        let grouped = try LyricsParser.parse("[00:01.00]<00:01.00>two words <00:02.00>together", format: "lrc", duration: 3)
        XCTAssertEqual(grouped.quality, .segment)
        XCTAssertEqual(grouped.words.count, 2)
        let partial = try LyricsParser.parse(#"<tt><body><p><span begin="1s" end="2s">First</span> second</p></body></tt>"#, format: "ttml", duration: 3)
        XCTAssertEqual(partial.quality, .mixed)
        XCTAssertEqual(partial.words.count, 1)
    }

    func testInstrumentalAndMalformedImports() throws {
        let doc = try LyricsParser.parse("version: '1.0'\nmetadata: {title: Art, artist: One, instrumental: true}", format: "yaml", duration: 10)
        XCTAssertEqual(doc.quality, .instrumental)
        XCTAssertTrue(doc.lines.isEmpty)
        XCTAssertThrowsError(try LyricsParser.parse("version: '2.0'\nmetadata: {title: Art, artist: One}", format: "yaml", duration: 10))
        XCTAssertThrowsError(try LyricsParser.parse("untimed text", format: "lrc", duration: 10))
        XCTAssertThrowsError(try LyricsParser.parse("<tt><body></tt>", format: "ttml", duration: 10))
        XCTAssertThrowsError(try LyricsParser.parse("", format: "txt", duration: 10))
    }

    func testShortRapidAndLongSustainedWordsRemainSeekable() throws {
        let run = (0..<500).map { (index: Int) -> String in
            let stamp = String(format: "00:%02d.%03d", index / 50, (index % 50) * 20)
            return "[\(stamp)]<\(stamp)>i"
        }.joined(separator: "\n")
        let doc = try LyricsParser.parse(run + "\n[00:10.00]<00:10.00>supercalifragilisticexpialidocious<00:35.00>", format: "lrc", duration: 40)
        for index in (0..<500).reversed() { XCTAssertEqual(doc.sample(at: Double(index) / 50 + 0.001).wordIndex, index) }
        XCTAssertEqual(doc.sample(at: 22.5).wordProgress, 0.5, accuracy: 0.000001)
    }
}
