import SwiftUI

// The welcome flow shown in the main window on first launch: choose a look, learn the shortcut,
// and (only when it is missing) allow screen capture.
//
// Every step has the same two halves. On the left is the stage: the backdrop the user has chosen,
// with a sample screenshot, the shortcut's keys or the switch to look for in System Settings on
// it. On the right is a narrow column of words and controls. The stage stays put between steps
// and only what sits on it changes.
//
// The first part of this file needs no window and no app state, so Tests/OnboardingChecks.swift
// can check it. The test build compiles this file with -D ONBOARDING_CHECKS, which leaves the
// views out.

// MARK: - Steps

enum OnboardingStep: String, CaseIterable, Identifiable {
    case look, capture, permission

    var id: String { rawValue }
}

enum OnboardingFlow {
    /// The permission step is only shown to someone who still has to turn Screen Recording on.
    static func steps(hasScreenAccess: Bool) -> [OnboardingStep] {
        hasScreenAccess ? [.look, .capture] : [.look, .capture, .permission]
    }

    static func step(after step: OnboardingStep, in steps: [OnboardingStep]) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return nil }
        return steps[index + 1]
    }

    static func step(before step: OnboardingStep, in steps: [OnboardingStep]) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index > 0 else { return nil }
        return steps[index - 1]
    }

    /// The main button says what it does: move on, or finish on the last step.
    static func primaryTitle(for step: OnboardingStep, in steps: [OnboardingStep]) -> String {
        step == steps.last ? "Start using Wavesnap" : "Continue"
    }

    /// What the capture step says happens after the drag. It follows the instant-copy switch, so
    /// the sentence stays true whichever way the switch is set.
    static func captureSummary(shortcut: String, copies: Bool) -> String {
        let start = "Press \(shortcut), then drag over anything."
        return copies
            ? "\(start) The finished picture is on your clipboard, ready to paste."
            : "\(start) The finished picture opens in this window, ready to copy or save."
    }
}

/// One key of the capture shortcut, as drawn on the stage and as read out by VoiceOver.
struct OnboardingKey: Equatable, Identifiable {
    let glyph: String
    let name: String

    var id: String { glyph }

    /// Splits a shortcut label such as "⇧⌘S" into its keys, so the keys shown always match
    /// `GlobalHotKey.captureLabel`.
    static func keys(in label: String) -> [OnboardingKey] {
        let modifiers: [Character: String] = [
            "⇧": "Shift", "⌘": "Command", "⌥": "Option", "⌃": "Control", "⇪": "Caps Lock",
            "⎋": "Escape", "⇥": "Tab", "↩": "Return", "␣": "Space",
        ]
        return label.filter { !$0.isWhitespace && $0 != "+" }.map { character in
            let glyph = String(character).uppercased()
            return OnboardingKey(glyph: glyph, name: modifiers[character] ?? glyph)
        }
    }

    static func spoken(_ keys: [OnboardingKey]) -> String {
        keys.map(\.name).joined(separator: " ")
    }
}

// MARK: - The sample screenshot

/// A small notes window drawn in code, standing in for the user's first screenshot.
enum OnboardingSample {
    /// The window's size in points; it is drawn at twice that so it stays sharp on the stage.
    static let width = 520, height = 340, scale = 2

    static let screenshot: CGImage? = draw()

    static func draw() -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width * scale, height: height * scale,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: Pixels.sRGB,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Top-left origin, measured in points.
        ctx.translateBy(x: 0, y: CGFloat(height * scale))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        let w = CGFloat(width), h = CGFloat(height)
        let ink = grey(0x1D), soft = grey(0x8A), hairline = grey(0xE1)
        let barHeight: CGFloat = 40, sidebarWidth: CGFloat = 152

        fill(CGRect(x: 0, y: 0, width: w, height: h), .white)

