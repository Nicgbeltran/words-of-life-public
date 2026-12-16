import CryptoKit
import Foundation
import SwiftData

// Writing kept as pieces (lane N2, docs/lanes/n2-writing-pieces.md; foundations 3–5 of
// docs/notes-rewrite.md). What is written at one place in one go is a `WritingPiece`, never changed
// once saved; a removal, or a removal taken back, is a `WritingChange`, never changed either. What a
// place shows is a pure function of its rows (`WritingRule.shown`), so every device holding the same
// rows shows the same page whatever order sync brought them in. Rows are never deleted.

/// What was written at one place in one go (a Pencil lift, a Pen go). Never changed once saved.
@Model
final class WritingPiece {
    // Lane journal-speed: the journal adds a day of pieces every day, each carrying its strokes inline, so a read
    // scoped by session or place walked the whole table (1.1 GB on five years: 0.22 s warm, 5.3 s cold, each time).
    // Indexed, the store answers those reads from the index: a day's rows in 0.1 ms, the journal's count in 3 ms.
    // Local to the store: CloudKit mirrors fields and records, not indexes. `Store.fingerprint` names them, so the
    // build that adds one copies the study before SwiftData migrates it. An index alone leaves the entity's version
    // hash as it was, so a study made before it never migrated and kept walking the table (the five-years seed opened
    // by the indexed build had no index, 2026-12-06): the hash modifier on `sessionUID` changes the hash once, and
    // SwiftData's migration builds the indexes. Change it again only to rebuild them.
    // The session's index carries the note too: whether a row is a journal day's own is then answered from the
    // index alone (`JournalWriting.studyRows`, the journal's count), and a read by session alone still uses it.
    // The uid's: a piece looked for by its uid (a journal day's printed section, at every save of its first page)
    // walked the table, 0.21 s of the screen's thread at each save on five years.
    // The chapter's (lane ipad-2x): whether a sermon could mark a chapter (`sermonMarkCandidates`) is asked at every
    // change to a page, and walked the table each time, 0.2 s and more of the iPad's thread.
    #Index<WritingPiece>([\.sessionUID, \.noteUID], [\.placeUID], [\.sessionUID, \.pageUID], [\.uid], [\.book, \.chapter])

    /// A UUID when written; a migrated piece's is a hash of its whole content.
    var uid: String = ""
    /// "words" (ink on the text), "margin", "room". N3 adds "leaf", N4 "scroll": a device that
    /// doesn't know a kind keeps the piece and exports it, and draws it nowhere (`WritingRule.drawable`).
    var placeKind: String = "words"
    /// What it belongs to: the margin section's or room's `PageWriting.uid`; for ink on the words, the
    /// ink group's uid (a legacy `ScriptureInk.uid`, or a new one per Pen go).
    var placeUID: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var startOffset: Int = 0
    var endOffset: Int = 0
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""
    var sourceHash: String = ""
    /// "word-em" (ems from the anchored word's top left, as ScriptureInk) or "page-ref18"
    /// (DrawingFormat units at 18 pt from the place's top left, as PageWriting). N3 adds others:
    /// an unknown space is kept and drawn nowhere.
    var space: String = "word-em"
    /// JSON list of elements, each with its own `id` (`WritingElement`).
    @Attribute(.externalStorage) var elements: Data = Data()
    /// The note it went into, carried from the legacy record (Writing into; N4 retires it).
    var noteUID: String?
    /// For each of its elements that replaces others (a lasso move, a recolour, edited typed text),
    /// the ids it replaces: {"new id": ["old id", …]}.
    var replacesJSON: String = "{}"
    /// The legacy `ScriptureInk`/`PageWriting`, or earlier-version event, it came from.
    var sourceRecordUID: String?
    /// N3's leaf page and N4's sermon session (attributes later lanes write). N2 never sets them; a
    /// piece that carries either is drawn nowhere here and kept and exported unchanged.
    var pageUID: String?
    /// Immutable page space and optional continuation parent; nil on older pieces.
    var pageGeometryJSON: String?
    /// Frozen first-move coverage; later legacy revisions never change this leaf.
    @Attribute(.allowsCloudEncryption) var leafMoveJSON: String?
    @Attribute(hashModifier: "ipad-2x-indexes") var sessionUID: String?
    var createdAt: Date = Date.now
    /// The device's name; "" on every migrated row.
    var device: String = ""

    init(uid: String = UUID().uuidString.lowercased(), placeKind: String, placeUID: String, anchor: Anchor, space: String,
         elements: [WritingElement], noteUID: String? = nil, replaces: [String: [String]] = [:], sourceRecordUID: String? = nil,
         createdAt: Date = .now, device: String) {
        self.uid = uid
        self.placeKind = placeKind
        self.placeUID = placeUID
        self.resource = anchor.resource
        self.book = anchor.book
        self.chapter = anchor.chapter
        self.start = anchor.start
        self.end = anchor.end
        self.startOffset = anchor.startOffset
        self.endOffset = anchor.endOffset
        self.quote = anchor.quote
        self.contextBefore = anchor.contextBefore
        self.contextAfter = anchor.contextAfter
        self.sourceHash = anchor.sourceHash
        self.space = space
        self.elements = WritingElement.encode(elements)
        self.noteUID = noteUID
        self.replacesJSON = WritingRule.json(replaces)
        self.sourceRecordUID = sourceRecordUID
        self.createdAt = createdAt
        self.device = device
    }

