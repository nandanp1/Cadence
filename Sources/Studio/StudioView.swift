import SwiftUI

struct StudioView: View {
    @ObservedObject var model: StudioModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 174)
            Rectangle().fill(.white.opacity(0.07)).frame(width: 1)
            VStack(spacing: 0) {
                header
                Divider().opacity(0.42)
                if model.section == .studio { workspace }
                else { GalleryPage(model: model) }
            }
        }
        .background(Color.studioBG)
        .preferredColorScheme(.dark).tint(Color.amber)
        .frame(minWidth: 895, minHeight: 650)
        .sheet(item: $model.sheet) { kind in StudioSheetView(model: model, kind: kind) }
        .overlay(alignment: .bottom) {
            if !model.notice.isEmpty { Text(model.notice).font(.callout).padding(10).background(.regularMaterial, in: Capsule()).padding(.bottom, 14).allowsHitTesting(false) }
        }
    }
    var header: some View {
        HStack(spacing: 12) {
            Text(model.section.rawValue).font(.system(size: 21, weight: .semibold)).tracking(-0.65)
            Spacer()
            Button { model.sheet = .playback } label: {
                HStack(spacing: 6) { Circle().fill(model.playback.isPlaying ? Color(red:0.55, green:0.81, blue:0.60) : Color.gray).frame(width: 6,height: 6); Text(model.playback.source.rawValue); Image(systemName:"chevron.down").font(.system(size:8, weight:.bold)) }
            }.buttonStyle(CapsuleAction())
            Button { model.present(immersive: false) } label: { Label("Apply to display", systemImage:"display") }.buttonStyle(CapsuleAction(primary:true))
                .disabled(!model.canPresentVisualization)
                .opacity(model.canPresentVisualization ? 1 : 0.48)
                .help(model.canPresentVisualization ? "Apply this style to the selected display" : "Choose local audio or the demo to present animated lyrics")
        }.padding(.horizontal, 24).frame(height: 59)
    }
    var workspace: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 0) {
                        StageView(model: model).frame(height: max(240, min(540, geometry.size.height - 355)))
                        Transport(model: model)
                    }
                    .background(Color.panelBG, in: RoundedRectangle(cornerRadius: 12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) }
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(model.prefs.style.rawValue).font(.system(size: 26, weight: .semibold)).tracking(-1.05)
                            Text(model.prefs.style.detail).font(.system(size:12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ToolButton(icon: model.prefs.favorites.contains(model.prefs.style) ? "heart.fill" : "heart", label:"Favorite style", on:model.prefs.favorites.contains(model.prefs.style)) { model.favorite(model.prefs.style) }
                        Divider().frame(height: 15)
                        ToolButton(icon:"chevron.left", label:"Previous style") { model.step(-1) }
                        ToolButton(icon:"chevron.right", label:"Next style") { model.step(1) }
                    }
                    Divider().opacity(0.55)
                    HStack {
                        Text("Style library").font(.system(size: 16, weight:.semibold))
                        GalleryScoreLabel(model:model)
                        Spacer()
                        Button { model.section = .library } label: { HStack(spacing:5) { Text("View all"); Image(systemName:"arrow.up.right") } }.font(.system(size:11, weight:.medium)).foregroundStyle(.secondary).buttonStyle(.plain)
                    }
                    LazyVGrid(columns:Array(repeating: GridItem(.flexible(minimum:0),spacing:12),count:4),spacing:10) {
                        ForEach(Array(MotionStyle.allCases.prefix(4))) { style in StyleTile(model:model, style:style, height:78) }
                    }
                }.padding(.horizontal, 24).padding(.vertical, 18)
            }.scrollIndicators(.hidden)
        }
    }
}

struct StageView: View {
    @ObservedObject var model: StudioModel
    var body: some View {
        if model.playback.source == .spotify && !model.canPresentVisualization {
            SpotifyStage(model: model)
        } else {
            liveStage
        }
    }

