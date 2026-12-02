import SwiftUI

struct Sidebar: View {
    @ObservedObject var model: StudioModel
    @State private var step = 0
    var body: some View {
        VStack(alignment:.leading, spacing:0) {
            HStack(spacing:8) {
                CadenceMark().fill(Color.black).frame(width:26,height:26).background(Color.amber,in:RoundedRectangle(cornerRadius:7))
                Text("Cadence").font(.system(size:23,weight:.bold)).tracking(-1.45)
            }.padding(.leading,8).padding(.bottom,32)
            SectionLabel("Workspace").padding(.horizontal,9).padding(.bottom,9)
            ForEach(StudioSection.allCases,id:\.self) { section in
                Button { model.section = section } label: {
                    HStack(spacing:10) {
                        Image(systemName:section.icon).font(.system(size:13)).frame(width:17)
                        Text(section.rawValue).font(.system(size:12,weight:model.section == section ? .semibold : .regular))
                        Spacer()
                        if section == .favorites && !model.prefs.favorites.isEmpty { Text("\(model.prefs.favorites.count)").font(.caption2).foregroundStyle(.secondary) }
                    }.padding(.horizontal,10).frame(height:33).background(model.section == section ? Color.amber.opacity(0.10) : .clear,in:RoundedRectangle(cornerRadius:7))
                }.buttonStyle(.plain).foregroundStyle(model.section == section ? Color.amber : Color.white.opacity(0.65)).padding(.vertical,1)
            }
            SectionLabel("Session").padding(.horizontal,9).padding(.top,25).padding(.bottom,8)
            sidebarAction("waveform", "Playback") { model.sheet = .playback }
            sidebarAction("display.2", "Displays") { model.sheet = .displays }
            sidebarAction("stethoscope", "Diagnostics") { model.sheet = .diagnostics }
            Spacer()
            if !model.prefs.configured {
                VStack(alignment:.leading,spacing:9) {
                    HStack { SectionLabel("Quick setup"); Spacer(); Text("\(step+1)/3").font(.system(size:9,design:.monospaced)).foregroundStyle(.secondary) }
                    if step == 0 {
                        Text("Music source").font(.system(size:12,weight:.medium))
                        Menu(model.playback.source.rawValue) { SourceChoices(model:model) }.menuStyle(.borderlessButton)
                    } else if step == 1 {
                        Text("Starting style").font(.system(size:12,weight:.medium))
                        Picker("Style",selection:$model.prefs.style) { ForEach(MotionStyle.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden()
                    } else {
                        Text("Presentation display").font(.system(size:12,weight:.medium))
                        DisplayPicker(model:model)
                    }
                    HStack {
                        Button("Skip") { model.prefs.configured = true }.foregroundStyle(.secondary)
                        Spacer()
                        Button(step < 2 ? "Next →" : "Done") { if step < 2 { step += 1 } else { model.prefs.configured = true } }.foregroundStyle(Color.amber)
                    }.buttonStyle(.plain).font(.system(size:11,weight:.medium))
                }.padding(11).background(.white.opacity(0.035),in:RoundedRectangle(cornerRadius:8)).overlay { RoundedRectangle(cornerRadius:8).strokeBorder(.white.opacity(0.09)) }.padding(.bottom,16)
            }
            Divider().opacity(0.55)
            Button { model.sheet = .displays } label: {
                HStack(spacing:8) {
                    Image(systemName:"display").foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:3) {
                        Text(model.monitorName).lineLimit(1).font(.system(size:10,weight:.medium))
                        Text(model.panels[model.prefs.monitor].map { $0.immersive ? "Full screen" : "Desktop overlay" } ?? "Preview only")
                            .font(.system(size:9)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName:"chevron.up.chevron.down").font(.system(size:8)).foregroundStyle(.secondary)
                }.padding(.horizontal,4)
            }.buttonStyle(.plain).padding(.top,12)
        }.padding(.horizontal,12).padding(.top,22).padding(.bottom,16).background(Color(red:0.061,green:0.062,blue:0.068))
    }
    func sidebarAction(_ icon: String,_ title:String, action: @escaping () -> Void) -> some View {
        Button(action:action) { HStack(spacing:10) { Image(systemName:icon).frame(width:17); Text(title); Spacer() }.padding(.horizontal,10).frame(height:32).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.63)).font(.system(size:12))
    }
}

@MainActor
enum GalleryPreview {
    static func usesDemo(in model: StudioModel) -> Bool {
        model.document.lines.isEmpty && !model.galleryDemoDocument.lines.isEmpty
    }

    static func document(for model: StudioModel) -> LyricDocument {
        if model.document.lines.isEmpty { return model.galleryDemoDocument }
        return model.document
    }
}

struct GalleryScoreLabel: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        if GalleryPreview.usesDemo(in: model) {
            Label("After Hours demo", systemImage: "music.note")
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .help("Gallery previews use Cadence Studio’s bundled score.")
        }
    }
}

