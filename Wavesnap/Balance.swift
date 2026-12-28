import CoreGraphics

/// Tidies screenshots that sit on a flat background, such as a passage of text cut out of a page.
///
/// Where a side ends in clear background, the gap to the content is made the same on every such
/// side. Where a side slices through a line of text that carried on past the crop, that partial
/// line and the one before it fade out into the background, the way a longer passage trails off.
/// Text sliced at the left or right of a passage fades out the same way. Before any of that, solid
/// bars along an edge (the black bands of a letterboxed picture, a sliver of window border) are
/// cut off.
///
/// Apart from losing such bars, a picture is left exactly as it is when it has no flat
/// background, when a side runs along something solid like a sidebar or toolbar, or when a side
/// cuts through content that isn't laid out in lines (most interface captures).
enum Balance {
    private enum Side { case clean, cut, solid }

    private struct Plan {
        let background: (r: Int, g: Int, b: Int)
        /// Bounding box of everything that isn't background, in pixels from the top-left.
        let left: Int, top: Int, right: Int, bottom: Int
        /// left, top, right, bottom
        let sides: [Side]
        /// For each cut side, how far in the sliced-through line reaches, in pixels. 0 elsewhere.
        let fade: [Int]
        /// For each cut side, the whole stretch that fades: that partial line plus the line before.
        let band: [Int]
    }

    private static let tolerance = 10

    /// Returns the tidied picture, or nil when there is nothing to tidy.
    static func apply(to image: CGImage) -> CGImage? { tidy(image)?.picture }

    /// The same, with where the original's top left corner ended up in the tidied picture (in
    /// pixels from its top left; negative where a bar was cut off).
    static func tidy(_ image: CGImage) -> (picture: CGImage, offset: CGPoint)? {
        guard image.width >= 48, image.height >= 48, image.width * image.height <= 60_000_000,
              var pixels = bytes(of: image) else { return nil }

        // Solid bars go first; the rest is judged on what's left.
        var picture = image
        let keep = pixels.withUnsafeBufferPointer { withoutBars($0, image.width, image.height) }
        if let keep, let cropped = image.cropping(to: keep), let croppedPixels = bytes(of: cropped) {
            picture = cropped
            pixels = croppedPixels
        }
        let trimmed = picture !== image
        let cut = trimmed ? keep?.origin ?? .zero : .zero
        let onlyTrimmed = trimmed ? (picture: picture, offset: CGPoint(x: -cut.x, y: -cut.y)) : nil

        let w = picture.width, h = picture.height
        guard w >= 48, h >= 48 else { return onlyTrimmed }
        let plan = pixels.withUnsafeBufferPointer { study($0, w, h) }
        guard let built = plan.flatMap({ rebuild(picture, $0) }) else { return onlyTrimmed }
        return (built.picture, CGPoint(x: built.offset.x - cut.x, y: built.offset.y - cut.y))
    }

