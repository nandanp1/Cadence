import AppKit
import MetalKit
import SwiftUI
import QuartzCore
import os

private struct StageUniform {
    var canvas: Ink
    var edge: Ink
    var base: Ink
    var light: Ink
    var secondary: Ink
    var notch: Ink
}

struct MarkUniform {
    var box: Ink
    var ink: Ink
    var shape: Ink
    var motion: Ink
    var finish: Ink
    var optics: Ink
}

@MainActor
final class StageGPU {
    static let shared: StageGPU? = {
        do { return try StageGPU() } catch {
            Logger(subsystem: "Cadence", category: "Metal").error("Renderer unavailable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }()
    let device: MTLDevice
    let queue: MTLCommandQueue
    let backdrop: MTLRenderPipelineState
    let marks: MTLRenderPipelineState
    let type: Typography
    let solid: MTLTexture
    private var plans: [UUID: ScorePlan] = [:]

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw CocoaError(.featureUnsupported)
        }
        self.device = device
        self.queue = queue
        let library: MTLLibrary
        if let source = Bundle.main.url(forResource: "CadenceShaders", withExtension: "metal") {
            library = try device.makeLibrary(source: String(contentsOf: source, encoding: .utf8), options: nil)
        } else if let bundled = device.makeDefaultLibrary() {
            library = bundled
        } else { throw CocoaError(.fileNoSuchFile) }
        func make(_ vertex: String, _ fragment: String, blend: Bool) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: vertex)
            desc.fragmentFunction = library.makeFunction(name: fragment)
            let attachment = desc.colorAttachments[0]!
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = blend
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: desc)
        }
        backdrop = try make("stageVertex", "stageFragment", blend: false)
        marks = try make("markVertex", "markFragment", blend: true)
        type = Typography(device)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1, height: 1, mipmapped: false)
        guard let solid = device.makeTexture(descriptor: descriptor) else { throw CocoaError(.featureUnsupported) }
        var byte: UInt8 = 255
        solid.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel: 0, withBytes: &byte, bytesPerRow: 1)
        self.solid = solid
    }

    func plan(_ document: LyricDocument) -> ScorePlan {
        if let plan = plans[document.id] { return plan }
        if plans.count > 7 { plans.removeAll(keepingCapacity: true) }
        let plan = ScorePlan(document)
        plans[document.id] = plan
        return plan
    }

    func draw(encoder: MTLRenderCommandEncoder, size: CGSize, scene: RenderScene, options: StudioOptions, time: Double,
              notch: CGSize = .zero) {
        let scale = min(size.width / 1000, size.height / 620)
        guard scale > 0 else { return }
        let w = size.width / scale, h = size.height / scale
        let plan = plan(scene.document)
        let sample = scene.document.sample(at: time)
        let accent = pigment(options.highlightHex)
        let color: (Ink, Ink)
        switch options.edgePreset {
        case .crimson: color = (pigment("#FF1C49"), pigment("#BB1E6E"))
        case .iceBlue: color = (pigment("#69E9FF"), pigment("#4975FF"))
        case .aurora: color = (pigment("#48E0BC"), pigment("#9C6CFF"))
        case .sunset: color = (pigment("#FF9B48"), pigment("#E93690"))
        case .monochrome: color = (pigment("#DDDDDD"), pigment("#AAAAAA"))
        case .albumAdaptive: color = (options.albumAccentHex.map { pigment($0) } ?? accent, pigment(options.albumPrimaryHex ?? options.primaryHex))
        }
        let pulse = max(options.audioEnergy, sample.wordIndex == nil ? 0 : exp(-sample.wordProgress * 6))
        var frame = StageUniform(canvas: Ink(Float(w), Float(h), Float(unit(pulse)), Float(time)),
                                 edge: Ink(Float(options.edgeEnabled || options.lightingOnly ? options.edgeBrightness : 0),
                                           Float(max(0.7,options.edgeThickness)), options.reducedMotion ? 0 : 1,
                                           Float(options.lightingOnly ? 0 : unit(options.backgroundOpacity))),
                                 base: pigment("#070709"), light: color.0, secondary: color.1,
                                 notch: Ink(Float(notch.width / scale / 2), Float(notch.height / scale),
                                            notch == .zero ? 0 : 1, scene.style == .constellation ? 1 : 0))
        encoder.setRenderPipelineState(backdrop)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<StageUniform>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        guard !options.lightingOnly else { return }
        encoder.setRenderPipelineState(marks)
        encoder.setVertexBytes(&frame, length: MemoryLayout<StageUniform>.stride, index: 0)
        let p = StagePainter(gpu: self, encoder: encoder, w: w, h: h, pixel: 1/scale, options: options, time: time, scene: scene, plan: plan, sample: sample)
        p.paint()
    }
}

