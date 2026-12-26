import CoreGraphics

/// Decides when a dragged-out selection was really meant as "this window": drawn loosely around
/// one, with a fringe of wallpaper or other windows caught at the edges. The capture then takes
/// just that window, with its own rounded corners, instead of the rectangle.
enum WindowSnap {
    struct Candidate {
        let id: CGWindowID
        /// In the same coordinates as the selection.
        let frame: CGRect
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    /// `windows` are the ordinary windows on screen, front to back. Returns the one the selection
    /// surrounds: nearly all of it is inside the selection, it is most of what was selected, and
    /// nothing in front of it covers any part of it.
    static func pick(selection: CGRect, windows: [Candidate]) -> CGWindowID? {
        guard area(selection) > 0 else { return nil }
        for (index, window) in windows.enumerated() {
            guard window.frame.width >= 120, window.frame.height >= 80 else { continue }
            let inside = area(window.frame.intersection(selection))
            guard inside >= 0.9 * area(window.frame), inside >= 0.55 * area(selection) else { continue }
            let covered = windows[..<index].contains {
                area($0.frame.intersection(window.frame)) > 0.005 * area(window.frame)
            }
            return covered ? nil : window.id
        }
        return nil
    }
}