    private static func bytes(of image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: Pixels.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Finds solid bars along the edges and returns the part of the picture inside them, in
    /// pixels from the top-left, or nil when there are none.
    ///
    /// A bar is a band of one flat colour running the whole length of an edge, that ends in a
    /// sharp change, and whose colour does not carry on around the neighbouring edges. That last
    /// part is what tells a bar from a margin: a page's own margin runs all the way round.
    private static func withoutBars(_ p: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int) -> CGRect? {
        typealias Colour = (r: Int, g: Int, b: Int)
        func colour(_ x: Int, _ y: Int) -> Colour? {
            let i = (y * w + x) * 4
            return p[i + 3] == 255 ? (Int(p[i]), Int(p[i + 1]), Int(p[i + 2])) : nil
        }
        func apart(_ a: Colour, _ b: Colour) -> Int { max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) }
        /// The pixel `along` a row (or a column) numbered `index`.
        func at(_ index: Int, _ along: Int, rows: Bool) -> Colour? { rows ? colour(along, index) : colour(index, along) }

        /// How many rows (or columns) in from an edge are one flat colour, and that colour.
        func bar(rows: Bool, fromStart: Bool, span: Range<Int>) -> (depth: Int, colour: Colour)? {
            let length = rows ? h : w
            func index(_ n: Int) -> Int { fromStart ? n : length - 1 - n }
            guard !span.isEmpty, let flat = at(index(0), span.lowerBound, rows: rows) else { return nil }

            let most = length * 35 / 100
            var depth = 0
            while depth <= most, span.allSatisfy({ at(index(depth), $0, rows: rows).map { apart($0, flat) <= tolerance } ?? false }) {
                depth += 1
            }
            guard depth > 0, depth <= most else { return nil }

            // The bar has to end in a sharp change: most of the next line a clearly different
            // colour. A resized picture can have a blurred line or two in between; they go too.
            for blurred in 0...2 where depth + blurred < length - 1 {
                let line = index(depth + blurred)
                let different = span.reduce(0) { $0 + ((at(line, $1, rows: rows).map { apart($0, flat) > 40 } ?? false) ? 1 : 0) }
                if different * 2 >= span.count { return (depth + blurred, flat) }
            }
            return nil
        }

        /// Whether a bar's colour carries on along the two lines at `ends`, which makes it a margin.
        func isMargin(_ flat: Colour, rows: Bool, ends: [Int], span: Range<Int>) -> Bool {
            guard !span.isEmpty else { return true }
            var same = 0
            for end in ends {
                for along in span where at(end, along, rows: rows).map({ apart($0, flat) <= 24 }) ?? false { same += 1 }
            }
            return same * 2 >= ends.count * span.count
        }

        // Top and bottom first, then left and right within the rows that are left.
        var top = bar(rows: true, fromStart: true, span: 0..<w)
        var bottom = bar(rows: true, fromStart: false, span: 0..<w)
        var keptRows = (top?.depth ?? 0)..<(h - (bottom?.depth ?? 0))
        if let found = top, isMargin(found.colour, rows: false, ends: [0, w - 1], span: keptRows) { top = nil }
        if let found = bottom, isMargin(found.colour, rows: false, ends: [0, w - 1], span: keptRows) { bottom = nil }
        keptRows = (top?.depth ?? 0)..<(h - (bottom?.depth ?? 0))

        var left = bar(rows: false, fromStart: true, span: keptRows)
        var right = bar(rows: false, fromStart: false, span: keptRows)
        var keptColumns = (left?.depth ?? 0)..<(w - (right?.depth ?? 0))
        let ends = [keptRows.lowerBound, keptRows.upperBound - 1]
        if let found = left, isMargin(found.colour, rows: true, ends: ends, span: keptColumns) { left = nil }
        if let found = right, isMargin(found.colour, rows: true, ends: ends, span: keptColumns) { right = nil }
        keptColumns = (left?.depth ?? 0)..<(w - (right?.depth ?? 0))

        guard keptRows.count < h || keptColumns.count < w, keptRows.count >= 16, keptColumns.count >= 16 else { return nil }
        return CGRect(x: keptColumns.lowerBound, y: keptRows.lowerBound, width: keptColumns.count, height: keptRows.count)
    }

