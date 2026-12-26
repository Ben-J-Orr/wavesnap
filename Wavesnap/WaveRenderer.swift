import CoreGraphics
import Foundation
import Metal
import simd

/// Values handed to the backdrop shader. Six float4s so the Swift and Metal layouts match exactly.
struct WaveUniforms {
    var a: SIMD4<Float>      // width, height, time, frequency
    var b: SIMD4<Float>      // distortion, chroma shift, flatness, grain
    var c: SIMD4<Float>      // grain cell size in pixels, pattern angle, style number (BackdropStyle.index), pattern zoom (1: the whole pattern fits the picture)
    var crest: SIMD4<Float>
    var glow: SIMD4<Float>
    var base: SIMD4<Float>
}

/// Draws the backdrop on the GPU, either into a live view or into an image for export.
final class WaveRenderer {
    static let shared = WaveRenderer()
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let wavesPipeline: MTLRenderPipelineState
    private let stylesPipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "wave_vertex")
            descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
            descriptor.fragmentFunction = library.makeFunction(name: "wave_fragment")
            wavesPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            descriptor.fragmentFunction = library.makeFunction(name: "style_fragment")
            stylesPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Wavesnap: backdrop shader failed to build: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
    }

    func makeCommandBuffer() -> MTLCommandBuffer? {
        queue.makeCommandBuffer()
    }

    func draw(_ uniforms: WaveUniforms, pass: MTLRenderPassDescriptor, in buffer: MTLCommandBuffer) {
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = uniforms
        // The style number picks the shader, rounded the way the shader rounds it (1...6);
        // anything else draws the waves.
        let isOtherStyle = (0.5..<6.5).contains(uniforms.c.z)
        encoder.setRenderPipelineState(isOtherStyle ? stylesPipeline : wavesPipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WaveUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Renders one still frame. `uniforms.a.xy` should already hold this width and height.
    func image(width: Int, height: Int, uniforms: WaveUniforms) -> CGImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: descriptor),
              let buffer = queue.makeCommandBuffer() else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        draw(uniforms, pass: pass, in: buffer)

        if descriptor.storageMode == .managed, let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()

        let rowBytes = width * 4
        var pixels = Data(count: rowBytes * height)
        pixels.withUnsafeMutableBytes { raw in
            guard let address = raw.baseAddress else { return }
            texture.getBytes(address, bytesPerRow: rowBytes,
                             from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: rowBytes, space: Pixels.sRGB, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)
    }

    // Two fragment functions share one set of uniforms: `wave_fragment` draws the waves and
    // `style_fragment` switches on the style number (`c.z`) for the rest. Every style mixes its
    // colours from the palette alone and lays itself out in the same aspect-corrected
    // coordinates (short side = 1), so a thumbnail and a full-size export show the same
    // picture. Phase (`a.z`) and angle (`c.y`) are the seed; everything varies smoothly with
    // phase because the live view animates it.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 a;
        float4 b;
        float4 c;
        float4 crest;
        float4 glow;
        float4 base;
    };

    struct VertexOut {
        float4 position [[position]];
    };

    vertex VertexOut wave_vertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VertexOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return out;
    }

    static float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    static float valueNoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash21(i), hash21(i + float2(1.0, 0.0)), u.x),
                   mix(hash21(i + float2(0.0, 1.0)), hash21(i + float2(1.0, 1.0)), u.x), u.y);
    }

    static float fbm(float2 p) {
        float value = 0.0;
        float amplitude = 0.5;
        for (int i = 0; i < 4; i++) {
            value += amplitude * valueNoise(p);
            p = p * 2.02 + float2(17.1, 9.2);
            amplitude *= 0.5;
        }
        return value;
    }

    static float band(float phase, float flatness) {
        float k = 1.0 + 0.5 * flatness;
        return 0.5 + 0.5 * tanh(sin(phase) * k) / tanh(k);
    }

    static float2 turn(float2 p, float angle) {
        float c = cos(angle), s = sin(angle);
        return float2(c * p.x - s * p.y, s * p.x + c * p.y);
    }

    // Aurora: two curtains, each hanging from its own wavy line. A curtain is brightest just
    // above its lower hem and trails a long way upwards, in soft streaks of uneven height.
    static float3 auroraStyle(float2 uv, constant Uniforms &u) {
        float time = u.a.z, angle = u.c.y;
        float2 p = turn(uv, 0.25 * sin(angle));
        p.x += 1.7 * cos(angle);

        float light = 0.0, core = 0.0;
        for (int i = 0; i < 2; i++) {
            float n = float(i);
            float drift = 0.13 * time + 5.7 * n;
            float hem = 0.02 + 0.40 * n
                + 0.10 * sin(p.x * (1.5 + 0.5 * n) + 1.7 * drift)
                + 0.20 * (valueNoise(float2(0.8 * p.x + drift, 3.1 * n)) - 0.5);
            // Up the picture is negative y.
            float above = hem - p.y;
            float edge = smoothstep(-0.12, 0.05, above);
            float along = p.x + 0.15 * above;
            float streaks = 0.45 + 0.55 * valueNoise(float2(7.0 * along + 2.0 * drift, 9.4 * n + 0.5));
            float reach = (0.30 - 0.06 * n) * (0.55 + 0.90 * valueNoise(float2(3.1 * along - drift, 4.2 * n + 0.5)));
            float fall = exp(-max(above, 0.0) / reach);
            light += edge * streaks * fall * (0.95 - 0.20 * n);
            core += edge * streaks * fall * fall * fall;
        }

        float3 colour = mix(u.base.rgb, u.glow.rgb, saturate(0.03 + light));
        return mix(colour, u.crest.rgb, 0.40 * saturate(core - 0.30));
    }

    // Bloom: a few big soft blobs of glow set round the picture, joined so that overlapping
    // blobs melt together instead of adding up. The first two carry a crest-coloured heart;
    // crest only ever sits on glow, so it can't grey out the background.
    static float3 bloomStyle(float2 uv, float2 extent, constant Uniforms &u) {
        float time = u.a.z, angle = u.c.y;
        float2 q = uv + 0.22 * (float2(valueNoise(1.1 * uv + float2(0.05 * time, 3.0)),
                                       valueNoise(1.1 * uv + float2(8.0, -0.05 * time))) - 0.5);

        float glow = 0.0, heart = 0.0;
        for (int i = 0; i < 4; i++) {
            float n = float(i);
            // Golden-angle spacing keeps the blobs from bunching up.
            float around = angle + 2.39996 * n + 0.6 * sin(0.21 * time + 1.7 * n);
            float reach = 0.80 + 0.30 * sin(0.17 * time + 2.3 * n);
            float2 centre = reach * extent * float2(cos(around), sin(around));
            float size = 0.40 + 0.12 * sin(0.13 * time + 4.1 * n);
            float2 d = q - centre;
            float blob = (1.0 - 0.17 * n) * exp(-dot(d, d) / (size * size));
            glow += blob * (1.0 - glow);
            if (i < 2) {
                float2 h = q - 0.78 * centre;
                heart += exp(-dot(h, h) / (0.32 * size * size));
            }
        }

        float3 colour = mix(u.base.rgb, u.glow.rgb, glow);
        return mix(colour, u.crest.rgb, 0.55 * saturate(heart) * glow);
    }

    // Height of the cloth. `p.x` runs across the folds and `p.y` along them; the folds wander
    // sideways as they go, and three sizes of fold are laid over each other.
    static float silkHeight(float2 p, float time) {
        float wander = 0.20 * sin(1.7 * p.y + 0.20 * time)
            + 0.11 * sin(3.1 * p.y - 0.13 * time + 1.3)
            + 0.30 * (valueNoise(0.8 * p + float2(0.05 * time, 2.0)) - 0.5);
        float s = p.x + wander + 0.07 * time;
        return sin(6.6 * s + 0.8 * sin(1.1 * p.y + 0.10 * time))
            + 0.45 * sin(11.3 * s + 1.6 * p.y + 1.7)
            + 0.12 * sin(19.0 * s + 2.4 * p.y + 0.30 * time);
    }

    // Silk: the cloth's slope is lit from one side, so one flank of each fold catches the
    // light and the other falls away towards the background colour.
    static float3 silkStyle(float2 uv, constant Uniforms &u) {
        float time = u.a.z, angle = u.c.y;
        // Folds always run diagonally; the angle picks which diagonal and how steep.
        float2 p = float2(cos(angle) < 0.0 ? -uv.x : uv.x, uv.y);
        p = turn(p, 0.785 + 0.12 * sin(2.0 * angle));

        float e = 0.012;
        float dx = (silkHeight(p + float2(e, 0.0), time) - silkHeight(p - float2(e, 0.0), time)) / (2.0 * e);
        float dy = (silkHeight(p + float2(0.0, e), time) - silkHeight(p - float2(0.0, e), time)) / (2.0 * e);
        float3 normal = normalize(float3(-0.07 * dx, -0.07 * dy, 1.0));

        float diffuse = dot(normal, normalize(float3(-0.70, -0.30, 0.55)));
        float shine = pow(saturate(dot(normal, normalize(float3(-0.45, -0.19, 1.0)))), 24.0);

        // The shaded flank stops short of the bare background so the folds stay one cloth.
        float3 colour = mix(mix(u.base.rgb, u.glow.rgb, 0.12), u.glow.rgb, smoothstep(-0.25, 1.05, diffuse));
        return mix(colour, u.crest.rgb, 0.55 * shine);
    }

    // Bars: columns standing on the bottom edge (or hanging from the top), each with its own
    // height and brightness, brightest at the foot and fading to nothing at the tip.
    static float3 barsStyle(float2 uv, float2 extent, constant Uniforms &u) {
        float time = u.a.z, angle = u.c.y;
        float foot = sin(angle) >= 0.0 ? 1.0 : -1.0;
        // 0 at the edge the bars stand on, 1 at the opposite edge.
        float rise = (extent.y - foot * uv.y) / (2.0 * extent.y);

        float pitch = 0.115, slide = 4.0 * cos(angle);
        float x = uv.x / pitch + slide;
        float column = floor(x);
        float within = fract(x);
        // Columns near the left and right edges stand taller: the middle is behind the
        // screenshot, the sides are what shows.
        float flank = smoothstep(0.30, 1.0, abs((column + 0.5 - slide) * pitch) / extent.x);

        float skyline = 0.5 + 0.5 * sin(0.42 * column + 3.0 * angle + 0.21 * time);
        float own = valueNoise(float2(column, 0.30 * time));
        float height = 0.20 + 0.50 * mix(skyline, own, 0.55) + 0.28 * flank;
        float brightness = 0.30 + 0.70 * valueNoise(float2(column + 37.0, 0.23 * time + 5.0));

        float body = saturate(1.0 - rise / height);
        float sides = smoothstep(0.03, 0.30, within) * smoothstep(0.97, 0.70, within);
        float lit = sides * brightness * pow(body, 1.3);
        // A little haze along the foot ties the columns together.
        float haze = 0.14 * exp(-rise / 0.16);

        float3 colour = mix(u.base.rgb, u.glow.rgb, saturate(lit + haze));
        return mix(colour, u.crest.rgb, 0.22 * sides * brightness * pow(body, 5.0));
    }

    // Rays: beams fan out from a point just outside the picture. The beam pattern is slow
    // noise read by direction from that point, so beams widen as they travel; they also fade.
    static float3 raysStyle(float2 uv, float2 extent, constant Uniforms &u) {
        float time = u.a.z, angle = u.c.y;
        float2 toward = float2(cos(angle), sin(angle));
        // Where a line from the middle leaves the picture, then a little further out.
        float rim = min(extent.x / max(abs(toward.x), 0.0001), extent.y / max(abs(toward.y), 0.0001));
        float2 d = uv - toward * (rim + 0.20);
        float range = length(d);
        float bearing = atan2(dot(d, float2(-toward.y, toward.x)), dot(d, -toward));

        float pattern = 0.65 * valueNoise(float2(5.0 * bearing + 0.09 * time, 1.5))
            + 0.35 * valueNoise(float2(11.0 * bearing - 0.07 * time, 7.5));
        float beam = smoothstep(0.24, 0.70, pattern);
        float travel = exp(-0.80 * max(range - 0.20, 0.0));
        float halo = exp(-range * range / 0.30);

        float light = saturate(beam * travel + 0.40 * halo);
        float3 colour = mix(u.base.rgb, u.glow.rgb, light);
        return mix(colour, u.crest.rgb, 0.50 * saturate(beam * travel * travel - 0.30 + 0.80 * halo * halo));
    }

    // Dots: a halftone screen at 45 degrees. A slow wave, read at each dot's centre so the dot
    // stays round, sets how big that dot is.
    static float3 dotsStyle(float2 uv, float pixel, constant Uniforms &u) {
        float time = u.a.z, angle = u.c.y;
        float pitch = 1.0 / 13.0;
        float2 grid = turn(uv, 0.785398) / pitch;
        float2 cell = floor(grid) + 0.5;
        float2 centre = turn(cell * pitch, -0.785398);

        float2 along = float2(cos(angle), sin(angle));
        float wave = 0.5 + 0.5 * sin(3.8 * dot(centre, along) + 0.35 * time
                                     + 2.0 * sin(1.6 * dot(centre, float2(-along.y, along.x)) + 0.10 * time));
        wave = mix(wave, valueNoise(1.2 * centre + float2(0.05 * time, 4.0)), 0.30);
        float size = pow(smoothstep(0.10, 1.0, wave), 1.2);

        float radius = pitch * (0.05 + 0.35 * size);
        // At least a pixel of soft edge, so small renders don't shimmer.
        float soft = max(pixel, 0.06 * pitch);
        float ink = (1.0 - smoothstep(radius - soft, radius + soft, length(grid - cell) * pitch))
            * smoothstep(0.0, 0.18, size) * (0.55 + 0.45 * size);

        float3 colour = mix(u.base.rgb, u.glow.rgb, 0.10 * wave);
        return mix(colour, mix(u.glow.rgb, u.crest.rgb, 0.30 * size * size), ink);
    }

    // Every style but the waves. The waves keep a fragment function to themselves: with any
    // branch in it the compiler rounds a few of their pixels differently.
    fragment float4 style_fragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 resolution = u.a.xy;
        // `c.w` enlarges the pattern about the middle of the picture: at 2 the picture shows the
        // middle half of what it shows at 1.
        float shortSide = min(resolution.x, resolution.y) * u.c.w;
        float2 uv = (in.position.xy - 0.5 * resolution) / shortSide;
        // Half the picture's size in uv units: its edges are at +-extent.
        float2 extent = 0.5 * resolution / shortSide;

        float3 colour;
        switch (int(u.c.z + 0.5)) {
            case 1: colour = auroraStyle(uv, u); break;
            case 2: colour = bloomStyle(uv, extent, u); break;
            case 3: colour = silkStyle(uv, u); break;
            case 4: colour = barsStyle(uv, extent, u); break;
            case 5: colour = raysStyle(uv, extent, u); break;
            case 6: colour = dotsStyle(uv, 1.0 / shortSide, u); break;
            default: colour = u.base.rgb; break;
        }

        float grain = hash21(floor(in.position.xy / max(u.c.x, 1.0))) - 0.5;
        colour += grain * u.b.w * 0.4;

        return float4(saturate(colour), 1.0);
    }

    // Waves: rings spread from a point outside the frame, get bent by drifting noise, and each
    // colour channel reads the ring pattern at a slightly different phase, which tints the band
    // edges.
    fragment float4 wave_fragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 resolution = u.a.xy;
        float time = u.a.z;
        float2 uv = (in.position.xy - 0.5 * resolution) / (min(resolution.x, resolution.y) * u.c.w);

        float2 warp = float2(fbm(uv * 0.9 + float2(0.11 * time, -0.07 * time)),
                             fbm(uv * 0.9 + float2(4.7 - 0.09 * time, 2.3 + 0.12 * time))) - 0.47;
        float2 q = uv + u.b.x * 0.55 * warp;

        float2 centre = 1.25 * float2(cos(u.c.y), sin(u.c.y));
        float phase = length(q - centre) * (4.0 + 22.0 * u.a.w) - 0.9 * time;

        float split = 0.55 * u.b.y;
        float3 wave = float3(band(phase - split, u.b.z),
                             band(phase, u.b.z),
                             band(phase + split, u.b.z));

        float3 lit = smoothstep(float3(0.02), float3(0.70), wave);
        float3 peak = smoothstep(float3(0.72), float3(1.0), wave);
        float3 colour = mix(u.base.rgb, u.glow.rgb, lit);
        colour = mix(colour, u.crest.rgb, peak * peak);

        float strength = 0.62 + 0.55 * fbm(uv * 0.7 + float2(9.0 + 0.05 * time, 3.0));
        colour = mix(u.base.rgb, colour, saturate(strength));

        float grain = hash21(floor(in.position.xy / max(u.c.x, 1.0))) - 0.5;
        colour += grain * u.b.w * 0.4;

        return float4(saturate(colour), 1.0);
    }
    """
}
