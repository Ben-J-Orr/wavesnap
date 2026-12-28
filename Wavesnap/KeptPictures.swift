import AppKit
import CoreImage
import UniformTypeIdentifiers

/// The user's own backdrops and logos. Each is copied into Wavesnap's folder when it is chosen,
/// so a look keeps working after the original is moved or deleted. Used from any thread.
final class KeptPictures: @unchecked Sendable {
    static let shared = KeptPictures(folder: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Wavesnap/Pictures", isDirectory: true))

    enum Use { case backdrop, logo }

    let folder: URL
    private let lock = NSLock()
    private var loaded: [String: CGImage] = [:]
    /// The last blurred backdrop: the slider moves one step at a time, and a preview and an
    /// export of the same look share it.
    private var blurred: (name: String, amount: Double, image: CGImage)?

    init(folder: URL) { self.folder = folder }

    /// Keeps a copy and returns its name, or nil if it couldn't be stored.
    func add(_ image: CGImage, as use: Use) -> String? {
        // A backdrop is a photo, kept as one; a logo needs its see-through parts.
        let small = Pixels.downscaled(image, maxSide: use == .backdrop ? 3840 : 1024)
        guard let data = use == .backdrop ? Pixels.encode(small, dpi: 72, as: .jpeg, quality: 0.92) : Pixels.png(small, dpi: 72) else { return nil }
        let name = UUID().uuidString + (use == .backdrop ? ".jpg" : ".png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch { return nil }
    }

    func image(_ name: String?) -> CGImage? {
        // Only a name this gave out, never a path from somewhere else.
        guard let name, UUID(uuidString: (name as NSString).deletingPathExtension) != nil else { return nil }
        if let known = lock.withLock({ loaded[name] }) { return known }
        guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        lock.withLock { loaded[name] = image }
        return image
    }

    /// A backdrop, blurred by 0 to 1. The blur is a share of the picture's size, so a preview
    /// and the finished picture match.
    func backdrop(_ name: String?, blur: Double) -> CGImage? {
        guard let name, let image = image(name) else { return nil }
        guard blur > 0.005 else { return image }
        if let last = lock.withLock({ blurred }), last.name == name, last.amount == blur { return last.image }
        // Nothing finer than the blur is left, so it is done on a smaller copy.
        let small = Pixels.downscaled(image, maxSide: 1600)
        let input = CIImage(cgImage: small)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: blur * blur * 70 + 1).cropped(to: input.extent)
        guard let result = Self.context.createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: Pixels.sRGB) else { return image }
        lock.withLock { blurred = (name, blur, result) }
        return result
    }

    private static let context = CIContext()

    /// Deletes the copies nothing uses any more.
    func prune(keeping names: Set<String>) {
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where UUID(uuidString: (file as NSString).deletingPathExtension) != nil && !names.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
            lock.withLock { loaded[file] = nil }
        }
    }
}

/// Words or a logo in the margin of the finished picture.
struct Watermark: Equatable {
    enum Place: String, CaseIterable, Identifiable {
        case topLeft = "Top left", top = "Top", topRight = "Top right"
        case bottomLeft = "Bottom left", bottom = "Bottom", bottomRight = "Bottom right"
        var id: String { rawValue }
        var isTop: Bool { self == .topLeft || self == .top || self == .topRight }
        /// 0 at the left, 1 at the right.
        var across: CGFloat {
            switch self {
            case .topLeft, .bottomLeft: 0
            case .top, .bottom: 0.5
            case .topRight, .bottomRight: 1
            }
        }
    }

