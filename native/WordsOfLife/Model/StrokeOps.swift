import CoreGraphics
import Foundation
import PencilKit
import SwiftData

// Writing on the Bible's page kept the moment the Pencil lifts (lane N1, docs/lanes/n1-verse-blocks.md):
// each stroke on a room or a margin section is an operation on its record, `add` or `remove`, not a
// canvas's whole drawing saved after a pause. An op is worked out on a worker from the record's bytes
// as they were (Sendable values only), and committed on the main actor against the record as it is
// then: if anything wrote the record meanwhile (the facing page, Claude, a restore, sync), it's worked
// out again from the new bytes. So nothing is merged three ways and no canvas holds a copy to save over.
// Ops for the page go one at a time, in order; a page turn, a note switch, the scene leaving the
// foreground or a record's removal drains them at once (`drain`).
//
// What this doesn't do (lane N2's): CloudKit still syncs a record's drawing as one value, so two
// devices writing one record before either hears of the other can lose one side's strokes, as before;
// and a stroke is told by its exact kept value, so two byte-identical strokes in one record are one
// for erasing.

/// One stroke (or an eraser's go on one record) on the page's writing.
/// Where writing on a book's page stands (lane Pen on books): the book, the page's hash when it
/// was written, and its paragraph's words with 32 letters of the paragraphs either side, so a room
/// or margin section finds its paragraph again when the book's text changes (Reading.paragraph).
/// The Bible's writing has none: it stands at NASB95's verse numbers.
struct WritingAnchor: Equatable, Sendable {
    var resource: String
    var sourceHash: String
    var quote: String
    var contextBefore: String
    var contextAfter: String
}

struct StrokeOp: Identifiable, Sendable {
    let id: UUID
    let target: Target
    let change: Change
    /// The eraser go it came from: a record keeps an earlier version per go, not one per stroke
    /// (another, holding the first's strokes too, when it gained strokes since).
    var go: UUID?
    /// The page's line, in ems (the record's growth is in whole lines).
    var lineEms: Double
    /// Made by the ink bar's Undo (it records no Undo step of its own).
    var undoing = false
    /// The eraser's pass it came from (one Undo takes back a whole pass); nil for a stroke.
    var pass: UUID?
    /// Ops not kept when the eraser took their strokes (their pictures stay hidden while this waits).
    var erases: [UUID] = []

    enum Target: Equatable, Sendable {
        /// A room or a section there now.
        case writing(uid: String)
        /// A new margin section beside a verse, its uid reserved when its first stroke was routed, so
        /// the strokes after it join it before it's kept.
        /// `at`: on a book's page, its book and the paragraph's anchors (lane Pen on books); nil on the Bible.
        /// `side`: the margin it's in (lane side-margins), carried to the record when it's made.
        case newSection(uid: String, book: String, chapter: Int, verse: Int, noteUID: String?, at: WritingAnchor? = nil,
                        side: PageWritings.Side = .right)

        case leaf(uid: String, page: String)
        case newRoom(uid: String, book: String, chapter: Int, verse: Int, noteUID: String?, at: WritingAnchor? = nil)

        var uid: String {
            switch self {
            case .writing(let uid), .newSection(let uid, _, _, _, _, _, _), .newRoom(let uid, _, _, _, _, _): uid
            case let .leaf(uid, page): "leaf-page/" + uid + "/" + page
            }
        }
    }

    enum Change: @unchecked Sendable {
        /// PencilKit strokes as the page's canvas held them, moved so the record's ink area starts at
        /// `origin`, at text size `em`: converted on the worker.
        case addPencil(PKDrawing, origin: CGPoint, em: CGFloat)
        /// Strokes already in the format's reference units (the ink layer's own pens, Undo).
        case add([DrawingData.Stroke])
        /// These kept strokes taken off, one occurrence each, as the record was when the eraser saw it
        /// (`seen`): an occurrence is taken only while the record holds as many of that stroke as then.
        case remove([DrawingData.Stroke], seen: Data)
        /// Erased strokes put back (Undo), each only while the record holds fewer of it than `before`
        /// (the record before the erasing) did: worked out again every time the op is, so writing
        /// brought back meanwhile (Bring Back Earlier Writing, another window) isn't written twice.
        case restore([DrawingData.Stroke], before: [DrawingData.Stroke])
        case undoLeaf(LeafStrokeUndo)
    }

    init(target: Target, change: Change, go: UUID? = nil, lineEms: Double, undoing: Bool = false, pass: UUID? = nil, erases: [UUID] = [],
         id: UUID = UUID()) {
        self.id = id
        self.target = target
        self.change = change
        self.go = go
        self.lineEms = lineEms
        self.undoing = undoing
        self.pass = pass
        self.erases = erases
    }

