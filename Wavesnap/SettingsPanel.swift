import SwiftUI

/// The strip under the picture: a row of text tabs, and the controls for the open tab.
struct SettingsPanel: View {
    @Environment(\.theme) private var theme
    @Environment(AppModel.self) private var model

    /// Every tab gets the same height, so the picture doesn't move when the tab changes.
    /// With the tab row (40) and the line under it (1) and the gap under the controls the strip is 161 points tall.
    static let contentHeight: CGFloat = 108
    static let bottomGap: CGFloat = 12
    /// Space left and right of the controls. At the narrowest window (720) that leaves 672.
    static let inset: CGFloat = 24

    var body: some View {
        @Bindable var model = model
        let tab = model.editing.tab

        VStack(alignment: .leading, spacing: 0) {
            TabStrip(selection: $model.editing.tab)
                .padding(.horizontal, Self.inset - TabStrip.labelInset)
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)

            // Only what changes the picture is here. Capture's switches are in Settings and the
            // recent screenshots are on the waiting window (Ben, 22 Dec 2026: "these don't need
            // to be in editor").
            Group {
                switch tab {
                case .backdrop: BackdropControls()
                case .frame: FrameControls()
                case .shape: ShapeControls()
                case .crop: CropControls()
                case .markUp: MarkUpControls()
                case .looks: MyLooksControls()
                }
            }
            .padding(.horizontal, Self.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.contentHeight)
            // Keeps the last line of controls clear of the window's edge and rounded corners.
            .padding(.bottom, Self.bottomGap)
            .transition(.opacity)
            .id(tab)
        }
        .background(theme.tray)
    }
}

/// Text tabs with a soft highlight that slides to whichever tab the pointer is over, and an
/// underline that slides to the open one.
private struct TabStrip: View {
    @Environment(\.theme) private var theme
    @Binding var selection: EditorTab
    @State private var hovered: EditorTab?
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let labelInset: CGFloat = 12

    var body: some View {
        HStack(spacing: 2) {
            ForEach(EditorTab.allCases) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { selection = tab }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selection == tab || hovered == tab ? .primary : .secondary)
                        .fixedSize()
                        .padding(.horizontal, Self.labelInset)
                        .padding(.vertical, 6)
                        .background {
                            if hovered == tab {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(.white.opacity(0.09))
                                    .matchedGeometryEffect(id: "hover", in: namespace)
                            }
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) {
                            if selection == tab {
                                Capsule()
                                    .fill(theme.accent)
                                    .frame(height: 2)
                                    .padding(.horizontal, Self.labelInset)
                                    .matchedGeometryEffect(id: "underline", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .chromeFocusRing(RoundedRectangle(cornerRadius: 8, style: .continuous), dx: -1, dy: -5)
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                        if inside { hovered = tab } else if hovered == tab { hovered = nil }
                    }
                }
                .accessibilityLabel(tab.rawValue)
                .accessibilityHint("Shows the \(tab.rawValue.lowercased()) settings")
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
    }
}

// MARK: Backdrop

private struct BackdropControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                RowLabel("Style")
                    .padding(.bottom, 17)       // level with the thumbnails, not with their names
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 2) {
                            ForEach(BackdropStyle.choices) { style in
                                StyleTile(style: style, palette: model.look.palette, picture: model.look.picture,
                                          selected: style == model.look.style) {
                                    if style == .picture, model.look.picture == nil || model.look.style == .picture {
                                        model.chooseBackdropPicture()
                                        return
                                    }
                                    // As with the colours: picking the one that's showing re-rolls it.
                                    if model.look.style == style {
                                        model.look.shuffleWaves()
                                    } else {
                                        model.look.style = style
                                    }
                                }
                                .id(style)
                            }
                        }
                        .padding(3)             // room for the keyboard focus ring
                    }
                    .scrollIndicators(.never)
                    .padding(.leading, -3)
                    .onAppear { proxy.scrollTo(model.look.style) }
                    .onChange(of: model.look.style) { _, style in proxy.scrollTo(style) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Backdrop style")

                PanelDivider()
                    .padding(.bottom, 17)
                if model.look.style == .picture {
                    AmountSlider(name: "Blur", value: $model.look.blur, standard: 0)
                        .frame(width: 112)
                        .padding(.bottom, 14)
                        .tip("How blurred the picture behind the screenshot is. Double-click for none.")
                } else {
                    AmountSlider(name: "Size", value: $model.look.size, standard: Look.standardSize,
                                 reading: { _ in Self.times(model.look.zoom) },
                                 spoken: { _ in Self.times(model.look.zoom, spoken: true) })
                        .frame(width: 112)
                        .padding(.bottom, 14)
                        .disabled(!model.look.style.hasPattern)
                        .opacity(model.look.style.hasPattern ? 1 : 0.35)
                        .tip("How big the backdrop's pattern is drawn. Larger is calmer, and suits small screenshots. Double-click to reset.")
                }
            }

            if model.look.style == .picture {
                HStack(spacing: 12) {
                    RowLabel("Picture")
                    Button { model.chooseBackdropPicture() } label: { Label("Choose another…", systemImage: "photo") }
                        .buttonStyle(ChipButtonStyle())
                        .chromeFocusRing(ChipButtonStyle.outline)
                        .tip("Use a different picture as the backdrop")
                }
                .frame(height: 32)
            } else {
            HStack(spacing: 12) {
                RowLabel("Colour")
                HStack(spacing: 2) {
                    ForEach(Palette.all) { palette in
                        Swatch(palette: palette, style: model.look.style,
                               selected: palette == model.look.palette) {
                            // Picking the colour that's already showing gives it a new pattern.
                            if model.look.palette == palette {
                                model.look.shuffleWaves()
                            } else {
                                model.look.palette = palette
                            }
                        }
                    }
                    OwnSwatch()
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Backdrop colour")

                PanelDivider(height: 24)

                Button { model.look.shuffle() } label: {
                    Label("Shuffle", systemImage: "shuffle")
                }
                .buttonStyle(ChipButtonStyle())
                .chromeFocusRing(ChipButtonStyle.outline)
                .tip("A different colour and pattern in the same style (⌘R)")
                .accessibilityLabel("Shuffle backdrop")

                Toggle("Shuffle every time", isOn: $model.shufflesEachShot)
                    .toggleStyle(CheckToggleStyle())
                    .tip("Each new screenshot gets a different colour and pattern. A colour you picked yourself and your saved looks stay as they are.")
            }
            }
        }
    }
}

