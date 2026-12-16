import CryptoKit
import Foundation
import SwiftData

// Moving existing writing into pieces (lane N2, docs/lanes/n2-writing-pieces.md › "How existing
// writing moves over"). Only adds: no legacy row is changed or deleted, and N2 builds stop writing
// `ScriptureInk.strokes` and `PageWriting.drawing` (the records stay as the place: an ink group's id,
// anchor and kind; a section's or room's title, fold, height, order). Every migrated row is a function
// of what every device can see (content-addressed uids, device ""), so two devices moving the same
// state make one row, and different states make rows both kept.

/// A legacy record as the move sees it: its place, its current blob's elements, and (page writing)
/// its earlier versions, oldest first.
struct LegacyWriting: Sendable {
    var uid: String
    var placeKind: String
    var space: String
    var anchor: Anchor
    var noteUID: String?
    var createdAt: Date
    var updatedAt: Date
    /// nil: the blob couldn't be read (its file isn't here): never read as empty.
    var current: [WritingElement]?
    /// The blob is no bytes at all: what an older build writes when it erases the last stroke. A
    /// place-only row (an archive's import, an N2 build's new ink group) holds an empty drawing or "[]".
    var cleared = false
    var earlier: [(stamp: String, at: Date, elements: [WritingElement])] = []
}

enum WritingMigration {
    /// "L-" + the first 24 hex of SHA-256 of (record uid, the element's occurrence among
    /// byte-identical elements, its canonical JSON): the same blob gives the same ids on every device.
    static func legacyElements(_ items: [(kind: String, json: String)], record: String) -> [WritingElement] {
        var seen: [String: Int] = [:]
        return items.map { item in
            let k = seen[item.json, default: 0]
            seen[item.json] = k + 1
            let hash = SHA256.hash(data: Data([record, String(k), item.json].joined(separator: "\u{1}").utf8))
            let id = "L-" + hash.map { String(format: "%02x", $0) }.joined().prefix(24)
            return WritingElement(id: id, kind: item.kind, body: WritingElement.normal(item.json))
        }
    }

    static func canonical<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// A ScriptureInk blob's strokes as elements (nil: unreadable; an empty blob is no strokes).
    static func inkElements(_ data: Data, record: String) -> [WritingElement]? {
        if data.isEmpty { return [] }
        guard let strokes = try? JSONDecoder().decode([InkStroke].self, from: data) else { return nil }
        return legacyElements(strokes.map { ("stroke", canonical($0)) }, record: record)
    }

    /// A PageWriting blob's strokes, words, shapes and tape as elements (nil: unreadable).
    static func pageElements(_ data: Data, record: String) -> [WritingElement]? {
        if data.isEmpty { return [] }
        guard let d = try? DrawingFormat.decode(data) else { return nil }
        let items: [(kind: String, json: String)] = d.strokes.map { ("stroke", canonical($0)) } + d.texts.map { ("text", canonical($0)) }
            + d.shapes.map { ("shape", canonical($0)) } + d.tapes.map { ("tape", canonical($0)) }
        return legacyElements(items, record: record)
    }

    /// The rows that bring the pieces level with a legacy record, as plain values, never touching
    /// rows not sourced from it: the first move (with page writing's earlier versions replayed oldest
    /// first) when nothing is sourced from it yet, else the difference an older build made since.
    /// Removals are one per element, so each comes back on its own.
    struct Plan: Equatable {
        struct NewPiece: Equatable { var uid: String; var elements: [WritingElement]; var at: Date }
        struct NewChange: Equatable { var uid: String; var remove: Bool; var elementIDs: [String]; var undoes: String?; var at: Date }
        var pieces: [NewPiece] = []
        var changes: [NewChange] = []
        var isEmpty: Bool { pieces.isEmpty && changes.isEmpty }
    }

