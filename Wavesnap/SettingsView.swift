import SwiftUI

/// Settings as a card over the dimmed window. The card takes its size from the window: wider and
/// taller as the window grows, never taller than what it holds, and it scrolls when the window
/// is too short to show everything.
struct SettingsOverlay: View {
    @Environment(\.theme) private var theme
    /// How much of the card is its own colour; the rest is the blurred window behind it.
    /// 0.8 was not see-through enough for Ben (22 Dec 2026).
    private static let cardStrength = 0.55
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The card grows the last little way to its size as it fades in, so it arrives from
    /// somewhere; leaving, it only fades.
    @State private var arrived = false

    var body: some View {
        let solid = reduceTransparency || contrast == .increased
        GeometryReader { geometry in
            let limit = Preferences.cardLimit(in: geometry.size)
            ZStack {
                // Under the title bar as well, so no lighter strip is left across the top.
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { Preferences.shared.isShowing = false }
                    .accessibilityHidden(true)
                SettingsView()
                    .frame(width: limit.width)
                    .frame(maxHeight: limit.height)
                    .fixedSize(horizontal: false, vertical: true)
                    // A little see-through: what is behind shows as blurred colour, never as
                    // shapes that could be mistaken for the settings (Ben, 22 Dec 2026).
                    .background {
                        ZStack {
                            Rectangle().fill(.ultraThinMaterial)
                            // Solid when the Mac is set to Reduce Transparency or Increase Contrast.
                            theme.tray.opacity(solid ? 1 : Self.cardStrength)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(contrast == .increased ? 0.4 : 0.1)).allowsHitTesting(false))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
                    .scaleEffect(arrived || reduceMotion ? 1 : 0.98)
                    .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.26), value: arrived)
                    .onAppear { arrived = true }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .accessibilityAddTraits(.isModal)
    }
}

/// What the Settings card holds (⌘,). Every row says what it does in one plain line, so nothing
/// needs explaining elsewhere.
struct SettingsView: View {
    @Environment(\.theme) private var theme
    @Environment(AppModel.self) private var model
    @State private var confirmsClear = false
    @State private var confirmsStop = false
    /// The account about to be disconnected while links made with it are still out there.
    @State private var leaving: CloudService?
    /// Whether the settings have been scrolled away from the top.
    @State private var scrolled = false
    @State private var recorder = HotKeyRecorder()

