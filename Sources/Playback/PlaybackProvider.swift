import AVFoundation
import Foundation

enum MusicSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case demo = "Demo"
    case local = "Local Audio"
    case spotify = "Spotify Desktop"
    case appleMusic = "Apple Music"
    var id: Self { self }
}

struct PlaybackTrack: Equatable, Sendable {
    let id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var url: URL?
    var artworkURL: URL? = nil

    var spotifyWebURL: URL? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "spotify", ["track", "episode"].contains(parts[1]),
              parts[2].count == 22, parts[2].utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
              }) else { return nil }
        return URL(string: "https://open.spotify.com/")?.appendingPathComponent(String(parts[1])).appendingPathComponent(String(parts[2]))
    }

    static let demo = Self(id: "cadence.after-hours.1", title: "After Hours", artist: "Cadence Studio",
                           album: "Night Transmissions", duration: 40, url: nil)

    static func empty(_ source: MusicSource) -> Self {
        Self(id: source.rawValue + ".empty", title: "No track", artist: source.rawValue,
             album: "", duration: 0, url: nil)
    }
}

struct PlaybackSample: Sendable {
    var track: PlaybackTrack
    var seconds: Double
    var playing: Bool
    var repeating: Bool
    var diagnostic: String
    var hostTime = ProcessInfo.processInfo.systemUptime
}

@MainActor
protocol PlaybackProvider: AnyObject {
    var source: MusicSource { get }
    var acceptsTransport: Bool { get }
    func sample() async throws -> PlaybackSample
    func toggle() async throws
    func seek(to seconds: Double) async throws
    func setRepeat(_ value: Bool) async throws
    func setVolume(_ value: Double, muted: Bool)
    func close()
}

enum PlaybackFailure: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self { case .unavailable(let message): message }
    }
}

@MainActor
final class FilePlaybackProvider: NSObject, PlaybackProvider, AVAudioPlayerDelegate {
    let source: MusicSource
    let acceptsTransport = true
    var track: PlaybackTrack
    let player: AVAudioPlayer
    var onFinish: ((Bool) -> Void)?
    private var reachedEnd = false
    private var repeatTrack: Bool

    init(source: MusicSource, track: PlaybackTrack, url: URL, repeating: Bool) throws {
        guard url.isFileURL else { throw PlaybackFailure.unavailable("Choose a local audio file.") }
        self.source = source
        self.track = track
        self.player = try AVAudioPlayer(contentsOf: url)
        self.repeatTrack = repeating
        super.init()
        player.delegate = self
        player.numberOfLoops = repeating ? -1 : 0
        self.track.duration = player.duration
        guard player.duration > 0, player.prepareToPlay() else {
            throw PlaybackFailure.unavailable("The audio device could not prepare this recording.")
        }
    }

    func play() throws {
        guard player.play() else { throw PlaybackFailure.unavailable("The output device could not start playback.") }
        reachedEnd = false
    }

    func toggle() async throws {
        if player.isPlaying { player.pause() }
        else {
            if reachedEnd || player.currentTime >= player.duration - 0.015 { player.currentTime = 0 }
            try play()
        }
    }

    func sample() async throws -> PlaybackSample {
        PlaybackSample(track: track, seconds: reachedEnd ? player.duration : player.currentTime, playing: player.isPlaying, repeating: repeatTrack,
                       diagnostic: source == .demo ? "Original studio recording · authored word cues" : "Local audio · AVFoundation")
    }

    func seek(to seconds: Double) async throws {
        guard seconds.isFinite else { return }
        reachedEnd = false
        player.currentTime = min(max(0, seconds), player.duration)
    }
    func setVolume(_ value: Double, muted: Bool) { player.volume = muted ? 0 : Float(value) }
    func setRepeat(_ value: Bool) async throws {
        repeatTrack = value
        player.numberOfLoops = value ? -1 : 0
    }
    func close() {
        player.delegate = nil
        onFinish = nil
        player.stop()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.reachedEnd = flag
            self?.onFinish?(flag)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor [weak self] in self?.onFinish?(false) }
    }
}
