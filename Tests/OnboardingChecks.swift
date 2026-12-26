// Checks for the parts of the welcome flow that need no window: which steps are shown, what the
// buttons say, the sample screenshot and the pictures drawn from it.
//
// These need Wavesnap/Onboarding.swift compiled into the test build with -D ONBOARDING_CHECKS
// (which leaves its views out, since they need the whole app). Without that flag this file
// compiles to a one-line notice, so the other checks still run.

import CoreGraphics
import Foundation

#if ONBOARDING_CHECKS

func runOnboardingChecks() {
    section("Onboarding")

    // Steps
    let short = OnboardingFlow.steps(hasScreenAccess: true)
    let full = OnboardingFlow.steps(hasScreenAccess: false)
    check(short == [.look, .capture], "with screen access there is no permission step", "\(short)")
    check(full == [.look, .capture, .permission], "without it the permission step comes last", "\(full)")
    check(full.count <= 3, "the welcome is three steps at most")

    check(OnboardingFlow.step(after: .look, in: full) == .capture
          && OnboardingFlow.step(after: .capture, in: full) == .permission
          && OnboardingFlow.step(after: .permission, in: full) == nil, "Continue walks forward and stops at the end")
    check(OnboardingFlow.step(after: .capture, in: short) == nil, "capture is the last step when access is already there")
    check(OnboardingFlow.step(before: .look, in: full) == nil
          && OnboardingFlow.step(before: .permission, in: full) == .capture, "Back walks backward and stops at the start")
    check(OnboardingFlow.step(after: .permission, in: short) == nil
          && OnboardingFlow.step(before: .permission, in: short) == nil, "a step that isn't shown leads nowhere")

    check(OnboardingFlow.primaryTitle(for: .look, in: full) == "Continue"
          && OnboardingFlow.primaryTitle(for: .capture, in: full) == "Continue"
          && OnboardingFlow.primaryTitle(for: .permission, in: full) == "Start using Wavesnap",
          "only the last step's button finishes (three steps)")
    check(OnboardingFlow.primaryTitle(for: .capture, in: short) == "Start using Wavesnap",
          "only the last step's button finishes (two steps)")

    let copying = OnboardingFlow.captureSummary(shortcut: "⇧⌘S", copies: true)
    let opening = OnboardingFlow.captureSummary(shortcut: "⇧⌘S", copies: false)
    check(copying.contains("⇧⌘S") && copying.contains("clipboard"), "the capture step names the shortcut and the clipboard")
    check(!opening.contains("clipboard"), "it doesn't promise the clipboard when instant copy is off", opening)

    // Keys
    let keys = OnboardingKey.keys(in: "⇧⌘S")
    check(keys.map(\.glyph) == ["⇧", "⌘", "S"], "the shortcut label splits into its keys", "\(keys.map(\.glyph))")
    check(OnboardingKey.spoken(keys) == "Shift Command S", "the keys are read out by name", OnboardingKey.spoken(keys))
    check(OnboardingKey.keys(in: "⌃⌥ a").map(\.name) == ["Control", "Option", "A"], "other shortcuts work too")

    // The sample screenshot
    guard let sample = OnboardingSample.screenshot else {
        check(false, "the sample screenshot is drawn")
        return
    }
    check(sample.width == OnboardingSample.width * OnboardingSample.scale
          && sample.height == OnboardingSample.height * OnboardingSample.scale,
          "the sample screenshot is drawn at twice its point size", "\(sample.width)x\(sample.height)")
    let bitmap = Bitmap(sample)
    var dark = 0, light = 0, tones = Set<Int>()
    for y in stride(from: 0, to: bitmap.height, by: 2) {
        for x in stride(from: 0, to: bitmap.width, by: 2) {
            let p = bitmap[x, y]
            if p.r < 90 && p.g < 90 && p.b < 90 { dark += 1 }
            if p.r > 235 && p.g > 235 && p.b > 235 { light += 1 }
            tones.insert((p.r / 32) << 8 | (p.g / 32) << 4 | (p.b / 32))
        }
    }
    let sampled = (bitmap.width / 2) * (bitmap.height / 2)
    check(light > sampled / 2, "the sample is a light window", "\(light) of \(sampled)")
    check(dark > sampled / 200 && dark < sampled / 5, "with text on it", "\(dark) of \(sampled)")
    check(tones.count >= 6, "and more than a couple of colours", "\(tones.count)")
    let corner = bitmap[4, 4], page = bitmap[bitmap.width - 20, bitmap.height - 20]
    check(corner.r < 252 && corner.r > 235, "the title bar is tinted", "\(corner)")
    check(page.r == 255 && page.g == 255 && page.b == 255, "the page is white", "\(page)")
    check(Pixels.seeThroughCorner(of: sample) == 0 && !Pixels.isBlank(sample), "it is an ordinary opaque picture")

    // The stage
    for style in BackdropStyle.allCases {
        var look = Look()
        look.style = style
        look.palette = Palette.all[style.index % Palette.all.count]
        guard let images = OnboardingStage.images(for: look) else {
            check(false, "the \(style.rawValue) preview is composed")
            continue
        }
        let size = Composer.canvasSize(for: sample, look: look)
        check(images.picture.width == size.width && images.picture.height == size.height,
              "the \(style.rawValue) preview is the size the composer gives", "\(images.picture.width)x\(images.picture.height)")
        guard let backdrop = images.backdrop else {
            check(WaveRenderer.shared == nil, "the \(style.rawValue) backdrop is drawn")
            continue
        }
        let front = Bitmap(images.picture), back = Bitmap(backdrop)
        check(front.width == back.width && front.height == back.height, "the \(style.rawValue) backdrop matches the preview's size")
        // Away from the screenshot and its shadow the two are the same picture.
        let spots = [(3, 3), (front.width - 4, 3), (3, front.height - 4), (front.width / 2, 2)]
        check(spots.allSatisfy { spot in
            let a = front[spot.0, spot.1], b = back[spot.0, spot.1]
            return a.r == b.r && a.g == b.g && a.b == b.b
        }, "the \(style.rawValue) backdrop is the preview's own backdrop")
        let middle = front[front.width / 2 + 200, front.height - (front.height - sample.height) / 2 - 30]
        check(middle.r == 255 && middle.g == 255 && middle.b == 255, "the screenshot sits on the \(style.rawValue) preview", "\(middle)")
    }

    var wide = Look()
    wide.ratio = .wide
    if let images = OnboardingStage.images(for: wide) {
        check(abs(images.aspect - 16.0 / 9.0) < 0.01, "the stage follows the look's shape", "\(images.aspect)")
    } else {
        check(false, "a 16:9 preview is composed")
    }

    // Picker thumbnails
    if WaveRenderer.shared != nil {
        let thumbnails = BackdropStyle.allCases.map {
            OnboardingStage.styleThumbnail($0, palette: Palette.all[0], width: 204, height: 138)
        }
        check(thumbnails.allSatisfy { $0?.width == 204 && $0?.height == 138 }, "every style has a thumbnail")
        let swatches = Palette.all.compactMap { OnboardingStage.swatch($0, side: 52) }
        check(swatches.count == Palette.all.count, "every colour has a swatch")
        let centres = Set(swatches.map { swatch -> Int in
            let b = Bitmap(swatch)
            var r = 0, g = 0, bl = 0
            for y in 0..<b.height { for x in 0..<b.width { let p = b[x, y]; r += p.r; g += p.g; bl += p.b } }
            let n = b.width * b.height
            return (r / n / 8) << 16 | (g / n / 8) << 8 | (bl / n / 8)
        })
        check(centres.count == Palette.all.count, "the swatches are all different", "\(centres.count)")
    }
}

#else

func runOnboardingChecks() {
    print("• Onboarding: skipped (Tests/run.sh doesn't compile Onboarding.swift with -D ONBOARDING_CHECKS)")
}

#endif
