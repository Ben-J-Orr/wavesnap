import AppKit

/// Sizes the editor window around the picture, so the picture is big and there are no empty bands
/// above, below or beside it.
enum WindowFit {
    /// The margins the layout keeps around the picture (see `ContentView.canvas`).
    static let margins = CGSize(width: 72, height: 36)
    /// Every picture is given about this much room on screen, whatever its shape: a wide strip
    /// gets a wide, short window and a tall one a narrow, tall window.
    static let area = 800.0 * 480.0
    /// Even a very wide strip doesn't need the whole width of a big screen.
    static let widest = 1120.0

    /// How big to show a picture of the given shape (width ÷ height) without going past `limit`,
    /// and never bigger than the picture really is (`natural`, in points): a small screenshot
    /// stays small instead of being blown up to fill the window.
    static func pictureSize(aspect: Double, limit: CGSize, natural: CGSize? = nil, roomy: Bool = false) -> CGSize {
        let aspect = min(max(aspect, 0.05), 20)
        // Twice the room for cropping, where a small part of a whole screen has to be got hold of.
        var width = (area * (roomy ? 2 : 1) * aspect).squareRoot()
        var height = width / aspect
        if let natural, natural.width >= 1, width > natural.width {
            width = natural.width
            height = width / aspect
        }
        if width > limit.width {
            width = limit.width
            height = width / aspect
        }
        if height > limit.height {
            height = limit.height
            width = height * aspect
        }
        return CGSize(width: max(width.rounded(), 1), height: max(height.rounded(), 1))
    }

    /// Resizes `window` so the part that shows the picture, currently `canvas` points, hugs a
    /// picture of the given shape. The window keeps its top edge and stays on its screen.
    @MainActor
    static func apply(to window: NSWindow, aspect: Double, canvas: CGSize, natural: CGSize? = nil, roomy: Bool = false) {
        guard !window.styleMask.contains(.fullScreen), window.isVisible,
              let screen = window.screen ?? NSScreen.main else { return }
        let room = screen.visibleFrame.insetBy(dx: 16, dy: 12)

        // Everything in the window that isn't the picture: toolbar, settings strip, margins.
        let extra = CGSize(width: window.frame.width - canvas.width + margins.width,
                           height: window.frame.height - canvas.height + margins.height)
        let picture = pictureSize(aspect: aspect,
                                  limit: CGSize(width: min(room.width - extra.width, widest),
                                                height: room.height - extra.height),
                                  natural: natural, roomy: roomy)

        let smallest = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).size
        let size = CGSize(width: max(picture.width + extra.width, smallest.width, window.minSize.width),
                          height: max(picture.height + extra.height, smallest.height, window.minSize.height))
        resize(window, to: size, within: room)
    }

    /// The size of the whole window while it waits for a screenshot (Ben set this by hand on
    /// 17 Dec 2026: the smallest the waiting window can be).
    static let idle = CGSize(width: 720, height: 512)

    /// Brings the window back to its waiting size, whatever size the last picture left it at.
    @MainActor
    static func applyIdle(to window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen), window.isVisible,
              let screen = window.screen ?? NSScreen.main else { return }
        // Slower and eased at both ends: it runs under the fade from the editor to the waiting screen.
        resize(window, to: idle, within: screen.visibleFrame.insetBy(dx: 16, dy: 12), duration: 0.4, eased: .easeInEaseOut)
    }

    /// Resizes the window, keeping its top edge and its middle where they are and the whole of
    /// it inside `room`.
    @MainActor
    private static func resize(_ window: NSWindow, to size: CGSize, within room: CGRect,
                               duration: TimeInterval = 0.2, eased: CAMediaTimingFunctionName = .easeOut) {
        guard abs(size.width - window.frame.width) > 1 || abs(size.height - window.frame.height) > 1 else { return }

        var frame = CGRect(x: window.frame.midX - size.width / 2, y: window.frame.maxY - size.height,
                           width: size.width, height: size.height)
        frame.origin.x = max(min(frame.minX, room.maxX - frame.width), room.minX)
        frame.origin.y = max(min(frame.minY, room.maxY - frame.height), room.minY)
        frame = frame.integral

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: eased)
            window.animator().setFrame(frame, display: true)
        }
    }
}