    /// Its elements, decoded once: a piece never changes once saved (keyed by its uid and its bytes'
    /// length too, for a piece still being made, as the archive's import sets them after `init`).
    var elementList: [WritingElement] { PieceElements.read(uid, elements) }
    var replaces: [String: [String]] {
        (try? JSONDecoder().decode([String: [String]].self, from: Data(replacesJSON.utf8))) ?? [:]
    }
}

/// A page's bodies, worked out once: each save compares every stroke on the page with what's kept, and
/// encoding them all again each time froze the writing behind it (0.58 s of a 0.75 s freeze on a page of 450
/// strokes, on every pause, 2026-11-05: "I write and it adds it like 3-4 second later"). Both are functions of
/// the value alone, so what's saved is what would have been worked out.
enum WritingBodies {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var strokes = KeptBodies<DrawingData.Stroke>(half: half)
    nonisolated(unsafe) private static var canvases = KeptBodies<BodyKey>(half: half)  // w1-ink: keyed without hashing whole bodies
    /// What each half of a cache holds: enough for the fullest page the format allows (10,000 strokes),
    /// moved whole. A page asks for two bodies a stroke each time it's saved (the stroke's own and its
    /// canvas form's), and four for one lasso move of everything on it. Too small, every save works the
    /// whole page out again, several times over: at 5,000 bodies emptied whole (the first limit, set
    /// when his fullest page had 442 strokes) a whole-page move on a page of 1,628 worked out 7,910
    /// bodies where 4,715 were new; at 8,000 a half, a stroke added to a page of 5,000 froze it 0.7 s
    /// at the pause that saves it, and on a page of 9,400 for 4 s (the simulator, 2026-11-21). A few
    /// megabytes for a page like his (1,728 strokes); they go when the system is short of memory
    /// (`forget`).
    static let half = 4 * DrawingFormat.maxStrokes
    /// How many bodies have been worked out, not found (the tests count them).
    nonisolated(unsafe) private(set) static var workedOut = 0

    /// Lets every kept body go: each is worked out again when it's next asked for.
    static func forget() {
        lock.lock()
        strokes = KeptBodies(half: half)
        canvases = KeptBodies(half: half)
        lock.unlock()
    }

    static func stroke(_ stroke: DrawingData.Stroke) -> String {
        lock.lock()
        let known = strokes.body(for: stroke)
        lock.unlock()
        if let known { return known }
        let body = WritingElement.make(stroke, kind: "stroke", id: "").body
        lock.lock()
        strokes.keep(body, for: stroke)
        workedOut += 1
        lock.unlock()
        return body
    }

    static func canvas(_ element: WritingElement, _ make: (WritingElement) -> String) -> String {
        let key = BodyKey(element.kind, element.body)  // w1-ink: the same kind and body, hashed on a few bytes
        lock.lock()
        let known = canvases.body(for: key)
        lock.unlock()
        if let known { return known }
        let body = make(element)
        lock.lock()
        canvases.keep(body, for: key)
        workedOut += 1
        lock.unlock()
        return body
    }
}

/// A whole page's bodies, the ones not yet kept worked out side by side (lane ipad-2x): opening a page works out two
/// bodies a stroke in one go, and one thread did it, 0.4 s of the freeze on a page of 5,000 strokes. Each body is a
/// function of its one value, and they're kept in the page's order, so every body given is the one `stroke(_:)` and
/// `canvas(_:_:)` would have given, one at a time.
extension WritingBodies {
    /// Fewer than this and one thread is as quick.
    static let sideBySide = 64

    static func strokes(_ list: [DrawingData.Stroke]) -> [String] {
        var bodies = lookUp(list.count) { strokes.body(for: list[$0]) }
        let missing = bodies.indices.filter { bodies[$0] == nil }
        let made = workOut(missing.count) { WritingElement.make(list[missing[$0]], kind: "stroke", id: "").body }
        lock.lock()
        for (n, i) in missing.enumerated() {
            if let known = strokes.body(for: list[i]) { bodies[i] = known; continue }  // the same stroke, earlier on the page
            strokes.keep(made[n], for: list[i])
            workedOut += 1
            bodies[i] = made[n]
        }
        lock.unlock()
        return bodies.enumerated().map { $0.element ?? WritingElement.make(list[$0.offset], kind: "stroke", id: "").body }
    }

    static func canvases(_ list: [WritingElement], _ make: @Sendable (WritingElement) -> String) -> [String] {
        let keys = list.map { BodyKey($0.kind, $0.body) }
        var bodies = lookUp(list.count) { canvases.body(for: keys[$0]) }
        let missing = bodies.indices.filter { bodies[$0] == nil }
        let made = workOut(missing.count) { make(list[missing[$0]]) }
        lock.lock()
        for (n, i) in missing.enumerated() {
            if let known = canvases.body(for: keys[i]) { bodies[i] = known; continue }
            canvases.keep(made[n], for: keys[i])
            workedOut += 1
            bodies[i] = made[n]
        }
        lock.unlock()
        return bodies.enumerated().map { $0.element ?? list[$0.offset].body }
    }

