import Foundation
import SwiftData

// Writing pieces in the archive (lane N2, docs/lanes/n2-writing-pieces.md › Data safety 5).
// `scripture_ink` and `page_writing` (and book_study's `ink`/`writing`) keep today's shape, written from
// the pieces as the current view, for `wol` and the web restore. The pieces and changes go in
// `writing_pieces`/`writing_changes` (book_study's `pieces`/`piece_changes`), and a record not yet
// moved keeps its real legacy blob in `legacy_writing`. On import, per record: one in `legacy_writing`
// comes back with that blob, unmoved; one with pieces and no legacy blob comes back as its place only
// (no strokes), its strokes from the pieces; an older archive's comes back as it was, to move as on a
// device. So nothing is imported twice and nothing is dropped, even from a backup taken mid-move.

enum WritingArchive {
    static func onBooks(_ resource: String) -> Bool { resource.contains(":") }
    /// A study board's zone or open area (lane study-board-zones): its leaf, pieces and changes go in
    /// the archive's own `board_writing` section, never `book_study`, whose leaf rule (and every older
    /// build's) takes only a leaf after a verse or a sermon's own.
    static func onBoard(_ resource: String) -> Bool { resource.hasPrefix(StudyBoards.resourcePrefix) }
    /// Which of the three a place's rows go in: the Bible's sections, `book_study`, or `board_writing`.
    enum Section { case bible, books, boards }
    static func section(_ resource: String) -> Section { onBoard(resource) ? .boards : onBooks(resource) ? .books : .bible }

