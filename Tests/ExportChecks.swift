// Checks for backdrops of the user's own, saved looks, sizes for social sites, the watermark,
// kinds of file and file names.

import AppKit
import CoreGraphics
import Foundation
import ImageIO

@MainActor
func runExportChecks() {
    section("Backdrops and export")
    let shot = picture(800, 500, background: CGColor(gray: 1, alpha: 1)) { _ in }

    let wide = FileNames.name(String(repeating: "写真👨‍👩‍👧 ", count: 60), date: Date(), look: "Wave")
    check(!wide.isEmpty && wide.utf8.count <= 200 && !wide.hasSuffix(" "), "a long name in emoji still fits what the disk allows", "\(wide.utf8.count)")

    let broken = Look(stored: Look().stored.mapValues { _ in Double.nan })
    check(broken == Look() && Composer.render(shot: shot, look: broken) != nil, "settings that aren't numbers are left out")

    // Long ones are brought down before they are dressed; what is on them must stay where it was.
    do {
        let long = picture(600, 6000, background: CGColor(gray: 1, alpha: 1)) { _ in }
        var look = Look()
        look.ratio = .linkedIn
        let cover = Mark(kind: .cover, from: CGPoint(x: 0, y: 2000), to: CGPoint(x: 600, y: 4000), colour: .black)
        let made = Composer.render(shot: long, look: look, marking: Marking(marks: [cover], original: CGSize(width: 600, height: 6000)))
        let size = look.ratio.pixels!
        let map = made.map(Bitmap.init)
        check(made.map { CGFloat($0.width) == size.width && CGFloat($0.height) == size.height } == true && (map?[Int(size.width) / 2, Int(size.height) / 2].r ?? 255) < 40
              && (map?[Int(size.width) / 2, Int(size.height * 0.2)].r ?? 0) > 200, "a long screenshot fits a site's size with its marks in place")
    }

    // MARK: Colours
    let teal = Palette(own: SIMD3(0.1, 0.6, 0.55))
    check(teal.isOwn && !Palette.all.contains { $0.isOwn }, "a colour of your own is told apart from the eight")
    var look = Look()
    look.balance = false
    look.palette = teal
    look.style = .plain
    let plain = Bitmap(Composer.render(shot: shot, look: look)!)
    check(close(plain[4, 4].r, 26, within: 2) && close(plain[4, 4].g, 153, within: 2) && close(plain[4, 4].b, 140, within: 2),
          "a plain backdrop is exactly the colour picked", "\(plain[4, 4])")
    check(plain[4, 4].g == plain[plain.width - 5, plain.height - 5].g, "and the same all over")
    check(Look(stored: look.stored) == look, "a look with a colour of your own is remembered")
    let light = Palette(own: SIMD3(repeating: 1)), dark = Palette(own: SIMD3(repeating: 0))
    check(light.base.x > 0.9 && dark.base.x < 0.1, "a white backdrop stays light and a black one dark")

    // MARK: Pictures
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wavesnap-pictures-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let kept = KeptPictures(folder: folder)
    let half = picture(1000, 600, background: CGColor(gray: 1, alpha: 1)) { fill in fill(CGRect(x: 0, y: 0, width: 500, height: 600), ink) }
    let name = kept.add(half, as: .backdrop)!, logo = kept.add(half, as: .logo)!
    check(KeptPictures(folder: folder).image(name)?.width == 1000, "a picture chosen as a backdrop is kept")
    check(kept.image("../../secret.png") == nil && kept.image("notes.jpg") == nil, "only pictures kept here can be asked for")
    let soft = Bitmap(kept.backdrop(name, blur: 1)!), sharp = Bitmap(kept.backdrop(name, blur: 0)!)
    check(sharp[480, 300].r < 60 && soft[490, 300].r > 70 && soft[490, 300].r < 190, "blur softens it", "\(soft[490, 300])")
    check(soft[2, 2].r < 60 && soft[soft.width - 3, 2].r > 240, "without fading its edges")
    kept.prune(keeping: [logo])
    check(KeptPictures(folder: folder).image(name) == nil && KeptPictures(folder: folder).image(logo) != nil, "pictures nothing uses are cleared away")
    var missing = look
    missing.style = .picture
    missing.picture = "\(UUID().uuidString).jpg"
    check(Composer.render(shot: shot, look: missing) != nil, "a look whose picture has gone still draws")
    check(Look(stored: ["style": "Picture"]).style == .waves, "a picture backdrop without a picture falls back")

    // MARK: Sizes
    for ratio in Ratio.social {
        look.ratio = ratio
        for image in [shot, picture(60, 900, background: ink) { _ in }] {
            let made = Composer.render(shot: image, look: look)!
            check(CGFloat(made.width) == ratio.pixels!.width && CGFloat(made.height) == ratio.pixels!.height, "\(ratio.rawValue) is made in its exact size", "\(made.width) × \(made.height)")
        }
    }
    check(Set(Ratio.shapes + Ratio.social) == Set(Ratio.allCases), "every shape can be chosen")
    look.ratio = .auto

    // MARK: Watermark
    func changed(_ look: Look) -> [(x: Int, y: Int)] {
        var bare = look
        bare.watermark.isOn = false
        let a = Bitmap(Composer.render(shot: shot, look: look)!), b = Bitmap(Composer.render(shot: shot, look: bare)!)
        var spots: [(Int, Int)] = []
        for y in stride(from: 0, to: a.height, by: 2) { for x in stride(from: 0, to: a.width, by: 2) where abs(a[x, y].r - b[x, y].r) > 40 { spots.append((x, y)) } }
        return spots
    }
    look.watermark.isOn = true
    check(changed(look).isEmpty, "an empty watermark draws nothing")
    look.watermark.text = "@wavesnap"
    let rect = Composer.shotRect(for: shot, look: look)
    for place in Watermark.Place.allCases {
        look.watermark.place = place
        let spots = changed(look)
        check(!spots.isEmpty && spots.allSatisfy { place.isTop ? CGFloat($0.y) < rect.minY : CGFloat($0.y) > rect.maxY },
              "a watermark at the \(place.rawValue.lowercased()) is in the margin, off the screenshot")
        let middle = spots.isEmpty ? 0 : CGFloat(spots.map(\.x).reduce(0, +) / spots.count)
        check(abs(middle - (rect.minX + rect.width * (0.1 + 0.8 * place.across))) < rect.width * 0.12, "and at the right side of it", "\(middle)")
    }
    look.watermark.text = String(repeating: "a very long name ", count: 12)
    check(Composer.render(shot: shot, look: look) != nil, "a very long watermark still draws")
    look.watermark.text = "Ben"
    look.padding = 0
    check(!changed(look).isEmpty, "with no margin the watermark goes over the edge instead of vanishing")
    check(Look(stored: look.stored) == look, "the watermark is remembered")

    // MARK: Saved looks
    let suite = "wavesnap-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { forgetDefaults(suite) }
    let saved = SavedLooks(defaults: defaults)
    let one = saved.add(look), two = saved.add(Look())
    check(one.name == "Look 1" && two.name == "Look 2", "saved looks are numbered")
    saved.rename(one.id, to: "  Work posts ")
    saved.rename(two.id, to: "   ")
    let again = SavedLooks(defaults: defaults)
    check(again.items == saved.items && again.items.map(\.name) == ["Work posts", "Look 2"], "saved looks and their names are remembered", "\(again.items.map(\.name))")
    check(again.contains(look) && !again.contains({ var other = look; other.padding = 0.9; return other }()), "a look is known to be saved only as it is")
    saved.remove(one.id)
    check(saved.add(look).name == "Look 1", "a free name is used again")
    defaults.set([["name": "Broken"], "nonsense"] as [Any], forKey: "savedLooks")
    check(SavedLooks(defaults: defaults).items.isEmpty, "damaged saved looks are left out")

    // MARK: Files
    let preferences = Preferences(defaults: defaults)
    check(preferences.fileKind == .png && !preferences.halvesFiles, "files are full-size PNGs to begin with")
    look = Look()
    let finished = Composer.render(shot: shot, look: look)!
    var sizes: [FileKind: Int] = [:]
    for kind in FileKind.allCases {
        preferences.fileKind = kind
        let data = preferences.file(finished, dpi: 144) ?? Data()
        sizes[kind] = data.count
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        check(source.flatMap(CGImageSourceGetType) as String? == kind.type.identifier, "a \(kind.rawValue) file really is one")
        check(Pixels.mime(of: data) == kind.type.preferredMIMEType, "and is sent as one", Pixels.mime(of: data))
        check(Pixels.shot(from: data)?.image.width == finished.width && Pixels.shot(from: data)?.dpi == 144, "at full size")
        check(preferences.fileName(look: "Waves").hasSuffix("." + kind.ending), "with the right ending")
    }
    check(sizes[.jpeg]! * 2 < sizes[.png]!, "a JPEG is much smaller than a PNG", "\(sizes)")
    preferences.halvesFiles = true
    let small = preferences.file(finished, dpi: 144).flatMap(Pixels.shot(from:))
    check(small.map { abs($0.image.width * 2 - finished.width) <= 1 } ?? false && small?.dpi == 72, "half size halves the pixels and looks the same size")
    preferences.namePattern = "{look}"
    let later = Preferences(defaults: defaults)
    check(later.fileKind == .heic && later.halvesFiles && later.namePattern == "{look}", "the file choices are remembered")

    let date = Date(timeIntervalSince1970: 1_700_000_000), zone = TimeZone(identifier: "UTC")!
    func named(_ pattern: String, look: String = "Waves") -> String { FileNames.name(pattern, date: date, look: look, zone: zone) }
    check(named(FileNames.standard) == "Wavesnap 2023-11-14 at 22.13.20", "the usual file name", named(FileNames.standard))
    check(named("{look} {date}", look: "a/b:c") == "a-b-c 2023-11-14", "names can't point to another folder", named("{look} {date}", look: "a/b:c"))
    check(named("..hidden") == "hidden" && named("  ") == named(FileNames.standard), "nor hide the file or be empty")
}
