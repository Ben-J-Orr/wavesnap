import SwiftUI
import simd

/// A screenshot as loaded: its pixels and the resolution it should be shown at.
struct Shot {
    let image: CGImage
    let dpi: Double
}

/// The three colours of a wave backdrop.
struct Palette: Identifiable, Hashable {
    let id: String
    let crest: SIMD3<Float>
    let glow: SIMD3<Float>
    let base: SIMD3<Float>

    init(_ id: String, crest: UInt32, glow: UInt32, base: UInt32) {
        self.id = id
        self.crest = Self.rgb(crest)
        self.glow = Self.rgb(glow)
        self.base = Self.rgb(base)
    }

    var glowColor: Color {
        Color(.sRGB, red: Double(glow.x), green: Double(glow.y), blue: Double(glow.z))
    }

    var baseColor: CGColor {
        CGColor(srgbRed: CGFloat(base.x), green: CGFloat(base.y), blue: CGFloat(base.z), alpha: 1)
    }

    private static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 0xFF), Float((hex >> 8) & 0xFF), Float(hex & 0xFF)) / 255
    }

    static let all: [Palette] = [
        Palette("Violet", crest: 0xF3EEFF, glow: 0x7C5CFF, base: 0x09080F),
        Palette("Ember", crest: 0xFFF0DA, glow: 0xFF6A2B, base: 0x130806),
        Palette("Lagoon", crest: 0xE4FBFF, glow: 0x1E9FCB, base: 0x04101A),
        Palette("Rose", crest: 0xFFE9F1, glow: 0xF0468A, base: 0x15060E),
        Palette("Moss", crest: 0xF1FBE2, glow: 0x58AE4C, base: 0x07110A),
        Palette("Graphite", crest: 0xFFFFFF, glow: 0x8C919B, base: 0x0A0A0B),
        Palette("Mist", crest: 0xFFFFFF, glow: 0xA79BFF, base: 0xE8E5F4),
        Palette("Peach", crest: 0xFFFFFF, glow: 0xFF9C6E, base: 0xF5E8DD),
    ]
}

/// The waiting window's backdrop drifts through the colourful palettes (Ben, 22 Dec 2026): it
/// rests on one, melts into the next, and comes round to where it began.
enum ColourDrift {
    /// How long it rests on a palette, and how long it takes to become the next.
    static let rest = 4.0
    static let change = 6.0

    /// The round it makes, starting from the palette in use. Neighbours in the list are
    /// neighbours in hue, and the grey and pale palettes are only in it when they are the start.
    static func round(from own: Palette) -> [Palette] {
        let order = ["Violet", "Rose", "Ember", "Moss", "Lagoon"]
        let colourful = order.compactMap { name in Palette.all.first { $0.id == name } }
        guard let at = colourful.firstIndex(of: own) else { return [own] + colourful }
        return Array(colourful[at...] + colourful[..<at])
    }

    /// The colours this many seconds after the round began.
    static func colours(from own: Palette, at seconds: Double) -> (crest: SIMD3<Float>, glow: SIMD3<Float>, base: SIMD3<Float>) {
        let stops = round(from: own)
        let step = rest + change
        let along = max(0, seconds).truncatingRemainder(dividingBy: step * Double(stops.count))
        let index = Int(along / step)
        let from = stops[index], to = stops[(index + 1) % stops.count]
        // Eased at both ends, so there is no moment where the change starts or stops.
        let t = min(max((along - Double(index) * step - rest) / change, 0), 1)
        let eased = Float(t * t * (3 - 2 * t))
        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { a + (b - a) * eased }
        return (mix(from.crest, to.crest), mix(from.glow, to.glow), mix(from.base, to.base))
    }
}

/// The kind of pattern the backdrop is drawn with. Each is a different shader in `WaveRenderer`;
/// all of them take their colours from the palette and their arrangement from `Look.phase` and
/// `Look.angle`, so Shuffle gives a new picture in the same style.
enum BackdropStyle: String, CaseIterable, Identifiable {
    case waves = "Waves"
    case aurora = "Aurora"
    case bloom = "Bloom"
    case silk = "Silk"
    case bars = "Bars"
    case rays = "Rays"
    case dots = "Dots"