    /// What's kept for each number below `count`, the lock taken for a run at a time: a worker going through a full
    /// page must not hold up a lift that asks for one stroke.
    private static func lookUp(_ count: Int, _ kept: (Int) -> String?) -> [String?] {
        var found = [String?]()
        found.reserveCapacity(count)
        for first in stride(from: 0, to: count, by: 256) {
            lock.lock()
            for i in first..<min(count, first + 256) { found.append(kept(i)) }
            lock.unlock()
        }
        return found
    }

    /// `make` for each number below `count`, in order; a page's worth shared among the cores, this thread one of them.
    private static func workOut(_ count: Int, _ make: @Sendable (Int) -> String) -> [String] {
        guard count >= sideBySide else { return (0..<count).map(make) }
        ReaderWork.count("bodiesSideBySide")
        let run = 16
        var made = [String](repeating: "", count: count)
        made.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer  // each number is written by one run alone
            DispatchQueue.concurrentPerform(iterations: (count + run - 1) / run) { n in
                autoreleasepool { for i in (n * run)..<min(count, (n + 1) * run) { out[i] = make(i) } }
            }
        }
        return made
    }
}

/// Bodies kept in two halves, the newer filled first. When it's full the older half goes and the newer
/// becomes the older, and a body found in the older half moves to the newer: what was asked for lately
/// stays, and the cache is never emptied whole in the middle of a save.
struct KeptBodies<Key: Hashable> {
    let half: Int
    private var newer: [Key: String] = [:], older: [Key: String] = [:]

    init(half: Int) { self.half = max(1, half) }

    var count: Int { newer.count + older.count }

    mutating func body(for key: Key) -> String? {
        if let body = newer[key] { return body }
        guard let body = older.removeValue(forKey: key) else { return nil }
        keep(body, for: key)
        return body
    }

    mutating func keep(_ body: String, for key: Key) {
        if newer.count >= half, newer[key] == nil {
            older = newer
            newer = [:]
        }
        newer[key] = body
    }
}

enum PieceElements {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: [WritingElement]] = [:]

    static func read(_ uid: String, _ data: Data) -> [WritingElement] {
        let key = uid + "|" + String(data.count)
        lock.lock()
        if let known = cache[key] { lock.unlock(); return known }
        lock.unlock()
        let found = WritingElement.decode(data)
        // A launch's count of what it decoded, and on which thread (LaunchPhases.swift): one ask of its table.
        LaunchPhases.decoded(elements: found.count)
        ReaderWork.count("piecesDecoded")
        lock.lock()
        if cache.count > 20_000 { cache.removeAll() }
        cache[key] = found
        lock.unlock()
        return found
    }
}

/// A removal, or a removal taken back (never changed once saved).
@Model
final class WritingChange {
    #Index<WritingChange>([\.placeUID], [\.uid])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var placeUID: String = ""
    /// "remove"; "history-remove", a removal that hides only the elements it names and isn't carried
    /// to what replaces them (lane N7's Bring Back of a place to a moment: a move made since on a
    /// device not yet synced stays shown); or "restore". An action this build doesn't know is kept
    /// and exported and changes nothing shown (never hides writing).
    var action: String = "remove"
    /// The element ids it removes (a restore leaves it empty).
    var elementIDsJSON: String = "[]"
    /// A restore: the one removal it takes back.
    var undoesUID: String?
    /// A removal made as part of replacing elements with that piece (a move).
    var byPieceUID: String?
    var sourceRecordUID: String?
    var createdAt: Date = Date.now
    var device: String = ""

    init(uid: String = UUID().uuidString.lowercased(), placeUID: String, action: String, elementIDs: [String] = [], undoes: String? = nil,
         byPiece: String? = nil, sourceRecordUID: String? = nil, createdAt: Date = .now, device: String) {
        self.uid = uid
        self.placeUID = placeUID
        self.action = action
        self.elementIDsJSON = WritingRule.json(elementIDs)
        self.undoesUID = undoes
        self.byPieceUID = byPiece
        self.sourceRecordUID = sourceRecordUID
        self.createdAt = createdAt
        self.device = device
    }

    var elementIDs: [String] { (try? JSONDecoder().decode([String].self, from: Data(elementIDsJSON.utf8))) ?? [] }
    /// A standing removal of some kind (Bring Back and the rule take either back with a restore).
    var isRemoval: Bool { WritingRule.removals.contains(action) }
    var isRestore: Bool { action == "restore" }
}

/// One element of a piece: its id, its kind, and what it is exactly as written (the stroke's or
/// box's own fields, kept as JSON so nothing is rounded or reshaped).
struct WritingElement: Equatable, Sendable {
    var id: String
    /// "stroke", "text", "shape", "tape" (others are kept and drawn nowhere).
    var kind: String
    /// The element's own fields (InkStroke, DrawingData.Stroke/Text/Shape/Tape), canonical JSON.
    var body: String

