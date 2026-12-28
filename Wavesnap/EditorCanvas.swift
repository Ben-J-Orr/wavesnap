import SwiftUI

/// The picture being edited, in the space above the settings strip.
///
/// It fills that space but is never shown bigger than it really is, so a small screenshot sits at
/// its own size in the middle, until it is zoomed for a closer look (Ben, 25 Dec 2026): pinch,
/// scroll with Command held, double-click, or the magnifier in the corner. Zoomed in, dragging or
/// scrolling moves around the picture, and Escape goes back to all of it.
struct EditorCanvas: View {
    let preview: CGImage
    let dropTargeted: Bool
    /// Told the size of the space, which the window is fitted from.
    let measured: (CGSize) -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { geometry in
            let natural = model.naturalSize ?? CGSize(width: preview.width, height: preview.height)
            let zoom = measuredZoom(natural, geometry.size)

            ZStack(alignment: .topLeading) {
                CanvasEvents()
                picture(zoom)
                if model.editing.tab == .markUp { MarkLayer(zoom: zoom) } else if zoom.isZoomed { mover }
            }
            // The shadow may spill out of the space; a zoomed picture may not.
            .clipShape(Rectangle().inset(by: zoom.isZoomed ? 0 : -60))
            .overlay(alignment: .bottomTrailing) {
                // At rest it sits in the empty margin beside the picture, not on it.
                ZoomControl(zoom: zoom).padding(.trailing, 5).padding(.bottom, 8)
            }
            .onChange(of: geometry.size, initial: true) { _, size in measured(size) }
            .onChange(of: [natural, geometry.size], initial: true) { model.zoom.measure(picture: natural, room: geometry.size) }
        }
        .task(id: Sharpness(zoomed: model.zoom.isZoomed, preview: ObjectIdentifier(preview))) { await model.sharpen() }
    }

    /// The zoom for the sizes of this very frame; the model hears about them a moment later.
    private func measuredZoom(_ natural: CGSize, _ room: CGSize) -> CanvasZoom {
        var zoom = model.zoom
        zoom.measure(picture: natural, room: room)
        return zoom
    }

    private struct Sharpness: Equatable {
        let zoomed: Bool
        let preview: ObjectIdentifier
    }

    private func picture(_ zoom: CanvasZoom) -> some View {
        Image(model.sharp ?? preview, scale: 1, label: Text("Finished picture"))
            .resizable()
            .interpolation(.high)
            .frame(width: zoom.shown.width, height: zoom.shown.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
            .overlay {
                // Shows that letting go of a dragged file here will replace the screenshot.
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(.white.opacity(0.8), lineWidth: 2)
                }
            }
            .onDrag { model.dragProvider() }
            .contextMenu { menu }
            .accessibilityHint("Drag it out of the window to make a file. Right-click for more.")
            .accessibilityZoomAction { action in
                model.changeZoom { if action.direction == .zoomIn { $0.stepIn() } else { $0.stepOut() } }
            }
            // Zoomed in, it reaches past its space; `mover` takes the pointer there instead.
            .allowsHitTesting(!zoom.isZoomed && model.editing.tab != .markUp)
            .position(zoom.centre)
    }

    /// Lies over a zoomed picture, so that dragging moves it. Dragging it out as a file is for
    /// when the whole picture is showing.
    private var mover: some View {
        PictureMover()
            .contextMenu { menu }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var menu: some View {
        @Bindable var model = model
        Button { model.copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
        Button { model.copyText() } label: { Label("Copy text", systemImage: "text.viewfinder") }
        Button { model.save() } label: { Label("Save…", systemImage: "square.and.arrow.down") }
        Menu { ShareChoices(entry: nil) } label: { Label("Share", systemImage: "square.and.arrow.up") }
        Divider()
        Button { model.editing.tab = .crop } label: { Label("Crop", systemImage: "crop") }
        Button { model.hidePrivateDetails() } label: { Label("Hide private details", systemImage: "eye.slash") }
        Divider()
        Picker(selection: $model.look.style) {
            ForEach(BackdropStyle.choices.filter { $0 != .picture || model.look.picture != nil }) { Text($0.rawValue).tag($0) }
        } label: {
            Label("Backdrop style", systemImage: "water.waves")
        }
        Picker(selection: $model.look.palette) {
            ForEach(Palette.all + (model.look.palette.isOwn ? [model.look.palette] : [])) { Text($0.id).tag($0) }
        } label: {
            Label("Backdrop colour", systemImage: "circle.lefthalf.filled")
        }
        Button { model.look.shuffle() } label: { Label("Shuffle backdrop", systemImage: "shuffle") }
        Divider()
        Picker(selection: $model.look.ratio) {
            ForEach(Ratio.allCases) { Text($0.rawValue).tag($0) }
        } label: {
            Label("Shape", systemImage: "aspectratio")
        }
        Toggle(isOn: $model.look.balance) { Label("Auto-balance", systemImage: "wand.and.stars") }
        Divider()
        Button { model.capture() } label: { Label("New capture", systemImage: "camera.viewfinder") }
    }
}

/// Moves the zoomed picture with the pointer, under an open hand that closes while it holds it.
private struct PictureMover: NSViewRepresentable {
    func makeNSView(context: Context) -> Mover { Mover() }
    func updateNSView(_ view: Mover, context: Context) {}

    final class Mover: NSView {
        private var held: CGPoint?

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: held == nil ? .openHand : .closedHand) }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if event.clickCount == 2 {
                AppModel.shared.changeZoom { $0.toggle(at: point) }
            } else {
                hold(point)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let held else { return }
            let point = convert(event.locationInWindow, from: nil)
            AppModel.shared.zoom.pan(by: CGSize(width: point.x - held.x, height: point.y - held.y))
            self.held = point
        }

        override func mouseUp(with event: NSEvent) { hold(nil) }

        private func hold(_ point: CGPoint?) {
            held = point
            (point == nil ? NSCursor.openHand : .closedHand).set()
            window?.invalidateCursorRects(for: self)
        }
    }
}