    private var liveStage: some View {
        ZStack {
            Color.black
            CadenceSurface(scene: RenderScene(document: model.document, style: model.prefs.style), options: model.resolved(model.prefs.options), animated: model.playback.isPlaying, energy: { model.playback.analysis?.pulse(at:$0) ?? 0 }, position: { model.playhead() })
                .accessibilityLabel("Live visualization of " + model.prefs.style.rawValue)
            if StageGPU.shared == nil {
                Label("The Metal renderer could not initialize on this display.", systemImage:"display.trianglebadge.exclamationmark").foregroundStyle(Color.amber)
            } else if model.document.lines.isEmpty && !model.prefs.options.lightingOnly {
                VStack(spacing: 10) {
                    Image(systemName:"waveform").font(.title2).foregroundStyle(Color.amber)
                    Text(model.document.quality == .instrumental ? "Instrumental" : model.lyricStatus).font(.headline)
                    if model.playback.source == .local || model.playback.track.url != nil { Button("Import lyrics…") { model.importLyrics() }.buttonStyle(CapsuleAction()) }
                }
            }
            VStack {
                HStack(alignment:.top) {
                    HStack(spacing:6) {
                        Circle().fill(Color.amber).frame(width:5,height:5)
                        Text("LIVE PREVIEW").font(.system(size:9, weight:.medium, design:.monospaced)).tracking(1.1)
                    }.foregroundStyle(.white.opacity(0.7)).padding(.vertical,6).padding(.horizontal,8).background(.black.opacity(0.6),in:Capsule())
                    Spacer()
                    ToolButton(icon:"arrow.up.left.and.arrow.down.right", label:"Present immersive visualization") { model.present(immersive:true) }.background(.black.opacity(0.6),in:Circle())
                }
                Spacer()
                HStack {
                    Button { model.sheet = .score } label: { HStack(spacing:5) { Image(systemName:"scope"); Text(model.document.lines.isEmpty && model.document.quality != .instrumental ? "NO LYRIC SCORE" : model.document.quality.label.uppercased()) } }.buttonStyle(.plain).disabled(model.document.lines.isEmpty).help("Read lyric score").font(.system(size:8,weight:.medium,design:.monospaced)).tracking(0.65).foregroundStyle(.white.opacity(0.65)).padding(5).background(.black.opacity(0.6),in:Capsule())
                    Spacer()
                    Button { model.inspector.toggle() } label: { Label("Customize",systemImage:"slider.horizontal.3") }.buttonStyle(CapsuleAction()).popover(isPresented:$model.inspector, arrowEdge:.trailing) { Inspector(model:model) }
                }
            }.padding(15)
        }.clipped()
    }
}

private struct SpotifyStage: View {
    @ObservedObject var model: StudioModel
    private var track: PlaybackTrack { model.playback.track }
    private var hasTrack: Bool { track.id != PlaybackTrack.empty(.spotify).id }
    private static let appIcon: NSImage? = {
        let workspace = NSWorkspace.shared
        return workspace.urlForApplication(withBundleIdentifier: "com.spotify.client").map { workspace.icon(forFile: $0.path) }
    }()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red:0.075, green:0.084, blue:0.078), .black], startPoint:.topLeading, endPoint:.bottomTrailing)
            HStack(spacing: 24) {
                if hasTrack, let image = model.playback.artwork {
                    SpotifyCoverArt(image: image, destination: track.spotifyWebURL, size: 128)
                }
                details
            }.padding(.horizontal, 24)
        }
    }

    private var sourceLabel: String {
        guard hasTrack else { return "Spotify Desktop" }
        return model.playback.isPlaying ? "Playing on Spotify" : "Paused on Spotify"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                if let icon = Self.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 19, height: 19).accessibilityHidden(true)
                }
                SectionLabel(sourceLabel)
            }
            if hasTrack {
                VStack(alignment: .leading, spacing: 3) {
                    if let destination = track.spotifyWebURL {
                        Link(destination: destination) { trackTitle }.buttonStyle(.plain).help("Open this track on Spotify")
                    } else {
                        trackTitle
                    }
                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator:"  ·  "))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text("Spotify streams support Now Playing here. Select Lyrics in Spotify’s playback bar to follow along, or open a local recording for Cadence’s animated styles.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                if !model.playback.canControlTransport && !model.playback.diagnostic.isEmpty {
                    Text(model.playback.diagnostic).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Connect to Spotify").font(.system(size: 26, weight:.semibold)).tracking(-0.8)
                Text(model.playback.diagnostic.isEmpty ? "Checking the desktop player…" : model.playback.diagnostic)
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if !hasTrack || !model.playback.canControlTransport {
                    Button { model.choose(.spotify) } label: { Label(hasTrack ? "Connect controls" : "Reconnect", systemImage:"arrow.clockwise") }
                        .buttonStyle(CapsuleAction())
                }
                Button { model.choose(.local) } label: { Label("Open local audio…", systemImage:"folder") }
                    .buttonStyle(CapsuleAction(primary:hasTrack))
                Button("Try the demo") { model.choose(.demo) }.buttonStyle(CapsuleAction())
            }
        }
        .font(.system(size:12)).frame(maxWidth:480, alignment:.leading)
    }

    private var trackTitle: some View {
        Text(track.title).font(.system(size:30, weight:.semibold)).tracking(-1.0).lineLimit(2)
            .multilineTextAlignment(.leading).foregroundStyle(.white)
    }
}

