import Foundation

/// The sound played when a screenshot is taken. Wavesnap's own sounds are worked out from a
/// little arithmetic when first played, so there are no sound files to ship; "Mac camera" is the
/// Mac's own screenshot sound.
enum CaptureSound: String, CaseIterable, Identifiable {
    case snap, shutter, tick, knock, pop, drop, blip, chime, glass, marimba, sparkle, swoosh, camera

    var id: String { rawValue }

    var title: String {
        switch self {
        case .snap: "Snap"
        case .shutter: "Shutter"
        case .tick: "Tick"
        case .knock: "Knock"
        case .pop: "Pop"
        case .drop: "Drop"
        case .blip: "Blip"
        case .chime: "Chime"
        case .glass: "Glass"
        case .marimba: "Marimba"
        case .sparkle: "Sparkle"
        case .swoosh: "Swoosh"
        case .camera: "Mac camera"
        }
    }

    static let sampleRate = 44_100.0

    /// The sound as samples between -1 and 1, or nothing for the Mac's own sound.
    var samples: [Float] {
        switch self {
        case .snap:
            // A shutter: two short hisses, the second softer and with a low thump under it.
            var noise = Noise()
            return Self.render(seconds: 0.16) { t in
                let hiss = noise.next()
                var value = hiss * 0.5 * Self.decay(t, 0.006)
                if t >= 0.045 {
                    let later = t - 0.045
                    value += hiss * 0.32 * Self.decay(later, 0.011)
                    value += sin(2 * .pi * 170 * later) * 0.34 * Self.decay(later, 0.03)
                }
                return value
            }
        case .pop:
            // A bubble: one note that drops quickly as it fades.
            var phase = 0.0
            return Self.render(seconds: 0.16) { t in
                let pitch = 170 + 380 * exp(-t / 0.02)
                phase += 2 * .pi * pitch / Self.sampleRate
                return sin(phase) * 0.62 * Self.decay(t, 0.036)
            }
        case .chime:
            // A small bell: a note, its fifth and its octave ringing out.
            return Self.render(seconds: 0.7) { t in
                let ring = sin(2 * .pi * 1318.5 * t) * 0.42 + sin(2 * .pi * 1975.5 * t) * 0.2
                    + sin(2 * .pi * 2637 * t) * 0.09
                return ring * Self.decay(t, 0.15)
            }
        case .tick:
            // A tap on wood: very short and dry.
            return Self.render(seconds: 0.07) { t in
                (sin(2 * .pi * 2100 * t) * 0.42 + sin(2 * .pi * 3150 * t) * 0.16) * Self.decay(t, 0.009)
            }
        case .shutter:
            // A camera's shutter: a sharp click as it opens, then a fuller clack as it closes.
            var noise = Noise()
            var band = Band()
            return Self.render(seconds: 0.2) { t in
                let later = t - 0.075
                let strikes = Self.decay(t, 0.004) * 0.7 + (later >= 0 ? Self.decay(later, 0.006) : 0)
                let click = band.pass(noise.white(), at: 3200, q: 1.2) * strikes
                let opening = Self.wave(950, t) * 0.25 * Self.decay(t, 0.012)
                guard later >= 0 else { return click + opening }
                let closing = (Self.wave(680, later) * 0.4 + Self.wave(1240, later) * 0.2) * Self.decay(later, 0.018)
                return click + opening + closing
            }
        case .knock:
            // A knuckle on a table: a low thump with a little tap on top.
            var phase = 0.0
            var noise = Noise()
            var band = Band()
            return Self.render(seconds: 0.2) { t in
                let pitch = 160 + 120 * exp(-t / 0.015)
                phase += 2 * .pi * pitch / Self.sampleRate
                let thump = (sin(phase) + sin(2 * phase) * 0.3) * Self.decay(t, 0.045)
                let tap = band.pass(noise.white(), at: 1100, q: 2) * 0.6 * Self.decay(t, 0.004)
                return thump + tap
            }
        case .drop:
            // A drop of water: one note that climbs quickly as it fades.
            var phase = 0.0
            return Self.render(seconds: 0.2) { t in
                let pitch = 520 + 1250 * (1 - exp(-t / 0.035))
                phase += 2 * .pi * pitch / Self.sampleRate
                return sin(phase) * min(1, t / 0.004) * Self.decay(t, 0.05)
            }
        case .blip:
            // Two soft notes, the second a fifth above the first.
            return Self.render(seconds: 0.26) { t in
                Self.note(t, start: 0, pitch: 784, fade: 0.035) * 0.8
                    + Self.note(t, start: 0.07, pitch: 1174.7, fade: 0.06)
            }
        case .glass:
            // A fingernail on a wine glass: high notes that don't quite agree, and a tiny tap.
            var noise = Noise()
            return Self.render(seconds: 0.5) { t in
                let low = Self.wave(2093, t) * 0.5 * Self.decay(t, 0.11)
                let middle = Self.wave(3340, t) * 0.3 * Self.decay(t, 0.07)
                let high = Self.wave(5270, t) * 0.16 * Self.decay(t, 0.04) + Self.wave(7410, t) * 0.08 * Self.decay(t, 0.02)
                return low + middle + high + noise.next() * 0.25 * Self.decay(t, 0.0015)
            }
        case .marimba:
            // A wooden bar struck with a soft mallet: a warm note with a bright start.
            return Self.render(seconds: 0.45) { t in
                let bar = Self.wave(523.25, t) * 0.6 * Self.decay(t, 0.11)
                let strike = Self.wave(2093, t) * 0.22 * Self.decay(t, 0.03) + Self.wave(5233, t) * 0.08 * Self.decay(t, 0.008)
                return bar + strike
            }
        case .sparkle:
            // Three quick high notes going up.
            return Self.render(seconds: 0.5) { t in
                let first = Self.note(t, start: 0, pitch: 1568, fade: 0.08) * 0.7
                let second = Self.note(t, start: 0.05, pitch: 2093, fade: 0.09) * 0.8
                return first + second + Self.note(t, start: 0.1, pitch: 2637, fade: 0.11)
            }
        case .swoosh:
            // A breath of air that rises as it passes.
            var noise = Noise()
            var band = Band()
            return Self.render(seconds: 0.28) { t in
                let along = t / 0.28
                let swell = pow(sin(.pi * along), 2)
                return band.pass(noise.white(), at: 500 * pow(12, along), q: 1.6) * swell
            }
        case .camera:
            return []
        }
    }