private extension BackdropControls {
    /// "1×", "2.4×", "0.5×"; spoken as "2.4 times".
    static func times(_ zoom: Double, spoken: Bool = false) -> String {
        let tenths = (zoom * 10).rounded() / 10
        let number = tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)
        return spoken ? "\(number) times" : "\(number)×"
    }
}

/// Small stills of the real backdrop, drawn by the same renderer as the picture. Each one is
/// made the first time it is asked for and kept, so drawing the strip never renders anything twice.
@MainActor
private enum BackdropThumbnails {
    private struct Key: Hashable {
        let style: BackdropStyle
        let palette: Palette
        let picture: String?
        let width: Int
        let height: Int
    }

    private static var cache: [Key: CGImage] = [:]

    static func image(style: BackdropStyle, palette: Palette, picture: String? = nil, width: Int, height: Int) -> CGImage? {
        guard style != .plain else { return nil }       // its colour is all there is to show
        let key = Key(style: style, palette: palette, picture: picture, width: width, height: height)
        if let cached = cache[key] { return cached }
        if style == .picture {
            let small = KeptPictures.shared.image(picture).map { Pixels.downscaled($0, maxSide: CGFloat(width) * 2) }
            cache[key] = small
            return small
        }
        // Dragging round the colour picker goes through a great many colours.
        if cache.count > 400 { cache = [:] }
        guard let renderer = WaveRenderer.shared else { return nil }
        var look = Look()
        look.style = style
        look.palette = palette
        look.phase = 1.2
        look.angle = 3.9
        var uniforms = look.uniforms(width: width, height: height, grainCell: 1)
        // Tighter rings so a band or two of the waves fits in a colour dot.
        if style == .waves, max(width, height) <= 64 { uniforms.a.w = 0.32 }
        uniforms.b.w = 0        // no grain at this size
        let image = renderer.image(width: width, height: height, uniforms: uniforms)
        cache[key] = image
        return image
    }
}

