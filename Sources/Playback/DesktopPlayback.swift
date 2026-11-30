import AppKit
import AVFoundation
import CoreServices
import Foundation

private func fourCC(_ value: StaticString) -> UInt32 {
    value.withUTF8Buffer { $0.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }
}

private func playerEvent(_ suite: StaticString, _ name: StaticString, pid: pid_t,
                   direct: NSAppleEventDescriptor? = nil,
                   data: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor(eventClass: fourCC(suite), eventID: fourCC(name),
                                        targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                        returnID: -1, transactionID: 0)
    if let direct { event.setParam(direct, forKeyword: fourCC("----")) }
    if let data { event.setParam(data, forKeyword: fourCC("data")) }
    let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1.0)
    if let code = reply.paramDescriptor(forKeyword: fourCC("errn"))?.int32Value, code != 0 {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(code))
    }
    return reply.paramDescriptor(forKeyword: fourCC("----")) ?? .null()
}

private func playerProperty(_ id: StaticString, of object: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
    playerProperty(code: fourCC(id), of: object)
}

private func playerProperty(code: UInt32, of object: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
    let record = NSAppleEventDescriptor.record()
    record.setDescriptor(NSAppleEventDescriptor(typeCode: fourCC("prop")), forKeyword: fourCC("want"))
    record.setDescriptor(NSAppleEventDescriptor(enumCode: fourCC("prop")), forKeyword: fourCC("form"))
    record.setDescriptor(NSAppleEventDescriptor(typeCode: code), forKeyword: fourCC("seld"))
    record.setDescriptor(object ?? .null(), forKeyword: fourCC("from"))
    return record.coerce(toDescriptorType: fourCC("obj "))!
}

private func playerGet(_ id: StaticString, _ track: NSAppleEventDescriptor? = nil, pid: pid_t) throws -> NSAppleEventDescriptor {
    try playerEvent("core", "getd", pid: pid, direct: playerProperty(id, of: track))
}

private enum MusicCommand: Sendable { case toggle, next, previous, seek(Double), repeatOne(Bool) }

/// Sends Apple events to a live process identifier. A stale target can never launch Music.
private actor MusicReader {
    private var cached: PlaybackTrack?
    private var lastPID: pid_t = 0
    private var denied = false

    func read(_ pid: pid_t) async throws -> PlaybackSample {
        if lastPID != pid { lastPID = pid; cached = nil; denied = false }
        if denied { throw PlaybackFailure.unavailable("Automation access denied. Allow Cadence → Music in System Settings → Privacy & Security → Automation, then reconnect.") }
        do { return try await readPermitted(pid) }
        catch where (error as NSError).code == -1743 || (error as NSError).code == -1744 {
            denied = true
            throw PlaybackFailure.unavailable("Automation access denied. Allow Cadence to read Music in System Settings → Privacy & Security → Automation, then reconnect.")
        }
    }

    private func readPermitted(_ pid: pid_t) async throws -> PlaybackSample {
        let state = try playerGet("pPlS", pid: pid).enumCodeValue
        guard state != fourCC("kPSS") else {
            cached = nil
            throw PlaybackFailure.unavailable("Music is open. Play a locally stored recording in Music to connect.")
        }
        let ref = playerProperty("pTrk")
        guard let id = try playerGet("pPIS", ref, pid: pid).stringValue, !id.isEmpty else {
            throw PlaybackFailure.unavailable("Music is playing an item without a local track identifier.")
        }
        if cached?.id != "music." + id {
            cached = nil
            let cloud = try playerGet("pClS", ref, pid: pid).enumCodeValue
            guard cloud != fourCC("kSub"), cloud != fourCC("kPrR"),
                  let location = try? playerGet("pLoc", ref, pid: pid),
                  let url = location.coerce(toDescriptorType: fourCC("furl"))?.fileURLValue,
                  url.isFileURL, FileManager.default.fileExists(atPath: url.path),
                  url.pathExtension.lowercased() != "m4p" else {
                throw PlaybackFailure.unavailable("Music subscription and cloud-only recordings are unavailable for visual synchronization. Select a local file in Music.")
            }
            let asset = AVURLAsset(url: url)
            let (protected, playable) = try await asset.load(.hasProtectedContent, .isPlayable)
            guard !protected, playable else { throw PlaybackFailure.unavailable("This Music item is protected or unreadable.") }
            let title = try playerGet("pnam", ref, pid: pid).stringValue ?? url.deletingPathExtension().lastPathComponent
            let artist = try playerGet("pArt", ref, pid: pid).stringValue ?? ""
            let album = try playerGet("pAlb", ref, pid: pid).stringValue ?? ""
            let duration = try playerGet("pDur", ref, pid: pid).doubleValue
            guard duration.isFinite, duration > 0, try playerGet("pPIS", ref, pid: pid).stringValue == id else {
                throw PlaybackFailure.unavailable("Music changed tracks. Reading the next item.")
            }
            cached = PlaybackTrack(id: "music." + id, title: title, artist: artist, album: album, duration: duration, url: url)
        }
        guard let track = cached else { throw PlaybackFailure.unavailable("Waiting for local Music metadata.") }
        let repeating = try playerGet("pRpt", pid: pid).enumCodeValue != fourCC("kRpO")
        let seconds = try playerGet("pPos", pid: pid).doubleValue
        return PlaybackSample(track: track, seconds: seconds, playing: state == fourCC("kPSP"), repeating: repeating,
                              diagnostic: "Connected to Music · local recording · Automation allowed")
    }

    func command(_ action: MusicCommand, pid: pid_t) throws {
        guard !denied, pid == lastPID, let id = cached?.id,
              let current = try playerGet("pPIS", playerProperty("pTrk"), pid: pid).stringValue, id == "music." + current else { return }
        switch action {
        case .toggle: _ = try playerEvent("hook", "PlPs", pid: pid)
        case .next: _ = try playerEvent("hook", "Next", pid: pid)
        case .previous: _ = try playerEvent("hook", "Prev", pid: pid)
        case .seek(let time): _ = try playerEvent("core", "setd", pid: pid, direct: playerProperty("pPos"), data: .init(double: time))
        case .repeatOne(let enabled):
            _ = try playerEvent("core", "setd", pid: pid, direct: playerProperty("pRpt"),
                          data: .init(enumCode: enabled ? fourCC("kRp1") : fourCC("kRpO")))
        }
    }
}