        // Sidebar: a short list of notes, the first one open.
        fill(CGRect(x: 0, y: barHeight, width: sidebarWidth, height: h - barHeight), grey(0xF4))
        let notes = [
            ("Things to bring", "09:41  Leaving Friday"),
            ("Reading list", "Tuesday  For the train"),
            ("Garden", "Sunday  Water the beans"),
            ("Recipes", "2 June  Lemon and thyme"),
        ]
        for (index, note) in notes.enumerated() {
            let top = barHeight + 10 + CGFloat(index) * 46
            if index == 0 {
                fill(CGRect(x: 8, y: top, width: sidebarWidth - 16, height: 42), grey(0xE2), radius: 7)
            }
            text(note.0, at: CGPoint(x: 18, y: top + 6), size: 12, weight: .semibold, colour: ink)
            text(note.1, at: CGPoint(x: 18, y: top + 23), size: 10.5, colour: soft)
        }
        fill(CGRect(x: sidebarWidth, y: barHeight, width: 0.5, height: h - barHeight), hairline)

        // Title bar.
        fill(CGRect(x: 0, y: 0, width: w, height: barHeight), grey(0xF7))
        fill(CGRect(x: 0, y: barHeight - 0.5, width: w, height: 0.5), hairline)
        for (index, colour) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            fill(CGRect(x: 15 + CGFloat(index) * 20, y: barHeight / 2 - 6, width: 12, height: 12),
                 rgb(UInt32(colour)), radius: 6)
        }
        let title = string("Notes", size: 13, weight: .semibold, colour: grey(0x3C))
        title.draw(at: CGPoint(x: (w - title.size().width) / 2, y: (barHeight - title.size().height) / 2))

        // The open note: date, heading, a few lines, a checklist.
        let left = sidebarWidth + 28, right = w - 28
        let date = string("12 June at 09:41", size: 10.5, colour: grey(0xA4))
        date.draw(at: CGPoint(x: (left + right - date.size().width) / 2, y: barHeight + 14))
        text("Things to bring", at: CGPoint(x: left, y: barHeight + 36), size: 21, weight: .bold, colour: ink)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        NSAttributedString(
            string: "Leaving Friday at six. The site is ten minutes from the beach, so pack light and "
                + "bring something warm for the evening.",
            attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: grey(0x3A),
                         .paragraphStyle: paragraph])
            .draw(with: CGRect(x: left, y: barHeight + 72, width: right - left, height: 60),
                  options: [.usesLineFragmentOrigin])

        let list = [
            ("Tent and groundsheet", true), ("Stove, gas and matches", true),
            ("Head torches", false), ("Map of the coast path", false), ("Swimming things", false),
        ]
        for (index, item) in list.enumerated() {
            let top = barHeight + 142 + CGFloat(index) * 26
            let box = CGRect(x: left, y: top, width: 15, height: 15)
            if item.1 {
                fill(box, ink, radius: 7.5)
                let tick = NSBezierPath()
                tick.move(to: CGPoint(x: box.minX + 4.2, y: box.midY + 0.3))
                tick.line(to: CGPoint(x: box.minX + 6.6, y: box.midY + 2.8))
                tick.line(to: CGPoint(x: box.minX + 10.8, y: box.midY - 2.6))
                tick.lineWidth = 1.5
                tick.lineCapStyle = .round
                tick.lineJoinStyle = .round
                NSColor.white.setStroke()
                tick.stroke()
            } else {
                let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.6, dy: 0.6))
                ring.lineWidth = 1.2
                grey(0xC2).setStroke()
                ring.stroke()
            }
            text(item.0, at: CGPoint(x: left + 24, y: top - 0.5), size: 12.5, colour: item.1 ? soft : ink)
        }

        return ctx.makeImage()
    }

    private static func grey(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value) / 255, green: CGFloat(value) / 255, blue: CGFloat(value) / 255, alpha: 1)
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func fill(_ rect: CGRect, _ colour: NSColor, radius: CGFloat = 0) {
        colour.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private static func string(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular,
                               colour: NSColor) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: colour,
        ])
    }

    private static func text(_ value: String, at point: CGPoint, size: CGFloat,
                             weight: NSFont.Weight = .regular, colour: NSColor) {
        string(value, size: size, weight: weight, colour: colour).draw(at: point)
    }
}

