import Combine
import XCTest
@testable import Cadence

/// Scriptable lyric responses; a held request can finish after the desktop player switches tracks.
private actor FixtureScoreProvider: RemoteLyricsProvider {
    enum Reply: Sendable {
        case timed(String), plain(String), instrumental, offline
    }
    private(set) var requests: [RecordingQuery] = []
    private var replies: [String: Reply]
    private var held: Set<String>
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

    init(_ replies: [String: Reply] = [:], holding: Set<String> = []) {
        self.replies = replies
        self.held = holding
    }

    func respond(to title: String, with reply: Reply) { replies[title] = reply }

    func release(_ title: String) {
        held.remove(title)
        waiters.removeValue(forKey: title)?.resume()
    }

    func fetch(_ query: RecordingQuery) async throws -> ProviderLyricsResult {
        requests.append(query)
        if held.contains(query.title) {
            await withCheckedContinuation { waiters[query.title] = $0 }
        }
        guard let reply = replies[query.title] else { return ProviderLyricsResult(record: nil) }
        var timed: String?
        var text: String?
        var instrumental = false
        switch reply {
        case .timed(let body): timed = body
        case .plain(let body): text = body
        case .instrumental: instrumental = true
        case .offline: throw URLError(.notConnectedToInternet)
        }
        return ProviderLyricsResult(record: RemoteLyricsRecord(
            trackName: query.title, artistName: query.artist, albumName: query.album,
            duration: query.duration, instrumental: instrumental, hasWordSync: nil,
            lyricsfile: nil, syncedLyrics: timed, plainLyrics: text))
    }
}

private let firstID = "spotify:track:ABCDEFGHIJKLMNOPQRSTUV"
private let secondID = "spotify:track:ZYXWVUTSRQPONMLKJIHGFE"

@MainActor
final class SpotifySyncTests: XCTestCase {
    private let title = "Original signal"
    private let timedScore = """
        [00:01.00]<00:01.00>Ámbar<00:05.00>
        [00:29.00]<00:29.00>Late <00:30.00>signal<00:34.00>
        """

    private struct Session {
        let model: StudioModel
        let events: FixtureSpotifyEvents
        let remote: FixtureScoreProvider
        let directory: URL
    }

    private func session(lookup: Bool = true, replies: [String: FixtureScoreProvider.Reply] = [:],
                         holding: Set<String> = []) throws -> Session {
        let name = "cadence.spotify-sync-tests." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock {
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
            try FileManager.default.removeItem(at: directory)
        }
        var preferences = StudioPreferences()
        preferences.lookup = lookup
        preferences.save(defaults)
        let remote = FixtureScoreProvider(replies, holding: holding)
        let service = LyricsService(provider: remote, storeURL: directory.appending(path: "scores.sqlite"))
        let events = FixtureSpotifyEvents()
        events.state.withLock {
            $0.trackID = firstID
            $0.artwork = nil
        }
        let playback = PlaybackController(defaults: defaults, spotifyProvider: {
            SpotifyDesktopProvider(events: events, runningPID: { 42 })
        })
        let model = StudioModel(defaults: defaults, playbackController: playback, lyricsService: service)
        return Session(model: model, events: events, remote: remote, directory: directory)
    }