/// One backdrop style: a thumbnail in the current colour, with its name underneath.
private struct StyleTile: View {
    @Environment(\.theme) private var theme
    let style: BackdropStyle
    let palette: Palette
    let picture: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if let thumbnail = BackdropThumbnails.image(style: style, palette: palette, picture: style == .picture ? picture : nil,
                                                                width: 108, height: 56) {
                        Image(decorative: thumbnail, scale: 2)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else if style == .picture {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 13, weight: .medium))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.white.opacity(0.08))
                    } else {
                        palette.glowColor
                    }
                }
                .frame(width: 45, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                }
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.35 : 0), lineWidth: 1.5)
                }
                Text(style.rawValue)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected || hovered ? .primary : .secondary)
                    .fixedSize()
            }
            .frame(width: 51)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .chromeFocusRing(RoundedRectangle(cornerRadius: 9, style: .continuous), dx: 2, dy: 2)
        .tip(style == .picture ? (selected ? "Click again to choose another picture" : "Your own picture as the backdrop")
             : style == .plain ? "One flat colour" : selected ? "\(style.rawValue): click again for a new pattern" : "\(style.rawValue) backdrop")
        .accessibilityLabel("\(style.rawValue) style")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One backdrop colour: a dot showing the current style in that colour.
private struct Swatch: View {
    @Environment(\.theme) private var theme
    let palette: Palette
    let style: BackdropStyle
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if let thumbnail = BackdropThumbnails.image(style: style, palette: palette,
                                                            width: 52, height: 52) {
                    Image(decorative: thumbnail, scale: 2)
                        .resizable()
                } else {
                    palette.glowColor
                }
            }
            .frame(width: 26, height: 26)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .padding(3)
            .overlay {
                Circle().strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.35 : 0), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .chromeFocusRing(Circle(), dx: 3, dy: 3)
        .tip(selected ? "\(palette.id): click again for a new pattern" : palette.id)
        .accessibilityLabel("\(palette.id) colour")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Frame

private struct FrameControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 20) {
            AmountSlider(name: "Padding", value: $model.look.padding, typed: AmountSlider.Typing(pixels: model.pixelsAtFullPadding))
                .tip("How much backdrop shows around the screenshot. Click the number to type one, such as 40 or 60px.")
            AmountSlider(name: "Corners", value: $model.look.corner, typed: AmountSlider.Typing(pixels: model.pixelsAtFullCorner))
                .tip("How rounded the screenshot's corners are. Click the number to type one, such as 20 or 12px.")
            AmountSlider(name: "Shadow", value: $model.look.shadow, typed: AmountSlider.Typing())
                .tip("How strong the shadow under the screenshot is. Click the number to type one.")
            PanelDivider()
            Toggle("Auto-balance", isOn: $model.look.balance)
                .toggleStyle(CheckToggleStyle(detail: "Evens out the margins on plain backgrounds"))
                .frame(width: 176, alignment: .leading)
                .tip("On flat backgrounds, like a passage of text: evens out the margins and fades edges that cut through the content")
        }
            WatermarkRow()
        }
    }
}

/// Words or a logo in the margin of the finished picture.
private struct WatermarkRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let mark = model.look.watermark

        HStack(spacing: 10) {
            Toggle("Watermark", isOn: $model.look.watermark.isOn)
                .toggleStyle(CheckToggleStyle())
                .tip("Puts your name or logo in the margin of every picture")
            Group {
                TextField("Your name or @handle", text: $model.look.watermark.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 9)
                    .frame(width: 176, height: 28)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityLabel("Watermark words")
                Button { model.chooseLogo() } label: { Label(mark.logo == nil ? "Add logo…" : "Change logo…", systemImage: "photo") }
                    .buttonStyle(ChipButtonStyle())
                    .chromeFocusRing(ChipButtonStyle.outline)
                    .tip("A picture beside the words, or instead of them")
                if mark.logo != nil {
                    Button { model.look.watermark.logo = nil; model.prunePictures() } label: { Label("Remove logo", systemImage: "xmark") }
                        .buttonStyle(ChipButtonStyle())
                        .labelStyle(.iconOnly)
                        .chromeFocusRing(ChipButtonStyle.outline)
                        .tip("Take the logo off")
                }
                Picker("Place", selection: $model.look.watermark.place) {
                    ForEach(Watermark.Place.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .tip("Where the watermark goes")
            }
            .disabled(!mark.isOn)
            .opacity(mark.isOn ? 1 : 0.4)
        }
    }
}

/// A named amount from 0 to 100%: the name and the value on one line, the slider under them.
/// `reading` and `spoken` replace the percentage for an amount that means something else, and
/// with `standard` set a double-click goes back to that amount.
struct AmountSlider: View {
    @Environment(\.theme) private var theme
    let name: String
    @Binding var value: Double
    var standard: Double?
    var reading: ((Double) -> String)?
    var spoken: ((Double) -> String)?
    /// With this the number can be clicked and typed.
    var typed: Typing?
    @FocusState private var focused: Bool
    @FocusState private var entering: Bool
    @State private var entry: String?