@MainActor
final class StagePainter {
    let gpu: StageGPU
    let encoder: MTLRenderCommandEncoder
    let w, h, time: Double
    let pixel: Double
    let o: StudioOptions
    let scene: RenderScene
    let plan: ScorePlan
    let sample: LyricSample
    let ink, active, accent: Ink
    let motion: Double
    var dx = 0.0, dy = 0.0
    var globalScale = 1.0
    var globalAlpha = 1.0

    init(gpu: StageGPU, encoder: MTLRenderCommandEncoder, w: Double, h: Double, pixel: Double, options: StudioOptions,
         time: Double, scene: RenderScene, plan: ScorePlan, sample: LyricSample) {
        self.gpu = gpu; self.encoder = encoder; self.w = w; self.h = h; self.pixel = pixel; self.time = time
        o = options; self.scene = scene; self.plan = plan; self.sample = sample
        motion = options.reducedMotion ? 0 : max(0, options.intensity)
        accent = pigment(options.highlightHex)
        let proposed = pigment(options.activeHex)
        func luminance(_ c: Ink) -> Double {
            func linear(_ x: Float) -> Double { x <= 0.04045 ? Double(x)/12.92 : pow((Double(x)+0.055)/1.055,2.4) }
            return linear(c.x)*0.2126+linear(c.y)*0.7152+linear(c.z)*0.0722
        }
        let primary = pigment(options.primaryHex)
        ink = options.automaticContrast && options.backgroundOpacity > 0.75 && luminance(primary) < 0.12 ?
            primary*0.48 + Ink(1,1,1,1)*0.52 : primary
        let a = luminance(accent), b = luminance(proposed)
        active = options.automaticContrast && (max(a,b)+0.05)/(min(a,b)+0.05) < 3 ?
            (a > 0.30 ? pigment("#161016") : pigment("#FFFFFF")) : proposed
        dx = options.offsetX * w * 0.37
        dy = options.offsetY * h * 0.37
        globalScale = max(0.4,min(1.8,options.textScale))
    }

