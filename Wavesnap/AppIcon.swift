import AppKit

/// The app's icon: a white W, itself drawn as a wave, over Wavesnap's own violet waves.
/// `build.sh` asks for it with `Wavesnap --iconset <folder>` and puts it in the app, so the Dock and
/// Finder have it even while Wavesnap isn't running.
enum AppIcon {
    /// Deeper than the Violet backdrop, whose near-white crests would swallow a white letter.
    private static let palette = Palette("Icon", crest: 0xAD97FF, glow: 0x6A45F5, base: 0x1B0D57)

    /// The pictures an .iconset folder is made of: name, and side in pixels.
    static let files: [(name: String, side: Int)] = [16, 32, 128, 256, 512].flatMap { points in
        [("icon_\(points)x\(points).png", points), ("icon_\(points)x\(points)@2x.png", points * 2)]
    }

    /// The tile alone, edge to edge with square corners, for places that round it themselves.
    static func tile(side: Int) -> CGImage? {
        guard let context = context(side: side) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: side, height: side)
        guard drawTile(in: whole, of: context, bold: side < 100) else { return nil }
        return context.makeImage()
    }

    /// The whole icon on a clear square: the rounded tile with the margin and soft shadow that
    /// macOS icons have (824 of 1024 across).
    static func icon(side: Int) -> CGImage? {
        guard let context = context(side: side) else { return nil }
        let unit = CGFloat(side) / 1024
        let tile = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
        let outline = CGPath(roundedRect: tile, cornerWidth: 186 * unit, cornerHeight: 186 * unit, transform: nil)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 22 * unit, color: CGColor(gray: 0, alpha: 0.3))
        context.addPath(outline)
        context.setFillColor(palette.baseColor)
        context.fillPath()
        context.restoreGState()

        context.addPath(outline)
        context.clip()
        guard drawTile(in: tile, of: context, bold: side <= 64) else { return nil }
        return context.makeImage()
    }

    /// Writes every size `iconutil` needs into a folder. False if anything couldn't be drawn.
    static func write(to folder: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in files {
                guard let image = icon(side: file.side),
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { return false }
                try data.write(to: folder.appendingPathComponent(file.name))
            }
            return true
        } catch {
            return false
        }
    }

    /// The waves and the W. `bold` thickens the letter, which small sizes need to stay readable.
    private static func drawTile(in tile: CGRect, of context: CGContext, bold: Bool) -> Bool {
        var look = Look()
        look.palette = palette
        look.phase = 26
        look.angle = 2.4
        // Drawn large and scaled down, so every size shows the same waves.
        let side = 1024
        var uniforms = look.uniforms(width: side, height: side, grainCell: 1)
        uniforms.b.w = 0
        guard let waves = WaveRenderer.shared?.image(width: side, height: side, uniforms: uniforms) else { return false }
        context.draw(waves, in: tile)

        // The letter is laid out on a tile 824 across.
        let unit = tile.width / 824
        var place = CGAffineTransform(translationX: tile.minX, y: tile.minY).scaledBy(x: unit, y: unit)
        let stroke = letter.copy(strokingWithWidth: bold ? 122 : 106, lineCap: .round, lineJoin: .round, miterLimit: 10)
        guard let shape = stroke.copy(using: &place) else { return false }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -12 * unit), blur: 36 * unit, color: CGColor(gray: 0, alpha: 0.38))
        context.addPath(shape)
        context.setFillColor(.white)
        context.fillPath()
        context.restoreGState()
        return true
    }

    /// Two troughs with a crest between them.
    private static let letter: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 158, y: 581))
        path.addCurve(to: CGPoint(x: 288, y: 243), control1: CGPoint(x: 178, y: 411), control2: CGPoint(x: 218, y: 243))
        path.addCurve(to: CGPoint(x: 412, y: 491), control1: CGPoint(x: 362, y: 243), control2: CGPoint(x: 352, y: 491))
        path.addCurve(to: CGPoint(x: 536, y: 243), control1: CGPoint(x: 472, y: 491), control2: CGPoint(x: 462, y: 243))
        path.addCurve(to: CGPoint(x: 666, y: 581), control1: CGPoint(x: 606, y: 243), control2: CGPoint(x: 646, y: 411))
        return path
    }()

    private static func context(side: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }
}