    /// The strokes a removal takes off (none for anything else).
    var removing: [DrawingData.Stroke] {
        if case let .remove(strokes, _) = change { strokes } else { [] }
    }
}

/// An op worked out against some bytes: the record's new drawing, and what changed.
struct PreparedStrokes: Sendable, Equatable {
    /// The bytes it was worked out from (the record must still hold them to take `bytes`).
    var from: Data
    var bytes: Data
    /// The strokes added (kept form) and taken off.
    var added: [DrawingData.Stroke]
    var removed: [DrawingData.Stroke]
    /// The lowest ink, in ems from the top of the record's ink area (for its growth).
    var lowest: Double
    var leafUndo: LeafStrokeUndo? = nil
    var leafSpace: LeafStrokeSpace? = nil
    var leafParts: [LeafStrokePart]? = nil
    var leafRemovedIDs: [String]? = nil
}

struct LeafStrokeUndo: Sendable, Equatable {
    var added: [String]
    var removals: Set<String>
    var pages: [String] = []
}

struct LeafStrokeSpace: Equatable, Sendable {
    struct Page: Equatable, Sendable { var uid: String; var geometry: WritingLeaves.Geometry; var elements: [WritingElement] = [] }
    var source: Page
    /// Where the source page's own band ends (`LeafContinuation.reach`): the old limit for a page
    /// that never grew, a tall page's own height when it has a continuation, the tallest page when
    /// it has none. What's written below it goes on continuation pages, 6000 units each.
    var reach: Double = LeafContinuation.limit
}
struct LeafStrokePart: Equatable, Sendable {
    var page: String; var geometry: WritingLeaves.Geometry; var strokes: [DrawingData.Stroke]
}

enum StrokeOps {
    /// A stroke's points thinned to `most`, keeping both ends (never cut: until N1 a stroke past 5,000
    /// points lost its tail, `prefix(5000)`).
    static func thinned(_ points: [[Double]], most: Int = 5000) -> [[Double]] {
        guard points.count > most, most >= 2 else { return points }
        let step = Double(points.count - 1) / Double(most - 1)
        return (0..<most).map { points[min(points.count - 1, Int((Double($0) * step).rounded()))] }
    }

    /// PencilKit strokes (the page's canvas points) as a record at `origin` keeps them, in reference
    /// units at text size `em`, kept form.
    static func kept(_ drawing: PKDrawing, origin: CGPoint, em: CGFloat) -> [DrawingData.Stroke] {
        let moved = drawing.transformed(using: CGAffineTransform(translationX: -origin.x, y: -origin.y))
        // A room or a margin section's ink stays within the old limit (lane tall-pages): an older build
        // re-encodes the whole record clamped there at any stroke.
        return PageWritings.asKept(PencilConversion.strokes(moved, width: PageWritings.canvasWidth(em: em),
                                                            height: DrawingFormat.oldMaxHeight, pageWidth: DrawingFormat.maxWidth))
    }

