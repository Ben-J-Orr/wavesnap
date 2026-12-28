// Checks for the parts of Wavesnap that don't need a window: auto-balance, the composer, the wave
// renderer, image loading/saving and saved settings. Run with ./Tests/run.sh

import AppKit
import CoreGraphics
import Foundation
import simd

// `./Tests/run.sh --gallery <folder>` draws the auto-balance contact sheets instead of running the checks.
if let flag = CommandLine.arguments.firstIndex(of: "--gallery"), CommandLine.arguments.count > flag + 1 {
    Gallery.make(into: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

// `./Tests/run.sh --styles <folder>` draws the backdrop style contact sheets instead.
if let flag = CommandLine.arguments.firstIndex(of: "--styles"), CommandLine.arguments.count > flag + 1 {
    StyleSheet.make(into: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

// MARK: Tiny test harness

var passed = 0
var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    if condition() {
        passed += 1
    } else {
        let extra = detail()
        failures.append(extra.isEmpty ? name : "\(name) (\(extra))")
        print("  FAIL  \(name) \(extra)")
    }
}

/// Settings made for a check are forgotten afterwards. (`run.sh` clears the empty files left over.)
func forgetDefaults(_ suite: String) {
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
}

func section(_ title: String) {
    print("• \(title)")
}

// MARK: Picture helpers (all coordinates counted from the top-left)

typealias RGBA = (r: Int, g: Int, b: Int, a: Int)

struct Bitmap {
    let width: Int, height: Int
    let data: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: Pixels.sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        data = bytes
    }

    subscript(x: Int, y: Int) -> RGBA {
        let i = (y * width + x) * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
    }

    func isDark(_ x: Int, _ y: Int) -> Bool {
        let p = self[x, y]
        return p.r < 128 && p.g < 128 && p.b < 128
    }

    /// Gaps between the picture's edges and its dark content: left, top, right, bottom.
    func darkMargins() -> [Int]? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where isDark(x, y) {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        return maxX < 0 ? nil : [minX, minY, width - 1 - maxX, height - 1 - maxY]
    }
}

let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let ink = CGColor(srgbRed: 0.08, green: 0.08, blue: 0.1, alpha: 1)

func picture(_ width: Int, _ height: Int, alpha: Bool = false, background: CGColor? = white,
             draw: (_ fill: (CGRect, CGColor) -> Void) -> Void) -> CGImage {
    let info = (alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: Pixels.sRGB, bitmapInfo: info)!
    if let background {
        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    draw { rect, colour in
        ctx.setFillColor(colour)
        ctx.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    return ctx.makeImage()!
}

func close(_ a: Int, _ b: Int, within tolerance: Int = 1) -> Bool { abs(a - b) <= tolerance }

// MARK: Auto-balance

section("Auto-balance")

do {
    // A block sitting off-centre on a white page: every side is clear background.
    let page = picture(400, 300) { fill in fill(CGRect(x: 40, y: 100, width: 200, height: 100), ink) }
    let result = Balance.apply(to: page)
    check(result != nil, "off-centre block is rebalanced")
    if let result, let margins = Bitmap(result).darkMargins() {
        check(Set(margins).count == 1, "all four gaps come out equal", "\(margins)")
        check(result.width - margins[0] - margins[2] == 200 && result.height - margins[1] - margins[3] == 100,
              "content keeps its size", "\(result.width)x\(result.height) \(margins)")
        check(margins[0] == 28, "gap is held to the upper limit for a small block", "\(margins[0])")
    }
}

do {
    // Captured tight against the text: a little breathing room is added.
    let page = picture(300, 200) { fill in fill(CGRect(x: 2, y: 2, width: 296, height: 196), ink) }
    let result = Balance.apply(to: page)
    check(result != nil, "tight capture gets room added")
    if let result, let margins = Bitmap(result).darkMargins() {
        check(Set(margins).count == 1 && margins[0] >= 10, "tight capture gap is even and at least 10px", "\(margins)")
        check(result.width > 300 && result.height > 200, "tight capture grows")
    }
}

do {
    // A paragraph, a line gap, then a line of "text" running off the bottom: that edge is cut,
    // the other three are clear.
    let page = picture(400, 400) { fill in
        fill(CGRect(x: 60, y: 40, width: 280, height: 260), ink)
        for column in stride(from: 60, to: 340, by: 20) {
            fill(CGRect(x: column, y: 340, width: 6, height: 60), ink)
        }
    }
    let result = Balance.apply(to: page)
    check(result != nil, "passage cut at the bottom is treated")
    if let result {
        let bitmap = Bitmap(result)
        let bottomRow = (0..<bitmap.width).allSatisfy { bitmap[$0, bitmap.height - 1].r >= 235 }
        check(bottomRow, "cut edge fades out to the page colour")
        // From the bottom: 60px of cut line, a 40px gap, then the paragraph. The fade reaches
        // 120px up, so it takes in the paragraph's last 20px.
        let middle = bitmap.width / 2
        let untouched = bitmap[middle, bitmap.height - 130].r
        let thinning = bitmap[middle, bitmap.height - 103].r
        check(untouched < 30, "the paragraph beyond the fade is untouched", "\(untouched)")
        check(thinning > 40 && thinning < 235, "the line before the cut is thinning out", "\(thinning)")
        let cutLine = (0..<bitmap.width).allSatisfy { bitmap[$0, bitmap.height - 30].r > 180 }
        check(cutLine, "the cut line itself is nearly gone")
        if let margins = bitmap.darkMargins() {
            check(margins[0] == margins[1] && margins[1] == margins[2], "the three clear sides get one gap", "\(margins)")
        }
        check(result.width < 400, "wide side margins are trimmed", "\(result.width)")
    }
}

do {
    // Content sliced at the bottom with no line gap anywhere near: not a passage, so hands off.
    let page = picture(400, 300) { fill in
        fill(CGRect(x: 60, y: 40, width: 280, height: 160), ink)
        for column in stride(from: 60, to: 340, by: 20) {
            fill(CGRect(x: column, y: 200, width: 6, height: 100), ink)
        }
    }
    check(Balance.apply(to: page) == nil, "cut content that isn't in lines is left alone")
}

do {
    // A sidebar with things in it running down the left edge: interface chrome, so nothing is changed.
    let page = picture(400, 300) { fill in
        fill(CGRect(x: 0, y: 0, width: 60, height: 300), ink)
        for row in 0..<5 { fill(CGRect(x: 10, y: 20 + row * 40, width: 40, height: 14), white) }
        fill(CGRect(x: 140, y: 100, width: 200, height: 100), ink)
    }
    check(Balance.apply(to: page) == nil, "shot with a sidebar is left alone")
}

section("Auto-balance: solid bars")

let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
let grey = CGColor(srgbRed: 0.9, green: 0.9, blue: 0.92, alpha: 1)

/// Whether any whole row or column of the picture is near-black.
func hasBlackBand(_ bitmap: Bitmap) -> Bool {
    let row = (0..<bitmap.height).contains { y in (0..<bitmap.width).allSatisfy { bitmap[$0, y].r < 20 } }
    let column = (0..<bitmap.width).contains { x in (0..<bitmap.height).allSatisfy { bitmap[x, $0].r < 20 } }
    return row || column
}

do {
    // Black bands above and below a page whose lines of text run off both sides.
    let page = picture(400, 500) { fill in
        fill(CGRect(x: 0, y: 0, width: 400, height: 50), black)
        fill(CGRect(x: 0, y: 450, width: 400, height: 50), black)
        for line in 0..<8 {
            for word in stride(from: -18, to: 400, by: 46) { fill(CGRect(x: word, y: 90 + line * 40, width: 34, height: 18), ink) }
        }
    }
    let result = Balance.apply(to: page)
    check(result != nil, "letterboxed page is treated")
    if let result {
        let bitmap = Bitmap(result)
        check(!hasBlackBand(bitmap), "black bars above and below are removed")
        check(bitmap[bitmap.width / 2, 0].r > 240 && bitmap[bitmap.width / 2, bitmap.height - 1].r > 240, "the page now runs to the top and bottom")
        check(result.width == 400, "the page keeps its width", "\(result.width)")
        let edges = (0..<bitmap.height).allSatisfy { bitmap[0, $0].r > 235 && bitmap[bitmap.width - 1, $0].r > 235 }
        check(edges, "text sliced at the sides fades to the page colour")
        check((0..<bitmap.height).contains { bitmap.isDark(180, $0) }, "the text in the middle is still there")
    }
}

do {
    // Bars at the left and right, around something that isn't a flat page.
    var generator = SystemRandomNumberGenerator()
    let ctx = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 1600,
                        space: Pixels.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let buffer = ctx.data!.bindMemory(to: UInt8.self, capacity: 400 * 200 * 4)
    for y in 0..<200 {
        for x in 0..<400 {
            let inside = x >= 60 && x < 340
            for channel in 0..<3 { buffer[(y * 400 + x) * 4 + channel] = inside ? UInt8.random(in: 60...255, using: &generator) : 0 }
        }
    }
    let result = Balance.apply(to: ctx.makeImage()!)
    check(result?.width == 280 && result?.height == 200, "bars beside a photo are cut off and nothing else changes",
          "\(result?.width ?? 0)x\(result?.height ?? 0)")
}

do {
    // A sliver of dark border along one edge only.
    let page = picture(400, 300) { fill in
        fill(CGRect(x: 0, y: 0, width: 400, height: 2), ink)
        fill(CGRect(x: 100, y: 100, width: 200, height: 100), ink)
    }
    let result = Balance.apply(to: page)
    check(result != nil, "a sliver of border along one edge is treated")
    if let result {
        let bitmap = Bitmap(result)
        check((0..<bitmap.width).allSatisfy { bitmap[$0, 0].r > 240 }, "the sliver is gone")
        if let margins = bitmap.darkMargins() { check(Set(margins).count == 1, "and the margins come out even", "\(margins)") }
    }
}

do {
    // A card with the same grey all the way round it: that grey is a margin, not bars.
    let page = picture(500, 400, background: grey) { fill in fill(CGRect(x: 40, y: 120, width: 300, height: 200), white) }
    let result = Balance.apply(to: page)
    check(result != nil, "card on a grey page is rebalanced")
    if let result {
        let bitmap = Bitmap(result)
        let corners = [bitmap[0, 0], bitmap[bitmap.width - 1, 0], bitmap[0, bitmap.height - 1], bitmap[bitmap.width - 1, bitmap.height - 1]]
        check(corners.allSatisfy { close($0.r, 230, within: 2) }, "a margin that runs all the way round is kept")
        check(result.width > 300 && result.height > 200, "the card keeps a margin on every side", "\(result.width)x\(result.height)")
    }
}

do {
    // A smooth gradient has flat-looking rows at the top, but no sharp end to them.
    let ctx = CGContext(data: nil, width: 300, height: 256, bitsPerComponent: 8, bytesPerRow: 1200,
                        space: Pixels.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let buffer = ctx.data!.bindMemory(to: UInt8.self, capacity: 300 * 256 * 4)
    for y in 0..<256 { for x in 0..<300 { for channel in 0..<3 { buffer[(y * 300 + x) * 4 + channel] = UInt8(y) } } }
    check(Balance.apply(to: ctx.makeImage()!) == nil, "a gradient is not mistaken for bars")

    // Half the picture one colour and half another: nothing there is a bar.
    let halves = picture(300, 300) { fill in fill(CGRect(x: 0, y: 0, width: 300, height: 150), ink) }
    check(Balance.apply(to: halves) == nil, "a picture split into two halves is left alone")
}

do {
    // Lines of text that run off the right-hand side only.
    let page = picture(500, 400) { fill in
        for line in 0..<7 {
            for word in stride(from: 50, to: 500, by: 46) { fill(CGRect(x: word, y: 50 + line * 44, width: 34, height: 20), ink) }
        }
    }
    let result = Balance.apply(to: page)
    check(result != nil, "passage sliced down one side is treated")
    if let result {
        let bitmap = Bitmap(result)
        check((0..<bitmap.height).allSatisfy { bitmap[bitmap.width - 1, $0].r > 235 }, "the sliced side fades to the page colour")
        let firstLine = (0..<bitmap.height).first { bitmap.isDark(bitmap.width / 2 - 6, $0) || bitmap.isDark(bitmap.width / 2 + 17, $0) }
        check(firstLine != nil, "the middle of the passage is untouched")
        if let margins = bitmap.darkMargins() { check(close(margins[0], margins[1], within: 1), "the clear sides get one gap", "\(margins)") }
    }
}

do {
    // Noise: no flat background at all.
    var generator = SystemRandomNumberGenerator()
    let ctx = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
                        space: Pixels.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let buffer = ctx.data!.bindMemory(to: UInt8.self, capacity: 200 * 200 * 4)
    for i in 0..<(200 * 200 * 4) { buffer[i] = UInt8.random(in: 0...255, using: &generator) }
    check(Balance.apply(to: ctx.makeImage()!) == nil, "photo-like picture is left alone")
}

do {
    let window = picture(300, 200, alpha: true, background: nil) { fill in
        fill(CGRect(x: 10, y: 10, width: 280, height: 180), white)
        fill(CGRect(x: 60, y: 60, width: 100, height: 40), ink)
    }
    check(Balance.apply(to: window) == nil, "picture with see-through edges is left alone")

    let blank = picture(300, 200) { _ in }
    check(Balance.apply(to: blank) == nil, "blank page is left alone")

    let tiny = picture(30, 30) { fill in fill(CGRect(x: 10, y: 10, width: 5, height: 5), ink) }
    check(Balance.apply(to: tiny) == nil, "very small picture is left alone")
}

do {
    // Already even, and within the allowed range: no change.
    let page = picture(440, 340) { fill in fill(CGRect(x: 20, y: 20, width: 400, height: 300), ink) }
    check(Balance.apply(to: page) == nil, "already-balanced picture is left alone")
}

do {
    // Works on a dark page too, and running it twice changes nothing more.
    let slate = CGColor(srgbRed: 0.1, green: 0.11, blue: 0.13, alpha: 1)
    let page = picture(500, 300, background: slate) { fill in
        fill(CGRect(x: 150, y: 30, width: 300, height: 200), white)
    }
    let once = Balance.apply(to: page)
    check(once != nil, "dark page is rebalanced")
    if let once {
        let bitmap = Bitmap(once)
        let corner = bitmap[0, 0]
        check(close(corner.r, 26, within: 2) && close(corner.b, 33, within: 2), "added margin uses the page colour", "\(corner)")
        check(Balance.apply(to: once) == nil, "balancing is stable when run again")
    }
}

do {
    let big = picture(4000, 3000) { fill in fill(CGRect(x: 300, y: 900, width: 2000, height: 1200), ink) }
    let started = Date()
    let result = Balance.apply(to: big)
    let seconds = Date().timeIntervalSince(started)
    check(result != nil, "12-megapixel picture is rebalanced")
    check(seconds < 1.5, "12-megapixel balance finishes quickly", String(format: "%.2fs", seconds))
}

// MARK: Composer

section("Composer")

let sample = picture(800, 500, background: CGColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1)) { _ in }

do {
    var look = Look()
    for ratio in Ratio.allCases {
        look.ratio = ratio
        let size = Composer.canvasSize(for: sample, look: look)
        let image = Composer.render(shot: sample, look: look)
        check(image != nil, "renders at \(ratio.rawValue)")
        // A size for a social site is reached by scaling the planned picture, so its shape has to match.
        let planned = ratio.pixels.map { (width: Int($0.width), height: Int($0.height)) } ?? (width: size.width, height: size.height)
        check(abs(Double(size.width) / Double(size.height) - Double(planned.width) / Double(planned.height)) < 0.005, "\(ratio.rawValue) isn't stretched")
        check(image?.width == planned.width && image?.height == planned.height, "\(ratio.rawValue) output matches the planned size")
        check(size.width >= 800 && size.height >= 500, "\(ratio.rawValue) canvas contains the screenshot")
        if let value = ratio.value {
            check(abs(CGFloat(size.width) / CGFloat(size.height) - value) < 0.005, "\(ratio.rawValue) has the right proportions",
                  "\(size.width)x\(size.height)")
        }
    }
}

do {
    var look = Look()
    look.padding = 0
    let size = Composer.canvasSize(for: sample, look: look)
    check(size.width == 800 && size.height == 500, "zero padding gives a canvas the size of the screenshot")

    look.padding = 1
    let roomy = Composer.canvasSize(for: sample, look: look)
    look.padding = 0.5
    let medium = Composer.canvasSize(for: sample, look: look)
    check(roomy.width > medium.width && medium.width > 800, "more padding means a bigger canvas")
    check(roomy.width - 800 == roomy.height - 500, "padding is the same on all sides")
}

do {
    var look = Look()
    look.corner = 0
    look.shadow = 0
    let image = Composer.render(shot: sample, look: look)!
    let bitmap = Bitmap(image)
    let centre = bitmap[bitmap.width / 2, bitmap.height / 2]
    check(close(centre.r, 230, within: 2) && close(centre.g, 51, within: 2), "screenshot pixels pass through unchanged", "\(centre)")
    let outside = bitmap[4, 4]
    check(!(close(outside.r, 230, within: 6) && close(outside.g, 51, within: 6)), "backdrop surrounds the screenshot")

    // With square corners the screenshot's own corner is screenshot; with round ones it's backdrop.
    let insetX = (bitmap.width - 800) / 2 + 2, insetY = (bitmap.height - 500) / 2 + 2
    let square = bitmap[insetX, insetY]
    check(close(square.r, 230, within: 30) && square.g < 110, "square corners keep the screenshot's corner", "\(square)")
    look.corner = 1
    let rounded = Bitmap(Composer.render(shot: sample, look: look)!)[insetX, insetY]
    check(!(close(rounded.r, 230, within: 12) && close(rounded.g, 51, within: 12)), "rounded corners cut the corner away", "\(rounded)")
}

do {
    // The preview is a scaled-down screenshot through the same code: proportions must match.
    var look = Look()
    look.ratio = .auto
    let small = Pixels.downscaled(sample, maxSide: 400)
    let full = Composer.canvasSize(for: sample, look: look)
    let preview = Composer.canvasSize(for: small, look: look)
    let a = Double(full.width) / Double(full.height), b = Double(preview.width) / Double(preview.height)
    check(abs(a - b) < 0.01, "preview and export have the same proportions", "\(a) vs \(b)")
}

do {
    var look = Look()
    var seen = Set<Data>()
    for palette in Palette.all {
        look.palette = palette
        let image = Composer.render(shot: sample, look: look)!
        seen.insert(Data(Bitmap(image).data.prefix(4000)))
    }
    check(seen.count == Palette.all.count, "every backdrop palette looks different", "\(seen.count) distinct")

    let started = Date()
    let large = picture(3600, 2400, background: white) { fill in fill(CGRect(x: 0, y: 0, width: 3600, height: 80), ink) }
    let image = Composer.render(shot: large, look: Look())
    let seconds = Date().timeIntervalSince(started)
    check(image != nil, "large export renders")
    check(seconds < 2.5, "large export renders quickly", String(format: "%.2fs", seconds))
}

// MARK: Wave renderer

section("Wave renderer")

do {
    let look = Look()
    let renderer = WaveRenderer.shared
    check(renderer != nil, "wave shader compiles")
    if let renderer {
        let uniforms = look.uniforms(width: 320, height: 200, grainCell: 1)
        let first = renderer.image(width: 320, height: 200, uniforms: uniforms)
        check(first?.width == 320 && first?.height == 200, "renders at the asked size")
        if let first {
            let bitmap = Bitmap(first)
            var lows = 0, highs = 0
            for y in stride(from: 0, to: 200, by: 4) {
                for x in stride(from: 0, to: 320, by: 4) {
                    let p = bitmap[x, y]
                    if p.r + p.g + p.b < 150 { lows += 1 }
                    if p.r + p.g + p.b > 500 { highs += 1 }
                }
            }
            check(lows > 50 && highs > 50, "waves have both dark troughs and bright crests", "dark \(lows), bright \(highs)")
            let again = renderer.image(width: 320, height: 200, uniforms: uniforms)
            check(again.map { Bitmap($0).data == bitmap.data } ?? false, "same settings give the same picture")

            var shuffled = look
            shuffled.phase += 9
            shuffled.angle += 1.3
            let other = renderer.image(width: 320, height: 200, uniforms: shuffled.uniforms(width: 320, height: 200, grainCell: 1))
            check(other.map { Bitmap($0).data != bitmap.data } ?? false, "shuffling changes the picture")
        }
    }
}

// MARK: Images in and out

section("Images in and out")

// A photo as a phone stores it: lying on its side, with a note of how to turn it.
for (note, corner) in [(1, (30, 20)), (3, (770, 480)), (6, (480, 30)), (8, (20, 770))] {
    let stored = picture(800, 500, background: CGColor(gray: 1, alpha: 1)) { fill in
        fill(CGRect(x: 0, y: 0, width: 120, height: 80), CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    }
    let data = NSMutableData()
    let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(target, stored, [kCGImagePropertyOrientation: note] as CFDictionary)
    CGImageDestinationFinalize(target)
    let shot = Pixels.shot(from: data as Data)
    let pixel = shot.map { Bitmap($0.image)[corner.0, corner.1] }
    check(shot.map { [$0.image.width, $0.image.height] } == (note > 4 ? [500, 800] : [800, 500]) && pixel.map { $0.r > 200 && $0.g < 60 } == true,
          "a photo with turn note \(note) comes in the right way up", "\(shot?.image.width ?? 0) × \(shot?.image.height ?? 0)")
}

do {
    let data = Pixels.png(sample, dpi: 144)
    check(data != nil, "encodes a PNG")
    if let data {
        check(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]), "output really is a PNG")
        let back = Pixels.shot(from: data)
        check(back?.image.width == 800 && back?.image.height == 500, "PNG keeps its size")
        check(back.map { abs($0.dpi - 144) < 1 } ?? false, "PNG keeps its Retina resolution", "\(back?.dpi ?? 0)")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wavesnap-test-\(UUID().uuidString).png")
        try? data.write(to: url)
        check(Pixels.shot(from: url)?.image.width == 800, "loads a PNG from a file")
        try? FileManager.default.removeItem(at: url)

        // The private pasteboard keeps this off the real clipboard.
        let board = NSPasteboard.withUniqueName()
        board.clearContents()
        board.setData(data, forType: .png)
        check(Pixels.shot(from: board)?.image.height == 500, "reads a PNG from a pasteboard")
        board.clearContents()
        check(Pixels.shot(from: board) == nil, "an empty pasteboard gives nothing")
        board.releaseGlobally()
    }
    check(Pixels.shot(from: Data("not an image".utf8)) == nil, "rubbish data is refused")
    check(Pixels.shot(from: URL(fileURLWithPath: "/nonexistent/picture.png")) == nil, "a missing file is refused")
}

do {
    let clear = picture(64, 64, alpha: true, background: nil) { _ in }
    check(Pixels.isBlank(clear), "a fully see-through picture counts as blank")
    let dot = picture(64, 64, alpha: true, background: nil) { fill in fill(CGRect(x: 20, y: 20, width: 20, height: 20), ink) }
    check(!Pixels.isBlank(dot), "a picture with something in it isn't blank")
    check(!Pixels.isBlank(sample), "an opaque picture isn't blank")

    let small = Pixels.downscaled(sample, maxSide: 400)
    check(small.width == 400 && small.height == 250, "downscaling keeps proportions", "\(small.width)x\(small.height)")
    check(Pixels.downscaled(sample, maxSide: 2000).width == 800, "small pictures aren't scaled up")
}

// MARK: Saved settings

section("Saved settings")

do {
    let defaults = UserDefaults.standard
    let before = defaults.dictionary(forKey: "look")
    defer {
        if let before { defaults.set(before, forKey: "look") } else { defaults.removeObject(forKey: "look") }
    }

    defaults.removeObject(forKey: "look")
    check(Look.saved() == Look(), "first launch uses the defaults")

    var look = Look()
    look.palette = Palette.all[3]
    look.padding = 0.82
    look.corner = 0.1
    look.shadow = 0
    look.size = 0.6
    look.ratio = .square
    look.balance = false
    look.shuffleWaves()
    look.save()
    let loaded = Look.saved()
    check(abs(loaded.size - 0.6) < 0.0001, "the backdrop's size is remembered")
    check(loaded.palette == look.palette && loaded.ratio == .square && loaded.balance == false, "choices are remembered")
    check(abs(loaded.padding - 0.82) < 0.0001 && loaded.shadow == 0, "slider positions are remembered")
    check(abs(loaded.phase - look.phase) < 0.001 && abs(loaded.angle - look.angle) < 0.001, "the wave pattern is remembered")

    defaults.set(["palette": "Nope", "padding": 7.0, "ratio": "9:99"], forKey: "look")
    let odd = Look.saved()
    check(odd.palette == Palette.all[0] && odd.padding == 1 && odd.ratio == .auto, "bad saved values fall back safely")
    defaults.set(["size": -3.0], forKey: "look")
    check(Look.saved().size == 0, "a bad saved backdrop size is kept in range")

    // Backdrop size: standard draws the pattern exactly as before; it doubles every quarter.
    var sized = Look()
    check(sized.zoom == 1 && sized.uniforms(width: 10, height: 10, grainCell: 1).c.w == 1,
          "the standard backdrop size leaves the pattern as it was")
    sized.size = 0
    check(abs(sized.zoom - 0.5) < 1e-9, "the smallest backdrop size halves the pattern")
    sized.size = 0.5
    check(abs(sized.zoom - 2) < 1e-9, "half way along, the pattern is twice as big")
    sized.size = 1
    check(abs(sized.zoom - 8) < 1e-9 && sized.uniforms(width: 10, height: 10, grainCell: 1).c.w == 8,
          "the largest backdrop size is eight times standard")
}

check(Set(Palette.all.map(\.id)).count == Palette.all.count, "palette names are unique")

section("Colour drift")
do {
    let step = ColourDrift.rest + ColourDrift.change
    for own in Palette.all {
        let round = ColourDrift.round(from: own)
        check(round.first == own && Set(round.map(\.id)).count == round.count,
              "\(own.id): the round starts from the palette in use and visits each colour once")
        let begin = ColourDrift.colours(from: own, at: 0)
        let resting = ColourDrift.colours(from: own, at: ColourDrift.rest)
        check(begin.glow == own.glow && begin.base == own.base && resting.crest == own.crest && resting.glow == own.glow,
              "\(own.id): it rests on the palette in use before it changes")
        let next = ColourDrift.colours(from: own, at: step)
        check(next.glow == round[1].glow && next.base == round[1].base, "\(own.id): one step on, it is the next palette")
        let half = ColourDrift.colours(from: own, at: ColourDrift.rest + ColourDrift.change / 2)
        let middle = (own.glow + round[1].glow) / 2
        check(simd_length(half.glow - middle) < 1e-5, "\(own.id): half way through a change it is half way between the two")
        let home = ColourDrift.colours(from: own, at: step * Double(round.count))
        check(home.glow == own.glow && home.base == own.base, "\(own.id): the round comes back to where it began")
    }
    let violet = Palette.all[0]
    var previous = ColourDrift.colours(from: violet, at: 0).glow
    var biggest: Float = 0
    for tick in 1...Int(step * 5 * 60) {
        let now = ColourDrift.colours(from: violet, at: Double(tick) / 60).glow
        biggest = max(biggest, simd_length(now - previous))
        previous = now
    }
    check(biggest < 0.01, "no frame of the round jumps in colour (largest step \(biggest))")
    check(!ColourDrift.round(from: violet).contains { ["Graphite", "Mist", "Peach"].contains($0.id) },
          "the grey and pale palettes are not part of the round")
}

section("Shuffle")

do {
    var look = Look()
    var alwaysNewColour = true, alwaysNewWaves = true
    var seen = Set<String>()
    for _ in 0..<200 {
        let before = look
        look.shuffle()
        if look.palette == before.palette { alwaysNewColour = false }
        if look.phase == before.phase && look.angle == before.angle { alwaysNewWaves = false }
        seen.insert(look.palette.id)
    }
    check(alwaysNewColour, "shuffle never lands on the colour already showing")
    check(alwaysNewWaves, "shuffle always changes the wave pattern")
    check(seen.count == Palette.all.count, "shuffle reaches every colour", "\(seen.count)")

    let before = look
    look.shuffleWaves()
    check(look.palette == before.palette && look != before, "re-rolling the waves keeps the colour")

    // The picture really is different, not just the numbers.
    var a = Look(), b = Look()
    b.shuffle()
    a.padding = 0.5; b.padding = 0.5
    let first = Composer.render(shot: sample, look: a), second = Composer.render(shot: sample, look: b)
    check(first != nil && second != nil && Bitmap(first!).data != Bitmap(second!).data, "a shuffled backdrop renders differently")
}

section("Window fit")

do {
    let limit = CGSize(width: 1600, height: 900)
    var keepsShape = true, staysInside = true
    for aspect in [0.2, 0.5, 0.75, 1, 1.33, 1.78, 2.5, 4, 8, 15] {
        let size = WindowFit.pictureSize(aspect: aspect, limit: limit)
        if abs(size.width / size.height - aspect) / aspect > 0.02 { keepsShape = false }
        if size.width > limit.width || size.height > limit.height { staysInside = false }
    }
    check(keepsShape, "the fitted picture keeps the screenshot's shape")
    check(staysInside, "the fitted picture never goes past the screen")

    let wide = WindowFit.pictureSize(aspect: 16.0 / 9, limit: limit)
    let square = WindowFit.pictureSize(aspect: 1, limit: limit)
    let strip = WindowFit.pictureSize(aspect: 8, limit: limit)
    let tall = WindowFit.pictureSize(aspect: 0.25, limit: limit)
    check(abs(wide.width * wide.height - WindowFit.area) / WindowFit.area < 0.02, "an ordinary picture gets the standard amount of room")
    check(abs(square.width * square.height - WindowFit.area) / WindowFit.area < 0.02, "a square picture gets the same room as a wide one")
    check(strip.width == limit.width && strip.height == 200, "a very wide strip is as wide as the screen allows", "\(strip)")
    check(tall.height == limit.height && tall.width == 225, "a tall picture is as tall as the screen allows", "\(tall)")
    let tiny = WindowFit.pictureSize(aspect: 1.5, limit: CGSize(width: 300, height: 300))
    check(tiny == CGSize(width: 300, height: 200), "a small screen still gets a fitted picture", "\(tiny)")

    // A small screenshot is shown at its own size, never enlarged.
    let small = WindowFit.pictureSize(aspect: 1.5, limit: limit, natural: CGSize(width: 300, height: 200))
    check(small == CGSize(width: 300, height: 200), "a small screenshot keeps its own size", "\(small)")
    let big = WindowFit.pictureSize(aspect: 16.0 / 9, limit: limit, natural: CGSize(width: 2400, height: 1350))
    check(big == wide, "a big screenshot is fitted as before", "\(big)")
    check(wide.width <= 840 && wide.height <= 480, "an ordinary picture takes a modest window", "\(wide)")
}

section("Snap to window")

do {
    typealias W = WindowSnap.Candidate
    let finder = W(id: 7, frame: CGRect(x: 100, y: 100, width: 900, height: 560))
    let behind = W(id: 9, frame: CGRect(x: 0, y: 0, width: 1600, height: 1000))

    check(WindowSnap.pick(selection: CGRect(x: 60, y: 60, width: 980, height: 640), windows: [finder, behind]) == 7,
          "a selection drawn loosely around a window picks that window")
    check(WindowSnap.pick(selection: CGRect(x: 108, y: 60, width: 940, height: 640), windows: [finder, behind]) == 7,
          "clipping a few points off one side still picks the window")
    check(WindowSnap.pick(selection: CGRect(x: 300, y: 250, width: 400, height: 200), windows: [finder, behind]) == nil,
          "a selection inside a window stays a plain rectangle")
    check(WindowSnap.pick(selection: CGRect(x: 100, y: 100, width: 450, height: 560), windows: [finder, behind]) == nil,
          "half a window stays a plain rectangle")
    check(WindowSnap.pick(selection: CGRect(x: 0, y: 0, width: 1600, height: 1000), windows: [finder, behind]) == nil,
          "a selection much bigger than a window that has something on top of the one behind stays a rectangle")
    check(WindowSnap.pick(selection: CGRect(x: 0, y: 0, width: 1600, height: 1000), windows: [behind]) == 9,
          "selecting a whole window exactly picks it")

    let panel = W(id: 3, frame: CGRect(x: 700, y: 300, width: 400, height: 300))
    check(WindowSnap.pick(selection: CGRect(x: 60, y: 60, width: 980, height: 640), windows: [panel, finder, behind]) == nil,
          "a window partly covered by another is not captured on its own")
    let elsewhere = W(id: 4, frame: CGRect(x: 1200, y: 700, width: 300, height: 200))
    check(WindowSnap.pick(selection: CGRect(x: 60, y: 60, width: 980, height: 640), windows: [elsewhere, finder, behind]) == 7,
          "a window in front but somewhere else doesn't get in the way")
    let tooltip = W(id: 5, frame: CGRect(x: 10, y: 10, width: 60, height: 20))
    check(WindowSnap.pick(selection: CGRect(x: 5, y: 5, width: 70, height: 30), windows: [tooltip, behind]) == nil,
          "tiny windows are never picked")
}

do {
    // A window captured on its own: rounded, with see-through corners.
    let radius = 40
    let ctx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: Pixels.sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 600, height: 400), cornerWidth: CGFloat(radius),
                       cornerHeight: CGFloat(radius), transform: nil))
    ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1))
    ctx.fillPath()
    let window = ctx.makeImage()!
    let measured = Pixels.seeThroughCorner(of: window)
    check(measured >= CGFloat(radius) - 6 && measured <= CGFloat(radius) + 1, "a captured window's corner radius is measured", "\(measured)")
    check(Pixels.seeThroughCorner(of: sample) == 0, "an ordinary picture has no see-through corner")
    check(Balance.apply(to: window) == nil, "a captured window is not auto-balanced")

    var look = Look()
    look.corner = 0
    look.shadow = 0
    look.padding = 0.5
    if let framed = Composer.render(shot: window, look: look) {
        let bitmap = Bitmap(framed)
        let x = (framed.width - 600) / 2, y = (framed.height - 400) / 2
        let corner = bitmap[x + 3, y + 3], inside = bitmap[x + 300, y + 200]
        check(!(close(corner.r, 26, within: 6) && close(corner.g, 128, within: 6) && close(corner.b, 230, within: 6)),
              "the backdrop shows through a window's rounded corners", "\(corner)")
        check(close(inside.r, 26, within: 6) && close(inside.b, 230, within: 6), "the window itself is drawn", "\(inside)")
    } else {
        check(false, "a captured window can be composed")
    }
}

runStyleChecks()
runHistoryChecks()
runMarkChecks()
runOnboardingChecks()
MainActor.assumeIsolated { runPreferencesChecks(); runExportChecks() }
runThemeChecks()
runZoomChecks()
runSharingChecks()

// MARK: Result

print("")
if failures.isEmpty {
    print("All \(passed) checks passed.")
    exit(0)
} else {
    print("\(failures.count) of \(passed + failures.count) checks failed:")
    failures.forEach { print("  - \($0)") }
    exit(1)
}