    /// The samples as a sound file (WAV, one channel, 16 bits), or nothing for the Mac's own sound.
    var wav: Data? {
        let samples = samples
        guard !samples.isEmpty else { return nil }
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16))
        put(UInt16(1)); put(UInt16(1))                                   // plain samples, one channel
        put(UInt32(Self.sampleRate)); put(UInt32(Self.sampleRate) * 2)   // samples and bytes a second
        put(UInt16(2)); put(UInt16(16))                                  // bytes and bits a sample
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        for sample in samples {
            put(Int16((max(-1, min(1, sample)) * 32_767).rounded()))
        }
        return data
    }

    /// Fades in over the first two thousandths of a second, so nothing starts with a crack, and
    /// out over the last hundredth, so nothing is cut off.
    /// Every sound comes out equally loud at its loudest point.
    private static func render(seconds: Double, _ wave: (Double) -> Double) -> [Float] {
        let count = Int(seconds * sampleRate)
        let raw = (0..<count).map { index -> Double in
            let t = Double(index) / sampleRate
            let edge = min(1, t / 0.002) * min(1, (seconds - t) / 0.01)
            return wave(t) * edge
        }
        let peak = raw.map(abs).max() ?? 0
        guard peak > 0 else { return raw.map { _ in 0 } }
        return raw.map { Float($0 / peak * loudest) }
    }

    private static let loudest = 0.7

    private static func decay(_ t: Double, _ time: Double) -> Double { exp(-t / time) }

    private static func wave(_ pitch: Double, _ t: Double) -> Double { sin(2 * .pi * pitch * t) }

    /// One soft note that begins at `start` and dies away over about `fade` seconds.
    private static func note(_ t: Double, start: Double, pitch: Double, fade: Double) -> Double {
        let since = t - start
        guard since >= 0 else { return 0 }
        return (wave(pitch, since) + wave(pitch * 2, since) * 0.25) * min(1, since / 0.004) * decay(since, fade)
    }

    /// Lets through the part of a sound around one pitch, so hiss can be given a pitch of its own.
    private struct Band {
        private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        mutating func pass(_ x: Double, at pitch: Double, q: Double) -> Double {
            let w = 2 * Double.pi * pitch / CaptureSound.sampleRate
            let alpha = sin(w) / (2 * q)
            let y = (alpha * (x - x2) + 2 * cos(w) * y1 - (1 - alpha) * y2) / (1 + alpha)
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    /// Hiss that comes out the same every time.
    private struct Noise {
        private var state: UInt32 = 0x2545_F491
        private var last = 0.0

        /// Plain hiss.
        mutating func white() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / Double(1 << 24) * 2 - 1
        }

        /// Bright hiss.
        mutating func next() -> Double {
            let value = white()
            // The difference between neighbours keeps the bright part of the hiss.
            defer { last = value }
            return (value - last) * 0.5
        }
    }
}