/// The magnifier in the corner. Zoomed in, it opens into minus, how close it is, and plus.
private struct ZoomControl: View {
    let zoom: CanvasZoom
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 0) {
            if zoom.isZoomed {
                part("Zoom out", tip: "Zoom out (⌘−)") { $0.stepOut() } label: {
                    Image(systemName: "minus").frame(width: 28)
                }
                part("Fit to the window", tip: "Fit to the window (⌘0 or Esc)") { $0.fitWindow() } label: {
                    Text("\(Int((zoom.share * 100).rounded()))%").monospacedDigit().frame(minWidth: 40)
                }
                .accessibilityValue("\(Int((zoom.share * 100).rounded())) percent")
            }
            part("Zoom in", tip: zoom.isZoomed ? "Zoom in (⌘+)" : "Zoom in (⌘+, pinch or double-click)") { $0.stepIn() } label: {
                Image(systemName: zoom.isZoomed ? "plus" : "plus.magnifyingglass").frame(width: zoom.isZoomed ? 28 : 26)
            }
            .disabled(zoom.isClosest)
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(height: 26)
        // Solid, so it can be read on top of any picture.
        .background(theme.tray.opacity(zoom.isZoomed ? 1 : 0), in: Capsule())
        .overlay {
            // It lies over the buttons, and without this took the clicks along their middle.
            Capsule().strokeBorder(.white.opacity(!zoom.isZoomed ? 0 : contrast == .increased ? 0.5 : 0.16))
                .allowsHitTesting(false)
        }
    }

    private func part(_ name: String, tip: String, change: @escaping (inout CanvasZoom) -> Void,
                      @ViewBuilder label: () -> some View) -> some View {
        Button { model.changeZoom(change) } label: {
            label().frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(Quiet())
        .chromeFocusRing(Capsule())
        .accessibilityLabel(name)
        .tip(tip)
    }

    private struct Quiet: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

        private struct Face: View {
            let configuration: ButtonStyleConfiguration
            @State private var hovered = false
            @Environment(\.isEnabled) private var isEnabled

            var body: some View {
                configuration.label
                    .foregroundStyle(.white.opacity(!isEnabled ? 0.3 : hovered ? 1 : 0.72))
                    .opacity(configuration.isPressed ? 0.72 : 1)
                    .onHover { hovered = $0 }
                    .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
            }
        }
    }
}

