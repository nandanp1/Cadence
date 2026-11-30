import AppKit
import SwiftUI
import Combine
import CoreImage
import UniformTypeIdentifiers

@MainActor
final class StudioModel: ObservableObject {
    @Published var prefs: StudioPreferences { didSet { prefs.save(defaults) } }
    @Published var section: StudioSection = .studio
    @Published var inspector = false
    @Published var sheet: StudioSheet?
    @Published var document = LyricDocument(lines: [], quality: .plain)
    @Published var lyricStatus = "Loading score…"
    @Published var lyricError = ""
    @Published var notice = ""
    @Published var screens = NSScreen.screens
    @Published var presented: Set<String> = []
    @Published var palette: (String,String)?
    private let defaults: UserDefaults
    var canPresentVisualization: Bool { playback.source != .spotify }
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
    var panels: [String:PresentationPanel] = [:]
    private var subscriptions = Set<AnyCancellable>()
    private var lookupTask: Task<Void,Never>?
    private var noticeTask: Task<Void,Never>?
    private var activity: NSObjectProtocol?
    private var lastTrackKey = ""

    static var sessionDefaults: UserDefaults {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["CADENCE_CAPTURE_DIR"] != nil || env["CADENCE_PROFILE_FILE"] != nil {
            return UserDefaults(suiteName: "studio.cadence.qa." + String(ProcessInfo.processInfo.processIdentifier)) ?? .standard
        }
        #endif
        return .standard
    }
    init(defaults: UserDefaults = StudioModel.sessionDefaults, playbackController: PlaybackController? = nil) {
        self.defaults = defaults
        lyrics = defaults === UserDefaults.standard ? LyricsService() : LyricsService(storeURL: FileManager.default.temporaryDirectory.appending(path:"cadence-qa-" + UUID().uuidString + ".sqlite"))
        let spotifyRequested = ProcessInfo.processInfo.arguments.contains("--connect-spotify")
        playback = playbackController ?? PlaybackController(defaults: defaults, startDemo: !spotifyRequested)
        prefs = StudioPreferences.load(defaults)
        if !screens.contains(where: { $0.cadenceID == prefs.monitor }) { prefs.monitor = screens.first?.cadenceID ?? "" }
        playback.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        playback.$track.sink { [weak self] _ in
            Task { @MainActor in self?.trackUpdated() }
        }.store(in: &subscriptions)
        playback.$isPlaying.sink { [weak self] playing in
            Task { @MainActor in self?.refreshVisibility(playing: playing) }
        }.store(in: &subscriptions)
        playback.$artwork.sink { [weak self] image in self?.palette = self?.playback.source == .spotify ? nil : Self.colors(from: image) }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in
            Task { @MainActor in self?.reconcileDisplays() }
        }.store(in: &subscriptions)
        if spotifyRequested { playback.selectExternal(.spotify) }
        trackUpdated()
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
    func trackUpdated() {
        let t = playback.track
        let key = [playback.source.rawValue, t.id, t.title, t.artist, String(Int(t.duration))].joined(separator: "|")
        guard key != lastTrackKey else { return }
        lastTrackKey = key
        refreshLyrics()
    }
    func refreshLyrics(remote: Bool = false) {
        lookupTask?.cancel()
        document = LyricDocument(lines: [], quality: .plain)
        lyricError = ""
        let t = playback.track, source = playback.source
        let estimate = playback.allowsEstimatedTiming
        if source == .spotify {
            lyricStatus = "Synchronized visuals unavailable for Spotify playback"
            for id in Array(presented) { removePresentation(id) }
            return
        }
        guard source == .demo || ((source == .local || source == .appleMusic) && t.url != nil && t.duration > 0) else {
            lyricStatus = "Waiting for an eligible track"
            return
        }
        lyricStatus = "Looking for lyrics…"
        let online = prefs.lookup
        lookupTask = Task {
            do {
                if !remote, let saved = try await lyrics.imported(trackID: t.id, duration: t.duration, estimate: estimate) {
                    try Task.checkCancellation()
                    document = saved; lyricStatus = "Imported score"
                    return
                }
                let sidecar = t.url.flatMap { url in
                    ["ttml","lyricsfile.yaml","lyricsfile","yaml","yml","elrc","lrc","xml","txt"].map { url.deletingPathExtension().appendingPathExtension($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
                }
                if !remote, let file = (source == .demo ? PlaybackController.demoLyricsURL : sidecar) {
                    let parsed = try await Self.parse(file, duration: t.duration, estimate: estimate)
                    try Task.checkCancellation()
                    document = parsed
                    lyricStatus = source == .demo ? "Original studio score" : "Local sidecar"
                } else if (online || remote) && source != .demo {
                    let result = try await lyrics.lookup(title: t.title, artist: t.artist, album: t.album, duration: t.duration, estimate: estimate)
                    try Task.checkCancellation()
                    if let result { document = result; lyricStatus = "LRCLIB" }
                    else { lyricStatus = "No lyrics found" }
                } else { lyricStatus = "Import a lyric score" }
            } catch {
                guard !Task.isCancelled else { return }
                lyricStatus = "Lyrics unavailable"
                lyricError = error.localizedDescription
            }
        }
    }
    nonisolated static func parse(_ file: URL, duration: Double, estimate: Bool) async throws -> LyricDocument {
        try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            guard data.count <= 8_000_000 else { throw CocoaError(.fileReadTooLarge) }
            let source = String(data: data, encoding: .utf8) ?? (data.starts(with: [0xff,0xfe]) || data.starts(with: [0xfe,0xff]) ? String(data: data, encoding: .utf16) : nil)
            guard let source else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            return try LyricsParser.parse(source, format: file.pathExtension, duration: duration, estimate: estimate)
        }.value
    }
    func importLyrics() {
        let t = playback.track
        guard playback.source == .demo || t.url != nil else { message("Choose the demo or a local track first."); return }
        let panel = NSOpenPanel()
        panel.title = "Import a lyric score"
        panel.allowedContentTypes = ["ttml","xml","lyricsfile","yaml","yml","elrc","lrc","txt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        let estimate = playback.allowsEstimatedTiming
        lookupTask?.cancel()
        lookupTask = Task {
            do {
                let result = try await Self.parse(file, duration: t.duration, estimate: estimate)
                try Task.checkCancellation()
                var encoding = String.Encoding.utf8
                let text = try String(contentsOf: file, usedEncoding: &encoding)
                try await lyrics.storeImport(text, format: file.pathExtension, trackID: t.id)
                try Task.checkCancellation()
                document = result; lyricStatus = "Imported score"; lyricError = ""
                message("Imported " + file.lastPathComponent)
            } catch { if !Task.isCancelled { message(error.localizedDescription) } }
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
            if let screen = screens.first(where: { $0.cadenceID == id }) { panels[id]?.setFrame(screen.frame, display: true) }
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
