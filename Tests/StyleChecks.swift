// Checks that every backdrop style draws, looks like itself and nothing else, follows the seed
// and the palette, and shows the same picture at any size. Called from main.swift.

import CoreGraphics
import Foundation

/// A bare backdrop with no grain, so two renders can be compared pixel by pixel.
private func plainBackdrop(_ look: Look, _ width: Int, _ height: Int) -> Bitmap? {
    var uniforms = look.uniforms(width: width, height: height, grainCell: 1)
    uniforms.b.w = 0
    return WaveRenderer.shared?.image(width: width, height: height, uniforms: uniforms).map { Bitmap($0) }
}

/// Average difference per colour channel, 0...255.
private func difference(_ a: Bitmap, _ b: Bitmap) -> Double {
    guard a.width == b.width, a.height == b.height else { return 255 }
    var total = 0
    for i in stride(from: 0, to: a.data.count, by: 4) {
        total += abs(Int(a.data[i]) - Int(b.data[i])) + abs(Int(a.data[i + 1]) - Int(b.data[i + 1]))
            + abs(Int(a.data[i + 2]) - Int(b.data[i + 2]))
    }
    return Double(total) / Double(a.width * a.height * 3)
}

/// Brightness of each pixel, 0...255.
private func lumas(_ bitmap: Bitmap) -> [Double] {
    stride(from: 0, to: bitmap.data.count, by: 4).map { (i: Int) -> Double in
        let r = Double(bitmap.data[i]), g = Double(bitmap.data[i + 1]), b = Double(bitmap.data[i + 2])
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}

private func average(_ values: [Double]) -> Double {
    values.reduce(0, +) / Double(max(values.count, 1))
}

private func shrunk(_ image: CGImage, _ width: Int, _ height: Int) -> Bitmap? {
    let info = CGImageAlphaInfo.noneSkipLast.rawValue
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: Pixels.sRGB, bitmapInfo: info) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage().map { Bitmap($0) }
}

