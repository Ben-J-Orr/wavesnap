import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var look = Look.saved() {
        didSet {
            guard look != oldValue else { return }
            look.save()
            guard !loading else { return }      // `use` redraws once it has the new screenshot
            if look.balance != oldValue.balance { prepare() } else { refreshPreview() }
        }
    }
    /// The welcome screens, shown in the main window on first launch.
    var showsOnboarding = !UserDefaults.standard.bool(forKey: "hasOnboarded")
    /// The recent screenshots are showing along the foot of the waiting window.
    var showsHistory = false
    /// The list belongs to the waiting window: not over a picture or the welcome screens.
    var canShowHistory: Bool { shot == nil && !showsOnboarding }

    /// How closely the editor is looking at the picture.
    var zoom = CanvasZoom()
    /// The full-size finished picture, drawn only while zoomed in on one too big for `preview` to
    /// show all of its detail.
    private(set) var sharp: CGImage?

    /// Called whenever the zoom starts or ends and whenever the preview changes.
    func sharpen() async {
        guard zoom.isZoomed, let dressed, previewShot !== dressed else {
            sharp = nil
            return
        }
        // It takes a while for a big one, so wait until a slider being dragged comes to rest.
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let look = look
        let picture = await Task.detached(priority: .userInitiated) { Composer.render(shot: dressed, look: look) }.value
        guard !Task.isCancelled, self.dressed === dressed, self.look == look else { return }
        sharp = picture
    }

    /// How big the finished picture really is, in points on this Mac's screen. The editor never
    /// shows it bigger than this unless it is zoomed.
    var naturalSize: CGSize? {
        guard let shot, let image = dressed ?? Optional(shot.image) else { return nil }
        let size = Composer.canvasSize(for: image, look: look)
        let scale = max(shot.dpi / 72, 1)
        return CGSize(width: (Double(size.width) / scale).rounded(), height: (Double(size.height) / scale).rounded())
    }

    /// Set in Settings: the welcome screens come back once, the next time Wavesnap opens.
    var welcomesOnNextLaunch = false {
        didSet { UserDefaults.standard.set(!welcomesOnNextLaunch, forKey: "hasOnboarded") }
    }

    func finishOnboarding() {
        welcomesOnNextLaunch = false    // also records that the welcome has been seen
        showsOnboarding = false
    }

    /// Puts a screenshot from the history back in the editor. It isn't added to the history again:
    /// copying or saving it from here on updates the entry it came from.
    func reopen(_ entry: History.Entry) {
        guard let shot = History.shared.original(for: entry) else {
            bringForward()
            flash("Couldn't open that screenshot")
            return
        }
        // A backdrop is only shuffled for a new screenshot.
        load(shot, shuffle: false)
        self.entry = entry
        // The look its picture was finished with isn't kept, so the next copy or save replaces it.
        entryLook = nil
        bringForward()
    }

    /// How long a deleted screenshot can be brought back. After that its pictures are gone from
    /// the disk too: something deleted on purpose shouldn't linger.
    private static let undoSeconds = 10.0
    @ObservationIgnored private var undoTask: Task<Void, Never>?

    /// Deletes a screenshot from the history. The window offers Undo for a few seconds.
    func delete(_ entry: History.Entry) {
        History.shared.discard(entry)
        awaitUndo()
    }

    /// Brings back the screenshot deleted last. Any deleted just before it can follow.
    func undoDelete() {
        guard History.shared.restore() != nil else { return }
        awaitUndo()
    }

    private func awaitUndo() {
        undoTask?.cancel()
        guard !History.shared.discarded.isEmpty else { return }
        undoTask = Task {
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            if !Task.isCancelled { History.shared.settle() }
        }
    }

    /// Copies a finished picture from the history to the clipboard.
    /// `inWindow` says it was asked for in the window, which is then where the notice belongs.
    func copy(_ entry: History.Entry, inWindow: Bool = false) {
        guard let data = History.shared.finishedData(for: entry) else {
            flash("Couldn't copy that screenshot")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
        // Asked for from the menu bar, there may be no window to show the notice in.
        let windowShowing = inWindow || NSApp.isActive && NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        if !windowShowing, let picture = History.shared.thumbnail(for: entry, side: 472) {
            toast.show(image: picture, palette: look.palette, on: nil) { [weak self] in self?.reopen(entry) }
        } else {
            flash("Copied")
        }
    }

    /// A selection drawn around a window captures just that window (see `WindowSnap`).
    var snapsToWindows = UserDefaults.standard.object(forKey: "snapsToWindows") as? Bool ?? true {
        didSet { UserDefaults.standard.set(snapsToWindows, forKey: "snapsToWindows") }
    }
    /// Give every new screenshot a different backdrop, as if Shuffle had been pressed.
    var shufflesEachShot = UserDefaults.standard.object(forKey: "shufflesEachShot") as? Bool ?? true {
        didSet { UserDefaults.standard.set(shufflesEachShot, forKey: "shufflesEachShot") }
    }
    /// After a capture, copy the finished picture straight to the clipboard and show a toast
    /// instead of opening the window.
    var copiesAfterCapture = UserDefaults.standard.object(forKey: "copiesAfterCapture") as? Bool ?? true {
        didSet { UserDefaults.standard.set(copiesAfterCapture, forKey: "copiesAfterCapture") }
    }

    private(set) var shot: Shot?
    private(set) var preview: CGImage?
    private(set) var notice: String?
    private(set) var needsScreenAccess = false

    /// Set by the window so the model can reopen it after it has been closed.
    @ObservationIgnored var showWindow: () -> Void = {}

    /// The screenshot after auto-balance (or the screenshot itself when that is off or doesn't apply).
    @ObservationIgnored private var dressed: CGImage?
    @ObservationIgnored private var previewShot: CGImage?
    /// Where the screenshot in the editor sits in the history, and the look of the full-size
    /// finished picture the history has for it (nil while it has none, or when that isn't known).
    @ObservationIgnored private var entry: History.Entry?
    @ObservationIgnored private var entryLook: Look?
    /// Entries recorded with the preview standing in, until their full-size picture is drawn.
    @ObservationIgnored private var awaitingFullSize: Set<UUID> = []
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var draggedOut: URL?
    @ObservationIgnored private var capturing = false
    @ObservationIgnored private var loading = false
    @ObservationIgnored private let overlay = SelectionOverlay()
    @ObservationIgnored private let toast = Toast()

    // MARK: Getting a screenshot in

    /// Takes in a new screenshot (captured, pasted, opened or dropped) and adds it to the history.
    func use(_ shot: Shot) {
        load(shot, shuffle: shufflesEachShot)
        record()
    }

    /// Puts the picture away and goes back to the waiting screen. Nothing is lost: the picture
    /// stays in the history, as it was last copied or saved.
    func closePicture() {
        guard shot != nil else { return }
        shot = nil
        entry = nil
        entryLook = nil
        prepare()
    }

    private func load(_ shot: Shot, shuffle: Bool) {
        self.shot = shot
        zoom = CanvasZoom()
        needsScreenAccess = false
        if shuffle {
            loading = true
            look.shuffle()
            loading = false
        }
        prepare()
    }

    /// Adds the screenshot in the editor to the history, dressed as it is now.
    private func record() {
        entry = nil
        entryLook = nil
        guard let shot, let dressed, let preview,
              let entry = History.shared.record(original: shot, finished: preview) else { return }
        self.entry = entry
        // A screenshot small enough that the preview wasn't scaled down: that is the finished picture.
        if previewShot === dressed {
            entryLook = look
            return
        }
        // For a bigger one the preview stands in until the full-size picture is drawn. That takes
        // over a second at 5K, so it is done off the main thread, and only once this event is
        // over: a capture that goes on to copy draws the picture anyway (see `exportPNG`).
        awaitingFullSize.insert(entry.id)
        let look = look
        Task { @MainActor in
            guard self.awaitingFullSize.contains(entry.id) else { return }
            let picture = await Task.detached(priority: .utility) {
                Composer.render(shot: dressed, look: look)
            }.value
            // Copied or saved in the meantime: the history already has something newer.
            guard self.awaitingFullSize.remove(entry.id) != nil, let picture else { return }
            History.shared.update(entry, finished: picture)
            if self.entry == entry { self.entryLook = look }
        }
    }

    /// Works from the toolbar, the menu, and the global shortcut (when another app is in front).
    /// Dims the screen for a drag-to-select, then grabs that area with ScreenCaptureKit.
    func capture() {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            needsScreenAccess = true
            bringForward()
            if shot != nil { flash("Turn on Screen Recording for Wavesnap, then reopen it", seconds: 5) }
            return
        }
        guard !capturing else { return }
        capturing = true

        let wasInFront = NSApp.isActive
        let previousApp = NSWorkspace.shared.frontmostApplication
        // Take our own window off screen so it isn't covering what you want to capture.
        let windows = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }
        windows.forEach { $0.orderOut(nil) }

        overlay.begin { [self] selection in
            guard let selection else {
                capturing = false
                if wasInFront {
                    windows.forEach { $0.makeKeyAndOrderFront(nil) }
                } else {
                    // Cancelled from another app: put things back the way they were.
                    windows.forEach { $0.orderBack(nil) }
                    previousApp?.activate()
                }
                return
            }

            // Started from another app with instant copy on: stay out of the way entirely.
            let quiet = copiesAfterCapture && !wasInFront
            if quiet {
                windows.forEach { $0.orderBack(nil) }
                previousApp?.activate()
            }

            Task { @MainActor in
                defer { self.capturing = false }
                do {
                    let image = try await ScreenGrab.image(of: selection, snapToWindow: self.snapsToWindows)
                    guard !Pixels.isBlank(image) else {
                        self.bringForward()
                        self.flash("The capture came back empty. Check Screen Recording is on for Wavesnap, then reopen it.", seconds: 7)
                        return
                    }
                    Preferences.shared.playCaptureSound()
                    self.use(Shot(image: image, dpi: 72 * Double(selection.scale)))
                    let copied = self.copiesAfterCapture && self.copyToClipboard()
                    if Preferences.shared.savesEveryCapture { self.saveToFolder(announce: false) }
                    if quiet, copied, let preview = self.preview {
                        let screen = NSScreen.screens.first {
                            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                                .uint32Value == selection.displayID
                        }
                        self.toast.show(image: preview, palette: self.look.palette, on: screen) { self.bringForward() }
                    } else {
                        self.bringForward()
                        if copied { self.flash("Copied") }
                    }
                } catch {
                    self.bringForward()
                    self.flash("Couldn't capture the screen: \(error.localizedDescription)", seconds: 7)
                }
            }
        }
    }

    /// Shows the window (reopening it if it was closed) and brings Wavesnap to the front.
    func bringForward() {
        NSApp.unhide(nil)
        showWindow()
        // After a capture started from another app, macOS may decline to make Wavesnap the active
        // app, so also lift the window above everything directly.
        NSApp.windows.filter { $0.canBecomeMain }.forEach { $0.orderFrontRegardless() }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
    }

    func note(_ message: String) {
        flash(message, seconds: 5)
    }

    func paste() {
        if let shot = Pixels.shot(from: .general) {
            use(shot)
        } else {
            flash("No image on the clipboard")
        }
    }

    func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        if let shot = Pixels.shot(from: url) {
            use(shot)
        } else {
            flash("Couldn't read that image")
        }
    }

    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    // Letting go of our own picture over our own window shouldn't re-import it.
                    if url.standardizedFileURL != self.draggedOut?.standardizedFileURL { self.open(url) }
                }
            }
            return true
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, let shot = Pixels.shot(from: data) else { return }
                Task { @MainActor in self.use(shot) }
            }
            return true
        }
        return false
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Getting the result out

    func copy() {
        if copyToClipboard() { flash("Copied") }
    }

    @discardableResult
    private func copyToClipboard() -> Bool {
        guard let data = exportPNG() else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setData(data, forType: .png)
    }

    /// Save (⌘S): straight into the folder chosen in Settings when "Save without asking" is on,
    /// otherwise asks where.
    func save() {
        guard shot != nil else { return }
        if Preferences.shared.savesWithoutAsking {
            saveToFolder(announce: true)
        } else {
            saveAs()
        }
    }

    /// Writes the finished picture into the save folder under a name nothing else has.
    @discardableResult
    private func saveToFolder(announce: Bool) -> Bool {
        let preferences = Preferences.shared
        guard let data = exportPNG() else { return false }
        do {
            try preferences.write(data, named: Self.fileName())
            if announce { flash("Saved to \(preferences.saveFolder.lastPathComponent)") }
            return true
        } catch {
            flash("Couldn't save to \(preferences.folderLabel). Choose another folder in Settings.", seconds: 6)
            return false
        }
    }

    /// Opens the Settings screen in the main window.
    func showSettings() {
        Preferences.shared.isShowing = true
        bringForward()
    }

    /// Save As (⌥⌘S): always asks where, starting in the save folder.
    func saveAs() {
        guard shot != nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = Self.fileName()
        let folder = Preferences.shared.saveFolder
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url, let data = exportPNG() else { return }
        do {
            try data.write(to: url)
            flash("Saved")
        } catch {
            flash("Couldn't save there")
        }
    }

    /// Dragging the preview out of the window hands over a PNG file.
    func dragProvider() -> NSItemProvider {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Self.fileName())
        guard let data = exportPNG(), (try? data.write(to: url)) != nil,
              let provider = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
        // Without this Finder names the dropped file "PNG image".
        provider.suggestedName = url.deletingPathExtension().lastPathComponent
        draggedOut = url
        return provider
    }

    func exportPNG() -> Data? {
        guard let shot, let image = Composer.render(shot: dressed ?? shot.image, look: look) else { return nil }
        // The history shows the picture as it was last copied or saved.
        if let entry, entryLook != look {
            History.shared.update(entry, finished: image)
            entryLook = look
            awaitingFullSize.remove(entry.id)
        }
        return Pixels.png(image, dpi: shot.dpi)
    }

    // MARK: Private

    /// Runs auto-balance on the screenshot and makes the smaller copy the live preview is drawn from.
    private func prepare() {
        guard let shot else {
            dressed = nil
            previewShot = nil
            preview = nil
            sharp = nil
            return
        }
        let dressed = (look.balance ? Balance.apply(to: shot.image) : nil) ?? shot.image
        self.dressed = dressed
        previewShot = Pixels.downscaled(dressed, maxSide: 1600)
        refreshPreview()
    }

    private func refreshPreview() {
        sharp = nil
        preview = previewShot.flatMap { Composer.render(shot: $0, look: look) }
    }

    private func flash(_ message: String, seconds: Double = 1.6) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { notice = nil }
        }
    }

    private static func fileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Wavesnap \(formatter.string(from: Date())).png"
    }
}