    /// Split at page boundaries BEFORE any bounded encoding. Original vertices and every
    /// crossing (interpolated pressure included) survive, including paths returning to a page.
    /// The source page's band ends at the space's `reach`; later bands are 6000 units each. When
    /// something overflows a tall page's reach, the source part's geometry is as tall as the reach
    /// (`LeafContinuation.grown`), for the save to keep. Nothing is clamped at the tallest page.
    static func paginateLeaf(_ strokes: [DrawingData.Stroke], space: LeafStrokeSpace, id: UUID) throws -> [LeafStrokePart] {
        let first = space.source, reach = space.reach, limit = LeafContinuation.limit
        guard reach.isFinite, reach >= limit, reach <= Double(DrawingFormat.maxHeight) else {
            throw StudyActions.Problem.message("This leaf page's space is not supported")
        }
        let all = strokes.flatMap(\.points)
        guard all.allSatisfy({ $0.count == 3 && $0.allSatisfy(\.isFinite) && $0[0] >= 0 && $0[1] >= 0 }) else {
            throw StudyActions.Problem.message("A leaf stroke has an invalid point")
        }
        let maximum = all.map { $0[1] }.max() ?? 0
        guard maximum <= limit * Double(DrawingFormat.maxStrokes) else {
            throw StudyActions.Problem.message("This path needs too many leaf pages")
        }
        let count = LeafContinuation.lastBand(maximum, reach: reach) + 1
        let pages = (0..<count).map { index -> LeafStrokeSpace.Page in
            let (uid, geometry) = LeafContinuation.page(source: first.uid, geometry: first.geometry, index: index, id: id)
            // The source page of an overflow: a tall one is kept as tall as its reach.
            return .init(uid: uid, geometry: index == 0 && count > 1 ? LeafContinuation.grown(geometry, reach: reach) : geometry)
        }
        // Band 0 is the source page, to its reach; band n starts at reach + (n − 1) × 6000.
        let starts = [0] + (0..<count).map { reach + Double($0) * limit }
        func band(_ y: Double) -> Int {
            // A point exactly on a boundary belongs to the preceding page unless a segment
            // continues across it; midpoint selection below decides that segment's owner.
            min(count - 1, LeafContinuation.lastBand(y, reach: reach))
        }
        var parts: [Int: [DrawingData.Stroke]] = [:]
        for stroke in strokes where !stroke.points.isEmpty {
            var run: [[Double]] = [], owner: Int?
            func finish() {
                guard let owner, !run.isEmpty else { return }
                var s = stroke
                s.points = thinned(run).map { [DrawingFormat.round1($0[0]), DrawingFormat.round1($0[1] - starts[owner]), $0[2]] }
                parts[owner, default: []].append(s); run = []
            }
            if stroke.points.count == 1 { owner = band(stroke.points[0][1]); run = stroke.points; finish(); continue }
            for (a, b) in zip(stroke.points, stroke.points.dropFirst()) {
                var cuts = [0.0, 1.0]
                if b[1] != a[1] { cuts += starts.dropFirst().dropLast().map { ($0 - a[1]) / (b[1] - a[1]) }.filter { $0 > 0 && $0 < 1 } }
                cuts.sort()
                func at(_ t: Double) -> [Double] { zip(a, b).map { $0 + ($1 - $0) * t } }
                for (lo, hi) in zip(cuts, cuts.dropFirst()) {
                    let next = band(at((lo + hi) / 2)[1])
                    if owner != next { finish(); owner = next }
                    let p = at(lo), q = at(hi)
                    if run.last != p { run.append(p) }; run.append(q)
                }
            }
            finish()
        }
        return try pages.indices.map { i in
            let geometry = pages[i].geometry
            let strokes = parts[i] ?? []
            let checked = strokes.isEmpty ? [] : try DrawingFormat.checked(DrawingData(width: geometry.width, height: DrawingFormat.maxHeight, paper: geometry.paper, strokes: strokes)).strokes
            return LeafStrokePart(page: pages[i].uid, geometry: geometry, strokes: checked)
        }
    }

