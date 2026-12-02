import AppKit
import AVFoundation
import Combine
import CryptoKit
import Foundation
import os

@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var source: MusicSource = .demo
    @Published private(set) var track: PlaybackTrack = .demo
    @Published private(set) var isPlaying = false
    @Published private(set) var diagnostic = ""
    @Published private(set) var analysis: AudioAnalysis?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var isMuted = true
    @Published private(set) var volume = 0.78
    @Published private(set) var isRepeating = true
    @Published private(set) var allowsEstimatedTiming = false
    var canControlTransport: Bool { provider?.acceptsTransport == true }
    var canRepeat: Bool { (provider as? SpotifyDesktopProvider)?.acceptsRepeat ?? canControlTransport }
    var supportsVolume: Bool { source == .local || source == .demo }
    var lastDriftMS: Double { clock.lastDrift * 1000 }

    private lazy var artworkSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 8
        return URLSession(configuration:config)
    }()
    private var provider: (any PlaybackProvider)?
    private var clock = PlaybackClock()
    private var poll: Task<Void, Never>?
    private var mediaLoad: Task<Void, Never>?
    private var featureLoad: Task<Void, Never>?
    private var command: Task<Void, Never>?
    private var revision: UInt = 0
    private var queue: [URL] = []
    private var queueIndex = 0
    private let defaults: UserDefaults
    private let spotifyProvider: @MainActor () -> SpotifyDesktopProvider
    private let log = Logger(subsystem:"studio.cadence.mac", category:"Playback")

    static func demoResource(_ ext: String) -> URL? {
        Bundle.main.url(forResource: "after-hours", withExtension: ext)
        ?? Bundle.main.url(forResource: "after-hours", withExtension: ext, subdirectory: "Demo")
        ?? Bundle.main.url(forResource: "after-hours", withExtension: ext, subdirectory: "Resources/Demo")
    }
    static var demoLyricsURL: URL? { demoResource("ttml") }

    init(defaults: UserDefaults = .standard, startDemo: Bool = true,
         spotifyProvider: @escaping @MainActor () -> SpotifyDesktopProvider = { SpotifyDesktopProvider() }) {
        self.spotifyProvider = spotifyProvider
        self.defaults = defaults
        if startDemo { selectDemo() }
    }

    private func reset(to newSource: MusicSource) {
        revision &+= 1
        poll?.cancel()
        mediaLoad?.cancel()
        featureLoad?.cancel()
        command?.cancel()
        provider?.close()
        provider = nil
        clock = PlaybackClock()
        analysis = nil
        artwork = nil
        isPlaying = false
        allowsEstimatedTiming = false
        source = newSource
        track = .empty(newSource)
    }

    func selectDemo() {
        if source == .spotify { isMuted = true }
        reset(to: .demo)
        queue = []
        isRepeating = true
        guard let url = Self.demoResource("m4a") else {
            diagnostic = "The bundled demo recording could not be found."
            return
        }
        artwork = Self.demoResource("png").flatMap(NSImage.init(contentsOf:))
        do {
            let adapter = try FilePlaybackProvider(source: .demo, track: .demo, url: url, repeating: true)
            try activateFile(adapter)
            analyze(url)
        } catch {
            // Retain the authored transport when Core Audio has no playable output device.
            let adapter = SilentDemoProvider(reason: error.localizedDescription)
            provider = adapter
            accept(adapter.now(), seek: true)
            beginPolling()
        }
    }

    func openLocal(_ url: URL) { openLocalFiles([url]) }

    func openLocalFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if source != .local { isMuted = false; isRepeating = false }
        queue = urls
        queueIndex = 0
        openQueueItem()
    }

    private func openQueueItem() {
        guard queue.indices.contains(queueIndex) else { return }
        let url = queue[queueIndex].standardizedFileURL
        reset(to: .local)
        diagnostic = "Opening local recording…"
        let expected = revision
        mediaLoad = Task { [weak self] in
            do {
                guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else {
                    throw PlaybackFailure.unavailable("The selected local file could not be found.")
                }
                let asset = AVURLAsset(url: url)
                let (protected, playable) = try await asset.load(.hasProtectedContent, .isPlayable)
                guard !protected, playable else { throw PlaybackFailure.unavailable("AVFoundation cannot play this local recording. Protected recordings are unavailable.") }
                let info = await Self.metadata(asset)
                guard let self, !Task.isCancelled, revision == expected else { return }
                let description = PlaybackTrack(id: "file." + url.absoluteString,
                                                title: info.title ?? url.deletingPathExtension().lastPathComponent,
                                                artist: info.artist ?? "", album: info.album ?? "", duration: 0, url: url)
                let file = try FilePlaybackProvider(source: .local, track: description, url: url, repeating: isRepeating)
                artwork = info.art.flatMap(NSImage.init(data:))
                try activateFile(file)
                analyze(url)
            } catch {
                guard let self, revision == expected else { return }
                diagnostic = error.localizedDescription
            }
        }
    }

    private static func metadata(_ asset: AVURLAsset) async -> (title: String?, artist: String?, album: String?, art: Data?) {
        var title: String?, artist: String?, album: String?, art: Data?
        let entries = (try? await asset.load(.commonMetadata)) ?? []
        for item in entries {
            switch item.commonKey {
            case .commonKeyTitle: title = try? await item.load(.stringValue)
            case .commonKeyArtist: artist = try? await item.load(.stringValue)
            case .commonKeyAlbumName: album = try? await item.load(.stringValue)
            case .commonKeyArtwork: art = try? await item.load(.dataValue)
            default: break
            }
        }
        return (title, artist, album, art)
    }

    private func activateFile(_ file: FilePlaybackProvider) throws {
        file.setVolume(volume, muted: isMuted)
        try file.play()
        provider = file
        file.onFinish = { [weak self, weak file] success in
            guard let self, let file, provider === file else { return }
            if !success {
                file.player.pause()
                accept(PlaybackSample(track: file.track, seconds: position(), playing: false, repeating: isRepeating,
                                      diagnostic: "Core Audio could not decode the recording."), seek: true)
                poll?.cancel()
            } else if source == .local && queueIndex + 1 < queue.count {
                queueIndex += 1
                openQueueItem()
            } else {
                accept(PlaybackSample(track: file.track, seconds: file.track.duration, playing: false,
                                      repeating: isRepeating, diagnostic: diagnostic), seek: true)
            }
        }
        accept(PlaybackSample(track: file.track, seconds: file.player.currentTime, playing: true, repeating: isRepeating,
                              diagnostic: source == .demo ? "Original studio recording · authored word cues" : "Local audio · AVFoundation"), seek: true)
        beginPolling()
    }

    func selectExternal(_ newSource: MusicSource) {
        guard newSource == .spotify || newSource == .appleMusic else { return }
        reset(to: newSource)
        queue = []
        isRepeating = false
        diagnostic = "Checking \(newSource.rawValue)…"
        provider = newSource == .spotify ? spotifyProvider() : MusicDesktopProvider()
        beginPolling()
    }

    private func beginPolling() {
        poll?.cancel()
        let expected = revision
        let interval: Duration = switch source {
        case .appleMusic: .milliseconds(550)
        case .spotify: .milliseconds(700)
        case .demo, .local: .milliseconds(220)
        }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                if let self, revision == expected, let adapter = provider {
                    do {
                        let sample = try await adapter.sample()
                        guard revision == expected, !Task.isCancelled else { return }
                        accept(sample)
                    } catch {
                        guard revision == expected, !Task.isCancelled else { return }
                        let empty = PlaybackSample(track: .empty(source), seconds: 0, playing: false,
                                                   repeating: false, diagnostic: error.localizedDescription)
                        accept(empty)
                    }
                } else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func accept(_ sample: PlaybackSample, seek: Bool = false) {
        let changedTrack = track.id != sample.track.id
        let changedCover = changedTrack || track.artworkURL != sample.track.artworkURL
        let stoppedSeek = !sample.playing && !changedTrack && abs(clock.position(at: sample.hostTime) - sample.seconds) > 0.002
        // A poll and a user transport command can finish out of order.
        guard clock.update(trackID: sample.track.id, position: sample.seconds, duration: sample.track.duration,
                           playing: sample.playing, seek: seek, at: sample.hostTime) else { return }
        if track != sample.track { track = sample.track }
        if isPlaying != sample.playing { isPlaying = sample.playing }
        if isRepeating != sample.repeating { isRepeating = sample.repeating }
        if diagnostic != sample.diagnostic {
            diagnostic = sample.diagnostic
            if source == .spotify { log.notice("Spotify connection: \(sample.diagnostic, privacy:.public)") }
        }
        // A stationary MTKView runs on demand, including after a seek in the Music app.
        if seek || stoppedSeek { objectWillChange.send() }
        if source == .spotify && changedCover {
            loadSpotifyArt(sample.track)
        }
        if changedTrack {
            allowsEstimatedTiming = defaults.bool(forKey: estimatePreference)
            if source == .appleMusic {
                artwork = nil
                mediaLoad?.cancel()
                if let file = track.url {
                    let expected = track.id
                    mediaLoad = Task { [weak self] in
                        let info = await Self.metadata(AVURLAsset(url: file))
                        guard let self, track.id == expected, !Task.isCancelled else { return }
                        artwork = info.art.flatMap(NSImage.init(data:))
                    }
                }
            }
        }
    }

    private func loadSpotifyArt(_ item: PlaybackTrack) {
        mediaLoad?.cancel()
        artwork = nil
        guard let url = item.artworkURL, url.scheme == "https",
              let host = url.host?.lowercased(), host == "i.scdn.co" || host.hasSuffix(".spotifycdn.com") else { return }
        let request = URLRequest(url:url, cachePolicy:.reloadIgnoringLocalCacheData, timeoutInterval:6)
        mediaLoad = Task { [weak self, artworkSession] in
            guard let (bytes,response) = try? await artworkSession.data(for:request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  response.mimeType?.hasPrefix("image/") == true, bytes.count <= 8_388_608,
                  let self, !Task.isCancelled, source == .spotify, track.id == item.id, track.artworkURL == url else { return }
            artwork = NSImage(data:bytes)
        }
    }

    /// Called after the open panel explicitly offers to pause Spotify and play the selected file.
    func handoffToLocal(_ urls: [URL], from trackID: String) async throws {
        guard let url = urls.first, let spotify = provider as? SpotifyDesktopProvider else { return }
        let expected = revision
        let asset = AVURLAsset(url:url)
        let (playable, protected) = try await asset.load(.isPlayable,.hasProtectedContent)
        guard playable && !protected else { throw PlaybackFailure.unavailable("The selected file cannot be played by Cadence.") }
        guard revision == expected, source == .spotify, track.id == trackID else {
            throw PlaybackFailure.unavailable("The Spotify track changed. Select the recording again to switch playback.")
        }
        try await spotify.pauseForLocalPlayback(trackID:trackID)
        guard revision == expected else { return }
        openLocalFiles(urls)
    }

    private func analyze(_ url: URL) {
        featureLoad?.cancel()
        let expected = revision
        featureLoad = Task { [weak self] in
            let work = Task.detached(priority: .utility) { try AudioAnalysis.analyze(url) }
            let result = await withTaskCancellationHandler {
                try? await work.value
            } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, revision == expected else { return }
            analysis = result
        }
    }

    func position() -> Double { clock.position() }
    func skip(by seconds: Double) { seek(to: position() + seconds) }
    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let target = min(max(0, seconds), track.duration)
        dispatch(seek: true) { try await $0.seek(to: target) }
    }
    func toggle() { dispatch(seek: true) { try await $0.toggle() } }

    private func dispatch(seek: Bool = false, _ action: @escaping @MainActor (any PlaybackProvider) async throws -> Void) {
        guard let adapter = provider, adapter.acceptsTransport else { return }
        let expected = revision
        let previous = command
        command = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, self?.revision == expected else { return }
            do {
                try await action(adapter)
                let sample = try await adapter.sample()
                guard self?.revision == expected, !Task.isCancelled else { return }
                self?.accept(sample, seek: seek)
            } catch {
                if self?.revision == expected { self?.diagnostic = error.localizedDescription }
            }
        }
    }

    func setMuted(_ value: Bool) {
        guard supportsVolume else { return }
        isMuted = value
        provider?.setVolume(volume, muted: value)
    }

    func setVolume(_ value: Double) {
        guard supportsVolume, value.isFinite else { return }
        volume = min(1, max(0, value))
        isMuted = volume == 0
        provider?.setVolume(volume, muted: isMuted)
    }

    func setRepeating(_ value: Bool) { guard canRepeat else { return }; dispatch { try await $0.setRepeat(value) } }

    private var estimatePreference: String {
        let digest = SHA256.hash(data: Data(track.id.utf8))
        return "cadence.estimatedTiming." + digest.map { String(format: "%02x", $0) }.joined()
    }

    func setAllowsEstimatedTiming(_ value: Bool) {
        guard track.duration > 0 else { return }
        defaults.set(value, forKey: estimatePreference)
        allowsEstimatedTiming = value
    }

    func nextTrack() { changeTrack(forward: true) }
    func previousTrack() { changeTrack(forward: false) }

    private func changeTrack(forward: Bool) {
        if source == .spotify {
            dispatch(seek: true) { try await ($0 as? SpotifyDesktopProvider)?.skip(forward: forward) }
        } else if source == .appleMusic {
            dispatch(seek: true) { try await ($0 as? MusicDesktopProvider)?.skip(forward: forward) }
        } else if source == .local, queue.count > 1 {
            if !forward && position() > 3 { seek(to: 0); return }
            queueIndex = (queueIndex + (forward ? 1 : -1) + queue.count) % queue.count
            openQueueItem()
        } else if canControlTransport { seek(to: 0) }
    }
}