    static func encode(_ list: [WritingElement]) -> Data {
        let rows = list.map { e -> [String: Any] in
            ["id": e.id, "kind": e.kind, "body": (try? JSONSerialization.jsonObject(with: Data(e.body.utf8))) ?? [:]]
        }
        return (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])) ?? Data("[]".utf8)
    }

    static func decode(_ data: Data) -> [WritingElement] {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let kind = row["kind"] as? String, let body = row["body"] else { return nil }
            let text = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return WritingElement(id: id, kind: kind, body: text)
        }
    }

    /// An element made from a Codable value (a stroke as written): its canonical JSON.
    static func make<T: Encodable>(_ value: T, kind: String, id: String = UUID().uuidString.lowercased()) -> WritingElement {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let text = (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return WritingElement(id: id, kind: kind, body: normal(text))
    }

    /// A body as it reads back once saved (`decode`'s form: JSONSerialization, sorted keys), so a
    /// body made here and one read from the study compare equal (JSONEncoder writes some numbers
    /// with other digits).
    static func normal(_ json: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return json }
        return String(data: data, encoding: .utf8) ?? json
    }

    func value<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(T.self, from: Data(body.utf8)) }
}

/// The rule: what a place shows, a pure function of its rows (the pitch's rules 1–3).
enum WritingRule {
    /// Kinds and spaces this build draws. Anything else is kept and exported, and drawn nowhere.
    static let placeKinds: Set<String> = ["words", "margin", "room"]
    static let spaces: Set<String> = ["word-em", "page-ref18"]
    static let elementKinds: Set<String> = ["stroke", "text", "shape", "tape"]
    /// The removal actions this build knows ("history-remove" isn't carried through replacements).
    static let removals: Set<String> = ["remove", "history-remove"]

    static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    /// A piece this build can draw: a kind and space it knows, and no attribute a later lane added.
    static func drawable(_ p: WritingPiece) -> Bool {
        if p.placeKind == "leaf" { return p.space == "drawing-1000" && p.pageUID?.isEmpty == false && (p.pageGeometryJSON == nil || WritingLeaves.Geometry.read(p.pageGeometryJSON) != nil) }
        return placeKinds.contains(p.placeKind) && spaces.contains(p.space) && (p.pageUID == nil || (p.placeKind == "words" && p.sessionUID != nil)) && p.pageGeometryJSON == nil
    }

    /// Known undrawn N3 metadata is not an unreadable page of ink. Unknown rows still block
    /// Bring Back; validate the content-addressed metadata shape before exempting it.
    static func leafMetadata(_ p: WritingPiece) -> Bool {
        guard p.placeKind == "leaf", p.space == "drawing-1000", p.pageUID == nil,
              p.pageGeometryJSON == nil, let note = p.noteUID,
              p.placeUID == (p.sessionUID.map { SermonScroll.leafUID($0) } ?? WritingLeaves.noteUID(note)), p.replaces.isEmpty,
              let raw = (try? JSONSerialization.jsonObject(with: p.elements)) as? [[String: Any]], raw.count == p.elementList.count else { return false }
        if p.sourceRecordUID == "leaf-moved/" + note {
            return raw.isEmpty && LeafMoveSnapshot.completionNote(p) == note
        }
        return p.sourceRecordUID == "leaf-copy-seed/" + note && !raw.isEmpty &&
            p.uid == contentUID(["leaf-copy-seed", note] + p.elementList.map(\.id).sorted())
    }

    /// The rows as plain values, for the rule (and its property test) away from SwiftData.
    struct Piece: Equatable, Sendable {
        var uid: String
        var elements: [WritingElement]
        var replaces: [String: [String]]
        var createdAt: Date
        var noteUID: String? = nil
        /// Only the first elements of a proved legacy copy, never every migrated element.
        var copiedIDs: Set<String> = []
        var placeUID: String? = nil
    }

    struct Change: Equatable, Sendable {
        var uid: String
        var remove: Bool
        var elementIDs: [String]
        var undoes: String?
        var byPiece: String?
        var sourceRecordUID: String? = nil
        /// A removal carried to what replaces its elements (false: "history-remove").
        var carries = true
    }

    /// The elements a place shows, in the order they were written (piece by `createdAt`, then
    /// `uid`; within a piece, as written). Rows of one uid are one (the first kept).
    /// 1. An element shows when a piece added it and every removal naming it is taken back.
    /// 2. An element that replaces others also hides when one it replaces is erased (a standing
    ///    removal not made by a move, nor a "history-remove") or is itself hidden by this rule,
    ///    through any chain.
    static func shown(pieces: [Piece], changes: [Change], eraseSources: [Piece] = [], ancestrySources: [Piece] = []) -> [WritingElement] {
        shown(pieces: pieces, changes: changes, ancestrySources: ancestrySources,
              copied: { copiedIDs(pieces: $0, sources: eraseSources, ancestrySources: ancestrySources) },
              erasedOutside: { erasedBodies(pieces: eraseSources, changes: changes, excludingNote: $0) })
    }

