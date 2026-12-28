import AppKit

/// Marking up and cropping the screenshot in the editor.
extension AppModel {
    // MARK: Marks

    func press(_ point: CGPoint, reach: CGFloat, twice: Bool) {
        guard let shot else { return }
        finishTyping()
        editing.press(point, in: shot.size, reach: reach, twice: twice)
    }

    func release(reach: CGFloat) {
        if let done = editing.release(reach: reach) { commit(done.name, marksBefore: done.before) }
    }

    /// True when there were words to keep.
    @discardableResult
    func finishTyping() -> Bool {
        guard let done = editing.finishTyping() else { return false }
        commit(done.name, marksBefore: done.before)
        return true
    }

    func pick(_ tool: Mark.Kind) {
        finishTyping()
        editing.pick(tool)
    }

    func pick(_ colour: Mark.Colour) {
        let before = editing.marks
        editing.pick(colour)
        if editing.marks != before, editing.typing == nil { commit("Colour", marksBefore: before) }
    }

    func pick(size: Double) {
        let before = editing.marks
        editing.pick(size: size)
        if editing.marks != before, editing.typing == nil {
            commit("Size", marksBefore: before, run: "size \(editing.selected?.uuidString ?? "")")
        }
    }

    func deleteSelectedMark() {
        guard let mark = editing.selectedMark else { return }
        let before = editing.marks
        editing.marks.removeAll { $0.id == mark.id }
        editing.selected = nil
        editing.typing = nil
        commit("Delete \(mark.kind.name)", marksBefore: before)
    }

    func clearMarks() {
        finishTyping()
        let before = editing.marks
        guard !before.isEmpty else { return }
        editing.marks = []
        editing.selected = nil
        commit("Clear Marks", marksBefore: before)
    }

    // MARK: Undo

    var undoName: String? { editing.typing == nil ? editing.past.last?.name : "Text" }
    var redoName: String? { editing.future.last?.name }

    func undo() {
        guard shot != nil, undoName != nil else { return undoDelete() }
        // With nothing typed yet, taking the empty words away is all there is to undo.
        if editing.typing != nil, !finishTyping() { return }
        stepEditing(back: true)
    }

    func redo() {
        finishTyping()
        stepEditing(back: false)
    }

    // MARK: Reading the picture

    /// Blurs what shouldn't be shared: email addresses, card numbers, IP addresses, passwords and keys.
    func hidePrivateDetails() {
        guard let shot else { return }
        finishTyping()
        note("Looking for private details…")
        let id = openEntryID
        Task {
            let found = try? await PrivateDetails.find(Set(PrivateDetails.Kind.allCases), in: shot.image)
            // A mark being drawn or typed is finished first: letting go of it would put the marks
            // back as they were before, without what is hidden here.
            while editing.grab != nil { try? await Task.sleep(for: .milliseconds(50)) }
            guard self.shot?.image === shot.image else {
                if self.shot != nil, id == openEntryID { note("The crop changed, so nothing was hidden. Try again.") }
                return
            }
            finishTyping()
            guard let found else { return note("Couldn't read this picture") }
            let hidden = editing.marks.filter(\.kind.isArea).map { $0.rect.insetBy(dx: -4, dy: -4) }
            let new = found.filter { area in !hidden.contains { $0.contains(area) } }
            guard !new.isEmpty else {
                return note(found.isEmpty ? "No emails, card numbers, IP addresses or keys found" : "Already hidden")
            }
            let before = editing.marks
            editing.tab = .markUp
            editing.marks += new.map { Mark(kind: .blur, from: $0.origin, to: CGPoint(x: $0.maxX, y: $0.maxY)) }
            commit("Hide Private Details", marksBefore: before)
            note(new.count == 1 ? "Hid 1 private detail. Check nothing was missed." : "Hid \(new.count) private details. Check nothing was missed.")
        }
    }

    /// Copies the words in the screenshot, leaving out what is blurred or covered.
    func copyText() {
        guard let shot else { return }
        finishTyping()
        guard let picture = Marking(marks: editing.marks, original: shot.size).concealed(shot.image) else {
            return note("Couldn't read this picture")
        }
        Task {
            guard let text = try? await PrivateDetails.text(in: picture) else { return note("Couldn't read this picture") }
            guard !text.isEmpty else { return note("There are no words in this picture") }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            note("Text copied")
        }
    }

    // MARK: Typed amounts

    /// How many of the screenshot's pixels the frame's sliders come to at 100% (see `Composer`).
    var pixelsAtFullPadding: Double? { shot.map { 0.22 * (Double($0.image.width) * Double($0.image.height)).squareRoot() } }
    var pixelsAtFullCorner: Double? { shot.map { 0.07 * Double(min($0.image.width, $0.image.height)) } }

    // MARK: Cropping

    var isCropping: Bool { editing.tab == .crop && shot != nil }

    /// The edges as they are now, in pixels of what the screenshot was cut from.
    var cropArea: CGRect? { editing.crop ?? shot?.croppable.place.area }

    func crop(to area: CGRect) {
        editing.crop = nil
        guard let shot, let cropped = shot.cropped(to: area) else { return }
        let from = shot.croppable.place.area, to = cropped.croppable.place.area
        let before = editing.marks
        // The marks stay on what they point at.
        editing.marks = before.map { mark in
            var mark = mark
            mark.move(by: CGSize(width: from.minX - to.minX, height: from.minY - to.minY))
            return mark
        }
        commit("Crop", marksBefore: before, shotBefore: shot, now: cropped)
    }

    func cropToEverything() {
        guard let around = shot?.croppable.image else { return }
        crop(to: CGRect(x: 0, y: 0, width: around.width, height: around.height))
    }
}

extension Shot {
    var size: CGSize { CGSize(width: image.width, height: image.height) }
}