    func mark(_ x: Double, _ y: Double, _ width: Double, _ height: Double, color: Ink, kind: Float, radius: Double = 0,
              rotation: Double = 0, lens: Double = 0, arch: Double = 0, slant: Double = 0, blur: Double = 0,
              ripple: Double = 0, material: Double = 0, reveal: Double = 1.05, focus: Double = 0, texture: MTLTexture? = nil) {
        guard width > 0.01, height > 0.01, color.w > 0.001, globalAlpha > 0.001 else { return }
        var m = MarkUniform(box: Ink(Float(dx+x*globalScale),Float(dy+y*globalScale),Float(width*globalScale),Float(height*globalScale)),
                            ink: opacity(color, globalAlpha),
                            shape: Ink(kind, Float(radius*globalScale), Float(rotation), Float(lens)),
                            motion: Ink(Float(arch), Float(slant), Float(blur), Float(ripple)),
                            finish: Ink(Float(material), Float(time*o.speed*motion), Float(reveal), Float(o.bloom+o.glow)),
                            optics: Ink(Float(focus),0,0,0))
        encoder.setVertexBytes(&m,length: MemoryLayout<MarkUniform>.stride,index: 1)
        encoder.setFragmentBytes(&m,length: MemoryLayout<MarkUniform>.stride,index: 1)
        encoder.setFragmentTexture(texture ?? gpu.solid,index: 0)
        encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: kind == 0 ? 24*8*6 : 6)
    }

    func word(_ text: String, _ size: Double, family: String? = nil, weight: Double? = nil) -> WordStamp? {
        gpu.type.stamp(text, family: family ?? o.fontFamily, weight: weight ?? o.weight, spacing: o.spacing)
    }

    @discardableResult
    func text(_ text: String, x: Double, y: Double, size: Double, color: Ink, maxWidth: Double = 880,
              family: String? = nil, weight: Double? = nil, align: Double = 0, rotation: Double = 0,
              lens: Double = 0, arch: Double = 0, slant: Double = 0, stretch: Double = 1, blur: Double = 0,
              ripple: Double = 0, material: Double = 0, reveal: Double = 1.05, focus: Double = 0) -> Double {
        guard let stamp = word(text,size,family: family,weight: weight) else { return 0 }
        let fontSize = min(size,maxWidth/max(0.01,stamp.width))
        let width = stamp.width*fontSize
        mark(x+align*width*0.5,y,width,stamp.height*fontSize*stretch,color: color,kind: 0,
             rotation: rotation,lens: lens,arch: arch,slant: slant,blur: blur,ripple: ripple,material: material,reveal: reveal,focus: focus,texture: stamp.texture)
        return width
    }
    func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: Ink,
              radius: Double = 0, rotation: Double = 0, slant: Double = 0) {
        mark(x,y,width,height,color: color,kind: 1,radius: radius,rotation: rotation,slant: slant)
    }
    func dot(_ x: Double, _ y: Double, _ diameter: Double, _ color: Ink) {
        mark(x,y,diameter,diameter,color: color,kind: 2)
    }
    func segment(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double, _ thickness: Double, _ color: Ink) {
        let lineWidth = max(thickness,pixel/max(0.15,globalScale)*1.05)
        rect((x+x2)/2,(y+y2)/2,hypot(x2-x,y2-y)+lineWidth,lineWidth,color,radius: lineWidth/2,rotation: atan2(y2-y,x2-x))
    }
    func paint() {
        if scene.document.quality == .plain {
            let excerpt = scene.document.lines.prefix(3)
            for (i, line) in excerpt.enumerated() {
                text(line.text, x: 0, y: (Double(i)-Double(excerpt.count-1)/2)*68, size: 43,
                     color: i == 0 ? active : ink, maxWidth: 840, family: o.fontFamily)
            }
            return
        }
        let style = scene.style == .autoDirector ? sample.lineIndex.map { plan.sections[$0] } ?? .minimalCinema : scene.style
        if style == .conversation { conversation(); return }
        if style == .notifications { conversation(notification: true); return }
        guard let i = sample.wordIndex, i < plan.words.count else {
            if let line = sample.lineIndex, scene.document.lines[line].words.isEmpty {
                if style == .fisheye || style == .fisheyeVisual {
                    lineLens(line, illustrations: style == .fisheyeVisual)
                } else {
                    text(scene.document.lines[line].text,x: 0,y: 0,size: 84,color: ink,maxWidth: 840)
                }
                return
            }
            if style == .fisheye || style == .fisheyeVisual,
               let hold = plan.restPose(at: time) {
                globalAlpha *= hold.visibility
                lensStack(hold.index, illustrations: style == .fisheyeVisual, duringRest: true)
                return
            }
            return
        }
        func paintWord(_ visual: MotionStyle) {
            switch visual {
            case .fisheyeVisual, .fisheye: lensStack(i, illustrations: visual == .fisheyeVisual)
            default: otherStyle(visual, i)
            }
        }
        if scene.style == .autoDirector, let line = sample.lineIndex {
            let cut = AutoCut(line:line,styles:plan.sections,lines:scene.document.lines,time:time,motion:motion,speed:o.speed)
            let baseX = dx, baseScale = globalScale, baseAlpha = globalAlpha
            if let outgoing = cut.outgoing, cut.shadow > 0.005 {
                dx = baseX-cut.shift*1.45
                globalScale = baseScale*(1.11-0.08*cut.shadow)
                globalAlpha = baseAlpha*cut.shadow
                paintWord(outgoing)
            }
            dx = baseX+cut.shift
            globalScale = baseScale*cut.zoom
            globalAlpha = baseAlpha
        }
        paintWord(style)
    }
}
