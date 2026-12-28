import AppKit
import SwiftUI

@main
struct WavesnapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    init() {
        CommandLineRender.runIfRequested()
    }

    var body: some Scene {
        Window("Wavesnap", id: "main") {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 720, height: 460)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showSettings() }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("Capture Area") { model.capture() }
                    .keyboardShortcut("n")
                Button("Open…") { model.open() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Close Picture") { model.closePicture() }
                    .disabled(model.shot == nil || model.showsOnboarding)
                Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w")
                Divider()
                Button("Save") { model.save() }
                    .keyboardShortcut("s")
                    .disabled(model.shot == nil)
                Button("Save As…") { model.saveAs() }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                    .disabled(model.shot == nil)
                Divider()
                // Goes to the account used last.
                Button("Share Link") { Sharing.shared.offered.first.map { model.shareLink(nil, on: $0) } }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(model.shot == nil || Sharing.shared.offered.isEmpty)
            }
            // Marks and crops in the editor; while waiting, deleting a screenshot from the history.
            CommandGroup(replacing: .undoRedo) {
                Button(model.undoName.map { "Undo \($0)" } ?? (History.shared.discarded.isEmpty ? "Undo" : "Undo Delete Screenshot")) { model.undo() }
                    .keyboardShortcut("z")
                    .disabled(model.undoName == nil && History.shared.discarded.isEmpty)
                Button(model.redoName.map { "Redo \($0)" } ?? "Redo") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(model.redoName == nil)
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Copy Image") { model.copy() }
                    .keyboardShortcut("c")
                    .disabled(model.shot == nil)
                Button("Copy Text in Picture") { model.copyText() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.shot == nil)
                Button("Paste Screenshot") { model.paste() }
                    .keyboardShortcut("v")
                Divider()
                Button("Hide Private Details") { model.hidePrivateDetails() }
                    .disabled(model.shot == nil)
            }
            CommandGroup(after: .toolbar) {
                Button(model.showsHistory ? "Hide History" : "Show History") {
                    model.showsHistory.toggle()
                    model.bringForward()
                }
                .keyboardShortcut("y")
                .disabled(!model.canShowHistory)
                Button("Shuffle Backdrop") { model.look.shuffle() }
                    .keyboardShortcut("r")
                Divider()
                Button("Zoom In") { model.changeZoom { $0.stepIn() } }
                    .keyboardShortcut("+")
                    .disabled(model.preview == nil || model.zoom.isClosest)
                Button("Zoom Out") { model.changeZoom { $0.stepOut() } }
                    .keyboardShortcut("-")
                    .disabled(model.preview == nil || !model.zoom.isZoomed)
                Button("Fit to Window") { model.changeZoom { $0.fitWindow() } }
                    .keyboardShortcut("0")
                    .disabled(model.preview == nil || !model.zoom.isZoomed)
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("Show Welcome") {
                    model.showsOnboarding = true
                    model.bringForward()
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBar?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // build.sh puts the icon in the app. A build made another way (Xcode) draws it here instead.
        if Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil, let icon = AppIcon.icon(side: 1024) {
            NSApp.applicationIconImage = NSImage(cgImage: icon, size: NSSize(width: 512, height: 512))
        }
        menuBar = MenuBar()
        NSApp.servicesProvider = self

        // Wavesnap keeps running with its window closed so this shortcut stays available.
        MainActor.assumeIsolated {
            ControlClick.install()
            TextKeys.install { AppModel.shared.editing.typing != nil }
            if !CaptureHotKey.shared.resume() {
                AppModel.shared.note("\(GlobalHotKey.captureLabel) is taken by another app, so it won't capture")
            }
        }
    }

    /// "Open in Wavesnap" in the Services menu of other apps and of Finder (see Info.plist).
    @objc func openInWavesnap(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        MainActor.assumeIsolated {
            if !AppModel.shared.takeIn(pasteboard) { error.pointee = "That isn't a picture Wavesnap can read." }
        }
    }

    /// Stay running with the window closed, so the capture shortcut keeps working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A screenshot taken a moment before quitting is still being written to the history.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.finishUp() }
        History.shared.settle()
        History.shared.waitUntilWritten()
    }

    /// Lets `open -a Wavesnap picture.png` and "Open With" hand a file straight to the editor.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            AppModel.shared.open(url)
            AppModel.shared.bringForward()
        }
    }
}

/// `Wavesnap --render input.png output.png [palette] [ratio] [nobalance]` dresses a file without
/// opening a window, e.g. `--render shot.png out.png ember 16:9`.
enum CommandLineRender {
    /// `Wavesnap --select` shows only the drag-to-select overlay, prints the chosen rectangle (or
    /// "cancelled") and quits. It captures nothing, so it needs no Screen Recording permission:
    /// handy for checking the overlay from a fresh build.
    private static func runSelectionOnly() -> Never {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let overlay = SelectionOverlay()
            overlay.begin { selection in
                print(selection.map { "\($0.rect)" } ?? "cancelled")
                exit(0)
            }
            app.run()
        }
        exit(0)
    }

    static func runIfRequested() {
        let arguments = CommandLine.arguments
        if arguments.contains("--select") { runSelectionOnly() }
        // `Wavesnap --iconset folder` writes the app's icon in every size, for build.sh.
        if let flag = arguments.firstIndex(of: "--iconset"), arguments.count > flag + 1 {
            exit(AppIcon.write(to: URL(fileURLWithPath: arguments[flag + 1])) ? 0 : 1)
        }
        guard let flag = arguments.firstIndex(of: "--render"), arguments.count > flag + 2 else { return }
        var look = Look()
        for option in arguments.dropFirst(flag + 3) {
            if let palette = Palette.all.first(where: { $0.id.lowercased() == option.lowercased() }) {
                look.palette = palette
            } else if let ratio = Ratio.allCases.first(where: { $0.rawValue.lowercased() == option.lowercased() }) {
                look.ratio = ratio
            } else if option.lowercased() == "nobalance" {
                look.balance = false
            }
        }
        let input = URL(fileURLWithPath: arguments[flag + 1])
        let output = URL(fileURLWithPath: arguments[flag + 2])
        guard let shot = Pixels.shot(from: input),
              let image = Composer.render(
                shot: (look.balance ? Balance.apply(to: shot.image) : nil) ?? shot.image, look: look),
              let data = Pixels.png(image, dpi: shot.dpi),
              (try? data.write(to: output)) != nil
        else {
            FileHandle.standardError.write(Data("Wavesnap: couldn't render \(input.path)\n".utf8))
            exit(1)
        }
        exit(0)
    }
}
