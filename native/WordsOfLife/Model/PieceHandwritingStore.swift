import os
import CoreGraphics
import CoreText
import Foundation
import SQLite3

/// All model access ends at this Sendable boundary. Raw element data is decoded on the worker.
struct HandwritingSourceSnapshot: Equatable, Sendable {
    var uid: String; var place: String; var kind: String; var resource: String
    var book: String; var chapter: Int; var verse: Int; var offset: Int; var space: String
    var page: String?; var note: String?; var session: String?; var title: String
    var created: Date; var elements: Data; var replaces: String; var geometry: String?
    var migrated: Bool; var pageVisible: Bool = true
    var testament: String? = nil
    var endVerse: Int? = nil
    /// A journal day's own writing (lane journal), as `WritingPiece.isJournalDays`: read apart from the
    /// study's (`PieceHandwritingStore.places`), a day at a time.
    var isJournalDays: Bool { note == nil && JournalDays.isJournal(session) }
}
struct HandwritingInventory: Sendable {
    var sources: [HandwritingSourceSnapshot]
    var changes: [WritingRule.Change]
    var ancestry: [WritingRule.Piece] = []
    var corrections: [HandwritingCorrectionValue] = []
    var choices: [ReferenceChoice.Snapshot] = []
    var legacyRoots: [String: String] = [:]
}
/// Opaque model values that produced a worker's shown-element hash. Comparing them never
/// decodes or hashes handwriting on the model actor. Any changed input conservatively asks
/// for another worker pass, including a cross-place erase or a changed continuation parent.
struct HandwritingReadInputs: Equatable, Sendable {
    var sources: [HandwritingSourceSnapshot]
    var changes: [WritingRule.Change]
    var ancestry: [WritingRule.Piece]
    var configuration: String
    init(_ inventory: HandwritingInventory) {
        sources = inventory.sources.sorted { $0.uid < $1.uid }
        changes = inventory.changes.sorted { $0.uid < $1.uid }
        ancestry = inventory.ancestry.sorted { $0.uid < $1.uid }
        configuration = HandwritingReading.configuration
    }
}
struct HandwritingCorrectionDraft: Sendable {
    var text: String
    var recognized: String
}
struct HandwritingCorrectionValue: Sendable {
    var uid: String; var piece: String?; var drawing: String; var text: String; var at: Date
}
struct IndexedHandwritingLine: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var reading: HandwritingReading.Line
    var elementIDs: Set<String>
    var pieceUIDs: [String]
    /// Unix seconds of the newest supporting piece, not the newest stroke elsewhere on the page.
    var writtenAt: Double? = nil
    var recognizer: String = "Vision"
    var recognizerVersion: Int = HandwritingReading.version
}
struct HandwritingPlace: Sendable {
    var id: String; var inputHash: String; var source: HandwritingSourceSnapshot
    var elements: [WritingElement]; var owners: [String: String]
    var drawing: DrawingData; var localBoxes: [String: CGRect]; var renderedBoxes: [String: CGRect]
    var pieceDates: [String: Date]
    var lines: [IndexedHandwritingLine] = []
    var replacements: [String: [String]]
    var readInputs: HandwritingReadInputs? = nil
    var recognizedInputHash: String? = nil
    var recognizedVersion: Int? = nil
    func hasCurrentReading(_ inventory: HandwritingInventory) -> Bool {
        recognizedInputHash == inputHash && recognizedVersion == HandwritingReading.version
            && readInputs == HandwritingReadInputs(inventory)
    }
    var shownIDs: Set<String> { Set(elements.map(\.id)) }
    var facet: String {
        // A journal day's page is the journal's, never a sermon's (lane journal).
        if JournalDays.isJournal(source.session) { return "Journal" }
        if source.kind == "sermon" || source.session != nil { return "Sermons" }
        return ["words": "On the text", "margin": "Margins", "room": "Rooms", "leaf": "Leaves"][source.kind] ?? "Leaves"
    }
    var label: String {
        // A journal day's page is named by its day ("Journal, 2 December 2026"), which says its source too.
        if JournalDays.isJournal(source.session) { return source.title.isEmpty ? facet : source.title }
        let end = source.endVerse ?? source.verse
        let span = end != source.verse ? "–\(end)" : ""
        let location = source.verse > 0 && source.chapter > 0 ? "\(source.book) \(source.chapter):\(source.verse)\(span) · " : ""
        return location + facet + (source.title.isEmpty ? "" : " · " + source.title)
    }
}
struct HandwritingHit: Sendable, Identifiable {
    var place: HandwritingPlace; var line: IndexedHandwritingLine
    var text: String; var corrected: Bool = false
    var id: String { line.id }
    var writtenAt: Date { line.writtenAt.map { Date(timeIntervalSince1970: $0) } ?? place.source.created }
    var pieceUID: String { line.pieceUIDs.first ?? place.source.uid }
    var target: HandwritingTarget { .piece(pieceUID) }
}
struct HandwritingReference: Sendable, Identifiable {
    var hit: HandwritingHit; var from: Daily.Passage; var to: Daily.Passage
    var reference: String
    var id: String { hit.id + "|" + reference }
    func matches(_ offered: HandwritingReference) -> Bool {
        id == offered.id && from == offered.from && to == offered.to
            && hit.place.source.resource == offered.hit.place.source.resource
            && hit.line.elementIDs == offered.hit.line.elementIDs
    }
}

