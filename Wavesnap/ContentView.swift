import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTargeted = false
    /// The space the picture and its margins currently get, measured so the window can be fitted.
    @State private var canvasSize = CGSize.zero

    /// The picture's shape, rounded so that tiny changes don't count as a new shape.
    private var pictureShape: Double? {
        // Cropping shows everything the screenshot was cut from.
        let shown = model.isCropping ? model.shot?.croppable.image : model.preview
        return shown.map { (Double($0.width) / Double($0.height) * 50).rounded() / 50 }
    }

    /// What the window is fitted to: the picture's shape, and its real size when that is small
    /// enough to matter (rounded, so dragging the padding slider doesn't refit at every step).
    private var fitKey: [Double] {
        // The welcome screens have a size of their own; the picture's fit waits until they close.
        guard !model.showsOnboarding, let shape = pictureShape else { return [] }
        let width = min(model.naturalSize?.width ?? 4000, 1200)
        return [shape, (width / 40).rounded(), model.isCropping ? 1 : 0]
    }

    /// The window's colours, taken from the backdrop in use.
    private var theme: Theme {
        // While it waits, the window follows its backdrop round the colours; with a picture
        // open it keeps to the picture's own backdrop.
        if model.preview == nil, !model.showsOnboarding, let glow = IdleDrift.shared.glow {
            return Theme(glow: glow)
        }
        return Theme(palette: model.look.palette)
    }

    var body: some View {
        // One on top of the other, so that closing a picture melts the editor into the waiting
        // screen while the window settles to its size, where it used to swap in one frame
        // (Ben, 22 Dec 2026). Opening a picture does the same the other way.
        ZStack {
            if model.showsOnboarding {
                OnboardingView()
                    .transition(.opacity)
            } else if let preview = model.preview {
                VStack(spacing: 0) {
                    if model.isCropping {
                        CropCanvas { canvasSize = $0 }
                    } else {
                        EditorCanvas(preview: preview, dropTargeted: dropTargeted) { canvasSize = $0 }
                    }
                    SettingsPanel()
                }
                .transition(.opacity)
            } else {
                EmptyState(dropTargeted: dropTargeted, showsHistory: model.showsHistory)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Self.screenChange, value: waitingKey)
        // Opening a picture puts the list away; the editor has its own History tab.
        .onChange(of: model.preview == nil) { _, waiting in
            if !waiting { model.showsHistory = false }
        }
        .background(theme.bench.ignoresSafeArea())
        .onChange(of: History.shared.discarded.count) { before, now in
            if now > before {
                AccessibilityNotification.Announcement("Screenshot deleted. Command Z brings it back.").post()
            }
        }
        .onChange(of: model.notice) { _, notice in
            // The notice is only on screen for a moment, so VoiceOver is told about it directly.
            if let notice { AccessibilityNotification.Announcement(notice).post() }
        }
        // With a picture showing, the window may get as narrow as the settings strip allows, so a
        // tall screenshot isn't left with wide empty bands beside it. The height leaves the picture
        // the same least room as before the strip grew: 161 for the strip and 227 for the picture.
        .frame(minWidth: 720, minHeight: model.showsOnboarding || model.preview == nil ? 460 : 388)
        .task(id: fitKey) { await fitWindow() }
        .task(id: waitingKey) { await fitIdleWindow() }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted) { model.acceptDrop($0) }
        .toolbarBackground(.hidden, for: .windowToolbar)
        // Settings is drawn inside the window, not as a sheet, so it grows and shrinks with it.
        .overlay {
            if Preferences.shared.isShowing {
                SettingsOverlay()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: Preferences.shared.isShowing ? 0.2 : 0.14), value: Preferences.shared.isShowing)
        // Above Settings, whose Connect and Stop buttons answer here too.
        .overlay(alignment: .top) {
            if let notice = model.notice, let action = model.noticeAction {
                ActionNotice(text: notice, button: action.title, help: action.help, action: action.run)
                    .padding(.top, 10)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            } else if let notice = model.notice {
                Text(notice)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 10)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            } else if !History.shared.discarded.isEmpty {
                let count = History.shared.discarded.count
                ActionNotice(text: count == 1 ? "Screenshot deleted" : "\(count) screenshots deleted", button: "Undo",
                             help: count == 1 ? "Bring it back (⌘Z)" : "Bring back the last one (⌘Z)") { model.undoDelete() }
                    .padding(.top, 10)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.snappy(duration: 0.22), value: model.notice)
        .animation(.snappy(duration: 0.22), value: History.shared.discarded)
        .onAppear {
            let openWindow = openWindow
            model.showWindow = { openWindow(id: "main") }
        }
        .toolbar { header }
        // Last, so Settings and the title bar are dyed with everything else.
        .tint(theme.accent)
        .environment(\.theme, theme)
        // Changing the backdrop's colour re-dyes the window; the change is eased, not snapped.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: theme)
    }

    /// The title bar's buttons: Settings while waiting for a picture, Save, Copy and a cross
    /// once there is one. The welcome screens get a bare title bar.
    @ToolbarContentBuilder
    private var header: some ToolbarContent {
        // The welcome screens get a bare title bar.
        if !model.showsOnboarding {
            ToolbarItem { Spacer() }
            // One item for both pills, so one can fade into the other when a picture is closed
            // or opened; two items would swap in a single frame.
            selfDrawnItem {
                ZStack(alignment: .trailing) {
                    if model.preview == nil {
                        waitingPill.transition(.opacity)
                    } else {
                        editorPill.transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : Self.screenChange, value: model.preview == nil)
            }
        }
    }

    /// How long the editor and the waiting screen take to change into each other. The window's
    /// own resize (`WindowFit.applyIdle`) runs alongside and ends a moment later.
    private static let screenChange = Animation.easeInOut(duration: 0.32)

    /// Waiting for a picture: the ways to bring one in are listed in the window itself, and Save
    /// and Copy have nothing to act on, so only History and Settings are up here, as one pill
    /// like the editor's (Ben, 22 Dec 2026).
    private var waitingPill: some View {
        WaitingTabs(historyOpen: model.showsHistory,
                    history: { model.showsHistory.toggle() },
                    settings: { model.showSettings() })
    }

    /// The editor's title bar: Save, Copy, Share and Close as tabs in one glass capsule in the
    /// corner (see `PictureTabs`). Capture, Paste and Settings are in the menus and on their
    /// shortcuts: up here they made the bar "too much" (Ben, 18 Dec 2026, after three rounds).
    private var editorPill: some View {
        // Escape closes the picture too, unless Settings is open and wants the key itself.
        PictureTabs(hasPicture: model.shot != nil, saveHelp: Preferences.shared.saveHelp,
                    escapeCloses: !Preferences.shared.isShowing,
                    save: { model.save() }, copy: { model.copy() }, share: { $0.open(ShareMenu.menu(for: nil)) },
                    close: { model.closePicture() })
    }

    /// A title bar item that draws itself, with none of the toolbar's own glass behind it.
    @ToolbarContentBuilder
    private func selfDrawnItem(@ViewBuilder _ content: () -> some View) -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .primaryAction) {
                content().dimmedBehindSettings(behindSettings, animated: !reduceMotion)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .primaryAction) { content().disabled(behindSettings) }
        }
    }

    /// Settings is open over the window. The title bar sits above everything the window draws,
    /// so its buttons can't be covered like the rest: they are dimmed and switched off instead.
    private var behindSettings: Bool { Preferences.shared.isShowing }

    /// No picture is being edited: the window is waiting for a screenshot or showing the welcome
    /// screens. Both use the same window size (Ben, 18 Dec 2026).
    private var isIdle: Bool { model.preview == nil || model.showsOnboarding }

    /// Changes whenever the window should go back to its waiting size.
    private var waitingKey: Int { model.showsOnboarding ? 2 : model.preview == nil ? 1 : 0 }

    /// The waiting window is always the same small size, even if the last picture left it big.
    private func fitIdleWindow() async {
        guard isIdle else { return }
        // On launch the window may not be on screen yet.
        for _ in 0..<20 {
            if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
                // A breath, so the window starts to move with the fade and not before it.
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled, isIdle else { return }
                WindowFit.applyIdle(to: window)
                return
            }
            try? await Task.sleep(for: .milliseconds(80))
            if Task.isCancelled { return }
        }
    }

    /// Resizes the window around the picture whenever a picture of a new shape arrives.
    private func fitWindow() async {
        guard !model.showsOnboarding, let shape = pictureShape else { return }
        // Give the layout a moment, and never move the window while a slider is being dragged.
        try? await Task.sleep(for: .milliseconds(60))
        var waited = 0
        while !Task.isCancelled, NSEvent.pressedMouseButtons != 0 || (canvasSize.width < 1 && waited < 20) {
            try? await Task.sleep(for: .milliseconds(80))
            waited += 1
        }
        guard !Task.isCancelled, canvasSize.width >= 1,
              let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) else { return }
        WindowFit.apply(to: window, aspect: shape, canvas: canvasSize, natural: model.naturalSize, roomy: model.isCropping)
    }
}

