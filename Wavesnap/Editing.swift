import CoreGraphics
import Foundation

/// The tabs under the picture. Two of them change what the pointer does on the picture: on Crop it
/// moves the edges, and on Mark up it draws.
enum EditorTab: String, CaseIterable, Identifiable {
    case backdrop = "Backdrop"
    case frame = "Frame"
    case shape = "Shape"
    case crop = "Crop"
    case markUp = "Mark up"
    case looks = "My looks"

    var id: String { rawValue }
}

/// What is being done to the screenshot in the editor: the marks on it, the tool in hand, and the
/// steps that can be undone.
struct Editing {
    var tab = EditorTab.backdrop
    var marks: [Mark] = []
    var tool = Mark.Kind.arrow
    var selected: UUID?
    /// The words being typed. Until they are finished they are a text field, not part of the picture.
    var typing: UUID?
    /// The edges while they are dragged on the Crop tab.
    var crop: CGRect?

    /// Covering something is usually done in black, whatever colour the arrows are.
    private var colours = (marks: Mark.Colour.red, cover: Mark.Colour.black)
    var size = Mark.standardSize

    var drawn: [Mark] { marks.filter { $0.id != typing } }
    var selectedMark: Mark? { marks.first { $0.id == selected } }

    /// The colour and size of the selected mark, or of the next one.
    var colour: Mark.Colour { selectedMark?.colour ?? (tool == .cover ? colours.cover : colours.marks) }
    var shownSize: Double { selectedMark?.size ?? size }
    var shownKind: Mark.Kind { selectedMark?.kind ?? tool }

    mutating func pick(_ colour: Mark.Colour) {
        if shownKind == .cover { colours.cover = colour } else { colours.marks = colour }
        change(selected) { $0.colour = colour }
    }

    mutating func pick(size: Double) {
        self.size = size
        change(selected) { $0.size = size }
    }

    mutating func pick(_ tool: Mark.Kind) {
        self.tool = tool
        selected = nil
    }

    mutating func change(_ id: UUID?, _ edit: (inout Mark) -> Void) {
        if let index = marks.firstIndex(where: { $0.id == id }) { edit(&marks[index]) }
    }

    // MARK: The pointer

    enum Grab: Equatable { case drawing, moving, pulling(Int) }
    private(set) var grab: Grab?
    private var last = CGPoint.zero
    private var before: [Mark] = []

    /// Points are in the original screenshot's pixels; `reach` is how near counts as on.
    mutating func press(_ point: CGPoint, in picture: CGSize, reach: CGFloat, twice: Bool = false) {
        before = marks
        last = point
        if let mark = selectedMark, let handle = mark.handles.firstIndex(where: { hypot($0.x - point.x, $0.y - point.y) <= reach * 1.6 }) {
            grab = .pulling(handle)
        } else if let mark = hit(point, in: picture, reach: reach) {
            selected = mark.id
            if mark.kind == .text, twice { typing = mark.id } else { grab = .moving }
        } else {
            let mark = Mark(kind: tool, from: point, to: point, colour: tool == .cover ? colours.cover : colours.marks, size: size)
            marks.append(mark)
            selected = mark.id
            if tool == .text { typing = mark.id } else { grab = .drawing }
        }
    }

    /// The mark under the pointer. What is on top comes first, and blurs and covers lie lowest.
    func hit(_ point: CGPoint, in picture: CGSize, reach: CGFloat) -> Mark? {
        let there = marks.reversed().filter { $0.holds(point, in: picture, reach: reach) }
        return there.first { !$0.kind.isArea } ?? there.first
    }

    /// `straight` (Shift held) keeps an arrow level, upright or at 45°, and a shape as wide as it is high.
    mutating func drag(to point: CGPoint, straight: Bool = false) {
        guard let grab else { return }
        let step = CGSize(width: point.x - last.x, height: point.y - last.y)
        last = point
        change(selected) { mark in
            switch grab {
            case .drawing: mark.to = straight ? Self.straightened(point, from: mark.from, arrow: mark.kind == .arrow) : point
            case .moving: mark.move(by: step)
            case .pulling(let handle): mark.pull(handle, to: point)
            }
        }
    }

