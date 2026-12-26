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
            }
            // The only thing that can be undone is deleting a screenshot from the history.
            CommandGroup(replacing: .undoRedo) {
                Button(History.shared.discarded.isEmpty ? "Undo" : "Undo Delete Screenshot") { model.undoDelete() }
                    .keyboardShortcut("z")
                    .disabled(History.shared.discarded.isEmpty)
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Copy Image") { model.copy() }
                    .keyboardShortcut("c")
                    .disabled(model.shot == nil)
                Button("Paste Screenshot") { model.paste() }
                    .keyboardShortcut("v")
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
        NSApp.applicationIconImage = Self.dockIcon()
        menuBar = MenuBar()

        // Wavesnap keeps running with its window closed so this shortcut stays available.
        MainActor.assumeIsolated {
            ControlClick.install()
            if !CaptureHotKey.shared.resume() {
                AppModel.shared.note("\(GlobalHotKey.captureLabel) is taken by another app, so it won't capture")
            }
        }
    }

    /// Stay running with the window closed, so the capture shortcut keeps working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A screenshot taken a moment before quitting is still being written to the history.
    func applicationWillTerminate(_ notification: Notification) {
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

    /// The Dock icon is a tile of the waves themselves, drawn at launch.
    private static func dockIcon() -> NSImage? {
        let side = 512
        var look = Look()
        look.phase = 3.4
        look.angle = 4.0
        guard let waves = WaveRenderer.shared?.image(
            width: side, height: side, uniforms: look.uniforms(width: side, height: side, grainCell: 1))
        else { return nil }
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        let tile = NSRect(x: 50, y: 50, width: 412, height: 412)
        NSBezierPath(roundedRect: tile, xRadius: 92, yRadius: 92).addClip()
        NSGraphicsContext.current?.cgContext.draw(waves, in: tile)
        image.unlockFocus()
        return image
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