    /// The same rule with the study-wide inputs worked out once (`Sources`, its changes and erase
    /// sources). `pieces` must be among `sources.pieces` (a leaf's, or the sermons', taken from the same
    /// reading), so each of their elements' owners is already in `sources.owners`.
    static func shown(pieces: [Piece], sources: Sources, ancestrySources: [Piece] = []) -> [WritingElement] {
        shown(pieces: pieces, changes: sources.changes, ancestrySources: ancestrySources,
              copied: { copiedIDs(pieces: $0, owners: sources.owners, ancestrySources: ancestrySources) },
              erasedOutside: { sources.erasedBodies(excludingNote: $0) })
    }

    /// Runs `work` on its own thread with the Mac main thread's 8 MB of stack: the rule follows a stroke's chain of
    /// replacements by recursion, and a worker's 512 KB would run out where the main thread didn't (its data-safety review).
    static func onDeepStack<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in
            let thread = Thread { done.resume(returning: work()) }
            thread.stackSize = 8 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// The same rule from `Sources.values`, for a worker: nothing here is a SwiftData row (lane speed-audit-15).
    static func shown(pieces: [Piece], values: SourceValues, ancestrySources: [Piece] = []) -> [WritingElement] {
        shown(pieces: pieces, changes: values.changes, ancestrySources: ancestrySources,
              copied: { copiedIDs(pieces: $0, owners: values.owners, ancestrySources: ancestrySources) },
              erasedOutside: { erasedBodies(pieces: values.pieces, changes: values.changes, excludingNote: $0) })
    }

    private static func shown(pieces: [Piece], changes: [Change], ancestrySources: [Piece],
                              copied workOutCopied: ([Piece]) -> Set<String>, erasedOutside: (String?) -> Set<String>) -> [WritingElement] {
        var pieceByUID: [String: Piece] = [:]
        for p in pieces where pieceByUID[p.uid] == nil { pieceByUID[p.uid] = p }
        var changeByUID: [String: Change] = [:]
        for c in changes where changeByUID[c.uid] == nil { changeByUID[c.uid] = c }
        let undone = Set(changeByUID.values.filter { !$0.remove }.compactMap(\.undoes))
        var removed = Set<String>(), erased = Set<String>(), standing = Set<String>()
        for c in changeByUID.values where c.remove && !undone.contains(c.uid) {
            removed.formUnion(c.elementIDs)
            if c.byPiece == nil && c.carries {
                erased.formUnion(c.elementIDs)
                if c.sourceRecordUID == nil { standing.formUnion(c.elementIDs) }
            }
        }
        var replaced: [String: [String]] = [:]
        for p in Array(pieceByUID.values) + ancestrySources { for (new, old) in p.replaces { replaced[new, default: []] += old } }
        let ordered = pieceByUID.values.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        // A copied original is an erase root for every later version, not just a filtered body.
        // Replay supplies identities whose bodies migration withheld; they never become additions.
        let copied = workOutCopied(ordered)
        var globalErases: [String: Set<String>] = [:], excluded = Set<String>()
        for p in ordered + ancestrySources where p.elements.contains(where: { copied.contains($0.id) }) {
            let note = p.noteUID ?? ""
            if globalErases[note] == nil {
                globalErases[note] = erasedOutside(p.noteUID)
            }
            excluded.formUnion(p.elements.filter { copied.contains($0.id) && globalErases[note]?.contains($0.body) == true }.map(\.id))
        }
        let localIDs = Set((ordered + ancestrySources).flatMap { $0.elements.map(\.id) })
        var memo: [String: Bool] = [:]
        func hiddenByChain(_ id: String, _ seen: Set<String> = []) -> Bool {
            if excluded.contains(id) { return true }
            if let known = memo[id] { return known }
            guard !seen.contains(id) else { return false }
            let hidden = (replaced[id] ?? []).contains { old in (localIDs.contains(old) ? erased : standing).contains(old) || hiddenByChain(old, seen.union([id])) }
            memo[id] = hidden
            return hidden
        }
        var seenElement = Set<String>()
        var out: [WritingElement] = []
        for p in ordered {
            for e in p.elements where seenElement.insert(e.id).inserted {
                if removed.contains(e.id) || hiddenByChain(e.id) { continue }
                out.append(e)
            }
        }
        return out
    }

    static func piece(_ p: WritingPiece) -> Piece {
        Piece(uid: p.uid, elements: p.elementList, replaces: p.replaces, createdAt: p.createdAt, noteUID: p.noteUID, placeUID: p.placeUID)
    }

    /// A shared immutable Drawing proves a legacy copy (supplied as ancestry); a leaf-only copy
    /// instead records real foreign source IDs in its replacement edges. Equal bodies alone prove
    /// neither. Later local replacements inherit exclusion through hiddenByChain, not by body.
    static func copiedIDs(pieces: [Piece], sources: [Piece], ancestrySources: [Piece] = []) -> Set<String> {
        copiedIDs(pieces: pieces, owners: owners(of: sources + pieces), ancestrySources: ancestrySources)
    }