@MainActor
final class MusicDesktopProvider: PlaybackProvider {
    let source = MusicSource.appleMusic
    private let reader = MusicReader()
    private var pid: pid_t?
    private(set) var acceptsTransport = false

    func sample() async throws -> PlaybackSample {
        pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first { !$0.isTerminated }?.processIdentifier
        guard let pid else {
            acceptsTransport = false
            throw PlaybackFailure.unavailable("Music is closed. Open it yourself and play a locally stored recording.")
        }
        do {
            let sample = try await reader.read(pid)
            acceptsTransport = true
            return sample
        } catch { acceptsTransport = false; throw error }
    }
    func toggle() async throws { if let pid { try await reader.command(.toggle, pid: pid) } }
    func seek(to seconds: Double) async throws { if let pid { try await reader.command(.seek(seconds), pid: pid) } }
    func setRepeat(_ value: Bool) async throws { if let pid { try await reader.command(.repeatOne(value), pid: pid) } }
    func skip(forward: Bool) async throws { if let pid { try await reader.command(forward ? .next : .previous, pid: pid) } }
    func setVolume(_ value: Double, muted: Bool) {}
    func close() { pid = nil }
}

enum SpotifyTransportCommand: Equatable, Sendable {
    case toggle, pause, next, previous, seek(Double), repeatPlayback(Bool)
}

/// The Spotify.sdef shipped inside the desktop client defines these properties and commands.
/// All requests target an existing PID, including the system Automation consent request.
enum SpotifyProperty: String, Sendable {
    case state = "pPlS", position = "pPos", repeating = "pRep", repeatEnabled = "pReE"
    case trackID = "ID  ", title = "pnam", artist = "pArt", album = "pAlb", duration = "pDur", artwork = "aUrl"

    var trackProperty: Bool {
        switch self {
        case .state, .position, .repeating, .repeatEnabled: false
        default: true
        }
    }
}

protocol SpotifyEventTransport: Sendable {
    func authorize(pid: pid_t) throws
    func read(_ property: SpotifyProperty, pid: pid_t) throws -> NSAppleEventDescriptor
    func perform(_ command: SpotifyTransportCommand, pid: pid_t) throws
}

