// Checks for the screenshot history: what it keeps, what it puts on disk and takes off again, and
// that the caller never waits for the disk. Every check works in a temporary folder of its own.

import AppKit
import CoreGraphics
import Foundation
import Observation

/// The checks are a plain script running on the main thread, which is where History lives.
func runHistoryChecks() {
    MainActor.assumeIsolated { historyChecks() }
}

// MARK: Helpers

private let red = CGColor(srgbRed: 0.9, green: 0.15, blue: 0.15, alpha: 1)
private let green = CGColor(srgbRed: 0.15, green: 0.7, blue: 0.25, alpha: 1)
private let blue = CGColor(srgbRed: 0.15, green: 0.3, blue: 0.9, alpha: 1)

private func solid(_ width: Int, _ height: Int, _ colour: CGColor) -> CGImage {
    picture(width, height, background: colour) { _ in }
}

private func isColour(_ image: CGImage?, _ colour: CGColor) -> Bool {
    guard let image, let parts = colour.components else { return false }
    let pixel = Bitmap(image)[image.width / 2, image.height / 2]
    return close(pixel.r, Int(parts[0] * 255), within: 3) && close(pixel.g, Int(parts[1] * 255), within: 3)
        && close(pixel.b, Int(parts[2] * 255), within: 3)
}

private func decoded(_ data: Data?) -> Shot? {
    data.flatMap { Pixels.shot(from: $0) }
}

private func names(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}

/// The files an entry has on disk, by what follows its id in the file name.
private func kinds(of entry: History.Entry?, in directory: URL) -> Set<String> {
    guard let entry else { return [] }
    return Set(names(in: directory).filter { $0.hasPrefix(entry.id.uuidString) }
        .map { String($0.dropFirst(entry.id.uuidString.count)) })
}

@MainActor
private func inTemporaryFolder(_ body: (URL) -> Void) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("wavesnap-history-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    body(directory)
}

/// Turns the main run loop until `done` says so, which lets work queued for the main actor run.
/// This is how the script waits for async code: it has no `await` of its own.
@MainActor
private func turnRunLoop(upTo seconds: Double = 20, until done: () -> Bool) {
    let deadline = Date().addingTimeInterval(seconds)
    while !done(), Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
    }
}

@MainActor
private final class Flag {
    var isSet = false
}

/// True when `change` invalidates whatever `read` looked at, the way a SwiftUI view would be.
@MainActor
private func isObserved(_ read: () -> Void, change: () -> Void) -> Bool {
    final class Seen: @unchecked Sendable { var changed = false }
    let seen = Seen()
    withObservationTracking(read) { seen.changed = true }
    change()
    return seen.changed
}

// MARK: Checks