// MARK: - What the stage shows

enum OnboardingStage {
    struct Images {
        /// The sample screenshot dressed exactly as a real one would be with this look.
        let picture: CGImage
        /// The same backdrop with nothing on it, pixel for pixel, for the steps that put something
        /// else on the stage. Missing only if the GPU renderer couldn't start.
        let backdrop: CGImage?

        var aspect: CGFloat { CGFloat(picture.width) / CGFloat(max(picture.height, 1)) }
    }

    static func images(for look: Look) -> Images? {
        guard let shot = OnboardingSample.screenshot,
              let picture = Composer.render(shot: shot, look: look) else { return nil }
        return Images(picture: picture, backdrop: backdrop(for: look, behind: shot))
    }

    /// The backdrop as `Composer.render` draws it behind `shot`: same size, same grain.
    static func backdrop(for look: Look, behind shot: CGImage) -> CGImage? {
        let size = Composer.canvasSize(for: shot, look: look)
        let width = min(size.width, Composer.maxSide), height = min(size.height, Composer.maxSide)
        guard width > 0, height > 0 else { return nil }
        let ref = (CGFloat(shot.width) * CGFloat(shot.height)).squareRoot()
        let uniforms = look.uniforms(width: width, height: height, grainCell: Float(max(1, ref / 1100)))
        return WaveRenderer.shared?.image(width: width, height: height, uniforms: uniforms)
    }

    /// A small still of one style in one colour, for the style picker.
    static func styleThumbnail(_ style: BackdropStyle, palette: Palette, width: Int, height: Int) -> CGImage? {
        var look = Look()
        look.style = style
        look.palette = palette
        var uniforms = look.uniforms(width: width, height: height, grainCell: 1)
        uniforms.b.w = 0        // no grain at this size
        return WaveRenderer.shared?.image(width: width, height: height, uniforms: uniforms)
    }

    /// The colour dots, drawn the way the editor's Backdrop tab draws them.
    static func swatch(_ palette: Palette, side: Int) -> CGImage? {
        var look = Look()
        look.palette = palette
        look.phase = 1.2
        look.angle = 3.9
        var uniforms = look.uniforms(width: side, height: side, grainCell: 1)
        uniforms.a.w = 0.32     // tighter rings so a band or two fits in the dot
        uniforms.b.w = 0
        return WaveRenderer.shared?.image(width: side, height: side, uniforms: uniforms)
    }
}

#if !ONBOARDING_CHECKS

// MARK: - The flow

