import AppKit
import Observation
import os

/// The screenshots taken recently: for each, the original and the finished picture, kept on disk.
///
/// `entries` changes at once on the main actor; the files follow on a background queue. Until its
/// files have landed, an entry is served from the pictures still held in memory.
@Observable @MainActor
final class History {
    static let shared = History(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Wavesnap/History", isDirectory: true))

    struct Entry: Identifiable, Codable, Hashable {
        let id: UUID
        let date: Date
        /// Size of the original screenshot in pixels.
        let width: Int
        let height: Int
    }

    /// Newest first.
    private(set) var entries: [Entry] = []
    /// Deleted a moment ago and still possible to bring back, the latest last. They are already
    /// out of the list and the index, so if the app goes away their files are cleared up as
    /// belonging to nobody the next time it opens.
    private(set) var discarded: [Entry] = []
    let directory: URL
    static let limit = 30
    /// Longer edge of the small copy kept beside each finished picture. Thumbnails are cut from it,
    /// so a list of them doesn't have to decode a full-size PNG per row.
    static let smallSide: CGFloat = 640

    /// Counts `update` calls. `thumbnail` and `finishedData` read it, so a view showing either is
    /// redrawn when an entry's picture changes even though `entries` stays the same.
    private var pictureChanges = 0

    /// Pictures whose files aren't on disk yet. They are let go once the files land.
    @ObservationIgnored private var originals: [UUID: (shot: Shot, version: Int)] = [:]
    @ObservationIgnored private var finished: [UUID: (image: CGImage, version: Int)] = [:]
    /// Resolution of each entry's original, reused for its finished picture. Also the set of known entries.
    @ObservationIgnored private var dpi: [UUID: Double] = [:]
    /// What was drawn on each screenshot, and where it was cut from its surroundings.
    @ObservationIgnored private var marks: [UUID: [Mark]] = [:]
    @ObservationIgnored private var places: [UUID: Shot.Place] = [:]
    @ObservationIgnored private var thumbnails: [UUID: [Int: CGImage]] = [:]
    @ObservationIgnored private var version = 0

    /// All disk work goes through this queue, in the order it was asked for.
    @ObservationIgnored private let disk = DispatchQueue(label: "local.wavesnap.history", qos: .utility)
    @ObservationIgnored private let ledger = Ledger()
    @ObservationIgnored private let files: Files

    init(directory: URL) {
        self.directory = directory
        let files = Files(directory: directory)
        self.files = files

        // One listing answers both "are this entry's files there?" and "which files belong to nobody?".
        let present = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        guard !present.isEmpty else { return }

        let index = try? Data(contentsOf: files.index)
        // One line that can't be read costs that one screenshot, not all of them.
        let listed = index.flatMap { try? JSONDecoder().decode([Line].self, from: $0) }?.compactMap(\.stored)
        var seen = Set<UUID>()
        let kept = (listed ?? [])
            .filter {
                present.contains(files.name($0.entry.id, .original))
                    && present.contains(files.name($0.entry.id, .finished))
                    && seen.insert($0.entry.id).inserted
            }
            .prefix(Self.limit)

        entries = kept.map(\.entry)
        for stored in kept {
            dpi[stored.entry.id] = stored.dpi
            marks[stored.entry.id] = stored.marks
            places[stored.entry.id] = stored.place
            ledger.expect(stored.entry.id, version: 0)
        }

        // The list is there and the disk won't hand it over: that says nothing about the pictures.
        if index == nil, present.contains(Files.indexName) { return }

        // Pictures left behind by a lost index, a crash or a dropped entry would otherwise stay on
        // the disk for good, unseen.
        let orphans = present.filter { name in
            guard let id = Files.entryID(ofFileNamed: name) else { return false }
            return dpi[id] == nil
        }
        if kept.count != listed?.count { saveIndex() }
        if !orphans.isEmpty {
            disk.async { orphans.forEach { files.delete(named: $0) } }
        }
    }

    /// Adds a screenshot and how it looked when finished. Returns the new entry.
    @discardableResult
    func record(original: Shot, finished picture: CGImage) -> Entry? {
        let entry = Entry(id: UUID(), date: Date(), width: original.image.width, height: original.image.height)
        let id = entry.id
        dpi[id] = original.dpi
        entries.insert(entry, at: 0)

        ledger.expect(id, version: 0)
        store(original, for: id, withSurround: true)
        store(picture, for: id)

        let dropped = entries.dropFirst(Self.limit).map(\.id)
        entries.removeLast(dropped.count)
        forget(dropped)
        saveIndex()
        delete(dropped)
        return entry
    }

    /// Keeps a new crop of an entry's screenshot and what is drawn on it. Returns the entry with
    /// its new size.
    @discardableResult
    func revise(_ entry: Entry, original: Shot, marks drawn: [Mark]) -> Entry {
        let id = entry.id
        guard dpi[id] != nil else { return entry }
        marks[id] = drawn.isEmpty ? nil : drawn
        var revised = entry
        if original.surround?.place != places[id] {
            // The first crop of a picture that came without surroundings: the picture is them.
            store(original, for: id, withSurround: places[id] == nil)
            revised = Entry(id: id, date: entry.date, width: original.image.width, height: original.image.height)
            if let index = entries.firstIndex(where: { $0.id == id }) { entries[index] = revised }
        }
        saveIndex()
        return revised
    }

    /// False once an entry has been cleared or deleted for good.
    func knows(_ entry: Entry) -> Bool { dpi[entry.id] != nil }

    func marks(for entry: Entry) -> [Mark] { marks[entry.id] ?? [] }

    /// Replaces an entry's finished picture, after the look was changed.
    func update(_ entry: Entry, finished picture: CGImage) {
        guard dpi[entry.id] != nil else { return }
        store(picture, for: entry.id)
        pictureChanges += 1
    }

    func original(for entry: Entry) -> Shot? {
        guard dpi[entry.id] != nil else { return nil }
        if let waiting = originals[entry.id] { return waiting.shot }
        guard var shot = files.data(entry.id, .original).flatMap({ Pixels.shot(from: $0) }) else { return nil }
        if let place = places[entry.id], let around = files.data(entry.id, .surround).flatMap(Self.image(from:)) {
            shot.surround = Shot.Surround(image: around, place: place)
        }
        return shot
    }

    /// The finished picture as PNG data, ready for the clipboard or a file.
    func finishedData(for entry: Entry) -> Data? {
        _ = pictureChanges
        guard let resolution = dpi[entry.id] else { return nil }
        // A picture on its way to disk is newer than any file already there.
        if let waiting = finished[entry.id] { return Pixels.png(waiting.image, dpi: resolution) }
        return files.data(entry.id, .finished)
    }

    /// A small copy of the finished picture, at most `side` pixels on its longer edge.
    func thumbnail(for entry: Entry, side: CGFloat = 320) -> CGImage? {
        _ = pictureChanges
        guard dpi[entry.id] != nil, side.isFinite, side >= 1 else { return nil }
        let id = entry.id, key = Int(side)
        if let cached = thumbnails[id]?[key] { return cached }

        let source: CGImage?
        if let waiting = finished[id] {
            source = waiting.image
        } else if side <= Self.smallSide, let small = files.data(id, .small).flatMap(Self.image(from:)) {
            source = small
        } else {
            source = files.data(id, .finished).flatMap(Self.image(from:))
        }
        guard let source else { return nil }
        let thumbnail = Pixels.downscaled(source, maxSide: CGFloat(key))
        thumbnails[id, default: [:]][key] = thumbnail
        return thumbnail
    }

    /// Takes an entry out of the list but keeps its pictures until `settle`, so it can come back.
    func discard(_ entry: Entry) {
        guard entries.contains(where: { $0.id == entry.id }) else { return }
        entries.removeAll { $0.id == entry.id }
        discarded.append(entry)
        saveIndex()
    }

    /// Puts the entry deleted last back where it was. The list may then be one over its limit:
    /// something asked back for is not dropped again until the next screenshot is taken.
    @discardableResult
    func restore() -> Entry? {
        guard let entry = discarded.popLast() else { return nil }
        entries.insert(entry, at: entries.firstIndex { $0.date < entry.date } ?? entries.count)
        saveIndex()
        return entry
    }

    /// Deletes the discarded entries' pictures for good.
    func settle() {
        guard !discarded.isEmpty else { return }
        let ids = discarded.map(\.id)
        discarded = []
        forget(ids)
        delete(ids)
    }

    /// Deletes an entry at once, with no way back.
    func remove(_ entry: Entry) {
        guard dpi[entry.id] != nil else { return }
        entries.removeAll { $0.id == entry.id }
        discarded.removeAll { $0.id == entry.id }
        forget([entry.id])
        saveIndex()
        delete([entry.id])
    }

    /// The question asked before clearing, the same words wherever it is asked from.
    nonisolated static let clearTitle = "Clear all recent screenshots?"
    nonisolated static let clearDetail = "This can't be undone. Pictures you have saved or copied are not affected."

    func clear() {
        settle()
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        entries = []
        forget(ids)
        saveIndex()
        delete(ids)
    }

    // MARK: Waiting for the disk

    /// Returns once everything asked for so far has been written (or deleted).
    func flush() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            disk.async { done.resume() }
        }
        release()
    }

    /// The same for code that can't await: quitting, and the checks. Blocks until the disk is idle.
    func waitUntilWritten() {
        disk.sync {}
        release()
    }

    /// How many pictures are still held in memory because their files haven't landed.
    var unwrittenCount: Int { originals.count + finished.count }

    // MARK: Private

    private func store(_ original: Shot, for id: UUID, withSurround: Bool) {
        version += 1
        let version = version
        originals[id] = (original, version)
        places[id] = original.surround?.place
        disk.async { [files, ledger] in
            guard ledger.isKnown(id) else { return }
            if withSurround, let around = original.surround {
                _ = files.write(Pixels.png(around.image, dpi: original.dpi), to: files.name(id, .surround))
            }
            if files.write(Pixels.png(original.image, dpi: original.dpi), to: files.name(id, .original)) {
                ledger.landed(original: id, version: version)
            }
        }
        disk.async { [weak self] in
            Task { @MainActor in self?.release() }
        }
    }

    private func store(_ picture: CGImage, for id: UUID) {
        guard let resolution = dpi[id] else { return }
        version += 1
        let version = version, smallSide = Self.smallSide
        finished[id] = (picture, version)
        thumbnails[id] = nil
        ledger.expect(id, version: version)

        disk.async { [files, ledger] in
            // Skip a picture that was replaced or removed while it waited its turn.
            guard ledger.wants(id, version: version) else { return }
            _ = files.write(Pixels.png(Pixels.downscaled(picture, maxSide: smallSide), dpi: 72),
                            to: files.name(id, .small))
            if files.write(Pixels.png(picture, dpi: resolution), to: files.name(id, .finished)) {
                ledger.landed(finished: id, version: version)
            }
        }
        // Full-size pictures are big; drop them as soon as the files are there.
        disk.async { [weak self] in
            Task { @MainActor in self?.release() }
        }
    }

    /// Lets go of the in-memory pictures whose files have landed. A picture that couldn't be
    /// written stays, so the entry keeps working until the app quits.
    private func release() {
        let landed = ledger.takeLanded()
        for (id, version) in landed.originals where originals[id]?.version == version { originals[id] = nil }
        for (id, version) in landed.finished where finished[id]?.version == version { finished[id] = nil }
    }

    private func forget(_ ids: [UUID]) {
        for id in ids {
            originals[id] = nil
            finished[id] = nil
            dpi[id] = nil
            marks[id] = nil
            places[id] = nil
            thumbnails[id] = nil
        }
        ledger.forget(ids)
    }

    private func delete(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        disk.async { [files] in
            for id in ids {
                for kind in Files.Kind.allCases { files.delete(named: files.name(id, kind)) }
            }
        }
    }

    private func saveIndex() {
        let stored = entries.map { Stored(entry: $0, dpi: dpi[$0.id] ?? 144, marks: marks[$0.id], place: places[$0.id]) }
        disk.async { [files] in
            _ = files.write(try? JSONEncoder().encode(stored), to: Files.indexName)
        }
    }

    /// Decoded from data already in memory, so the picture doesn't depend on a file that may be
    /// deleted while it is still in use.
    private static func image(from data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// One line of the index file.
    private struct Stored: Codable {
        let entry: Entry
        let dpi: Double
        // Missing in lists written before there were any.
        var marks: [Mark]?
        var place: Shot.Place?
    }

    private struct Line: Decodable {
        let stored: Stored?
        init(from decoder: Decoder) { stored = try? Stored(from: decoder) }
    }

    /// Where things live inside the history folder. Used from the disk queue.
    private struct Files: Sendable {
        enum Kind: String, CaseIterable { case original, finished, small, surround }

        static let indexName = "index.json"
        let directory: URL

        var index: URL { directory.appendingPathComponent(Self.indexName) }

        func name(_ id: UUID, _ kind: Kind) -> String { "\(id.uuidString)-\(kind.rawValue).png" }

        /// The entry a file belongs to, or nil for a file that isn't one of ours.
        static func entryID(ofFileNamed name: String) -> UUID? {
            for kind in Kind.allCases {
                let suffix = "-\(kind.rawValue).png"
                if name.hasSuffix(suffix) { return UUID(uuidString: String(name.dropLast(suffix.count))) }
            }
            return nil
        }

        func data(_ id: UUID, _ kind: Kind) -> Data? {
            try? Data(contentsOf: directory.appendingPathComponent(name(id, kind)))
        }

        func write(_ data: Data?, to name: String) -> Bool {
            guard let data else { return false }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent(name), options: .atomic)
                return true
            } catch {
                // To the system log only (Console), so a full disk is traceable.
                Logger(subsystem: "local.wavesnap.Wavesnap", category: "history")
                    .error("Couldn't write \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return false
            }
        }

        func delete(named name: String) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// What the main actor has asked for and what the disk queue has done, shared between the two.
    private final class Ledger: @unchecked Sendable {
        private let lock = NSLock()
        /// The newest finished picture asked for, per entry still in the history.
        private var wanted: [UUID: Int] = [:]
        private var originals: [UUID: Int] = [:]
        private var finished: [UUID: Int] = [:]

        func expect(_ id: UUID, version: Int) { lock.withLock { wanted[id] = version } }
        func forget(_ ids: [UUID]) { lock.withLock { ids.forEach { wanted[$0] = nil } } }
        func isKnown(_ id: UUID) -> Bool { lock.withLock { wanted[id] != nil } }
        func wants(_ id: UUID, version: Int) -> Bool { lock.withLock { wanted[id] == version } }

        func landed(original id: UUID, version: Int) { lock.withLock { originals[id] = version } }
        func landed(finished id: UUID, version: Int) { lock.withLock { finished[id] = version } }

        func takeLanded() -> (originals: [UUID: Int], finished: [UUID: Int]) {
            lock.withLock {
                defer { originals = [:]; finished = [:] }
                return (originals, finished)
            }
        }
    }
}