    /// The op worked out against a record's bytes (nothing on the main actor, nothing of SwiftData).
    static func prepare(_ change: StrokeOp.Change, on bytes: Data, leafSpace: LeafStrokeSpace? = nil, id: UUID = UUID()) throws -> PreparedStrokes {
        if let leafSpace {
            if case let .remove(taken, seen) = change {
                // Canonical occurrence matching and JSON work stay on the preparing worker.
                // Commit carries the actual observed IDs, not a rebuilt empty canvas snapshot.
                // A leaf page's strokes stand as far down as the tallest page (a room's stay within the old limit).
                func key(_ s: DrawingData.Stroke) -> String { WritingElement.make(PageWritings.asKept([s], cap: DrawingFormat.maxHeight)[0], kind: "stroke").body }
                var available = Dictionary(grouping: leafSpace.source.elements.filter { $0.kind == "stroke" }, by: \.body)
                var before = Dictionary(grouping: PageWritings.strokes(seen), by: key).mapValues(\.count)
                var removed: [DrawingData.Stroke] = [], ids: [String] = []
                for stroke in taken {
                    let body = key(stroke)
                    guard var matches = available[body], matches.count >= before[body, default: 0], !matches.isEmpty else { continue }
                    let e = matches.removeFirst(); available[body] = matches; before[body, default: 0] -= 1
                    ids.append(e.id); if let s = e.value(DrawingData.Stroke.self) { removed.append(s) }
                }
                return PreparedStrokes(from: bytes, bytes: bytes, added: [], removed: removed, lowest: 0,
                    leafSpace: leafSpace, leafRemovedIDs: ids)
            }
            let raw: [DrawingData.Stroke]?
            switch change {
            case .add(let strokes): raw = strokes.map { var s = $0; s.points = thinned(s.points); return s }
            case let .addPencil(drawing, origin, em):
                let moved = drawing.transformed(using: CGAffineTransform(translationX: -origin.x, y: -origin.y))
                raw = PencilConversion.strokes(moved, width: PageWritings.canvasWidth(em: em), height: DrawingFormat.maxHeight,
                                               pageWidth: DrawingFormat.maxWidth, clampingToPage: false)
            default: raw = nil
            }
            if let raw {
                let parts = try paginateLeaf(raw, space: leafSpace, id: id)
                return PreparedStrokes(from: bytes, bytes: bytes, added: raw, removed: [],
                    lowest: Double(PageWritings.bounds(raw).map(\.maxY).max() ?? 0), leafSpace: leafSpace, leafParts: parts)
            }
        }
        var strokes = PageWritings.strokes(bytes)
        var added: [DrawingData.Stroke] = [], removed: [DrawingData.Stroke] = []
        switch change {
        case let .addPencil(drawing, origin, em):
            added = kept(drawing, origin: origin, em: em)
        case .add(let new):
            added = PageWritings.asKept(new.map { var s = $0; s.points = thinned(s.points); return s })
        case let .remove(taken, seen):
            let before = PageWritings.strokes(seen)
            for stroke in taken {
                let then = before.filter { $0 == stroke }.count
                let now = strokes.filter { $0 == stroke }.count
                // Taken elsewhere already (another canvas, Claude, sync): not taken twice.
                guard now >= then, let i = strokes.firstIndex(of: stroke) else { continue }
                strokes.remove(at: i)
                removed.append(stroke)
            }
        case .undoLeaf:
            break // The commit restores exact removal leases, never raw strokes.
        case let .restore(back, before):
            var checked: [DrawingData.Stroke] = []
            for stroke in back where !checked.contains(stroke) {
                checked.append(stroke)
                let taken = back.filter { $0 == stroke }.count
                let missing = before.filter { $0 == stroke }.count - strokes.filter { $0 == stroke }.count
                added += Array(repeating: stroke, count: max(0, min(taken, missing)))
            }
        }
        strokes += added
        // A leaf's bytes (an op that falls through to here) keep the leaf's cap; a room's the old limit.
        let out = try PageWritings.encoded(strokes, cap: leafSpace == nil ? DrawingFormat.oldMaxHeight : DrawingFormat.maxHeight)
        let lowest = Double(PageWritings.bounds(strokes).map(\.maxY).max() ?? 0)
        return PreparedStrokes(from: bytes, bytes: out, added: added, removed: removed, lowest: lowest)
    }
}

/// The page's ops, kept one at a time in order (StrokeOps). Main actor: it reads and writes the study
/// through StudyActions; the working out runs on a detached worker.
@MainActor
final class StrokeOpQueue {
    enum State: String, Sendable {
        /// Waiting (the debug builds' commit hold, `WOL_WRITING_SAVE_DELAY`, can keep it here).
        case queued
        case preparing
        /// Kept and saved.
        case committed
        /// The study's save failed: the change was rolled back, and it's worked out and kept again
        /// from the record as it is then (at the next stroke, the app coming back, or a drain). Never
        /// left in the record unsaved: a later op or Undo on that record can't fight it (Codex's
        /// review of the N1 follow-up).
        case saveFailed
        /// Couldn't be kept (its record went, or its strokes were refused): shown, not retried.
        case failed
    }

    struct Entry {
        var op: StrokeOp
        var state: State
        var attempts = 0
        var queuedAt = Date()
        /// The strokes it added, kept form, once kept (the eraser can take them off again).
        var added: [DrawingData.Stroke] { applied?.added ?? [] }
        /// What it put into its record, once saved.
        var applied: PreparedStrokes?
        var problem: String?
    }

    private(set) var entries: [Entry] = []
    private var busy = false
    let actions: StudyActions
    private let ownerActions: StudyActions
    /// After a commit (the record's uid): the page's writing changed.
    var onCommit: (String) -> Void = { _ in }
    /// An op was queued (its place among the ink bar's Undo steps is taken now).
    var onQueued: (StrokeOp) -> Void = { _ in }
    /// An op was kept and saved, once (what its Undo step takes back).
    var onKept: (StrokeOp, PreparedStrokes) -> Void = { _, _ in }
    /// A problem to show.
    var onProblem: (String) -> Void = { _ in }
    /// The debug builds' commit hold: ops wait this long unless drained (`WOL_WRITING_SAVE_DELAY`).
    var hold: TimeInterval = 0
    /// Tests: how long the worker waits before working an op out (so the record can change meanwhile).
    var workerPause: TimeInterval = 0

    init(actions: StudyActions) {
        ownerActions = actions
        self.actions = actions.maintenance
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["WOL_WRITING_SAVE_DELAY"], let d = Double(s) { hold = d }
        #endif
    }

