import AppKit

/// The menu bar icon. Its menu captures, reopens the window and lists the latest screenshots, so
/// Wavesnap stays within reach while its window is closed.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    /// How many screenshots the menu lists; the rest are in the window's History list.
    private static let recentCount = 8
    /// Size of a screenshot's picture in the menu, in points.
    private static let tile = CGSize(width: 64, height: 40)

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    override init() {
        super.init()
        if let button = item.button {
            let icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Wavesnap")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "Wavesnap"
        }
        if let button = item.button {
            let target = DropTarget(frame: button.bounds)
            target.autoresizingMask = [.width, .height]
            button.addSubview(target)
        }
        menu.delegate = self
        // A status item that owns a menu opens it for left and right clicks alike.
        item.menu = menu
    }

    /// Built again every time the menu opens, so the list and the ticks are never stale.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        let model = AppModel.shared
        let history = History.shared
        menu.removeAllItems()

        // Shown for reference only: the keys themselves belong to the global shortcut
        // (`CaptureHotKey`), which works whether or not this menu is open.
        let hotKey = Preferences.shared.captureHotKey
        let capture = ActionItem("Capture Area", key: hotKey.keyEquivalent) { model.capture() }
        capture.keyEquivalentModifierMask = hotKey.keyEquivalentModifiers
        menu.addItem(capture)
        menu.addItem(ActionItem("Open Wavesnap") { model.bringForward() })

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Recent"))
        let recent = history.entries.prefix(Self.recentCount)
        for entry in recent {
            let row = NSMenuItem(title: Self.title(for: entry), action: nil, keyEquivalent: "")
            row.image = Self.picture(for: entry)
            let actions = NSMenu()
            actions.addItem(ActionItem("Copy") { model.copy(entry) })
            actions.addItem(ActionItem("Open in Editor") { model.reopen(entry) })
            let share = NSMenuItem(title: "Share", action: nil, keyEquivalent: "")
            share.submenu = ShareMenu.menu(for: entry)
            actions.addItem(share)
            actions.addItem(ActionItem("Delete") { model.delete(entry) })
            row.submenu = actions
            menu.addItem(row)
        }
        if !history.discarded.isEmpty {
            menu.addItem(ActionItem("Undo Delete Screenshot") { model.undoDelete() })
        }
        if recent.isEmpty {
            let none = NSMenuItem(title: "No screenshots yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            menu.addItem(ActionItem("Clear History…") { [weak self] in self?.confirmClear() })
        }

        menu.addItem(.separator())
        let instantCopy = ActionItem("Copy straight to the clipboard") { model.copiesAfterCapture.toggle() }
        instantCopy.state = model.copiesAfterCapture ? .on : .off
        menu.addItem(instantCopy)
        let shuffle = ActionItem("New backdrop on every screenshot") { model.shufflesEachShot.toggle() }
        shuffle.state = model.shufflesEachShot ? .on : .off
        menu.addItem(shuffle)

        menu.addItem(.separator())
        menu.addItem(ActionItem("Settings…", key: ",") { model.showSettings() })
        menu.addItem(ActionItem("Quit Wavesnap", key: "q") {
            // An open Settings sheet would otherwise make macOS refuse to quit.
            Preferences.shared.isShowing = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
        })
    }

    private func confirmClear() {
        guard !History.shared.entries.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = History.clearTitle
        alert.informativeText = History.clearDetail
        alert.addButton(withTitle: "Clear All")
        alert.addButton(withTitle: "Cancel")
        // The menu can be used while another app is in front; the question must not open behind it.
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { History.shared.clear() }
    }

    // MARK: Rows

    /// "Today, 09:41 · 1642 × 924"
    private static func title(for entry: History.Entry) -> String {
        "\(day.string(from: entry.date)), \(time.string(from: entry.date)) · \(entry.width) × \(entry.height)"
    }

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true     // "Today", "Yesterday"
        return formatter
    }()

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    /// The finished picture filling a small rounded tile. Every row gets the same tile whatever
    /// the picture's shape, so the titles line up.
    private static func picture(for entry: History.Entry) -> NSImage? {
        let scale: CGFloat = 2      // sharp on a Retina menu bar, and fine on any other
        let width = Int(tile.width * scale), height = Int(tile.height * scale)
        // Big enough to fill the tile even when a tall picture is cropped to it.
        guard let source = History.shared.thumbnail(for: entry, side: 256),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: Pixels.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: 4 * scale, cornerHeight: 4 * scale, transform: nil))
        ctx.clip()
        let fill = max(bounds.width / CGFloat(source.width), bounds.height / CGFloat(source.height))
        let drawn = CGSize(width: CGFloat(source.width) * fill, height: CGFloat(source.height) * fill)
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: bounds.midX - drawn.width / 2, y: bounds.midY - drawn.height / 2,
                                    width: drawn.width, height: drawn.height))
        return ctx.makeImage().map { NSImage(cgImage: $0, size: tile) }
    }
}

/// Lies over the menu bar icon so that a picture can be dropped on it. Clicks go to the icon.
private final class DropTarget: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("DropTarget is only made in code") }

    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }

    private var isOver = false { didSet { (superview as? NSStatusBarButton)?.highlight(isOver) } }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isOver = sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"],
        ]) || sender.draggingPasteboard.availableType(from: [.png, .tiff]) != nil
        return isOver ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { isOver = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { isOver = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        AppModel.shared.takeIn(sender.draggingPasteboard)
    }
}

/// A menu item that runs a closure. It is its own target, so the target lives exactly as long as
/// the item does (`NSMenuItem` doesn't retain its target).
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("ActionItem is only made in code")
    }

    @objc private func run() {
        handler()
    }
}