    static func straightened(_ point: CGPoint, from: CGPoint, arrow: Bool) -> CGPoint {
        let dx = point.x - from.x, dy = point.y - from.y
        if arrow {
            let length = hypot(dx, dy), angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            return CGPoint(x: from.x + cos(angle) * length, y: from.y + sin(angle) * length)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: from.x + (dx < 0 ? -side : side), y: from.y + (dy < 0 ? -side : side))
    }

    /// Lets go. Returns what was done and how the marks were before it, or nil if nothing changed.
    mutating func release(reach: CGFloat) -> (name: String, before: [Mark])? {
        defer { grab = nil }
        guard let grab, let mark = selectedMark else { return nil }
        if grab == .drawing, hypot(mark.to.x - mark.from.x, mark.to.y - mark.from.y) < reach {
            // A click beside everything lets go of what was selected.
            marks = before
            selected = nil
            return nil
        }
        guard marks != before else { return nil }
        return (grab == .drawing ? mark.kind.name : "Move \(mark.kind.name)", before)
    }

    /// Ends the typing. Words left empty are taken away.
    mutating func finishTyping() -> (name: String, before: [Mark])? {
        guard let id = typing else { return nil }
        typing = nil
        change(id) { $0.text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if marks.first(where: { $0.id == id })?.text.isEmpty != false {
            marks.removeAll { $0.id == id }
            selected = nil
        }
        return marks == before ? nil : ("Text", before)
    }

    // MARK: Undo

    struct Step {
        let name: String
        let shot: Shot
        let marks: [Mark]
        /// Steps made with one drag of a slider are one step.
        var run: String?
    }

    private(set) var past: [Step] = []
    private(set) var future: [Step] = []
    static let most = 60

    mutating func remember(_ step: Step) {
        future = []
        if let run = step.run, past.last?.run == run { return }
        past.append(step)
        if past.count > Self.most { past.removeFirst() }
    }

    /// Steps back (or forward), given how things are now. Returns how they should be.
    mutating func step(back: Bool, shot: Shot) -> Step? {
        guard let step = back ? past.popLast() : future.popLast() else { return nil }
        let now = Step(name: step.name, shot: shot, marks: marks)
        if back { future.append(now) } else { past.append(now) }
        marks = step.marks
        if selectedMark == nil { selected = nil }
        return step
    }
}

/// Which edges of the crop the pointer has hold of.
struct CropGrip: Equatable {
    var left = false, top = false, right = false, bottom = false
    /// The whole frame is being moved.
    var inside = false

    var isCorner: Bool { (left || right) && (top || bottom) }

    /// Nil when the point is out in the open, where a new frame starts.
    static func at(_ point: CGPoint, of area: CGRect, reach: CGFloat) -> CropGrip? {
        guard area.insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }
        // On a small frame the edges give way, so its middle can still be taken hold of.
        let x = min(reach, area.width / 4), y = min(reach, area.height / 4)
        var grip = CropGrip()
        grip.left = point.x < area.minX + x
        grip.right = point.x > area.maxX - x
        grip.top = point.y < area.minY + y
        grip.bottom = point.y > area.maxY - y
        grip.inside = !(grip.left || grip.right || grip.top || grip.bottom)
        return grip
    }

    /// The frame after the pointer has moved by `move`, kept inside `whole`.
    func pull(_ area: CGRect, by move: CGSize, within whole: CGRect, least: CGFloat = Shot.leastSide) -> CGRect {
        if inside {
            let x = min(max(area.minX + move.width, whole.minX), whole.maxX - area.width)
            let y = min(max(area.minY + move.height, whole.minY), whole.maxY - area.height)
            return CGRect(x: x, y: y, width: area.width, height: area.height)
        }
        var x0 = area.minX, x1 = area.maxX, y0 = area.minY, y1 = area.maxY
        if left { x0 = min(max(x0 + move.width, whole.minX), x1 - least) }
        if right { x1 = max(min(x1 + move.width, whole.maxX), x0 + least) }
        if top { y0 = min(max(y0 + move.height, whole.minY), y1 - least) }
        if bottom { y1 = max(min(y1 + move.height, whole.maxY), y0 + least) }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
