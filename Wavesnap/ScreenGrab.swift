import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// The part of the screen the user dragged out.
struct ScreenSelection {
    /// In points, measured from the top-left corner of the display it was drawn on.
    let rect: CGRect
    let displayID: CGDirectDisplayID
    /// Pixels per point on that display.
    let scale: CGFloat
}

/// Dims every display and lets the user drag out a rectangle. Escape or a right-click cancels.
@MainActor
final class SelectionOverlay {
    private var windows: [NSWindow] = []
    private var completion: ((ScreenSelection?) -> Void)?
    private var escapeKey: GlobalHotKey?

    func begin(completion: @escaping (ScreenSelection?) -> Void) {
        guard self.completion == nil else { return }
        self.completion = completion

        BackgroundCursor.allow()
        for screen in NSScreen.screens {
            // A non-activating panel: the app you're capturing stays the active one, so its
            // windows keep their normal (not greyed-out) look in the picture.
            let window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            window.level = .screenSaver
            window.hidesOnDeactivate = false
            window.becomesKeyOnlyIfNeeded = false
            window.acceptsMouseMovedEvents = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] rect in self?.finish(rect, on: screen) }
            window.contentView = view
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            windows.append(window)
        }

        // Escape is registered system-wide while the overlay is up, because Wavesnap usually
        // isn't the active app at this point.
        escapeKey = GlobalHotKey(keyCode: UInt32(kVK_Escape), modifiers: 0) { [weak self] in
            MainActor.assumeIsolated { self?.finish(nil, on: nil) }
        }

        let underMouse = windows.first { $0.frame.contains(NSEvent.mouseLocation) } ?? windows.first
        underMouse?.makeKeyAndOrderFront(nil)
        underMouse?.makeFirstResponder(underMouse?.contentView)
        NSCursor.crosshair.push()
        NSCursor.crosshair.set()
    }

    private func finish(_ rect: CGRect?, on screen: NSScreen?) {
        guard let completion else { return }
        self.completion = nil
        escapeKey = nil
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows = []

        guard let rect, let screen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else {
            completion(nil)
            return
        }
        completion(ScreenSelection(rect: rect, displayID: number.uint32Value, scale: screen.backingScaleFactor))
    }
}

/// Wavesnap usually isn't the active app while the overlay is up, and macOS only lets the active
/// app change the pointer. This asks the window server to let Wavesnap set it anyway. It is an
/// unpublished switch, looked up by name so that nothing breaks if a macOS update removes it: the
/// pointer then just stays an arrow.
private enum BackgroundCursor {
    private static var asked = false

    static func allow() {
        guard !asked else { return }
        asked = true
        typealias DefaultConnection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let handle = dlopen(nil, RTLD_NOW)
        guard let connection = dlsym(handle, "_CGSDefaultConnection"),
              let setProperty = dlsym(handle, "CGSSetConnectionProperty") else { return }
        let id = unsafeBitCast(connection, to: DefaultConnection.self)()
        _ = unsafeBitCast(setProperty, to: SetProperty.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

private final class OverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The shortcut also works while a Save or Open window is waiting for an answer.
    override var worksWhenModal: Bool { get { true } set {} }
}

private final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var current: CGPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        if let selection {
            dim.append(NSBezierPath(rect: selection))
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.3).setFill()
        dim.fill()

        if let selection {
            let edge = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
            edge.lineWidth = 1
            NSColor.white.withAlphaComponent(0.9).setStroke()
            edge.stroke()
        }
    }

    // Delivered whether or not Wavesnap is the active app or this window has the keyboard.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        if let selection, selection.width >= 4, selection.height >= 4 {
            onFinish?(selection.integral.intersection(bounds))
        } else {
            // A click without a drag isn't a selection; wait for a real one.
            start = nil
            current = nil
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onFinish?(nil)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            onFinish?(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Grabs the pixels for a selection using ScreenCaptureKit, under Wavesnap's own Screen Recording
/// permission. Wavesnap's windows are left out of the picture.
enum ScreenGrab {
    struct DisplayUnavailable: LocalizedError {
        var errorDescription: String? { "That display is no longer available." }
    }

    /// With `snapToWindow`, a selection drawn around a window gives a picture of just that window.
    @MainActor
    static func shot(of selection: ScreenSelection, snapToWindow: Bool, keepingScreen: Bool) async throws -> Shot {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
            throw DisplayUnavailable()
        }
        let ours = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let everything = SCContentFilter(display: display, excludingApplications: ours, exceptingWindows: [])
        let scale = selection.scale, dpi = 72 * Double(scale)
        func pixels(_ rect: CGRect) -> CGRect {
            CGRect(x: (rect.minX * scale).rounded(), y: (rect.minY * scale).rounded(),
                   width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        }

        // The whole screen comes first and the selection is cut out of it, so the two match. It
        // stays behind the screenshot, which can then be cropped again, wider too.
        var screen: CGImage?
        if keepingScreen {
            let configuration = SCStreamConfiguration()
            configuration.width = Int((display.frame.width * scale).rounded())
            configuration.height = Int((display.frame.height * scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            screen = try? await SCScreenshotManager.captureImage(contentFilter: everything, configuration: configuration)
        }
        func surround(_ rect: CGRect) -> Shot.Surround? {
            screen.map { Shot.Surround(image: $0, place: Shot.Place(area: pixels(rect), isScreen: true)) }
        }

        if snapToWindow, let window = surroundedWindow(selection, on: display, in: content) {
            let configuration = SCStreamConfiguration()
            configuration.width = Int((window.frame.width * selection.scale).rounded())
            configuration.height = Int((window.frame.height * selection.scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            configuration.ignoreShadowsSingleWindow = true     // Wavesnap adds its own shadow
            configuration.shouldBeOpaque = false               // keep the rounded corners see-through
            configuration.backgroundColor = .clear
            let filter = SCContentFilter(desktopIndependentWindow: window)
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
               !Pixels.isBlank(image) {
                let frame = window.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                return Shot(image: image, dpi: dpi, surround: surround(frame))
            }
            // Fall through to the plain rectangle if the window couldn't be captured on its own.
        }
        if let part = screen?.cropping(to: pixels(selection.rect)) {
            return Shot(image: part, dpi: dpi, surround: surround(selection.rect))
        }

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = selection.rect
        configuration.width = Int((selection.rect.width * selection.scale).rounded())
        configuration.height = Int((selection.rect.height * selection.scale).rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return Shot(image: try await SCScreenshotManager.captureImage(contentFilter: everything, configuration: configuration), dpi: dpi)
    }

    /// The window the selection was drawn around, if there is one (see `WindowSnap`).
    @MainActor
    private static func surroundedWindow(_ selection: ScreenSelection, on display: SCDisplay,
                                         in content: SCShareableContent) -> SCWindow? {
        // Ordinary windows, front to back, in the same top-left coordinates ScreenCaptureKit uses.
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        let candidates: [WindowSnap.Candidate] = list.compactMap { info in
            guard (info[kCGWindowLayer] as? Int) == 0,
                  (info[kCGWindowOwnerPID] as? Int32) != own,
                  (info[kCGWindowAlpha] as? Double ?? 1) > 0.05,
                  let id = info[kCGWindowNumber] as? CGWindowID,
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return WindowSnap.Candidate(id: id, frame: frame)
        }
        let dragged = selection.rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        guard let id = WindowSnap.pick(selection: dragged, windows: candidates) else { return nil }
        return content.windows.first { $0.windowID == id }
    }
}
