// Checks for marking up and cropping: that hidden things are really gone, that marks stay on what
// they point at, that private details are found and ordinary numbers left alone, and undo.

import AppKit
import CoreGraphics
import Foundation

private let page = CGColor(gray: 1, alpha: 1)

/// Black and white stripes, two pixels each: nothing survives of them in a proper blur.
private func stripes(_ w: Int, _ h: Int, along: Bool = false) -> CGImage {
    picture(w, h, background: page) { fill in
        for i in stride(from: 0, to: along ? h : w, by: 4) {
            fill(along ? CGRect(x: 0, y: i, width: w, height: 2) : CGRect(x: i, y: 0, width: 2, height: h), ink)
        }
    }
}

private func marked(_ image: CGImage, _ marks: [Mark], look: Look? = nil) -> CGImage {
    let size = CGSize(width: image.width, height: image.height)
    if let look { return Composer.render(shot: image, look: look, marking: Marking(marks: marks, original: size))! }
    return Marking(marks: marks, original: size).applied(to: Dressed(picture: image, shot: CGRect(origin: .zero, size: size), corner: 0))!
}

private func isRed(_ image: CGImage, _ x: Int, _ y: Int) -> Bool {
    let pixel = Bitmap(image)[x, y]
    return pixel.r > 200 && pixel.g < 90 && pixel.b < 90
}