/// A notice with something to press: a deleted screenshot offered back, or a sign-in to cancel.
private struct ActionNotice: View {
    let text: String
    let button: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
                .monospacedDigit()
            Button(action: action) {
                Text(button)
                    .fontWeight(.semibold)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(.white.opacity(hovered ? 0.24 : 0.14), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .chromeFocusRing(Capsule())
            .onHover { hovered = $0 }
            .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
            .tip(help)
        }
        .font(.callout.weight(.medium))
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
    }
}

/// What the window shows before there is a screenshot: the backdrop in use, turned down, and on
/// it the three ways to bring a picture in (Ben's choice from screenshots, 18 Dec 2026).
private struct EmptyState: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    var dropTargeted: Bool
    /// The recent screenshots are showing, on a card of glass along the foot of the window.
    var showsHistory = false

    private static let rowHeight: CGFloat = 46
    private static let rowShape = RoundedRectangle(cornerRadius: 11, style: .continuous)

    var body: some View {
        ZStack {
            WaveView(look: model.look, driftsColour: true, speed: Preferences.shared.idleSpeed).ignoresSafeArea()
            // Far enough down that the words can be read even over the backdrop's white crests.
            // Further still when the Mac is set to Increase Contrast.
            theme.bench.opacity(contrast == .increased ? 0.88 : Theme.backdropShade).ignoresSafeArea()

            VStack(spacing: 0) {
                ZStack {
                    if dropTargeted {
                        dropZone
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                    } else if model.needsScreenAccess {
                        VStack(spacing: 0) { permission }
                            .transition(.opacity)
                    } else {
                        waysIn
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showsHistory {
                    // The editor's History tab without the editor: click a picture to open it again.
                    HistoryCard()
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        // The card rises on a soft spring and the rows above move up to make room (Ben chose
        // this from five, 22 Dec 2026).
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.46, dampingFraction: 0.86),
                   value: showsHistory)
        // Slow enough to be seen arriving and leaving (Ben, 18 Dec 2026); it leaves a little slower
        // than it arrives, so a file carried across the window doesn't make it flicker.
        .animation(reduceMotion ? .easeOut(duration: 0.2)
                                : dropTargeted ? .easeOut(duration: 0.4) : .easeInOut(duration: 0.55),
                   value: dropTargeted)
    }

    /// A picture is being held over the window: everything else steps aside and the whole
    /// window says it will take it. The outline's lower corners follow the window's own
    /// (26 points, less the 12 it stands in from the edge).
    private var dropZone: some View {
        let outline = UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14,
                                             bottomTrailingRadius: 14, topTrailingRadius: 14, style: .continuous)
        return ZStack {
            outline.fill(theme.accent.opacity(0.14))
            outline.strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [9, 7]))
            VStack(spacing: 14) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(theme.accent)
                Text("Drop to open it")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding([.horizontal, .bottom], 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Drop to open the picture")
    }

    /// Three buttons. The third keeps its dashed outline, because a picture can be dropped
    /// (anywhere in the window: holding one over it shows `dropZone`), and a click on it
    /// chooses a file: it sits under two buttons, so it is clicked like one.
    private var waysIn: some View {
        VStack(spacing: 6) {
            row("Capture an area of your screen", icon: "camera.viewfinder", keys: GlobalHotKey.captureLabel, main: true,
                help: "Capture an area of the screen (\(GlobalHotKey.captureLabel) from any app)") { model.capture() }
            row("Paste a screenshot", icon: "doc.on.clipboard", keys: "⌘V",
                help: "Paste a screenshot from the clipboard (⌘V)") { model.paste() }
            row("Drop an image, or choose one", icon: "square.and.arrow.down", keys: "⌘O", dashed: true,
                help: "Drop an image anywhere in this window, or click to choose a file (⌘O)") { model.open() }
        }
        .frame(width: 400)
    }

    private func row(_ title: String, icon: String, keys: String, main: Bool = false, dashed: Bool = false, help: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(main ? theme.accent : .white.opacity(0.85))
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: main ? 16 : 15, weight: main ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(main ? 0.96 : 0.88))
                    .fixedSize()
                Spacer(minLength: 8)
                ChromeKeyCaps(shortcut: keys)
            }
            .padding(.horizontal, 14)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(WayInButtonStyle(dashed: dashed))
        .chromeFocusRing(Self.rowShape)
        .tip(help)
        .accessibilityLabel("\(title), \(ChromeKeyCaps.spoken(keys))")
    }

    /// Shown after a capture was refused: turning Screen Recording on is now the next step.
    @ViewBuilder
    private var permission: some View {
        Text("Turn on Screen Recording")
            .font(.system(size: 24, weight: .semibold))
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
        Text("Wavesnap needs it to capture your screen. Turn it on in System Settings, then quit and reopen Wavesnap.")
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(Theme.shadedTextOpacity))
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 360)
            .padding(.top, 10)

        Button("Open Screen Recording settings") { model.openScreenRecordingSettings() }
            .buttonStyle(ChromePrimaryButtonStyle())
            .chromeFocusRing(Capsule())
            .padding(.top, 22)
        // A plain underlined button: the system's link style would be the only blue in the window.
        Button { model.capture() } label: {
            Text("Try capturing again")
                .font(.system(size: 13))
                .underline()
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .chromeFocusRing(Capsule(), dx: 0, dy: 0)
        .padding(.top, 6)

        Text("You can still drop an image here, or paste one with ⌘V")
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(Theme.shadedTextOpacity))
            .fixedSize()
            .padding(.top, 8)
            .accessibilityLabel("You can still drop an image here, or paste one with Command V")
    }
}