    /// `alsoShown`: what the place's other pieces (written on N2 builds) show. A byte-identical
    /// element in the legacy blob or an earlier version is that one, never moved over a second time.
    static func plan(_ record: LegacyWriting, sourcedPieces: [WritingRule.Piece], sourcedChanges: [WritingRule.Change],
                     alsoShown: [WritingElement] = []) -> Plan {
        guard var current = record.current else { return Plan() }  // unreadable is not empty
        func minusOthers(_ list: [WritingElement]) -> [WritingElement] { minus(list, alsoShown) }
        current = minusOthers(current)
        // Once moved, a blob with nothing in it is a place-only row (an archive's import), whose
        // contents say nothing; no bytes at all is an older build's erase-all, adopted as a removal
        // each (`cleared`). Late earlier versions are still taken in either way (Codex's review).
        let placeOnly = current.isEmpty && !sourcedPieces.isEmpty && !record.cleared
        var plan = Plan()
        var added = Set(sourcedPieces.flatMap { $0.elements.map(\.id) })
        let undone = Set(sourcedChanges.filter { !$0.remove }.compactMap(\.undoes))
        var standing: [String: [String]] = [:]  // element → its standing sourced removals
        for c in sourcedChanges where c.remove && !undone.contains(c.uid) {
            for id in c.elementIDs { standing[id, default: []].append(c.uid) }
        }
        var shown = Set(WritingRule.shown(pieces: sourcedPieces, changes: sourcedChanges).map(\.id))
        func step(to elements: [WritingElement], stamp: String, at: Date) {
            let ids = Set(elements.map(\.id))
            for id in shown.subtracting(ids).sorted() {
                let uid = WritingRule.contentUID(["remove", record.uid, stamp, id])
                plan.changes.append(.init(uid: uid, remove: true, elementIDs: [id], undoes: nil, at: at))
                standing[id, default: []].append(uid)
            }
            var fresh: [WritingElement] = []
            for e in elements where !shown.contains(e.id) {
                if let removals = standing[e.id], !removals.isEmpty {
                    for r in removals {
                        plan.changes.append(.init(uid: WritingRule.contentUID(["restore", record.uid, stamp, r]), remove: false, elementIDs: [],
                                                  undoes: r, at: at))
                    }
                    standing[e.id] = nil
                } else if !added.contains(e.id) {
                    fresh.append(e)
                }
            }
            if !fresh.isEmpty {
                let uid = WritingRule.contentUID(["piece", record.placeKind, record.uid, stamp] + fresh.map(\.id).sorted())
                plan.pieces.append(.init(uid: uid, elements: fresh, at: at))
                added.formUnion(fresh.map(\.id))
            }
            shown = ids
        }
        if sourcedPieces.isEmpty {
            for version in record.earlier { step(to: minusOthers(version.elements), stamp: "earlier|" + version.stamp, at: version.at) }
        } else {
            // Earlier versions an older build kept after the move: what they hold that was never here
            // (written and erased there before it synced) comes in as written then removed, so Bring
            // Back reaches it. Content-addressed, so running again adds nothing.
            for version in record.earlier {
                let fresh = minusOthers(version.elements).filter { !added.contains($0.id) }
                guard !fresh.isEmpty else { continue }
                let stamp = "late|" + version.stamp
                let uid = WritingRule.contentUID(["piece", record.placeKind, record.uid, stamp] + fresh.map(\.id).sorted())
                plan.pieces.append(.init(uid: uid, elements: fresh, at: version.at))
                added.formUnion(fresh.map(\.id))
                for e in fresh {
                    let removal = WritingRule.contentUID(["remove", record.uid, stamp, e.id])
                    plan.changes.append(.init(uid: removal, remove: true, elementIDs: [e.id], undoes: nil, at: version.at))
                    standing[e.id, default: []].append(removal)
                }
            }
        }
        guard !placeOnly else { return plan }
        let stamp = "current|" + String(Int((record.updatedAt.timeIntervalSince1970 * 1000).rounded()))
        step(to: current, stamp: stamp, at: record.updatedAt)
        return plan
    }

