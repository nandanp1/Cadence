import AppKit
import SwiftUI
import Combine
import CoreImage
import UniformTypeIdentifiers
import os

@MainActor
final class StudioModel: ObservableObject {
    @Published var prefs: StudioPreferences { didSet { prefs.save(defaults) } }
    @Published var section: StudioSection = .studio
    @Published var inspector = false
    @Published var sheet: StudioSheet?
    @Published var document = LyricDocument(lines: [], quality: .plain)
    @Published var lyricStatus = "Loading score…"
    @Published var lyricError = ""
    @Published private(set) var isLoadingLyrics = false
    @Published var notice = ""
    @Published var screens = NSScreen.screens
    @Published var presented: Set<String> = []
    @Published var palette: (String,String)?
    private let defaults: UserDefaults
    private let log = Logger(subsystem: "studio.cadence.mac", category: "Lyrics")
    var canImportLyrics: Bool { Self.acceptsScore(playback.track, from: playback.source) }
    var canLookUpLyrics: Bool {
        canImportLyrics && playback.source != .demo
            && !playback.track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var canPresentVisualization: Bool { playback.source != .spotify || canImportLyrics }

    private static func acceptsScore(_ track: PlaybackTrack, from source: MusicSource) -> Bool {
        guard track.duration.isFinite, track.duration > 0,
              !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch source {
        case .demo: return track.id == PlaybackTrack.demo.id
        case .local, .appleMusic: return track.url?.isFileURL == true
        case .spotify:
            let uri = track.id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            return uri.count == 3 && uri[0] == "spotify" && (uri[1] == "track" || uri[1] == "local") && !uri[2].isEmpty
        }
    }

    lazy var galleryDemoDocument: LyricDocument = {
        guard let file = PlaybackController.demoLyricsURL,
              let text = try? String(contentsOf:file, encoding:.utf8),
              let score = try? LyricsParser.parse(text, format:"ttml", duration:PlaybackTrack.demo.duration, estimate:false) else {
            return LyricDocument(lines:[],quality:.plain)
        }
        return score
    }()
    let playback: PlaybackController
    let lyrics: LyricsService
    var panels: [String: any PresentationWindow] = [:]
    var retiringImmersive: [String: ImmersiveWindow] = [:]
    private var subscriptions = Set<AnyCancellable>()
    private var lookupTask: Task<Void,Never>?
    private var noticeTask: Task<Void,Never>?
    private var activity: NSObjectProtocol?
    private struct ScoreTarget: Equatable {
        let source: MusicSource
        let track: PlaybackTrack
    }
    private var lastTarget: ScoreTarget?
    // The active response also supports re-estimating a one-off lookup with networking disabled.
    private var activeRecord: RemoteLyricsRecord?
    private var target: ScoreTarget { ScoreTarget(source: playback.source, track: playback.track) }

    static var sessionDefaults: UserDefaults {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["CADENCE_CAPTURE_DIR"] != nil || env["CADENCE_PROFILE_FILE"] != nil {
            return UserDefaults(suiteName: "studio.cadence.qa." + String(ProcessInfo.processInfo.processIdentifier)) ?? .standard
        }
        #endif
        return .standard
    }
    init(defaults: UserDefaults = StudioModel.sessionDefaults, playbackController: PlaybackController? = nil, lyricsService: LyricsService? = nil) {
        self.defaults = defaults
        lyrics = lyricsService ?? (defaults === UserDefaults.standard ? LyricsService() : LyricsService(storeURL: FileManager.default.temporaryDirectory.appending(path:"cadence-qa-" + UUID().uuidString + ".sqlite")))
        let spotifyRequested = ProcessInfo.processInfo.arguments.contains("--connect-spotify")
        playback = playbackController ?? PlaybackController(defaults: defaults, startDemo: !spotifyRequested)
        prefs = StudioPreferences.load(defaults)
        if !screens.contains(where: { $0.cadenceID == prefs.monitor }) { prefs.monitor = screens.first?.cadenceID ?? "" }
        playback.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        playback.$track.sink { [weak self] next in
            guard let self else { return }
            let incoming = ScoreTarget(source: playback.source, track: next)
            guard incoming != lastTarget else { return }
            lastTarget = incoming
            // @Published sends the incoming track before the controller finishes updating
            // its clock and per-track preferences. Clear the previous score synchronously.
            activeRecord = nil
            document = LyricDocument(lines: [], quality: .plain)
            refreshLyrics(for: incoming, remote: false)
            Task { @MainActor [weak self] in
                guard let self, target == incoming else { return }
                refreshVisibility(playing: playback.isPlaying)
            }
        }.store(in: &subscriptions)
        playback.$isPlaying.sink { [weak self] playing in
            Task { @MainActor in self?.refreshVisibility(playing: playing) }
        }.store(in: &subscriptions)
        playback.$artwork.sink { [weak self] image in self?.palette = self?.playback.source == .spotify ? nil : Self.colors(from: image) }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in
            Task { @MainActor in self?.reconcileDisplays() }
        }.store(in: &subscriptions)
        if spotifyRequested { playback.selectExternal(.spotify) }
    }