    var id: String { rawValue }

    /// The number the shader switches on.
    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

enum Ratio: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case wide = "16:9"
    case photo = "3:2"
    case classic = "4:3"
    case square = "1:1"

    var id: String { rawValue }

    var value: CGFloat? {
        switch self {
        case .auto: nil
        case .wide: 16.0 / 9.0
        case .photo: 3.0 / 2.0
        case .classic: 4.0 / 3.0
        case .square: 1
        }
    }
}

/// Everything the user can change about how a screenshot is dressed. Remembered between launches.
struct Look: Equatable {
    var palette = Palette.all[0]
    var style = BackdropStyle.waves
    var phase: Float = 7.3
    var angle: Float = 2.2
    var padding = 0.5
    var corner = 0.35
    var shadow = 0.6
    var ratio = Ratio.auto
    /// How big the backdrop's pattern is drawn, 0 to 1 (see `zoom`). A quarter fits the whole
    /// pattern to the picture, which is how every backdrop was drawn before this could be changed.
    var size = Look.standardSize
    /// Even out margins and fade cut-off edges on flat-background shots (see `Balance`).
    var balance = true

    static let standardSize = 0.25

    /// How many times larger than standard the pattern is drawn: half at size 0, doubling with
    /// every quarter, up to 8 at size 1. Small screenshots look calmer with a large pattern,
    /// where the standard one is a busy miniature.
    var zoom: Double { pow(2, 4 * min(max(size, 0), 1) - 1) }

    private static let storageKey = "look"

    static func saved() -> Look {
        var look = Look()
        guard let stored = UserDefaults.standard.dictionary(forKey: storageKey) else { return look }
        if let id = stored["palette"] as? String, let palette = Palette.all.first(where: { $0.id == id }) {
            look.palette = palette
        }
        if let raw = stored["style"] as? String, let style = BackdropStyle(rawValue: raw) { look.style = style }
        if let value = stored["phase"] as? Double { look.phase = Float(value) }
        if let value = stored["angle"] as? Double { look.angle = Float(value) }
        if let value = stored["padding"] as? Double { look.padding = min(max(value, 0), 1) }
        if let value = stored["corner"] as? Double { look.corner = min(max(value, 0), 1) }
        if let value = stored["shadow"] as? Double { look.shadow = min(max(value, 0), 1) }
        if let value = stored["size"] as? Double { look.size = min(max(value, 0), 1) }
        if let raw = stored["ratio"] as? String, let ratio = Ratio(rawValue: raw) { look.ratio = ratio }
        if let value = stored["balance"] as? Bool { look.balance = value }
        return look
    }

    func save() {
        UserDefaults.standard.set([
            "palette": palette.id, "style": style.rawValue, "phase": Double(phase), "angle": Double(angle),
            "padding": padding, "corner": corner, "shadow": shadow, "size": size,
            "ratio": ratio.rawValue, "balance": balance,
        ] as [String: Any], forKey: Self.storageKey)
    }

    /// A new backdrop: a different colour from the one showing, and a new wave pattern.
    mutating func shuffle() {
        palette = Palette.all.filter { $0 != palette }.randomElement() ?? palette
        shuffleWaves()
    }

    /// A new wave pattern in the same colour.
    mutating func shuffleWaves() {
        phase = .random(in: 0...60)
        angle = .random(in: 0...(2 * .pi))
    }

    func uniforms(width: Int, height: Int, grainCell: Float, time: Float? = nil) -> WaveUniforms {
        WaveUniforms(
            a: SIMD4(Float(width), Float(height), time ?? phase, 0.2),
            b: SIMD4(1.5, 0.25, 1.0, 0.1),
            c: SIMD4(grainCell, angle, Float(style.index), Float(zoom)),
            crest: SIMD4(palette.crest, 1),
            glow: SIMD4(palette.glow, 1),
            base: SIMD4(palette.base, 1))
    }
}