/// Listens for what SwiftUI has no gesture for on the Mac: a pinch that knows where the pointer
/// is, scrolling, a double-click that leaves dragging alone, and Escape before the Close button.
struct CanvasEvents: NSViewRepresentable {
    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) {}

    final class Listener: NSView {
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify, .scrollWheel, .leftMouseDown, .keyDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
            }
        }

        /// Whether the event was for the zoom, and so should go no further.
        private func takes(_ event: NSEvent) -> Bool {
            let model = AppModel.shared
            guard let window, event.window === window, window.attachedSheet == nil,
                  model.preview != nil, !Preferences.shared.isShowing else { return false }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

            if event.type == .keyDown {
                if model.editing.typing != nil {
                    if event.keyCode == 53, flags.isEmpty { model.finishTyping(); return true }
                    // The Edit menu acts on the picture, so this one is seen to here.
                    if event.charactersIgnoringModifiers == "a", flags == .command {
                        return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    }
                    return false
                }
                // Delete and Escape belong to a text field someone is typing in.
                if flags.isEmpty, window.firstResponder is NSTextView { return false }
                if event.keyCode == 53, flags.isEmpty, model.isCropping { model.editing.tab = .backdrop; return true }
                if model.editing.selected != nil, flags.isEmpty {
                    if event.keyCode == 53 { model.editing.selected = nil; return true }
                    if event.keyCode == 51 || event.keyCode == 117 { model.deleteSelectedMark(); return true }
                }
                if event.keyCode == 53, flags.isEmpty, model.zoom.isZoomed {
                    model.changeZoom { $0.fitWindow() }
                    return true
                }
                // The plus is on the = key; nobody holds Shift for it.
                if event.charactersIgnoringModifiers == "=", flags == .command {
                    model.changeZoom { $0.stepIn() }
                    return true
                }
                return false
            }

            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point), !model.isCropping else { return false }
            switch event.type {
            case .leftMouseDown where model.editing.tab == .markUp: return false
            case .magnify:
                model.zoom.zoom(to: model.zoom.scale * (1 + event.magnification), at: point)
                return true
            case .smartMagnify:
                model.changeZoom { $0.toggle(at: point) }
                return true
            case .leftMouseDown:
                // Zoomed in, `PictureMover` has the clicks. On the picture only, so that quick
                // clicks on the magnifier beside it don't count.
                guard event.clickCount == 2, flags.isEmpty, !model.zoom.isZoomed, onPicture(point) else { return false }
                model.changeZoom { $0.toggle(at: point) }
                return true
            case .scrollWheel:
                // A wheel counts in lines, a trackpad in points.
                let unit = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
                if flags == .command {
                    guard event.momentumPhase.isEmpty else { return true }
                    model.zoom.zoom(to: model.zoom.scale * exp(event.scrollingDeltaY * unit * 0.01), at: point)
                    return true
                }
                guard model.zoom.isZoomed else { return false }
                model.zoom.pan(by: CGSize(width: event.scrollingDeltaX * unit, height: event.scrollingDeltaY * unit))
                return true
            default:
                return false
            }
        }

        private func onPicture(_ point: CGPoint) -> Bool {
            let zoom = AppModel.shared.zoom, size = zoom.shown, centre = zoom.centre
            return abs(point.x - centre.x) <= size.width / 2 && abs(point.y - centre.y) <= size.height / 2
        }
    }
}

extension AppModel {
    /// A change of zoom made in one go, by a key, a button or a double-click, is eased.
    func changeZoom(_ change: (inout CanvasZoom) -> Void) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(still ? nil : .snappy(duration: 0.24)) { change(&zoom) }
    }
}
