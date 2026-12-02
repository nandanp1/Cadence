import SwiftUI

struct Inspector: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab = "Type"
    @State private var name = ""
    static let families = ["System Rounded", "System"] + NSFontManager.shared.availableFontFamilies.sorted()
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack { Text("Customize").font(.title3.bold()); Spacer(); Button { model.inspector = false; dismiss() } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
            Picker("Controls",selection:$tab) { ForEach(["Type","Motion","Lighting","Display"],id:\.self) { Text($0) } }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    switch tab {
                    case "Type":
                        Picker("Font family",selection:$model.prefs.options.fontFamily) { ForEach(Self.families,id:\.self) { Text($0).tag($0) } }
                        control("Font weight", \.weight, 0...1)
                        control("Text scale", \.textScale, 0.55...1.85)
                        control("Character spacing", \.spacing, -0.5...1)
                        colorPicker("Primary type", \.primaryHex)
                        colorPicker("Highlighted type", \.activeHex)
                        colorPicker("Highlight block", \.highlightHex)
                        if model.prefs.style == .conversation { colorPicker("Outgoing bubble", \.bubbleHex) }
                        Toggle("Album-adaptive palette",isOn:$model.prefs.options.adaptivePalette)
                            .disabled(model.playback.source == .spotify)
                        Toggle("Automatic text contrast",isOn:$model.prefs.options.automaticContrast)
                    case "Motion":
                        control("Animation intensity", \.intensity, 0...1.6)
                        control("Transition speed", \.speed, 0.45...1.8)
                        control("Lens distortion", \.distortion, 0...1.6)
                        control("Perspective", \.perspective, 0...1.5)
                        control("Camera movement", \.camera, 0...1.5)
                        control("Motion blur", \.blur, 0...1)
                        control("Bloom", \.bloom, 0...1)
                        control("Glow", \.glow, 0...1)
                        control("Illustration frequency", \.icons, 0...1)
                        control("Rich-card frequency", \.cards, 0...1)
                        Toggle("Message receipts",isOn:$model.prefs.options.receipts)
                        Toggle("Reduce motion",isOn:$model.prefs.options.reducedMotion)
                        Toggle("Use high refresh when available",isOn:$model.prefs.options.highRefresh)
                    case "Lighting":
                        Toggle("Screen perimeter",isOn:$model.prefs.options.edgeEnabled)
                        Toggle("Lighting only",isOn:$model.prefs.options.lightingOnly).onChange(of:model.prefs.options.lightingOnly) { _, value in if value { model.prefs.options.edgeEnabled = true } }
                        Picker("Palette",selection:$model.prefs.options.edgePreset) { ForEach(EdgePreset.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
                        control("Brightness", \.edgeBrightness, 0...1)
                        control("Thickness", \.edgeThickness, 0.5...8)
                    default:
                        DisplayPicker(model:model)
                        BackdropPicker(model: model)
                        control("Background opacity", \.backgroundOpacity, 0...1)
                        control("Horizontal position", \.offsetX, -0.6...0.6)
                        control("Vertical position", \.offsetY, -0.6...0.6)
                        Toggle("Show clock and date",isOn:$model.prefs.showClock)
                        if model.prefs.showClock { Toggle("Large clock",isOn:$model.prefs.largeClock) }
                        Toggle("Hide overlay while paused",isOn:$model.prefs.hidePaused)
                    }
                }.font(.system(size:12)).padding(.vertical,3).padding(.trailing,3)
            }.frame(height:306)
            Divider()
            HStack {
                TextField("Preset name",text:$name).textFieldStyle(.roundedBorder)
                Button("Save") { model.saveLook(name); name = "" }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(18).frame(width:325).preferredColorScheme(.dark).tint(Color.amber)
    }
    func control(_ title: String, _ path: WritableKeyPath<StudioOptions,Double>, _ range: ClosedRange<Double>) -> some View {
        let binding = Binding(get:{model.prefs.options[keyPath:path]},set:{model.prefs.options[keyPath:path] = $0})
        return VStack(spacing:5) { HStack { Text(title); Spacer(); Text(binding.wrappedValue.formatted(.number.precision(.fractionLength(2)))).font(.system(size:10,design:.monospaced)).foregroundStyle(.secondary) }; Slider(value:binding,in:range).controlSize(.small).accessibilityLabel(title) }
    }
    func colorPicker(_ title:String, _ path:WritableKeyPath<StudioOptions,String>) -> some View {
        ColorPicker(title, selection:Binding(get:{Color(hex:model.prefs.options[keyPath:path])},set:{model.prefs.options[keyPath:path] = $0.hexString}), supportsOpacity:false)
    }
}