    struct Typing {
        /// How many pixels 100% comes to on this screenshot, for amounts typed in pixels.
        var pixels: Double?

        /// "35", "35%" or, where there are pixels to speak of, "40px". Nil if it isn't an amount.
        func amount(_ text: String) -> Double? {
            var text = text.lowercased().filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
            var whole = 100.0
            if text.hasSuffix("px") {
                guard let pixels, pixels > 0 else { return nil }
                text.removeLast(2)
                whole = pixels
            } else if text.hasSuffix("%") { text.removeLast() }
            guard let number = Double(text), number.isFinite else { return nil }
            return min(max(number / whole, 0), 1)
        }
    }

    private static let knob: CGFloat = 16

    private var percent: Int { Int((value * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Spacer(minLength: 0)
                if typed != nil, entry != nil {
                    TextField("", text: Binding { entry ?? "" } set: { entry = $0 })
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 48)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4).inset(by: -2))
                        .focused($entering)
                        .onAppear { entering = true }
                        .onSubmit(enter)
                        .onExitCommand { entry = nil }
                        .onChange(of: entering) { was, now in if was, !now { enter() } }
                } else {
                    Text(reading?(value) ?? "\(percent)%")
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .fixedSize()
                        .contentShape(Rectangle().inset(by: -4))
                        .onTapGesture { if typed != nil { entry = "\(percent)" } }
                }
            }
            .font(.system(size: 12))
            .accessibilityHidden(true)

            GeometryReader { geometry in
                let travel = max(geometry.size.width - Self.knob, 1)
                let offset = travel * min(max(value, 0), 1)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.18))
                        .frame(height: 4)
                    Capsule()
                        .fill(theme.accent)
                        .frame(width: offset + Self.knob / 2, height: 4)
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5)
                        .overlay {
                            if focused {
                                Circle()
                                    .stroke(.white, lineWidth: 2)
                                    .padding(-4)
                            }
                        }
                        .frame(width: Self.knob, height: Self.knob)
                        .offset(x: offset)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    set((drag.location.x - Self.knob / 2) / travel)
                })
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    if let standard { value = standard }
                })
            }
            .frame(height: 24)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .left, .down: set(value - 0.05)
                case .right, .up: set(value + 0.05)
                default: break
                }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(spoken?(value) ?? "\(percent) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(value + 0.05)
                case .decrement: set(value - 0.05)
                @unknown default: break
                }
            }
        }
        .frame(minWidth: 110, maxWidth: 200)
    }

    private func enter() {
        guard let text = entry else { return }
        entry = nil
        // Typed exactly, so not rounded to whole percents.
        if let amount = typed?.amount(text), amount != value { value = amount }
    }

    /// Whole percents only, so a tiny movement of the pointer doesn't redraw the picture.
    private func set(_ amount: Double) {
        let snapped = (min(max(amount, 0), 1) * 100).rounded() / 100
        if snapped != value { value = snapped }
    }
}

// MARK: Crop

private struct CropControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let around = model.shot?.croppable, let area = model.cropArea {
            let everything = Int(area.width) >= around.image.width && Int(area.height) >= around.image.height
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Drag the edges to crop")
                        .font(.system(size: 13, weight: .medium))
                    Text(around.place.isScreen
                         ? "Pull them outwards to bring back more of your screen."
                         : "The edges of this picture are as far as it goes.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(verbatim: "\(Int(area.width)) × \(Int(area.height))")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .tip("The size of the screenshot in pixels")
                    .accessibilityLabel("Size: \(Int(area.width)) by \(Int(area.height)) pixels")
                HStack(spacing: 8) {
                    Button { model.cropToEverything() } label: {
                        Label(around.place.isScreen ? "Whole screen" : "Whole picture", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(ChipButtonStyle())
                    .chromeFocusRing(ChipButtonStyle.outline)
                    .disabled(everything)
                    .tip("Takes the crop off")
                    Button { model.editing.tab = .backdrop } label: { Label("Done", systemImage: "checkmark") }
                        .buttonStyle(ChipButtonStyle())
                        .chromeFocusRing(ChipButtonStyle.outline)
                        .tip("Back to the finished picture (Esc)")
                }
            }
        }
    }
}

// MARK: Mark up

