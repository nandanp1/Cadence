import AppKit
import AVFoundation
import Combine
import os
import XCTest
@testable import Cadence

@MainActor
final class PlaybackTests: XCTestCase {
    private func eventually(_ message: String, _ predicate: () -> Bool,
                            file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<160 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTFail(message, file: file, line: line)
    }

    func testDemoResourcesAndLocalAnalysis() throws {
        let url = try XCTUnwrap(PlaybackController.demoResource("m4a"))
        XCTAssertNotNil(PlaybackController.demoLyricsURL)
        XCTAssertNotNil(PlaybackController.demoResource("png"))
        let features = try XCTUnwrap(AudioAnalysis.analyze(url))
        XCTAssertGreaterThan(features.frames.count, 600)
        XCTAssertGreaterThan(features.onsets.count, 15)
        XCTAssertTrue(features.frames.contains { $0.bass > 0.01 && $0.mid > 0.01 })
        XCTAssertGreaterThan(features.energy(at: 3), 0)
        XCTAssertGreaterThan(features.pulse(at: features.onsets[2]), 0.99)
        XCTAssertEqual(features.energy(at: .nan), 0)
        XCTAssertEqual(features.energy(at: -5), 0)
        XCTAssertEqual(features.energy(at: 400), Double(features.frames.last!.rms), accuracy: 0.00001)
    }