/// History and Settings on the waiting window, as two tabs in one capsule of glass, 36 tall
/// and 8 from the window's top and side so its end is rounded about the window's corner. A soft
/// pill slides to the one under the pointer, and rests on History while the list is open.
private struct WaitingTabs: View {
    let historyOpen: Bool
    let history: () -> Void
    let settings: () -> Void

    private enum Tab { case history, settings }

    @State private var hovered: Tab?
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lit: Tab? { hovered ?? (historyOpen ? .history : nil) }

    /// The pill is this far inside the capsule all round.
    private static let inset: CGFloat = 3

    var body: some View {
        HStack(spacing: 0) {
            tab(.history, "History", "clock.arrow.circlepath",
                help: historyOpen ? "Hide your recent screenshots (⌘Y)" : "Show your recent screenshots (⌘Y)", action: history)
                .accessibilityAddTraits(historyOpen ? .isSelected : [])
            tab(.settings, "Settings", "gearshape",
                help: "Sound, save folder and other settings (⌘,)", action: settings)
        }
        .padding(Self.inset)
        .glassCapsule()
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: lit)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: historyOpen)
    }

    private func tab(_ tab: Tab, _ title: String, _ icon: String, help: String,
                     action: @escaping () -> Void) -> some View {
        let open = tab == .history && historyOpen
        return Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(lit == tab ? 1 : 0.86))
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: ChromePrimaryButtonStyle.toolbarHeight - 2 * Self.inset)
                .background {
                    if lit == tab {
                        Capsule()
                            .fill(.white.opacity(open ? 0.22 : 0.14))
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressedDimStyle())
        .contentShape(.focusEffect, Capsule())
        .accessibilityLabel(title)
        .tip(help)
        .onHover { inside in
            if inside { hovered = tab } else if hovered == tab { hovered = nil }
        }
    }
}