    /// `list` without the occurrences `shown` has (matched by body, counted).
    static func minus(_ list: [WritingElement], _ shown: [WritingElement]) -> [WritingElement] {
        guard !shown.isEmpty else { return list }
        var left: [String: Int] = [:]
        for e in shown { left[e.body, default: 0] += 1 }
        return list.filter { e in
            guard let n = left[e.body], n > 0 else { return true }
            left[e.body] = n - 1
            return false
        }
    }

    /// A record is moved when every element of its current blob (less what its other pieces show) is
    /// in pieces sourced from it.
    static func moved(_ current: [WritingElement]?, sourcedPieces: [WritingRule.Piece], alsoShown: [WritingElement] = []) -> Bool {
        guard let current = current.map({ minus($0, alsoShown) }) else { return false }
        let added = Set(sourcedPieces.flatMap { $0.elements.map(\.id) })
        return current.allSatisfy { added.contains($0.id) }
    }
}

/// A legacy blob's elements, read once per record and change (every draw works out the move's plan,
/// and decoding a long blob each time cost a noticeable pause). Keyed by the record, its `updatedAt`
/// and the blob's own hash (hashing is far quicker than reading the JSON).
@MainActor
enum LegacyElements {
    private static var cache: [String: [WritingElement]] = [:]

    static func read(_ uid: String, _ at: Date, _ blob: Data, _ decode: () -> [WritingElement]?) -> [WritingElement]? {
        let key = "\(uid)|\(at.timeIntervalSince1970)|" + SHA256.hash(data: blob).prefix(12).map { String(format: "%02x", $0) }.joined()
        if let known = cache[key] { return known }
        guard let found = decode() else { return nil }
        if cache.count > 4000 { cache.removeAll() }
        cache[key] = found
        return found
    }
}

extension StudyActions {
    func legacy(_ ink: ScriptureInk) -> LegacyWriting {
        LegacyWriting(uid: ink.uid, placeKind: "words", space: "word-em", anchor: ink.anchor, noteUID: ink.noteUID, createdAt: ink.createdAt,
                      updatedAt: ink.updatedAt,
                      current: LegacyElements.read(ink.uid, ink.updatedAt, ink.strokes) { WritingMigration.inkElements(ink.strokes, record: ink.uid) },
                      cleared: ink.strokes.isEmpty)
    }

    /// `earlier`: false leaves the earlier versions out (what shows doesn't depend on them).
    func legacy(_ writing: PageWriting, earlier withEarlier: Bool = true) -> LegacyWriting {
        let earlier = !withEarlier ? [] : earlierWriting(of: writing.uid).sorted { ($0.event.at, $0.event.uid) < ($1.event.at, $1.event.uid) }.compactMap { e in
            WritingMigration.pageElements(e.drawing, record: writing.uid).map { (stamp: e.event.uid, at: e.event.at, elements: $0) }
        }
        let at = writing.anchor
        var anchor = Anchor(resource: writing.resource, book: writing.book, chapter: writing.chapter, start: writing.start, end: writing.end,
                            sourceHash: at?.sourceHash ?? "", quote: at?.quote ?? "", startOffset: 0, endOffset: 0)
        anchor.contextBefore = at?.contextBefore ?? ""
        anchor.contextAfter = at?.contextAfter ?? ""
        // A blob whose file is missing reads as unreadable (reading it would trap), never as empty.
        let lost = DrawingFiles.missingPageWriting(in: context).contains(writing.uid)
        return LegacyWriting(uid: writing.uid, placeKind: writing.kind == .room ? "room" : "margin", space: "page-ref18", anchor: anchor,
                             noteUID: writing.noteUID, createdAt: writing.createdAt, updatedAt: writing.updatedAt,
                             current: lost ? nil : LegacyElements.read(writing.uid, writing.updatedAt, writing.drawing) {
                                 WritingMigration.pageElements(writing.drawing, record: writing.uid)
                             },
                             cleared: !lost && writing.drawing.isEmpty, earlier: earlier)
    }