private struct MarkUpControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let editing = model.editing

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 11) {
                HStack(spacing: 2) {
                    ForEach(Mark.Kind.allCases) { kind in
                        ToolTile(kind: kind, selected: kind == editing.tool) { model.pick(kind) }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Tools")

                PanelDivider()

                HStack(spacing: 1) {
                    ForEach(Mark.Colour.allCases) { colour in
                        ColourDot(colour: colour, selected: colour == editing.colour) { model.pick(colour) }
                    }
                }
                .disabled(editing.shownKind == .blur)
                .opacity(editing.shownKind == .blur ? 0.35 : 1)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Colour")

                PanelDivider()

                AmountSlider(name: editing.shownKind == .blur ? "Strength" : "Size",
                             value: Binding { editing.shownSize } set: { model.pick(size: $0) }, standard: Mark.standardSize)
                    .disabled(editing.shownKind == .cover)
                    .opacity(editing.shownKind == .cover ? 0.35 : 1)
                    .tip("How big the marks are drawn. Double-click to reset.")
            }

            HStack(spacing: 8) {
                chip("Hide private details", "eye.slash", "Finds and blurs email addresses, card numbers, IP addresses, passwords and keys. It all happens on this Mac.") {
                    model.hidePrivateDetails()
                }
                chip("Copy text", "text.viewfinder", "Copies the words in the screenshot (⇧⌘C)") { model.copyText() }
                Spacer(minLength: 0)
                chip("Undo", "arrow.uturn.backward", "Undo (⌘Z)") { model.undo() }
                    .disabled(model.undoName == nil)
                chip("Clear marks", "trash", "Takes everything off the picture. Delete takes off just the selected mark.") { model.clearMarks() }
                    .disabled(editing.marks.isEmpty)
            }
        }
    }

    private func chip(_ name: String, _ icon: String, _ tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(name, systemImage: icon) }
            .buttonStyle(ChipButtonStyle())
            .chromeFocusRing(ChipButtonStyle.outline)
            .tip(tip)
    }
}

private struct ToolTile: View {
    @Environment(\.theme) private var theme
    let kind: Mark.Kind
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .frame(height: 18)
                Text(kind.name)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .fixedSize()
            }
            .foregroundStyle(selected || hovered ? .primary : .secondary)
            .frame(width: 47, height: 46)
            .background(.white.opacity(selected ? 0.1 : hovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.accent.opacity(selected ? 1 : 0), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
        .chromeFocusRing(RoundedRectangle(cornerRadius: 10, style: .continuous), dx: 2, dy: 2)
        .tip(help)
        .accessibilityLabel(kind.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var icon: String {
        switch kind {
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .circle: "circle"
        case .text: "textformat"
        case .blur: "drop.halffull"
        case .cover: "rectangle.fill"
        }
    }

    private var help: String {
        switch kind {
        case .arrow: "Drag on the picture; the point ends up where you let go"
        case .box: "Drag a box around something"
        case .circle: "Drag a circle around something"
        case .text: "Click on the picture and type"
        case .blur: "Drag over something to blur it for good in the finished picture"
        case .cover: "Drag over something to cover it with a solid block"
        }
    }
}

private struct ColourDot: View {
    @Environment(\.theme) private var theme
    let colour: Mark.Colour
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(cgColor: colour.cgColor))
                .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1))
                .frame(width: 16, height: 16)
                .padding(4)
                .overlay { Circle().strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.35 : 0), lineWidth: 1.5) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .chromeFocusRing(Circle(), dx: 2, dy: 2)
        .tip(colour.name)
        .accessibilityLabel(colour.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Shape

private struct ShapeControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ratio = model.look.ratio

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    ForEach(Ratio.shapes) { option in
                        RatioTile(ratio: option, selected: option == ratio) { model.look.ratio = option }
                    }
                }
                PanelDivider()
                HStack(spacing: 6) {
                    ForEach(Ratio.social) { option in
                        RatioTile(ratio: option, selected: option == ratio) { model.look.ratio = option }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Shape of the finished picture")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ratio.title)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
                Text(ratio.explanation)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private extension Ratio {
    var title: String {
        switch self {
        case .auto: "Auto"
        case .wide: "Widescreen, 16:9"
        case .photo: "Photo, 3:2"
        case .classic: "Classic, 4:3"
        case .square: "Square, 1:1"
        case .instagram: "Instagram post, 1080 × 1350"
        case .story: "Instagram story, 1080 × 1920"
        case .linkedIn: "LinkedIn post, 1200 × 627"
        case .x: "X post, 1600 × 900"
        }
    }

    var explanation: String {
        switch self {
        case .auto: "The finished picture follows the screenshot's own shape."
        case .instagram, .story, .linkedIn, .x: "The finished picture is made in exactly that size."
        default: "The backdrop is extended to that shape, with the screenshot in the middle."
        }
    }

    var spokenName: String {
        switch self {
        case .auto: "Auto"
        case .wide: "16 to 9, widescreen"
        case .photo: "3 to 2, photo"
        case .classic: "4 to 3, classic"
        case .square: "1 to 1, square"
        case .instagram, .story, .linkedIn, .x: title.replacingOccurrences(of: "×", with: "by")
        }
    }
}

/// One shape: an outline with those proportions, and its name.
private struct RatioTile: View {
    @Environment(\.theme) private var theme
    let ratio: Ratio
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                outline
                Text(ratio.rawValue)
                    .font(.system(size: ratio.pixels == nil ? 12 : 11, weight: .medium))
                    .monospacedDigit()
                    .fixedSize()
            }
            .foregroundStyle(selected ? theme.onAccent : Color.white.opacity(hovered ? 1 : 0.8))
            .frame(width: ratio.pixels == nil ? 56 : 61, height: 54)
            .background(selected ? theme.accent : Color.white.opacity(hovered ? 0.14 : 0.07),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .chromeFocusRing(RoundedRectangle(cornerRadius: 12, style: .continuous), dx: 3, dy: 3)
        .tip(ratio.title)
        .accessibilityLabel(ratio.spokenName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Auto has no proportions of its own, so it gets a dashed outline.
    private var outline: some View {
        let box = CGSize(width: 26, height: 18)
        let aspect = ratio.value ?? 1.5
        let width = min(box.width, box.height * aspect)
        return RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: ratio == .auto ? [3, 2.5] : []))
            .frame(width: width, height: width / aspect)
            .frame(width: box.width, height: box.height)
    }
}

// MARK: Capture

// MARK: History

/// The recent screenshots on a sheet of glass, 10 points in from the window's sides and foot
/// with its corners rounded about the same centre as the window's (26 less 10). The waiting
/// window shows this when History is pressed.
struct HistoryCard: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HistoryControls()
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 102)
            .glassCard(tint: theme.tray, radius: 16)
            .padding([.horizontal, .bottom], 10)
    }
}

