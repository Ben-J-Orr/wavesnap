// Draws every backdrop style as contact sheets to look over by eye: the finished picture with a
// sample screenshot on four palettes, and bare backdrops at the size the settings show them.
// Run with ./Tests/run.sh --styles <folder>

import AppKit
import CoreGraphics
import Foundation

enum StyleSheet {
    static let palettes = ["Violet", "Ember", "Lagoon", "Peach"].compactMap { id in
        Palette.all.first { $0.id == id }
    }

    /// Three fixed "shuffles", so two runs of the sheet can be compared.
    static let shuffles: [(phase: Float, angle: Float)] = [(7.3, 2.2), (31.0, 4.6), (52.4, 0.7)]

    /// A plain light app window, the kind of thing that usually gets dressed.
    static func sampleShot() -> CGImage {
        Gallery.canvas(1200, 750, .white) {
            Gallery.fill(NSRect(x: 0, y: 0, width: 260, height: 750), Gallery.rgb(0xF0F0F3))
            Gallery.fill(NSRect(x: 260, y: 0, width: 940, height: 64), Gallery.rgb(0xF8F8FA))
            for row in 0..<6 {
                Gallery.fill(NSRect(x: 28, y: 96 + row * 48, width: 20, height: 20), Gallery.rgb(0xA0A0A8), radius: 6)
                Gallery.fill(NSRect(x: 62, y: 100 + row * 48, width: 120 + (row * 37) % 60, height: 12), Gallery.rgb(0xC9C9D0), radius: 6)
            }
            Gallery.text("Quarterly figures", in: NSRect(x: 300, y: 100, width: 700, height: 44), size: 32, weight: .semibold)
            for row in 0..<7 {
                Gallery.fill(NSRect(x: 300, y: 180 + row * 70, width: 620 + (row * 83) % 220, height: 14), Gallery.rgb(0xD6D6DC), radius: 7)
                Gallery.fill(NSRect(x: 300, y: 206 + row * 70, width: 420 + (row * 131) % 300, height: 14), Gallery.rgb(0xE6E6EA), radius: 7)
            }
        }
    }

    static func draw(_ picture: CGImage, in rect: NSRect, round: Bool = false) {
        NSGraphicsContext.saveGraphicsState()
        if round { NSBezierPath(ovalIn: rect).addClip() }
        NSImage(cgImage: picture, size: rect.size).draw(in: rect, from: .zero, operation: .copy, fraction: 1,
                                                        respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A bare backdrop the way the settings would draw a thumbnail: no grain at this size.
    static func backdrop(_ look: Look, width: Int, height: Int) -> CGImage? {
        var uniforms = look.uniforms(width: width, height: height, grainCell: 1)
        uniforms.b.w = 0
        return WaveRenderer.shared?.image(width: width, height: height, uniforms: uniforms)
    }

    static func write(_ image: CGImage, _ name: String, into folder: URL) {
        if let data = Pixels.png(image, dpi: 72) {
            try? data.write(to: folder.appendingPathComponent(name))
        }
    }

    static func make(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let styles = BackdropStyle.allCases
        let label: CGFloat = 96, gap: CGFloat = 16, header: CGFloat = 44
        let grey = Gallery.rgb(0x9A9AA2)

        // Sheet 1: the finished picture, one row per style, one column per palette.
        let shot = sampleShot()
        let cell = CGSize(width: 432, height: 294)
        let composed = Gallery.canvas(Int(label + 4 * (cell.width + gap)), Int(header + CGFloat(styles.count) * (cell.height + gap)),
                                      Gallery.rgb(0x1B1B1E)) {
            for (column, palette) in palettes.enumerated() {
                Gallery.text(palette.id, in: NSRect(x: label + CGFloat(column) * (cell.width + gap), y: 14, width: cell.width, height: 22),
                             size: 15, colour: grey, weight: .medium)
            }
            for (row, style) in styles.enumerated() {
                let y = header + CGFloat(row) * (cell.height + gap)
                Gallery.text(style.rawValue, in: NSRect(x: 14, y: y + 4, width: label, height: 24), size: 16, colour: .white, weight: .semibold)
                for (column, palette) in palettes.enumerated() {
                    var look = Look()
                    look.style = style
                    look.palette = palette
                    guard let picture = Composer.render(shot: shot, look: look) else { continue }
                    let slot = NSRect(x: label + CGFloat(column) * (cell.width + gap), y: y, width: cell.width, height: cell.height)
                    let scale = min(slot.width / CGFloat(picture.width), slot.height / CGFloat(picture.height))
                    let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
                    draw(picture, in: NSRect(x: slot.midX - size.width / 2, y: slot.midY - size.height / 2,
                                             width: size.width, height: size.height))
                    // The full-size picture too, for looking at grain and edges up close.
                    write(picture, "full-\(style.rawValue)-\(palette.id).png", into: folder)
                }
            }
        }
        write(composed, "styles-composed.png", into: folder)

        // Sheet 2: bare backdrops at thumbnail size, pixel for pixel, three shuffles of each
        // style on a dark and a light palette, as 120×80 cards and as 52×52 circles.
        let card = CGSize(width: 120, height: 80), dot: CGFloat = 52, small: CGFloat = 10
        let group = 3 * (card.width + small) + 3 * (dot + small) + 2 * gap
        let pair = palettes.filter { $0.id == "Violet" || $0.id == "Peach" }
        let thumbnails = Gallery.canvas(Int(label + CGFloat(pair.count) * group), Int(header + CGFloat(styles.count) * (card.height + gap)),
                                        Gallery.rgb(0x2A2A2E)) {
            for (index, palette) in pair.enumerated() {
                Gallery.text("\(palette.id): three shuffles at 120×80 and 52×52",
                             in: NSRect(x: label + CGFloat(index) * group, y: 14, width: group, height: 22),
                             size: 13, colour: grey, weight: .medium)
            }
            for (row, style) in styles.enumerated() {
                let y = header + CGFloat(row) * (card.height + gap)
                Gallery.text(style.rawValue, in: NSRect(x: 14, y: y + 28, width: label, height: 24), size: 16, colour: .white, weight: .semibold)
                for (index, palette) in pair.enumerated() {
                    let x = label + CGFloat(index) * group
                    for (turn, shuffle) in shuffles.enumerated() {
                        var look = Look()
                        look.style = style
                        look.palette = palette
                        look.phase = shuffle.phase
                        look.angle = shuffle.angle
                        if let picture = backdrop(look, width: Int(card.width), height: Int(card.height)) {
                            draw(picture, in: NSRect(x: x + CGFloat(turn) * (card.width + small), y: y, width: card.width, height: card.height))
                        }
                        if let picture = backdrop(look, width: Int(dot), height: Int(dot)) {
                            draw(picture, in: NSRect(x: x + 3 * (card.width + small) + gap + CGFloat(turn) * (dot + small),
                                                     y: y + (card.height - dot) / 2, width: dot, height: dot), round: true)
                        }
                    }
                }
            }
        }
        write(thumbnails, "styles-thumbnails.png", into: folder)
        print("Wrote styles-composed.png, styles-thumbnails.png and \(styles.count * palettes.count) full pictures to \(folder.path)")
    }
}
