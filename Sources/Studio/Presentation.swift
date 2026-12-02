import AppKit
import SwiftUI

final class PresentationPanel: NSPanel {
    var immersive = false
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

extension StudioModel {
    func present(immersive: Bool) {
        guard canPresentVisualization else { message("Play a song in the selected music source to present its visualization."); return }
        guard let screen else { message("Choose a connected display."); return }
        let id = screen.cadenceID
        let applied = profile
        prefs.profiles[id] = applied
        let panel = panels[id] ?? PresentationPanel(contentRect:screen.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.immersive = immersive
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.title = immersive ? "Cadence immersive" : "Cadence desktop"
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.level = immersive || applied.alwaysOnTop ? .floating : NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.ignoresMouseEvents = !immersive
        panel.setFrame(screen.frame, display:true)
        panel.contentView = NSHostingView(rootView:PresentationView(model:self,profile:applied,immersive:immersive,displayID:id))
        panels[id] = panel
        presented.insert(id)
        refreshVisibility(playing:playback.isPlaying)
        if !immersive { message("Applied to " + screen.localizedName + (applied.hidePaused && !playback.isPlaying ? " · hidden while paused" : "")) }
    }
    func removePresentation(_ id:String) {
        if let panel = panels.removeValue(forKey:id) { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        presented.remove(id)
        updateActivity()
    }
    func refreshVisibility(playing:Bool) {
        for (id,panel) in panels {
            if !canPresentVisualization || (!playing && (prefs.profiles[id]?.hidePaused ?? true)) { panel.orderOut(nil) }
            else if !panel.isVisible { panel.orderFrontRegardless() }
        }
        updateActivity()
    }
}

struct PresentationView: View {
    @ObservedObject var model: StudioModel
    let profile: DisplayProfile, immersive: Bool, displayID: String
    @State private var hover = false
    private var usesArtwork: Bool {
        profile.backdrop == .artwork && model.playback.source != .spotify
    }
    var options: StudioOptions {
        var options = model.resolved(profile.options)
        if profile.backdrop == .wallpaper { options.backgroundOpacity = 0 }
        if usesArtwork { options.backgroundOpacity *= 0.36 }
        return options
    }
    var body: some View {
        ZStack {
            if !profile.options.lightingOnly, usesArtwork, let image = model.playback.artwork {
                GeometryReader { proxy in Image(nsImage:image).resizable().scaledToFill().frame(width:proxy.size.width,height:proxy.size.height).clipped().blur(radius:18).overlay(Color.black.opacity(0.42)) }
            }
            CadenceSurface(scene:RenderScene(document:model.document,style:profile.style),options:options,animated:model.playback.isPlaying, energy:{model.playback.analysis?.pulse(at:$0) ?? 0},position:{model.playhead()})
            if profile.clock {
                VStack(spacing:4) {
                    TimelineView(.periodic(from:.now,by:1)) { timeline in
                        Text(timeline.date,format:.dateTime.weekday(.wide).month(.wide).day()).font(.system(size:profile.largeClock ? 23 : 15,weight:.medium))
                        Text(timeline.date,format:.dateTime.hour().minute()).font(.system(size:profile.largeClock ? 82 : 48,weight:.semibold,design:.rounded)).monospacedDigit().tracking(-2)
                    }
                    Spacer()
                }.foregroundStyle(.white).shadow(color:.black.opacity(0.45),radius:4).padding(.top,46)
            }
            if immersive {
                VStack { Spacer(); HStack { Spacer(); Button { model.removePresentation(displayID) } label: { Label("Exit immersive",systemImage:"arrow.down.right.and.arrow.up.left") }.buttonStyle(CapsuleAction()).opacity(hover ? 1 : 0.18) }.padding(20) }
            }
        }.ignoresSafeArea().preferredColorScheme(.dark).onHover { hover = $0 }
    }
}
