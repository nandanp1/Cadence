import AppKit
import AVFoundation
import Foundation

/// Spotify's developer policy §III.6 precludes a synchronized visualizer.
/// Process presence is the only integration used by this adapter.
@MainActor
final class SpotifyDesktopProvider: PlaybackProvider {
    let source = MusicSource.spotify
    let acceptsTransport = false
    func sample() async throws -> PlaybackSample {
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
        let status = running ? "Running" : installed ? "Installed" : "Not installed"
        return PlaybackSample(track: .empty(source), seconds: 0, playing: false, repeating: false,
                              diagnostic: "\(status) · Spotify restricts synchronization with visual media. Use the demo or a local recording.")
    }
    func toggle() async throws {}
    func seek(to seconds: Double) async throws {}
    func setRepeat(_ value: Bool) async throws {}
    func setVolume(_ value: Double, muted: Bool) {}
    func close() {}
}

private func fourCC(_ value: StaticString) -> UInt32 {
    value.withUTF8Buffer { $0.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }
}

private enum MusicCommand: Sendable { case toggle, next, previous, seek(Double), repeatOne(Bool) }

/// Sends Apple events to a live process identifier. A stale target can never launch Music.
private actor MusicReader {
    private var cached: PlaybackTrack?
    private var lastPID: pid_t = 0
    private var denied = false

    private func event(_ suite: StaticString, _ name: StaticString, pid: pid_t,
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

    private func property(_ id: StaticString, of object: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: fourCC("prop")), forKeyword: fourCC("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: fourCC("prop")), forKeyword: fourCC("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: fourCC(id)), forKeyword: fourCC("seld"))
        record.setDescriptor(object ?? .null(), forKeyword: fourCC("from"))
        return record.coerce(toDescriptorType: fourCC("obj "))!
    }

    private func get(_ id: StaticString, _ track: NSAppleEventDescriptor? = nil, pid: pid_t) throws -> NSAppleEventDescriptor {
        try event("core", "getd", pid: pid, direct: property(id, of: track))
    }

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
        let state = try get("pPlS", pid: pid).enumCodeValue
        guard state != fourCC("kPSS") else {
            cached = nil
            throw PlaybackFailure.unavailable("Music is open. Play a locally stored recording in Music to connect.")
        }
        let ref = property("pTrk")
        guard let id = try get("pPIS", ref, pid: pid).stringValue, !id.isEmpty else {
            throw PlaybackFailure.unavailable("Music is playing an item without a local track identifier.")
        }
        if cached?.id != "music." + id {
            cached = nil
            let cloud = try get("pClS", ref, pid: pid).enumCodeValue
            guard cloud != fourCC("kSub"), cloud != fourCC("kPrR"),
                  let location = try? get("pLoc", ref, pid: pid),
                  let url = location.coerce(toDescriptorType: fourCC("furl"))?.fileURLValue,
                  url.isFileURL, FileManager.default.fileExists(atPath: url.path),
                  url.pathExtension.lowercased() != "m4p" else {
                throw PlaybackFailure.unavailable("Music subscription and cloud-only recordings are unavailable for visual synchronization. Select a local file in Music.")
            }
            let asset = AVURLAsset(url: url)
            let (protected, playable) = try await asset.load(.hasProtectedContent, .isPlayable)
            guard !protected, playable else { throw PlaybackFailure.unavailable("This Music item is protected or unreadable.") }
            let title = try get("pnam", ref, pid: pid).stringValue ?? url.deletingPathExtension().lastPathComponent
            let artist = try get("pArt", ref, pid: pid).stringValue ?? ""
            let album = try get("pAlb", ref, pid: pid).stringValue ?? ""
            let duration = try get("pDur", ref, pid: pid).doubleValue
            guard duration.isFinite, duration > 0, try get("pPIS", ref, pid: pid).stringValue == id else {
                throw PlaybackFailure.unavailable("Music changed tracks. Reading the next item.")
            }
            cached = PlaybackTrack(id: "music." + id, title: title, artist: artist, album: album, duration: duration, url: url)
        }
        guard let track = cached else { throw PlaybackFailure.unavailable("Waiting for local Music metadata.") }
        let repeating = try get("pRpt", pid: pid).enumCodeValue != fourCC("kRpO")
        let seconds = try get("pPos", pid: pid).doubleValue
        return PlaybackSample(track: track, seconds: seconds, playing: state == fourCC("kPSP"), repeating: repeating,
                              diagnostic: "Connected to Music · local recording · Automation allowed")
    }

    func command(_ action: MusicCommand, pid: pid_t) throws {
        guard !denied, pid == lastPID, let id = cached?.id,
              let current = try get("pPIS", property("pTrk"), pid: pid).stringValue, id == "music." + current else { return }
        switch action {
        case .toggle: _ = try event("hook", "PlPs", pid: pid)
        case .next: _ = try event("hook", "Next", pid: pid)
        case .previous: _ = try event("hook", "Prev", pid: pid)
        case .seek(let time): _ = try event("core", "setd", pid: pid, direct: property("pPos"), data: .init(double: time))
        case .repeatOne(let enabled):
            _ = try event("core", "setd", pid: pid, direct: property("pRpt"),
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
