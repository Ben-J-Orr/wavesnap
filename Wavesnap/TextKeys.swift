import AppKit

/// The Edit menu acts on the picture: ⌘C copies it and ⌘V opens another. While someone is typing in
/// a text field, such as a file name or a watermark, those keys belong to the words instead.
enum TextKeys {
    private static var monitor: Any?

    /// `isInMark` tells whether the words are being typed on the picture itself.
    @MainActor
    static func install(isInMark: @escaping @MainActor () -> Bool) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let key = event.characters, flags = event.modifierFlags
            let taken = MainActor.assumeIsolated {
                guard NSApp.keyWindow?.firstResponder is NSTextView,
                      let action = action(for: key, flags, inMark: isInMark()) else { return false }
                return NSApp.sendAction(action, to: nil, from: nil)
            }
            return taken ? nil : event
        }
    }

    /// In a mark the Edit menu already sees to copying, pasting and undoing the words.
    static func action(for key: String?, _ flags: NSEvent.ModifierFlags, inMark: Bool) -> Selector? {
        let held = flags.intersection([.command, .shift, .option, .control])
        switch (key?.lowercased(), held) {
        case ("x", .command): return #selector(NSText.cut(_:))
        case ("a", .command): return #selector(NSText.selectAll(_:))
        case ("c", .command) where !inMark: return #selector(NSText.copy(_:))
        case ("v", .command) where !inMark: return #selector(NSText.paste(_:))
        case ("z", .command) where !inMark: return Selector(("undo:"))
        case ("z", [.command, .shift]) where !inMark: return Selector(("redo:"))
        default: return nil
        }
    }
}