/// The editor's title bar buttons: Save, Copy, Share and Close as tabs in one glass capsule, with
/// one filled pill between them. Only the tab under the pill shows its word; the others are
/// icons. The pill rests on Copy, which is how nearly every screenshot ends, and slides under
/// whichever tab the pointer is on, so the tab about to be pressed is always the one that is lit
/// and named (Ben asked for tabs that work this way, 18 Dec 2026).
private struct PictureTabs: View {
    let hasPicture: Bool
    let saveHelp: String
    let escapeCloses: Bool
    let save: () -> Void
    let copy: () -> Void
    let share: (MenuAnchor.Place) -> Void
    let close: () -> Void

    private enum Tab { case save, copy, share, close }
    @State private var underShare = MenuAnchor.Place()

    @State private var hovered: Tab?
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lit: Tab { hovered ?? .copy }

    /// The pill is this far inside the capsule all round.
    private static let inset: CGFloat = 3

    var body: some View {
        HStack(spacing: 0) {
            tab(.save, "Save", "square.and.arrow.down", help: saveHelp, action: save)
                .disabled(!hasPicture)
            tab(.copy, "Copy", "doc.on.doc", help: "Copy the finished picture to the clipboard (⌘C)", action: copy)
                .disabled(!hasPicture)
            tab(.share, "Share", "square.and.arrow.up", help: "Share it as a link, or with AirDrop, Messages or Mail") { share(underShare) }
                .background(MenuAnchor(place: underShare))
                .disabled(!hasPicture)
            tab(.close, "Close", "xmark",
                help: "Close this picture and go back to the start (Esc). It stays in History.", action: close)
                .keyboardShortcut(escapeCloses ? KeyboardShortcut.cancelAction : nil)
                .accessibilityLabel("Close picture")
        }
        .padding(Self.inset)
        .glassCapsule()
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: lit)
    }

    private func tab(_ tab: Tab, _ title: String, _ icon: String, help: String,
                     action: @escaping () -> Void) -> some View {
        let isLit = lit == tab
        let usable = hasPicture || tab == .close
        // Each tab lights up in a colour of its own: Save green, Copy blue, Share violet,
        // Close red (Ben, 22 Dec 2026).
        let coloured = usable
        let colour: Color = switch tab {
        case .save: Theme.save
        case .copy: Theme.copy
        case .share: Theme.share
        case .close: Theme.close
        }
        return Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: tab == .close ? 12 : 13, weight: .semibold))
                    .frame(width: 18)
                if isLit {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .foregroundStyle(!usable ? Color.white.opacity(0.4)
                             : isLit ? Color.white
                             : Color.white.opacity(tab == .close ? 0.66 : 0.9))
            .padding(.leading, isLit ? 11 : 8)
            .padding(.trailing, isLit ? 14 : 8)
            .frame(height: ChromePrimaryButtonStyle.toolbarHeight - 2 * Self.inset)
            // The word is cut off by its own tab while the tab is still opening.
            .clipped()
            .background {
                if isLit {
                    Capsule()
                        .fill(coloured ? colour : Color.white.opacity(0.16))
                        .matchedGeometryEffect(id: "pill", in: pill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressedDimStyle())
        .contentShape(.focusEffect, Capsule())
        .accessibilityLabel(title)
        .tip(help)
        .onHover { inside in
            if inside { hovered = tab } else if hovered == tab { hovered = nil }
        }
    }
}

/// A tab in a title bar pill dims a little while it is held down.
private struct PressedDimStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
    }
}

