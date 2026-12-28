import SwiftUI

/// Lies over the picture on the Mark up tab: takes the pointer, shows the handles of the selected
/// mark, and holds the text field while words are typed.
struct MarkLayer: View {
    let zoom: CanvasZoom
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        if let shot = model.shot, let place = model.placement, place.canvas.width > 0 {
            let map = PictureMap(zoom: zoom, origin: place.origin, canvas: place.canvas)
            ZStack(alignment: .topLeading) {
                PointerPad { event in
                    switch event {
                    case .down(let point, let clicks):
                        model.press(map.picture(point), reach: map.reach, twice: clicks == 2)
                    case .drag(let point, let straight):
                        model.editing.drag(to: map.picture(point), straight: straight)
                    case .up:
                        model.release(reach: map.reach)
                    }
                } cursor: { point in
                    let point = map.picture(point)
                    if let mark = model.editing.selectedMark,
                       mark.handles.contains(where: { hypot($0.x - point.x, $0.y - point.y) <= map.reach * 1.6 }) { return .pointingHand }
                    if model.editing.hit(point, in: shot.size, reach: map.reach) != nil { return .openHand }
                    return model.editing.tool == .text ? .iBeam : .crosshair
                }
                if let mark = model.editing.selectedMark {
                    if model.editing.typing == mark.id {
                        WordsField(mark: mark, map: map, picture: shot.size).id(mark.id)
                    } else {
                        handles(mark, map, shot.size)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Marks on the picture")
            .accessibilityValue("\(model.editing.marks.count)")
        }
    }

    @ViewBuilder
    private func handles(_ mark: Mark, _ map: PictureMap, _ picture: CGSize) -> some View {
        Group {
            if mark.kind == .text || mark.kind.isArea {
                let area = map.screen(mark.kind == .text ? mark.plate(in: picture) : mark.rect)
                    .insetBy(dx: mark.kind == .text ? -4 : 0, dy: mark.kind == .text ? -4 : 0)
                RoundedRectangle(cornerRadius: mark.kind == .text ? 7 : 2, style: .continuous)
                    .strokeBorder(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .frame(width: area.width, height: area.height)
                    .position(x: area.midX, y: area.midY)
            }
            ForEach(Array(mark.handles.enumerated()), id: \.offset) { _, handle in
                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(theme.accent, lineWidth: 2))
                    .shadow(color: .black.opacity(0.5), radius: 1.5, y: 0.5)
                    .frame(width: 11, height: 11)
                    .position(map.screen(handle))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Turns points on screen into the original screenshot's pixels and back.
struct PictureMap {
    let zoom: CanvasZoom
    let origin: CGPoint
    let canvas: CGSize

    private var scale: CGFloat { zoom.shown.width / canvas.width }
    private var corner: CGPoint {
        CGPoint(x: zoom.centre.x - zoom.shown.width / 2, y: zoom.centre.y - zoom.shown.height / 2)
    }

    /// Seven points on screen, whatever the zoom.
    var reach: CGFloat { 7 / max(scale, 0.001) }
    func length(_ pixels: CGFloat) -> CGFloat { pixels * scale }

    func picture(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - corner.x) / scale - origin.x, y: (point.y - corner.y) / scale - origin.y)
    }

    func screen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x + origin.x) * scale + corner.x, y: (point.y + origin.y) * scale + corner.y)
    }

    func screen(_ rect: CGRect) -> CGRect {
        CGRect(origin: screen(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }
}

/// The words being typed, looking just as they will on the picture.
private struct WordsField: View {
    let mark: Mark
    let map: PictureMap
    let picture: CGSize
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        let unit = Mark.unit(for: picture), font = mark.fontSize(unit)
        // While there is nothing yet, the plate fits the invitation.
        var sized = mark
        let _ = sized.text = mark.text.isEmpty ? "Type here" : mark.text
        let plate = map.screen(sized.plate(in: picture))
        let pad = CGSize(width: map.length(Mark.platePadding.width * font), height: map.length(Mark.platePadding.height * font))

        TextField("", text: Binding { mark.text } set: { text in model.editing.change(mark.id) { $0.text = text } },
                  axis: .vertical)
            .textFieldStyle(.plain)
            .font(Font(Mark.font(map.length(font)) as CTFont))
            .foregroundStyle(Color(cgColor: mark.colour.words.cgColor))
            .tint(Color(cgColor: mark.colour.words.cgColor))
            .overlay(alignment: .topLeading) {
                if mark.text.isEmpty {
                    Text("Type here")
                        .font(Font(Mark.font(map.length(font)) as CTFont))
                        .foregroundStyle(Color(cgColor: mark.colour.words.cgColor).opacity(0.55))
                        .fixedSize().allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .focused($focused)
            .onSubmit { model.finishTyping() }
            // As wide as the words may get, so they wrap where they will on the picture. The plate
            // behind them is only as wide as they are. (A little spare, for the cursor.)
            .frame(width: map.length(mark.widest(in: picture, unit)) + 6, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, pad.width)
            .padding(.top, pad.height)
            .background(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: map.length(font * 0.38))
                    .fill(Color(cgColor: mark.colour.cgColor))
                    .overlay {
                        RoundedRectangle(cornerRadius: map.length(font * 0.38) + 4)
                            .strokeBorder(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).padding(-4)
                            .shadow(color: .black.opacity(0.6), radius: 1)
                    }
                    // Letters are set a little wider at the size on screen than at the picture's own.
                    .frame(width: plate.width + 0.06 * (plate.width - 2 * pad.width) + 2, height: plate.height)
            }
            .offset(x: plate.minX, y: plate.minY)
            .onAppear { focused = true }
            .onChange(of: focused) { was, now in
                if was, !now, model.editing.typing == mark.id { model.finishTyping() }
            }
            .accessibilityLabel("Words on the picture")
    }
}

/// Takes the mouse where SwiftUI's gestures fall short: the window must not move with the drag,
/// Shift counts, and the pointer changes with what is under it.
struct PointerPad: NSViewRepresentable {
    enum Event { case down(CGPoint, clicks: Int), drag(CGPoint, straight: Bool), up }
    let event: (Event) -> Void
    let cursor: (CGPoint) -> NSCursor

    init(event: @escaping (Event) -> Void, cursor: @escaping (CGPoint) -> NSCursor) {
        self.event = event
        self.cursor = cursor
    }

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) {
        pad.event = event
        pad.cursor = cursor
    }

    final class Pad: NSView {
        var event: (Event) -> Void = { _ in }
        var cursor: (CGPoint) -> NSCursor = { _ in .arrow }

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        private func spot(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func cursorUpdate(with event: NSEvent) { cursor(spot(event)).set() }
        override func mouseMoved(with event: NSEvent) {
            // Something may lie on top, such as the words being typed.
            guard window?.contentView?.hitTest(window?.contentView?.superview?.convert(event.locationInWindow, from: nil) ?? .zero) === self else { return }
            cursor(spot(event)).set()
        }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(nil)
            self.event(.down(spot(event), clicks: event.clickCount))
        }
        override func mouseDragged(with event: NSEvent) { self.event(.drag(spot(event), straight: event.modifierFlags.contains(.shift))) }
        override func mouseUp(with event: NSEvent) {
            self.event(.up)
            cursor(spot(event)).set()
        }
    }
}

// MARK: Crop

/// The Crop tab's view of the picture: everything the screenshot was cut from, dimmed outside the
/// part that is kept. Pulling an edge outwards brings in more of the screen.
struct CropCanvas: View {
    let measured: (CGSize) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: CGImage?
    @State private var grip: CropGrip?
    /// Where a drag began, and the frame then.
    @State private var start: (point: CGPoint, area: CGRect)?

    var body: some View {
        GeometryReader { geometry in
            if let shot = model.shot, let kept = model.cropArea {
                let around = shot.croppable.image
                let whole = CGRect(x: 0, y: 0, width: around.width, height: around.height)
                let k = scale(whole.size, geometry.size, dpi: shot.dpi)
                let frame = CGRect(x: (geometry.size.width - whole.width * k) / 2,
                                   y: CanvasZoom.top + (geometry.size.height - CanvasZoom.top - CanvasZoom.bottom - whole.height * k) / 2,
                                   width: whole.width * k, height: whole.height * k)
                let area = CGRect(x: frame.minX + kept.minX * k, y: frame.minY + kept.minY * k, width: kept.width * k, height: kept.height * k)
                    .intersection(frame)

                ZStack(alignment: .topLeading) {
                    CanvasEvents()          // for Escape
                    if let picture {
                        Image(decorative: picture, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: frame.width, height: frame.height)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .offset(x: frame.minX, y: frame.minY)
                    }
                    Path { path in
                        path.addRect(frame)
                        path.addRect(area)
                    }
                    .fill(.black.opacity(start == nil ? 0.62 : 0.5), style: FillStyle(eoFill: true))
                    CropFrame(gripped: start != nil)
                        .frame(width: area.width, height: area.height)
                        .offset(x: area.minX, y: area.minY)
                    PointerPad { event in
                        pointer(event, whole: whole) { CGPoint(x: ($0.x - frame.minX) / k, y: ($0.y - frame.minY) / k) } reach: { 10 / k }
                    } cursor: { point in
                        cursor(CropGrip.at(point, of: area, reach: 10))
                    }
                }
                .task(id: ObjectIdentifier(around)) { picture = Pixels.downscaled(around, maxSide: 2600) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Crop")
                .accessibilityValue("\(Int(kept.width)) by \(Int(kept.height)) pixels")
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size, initial: true) { _, size in measured(size) }
            }
        }
    }

    private func scale(_ whole: CGSize, _ room: CGSize, dpi: Double) -> CGFloat {
        max(min((room.width - 2 * CanvasZoom.side) / whole.width,
                (room.height - CanvasZoom.top - CanvasZoom.bottom) / whole.height, 1 / max(dpi / 72, 1)), 0.001)
    }

    private func pointer(_ event: PointerPad.Event, whole: CGRect, at pixel: (CGPoint) -> CGPoint, reach: () -> CGFloat) {
        switch event {
        case .down(let point, _):
            guard let area = model.cropArea?.intersection(whole) else { return }
            let point = pixel(point)
            if let held = CropGrip.at(point, of: area, reach: reach()) {
                grip = held
                start = (point, area)
            } else {
                // Out in the open a new frame is drawn, as when the screenshot was taken.
                let corner = CGPoint(x: min(max(point.x, 0), whole.maxX - Shot.leastSide), y: min(max(point.y, 0), whole.maxY - Shot.leastSide))
                grip = nil
                start = (corner, area)
            }
        case .drag(let point, _):
            guard let start else { return }
            let point = pixel(point)
            let move = CGSize(width: point.x - start.point.x, height: point.y - start.point.y)
            if let grip {
                model.editing.crop = grip.pull(start.area, by: move, within: whole)
            } else if abs(move.width) > reach() || abs(move.height) > reach() {
                let end = CGPoint(x: min(max(point.x, 0), whole.maxX), y: min(max(point.y, 0), whole.maxY))
                model.editing.crop = CGRect(x: min(start.point.x, end.x), y: min(start.point.y, end.y),
                                            width: max(abs(end.x - start.point.x), Shot.leastSide), height: max(abs(end.y - start.point.y), Shot.leastSide))
            }
        case .up:
            start = nil
            if let area = model.editing.crop { model.crop(to: area) }
        }
    }

    private func cursor(_ grip: CropGrip?) -> NSCursor {
        guard let grip else { return .crosshair }
        if grip.inside { return .openHand }
        if grip.isCorner { return .crosshair }
        return grip.left || grip.right ? .resizeLeftRight : .resizeUpDown
    }
}

/// The frame round the kept part: a thin line, thirds while it moves, and heavier corners and
/// middles to take hold of.
private struct CropFrame: View {
    let gripped: Bool

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            ZStack {
                Rectangle().strokeBorder(.white.opacity(0.9), lineWidth: 1)
                Path { path in
                    for third in [1.0 / 3, 2.0 / 3] {
                        path.move(to: CGPoint(x: w * third, y: 0)); path.addLine(to: CGPoint(x: w * third, y: h))
                        path.move(to: CGPoint(x: 0, y: h * third)); path.addLine(to: CGPoint(x: w, y: h * third))
                    }
                }
                .stroke(.white.opacity(gripped ? 0.4 : 0), lineWidth: 1)
                Path { path in
                    let arm = min(18, w / 4, h / 4)
                    for (x, y, dx, dy) in [(0, 0, 1, 1), (w, 0, -1, 1), (w, h, -1, -1), (0, h, 1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                        path.move(to: CGPoint(x: x + dx * arm, y: y))
                        path.addLine(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x, y: y + dy * arm))
                    }
                    if w > 90 {
                        for y in [0, h] { path.move(to: CGPoint(x: w / 2 - 11, y: y)); path.addLine(to: CGPoint(x: w / 2 + 11, y: y)) }
                    }
                    if h > 90 {
                        for x in [0, w] { path.move(to: CGPoint(x: x, y: h / 2 - 11)); path.addLine(to: CGPoint(x: x, y: h / 2 + 11)) }
                    }
                }
                .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.5), radius: 2)
            }
            .animation(.easeOut(duration: 0.15), value: gripped)
        }
        .allowsHitTesting(false)
    }
}
