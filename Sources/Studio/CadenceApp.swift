import AppKit
import SwiftUI

final class CadenceDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct CadenceApp: App {
    @NSApplicationDelegateAdaptor(CadenceDelegate.self) private var delegate
    @StateObject private var model = StudioModel()
    var body: some Scene {
        Window("Cadence", id:"studio") {
            StudioView(model:model).background(WindowSetup())
                #if DEBUG
                .task { await WindowFrameProbe.runIfRequested(model); await SessionCapture.runIfRequested(model) }
                #endif
        }
        .defaultSize(width:1140,height:800)
        .windowToolbarStyle(.unifiedCompact(showsTitle:false))
        .commands {
            CommandGroup(after:.newItem) {
                Button("Open audio…") { model.choose(.local) }.keyboardShortcut("o")
                Button("Import lyrics…") { model.importLyrics() }.keyboardShortcut("i",modifiers:[.command,.shift]).disabled(!model.canImportLyrics)
            }
            CommandMenu("Playback") {
                Button(model.playback.isPlaying ? "Pause" : "Play") { model.playback.toggle() }.keyboardShortcut(" ",modifiers:[]).disabled(!model.playback.canControlTransport)
                Button("Next style") { model.step(1) }.keyboardShortcut("]",modifiers:.command)
                Button("Previous style") { model.step(-1) }.keyboardShortcut("[",modifiers:.command)
                Divider()
                Button("Apply to desktop") { model.present(immersive:false) }.keyboardShortcut(.return,modifiers:.command).disabled(!model.canPresentVisualization)
                FullScreenPresentationButton(model: model)
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                Button("Stop all presentations") { for id in Array(model.presented) { model.removePresentation(id) } }.keyboardShortcut(".",modifiers:[.command,.shift])
            }
        }
        MenuBarExtra {
            CadenceMenu(model:model)
        } label: {
            Image(systemName:"waveform.path").accessibilityLabel("Cadence")
        }
        Settings { Inspector(model:model) }
    }
}
struct WindowSetup: NSViewRepresentable {
    func makeNSView(context:Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.backgroundColor = NSColor(red:0.071,green:0.072,blue:0.079,alpha:1)
            window.tabbingMode = .disallowed
            window.setAccessibilityTitle("Cadence motion studio")
        }
        return view
    }
    func updateNSView(_ nsView:NSView,context:Context) {}
}

struct CadenceMenu: View {
    @ObservedObject var model: StudioModel
    @Environment(\.openWindow) private var openWindow
    func show(_ sheet:StudioSheet? = nil) {
        openWindow(id:"studio")
        NSApp.activate(ignoringOtherApps:true)
        model.sheet = sheet
    }
    var body: some View {
        Text(model.playback.track.title + " · " + model.playback.track.artist)
        Button("Open Motion Studio") { show() }
        Button(model.playback.isPlaying ? "Pause" : "Play") { model.playback.toggle() }.disabled(!model.playback.canControlTransport)
        Divider()
        let hasOverlay = model.panels[model.prefs.monitor]?.immersive == false
        Button(hasOverlay ? "Hide desktop overlay" : "Show desktop overlay") {
            if hasOverlay { model.removePresentation(model.prefs.monitor) }
            else { model.present(immersive:false) }
        }.disabled(!hasOverlay && !model.canPresentVisualization)
        FullScreenPresentationButton(model: model)
        Menu("Favorite styles") {
            if model.prefs.favorites.isEmpty { Text("Add a favorite in the studio") }
            ForEach(MotionStyle.allCases.filter { model.prefs.favorites.contains($0) }) { style in
                Button(style.rawValue) { model.style(style); if model.presented.contains(model.prefs.monitor) { model.present(immersive:model.panels[model.prefs.monitor]?.immersive ?? false) } }
            }
        }
        Menu("Display") {
            ForEach(model.screens,id:\.cadenceID) { screen in Button { model.selectDisplay(screen.cadenceID) } label: { if screen.cadenceID == model.prefs.monitor { Label(screen.localizedName,systemImage:"checkmark") } else { Text(screen.localizedName) } } }
        }
        Menu("Text size") {
            ForEach([0.75,1.0,1.25,1.5],id:\.self) { size in Button("\(Int(size*100))%") { model.prefs.options.textScale = size; if model.presented.contains(model.prefs.monitor) { model.present(immersive:model.panels[model.prefs.monitor]?.immersive ?? false) } } }
        }
        Toggle("Keep display awake",isOn:$model.prefs.keepAwake).onChange(of:model.prefs.keepAwake) { _,_ in model.updateActivity() }
        Divider()
        Button("Session diagnostics…") { show(.diagnostics) }
        Button("Studio setup…") { show(.setup) }
        SettingsLink { Text("Settings…") }.keyboardShortcut(",")
        Divider()
        Button("Quit Cadence") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