struct SpotifyAppleEvents: SpotifyEventTransport {
    var requestConsent = true

    func authorize(pid: pid_t) throws {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, requestConsent)
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    func read(_ property: SpotifyProperty, pid: pid_t) throws -> NSAppleEventDescriptor {
        let container = property.trackProperty ? playerProperty("pTrk") : nil
        let id = property.rawValue.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return try playerEvent("core", "getd", pid: pid, direct: playerProperty(code: id, of: container))
    }
    func perform(_ command: SpotifyTransportCommand, pid: pid_t) throws {
        switch command {
        case .toggle: _ = try playerEvent("spfy", "PlPs", pid: pid)
        case .pause: _ = try playerEvent("spfy", "Paus", pid: pid)
        case .next: _ = try playerEvent("spfy", "Next", pid: pid)
        case .previous: _ = try playerEvent("spfy", "Prev", pid: pid)
        case .seek(let seconds): _ = try playerEvent("core", "setd", pid: pid, direct: playerProperty("pPos"), data: .init(double:seconds))
        case .repeatPlayback(let enabled):
            _ = try playerEvent("core", "setd", pid: pid, direct: playerProperty("pRep"), data: .init(boolean:enabled))
        }
    }
}

private actor SpotifyReader {
    let events: any SpotifyEventTransport
    private var target: pid_t?
    private var permissionFailure: PlaybackFailure?
    private var cached: PlaybackTrack?

    init(events: any SpotifyEventTransport) { self.events = events }

    func sample(pid: pid_t) throws -> (sample:PlaybackSample, acceptsRepeat:Bool) {
        do {
            if target != pid {
                target = nil
                cached = nil
                permissionFailure = nil
                do { try events.authorize(pid:pid) }
                catch {
                    let code = (error as NSError).code
                    if code == -1743 || code == -1744 {
                        target = pid
                        permissionFailure = Self.failure(error)
                    }
                    throw error
                }
                target = pid
            }
            if let permissionFailure { throw permissionFailure }
            let state = try events.read(.state,pid:pid).enumCodeValue
            guard state == fourCC("kPSp") || state == fourCC("kPSP") else {
                cached = nil
                throw PlaybackFailure.unavailable("Spotify is open. Play a track in Spotify to show it here.")
            }
            // A track can change between the metadata and position requests. Retry the
            // snapshot once so the previous title never inherits the next track's playhead.
            for _ in 0..<2 {
                let id = try trackID(pid:pid)
                if cached?.id != id {
                    let title = try events.read(.title,pid:pid).stringValue ?? ""
                    let artist = try events.read(.artist,pid:pid).stringValue ?? ""
                    let album = try events.read(.album,pid:pid).stringValue ?? ""
                    // Current Spotify desktop versions send a millisecond integer for
                    // the track duration and a seconds-valued double for player position.
                    let duration = try events.read(.duration,pid:pid).doubleValue / 1000
                    guard !title.isEmpty, duration.isFinite, duration > 0 else {
                        throw PlaybackFailure.unavailable("Spotify has not supplied a title and duration for this item.")
                    }
                    let art = (try? events.read(.artwork,pid:pid).stringValue).flatMap(URL.init(string:))
                    cached = PlaybackTrack(id:id,title:title,artist:artist,album:album,duration:duration,url:nil,artworkURL:art)
                }
                let acceptsRepeat = (try? events.read(.repeatEnabled,pid:pid).booleanValue) ?? false
                let repeating = (try? events.read(.repeating,pid:pid).booleanValue) ?? false
                let seconds = try events.read(.position,pid:pid).doubleValue
                let timestamp = ProcessInfo.processInfo.systemUptime
                guard let track = cached, seconds.isFinite else { throw PlaybackFailure.unavailable("Spotify has not supplied its playback position.") }
                if try trackID(pid:pid) == id {
                    let sample = PlaybackSample(track:track, seconds:min(track.duration,max(0,seconds)), playing:state == fourCC("kPSP"),
                                          repeating:repeating, diagnostic:"Connected to Spotify Desktop · Automation allowed", hostTime:timestamp)
                    return (sample,acceptsRepeat)
                }
                cached = nil
            }
            throw PlaybackFailure.unavailable("Spotify changed tracks during the update. Reading the new track.")
        } catch {
            throw Self.failure(error)
        }
    }

    func command(_ command: SpotifyTransportCommand, pid: pid_t, track expected: String) throws {
        do {
            guard pid == target, permissionFailure == nil, cached?.id == expected, try trackID(pid:pid) == expected else {
                throw PlaybackFailure.unavailable("Spotify changed tracks. Try the control again.")
            }
            if command == .pause {
                let state = try events.read(.state,pid:pid).enumCodeValue
                if state == fourCC("kPSp") { return }
                guard state == fourCC("kPSP") else { throw PlaybackFailure.unavailable("Spotify playback changed. Try again.") }
            }
            try events.perform(command,pid:pid)
        } catch { throw Self.failure(error) }
    }

    private func trackID(pid: pid_t) throws -> String {
        guard let id = try events.read(.trackID,pid:pid).stringValue, !id.isEmpty else {
            throw PlaybackFailure.unavailable("Spotify has no current track. Start playback in its desktop app.")
        }
        return id
    }

    private static func failure(_ error: any Error) -> PlaybackFailure {
        if let error = error as? PlaybackFailure { return error }
        switch (error as NSError).code {
        case -1743, -1744:
            return .unavailable("Spotify Automation permission is required. Allow Cadence → Spotify in System Settings → Privacy & Security → Automation, then reconnect.")
        case -600, -609:
            return .unavailable("The Spotify connection closed. Cadence will reconnect when Spotify is running.")
        case -1712:
            return .unavailable("Spotify did not respond in time. Cadence will try again.")
        case -1728:
            return .unavailable("Spotify has no current track. Start playback in its desktop app.")
        default:
            return .unavailable("Spotify Desktop reported an error (\((error as NSError).code)): \(error.localizedDescription)")
        }
    }
}

