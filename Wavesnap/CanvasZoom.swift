import CoreGraphics
import Foundation

/// How closely the editor is looking at the picture, and at which part of it. Only the view
/// changes: what is copied or saved is always the whole picture.
///
/// Points here are measured from the top left of the space the picture has (`room`).
struct CanvasZoom: Equatable {
    /// How many times bigger than when it fits the window. Never less than 1.
    private(set) var scale = 1.0
    /// How far the picture's middle has been moved from where it rests.
    private(set) var offset = CGSize.zero
    /// The picture's real size in points.
    private(set) var picture = CGSize.zero
    private(set) var room = CGSize.zero

    /// The least room kept around a picture that fits. Together these are `WindowFit.margins`.
    static let side = 36.0, top = 12.0, bottom = 24.0
    /// The closest look: eight times the picture's real size.
    static let closest = 8.0
    /// Where the plus and minus stop, as shares of the real size.
    static let stops = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8]

    var isZoomed: Bool { scale > 1.001 }

    /// How much a picture that fits is shrunk to do so. A small one is shown at its own size.
    var fit: Double {
        guard picture.width >= 1, picture.height >= 1 else { return 1 }
        let width = max(room.width - 2 * Self.side, 1), height = max(room.height - Self.top - Self.bottom, 1)
        return min(1, width / picture.width, height / picture.height)
    }

    /// The size on screen as a share of the real size: 1 is "100%".
    var share: Double { fit * scale }
    var shown: CGSize { CGSize(width: picture.width * share, height: picture.height * share) }
    var centre: CGPoint { CGPoint(x: rest.x + offset.width, y: rest.y + offset.height) }
    var isClosest: Bool { share > Self.closest - 0.001 }

    private var rest: CGPoint {
        CGPoint(x: room.width / 2, y: Self.top + (room.height - Self.top - Self.bottom) / 2)
    }

    /// Takes in the picture's size and the space it has, which change with the look and the window.
    mutating func measure(picture: CGSize, room: CGSize) {
        self.picture = picture
        self.room = room
        settle()
    }

    /// Back to the whole picture. The sizes measured stay: the view only tells of them when they
    /// change, so forgetting them would leave zooming dead until the window is next resized.
    mutating func showAll() {
        scale = 1
        offset = .zero
    }

    /// Changes the scale while the spot at `point` stays put under the pointer. With no point it
    /// is the middle of the window that stays.
    mutating func zoom(to wanted: Double, at point: CGPoint? = nil) {
        guard wanted.isFinite else { return }
        let before = scale
        scale = min(max(wanted, 1), max(Self.closest / fit, 1))
        let from = CGSize(width: (point?.x ?? rest.x) - rest.x, height: (point?.y ?? rest.y) - rest.y)
        let change = scale / before
        offset = CGSize(width: from.width - (from.width - offset.width) * change,
                        height: from.height - (from.height - offset.height) * change)
        settle()
    }

    mutating func pan(by move: CGSize) {
        offset.width += move.width
        offset.height += move.height
        settle()
    }

    mutating func fitWindow() {
        scale = 1
        offset = .zero
    }

    mutating func stepIn() {
        zoom(to: (Self.stops.first { $0 > share * 1.01 } ?? Self.closest) / fit)
    }

    mutating func stepOut() {
        guard let stop = Self.stops.last(where: { $0 < share * 0.99 }), stop > fit else { return fitWindow() }
        zoom(to: stop / fit)
    }

    /// A double-click: a close look at that spot, or back to the whole picture. The close look is
    /// the picture's real size, or twice as big as it was if that isn't much of a change.
    mutating func toggle(at point: CGPoint?) {
        if isZoomed { fitWindow() } else { zoom(to: max(1 / fit, 2), at: point) }
    }

    /// The picture can be moved until its edge is where it rests when it fits, and no further.
    private mutating func settle() {
        scale = min(max(scale, 1), max(Self.closest / fit, 1))
        let x = max(0, (shown.width - (room.width - 2 * Self.side)) / 2)
        let y = max(0, (shown.height - (room.height - Self.top - Self.bottom)) / 2)
        offset = CGSize(width: min(max(offset.width, -x), x), height: min(max(offset.height, -y), y))
    }
}