/// The welcome screens shown in the main window on first launch.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Decided once, when the welcome appears: macOS only reports a newly granted permission
    /// after a relaunch, so the list can't change underfoot.
    @State private var steps: [OnboardingStep]
    @State private var step: OnboardingStep
    @State private var forward = true

    /// Both arguments are for previews and offscreen renders; the app passes neither.
    init(steps: [OnboardingStep]? = nil, startingAt start: OnboardingStep? = nil) {
        let steps = steps ?? OnboardingFlow.steps(hasScreenAccess: CGPreflightScreenCaptureAccess())
        _steps = State(initialValue: steps)
        _step = State(initialValue: start ?? steps.first ?? .look)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: Metrics.gutter) {
                Stage(step: step, look: model.look)

                ZStack {
                    Group {
                        switch step {
                        case .look: LookColumn()
                        case .capture: CaptureColumn()
                        case .permission: PermissionColumn()
                        }
                    }
                    .id(step)
                    .transition(columnTransition)
                }
                .frame(width: Metrics.column)
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .frame(maxWidth: 1240, maxHeight: .infinity)

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A screenshot arriving (pasted, dropped, or captured to try the shortcut out) means the
        // welcome has done its job: show the picture.
        .onChange(of: model.shot == nil) { _, empty in
            if !empty { finish() }
        }
        // Trying the shortcut without the permission: go to the step that explains it.
        .onChange(of: model.needsScreenAccess) { _, needed in
            if needed, step != .permission, steps.contains(.permission) { show(.permission, back: false) }
        }
    }

    // MARK: Footer

    private var footer: some View {
        let isFirst = step == steps.first
        let isLast = step == steps.last
        let index = steps.firstIndex(of: step) ?? 0

        return ZStack {
            StepDots(count: steps.count, index: index)
                .transaction { if reduceMotion { $0.animation = nil } }

            HStack(spacing: 18) {
                Button { go(back: true) } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(WelcomeButtonStyle(kind: .quiet))
                .padding(.leading, -4)      // the chevron lines up with the stage's edge
                .opacity(isFirst ? 0 : 1)
                .disabled(isFirst)
                .accessibilityHidden(isFirst)

                Spacer(minLength: 0)

                // These two swap without animation: the main button changes width with its title.
                HStack(spacing: 18) {
                    // On the last step the main button already ends the welcome, so Skip steps
                    // out of sight; it stays in place so Escape keeps working.
                    Button("Skip") { finish() }
                        .buttonStyle(WelcomeButtonStyle(kind: .quiet))
                        .keyboardShortcut(.cancelAction)
                        .opacity(isLast ? 0 : 1)
                        .allowsHitTesting(!isLast)
                        .accessibilityHidden(isLast)
                        .tip("Skip the welcome (Esc)")

                    Button(OnboardingFlow.primaryTitle(for: step, in: steps)) { go(back: false) }
                        .buttonStyle(WelcomeButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
                .transaction { $0.animation = nil }
            }
        }
        .padding(.horizontal, Metrics.margin)
        .frame(height: Metrics.footer)
    }

    // MARK: Moving between steps

    private var columnTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        // The step coming in slides a short way from the side it lives on. The one leaving fades
        // where it stands, and quickly, so the two sets of words are hardly ever both readable.
        return .asymmetric(insertion: .offset(x: forward ? 26 : -26).combined(with: .opacity),
                           removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    private func go(back: Bool) {
        let target = back ? OnboardingFlow.step(before: step, in: steps)
                          : OnboardingFlow.step(after: step, in: steps)
        guard let target else {
            if !back { finish() }
            return
        }
        show(target, back: back)
    }

    private func show(_ target: OnboardingStep, back: Bool) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.34)) {
            forward = !back
            step = target
        }
    }

    private func finish() {
        withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : 0.25)) {
            model.finishOnboarding()
        }
    }
}

private enum Metrics {
    /// Space left and right of everything, and between the stage and the column.
    static let margin: CGFloat = 28
    static let gutter: CGFloat = 28
    /// The words and controls. Four style thumbnails and their gaps add up to exactly this.
    static let column: CGFloat = 296
    static let footer: CGFloat = 56

    static let thumbnail = CGSize(width: 68, height: 46)
    static let thumbnailGap: CGFloat = 8
    static let swatch: CGFloat = 26

    static let ink = Color(white: 0.11)
}

private struct StepDots: View {
    @Environment(\.theme) private var theme
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { dot in
                Capsule()
                    .fill(dot == index ? theme.accent : .white.opacity(0.22))
                    .frame(width: dot == index ? 18 : 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(index + 1) of \(count)")
    }
}

// MARK: - Stage

/// The picture half of every step. The backdrop is always there; what sits on it fades between steps.
private struct Stage: View {
    let step: OnboardingStep
    let look: Look

    var body: some View {
        let images = StageCache.shared.images(for: look)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        ZStack {
            if let backdrop = images?.backdrop {
                Image(decorative: backdrop, scale: 1)
                    .resizable()
                    .interpolation(.high)
            } else {
                Color(cgColor: look.palette.baseColor)
            }

            switch step {
            case .look:
                if let picture = images?.picture {
                    Image(picture, scale: 1, label: Text(
                        "Preview: a sample screenshot on the \(look.style.rawValue) backdrop in \(look.palette.id)"))
                        .resizable()
                        .interpolation(.high)
                        .transition(.opacity)
                }
            case .capture:
                ShortcutKeys()
                    .transition(.opacity)
            case .permission:
                PermissionPicture()
                    .transition(.opacity)
            }
        }
        .aspectRatio(images?.aspect ?? 1.42, contentMode: .fit)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
    }
}

/// Renders the stage's pictures once per look, not once per redraw.
@MainActor
private final class StageCache {
    static let shared = StageCache()