    var screen: NSScreen? { screens.first { $0.cadenceID == prefs.monitor } ?? screens.first }
    var monitorName: String { screen?.localizedName ?? "Display unavailable" }
    var profile: DisplayProfile {
        DisplayProfile(style: prefs.style, options: prefs.options, backdrop: prefs.backdrop, clock: prefs.showClock, largeClock: prefs.largeClock, hidePaused: prefs.hidePaused, alwaysOnTop: prefs.alwaysOnTop)
    }
    func selectDisplay(_ id: String) {
        prefs.monitor = id
        if let profile = prefs.profiles[id] {
            prefs.options = profile.options
            prefs.style = profile.style
            prefs.backdrop = profile.backdrop
            prefs.showClock = profile.clock
            prefs.largeClock = profile.largeClock
            prefs.hidePaused = profile.hidePaused
            prefs.alwaysOnTop = profile.alwaysOnTop
        }
    }
    func playhead() -> Double { min(playback.track.duration, max(0, playback.position() + prefs.timingOffset/1000)) }
    func resolved(_ options: StudioOptions) -> StudioOptions {
        var opt = options
        opt.reducedMotion = opt.reducedMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if opt.adaptivePalette, let palette {
            opt.primaryHex = palette.0
            opt.highlightHex = palette.1
        }
        opt.albumPrimaryHex = palette?.0
        opt.albumAccentHex = palette?.1
        return opt
    }
    func refreshLyrics(remote: Bool = false) {
        refreshLyrics(for: target, remote: remote)
    }