@MainActor
private func historyChecks() {
    section("History")

    // Recording, and what lands on disk.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        check(history.entries.isEmpty, "a new history starts empty")
        check(!FileManager.default.fileExists(atPath: directory.path), "an empty history writes nothing")

        let first = history.record(original: Shot(image: solid(300, 200, red), dpi: 144), finished: solid(400, 300, green))
        let second = history.record(original: Shot(image: solid(120, 90, red), dpi: 72), finished: solid(200, 150, blue))
        check(first != nil && second != nil && first?.id != second?.id, "recording returns the new entry")
        check(history.entries.map(\.id) == [second?.id, first?.id], "the newest entry comes first")
        check(isObserved { _ = history.entries } change: {
            history.record(original: Shot(image: solid(64, 48, red), dpi: 72), finished: solid(64, 48, red))
            history.entries.first.map(history.remove)
        }, "a view showing the entries is told about a new one")
        check(history.entries.first.map { $0.width == 120 && $0.height == 90 } ?? false
              && history.entries.last.map { $0.width == 300 && $0.height == 200 } ?? false,
              "an entry carries the original's size")

        // No waiting here: these may be answered from memory or from disk.
        if let first {
            check(history.original(for: first)?.image.width == 300, "the original is there straight away")
            check(isColour(decoded(history.finishedData(for: first))?.image, green), "the finished picture is there straight away")
            check(history.thumbnail(for: first) != nil, "a thumbnail is there straight away")
        }

        history.waitUntilWritten()
        check(FileManager.default.fileExists(atPath: directory.appendingPathComponent("index.json").path),
              "the index file is written")
        for (entry, name) in [(first, "first"), (second, "second")] {
            let files = kinds(of: entry, in: directory)
            check(files.contains("-original.png") && files.contains("-finished.png"),
                  "the \(name) entry's original and finished PNGs are on disk", "\(files)")
        }
        check(history.unwrittenCount == 0, "pictures held in memory are let go once written", "\(history.unwrittenCount)")
        if let first {
            check(history.original(for: first)?.image.width == 300, "the original is served from disk afterwards")
            check(isColour(decoded(history.finishedData(for: first))?.image, green), "the finished picture is served from disk afterwards")
        }

        // A second History on the same folder stands in for the next launch.
        let reloaded = History(directory: directory)
        check(reloaded.entries == history.entries, "reopening the folder loads the same entries", "\(reloaded.entries)")
        if let first, let second {
            let big = reloaded.original(for: first), small = reloaded.original(for: second)
            check(big?.image.width == 300 && big?.image.height == 200 && small?.image.width == 120 && small?.image.height == 90,
                  "reloaded originals keep their pixel size")
            check(big.map { abs($0.dpi - 144) < 1 } ?? false && small.map { abs($0.dpi - 72) < 1 } ?? false,
                  "reloaded originals keep their dpi", "\(big?.dpi ?? 0), \(small?.dpi ?? 0)")
            check(isColour(big?.image, red), "a reloaded original is the picture that was recorded")

            let done = decoded(reloaded.finishedData(for: first))
            check(done?.image.width == 400 && done?.image.height == 300 && isColour(done?.image, green),
                  "the reloaded finished picture is the one recorded")
            check(done.map { abs($0.dpi - 144) < 1 } ?? false, "the finished picture has the original's dpi", "\(done?.dpi ?? 0)")
            check(isColour(decoded(reloaded.finishedData(for: second))?.image, blue), "each entry keeps its own finished picture")
            check(isColour(reloaded.thumbnail(for: first), green), "a reloaded entry has a thumbnail")
        }
    }

    // The limit.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let finished = solid(60, 40, green)
        let extra = 3
        let all = (0..<(History.limit + extra)).compactMap {
            history.record(original: Shot(image: solid(40 + $0, 30, red), dpi: 72), finished: finished)
        }
        check(all.count == History.limit + extra && history.entries.count == History.limit, "no more than the limit is kept",
              "\(history.entries.count)")
        check(history.entries.first == all.last && history.entries.last == all[extra], "the oldest entries are the ones dropped")
        check(history.original(for: all[0]) == nil && history.finishedData(for: all[0]) == nil && history.thumbnail(for: all[0]) == nil,
              "a dropped entry has nothing to give")

        history.waitUntilWritten()
        check(all.prefix(extra).allSatisfy { kinds(of: $0, in: directory).isEmpty }, "dropped entries' files are deleted")
        check(all.dropFirst(extra).allSatisfy { kinds(of: $0, in: directory).isSuperset(of: ["-original.png", "-finished.png"]) },
              "kept entries' files stay")
        check(History(directory: directory).entries == history.entries, "the limit holds after reopening the folder")
    }

    // Deleting with a way back.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let made = [red, green, blue].compactMap {
            history.record(original: Shot(image: solid(80, 60, $0), dpi: 144), finished: solid(100, 80, $0))
        }
        guard made.count == 3 else { return check(false, "three entries are recorded") }
        history.waitUntilWritten()
        let all = history.entries

        history.discard(made[1])
        history.waitUntilWritten()
        check(history.entries == [made[2], made[0]] && history.discarded == [made[1]], "discard takes the entry out of the list")
        check(!kinds(of: made[1], in: directory).isEmpty, "a discarded entry's files are kept for now")
        check(history.restore() == made[1] && history.entries == all && history.discarded.isEmpty, "restore puts it back where it was")
        check(history.finishedData(for: made[1]) != nil && history.original(for: made[1]) != nil, "a restored entry still has its pictures")
        history.waitUntilWritten()
        check(History(directory: directory).entries == all, "a restored entry is there after reopening the folder")

        history.discard(made[2]); history.discard(made[0])
        check(history.restore() == made[0] && history.restore() == made[2] && history.entries == all, "several come back, the last deleted first")
        check(history.restore() == nil && history.entries == all, "restoring with nothing deleted does nothing")

        history.discard(made[1]); history.discard(made[1])
        check(history.discarded.count == 1, "discarding twice counts once")
        history.settle()
        history.waitUntilWritten()
        check(kinds(of: made[1], in: directory).isEmpty && history.restore() == nil, "once settled, the files are gone and it can't come back")
        check(!kinds(of: made[0], in: directory).isEmpty && !kinds(of: made[2], in: directory).isEmpty, "settling leaves the other entries alone")

        // The app goes away with a delete still undoable: the next launch must not keep its files.
        history.discard(made[0])
        history.waitUntilWritten()
        let reopened = History(directory: directory)
        reopened.waitUntilWritten()
        check(reopened.entries == [made[2]] && kinds(of: made[0], in: directory).isEmpty, "a delete left undoable is finished on the next launch")

        history.clear()
        history.waitUntilWritten()
        check(history.discarded.isEmpty && names(in: directory).allSatisfy { !$0.hasSuffix(".png") }, "clear also deletes what could have come back")
    }

    // Remove and clear.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let made = [red, green, blue].compactMap {
            history.record(original: Shot(image: solid(80, 60, $0), dpi: 144), finished: solid(100, 80, $0))
        }
        guard made.count == 3 else { return check(false, "three entries are recorded") }
        history.waitUntilWritten()

        history.remove(made[1])
        check(history.entries == [made[2], made[0]], "remove takes out just that entry")
        check(history.original(for: made[1]) == nil && history.finishedData(for: made[1]) == nil, "a removed entry has nothing to give")
        history.waitUntilWritten()
        check(kinds(of: made[1], in: directory).isEmpty, "remove deletes the entry's files", "\(names(in: directory))")
        check(!kinds(of: made[0], in: directory).isEmpty && !kinds(of: made[2], in: directory).isEmpty, "remove leaves the other entries' files")
        check(History(directory: directory).entries == [made[2], made[0]], "a removed entry stays removed after reopening the folder")

        // Removed before its files were written: the queued writes must not leave anything behind.
        if let hasty = history.record(original: Shot(image: solid(80, 60, red), dpi: 144), finished: solid(100, 80, red)) {
            history.remove(hasty)
            history.waitUntilWritten()
            check(kinds(of: hasty, in: directory).isEmpty, "removing an entry straight after recording it leaves no files")
        }
        history.remove(made[1])
        check(history.entries.count == 2, "removing an entry twice is harmless")

        history.clear()
        check(history.entries.isEmpty, "clear empties the history")
        history.waitUntilWritten()
        check(names(in: directory).allSatisfy { !$0.hasSuffix(".png") }, "clear deletes every picture", "\(names(in: directory))")
        check(History(directory: directory).entries.isEmpty, "a cleared history is empty after reopening the folder")
    }

    // Update.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        guard let entry = history.record(original: Shot(image: solid(300, 200, red), dpi: 144), finished: solid(400, 300, green))
        else { return check(false, "an entry is recorded") }
        check(isColour(history.thumbnail(for: entry, side: 64), green), "the thumbnail shows the finished picture")
        history.waitUntilWritten()

        check(isObserved { _ = history.thumbnail(for: entry, side: 64) } change: {
            history.update(entry, finished: solid(500, 250, blue))
        }, "a view showing a thumbnail is told when update changes it")
        check(history.entries == [entry], "update keeps the entry where it is")
        let now = decoded(history.finishedData(for: entry))
        check(now?.image.width == 500 && now?.image.height == 250 && isColour(now?.image, blue), "update replaces the finished picture at once")
        let thumbnail = history.thumbnail(for: entry, side: 64)
        check(isColour(thumbnail, blue) && thumbnail?.width == 64 && thumbnail?.height == 32, "update replaces the thumbnail",
              "\(thumbnail?.width ?? 0)x\(thumbnail?.height ?? 0)")

        history.waitUntilWritten()
        let reloaded = History(directory: directory)
        let stored = decoded(reloaded.finishedData(for: entry))
        check(stored?.image.width == 500 && isColour(stored?.image, blue), "the updated picture is the one on disk")
        check(stored.map { abs($0.dpi - 144) < 1 } ?? false, "an updated picture keeps the original's dpi")
        check(isColour(reloaded.thumbnail(for: entry, side: 64), blue), "the updated thumbnail is the one on disk")
        let original = reloaded.original(for: entry)
        check(original?.image.width == 300 && isColour(original?.image, red), "update leaves the original alone")

        // Several updates in a row: only the last one matters.
        history.update(entry, finished: solid(410, 300, red))
        history.update(entry, finished: solid(420, 300, green))
        history.waitUntilWritten()
        check(decoded(History(directory: directory).finishedData(for: entry))?.image.width == 420, "the last of several updates wins")

        history.remove(entry)
        history.update(entry, finished: solid(90, 90, red))
        history.waitUntilWritten()
        check(history.entries.isEmpty && history.finishedData(for: entry) == nil && kinds(of: entry, in: directory).isEmpty,
              "updating a removed entry does nothing")
    }

    // Missing files and a damaged index.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let made = [red, green, blue].compactMap {
            history.record(original: Shot(image: solid(80, 60, $0), dpi: 144), finished: solid(100, 80, $0))
        }
        guard made.count == 3 else { return check(false, "three entries are recorded") }
        history.waitUntilWritten()
        let index = directory.appendingPathComponent("index.json")

        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(made[1].id.uuidString)-finished.png"))
        let reloaded = History(directory: directory)
        check(reloaded.entries == [made[2], made[0]], "an entry with a missing file is dropped", "\(reloaded.entries.count)")
        reloaded.waitUntilWritten()
        check(kinds(of: made[1], in: directory).isEmpty, "the dropped entry's other files are cleared away")
        check(!((try? String(contentsOf: index, encoding: .utf8)) ?? made[1].id.uuidString).contains(made[1].id.uuidString),
              "the index stops listing the dropped entry")
        check(isColour(reloaded.original(for: made[0])?.image, red), "the entries that are left still work")

        // One line from a version that knows more than this one.
        if var lines = (try? JSONSerialization.jsonObject(with: Data(contentsOf: index))) as? [Any] {
            lines.insert(["entry": "something new"], at: 1)
            try? JSONSerialization.data(withJSONObject: lines).write(to: index)
            let mixed = History(directory: directory)
            mixed.waitUntilWritten()
            check(mixed.entries == [made[2], made[0]] && isColour(mixed.original(for: made[0])?.image, red),
                  "one line that can't be read doesn't cost the other screenshots", "\(mixed.entries.count)")
        }

        try? Data("{ this is not an index".utf8).write(to: index)
        let damaged = History(directory: directory)
        check(damaged.entries.isEmpty, "a damaged index gives an empty history")
        let fresh = damaged.record(original: Shot(image: solid(80, 60, red), dpi: 144), finished: solid(100, 80, green))
        damaged.waitUntilWritten()
        let after = History(directory: directory)
        check(fresh != nil && after.entries.map(\.id) == [fresh?.id], "a history with a damaged index works again afterwards",
              "\(after.entries.count)")
        check(isColour(decoded(fresh.flatMap { after.finishedData(for: $0) })?.image, green), "and keeps what is recorded next")

        try? Data(#"{"entries": 3}"#.utf8).write(to: index)
        check(History(directory: directory).entries.isEmpty, "an index of the wrong shape gives an empty history")

        // A plain file where the folder should be: nothing can be written, nothing may crash.
        let blocked = directory.appendingPathComponent("not-a-folder")
        try? Data("x".utf8).write(to: blocked)
        let stuck = History(directory: blocked)
        let kept = stuck.record(original: Shot(image: solid(80, 60, red), dpi: 144), finished: solid(100, 80, blue))
        stuck.waitUntilWritten()
        check(kept.map { isColour(decoded(stuck.finishedData(for: $0))?.image, blue) && stuck.original(for: $0) != nil } ?? false,
              "an entry that can't be written is still served from memory")
    }

    // Thumbnails.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let original = Shot(image: solid(80, 60, red), dpi: 144)
        guard let wide = history.record(original: original, finished: solid(1600, 900, green)),
              let tall = history.record(original: original, finished: solid(600, 1500, blue)),
              let tiny = history.record(original: original, finished: solid(100, 80, red))
        else { return check(false, "three entries are recorded") }

        @MainActor func checkThumbnails(of history: History, _ stage: String) {
            for side in [64, 320, 1000] {
                let image = history.thumbnail(for: wide, side: CGFloat(side))
                check(image.map { max($0.width, $0.height) == side } ?? false, "a \(side) px thumbnail is \(side) px on its longer edge (\(stage))",
                      "\(image?.width ?? 0)x\(image?.height ?? 0)")
            }
            let small = history.thumbnail(for: wide, side: 64)
            check(small?.height == 36 && isColour(small, green), "a thumbnail keeps the picture's shape (\(stage))")
            let upright = history.thumbnail(for: tall, side: 320)
            check(upright?.width == 128 && upright?.height == 320, "a tall picture is limited by its height (\(stage))",
                  "\(upright?.width ?? 0)x\(upright?.height ?? 0)")
            let little = history.thumbnail(for: tiny, side: 320)
            check(little?.width == 100 && little?.height == 80, "a small picture isn't scaled up (\(stage))")
            let usual = history.thumbnail(for: wide)
            check(usual.map { max($0.width, $0.height) <= 320 } ?? false, "the usual thumbnail is at most 320 px (\(stage))")
            check(history.thumbnail(for: wide, side: 64) === small, "a thumbnail is made once and kept (\(stage))")
        }

        checkThumbnails(of: history, "from memory")
        history.waitUntilWritten()
        checkThumbnails(of: History(directory: directory), "from disk")
        check(history.thumbnail(for: wide, side: 0) == nil, "a thumbnail of no size is refused")
    }

    // The caller doesn't wait for the disk.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let original = Shot(image: solid(5000, 3000, blue), dpi: 144)
        let finished = solid(5600, 3600, green)

        let start = DispatchTime.now().uptimeNanoseconds
        let entry = history.record(original: original, finished: finished)
        let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        check(milliseconds < 50, "recording a 5000×3000 screenshot doesn't wait for the disk", "\(milliseconds) ms")
        check(entry != nil && history.entries.first == entry, "and the entry is listed at once")

        history.waitUntilWritten()
        let reloaded = History(directory: directory)
        let back = entry.flatMap { reloaded.original(for: $0) }
        check(back?.image.width == 5000 && back?.image.height == 3000, "the big screenshot is written in full")
        check(entry.flatMap { reloaded.thumbnail(for: $0, side: 128) }?.width == 128, "and has a thumbnail")
    }

    // The async way of waiting, and letting go of memory without being asked.
    inTemporaryFolder { directory in
        let history = History(directory: directory)
        let entry = history.record(original: Shot(image: solid(900, 600, red), dpi: 144), finished: solid(1000, 700, green))
        let flushed = Flag()
        Task { @MainActor in
            await history.flush()
            flushed.isSet = true
        }
        turnRunLoop { flushed.isSet }
        check(flushed.isSet, "flush() returns")
        check(kinds(of: entry, in: directory).isSuperset(of: ["-original.png", "-finished.png"]), "after flush() the files are on disk")

        let other = History(directory: directory)
        other.record(original: Shot(image: solid(900, 600, red), dpi: 144), finished: solid(1000, 700, blue))
        check(other.unwrittenCount == 2, "a new original and finished picture start out in memory", "\(other.unwrittenCount)")
        turnRunLoop { other.unwrittenCount == 0 }
        check(other.unwrittenCount == 0, "pictures are let go by themselves once written", "\(other.unwrittenCount)")
    }
}