    /// The accounts pictures are shared with, and the links that are out there.
    @ViewBuilder
    private var sharingRows: some View {
        let sharing = Sharing.shared
        if sharing.services.isEmpty {
            SettingsRow("Links aren't set up in this copy",
                        "Wavesnap needs a Dropbox or Google key to make links. AirDrop, Messages and Mail work without one.") {
                Button("Show me how") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/Ben-J-Orr/wavesnap#share-links")!)
                }
                .tip("Open the steps on GitHub")
            }
        }
        ForEach(sharing.services) { service in
            let account = sharing.accounts[service]
            SettingsRow(service.name, sharing.signingIn == service ? "Sign in on the page that opened in your browser."
                        : account.map { "Connected as \($0)" }
                            ?? "Connect your own account to share pictures as links. Wavesnap only sees the pictures it puts there.") {
                if sharing.signingIn == service {
                    Button("Cancel") { sharing.cancelSignIn() }
                        .tip("Stop signing in")
                } else if account != nil {
                    Button("Disconnect") {
                        if sharing.links.contains(where: { $0.service == service }) { leaving = service }
                        else { Task { await sharing.disconnect(service) } }
                    }
                    .tip("Sign Wavesnap out of \(service.name)")
                } else {
                    Button("Connect…") { model.connect(service) }
                        .tip("Sign in to \(service.name) in your browser")
                }
            }
        }
        if !sharing.links.isEmpty {
            SettingsRow(sharing.links.count == 1 ? "1 link shared" : "\(sharing.links.count) links shared",
                        "Anyone who has a link can open its picture, even after you delete the screenshot here.") {
                Button("Stop all…") { confirmsStop = true }
                    .tip("Make every link stop working")
            }
        }
    }

    /// What saved files are and what they are called.
    @ViewBuilder
    private func fileRows(_ preferences: Preferences) -> some View {
        @Bindable var preferences = preferences
        SettingsRow("File type", "For pictures you save, drag out or share. Copying always gives a full-quality PNG.") {
            Picker("File type", selection: $preferences.fileKind) {
                ForEach(FileKind.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
        SettingsToggle("Save at half size",
                       "Makes much smaller files. On a Retina screen they still look the size they were.",
                       isOn: $preferences.halvesFiles)
        SettingsRow("File name", preferences.fileName(look: "Waves")) {
            HStack(spacing: 6) {
                TextField("File name", text: $preferences.namePattern)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 8)
                    .frame(width: 190, height: 24)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .tip("{date}, {time} and {look} are filled in for each picture")
                Menu("Add") {
                    Button("Date") { preferences.namePattern += " {date}" }
                    Button("Time") { preferences.namePattern += " {time}" }
                    Button("Name of the look") { preferences.namePattern += " {look}" }
                    Divider()
                    Button("Back to the usual name") { preferences.namePattern = FileNames.standard }
                }
                .fixedSize()
            }
        }
    }

    /// The title and the Done button, which stay put while the settings scroll under them.
    private func header(_ preferences: Preferences) -> some View {
        HStack {
            Text("Settings")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Button("Done") { preferences.isShowing = false }
                .buttonStyle(ChromePrimaryButtonStyle(height: 28))
                .keyboardShortcut(.defaultAction)
                .tip("Close Settings (Return or Escape)")
                .background {
                    // Escape closes Settings too.
                    Button("Close Settings") { preferences.isShowing = false }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    /// Lets the last rows fade out at the bottom edge instead of being cut off by it.
    private struct BottomFade: View {
        var body: some View {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
            }
        }
    }

    /// The header over the scrolling settings. From macOS 26 the rows slide under the header, which
    /// is a glass bar while they do. Before that, a hairline separates the two.
    @ViewBuilder
    private func card(header: some View, @ViewBuilder content: () -> some View) -> some View {
        if #available(macOS 26.0, *) {
            // Once the rows have moved, the header turns to glass and they blur as they pass
            // under it. The empty bar at the bottom lets the last rows fade out at that edge.
            content()
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, moved in
                    scrolled = moved
                }
                .safeAreaBar(edge: .top, spacing: 0) {
                    header.background {
                        Color.clear
                            .glassEffect(scrolled ? .regular.tint(theme.tray.opacity(0.7)) : .identity, in: .rect)
                            .animation(.easeOut(duration: 0.2), value: scrolled)
                    }
                }
                .safeAreaBar(edge: .bottom, spacing: 0) { Color.clear.frame(height: 10) }
                .scrollEdgeEffectStyle(.soft, for: .vertical)
        } else {
            VStack(spacing: 0) {
                header
                Divider()
                content().mask { BottomFade() }
            }
        }
    }

    /// "Still", "0.5×", "1×", "2.3×": the waiting backdrop's speed as the slider shows it.
    static func speedReading(_ motion: Double) -> String {
        let speed = (Preferences.idleSpeed(motion) * 10).rounded() / 10
        if speed < 0.05 { return "Still" }
        return speed == speed.rounded() ? "\(Int(speed))×" : "\(speed)×"
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var preferences = Preferences.shared
        let history = History.shared

        card(header: header(preferences)) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    SettingsSection("After a screenshot") {
                        SettingsToggle("Copy it to the clipboard",
                                       "The finished picture is ready to paste, and a small preview appears. Click the preview to edit it.",
                                       isOn: $model.copiesAfterCapture)
                        SettingsToggle("Play a sound",
                                       "A short sound confirms the screenshot was taken.",
                                       isOn: $preferences.playsSound)
                        SettingsRow("Sound", "Choosing one plays it.") {
                            Picker("Sound", selection: $preferences.captureSound) {
                                ForEach(CaptureSound.allCases.filter { $0 != .camera }) { Text($0.title).tag($0) }
                                Divider()
                                Text(CaptureSound.camera.title).tag(CaptureSound.camera)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                            .tip("The sound played when a screenshot is taken")
                        }
                        .disabled(!preferences.playsSound)
                        .opacity(preferences.playsSound ? 1 : 0.45)
                        SettingsToggle("Save a copy automatically",
                                       "Every screenshot is also saved to the folder below.",
                                       isOn: $preferences.savesEveryCapture)
                        SettingsToggle("Keep the rest of the screen too",
                                       "Lets you crop a screenshot wider later. It stays on this Mac, in your history, and is never shared.",
                                       isOn: $preferences.keepsWholeScreen)
                    }

                    SettingsSection("Saving") {
                        SettingsRow("Save screenshots to", preferences.folderLabel) {
                            HStack(spacing: 6) {
                                Button("Choose…") { preferences.chooseFolder() }
                                    .tip("Pick a different folder")
                                Button { preferences.revealFolder() } label: {
                                    Image(systemName: "folder")
                                }
                                .tip("Show this folder in Finder")
                                .accessibilityLabel("Show the save folder in Finder")
                            }
                        }
                        SettingsToggle("Save without asking",
                                       "Save (⌘S) puts the file straight into that folder. Save As (⌥⌘S) still lets you choose a place.",
                                       isOn: $preferences.savesWithoutAsking)
                        fileRows(preferences)
                    }

                    SettingsSection("Sharing") { sharingRows }

                    SettingsSection("Look") {
                        SettingsToggle("New backdrop for every screenshot",
                                       "Each screenshot gets a different colour and pattern in your chosen style.",
                                       isOn: $model.shufflesEachShot)
                        SettingsToggle("Tidy screenshots automatically",
                                       "Evens out margins, removes black bars and fades text that was cut off at an edge.",
                                       isOn: $model.look.balance)
                        SettingsRow("Waiting screen motion",
                                    "How fast the backdrop moves and changes colour while Wavesnap waits for a screenshot.") {
                            AmountSlider(name: "Speed", value: $preferences.idleMotion,
                                         standard: Preferences.standardIdleMotion,
                                         reading: Self.speedReading,
                                         spoken: { Self.speedReading($0) == "Still" ? "Still" : "\(Self.speedReading($0).dropLast()) times the usual speed" })
                                .frame(width: 150)
                                .tip("Drag to the left end to hold the backdrop still. Double-click for the usual speed.")
                        }
                    }

                    // What used to be the editor's Capture tab (Ben, 22 Dec 2026).
                    SettingsSection("Capture") {
                        SettingsRow("Take a screenshot",
                                    recorder.problem ?? (recorder.isRecording
                                        ? "Press the keys you want to use. Escape leaves it as it is."
                                        : "Works from any app. Then drag over what you want; Escape cancels.")) {
                            HStack(spacing: 8) {
                                if recorder.isRecording {
                                    Text("Press new keys…")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(theme.accent)
                                    Button("Cancel") { recorder.stop() }
                                        .tip("Keep \(ChromeKeyCaps.spoken(preferences.captureHotKey.label))")
                                } else {
                                    ChromeKeyCaps(shortcut: preferences.captureHotKey.label)
                                    Button("Change…") { recorder.start() }
                                        .tip("Choose different keys for taking a screenshot")
                                    if preferences.captureHotKey != .standard {
                                        Button("Reset") { recorder.reset() }
                                            .tip("Go back to \(ChromeKeyCaps.spoken(HotKey.standard.label))")
                                    }
                                }
                            }
                            // The words on the left wrap; the keys and buttons never squeeze.
                            .fixedSize()
                        }
                        SettingsToggle("Snap to windows",
                                       "Selecting around a window captures just the window, without the desktop behind it.",
                                       isOn: $model.snapsToWindows)
                    }

                    SettingsSection("History") {
                        SettingsRow(history.entries.isEmpty ? "No screenshots kept yet"
                                    : history.entries.count == 1 ? "1 recent screenshot kept"
                                    : "\(history.entries.count) recent screenshots kept",
                                    "The last \(History.limit) are kept on this Mac so you can copy or edit them again.") {
                            Button("Clear all…") { confirmsClear = true }
                                .disabled(history.entries.isEmpty)
                                .tip("Remove every recent screenshot")
                        }
                    }

                    SettingsSection("Welcome screens") {
                        SettingsToggle("Show them the next time Wavesnap opens",
                                       "Choosing a look and learning the shortcut, as on first launch. Switches itself off once you have been through them.",
                                       isOn: $model.welcomesOnNextLaunch)
                        SettingsRow("Show them now", "Closes Settings and starts the welcome screens straight away.") {
                            Button("Show now") {
                                preferences.isShowing = false
                                model.showsOnboarding = true
                            }
                            .tip("Go through choosing a look and the shortcut again")
                        }
                    }
                }
                .padding(22)
            }
        }
        .tint(theme.accent)
        // Switching the sound on plays it, so it's clear what will be heard.
        .onChange(of: preferences.playsSound) { _, on in
            if on { preferences.playCaptureSound() }
        }
        .onChange(of: preferences.captureSound) { _, _ in preferences.playCaptureSound() }
        .onDisappear { recorder.stop() }
        .confirmationDialog(History.clearTitle, isPresented: $confirmsClear) {
            Button("Clear All", role: .destructive) { history.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(History.clearDetail)
        }
        .confirmationDialog("Stop sharing every link?", isPresented: $confirmsStop) {
            Button("Stop Sharing", role: .destructive) { model.stopSharing(nil) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The links stop working for everyone who has them. Your screenshots here are not affected.")
        }
        .confirmationDialog("Disconnect \(leaving?.name ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } },
                            presenting: leaving) { service in
            Button("Disconnect") { Task { await Sharing.shared.disconnect(service) } }
            Button("Cancel", role: .cancel) {}
        } message: { service in
            Text("Links you have already shared keep working. To stop them, choose Stop all first.")
        }
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                // Keeps a row's hover highlight inside the card's rounded corners.
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.07)).allowsHitTesting(false))
        }
    }
}