    private var look: Look?
    private var images: OnboardingStage.Images?

    func images(for look: Look) -> OnboardingStage.Images? {
        if look != self.look {
            self.look = look
            images = OnboardingStage.images(for: look)
        }
        return images
    }
}

/// The capture shortcut as keys lying on the backdrop, sized with the stage.
private struct ShortcutKeys: View {
    private let keys = OnboardingKey.keys(in: GlobalHotKey.captureLabel)

    var body: some View {
        GeometryReader { geometry in
            let side = min(max(geometry.size.width * 0.17, 60), 124)

            VStack(spacing: side * 0.3) {
                HStack(spacing: side * 0.17) {
                    ForEach(keys) { key in
                        Text(key.glyph)
                            .font(.system(size: side * 0.42, weight: .medium, design: .rounded))
                            .foregroundStyle(Metrics.ink)
                            .frame(width: side, height: side)
                            .background {
                                RoundedRectangle(cornerRadius: side * 0.23, style: .continuous)
                                    .fill(LinearGradient(colors: [.white, Color(white: 0.89)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                                    .shadow(color: .black.opacity(0.36), radius: side * 0.17, y: side * 0.1)
                            }
                    }
                }

                Label("then drag", systemImage: "rectangle.dashed")
                    .font(.system(size: min(max(side * 0.17, 12), 15), weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.5), in: Capsule())
                    .fixedSize()
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The shortcut: \(OnboardingKey.spoken(keys)), then drag")
        .accessibilityAddTraits(.isImage)
    }
}

/// What to look for in System Settings: Wavesnap's row, switched on.
private struct PermissionPicture: View {
    /// The list's name in System Settings changed in macOS 15.
    private var listName: String {
        if #available(macOS 15, *) { "Screen & System Audio Recording" } else { "Screen Recording" }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = min(max(geometry.size.width * 0.62, 250), 400)

            VStack(alignment: .leading, spacing: 11) {
                Text(listName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(white: 0.5))
                    .lineLimit(1)

                HStack(spacing: 10) {
                    Group {
                        if let icon = Thumbnails.appIcon() {
                            Image(decorative: icon, scale: 3)
                                .resizable()
                        } else {
                            Color(white: 0.2)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    Text("Wavesnap")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Metrics.ink)
                        .fixedSize()

                    Spacer(minLength: 8)

                    SwitchShape(isOn: true, track: Metrics.ink, knob: .white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(width: width, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                    .shadow(color: .black.opacity(0.36), radius: 22, y: 12)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wavesnap switched on in the \(listName) list")
        .accessibilityAddTraits(.isImage)
    }
}

// MARK: - Step 1: choose a look

private struct LookColumn: View {
    @Environment(AppModel.self) private var model

    private static let rows: [[BackdropStyle]] = {
        let all = BackdropStyle.allCases
        return stride(from: 0, to: all.count, by: 4).map { Array(all[$0..<min($0 + 4, all.count)]) }
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeading(title: "Choose a look",
                        text: "Every screenshot is set on a backdrop like this one. Pick a style and a colour.")

            SectionLabel(name: "Style")
                .padding(.top, 22)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.rows, id: \.self) { row in
                    HStack(spacing: Metrics.thumbnailGap) {
                        ForEach(row) { style in
                            StyleChoice(style: style, palette: model.look.palette,
                                        selected: model.look.style == style) {
                                // Choosing what is already showing gives it a new pattern, as in the editor.
                                if model.look.style == style {
                                    model.look.shuffleWaves()
                                } else {
                                    model.look.style = style
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 9)

            SectionLabel(name: "Colour", value: model.look.palette.id)
                .padding(.top, 16)
            HStack(spacing: 0) {
                ForEach(Palette.all) { palette in
                    if palette != Palette.all.first { Spacer(minLength: 0) }
                    ColourChoice(palette: palette, selected: model.look.palette == palette) {
                        if model.look.palette == palette {
                            model.look.shuffleWaves()
                        } else {
                            model.look.palette = palette
                        }
                    }
                }
            }
            .padding(.top, 10)

            HStack(spacing: 10) {
                Button { model.look.shuffleWaves() } label: {
                    Label("Shuffle", systemImage: "shuffle")
                }
                .buttonStyle(WelcomeButtonStyle(kind: .secondary))
                .tip("A new pattern in the same style and colour")
                Text("A new pattern, same colour")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
            .padding(.top, 20)
        }
        .frame(width: Metrics.column, alignment: .leading)
    }
}

private struct StyleChoice: View {
    let style: BackdropStyle
    let palette: Palette
    @Environment(\.theme) private var theme
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Group {
                    if let thumbnail = Thumbnails.style(style, palette: palette) {
                        Image(decorative: thumbnail, scale: 3)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        palette.glowColor
                    }
                }
                .frame(width: Metrics.thumbnail.width, height: Metrics.thumbnail.height)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                }
                // The selection ring sits outside the thumbnail, in the gap between neighbours,
                // so the thumbnails themselves line up with the labels above them.
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.3 : 0), lineWidth: 1.5)
                        .padding(-3.5)
                }

                Text(style.rawValue)
                    .font(.system(size: 11, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .fixedSize()
                    .frame(width: Metrics.thumbnail.width)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("\(style.rawValue) style")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ColourChoice: View {
    let palette: Palette
    @Environment(\.theme) private var theme
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if let thumbnail = Thumbnails.swatch(palette) {
                    Image(decorative: thumbnail, scale: 2)
                        .resizable()
                } else {
                    palette.glowColor
                }
            }
            .frame(width: Metrics.swatch, height: Metrics.swatch)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .overlay {
                Circle()
                    .strokeBorder(selected ? theme.accent : .white.opacity(hovered ? 0.3 : 0), lineWidth: 1.5)
                    .padding(-3.5)
            }
            .contentShape(Circle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .tip(palette.id)
        .accessibilityLabel("\(palette.id) colour")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Small stills for the pickers, each rendered once.
@MainActor
private enum Thumbnails {
    private static var cache: [String: CGImage] = [:]

    private static func cached(_ key: String, make: () -> CGImage?) -> CGImage? {
        if let image = cache[key] { return image }
        let image = make()
        cache[key] = image
        return image
    }

    /// The styles are shown in the colour that's chosen, so the row previews the real choice.
    static func style(_ style: BackdropStyle, palette: Palette) -> CGImage? {
        cached("style \(style.rawValue) \(palette.id)") {
            OnboardingStage.styleThumbnail(style, palette: palette, width: Int(Metrics.thumbnail.width) * 3,
                                           height: Int(Metrics.thumbnail.height) * 3)
        }
    }

    static func swatch(_ palette: Palette) -> CGImage? {
        cached("swatch \(palette.id)") { OnboardingStage.swatch(palette, side: Int(Metrics.swatch) * 2) }
    }

    /// The same tile of waves the Dock icon is made from.
    static func appIcon() -> CGImage? {
        cached("icon") {
            var look = Look()
            look.phase = 3.4
            look.angle = 4.0
            var uniforms = look.uniforms(width: 90, height: 90, grainCell: 1)
            uniforms.b.w = 0
            return WaveRenderer.shared?.image(width: 90, height: 90, uniforms: uniforms)
        }
    }
}

// MARK: - Step 2: how to capture

private struct CaptureColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 0) {
            StepHeading(title: "Capture from any app",
                        text: OnboardingFlow.captureSummary(shortcut: GlobalHotKey.captureLabel,
                                                            copies: model.copiesAfterCapture))

            SwitchRow(title: "Copy straight to the clipboard",
                      detail: "A small preview appears instead of this window. Click it to make changes.",
                      isOn: $model.copiesAfterCapture)
                .padding(.top, 26)
            Divider()
                .padding(.vertical, 14)
            SwitchRow(title: "New backdrop for every screenshot",
                      detail: "A different colour and pattern each time. Turn this off to keep the look you chose.",
                      isOn: $model.shufflesEachShot)
        }
        .frame(width: Metrics.column, alignment: .leading)
    }
}

/// A setting with its one-line explanation; the whole row is the switch.
private struct SwitchRow: View {
    @Environment(\.theme) private var theme
    let title: String
    let detail: String
    @Binding var isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { isOn.toggle() }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                SwitchShape(isOn: isOn, track: isOn ? theme.accent : .white.opacity(0.16),
                            knob: isOn ? theme.onAccent : .white.opacity(0.8))
                    .padding(.top, 1)
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(title, isOn: $isOn)
                .accessibilityHint(detail)
        }
    }
}

/// A switch drawn in the app's own black and white, so it never picks up the system accent colour.
private struct SwitchShape: View {
    let isOn: Bool
    let track: Color
    let knob: Color

    var body: some View {
        Capsule()
            .fill(track)
            .frame(width: 34, height: 20)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(knob)
                    .frame(width: 16, height: 16)
                    .padding(2)
            }
    }
}

// MARK: - Step 3: allow screen capture

private struct PermissionColumn: View {
    @Environment(AppModel.self) private var model

    /// The key `AppModel.finishOnboarding()` writes.
    private static let seenKey = "hasOnboarded"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeading(title: "Allow screen capture",
                        text: "macOS asks before any app can capture the screen. Wavesnap needs this to "
                            + "take your screenshots, and only captures when you ask it to.")

            Button("Open Screen Recording settings") { openSettings() }
                .buttonStyle(WelcomeButtonStyle(kind: .secondary, large: true))
                .padding(.top, 22)

            Text("Turn on Wavesnap in the list, then reopen it. macOS applies the change the next time Wavesnap opens.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
        }
        .frame(width: Metrics.column, alignment: .leading)
    }

    private func openSettings() {
        // macOS only lists an app under Screen Recording once the app has asked for access.
        CGRequestScreenCaptureAccess()
        model.openScreenRecordingSettings()
        // Turning the switch on ends with macOS offering to quit and reopen Wavesnap. This is the
        // last step, so remember the welcome as seen: the reopened app should start in the
        // editor, not back at "Choose a look".
        UserDefaults.standard.set(true, forKey: Self.seenKey)
    }
}

// MARK: - Shared pieces

private struct StepHeading: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 24, weight: .semibold))
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Colour" on the left and, where the choices carry no names of their own, the current one on
/// the right.
private struct SectionLabel: View {
    let name: String
    var value: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "\(name): \($0)" } ?? name)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The welcome's buttons, drawn in the window's own colours so they look the same whether
/// or not the window is the active one.
private struct WelcomeButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet }

    var kind: Kind
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, large: large, configuration: configuration)
    }

