// Draws a set of realistic screenshots, runs each through auto-balance, and lays the results out
// as contact sheets to look over by eye: before, after, and the finished picture on a backdrop.
// Run with ./Tests/run.sh --gallery <folder>

import AppKit
import CoreGraphics
import Foundation

enum Gallery {
    struct Case {
        let name: String
        /// What auto-balance ought to do with it.
        let expect: String
        let image: CGImage
    }

    // MARK: Drawing helpers (coordinates from the top-left)

    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    static func canvas(_ width: Int, _ height: Int, _ background: NSColor, draw: () -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: Pixels.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        background.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    static func fill(_ rect: NSRect, _ colour: NSColor, radius: CGFloat = 0) {
        colour.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    static func text(_ string: String, in rect: NSRect, size: CGFloat = 22, colour: NSColor = rgb(0x1D1D1F),
                     font name: String = "Georgia", spacing: CGFloat = 9, weight: NSFont.Weight? = nil) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = spacing
        let font = weight.map { NSFont.systemFont(ofSize: size, weight: $0) }
            ?? NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size)
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: style])
            .draw(with: rect, options: [.usesLineFragmentOrigin])
    }

    static func crop(_ image: CGImage, _ rect: CGRect) -> CGImage { image.cropping(to: rect)! }

    /// Puts bars of `colour` on two opposite sides of a picture.
    static func barred(_ image: CGImage, top: Int = 0, bottom: Int = 0, left: Int = 0, right: Int = 0,
                       colour: NSColor = .black) -> CGImage {
        canvas(image.width + left + right, image.height + top + bottom, colour) {
            NSGraphicsContext.current!.cgContext.saveGState()
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.translateBy(x: CGFloat(left), y: CGFloat(top + image.height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            ctx.restoreGState()
        }
    }

    static let prose = """
    The ferry left at six, before the cafés had put their chairs out, and for the first hour the \
    only sound on deck was the flag working against its rope. Ines kept the map folded in her \
    coat. She had drawn the route so many times that winter that she no longer needed it, but \
    she liked the weight of it there. When the island finally showed, it was lower than she had \
    imagined and greener, a long flat line with one white building at the end of it, and nobody \
    on the rail said anything at all until the engines changed their note.
    """

    static let code = """
    func nextBackdrop(after current: Palette) -> Palette {
        let others = Palette.all.filter { $0 != current }
        return others.randomElement() ?? current
    }

    // Every new screenshot gets a different one.
    look.palette = nextBackdrop(after: look.palette)
    look.phase = .random(in: 0...60)
    """

    /// A full page of the passage: cream paper, text with margins all round.
    static func proseBlock(width: Int = 1500, height: Int = 620) -> CGImage {
        canvas(width, height, rgb(0xFBFAF7)) {
            text(prose + "\n" + prose, in: NSRect(x: 90, y: 70, width: width - 180, height: height * 2), size: 30, spacing: 14)
        }
    }

    // MARK: The test pictures

    static func cases() -> [Case] {
        let cream = rgb(0xFBFAF7)
        var all: [Case] = []

        // Text that fills the whole page, to cut pieces out of.
        let wall = canvas(1600, 1200, cream) {
            text(prose + " " + prose + " " + prose + " " + prose, in: NSRect(x: -40, y: -20, width: 1680, height: 2000), size: 30, spacing: 14)
        }

        all.append(Case(name: "Passage between black bars, text sliced both sides",
                        expect: "bars removed, sliced letters fade at both sides",
                        image: barred(crop(wall, CGRect(x: 300, y: 196, width: 520, height: 600)), top: 70, bottom: 70)))

        all.append(Case(name: "Passage sitting off-centre on its page",
                        expect: "margins made even",
                        image: canvas(1300, 560, cream) {
                            text(prose, in: NSRect(x: 40, y: 150, width: 900, height: 600))
                        }))

        all.append(Case(name: "Passage captured tight against the letters",
                        expect: "a little room added all round",
                        image: crop(canvas(1000, 400, cream) {
                            text(prose, in: NSRect(x: 30, y: 30, width: 940, height: 600))
                        }, CGRect(x: 28, y: 32, width: 944, height: 300))))

        all.append(Case(name: "Passage cut off through its last line",
                        expect: "last lines fade out",
                        image: canvas(1100, 416, cream) {
                            text(prose + " " + prose, in: NSRect(x: 70, y: 60, width: 960, height: 900))
                        }))

        all.append(Case(name: "Passage cut through at top and bottom",
                        expect: "both ends fade out",
                        image: crop(canvas(1100, 700, cream) {
                            text(prose + " " + prose, in: NSRect(x: 70, y: 0, width: 960, height: 1200))
                        }, CGRect(x: 0, y: 46, width: 1100, height: 310))))

        all.append(Case(name: "Passage sliced down the right side only",
                        expect: "right edge fades, other margins even",
                        image: crop(canvas(1100, 500, cream) {
                            text(prose, in: NSRect(x: 80, y: 60, width: 1300, height: 600))
                        }, CGRect(x: 0, y: 0, width: 900, height: 360))))

        all.append(Case(name: "Dark code block, off-centre",
                        expect: "margins made even, dark page colour kept",
                        image: canvas(1200, 520, rgb(0x16181D)) {
                            text(code, in: NSRect(x: 36, y: 180, width: 1000, height: 400), size: 22,
                                 colour: rgb(0xD7DAE0), font: "Menlo", spacing: 8)
                        }))

        all.append(Case(name: "Page between black bars at left and right",
                        expect: "bars removed, margins made even",
                        image: barred(canvas(700, 420, cream) {
                            text(prose, in: NSRect(x: 60, y: 50, width: 580, height: 600), size: 19)
                        }, left: 120, right: 120)))

        all.append(Case(name: "Sliver of a dark window border caught along the top",
                        expect: "sliver removed, margins made even",
                        image: barred(canvas(900, 380, .white) {
                            text(prose, in: NSRect(x: 60, y: 40, width: 780, height: 600), size: 20, font: "Helvetica Neue")
                        }, top: 3, colour: rgb(0x3A3A3C))))

        all.append(Case(name: "Letterboxed photo-like picture",
                        expect: "bars removed, picture untouched",
                        image: barred(canvas(900, 380, rgb(0x2B4C7E)) {
                            NSGradient(colors: [rgb(0xF6C177), rgb(0xEB6F92), rgb(0x31748F), rgb(0x191724)])!
                                .draw(in: NSRect(x: 0, y: 0, width: 900, height: 380), angle: 55)
                            fill(NSRect(x: 560, y: 60, width: 150, height: 150), rgb(0xFFF4D6), radius: 75)
                        }, top: 90, bottom: 90)))

        all.append(Case(name: "White card on a grey page, margin all round",
                        expect: "grey margin kept and made even (it is a margin, not a bar)",
                        image: canvas(1000, 520, rgb(0xE9E9EC)) {
                            fill(NSRect(x: 60, y: 130, width: 620, height: 300), .white, radius: 18)
                            text("Storage almost full", in: NSRect(x: 96, y: 166, width: 540, height: 40), size: 26, weight: .semibold)
                            text("You have used 46.2 GB of 50 GB. Remove a few large files or add more space to keep backing up.",
                                 in: NSRect(x: 96, y: 216, width: 540, height: 120), size: 19, colour: rgb(0x55555A), weight: .regular)
                            fill(NSRect(x: 96, y: 350, width: 170, height: 44), rgb(0x0A84FF), radius: 10)
                            text("Manage", in: NSRect(x: 140, y: 360, width: 120, height: 30), size: 18, colour: .white, weight: .medium)
                        }))

        all.append(Case(name: "App window piece: sidebar and toolbar",
                        expect: "left alone",
                        image: canvas(1000, 520, .white) {
                            fill(NSRect(x: 0, y: 0, width: 230, height: 520), rgb(0xECECEF))
                            fill(NSRect(x: 230, y: 0, width: 770, height: 56), rgb(0xF6F6F8))
                            for (row, title) in ["Inbox", "Drafts", "Sent", "Archive", "Bin"].enumerated() {
                                fill(NSRect(x: 22, y: 84 + row * 44, width: 18, height: 18), rgb(0x8E8E93), radius: 5)
                                text(title, in: NSRect(x: 52, y: 82 + row * 44, width: 150, height: 30), size: 17, weight: .regular)
                            }
                            for item in 0..<3 { fill(NSRect(x: 260 + item * 46, y: 16, width: 26, height: 26), rgb(0xB8B8BF), radius: 7) }
                            for row in 0..<5 {
                                text("Quarterly figures, draft \(row + 1)", in: NSRect(x: 262, y: 84 + row * 82, width: 500, height: 30), size: 18, weight: .semibold)
                                text("Sent over the latest numbers with two notes on the forecast.",
                                     in: NSRect(x: 262, y: 112 + row * 82, width: 700, height: 30), size: 16, colour: rgb(0x6E6E73), weight: .regular)
                                fill(NSRect(x: 262, y: 150 + row * 82, width: 738, height: 1), rgb(0xE2E2E6))
                            }
                        }))

        all.append(Case(name: "Soft gradient with no flat background",
                        expect: "left alone",
                        image: canvas(900, 420, .black) {
                            NSGradient(colors: [rgb(0x0F2027), rgb(0x2C5364), rgb(0xA8C0C8)])!
                                .draw(in: NSRect(x: 0, y: 0, width: 900, height: 420), angle: 90)
                        }))

        all.append(Case(name: "Chat bubbles with uneven space around them",
                        expect: "margins made even, bubbles untouched",
                        image: canvas(1100, 560, .white) {
                            fill(NSRect(x: 420, y: 90, width: 520, height: 64), rgb(0x0A84FF), radius: 26)
                            text("Are we still on for Thursday at the usual place?", in: NSRect(x: 446, y: 108, width: 480, height: 30), size: 19, colour: .white, weight: .regular)
                            fill(NSRect(x: 180, y: 176, width: 420, height: 64), rgb(0xE9E9EB), radius: 26)
                            text("Yes. I booked the table for seven.", in: NSRect(x: 206, y: 194, width: 380, height: 30), size: 19, weight: .regular)
                            fill(NSRect(x: 620, y: 262, width: 320, height: 64), rgb(0x0A84FF), radius: 26)
                            text("Perfect, see you then.", in: NSRect(x: 646, y: 280, width: 280, height: 30), size: 19, colour: .white, weight: .regular)
                        }))

        return all
    }

    // MARK: Contact sheets

    static func make(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let all = cases()
        var look = Look()
        look.padding = 0.35
        look.shadow = 0.5

        let cell = CGSize(width: 560, height: 330), gap: CGFloat = 26, header: CGFloat = 74
        let perSheet = 5
        var sheet = 0
        var index = 0
        while index < all.count {
            let group = Array(all[index..<min(index + perSheet, all.count)])
            let width = Int(gap + 3 * (cell.width + gap))
            let height = Int(CGFloat(group.count) * (header + cell.height + gap) + gap + 30)
            let image = canvas(width, height, rgb(0x1B1B1E)) {
                for (column, title) in ["Screenshot", "After auto-balance", "Finished picture"].enumerated() {
                    text(title, in: NSRect(x: gap + CGFloat(column) * (cell.width + gap), y: 14, width: cell.width, height: 24),
                         size: 15, colour: rgb(0x9A9AA2), weight: .medium)
                }
                for (row, item) in group.enumerated() {
                    let y = 44 + CGFloat(row) * (header + cell.height + gap)
                    let balanced = Balance.apply(to: item.image)
                    let outcome = balanced.map { "changed: \(item.image.width)×\(item.image.height) → \($0.width)×\($0.height)" } ?? "left alone"
                    text("\(index + row + 1). \(item.name)", in: NSRect(x: gap, y: y, width: CGFloat(width) - 2 * gap, height: 26),
                         size: 19, colour: .white, weight: .semibold)
                    text("Should be: \(item.expect).   Was: \(outcome).", in: NSRect(x: gap, y: y + 30, width: CGFloat(width) - 2 * gap, height: 22),
                         size: 14, colour: rgb(0xB4B4BC), weight: .regular)
                    print("\(index + row + 1). \(item.name): \(outcome)")

                    let shown: [CGImage?] = [
                        item.image, balanced ?? item.image,
                        Composer.render(shot: balanced ?? item.image, look: look),
                    ]
                    for (column, picture) in shown.enumerated() {
                        guard let picture else { continue }
                        let slot = NSRect(x: gap + CGFloat(column) * (cell.width + gap), y: y + header, width: cell.width, height: cell.height)
                        fill(slot, rgb(0x34343A), radius: 6)
                        let scale = min((slot.width - 20) / CGFloat(picture.width), (slot.height - 20) / CGFloat(picture.height), 1)
                        let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
                        let target = NSRect(x: slot.midX - size.width / 2, y: slot.midY - size.height / 2, width: size.width, height: size.height)
                        // A magenta outline shows exactly where each picture ends.
                        fill(target.insetBy(dx: -1, dy: -1), rgb(0xFF2D95))
                        NSImage(cgImage: picture, size: size).draw(in: target, from: .zero, operation: .copy, fraction: 1,
                                                                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                    }
                    if let balanced, let data = Pixels.png(balanced, dpi: 144) {
                        try? data.write(to: folder.appendingPathComponent(String(format: "case-%02d-after.png", index + row + 1)))
                    }
                    if let data = Pixels.png(item.image, dpi: 144) {
                        try? data.write(to: folder.appendingPathComponent(String(format: "case-%02d-before.png", index + row + 1)))
                    }
                }
            }
            sheet += 1
            if let data = Pixels.png(image, dpi: 72) {
                try? data.write(to: folder.appendingPathComponent("sheet-\(sheet).png"))
            }
            index += perSheet
        }
        print("Wrote \(sheet) sheets to \(folder.path)")
    }
}
