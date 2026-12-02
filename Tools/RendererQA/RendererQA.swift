import AppKit
import Foundation
import Metal

enum CheckError: Error { case gpu, fixture, invalidFrame(String) }

@main @MainActor
struct RendererQA {
    static func fixture(_ file: URL) throws -> LyricDocument {
        let xml = try XMLDocument(contentsOf: file)
        let lines = try xml.nodes(forXPath: "//*[local-name()='p']").compactMap { node -> LyricLine? in
            let words = (node.children ?? []).compactMap { child -> LyricWord? in
                guard let span = child as? XMLElement, let a = span.attribute(forName:"begin")?.stringValue,
                      let b = span.attribute(forName:"end")?.stringValue,
                      let start = Double(a.dropLast()), let end = Double(b.dropLast()), let s = span.stringValue else { return nil }
                return LyricWord(text:s,start:start,end:end)
            }
            guard let first = words.first, let last = words.last else { return nil }
            return LyricLine(text:words.map(\.text).joined(separator:" "),start:first.start,end:last.end,words:words)
        }
        guard !lines.isEmpty else { throw CheckError.fixture }
        return LyricDocument(lines:lines,quality:.word)
    }

    @MainActor final class Rig {
        let gpu: StageGPU, texture: MTLTexture
        let doc: LyricDocument
        let width, height: Int
        var options = StudioOptions()
        init(_ gpu: StageGPU, _ doc: LyricDocument, _ width: Int, _ height: Int) throws {
            self.gpu=gpu; self.doc=doc; self.width=width; self.height=height
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
            descriptor.usage = [.renderTarget,.shaderRead]
            descriptor.storageMode = .shared
            guard let texture=gpu.device.makeTexture(descriptor:descriptor) else { throw CheckError.gpu }
            self.texture=texture
        }
        @discardableResult func render(_ style: MotionStyle, _ t: Double) throws -> (cpu: Double, gpu: Double) {
            let p=MTLRenderPassDescriptor()
            let a=p.colorAttachments[0]!
            a.texture=texture; a.loadAction = .dontCare; a.storeAction = .store
            guard let buffer=gpu.queue.makeCommandBuffer(), let encoder=buffer.makeRenderCommandEncoder(descriptor:p) else { throw CheckError.gpu }
            let start=CACurrentMediaTime()
            gpu.draw(encoder:encoder,size:CGSize(width:width,height:height),scene:RenderScene(document:doc,style:style),options:options,time:t)
            encoder.endEncoding(); buffer.commit()
            let cpu=(CACurrentMediaTime()-start)*1000
            buffer.waitUntilCompleted()
            if let error=buffer.error { throw error }
            return (cpu,(buffer.gpuEndTime-buffer.gpuStartTime)*1000)
        }
        func bytes() -> Data {
            var bytes=Data(count:width*height*4)
            bytes.withUnsafeMutableBytes { raw in
                texture.getBytes(raw.baseAddress!,bytesPerRow:width*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
            }
            return bytes
        }
        func save(_ url: URL) throws {
            let provider=CGDataProvider(data:bytes() as CFData)!
            let info=CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
            let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:info,provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
            try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:url)
        }
    }