    private func refreshLyrics(for selection: ScoreTarget, remote: Bool) {
        let track = selection.track
        lookupTask?.cancel()
        lyricError = ""
        guard Self.acceptsScore(track, from: selection.source) else {
            isLoadingLyrics = false
            if selection.source == .spotify && track.duration > 0 {
                lyricStatus = "Choose a song in Spotify to sync lyrics"
            } else {
                lyricStatus = "Waiting for a track"
            }
            return
        }
        isLoadingLyrics = true
        lyricStatus = "Looking for lyrics…"
        lookupTask = Task {
            guard !Task.isCancelled, target == selection else { return }
            let estimate = playback.allowsEstimatedTiming
            let shouldLookUp = (prefs.lookup || remote) && canLookUpLyrics
            defer { if !Task.isCancelled, target == selection { isLoadingLyrics = false } }
            do {
                try Task.checkCancellation()
                if let saved = try await lyrics.imported(trackID: track.id, duration: track.duration, estimate: estimate) {
                    guard !Task.isCancelled, target == selection else { return }
                    activeRecord = nil
                    applyScore(saved, source: "Imported score")
                    return
                }
                let sidecar = track.url.flatMap { url in
                    ["ttml","lyricsfile.yaml","lyricsfile","yaml","yml","elrc","lrc","xml","txt"].map { url.deletingPathExtension().appendingPathExtension($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
                }
                if let file = (selection.source == .demo ? PlaybackController.demoLyricsURL : sidecar), !remote || selection.source == .demo {
                    let (_, parsed) = try await Self.readScore(file, duration: track.duration, estimate: estimate)
                    guard !Task.isCancelled, target == selection else { return }
                    activeRecord = nil
                    document = parsed
                    lyricStatus = selection.source == .demo ? "Original studio score" : "Local sidecar"
                } else if shouldLookUp || activeRecord != nil {
                    try Task.checkCancellation()
                    let record: RemoteLyricsRecord?
                    if let activeRecord, !remote {
                        record = activeRecord
                    } else {
                        let query = RecordingQuery(title: track.title, artist: track.artist, album: track.album, duration: track.duration)
                        record = try await lyrics.lookupRecord(query, retryMissing: remote)
                    }
                    try Task.checkCancellation()
                    let result = try await Self.parse(record, duration: track.duration, estimate: estimate)
                    guard !Task.isCancelled, target == selection else { return }
                    activeRecord = record
                    if let result {
                        applyScore(result, source: "LRCLIB")
                    } else {
                        document = LyricDocument(lines: [], quality: .plain)
                        lyricStatus = "No lyrics found"
                    }
                } else {
                    guard !Task.isCancelled, target == selection else { return }
                    document = LyricDocument(lines: [], quality: .plain)
                    lyricStatus = "Import a lyric score"
                }
            } catch {
                guard !Task.isCancelled, target == selection else { return }
                lyricStatus = "Lyrics unavailable"
                lyricError = error.localizedDescription
            }
        }
    }

    private func applyScore(_ score: LyricDocument, source: String) {
        document = score
        lyricStatus = source
        if playback.source == .spotify {
            log.notice("Spotify score loaded: source=\(source, privacy: .public), timing=\(score.quality.rawValue, privacy: .public), lines=\(score.lines.count, privacy: .public), word cues=\(score.words.count, privacy: .public)")
        }
    }

    nonisolated private static func parse(_ record: RemoteLyricsRecord?, duration: Double, estimate: Bool) async throws -> LyricDocument? {
        try Task.checkCancellation()
        return try record?.document(duration: duration, estimate: estimate)
    }

    nonisolated private static func readScore(_ file: URL, duration: Double, estimate: Bool) async throws -> (String, LyricDocument) {
        let reader = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            guard data.count <= 8_000_000 else { throw CocoaError(.fileReadTooLarge) }
            let text = String(data: data, encoding: .utf8) ?? (data.starts(with: [0xff,0xfe]) || data.starts(with: [0xfe,0xff]) ? String(data: data, encoding: .utf16) : nil)
            guard let text else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            try Task.checkCancellation()
            return (text, try LyricsParser.parse(text, format: file.pathExtension, duration: duration, estimate: estimate))
        }
        return try await withTaskCancellationHandler { try await reader.value } onCancel: { reader.cancel() }
    }

    func importLyrics() {
        guard canImportLyrics else { message("Choose a song before importing lyrics."); return }
        let selection = target
        let panel = NSOpenPanel()
        panel.title = "Import lyrics for " + selection.track.title
        panel.allowedContentTypes = ["ttml","xml","lyricsfile","yaml","yml","elrc","lrc","txt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard target == selection else { message("The song changed. Choose a score for the current song."); return }
        importLyrics(from: file)
    }

    func importLyrics(from file: URL) {
        guard canImportLyrics else { message("Choose a song before importing lyrics."); return }
        let selection = target, estimate = playback.allowsEstimatedTiming
        lookupTask?.cancel()
        isLoadingLyrics = true
        lookupTask = Task {
            defer { if !Task.isCancelled, target == selection { isLoadingLyrics = false } }
            do {
                let (text, result) = try await Self.readScore(file, duration: selection.track.duration, estimate: estimate)
                guard !Task.isCancelled, target == selection else { return }
                try await lyrics.storeImport(text, format: file.pathExtension, trackID: selection.track.id)
                guard !Task.isCancelled, target == selection else { return }
                activeRecord = nil
                applyScore(result, source: "Imported score")
                lyricError = ""
                message("Imported " + file.lastPathComponent)
            } catch {
                guard !Task.isCancelled, target == selection else { return }
                lyricError = error.localizedDescription
                if document.lines.isEmpty && document.quality != .instrumental { lyricStatus = "Import failed" }
                message(error.localizedDescription)
            }
        }
    }
    func choose(_ source: MusicSource) {
        switch source {
        case .demo: playback.selectDemo()
        case .local:
            let panel = NSOpenPanel()
            panel.title = "Open local audio"
            panel.allowedContentTypes = [.audio, .mpeg4Movie, .quickTimeMovie]
            panel.allowsMultipleSelection = true
            let handoffID = playback.source == .spotify && playback.isPlaying && playback.canControlTransport ? playback.track.id : nil
            if handoffID != nil {
                panel.message = "Cadence will pause Spotify and play the recording you choose from the beginning."
                panel.prompt = "Pause Spotify & Play"
            } else if playback.source == .spotify {
                panel.message = "Cadence will play the selected recording independently. If music is audible in Spotify, pause it there first."
            }
            if panel.runModal() == .OK {
                let files = panel.urls
                if let handoffID {
                    Task {
                        do { try await playback.handoffToLocal(files, from:handoffID) }
                        catch { message(error.localizedDescription) }
                    }
                } else { playback.openLocalFiles(files) }
            }
        case .spotify, .appleMusic: playback.selectExternal(source)
        }
    }
    func style(_ style: MotionStyle) { prefs.style = style }
    func step(_ delta: Int) {
        let styles = MotionStyle.allCases
        let index = (styles.firstIndex(of: prefs.style) ?? 0) + delta + styles.count
        style(styles[index % styles.count])
    }
    func favorite(_ style: MotionStyle) {
        if prefs.favorites.contains(style) { prefs.favorites.remove(style) }
        else { prefs.favorites.insert(style) }
    }
    func saveLook(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        prefs.looks.append(SavedLook(name: clean, style: prefs.style, options: prefs.options))
        message("Saved “" + clean + "”")
    }
    func message(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { notice = "" }
        }
    }
    func updateActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        if prefs.keepAwake && !panels.isEmpty && playback.isPlaying {
            activity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Cadence visualization")
        }
    }
    private func reconcileDisplays() {
        screens = NSScreen.screens
        for id in Array(panels.keys) {
            if let screen = screens.first(where: { $0.cadenceID == id }) {
                (panels[id] as? PresentationPanel)?.setFrame(screen.frame, display: true)
            }
            else { removePresentation(id) }
        }
        if !screens.contains(where: { $0.cadenceID == prefs.monitor }) { selectDisplay(screens.first?.cadenceID ?? "") }
    }
    private static func colors(from image: NSImage?) -> (String,String)? {
        guard let data = image?.tiffRepresentation, let source = CIImage(data: data), let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(source, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: source.extent), forKey: kCIInputExtentKey)
        guard let average = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace:NSNull()]).render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0,y: 0,width: 1,height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let color = NSColor(srgbRed: CGFloat(pixel[0])/255, green: CGFloat(pixel[1])/255, blue: CGFloat(pixel[2])/255, alpha: 1)
        let hue = color.usingColorSpace(.deviceRGB)?.hueComponent ?? 0
        return (Color(nsColor: NSColor(hue: hue, saturation: 0.35, brightness: 0.98, alpha: 1)).hexString, Color(nsColor: NSColor(hue: hue, saturation: 0.78, brightness: 0.72, alpha: 1)).hexString)
    }
}

enum StudioSheet: String, Identifiable { case playback, displays, diagnostics, setup, preset, score; var id: Self { self } }
