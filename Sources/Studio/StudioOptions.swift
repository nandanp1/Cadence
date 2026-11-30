import AppKit
import SwiftUI

enum MotionStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case fisheyeVisual = "Fisheye Visual", conversation = "Native Conversation", constellation = "Constellation", codestyle = "Codestyle"
    case fisheye = "Fisheye", visual = "Visual", ship = "Ship", codestyleVisual = "Codestyle Visual"
    case branches = "Branches", web = "Web", transactions = "Transactions", maps = "Maps", notifications = "Notifications"
    case editorial = "Editorial", liquidChrome = "Liquid Chrome", elasticType = "Elastic Type", minimalCinema = "Minimal Cinema"
    case glass = "Glass", comicMotion = "Comic Motion", tunnel = "Tunnel", collage = "Collage", orbital = "Orbital", autoDirector = "Auto Director"

    var id: Self { self }
    var category: String {
        switch self {
        case .fisheyeVisual, .fisheye, .visual, .ship, .editorial, .elasticType, .minimalCinema, .collage, .liquidChrome: "Typography"
        case .conversation, .codestyle, .codestyleVisual, .transactions, .maps, .notifications: "Interfaces"
        default: "Spatial"
        }
    }
    var detail: String {
        switch self {
        case .fisheyeVisual: "A rolling typographic lens with illustrated accents."
        case .fisheye: "A sculpted cylinder of type in continuous motion."
        case .conversation: "A conversation that unfolds one word at a time."
        case .constellation: "Words draw a path through a drifting star field."
        case .codestyle: "A live lyric buffer with syntax-colored phrases."
        case .codestyleVisual: "A lyric editor with illustrated inline symbols."
        case .ship: "Words sweep across a tilted field of perspective."
        case .visual: "Kinetic letters paired with lyric-driven illustrations."
        case .branches: "Organic connections grow between sung words."
        case .web: "Lyrics stretch across a woven radial field."
        case .transactions: "Fictional receipts composed from the lyric."
        case .maps: "Follow a lyric through an illustrated street plan."
        case .notifications: "Phrases arrive in a stack of translucent alerts."
        case .editorial: "Oversized type and asymmetric rhythmic cuts."
        case .liquidChrome: "Reflective type shaped by a moving wave."
        case .elasticType: "Letters pull apart and settle into place."
        case .minimalCinema: "Quiet, spacious type against a dark frame."
        case .glass: "Luminous letterforms with translucent highlights."
        case .comicMotion: "Expressive lettering in graphic panels."
        case .tunnel: "Lyrics travel through receding planes."
        case .collage: "Layered words and paper-cut shapes."
        case .orbital: "A rotating arrangement of words in depth."
        case .autoDirector: "Phrase-aware choreography across compatible scenes."
        }
    }
}

enum EdgePreset: String, CaseIterable, Codable, Sendable {
    case crimson = "Crimson", aurora = "Aurora", iceBlue = "Ice Blue", sunset = "Sunset", monochrome = "Monochrome", albumAdaptive = "Album Adaptive"
}

struct StudioOptions: Codable, Equatable, Sendable {
    var fontFamily = "System Rounded"
    var weight = 0.83, textScale = 1.0, intensity = 0.8, speed = 1.0, distortion = 0.82, blur = 0.32
    var bloom = 0.28, glow = 0.36, perspective = 0.8, backgroundOpacity = 1.0, camera = 0.55, icons = 0.72, cards = 0.85
    var spacing = 0.0, edgeBrightness = 0.57, edgeThickness = 2.0, offsetX = 0.0, offsetY = 0.0, audioEnergy = 0.0
    var primaryHex = "#FFA6C4", activeHex = "#FFFAF4", highlightHex = "#E53452"
    var albumPrimaryHex: String?
    var albumAccentHex: String?
    var highRefresh = false
    var bubbleHex = "#276FE9"
    var edgePreset: EdgePreset = .crimson
    var edgeEnabled = true, lightingOnly = false, reducedMotion = false, automaticContrast = true, receipts = true, adaptivePalette = false
}

enum StudioSection: String, CaseIterable {
    case studio = "Motion studio", library = "Style library", favorites = "Favorites", presets = "My presets"
    var icon: String { switch self { case .studio: "slider.horizontal.3"; case .library: "square.grid.2x2"; case .favorites: "heart"; case .presets: "bookmark" } }
}

enum Backdrop: String, CaseIterable, Codable { case ink = "Black", wallpaper = "Wallpaper", artwork = "Album art" }
struct DisplayProfile: Codable, Equatable {
    var style: MotionStyle = .fisheyeVisual
    var options = StudioOptions()
    var backdrop: Backdrop = .wallpaper
    var clock = false, largeClock = false, hidePaused = true, alwaysOnTop = false
}
struct SavedLook: Codable, Identifiable {
    var id = UUID()
    var name: String
    var style: MotionStyle
    var options: StudioOptions
}
struct StudioPreferences: Codable {
    var style: MotionStyle = .fisheyeVisual
    var options = StudioOptions()
    var favorites: Set<MotionStyle> = []
    var looks: [SavedLook] = []
    var monitor = "", profiles: [String:DisplayProfile] = [:]
    var backdrop: Backdrop = .wallpaper
    var showClock = false, largeClock = false, hidePaused = true, keepAwake = false, alwaysOnTop = false
    var lookup = true, timingOffset = 0.0, configured = false
    static let key = "studio.preferences.v1"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key), let preferences = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return preferences
    }
    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

extension Color {
    static let amber = Color(red: 1, green: 0.70, blue: 0.32)
    static let studioBG = Color(red: 0.076, green: 0.078, blue: 0.085)
    static let panelBG = Color(red: 0.10, green: 0.103, blue: 0.112)
    static let subtle = Color.white.opacity(0.55)
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xffffff
        self.init(red: Double((value >> 16) & 255)/255, green: Double((value >> 8) & 255)/255, blue: Double(value & 255)/255)
    }
    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int(round(255*c.redComponent)), Int(round(255*c.greenComponent)), Int(round(255*c.blueComponent)))
    }
}

extension NSScreen {
    var cadenceID: String {
        let number = (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if let id = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() { return CFUUIDCreateString(nil, id) as String }
        return String(number)
    }
}
