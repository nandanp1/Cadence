import AppKit
import SwiftUI

@MainActor protocol PresentationWindow: NSWindow {
    var immersive: Bool { get }
}

final class PresentationPanel: NSPanel, PresentationWindow {
    let immersive = false
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ImmersiveWindow: NSWindow, PresentationWindow, NSWindowDelegate {
    let immersive = true
    var didClose: (() -> Void)?
    private enum Phase { case ready, entering, fullScreen, exiting, closed }
    private var phase = Phase.ready
    private var dismissAfterEntry = false

    init(on screen: NSScreen) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Cadence Full Screen"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        tabbingMode = .disallowed
        collectionBehavior = [.fullScreenPrimary, .fullScreenDisallowsTiling]
        isOpaque = true
        backgroundColor = .black
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        setFrame(screen.visibleFrame, display: false)
        delegate = self
    }

    func enter() {
        guard phase == .ready else { return }
        phase = .entering
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        toggleFullScreen(nil)
    }

    func dismiss() {
        switch phase {
        case .ready: close()
        case .entering: dismissAfterEntry = true
        case .fullScreen:
            phase = .exiting
            toggleFullScreen(nil)
        case .exiting, .closed: break
        }
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if phase == .ready { return true }
        dismiss()
        return false
    }

    func windowWillEnterFullScreen(_ notification: Notification) { phase = .entering }

    func windowDidEnterFullScreen(_ notification: Notification) {
        phase = .fullScreen
        if dismissAfterEntry {
            Task { @MainActor [weak self] in self?.dismiss() }
        }
    }

    func windowWillExitFullScreen(_ notification: Notification) { phase = .exiting }
    func windowDidExitFullScreen(_ notification: Notification) { close() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { close() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { close() }

    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideMenuBar, .autoHideDock]
    }

    func windowWillClose(_ notification: Notification) {
        phase = .closed
        didClose?()
        didClose = nil
    }
}

extension StudioModel {
    func present(immersive: Bool) {
        guard canPresentVisualization else { message("Play a song in the selected music source to present its visualization."); return }
        guard let screen else { message("Choose a connected display."); return }
        let id = screen.cadenceID
        let window = preparePresentation(on: screen, immersive: immersive)
        if let fullScreen = window as? ImmersiveWindow {
            // AppKit finishes leaving the previous Space before entering a replacement.
            if retiringImmersive[id] == nil { fullScreen.enter() }
        } else {
            refreshVisibility(playing: playback.isPlaying)
            message("Applied to " + screen.localizedName + (profile.hidePaused && !playback.isPlaying ? " · hidden while paused" : ""))
        }
        updateActivity()
    }

    func preparePresentation(on screen: NSScreen, immersive: Bool) -> any PresentationWindow {
        let id = screen.cadenceID
        let applied = profile
        prefs.profiles[id] = applied
        if let existing = panels[id], existing.immersive != immersive { removePresentation(id) }
        let window: any PresentationWindow
        if let existing = panels[id] {
            window = existing
        } else if immersive {
            let fullScreen = ImmersiveWindow(on: screen)
            fullScreen.didClose = { [weak self, weak fullScreen] in
                guard let self, let fullScreen else { return }
                if panels[id] === fullScreen {
                    panels[id] = nil
                    presented.remove(id)
                }
                if retiringImmersive[id] === fullScreen {
                    retiringImmersive[id] = nil
                    if let replacement = panels[id] as? ImmersiveWindow {
                        Task { @MainActor [weak self, weak replacement] in
                            guard let self, let replacement, panels[id] === replacement else { return }
                            replacement.enter()
                        }
                    }
                }
                updateActivity()
            }
            window = fullScreen
        } else {
            let overlay = PresentationPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            overlay.isFloatingPanel = true
            overlay.isReleasedWhenClosed = false
            overlay.becomesKeyOnlyIfNeeded = true
            overlay.hidesOnDeactivate = false
            overlay.isOpaque = false
            overlay.backgroundColor = .clear
            overlay.hasShadow = false
            overlay.title = "Cadence desktop"
            overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            overlay.ignoresMouseEvents = true
            overlay.setFrame(screen.frame, display: false)
            window = overlay
        }
        if let overlay = window as? PresentationPanel {
            overlay.level = applied.alwaysOnTop ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
        let view = PresentationView(model: self, profile: applied, immersive: immersive, displayID: id)
        if let host = window.contentView as? NSHostingView<PresentationView> {
            host.rootView = view
        } else {
            window.contentView = NSHostingView(rootView: view)
        }
        panels[id] = window
        presented.insert(id)
        return window
    }

    func removePresentation(_ id: String) {
        guard let window = panels.removeValue(forKey: id) else { return }
        presented.remove(id)
        if let fullScreen = window as? ImmersiveWindow {
            // Keep the window and its delegate alive through the asynchronous Space transition.
            if retiringImmersive[id] == nil { retiringImmersive[id] = fullScreen }
            fullScreen.dismiss()
        } else {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        updateActivity()
    }

    func refreshVisibility(playing: Bool) {
        for (id, window) in panels where !window.immersive {
            if !canPresentVisualization || (!playing && (prefs.profiles[id]?.hidePaused ?? true)) { window.orderOut(nil) }
            else if !window.isVisible { window.orderFrontRegardless() }
        }
        updateActivity()
    }
}

struct PresentationView: View {
    @ObservedObject var model: StudioModel
    let profile: DisplayProfile, immersive: Bool, displayID: String
    private var usesArtwork: Bool {
        profile.backdrop == .artwork && model.playback.source != .spotify
    }
    var options: StudioOptions {
        var options = model.resolved(profile.options)
        if profile.backdrop == .wallpaper { options.backgroundOpacity = immersive ? 1 : 0 }
        if usesArtwork { options.backgroundOpacity *= 0.36 }
        return options
    }
    var body: some View {
        ZStack {
            if immersive { Color.black }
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
                FullScreenExitControl { model.removePresentation(displayID) }
            }
        }.ignoresSafeArea().preferredColorScheme(.dark)
    }
}

private struct FullScreenExitControl: View {
    let exit: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var visible = true
    @State private var overButton = false
    @State private var hideAt = ContinuousClock.now
    @State private var hideTask: Task<Void, Never>?

    private var showsButton: Bool { visible || overButton || focused || voiceOver }

    private func reveal() {
        visible = true
        hideAt = .now.advanced(by: .seconds(2.5))
        guard hideTask == nil else { return }
        hideTask = Task { @MainActor in
            do {
                while ContinuousClock.now < hideAt {
                    try await ContinuousClock().sleep(until: hideAt)
                }
                visible = false
                hideTask = nil
            } catch { }
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            Button(action: exit) { Label("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") }
                .buttonStyle(CapsuleAction())
                .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8))
                .focused($focused).help("Exit Full Screen (Esc)")
                .onHover { overButton = $0 }
                .opacity(showsButton ? 1 : 0).allowsHitTesting(showsButton)
                .padding(24)
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in if case .active = phase { reveal() } }
        .onAppear { reveal() }
        .onDisappear { hideTask?.cancel(); hideTask = nil }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showsButton)
    }
}