func runStyleChecks() {
    section("Backdrop styles")

    guard let renderer = WaveRenderer.shared else {
        check(false, "backdrop shader compiles")
        return
    }
    let styles = BackdropStyle.allCases
    let light = Palette.all.filter { $0.id == "Mist" || $0.id == "Peach" }
    let dark = Palette.all.filter { !light.contains($0) }
    check(light.count == 2 && dark.count == 6, "palettes split into two light and six dark")

    func look(_ style: BackdropStyle) -> Look {
        var look = Look()
        look.style = style
        return look
    }

    var plain: [BackdropStyle: Bitmap] = [:]
    for style in styles {
        let name = style.rawValue
        let base = look(style)

        guard let bitmap = plainBackdrop(base, 320, 200) else {
            check(false, "\(name) renders at 320×200")
            continue
        }
        check(bitmap.width == 320 && bitmap.height == 200, "\(name) renders at 320×200")
        plain[style] = bitmap

        // Not one flat colour: the brightest and darkest tenths are well apart.
        let sorted = lumas(bitmap).sorted()
        let spread = sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10]
        check(spread > 20, "\(name) is not one flat colour", "brightness spread \(Int(spread))")

        // The seed: phase alone, angle alone, and a full shuffle each rearrange the picture.
        var moved = base
        moved.phase += 9
        var turned = base
        turned.angle += 1.3
        var shuffled = base
        shuffled.phase = 41.7
        shuffled.angle = 5.1
        for (what, other) in [("phase", moved), ("angle", turned), ("phase and angle", shuffled)] {
            let change = plainBackdrop(other, 320, 200).map { difference(bitmap, $0) } ?? 0
            check(change > 4, "\(name) changes with \(what)", String(format: "average change %.1f", change))
        }

        // The palette.
        var recoloured = base
        recoloured.palette = Palette.all[2]
        let recolour = plainBackdrop(recoloured, 320, 200).map { difference(bitmap, $0) } ?? 0
        check(recolour > 4, "\(name) changes with the palette", String(format: "average change %.1f", recolour))

        // Same picture at any size: a render four times as big, shrunk, matches the small one.
        var big = base.uniforms(width: 1280, height: 800, grainCell: 1)
        big.b.w = 0
        if let large = renderer.image(width: 1280, height: 800, uniforms: big), let small = shrunk(large, 320, 200) {
            let drift = difference(bitmap, small)
            check(drift < 3, "\(name) is the same picture at 320×200 and 1280×800", String(format: "average difference %.2f", drift))
        } else {
            check(false, "\(name) renders at 1280×800")
        }

        // Size: at twice the size, the picture is the middle of the standard one, enlarged.
        // Bloom, Bars and Rays are laid out from the picture's edges, so they grow where they
        // stand instead: the bars still rise from the foot of the picture.
        let fromEdges: Set<BackdropStyle> = [.bloom, .bars, .rays]
        var doubled = base
        doubled.size = 0.5
        var wide = base.uniforms(width: 640, height: 400, grainCell: 1)
        wide.b.w = 0
        var zoomed = doubled.uniforms(width: 320, height: 200, grainCell: 1)
        zoomed.b.w = 0
        if let whole = renderer.image(width: 640, height: 400, uniforms: wide),
           let middle = whole.cropping(to: CGRect(x: 160, y: 100, width: 320, height: 200)),
           let enlarged = renderer.image(width: 320, height: 200, uniforms: zoomed) {
            let drift = difference(Bitmap(enlarged), Bitmap(middle))
            if !fromEdges.contains(style) {
                check(drift < 3, "\(name) at twice the size shows the middle of the pattern", String(format: "average difference %.2f", drift))
            }
            check(difference(Bitmap(enlarged), bitmap) > 1, "\(name) changes with the size")
        } else {
            check(false, "\(name) renders at twice the size")
        }

        // Grain: on by default, gone at strength 0 whatever the cell size.
        let grainy = renderer.image(width: 320, height: 200, uniforms: base.uniforms(width: 320, height: 200, grainCell: 1))
        check(grainy.map { Bitmap($0).data != bitmap.data } ?? false, "\(name) carries the film grain")
        var coarse = base.uniforms(width: 320, height: 200, grainCell: 3)
        coarse.b.w = 0
        let ungrained = renderer.image(width: 320, height: 200, uniforms: coarse)
        check(ungrained.map { Bitmap($0).data == bitmap.data } ?? false, "\(name) has no grain at strength 0")

        // Light palettes stay light and dark ones dark.
        for palette in Palette.all {
            var tinted = base
            tinted.palette = palette
            guard let render = plainBackdrop(tinted, 320, 200) else {
                check(false, "\(name) renders on \(palette.id)")
                continue
            }
            let brightness = average(lumas(render))
            if light.contains(palette) {
                check(brightness > 170, "\(name) on \(palette.id) is light", "average brightness \(Int(brightness))")
            } else {
                check(brightness < 128, "\(name) on \(palette.id) is dark", "average brightness \(Int(brightness))")
            }
        }

        // Fast enough for a 4K export. The first frame at a new size pays for setting up the
        // texture, so time the second.
        let export = base.uniforms(width: 3840, height: 2160, grainCell: 2)
        _ = renderer.image(width: 3840, height: 2160, uniforms: export)
        let start = Date()
        let frame = renderer.image(width: 3840, height: 2160, uniforms: export)
        let seconds = Date().timeIntervalSince(start)
        check(frame != nil && seconds < 0.5, "\(name) renders 3840×2160 in under half a second", String(format: "%.3f s", seconds))
    }

    // Every style is its own picture.
    for (index, first) in styles.enumerated() {
        for second in styles[(index + 1)...] {
            guard let a = plain[first], let b = plain[second] else { continue }
            let apart = difference(a, b)
            check(apart > 8, "\(first.rawValue) and \(second.rawValue) look different", String(format: "average difference %.1f", apart))
        }
    }

    // A style number the shader doesn't know falls back to the waves.
    var unknown = look(.waves).uniforms(width: 320, height: 200, grainCell: 1)
    unknown.b.w = 0
    unknown.c.z = 99
    let fallback = renderer.image(width: 320, height: 200, uniforms: unknown)
    check(fallback.map { Bitmap($0).data } == plain[.waves]?.data, "an unknown style number draws the waves")
}
