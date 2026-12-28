import CoreGraphics
import CoreText
import Foundation
import AppKit

/// Something drawn on a screenshot: an arrow, a shape, some words, or a part that is blurred or
/// covered. Points are in pixels of the original screenshot from its top left, so a mark stays on
/// what it points at whatever the look around the screenshot does.
struct Mark: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case arrow, box, circle, text, blur, cover
        var id: String { rawValue }

        var name: String {
            switch self {
            case .arrow: "Arrow"
            case .box: "Box"
            case .circle: "Circle"
            case .text: "Text"
            case .blur: "Blur"
            case .cover: "Cover"
            }
        }

        /// Blur and cover lie over an area; the others are drawn on top of the picture.
        var isArea: Bool { self == .blur || self == .cover }
    }

    enum Colour: String, Codable, CaseIterable, Identifiable {
        case red, yellow, green, blue, white, black

        var id: String { rawValue }
        var name: String { rawValue.capitalized }

        var rgb: SIMD3<Double> {
            switch self {
            case .red: SIMD3(0.93, 0.20, 0.18)
            case .yellow: SIMD3(1.00, 0.80, 0.10)
            case .green: SIMD3(0.10, 0.60, 0.32)
            case .blue: SIMD3(0.05, 0.45, 0.95)
            case .white: SIMD3(1, 1, 1)
            case .black: SIMD3(0.09, 0.09, 0.10)
            }
        }

        var cgColor: CGColor { CGColor(srgbRed: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1) }
        /// For words on a plate of this colour.
        var words: Colour { self == .yellow || self == .white ? .black : .white }
    }

    var id = UUID()
    var kind: Kind
    /// An arrow runs from `from` to its point at `to`. The shapes and areas lie between the two.
    /// Words start at `from`.
    var from: CGPoint
    var to: CGPoint
    var colour = Colour.red
    /// How thick or big it is drawn, 0 to 1.
    var size = Mark.standardSize
    var text = ""

    static let standardSize = 0.4

    var rect: CGRect {
        CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
    }

    /// The measure everything is drawn in, so marks suit a small screenshot and a large one alike.
    static func unit(for picture: CGSize) -> CGFloat {
        min(max((picture.width * picture.height).squareRoot() / 100, 8), 36)
    }

    func line(_ unit: CGFloat) -> CGFloat { unit * (0.3 + 1.0 * size) }
    func fontSize(_ unit: CGFloat) -> CGFloat { unit * (1.4 + 3 * size) }

    // MARK: Words

    /// Space between the words and the edge of their plate, as a share of the font size.
    static let platePadding = CGSize(width: 0.5, height: 0.26)

    static func font(_ size: CGFloat) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: .bold)
        return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
    }

    private func frame(_ unit: CGFloat, widest: CGFloat) -> (setter: CTFramesetter, size: CGSize) {
        let words = NSAttributedString(string: text, attributes: [
            .font: Self.font(fontSize(unit)), .foregroundColor: NSColor(cgColor: colour.words.cgColor) ?? .white,
        ])
        let setter = CTFramesetterCreateWithAttributedString(words)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil,
                                                                CGSize(width: widest, height: .greatestFiniteMagnitude), nil)
        return (setter, CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up)))
    }

    /// Words wrap at the picture's right edge, but never into a sliver.
    func widest(in picture: CGSize, _ unit: CGFloat) -> CGFloat {
        max(picture.width - from.x - 2 * Self.platePadding.width * fontSize(unit), fontSize(unit) * 6)
    }

    /// The plate behind the words.
    func plate(in picture: CGSize) -> CGRect {
        let unit = Self.unit(for: picture), font = fontSize(unit)
        let size = frame(unit, widest: widest(in: picture, unit)).size
        return CGRect(x: from.x, y: from.y, width: size.width + 2 * Self.platePadding.width * font,
                      height: max(size.height, font * 1.2) + 2 * Self.platePadding.height * font)
    }

    // MARK: Drawing

    /// Draws the mark in the picture's own pixels, counted from the top left (`context` is set up
    /// so that y runs down). Blur isn't drawn here: it changes the picture's pixels (`Marking`).
    func draw(in context: CGContext, picture: CGSize) {
        let unit = Self.unit(for: picture), line = line(unit)
        context.saveGState()
        defer { context.restoreGState() }
        if kind != .cover {
            // A soft shadow, so a mark stands out on a picture of its own colour.
            let scale = abs(context.ctm.a)
            context.setShadow(offset: CGSize(width: 0, height: -0.12 * unit * scale), blur: 0.5 * unit * scale,
                              color: CGColor(gray: 0, alpha: 0.38))
        }
        context.setFillColor(colour.cgColor)
        context.setStrokeColor(colour.cgColor)
        context.setLineWidth(line)
        switch kind {
        case .arrow:
            context.addPath(arrow(line * 1.5))
            context.fillPath()
        case .box:
            let radius = min(line * 1.2, min(rect.width, rect.height) / 2)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
        case .circle:
            context.strokeEllipse(in: rect)
        case .cover:
            let radius = min(unit * 0.35, min(rect.width, rect.height) / 4)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        case .text:
            guard !text.isEmpty else { return }
            let plate = plate(in: picture), font = fontSize(unit)
            context.addPath(CGPath(roundedRect: plate, cornerWidth: font * 0.38, cornerHeight: font * 0.38, transform: nil))
            context.fillPath()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            let inner = plate.insetBy(dx: Self.platePadding.width * font, dy: Self.platePadding.height * font)
            // CoreText counts y upward.
            context.translateBy(x: inner.minX, y: inner.maxY)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            let setter = frame(unit, widest: widest(in: picture, unit)).setter
            let box = CGRect(x: 0, y: 0, width: inner.width + 1, height: inner.height)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: box, transform: nil), nil), context)
        case .blur:
            break
        }
    }

    /// A shaft that widens from a fine tail to a broad head.
    private func arrow(_ line: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let dx = to.x - from.x, dy = to.y - from.y
        let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
        let along = CGPoint(x: dx / length, y: dy / length), across = CGPoint(x: -along.y, y: along.x)
        // A short arrow is drawn smaller all over, so it still looks like one.
        let line = min(line, length / 5)
        let head = line * 3.6, half = line * 1.75, neck = head * 0.86
        func at(_ back: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: to.x - along.x * back + across.x * side, y: to.y - along.y * back + across.y * side)
        }
        path.move(to: at(length, line * 0.18))
        path.addLine(to: at(neck, line * 0.5))
        path.addLine(to: at(head, half))
        path.addLine(to: to)
        path.addLine(to: at(head, -half))
        path.addLine(to: at(neck, -line * 0.5))
        path.addLine(to: at(length, -line * 0.18))
        path.closeSubpath()
        return path
    }

    // MARK: Taking hold of it

    /// The points it can be pulled by: an arrow's two ends, or an area's corners.
    var handles: [CGPoint] {
        switch kind {
        case .text: []
        case .arrow: [from, to]
        default: [from, CGPoint(x: to.x, y: from.y), to, CGPoint(x: from.x, y: to.y)]
        }
    }

    mutating func pull(_ handle: Int, to point: CGPoint) {
        switch (kind, handle) {
        case (.arrow, 0): from = point
        case (.arrow, _): to = point
        case (_, 0): from = point
        case (_, 1): to.x = point.x; from.y = point.y
        case (_, 2): to = point
        default: from.x = point.x; to.y = point.y
        }
    }

    mutating func move(by change: CGSize) {
        from = CGPoint(x: from.x + change.width, y: from.y + change.height)
        to = CGPoint(x: to.x + change.width, y: to.y + change.height)
    }

    /// Whether a point is on it, give or take `reach`. A box or a circle is only its line, so what
    /// is inside can be marked too.
    func holds(_ point: CGPoint, in picture: CGSize, reach: CGFloat) -> Bool {
        let near = reach + line(Self.unit(for: picture)) / 2
        switch kind {
        case .arrow:
            let dx = to.x - from.x, dy = to.y - from.y
            let along = min(max(((point.x - from.x) * dx + (point.y - from.y) * dy) / max(dx * dx + dy * dy, 0.001), 0), 1)
            return hypot(point.x - from.x - along * dx, point.y - from.y - along * dy) <= near
        case .box:
            return rect.insetBy(dx: -near, dy: -near).contains(point) && !rect.insetBy(dx: near, dy: near).contains(point)
        case .circle:
            func inside(_ r: CGRect) -> Bool {
                guard r.width > 0, r.height > 0 else { return false }
                let x = (point.x - r.midX) / (r.width / 2), y = (point.y - r.midY) / (r.height / 2)
                return x * x + y * y <= 1
            }
            return inside(rect.insetBy(dx: -near, dy: -near)) && !(rect.width > 2 * near && rect.height > 2 * near && inside(rect.insetBy(dx: near, dy: near)))
        case .text: return plate(in: picture).contains(point)
        case .blur, .cover: return rect.contains(point)
        }
    }
}