    /// Works out the background colour, where the content sits, and how each side ends.
    private static func study(_ p: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int) -> Plan? {
        // Every pixel on the outer edge, as an offset into the buffer, grouped by side.
        let edges: [[Int]] = [
            (0..<h).map { $0 * w * 4 },                         // left
            (0..<w).map { $0 * 4 },                             // top
            (0..<h).map { ($0 * w + w - 1) * 4 },               // right
            (0..<w).map { ((h - 1) * w + $0) * 4 },             // bottom
        ]

        // The background is the most common colour around the edge.
        var bins = [Int](repeating: 0, count: 4096)
        for edge in edges {
            for i in edge {
                guard p[i + 3] == 255 else { return nil }       // see-through edges: not a flat page
                bins[(Int(p[i]) >> 4) << 8 | (Int(p[i + 1]) >> 4) << 4 | Int(p[i + 2]) >> 4] += 1
            }
        }
        guard let most = bins.indices.max(by: { bins[$0] < bins[$1] }) else { return nil }
        var sum = (r: 0, g: 0, b: 0), count = 0
        for edge in edges {
            for i in edge where (Int(p[i]) >> 4) << 8 | (Int(p[i + 1]) >> 4) << 4 | Int(p[i + 2]) >> 4 == most {
                sum.r += Int(p[i]); sum.g += Int(p[i + 1]); sum.b += Int(p[i + 2]); count += 1
            }
        }
        guard count > 0 else { return nil }
        let bg = (r: sum.r / count, g: sum.g / count, b: sum.b / count)

        func isBackground(_ i: Int) -> Bool {
            abs(Int(p[i]) - bg.r) <= tolerance && abs(Int(p[i + 1]) - bg.g) <= tolerance
                && abs(Int(p[i + 2]) - bg.b) <= tolerance
        }

        // How much of each side's outer line is something other than background.
        var total = 0, foreign = 0
        var sides: [Side] = []
        for edge in edges {
            let other = edge.reduce(0) { $0 + (isBackground($1) ? 0 : 1) }
            total += edge.count
            foreign += other
            let share = Double(other) / Double(edge.count)
            sides.append(share <= 0.02 ? .clean : share < 0.6 ? .cut : .solid)
        }
        guard Double(foreign) / Double(total) <= 0.4 else { return nil }    // no flat background
        guard !sides.contains(.solid) else { return nil }                   // interface chrome: hands off

        // Bounding box of the content.
        func rowHasContent(_ y: Int) -> Bool {
            let base = y * w * 4
            for x in 0..<w where !isBackground(base + x * 4) { return true }
            return false
        }
        var top = 0
        while top < h, !rowHasContent(top) { top += 1 }
        guard top < h else { return nil }                                   // nothing but background
        var bottom = h - 1
        while bottom > top, !rowHasContent(bottom) { bottom -= 1 }
        var left = w, right = -1
        for y in top...bottom {
            let base = y * w * 4
            var x = 0
            while x < left, isBackground(base + x * 4) { x += 1 }
            left = min(left, x)
            x = w - 1
            while x > right, isBackground(base + x * 4) { x -= 1 }
            right = max(right, x)
        }
        guard left <= right else { return nil }

        // On a cut side, find where the sliced-through line ends: the first row or column in from
        // the edge that is nothing but background. Text has one within a line's height. If there
        // isn't one close by, this isn't a passage and the picture is left alone.
        func columnHasContent(_ x: Int) -> Bool {
            for y in 0..<h where !isBackground((y * w + x) * 4) { return true }
            return false
        }
        // A passage is three or more lines of text: rows of content with clear rows between
        // them. Its typical line height says how wide a fade suits text sliced at the sides.
        var lineHeight: Int?
        if sides[0] == .cut || sides[2] == .cut {
            var runs: [Int] = [], run = 0
            for y in 0..<h {
                if rowHasContent(y) {
                    run += 1
                } else if run > 0 {
                    runs.append(run)
                    run = 0
                }
            }
            if run > 0 { runs.append(run) }
            if runs.count >= 3 {
                let typical = runs.sorted()[runs.count / 2]
                if typical <= h / 8 { lineHeight = typical }
            }
        }

        var fade = [0, 0, 0, 0], band = [0, 0, 0, 0]
        for (side, kind) in sides.enumerated() where kind == .cut {
            let vertical = side == 0 || side == 2               // left and right edges scan columns
            let length = vertical ? w : h
            func hasContent(_ stepsIn: Int) -> Bool {
                let line = side == 0 || side == 1 ? stepsIn : length - 1 - stepsIn
                return vertical ? columnHasContent(line) : rowHasContent(line)
            }
            let limit = length / 4
            var depth = 1
            while depth <= limit, hasContent(depth) { depth += 1 }

            if vertical {
                // Sliced down the side: the letters at that edge fade out over about a line and
                // a half's height, or over the sliced-off fragment if that is all there is.
                let fragment = depth <= limit ? depth : 0
                let lines = lineHeight.map { min($0 * 3 / 2, w / 6) } ?? 0
                guard max(fragment, lines) > 0 else { return nil }
                fade[side] = max(fragment, lines)
                band[side] = fade[side]
                continue
            }
            guard depth <= limit else { return nil }
            fade[side] = depth

            // Carry the fade on through the gap and the next whole line, within reason.
            let furthest = max(depth, length * 3 / 10)
            var reach = depth
            while reach < furthest, !hasContent(reach) { reach += 1 }
            while reach < furthest, hasContent(reach) { reach += 1 }
            band[side] = reach
        }

        return Plan(background: bg, left: left, top: top, right: right, bottom: bottom,
                    sides: sides, fade: fade, band: band)
    }