extension View {
    /// A sheet of glass over the backdrop, lightly dyed so words on it stay readable.
    func glassCard(tint: Color, radius: CGFloat) -> some View {
        modifier(GlassCard(tint: tint, radius: radius))
    }
}

/// The glass itself: solid when the Mac is set to Reduce Transparency or Increase Contrast.
private struct GlassCard: ViewModifier {
    let tint: Color
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content.background {
                ZStack {
                    shape.fill(tint)
                    shape.strokeBorder(.white.opacity(contrast == .increased ? 0.4 : 0.14))
                }
            }
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(tint.opacity(0.35)), in: shape)
        } else {
            content.background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint.opacity(0.5))
                    shape.strokeBorder(.white.opacity(0.1))
                }
            }
        }
    }
}

struct HistoryControls: View {
    @Environment(AppModel.self) private var model
    /// Small copies of the finished pictures, made once each time this tab is opened.
    @State private var thumbnails: [UUID: Thumbnail] = [:]
    /// Goes up when the picture in the editor changes, so its thumbnail is made again.
    @State private var generation = 0
    @State private var confirmsClear = false

    private struct Thumbnail {
        let generation: Int
        let image: CGImage
    }

    var body: some View {
        let entries = History.shared.entries

        Group {
            if entries.isEmpty {
                empty
            } else {
                strip(entries)
            }
        }
        .onChange(of: model.preview.map(ObjectIdentifier.init)) { generation += 1 }
        .confirmationDialog(History.clearTitle, isPresented: $confirmsClear) {
            Button("Clear All", role: .destructive) {
                History.shared.clear()
                thumbnails = [:]
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(History.clearDetail)
        }
    }

    private var empty: some View {
        HStack(spacing: 14) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("No screenshots yet")
                    .font(.system(size: 13, weight: .medium))
                Text("Your recent screenshots will appear here. Click one to edit it again, or right-click it to copy, share or delete it.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func strip(_ entries: [History.Entry]) -> some View {
        HStack(spacing: 16) {
            pictures(entries)
            HistoryCount(count: entries.count) { confirmsClear = true }
                .fixedSize()
        }
    }

    private func pictures(_ entries: [History.Entry]) -> some View {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(entries) { entry in
                        HistoryTile(entry: entry, image: thumbnails[entry.id]?.image) {
                            model.reopen(entry)
                        }
                        .contextMenu {
                            Button { model.copy(entry, inWindow: true) } label: { Label("Copy", systemImage: "doc.on.doc") }
                            Button { model.reopen(entry) } label: {
                                Label("Open in editor", systemImage: "slider.horizontal.3")
                            }
                            Menu { ShareChoices(entry: entry) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                            Divider()
                            Button(role: .destructive) { remove(entry) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .accessibilityAction(named: "Copy") { model.copy(entry, inWindow: true) }
                        .accessibilityAction(named: "Delete") { remove(entry) }
                        .task(id: generation) { await load(entry) }
                    }
                }
                .padding(3)                 // room for the keyboard focus ring
                // The last picture can be scrolled clear of the fade.
                .padding(.trailing, Self.fade)
            }
            .scrollIndicators(.never)
            .padding(.leading, -3)
            // Pictures that run on past the end fade out, where a line used to cut them off.
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fade)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Recent screenshots")

    }

    /// How far the end of the row of pictures takes to fade out.
    private static let fade: CGFloat = 28

    private func remove(_ entry: History.Entry) {
        model.delete(entry)
        thumbnails[entry.id] = nil
    }

    /// Makes the thumbnail for one entry, unless the one already here is current.
    @MainActor
    private func load(_ entry: History.Entry) async {
        if thumbnails[entry.id]?.generation == generation { return }
        // After a change in the editor, give the history a moment to take the new picture.
        if thumbnails[entry.id] != nil { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled,
              let image = History.shared.thumbnail(for: entry, side: 240) else { return }
        thumbnails[entry.id] = Thumbnail(generation: generation, image: image)
    }
}

/// One finished picture in the history: a thumbnail with the time it was taken underneath.
private struct HistoryTile: View {
    let entry: History.Entry
    let image: CGImage?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.white.opacity(0.06))
                    if let image {
                        Image(decorative: image, scale: 2)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 88, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(.white.opacity(hovered ? 0.6 : 0.16), lineWidth: hovered ? 1.5 : 1)
                }
                Text(Self.time(entry.date))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(hovered ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedShrinkStyle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.14), value: hovered)
        .chromeFocusRing(RoundedRectangle(cornerRadius: 9, style: .continuous), dx: 3, dy: 3)
        .tip("Click to edit, right-click to copy, share or delete (\(entry.width) × \(entry.height), \(entry.date.formatted(date: .abbreviated, time: .shortened)))")
        .accessibilityLabel("Screenshot from \(entry.date.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityHint("Opens it in the editor")
    }

    /// The time for today's screenshots, the day for older ones.
    static func time(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: Shared pieces

/// The name at the start of a row of controls.
private struct RowLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(width: 44, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// A short upright line between groups of controls.
private struct PanelDivider: View {
    var height: CGFloat = 36

    var body: some View {
        Divider()
            .frame(height: height)
    }
}

/// Gives a little under a press, for things pressed now and then, like a picture in the history.
/// The title bar's tabs only dim: they are used all day.
private struct PressedShrinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(configuration.isPressed ? 0.86 : 1)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
        }
    }
}

/// The end of the History strip: how many screenshots there are, and a quiet link that clears
/// them. Words only, no plate, so the pictures stay the loudest thing in the strip (Ben chose
/// this from five, 22 Dec 2026, after turning down a button and a round bin).
private struct HistoryCount: View {
    let count: Int
    let clear: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(count == 1 ? "1 screenshot" : "\(count) screenshots")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.9))
            Button(action: clear) {
                Text("Clear all")
                    .font(.system(size: 11, weight: .medium))
                    .underline(hovered)
                    // Red only under the pointer: it can't be undone, but it is rarely wanted.
                    .foregroundStyle(hovered ? Color(red: 1, green: 0.66, blue: 0.62) : Color.white.opacity(0.75))
                    // Taller and wider than its words, so it is easy to hit.
                    .frame(height: 28)
                    .padding(.leading, 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .chromeFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous), dx: 2, dy: -3)
            .onHover { hovered = $0 }
            .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
            .accessibilityLabel("Clear all recent screenshots")
            .tip("Remove every screenshot from this list")
        }
    }
}

