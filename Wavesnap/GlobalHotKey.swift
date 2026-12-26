import AppKit
import Carbon.HIToolbox
import Observation

/// A keyboard shortcut that fires in whichever app is in front, for as long as Wavesnap is running.
/// The system hands the keypress to Wavesnap instead of the front app, so the front app never sees it.
final class GlobalHotKey {
    /// The capture shortcut as it is written on screen, "⇧⌘S" unless it was changed in Settings.
    @MainActor static var captureLabel: String { Preferences.shared.captureHotKey.label }

    private(set) var status: OSStatus = noErr
    var isRegistered: Bool { status == noErr }

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        var hotKey: EventHotKeyRef?
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { hotKey.action() }
            return noErr
        }, 1, &spec, pointer, &handler)

        if installed == noErr {
            let id = EventHotKeyID(signature: OSType(0x5756_5350), id: 1)   // 'WVSP'
            status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        } else {
            status = installed
        }
        self.handler = handler
        self.hotKey = hotKey
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// The capture shortcut while it is live: pressing it in any app starts a capture.
@MainActor
final class CaptureHotKey {
    static let shared = CaptureHotKey()

    private var registered: GlobalHotKey?

    /// Makes `hotKey` the live shortcut. False when the system won't hand it over, in which case
    /// no shortcut is live until this is called again.
    @discardableResult
    func use(_ hotKey: HotKey) -> Bool {
        registered = nil
        let new = GlobalHotKey(keyCode: hotKey.keyCode, modifiers: hotKey.modifiers) {
            MainActor.assumeIsolated { AppModel.shared.capture() }
        }
        NSLog("Wavesnap: capture shortcut %@ (status %d)", new.isRegistered ? "registered" : "not registered", new.status)
        guard new.isRegistered else { return false }
        registered = new
        return true
    }

    /// Lets the keys go, so they can be pressed in Settings without starting a capture.
    func pause() {
        registered = nil
    }

    /// Puts the chosen shortcut back after `pause()`.
    @discardableResult
    func resume() -> Bool {
        use(Preferences.shared.captureHotKey)
    }
}

/// Listens for the next key press in Settings and makes it the capture shortcut.
@Observable @MainActor
final class HotKeyRecorder {
    private(set) var isRecording = false
    /// Why the last keys pressed were turned down.
    private(set) var problem: String?

    @ObservationIgnored private var monitor: Any?

    func start() {
        guard !isRecording else { return }
        isRecording = true
        problem = nil
        CaptureHotKey.shared.pause()
        // Every key press is taken here while recording, so Return and Escape don't close Settings.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.pressed(event) }
            return nil
        }
    }

    /// Stops listening and leaves the shortcut as it was.
    func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        problem = nil
        CaptureHotKey.shared.resume()
    }

    func reset() {
        stop()
        Preferences.shared.captureHotKey = .standard
        CaptureHotKey.shared.resume()
    }

    private func pressed(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hotKey = HotKey(keyCode: event.keyCode, flags: flags)
        if event.keyCode == UInt16(kVK_Escape), hotKey.modifiers == 0 {
            stop()
        } else if let problem = hotKey.problem {
            self.problem = problem
        } else if CaptureHotKey.shared.use(hotKey) {
            Preferences.shared.captureHotKey = hotKey
            stop()
        } else {
            problem = "\(hotKey.label) is taken by another app. Try different keys."
        }
    }
}