    static func main() throws {
        let args=CommandLine.arguments
        guard args.count >= 4, let gpu=StageGPU.shared else { throw CheckError.gpu }
        let doc=try fixture(URL(fileURLWithPath:args[1]))
        let out=URL(fileURLWithPath:args[2],isDirectory:true), scratch=URL(fileURLWithPath:args[3],isDirectory:true)
        let rig=try Rig(gpu,doc,1280,720)
        var report=["# Metal renderer verification","", "Device: \(gpu.device.name). Offscreen BGRA8 render target, 1280 × 720. Times in milliseconds. The warm run includes phrase changes. CPU measures encoding and submission. GPU times come from completed Metal command buffers.","","| Style | Frames | CPU median | CPU p95 | GPU median | GPU p95 |","| --- | ---: | ---: | ---: | ---: | ---: |"]
        for style in [MotionStyle.fisheyeVisual,.conversation,.constellation] {
            var cpu=[Double](), gpuTimes=[Double]()
            for n in 0..<210 {
                let result=try rig.render(style,10+Double(n)/60)
                if n>=30 { cpu.append(result.cpu); gpuTimes.append(result.gpu) }
            }
            cpu.sort(); gpuTimes.sort()
            report.append(String(format:"| %@ | %d | %.2f | %.2f | %.2f | %.2f |",style.rawValue,cpu.count,cpu[cpu.count/2],cpu[Int(Double(cpu.count)*0.95)],gpuTimes[gpuTimes.count/2],gpuTimes[Int(Double(gpuTimes.count)*0.95)]))
        }
        try rig.render(.fisheyeVisual,14.53)
        let seek=rig.bytes()
        try rig.save(out.appendingPathComponent("fisheye.png"))
        try rig.render(.conversation,31.6)
        try rig.render(.fisheyeVisual,14.53)
        guard rig.bytes()==seek else { throw CheckError.invalidFrame("Seek reconstruction") }
        try rig.render(.conversation,12.12)
        try rig.save(out.appendingPathComponent("conversation.png"))
        let lineScore = LyricDocument(lines: [
            LyricLine(text: "Coming home", start: 0, end: 3, words: []),
            LyricLine(text: "The last train carries all our voices home", start: 3, end: 8, words: []),
            LyricLine(text: "In the half-light we start again", start: 8, end: 11, words: [])
        ], quality: .line)
        let lineRig = try Rig(gpu, lineScore, 1000, 500)
        try lineRig.render(.fisheyeVisual, 4.3)
        try lineRig.save(out.appendingPathComponent("fisheye-lines.png"))
        for n in 0..<15 {
            try rig.render(.fisheyeVisual,2.83+Double(n)/45)
            try rig.save(scratch.appendingPathComponent(String(format:"roll-%02d.png",n)))
        }
        let thumb=try Rig(gpu,doc,360,220)
        thumb.options.edgeEnabled=false
        var seen=Set<Data>()
        var styles=[String]()
        for (j,style) in MotionStyle.allCases.enumerated() {
            let t: Double = style == .conversation || style == .maps ? 12.12 : 1.12
            try thumb.render(style,t)
            let frame=thumb.bytes()
            // Auto Director intentionally selects another production scene.
            if style != .autoDirector {
                let pixels=frame.withUnsafeBytes { $0.bindMemory(to:UInt8.self).enumerated().filter { k,v in k%4 != 3 && v>80 }.count }
                guard pixels>16 else { throw CheckError.invalidFrame("Empty "+style.rawValue) }
                seen.insert(frame)
            }
            try thumb.save(scratch.appendingPathComponent(String(format:"style-%02d.png",j)))
            styles.append(style.rawValue)
        }
        let tall=try Rig(gpu,doc,320,1080), wide=try Rig(gpu,doc,1800,240)
        try tall.render(.fisheyeVisual,12.12); try wide.render(.conversation,12.12)
        thumb.options.lightingOnly=true
        try thumb.render(.fisheyeVisual,12.12)
        let centerAlpha=thumb.bytes()[(thumb.height/2*thumb.width+thumb.width/2)*4+3]
        guard centerAlpha<12 else { throw CheckError.invalidFrame("Edge-only alpha") }
        report += ["","\(MotionStyle.allCases.count) styles rendered. \(seen.count) distinct single-time images among the authored styles at the chosen fixture times. The two Fisheye variants coincide when no semantic illustration is visible. Repeated seek produced identical pixels. Portrait and ultrawide draws completed. Edge-only center alpha: \(centerAlpha)/255.","","Style sheet in reading order: "+styles.joined(separator:", ")+".",""]
        try report.joined(separator:"\n").write(to:out.appendingPathComponent("renderer-metrics.md"),atomically:true,encoding:.utf8)
        print(report.joined(separator:"\n"))
    }
}
