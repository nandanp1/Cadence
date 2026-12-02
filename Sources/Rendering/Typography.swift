import AppKit
import CoreText
import Metal
import simd

typealias Ink = SIMD4<Float>

func pigment(_ hex: String, alpha: Double = 1) -> Ink {
    let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    let packed = UInt32(clean, radix: 16) ?? 0xFFFFFF
    return Ink(Float((packed >> 16) & 255) / 255, Float((packed >> 8) & 255) / 255,
               Float(packed & 255) / 255, Float(alpha))
}

func opacity(_ color: Ink, _ amount: Double) -> Ink {
    Ink(color.x, color.y, color.z, color.w * Float(max(0, min(1, amount))))
}

func unit(_ value: Double) -> Double { min(1, max(0, value)) }
func ease(_ value: Double) -> Double { let t = unit(value); return t * t * (3 - 2 * t) }
func mix(_ a: Double, _ b: Double, _ f: Double) -> Double { a + (b - a) * f }
func stageSpring(_ value: Double) -> Double {
    let t = max(0, value)
    return 1 - exp(-8 * t) * (cos(9 * t) + 0.62 * sin(9 * t))
}

final class WordStamp {
    let texture: MTLTexture
    let width: Double
    let height: Double
    let advance: Double
    init(_ texture: MTLTexture, _ width: Double, _ height: Double, _ advance: Double) {
        self.texture = texture
        self.width = width
        self.height = height
        self.advance = advance
    }
}

/// Width and height are in ems. Core Text shapes ligatures, combining marks and fallback fonts together.
@MainActor
final class Typography {
    let device: MTLDevice
    private let cache = NSCache<NSString, WordStamp>()
    private var fonts: [String: NSFont] = [:]
    private let pixels: CGFloat = 144

    init(_ device: MTLDevice) {
        self.device = device
        cache.totalCostLimit = 40 * 1024 * 1024
        cache.countLimit = 700
    }

    func stamp(_ content: String, family: String, weight: Double, spacing: Double, wrapWidth: Int? = nil) -> WordStamp? {
        guard !content.isEmpty else { return nil }
        // A malformed multi-megabyte lyric must not allocate a similarly enormous bitmap.
        let limit = wrapWidth == nil ? 160 : 2048
        let text = content.utf8.count > limit && content.count > limit ? String(content.prefix(limit-1)) + "…" : content
        let weightStep = Int((unit(weight) * 32).rounded())
        let tracking = Int((max(-1, min(3, spacing)) * 20).rounded())
        let fontKey = "\(family):\(weightStep)"
        let key = "\(fontKey):\(tracking):\(wrapWidth ?? 0):\(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let font: NSFont
        if let hit = fonts[fontKey] { font = hit } else {
            let w = NSFont.Weight(rawValue: -0.35 + CGFloat(weightStep) / 32 * 1.00)
            if family == "System Rounded" || family == "System" || family == "System Mono" {
                let base = family == "System Mono" ? NSFont.monospacedSystemFont(ofSize: pixels, weight: w) :
                    NSFont.systemFont(ofSize: pixels, weight: w)
                if family == "System Rounded", let d = base.fontDescriptor.withDesign(.rounded) {
                    font = NSFont(descriptor: d, size: pixels) ?? base
                } else { font = base }
            } else {
                let descriptor = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: w.rawValue]])
                font = NSFont(descriptor: descriptor, size: pixels) ?? NSFont.systemFont(ofSize: pixels, weight: w)
            }
            fonts[fontKey] = font
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.white,
            .kern: (CGFloat(tracking) / 20 - 0.22) * pixels * 0.055
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
        var rows: [(line: CTLine, origin: CGPoint)] = [(line, .zero)]
        var ink = CTLineGetImageBounds(line, nil).integral
        if let wrapWidth, advance > Double(wrapWidth) * pixels {
            let maxWidth = Double(wrapWidth) * pixels
            let rowCount = ceil(advance / maxWidth)
            let target = min(maxWidth, advance / rowCount + 0.85 * pixels)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let leading = max(pixels, font.ascender - font.descender)
            rows.removeAll(keepingCapacity: true)
            ink = .null
            var index = 0
            while index < attributed.length {
                let length = CTTypesetterSuggestLineBreak(typesetter, index, target)
                guard length > 0 else { break }
                let row = CTTypesetterCreateLine(typesetter, CFRange(location: index, length: length))
                let bounds = CTLineGetImageBounds(row, nil)
                if !bounds.isEmpty {
                    let origin = CGPoint(x: -bounds.midX, y: -CGFloat(rows.count) * leading)
                    ink = ink.union(bounds.offsetBy(dx: origin.x, dy: origin.y))
                    rows.append((row, origin))
                }
                index += length
            }
            ink = ink.integral
        }
        guard ink.width.isFinite, !ink.isEmpty else { return nil }
        let padding: CGFloat = 5
        let ratio = min(1, 4032 / (max(ink.width, ink.height) + padding * 2))
        let width = max(2, Int(ceil((ink.width + padding * 2) * ratio)))
        let height = max(2, Int(ceil((ink.height + padding * 2) * ratio)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)
        context.scaleBy(x: ratio, y: ratio)
        for row in rows {
            context.textPosition = CGPoint(x: row.origin.x + padding - ink.minX, y: row.origin.y + padding - ink.minY)
            CTLineDraw(row.line, context)
        }
        let info = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        info.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: info), let data = context.data else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width)
        let stamp = WordStamp(texture, Double(width) / ratio / pixels, Double(height) / ratio / pixels, advance / pixels)
        cache.setObject(stamp, forKey: key, cost: width * height)
        return stamp
    }
}