    /// Ops not yet kept (queued, being worked out, or waiting again after a failed save), for a record or all.
    func pending(_ uid: String? = nil) -> [StrokeOp] {
        entries.filter { [.queued, .preparing, .saveFailed].contains($0.state) && (uid == nil || $0.op.target.uid == uid) }.map(\.op)
    }

    func state(of id: UUID) -> State? { entries.first { $0.op.id == id }?.state }

    func add(_ op: StrokeOp) {
        do { try ownerActions.requireHistoryNow() }
        catch {
            // Refused before acceptance: no pending work or Undo slot exists to drain later.
            onProblem(error.localizedDescription)
            return
        }
        // A save that failed earlier is tried again first, at the next stroke (never in a loop).
        retryFailed()
        entries.append(Entry(op: op, state: .queued))
        ReaderWork.count("opsQueued")
        // A stroke in a margin, a room or a leaf on the page: named, so the stalls after it are
        // laid against it in the timing log (lane margin-writing; a stroke on the words has none
        // to name, it moves only the ink).
        TimingLog.action("page.stroke")
        onQueued(op)
        pumpSoon()
    }

    /// Ops whose save failed go back in line, worked out afresh.
    private func retryFailed() {
        for i in entries.indices where entries[i].state == .saveFailed {
            entries[i].state = .queued
            entries[i].attempts = 0
        }
    }

    /// Everything waiting is kept now, on the main actor (a page turn, a note switch, the scene
    /// leaving the foreground, a record about to be removed).
    func drain() {
        keepAll()
        trim()
    }

    private func keepAll() {
        retryFailed()
        for i in entries.indices where (entries[i].state == .queued || entries[i].state == .preparing) && !waitsBehind(i) {
            entries[i].attempts = 3  // worked out here, not on a worker
            run(i)
        }
    }

    /// An earlier op on the same record whose save failed: this one waits behind it, so a record's
    /// ops are always kept in the order they were made (Codex's second review of the N1 follow-up:
    /// an erasing kept before the stroke it erased, which was then kept after it).
    private func waitsBehind(_ i: Int) -> Bool {
        let uid = entries[i].op.target.uid
        return entries[..<i].contains { $0.op.target.uid == uid && $0.state == .saveFailed }
    }


    /// Writing erased before it was kept (its picture still on the page): kept now, then taken off
    /// again as the eraser's removal from what its record holds then (an earlier version kept for the
    /// go, as any erasing keeps). Codex's review of the N1 branch: the eraser saw only kept strokes,
    /// so a stroke still waiting (the debug commit hold, or a save that failed) stayed after it was
    /// erased.
    func erase(_ ids: Set<UUID>, go: UUID?, pass: UUID? = nil) {
        guard !ids.isEmpty else { return }
        // Kept, and not trimmed until what they added is read (Codex's second review of the N1
        // branch: past 40 kept ops the trim dropped the erased one first, and it stayed).
        keepAll()
        defer { trim() }
        var leafErases: [StrokeOp] = []
        var taken: [String: (strokes: [DrawingData.Stroke], lineEms: Double, ops: [UUID], target: StrokeOp.Target)] = [:]
        for e in entries where ids.contains(e.op.id) && [.committed, .queued, .preparing, .saveFailed].contains(e.state) {
            // Kept: what it added. Not kept (its save failed again): what it will add, taken off after
            // it, as a record's ops go in order (Codex's second review of the N1 follow-up: it was
            // kept later, erased or not).
            if case .leaf = e.op.target {
                // The path may occupy several named pages. Erase its element identities,
                // including parts whose failed save must finish before this removal can run.
                var lease = e.applied?.leafUndo ?? LeafStrokeUndo(added: [], removals: [])
                lease.removals = []
                leafErases.append(StrokeOp(target: e.op.target, change: .undoLeaf(lease), go: go,
                    lineEms: e.op.lineEms, pass: pass, erases: [e.op.id]))
                continue
            }
            let strokes = e.state == .committed ? e.added : ((try? StrokeOps.prepare(e.op.change, on: Data()).added) ?? [])
            guard !strokes.isEmpty else { continue }
            taken[e.op.target.uid, default: ([], e.op.lineEms, [], e.op.target)].strokes += strokes
            taken[e.op.target.uid]?.ops.append(e.op.id)
        }
        for op in leafErases { add(op) }
        for (_, t) in taken.sorted(by: { $0.key < $1.key }) {
            add(StrokeOp(target: t.target, change: .remove(t.strokes, seen: currentBytes(t.target)), go: go,
                         lineEms: t.lineEms, pass: pass, erases: t.ops))
        }
    }

    private func pumpSoon() {
        DispatchQueue.main.async { [weak self] in self?.pump() }
    }