/// A finished picture without its marks, and where the screenshot lies in it.
struct Dressed {
    let picture: CGImage
    /// In pixels from the picture's top left.
    let shot: CGRect
    /// How far the screenshot's corners are rounded.
    let corner: CGFloat
}

/// The marks on a screenshot, and where that screenshot lies in the tidied picture they are drawn
/// on (`Balance` may have trimmed it or given it more margin).
struct Marking: Equatable, Sendable {
    var marks: [Mark] = []
    /// The original screenshot's size.
    var original = CGSize.zero
    /// Where its top left corner is in the tidied picture, which is `width` pixels wide.
    var offset = CGPoint.zero
    var width: CGFloat = 0

    var isEmpty: Bool { marks.isEmpty }

    init(marks: [Mark] = [], original: CGSize = .zero, offset: CGPoint = .zero, width: CGFloat? = nil) {
        self.marks = marks
        self.original = original
        self.offset = offset
        self.width = width ?? original.width
    }

    /// The finished picture with the marks on it. It may be a smaller copy of the real thing.
    /// Nil when there isn't the memory to draw them: a picture must never go out with what was
    /// hidden still showing.
    func applied(to dressed: Dressed) -> CGImage? {
        let picture = dressed.picture, w = picture.width, h = picture.height, rect = dressed.shot
        guard !isEmpty else { return picture }
        guard width > 0, let context = Self.canvas(w, h) else { return nil }
        let scale = rect.width / width
        context.setBlendMode(.copy)
        context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        context.setBlendMode(.normal)
        context.interpolationQuality = .high
        // From here on y runs down, as it does in the marks.
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        let corner = min(dressed.corner, min(rect.width, rect.height) / 2)
        let outline = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        // What is hidden comes first, inside the screenshot's edges, so an arrow can point at it.
        context.saveGState()
        context.addPath(outline)
        context.clip()
        for mark in marks where mark.kind == .blur {
            guard blur(mark, in: context, of: picture, rect, scale) else { return nil }
        }
        for mark in marks where mark.kind == .cover { draw(mark, in: context, rect, scale) }
        context.restoreGState()
        for mark in marks where !mark.kind.isArea { draw(mark, in: context, rect, scale) }
        return context.makeImage()
    }