    /// Whose each element is: the notes and places of every piece holding it.
    struct Owner: Hashable, Sendable { var note: String?; var place: String? }
    static func owners(of pieces: [Piece], into start: [String: Set<Owner>] = [:]) -> [String: Set<Owner>] {
        var owners = start
        addOwners(of: pieces, to: &owners)
        return owners
    }
    static func addOwners(of pieces: [Piece], to owners: inout [String: Set<Owner>]) {
        for source in pieces {
            for e in source.elements { owners[e.id, default: []].insert(Owner(note: source.noteUID, place: source.placeUID)) }
        }
    }

    static func copiedIDs(pieces: [Piece], owners: [String: Set<Owner>], ancestrySources: [Piece] = []) -> Set<String> {
        var result = Set((pieces + ancestrySources).flatMap { $0.copiedIDs })
        for p in pieces {
            for e in p.elements where (p.replaces[e.id] ?? []).contains(where: { old in
                // A shared sermon leaf keeps legacy note owners on migrated pieces but has
                // no single note owner for later edits. Those local edges are not copies.
                owners[old]?.contains(where: { $0.note != p.noteUID && ($0.place == nil || p.placeUID == nil || $0.place != p.placeUID) }) == true
            }) { result.insert(e.id) }
        }
        return result
    }

    static func change(_ c: WritingChange) -> Change {
        // An action this build doesn't know neither removes nor restores anything (a later lane's).
        guard c.isRemoval || c.isRestore else { return Change(uid: c.uid, remove: false, elementIDs: [], undoes: nil) }
        return Change(uid: c.uid, remove: c.isRemoval, elementIDs: c.isRemoval ? c.elementIDs : [], undoes: c.isRestore ? c.undoesUID : nil,
                      byPiece: c.byPieceUID, sourceRecordUID: c.sourceRecordUID, carries: c.action != "history-remove")
    }

    /// Every accepted piece in the study as the rule reads it (`rows`, and `pieces` in the same order),
    /// with what the rule works out from all of them for any one place: whose each element is
    /// (`owners`, for `copiedIDs`) and what a standing erase holds outside a note (`erasedElements`).
    /// The same for every leaf until the reading changes. Each leaf's elements converted and walked the
    /// whole study's writing again (every piece's replacements decoded, an owner set per element): about
    /// half of a big leaf's build on his study, where All notes and Today build several (lane speed-audit-11).
    struct SourceValues: Sendable {
        let pieces: [Piece]
        let changes: [Change]
        let owners: [String: Set<Owner>]
    }

    final class Sources {
        /// The inputs alone, as plain values, to work out a leaf's elements away from the main thread.
        var values: SourceValues { SourceValues(pieces: pieces, changes: changes, owners: owners) }
        private(set) var rows: [WritingPiece]
        private(set) var pieces: [Piece]
        private(set) var changes: [Change]
        private(set) var owners: [String: Set<Owner>]
        private var erased: [String?: [WritingElement]] = [:]
        private var bodies: [String?: Set<String>] = [:]
        convenience init(rows: [WritingPiece], changes: [Change]) {
            let pieces = rows.map(WritingRule.piece)
            self.init(rows: rows, pieces: pieces, changes: changes, owners: WritingRule.owners(of: pieces))
        }
        private init(rows: [WritingPiece], pieces: [Piece], changes: [Change], owners: [String: Set<Owner>]) {
            self.rows = rows; self.pieces = pieces; self.changes = changes; self.owners = owners
        }
        /// These sources with rows and changes added at the end, as a patched reading adds them.
        func adding(rows more: [WritingPiece], changes added: [Change]) -> Sources {
            let morePieces = more.map(WritingRule.piece)
            return Sources(rows: rows + more, pieces: pieces + morePieces, changes: changes + added,
                           owners: WritingRule.owners(of: morePieces, into: owners))
        }
        /// `adding`, to new sources that take these ones' storage instead of copying it: only for sources nobody else
        /// holds, which are empty after it. A save's one new row copied every element of the study and freed the copy
        /// before it, on the main thread at each pause in his writing (lane ipad-2x).
        static func grown(_ held: inout Sources?, rows more: [WritingPiece], changes added: [Change]) {
            guard let old = held else { return }
            held = nil
            var last: Sources? = old
            _ = consume old
            guard isKnownUniquelyReferenced(&last), let last else { held = last?.adding(rows: more, changes: added); return }
            ReaderWork.count("ruleSourcesGrownInPlace")
            var rows = last.rows, pieces = last.pieces, changes = last.changes, owners = last.owners
            last.rows = []; last.pieces = []; last.changes = []; last.owners = [:]
            let morePieces = more.map(WritingRule.piece)
            rows += more; pieces += morePieces; changes += added
            WritingRule.addOwners(of: morePieces, to: &owners)
            held = Sources(rows: rows, pieces: pieces, changes: changes, owners: owners)
        }
        /// The rule's pieces for the rows kept, already converted.
        func pieces(where keep: (WritingPiece) -> Bool) -> [Piece] {
            zip(rows, pieces).compactMap { keep($0.0) ? $0.1 : nil }
        }
        func erasedElements(excludingNote note: String?) -> [WritingElement] {
            if let known = erased[note] { return known }
            let made = WritingRule.erasedElements(pieces: pieces, changes: changes, excludingNote: note)
            erased[note] = made
            return made
        }
        func erasedBodies(excludingNote note: String?) -> Set<String> {
            if let known = bodies[note] { return known }
            let made = Set(erasedElements(excludingNote: note).map(\.body))
            bodies[note] = made
            return made
        }
    }