    /// An Undo step's ops not kept (a save that keeps failing, or refused): let go, never kept, and
    /// their records told, so their pictures leave the page and what they hid shows again. True when
    /// there were any.
    @discardableResult
    func cancel(step: UUID) -> Bool {
        let gone = entries.filter { ($0.op.pass ?? $0.op.id) == step && !$0.op.undoing && $0.state != .committed }
        guard !gone.isEmpty else { return false }
        let ids = Set(gone.map(\.op.id))
        entries.removeAll { ids.contains($0.op.id) }
        for uid in Set(gone.map(\.op.target.uid)).sorted() { onCommit(uid) }
        return true
    }

    /// Saves that failed are tried again (the app active again, the next stroke).
    func retryUnsaved() {
        guard entries.contains(where: { $0.state == .saveFailed }) else { return }
        retryFailed()
        pumpSoon()
    }

    private func pump() {
        guard !busy, let i = entries.indices.first(where: { entries[$0].state == .queued && !waitsBehind($0) }) else { return trim() }
        if hold > 0, entries[i].state == .queued {
            let wait = hold - Date().timeIntervalSince(entries[i].queuedAt)
            if wait > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.pump() }
                return
            }
        }
        let op = entries[i].op
        let bytes = currentBytes(op.target), space = leafStrokeSpace(op.target)
        guard entries[i].attempts < 2 else {
            run(i)
            return pumpSoon()
        }
        busy = true
        entries[i].state = .preparing
        let id = op.id, pause = workerPause
        Task.detached(priority: .userInitiated) {
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            let prepared = Result { try StrokeOps.prepare(op.change, on: bytes, leafSpace: space, id: op.id) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.busy = false
                if let j = self.entries.firstIndex(where: { $0.op.id == id }), self.entries[j].state == .preparing {
                    self.commit(j, prepared)
                }
                self.pumpSoon()
            }
        }
    }

    /// Worked out and kept here and now (a drain, or a third try).
    private func run(_ i: Int) {
        let op = entries[i].op
        commit(i, Result { try StrokeOps.prepare(op.change, on: currentBytes(op.target), leafSpace: leafStrokeSpace(op.target), id: op.id) })
    }

    private func leafStrokeSpace(_ target: StrokeOp.Target) -> LeafStrokeSpace? {
        guard case let .leaf(uid, page) = target, let leaf = actions.leaf(uid) else { return nil }
        let pages = actions.leafPages(leaf)
        let source = pages.first { $0.0 == page }?.1 ?? DrawingData(height: 100, paper: "plain", strokes: [])
        let geometries = actions.leafPageGeometries(leaf)
        let geometry = WritingLeaves.Geometry(source, continuationOf: geometries[page]?.continuationOf)
        return LeafStrokeSpace(source: .init(uid: page, geometry: geometry, elements: actions.leafElements(leaf, page: page)),
                               reach: LeafContinuation.reach(height: source.height, continues: geometries.values.contains { $0.continuationOf == page }))
    }

    private func currentBytes(_ target: StrokeOp.Target) -> Data {
        // What the place shows (its pieces; lane N2), which an op is worked out against.
        if case let .leaf(uid, page) = target, let leaf = actions.leaf(uid) {
            return (try? PageWritings.encoded(actions.leafElements(leaf, page: page).compactMap { $0.kind == "stroke" ? $0.value(DrawingData.Stroke.self) : nil },
                                              cap: DrawingFormat.maxHeight)) ?? Data()
        }
        return actions.pageWriting(target.uid).map { actions.drawnDrawing($0) } ?? Data()
    }

    /// Takes a worked-out op if the record still holds what it was worked out from; else it's worked
    /// out again from what the record holds now (twice on a worker, then here).
    private func commit(_ i: Int, _ result: Result<PreparedStrokes, Error>) {
        let began = TimingWork.started()  // the keep and what the page does at once after it (`onCommit`)
        defer { TimingWork.add(.strokeKeep, since: began) }
        let op = entries[i].op
        var prepared: PreparedStrokes
        do { prepared = try result.get() } catch {
            fail(i, error.localizedDescription)
            return
        }
        let record = actions.pageWriting(op.target.uid)
        guard currentBytes(op.target) == prepared.from, prepared.leafSpace == nil || prepared.leafSpace == leafStrokeSpace(op.target) else {
            entries[i].attempts += 1
            entries[i].state = .queued
            ReaderWork.count("opsReworked")
            if entries[i].attempts >= 3 { run(i) }
            return
        }
        do {
            // Anything else waiting unsaved in the study is saved first (it would be saved with this
            // op anyway), so a failed save rolls back this op alone (Codex's second review of the N1
            // follow-up: the rollback threw away an ink mark whose own save had failed).
            try actions.saveWaiting()
            if case let .leaf(uid, page) = op.target {
                guard let leaf = actions.leaf(uid), leaf.removedAt == nil else { throw StudyActions.Problem.message("Restore this leaf before writing on it") }
                if case .undoLeaf(var lease) = op.change {
                    if !op.erases.isEmpty, lease.added.isEmpty {
                        let leases = entries.filter { op.erases.contains($0.op.id) }.compactMap { $0.applied?.leafUndo }
                        lease.added = leases.flatMap(\.added); lease.pages = leases.flatMap(\.pages)
                    }
                    prepared.leafUndo = try actions.undoLeafWriting(leaf, page: page, undo: lease)
                    entries[i].applied = prepared; entries[i].state = .committed
                    onKept(op, prepared); onCommit(op.target.uid); return
                }
                if let removed = prepared.leafRemovedIDs {
                    prepared.leafUndo = try actions.removeLeafStrokes(leaf, page: page, ids: removed)
                    entries[i].applied = prepared; entries[i].state = .committed
                    onKept(op, prepared); onCommit(op.target.uid); return
                }
                if let parts = prepared.leafParts {
                    var added: [String] = [], removals = Set<String>()
                    do {
                        for part in parts {
                            let baseline = actions.leafElements(leaf, page: part.page)
                            let original = actions.leafPages(leaf).first { $0.0 == part.page }?.1 ?? part.geometry.drawing
                            var drawing = WritingLeaves.drawing(baseline, original: original)
                            drawing.strokes += part.strokes
                            // The source page of an overflow past a tall page's reach is kept as tall as that
                            // reach (`paginateLeaf`), so its continuation joins where the split was. For every
                            // other part this is the page's own height or less.
                            drawing.height = max(drawing.height, part.geometry.height)
                            drawing = WritingLeaves.drawing(WritingLeaves.elements(drawing), original: drawing)
                            let history = LeafWritingHistory(); history.adoptBaseline(baseline)
                            let kept = try actions.writeLeaf(leaf, page: part.page, baseline: baseline, drawing: drawing, history: history, saving: false, continuationOf: part.geometry.continuationOf)
                            let before = Set(baseline.map(\.id)); added += kept.map(\.id).filter { !before.contains($0) }
                            removals.formUnion(history.pendingRemovals)
                        }
                        #if DEBUG
                        if StudyActions.failSaves { throw StudyActions.SaveFailed(reason: "The test's save failed") }
                        #endif
                        do { try actions.context.save() } catch { throw StudyActions.SaveFailed(reason: error.localizedDescription) }
                    } catch { actions.context.rollback(); throw error }
                    prepared.leafUndo = LeafStrokeUndo(added: added, removals: removals, pages: parts.map(\.page))
                    entries[i].applied = prepared; entries[i].state = .committed
                    onKept(op, prepared); onCommit(op.target.uid); return
                }
                let baseline = actions.leafElements(leaf, page: page)
                let original = actions.leafPages(leaf).first { $0.0 == page }?.1
                var drawing = WritingLeaves.drawing(baseline, original: original)
                drawing.strokes = PageWritings.strokes(prepared.bytes)
                drawing = WritingLeaves.drawing(WritingLeaves.elements(drawing), original: drawing)
                let history = LeafWritingHistory(); history.adoptBaseline(baseline)
                let kept = try actions.writeLeaf(leaf, page: page, baseline: baseline, drawing: drawing, history: history)
                let beforeIDs = Set(baseline.map(\.id))
                prepared.leafUndo = LeafStrokeUndo(added: kept.map(\.id).filter { !beforeIDs.contains($0) }, removals: history.pendingRemovals)
                entries[i].applied = prepared; entries[i].state = .committed
                onKept(op, prepared); onCommit(op.target.uid); return
            }
            let writing: PageWriting
            if let record {
                writing = record
            } else if case let .newSection(uid, book, chapter, verse, noteUID, at, side) = op.target {
                writing = try actions.addSection(book: book, chapter: chapter, start: verse, end: verse, height: 0, noteUID: noteUID, uid: uid,
                                                 saving: false, at: at, side: side)
            } else if case let .newRoom(uid, book, chapter, verse, noteUID, at) = op.target {
                writing = PageWriting(uid: uid, book: book, chapter: chapter, start: verse, end: verse, place: .room, height: 0, noteUID: noteUID)
                writing.anchor = at; writing.keep = false; actions.context.insert(writing)
            } else {
                fail(i, "That writing is no longer on the page")
                return
            }
            // Kept as pieces (lane N2): what it took off is a removal, each restorable on its own, so
            // no earlier copy is kept per eraser go (and none is refused as too big to keep).
            try LeafMigrationCache.keepingPageStroke { try actions.apply(prepared, to: writing, lineEms: op.lineEms) }
            entries[i].applied = prepared
            entries[i].state = .committed
            ReaderWork.count("opsCommitted")
            onKept(op, prepared)
            onCommit(writing.uid)
        } catch let error as StudyActions.SaveFailed {
            // Rolled back (StudyActions.apply), and kept again later from the record as it is then.
            entries[i].state = .saveFailed
            entries[i].attempts = 0
            entries[i].problem = error.reason
            ReaderWork.count("opsUnsaved")
            onProblem(error.reason)
        } catch {
            fail(i, error.localizedDescription)
        }
    }

    private func fail(_ i: Int, _ problem: String) {
        entries[i].state = .failed
        entries[i].problem = problem
        ReaderWork.count("opsFailed")
        onProblem(problem)
        // The page shows again what a refused erasing hid.
        onCommit(entries[i].op.target.uid)
    }

    /// Kept ops are let go (the last few stay, for the UI tests' dump).
    private func trim() {
        let done = entries.indices.filter { entries[$0].state == .committed }
        if done.count > 40 { entries.removeFirst(min(done.count - 40, entries.prefix { $0.state == .committed }.count)) }
    }
}