private struct SpotifyCoverArt: View {
    let image: NSImage
    let destination: URL?
    let size: CGFloat

    var body: some View {
        if let destination {
            Link(destination: destination) { cover }
                .buttonStyle(.plain)
                .accessibilityLabel("View this track on Spotify")
        } else {
            cover
        }
    }

    private var cover: some View {
        Image(nsImage:image).resizable().scaledToFit().frame(width:size, height:size)
    }
}

struct Transport: View {
    @ObservedObject var model: StudioModel
    @State private var drag: Double?
    var body: some View {
        HStack(spacing:12) {
            if model.playback.source == .spotify, let image = model.playback.artwork {
                SpotifyCoverArt(image:image, destination:model.playback.track.spotifyWebURL, size:34)
            } else {
                CoverArt(image:model.playback.artwork).frame(width:34,height:34)
            }
            VStack(alignment:.leading,spacing:3) {
                Text(model.playback.track.title.isEmpty ? "No track" : model.playback.track.title).font(.system(size:12,weight:.semibold))
                Text(model.playback.track.artist).font(.system(size:10)).foregroundStyle(.secondary)
            }.lineLimit(1).frame(minWidth:86,alignment:.leading)
            Divider().frame(height:23)
            HStack(spacing:2) {
                ToolButton(icon:"backward.end.fill",label:"Previous track") { model.playback.previousTrack() }
                Button { model.playback.toggle() } label: { Image(systemName:model.playback.isPlaying ? "pause.fill" : "play.fill").font(.system(size:11)).frame(width:28,height:28).foregroundStyle(.black).background(.white.opacity(0.92),in:Circle()) }.buttonStyle(.plain).accessibilityLabel(model.playback.isPlaying ? "Pause" : "Play")
                ToolButton(icon:"forward.end.fill",label:"Next track") { model.playback.nextTrack() }
            }.disabled(!model.playback.canControlTransport)
            TimelineView(.periodic(from:.now,by:0.15)) { _ in
                let d = max(0.001,model.playback.track.duration), t = drag ?? model.playback.position()
                HStack(spacing:7) {
                    Text(clockText(t))
                    Slider(value:Binding(get:{ min(d,max(0,t)) },set:{ drag = $0 }),in:0...d,onEditingChanged:{ editing in if !editing, let drag { model.playback.seek(to:drag); self.drag = nil } })
                        .controlSize(.mini).disabled(!model.playback.canControlTransport).accessibilityLabel("Track position")
                    Text(clockText(d))
                }.font(.system(size:9,design:.monospaced)).foregroundStyle(.secondary)
            }
            ToolButton(icon:model.playback.isMuted ? "speaker.slash" : "speaker.wave.2",label:"Toggle audio",on:!model.playback.isMuted) { model.playback.setMuted(!model.playback.isMuted) }.disabled(!model.playback.supportsVolume)
            ToolButton(icon:"repeat",label:"Repeat track",on:model.playback.isRepeating) { model.playback.setRepeating(!model.playback.isRepeating) }.disabled(!model.playback.canRepeat)
        }.padding(.horizontal,15).frame(height:54)
    }
}