/// A title, a line saying what it does, and a control at the right.
private struct SettingsRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var control: Control

    init(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control
                .buttonStyle(SettingsButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.leading, 14)
        }
    }
}

private struct SettingsToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, _ detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    @State private var hovered = false

    var body: some View {
        SettingsRow(title, detail) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(MonoSwitchStyle(lifted: hovered))
                .accessibilityHint(detail)
        }
        // The whole row switches it, not only the small switch at the end, so the whole row
        // answers the pointer: a faint wash, and the switch a touch brighter.
        .background(.white.opacity(hovered ? 0.045 : 0))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(SettingsHover.ease(hovered), value: hovered)
        .onTapGesture { isOn.toggle() }
        .tip(isOn ? "On. Click to turn off." : "Off. Click to turn on.")
    }
}

/// A switch in the window's own colours: the accent with a dark knob when on.
private struct MonoSwitchStyle: ToggleStyle {
    /// The pointer is on the switch's row.
    var lifted = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { configuration.isOn.toggle() }
        } label: {
            Capsule()
                .fill(configuration.isOn ? theme.accent : Color.white.opacity(lifted ? 0.26 : 0.16))
                .frame(width: 36, height: 22)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? theme.onAccent : Color.white.opacity(0.8))
                        .frame(width: 18, height: 18)
                        .padding(2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .chromeFocusRing(Capsule())
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// Hover in Settings is kept quiet: it eases in quickly and out a little slower, like the
/// buttons on the waiting screen.
private enum SettingsHover {
    static func ease(_ arriving: Bool) -> Animation { .easeInOut(duration: arriving ? 0.18 : 0.3) }
}

/// The small buttons at the end of a Settings row ("Choose…", "Change…", "Clear all…"): white
/// words on a faint plate that brightens under the pointer.
private struct SettingsButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.system(size: 13))
                // White, not the accent: the accent is kept for what is switched on (Ben, 22 Dec 2026).
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minWidth: 24, minHeight: 24)
                .background(.white.opacity(configuration.isPressed ? 0.2 : hovered && isEnabled ? 0.14 : 0.07), in: shape)
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovered = $0 }
                .animation(SettingsHover.ease(hovered), value: hovered)
                // The keyboard focus ring follows the plate.
                .contentShape(.focusEffect, shape)
        }
    }
}