    /// Piece order is part of the writing. Millisecond ISO dates can merge two distinct
    /// creation times and let a uid tie-break reverse pages after restore.
    static func stamp(_ date: Date, iso: (Date?) -> Any) -> Any {
        let seconds = date.timeIntervalSinceReferenceDate
        guard seconds.isFinite else { return iso(date) }
        var whole = seconds.rounded(.down)
        var nanos = Int(((seconds - whole) * 1_000_000_000).rounded())
        if nanos == 1_000_000_000 { whole += 1; nanos = 0 }
        guard let text = iso(Date(timeIntervalSinceReferenceDate: whole)) as? String,
              let dot = text.firstIndex(of: "."),
              let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) else { return iso(date) }
        return String(text[..<dot]) + "." + String(format: "%09d", nanos) + String(text[zone...])
    }

    /// Old archives and Python's microsecond ISO dates remain accepted. Parse the whole
    /// second first, then add the fraction without WebImport.date's millisecond truncation.
    @MainActor static func date(_ value: Any?) -> Date? {
        guard let text = value as? String, let dot = text.firstIndex(of: "."),
              let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) else { return WebImport.date(value) }
        let digits = text[text.index(after: dot)..<zone]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let fraction = Double("0." + digits),
              let whole = WebImport.date(String(text[..<dot]) + String(text[zone...])) else { return WebImport.date(value) }
        return Date(timeIntervalSinceReferenceDate: whole.timeIntervalSinceReferenceDate + fraction)
    }

    static func preciseISO(_ date: Date) -> String {
        stamp(date) { value in
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return value.map(formatter.string) ?? ""
        } as! String
    }
    @MainActor static func preciseDate(_ value: Any?) -> Date? { date(value) }

    /// The writing's rows copied off the models on the main actor, nothing built or serialized there:
    /// the archive's pieces, changes and unmoved blobs are worked out on the worker (`rows(from:iso:)`),
    /// as its drawings and photos are (lane speed-audit: building and serializing about 11,000 change
    /// rows was 2 s of the Mac's main thread after every change on his study). Only values cross.
    struct Capture: Sendable {
        struct Piece: Sendable {
            var uid: String, placeKind: String, placeUID: String, resource: String, book: String, chapter: Int, start: Int, end: Int
            var startOffset: Int, endOffset: Int, quote: String, contextBefore: String, contextAfter: String, sourceHash: String, space: String
            var elements: Data, noteUID: String?, replaces: [String: [String]], sourceRecordUID: String?, pageUID: String?, sessionUID: String?
            var createdAt: Date, device: String, pageGeometryJSON: String?, leafMoveJSON: String?
            /// What the rule reads of it (`WritingRule.drawable`), and whether its file is missing
            /// (`DrawingFiles`: left out of what a place shows, kept in the rows).
            var drawable: Bool, lost: Bool
        }
        struct Change: Sendable {
            var uid: String, placeUID: String, action: String, elementIDs: [String], undoesUID: String?, byPieceUID: String?
            var sourceRecordUID: String?, createdAt: Date, device: String
            var rule: WritingRule.Change
        }
        /// An ink group's or a section's legacy record with its blob, one per uid as the archive takes them.
        struct Legacy: Sendable { var record: LegacyWriting, blob: Data, resource: String }
        var pieces: [Piece] = []
        var changes: [Change] = []
        var inks: [Legacy] = []
        var writing: [Legacy] = []
    }

    @MainActor
    static func capture(_ actions: StudyActions, inks: [ScriptureInk], writing: [PageWriting], rows: StudyActions.WritingRows) -> Capture {
        let readable = readablePieces(rows)
        var c = Capture()
        c.pieces = rows.every.map { capturePiece($0, readable: readable) }
        c.changes = rows.changes.values.flatMap { $0 }.map(captureChange)
        addLegacy(&c, actions, inks: inks, writing: writing)
        return c
    }

    // The capture's parts, for the archive's paced read (lane speed-audit-7): the pieces and changes
    // copied in chunks with a pause between, then the unmoved records with the rest of the snapshot.
    @MainActor static func readablePieces(_ rows: StudyActions.WritingRows) -> Set<String> { Set(rows.pieces.values.flatMap { $0 }.map(\.uid)) }
    @MainActor static func capturePiece(_ p: WritingPiece, readable: Set<String>) -> Capture.Piece {
        capturePiece(p, lost: !readable.contains(p.uid))
    }
    /// The same capture anywhere (lane journal-speed: the journal's pieces, on a worker), `lost` said outright.
    nonisolated static func capturePiece(_ p: WritingPiece, lost: Bool) -> Capture.Piece {
        Capture.Piece(uid: p.uid, placeKind: p.placeKind, placeUID: p.placeUID, resource: p.resource, book: p.book, chapter: p.chapter,
                      start: p.start, end: p.end, startOffset: p.startOffset, endOffset: p.endOffset, quote: p.quote, contextBefore: p.contextBefore,
                      contextAfter: p.contextAfter, sourceHash: p.sourceHash, space: p.space, elements: p.elements, noteUID: p.noteUID,
                      replaces: p.replaces, sourceRecordUID: p.sourceRecordUID, pageUID: p.pageUID, sessionUID: p.sessionUID,
                      createdAt: p.createdAt, device: p.device, pageGeometryJSON: p.pageGeometryJSON, leafMoveJSON: p.leafMoveJSON,
                      drawable: WritingRule.drawable(p), lost: lost)
    }
    @MainActor static func captureChange(_ ch: WritingChange) -> Capture.Change {
        Capture.Change(uid: ch.uid, placeUID: ch.placeUID, action: ch.action, elementIDs: ch.elementIDs, undoesUID: ch.undoesUID,
                       byPieceUID: ch.byPieceUID, sourceRecordUID: ch.sourceRecordUID, createdAt: ch.createdAt, device: ch.device,
                       rule: WritingRule.change(ch))
    }
    @MainActor static func addLegacy(_ c: inout Capture, _ actions: StudyActions, inks: [ScriptureInk], writing: [PageWriting]) {
        c.inks = StudyExport.onePerUID(inks, \.uid, \.updatedAt).map { Capture.Legacy(record: actions.legacy($0), blob: $0.strokes, resource: $0.resource) }
        c.writing = StudyExport.onePerUID(writing, \.uid, \.updatedAt).map { Capture.Legacy(record: actions.legacy($0, earlier: false), blob: $0.drawing, resource: $0.resource) }
    }

    /// The archive's rows from a capture, on any thread: what `exportRows` gave from the models, to the byte.
    nonisolated static func rows(from c: Capture, iso: (Date?) -> Any) -> (bible: [String: Any], books: [String: Any], boards: [String: Any]) {
        let rows = c.pieces.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        let pieces = StudyExport.onePerUID(rows, \.uid, \.createdAt)
        let changes = StudyExport.onePerUID(c.changes.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }, \.uid, \.createdAt)
        let placeOnBooks = Dictionary(pieces.map { ($0.placeUID, onBooks($0.resource)) }, uniquingKeysWith: { a, _ in a })
            .merging(c.inks.map { ($0.record.uid, onBooks($0.resource)) }, uniquingKeysWith: { _, b in b })
            .merging(c.writing.map { ($0.record.uid, onBooks($0.resource)) }, uniquingKeysWith: { _, b in b })
        // A board's places, from its pieces only: a book's ink and page writing are never a board's.
        let placeOnBoard = Dictionary(pieces.map { ($0.placeUID, onBoard($0.resource)) }, uniquingKeysWith: { a, _ in a })
        // A place's readable rows, as `writingPieces(place:)` and `writingChanges(place:)` give them.
        let readable = Dictionary(grouping: c.pieces.filter { !$0.lost }, by: \.placeUID)
        let byPlace = Dictionary(grouping: c.changes, by: \.placeUID)
        func rulePiece(_ p: Capture.Piece) -> WritingRule.Piece {
            WritingRule.Piece(uid: p.uid, elements: PieceElements.read(p.uid, p.elements), replaces: p.replaces, createdAt: p.createdAt, noteUID: p.noteUID, placeUID: p.placeUID)
        }
        func pending(_ record: LegacyWriting) -> WritingMigration.Plan {  // StudyActions.pending(_:rows:)
            let ps = readable[record.uid] ?? [], cs = byPlace[record.uid] ?? []
            let others = ps.filter { $0.sourceRecordUID != record.uid }.filter(\.drawable).map(rulePiece)
            var plan = WritingMigration.plan(record, sourcedPieces: ps.filter { $0.sourceRecordUID == record.uid }.map(rulePiece),
                                             sourcedChanges: cs.filter { $0.sourceRecordUID == record.uid }.map(\.rule),
                                             alsoShown: WritingRule.shown(pieces: others, changes: cs.map(\.rule)))
            let havePieces = Set(ps.map(\.uid)), haveChanges = Set(cs.map(\.uid))
            plan.pieces.removeAll { havePieces.contains($0.uid) }
            plan.changes.removeAll { haveChanges.contains($0.uid) }
            return plan
        }
        func isMoved(_ record: LegacyWriting) -> Bool {  // StudyActions.isMoved(_:rows:)
            let ps = (readable[record.uid] ?? []).filter(\.drawable)
            let others = WritingRule.shown(pieces: ps.filter { $0.sourceRecordUID != record.uid }.map(rulePiece), changes: (byPlace[record.uid] ?? []).map(\.rule))
            return WritingMigration.moved(record.current, sourcedPieces: ps.filter { $0.sourceRecordUID == record.uid }.map(rulePiece), alsoShown: others)
        }
        func unmoved(_ l: LegacyWriting, blob: Data) -> Bool {
            guard let current = l.current else { return !blob.isEmpty }
            return (!current.isEmpty && !isMoved(l)) || !pending(l).isEmpty
        }
        var legacyInk: [String: [[String: Any]]] = ["bible": [], "books": []]
        var legacyWriting: [String: [[String: Any]]] = ["bible": [], "books": []]
        for ink in c.inks where unmoved(ink.record, blob: ink.blob) {
            legacyInk[onBooks(ink.resource) ? "books" : "bible"]?.append(["id": ink.record.uid, "blob": ink.blob.base64EncodedString()])
        }
        for w in c.writing where unmoved(w.record, blob: w.blob) {
            legacyWriting[onBooks(w.resource) ? "books" : "bible"]?.append(["id": w.record.uid, "blob": w.blob.base64EncodedString()])
        }
        let pieceRows = pieces.map { pieceRow($0, iso: iso) }.sorted { (($0["created_at"] as? String ?? ""), ($0["id"] as? String ?? "")) < (($1["created_at"] as? String ?? ""), ($1["id"] as? String ?? "")) }
        let changeRows = changes.map { changeRow($0, iso: iso) }.sorted { (($0["created_at"] as? String ?? ""), ($0["id"] as? String ?? "")) < (($1["created_at"] as? String ?? ""), ($1["id"] as? String ?? "")) }
        // A board's rows are in neither (lane study-board-zones): they go in `board_writing`.
        func onBoardRow(_ row: [String: Any]) -> Bool { onBoard(row["resource"] as? String ?? StudyBible.id) }
        func changeOnBoard(_ row: [String: Any]) -> Bool { placeOnBoard[row["place_id"] as? String ?? ""] ?? false }
        func split(_ books: Bool) -> [String: Any] {
            ["pieces": pieceRows.filter { !onBoardRow($0) && onBooks($0["resource"] as? String ?? StudyBible.id) == books },
             "changes": changeRows.filter { !changeOnBoard($0) && (placeOnBooks[$0["place_id"] as? String ?? ""] ?? false) == books },
             "legacy": ["ink": legacyInk[books ? "books" : "bible"] ?? [], "writing": legacyWriting[books ? "books" : "bible"] ?? []]]
        }
        let boards: [String: Any] = ["pieces": pieceRows.filter(onBoardRow), "changes": changeRows.filter(changeOnBoard)]
        return (split(false), split(true), boards)
    }

    nonisolated static func pieceRow(_ p: Capture.Piece, iso: (Date?) -> Any) -> [String: Any] {
        var row: [String: Any] = ["id": p.uid, "place_kind": p.placeKind, "place_id": p.placeUID, "resource": p.resource, "book": p.book, "chapter": p.chapter,
         "start": p.start, "end": p.end, "start_offset": p.startOffset, "end_offset": p.endOffset, "quote": p.quote,
         "context_before": p.contextBefore, "context_after": p.contextAfter, "source_hash": p.sourceHash, "space": p.space,
         "elements": (try? JSONSerialization.jsonObject(with: p.elements)) ?? [Any](), "note_id": p.noteUID ?? NSNull(),
         "replaces": p.replaces, "source_record_id": p.sourceRecordUID ?? NSNull(), "page_id": p.pageUID ?? NSNull(),
         "session_id": p.sessionUID ?? NSNull(), "created_at": stamp(p.createdAt, iso: iso), "device": p.device]
        if let geometry = p.pageGeometryJSON {
            if WritingLeaves.Geometry.stored(geometry) != nil,
               let object = try? JSONSerialization.jsonObject(with: Data(geometry.utf8)) {
                row["page_geometry"] = object
            } else {
                row["page_geometry_raw"] = geometry
            }
        }
        if let snapshot = p.leafMoveJSON { row["leaf_move_raw"] = snapshot }
        return row
    }

    nonisolated static func changeRow(_ c: Capture.Change, iso: (Date?) -> Any) -> [String: Any] {
        ["id": c.uid, "place_id": c.placeUID, "action": c.action, "element_ids": c.elementIDs, "undoes": c.undoesUID ?? NSNull(),
         "by_piece": c.byPieceUID ?? NSNull(), "source_record_id": c.sourceRecordUID ?? NSNull(), "created_at": stamp(c.createdAt, iso: iso),
         "device": c.device]
    }

    static func pieceRow(_ p: WritingPiece, iso: (Date?) -> Any) -> [String: Any] {
        var row: [String: Any] = ["id": p.uid, "place_kind": p.placeKind, "place_id": p.placeUID, "resource": p.resource, "book": p.book, "chapter": p.chapter,
         "start": p.start, "end": p.end, "start_offset": p.startOffset, "end_offset": p.endOffset, "quote": p.quote,
         "context_before": p.contextBefore, "context_after": p.contextAfter, "source_hash": p.sourceHash, "space": p.space,
         "elements": (try? JSONSerialization.jsonObject(with: p.elements)) ?? [Any](), "note_id": p.noteUID ?? NSNull(),
         "replaces": p.replaces, "source_record_id": p.sourceRecordUID ?? NSNull(), "page_id": p.pageUID ?? NSNull(),
         "session_id": p.sessionUID ?? NSNull(), "created_at": stamp(p.createdAt, iso: iso), "device": p.device]
        if let geometry = p.pageGeometryJSON {
            if WritingLeaves.Geometry.stored(geometry) != nil,
               let object = try? JSONSerialization.jsonObject(with: Data(geometry.utf8)) {
                row["page_geometry"] = object
            } else {
                // A newer build or sync may supply space this build cannot read. Keep the exact
                // string instead of dropping it or preventing every other study row's backup.
                row["page_geometry_raw"] = geometry
            }
        }
        if let snapshot = p.leafMoveJSON { row["leaf_move_raw"] = snapshot }
        return row
    }

    static func changeRow(_ c: WritingChange, iso: (Date?) -> Any) -> [String: Any] {
        ["id": c.uid, "place_id": c.placeUID, "action": c.action, "element_ids": c.elementIDs, "undoes": c.undoesUID ?? NSNull(),
         "by_piece": c.byPieceUID ?? NSNull(), "source_record_id": c.sourceRecordUID ?? NSNull(), "created_at": stamp(c.createdAt, iso: iso),
         "device": c.device]
    }

    /// The archive's rows: pieces and changes one per uid, oldest first, split between the Bible and
    /// books by the place's resource; and each unmoved record's legacy blob.
    @MainActor
    static func exportRows(_ actions: StudyActions, inks: [ScriptureInk], writing: [PageWriting], rows grouped: StudyActions.WritingRows? = nil,
                           iso: (Date?) -> Any) -> (bible: [String: Any], books: [String: Any], boards: [String: Any]) {
        // Every place's rows read once (`WritingRows`): each record's `isMoved` and `pending` below
        // were two or three fetches over every change row, about 400 fetches per snapshot.
        let grouped = grouped ?? actions.writingRows()
        let rows = grouped.every.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        let pieces = StudyExport.onePerUID(rows, \.uid, \.createdAt)
        let changes = StudyExport.onePerUID(grouped.changes.values.flatMap { $0 }.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) },
                                            \.uid, \.createdAt)
        let placeOnBooks = Dictionary(pieces.map { ($0.placeUID, onBooks($0.resource)) }, uniquingKeysWith: { a, _ in a })
            .merging(inks.map { ($0.uid, onBooks($0.resource)) }, uniquingKeysWith: { _, b in b })
            .merging(writing.map { ($0.uid, onBooks($0.resource)) }, uniquingKeysWith: { _, b in b })
        // A board's places, from its pieces only: a book's ink and page writing are never a board's.
        let placeOnBoard = Dictionary(pieces.map { ($0.placeUID, onBoard($0.resource)) }, uniquingKeysWith: { a, _ in a })
        func unmoved(_ l: LegacyWriting, blob: Data) -> Bool {
            // A blob that can't be read is exported as it is, as before N2 (never dropped).
            guard let current = l.current else { return !blob.isEmpty }
            // Not moved, or moved with an older build's change not yet taken in (an erase, an
            // erase-all): its blob goes too, so the restore takes that change in as a device would
            // (Codex's review: a pending erase was dropped, and the restore showed the stroke again).
            return (!current.isEmpty && !actions.isMoved(l, rows: grouped)) || !actions.pending(l, rows: grouped).isEmpty
        }
        var legacyInk: [String: [[String: Any]]] = ["bible": [], "books": []]
        var legacyWriting: [String: [[String: Any]]] = ["bible": [], "books": []]
        for ink in StudyExport.onePerUID(inks, \.uid, \.updatedAt) where unmoved(actions.legacy(ink), blob: ink.strokes) {
            legacyInk[onBooks(ink.resource) ? "books" : "bible"]?.append(["id": ink.uid, "blob": ink.strokes.base64EncodedString()])
        }
        for w in StudyExport.onePerUID(writing, \.uid, \.updatedAt) where unmoved(actions.legacy(w, earlier: false), blob: w.drawing) {
            legacyWriting[onBooks(w.resource) ? "books" : "bible"]?.append(["id": w.uid, "blob": w.drawing.base64EncodedString()])
        }
        // The archive's dates have millisecond precision. Ordering by finer in-memory dates
        // changes the array order after import when two dates collapse to the same timestamp.
        let pieceRows = pieces.map { pieceRow($0, iso: iso) }.sorted { (($0["created_at"] as? String ?? ""), ($0["id"] as? String ?? "")) < (($1["created_at"] as? String ?? ""), ($1["id"] as? String ?? "")) }
        let changeRows = changes.map { changeRow($0, iso: iso) }.sorted { (($0["created_at"] as? String ?? ""), ($0["id"] as? String ?? "")) < (($1["created_at"] as? String ?? ""), ($1["id"] as? String ?? "")) }
        // A board's rows are in neither (lane study-board-zones): they go in `board_writing`.
        func onBoardRow(_ row: [String: Any]) -> Bool { onBoard(row["resource"] as? String ?? StudyBible.id) }
        func changeOnBoard(_ row: [String: Any]) -> Bool { placeOnBoard[row["place_id"] as? String ?? ""] ?? false }
        func split(_ books: Bool) -> [String: Any] {
            ["pieces": pieceRows.filter { !onBoardRow($0) && onBooks($0["resource"] as? String ?? StudyBible.id) == books },
             "changes": changeRows.filter { !changeOnBoard($0) && (placeOnBooks[$0["place_id"] as? String ?? ""] ?? false) == books },
             "legacy": ["ink": legacyInk[books ? "books" : "bible"] ?? [], "writing": legacyWriting[books ? "books" : "bible"] ?? []]]
        }
        let boards: [String: Any] = ["pieces": pieceRows.filter(onBoardRow), "changes": changeRows.filter(changeOnBoard)]
        return (split(false), split(true), boards)
    }

    /// Brings pieces, changes and legacy blobs in (rows already here are left as they are). `newInk`
    /// and `newWriting`: the records this import just added from the current-view sections, which are
    /// set to their legacy blob, or to their place only when the archive holds their pieces.
    @MainActor
    static func importRows(pieces: [[String: Any]], changes: [[String: Any]], legacy: [String: Any], context: ModelContext,
                           newInk: [ScriptureInk], newWriting: [PageWriting]) throws -> (pieces: Int, changes: Int) {
        let havePieces = Set(try context.fetch(FetchDescriptor<WritingPiece>()).map(\.uid))
        let haveChanges = Set(try context.fetch(FetchDescriptor<WritingChange>()).map(\.uid))
        var addedPieces = 0, addedChanges = 0, seen = havePieces
        var withPieces = Set<String>()
        for r in pieces {
            guard let uid = r["id"] as? String, !uid.isEmpty, let place = r["place_id"] as? String, let kind = r["place_kind"] as? String,
                  let rows = r["elements"], let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]) else { continue }
            withPieces.insert(place)  // its current view came from these pieces: never kept twice
            guard !seen.contains(uid) else { continue }
            var anchor = Anchor(resource: r["resource"] as? String ?? StudyBible.id, book: r["book"] as? String ?? "", chapter: r["chapter"] as? Int ?? 0,
                                start: r["start"] as? Int ?? 0, end: r["end"] as? Int ?? 0, sourceHash: r["source_hash"] as? String ?? "",
                                quote: r["quote"] as? String ?? "", startOffset: r["start_offset"] as? Int ?? 0, endOffset: r["end_offset"] as? Int ?? 0)
            anchor.contextBefore = r["context_before"] as? String ?? ""
            anchor.contextAfter = r["context_after"] as? String ?? ""
            let piece = WritingPiece(uid: uid, placeKind: kind, placeUID: place, anchor: anchor, space: r["space"] as? String ?? "word-em",
                                     elements: [], noteUID: r["note_id"] as? String, replaces: r["replaces"] as? [String: [String]] ?? [:],
                                     sourceRecordUID: r["source_record_id"] as? String, createdAt: date(r["created_at"]) ?? .now,
                                     device: r["device"] as? String ?? "")
            piece.elements = data
            piece.pageUID = r["page_id"] as? String
            if let raw = r["page_geometry_raw"] as? String {
                piece.pageGeometryJSON = raw
            } else if let geometry = r["page_geometry"], !(geometry is NSNull) {
                let bytes = try JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys, .fragmentsAllowed])
                piece.pageGeometryJSON = String(decoding: bytes, as: UTF8.self)
            }
            piece.leafMoveJSON = r["leaf_move_raw"] as? String
            piece.sessionUID = r["session_id"] as? String
            context.insert(piece)
            seen.insert(uid)
            addedPieces += 1
        }
        var seenChanges = haveChanges
        for r in changes {
            guard let uid = r["id"] as? String, !uid.isEmpty, !seenChanges.contains(uid), let place = r["place_id"] as? String,
                  let action = r["action"] as? String, !action.isEmpty else { continue }  // one this build doesn't know is kept too
            context.insert(WritingChange(uid: uid, placeUID: place, action: action, elementIDs: r["element_ids"] as? [String] ?? [],
                                         undoes: r["undoes"] as? String, byPiece: r["by_piece"] as? String,
                                         sourceRecordUID: r["source_record_id"] as? String, createdAt: date(r["created_at"]) ?? .now,
                                         device: r["device"] as? String ?? ""))
            seenChanges.insert(uid)
            addedChanges += 1
        }
        func blobs(_ key: String) -> [String: Data] {
            Dictionary((legacy[key] as? [[String: Any]] ?? []).compactMap { r in
                (r["id"] as? String).flatMap { id in (r["blob"] as? String).flatMap { Data(base64Encoded: $0) }.map { (id, $0) } }
            }, uniquingKeysWith: { a, _ in a })
        }
        let inkBlobs = blobs("ink"), writingBlobs = blobs("writing")
        for ink in newInk {
            // Its place only is "[]": no bytes at all would read as an older build's erase-all.
            if let blob = inkBlobs[ink.uid] { ink.strokes = blob } else if withPieces.contains(ink.uid) { ink.strokes = Data("[]".utf8) }
        }
        for w in newWriting {
            if let blob = writingBlobs[w.uid] {
                w.drawing = blob
            } else if withPieces.contains(w.uid), !w.drawing.isEmpty {
                // Its place only: the page's paper and size kept, its writing left to the pieces (a
                // record whose view had no drawing stays without one, so the next export is the same).
                if var d = try? DrawingFormat.decode(w.drawing) {
                    (d.strokes, d.texts, d.shapes, d.tapes) = ([], [], [], [])
                    w.drawing = (try? DrawingFormat.encode(d)) ?? Data()
                } else {
                    w.drawing = (try? DrawingFormat.encode(DrawingData(height: 1000, paper: "plain", strokes: []))) ?? Data()
                }
            }
        }
        return (addedPieces, addedChanges)
    }
}
