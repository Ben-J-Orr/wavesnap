import AppKit
import MetalKit
import simd
import SwiftUI

/// The colour the waiting window's backdrop has drifted to, for the window to dye itself with
/// (Ben, 22 Dec 2026: the accent in Settings should follow the rolling background). It is
/// refreshed only when the colour has visibly moved on, a few times a second at most, so the
/// window isn't redrawn for every frame of the backdrop.
@Observable
final class IdleDrift {
    static let shared = IdleDrift()

    /// Nil while no backdrop is drifting: the window then takes the chosen palette's colour.
    private(set) var glow: SIMD3<Float>?

    @ObservationIgnored private var reported = CACurrentMediaTime()

    func report(_ colour: SIMD3<Float>) {
        if let glow {
            let moved = simd_length(colour - glow)
            let now = CACurrentMediaTime()
            // Small steps often, never more than eight a second; the window eases between them.
            guard moved > 0.004, now - reported > 0.12 || moved > 0.2 else { return }
            reported = now
        }
        glow = colour
    }

    func clear() {
        if glow != nil { glow = nil }
    }
}

/// The waves, moving. Used behind the empty window; the editor uses still frames instead so
/// what you see is exactly what gets exported.
struct WaveView: NSViewRepresentable {
    var look: Look
    /// Drifts through the palettes' colours (see `ColourDrift`), starting from the look's own.
    var driftsColour = false
    /// Times its designed speed, for the motion and the colour drift alike; 0 holds it still.
    var speed = 1.0

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: WaveRenderer.shared?.device)
        view.colorPixelFormat = WaveRenderer.pixelFormat
        view.colorspace = Pixels.sRGB
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        context.coordinator.look = look
        context.coordinator.driftsColour = driftsColour
        context.coordinator.speed = speed
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
        }
        return view
    }

    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        if coordinator.driftsColour { IdleDrift.shared.clear() }
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.look = look
        context.coordinator.driftsColour = driftsColour
        context.coordinator.speed = speed
        if view.isPaused { view.needsDisplay = true }
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var look = Look() {
            // A newly chosen palette is shown as it is, and the round starts again from it.
            didSet { if look.palette != oldValue.palette { drifted = 0 } }
        }
        var driftsColour = false
        var speed = 1.0
        /// Seconds of motion and of colour drift so far, counted at the speed of the moment.
        private var travelled = 0.0
        private var drifted = 0.0
        private var last = CACurrentMediaTime()

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let renderer = WaveRenderer.shared,
                  let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let buffer = renderer.makeCommandBuffer() else { return }
            let now = CACurrentMediaTime()
            // A long gap means the window was out of sight; it carries on from where it was.
            let step = min(now - last, 0.1) * speed
            last = now
            if !view.isPaused {
                travelled += step
                drifted += step
            }
            let moving = Float(travelled) * 0.5
            var uniforms = look.uniforms(width: Int(view.drawableSize.width),
                                         height: Int(view.drawableSize.height),
                                         grainCell: 2, time: look.phase + moving)
            // Standing still under Reduce Motion, it keeps the palette's own colours too.
            if driftsColour, !view.isPaused {
                let colours = ColourDrift.colours(from: look.palette, at: drifted)
                uniforms.crest = SIMD4(colours.crest, 1)
                uniforms.glow = SIMD4(colours.glow, 1)
                uniforms.base = SIMD4(colours.base, 1)
                IdleDrift.shared.report(colours.glow)
            }
            renderer.draw(uniforms, pass: pass, in: buffer)
            buffer.present(drawable)
            buffer.commit()
        }
    }
}