    private static func rebuild(_ image: CGImage, _ plan: Plan) -> (picture: CGImage, offset: CGPoint)? {
        let w = image.width, h = image.height
        let boxW = plan.right - plan.left + 1, boxH = plan.bottom - plan.top + 1
        let current = [plan.left, plan.top, w - 1 - plan.right, h - 1 - plan.bottom]

        // One gap for every clean side: about what was there, kept within a sensible range.
        let cleanGaps = zip(plan.sides, current).filter { $0.0 == .clean }.map { Double($0.1) }
        let scale = (Double(boxW) * Double(boxH)).squareRoot()
        let average = cleanGaps.isEmpty ? 0 : cleanGaps.reduce(0, +) / Double(cleanGaps.count)
        let gap = Int(min(max(average, max(0.045 * scale, 10)), max(0.13 * scale, 28)).rounded())

        let target = zip(plan.sides, current).map { $0.0 == .clean ? gap : $0.1 }
        let moved = zip(target, current).contains { abs($0 - $1) > 2 }
        guard moved || plan.sides.contains(.cut) else { return nil }

        let newW = boxW + target[0] + target[2], newH = boxH + target[1] + target[3]
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: newW, height: newH, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: Pixels.sRGB, bitmapInfo: info) else { return nil }
        let bg = plan.background
        let colour = { (alpha: CGFloat) in
            CGColor(srgbRed: CGFloat(bg.r) / 255, green: CGFloat(bg.g) / 255, blue: CGFloat(bg.b) / 255, alpha: alpha)
        }
        ctx.setFillColor(colour(1))
        ctx.fill(CGRect(x: 0, y: 0, width: newW, height: newH))

        // Place the original so its content lands inside the new gaps (CoreGraphics counts y upward).
        let x = target[0] - plan.left
        let yFromTop = target[1] - plan.top
        ctx.draw(image, in: CGRect(x: x, y: newH - yFromTop - h, width: w, height: h))

        // Fade out each cut side: the line before the cut thins away, and the sliced-through line
        // is all but gone, vanishing completely just before the edge.
        func fade(side: Int, _ strip: CGRect, from start: CGPoint, to end: CGPoint) {
            let whole = CGFloat(plan.band[side]), partial = CGFloat(plan.fade[side])
            let cutStarts = (whole - partial) / whole
            let stops: [CGFloat] = cutStarts > 0.02
                ? [0, cutStarts, cutStarts + (1 - cutStarts) * 0.7]
                : [0, 0.35, 0.7]
            guard let gradient = CGGradient(colorsSpace: Pixels.sRGB,
                                            colors: [colour(0), colour(0.78), colour(1)] as CFArray,
                                            locations: stops) else { return }
            ctx.saveGState()
            ctx.clip(to: strip)
            ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsAfterEndLocation])
            ctx.restoreGState()
        }
        let W = CGFloat(newW), H = CGFloat(newH)
        let band = plan.band.map { CGFloat($0) }
        if plan.sides[0] == .cut {
            fade(side: 0, CGRect(x: 0, y: 0, width: band[0], height: H), from: CGPoint(x: band[0], y: 0), to: .zero)
        }
        if plan.sides[1] == .cut {
            fade(side: 1, CGRect(x: 0, y: H - band[1], width: W, height: band[1]),
                 from: CGPoint(x: 0, y: H - band[1]), to: CGPoint(x: 0, y: H))
        }
        if plan.sides[2] == .cut {
            fade(side: 2, CGRect(x: W - band[2], y: 0, width: band[2], height: H),
                 from: CGPoint(x: W - band[2], y: 0), to: CGPoint(x: W, y: 0))
        }
        if plan.sides[3] == .cut {
            fade(side: 3, CGRect(x: 0, y: 0, width: W, height: band[3]), from: CGPoint(x: 0, y: band[3]), to: .zero)
        }
        return ctx.makeImage().map { ($0, CGPoint(x: x, y: yFromTop)) }
    }
}
