import SwiftUI
import simd

/// The colours of the window itself. They are taken from the backdrop in use, so the tool is
/// dyed by the picture it is dressing: capture on Ember and the window is warm, shuffle to Lagoon
/// and it turns blue. The window always stays dark, whatever the backdrop's own base is, so a
/// screenshot is judged against the same quiet surround.
struct Theme: Equatable {
    /// The window, around the picture.
    let benchRGB: SIMD3<Double>
    /// Raised surfaces: the controls under the picture, the Settings card, the waiting sheet.
    let trayRGB: SIMD3<Double>
    /// The one colour that marks "this is on" or "this is the main thing to press".
    let accentRGB: SIMD3<Double>
    /// Text and symbols drawn on the accent.
    let onAccentRGB: SIMD3<Double>

    /// How far the backdrop is turned down behind the waiting screen's words, and how strong the
    /// smaller words are. Together they keep the words readable over the backdrop's white crests.
    static let backdropShade = 0.7
    static let shadedTextOpacity = 0.8

    /// Text on the bench and the tray.
    static let inkRGB = SIMD3<Double>(0.92, 0.92, 0.92)

    init(palette: Palette) {
        self.init(glow: palette.glow)
    }

    /// The window dyed by any colour, not only a palette's: the waiting window follows its
    /// backdrop as that drifts from one palette to the next.
    init(glow: SIMD3<Float>) {
        let (hue, saturation, _) = Self.hsb(SIMD3<Double>(glow))
        // A grey backdrop (Graphite) leaves the window grey: the dye is as strong as the colour.
        benchRGB = Self.rgb(hue: hue, saturation: min(0.34, saturation * 0.45), brightness: 0.105)
        trayRGB = Self.rgb(hue: hue, saturation: min(0.28, saturation * 0.38), brightness: 0.15)
        // As much of the backdrop's colour as still reads clearly on the tray: blues and violets
        // are dimmer than oranges at the same strength, so they are paled until they stand out.
        var strength = min(0.5, saturation * 0.6)
        var accent = Self.rgb(hue: hue, saturation: strength, brightness: 0.97)
        while strength > 0, Self.contrast(accent, trayRGB) < 8 {
            strength = max(0, strength - 0.02)
            accent = Self.rgb(hue: hue, saturation: strength, brightness: 0.97)
        }
        accentRGB = accent
        onAccentRGB = Self.rgb(hue: hue, saturation: min(0.5, saturation * 0.7), brightness: 0.11)
    }

    /// The editor's title bar tabs: Save green, Copy blue, Close red (Ben, 22 Dec
    /// 2026), and Share violet between them. White
    /// words on each reach 4.5 to 1, the least for small text.
    static let saveRGB = SIMD3<Double>(0.10, 0.52, 0.28)
    static let copyRGB = SIMD3<Double>(0.03, 0.44, 0.92)
    static let shareRGB = SIMD3<Double>(0.48, 0.32, 0.86)
    static let closeRGB = SIMD3<Double>(0.84, 0.20, 0.18)
    static var save: Color { color(saveRGB) }
    static var copy: Color { color(copyRGB) }
    static var share: Color { color(shareRGB) }
    static var close: Color { color(closeRGB) }

    var bench: Color { Self.color(benchRGB) }
    var tray: Color { Self.color(trayRGB) }
    var accent: Color { Self.color(accentRGB) }
    var onAccent: Color { Self.color(onAccentRGB) }

    /// How strongly two colours stand apart, from 1 (the same) to 21 (black on white), as the
    /// Web Content Accessibility Guidelines measure it.
    static func contrast(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        func luminance(_ c: SIMD3<Double>) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z)
        }
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func color(_ c: SIMD3<Double>) -> Color {
        Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    static func hsb(_ c: SIMD3<Double>) -> (hue: Double, saturation: Double, brightness: Double) {
        let high = c.max(), low = c.min(), spread = high - low
        guard spread > 0.0001 else { return (0, 0, high) }
        var hue: Double
        if high == c.x {
            hue = (c.y - c.z) / spread
        } else if high == c.y {
            hue = 2 + (c.z - c.x) / spread
        } else {
            hue = 4 + (c.x - c.y) / spread
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, spread / high, high)
    }

    static func rgb(hue: Double, saturation: Double, brightness: Double) -> SIMD3<Double> {
        let sector = (hue - hue.rounded(.down)) * 6
        let whole = sector.rounded(.down), part = sector - whole
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * part)
        let t = brightness * (1 - saturation * (1 - part))
        switch Int(whole) % 6 {
        case 0: return SIMD3(brightness, t, p)
        case 1: return SIMD3(q, brightness, p)
        case 2: return SIMD3(p, brightness, t)
        case 3: return SIMD3(p, q, brightness)
        case 4: return SIMD3(t, p, brightness)
        default: return SIMD3(brightness, p, q)
        }
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(palette: Palette.all[0])
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