/// A quiet grey button with an icon and a word, for things that act straight away.
private struct ChipButtonStyle: ButtonStyle {
    /// The shape of the keyboard focus ring around a chip (see `chromeFocusRing`).
    static let outline = RoundedRectangle(cornerRadius: 10, style: .continuous)

    func makeBody(configuration: Configuration) -> some View {
        Chip(configuration: configuration)
    }

    private struct Chip: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(.titleAndIcon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.white.opacity(configuration.isPressed ? 0.22 : hovered ? 0.15 : 0.09),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovered = $0 }
        }
    }
}

/// A tick box drawn in the chrome's own white and grey, with an optional line of explanation
/// under its name. The whole block is the click target.
private struct CheckToggleStyle: ToggleStyle {
    @Environment(\.theme) private var theme
    var detail: String?

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .top, spacing: 8) {
                box(on: configuration.isOn)
                VStack(alignment: .leading, spacing: 2) {
                    configuration.label
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize()
                        .frame(minHeight: 16)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .chromeFocusRing(RoundedRectangle(cornerRadius: 7, style: .continuous), dx: 5, dy: 3)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
                .accessibilityHint(detail ?? "")
        }
    }

    private func box(on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(on ? theme.accent : Color.white.opacity(0.06))
            .overlay {
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(theme.onAccent)
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
                }
            }
            .frame(width: 16, height: 16)
    }
}