    /// The writing rows of every place, read once for a pass over many places (the archive's
    /// snapshot, lane speed-audit): a place's `pending`, `isMoved`, `shownElements` and `drawnDrawing`
    /// then cost no fetch each. Each was two or three fetches over every WritingChange row (about
    /// 11,000 in his study), and the snapshot made about 400 of them: 1.4–2 s of the Mac's main
    /// thread a second after every change.
    struct WritingRows {
        /// Readable pieces by place (one whose file is missing left out, as `writingPieces(place:)`).
        var pieces: [String: [WritingPiece]]
        var changes: [String: [WritingChange]]
        /// Every place with a piece row, missing files included, as `hasPieces` counts them.
        var placesWithPieces: Set<String>
        /// Every piece row, missing files included (the archive exports them all).
        var every: [WritingPiece]
    }

    /// `withoutJournal` (lane journal): the launch's move of older writing, which is never a journal day's,
    /// reads the study without the journal's pieces, so it costs what it did however many days there are.
    /// The archive reads every piece.
    func writingRows(withoutJournal: Bool = false) -> WritingRows {
        let lost = DrawingFiles.missingPieces(in: context)
        let every = withoutJournal ? studyWritingPieces() : fetch(WritingPiece.self)
        return Self.writingRows(every: every, changes: fetch(WritingChange.self), lost: lost)
    }

    /// The rows from their reads (`writingRows()`'s, and the archive's paced read's, lane speed-audit-7).
    static func writingRows(every: [WritingPiece], changes: [WritingChange], lost: Set<String>) -> WritingRows {
        WritingRows(pieces: Dictionary(grouping: every.filter { !lost.contains($0.uid) }, by: \.placeUID),
                    changes: Dictionary(grouping: changes, by: \.placeUID),
                    placesWithPieces: Set(every.map(\.placeUID)), every: every)
    }

    private func pieceRows(of place: String, _ rows: WritingRows?) -> [WritingPiece] {
        rows.map { $0.pieces[place] ?? [] } ?? writingPieces(place: place)
    }
    private func changeRows(of place: String, _ rows: WritingRows?) -> [WritingChange] {
        rows.map { $0.changes[place] ?? [] } ?? writingChanges(place: place)
    }

    /// The rows the move would add for a record that aren't here yet (none once it's level).
    func pending(_ record: LegacyWriting, rows: WritingRows? = nil) -> WritingMigration.Plan {
        let pieces = pieceRows(of: record.uid, rows), changes = changeRows(of: record.uid, rows)
        let others = pieces.filter { $0.sourceRecordUID != record.uid }.filter(WritingRule.drawable).map(WritingRule.piece)
        var plan = WritingMigration.plan(record, sourcedPieces: pieces.filter { $0.sourceRecordUID == record.uid }.map(WritingRule.piece),
                                         sourcedChanges: changes.filter { $0.sourceRecordUID == record.uid }.map(WritingRule.change),
                                         alsoShown: WritingRule.shown(pieces: others, changes: changes.map(WritingRule.change)))
        let havePieces = Set(pieces.map(\.uid)), haveChanges = Set(changes.map(\.uid))
        plan.pieces.removeAll { havePieces.contains($0.uid) }
        plan.changes.removeAll { haveChanges.contains($0.uid) }
        return plan
    }

