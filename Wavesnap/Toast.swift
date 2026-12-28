import AppKit
import SwiftUI

/// The small preview that slides into the corner of the screen after an instant-copy capture.
/// It never takes focus. Clicking it opens the editor; left alone, it goes away by itself.
@MainActor
final class Toast {
    private var panel: NSPanel?
    private var timer: Task<Void, Never>?

    /// `palette` is the backdrop the picture was dressed with: the preview is dyed to match, as the
    /// window is.
    func show(image: CGImage, message: String = "Copied to clipboard", palette: Palette, on screen: NSScreen?, onClick: @escaping () -> Void) {
        close()

        let view = ToastView(
            image: image,
            message: message,
            theme: Theme(palette: palette),
            onClick: { [weak self] in
                self?.close()
                onClick()
            },
            onHover: { [weak self] inside in
                if inside { self?.timer?.cancel() } else { self?.dismiss(after: 2) }
            })
        let host = FirstClickHostingView(rootView: view)
        let size = host.fittingSize

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        // Bottom-right corner; the view carries its own margin for the shadow.
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let resting = CGPoint(x: area.maxX - size.width, y: area.minY)
        // It rises into place as it fades in; with Reduce Motion on it only fades.
        let rise: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 14
        panel.setFrameOrigin(CGPoint(x: resting.x, y: resting.y - rise))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(resting)
        }
        self.panel = panel
        dismiss(after: 4.5)
    }

    private func dismiss(after seconds: Double) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, let panel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    if self.panel === panel { self.close() }
                }
            })
        }
    }

    private func close() {
        timer?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Lets the first click land on the toast even though Wavesnap isn't the active app.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct ToastView: View {
    let image: CGImage
    var message = "Copied to clipboard"
    let theme: Theme
    let onClick: () -> Void
    let onHover: (Bool) -> Void
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 10) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(maxWidth: 236, maxHeight: 150)

            // What happened on the left, what a click does on the right.
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.accent)
                Text(message)
                    .fontWeight(.medium)
                    .fixedSize()
                Spacer(minLength: 6)
                HStack(spacing: 3) {
                    Text("Edit")
                        .fontWeight(.medium)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 22)
                // Under the pointer it becomes the main button, as Copy is in the window.
                .foregroundStyle(hovered ? theme.onAccent : .white)
                .background(hovered ? theme.accent : .white.opacity(0.12), in: Capsule())
            }
            .font(.system(size: 12))
            .foregroundStyle(.white)
            .padding(.leading, 2)
        }
        .padding(10)
        .frame(width: 256)
        .background(theme.tray, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hovered ? theme.accent.opacity(0.6) : .white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: onClick)
        .onHover { inside in
            hovered = inside
            onHover(inside)
        }
        .padding(24)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Screenshot copied to the clipboard")
        .accessibilityHint("Click to edit it in Wavesnap")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onClick)
    }
}