@MainActor
final class SpotifyDesktopProvider: PlaybackProvider {
    let source = MusicSource.spotify
    private let runningPID: @MainActor () -> pid_t?
    private let reader: SpotifyReader
    private var connected: (pid:pid_t, track:PlaybackTrack, repeatEnabled:Bool)?
    private var closed = false
    var acceptsRepeat: Bool { connected?.repeatEnabled == true }
    var acceptsTransport: Bool { connected != nil }

    init(events: any SpotifyEventTransport = SpotifyAppleEvents(), runningPID: @escaping @MainActor () -> pid_t? = {
        NSRunningApplication.runningApplications(withBundleIdentifier:"com.spotify.client").first { !$0.isTerminated }?.processIdentifier
    }) {
        self.runningPID = runningPID
        reader = SpotifyReader(events:events)
    }
    func sample() async throws -> PlaybackSample {
        guard !closed, let pid = runningPID() else {
            connected = nil
            throw PlaybackFailure.unavailable("Spotify is closed. Open Spotify Desktop and play a track.")
        }
        do {
            let result = try await reader.sample(pid:pid)
            guard !closed, runningPID() == pid else { throw PlaybackFailure.unavailable("The Spotify connection closed.") }
            connected = (pid,result.sample.track,result.acceptsRepeat)
            return result.sample
        } catch { connected = nil; throw error }
    }
    private func perform(_ action: SpotifyTransportCommand) async throws {
        guard let connected, runningPID() == connected.pid else { throw PlaybackFailure.unavailable("Reconnect Spotify to control playback.") }
        try await reader.command(action, pid:connected.pid, track:connected.track.id)
    }
    func toggle() async throws { try await perform(.toggle) }
    func seek(to seconds: Double) async throws {
        guard let connected, seconds.isFinite else { return }
        try await perform(.seek(min(max(0,seconds),connected.track.duration)))
    }
    func skip(forward: Bool) async throws { try await perform(forward ? .next : .previous) }
    func pauseForLocalPlayback(trackID: String) async throws {
        guard connected?.track.id == trackID else { throw PlaybackFailure.unavailable("Spotify changed tracks. Choose the matching file again.") }
        try await perform(.pause)
    }
    func setRepeat(_ value: Bool) async throws {
        guard acceptsRepeat else { throw PlaybackFailure.unavailable("Repeat is unavailable in the current Spotify playback context.") }
        try await perform(.repeatPlayback(value))
    }
    func setVolume(_ value: Double, muted: Bool) {}
    func close() { closed = true; connected = nil }
}