extension StudyActions {
    /// The study's save failed after a change was put into a record (rolled back since).
    struct SaveFailed: Error {
        var reason: String
    }

    /// Saves anything waiting unsaved in the study (another change whose own save failed), so what
    /// comes next can be rolled back alone. Nothing is rolled back when this fails.
    func saveWaiting() throws {
        try requireHistoryNow()

        guard context.hasChanges else { return }
        do { try context.save() } catch { throw SaveFailed(reason: error.localizedDescription) }
    }

    /// Commit the worker's observed element IDs as one removal and keep its exact Undo lease.
    func removeLeafStrokes(_ leaf: WritingLeaf, page: String, ids: [String]) throws -> LeafStrokeUndo {
        guard leaf.removedAt == nil, leaf.noteUID.flatMap(note)?.deletedAt == nil else { throw Problem.message("Restore this leaf before erasing it") }
        let removal = WritingChange(placeUID: leaf.uid, action: "remove", elementIDs: ids, device: device)
        if !ids.isEmpty { context.insert(removal) }
        do {
            #if DEBUG
            if Self.failSaves { throw SaveFailed(reason: "The test's save failed") }
            #endif
            try context.save()
        } catch { context.rollback(); throw SaveFailed(reason: error.localizedDescription) }
        return LeafStrokeUndo(added: [], removals: ids.isEmpty ? [] : [removal.uid], pages: [page])
    }