    /// Cross-note legacy copies cannot revive a standing erase, even if that erase arrived later.
    /// Legacy page drops and replacement removals do not participate.
    static func erasedBodies(pieces: [Piece], changes: [Change], excludingNote: String? = nil) -> Set<String> {
        Set(erasedElements(pieces: pieces, changes: changes, excludingNote: excludingNote).map(\.body))
    }

    static func erasedElements(pieces: [Piece], changes: [Change], excludingNote: String? = nil) -> [WritingElement] {
        let undone = Set(changes.filter { !$0.remove }.compactMap(\.undoes))
        let ids = Set(changes.filter { $0.remove && $0.carries && $0.byPiece == nil && $0.sourceRecordUID == nil && !undone.contains($0.uid) }.flatMap(\.elementIDs))
        return pieces.filter { excludingNote == nil || $0.noteUID != excludingNote }.flatMap(\.elements).filter { ids.contains($0.id) }
    }

    /// A content-addressed uid (migrated rows: two devices computing the same state make one row).
    static func contentUID(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\u{1}").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: Lane journal: a journal day's own writing, kept out of the study-wide reads

extension WritingPiece {
    /// A journal day's own writing (lane journal): written on a journal day's page and owned by no note.
    /// (A note's page moved onto a sermon's leaf carries its note; no journal day has one, and if one ever
    /// did it would stay in the study-wide reads, where the index and the rule follow notes.)
    var isJournalDays: Bool { noteUID == nil && JournalDays.isJournal(sessionUID) }
}

/// The two reads of the pieces by whether they are a journal day's own (`WritingPiece.isJournalDays`), as
/// the store answers them. Written on the concrete model, and so that a row with no session is taken by the
/// first test alone: a store's "not (nothing)" is nothing, and would have left every such row out.
enum JournalWriting {
    /// Every piece that is not a journal day's own.
    static func outside() -> Predicate<WritingPiece> {
        let prefix = JournalDays.prefix
        return #Predicate<WritingPiece> {
            $0.sessionUID == nil || $0.noteUID != nil || !($0.sessionUID.flatMap { $0.starts(with: prefix) } == true)
        }
    }

    /// The journal days' own pieces.
    static func inside() -> Predicate<WritingPiece> {
        let prefix = JournalDays.prefix
        return #Predicate<WritingPiece> {
            $0.sessionUID != nil && $0.noteUID == nil && $0.sessionUID.flatMap { $0.starts(with: prefix) } == true
        }
    }