    /// Brings a legacy record's pieces level with it (the first move, or an older build's changes
    /// since), inserting content-addressed rows not already here. Saves only when `save`.
    /// Returns how many rows it added.
    @discardableResult
    func syncLegacy(_ record: LegacyWriting, save: Bool = true, rows: WritingRows? = nil) throws -> Int {
        if historyMutation != nil { return try maintenance.syncLegacy(record, save: save) }
        // With rows read once for every place (the launch's pass over every record, lane speed-audit)
        // a record with nothing to add costs no fetch; one with something is read again on its own,
        // so nothing a stroke kept meanwhile is inserted twice.
        if let rows, pending(record, rows: rows).isEmpty { return 0 }
        let plan = pending(record)
        var made = 0
        for p in plan.pieces {
            context.insert(WritingPiece(uid: p.uid, placeKind: record.placeKind, placeUID: record.uid, anchor: record.anchor, space: record.space,
                                        elements: p.elements, noteUID: record.noteUID, sourceRecordUID: record.uid, createdAt: p.at, device: ""))
            made += 1
        }
        for c in plan.changes {
            context.insert(WritingChange(uid: c.uid, placeUID: record.uid, action: c.remove ? "remove" : "restore", elementIDs: c.elementIDs,
                                         undoes: c.undoes, sourceRecordUID: record.uid, createdAt: c.at, device: ""))
            made += 1
        }
        if made > 0, save { try context.save() }
        return made
    }

    /// What a place shows, worked out from the rows: a moved record from its pieces alone; an unmoved
    /// one from its legacy blob plus the pieces not sourced from it (never both copies of a stroke).
    func shownElements(_ record: LegacyWriting, rows: WritingRows? = nil) -> [WritingElement] {
        // The rows the move would add, worked out here and not saved, so a record not yet brought
        // level shows what it will once it is: every standing removal applies (the data-safety review:
        // drawn as its blob plus its pieces, a stroke erased here came back when an older build wrote).
        let plan = pending(record, rows: rows)
        let all = pieceRows(of: record.uid, rows).filter(WritingRule.drawable).map(WritingRule.piece)
            + plan.pieces.map { WritingRule.Piece(uid: $0.uid, elements: $0.elements, replaces: [:], createdAt: $0.at) }
        let allChanges = changeRows(of: record.uid, rows).map(WritingRule.change)
            + plan.changes.map { WritingRule.Change(uid: $0.uid, remove: $0.remove, elementIDs: $0.elementIDs, undoes: $0.undoes) }
        return WritingRule.shown(pieces: all, changes: allChanges)
    }

    /// Whether a record is moved into pieces (WritingMigration.moved, with what its other pieces show).
    func isMoved(_ record: LegacyWriting, rows: WritingRows? = nil) -> Bool {
        let pieces = pieceRows(of: record.uid, rows).filter(WritingRule.drawable)
        let others = WritingRule.shown(pieces: pieces.filter { $0.sourceRecordUID != record.uid }.map(WritingRule.piece),
                                       changes: changeRows(of: record.uid, rows).map(WritingRule.change))
        return WritingMigration.moved(record.current, sourcedPieces: pieces.filter { $0.sourceRecordUID == record.uid }.map(WritingRule.piece),
                                      alsoShown: others)
    }

    /// Ink on the words as drawn: its strokes from the pieces (and its legacy blob until it moves).
    func drawnStrokes(_ ink: ScriptureInk, rows: WritingRows? = nil) -> [InkStroke] {
        // No pieces yet (a record from before N2, not moved): its blob as it is.
        guard hasPieces(ink.uid, rows: rows) else { return ink.inkStrokes }
        return shownElements(legacy(ink), rows: rows).compactMap { $0.kind == "stroke" ? $0.value(InkStroke.self) : nil }
    }

