import AppKit
import MetalKit
import SwiftUI

struct CadenceSurface: NSViewRepresentable {
    let scene: RenderScene
    let options: StudioOptions
    var animated = true
    var energy: (@MainActor (Double) -> Double)? = nil
    let position: @MainActor () -> Double

    func makeNSView(context: Context) -> LiveStage {
        let view = LiveStage(frame: .zero, device: StageGPU.shared?.device)
        view.configure(scene, options, animated, energy, position)
        return view
    }
    func updateNSView(_ view: LiveStage, context: Context) {
        view.configure(scene, options, animated, energy, position)
    }
    static func dismantleNSView(_ nsView: LiveStage, coordinator: ()) {
        nsView.isPaused = true
        nsView.position = nil
    }
}

@MainActor
final class LiveStage: MTKView, MTKViewDelegate {
    private var scene: RenderScene?
    private var options = StudioOptions()
    fileprivate var position: (@MainActor () -> Double)?
    private var energy: (@MainActor (Double) -> Double)?
    private var wantsMotion = true
    private var observer: NSObjectProtocol?
    private var lastSample = -Double.greatestFiniteMagnitude
    private var frameCost = 0.0
    private var measuredFrames = 0
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColorMake(0,0,0,0)
        layer?.isOpaque = false
        framebufferOnly = true
        isPaused = true
        enableSetNeedsDisplay = false
        delegate = self
    }
    required init(coder: NSCoder) { fatalError("Cadence creates its Metal views programmatically") }

    func configure(_ next: RenderScene, _ settings: StudioOptions, _ animated: Bool, _ energy: (@MainActor (Double) -> Double)?, _ callback: @escaping @MainActor () -> Double) {
        let changed = scene?.document.id != next.document.id || scene?.style != next.style || options != settings
        scene = next; options = settings; wantsMotion = animated; self.energy = energy; position = callback
        if changed { lastSample = -Double.greatestFiniteMagnitude }
        updateVisibility()
        if !animated && window != nil && (changed || callback() != lastSample) { draw() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let window {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateVisibility() }
            }
        } else { observer = nil }
        lastSample = -Double.greatestFiniteMagnitude
        updateVisibility()
    }
    override func viewDidHide() { super.viewDidHide(); updateVisibility() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateVisibility() }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        lastSample = -Double.greatestFiniteMagnitude
    }
    private func updateVisibility() {
        let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
        isPaused = !(visible && wantsMotion)
        if visible && !wantsMotion && lastSample < -1 { draw() }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        lastSample = -Double.greatestFiniteMagnitude
        if isPaused && window != nil { setNeedsDisplay(bounds) }
    }
    func draw(in view: MTKView) {
        guard let scene, let position, let gpu = StageGPU.shared, drawableSize.width > 0, drawableSize.height > 0 else { return }
        let t = position()
        // Paused transports keep receiving authoritative observations. Reuse their last drawable.
        guard t != lastSample else { return }
        let start = CACurrentMediaTime()
        guard let drawable = currentDrawable, let pass = currentRenderPassDescriptor,
              let buffer = gpu.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let screen = window?.screen
        var notch = CGSize.zero
        if let screen, screen.safeAreaInsets.top > 0, let window, abs(bounds.width-screen.frame.width)<3,
           abs(window.frame.maxY-screen.frame.maxY)<3, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let scale = drawableSize.width/max(1,bounds.width)
            notch = CGSize(width: (right.minX-left.maxX)*scale,height: screen.safeAreaInsets.top*scale)
        }
        buffer.label = "Cadence • " + scene.style.rawValue
        var frameOptions = options
        if let energy { frameOptions.audioEnergy = energy(t) }
        gpu.draw(encoder: encoder, size: drawableSize, scene: scene, options: frameOptions, time: t, notch: notch)
        encoder.endEncoding()
        #if DEBUG
        if wantsMotion && bounds.width > 550, let probe = WindowFrameProbe.shared {
            let style = scene.style.rawValue
            drawable.addPresentedHandler { presented in probe.append(style:style, at:presented.presentedTime) }
        }
        #endif
        buffer.present(drawable)
        buffer.commit()
        lastSample = t
        frameCost += CACurrentMediaTime() - start
        measuredFrames += 1
        if measuredFrames >= 90 {
            let refresh = options.highRefresh && !options.reducedMotion ? min(120, max(60, screen?.maximumFramesPerSecond ?? 60)) : 60
            let cpu = frameCost/Double(measuredFrames)
            let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            let target = hot || cpu > 0.016 ? 30 : cpu > 0.008 ? 60 : refresh
            if preferredFramesPerSecond != target { preferredFramesPerSecond = target }
            measuredFrames = 0
            frameCost = 0
        }
    }
}