    private struct Face: View {
        let kind: Kind
        let large: Bool
        let configuration: Configuration
        @Environment(\.theme) private var theme
        @State private var hovered = false

        /// Buttons are pill-shaped from macOS 26 and gently rounded before it.
        private var shape: AnyShape {
            if #available(macOS 26, *) {
                AnyShape(Capsule())
            } else {
                AnyShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }

        var body: some View {
            let pressed = configuration.isPressed

            Group {
                switch kind {
                case .primary:
                    configuration.label
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.onAccent)
                        .padding(.horizontal, 20)
                        .frame(minWidth: 104, minHeight: 32)
                        .background(theme.accent.opacity(pressed ? 0.72 : hovered ? 0.88 : 1), in: shape)
                        .contentShape(shape)
                case .secondary:
                    configuration.label
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, large ? 16 : 12)
                        .frame(minHeight: large ? 32 : 26)
                        .background(.white.opacity(pressed ? 0.22 : hovered ? 0.16 : 0.1), in: shape)
                        .contentShape(shape)
                case .quiet:
                    configuration.label
                        .font(.system(size: 13))
                        .foregroundStyle(hovered || pressed ? .primary : .secondary)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
            }
            .fixedSize()
            .onHover { hovered = $0 }
        }
    }
}

#endif
