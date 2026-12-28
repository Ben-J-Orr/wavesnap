// Checks for the editor's zoom: how big the picture is shown, and which part of it.

import Foundation

func runZoomChecks() {
    section("Zoom")
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
    let room = CGSize(width: 872, height: 536)

    // 1600 × 1000 has 800 × 500 to fit in, so it is shown at half its size.
    var zoom = CanvasZoom()
    zoom.measure(picture: CGSize(width: 1600, height: 1000), room: room)
    check(near(zoom.share, 0.5) && near(zoom.shown.width, 800) && !zoom.isZoomed, "a big picture is shrunk to fit")
    check(near(CanvasZoom.side * 2, WindowFit.margins.width) && near(CanvasZoom.top + CanvasZoom.bottom, WindowFit.margins.height),
          "the margins are the ones the window is fitted with")
    check(near(zoom.centre.x, 436) && near(zoom.centre.y, 262), "a picture that fits rests between its margins", "\(zoom.centre)")

    // What is under the pointer stays there.
    let spot = CGPoint(x: 600, y: 200)
    func under(_ z: CanvasZoom) -> CGPoint {
        CGPoint(x: (spot.x - z.centre.x) / z.shown.width, y: (spot.y - z.centre.y) / z.shown.height)
    }
    var close = zoom
    for _ in 0..<12 { close.zoom(to: close.scale * 1.1, at: spot) }
    check(close.scale > 3 && near(under(close).x, under(zoom).x) && near(under(close).y, under(zoom).y), "a pinch keeps the spot under the pointer")

    zoom.toggle(at: spot)
    check(near(zoom.share, 1), "a double-click shows a big picture at its real size")
    zoom.toggle(at: spot)
    check(!zoom.isZoomed && zoom.offset == .zero, "a second double-click shows all of it again")

    // Limits.
    zoom.zoom(to: 1000)
    check(near(zoom.share, 8) && zoom.isClosest, "it stops at eight times the real size")
    zoom.pan(by: CGSize(width: 1e6, height: -1e6))
    check(near(zoom.centre.x - zoom.shown.width / 2, 36) && near(zoom.centre.y + zoom.shown.height / 2, 512),
          "it can be moved to its edge and no further")
    zoom.zoom(to: 0.2)
    check(!zoom.isZoomed && zoom.offset == .zero, "zooming all the way out puts it back in the middle")
    zoom.zoom(to: .nan); zoom.zoom(to: .infinity)
    check(zoom.scale == 1, "a scale that isn't a number is ignored")

    // The stops.
    var seen: [Double] = []
    while !zoom.isClosest { zoom.stepIn(); seen.append((zoom.share * 100).rounded()) }
    check(seen == [75, 100, 150, 200, 300, 400, 600, 800], "plus goes up in round steps", "\(seen)")
    seen = []
    while zoom.isZoomed { zoom.stepOut(); seen.append((zoom.share * 100).rounded()) }
    check(seen == [600, 400, 300, 200, 150, 100, 75, 50], "minus comes back down them to the whole picture", "\(seen)")

    // A small picture is shown at its own size, and can still be looked at closer.
    var small = CanvasZoom()
    small.measure(picture: CGSize(width: 200, height: 120), room: room)
    check(near(small.share, 1), "a small picture isn't blown up to fit")
    small.toggle(at: CGPoint(x: 400, y: 250))
    check(near(small.share, 2) && small.offset == .zero, "a double-click doubles it, still in the middle while there is room")

    // The window made smaller while zoomed in.
    var moved = CanvasZoom()
    moved.measure(picture: CGSize(width: 1600, height: 1000), room: room)
    moved.zoom(to: 2)
    moved.pan(by: CGSize(width: 400, height: 250))
    moved.measure(picture: CGSize(width: 1600, height: 1000), room: CGSize(width: 472, height: 536))
    check(moved.centre.x - moved.shown.width / 2 <= 36.01, "a smaller window leaves no gap beside a zoomed picture")

    var empty = CanvasZoom()
    empty.stepIn(); empty.toggle(at: nil); empty.stepOut()
    check(empty.shown == .zero, "zooming before there is a picture is harmless")

    // Changing tab goes back to the whole picture, ready to be zoomed again.
    var again = CanvasZoom()
    again.measure(picture: CGSize(width: 800, height: 500), room: CGSize(width: 900, height: 600))
    let whole = again.shown
    again.zoom(to: 2, at: CGPoint(x: 100, y: 100))
    again.showAll()
    check(again.shown == whole && !again.isZoomed && whole.width > 0, "back to the whole picture, its size is still known")
    again.zoom(to: 2)
    check(again.isZoomed, "and it can be zoomed again")
}
