import AppKit
import Observation

/// The choices on the Settings screen that aren't about how a picture looks: sound, where files
/// are saved, and how saving behaves. Remembered between launches.
@Observable @MainActor
final class Preferences {
    static let shared = Preferences(defaults: .standard)

    /// Play the camera sound when a screenshot is taken.
    var playsSound: Bool { didSet { defaults.set(playsSound, forKey: "playsSound") } }
    /// Which sound that is.
    var captureSound: CaptureSound {
        didSet {
            defaults.set(captureSound.rawValue, forKey: "captureSound")
            sound = nil
        }
    }
    /// The keys that start a capture from any app.
    var captureHotKey: HotKey {
        didSet {
            defaults.set(Int(captureHotKey.keyCode), forKey: "captureKeyCode")
            defaults.set(Int(captureHotKey.modifiers), forKey: "captureKeyModifiers")
        }
    }
    /// Save (⌘S) writes straight into `saveFolder` instead of asking where each time.
    var savesWithoutAsking: Bool { didSet { defaults.set(savesWithoutAsking, forKey: "savesWithoutAsking") } }
    /// What saved, dragged and shared files are, how big, and what they are called.
    var fileKind: FileKind { didSet { defaults.set(fileKind.rawValue, forKey: "fileKind") } }
    var halvesFiles: Bool { didSet { defaults.set(halvesFiles, forKey: "halvesFiles") } }
    var namePattern: String { didSet { defaults.set(namePattern, forKey: "namePattern") } }
    /// The whole screen is kept behind each capture, so it can be cropped wider later.
    var keepsWholeScreen: Bool { didSet { defaults.set(keepsWholeScreen, forKey: "keepsWholeScreen") } }
    /// Every screenshot is also saved into `saveFolder` as soon as it is taken.
    var savesEveryCapture: Bool { didSet { defaults.set(savesEveryCapture, forKey: "savesEveryCapture") } }
    /// Where saved screenshots go.
    var saveFolder: URL { didSet { defaults.set(saveFolder.path, forKey: "saveFolder") } }
    /// Whether the Settings screen is open in the main window.
    /// How lively the waiting window's backdrop is, 0 to 1: still at 0, as designed at a half.
    var idleMotion: Double {
        didSet { defaults.set(min(max(idleMotion, 0), 1), forKey: "idleMotion") }
    }
    static let standardIdleMotion = 0.5

    /// How many times its designed speed the waiting backdrop moves and changes colour at:
    /// 0 at the slider's start, 1 half way, 4 at its end.
    nonisolated static func idleSpeed(_ motion: Double) -> Double {
        let amount = min(max(motion, 0), 1) * 2
        return amount * amount
    }
    var idleSpeed: Double { Self.idleSpeed(idleMotion) }

    var isShowing = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var sound: NSSound?

    static var defaultFolder: URL {
        (FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures"))
            .appendingPathComponent("Wavesnap", isDirectory: true)
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        playsSound = defaults.object(forKey: "playsSound") as? Bool ?? true
        captureSound = defaults.string(forKey: "captureSound").flatMap(CaptureSound.init) ?? .snap
        // Keys that were stored but can no longer be used fall back to the usual ones.
        if let code = defaults.object(forKey: "captureKeyCode") as? Int,
           let modifiers = defaults.object(forKey: "captureKeyModifiers") as? Int,
           let code = UInt32(exactly: code), let modifiers = UInt32(exactly: modifiers),
           HotKey(keyCode: code, modifiers: modifiers).problem == nil {
            captureHotKey = HotKey(keyCode: code, modifiers: modifiers)
        } else {
            captureHotKey = .standard
        }
        savesWithoutAsking = defaults.object(forKey: "savesWithoutAsking") as? Bool ?? false
        idleMotion = min(max(defaults.object(forKey: "idleMotion") as? Double ?? Self.standardIdleMotion, 0), 1)
        savesEveryCapture = defaults.object(forKey: "savesEveryCapture") as? Bool ?? false
        fileKind = defaults.string(forKey: "fileKind").flatMap(FileKind.init) ?? .png
        halvesFiles = defaults.object(forKey: "halvesFiles") as? Bool ?? false
        namePattern = defaults.string(forKey: "namePattern") ?? FileNames.standard
        keepsWholeScreen = defaults.object(forKey: "keepsWholeScreen") as? Bool ?? true
        if let path = defaults.string(forKey: "saveFolder"), !path.isEmpty {
            saveFolder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            saveFolder = Self.defaultFolder
        }
    }

    /// What the Save button's tooltip says, which depends on "Save without asking".
    var saveHelp: String {
        savesWithoutAsking ? "Save the finished picture to \(folderLabel) (⌘S)"
                           : "Save the finished picture as a \(fileKind.rawValue) file (⌘S)"
    }

    func fileName(date: Date = Date(), look: String) -> String {
        FileNames.name(namePattern, date: date, look: look) + "." + fileKind.ending
    }

    /// The finished picture as a file of the chosen kind and size.
    func file(_ image: CGImage, dpi: Double) -> Data? {
        guard halvesFiles else { return Pixels.encode(image, dpi: dpi, as: fileKind) }
        let half = Pixels.downscaled(image, maxSide: (CGFloat(max(image.width, image.height)) / 2).rounded())
        return Pixels.encode(half, dpi: max(dpi / 2, 72), as: fileKind)
    }

    /// The save folder as people write it: "~/Pictures/Wavesnap".
    var folderLabel: String {
        (saveFolder.path as NSString).abbreviatingWithTildeInPath
    }

    /// How wide and tall the Settings card may be in a window of the given size: about three
    /// fifths of the width (between 460 and 760 points) and all the height but a margin.
    nonisolated static func cardLimit(in window: CGSize) -> CGSize {
        CGSize(width: min(max(window.width * 0.62, 460), 760, max(window.width - 48, 320)),
               height: max(window.height - 48, 200))
    }

    // MARK: Sound

    func playCaptureSound() {
        guard playsSound else { return }
        if sound == nil {
            if let wav = captureSound.wav {
                sound = NSSound(data: wav)
            } else {
                // The Mac's own screenshot sound, when it is where it has long been; a system sound otherwise.
                let system = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
                sound = NSSound(contentsOf: system, byReference: true) ?? NSSound(named: "Tink")
            }
        }
        sound?.stop()
        sound?.play()
    }

    // MARK: Saving

    /// A name in `folder` that nothing has yet: "Shot.png", then "Shot 2.png", "Shot 3.png"…
    nonisolated static func freeURL(for name: String, in folder: URL, exists: (URL) -> Bool) -> URL {
        let first = folder.appendingPathComponent(name)
        guard exists(first) else { return first }
        let stem = first.deletingPathExtension().lastPathComponent, ext = first.pathExtension
        var number = 2
        while true {
            let next = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            if !exists(next) { return next }
            number += 1
        }
    }

    /// Writes a file into the save folder, making the folder if needed and never replacing a file.
    @discardableResult
    func write(_ data: Data, named name: String) throws -> URL {
        try FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
        let url = Self.freeURL(for: name, in: saveFolder) { FileManager.default.fileExists(atPath: $0.path) }
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where Wavesnap saves screenshots"
        panel.directoryURL = FileManager.default.fileExists(atPath: saveFolder.path) ? saveFolder : saveFolder.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { saveFolder = url }
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(saveFolder)
    }
}