private extension View {
    /// The glass a toolbar button gets on macOS 26, for a title bar item that draws itself.
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: .capsule)
        } else {
            background(.white.opacity(0.09), in: Capsule())
        }
    }
}

/// A row on the waiting screen: a faint fill that brightens under the pointer.
private struct WayInButtonStyle: ButtonStyle {
    var radius: CGFloat = 11
    /// An outline to drop into, with no fill until the pointer is on it.
    var dashed = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, radius: radius, dashed: dashed)
    }

    private struct Face: View {
        let configuration: Configuration
        let radius: CGFloat
        let dashed: Bool
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .background(.white.opacity(configuration.isPressed ? 0.2 : hovered ? 0.15 : dashed ? 0 : 0.09), in: shape)
                .overlay {
                    if dashed {
                        shape.strokeBorder(.white.opacity(hovered ? 0.6 : 0.42), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                }
                .onHover { hovered = $0 }
                // The highlight eases in and, a little slower, out again (Ben, 22 Dec 2026: eased, but
                // quicker than the 0.3 s in and 0.5 s out first tried).
                // A press still answers at once: only the pointer arriving and leaving is eased.
                .animation(.easeInOut(duration: hovered ? 0.18 : 0.3), value: hovered)
        }
    }
}

private extension View {
    /// For a title bar button that draws itself: as dark as the dimmed window around it, and
    /// not clickable, while Settings is open. The toolbar's own buttons are disabled instead,
    /// which greys them the same way.
    func dimmedBehindSettings(_ behind: Bool, animated: Bool) -> some View {
        opacity(behind ? 0.4 : 1)
            .allowsHitTesting(!behind)
            .accessibilityHidden(behind)
            .animation(animated ? .easeOut(duration: 0.16) : nil, value: behind)
    }
}