    private func draw(_ mark: Mark, in context: CGContext, _ rect: CGRect, _ scale: CGFloat) {
        context.saveGState()
        context.translateBy(x: rect.minX + offset.x * scale, y: rect.minY + offset.y * scale)
        context.scaleBy(x: scale, y: scale)
        mark.draw(in: context, picture: original)
        context.restoreGState()
    }

    /// The part is boiled down to a few cells of average colour and smoothed out again, so the
    /// detail is really gone from the pixels. False when that couldn't be done.
    private func blur(_ mark: Mark, in context: CGContext, of picture: CGImage, _ rect: CGRect, _ scale: CGFloat) -> Bool {
        let area = mark.rect.offsetBy(dx: offset.x, dy: offset.y)
            .applying(CGAffineTransform(scaleX: scale, y: scale)).offsetBy(dx: rect.minX, dy: rect.minY)
            .integral.intersection(rect.integral)
        guard area.width >= 1, area.height >= 1 else { return true }
        guard let part = picture.cropping(to: area) else { return false }
        let unit = Mark.unit(for: original) * scale
        let cell = max(unit * (0.8 + 1.8 * mark.size), min(area.width, area.height) / 6, 2)
        let goal = (w: max(2, Int((area.width / cell).rounded(.up))), h: max(2, Int((area.height / cell).rounded(.up))))
        var small = part
        // Halved step by step: shrinking in one go would skip pixels instead of averaging them.
        while small.width > goal.w || small.height > goal.h {
            let next = (w: max(goal.w, (small.width + 1) / 2), h: max(goal.h, (small.height + 1) / 2))
            guard let smaller = Self.canvas(next.w, next.h) else { return false }
            smaller.interpolationQuality = .high
            smaller.draw(small, in: CGRect(x: 0, y: 0, width: next.w, height: next.h))
            guard let image = smaller.makeImage() else { return false }
            small = image
        }
        // A strip this thin is a line of words. Averages of letters can be matched against a
        // font to work out what they were, so there the cells are made up instead.
        if min(area.width, area.height) < unit * 5 { small = Self.madeUp(like: small, seed: mark.id) ?? small }
        context.saveGState()
        context.translateBy(x: area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(small, in: CGRect(origin: .zero, size: area.size))
        context.restoreGState()
        return true
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: Pixels.sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// Cells picked at random between the lightest and the darkest of the real ones: it looks like
    /// blurred words and says nothing about them. The same mark always gets the same cells.
    private static func madeUp(like image: CGImage, seed: UUID) -> CGImage? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        return pixels.withUnsafeMutableBytes { raw -> CGImage? in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: Pixels.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = raw.bindMemory(to: UInt8.self)
            func light(_ cell: Int) -> Int { (0..<3).reduce(0) { $0 + Int(bytes[cell * 4 + $1]) } }
            let cells = 0..<(w * h)
            guard let dark = cells.min(by: { light($0) < light($1) }), let bright = cells.max(by: { light($0) < light($1) }) else { return nil }
            let ends = (0..<4).map { (Double(bytes[dark * 4 + $0]), Double(bytes[bright * 4 + $0])) }
            var state = withUnsafeBytes(of: seed.uuid) { $0.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 } }
            for cell in cells {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let share = Double(state >> 40) / Double(1 << 24)
                for part in 0..<4 { bytes[cell * 4 + part] = UInt8(ends[part].0 + (ends[part].1 - ends[part].0) * share) }
            }
            return context.makeImage()
        }
    }

    /// The original screenshot with everything blurred or covered hidden, for reading its words.
    func concealed(_ picture: CGImage) -> CGImage? {
        Marking(marks: marks.filter(\.kind.isArea), original: original)
            .applied(to: Dressed(picture: picture, shot: CGRect(origin: .zero, size: original), corner: 0))
    }
}