    func hasPieces(_ place: String, rows: WritingRows? = nil) -> Bool {
        if let rows { return rows.placesWithPieces.contains(place) }
        var d = FetchDescriptor<WritingPiece>(predicate: #Predicate { $0.placeUID == place })
        d.fetchLimit = 1
        return ((try? context.fetchCount(d)) ?? 0) > 0
    }

    /// A margin section's or room's writing as drawn, as a DrawingData blob (the page's readers take
    /// bytes): the legacy blob's paper and size, the shown elements.
    func drawnDrawing(_ writing: PageWriting, rows: WritingRows? = nil, fromLiveStore: Bool = false) -> Data {
        // Kept by place until the record moves on or the writing rows change (LeafMigrationCache.drawn):
        // a Pencil stroke read it three times, each with its rows fetched and every element decoded
        // (lane speed-audit). Never with arbitrary rows supplied or edits unsaved; callers passing a
        // complete live snapshot (`StudyExport`) opt in with `fromLiveStore: true`.
        let cache = LeafMigrationCache.of(context), cacheable = (rows == nil || fromLiveStore) && !context.hasChanges
        let stamp = "\(writing.updatedAt.timeIntervalSinceReferenceDate)|\(writing.height)"
        if cacheable, let known = cache.drawn[writing.uid], known.stamp == stamp { return known.bytes }
        let made = drawnDrawingUncached(writing, rows: rows)
        if cacheable { cache.drawn[writing.uid] = (stamp, made) }
        return made
    }

    private func drawnDrawingUncached(_ writing: PageWriting, rows: WritingRows? = nil) -> Data {
        ReaderWork.count("drawnWritingWorkedOut")
        let lost = DrawingFiles.missingPageWriting(in: context).contains(writing.uid)
        guard hasPieces(writing.uid, rows: rows) else { return lost ? Data() : writing.drawing }
        let elements = shownElements(legacy(writing, earlier: false), rows: rows)
        var d = (lost ? nil : try? DrawingFormat.decode(writing.drawing)) ?? DrawingData(height: 1000, paper: "plain", strokes: [])
        d.strokes = elements.compactMap { $0.kind == "stroke" ? $0.value(DrawingData.Stroke.self) : nil }
        // Sized to hold what shows (writing on N2 can reach past the legacy blob's size; the restore
        // refuses a point outside the drawing), never smaller than it was.
        // Clamped before it's made a whole number (a stray huge coordinate mustn't trap).
        let points = d.strokes.flatMap(\.points)
        func reach(_ i: Int, _ cap: Int) -> Int {
            let far = points.compactMap { $0.count > i && $0[i].isFinite ? $0[i] : nil }.max() ?? 0
            return Int(min(max(far, 0), Double(cap)).rounded(.up)) + 10
        }
        d.width = min(DrawingFormat.maxWidth, max(d.width, reach(0, DrawingFormat.maxWidth)))
        // A room's ink stays within the old limit (lane tall-pages; PageWritings.clamped).
        d.height = min(DrawingFormat.oldMaxHeight, max(d.height, reach(1, DrawingFormat.oldMaxHeight)))
        d.texts = elements.compactMap { $0.kind == "text" ? $0.value(DrawingData.Text.self) : nil }
        d.shapes = elements.compactMap { $0.kind == "shape" ? $0.value(DrawingData.Shape.self) : nil }
        d.tapes = elements.compactMap { $0.kind == "tape" ? $0.value(DrawingData.Tape.self) : nil }
        return (try? DrawingFormat.encode(d)) ?? Data()
    }
}

// MARK: Margin and room writing saved as pieces

extension StudyActions {
    /// Makes a margin section or room show `target` strokes (the writing as it should be now: a Pencil
    /// lift merged in, an eraser's go taken out, an Undo's strokes put back), as rows: the record moved
    /// into pieces first; strokes it lacks added as one piece, or, when they were removed here, those
    /// removals taken back; strokes it shows that `target` lacks removed, one removal each, so each
    /// comes back on its own. Words, shapes and tape on the place are left as they are. Nothing is
    /// saved: the caller saves once (and rolls back once). Returns how many were added and removed.
    @discardableResult
    func setShownStrokes(_ writing: PageWriting, to wanted: [DrawingData.Stroke], at now: Date = .now) throws -> (added: Int, removed: Int) {
        try requireHistoryNow()

        let target = wanted.map(PageWritings.clamped)
        try syncLegacy(legacy(writing), save: false)
        let place = writing.uid
        let pieces = writingPieces(place: place), changes = writingChanges(place: place)
        let shown = WritingRule.shown(pieces: pieces.filter(WritingRule.drawable).map(WritingRule.piece), changes: changes.map(WritingRule.change))
            .filter { $0.kind == "stroke" }
        // What's shown and what's wanted, matched by each stroke's canonical JSON (occurrences counted).
        var wanted: [String: Int] = [:]
        let bodies = target.map { WritingElement.normal(WritingMigration.canonical($0)) }
        for b in bodies { wanted[b, default: 0] += 1 }
        var removing: [String] = []
        for e in shown {
            if let n = wanted[e.body], n > 0 { wanted[e.body] = n - 1 } else { removing.append(e.id) }
        }
        // What's wanted and not shown: a removed element of this place with the same stroke comes back
        // by taking its removals back; anything else is new.
        let undone = Set(changes.filter(\.isRestore).compactMap(\.undoesUID))
        var standing: [String: [WritingChange]] = [:]
        for c in changes where c.isRemoval && !undone.contains(c.uid) {
            for id in c.elementIDs { standing[id, default: []].append(c) }
        }
        let shownIDs = Set(shown.map(\.id))
        var removedByBody: [String: [String]] = [:]
        for p in pieces { for e in p.elementList where e.kind == "stroke" && !shownIDs.contains(e.id) && standing[e.id] != nil {
            removedByBody[e.body, default: []].append(e.id)
        } }
        var fresh: [WritingElement] = [], restored = 0
        for (s, body) in zip(target, bodies) {
            guard let n = wanted[body], n > 0 else { continue }
            wanted[body] = n - 1
            if var ids = removedByBody[body], let id = ids.first {
                ids.removeFirst()
                removedByBody[body] = ids
                for removal in standing[id] ?? [] {
                    context.insert(WritingChange(placeUID: place, action: "restore", undoes: removal.uid, createdAt: now, device: device))
                }
                standing[id] = nil
                restored += 1
            } else {
                fresh.append(WritingElement.make(s, kind: "stroke"))
            }
        }
        if !fresh.isEmpty {
            // A room written into is kept open: an older build closes a room whose blob is empty
            // unless it's kept, and an N2 room's blob always is (the data-safety review).
            if writing.kind == .room { writing.keep = true }
            let l = legacy(writing, earlier: false)
            context.insert(WritingPiece(placeKind: l.placeKind, placeUID: place, anchor: l.anchor, space: "page-ref18", elements: fresh,
                                        noteUID: writing.noteUID, createdAt: now, device: device))
        }
        for id in removing {
            context.insert(WritingChange(placeUID: place, action: "remove", elementIDs: [id], createdAt: now, device: device))
        }
        return (fresh.count + restored, removing.count)
    }

