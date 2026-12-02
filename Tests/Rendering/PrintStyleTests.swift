import Metal
import XCTest
@testable import Cadence

final class PrintStyleTests: XCTestCase {
    func testStyledCueCanBeReconstructedAfterASeek() {
        let word = LyricWord(text: "signal", start: 2.0, end: 3.2)
        let pose = PrintPose(at: 2.16, word: word, speed: 1.2, motion: 0.9)
        _ = PrintPose(at: 3.1, word: word, speed: 1.2, motion: 0.9)
        XCTAssertEqual(pose, PrintPose(at: 2.16, word: word, speed: 1.2, motion: 0.9))
        XCTAssertEqual(pose.progress, 0.16/1.2, accuracy: 0.00001)
        let still = PrintPose(at: 2.16, word: word, speed: 1.2, motion: 0)
        XCTAssertEqual(still.entrance, 1)
        XCTAssertEqual(still.impact, 0)
        XCTAssertEqual(still.breath, 0)
        let rapid = PrintPose(at: 4.01, word: LyricWord(text: "a", start: 4, end: 4.025), speed: 3, motion: 2)
        XCTAssertTrue(rapid.impact.isFinite)
        XCTAssertLessThan(rapid.entrance, 1)
    }

    func testDirectorRecognizesHooksFastVersesAndHeldOutros() {
        let lines = [
            LyricLine(text:"Bring it home.",start:0,end:1.6,words:[]),
            LyricLine(text:"Across the wire.",start:1.8,end:3.6,words:[]),
            LyricLine(text:"Where are you?",start:3.7,end:5.8,words:[]),
            LyricLine(text:"One two three four five six seven eight.",start:8,end:9.2,words:[]),
            LyricLine(text:"Keep it moving through the night, right now.",start:9.2,end:10.5,words:[]),
            LyricLine(text:"Bring it home.",start:13,end:14.4,words:[]),
            LyricLine(text:"Stay.",start:17,end:21,words:[LyricWord(text:"Stay.",start:17,end:21)])
        ]
        let sequence = AutoSequence.select(lines)
        XCTAssertEqual(sequence[0],sequence[5])
        XCTAssertEqual(sequence[3],.editorial)
        XCTAssertEqual(sequence[4],.editorial)
        XCTAssertEqual(sequence[6],.minimalCinema)
        XCTAssertEqual(sequence,AutoSequence.select(lines))
        let afterRest = AutoCut(line:3,styles:sequence,lines:lines,time:8.03,motion:1,speed:1)
        XCTAssertNil(afterRest.outgoing)
        XCTAssertLessThan(afterRest.zoom,1)
        let edit = AutoCut(line:1,styles:[.visual,.editorial],lines:Array(lines.prefix(2)),time:1.83,motion:1,speed:1)
        XCTAssertEqual(edit.outgoing,.visual)
        XCTAssertGreaterThan(edit.shadow,0)
        let still = AutoCut(line:1,styles:[.visual,.editorial],lines:Array(lines.prefix(2)),time:1.83,motion:0,speed:1)
        XCTAssertNil(still.outgoing)
        XCTAssertEqual(still.zoom,1)
    }

    @MainActor
    func testWholeLineFisheyeRendersSustainedCuesAndRespectsGaps() throws {
        let document = try LyricsParser.parse("""
            [00:01.00]Take the long road all the way home tonight
            [00:06.00]
            [00:10.00]Come back to the morning
            """, format: "lrc", duration: 15, estimate: false)
        XCTAssertEqual(document.quality, .line)
        XCTAssertTrue(document.words.isEmpty)
        let probe = try MetalFrameProbe(gpu: XCTUnwrap(StageGPU.shared))
        var options = StudioOptions()
        options.backgroundOpacity = 0
        options.edgeEnabled = false
        options.icons = 1
        func frame(_ style: MotionStyle, _ time: Double) throws -> [UInt8] {
            try probe.frame(RenderScene(document: document, style: style), options: options, time: time)
        }
        let illustrated = try frame(.fisheyeVisual, 2.25)
        let unillustrated = try frame(.fisheye, 2.25)
        XCTAssertGreaterThan(stride(from: 3, to: illustrated.count, by: 4).filter { illustrated[$0] > 45 }.count, 15)
        XCTAssertFalse(illustrated == unillustrated)
        for style in [MotionStyle.fisheyeVisual, .fisheye] {
            let first = try frame(style, 2.25)
            XCTAssertFalse(try frame(style, 4.3) == first)
            XCTAssertTrue(try frame(style, 8).allSatisfy { $0 == 0 })
            XCTAssertTrue(try frame(style, 2.25) == first)
            options.reducedMotion = true
            let still = try frame(style, 2.25)
            XCTAssertTrue(try frame(style, 4.3) == still)
            options.reducedMotion = false
        }
    }

    @MainActor
    func testProductionShaderDrawsAndReconstructsEveryStyle() throws {
        let gpu = try XCTUnwrap(StageGPU.shared)
        let first = LyricWord(text: "Call",start:0,end:0.7)
        let second = LyricWord(text: "home.",start:0.7,end:1.9)
        let doc = LyricDocument(lines: [LyricLine(text:"Call home.",start:0,end:1.9,words:[first,second])],quality:.word)
        var options = StudioOptions()
        options.backgroundOpacity = 0
        options.edgeEnabled = false
        let probe = try MetalFrameProbe(gpu: gpu)
        func frame(_ style: MotionStyle, at time: Double) throws -> [UInt8] {
            try probe.frame(RenderScene(document: doc, style: style), options: options, time: time)
        }
        var premium = Set<Data>()
        for style in MotionStyle.allCases {
            let actual = try frame(style,at:1.07)
            XCTAssertGreaterThan(stride(from:3,to:actual.count,by:4).filter { actual[$0] > 45 }.count,
                                 15, "Empty production frame in \(style.rawValue)")
            if [.editorial,.liquidChrome,.glass,.elasticType,.minimalCinema,.comicMotion,.collage,.visual].contains(style) {
                premium.insert(Data(actual))
            }
            _ = try frame(style,at:0.27)
            XCTAssertTrue(actual == (try frame(style,at:1.07)), "Seeking changed the composition of \(style.rawValue)")
        }
        XCTAssertEqual(premium.count,8)
    }
}

/// Reads the production Metal render pass back from a small offscreen surface.
@MainActor
struct MetalFrameProbe {
    private let gpu: StageGPU
    private let texture: MTLTexture

    init(gpu: StageGPU) throws {
        self.gpu = gpu
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 320, height: 181, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        texture = try XCTUnwrap(gpu.device.makeTexture(descriptor: descriptor))
    }

    func frame(_ scene: RenderScene, options: StudioOptions, time: Double) throws -> [UInt8] {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let commands = try XCTUnwrap(gpu.queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass))
        let width = texture.width, height = texture.height
        gpu.draw(encoder: encoder, size: CGSize(width: width, height: height),
                 scene: scene, options: options, time: time)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4,
                         from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return pixels
    }
}