    func testDemoPauseSeekResumeAndRepeat() async throws {
        let playback = PlaybackController()
        XCTAssertEqual(playback.source, .demo)
        XCTAssertEqual(playback.track.title, "After Hours")
        XCTAssertTrue(playback.isMuted)
        XCTAssertTrue(playback.isPlaying)
        playback.toggle()
        await eventually("Demo should pause") { !playback.isPlaying }
        var publishedSeek = false
        let observation = playback.objectWillChange.sink {
            if abs(playback.position()-22.5) < 0.04 { publishedSeek = true }
        }
        defer { observation.cancel() }
        playback.seek(to: 22.5)
        await eventually("Seek should reach the explicit timestamp") { abs(playback.position() - 22.5) < 0.04 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(playback.position(), 22.5, accuracy: 0.04)
        XCTAssertTrue(publishedSeek)
        playback.setRepeating(false)
        await eventually("Repeat should switch off") { !playback.isRepeating }
        playback.toggle()
        await eventually("Demo should resume") { playback.isPlaying && playback.position() > 22.55 }
        playback.previousTrack()
        await eventually("Single-track previous should rewind") { playback.position() < 1 }
        playback.toggle()
    }

    func testLocalFailureThenRecoveryAndPerTrackSyncPreference() async throws {
        let name = "cadence.playback.tests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let playback = PlaybackController(defaults: store, startDemo: false)
        playback.setVolume(0)
        playback.openLocal(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        await eventually("Invalid file should produce a diagnostic") { playback.diagnostic.contains("could not be found") }
        XCTAssertFalse(playback.isPlaying)
        let url = try XCTUnwrap(PlaybackController.demoResource("m4a"))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try FileManager.default.copyItem(at: url, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        playback.openLocalFiles([url, copy])
        await eventually("Local media should load metadata") { playback.track.url == url && playback.isPlaying }
        XCTAssertEqual(playback.track.artist, "Cadence Studio")
        XCTAssertEqual(playback.track.duration, 40, accuracy: 0.1)
        XCTAssertFalse(playback.allowsEstimatedTiming)
        playback.setAllowsEstimatedTiming(true)
        playback.nextTrack()
        await eventually("Next recording should load") { playback.track.url == copy }
        XCTAssertFalse(playback.allowsEstimatedTiming)
        playback.previousTrack()
        await eventually("Previous recording should restore its preference") { playback.track.url == url && playback.allowsEstimatedTiming }
        playback.toggle()
    }

    func testFinalFileCompletionRemainsAtEndAcrossPolls() async throws {
        let playback = PlaybackController(startDemo: false)
        playback.setVolume(0)
        playback.openLocal(try XCTUnwrap(PlaybackController.demoResource("m4a")))
        await eventually("Local recording should play") { playback.isPlaying }
        playback.seek(to: playback.track.duration - 0.15)
        await eventually("Final recording should reach its end") { !playback.isPlaying && playback.position() > 39.9 }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(playback.position(), playback.track.duration, accuracy: 0.02)
    }

    func testClosedMusicProviderDoesNotLaunchPlayer() async throws {
        let bundleID = "com.apple.Music"
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            throw XCTSkip("Music is already running. This test exercises the closed-player path.")
        }
        let playback = PlaybackController(startDemo: false)
        playback.selectExternal(.appleMusic)
        await eventually("A closed Music app should produce a diagnostic") { playback.diagnostic.contains("Music is closed") }
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty)
        XCTAssertFalse(playback.canControlTransport)
    }

    func testSpotifyReadsRealTransportUnitsAndDoesNotRequestAFile() async throws {
        let events = FixtureSpotifyEvents()
        let provider = SpotifyDesktopProvider(events:events,runningPID:{ 42 })
        let sample = try await provider.sample()
        XCTAssertEqual(sample.track.title, "Original signal")
        XCTAssertEqual(sample.track.artist, "Cadence Studio")
        XCTAssertEqual(sample.track.album, "Session")
        XCTAssertEqual(sample.track.id, "spotify:track:fixture")
        XCTAssertEqual(sample.track.duration, 126.43, accuracy: 0.001)
        XCTAssertNil(sample.track.url)
        XCTAssertEqual(sample.track.artworkURL?.host, "i.scdn.co")
        XCTAssertEqual(sample.seconds, 30.375, accuracy: 0.001)
        XCTAssertTrue(sample.playing)
        XCTAssertTrue(provider.acceptsTransport)
        XCTAssertTrue(provider.acceptsRepeat)
        events.state.withLock { $0.position = 45.75; $0.playing = false }
        let paused = try await provider.sample()
        XCTAssertEqual(paused.seconds, 45.75, accuracy: 0.001)
        XCTAssertFalse(paused.playing)
        XCTAssertEqual(events.state.withLock { $0.metadataReads }, 1)
        XCTAssertEqual(events.state.withLock { $0.authCount }, 1)
        try await provider.toggle()
        try await provider.seek(to: 300)
        try await provider.skip(forward:true)
        try await provider.skip(forward:false)
        try await provider.setRepeat(true)
        XCTAssertEqual(events.state.withLock { $0.commands }, [.toggle,.seek(126.43),.next,.previous,.repeatPlayback(true)])
    }

    func testStudioSpotifySelectionShowsPlayingTrackAndRestoresDemoScore() async throws {
        let name = "cadence.playback.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name) }
        let events = FixtureSpotifyEvents()
        events.state.withLock {
            $0.trackID = "spotify:track:ABCDEFGHIJKLMNOPQRSTUV"
            $0.artwork = nil
        }
        let playback = PlaybackController(defaults:defaults,startDemo:true,spotifyProvider:{
            SpotifyDesktopProvider(events:events,runningPID:{ 42 })
        })
        let model = StudioModel(defaults:defaults,playbackController:playback)
        await eventually("Demo should load its bundled score") { !model.document.words.isEmpty }
        model.choose(.spotify)
        await eventually("Spotify should show the playing track") {
            playback.source == .spotify && playback.track.title == "Original signal" && playback.isPlaying
                && playback.position() >= 30.375 && model.document.lines.isEmpty
        }
        XCTAssertEqual(playback.track.spotifyWebURL?.absoluteString, "https://open.spotify.com/track/ABCDEFGHIJKLMNOPQRSTUV")
        XCTAssertTrue(playback.canControlTransport)
        XCTAssertFalse(model.canPresentVisualization)
        let position = playback.position()
        try await Task.sleep(for:.milliseconds(35))
        XCTAssertGreaterThan(playback.position(), position)
        model.present(immersive:false)
        XCTAssertTrue(model.panels.isEmpty)
        XCTAssertFalse(model.galleryDemoDocument.words.isEmpty)
        model.choose(.demo)
        await eventually("Switching back to the demo should restore the authored score") {
            model.canPresentVisualization && playback.source == .demo && model.document.quality == .word && !model.document.words.isEmpty
        }
        playback.toggle()
    }

    func testSpotifyDeniedOrClosedCannotDispatchCommands() async throws {
        let events = FixtureSpotifyEvents()
        events.state.withLock { $0.authorizationError = -1743 }
        let closed = SpotifyDesktopProvider(events:events,runningPID:{ nil })
        do { _ = try await closed.sample(); XCTFail("Expected closed-player diagnostic") }
        catch { XCTAssertTrue(error.localizedDescription.contains("closed")) }
        XCTAssertEqual(events.state.withLock { $0.authCount }, 0)
        let denied = SpotifyDesktopProvider(events:events,runningPID:{ 42 })
        for _ in 0..<2 {
            do { _ = try await denied.sample(); XCTFail("Expected denied permission") }
            catch { XCTAssertTrue(error.localizedDescription.contains("Automation")) }
        }
        XCTAssertEqual(events.state.withLock { $0.authCount }, 1)
        XCTAssertFalse(denied.acceptsTransport)
        XCTAssertFalse(denied.acceptsRepeat)
        do { try await denied.toggle(); XCTFail("Expected unavailable transport") }
        catch { XCTAssertTrue(events.state.withLock { $0.commands.isEmpty }) }
    }

    func testSpotifyRechecksTrackAndPIDBeforeAnExplicitPause() async throws {
        let events = FixtureSpotifyEvents()
        let currentPID = OSAllocatedUnfairLock(initialState:Int32(42))
        let provider = SpotifyDesktopProvider(events:events,runningPID:{ currentPID.withLock { $0 } })
        let sample = try await provider.sample()
        try await provider.pauseForLocalPlayback(trackID: sample.track.id)
        XCTAssertEqual(events.state.withLock { $0.commands }, [.pause])
        events.state.withLock { $0.playing = false }
        try await provider.pauseForLocalPlayback(trackID: sample.track.id)
        XCTAssertEqual(events.state.withLock { $0.commands }, [.pause])
        events.state.withLock { $0.trackID = "spotify:track:second" }
        do { try await provider.pauseForLocalPlayback(trackID: sample.track.id); XCTFail("A stale track was accepted") }
        catch { XCTAssertEqual(events.state.withLock { $0.commands }, [.pause]) }
        currentPID.withLock { $0 = 43 }
        do { try await provider.skip(forward:true); XCTFail("A stale process was accepted") }
        catch { XCTAssertEqual(events.state.withLock { $0.commands }, [.pause]) }
        provider.close()
        XCTAssertFalse(provider.acceptsTransport)
    }
}

private struct FixtureSpotifyEvents: SpotifyEventTransport {
    struct State {
        var playing = true
        var trackID = "spotify:track:fixture"
        var position = 30.375
        var authCount = 0
        var authorizationError: Int?
        var artwork: String? = "https://i.scdn.co/image/fixture"
        var metadataReads = 0
        var commands: [SpotifyTransportCommand] = []
    }
    let state = OSAllocatedUnfairLock(initialState:State())

    func authorize(pid:pid_t) throws {
        try state.withLock {
            $0.authCount += 1
            if let code = $0.authorizationError { throw NSError(domain:NSOSStatusErrorDomain,code:code) }
        }
    }
    func read(_ property: SpotifyProperty, pid: pid_t) throws -> NSAppleEventDescriptor {
        let snapshot = state.withLock { value in
            if property == .title { value.metadataReads += 1 }
            return value
        }
        switch property {
        case .state: return .init(enumCode:snapshot.playing ? 0x6B505350 : 0x6B505370)
        case .trackID: return .init(string:snapshot.trackID)
        case .title: return .init(string:"Original signal")
        case .artist: return .init(string:"Cadence Studio")
        case .album: return .init(string:"Session")
        case .duration: return .init(int32:126430)
        case .artwork: return snapshot.artwork.map(NSAppleEventDescriptor.init(string:)) ?? .null()
        case .position: return .init(double:snapshot.position)
        case .repeating: return .init(boolean:false)
        case .repeatEnabled: return .init(boolean:true)
        }
    }
    func perform(_ command: SpotifyTransportCommand, pid: pid_t) throws {
        state.withLock { $0.commands.append(command) }
    }
}