/// Immutable bitmap prepared on a worker. Result lists create it only for rows on screen.
struct HandwritingStrip: @unchecked Sendable {
    let image: CGImage
    static func make(_ hit: HandwritingHit) -> HandwritingStrip? {
        make(hit.place.drawing, around: hit.corrected ? nil : hit.line.reading.box)
    }
    static func make(_ drawing: DrawingData, around box: CGRect? = nil) -> HandwritingStrip? {
        precondition(!Thread.isMainThread)
        guard !Task.isCancelled else { return nil }
        let preview = DrawingPreview(drawing, around: box ?? DrawingPreview.inkBounds(drawing) ?? .zero)
        let area = preview.region
        guard area.width > 0, area.height > 0, area.width.isFinite, area.height.isFinite else { return nil }
        let scale = min(2, 800 / area.width, 240 / area.height)
        let width = max(1, Int(ceil(area.width * scale))), height = max(1, Int(ceil(area.height * scale)))
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.setFillColor(CGColor(gray: 1, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        cg.translateBy(x: 0, y: CGFloat(height)); cg.scaleBy(x: scale, y: -scale)
        cg.translateBy(x: -area.minX, y: -area.minY)
        HandwritingExport.paint(preview.data, in: cg, scale: scale, revealTape: false)
        guard !Task.isCancelled, let image = cg.makeImage() else { return nil }
        return HandwritingStrip(image: image)
    }
}

/// Serialized device-local SQLite and Vision work. No model/context crosses this actor.
actor PieceHandwritingStore {
    static let facets = ["On the text", "Margins", "Rooms", "Leaves", "Sermons", "Journal"]
    private var db: OpaquePointer?
    private var opened = false
    private let folder: URL?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(folder: URL?) { self.folder = folder }
    deinit { sqlite3_close(db) }
    private func open() throws {
        precondition(!Thread.isMainThread)
        guard !opened else { return }
        let path: String
        if let folder {
            let dir = folder.appending(path: "Handwriting")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            path = dir.appending(path: "pieces.sqlite3").path
        } else { path = ":memory:" }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw Failure.database }
        try exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY,value TEXT);
        CREATE TABLE IF NOT EXISTS place_reads(place_uid TEXT PRIMARY KEY,input_hash TEXT,recognizer TEXT,recognizer_version INTEGER,read_at REAL,line_count INTEGER);
        CREATE TABLE IF NOT EXISTS place_elements(place_uid TEXT,element_id TEXT,PRIMARY KEY(place_uid,element_id));
        CREATE TABLE IF NOT EXISTS lines(id TEXT PRIMARY KEY,place_uid TEXT,line_number INTEGER,text TEXT,folded_text TEXT,x REAL,y REAL,width REAL,height REAL,payload TEXT);
        CREATE TABLE IF NOT EXISTS line_elements(line_id TEXT,element_id TEXT,PRIMARY KEY(line_id,element_id));
        CREATE INDEX IF NOT EXISTS elements_lookup ON line_elements(element_id);
        CREATE VIRTUAL TABLE IF NOT EXISTS lines_fts USING fts5(id UNINDEXED,text);
        CREATE TABLE IF NOT EXISTS legacy_drawings(drawing_uid TEXT PRIMARY KEY,payload TEXT);
        """)
        var schema: String?
        try sql("SELECT value FROM meta WHERE key='schema_version'") { schema = Self.text($0, 0) }
        if schema != "1" {
            try exec("BEGIN IMMEDIATE")
            do {
                try exec("DELETE FROM line_elements; DELETE FROM lines_fts; DELETE FROM lines; DELETE FROM place_elements; DELETE FROM place_reads; DELETE FROM meta;")
                try sql("INSERT INTO meta VALUES('schema_version','1')")
                try exec("COMMIT")
            } catch { try? exec("ROLLBACK"); throw error }
        }
        opened = true
    }
    enum Failure: Error { case database, invalidElements }
    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.database }
    }
    private func sql(_ sql: String, _ args: [String] = [], row: ((OpaquePointer) -> Void)? = nil) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw Failure.database }
        defer { sqlite3_finalize(statement) }
        for (i, value) in args.enumerated() { sqlite3_bind_text(statement, Int32(i + 1), value, -1, Self.transient) }
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_ROW { row?(statement) }
            else if status == SQLITE_DONE { break }
            else { throw Failure.database }
        }
    }
    private static func text(_ row: OpaquePointer, _ n: Int32) -> String { sqlite3_column_text(row, n).map { String(cString: $0) } ?? "" }

    func saveLegacy(_ uid: String, entry: HandwritingIndex.Entry) throws {
        try open()
        try sql("INSERT OR REPLACE INTO legacy_drawings VALUES(?,?)", [uid, String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)])
    }
    func legacy() throws -> [String: HandwritingIndex.Entry] {
        try open()
        var entries: [String: HandwritingIndex.Entry] = [:]
        try sql("SELECT drawing_uid,payload FROM legacy_drawings") { r in
            if let entry = try? JSONDecoder().decode(HandwritingIndex.Entry.self, from: Data(Self.text(r, 1).utf8)) {
                entries[Self.text(r, 0)] = entry
            }
        }
        if let file = folder?.appending(path: "Handwriting/read.json"), FileManager.default.fileExists(atPath: file.path) {
            struct Legacy: Decodable { var drawings: [String: HandwritingIndex.Entry] }
            let saved = try JSONDecoder().decode(Legacy.self, from: Data(contentsOf: file))
            try exec("BEGIN IMMEDIATE")
            do {
                for (uid, entry) in saved.drawings {
                    try saveLegacy(uid, entry: entry); entries[uid] = entry
                }
                try exec("COMMIT")
                // Every compatibility entry is now durable. Keep the original as a recovery copy.
                let backup = file.deletingLastPathComponent().appending(path: "read-migrated.json")
                if !FileManager.default.fileExists(atPath: backup.path) { try FileManager.default.moveItem(at: file, to: backup) }
            } catch { try? exec("ROLLBACK"); throw error }
        }
        return entries
    }

    /// Decode every place once, apply N2's rule together, then split leaf pages. Erasures anywhere
    /// participate in the migrated-copy rule; invisible/removed pages never become candidates.
    ///
    /// The journal's days are read apart (lane journal), each from its own pieces: a day's page is the rule
    /// over that day alone (`StudyActions.leafElements` reads it so), where a place of the study is the rule
    /// over every decoded piece, so the days held add their own cost and nothing to every other place's; and
    /// a day whose pieces and the changes are as they were is not decoded again when another day changed.
    static func places(_ inventory: HandwritingInventory, library: Library? = nil) throws -> [HandwritingPlace] {
        precondition(!Thread.isMainThread)
        let journal = inventory.sources.filter(\.isJournalDays)
        guard !journal.isEmpty else { return try studyPlaces(inventory, library: library) }
        var study = inventory
        study.sources = inventory.sources.filter { !$0.isJournalDays }
        // Every place answers for the whole inventory it was read from (`hasCurrentReading`), as before.
        let whole = HandwritingReadInputs(inventory)
        var result = try studyPlaces(study, library: library)
        result += try journalPlaces(journal, changes: inventory.changes, library: library)
        return result.map { place in var place = place; place.readInputs = whole; return place }.sorted { $0.id < $1.id }
    }
    /// A journal day's places, by its leaf, kept while its pieces and the changes are the same values.
    private static let journalMemo = OSAllocatedUnfairLock<[String: (sources: [HandwritingSourceSnapshot], changes: [WritingRule.Change], places: [HandwritingPlace])]>(uncheckedState: [:])
    #if DEBUG
    /// Tests: how many journal days' places have been worked out, not found.
    nonisolated(unsafe) private(set) static var journalDaysDecoded = 0
    #endif

    private static func journalPlaces(_ sources: [HandwritingSourceSnapshot], changes: [WritingRule.Change], library: Library?) throws -> [HandwritingPlace] {
        var result: [HandwritingPlace] = []
        var kept: [String: (sources: [HandwritingSourceSnapshot], changes: [WritingRule.Change], places: [HandwritingPlace])] = [:]
        for (leaf, rows) in Dictionary(grouping: sources, by: \.place).sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let ordered = rows.sorted { $0.uid < $1.uid }
            if let known = journalMemo.withLock({ $0[leaf] }), known.sources == ordered, known.changes == changes {
                kept[leaf] = known; result += known.places
                continue
            }
            let made = try readPlaces(HandwritingInventory(sources: ordered, changes: changes), library: library)
            #if DEBUG
            journalDaysDecoded += 1
            #endif
            kept[leaf] = (ordered, changes, made); result += made
        }
        // The days no longer held go with this.
        let held = kept
        journalMemo.withLock { $0 = held }
        return result
    }

    private static func studyPlaces(_ inventory: HandwritingInventory, library: Library?) throws -> [HandwritingPlace] {
        // The same writing as last time reads the same: decoding every stroke again is what the iPad
        // spent its CPU on (lane ipad-repair). A chapter arriving by sync moves word ink, so the
        // library's size is part of what it read.
        let inputs = HandwritingReadInputs(inventory), reader = library.map(ObjectIdentifier.init)
        let chapters = library?.books().reduce(0) { $0 + $1.chapters } ?? 0
        if let known = placesMemo.withLock({ $0?.inputs == inputs && $0?.reader == reader && $0?.chapters == chapters ? $0?.places : nil }) { return known }
        let made = try readPlaces(inventory, library: library)
        placesMemo.withLock { $0 = (inputs, reader, chapters, made) }
        return made
    }
    private static let placesMemo = OSAllocatedUnfairLock<(inputs: HandwritingReadInputs, reader: ObjectIdentifier?, chapters: Int, places: [HandwritingPlace])?>(uncheckedState: nil)

    private static func readPlaces(_ inventory: HandwritingInventory, library: Library?) throws -> [HandwritingPlace] {
        let sources = Dictionary(inventory.sources.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a }).values.sorted { $0.uid < $1.uid }
        let decoded = try sources.map { s -> WritingRule.Piece in
            try Task.checkCancellation()
            guard (try? JSONSerialization.jsonObject(with: s.elements)) is [[String: Any]] else { throw Failure.invalidElements }
            return WritingRule.Piece(uid: s.uid, elements: WritingElement.decode(s.elements),
                replaces: (try? JSONDecoder().decode([String: [String]].self, from: Data(s.replaces.utf8))) ?? [:],
                createdAt: s.created, noteUID: s.note)
        }
        let byUID = Dictionary(decoded.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let replacements = decoded.reduce(into: [String: [String]]()) { graph, p in for (id, old) in p.replaces { graph[id, default: []] += old } }
        // All word ink at a verse is one reading surface, even when each lift made a new placeUID.
        func key(_ s: HandwritingSourceSnapshot) -> String {
            if s.kind == "words" { return "words|\(s.resource)|\(s.book)|\(s.chapter)|\(s.verse)" }
            return s.place + "|" + (s.page ?? "")
        }
        var allowedPages: [String: Set<String>] = [:]
        for (leaf, rows) in Dictionary(grouping: sources.filter { $0.kind == "leaf" || $0.kind == "sermon" }, by: \.place) {
            let pages = Dictionary(grouping: rows, by: { $0.page ?? "" })
            let supported = pages.filter { !$0.key.isEmpty && $0.value.allSatisfy { $0.geometry == nil || WritingLeaves.Geometry.read($0.geometry) != nil } }
            var parents: [String: String] = [:]
            for (page, values) in supported {
                for value in values.sorted(by: { ($0.created, $0.uid) < ($1.created, $1.uid) }) {
                    if let parent = WritingLeaves.Geometry.read(value.geometry)?.continuationOf { parents[page] = parent }
                }
            }
            allowedPages[leaf] = Set(WritingLeaves.orderedPages(supported.keys.sorted(), parents: parents))
        }
        let grouped = Dictionary(grouping: sources.filter { s in
            s.pageVisible && (s.kind != "leaf" && s.kind != "sermon" || allowedPages[s.place]?.contains(s.page ?? "") == true)
        }, by: key)
        let readInputs = HandwritingReadInputs(inventory)
        var result: [HandwritingPlace] = []
        for (id, rows) in grouped.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let ordered = rows.sorted { ($0.created, $0.uid) < ($1.created, $1.uid) }
            guard var first = ordered.last else { continue }
            first.testament = library?.books().first(where: { $0.name == first.book })?.testament ?? first.testament
            let mine = ordered.compactMap { byUID[$0.uid] }
            // A leaf's rule spans its pages before the page is selected.
            let rulePieces = (first.kind == "leaf" || first.kind == "sermon") ? sources.filter { $0.place == first.place }.compactMap { byUID[$0.uid] } : mine
            let visible = WritingRule.shown(pieces: rulePieces, changes: inventory.changes, eraseSources: decoded, ancestrySources: inventory.ancestry)
            let ownIDs = Set(mine.flatMap { $0.elements.map(\.id) })
            let shown = visible.filter { ownIDs.contains($0.id) }
            let geometry = ordered.compactMap { WritingLeaves.Geometry.read($0.geometry) }.last
            var drawing = geometry?.drawing ?? DrawingData(height: 1000, paper: "plain", strokes: [])
            var boxes: [String: CGRect] = [:], renderedBoxes: [String: CGRect] = [:], owners: [String: String] = [:]
            var addedIDs = Set<String>()
            for source in ordered {
                guard let piece = byUID[source.uid] else { continue }
                for element in piece.elements where ownIDs.contains(element.id) && shown.contains(where: { $0.id == element.id }) {
                    guard addedIDs.insert(element.id).inserted else { continue }
                    owners[element.id] = source.uid
                    if source.space == "word-em", element.kind == "stroke" {
                        guard let ink = element.value(InkStroke.self) else { throw Failure.invalidElements }
                        let local = ink.drawn(origin: .zero, em: 18)
                        boxes[element.id] = DrawingPreview.bounds(of: local)
                        let origin = wordOrigin(source, library: library)
                        let stroke = ink.drawn(origin: origin, em: 18)
                        drawing.strokes.append(stroke); if stroke.tool != "marker" { renderedBoxes[element.id] = DrawingPreview.bounds(of: stroke) }
                    } else if element.kind == "stroke" {
                        guard let stroke = element.value(DrawingData.Stroke.self) else { throw Failure.invalidElements }
                        boxes[element.id] = DrawingPreview.bounds(of: stroke); if stroke.tool != "marker" { renderedBoxes[element.id] = boxes[element.id] }; drawing.strokes.append(stroke)
                    }
                }
            }
            if let bounds = HandwritingReading.penBounds(drawing) {
                guard [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].allSatisfy({ $0.isFinite && abs($0) <= 10_000_000 }) else { throw Failure.invalidElements }
                drawing.width = max(drawing.width, Int(ceil(bounds.maxX + 20)))
                drawing.height = max(drawing.height, Int(ceil(bounds.maxY + 20)))
            }
            let visibleOwners = Set(owners.values)
            if let representative = ordered.last(where: { visibleOwners.contains($0.uid) }) {
                first = representative
                first.testament = library?.books().first(where: { $0.name == first.book })?.testament ?? first.testament
            }
            let placementHash = renderedBoxes.sorted { $0.key < $1.key }.map { id, box in
                id + ":" + WritingRule.json([Double(box.minX), Double(box.minY), Double(box.width), Double(box.height)])
            }
            let hash = WritingRule.contentUID([HandwritingReading.configuration] + shown.map { $0.id + ":" + $0.body }.sorted() + placementHash)
            result.append(HandwritingPlace(id: id, inputHash: hash, source: first, elements: shown, owners: owners,
                drawing: drawing, localBoxes: boxes, renderedBoxes: renderedBoxes, pieceDates: Dictionary(ordered.map { ($0.uid, $0.created) }, uniquingKeysWith: { a, _ in a }), replacements: replacements, readInputs: readInputs))
        }
        return result
    }
    /// A stable reference layout for verse-word ink. Display glows use element-local boxes and
    /// the reader's actual placement, so resizing does not move a search's glow.
    private static func wordOrigin(_ s: HandwritingSourceSnapshot, library: Library?) -> CGPoint {
        guard let text = library?.chapter(s.book, s.chapter)?.verses.first(where: { $0.number == s.verse })?.text else { return .zero }
        let font = CTFontCreateWithName("Palatino" as CFString, 18, nil)
        let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let length = text.utf16.count, target = min(s.offset, max(0, length - 1))
        var at = 0, y = 0.0
        while at < length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, at, 580))
            if target < at + count {
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: at, length: count))
                return CGPoint(x: CTLineGetOffsetForStringIndex(line, target, nil), y: y)
            }
            at += count; y += 25
        }
        return .zero
    }

    /// An unchanged visible element set is a durable hit, including a successful zero-line read.
    /// A failure/cancellation writes no completion marker and can be retried.
    func read(_ place: HandwritingPlace, version: Int = HandwritingReading.version,
              recognize: @Sendable (DrawingData) throws -> [HandwritingReading.Line] = { try HandwritingReading.readForIndex($0) }) throws -> HandwritingPlace {
        try Task.checkCancellation(); try open()
        var known: String?, expectedCount = 0
        try sql("SELECT input_hash,line_count FROM place_reads WHERE place_uid=? AND recognizer_version=?", [place.id, String(version)]) { known = Self.text($0, 0); expectedCount = Int(sqlite3_column_int64($0, 1)) }
        var result = place
        result.recognizedInputHash = place.inputHash; result.recognizedVersion = version
        if known == place.inputHash {
            var valid = true
            try sql("SELECT payload FROM lines WHERE place_uid=? ORDER BY line_number", [place.id]) { r in
                if let line = try? JSONDecoder().decode(IndexedHandwritingLine.self, from: Data(Self.text(r, 0).utf8)) { result.lines.append(line) } else { valid = false }
            }
            if valid && result.lines.count == expectedCount { return result }
            result.lines = []
        }
        let read = try recognize(place.drawing)
        try Task.checkCancellation()
        let elementBoxes = place.renderedBoxes.map { ($0.key, $0.value) }
        result.lines = read.enumerated().compactMap { n, reading in
            let ids = Set(elementBoxes.filter { $0.1.intersects(reading.box.insetBy(dx: -3, dy: -3)) }.map(\.0))
            guard !ids.isEmpty else { return nil }
            let pieces = Set(ids.compactMap { place.owners[$0] }).sorted()
            let written = pieces.compactMap { place.pieceDates[$0]?.timeIntervalSince1970 }.max()
            return IndexedHandwritingLine(id: WritingRule.contentUID([place.id, place.inputHash, String(n)]), reading: reading, elementIDs: ids,
                pieceUIDs: pieces, writtenAt: written, recognizerVersion: version)
        }
        try exec("BEGIN IMMEDIATE")
        do {
            try sql("DELETE FROM line_elements WHERE line_id IN (SELECT id FROM lines WHERE place_uid=?)", [place.id])
            try sql("DELETE FROM lines_fts WHERE id IN (SELECT id FROM lines WHERE place_uid=?)", [place.id])
            try sql("DELETE FROM lines WHERE place_uid=?", [place.id])
            try sql("DELETE FROM place_elements WHERE place_uid=?", [place.id])
            for id in place.shownIDs { try sql("INSERT INTO place_elements VALUES(?,?)", [place.id, id]) }
            for (n, line) in result.lines.enumerated() {
                let b = line.reading
                let payload = String(decoding: try JSONEncoder().encode(line), as: UTF8.self)
                try sql("INSERT INTO lines VALUES(?,?,?,?,?,?,?,?,?,?)", [line.id, place.id, String(n), b.text, NoteFilter.fold(b.text), String(b.x), String(b.y), String(b.width), String(b.height), payload])
                try sql("INSERT INTO lines_fts VALUES(?,?)", [line.id, b.text])
                for e in line.elementIDs { try sql("INSERT INTO line_elements VALUES(?,?)", [line.id, e]) }
            }
            try Task.checkCancellation()
            try sql("INSERT OR REPLACE INTO place_reads VALUES(?,?,?,?,?,?)", [place.id, place.inputHash, "Vision", String(version), String(Date().timeIntervalSince1970), String(result.lines.count)])
            try sql("INSERT OR REPLACE INTO meta VALUES('generation',?)", [UUID().uuidString])
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
        return result
    }

    static func correctionDraft(_ hit: HandwritingHit, inventory: HandwritingInventory) -> HandwritingCorrectionDraft {
        precondition(!Thread.isMainThread)
        let recognized = hit.place.lines.filter { $0.pieceUIDs.contains(hit.pieceUID) }.map { $0.reading.text }.joined(separator: "\n")
        let latest = inventory.corrections.filter { $0.piece == hit.pieceUID }.sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }.first
        let text = latest.map { $0.text.isEmpty ? recognized : $0.text } ?? (hit.corrected ? hit.text : recognized)
        return HandwritingCorrectionDraft(text: text, recognized: recognized)
    }

    static func search(_ places: [HandwritingPlace], inventory: HandwritingInventory, query: String, whereBook: String = "", facet: String = "") -> [HandwritingHit] {
        precondition(!Thread.isMainThread)
        var filter = NoteFilter(); filter.query = query; filter.book = whereBook
        let corrections = inventory.corrections.sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }
        var results: [HandwritingHit] = []
        for place in places {
            let s = place.source
            guard (facet.isEmpty || place.facet == facet), whereBook.isEmpty || (s.resource == StudyBible.id && filter.bookMatches(s.book, testament: s.testament)) else { continue }
            let visible = place.shownIDs
            var direct: [String: HandwritingCorrectionValue] = [:]
            for c in corrections {
                if let piece = c.piece, place.owners.values.contains(piece), direct[piece] == nil { direct[piece] = c }
            }
            // Old page-wide words appear once. An explicit piece correction/reset switches this
            // page to piece-scoped words, so a reset cannot accidentally revive the old page text.
            let legacy = direct.isEmpty && s.page != nil ? corrections.first { c in c.piece == nil && (inventory.legacyRoots[(s.note ?? "") + "|" + c.drawing] ?? inventory.legacyRoots[c.drawing]) == s.page } : nil
            let overrides = Array(direct.values.filter { !$0.text.isEmpty }) + (legacy.map { [$0] } ?? [])
            for fixed in overrides where !fixed.text.isEmpty && !visible.isEmpty {
                let support = fixed.piece.map { piece in Set(place.owners.filter { $0.value == piece }.map(\.key)) } ?? visible
                guard !support.isEmpty else { continue }
                let folded = NoteFilter.fold(fixed.text)
                if filter.terms.allSatisfy({ folded.contains($0) }) {
                    let line = IndexedHandwritingLine(id: place.id + "|correction|" + fixed.uid,
                        reading: .init(text: fixed.text, x: 0, y: 0, width: 0, height: 0), elementIDs: support,
                        pieceUIDs: [fixed.piece ?? s.uid], writtenAt: place.pieceDates[fixed.piece ?? s.uid]?.timeIntervalSince1970)
                    results.append(HandwritingHit(place: place, line: line, text: fixed.text, corrected: true))
                }
            }
            let shadowed = Set(direct.values.filter { !$0.text.isEmpty }.compactMap(\.piece))
            for line in place.lines where !line.elementIDs.isEmpty && line.elementIDs.isSubset(of: visible) && legacy?.text.isEmpty != false && shadowed.isDisjoint(with: line.pieceUIDs) {
                let folded = NoteFilter.fold(line.reading.text)
                guard filter.terms.allSatisfy({ folded.contains($0) }) else { continue }
                results.append(HandwritingHit(place: place, line: line, text: line.reading.text))
            }
        }
        return results.sorted { ($0.writtenAt, $0.id) > ($1.writtenAt, $1.id) }
    }
    static func references(_ hit: HandwritingHit, books: [(name: String, chapters: Int)], choices: [ReferenceChoice.Snapshot]) -> [HandwritingReference] {
        let source = hit.place.source
        guard !hit.corrected, source.resource == StudyBible.id, source.verse > 0, source.chapter > 0, (source.endVerse ?? source.verse) >= source.verse,
              !hit.line.elementIDs.isEmpty, hit.line.elementIDs.isSubset(of: hit.place.shownIDs) else { return [] }
        return References.scan(hit.text, books: books).compactMap { found in
            let p = found.passage
            guard let verse = p.verse, p.endChapter == nil || p.endChapter == p.chapter else { return nil }
            let from = Daily.Passage(book: source.book, chapter: source.chapter, start: source.verse, end: source.endVerse ?? source.verse)
            let to = Daily.Passage(book: p.book, chapter: p.chapter, start: verse, end: p.endVerse ?? verse)
            let reference = to.label
            guard from != to, !ReferenceChoice.denied(reference: reference, elements: hit.line.elementIDs, choices: choices, replacements: hit.place.replacements) else { return nil }
            return HandwritingReference(hit: hit, from: from, to: to, reference: reference)
        }
    }
}