    var isOn = false
    var text = ""
    var logo: String?
    var place = Place.bottomRight

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty && logo == nil }

    /// Draws it in the margin between `shot` and the edge of `canvas` (y runs up), lined up with
    /// the screenshot's sides.
    func draw(in context: CGContext, canvas: CGRect, shot: CGRect) {
        guard isOn, !isEmpty else { return }
        let ref = (shot.width * shot.height).squareRoot()
        let margin = place.isTop ? canvas.maxY - shot.maxY : shot.minY
        let height = max(min(0.034 * ref, margin * 0.62), 0.018 * ref)
        let middle = margin >= height * 1.3 ? (place.isTop ? shot.maxY + margin / 2 : margin / 2)
            : (place.isTop ? canvas.maxY - height * 0.95 : height * 0.95)

        let logo = KeptPictures.shared.image(logo)
        let logoHeight = height * 1.25
        let logoWidth = logo.map { min(logoHeight * CGFloat($0.width) / CGFloat($0.height), shot.width / 2) } ?? 0
        let words = text.trimmingCharacters(in: .whitespaces)
        let light = isDark(under: CGRect(x: shot.minX + place.across * shot.width * 0.8, y: middle - height / 2, width: shot.width * 0.2, height: height), context)
        let font = NSFont.systemFont(ofSize: height * 0.82, weight: .semibold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [
            .font: font, .foregroundColor: NSColor(white: light ? 1 : 0.08, alpha: 0.92),
        ]))
        let wordsWidth = words.isEmpty ? 0 : CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let gap = logo != nil && !words.isEmpty ? height * 0.4 : 0
        let width = logoWidth + gap + wordsWidth
        var x = shot.minX + place.across * (shot.width - width)
        // Very long words may be wider than the screenshot, but never leave the picture.
        x = max(min(x, canvas.maxX - width - height * 0.4), height * 0.4)

        context.saveGState()
        defer { context.restoreGState() }
        context.setShadow(offset: .zero, blur: height * 0.35, color: CGColor(gray: light ? 0 : 1, alpha: 0.35))
        if let logo {
            let tall = logoWidth * CGFloat(logo.height) / CGFloat(logo.width)
            context.draw(logo, in: CGRect(x: x, y: middle - tall / 2, width: logoWidth, height: tall))
            x += logoWidth + gap
        }
        guard !words.isEmpty else { return }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: middle - font.capHeight / 2)
        CTLineDraw(line, context)
    }

    /// Whether white words would show up on what has been drawn there.
    private func isDark(under rect: CGRect, _ context: CGContext) -> Bool {
        let flipped = CGRect(x: rect.minX, y: CGFloat(context.height) - rect.maxY, width: rect.width, height: rect.height)
        guard let part = context.makeImage()?.cropping(to: flipped.integral) else { return true }
        var pixel = [UInt8](repeating: 0, count: 4)
        let small = Pixels.downscaled(part, maxSide: 8)
        return pixel.withUnsafeMutableBytes { raw in
            guard let one = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: Pixels.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
            one.interpolationQuality = .high
            one.draw(small, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return 0.299 * Double(raw[0]) + 0.587 * Double(raw[1]) + 0.114 * Double(raw[2]) < 150
        }
    }
}

/// The looks saved under My looks.
@Observable @MainActor
final class SavedLooks {
    static let shared = SavedLooks(defaults: .standard)

    struct Item: Identifiable, Equatable {
        let id: UUID
        var name: String
        var look: Look
    }

    private(set) var items: [Item] = [] {
        didSet {
            defaults.set(items.map { ["id": $0.id.uuidString, "name": $0.name, "look": $0.look.stored] as [String: Any] }, forKey: "savedLooks")
        }
    }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let listed = defaults.array(forKey: "savedLooks") as? [[String: Any]] ?? []
        // Set aside first: assigning in init doesn't write them back.
        items = listed.compactMap { entry in
            guard let id = (entry["id"] as? String).flatMap(UUID.init), let look = entry["look"] as? [String: Any] else { return nil }
            return Item(id: id, name: entry["name"] as? String ?? "Look", look: Look(stored: look))
        }
    }

    /// Named "Look 1", "Look 2"… after the first number that is free.
    @discardableResult
    func add(_ look: Look) -> Item {
        let taken = Set(items.map(\.name))
        let name = (1...).lazy.map { "Look \($0)" }.first { !taken.contains($0) } ?? "Look"
        let item = Item(id: UUID(), name: name, look: look)
        items.append(item)
        return item
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].name = String(name.prefix(40))
    }

    func replace(_ id: UUID, with look: Look) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].look = look }
    }

    func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    func contains(_ look: Look) -> Bool { items.contains { $0.look == look } }

    /// The user's own pictures these looks need.
    var pictures: Set<String> { Set(items.flatMap { [$0.look.picture, $0.look.watermark.logo].compactMap { $0 } }) }
}

/// What kind of file is saved, dragged out or shared. Copying always gives a PNG.
enum FileKind: String, CaseIterable, Identifiable {
    case png = "PNG", jpeg = "JPEG", heic = "HEIC"
    var id: String { rawValue }
    var type: UTType { self == .png ? .png : self == .jpeg ? .jpeg : .heic }
    var ending: String { self == .png ? "png" : self == .jpeg ? "jpg" : "heic" }
    var title: String {
        switch self {
        case .png: "PNG, best quality"
        case .jpeg: "JPEG, smaller"
        case .heic: "HEIC, smallest"
        }
    }
}

/// Names for saved files, made from a pattern such as "Wavesnap {date} at {time}".
enum FileNames {
    static let standard = "Wavesnap {date} at {time}"
    static let parts = ["{date}", "{time}", "{look}"]

    static func name(_ pattern: String, date: Date, look: String, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        func say(_ format: String) -> String { formatter.dateFormat = format; return formatter.string(from: date) }
        var name = pattern.replacingOccurrences(of: "{date}", with: say("yyyy-MM-dd"))
            .replacingOccurrences(of: "{time}", with: say("HH.mm.ss"))
            .replacingOccurrences(of: "{look}", with: look)
        // Slashes and colons mean something to the Mac, and a leading dot hides a file.
        name = String(name.map { "/:\\\n\r\t\0".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(120))
        // The disk allows 255 bytes, ending included, and an emoji or a Chinese letter takes several.
        while name.utf8.count > 200 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? FileNames.name(standard, date: date, look: look, zone: zone) : name
    }
}