// MARK: Chrome shared with the rest of the window (ContentView.swift)

/// Draws a white ring around a control while it has the keyboard focus, in place of the system
/// ring, which plain buttons on this dark chrome don't show reliably. `dx` and `dy` are how far
/// outside the control's bounds the ring sits (negative: inside).
struct ChromeFocusRing<Outline: Shape>: ViewModifier {
    let outline: Outline
    let dx: CGFloat
    let dy: CGFloat
    var color = Color.white
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .focusEffectDisabled()
            .overlay {
                if focused {
                    outline
                        .stroke(color, lineWidth: 2)
                        .padding(.horizontal, -dx)
                        .padding(.vertical, -dy)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func chromeFocusRing<Outline: Shape>(_ outline: Outline, dx: CGFloat = 3, dy: CGFloat = 3,
                                         color: Color = .white) -> some View {
        modifier(ChromeFocusRing(outline: outline, dx: dx, dy: dy, color: color))
    }
}

/// A keyboard shortcut shown as key caps, one per key: ⇧ ⌘ S.
struct ChromeKeyCaps: View {
    let shortcut: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(shortcut.enumerated()), id: \.offset) { _, key in
                Text(String(key))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(minWidth: 10)
                    .padding(.horizontal, 4)
                    .frame(height: 19)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(shortcut))
    }

    /// "⇧⌘S" as VoiceOver should say it: "Shift Command S".
    static func spoken(_ shortcut: String) -> String {
        shortcut.map { key -> String in
            switch key {
            case "⇧": "Shift"
            case "⌘": "Command"
            case "⌥": "Option"
            case "⌃": "Control"
            case "␣": "Space"
            case "↩": "Return"
            case "⇥": "Tab"
            case "←": "Left Arrow"
            case "→": "Right Arrow"
            case "↑": "Up Arrow"
            case "↓": "Down Arrow"
            default: String(key)
            }
        }
        .joined(separator: " ")
    }
}

/// The one white button on a screen: the thing to do next. It is drawn by hand so it stays white
/// with black text when the window is in the background, where the system's prominent button
/// turns grey. Pair it with `.chromeFocusRing(Capsule())` on the button.
struct ChromePrimaryButtonStyle: ButtonStyle {
    /// 38 points in the window; in the toolbar, the height of the toolbar's own buttons.
    var height: CGFloat = 38

    /// As tall as the glass capsules the macOS 26 toolbar draws around its buttons, or as the
    /// plain toolbar buttons of earlier versions.
    static var toolbarHeight: CGFloat {
        if #available(macOS 26.0, *) { 36 } else { 28 }
    }

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, height: height)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        @Environment(\.theme) private var theme
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .labelStyle(.titleAndIcon)
                .font(.system(size: height > 36 ? 14 : 13, weight: .semibold))
                .foregroundStyle(isEnabled ? theme.onAccent : Color.white.opacity(0.45))
                .fixedSize()
                .padding(.horizontal, height > 36 ? 20 : 14)
                .frame(height: height)
                .background(isEnabled ? theme.accent.opacity(configuration.isPressed ? 0.72 : hovered ? 0.88 : 1)
                                      : Color.white.opacity(0.12),
                            in: Capsule())
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
                .onHover { hovered = $0 }
                .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
        }
    }
}
