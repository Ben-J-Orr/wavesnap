import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Builds the finished picture: wave backdrop, then the screenshot with rounded corners and shadow.
/// Every measurement is a fraction of the screenshot's size, so a scaled-down screenshot gives a
/// preview that matches the full-size export.
enum Composer {
    static let maxSide = 16384

    static func canvasSize(for shot: CGImage, look: Look) -> (width: Int, height: Int) {
        let sw = CGFloat(shot.width), sh = CGFloat(shot.height)
        let pad = CGFloat(look.padding) * 0.22 * (sw * sh).squareRoot()
        var w = sw + 2 * pad, h = sh + 2 * pad
        if let ratio = look.ratio.value {
            if w / h < ratio { w = h * ratio } else { h = w / ratio }
        }
        return (Int(w.rounded()), Int(h.rounded()))
    }

    /// Where the screenshot lies in the finished picture, from its top left.
    static func shotRect(for shot: CGImage, look: Look) -> CGRect {
        let (width, height) = canvasSize(for: shot, look: look)
        let below = ((CGFloat(height) - CGFloat(shot.height)) / 2).rounded()
        return CGRect(x: ((CGFloat(width) - CGFloat(shot.width)) / 2).rounded(),
                      y: CGFloat(height) - CGFloat(shot.height) - below,
                      width: CGFloat(shot.width), height: CGFloat(shot.height))
    }

    static func render(shot: CGImage, look: Look, marking: Marking = Marking()) -> CGImage? {
        dress(shot: suited(shot, to: look), look: look).flatMap(marking.applied).map { sized($0, for: look.ratio) }
    }

    /// A site's own size is small, and a long screenshot's canvas may be many times that. It is
    /// brought down to twice the size first: that looks the same and saves a lot of time and memory.
    private static func suited(_ shot: CGImage, to look: Look) -> CGImage {
        guard let size = look.ratio.pixels else { return shot }
        let share = 2 * size.width / CGFloat(canvasSize(for: shot, look: look).width)
        guard share < 0.9 else { return shot }
        return Pixels.downscaled(shot, maxSide: max(1, (CGFloat(max(shot.width, shot.height)) * share).rounded()))
    }

    /// For a site with a size of its own, the finished picture in exactly that size.
    private static func sized(_ picture: CGImage, for ratio: Ratio) -> CGImage {
        guard let size = ratio.pixels, let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: Pixels.sRGB,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return picture }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(origin: .zero, size: size))
        return context.makeImage() ?? picture
    }

    /// Fills `rect` with a picture, cutting off what doesn't fit.
    private static func fill(_ rect: CGRect, with picture: CGImage, in context: CGContext) {
        let w = CGFloat(picture.width), h = CGFloat(picture.height), scale = max(rect.width / w, rect.height / h)
        context.saveGState()
        context.interpolationQuality = .high
        context.clip(to: rect)
        context.draw(picture, in: CGRect(x: rect.midX - w * scale / 2, y: rect.midY - h * scale / 2, width: w * scale, height: h * scale))
        context.restoreGState()
    }

    /// The finished picture before anything is drawn on it.
    static func dress(shot: CGImage, look: Look) -> Dressed? {
        let sw = CGFloat(shot.width), sh = CGFloat(shot.height)
        let ref = (sw * sh).squareRoot()
        let (width, height) = canvasSize(for: shot, look: look)
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: Pixels.sRGB, bitmapInfo: info)
        else { return nil }

        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let waveWidth = min(width, maxSide), waveHeight = min(height, maxSide)
        let uniforms = look.uniforms(width: waveWidth, height: waveHeight,
                                     grainCell: Float(max(1, ref / 1100)))
        if look.style == .plain {
            let colour = look.palette.glow
            ctx.setFillColor(CGColor(srgbRed: CGFloat(colour.x), green: CGFloat(colour.y), blue: CGFloat(colour.z), alpha: 1))
            ctx.fill(canvas)
        } else if look.style == .picture, let picture = KeptPictures.shared.backdrop(look.picture, blur: look.blur) {
            fill(canvas, with: picture, in: ctx)
        } else if let waves = WaveRenderer.shared?.image(width: waveWidth, height: waveHeight, uniforms: uniforms) {
            ctx.draw(waves, in: canvas)
        } else {
            ctx.setFillColor(look.palette.baseColor)
            ctx.fill(canvas)
        }

        // Whole-pixel origin keeps the screenshot sharp.
        let rect = CGRect(x: ((CGFloat(width) - sw) / 2).rounded(),
                          y: ((CGFloat(height) - sh) / 2).rounded(), width: sw, height: sh)
        // A captured window brings its own rounded corners; never round less than those, so the
        // light edge drawn below follows the window's real shape.
        let radius = min(max(CGFloat(look.corner) * 0.07 * min(sw, sh), Pixels.seeThroughCorner(of: shot)),
                         min(sw, sh) / 2)
        let outline = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.interpolationQuality = .high

        // The shadow is cast by the screenshot itself (inside a transparency layer), so window
        // captures that already have see-through corners don't get a black backing.
        func drawShot(blur: CGFloat, drop: CGFloat, alpha: CGFloat) {
            ctx.saveGState()
            if alpha > 0 {
                ctx.setShadow(offset: CGSize(width: 0, height: -drop), blur: blur,
                              color: CGColor(gray: 0, alpha: alpha))
            }
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.addPath(outline)
            ctx.clip()
            ctx.draw(shot, in: rect)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        let s = CGFloat(look.shadow)
        if s > 0.01 {
            drawShot(blur: 0.10 * ref * s, drop: 0.035 * ref * s, alpha: min(0.5, 0.2 + 0.4 * s))
            drawShot(blur: 0.014 * ref * s, drop: 0.006 * ref * s, alpha: 0.3)
        } else {
            drawShot(blur: 0, drop: 0, alpha: 0)
        }

        // A faint light edge keeps dark screenshots from melting into dark waves.
        let line = max(1, ref / 900)
        let inner = rect.insetBy(dx: line / 2, dy: line / 2)
        let innerRadius = max(0, min(radius - line / 2, min(inner.width, inner.height) / 2))
        ctx.addPath(CGPath(roundedRect: inner, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.1))
        ctx.setLineWidth(line)
        ctx.strokePath()

        look.watermark.draw(in: ctx, canvas: canvas, shot: rect)
        return ctx.makeImage().map { Dressed(picture: $0, shot: shotRect(for: shot, look: look), corner: radius) }
    }
}