    /// The place's standing removals, newest first (Bring Back Earlier Writing's moments).
    func standingRemovals(_ place: String) -> [WritingChange] {
        let changes = writingChanges(place: place)
        let undone = Set(changes.filter(\.isRestore).compactMap(\.undoesUID))
        return changes.filter { $0.isRemoval && !undone.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }

    /// The newest erasing's removals, newest first: removals each under `gap` seconds from the next
    /// (an eraser go keeps each stroke as it's taken, so a 6-second go is a run of removals).
    static func newestRun(_ standing: [WritingChange], gap: TimeInterval = 3) -> [WritingChange] {
        var run: [WritingChange] = []
        for removal in standing {
            if let last = run.last, last.createdAt.timeIntervalSince(removal.createdAt) >= gap { break }
            run.append(removal)
        }
        return run
    }

    /// Bring Back Earlier Writing over pieces: the newest erasing's removals taken back (`newestRun`).
    /// Moves the record first, so its earlier versions are removals too. Nothing saved; returns how
    /// many removals it took back.
    func bringBackNewestRemovals(_ writing: PageWriting, at now: Date = .now) throws -> Int {
        try requireHistoryNow()

        try syncLegacy(legacy(writing), save: false)
        let moment = Self.newestRun(standingRemovals(writing.uid))
        guard !moment.isEmpty else { return 0 }
        for removal in moment {
            context.insert(WritingChange(placeUID: writing.uid, action: "restore", undoes: removal.uid, createdAt: now, device: device))
        }
        return moment.count
    }
}