@MainActor
private final class SilentDemoProvider: PlaybackProvider {
    let source = MusicSource.demo
    let acceptsTransport = true
    let reason: String
    private var anchor = ProcessInfo.processInfo.systemUptime
    private var start: Double = 0
    private var playing = true
    private var looping = true
    init(reason: String) { self.reason = reason }

    func now() -> PlaybackSample {
        let time = ProcessInfo.processInfo.systemUptime
        let duration = PlaybackTrack.demo.duration
        let elapsed = start + (playing ? time - anchor : 0)
        if !looping && elapsed >= duration { playing = false; start = duration }
        let value = looping ? elapsed.truncatingRemainder(dividingBy: duration) : min(elapsed, duration)
        return PlaybackSample(track: .demo, seconds: value, playing: playing, repeating: looping,
                              diagnostic: "Silent demo timeline · audio output unavailable (\(reason))", hostTime: time)
    }
    func sample() async throws -> PlaybackSample { now() }
    func toggle() async throws {
        let state = now()
        start = !playing && state.seconds >= state.track.duration ? 0 : state.seconds
        anchor = state.hostTime
        playing.toggle()
    }
    func seek(to seconds: Double) async throws { start = seconds; anchor = ProcessInfo.processInfo.systemUptime }
    func setVolume(_ value: Double, muted: Bool) {}
    func setRepeat(_ value: Bool) async throws { let state = now(); start = state.seconds; anchor = state.hostTime; looping = value }
    func close() { playing = false }
}