struct SourceChoices: View {
    @ObservedObject var model: StudioModel
    var body: some View {
        ForEach(MusicSource.allCases) { source in Button(source.rawValue) { model.choose(source) } }
    }
}
struct DisplayPicker: View {
    @ObservedObject var model: StudioModel
    var body: some View {
        Picker("Display",selection:Binding(get:{model.prefs.monitor},set:{model.selectDisplay($0)})) { ForEach(model.screens,id:\.cadenceID) { screen in Text(screen.localizedName).tag(screen.cadenceID) } }.labelsHidden().accessibilityLabel("Presentation display")
    }
}

struct StudioSheetView: View {
    @ObservedObject var model: StudioModel
    let kind: StudioSheet
    let enterFullScreen: () -> Void
    @State private var presetName = ""
    var title:String { switch kind { case .playback:"Playback source"; case .displays:"Display output"; case .diagnostics:"Session diagnostics"; case .setup:"Studio setup"; case .preset:"Save a preset"; case .score:"Lyric score" } }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack { Text(title).font(.system(size:23,weight:.semibold)).tracking(-0.8); Spacer(); ToolButton(icon:"xmark",label:"Close") { model.sheet = nil } }
            switch kind {
            case .playback:
                HStack { Text("Source"); Spacer(); Menu(model.playback.source.rawValue) { SourceChoices(model:model) }.fixedSize() }
                if model.playback.source == .local {
                    Button("Open audio files…") { model.choose(.local) }
                }
                Text(model.playback.diagnostic).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if model.playback.source == .demo || model.playback.source == .local {
                    HStack { Image(systemName:"speaker.wave.2"); Slider(value:Binding(get:{model.playback.volume},set:{model.playback.setVolume($0); model.playback.setMuted(false)}),in:0...1); Text("\(Int(model.playback.volume * 100))%").monospacedDigit() }
                }
                if model.playback.source == .spotify && !model.playback.canControlTransport {
                    Button("Reconnect Spotify") { model.choose(.spotify) }
                }
                Divider()
                HStack {
                    SectionLabel("Lyrics")
                    Spacer()
                    Button(model.lyricStatus) { model.sheet = .score }.disabled(model.document.lines.isEmpty)
                }
                if model.playback.source != .demo {
                    VStack(alignment: .leading, spacing: 5) {
                        Toggle("Automatically look up lyrics on LRCLIB", isOn: $model.prefs.lookup)
                            .onChange(of: model.prefs.lookup) { _, _ in model.refreshLyrics() }
                        Text("Lookups send the song title, artist, album and duration to LRCLIB. Imported scores stay on this Mac.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Estimate missing word timings for this track", isOn: Binding(
                    get: { model.playback.allowsEstimatedTiming },
                    set: { model.playback.setAllowsEstimatedTiming($0); model.refreshLyrics() }
                )).disabled(!model.canImportLyrics)
                HStack { Text("Timing offset"); Spacer(); Text("\(Int(model.prefs.timingOffset)) ms").monospacedDigit() }
                Slider(value:$model.prefs.timingOffset,in:-1000...1000,step:10).accessibilityLabel("Lyric timing correction")
                HStack {
                    Button("Import lyrics…") { model.importLyrics() }.disabled(!model.canImportLyrics)
                    if model.playback.source != .demo && model.lyricStatus != "Imported score" {
                        Button("Look up now") { model.refreshLyrics(remote:true) }.disabled(!model.canLookUpLyrics || model.isLoadingLyrics)
                    }
                    Spacer(); Button("Reset offset") { model.prefs.timingOffset = 0 }
                }
            case .displays:
                LabeledContent("Screen") { DisplayPicker(model:model) }
                BackdropPicker(model: model).pickerStyle(.segmented)
                Toggle("Clock and date",isOn:$model.prefs.showClock)
                Toggle("Float desktop overlay above other windows",isOn:$model.prefs.alwaysOnTop)
                Toggle("Hide desktop overlay while paused",isOn:$model.prefs.hidePaused)
                Toggle("Keep display awake while presenting",isOn:$model.prefs.keepAwake).onChange(of:model.prefs.keepAwake) { _,_ in model.updateActivity() }
                Text("Full screen opens a separate Space in your unlocked session. Press Escape to return.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Desktop overlay") { model.present(immersive:false) }.disabled(!model.canPresentVisualization)
                    FullScreenPresentationButton(model: model, onEnter: enterFullScreen)
                    if model.panels[model.prefs.monitor]?.immersive == false {
                        Button("Hide overlay") { model.removePresentation(model.prefs.monitor) }
                    }
                }
            case .diagnostics:
                TimelineView(.periodic(from:.now,by:0.25)) { _ in
                    Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:9) {
                        row("Provider",model.playback.source.rawValue); row("Track",model.playback.track.title)
                        row("Transport",model.playback.isPlaying ? "Playing" : "Paused / stopped")
                        row("Playhead",String(format:"%.3f s / %.3f s",model.playback.position(),model.playback.track.duration))
                        row("Lyrics",model.lyricStatus); row("Synchronization",model.document.lines.isEmpty && model.document.quality != .instrumental ? "No lyric score" : model.document.quality.label)
                        row("Score","\(model.document.lines.count) lines · \(model.document.words.count) word cues")
                        row("Offset","\(Int(model.prefs.timingOffset)) ms")
                        row("Last clock residual",String(format:"%+.1f ms",model.playback.lastDriftMS))
                    }
                }
                Divider()
                Text(model.playback.diagnostic).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if !model.lyricError.isEmpty { Text(model.lyricError).foregroundStyle(Color.amber).font(.caption) }
            case .setup:
                LabeledContent("Music source") { Menu(model.playback.source.rawValue) { SourceChoices(model:model) }.fixedSize() }
                Text("Local audio and the demo run on this Mac. Selecting Spotify or Music may request macOS Automation access to the running player.").font(.caption).foregroundStyle(.secondary)
                if model.playback.source == .spotify {
                    Text("Cadence follows Spotify’s playback position. It can look up lyrics using song metadata on LRCLIB or use a lyric file you import in Playback.").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Style",selection:$model.prefs.style) { ForEach(MotionStyle.allCases) { Text($0.rawValue).tag($0) } }
                LabeledContent("Display") { DisplayPicker(model:model) }
                Button("Finish setup") { model.prefs.configured = true; model.sheet = nil }.buttonStyle(CapsuleAction(primary:true))
            case .score:
                HStack { Text(model.document.quality.label); Spacer(); Text(model.lyricStatus).foregroundStyle(.secondary) }.font(.caption)
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        ForEach(Array(model.document.lines.enumerated()),id:\.offset) { _, line in
                            if model.document.quality == .plain { Text(line.text).textSelection(.enabled) }
                            else {
                                Button { model.playback.seek(to:line.start) } label: {
                                    HStack(alignment:.firstTextBaseline) { Text(clockText(line.start)).font(.system(size:10,design:.monospaced)).foregroundStyle(Color.amber); Text(line.text).multilineTextAlignment(.leading) }
                                }.buttonStyle(.plain).disabled(!model.playback.canControlTransport)
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxHeight:360)
                if model.document.quality == .plain || model.document.quality == .line {
                    Button("Estimate word timings") { model.playback.setAllowsEstimatedTiming(true); model.refreshLyrics(); model.sheet = nil }
                }
            case .preset:
                TextField("Preset name",text:$presetName).textFieldStyle(.roundedBorder)
                Button("Save preset") { model.saveLook(presetName); model.sheet = nil }.disabled(presetName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:430).font(.callout).preferredColorScheme(.dark).tint(Color.amber)
    }
    func row(_ key:String,_ value:String) -> some View { GridRow { Text(key).foregroundStyle(.secondary); Text(value).textSelection(.enabled).lineLimit(3) } }
}

private struct BackdropPicker: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        Picker("Backdrop", selection: Binding(get: {
            model.playback.source == .spotify && model.prefs.backdrop == .artwork ? .ink : model.prefs.backdrop
        }, set: { model.prefs.backdrop = $0 })) {
            ForEach(Backdrop.allCases.filter { $0 != .artwork || model.playback.source != .spotify }, id: \.self) {
                Text($0.rawValue).tag($0)
            }
        }
    }
}