    /// A worked-out op put into its place (StrokeOpQueue): as pieces (lane N2), what it gained a piece
    /// and what it lost a removal each, restorable, the blob never rewritten and no earlier copy made;
    /// its height grown to hold the ink (never shrunk), back on the page if it had been removed and
    /// something was added, logged and saved. A failed save rolls the study back, this op with it, and
    /// throws SaveFailed: nothing is left unsaved in a record for a later op or Undo to fight (Codex's
    /// review of the N1 follow-up).
    func apply(_ prepared: PreparedStrokes, to writing: PageWriting, lineEms: Double) throws {
        try requireHistoryNow()

        keepHistoryField(writing.uid, historyField(writing), baseline: true)
        try setShownStrokes(writing, to: PageWritings.strokes(prepared.bytes))
        if !prepared.added.isEmpty {
            if writing.kind == .margin { writing.height = max(writing.height, prepared.lowest + lineEms) }
            writing.removedAt = nil
        }
        writing.updatedAt = .now
        keepHistoryField(writing.uid, historyField(writing))
        log(prepared.removed.isEmpty ? "page-writing-written" : "page-writing-erased", writing.uid,
            "\(writing.reference) · +\(prepared.added.count) −\(prepared.removed.count)")
        announceWritingSave(place: writing.uid)
        do {
            #if DEBUG
            if Self.failSaves { throw SaveFailed(reason: "The test's save failed") }
            #endif
            try context.save()
        } catch {
            context.rollback()
            if let failed = error as? SaveFailed { throw failed }
            throw SaveFailed(reason: error.localizedDescription)
        }
    }

    #if DEBUG
    /// Tests: the study's save fails after an op is put into its record.
    nonisolated(unsafe) static var failSaves = false
    #endif
}