struct StyleTile: View {
    @ObservedObject var model: StudioModel
    let style: MotionStyle, height: CGFloat
    @State private var hover = false
    @State private var anchor = ProcessInfo.processInfo.systemUptime
    private var start: Double {
        let doc = GalleryPreview.document(for: model)
        let candidate = style == .conversation || style == .maps ? 4 : style == .codestyle || style == .constellation ? 2 : 1
        guard !doc.lines.isEmpty else { return 0 }
        let line = doc.lines[min(candidate,doc.lines.count-1)]
        return line.words.dropFirst().first?.start ?? line.start
    }
    var body: some View {
        Button {
            model.style(style)
            if model.section != .studio { model.section = .studio }
        } label: {
            VStack(alignment:.leading,spacing:7) {
                ZStack(alignment:.topTrailing) {
                    Color.black
                    CadenceSurface(scene:RenderScene(document:GalleryPreview.document(for: model),style:style),options:tileOptions,animated:hover,position:{
                        guard hover else { return start }
                        let duration = GalleryPreview.usesDemo(in: model) ? PlaybackTrack.demo.duration : model.playback.track.duration
                        return min(duration, start + ProcessInfo.processInfo.systemUptime - anchor)
                    }).allowsHitTesting(false)
                    if model.prefs.style == style {
                        Image(systemName:"checkmark").font(.system(size:8,weight:.bold)).foregroundStyle(.black).frame(width:15,height:15).background(Color.amber,in:Circle()).padding(7)
                    }
                }.frame(height:height).clipShape(RoundedRectangle(cornerRadius:8)).overlay { RoundedRectangle(cornerRadius:8).strokeBorder(model.prefs.style == style ? Color.amber.opacity(0.9) : .white.opacity(0.13),lineWidth:model.prefs.style == style ? 1.5 : 1) }
                Text(style.rawValue).font(.system(size:11,weight:.semibold)).lineLimit(1).foregroundStyle(model.prefs.style == style ? .white : .white.opacity(0.77))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { inside in if inside { anchor = ProcessInfo.processInfo.systemUptime }; hover = inside }.accessibilityLabel("Preview " + style.rawValue)
    }
    var tileOptions: StudioOptions {
        var options = model.resolved(model.prefs.options)
        options.edgeEnabled = false; options.lightingOnly = false; options.backgroundOpacity = 1; options.textScale = style == .conversation ? 1.14 : 1.24
        return options
    }
}

struct GalleryPage: View {
    @ObservedObject var model: StudioModel
    @State private var category = "All"
    var items: [MotionStyle] {
        MotionStyle.allCases.filter { (model.section != .favorites || model.prefs.favorites.contains($0)) && (category == "All" || category == $0.category) }
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                if model.section == .presets {
                    Button { model.sheet = .preset } label: { Label("Save current look",systemImage:"plus") }.buttonStyle(CapsuleAction())
                    if model.prefs.looks.isEmpty { empty("bookmark","No saved presets","Save a style and its current settings to recall them here.") }
                    ForEach(model.prefs.looks) { look in
                        HStack {
                            Image(systemName:"bookmark.fill").foregroundStyle(Color.amber)
                            VStack(alignment:.leading) { Text(look.name); Text(look.style.rawValue).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Button("Load") { model.prefs.style = look.style; model.prefs.options = look.options; model.section = .studio }.buttonStyle(CapsuleAction())
                            ToolButton(icon:"trash",label:"Delete preset") { model.prefs.looks.removeAll { $0.id == look.id } }
                        }.padding(12).background(Color.panelBG,in:RoundedRectangle(cornerRadius:9))
                    }
                } else {
                    HStack(spacing:6) {
                        ForEach(["All","Typography","Interfaces","Spatial"],id:\.self) { name in
                            Button(name) { category = name }.buttonStyle(.plain).font(.system(size:12,weight:.medium)).padding(.horizontal,12).padding(.vertical,6).foregroundStyle(category == name ? Color.amber : .secondary).background(category == name ? Color.amber.opacity(0.1) : .clear,in:Capsule())
                        }
                        Spacer(); GalleryScoreLabel(model:model); Text("\(items.count) styles").font(.caption).foregroundStyle(.secondary)
                    }
                    if items.isEmpty { empty("heart","No styles here yet","Use the heart beside a style in the studio to add it to Favorites.") }
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:178,maximum:320),spacing:14)],alignment:.leading,spacing:20) {
                        ForEach(items) { StyleTile(model:model,style:$0,height:114) }
                    }
                }
            }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    func empty(_ symbol:String, _ name:String, _ detail:String) -> some View {
        ContentUnavailableView { Label(name,systemImage:symbol) } description: { Text(detail) }.frame(maxWidth:.infinity,minHeight:220)
    }
}
