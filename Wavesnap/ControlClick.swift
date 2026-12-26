import AppKit

/// Holding Control and clicking is the Mac's other right click. SwiftUI shows the menu for it but
/// presses the button underneath as well, so a Control-click on a screenshot in the history opened
/// the editor. Here it is made a right click before any button sees it.
@MainActor
enum ControlClick {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            // Only in ordinary windows: the capture overlay has its own use for a right click.
            guard event.modifierFlags.contains(.control), event.window?.styleMask.contains(.titled) == true,
                  let right = NSEvent.mouseEvent(with: .rightMouseDown, location: event.locationInWindow,
                                                 modifierFlags: event.modifierFlags.subtracting(.control),
                                                 timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                                 eventNumber: event.eventNumber, clickCount: event.clickCount,
                                                 pressure: event.pressure) else { return event }
            return right
        }
    }
}