    /// Every leaf that is not a journal day's own.
    static func leavesOutside() -> Predicate<WritingLeaf> {
        let prefix = JournalDays.prefix
        return #Predicate<WritingLeaf> {
            $0.sessionUID == nil || !($0.sessionUID.flatMap { $0.starts(with: prefix) } == true)
        }
    }

    /// Every piece that is not a journal day's own, in two reads the index serves (lane journal-speed): the rows'
    /// identifiers, from the index on session and note alone, then those rows by identifier. Read at once, the
    /// store walked every row and its strokes, the journal's 1.1 GB on five years, to find the few that aren't
    /// the journal's: SwiftData wraps "starts with" on an optional in a CASE that no index can search, but SQLite
    /// works it out over the index's own columns without reading a row. Unsaved rows are found as before, and the
    /// rows come in the order they were saved, as the single read gave them (SQLite takes a list of row ids in
    /// order: measured on 20,000 rows). Sorting them by when made instead cost 0.43 s a read on those 20,000, each
    /// comparison reading two of the model's properties: the plain launch's freeze went from 2.3 s to 3.1 s.
    static func studyRows(_ context: ModelContext) throws -> [WritingPiece] {
        let ids = try context.fetchIdentifiers(FetchDescriptor<WritingPiece>(predicate: outside()))
        guard !ids.isEmpty else { return [] }
        return try context.fetch(FetchDescriptor<WritingPiece>(predicate: #Predicate { ids.contains($0.persistentModelID) }))
    }

    /// How many journal days' own pieces the store holds; nil when it couldn't say.
    @MainActor static func count(in context: ModelContext) -> Int? {
        try? context.fetchCount(FetchDescriptor<WritingPiece>(predicate: inside()))
    }

    /// A study-wide read that had to read every row because the store refused the scoped one (the tests
    /// hold this at none: a build whose store can't answer the predicate would otherwise only be slow).
    static func readWhole() {
        ReaderWork.count("journalScopeRefused")
        #if DEBUG
        wholeReads += 1
        #endif
    }
    #if DEBUG
    nonisolated(unsafe) private(set) static var wholeReads = 0
    #endif
}

extension StudyActions {
    /// Every leaf row but a journal day's own (lane journal), as `studyWritingPieces` reads the pieces: for
    /// the readers that go through the study's leaves and can show no journal day (History, the handwriting
    /// inventory's first stage).
    func studyLeafRows() -> [WritingLeaf] {
        do { return try context.fetch(FetchDescriptor<WritingLeaf>(predicate: JournalWriting.leavesOutside())) }
        catch {
            JournalWriting.readWhole()
            return fetch(WritingLeaf.self).filter { !JournalDays.isJournal($0.sessionUID) }
        }
    }
}

extension StudyActions {
    /// A place's pieces; one whose file is missing (DrawingFiles) is left out (reading it would trap):
    /// its strokes don't show, and nothing is removed because of it.
    func writingPieces(place: String) -> [WritingPiece] {
        ReaderWork.count("placePieceFetches")
        let lost = DrawingFiles.missingPieces(in: context)
        return fetch(WritingPiece.self, #Predicate { $0.placeUID == place }).filter { !lost.contains($0.uid) }
    }

    /// Bulk reads for leaf migration and cross-note erases need the same missing-file guard.
    /// Callers that reserve existing UIDs still fetch metadata for every row, including missing ones.
    ///
    /// Every piece but a journal day's own (lane journal, `JournalWriting`): he writes in the journal every
    /// day, so its pieces soon outnumber the rest of the study many times over, and this is the read behind
    /// the leaf index, the launch's reading steps, the rule's study-wide sources and the sermon marks. None
    /// of them can need one: a journal day's piece has no note and no migration source, so the index says
    /// nothing about it; it replaces only elements of its own page, so no other place's rule follows it; and
    /// a journal day marks no chapter. Its page is read from its own rows (`leafElements`).
    func readableWritingPieces() -> [WritingPiece] {
        // Named in the stall it runs in, and counted (lane ipad-freezes): asked once per handwritten note, it was
        // the iPad's 3 s freeze after a change, and no row said so.
        ReaderWork.count("everyPieceFetches")
        return TimingWork.span(.writingPieces) {
            let lost = DrawingFiles.missingPieces(in: context)
            return studyWritingPieces().filter { !lost.contains($0.uid) }
        }
    }

    /// Every piece row but a journal day's own, missing files included. The store leaves the journal's out
    /// (`JournalWriting.studyRows`); should it refuse that read, every row is read and the journal's left out
    /// here: slower, never fewer rows.
    func studyWritingPieces() -> [WritingPiece] {
        do { return try JournalWriting.studyRows(context) }
        catch {
            JournalWriting.readWhole()
            return fetch(WritingPiece.self).filter { !$0.isJournalDays }
        }
    }

    func writingChanges(place: String) -> [WritingChange] {
        fetch(WritingChange.self, #Predicate { $0.placeUID == place })
    }

    /// What a place shows from its pieces: drawable pieces only (unknown kinds, spaces or later
    /// lanes' attributes kept and drawn nowhere), through the rule.
    func shownElements(place: String) -> [WritingElement] {
        let pieces = writingPieces(place: place).filter(WritingRule.drawable).map(WritingRule.piece)
        return WritingRule.shown(pieces: pieces, changes: writingChanges(place: place).map(WritingRule.change))
    }

    /// Adds a piece (a Pencil lift, a Pen go): never changes one.
    @discardableResult
    func addPiece(placeKind: String, place: String, anchor: Anchor, space: String, elements: [WritingElement], noteUID: String? = nil,
                  replaces: [String: [String]] = [:]) throws -> WritingPiece {
        try requireHistoryNow()

        let piece = WritingPiece(placeKind: placeKind, placeUID: place, anchor: anchor, space: space, elements: elements, noteUID: noteUID,
                                 replaces: replaces, device: device)
        context.insert(piece)
        log("writing-piece-added", piece.uid, "\(placeKind) \(anchor.reference)")
        try context.save()
        return piece
    }

    /// Removes elements (the eraser, or the old side of a move with `byPiece`).
    @discardableResult
    /// `onlyThese`: a "history-remove", hiding only these elements and nothing that replaces them
    /// (Bring Back of a place to a moment, lane N7).
    func removeElements(_ ids: [String], place: String, byPiece: String? = nil, onlyThese: Bool = false, saving: Bool = true) throws -> WritingChange? {
        try requireHistoryNow()

        guard !ids.isEmpty else { return nil }
        let change = WritingChange(placeUID: place, action: onlyThese ? "history-remove" : "remove", elementIDs: ids, byPiece: byPiece, device: device)
        context.insert(change)
        log("writing-removed", change.uid, "\(ids.count) at \(place)")
        // A grouped action stages its rows and receipt before its single save.
        if saving { try context.save() }
        return change
    }

    /// Takes a removal back (Undo, Bring Back): another row naming it.
    @discardableResult
    func restoreElements(undoing removal: String, place: String) throws -> WritingChange {
        try requireHistoryNow()

        let change = WritingChange(placeUID: place, action: "restore", undoes: removal, device: device)
        context.insert(change)
        log("writing-restored", change.uid, removal)
        try context.save()
        return change
    }
}
