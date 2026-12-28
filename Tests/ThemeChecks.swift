// Checks for the window's colours, which are taken from the backdrop in use.

import Foundation
import simd

func runThemeChecks() {
    section("Window colours")

    let themes = Palette.all.map { ($0, Theme(palette: $0)) }

    for (name, colour) in [("Save", Theme.saveRGB), ("Copy", Theme.copyRGB), ("Share", Theme.shareRGB), ("Close", Theme.closeRGB)] {
        check(Theme.contrast(SIMD3(1, 1, 1), colour) >= 4.5, "white words can be read on the \(name) tab")
    }

    // The waiting window is dyed by whatever colour its backdrop has drifted to.
    check(Palette.all.allSatisfy { Theme(glow: $0.glow) == Theme(palette: $0) },
          "a palette's own colour dyes the window exactly as the palette does")
    var weakest = Double.infinity
    for own in Palette.all {
        let round = (ColourDrift.rest + ColourDrift.change) * Double(ColourDrift.round(from: own).count)
        for tick in 0...Int(round * 4) {
            let theme = Theme(glow: ColourDrift.colours(from: own, at: Double(tick) / 4).glow)
            weakest = min(weakest, Theme.contrast(theme.accentRGB, theme.trayRGB))
        }
    }
    check(weakest >= 8, "all the way round the colours, the accent stands out on the tray (weakest \(weakest))")
    for (palette, theme) in themes {
        check(Theme.contrast(theme.onAccentRGB, theme.accentRGB) >= 7,
              "\(palette.id): text on the accent is easy to read")
        check(Theme.contrast(Theme.inkRGB, theme.trayRGB) >= 11 && Theme.contrast(Theme.inkRGB, theme.benchRGB) >= 11,
              "\(palette.id): text on the window is easy to read")
        check(Theme.contrast(theme.accentRGB, theme.trayRGB) >= 7, "\(palette.id): the accent stands out from the window")
        check(theme.benchRGB.max() < 0.12 && theme.trayRGB.max() < 0.17 && theme.trayRGB.max() > theme.benchRGB.max(),
              "\(palette.id): the window stays dark, the controls a little lighter")
    }

    // The waiting screen's words sit on the shaded backdrop; its lightest part is the crest.
    for (palette, theme) in themes {
        let crest = SIMD3<Double>(palette.crest)
        let ground = crest * (1 - Theme.backdropShade) + theme.benchRGB * Theme.backdropShade
        let small = SIMD3<Double>(repeating: 1) * Theme.shadedTextOpacity + ground * (1 - Theme.shadedTextOpacity)
        check(Theme.contrast(small, ground) >= 4.5, "\(palette.id): the waiting screen's words can be read on the brightest wave")
    }

    check(Set(themes.map { $0.1.accentRGB }).count == Palette.all.count, "every backdrop colour gives its own accent")
    let graphite = Theme(palette: Palette.all.first { $0.id == "Graphite" }!)
    check(graphite.benchRGB.max() - graphite.benchRGB.min() < 0.01, "a grey backdrop leaves the window grey")
    let ember = Theme(palette: Palette.all.first { $0.id == "Ember" }!)
    check(ember.accentRGB.x > ember.accentRGB.z + 0.2, "a warm backdrop gives a warm accent")
    let lagoon = Theme(palette: Palette.all.first { $0.id == "Lagoon" }!)
    check(lagoon.accentRGB.z > lagoon.accentRGB.x + 0.2, "a blue backdrop gives a blue accent")

    let (h, s, b) = Theme.hsb(SIMD3(0.2, 0.6, 0.4))
    let back = Theme.rgb(hue: h, saturation: s, brightness: b)
    check(simd_distance(back, SIMD3(0.2, 0.6, 0.4)) < 0.0001, "a colour survives the trip through hue and back")
}