    private func wait(_ message: String, file: StaticString = #filePath, line: UInt = #line,
                      until ready: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        repeat {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        XCTFail(message, file: file, line: line)
        throw CancellationError()
    }

    func testSpotifyLookupDrivesProductionFramesThroughPauseAndSeek() async throws {
        let fixture = try session(replies: [title: .timed(timedScore)])
        let model = fixture.model
        try await wait("The bundled demo score should load") { !model.document.words.isEmpty }
        let demo = model.document.words
        model.choose(.spotify)
        try await wait("Spotify should resolve the independent word score") {
            model.playback.isPlaying && model.lyricStatus == "LRCLIB" && model.document.quality == .word
        }
        let query = await fixture.remote.requests.first
        XCTAssertEqual(query?.title, title)
        XCTAssertEqual(query?.artist, "Cadence Studio")
        XCTAssertEqual(query?.album, "Session")
        XCTAssertEqual(query?.duration ?? 0, 126.43, accuracy: 0.001)
        XCTAssertEqual(model.playback.track.spotifyWebURL?.lastPathComponent, "ABCDEFGHIJKLMNOPQRSTUV")
        XCTAssertNil(model.playback.track.url)
        XCTAssertTrue(model.canImportLyrics)
        XCTAssertTrue(model.canLookUpLyrics)
        XCTAssertTrue(model.canPresentVisualization)
        XCTAssertTrue(model.playback.canControlTransport)
        let position = model.playhead()
        try await wait("The display clock should advance between desktop samples") { model.playhead() > position + 0.025 }

        model.playback.toggle()
        try await wait("Pausing should adopt Spotify's exact position") {
            !model.playback.isPlaying && model.playhead() == 30.375
        }
        func activeWord() -> String? {
            model.document.sample(at: model.playhead()).wordIndex.map { model.document.words[$0].text }
        }
        XCTAssertEqual(activeWord(), "signal")
        let probe = try MetalFrameProbe(gpu: XCTUnwrap(StageGPU.shared))
        var options = StudioOptions()
        options.edgeEnabled = false
        options.backgroundOpacity = 0
        func frame() throws -> [UInt8] {
            try probe.frame(RenderScene(document: model.document, style: .fisheyeVisual),
                            options: options, time: model.playhead())
        }
        let paused = try frame()
        XCTAssertGreaterThan(stride(from: 3, to: paused.count, by: 4).filter { paused[$0] > 45 }.count, 15)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(model.playhead(), 30.375)

        // Simulate a seek made in Spotify itself; Cadence receives it only on the next sample.
        fixture.events.state.withLock { $0.position = 2.125 }
        try await wait("An external paused seek should select the earlier cue") { activeWord() == "Ámbar" }
        XCTAssertFalse(try frame() == paused)
        model.playback.seek(to: 30.375)
        try await wait("Seeking back in Cadence should restore the original sample") { model.playhead() == 30.375 }
        XCTAssertTrue(try frame() == paused)
        model.prefs.timingOffset = -700
        XCTAssertEqual(activeWord(), "Late")
        XCTAssertEqual(model.playback.position(), 30.375)
        model.playback.toggle()
        try await wait("Resuming should advance from the same playhead") { model.playback.isPlaying && model.playback.position() > 30.40 }
        model.choose(.demo)
        try await wait("Leaving Spotify should restore the authored demo score") { model.document.words == demo }
    }

    func testLineAndPlainScoresExposeOnlyTheirActualTiming() async throws {
        let fixture = try session(replies: [
            title: .timed("[00:01.00]Low water\n[00:30.00]Red paper"),
            "Afterword": .plain("Quiet arrival\nAnother page")
        ])
        let model = fixture.model
        fixture.events.state.withLock { $0.playing = false }
        model.choose(.spotify)
        try await wait("Line cues should load without inventing words") { model.document.quality == .line }
        let line = model.document.sample(at: model.playhead())
        XCTAssertEqual(line.lineIndex, 1)
        XCTAssertNil(line.wordIndex)
        XCTAssertTrue(model.document.words.isEmpty)
        model.playback.setAllowsEstimatedTiming(true)
        model.refreshLyrics()
        try await wait("Explicit estimation should provide marked word cues") { model.document.quality == .estimated }
        XCTAssertTrue(model.document.words.allSatisfy(\.estimated))
        XCTAssertNotNil(model.document.sample(at: model.playhead()).wordIndex)
        fixture.events.state.withLock { state in state.trackID = secondID; state.title = "Afterword" }
        try await wait("Plain text should be available without borrowed word timing") {
            model.document.lines.first?.text == "Quiet arrival"
        }
        XCTAssertEqual(model.document.quality, .plain)
        XCTAssertNil(model.document.sample(at: model.playhead()).lineIndex)
        XCTAssertFalse(model.playback.allowsEstimatedTiming)
    }

    func testImportedScoreStaysWithItsSpotifyRecordingWithLookupDisabled() async throws {
        let fixture = try session(lookup: false)
        let model = fixture.model
        model.choose(.spotify)
        try await wait("A musical track should be available for an offline import") {
            model.playback.track.id == firstID && model.canImportLyrics && !model.isLoadingLyrics
        }
        let file = fixture.directory.appending(path: "score.elrc")
        try timedScore.write(to: file, atomically: true, encoding: .utf8)
        model.importLyrics(from: file)
        try await wait("The selected file should become the active score") { model.lyricStatus == "Imported score" }
        XCTAssertEqual(model.document.quality, .word)
        try FileManager.default.removeItem(at: file)
        // Same title, artist and album, but a different recording identifier.
        fixture.events.state.withLock { $0.trackID = secondID }
        try await wait("Another recording must not receive the import") {
            model.playback.track.id == secondID && model.document.lines.isEmpty && !model.isLoadingLyrics
        }
        fixture.events.state.withLock { $0.trackID = firstID }
        try await wait("The stored import should return without the original file") {
            model.playback.track.id == firstID && model.lyricStatus == "Imported score"
        }
        XCTAssertEqual(model.document.words.map(\.text), ["Ámbar", "Late", "signal"])
        model.refreshLyrics(remote: true)
        try await wait("A stored import should take precedence over a remote retry") {
            !model.isLoadingLyrics && model.lyricStatus == "Imported score"
        }
        let requests = await fixture.remote.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testOneOffLookupWorksWithAutomaticLookupOffAndReusesResponseForEstimates() async throws {
        let fixture = try session(lookup: false, replies: [title: .timed("[00:01.00]First signal")])
        let model = fixture.model
        model.choose(.spotify)
        try await wait("Track should be ready for manual lookup") {
            model.lyricStatus == "Import a lyric score" && model.canLookUpLyrics
        }
        model.refreshLyrics(remote: true)
        try await wait("One-off lookup should show the matched line") {
            model.document.quality == .line && model.lyricStatus == "LRCLIB"
        }
        XCTAssertFalse(model.prefs.lookup)
        model.playback.setAllowsEstimatedTiming(true)
        model.refreshLyrics()
        try await wait("Estimation should use the already loaded lyrics") { model.document.quality == .estimated }
        fixture.events.state.withLock {
            $0.trackID = secondID
            $0.title = "Quiet return"
        }
        try await wait("New tracks should still wait for an explicit lookup") {
            model.playback.track.id == secondID && model.lyricStatus == "Import a lyric score"
        }
        let requests = await fixture.remote.requests
        XCTAssertEqual(requests.map(\.title), [title])
        XCTAssertTrue(model.document.lines.isEmpty)
    }

    func testLateSpotifyLookupCannotReplaceNextTracksInstrumentalScore() async throws {
        let fixture = try session(replies: [title: .timed(timedScore), "Rest": .instrumental], holding: [title])
        let model = fixture.model
        model.choose(.spotify)
        try await wait("First lookup should be waiting") { await fixture.remote.requests.count == 1 }
        fixture.events.state.withLock { state in state.trackID = secondID; state.title = "Rest" }
        try await wait("Second track should resolve independently") { model.document.quality == .instrumental }
        let wrongDocument = expectation(description: "Late reply replaced the instrumental")
        wrongDocument.isInverted = true
        let monitor = model.$document.sink { if !$0.lines.isEmpty { wrongDocument.fulfill() } }
        defer { monitor.cancel() }
        await fixture.remote.release(title)
        let lateResult = await XCTWaiter.fulfillment(of: [wrongDocument], timeout: 0.18)
        XCTAssertEqual(lateResult, .completed)
        XCTAssertTrue(model.document.lines.isEmpty)
        XCTAssertEqual(model.playback.track.id, secondID)
    }

    func testImportWinsEvenWhenAnEarlierLookupCompletesForTheSameTrack() async throws {
        let fixture = try session(replies: [title: .timed("[00:01.00]Online version")], holding: [title])
        let model = fixture.model
        model.choose(.spotify)
        try await wait("Online request should be in flight") { await fixture.remote.requests.count == 1 }
        let file = fixture.directory.appending(path: "revision.lrc")
        try timedScore.write(to: file, atomically: true, encoding: .utf8)
        model.importLyrics(from: file)
        try await wait("The import should be displayed while the remote request is pending") {
            model.lyricStatus == "Imported score" && model.document.quality == .word
        }
        let overwritten = expectation(description: "A late online response displaced the import")
        overwritten.isInverted = true
        let monitor = model.$document.sink { if $0.quality == .line { overwritten.fulfill() } }
        defer { monitor.cancel() }
        await fixture.remote.release(title)
        let lateResult = await XCTWaiter.fulfillment(of: [overwritten], timeout: 0.18)
        XCTAssertEqual(lateResult, .completed)
        XCTAssertEqual(model.document.words.map(\.text), ["Ámbar", "Late", "signal"])
        XCTAssertEqual(model.lyricStatus, "Imported score")
    }

    func testExplicitRetryAfterNoMatchAndTransportFailure() async throws {
        let fixture = try session()
        let model = fixture.model
        model.choose(.spotify)
        try await wait("An unmatched recording should settle with no score") {
            guard !model.isLoadingLyrics, model.playback.track.id == firstID else { return false }
            return await fixture.remote.requests.count == 1
        }
        XCTAssertTrue(model.document.lines.isEmpty)
        XCTAssertTrue(model.lyricError.isEmpty)
        await fixture.remote.respond(to: title, with: .offline)
        model.refreshLyrics(remote: true)
        try await wait("An explicit retry should bypass the cached miss and report a transport error") {
            !model.isLoadingLyrics && !model.lyricError.isEmpty
        }
        await fixture.remote.respond(to: title, with: .timed(timedScore))
        model.refreshLyrics(remote: true)
        try await wait("A recovered provider should publish the score") { model.document.quality == .word }
        XCTAssertTrue(model.lyricError.isEmpty)
        let requests = await fixture.remote.requests
        XCTAssertEqual(requests.count, 3)
    }

    func testSpotifyEpisodesCannotPickUpSongLyrics() async throws {
        let fixture = try session(replies: [title: .timed(timedScore)])
        fixture.events.state.withLock { $0.trackID = "spotify:episode:ABCDEFGHIJKLMNOPQRSTUV" }
        let model = fixture.model
        model.choose(.spotify)
        try await wait("The transport should report the episode without a lyric score") {
            model.playback.track.id.hasPrefix("spotify:episode:") && model.document.lines.isEmpty && !model.isLoadingLyrics
        }
        XCTAssertFalse(model.canLookUpLyrics)
        XCTAssertFalse(model.canImportLyrics)
        let requests = await fixture.remote.requests
        XCTAssertTrue(requests.isEmpty)
    }
}