/// Loading and saving images.
enum Pixels {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func shot(from url: URL) -> Shot? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(shot(from:))
    }

    static func shot(from data: Data) -> Shot? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(shot(from:))
    }

    static func shot(from pasteboard: NSPasteboard) -> Shot? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
           let url = urls.first, let shot = shot(from: url) {
            return shot
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let shot = shot(from: data) { return shot }
        }
        return nil
    }

    private static func shot(from source: CGImageSource) -> Shot? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let image = upright(source, properties) ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? Double) ?? 72
        return Shot(image: image, dpi: max(dpi, 72))
    }

    /// Phones store a photo the way the sensor saw it, with a note of which way up it goes. Nil
    /// when there is no such note, or nothing to turn.
    private static func upright(_ source: CGImageSource, _ properties: [CFString: Any]?) -> CGImage? {
        guard let turn = properties?[kCGImagePropertyOrientation] as? Int, turn != 1,
              let w = properties?[kCGImagePropertyPixelWidth] as? Int, let h = properties?[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
        ] as CFDictionary)
    }

    static func png(_ image: CGImage, dpi: Double) -> Data? { encode(image, dpi: dpi, as: .png) }

    /// What a picture's data says it is, for sending it somewhere.
    static func mime(of data: Data) -> String {
        if data.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        return data.dropFirst(4).starts(with: Array("ftyp".utf8)) ? "image/heic" : "image/png"
    }

    static func encode(_ image: CGImage, dpi: Double, as kind: FileKind, quality: Double = 0.86) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, kind.type.identifier as CFString, 1, nil) else { return nil }
        var properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if kind != .png { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// True when every pixel is see-through, which is what a refused screen capture looks like.
    static func isBlank(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        return stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 0 }
    }

    /// How far in from the top-left the picture stays see-through: the corner radius of a window
    /// captured on its own, 0 for an ordinary rectangular picture.
    static func seeThroughCorner(of image: CGImage) -> CGFloat {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return 0
        default: break
        }
        let width = min(image.width, max(image.height, 1) / 2, 400)
        guard width > 1, let row = image.cropping(to: CGRect(x: 0, y: 0, width: width, height: 1)) else { return 0 }
        var pixels = [UInt8](repeating: 0, count: width * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(row, in: CGRect(x: 0, y: 0, width: width, height: 1))
            return true
        }
        guard drawn, let solid = (0..<width).first(where: { pixels[$0 * 4 + 3] > 200 }) else { return 0 }
        return CGFloat(solid)
    }

    static func downscaled(_ image: CGImage, maxSide: CGFloat) -> CGImage {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxSide else { return image }
        let scale = maxSide / longest
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: sRGB, bitmapInfo: info) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? image
    }
}
