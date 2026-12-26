import AppKit
import SwiftUI

extension View {
    /// A tooltip that fades in and out (Ben, 22 Dec 2026). It stands in for `.help`, whose
    /// tooltip appears in one frame, and still tells VoiceOver what the control does.
    func tip(_ text: String) -> some View {
        modifier(TipModifier(text: text))
    }
}

private struct TipModifier: ViewModifier {
    let text: String
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside {
                    TipCenter.shared.pointerEntered(id, text: text)
                } else {
                    TipCenter.shared.pointerLeft(id)
                }
            }
            .onChange(of: text) { _, text in TipCenter.shared.textChanged(id, to: text) }
            .onDisappear { TipCenter.shared.pointerLeft(id) }
            .accessibilityHint(text)
    }
}

/// Shows one tooltip at a time in a small window of its own, so it is never cut off by the
/// view it belongs to, the title bar or the edge of the app's window.
@MainActor
private final class TipCenter {
    static let shared = TipCenter()

    /// How long the pointer rests before a tip appears, and how soon the next one follows
    /// when the pointer moves straight from one control to another.
    private static let wait = 0.7
    private static let waitAfterAnother = 0.03
    private static let fadeIn = 0.16
    private static let fadeOut = 0.13
    private static let widest: CGFloat = 260

    private var waiting: (id: UUID, work: DispatchWorkItem)?
    private var showing: UUID?
    private var lastSeen = Date.distantPast
    /// Goes up with every show and hide, so a fade that was overtaken doesn't close the window.
    private var turn = 0
    private var panel: NSPanel?
    private var watchers: [Any] = []

    func pointerEntered(_ id: UUID, text: String) {
        waiting?.work.cancel()
        let soon = showing != nil || Date().timeIntervalSince(lastSeen) < 0.4
        let work = DispatchWorkItem { [weak self] in self?.show(id, text: text) }
        waiting = (id, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? Self.waitAfterAnother : Self.wait), execute: work)
    }

    func pointerLeft(_ id: UUID) {
        if waiting?.id == id {
            waiting?.work.cancel()
            waiting = nil
        }
        if showing == id { hide() }
    }

    /// A control's tip can change while the pointer is on it (History's says "Show", then "Hide").
    func textChanged(_ id: UUID, to text: String) {
        if showing == id { hide() }
    }

    private func show(_ id: UUID, text: String) {
        waiting = nil
        guard NSApp.isActive, !text.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
        watch()

        let font = NSFont.systemFont(ofSize: 12)
        let line = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
        let width = min(line, Self.widest)

        let panel = panel ?? makePanel()
        self.panel = panel
        let host = NSHostingView(rootView: TipBubble(text: text, width: width,
                                                     fill: Theme(glow: IdleDrift.shared.glow ?? AppModel.shared.look.palette.glow).tray))
        let size = host.fittingSize
        panel.contentView = host

        // Under the pointer and a little to the right, like the system's, and kept on screen.
        let pointer = NSEvent.mouseLocation
        // The bubble sits 10 points inside its window, which is the room its shadow takes.
        var origin = CGPoint(x: pointer.x + 2 - 10, y: pointer.y - 20 - size.height + 10)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let room = screen.visibleFrame.insetBy(dx: 6, dy: 6)
            origin.x = max(min(origin.x, room.maxX - size.width), room.minX)
            if origin.y < room.minY { origin.y = pointer.y + 14 }
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)

        turn += 1
        showing = id
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeIn
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func hide(quickly: Bool = false) {
        waiting?.work.cancel()
        waiting = nil
        guard showing != nil, let panel else { return }
        showing = nil
        lastSeen = Date()
        turn += 1
        let mine = turn
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = quickly ? 0.1 : Self.fadeOut
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                if self.turn == mine { panel.orderOut(nil) }
            }
        })
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        // A tip that is still fading when a screenshot starts must never be in the screenshot.
        panel.sharingType = .none
        return panel
    }

    /// A click, a key or a scroll puts the tip away, as does leaving the app.
    private func watch() {
        guard watchers.isEmpty else { return }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel],
                                                          handler: { [weak self] event in
            MainActor.assumeIsolated { self?.hide(quickly: true) }
            return event
        }) {
            watchers.append(monitor)
        }
        watchers.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(quickly: true) }
        })
    }
}

/// The tip itself: small white words on the window's own dark colour.
private struct TipBubble: View {
    let text: String
    let width: CGFloat
    let fill: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.92))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            // Room for the shadow inside the window.
            .padding(10)
    }
}
