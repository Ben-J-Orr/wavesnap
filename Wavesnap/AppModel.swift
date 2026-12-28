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
    /// The marks on the screenshot, the tool in hand and the open tab.
    var editing = Editing() {
        didSet {
            if editing.tab != oldValue.tab {
                zoom.showAll()
                editing.crop = nil
                editing.selected = nil
                if editing.typing != nil { finishTyping() }
            }
            if editing.drawn != oldValue.drawn { redrawMarks() }
        }
    }
    /// The full-size finished picture, drawn only while zoomed in on one too big for `preview` to
    /// show all of its detail.
    private(set) var sharp: CGImage?

    /// Called whenever the zoom starts or ends and whenever the preview changes.
    func sharpen() async {
        guard zoom.isZoomed, let dressed, previewShot !== dressed else {
            sharp = nil
            sharpBare = nil
            return
        }
        guard sharpBare == nil else { return }      // only the marks changed, and those are drawn
        // It takes a while for a big one, so wait until a slider being dragged comes to rest.
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let look = look
        let picture = await Task.detached(priority: .userInitiated) { Composer.dress(shot: dressed, look: look) }.value
        guard !Task.isCancelled, self.dressed === dressed, self.look == look else { return }
        sharpBare = picture
        sharp = picture.flatMap(marking.applied)
    }

    /// How big the finished picture really is, in points on this Mac's screen. The editor never
    /// shows it bigger than this unless it is zoomed.
    var naturalSize: CGSize? {
        guard let shot, let image = dressed ?? Optional(shot.image) else { return nil }
        let around = shot.croppable.image
        let size = editing.tab == .crop ? (width: around.width, height: around.height) : Composer.canvasSize(for: image, look: look)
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
        load(shot, shuffle: false, marks: History.shared.marks(for: entry))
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
        guard let data = finishedData(entry) else {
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
    /// A button beside the notice, such as Cancel while a browser is being waited for.
    private(set) var noticeAction: NoticeAction?
    struct NoticeAction {
        let title: String
        let help: String
        let run: @MainActor () -> Void
    }
    private(set) var needsScreenAccess = false

    /// Set by the window so the model can reopen it after it has been closed.
    @ObservationIgnored var showWindow: () -> Void = {}

    /// The screenshot after auto-balance (or the screenshot itself when that is off or doesn't apply).
    @ObservationIgnored private var dressed: CGImage?
    @ObservationIgnored private var previewShot: CGImage?
    /// Where the screenshot's top left corner went when it was tidied.
    @ObservationIgnored private var tidiedBy = CGPoint.zero
    /// `preview` and `sharp` before anything is drawn on them.
    @ObservationIgnored private var previewBare: Dressed?
    @ObservationIgnored private var sharpBare: Dressed?
    /// Where the screenshot in the editor sits in the history, and the look of the full-size
    /// finished picture the history has for it (nil while it has none, or when that isn't known).
    @ObservationIgnored private var entry: History.Entry?
    @ObservationIgnored private var entryLook: Look?
    /// Entries recorded with the preview standing in, and what their full-size picture is drawn from.
    @ObservationIgnored private var unfinished: [UUID: Unfinished] = [:]
    private struct Unfinished {
        let asked: Int
        let entry: History.Entry
        let dressed: CGImage
        let look: Look
        let marking: Marking

        func drawn() -> CGImage? { Composer.render(shot: dressed, look: look, marking: marking) }
    }
    @ObservationIgnored private var fullSizeAsked = 0
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var shareTask: Task<Void, Never>?
    @ObservationIgnored private var shareAsked = 0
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
        finishTyping()
        shot = nil
        let tab = editing.tab
        editing = Editing()
        // Someone marking up a few in a row carries on where they were; cropping is a one-off.
        if tab == .markUp { editing.tab = tab }
        entry = nil
        entryLook = nil
        prepare()
    }

    private func load(_ shot: Shot, shuffle: Bool, marks: [Mark] = []) {
        finishTyping()
        let tab = editing.tab
        self.shot = nil             // so nothing is drawn while things are swapped
        editing = Editing()
        if tab != .crop { editing.tab = tab }
        editing.marks = marks
        self.shot = shot
        zoom.showAll()
        needsScreenAccess = false
        // A look saved under My looks is wanted as it is, and so is a colour picked by hand.
        if shuffle, !SavedLooks.shared.contains(look) {
            loading = true
            if look.palette.isOwn { look.shuffleWaves() } else { look.shuffle() }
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
        if previewShot === dressed, look.ratio.pixels == nil {
            entryLook = look
            return
        }
        drawFullSize(for: entry, from: dressed)
    }

    /// For a big screenshot the preview stands in, in the history, until the full-size picture is
    /// drawn. That takes over a second at 5K, so it is done off the main thread, and only once
    /// this event is over: a capture that goes on to copy draws the picture anyway (see
    /// `exportPNG`). `after` waits for more changes to come first.
    private func drawFullSize(for entry: History.Entry, from dressed: CGImage, after wait: Duration = .zero) {
        fullSizeAsked += 1
        let asked = fullSizeAsked, waiting = Unfinished(asked: fullSizeAsked, entry: entry, dressed: dressed, look: look, marking: marking)
        unfinished[entry.id] = waiting
        Task { @MainActor in
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard self.unfinished[entry.id]?.asked == asked else { return }
            let picture = await Task.detached(priority: .utility) { waiting.drawn() }.value
            // Copied, saved or changed in the meantime: the history has or gets something newer.
            guard self.unfinished[entry.id]?.asked == asked else { return }
            self.keep(picture, of: waiting)
        }
    }

    private func keep(_ picture: CGImage?, of waiting: Unfinished) {
        unfinished[waiting.entry.id] = nil
        guard let picture else { return }
        History.shared.update(waiting.entry, finished: picture)
        if entry?.id == waiting.entry.id { entryLook = waiting.look }
    }

    /// Before quitting: words still being typed are kept, and the history gets every picture in full.
    func finishUp() {
        finishTyping()
        for waiting in unfinished.values where History.shared.knows(waiting.entry) { keep(waiting.drawn(), of: waiting) }
    }

    // MARK: Marks and crops

    /// The marks, and where the screenshot they belong to lies in the tidied one.
    var marking: Marking {
        guard let shot else { return Marking() }
        return Marking(marks: editing.drawn, original: shot.size, offset: tidiedBy, width: dressed.map { CGFloat($0.width) })
    }

    /// Where the original screenshot's top left corner lies in the finished picture, and that
    /// picture's size, both in full-size pixels.
    var placement: (origin: CGPoint, canvas: CGSize)? {
        guard let dressed else { return nil }
        let rect = Composer.shotRect(for: dressed, look: look), size = Composer.canvasSize(for: dressed, look: look)
        return (CGPoint(x: rect.minX + tidiedBy.x, y: rect.minY + tidiedBy.y), CGSize(width: size.width, height: size.height))
    }

    /// Makes a change of marks or crop stick: it can be undone, and the history has it.
    func commit(_ name: String, marksBefore: [Mark], shotBefore: Shot? = nil, now cropped: Shot? = nil, run: String? = nil) {
        guard let shot else { return }
        editing.remember(Editing.Step(name: name, shot: shotBefore ?? shot, marks: marksBefore, run: run))
        if let cropped {
            self.shot = cropped
            prepare()
        }
        keepInHistory()
    }

    func stepEditing(back: Bool) {
        guard let shot, let step = editing.step(back: back, shot: shot) else { return }
        if step.shot.image !== shot.image {
            self.shot = step.shot
            prepare()
        }
        keepInHistory()
    }

    /// The history gets every change at once, unlike a change of look: something that was just
    /// hidden must not still be showing in the copy it hands out.
    private func keepInHistory() {
        guard let shot, let preview, let dressed else { return }
        // The history was cleared with this picture still open. Work done since is kept again.
        if entry.map(History.shared.knows) != true { record() }
        guard let entry else { return }
        let revised = History.shared.revise(entry, original: shot, marks: editing.marks)
        self.entry = revised
        History.shared.update(revised, finished: preview)
        entryLook = nil
        if previewShot === dressed, look.ratio.pixels == nil {
            entryLook = look
            unfinished[revised.id] = nil
        } else {
            drawFullSize(for: revised, from: dressed, after: .milliseconds(700))
        }
    }

    /// An entry's finished picture; the one in the editor may have to be drawn first.
    func finishedData(_ entry: History.Entry) -> Data? {
        if entry.id == self.entry?.id { finishTyping() }
        if entry.id == self.entry?.id, unfinished[entry.id] != nil { return exportPNG() }
        // Closed before its full-size picture was drawn.
        if let waiting = unfinished[entry.id] { keep(waiting.drawn(), of: waiting) }
        return History.shared.finishedData(for: entry)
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
                    let shot = try await ScreenGrab.shot(of: selection, snapToWindow: self.snapsToWindows,
                                                         keepingScreen: Preferences.shared.keepsWholeScreen)
                    guard !Pixels.isBlank(shot.image) else {
                        self.bringForward()
                        self.flash("The capture came back empty. Check Screen Recording is on for Wavesnap, then reopen it.", seconds: 7)
                        return
                    }
                    Preferences.shared.playCaptureSound()
                    self.use(shot)
                    let copied = self.copiesAfterCapture && self.copyToClipboard()
                    let missed = Preferences.shared.savesEveryCapture && !self.saveToFolder(announce: false)
                    if quiet, copied, let preview = self.preview {
                        let screen = NSScreen.screens.first {
                            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                                .uint32Value == selection.displayID
                        }
                        let folder = Preferences.shared.saveFolder.lastPathComponent
                        self.toast.show(image: preview, message: missed ? "Copied, but not saved to \(folder)" : "Copied to clipboard",
                                        palette: self.look.palette, on: screen) { self.bringForward() }
                    } else {
                        self.bringForward()
                        // What went wrong with saving is worth more room than that copying went well.
                        if copied, !missed { self.flash("Copied") }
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
        if editing.typing != nil {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            return
        }
        if let shot = Pixels.shot(from: .general) {
            use(shot)
        } else {
            flash("No image on the clipboard")
        }
    }

    /// A picture dropped on the menu bar icon or sent from another app's Services menu.
    @discardableResult
    func takeIn(_ pasteboard: NSPasteboard) -> Bool {
        guard let shot = Pixels.shot(from: pasteboard) else {
            bringForward()
            flash("Couldn't read that image")
            return false
        }
        use(shot)
        bringForward()
        return true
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
        if editing.typing != nil, let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.selectedRange().length > 0 {
            text.copy(nil)
            return
        }
        guard shot != nil else { return }
        flash(copyToClipboard() ? "Copied" : Self.tooBig, seconds: 2)
    }

    private static let tooBig = "Couldn't finish the picture. It may be too big for this Mac's memory."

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
        guard let (data, name) = exportFile() else {
            flash(Self.tooBig, seconds: 5)
            return false
        }
        do {
            try preferences.write(data, named: name)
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
        // Made before asking: another capture may be taken while the window is open.
        guard shot != nil else { return }
        guard let (data, _) = exportFile() else { return flash(Self.tooBig, seconds: 5) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Preferences.shared.fileKind.type]
        panel.nameFieldStringValue = fileName()
        let folder = Preferences.shared.saveFolder
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url)
            flash("Saved")
        } catch {
            flash("Couldn't save there")
        }
    }

    // MARK: Sharing

    /// The screenshot in the history that is open in the editor.
    var openEntryID: UUID? { entry?.id }

    /// Puts a picture online and copies the link to it. `chosen` nil means the one in the editor.
    /// Signing in comes first when the account isn't connected yet.
    func shareLink(_ chosen: History.Entry?, on service: CloudService) {
        guard chosen != nil || shot != nil else { return }
        let id = chosen?.id ?? entry?.id
        // Asked for from the menu bar with no window open, the answer comes in the corner instead.
        let quiet = chosen != nil && !NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        online { [self] in
            do {
                if !Sharing.shared.isConnected(service) { try await signIn(to: service) }
                // Only made now: something may have been hidden in it while signing in. If the editor
                // has gone on to another picture, the history has the one that was asked for.
                let asked = chosen ?? (id == entry?.id ? nil : History.shared.entries.first { $0.id == id })
                guard asked != nil || id == entry?.id, let (data, name) = picture(asked) else {
                    return flash("Couldn't share that screenshot", seconds: 4)
                }
                hold("Uploading to \(service.name)…")
                let link = try await Sharing.shared.link(to: data, named: name, entry: id, on: service)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link.absoluteString, forType: .string)
                if quiet, let chosen, let small = History.shared.thumbnail(for: chosen, side: 472) {
                    notice = nil
                    toast.show(image: small, message: "Link copied", palette: look.palette, on: nil) { [weak self] in self?.reopen(chosen) }
                } else {
                    flash("Link copied. Anyone who has it can see the picture.", seconds: 4)
                }
            } catch {
                explain(error, service)
            }
        }
    }

    /// Settings' Connect button.
    func connect(_ service: CloudService) {
        online { [self] in
            do {
                try await signIn(to: service)
                flash("\(service.name) connected", seconds: 3)
            } catch {
                explain(error, service)
            }
        }
    }

    /// Sharing does one thing at a time. A sign-in page that was left open makes way for whatever
    /// is asked for next.
    private func online(_ work: @escaping @MainActor () async -> Void) {
        let before = shareTask
        if before != nil {
            guard Sharing.shared.signingIn != nil else { return flash("Still busy with the last link", seconds: 3) }
            Sharing.shared.cancelSignIn()
        }
        shareAsked += 1
        let asked = shareAsked
        shareTask = Task {
            await before?.value
            await work()
            if shareAsked == asked { shareTask = nil }
        }
    }

    private func signIn(to service: CloudService) async throws {
        hold("Finish signing in to \(service.name) in your browser",
             action: NoticeAction(title: "Cancel", help: "Stop signing in") { Sharing.shared.cancelSignIn() })
        try await Sharing.shared.connect(service)
        bringForward()
    }

    func stopSharing(_ id: UUID?) {
        online { [self] in
            do {
                hold("Taking the link down…")
                if let id { try await Sharing.shared.stopSharing(id) } else { try await Sharing.shared.stopSharingAll() }
                flash("Stopped sharing. The link no longer works.", seconds: 4)
            } catch let failure as Sharing.StopFailure {
                bringForward()
                flash("Still shared. " + failure.cause.message(for: failure.service), seconds: 7)
            } catch {
                flash("Couldn't stop sharing")
            }
        }
    }

    private func explain(_ error: Error, _ service: CloudService) {
        if error is CancellationError || error as? CloudError == .cancelled { return flash("Sign-in cancelled") }
        bringForward()
        flash((error as? CloudError ?? .failed(0)).message(for: service), seconds: 7)
    }

    /// AirDrop, Messages or Mail: they are handed the finished picture as a file.
    func send(_ chosen: History.Entry?, with service: NSSharingService) {
        guard let (data, name) = picture(chosen) else { return flash("Couldn't share that screenshot") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard (try? data.write(to: url)) != nil, service.canPerform(withItems: [url]) else {
            return flash("\(service.title) isn't set up on this Mac", seconds: 4)
        }
        service.perform(withItems: [url])
    }

    private func picture(_ chosen: History.Entry?) -> (Data, String)? {
        guard let chosen else { return exportFile() }
        // The history has PNGs; the file sent is the kind chosen in Settings.
        guard let finished = finishedData(chosen), let shot = Pixels.shot(from: finished),
              let data = Preferences.shared.file(shot.image, dpi: shot.dpi) else { return nil }
        return (data, fileName(chosen.date))
    }

    /// Dragging the preview out of the window hands over a PNG file.
    func dragProvider() -> NSItemProvider {
        guard let (data, name) = exportFile() else { return NSItemProvider() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard (try? data.write(to: url)) != nil,
              let provider = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
        // Without this Finder names the dropped file "PNG image".
        provider.suggestedName = url.deletingPathExtension().lastPathComponent
        draggedOut = url
        return provider
    }

    func exportPNG() -> Data? {
        guard let shot, let image = exportImage() else { return nil }
        return Pixels.png(image, dpi: shot.dpi)
    }

    /// The finished picture as the kind of file chosen in Settings, and its name.
    func exportFile() -> (Data, String)? {
        guard let shot, let image = exportImage(), let data = Preferences.shared.file(image, dpi: shot.dpi) else { return nil }
        return (data, fileName())
    }

    private func exportImage() -> CGImage? {
        finishTyping()
        guard let shot, let image = Composer.render(shot: dressed ?? shot.image, look: look, marking: marking) else { return nil }
        // The history shows the picture as it was last copied or saved.
        if let entry, entryLook != look {
            History.shared.update(entry, finished: image)
            entryLook = look
            unfinished[entry.id] = nil
        }
        return image
    }

    // MARK: Private

    /// Runs auto-balance on the screenshot and makes the smaller copy the live preview is drawn from.
    private func prepare() {
        guard let shot else {
            dressed = nil
            previewShot = nil
            previewBare = nil
            preview = nil
            sharp = nil
            sharpBare = nil
            return
        }
        let tidied = look.balance ? Balance.tidy(shot.image) : nil
        tidiedBy = tidied?.offset ?? .zero
        let dressed = tidied?.picture ?? shot.image
        self.dressed = dressed
        previewShot = Pixels.downscaled(dressed, maxSide: 1600)
        refreshPreview()
    }

    private func refreshPreview() {
        sharp = nil
        sharpBare = nil
        previewBare = previewShot.flatMap { Composer.dress(shot: $0, look: look) }
        preview = previewBare.flatMap(marking.applied)
    }

    /// Only the marks changed: they are drawn again on the picture as it was.
    private func redrawMarks() {
        guard shot != nil else { return }
        preview = previewBare.flatMap(marking.applied)
        sharp = sharpBare.flatMap(marking.applied)
    }

    /// A notice that stays until another one takes its place.
    private func hold(_ message: String, action: NoticeAction? = nil) {
        noticeTask?.cancel()
        noticeAction = action
        notice = message
    }

    private func flash(_ message: String, seconds: Double = 1.6) {
        noticeAction = nil
        notice = message
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { notice = nil }
        }
    }

    private func fileName(_ date: Date = Date()) -> String {
        Preferences.shared.fileName(date: date, look: SavedLooks.shared.items.first { $0.look == look }?.name ?? look.style.rawValue)
    }

    // MARK: The user's own pictures

    private func askForPicture(_ message: String) -> CGImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = message
        panel.prompt = "Use"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let shot = Pixels.shot(from: url) else {
            flash("Couldn't read that image")
            return nil
        }
        return shot.image
    }

    func chooseBackdropPicture() {
        guard let image = askForPicture("Choose a picture to use as the backdrop") else { return }
        useAsBackdrop(image)
    }

    func useAsBackdrop(_ image: CGImage) {
        guard let name = KeptPictures.shared.add(image, as: .backdrop) else { return flash("Couldn't keep that picture") }
        var new = look
        new.picture = name
        new.style = .picture
        look = new
        prunePictures()
    }

    func chooseLogo() {
        guard let image = askForPicture("Choose a logo for the watermark. One with a see-through background looks best.") else { return }
        guard let name = KeptPictures.shared.add(image, as: .logo) else { return flash("Couldn't keep that picture") }
        look.watermark.logo = name
        look.watermark.isOn = true
        prunePictures()
    }

    /// Deletes copies of pictures that neither the look in use nor a saved one needs.
    func prunePictures() {
        let used = SavedLooks.shared.pictures.union([look.picture, look.watermark.logo].compactMap { $0 })
        KeptPictures.shared.prune(keeping: used)
    }
}