func runMarkChecks() {
    // MARK: Drawing
    let blank = picture(800, 500, background: page) { _ in }
    var arrow = Mark(kind: .arrow, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 300))
    let drawn = marked(blank, [arrow])
    check(isRed(drawn, 490, 295), "an arrow's head is where it was let go")
    check(!isRed(drawn, 500, 110) && !isRed(drawn, 100, 400), "and nothing is drawn elsewhere")
    check(marked(blank, []) === blank, "with no marks the picture is left as it is")
    let cover = marked(stripes(800, 500), [Mark(kind: .cover, from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 150), colour: .black)])
    let covered = Bitmap(cover)
    check((110...290).allSatisfy { covered[$0, 100].r == covered[110, 100].r }, "a cover is solid")
    check(covered[401, 100].r != covered[403, 100].r, "and leaves the rest alone")
    var words = Mark(kind: .text, from: CGPoint(x: 100, y: 100), to: .zero, colour: .red)
    words.text = "Hello"
    let plate = words.plate(in: CGSize(width: 800, height: 500))
    check(isRed(marked(blank, [words]), Int(plate.minX) + 4, Int(plate.midY)), "words sit on a plate of their colour")
    words.text = "A much longer line of words that can't possibly fit beside the edge"
    check(words.plate(in: CGSize(width: 800, height: 500)).maxX <= 801, "long words wrap at the picture's edge")

    // MARK: Blurring
    let area = (from: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 130))
    let id = UUID()
    let line = Mark(id: id, kind: .blur, from: area.from, to: area.to)
    let upright = Bitmap(marked(stripes(800, 500), [line])), level = Bitmap(marked(stripes(800, 500, along: true), [line]))
    let patch = stride(from: 104, to: 496, by: 7).map { ($0, 115) }
    check(patch.allSatisfy { abs(upright[$0.0, $0.1].r - level[$0.0, $0.1].r) < 40 }, "a blurred line of words looks the same whatever was under it")
    let big = Bitmap(marked(stripes(800, 500), [Mark(kind: .blur, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 400))]))
    check(stride(from: 120, to: 480, by: 5).allSatisfy { (90...165).contains(big[$0, 250].r) }, "a bigger blur averages the detail away")
    check(big[50, 250].r != big[52, 250].r, "and stops at its edges")
    let hiddenOnly = Marking(marks: [arrow, line], original: CGSize(width: 800, height: 500)).concealed(stripes(800, 500))!
    let impossible = Marking(marks: [Mark(kind: .cover, from: .zero, to: CGPoint(x: 9, y: 9))], original: .zero, width: 0)
    check(impossible.applied(to: Dressed(picture: stripes(40, 40), shot: CGRect(x: 0, y: 0, width: 40, height: 40), corner: 0)) == nil,
          "a picture whose marks can't be drawn isn't handed out without them")
    check(!isRed(hiddenOnly, 490, 295), "reading the words leaves out arrows")

    // MARK: Staying in place
    // A page with uneven margins, which auto-balance moves about, and a black square to point at.
    let uneven = picture(700, 500, background: page) { fill in
        for i in 0..<9 { fill(CGRect(x: 60, y: 40 + i * 40, width: 400, height: 14), ink) }
    }
    if let tidied = Balance.tidy(uneven) {
        check(tidied.offset != .zero, "auto-balance says how far it moved the screenshot")
        let before = Bitmap(uneven), after = Bitmap(tidied.picture)
        var same = true
        for (x, y) in [(60, 42), (459, 42), (200, 90), (300, 60)] {
            same = same && before[x, y].r == after[x + Int(tidied.offset.x), y + Int(tidied.offset.y)].r
        }
        check(same, "and it is right")
    } else { check(false, "the uneven page is balanced") }
    var look = Look()
    look.balance = false
    for ratio in [Ratio.auto, .square] {
        look.ratio = ratio
        let rect = Composer.shotRect(for: blank, look: look)
        let dot = Mark(kind: .cover, from: CGPoint(x: 390, y: 240), to: CGPoint(x: 410, y: 260), colour: .red)
        let whole = marked(blank, [dot], look: look)
        check(isRed(whole, Int(rect.minX) + 400, Int(rect.minY) + 250) && !isRed(whole, Int(rect.minX) + 360, Int(rect.minY) + 250),
              "a mark lands on the same spot of the screenshot in the finished picture (\(ratio.rawValue))")
    }

    // MARK: Cropping
    let screen = picture(1000, 800, background: page) { fill in
        fill(CGRect(x: 600, y: 600, width: 100, height: 100), CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1))
    }
    let start = CGRect(x: 200, y: 200, width: 300, height: 200)
    let shot = Shot(image: screen.cropping(to: start)!, dpi: 144, surround: .init(image: screen, place: .init(area: start, isScreen: true)))
    let wider = shot.cropped(to: CGRect(x: 200, y: 200, width: 600, height: 500))
    check(wider?.image.width == 600 && wider?.image.height == 500, "a screenshot can be cropped wider than it was taken")
    check(wider.map { isRed($0.image, 450, 450) } ?? false, "and what comes back is the rest of the screen")
    check(shot.cropped(to: start) == nil, "the same crop again is no change")
    check(shot.cropped(to: CGRect(x: 900, y: 700, width: 500, height: 500))?.image.width == 100, "a crop ends at the edge of the screen")
    check(shot.cropped(to: CGRect(x: 0, y: 0, width: 5, height: 5)) == nil, "a sliver is not a crop")
    let pasted = Shot(image: screen, dpi: 72)
    let smaller = pasted.cropped(to: start)
    check(smaller?.surround?.place.isScreen == false && smaller?.cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 800))?.image.width == 1000,
          "a pasted picture can be cropped and uncropped too")

    let whole = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let edge = CropGrip.at(CGPoint(x: 501, y: 300), of: start, reach: 8)
    check(edge?.right == true && edge?.inside == false && edge?.isCorner == false, "the right edge can be taken hold of")
    check(edge?.pull(start, by: CGSize(width: 900, height: 50), within: whole) == CGRect(x: 200, y: 200, width: 800, height: 200), "it stops at the edge of the screen")
    check(edge?.pull(start, by: CGSize(width: -900, height: 0), within: whole).width == CGFloat(Shot.leastSide), "and can't be pushed past the other side")
    check(CropGrip.at(CGPoint(x: 199, y: 199), of: start, reach: 8)?.isCorner == true, "corners move two edges")
    let middle = CropGrip.at(CGPoint(x: 300, y: 300), of: start, reach: 8)
    check(middle?.pull(start, by: CGSize(width: -500, height: 700), within: whole) == CGRect(x: 0, y: 600, width: 300, height: 200), "dragging the middle moves the frame, inside the screen")
    check(CropGrip.at(CGPoint(x: 700, y: 100), of: start, reach: 8) == nil, "out in the open there is nothing to take hold of")

    // MARK: The pointer
    let size = CGSize(width: 800, height: 500)
    var editing = Editing()
    editing.press(CGPoint(x: 100, y: 100), in: size, reach: 7)
    editing.drag(to: CGPoint(x: 300, y: 104), straight: true)
    check(editing.selectedMark?.to.y == 100, "Shift keeps an arrow level")
    let done = editing.release(reach: 7)
    check(done?.name == "Arrow" && done?.before.isEmpty == true && editing.marks.count == 1, "a drag draws an arrow")
    editing.press(CGPoint(x: 200, y: 100), in: size, reach: 7)
    editing.drag(to: CGPoint(x: 210, y: 150))
    check(editing.release(reach: 7)?.name == "Move Arrow" && editing.marks[0].from == CGPoint(x: 110, y: 150), "dragging it moves it")
    editing.press(editing.marks[0].to, in: size, reach: 7)
    editing.drag(to: CGPoint(x: 400, y: 400))
    _ = editing.release(reach: 7)
    check(editing.marks[0].to == CGPoint(x: 400, y: 400) && editing.marks[0].from == CGPoint(x: 110, y: 150), "its end can be pulled")
    editing.press(CGPoint(x: 700, y: 50), in: size, reach: 7)
    check(editing.release(reach: 7) == nil && editing.marks.count == 1 && editing.selected == nil, "a click beside it only lets go")
    editing.pick(.text)
    editing.press(CGPoint(x: 600, y: 60), in: size, reach: 7)
    check(editing.typing != nil && editing.drawn.count == 1, "words being typed aren't part of the picture yet")
    check(editing.finishTyping() == nil && editing.marks.count == 1, "and none typed leaves nothing behind")
    editing.pick(.box)
    editing.press(CGPoint(x: 500, y: 50), in: size, reach: 7); editing.drag(to: CGPoint(x: 700, y: 200)); _ = editing.release(reach: 7)
    check(editing.hit(CGPoint(x: 600, y: 120), in: size, reach: 7) == nil, "the inside of a box is free to mark")
    editing.pick(.cover)
    check(editing.colour == .black, "covers start out black")
    editing.pick(.yellow)
    editing.pick(.arrow)
    check(editing.colour == .red, "and their colour is their own")

    // MARK: Undo
    var history = Editing()
    func add(_ x: Double, run: String? = nil) {
        history.remember(Editing.Step(name: "Arrow", shot: shot, marks: history.marks, run: run))
        history.marks.append(Mark(kind: .arrow, from: .zero, to: CGPoint(x: x, y: 0)))
    }
    add(10); add(20); add(30, run: "size"); add(40, run: "size")
    _ = history.step(back: true, shot: shot)
    check(history.marks.count == 2, "one drag of the slider is one step")
    _ = history.step(back: true, shot: wider!)
    check(history.marks.count == 1, "undo goes back a step")
    let forward = history.step(back: false, shot: shot)
    check(history.marks.count == 2 && forward?.shot.image === wider!.image, "redo brings it back, crop and all")
    add(50)
    check(history.future.isEmpty, "something new leaves nothing to redo")

    // MARK: Private details
    func finds(_ line: String, _ kind: PrivateDetails.Kind) -> [String] { PrivateDetails.find([kind], in: line).map { String(line[$0]) } }
    check(finds("Write to sam.taylor+news@mail.example.co.uk today", .email) == ["sam.taylor+news@mail.example.co.uk"], "an email address is found")
    check(finds("sam @example.com", .email).count == 1, "even with a space misread into it")
    check(finds("Meet @sam at 5", .email).isEmpty, "a name with an @ isn't one")
    check(finds("Card 4242 4242 4242 4242 ok", .card) == ["4242 4242 4242 4242"], "a card number is found")
    check(finds("3782 822463 10005", .card).count == 1, "so is a shorter one")
    check(finds("Order 1234567890123 and 020 7946 0958", .card).isEmpty, "an order or phone number isn't a card")
    check(finds("from 203.0.113.42, and 10.0.0.1", .address).count == 2, "IP addresses are found")
    check(finds("2001:db8:85a3::8a2e:370:7334", .address).count == 1, "long ones too")
    check(finds("version 14.6.1 at 10:30:15", .address).isEmpty, "versions and times aren't")
    check(finds("key sk-test_9fK2LmQ8xYz41Bv7Rn0PwT", .key).count == 1, "a key is found")
    check(finds("Password: hunter22", .key) == ["hunter22"], "so is a password, without its label")
    check(finds("Passphrase: correct horse battery staple", .key) == ["correct horse battery staple"], "a phrase is hidden to its end")
    check(finds("AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCY", .key) == ["wJalrXUtnFEMI/K7MDENG/bPxRfiCY"]
          && finds("SECRET_KEY=django-insecure-hunter", .key) == ["django-insecure-hunter"] && finds("DB_PASS=hunterhorse", .key) == ["hunterhorse"],
          "so are the values in a settings file")
    check(finds(#"{"password": "ab cdef", "name": "Ben"}"#, .key) == ["ab cdef"], "one in quotes ends at the quote")
    check(finds("postgres://admin:hunter@localhost:5432/app", .key) == ["hunter"] && finds("Authorization: Bearer abcdefgh.ijk", .key) == ["abcdefgh.ijk"],
          "so is the one in a sign-in address, and a bearer pass")
    for plain in ["Passport control: gate 12", "Compass: north", "Passengers: 214", "http://localhost:3000/path", "Keyboard: British", "The key: patience", "Secretary: Ann Lee"] {
        check(finds(plain, .key).isEmpty, "ordinary words are left alone: \(plain)", "\(finds(plain, .key))")
    }
    check(finds("wavesnap-turns-screenshots-into-pictures-2026", .key).isEmpty, "a long web address isn't")
    arrow.colour = .blue
    check((try? JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(arrow))) == arrow, "marks survive being stored")

    MainActor.assumeIsolated { historyKeepsMarks(shot, wider!, arrow) }
}

@MainActor
private func historyKeepsMarks(_ shot: Shot, _ wider: Shot, _ mark: Mark) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wavesnap-marks-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func files() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".png") }.count }
    var history = History(directory: folder)
    let entry = history.record(original: shot, finished: shot.image)!
    let revised = history.revise(entry, original: wider, marks: [mark])
    check(revised.width == 600 && history.entries.first?.width == 600, "the history has the new size")
    history.waitUntilWritten()
    check(files() == 4, "the screen is kept beside the pictures")
    history = History(directory: folder)
    let back = history.original(for: history.entries[0])
    check(back?.image.width == 600 && back?.surround?.image.width == 1000 && back?.surround?.place == wider.surround?.place, "a crop can still be changed after a restart")
    check(history.marks(for: history.entries[0]) == [mark], "and so can the marks")
    history.remove(history.entries[0])
    history.waitUntilWritten()
    check(files() == 0, "deleting a screenshot deletes its screen too")
}
