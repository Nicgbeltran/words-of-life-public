import Foundation
import SwiftData
import CryptoKit
import CoreData

enum LeafMigration {
    struct Revision: Equatable, Sendable {
        var uid: String; var parents: [String]; var body: String; var at: Date
    }
    struct Page: Equatable, Sendable {
        var root: String; var drawingUID: String; var bytes: Data
        var drawing: DrawingData { (try? DrawingFormat.decode(bytes)) ?? DrawingData(height: 100, paper: "plain", strokes: []) }
    }
    struct Added: Equatable, Sendable { var pageUID: String; var element: WritingElement }
    struct Step: Equatable, Sendable {
        var uid: String; var at: Date; var ancestors: Set<String>
        var added: [Added]; var removed: Set<String>; var returned: Set<String>
    }
    struct Replay: Equatable, Sendable {
        var held: String? = nil
        var roots: [String: String] = [:]
        var pagesByRevision: [String: [Page]] = [:]
        /// The latest ancestral drawing space for each lineage, including pages whose links
        /// this revision dropped. Derived during replay; never stored as page order or ink.
        var retainedPagesByRevision: [String: [Page]] = [:]
        var steps: [Step] = []
        /// Prepared with replay, never by replaying/decoding other notes on a read/list path.
        var contentsByDrawing: [String: [String: Int]] = [:]
        var elementsByDrawing: [String: [WritingElement]] = [:]
        var firstElements: [String: [WritingElement]] = [:]
        var coveredRevisions: [String: Revision] = [:]
        var complete: Bool { held == nil }
        func covers(_ rows: [Revision]) -> Bool {
            let groups = Dictionary(grouping: rows, by: \.uid)
            return groups.count == coveredRevisions.count && groups.allSatisfy { uid, copies in
                copies.allSatisfy { $0 == coveredRevisions[uid] }
            }
        }
    }
    struct Input: Sendable {
        var uid: String; var revisions: [Revision]; var bytes: [String: Data]
        var problem: String? = nil
        var signature: String {
            let rows = revisions.map { WritingRule.contentUID([$0.uid, $0.body, String($0.at.timeIntervalSinceReferenceDate)] + $0.parents.sorted()) }.sorted()
            let pages = bytes.keys.sorted().map { $0 + ":" + SHA256.hash(data: bytes[$0]!).map { String(format: "%02x", $0) }.joined() }
            return WritingRule.contentUID([problem ?? ""] + rows + pages)
        }
    }

    static func elements(_ drawing: DrawingData, note: String, root: String) -> [WritingElement] {
        var seen: [String: Int] = [:]
        return WritingLeaves.elements(drawing).map { item in
            let count = seen[item.body, default: 0]; seen[item.body] = count + 1
            return WritingElement(id: "L-" + WritingRule.contentUID([note, root, String(count), item.body]), kind: item.kind, body: item.body)
        }
    }

    /// Topological replay; no parent arrival, missing file, or ambiguous lineage is read as an erase.
    static func replay(_ input: Input) -> Replay {
        if let reason = input.problem { return Replay(held: reason) }
        if Dictionary(grouping: input.revisions, by: \.uid).values.contains(where: { copies in copies.contains { $0 != copies[0] } }) {
            return Replay(held: "Copies of a legacy revision disagree")
        }
        let rows = Dictionary(input.revisions.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var result = Replay(coveredRevisions: rows), waiting = Set(rows.keys), moved = true
        let decoded = input.bytes.compactMapValues { try? DrawingFormat.decode($0) }
        result.contentsByDrawing = decoded.mapValues { Dictionary(grouping: WritingLeaves.elements($0), by: \.body).mapValues(\.count) }
        var sets: [String: [String: Set<String>]] = [:], ever: [String: Set<String>] = [:], past: [String: Set<String>] = [:]
        func skeleton(_ body: String) -> String {
            DrawingFormat.references(in: body).reduce(body) { DrawingFormat.replacing($1, with: "_page_", in: $0) }
        }
        while moved {
            moved = false
            let ready = waiting.compactMap { rows[$0] }.filter { r in r.parents.allSatisfy { result.pagesByRevision[$0] != nil } }
                .sorted { ($0.at, $0.uid) < ($1.at, $1.uid) }
            for revision in ready {
                let refs = DrawingFormat.references(in: revision.body)
                guard refs.allSatisfy({ decoded[$0] != nil }) else { result.held = "A handwritten page has not arrived"; continue }
                var ancestors = Set<String>(), visit = revision.parents
                while let id = visit.popLast() {
                    if ancestors.insert(id).inserted { visit += rows[id]?.parents ?? [] }
                }
                var candidates: [String: [(revision: String, page: Page)]] = [:]
                for ancestor in ancestors.sorted() { for page in result.pagesByRevision[ancestor] ?? [] {
                    candidates[page.root, default: []].append((ancestor, page))
                } }
                // "Last" is ancestry, never wall-clock order. Concurrent last contents have no
                // recorded winner; if fallback needs that lineage and they differ, hold the note.
                let lastContent = candidates.mapValues { pages in pages.filter { candidate in
                    !pages.contains { $0.revision != candidate.revision && past[$0.revision]?.contains(candidate.revision) == true }
                } }
                let parentPages = revision.parents.flatMap { result.pagesByRevision[$0] ?? [] }
                let surviving = Set(parentPages.filter { refs.contains($0.drawingUID) }.map(\.root))
                var roots = result.roots, failed = false
                for uid in refs where roots[uid] == nil {
                    var predecessors = Set<String>()
                    for parent in revision.parents.compactMap({ rows[$0] }) where skeleton(parent.body) == skeleton(revision.body) {
                        let old = DrawingFormat.references(in: parent.body)
                        if let index = refs.firstIndex(of: uid), index < old.count, let root = roots[old[index]] { predecessors.insert(root) }
                    }
                    if predecessors.count > 1 { result.held = "Parent revisions disagree about a page's lineage"; failed = true; break }
                    if let root = predecessors.first { roots[uid] = root; continue }
                    // Approved rule 3: compare the last content of dropped lineages, counting
                    // canonical element occurrences; a positive tie holds the whole note.
                    let newBodies = Dictionary(grouping: WritingLeaves.elements(decoded[uid]!), by: \.body).mapValues(\.count)
                    var scores: [String: Int] = [:]
                    for (root, candidates) in lastContent where !surviving.contains(root) {
                        let contents = candidates.map { Dictionary(grouping: WritingLeaves.elements($0.page.drawing), by: \.body).mapValues(\.count) }
                        guard let oldBodies = contents.first else { continue }
                        guard contents.allSatisfy({ $0 == oldBodies }) else {
                            result.held = "A dropped lineage has conflicting last content on concurrent branches"; failed = true; break
                        }
                        scores[root] = newBodies.reduce(0) { $0 + min($1.value, oldBodies[$1.key] ?? 0) }
                    }
                    if failed { break }
                    let highest = scores.values.max() ?? 0
                    let matches = scores.filter { $0.value == highest && highest > 0 }.map(\.key)
                    if matches.count > 1 { result.held = "Dropped pages tie for a handwritten page's lineage"; failed = true; break }
                    roots[uid] = matches.first ?? uid
                }
                guard !failed else { continue }
                let pages = refs.map { Page(root: roots[$0]!, drawingUID: $0, bytes: input.bytes[$0]!) }
                guard Set(pages.map(\.root)).count == pages.count else {
                    result.held = "Two current pages resolve to the same lineage"; continue
                }
                var retained = pages
                let currentRoots = Set(pages.map(\.root))
                for root in lastContent.keys.sorted() where !currentRoots.contains(root) {
                    let candidates = lastContent[root]!, drawings = candidates.map { $0.page.drawing }
                    guard let first = drawings.first else { continue }
                    guard drawings.allSatisfy({ $0.width == first.width && $0.height == first.height && $0.paper == first.paper }) else {
                        result.held = "A dropped lineage has conflicting last drawing spaces on concurrent branches"; failed = true; break
                    }
                    // Geometry agrees across the frontier. Ink still comes only from pieces.
                    retained.append(candidates[0].page)
                }
                guard !failed else { continue }
                var before: [String: Set<String>] = [:], after: [String: Set<String>] = [:]
                for parent in revision.parents { for (root, ids) in sets[parent] ?? [:] { before[root, default: []].formUnion(ids) } }
                var current: [Added] = []
                for page in pages { for e in elements(page.drawing, note: input.uid, root: page.root) {
                    after[page.root, default: []].insert(e.id); current.append(Added(pageUID: page.root, element: e))
                } }
                for page in pages { result.elementsByDrawing[page.drawingUID] = current.filter { $0.pageUID == page.root }.map(\.element) }
                if revision.parents.isEmpty {
                    for page in pages { result.firstElements[page.drawingUID] = current.filter { $0.pageUID == page.root }.map(\.element) }
                }
                let known = revision.parents.reduce(into: Set<String>()) { $0.formUnion(ever[$1] ?? []) }
                var added = Set<String>(), removed = Set<String>(), returned = Set<String>()
                for root in Set(before.keys).union(after.keys) {
                    let gained = (after[root] ?? []).subtracting(before[root] ?? [])
                    added.formUnion(gained.subtracting(known)); returned.formUnion(gained.intersection(known))
                    removed.formUnion((before[root] ?? []).subtracting(after[root] ?? []))
                }
                // A merge may keep an element one parent dropped and another still shows.
                // Restore that ancestor drop, without calling every unchanged element a return.
                let ancestorDrops = result.steps.filter { ancestors.contains($0.uid) }.reduce(into: Set<String>()) { $0.formUnion($1.removed) }
                returned.formUnion(after.values.reduce(into: Set<String>()) { $0.formUnion($1) }.intersection(ancestorDrops))
                result.steps.append(Step(uid: revision.uid, at: revision.at, ancestors: ancestors,
                    added: current.filter { added.contains($0.element.id) }, removed: removed, returned: returned))
                result.pagesByRevision[revision.uid] = pages; result.roots = roots; sets[revision.uid] = after
                result.retainedPagesByRevision[revision.uid] = retained
                past[revision.uid] = ancestors
                ever[revision.uid] = known.union(after.values.reduce(into: Set<String>()) { $0.formUnion($1) })
                waiting.remove(revision.uid); moved = true
            }
        }
        if !waiting.isEmpty, result.held == nil { result.held = "A parent revision has not arrived, or its graph cannot be recovered" }
        let known = Set(result.steps.flatMap { $0.added.map { $0.element.id } })
        if result.complete && result.steps.contains(where: { !$0.removed.isSubset(of: known) }) {
            result.held = "A dropped element has no recovered page"
        }
        return result
    }

}

/// Immutable coverage and layout captured ONLY when this note first moves.
struct LeafMoveSnapshot: Codable, Sendable {
    var revisions: [String: String]
    var roots: [String: String]
    var requiredPieces: [String]
    var pages: [String: [String]]
    var geometries: [String: [String: WritingLeaves.Geometry]]
    var head: String?
    /// Only the parentless first change can establish a copied page. No Drawings needed on read.
    var firstPages: [String: String]
    // Keep unknown snapshot keys in the immutable content address.
    // These are canonical stored bytes, not another source of coverage or mutable state.
    private var encoded: String? = nil
    private enum CodingKeys: String, CodingKey { case revisions, roots, requiredPieces, pages, geometries, head, firstPages }
    static func fingerprint(_ body: String, _ parents: [String]) -> String { WritingRule.contentUID([body] + parents.sorted()) }
    static func pieceUID(note: String, step: String, root: String, elements: [WritingElement]) -> String {
        WritingRule.contentUID(["leaf-piece",note,step,root] + elements.map(\.id).sorted())
    }
    init(_ replay: LeafMigration.Replay, note: String, excluded: Set<String>) {
        revisions = replay.coveredRevisions.mapValues { Self.fingerprint($0.body, $0.parents) }
        roots = replay.roots
        firstPages = Dictionary(replay.coveredRevisions.values.filter { $0.parents.isEmpty }.flatMap { revision in
            DrawingFormat.references(in: revision.body).map { ($0, revision.uid) }
        }, uniquingKeysWith: { a, b in min(a,b) })
        var required = Set<String>()
        for step in replay.steps {
            for source in replay.pagesByRevision[step.uid] ?? [] {
                let elements = step.added.filter { $0.pageUID == source.root && !excluded.contains($0.element.id) }.map(\.element)
                required.insert(Self.pieceUID(note:note,step:step.uid,root:source.root,elements:elements))
            }
        }
        requiredPieces = required.sorted()
        pages = replay.pagesByRevision.mapValues { $0.map(\.root) }
        geometries = replay.pagesByRevision.mapValues { _ in [:] }
        for (revision, values) in replay.retainedPagesByRevision {
            geometries[revision] = Dictionary(values.map { ($0.root, WritingLeaves.Geometry($0.drawing)) }, uniquingKeysWith: { _, b in b })
        }
        let parents = Set(replay.coveredRevisions.values.flatMap(\.parents))
        head = replay.coveredRevisions.values.filter { !parents.contains($0.uid) }.sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }.first?.uid
    }
    var json: String {
        if let encoded { return encoded }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try! encoder.encode(self), as: UTF8.self)
    }
    func uid(_ note: String) -> String { WritingRule.contentUID(["leaf-moved", note, json]) }
    func precedes(_ other: Self, note: String) -> Bool {
        (revisions.count, uid(note)) < (other.revisions.count, other.uid(note))
    }
    static func completionNote(_ piece: WritingPiece) -> String? {
        guard let note = piece.noteUID, piece.placeKind == "leaf", piece.space == "drawing-1000",
              piece.placeUID == (piece.sessionUID.map { SermonScroll.leafUID($0) } ?? WritingLeaves.noteUID(note)), piece.sourceRecordUID == "leaf-moved/" + note,
              piece.pageUID == nil, piece.pageGeometryJSON == nil,
              read(piece.leafMoveJSON)?.uid(note) == piece.uid else { return nil }
        return note
    }
    /// Page storage is note-keyed on a shared sermon leaf; lineage and migration IDs stay raw.
    func root(of piece: WritingPiece) -> String? {
        guard let page = piece.pageUID, let note = piece.noteUID else { return nil }
        if piece.sessionUID == nil { return page }
        return Set(roots.values).first { SermonScroll.legacyPage(note, $0) == page }
    }
    static func read(_ json: String?) -> Self? {
        guard let json, var value = try? JSONDecoder().decode(Self.self,from:Data(json.utf8)),
              let object = try? JSONSerialization.jsonObject(with:Data(json.utf8)),
              let canonical = try? canonicalJSON(object) else { return nil }
        value.encoded = canonical
        return value
    }
    /// JSONEncoder and Python sort keys lexically; JSONSerialization.sortedKeys sorts digits
    /// numerically (r2 before r10), changing the marker's content address on a cold read.
    /// Keep unknown fields while using the same key order as the writer at every depth.
    private static func canonicalJSON(_ object: Any) throws -> String {
        if let dictionary = object as? [String: Any] {
            return "{" + (try dictionary.keys.sorted().map { key in
                try canonicalJSON(key) + ":" + canonicalJSON(dictionary[key]!)
            }).joined(separator: ",") + "}"
        }
        if let array = object as? [Any] { return "[" + (try array.map(canonicalJSON)).joined(separator: ",") + "]" }
        return String(decoding: try JSONSerialization.data(withJSONObject: object,options:.fragmentsAllowed),as:UTF8.self)
    }
}

/// Value-only replay cache scoped to a container, never shared between scratch and real studies.
@MainActor final class LeafMigrationCache {
    private static var caches: [ObjectIdentifier: LeafMigrationCache] = [:]
    private weak var container: ModelContainer?
    private init(container: ModelContainer) { self.container = container }
    /// What the caches are worked out from. A save of none of these keeps them (a bookmark, a mark,
    /// a reading place): each rebuild reads all the study's writing on the main actor.
    static let reads: Set<String> = ["WritingPiece", "WritingChange", "WritingLeaf", "Note", "NoteRevision", "Drawing",
                                     "ScriptureInk", "PageWriting", "SermonSession", "SermonEntry", "HandwritingCorrection"]
    static func keptThrough(_ names: Set<String>?) -> Bool {
        guard let names else { return false }  // not known: as if everything changed
        return reads.isDisjoint(with: names.map { $0.split(separator: ".").last.map(String.init) ?? $0 })
    }
    /// Moves on at every save, in any context, and at every arrival of writing from elsewhere: the
    /// key for what the app model keeps between redraws (the writing inventory, the open note's
    /// pages, the lists; lane speed-audit). A save made without the model's `changed()` or
    /// `pageChanged` (an op, a test, a background context) is never served a kept value: a kept
    /// page or inventory showing or hiding writing after a removal, a restore or new writing is a
    /// data-safety failure.
    private(set) static var saves = 0
    /// Saves by entity (the model's name), in any context, for what a kept read follows
    /// (`stamp(of:)`, AppModel.stamp; lane speed-audit-3): a save of what a read doesn't read (a
    /// reading place under Today's questions, a highlight under the mark reader's vocabulary) keeps
    /// it. A save whose entities the notification doesn't name, and an arrival from elsewhere, count
    /// for every read (`unknownSaves`).
    private(set) static var savesByEntity: [String: Int] = [:]
    /// The part of `savesByEntity` made by a stroke kept on the Bible's or a book's page (ink on the words,
    /// a room, a margin section): no note's handwriting changed, so a card's picture of it stands
    /// (AppModel.notePictureStamp). Lane bible-ink-speed: every such stroke had each card read the
    /// study's writing again.
    private(set) static var pageStrokeSaves: [String: Int] = [:]
    private static var keepingPageStroke = false
    /// `save` is the keeping of a stroke on a page, in the main context.
    static func keepingPageStroke<T>(_ save: () throws -> T) rethrows -> T {
        keepingPageStroke = true
        defer { keepingPageStroke = false }
        return try save()
    }
    /// The store's change notices (every local save posts one, and every arrival from elsewhere, of any
    /// kind, edits too): what the archive's paced read follows between its steps (lane speed-audit-7).
    private(set) static var remoteChanges = 0
    private(set) static var unknownSaves = 0
    /// The stamp of a read of these entities (and, with `prefixed`, of every entity saved so far whose
    /// name starts with it): their saves, the unknown ones, and the arrivals this reader hasn't counted yet.
    static func stamp(of entities: [String], prefixed: String? = nil, for context: ModelContext, leavingOutPageStrokes: Bool = false) -> String {
        _ = of(context)
        var names = entities
        if let prefixed { names += savesByEntity.keys.filter { $0.hasPrefix(prefixed) && !entities.contains($0) }.sorted() }
        return names.map { "\($0):\((savesByEntity[$0] ?? 0) - (leavingOutPageStrokes ? pageStrokeSaves[$0] ?? 0 : 0))" }.joined(separator: ",") + "|\(unknownSaves)"
    }
    private static func count(_ names: [String]?) {
        guard let names else { unknownSaves += 1; return }
        for name in names {
            savesByEntity[name, default: 0] += 1
            if keepingPageStroke { pageStrokeSaves[name, default: 0] += 1 }
        }
    }
    nonisolated private static func counted(_ names: Set<String>?) -> [String]? {
        names.map { $0.map { $0.split(separator: ".").last.map(String.init) ?? $0 } }
    }
    /// `saves`, after the arrivals this reader hasn't counted yet (`of`).
    static func saves(for context: ModelContext) -> Int { _ = of(context); return saves }

    private static let observers: [NSObjectProtocol] = [ModelContext.willSave, ModelContext.didSave, .NSPersistentStoreRemoteChange].map { name in
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
            if name == ModelContext.willSave {
                // What the save's notes are, read before it (its models are gone from the context after).
                if Thread.isMainThread { MainActor.assumeIsolated { notePlainness(before: note) } }
            } else if name == ModelContext.didSave {
                // Lane N's count moves at every save, kept or not (what the model keeps between redraws
                // follows it); lane D's settle patches a leaf's own announced save and drops the rest;
                // a save of plain notes (a typed note written, filed or tagged) keeps everything.
                let names = PrayerInvalidation.entities(in: note)
                let plain = plainness(of: note) && !keptThrough(names) && onlyNotes(names)
                let kept = keptThrough(names) || plain
                let rows = savedRows(in: note), counted = counted(names)
                if Thread.isMainThread { MainActor.assumeIsolated { saves += 1; count(counted); if plain { countPlain(rows) } else if !kept { settleAll(names, rows) } } }
                else { DispatchQueue.main.async { saves += 1; count(counted); if plain { countPlain(rows) } else if !kept { settleAll(names, rows) } } }
            } else {
                // Every local save posts this too, naming nothing: only a count that moved is writing
                // that arrived from elsewhere. Rows of these kinds are added, never edited. Counted at the
                // next read, with the reader's own context (`of`): counted here, every container's was
                // read from this notification, a dying one's too, and SwiftData trapped (the gate, 2026-11-03).
                DispatchQueue.main.async { remoteChanges += 1; for cache in caches.values { cache.arrivalsToCheck = true } }
            }
        }
    }
    /// Whether a save touches only notes the kept reads don't follow. Every note's save dropped every
    /// kept read of the writing: on the Mac a typed note's save then rebuilt the leaf index and every
    /// leaf's shown elements and pages for the chapter, Today's questions and the notes list, 3–9 s
    /// (lane speed-audit, the head tour). What the reads do follow of a note: whether it's in the Trash
    /// (`sermonPieceVisible`, a trashed contributor's strokes leave the sermon leaf), and the drawings and
    /// leaves its words refer to (the index's raw pages and ancestry). So a save is plain when no note
    /// or revision is deleted outright, each note's trash state is what the reading was made with, and
    /// no new or changed revision names a drawing or a leaf. Captured at `willSave` on the main actor
    /// only (its models are read there); a save elsewhere is never plain, as before.
    private static let plainLock = NSLock()
    nonisolated(unsafe) private static var plainSaves: [ObjectIdentifier: Bool] = [:]
    nonisolated(unsafe) private static var trashedByContainer: [ObjectIdentifier: Set<String>] = [:]
    private static func notePlainness(before note: Notification) {
        guard let context = note.object as? ModelContext else { return }
        let plain = plainNotes(in: context)
        plainLock.lock(); plainSaves[ObjectIdentifier(context)] = plain; plainLock.unlock()
    }
    private static func plainNotes(in context: ModelContext) -> Bool {
        plainLock.lock(); let trashed = trashedByContainer[ObjectIdentifier(context.container)]; plainLock.unlock()
        guard let trashed else { return false }  // no reading kept: nothing to keep
        if context.deletedModelsArray.contains(where: { $0 is Note || $0 is NoteRevision }) { return false }
        for model in context.insertedModelsArray + context.changedModelsArray {
            if let note = model as? Note {
                if (note.deletedAt != nil) != trashed.contains(note.uid) { return false }
            } else if let revision = model as? NoteRevision {
                if revision.body.contains("leaf:") || !DrawingFormat.references(in: revision.body).isEmpty { return false }
                // A note the index tracks (a moved note's pages, its ancestry): its words are followed.
                if let tracked = caches[ObjectIdentifier(context.container)]?.coverage,
                   tracked.snapshots[revision.noteUID] != nil || !(tracked.raw[revision.noteUID] ?? []).isEmpty { return false }
            }
        }
        return true
    }
    nonisolated private static func plainness(of note: Notification) -> Bool {
        // Captured on the main thread only: a save elsewhere never takes one (a freed context's address
        // can be a new context's).
        guard Thread.isMainThread, let object = note.object else { return false }
        let key = ObjectIdentifier(object as AnyObject)
        plainLock.lock(); defer { plainLock.unlock() }
        return plainSaves.removeValue(forKey: key) ?? false
    }
    /// The save's entities among the reads are notes and their revisions only.
    nonisolated private static func onlyNotes(_ names: Set<String>?) -> Bool {
        guard let names else { return false }
        let touched = reads.intersection(names.map { $0.split(separator: ".").last.map(String.init) ?? $0 })
        return !touched.isEmpty && touched.isSubset(of: ["Note", "NoteRevision"])
    }
    /// A plain save kept: the arrivals check expects its new note and revision rows (every local save
    /// posts the store's remote-change notice too, and a count that moved would read as an arrival).
    private static func countPlain(_ rows: SavedRows?) {
        ReaderWork.count("leafCacheKeptThroughNotes")
        for cache in caches.values where cache.container != nil {
            cache.announced = nil
            cache.announcedSermon = nil
            cache.announcedLeaf = nil
            if let rows, var counts = cache.writingCounts, counts.count == 5 {
                let revDelta = rows.inserted["NoteRevision"]?.count ?? 0
                let noteDelta = rows.inserted["Note"]?.count ?? 0
                if counts[2] >= 0, counts[2] <= Int.max - revDelta { counts[2] += revDelta }
                if counts[3] >= 0, counts[3] <= Int.max - noteDelta { counts[3] += noteDelta }
                cache.writingCounts = counts
            }
        }
    }
    /// The notes in the Trash when the reading was made, for `plainNotes`; gone with the reading.
    func noteTrashed(_ uids: Set<String>, container: ModelContainer) {
        Self.plainLock.lock(); Self.trashedByContainer[ObjectIdentifier(container)] = uids; Self.plainLock.unlock()
    }
    private var writingCounts: [Int]?
    private var arrivalsToCheck = false
    /// The study's writing rows counted for the arrivals check when no build of the index has counted them yet
    /// (lane page-move-freeze: rows the index can't refuse are accepted without building it, `acceptedLeafPieces`).
    /// Uncounted, the first arrivals check after such a save found a count where it had none and dropped
    /// everything kept, the page's own reads with it. A count already held stands: every save and every arrival
    /// is followed from it (`patch`, `countPlain`, `dropIfWritingArrived`).
    func countIfUncounted(_ context: ModelContext) {
        guard writingCounts == nil else { return }
        let counted = countWriting(context)
        writingCounts = counted.counts; journalCounted = counted.journal; trashedCounted = trashedNow(context)
    }
    private func countWriting(_ context: ModelContext) -> (counts: [Int], journal: Int?) {
        // Notes too, and those in the Trash: a note restored elsewhere adds no row of the others, and
        // what a leaf shows follows it.
        // The pieces without a journal day's own (lane journal): the index, the reading and the rule's sources
        // hold none of them, so a day's writing arriving from another device drops none of those (it is
        // counted apart, `journalCounted`, and takes only the journal's own pages with it). Every piece less
        // the journal's, each one count; every piece when the store can't count the journal's apart: then such
        // an arrival drops everything, as it always did.
        func valid(_ n: Int?) -> Int {
            guard let n, n >= 0, n < Int.max / 2 else { return -1 }
            return n
        }
        let every = valid(try? context.fetchCount(FetchDescriptor<WritingPiece>()))
        let journal = every < 0 ? nil : JournalWriting.count(in: context)
        let pieces = journal.map { every - $0 } ?? every
        return ([pieces, valid(try? context.fetchCount(FetchDescriptor<WritingChange>())),
                 valid(try? context.fetchCount(FetchDescriptor<NoteRevision>())), valid(try? context.fetchCount(FetchDescriptor<Note>())),
                 valid(try? context.fetchCount(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt != nil })))], journal)
    }
    /// The notes in the Trash when the rows were counted: a batch from elsewhere that trashes one page and
    /// restores another leaves every count the same, and what a sermon leaf shows follows it.
    private var trashedCounted: Set<String>?
    private func trashedNow(_ context: ModelContext) -> Set<String> {
        Set(((try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt != nil }))) ?? []).map(\.uid))
    }
    private func dropIfWritingArrived(_ context: ModelContext) {
        arrivalsToCheck = false
        let (now, journal) = countWriting(context), trashed = trashedNow(context)
        guard now != writingCounts || trashed != trashedCounted else {
            // Only a journal day's own writing arrived (lane journal): its pages are read again, and nothing
            // of the study's, which holds none of it.
            if journal != journalCounted { journalCounted = journal; dropJournal() }
            return
        }
        writingCounts = now; trashedCounted = trashed; journalCounted = journal
        Self.saves += 1
        Self.unknownSaves += 1  // an arrival: every kept read follows it
        Self.drop(self)
    }
    /// The journal days' own pieces when the rows were last counted (lane journal), apart from `writingCounts`.
    private var journalCounted: Int?
    /// The journal days' leaves with a kept reading here (`shown`, `pages`): what an arrival of a day's
    /// writing alone takes away.
    var journalPlaces: Set<String> = []
    /// The journal days whose own pieces a patched save added, and how many, since the handwriting inventory
    /// last asked (`JournalHandwritingDays`): it reads those days again and no other.
    private(set) var journalWritten: [String: Int] = [:]
    func takeJournalWritten() -> [String: Int] { defer { journalWritten = [:] }; return journalWritten }
    /// A journal day's writing arrived from elsewhere and nothing else did: the journal's kept pages go, the
    /// questions' regions with them (one may be on such a page), and what the app model keeps is asked again.
    /// The index, the reading, the rule's sources and the sermon marks' walk hold no journal day's piece and stay.
    private func dropJournal() {
        ReaderWork.count("leafCacheJournalArrived")
        for place in journalPlaces { shown[place] = nil; pages[place] = nil }
        journalPlaces = []
        flagRegions = [:]
        Self.saves += 1
        Self.unknownSaves += 1
    }
    private static func drop(_ cache: LeafMigrationCache) {
        cache.journalPlaces = []
        cache.coverage = nil; cache.shown = [:]; cache.changes = nil; cache.reading = nil; cache.pages = [:]; cache.drawn = [:]; cache.announced = nil
        cache.everyNote = nil
        cache.sermonVisible = nil
        cache.sermonVisiblePieces = nil
        cache.flagRegions = [:]
        cache.resolvedNotes = nil
        cache.liveMarks = nil
        cache.readDaysMemo = nil
        if let container = cache.container { plainLock.lock(); trashedByContainer[ObjectIdentifier(container)] = nil; plainLock.unlock() }
    }
    private static func invalidateAll() { for cache in caches.values { drop(cache) } }

    /// What a save held, from its notification: rows inserted per entity, and the entities with a row
    /// changed or deleted. Nil when the notification doesn't say.
    struct SavedRows: Sendable { var inserted: [String: Set<PersistentIdentifier>]; var touched: Set<String> }
    nonisolated private static func savedRows(in note: Notification) -> SavedRows? {
        func ids(_ key: ModelContext.NotificationKey) -> [PersistentIdentifier]? {
            let value = note.userInfo?[key] ?? note.userInfo?[key.rawValue]
            if let list = value as? [PersistentIdentifier] { return list }
            if let set = value as? Set<PersistentIdentifier> { return Array(set) }
            return nil
        }
        guard let inserted = ids(.insertedIdentifiers) else { return nil }
        var rows: [String: Set<PersistentIdentifier>] = [:]
        for id in inserted { rows[id.entityName, default: []].insert(id) }
        let touched = Set(((ids(.updatedIdentifiers) ?? []) + (ids(.deletedIdentifiers) ?? [])).map(\.entityName))
        return SavedRows(inserted: rows, touched: touched)
    }
    /// A save landed: each cache is patched for the place whose writer announced it (`announce`), or dropped.
    private static func settleAll(_ names: Set<String>?, _ rows: SavedRows?) {
        for cache in caches.values {
            if let announced = cache.announced, let names, let rows, cache.patches(announced, names: names, rows: rows) { cache.patch(announced) }
            else if let sermon = cache.announcedSermon, let names, let rows, keepsThroughNewSermon(sermon, names: names, rows: rows) {
                ReaderWork.count("leafCacheKeptThroughNewSermon")
            }
            else if let leaf = cache.announcedLeaf, let names, let rows, keepsThroughNewLeaf(leaf, names: names, rows: rows) {
                ReaderWork.count("leafCacheKeptThroughNewLeaf")
            }
            else { drop(cache) }
            cache.announced = nil
            cache.announcedSermon = nil
            cache.announcedLeaf = nil
        }
    }
    /// The save held the announced sermon, newly inserted, and nothing else the caches read, inserted or changed.
    static func keepsThroughNewSermon(_ sermon: SermonSession, names: Set<String>, rows: SavedRows) -> Bool {
        let read = Set(names.map { $0.split(separator: ".").last.map(String.init) ?? $0 }).intersection(reads)
        guard read == ["SermonSession"], rows.touched.isDisjoint(with: reads) else { return false }
        return rows.inserted.filter { reads.contains($0.key) } == ["SermonSession": [sermon.persistentModelID]]
    }
    /// The save held the announced leaf, newly inserted, and of the other kinds the caches read nothing inserted,
    /// changed or deleted (lane ipad-2x). Its own history rows are none of those kinds. A fresh leaf with no note,
    /// sermon or board has no writing yet and is in no reading kept here: its pieces are read by its place when they
    /// come. Its own new leaf dropped the index and the study-wide reading, and the box opening on it built both
    /// again on the main thread: 2.7-3.6 s at each New Leaf After on his iPad (0.180.0's timing log, 2026-12-12).
    static func keepsThroughNewLeaf(_ leaf: WritingLeaf, names: Set<String>, rows: SavedRows) -> Bool {
        let read = Set(names.map { $0.split(separator: ".").last.map(String.init) ?? $0 }).intersection(reads)
        guard read == ["WritingLeaf"], rows.touched.isDisjoint(with: reads),
              rows.inserted.filter({ reads.contains($0.key) }) == ["WritingLeaf": [leaf.persistentModelID]] else { return false }
        // Read only once the row is known to be saved: a leaf whose save failed and was rolled back has no fields to read.
        return leaf.noteUID == nil && leaf.sessionUID == nil && leaf.boardUID == nil
    }

    /// A save of one place's own new writing rows, announced by its writer before `context.save()`: a
    /// Pencil lift's piece on a sermon page or a room, its removals. Dropping everything for it made the
    /// next page turn, Done or End sermon replay every change row in the study (about 11,000 on his,
    /// on the main actor) and rebuild the index (lane speed-audit). Patched instead: that place's own
    /// caches go, the study-wide ones take the rows in, and the arrivals check expects them.
    struct Announced {
        var place: String
        var pieces: [WritingPiece]
        var changes: [WritingChange]
        /// The entities the caches read that such a save may touch besides the rows (the leaf made with
        /// a sermon's first writing, the sermon started, the room's record grown).
        static let alongside: Set<String> = ["WritingPiece", "WritingChange", "WritingLeaf", "SermonSession", "PageWriting"]
    }
    var announced: Announced?
    #if DEBUG
    /// Tests: the arrivals check at the next read, as the store's remote-change notice asks for it.
    func checkArrivalsForTests() { arrivalsToCheck = true }
    /// Tests: everything dropped, as an arrival drops it, to compare a patched result with a rebuilt one.
    func dropForTests() { Self.drop(self) }
    /// Tests: run as the index is about to count the study's rows (a batch arriving at that moment).
    static var beforeCountingForTests: (() -> Void)?
    /// Tests: run once it has counted them and read every piece.
    static var afterReadingForTests: (() -> Void)?
    #endif
    func announce(place: String, pieces: [WritingPiece], changes: [WritingChange]) {
        announced = Announced(place: place, pieces: pieces, changes: changes)
    }
    /// The save held exactly the announced rows (by their ids once saved: an announcement whose save was
    /// rolled back matches no later save) and nothing else the caches read.
    private func patches(_ a: Announced, names: Set<String>, rows: SavedRows) -> Bool {
        let read = Set(names.map { $0.split(separator: ".").last.map(String.init) ?? $0 }).intersection(Self.reads)
        guard read.isSubset(of: Announced.alongside) else { return false }
        guard rows.inserted["WritingPiece", default: []] == Set(a.pieces.map(\.persistentModelID)),
              rows.inserted["WritingChange", default: []] == Set(a.changes.map(\.persistentModelID)),
              !rows.touched.contains("WritingPiece"), !rows.touched.contains("WritingChange") else { return false }
        return a.pieces.allSatisfy { $0.placeUID == a.place } && a.changes.allSatisfy { $0.placeUID == a.place }
    }
    /// The place's own caches dropped (worked out again from the kept study-wide ones, this place's rows
    /// only); the rows taken into the study-wide ones as a rebuild would read them (a native piece has no
    /// migration source, so the index accepts it and only its place's owners change). A removal or a
    /// restore can reach another leaf (a standing erase hides a legacy copy of the same stroke, and taking
    /// it back shows the copy again, `WritingRule.shown`), so with one every leaf's shown elements and
    /// pages go, and only the study-wide reads are kept.
    private func patch(_ a: Announced) {
        ReaderWork.count("leafCachePatched")
        if a.changes.contains(where: { $0.isRemoval || $0.isRestore }) { shown = [:]; pages = [:] }
        shown[a.place] = nil
        pages[a.place] = nil
        drawn[a.place] = nil
        // A journal day's own pieces (lane journal) are in none of the study-wide reads: a save of them alone
        // (a pause in his writing, every few seconds of a day's journalling) leaves the reading, the rule's
        // sources and the sermon marks' walk exactly as they are. With a removal or a restore it is a save
        // like any other: an erase can reach another place.
        let journal = a.pieces.filter(\.isJournalDays)
        for piece in journal { if let day = piece.sessionUID { journalWritten[day, default: 0] += 1 } }
        let journalOnly = !a.pieces.isEmpty && journal.count == a.pieces.count && a.changes.isEmpty
        // Worked out across every place: the new rows may be in them (lane speed-audit-5; lane 4 kept
        // the sermon marks' set through a patch, so a sermon page's new strokes showed no mark until a drop).
        if !journalOnly {
            sermonVisible = nil
            sermonVisiblePieces = nil
        }
        flagRegions = [:]
        if changes != nil { changes! += a.changes }
        if reading != nil, !journalOnly {
            let rows = a.pieces.filter { $0.sourceRecordUID?.hasPrefix("leaf-revision/") != true && !$0.isJournalDays }, added = a.changes.map(WritingRule.change)
            var sources = ruleSources
            ruleSources = nil
            reading!.pieces += rows
            reading!.changes += added
            WritingRule.Sources.grown(&sources, rows: rows, changes: added)
            ruleSources = sources
        }
        if coverage != nil {
            for piece in a.pieces { if let note = piece.noteUID { coverage!.placeOwners[piece.placeUID, default: []].insert(note) } }
        }
        if var counts = writingCounts, counts.count == 5 {
            counts[0] += a.pieces.count - journal.count; counts[1] += a.changes.count; writingCounts = counts
        }
        if let known = journalCounted { journalCounted = known + journal.count }
    }
    struct Coverage {
        var snapshots: [String: LeafMoveSnapshot] = [:]
        var proofPages: [String: [String: Set<String>]] = [:]
        var completed = Set<String>()
        var older = Set<String>()
        var raw: [String: [String]] = [:]
        var ancestry: [String: [WritingRule.Piece]] = [:]
        var owners: [String: Set<String>] = [:]
        var placeOwners: [String: Set<String>] = [:]
        /// Pieces already proved whole for their root (`provedPieces`).
        var proved: Set<String> = []
        /// Whether `accepts` reads anything of the index for this piece: only a note's piece that came from the
        /// move of its handwriting (a `leaf-revision/` source). Every other piece is accepted whatever the index
        /// holds, so a reader whose rows are all such pieces needs no index (`acceptedLeafPieces`, lane
        /// page-move-freeze). `accepts` begins with this very test, so the two can't drift apart.
        static func asksTheIndex(_ piece: WritingPiece) -> Bool {
            piece.noteUID != nil && piece.sourceRecordUID?.hasPrefix("leaf-revision/") == true
        }
        /// The same for a change: only one that came from the move.
        static func asksTheIndex(_ change: WritingChange) -> Bool {
            change.sourceRecordUID?.hasPrefix("leaf-revision/") == true
        }
        func accepts(_ piece: WritingPiece) -> Bool {
            guard Self.asksTheIndex(piece), let note = piece.noteUID, let snapshot = snapshots[note],
                  let source = piece.sourceRecordUID else { return true }
            let step = String(source.dropFirst(14))
            guard snapshot.revisions[step] != nil else { return false }
            // Only these two known producers share migration provenance without being additions.
            let leafRow = piece.placeKind == "leaf" && piece.space == "drawing-1000"
            if leafRow, piece.sessionUID == nil, piece.leafMoveJSON == nil,
               piece.placeUID == WritingLeaves.noteUID(note), UUID(uuidString:piece.uid) != nil,
               UUID(uuidString:piece.pageUID ?? "") != nil, WritingLeaves.Geometry.read(piece.pageGeometryJSON) != nil {
                return true // LeafEntry's native Save as a New Note writes a UUID piece and page.
            }
            let drawings = proofPages[note]?[step] ?? Set(snapshot.firstPages.compactMap { $0.value == step ? $0.key : nil })
            if leafRow, piece.leafMoveJSON == nil, piece.pageGeometryJSON == nil, !piece.replaces.isEmpty,
               piece.placeUID == (piece.sessionUID.map { SermonScroll.leafUID($0) } ?? WritingLeaves.noteUID(note)),
               let raw = (try? JSONSerialization.jsonObject(with:piece.elements)) as? [Any], raw.isEmpty,
               drawings.contains(where: { drawing in
                   piece.pageUID == (piece.sessionUID == nil ? drawing : SermonScroll.legacyPage(note,drawing)) &&
                   piece.uid == WritingRule.contentUID(["leaf-copy-proof",note,drawing,WritingRule.json(piece.replaces)])
               }) { return true } // An exact retained proof, never a generic unknown row.
            guard let page = snapshot.root(of: piece) else { return false }
            // Proved already: the identity worked out below came out as its uid, so only the list is left.
            if proved.contains(LeafMigrationCache.proof(of: piece, root: page)) { return snapshot.requiredPieces.contains(piece.uid) }
            let identity = LeafMoveSnapshot.pieceUID(note:note,step:step,root:page,elements:piece.elementList)
            return identity == piece.uid && snapshot.requiredPieces.contains(identity)
        }
        func accepts(_ change: WritingChange) -> Bool {
            guard Self.asksTheIndex(change), let source = change.sourceRecordUID else { return true }
            let step = String(source.dropFirst(14))
            if let notes = owners[step] {
                return notes.contains { note in snapshots[note].map { $0.revisions[step] != nil } ?? true }
            }
            // A late row with no source metadata cannot alter an already frozen contributor.
            return !(placeOwners[change.placeUID] ?? []).contains { snapshots[$0] != nil }
        }
    }
    var coverage: Coverage?

    // Entity-stamped caches for hot full-table resolutions (cleared on any save/remote change
    // of the matching entity, bypassed whenever `context.hasChanges`, and held with a weak
    // `ModelContext` reference so cached rows never retain a `ModelContainer` past its lifetime).
    private struct WeakContextRows<T> {
        var stamp: String
        weak var context: ModelContext?
        var rows: [T]
    }
    private var resolvedNotes: WeakContextRows<Note>?
    private var liveMarks: WeakContextRows<Mark>?
    private var readDaysMemo: (stamp: String, days: [String: Set<String>])?

    func resolvedNotes(in context: ModelContext, fetch: () throws -> [Note]) throws -> [Note] {
        guard !context.hasChanges else { return try fetch() }
        let stamp = Self.stamp(of: ["Note"], for: context) + "|\(Self.remoteChanges)"
        if let known = resolvedNotes, known.stamp == stamp, known.context === context { return known.rows }
        let built = try fetch()
        resolvedNotes = WeakContextRows(stamp: stamp, context: context, rows: built)
        return built
    }

    func liveMarks(in context: ModelContext, fetch: () -> [Mark]) -> [Mark] {
        guard !context.hasChanges else { return fetch() }
        let stamp = Self.stamp(of: ["Mark"], for: context) + "|\(Self.remoteChanges)"
        if let known = liveMarks, known.stamp == stamp, known.context === context { return known.rows }
        let built = fetch()
        liveMarks = WeakContextRows(stamp: stamp, context: context, rows: built)
        return built
    }

    func readDays(in context: ModelContext, fetch: () -> [String: Set<String>]) -> [String: Set<String>] {
        guard !context.hasChanges else { return fetch() }
        let stamp = Self.stamp(of: ["ReadingEntry"], for: context) + "|\(Self.remoteChanges)"
        if let known = readDaysMemo, known.stamp == stamp { return known.days }
        let built = fetch()
        readDaysMemo = (stamp, built)
        return built
    }
    /// Unsaved changes the index reads. Others (a mark about to be saved) keep it: with any change
    /// pending it was built again for every note the questions asked about.
    private static func pendingWriting(_ context: ModelContext) -> Bool {
        guard context.hasChanges else { return false }
        let pending = context.insertedModelsArray + context.changedModelsArray + context.deletedModelsArray
        // A journal day's own rows (lane journal: its pieces, its leaf, its record) are none of what the index
        // reads, which is the notes' pieces and revisions. Counted as pending, every save of a day's page
        // built the index again from every piece of the study while its new piece waited in the context.
        let read = pending.filter { model in
            if let piece = model as? WritingPiece { return !piece.isJournalDays }
            if let leaf = model as? WritingLeaf { return !(leaf.noteUID == nil && JournalDays.isJournal(leaf.sessionUID)) }
            if let record = model as? SermonSession { return !record.isJournalDay }
            return true
        }
        return !keptThrough(Set(read.map { $0.persistentModelID.entityName }))
    }
    /// Pieces proved whole, by their uid, the length of their bytes and the root they were proved
    /// for: a piece's uid is the hash of its elements, so it's proved once. Decoding every stroke to
    /// prove it again was most of each rebuild, and of the launch: kept beside the store between
    /// launches (1.3 s of the main actor on a copy of his study, 2026-11-03).
    private var provedPieces: Set<String> = []
    struct KeptProofs: Codable, Sendable { var format: Int; var proofs: [String] }
    private var provedRead = false
    private var provedWritten = 0
    /// What a kept proof means. Raise it when what proves a piece changes (`WritingLeaves.bounds`, the
    /// checks in `index`): a file of another format is ignored, and every piece is proved afresh. Not
    /// the build's number: he installs many a day, and each would pay the 1.3 s again.
    static let proofsFormat = 1
    nonisolated static func proof(of piece: WritingPiece, root: String) -> String { "\(piece.uid)|\(piece.elements.count)|\(root)" }
    /// The file for this store's proofs; none for a study kept only in memory.
    private func proofsFile(_ context: ModelContext) -> URL? {
        guard let configuration = context.container.configurations.first, !configuration.isStoredInMemoryOnly,
              configuration.url.isFileURL, configuration.url.path != "/dev/null" else { return nil }
        return configuration.url.deletingLastPathComponent().appending(path: "LaunchCache/proved-pieces.json")
    }
    private func readProofs(_ context: ModelContext) {
        guard !provedRead else { return }
        provedRead = true
        guard let file = proofsFile(context), let data = try? Data(contentsOf: file),
              let kept = try? JSONDecoder().decode(KeptProofs.self, from: data), kept.format == Self.proofsFormat else { return }
        provedPieces.formUnion(kept.proofs)
        provedWritten = provedPieces.count
    }
    private func keepProofs(_ context: ModelContext) {
        guard provedPieces.count != provedWritten, let file = proofsFile(context) else { return }
        provedWritten = provedPieces.count
        let kept = KeptProofs(format: Self.proofsFormat, proofs: provedPieces.sorted())
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(kept) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
    /// `took`: the pieces this build read, handed to the one call that asked for it (`acceptedLeafReading`), which
    /// reads the same rows. Never kept: a stroke saved before a later step would be missing from them (lane ipad-2x).
    func index(_ actions: StudyActions, took: (([WritingPiece]) -> Void)? = nil) -> Coverage {
        if let coverage, !Self.pendingWriting(actions.context) { return coverage }
        // Timed for a launch's row (LaunchPhases.swift): in the first layout, or in its own step after the frame.
        let phase = LaunchPhases.begin(.index)
        defer { LaunchPhases.end(phase) }
        // And named in the stall it runs in, after the launch too (lane page-move-freeze): built inside a page's
        // save it was most of the half second "page move freeze" measured, and no row said so (the fetch of
        // every piece inside it had a name, the rest of the build had none).
        let named = TimingWork.started()
        defer { TimingWork.add(.index, since: named) }
        readProofs(actions.context)
        ReaderWork.count("leafIndexBuilt")
        var value = Coverage()
        value.proved = provedPieces
        #if DEBUG
        Self.beforeCountingForTests?()
        #endif
        // Counted before the rows are read: a batch arriving while they're read still drops this.
        let counted = countWriting(actions.context)
        writingCounts = counted.counts; journalCounted = counted.journal; trashedCounted = trashedNow(actions.context)
        // Without a journal day's own pieces (lane journal, `readableWritingPieces`): none has a note or a
        // migration source, which is all this index reads of a piece.
        let pieces = actions.readableWritingPieces(), revisions = actions.fetch(NoteRevision.self)
        took?(pieces)
        #if DEBUG
        Self.afterReadingForTests?()
        #endif
        let grouped = Dictionary(grouping: revisions, by: \.noteUID)
        var sourceSnapshots: [(String, LeafMoveSnapshot)] = []
        for piece in pieces {
            if let note = piece.noteUID { value.placeOwners[piece.placeUID,default:[]].insert(note) }
            if let note = piece.noteUID, let source = piece.sourceRecordUID, source.hasPrefix("leaf-revision/") { value.owners[String(source.dropFirst(14)),default:[]].insert(note) }
            guard let note = LeafMoveSnapshot.completionNote(piece) else { continue }
            value.completed.insert(note)
            if let snapshot = LeafMoveSnapshot.read(piece.leafMoveJSON) {
                sourceSnapshots.append((note,snapshot))
                if value.snapshots[note].map({ snapshot.precedes($0,note:note) }) ?? true { value.snapshots[note] = snapshot }
            }
        }
        for (note,snapshot) in sourceSnapshots {
            for step in snapshot.revisions.keys { value.owners[step,default:[]].insert(note) }
            for (drawing,step) in snapshot.firstPages { value.proofPages[note,default:[:]][step,default:[]].insert(drawing) }
        }
        for revision in revisions { value.owners[revision.uid,default:[]].insert(revision.noteUID) }
        let accepted = pieces.filter(value.accepts)
        let content = Dictionary(grouping: accepted.filter { $0.pageUID != nil && WritingRule.drawable($0) && ($0.pageGeometryJSON == nil || WritingLeaves.Geometry.read($0.pageGeometryJSON) != nil) }, by: { $0.noteUID ?? "" })
        for (note,snapshot) in value.snapshots {
            let rows = grouped[note] ?? []
            let parents = Set(rows.flatMap { [$0.parentUID].compactMap { $0 } + $0.mergedUIDs })
            let heads = rows.filter { !parents.contains($0.uid) }.sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
            let refs = heads.flatMap { DrawingFormat.references(in: $0.body) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let changed = rows.contains { row in
                if let saved = snapshot.revisions[row.uid] { return saved != LeafMoveSnapshot.fingerprint(row.body, [row.parentUID].compactMap { $0 } + row.mergedUIDs) }
                return row.leafVersion == 0
            } || refs.contains { snapshot.roots[$0] == nil }
            if changed { value.older.insert(note) }
            let arrived = Set((content[note] ?? []).filter { piece in
                guard piece.noteUID == note, let page = snapshot.root(of: piece), let source = piece.sourceRecordUID,
                      source.hasPrefix("leaf-revision/") else { return false }
                let proof = Self.proof(of: piece, root: page)
                if provedPieces.contains(proof) { return true }
                guard let rows = (try? JSONSerialization.jsonObject(with: piece.elements)) as? [[String: Any]],
                      rows.count == piece.elementList.count,
                      piece.elementList.allSatisfy({ WritingLeaves.bounds($0) != nil }),
                      piece.uid == LeafMoveSnapshot.pieceUID(note:note,step:String(source.dropFirst(14)),root:page,elements:piece.elementList)
                else { return false }
                provedPieces.insert(proof)
                return true
            }.map(\.uid))
            // One list of immutable migration pieces, not every stroke repeated at every revision.
            // Proof/seed rows cannot satisfy these content-addressed identities.
            let complete = Set(snapshot.requiredPieces).isSubset(of: arrived)
            value.raw[note] = changed || !complete ? refs : []
        }
        // One bulk identity index, invalidated by saves/CloudKit arrivals. A completed copy can
        // acquire a proved source without replaying even one later legacy revision or Drawing.
        var foreign: [String: [String: Set<String>]] = [:]
        // Losing coverage cannot draw ink, but a validated shared Drawing remains proof of
        // ownership. Election must not forget that relation and revive an erased descendant.
        for (note, snapshot) in sourceSnapshots { for (drawing, root) in snapshot.roots { foreign[drawing, default: [:]][note, default: []].insert(root) } }
        for revision in revisions {
            for drawing in DrawingFormat.references(in: revision.body) {
                if let root = value.snapshots[revision.noteUID]?.roots[drawing] {
                    foreign[drawing, default: [:]][revision.noteUID, default: []].insert(root)
                } else if revision.parentUID == nil && revision.mergedUIDs.isEmpty {
                    foreign[drawing, default: [:]][revision.noteUID, default: []].insert(drawing)
                }
            }
        }
        let byNote = Dictionary(grouping: accepted, by: { $0.noteUID ?? "" })
        for (note, snapshot) in value.snapshots {
            for (drawing, step) in snapshot.firstPages {
                let origins = (foreign[drawing] ?? [:]).filter { $0.key != note }
                guard !origins.isEmpty else { continue }
                let root = snapshot.roots[drawing] ?? drawing
                var seen = Set<String>()
                let seeds = (byNote[note] ?? []).filter {
                    snapshot.root(of: $0) == root && $0.sourceRecordUID == "leaf-revision/" + step && snapshot.requiredPieces.contains($0.uid)
                }.sorted { $0.uid < $1.uid }.flatMap(\.elementList).filter { seen.insert($0.id).inserted }
                guard !seeds.isEmpty else { continue }
                var occurrences: [String: Int] = [:], edges: [String: [String]] = [:]
                for seed in seeds {
                    let count = occurrences[seed.body,default:0]; occurrences[seed.body] = count + 1
                    edges[seed.id] = origins.keys.sorted().flatMap { owner in
                        origins[owner]!.sorted().map { "L-" + WritingRule.contentUID([owner,$0,String(count),seed.body]) }
                    }
                }
                value.ancestry[note,default:[]].append(WritingRule.Piece(uid:WritingRule.contentUID(["leaf-copy-index",note,drawing] + seeds.map(\.id).sorted()),
                    elements:seeds,replaces:edges,createdAt:.distantPast,noteUID:note,copiedIDs:Set(seeds.map(\.id))))
            }
        }
        value.proved = provedPieces
        keepProofs(actions.context)
        coverage = value
        return value
    }
    static func of(_ context: ModelContext) -> LeafMigrationCache {
        _ = observers
        caches = caches.filter { $0.value.container != nil }
        let key = ObjectIdentifier(context.container)
        if let found = caches[key], found.container === context.container {
            if found.arrivalsToCheck { found.dropIfWritingArrived(context) }
            return found
        }
        let made = LeafMigrationCache(container: context.container); caches[key] = made; return made
    }
    var replays: [String: LeafMigration.Replay] = [:]
    /// A leaf's shown elements (`leafElements`), kept until the next save or remote change. Each
    /// call replays every writing change in the study, and the launch's prayer and question lists
    /// asked twice per ink flag: 0.125.0's move left 10,946 changes, and the iPad's first window
    /// waited past the watchdog (2026-11-01, docs/reliability/leaf-elements-replay-at-launch-2026-11-01.md).
    var shown: [String: [WritingElement]] = [:]
    /// Every visible element across the places, for the sermon marks on a chapter (`sermonMarkBlocks`):
    /// worked out once per life of this cache, not at every layout of the page (lane speed-audit-4).
    var sermonVisible: Set<String>?
    /// The sermon pieces with an element in `sermonVisible` (lane speed-audit-6), dropped with it.
    var sermonVisiblePieces: Set<String>?
    /// Each handwritten question's region on its leaf page (`leafFlagRegion`), by the flag's uid, page,
    /// elements and leaf: worked out once per life of this cache, not at every scan of Today's
    /// questions (a typed note's save keeps the cache and rescanned them all, 0.3 s on his study;
    /// lane speed-audit-5). Dropped and patched with the cache.
    var flagRegions: [String: CGRect?] = [:]
    /// A brand-new sermon's own save, announced by `startSermon` before it: a fresh uid with no page,
    /// entry or writing, so nothing the caches show changes, and they're kept (lane speed-audit-5:
    /// starting a sermon replayed every change row in the study, 0.3–0.5 s, before the box opened).
    /// The sermon itself, so the save that keeps the cache must insert that very row (its id once
    /// saved, as `patches` matches the writing's rows): an announcement whose save failed or was rolled
    /// back matches no later save (the data-safety review, 2026-11-07).
    var announcedSermon: SermonSession?
    func announceNewSermon(_ sermon: SermonSession) { announcedSermon = sermon }
    /// A brand-new leaf's own save, announced by `addLeaf` before it (lane ipad-2x).
    var announcedLeaf: WritingLeaf?
    func announceNewLeaf(_ leaf: WritingLeaf) { announcedLeaf = leaf }
    /// Every writing change, and the accepted readable pieces and changes as the rule reads them
    /// (`studyWritingChanges`, `acceptedLeafReading`), kept the same way.
    var changes: [WritingChange]?
    var reading: (pieces: [WritingPiece], changes: [WritingRule.Change])? { didSet { ruleSources = nil } }
    /// A leaf's shown elements being worked out on a worker (`prepareLeafShown`), so cards on one leaf wait for one run.
    var shownComing: [String: Task<Void, Never>] = [:]
    /// Every note, read once while the notes are as they were (`noteRowsKept`, lane speed-audit-15).
    var everyNote: (stamp: String, context: ModelContext, notes: [Note])?
    /// The rule's study-wide inputs worked out from `reading` (`acceptedLeafRuleSources`, lane
    /// speed-audit-11): gone whenever the reading changes or goes (a patch adds the same rows to both).
    var ruleSources: WritingRule.Sources?
    /// A leaf's pages (`leafPages`), kept the same way: the chapter's leaves are worked out again at
    /// every change, and each page was decoded from its elements each time (lane speed-audit).
    var pages: [String: [(String, DrawingData)]] = [:]
    /// A leaf page's bytes and bounds for the reader's blocks, by page, good while the page is the same
    /// value (compared, never stamped): encoding every page of every leaf again at each change.
    var encoded: [String: (DrawingData, Data, CGRect?)] = [:]
    /// A margin section's or room's writing as drawn (`drawnDrawing`), by place, stamped with the record's
    /// `updatedAt` and height: a Pencil stroke read it three times, with its rows fetched each time.
    var drawn: [String: (stamp: String, bytes: Data)] = [:]
    var signatures: [String: String] = [:]
    var running = false
    var again = false
    var held: [String: String] = [:]
}

extension StudyActions {
    /// Rule 3 applies to the first elements copied into a new note. Reusing the same immutable
    /// Drawing link is copy evidence. A fresh UUID alone provides no source relation.
    /// Only seed IDs are returned, so later writing on that lineage is not claimed by body.
    func copiedLeafElements(_ note: String, replay: LeafMigration.Replay, pieces supplied: [WritingPiece]? = nil) -> [WritingElement] {
        guard !replay.firstElements.isEmpty else { return [] }
        let pieces = supplied ?? readableWritingPieces()
        let frozen = pieces.filter { $0.noteUID != note }.compactMap { LeafMoveSnapshot.read($0.leafMoveJSON) }.flatMap { $0.roots.keys }
        let foreign = Set(fetch(NoteRevision.self).filter { $0.noteUID != note }.flatMap { DrawingFormat.references(in: $0.body) }).union(frozen)
        let owners = Set(pieces.filter { $0.noteUID != note }.flatMap { $0.elementList.map(\.id) })
        let proved = Set(pieces.filter { $0.noteUID == note }.flatMap { piece in
            piece.replaces.filter { $0.value.contains { owners.contains($0) } }.map(\.key)
        })
        return replay.firstElements.flatMap { drawing, elements in
            foreign.contains(drawing) ? elements : elements.filter { proved.contains($0.id) }
        }
    }

    struct LeafCopyProof {
        var page: String; var revision: String; var ancestry: [String: [String]]
    }

    /// workSaved in 0.111 renamed an existing work record to the new note but retained its
    /// foreign baseRevision, even when finishWork cleared the payload/inkReplacing. Only that
    /// stored cross-note relation plus one exact matching base page proves the fresh page.
    /// Persist the recovered edges in an empty immutable piece, since work records are pruned
    /// and aren't part of an archive. No new schema/archive field or inferred parent is needed.
    func recoveredLeafCopyProofs(_ note: String, replay: LeafMigration.Replay) -> [LeafCopyProof] {
        let bases = Set(fetch(WorkInProgress.self).filter { $0.noteUID == note }.compactMap(\.baseRevision))
        guard !bases.isEmpty else { return [] }
        let revisions = Dictionary(grouping: fetch(NoteRevision.self), by: \.uid)
        var proofs: [LeafCopyProof] = []
        for (drawing, elements) in replay.firstElements where !elements.isEmpty {
            var origins: [[WritingElement]] = []
            for uid in bases {
                guard let copies = revisions[uid], let base = copies.first, base.noteUID != note,
                      copies.allSatisfy({ $0.noteUID == base.noteUID && $0.body == base.body && $0.parentUID == base.parentUID && $0.merges == base.merges }),
                      let expected = replay.contentsByDrawing[drawing] else { continue }
                let pages = DrawingFormat.references(in: base.body).compactMap { id -> (String, DrawingData)? in
                    self.drawing(id).map { (id, $0) }
                }.filter { Dictionary(grouping: WritingLeaves.elements($0.1), by: \.body).mapValues(\.count) == expected }
                guard pages.count == 1, let page = pages.first else { continue }
                let root = leafDrawingRoot(base.noteUID, drawing: page.0) ?? page.0
                let original = LeafMigration.elements(page.1, note: base.noteUID, root: root)
                origins.append(original)
            }
            guard let original = origins.first, origins.allSatisfy({ $0 == original }) else { continue }
            var counts: [String: Int] = [:], ancestry: [String: [String]] = [:]
            let byBody = Dictionary(grouping: original, by: \.body)
            for element in elements {
                let index = counts[element.body, default: 0]; counts[element.body] = index + 1
                if let values = byBody[element.body], index < values.count { ancestry[element.id] = [values[index].id] }
            }
            guard ancestry.count == elements.count,
                  let revision = replay.coveredRevisions.values.filter({ $0.parents.isEmpty && DrawingFormat.references(in: $0.body).contains(drawing) }).map(\.uid).sorted().first else { continue }
            proofs.append(LeafCopyProof(page: drawing, revision: revision, ancestry: ancestry))
        }
        return proofs.sorted { $0.page < $1.page }
    }

    /// 0.111 Save as a New Note saved a fresh Drawing and no durable copy pointer for that page.
    /// Equal first-page content is ambiguity, never permission to erase an independent note.
    /// Only first moves inspect source Drawings; completed leaves are never replayed.
    func ambiguousLeafCopy(_ note: String, replay: LeafMigration.Replay, pieces: [WritingPiece], changes: [WritingChange], proving: Set<String> = []) -> String? {
        let restored = Set(changes.filter(\.isRestore).compactMap(\.undoesUID))
        guard changes.contains(where: { $0.action == "remove" && $0.byPieceUID == nil && $0.sourceRecordUID == nil && !restored.contains($0.uid) }) else { return nil }
        let copied = Set(copiedLeafElements(note, replay: replay, pieces: pieces).map(\.id)).union(proving)
        let first = replay.firstElements.values.map { $0.filter { !copied.contains($0.id) } }.filter { !$0.isEmpty }
        guard !first.isEmpty else { return nil }
        let erased = Set(WritingRule.erasedElements(pieces: pieces.map(WritingRule.piece), changes: changes.map(WritingRule.change), excludingNote: note).map(\.id))
        guard !erased.isEmpty else { return nil }
        var sources: [String: Set<String>] = [:]
        for piece in pieces {
            guard let owner = piece.noteUID, !owner.isEmpty, owner != note else { continue }
            sources[owner, default: []].formUnion(piece.elementList.filter { erased.contains($0.id) }.map(\.body))
        }
        let revisions = fetch(NoteRevision.self)
        let unproved = Set(first.flatMap { $0.map(\.body) })
        for (owner, bodies) in sources where !bodies.isEmpty {
            let candidates = unproved.intersection(bodies)
            guard !candidates.isEmpty else { continue }
            let stored = revisions.filter { $0.noteUID == owner }, known = Set(stored.map(\.uid))
            let drawings = Set(stored.flatMap { DrawingFormat.references(in: $0.body) })
            let missingRevision = stored.isEmpty || stored.contains { row in
                ([row.parentUID].compactMap { $0 } + row.mergedUIDs).contains { !known.contains($0) }
            } || pieces.contains { piece in
                guard piece.noteUID == owner, let source = piece.sourceRecordUID, source.hasPrefix("leaf-revision/") else { return false }
                return !known.contains(String(source.dropFirst("leaf-revision/".count)))
            }
            if missingRevision { return "A possible copied page is waiting for its source writing" }
            for drawing in drawings {
                guard let data = self.drawing(drawing) else { return "A possible copied page is waiting for its source writing" }
                let content = Dictionary(grouping: WritingLeaves.elements(data), by: \.body).mapValues(\.count)
                if !candidates.isDisjoint(with: content.keys) { return "A first handwritten page matches erased writing, but its copy source was not recorded" }
            }
        }
        return nil
    }

    func leafInput(_ note: Note) -> LeafMigration.Input {
        let uid = note.uid
        let stored: [NoteRevision], drawings: [Drawing]
        do {
            stored = try context.fetch(FetchDescriptor<NoteRevision>(predicate: #Predicate { $0.noteUID == uid }))
            drawings = try context.fetch(FetchDescriptor<Drawing>())
        } catch { return LeafMigration.Input(uid: uid, revisions: [], bytes: [:], problem: "Legacy writing could not be read") }
        let revisions = stored.map {
            LeafMigration.Revision(uid: $0.uid, parents: [$0.parentUID].compactMap { $0 } + $0.mergedUIDs, body: $0.body, at: $0.createdAt)
        }
        let ids = Set(revisions.flatMap { DrawingFormat.references(in: $0.body) })
        var bytes: [String: Data] = [:], problem: String?
        for drawing in drawings where ids.contains(drawing.uid) {
            if let data = drawingBytes(drawing) {
                if let previous = bytes[drawing.uid], previous != data { problem = "Copies of a legacy drawing disagree" }
                bytes[drawing.uid] = data
            }
        }
        return LeafMigration.Input(uid: note.uid, revisions: revisions, bytes: bytes, problem: problem)
    }

    /// A completed move is an immutable fact, carried by the existing piece stream and archive.
    /// It never depends on a later erase, replay cache, or another device's revision prefix.
    func leafMoveCompleted(_ note: String, pieces: [WritingPiece]? = nil) -> Bool {
        (pieces ?? readableWritingPieces()).contains { LeafMoveSnapshot.completionNote($0) == note }
    }

    func leafMigrationCovered(_ note: Note, replay: LeafMigration.Replay, all: [WritingPiece], allChanges: [WritingChange]) -> Bool {
        let added = Set(all.filter { $0.placeUID == handwritingLeafUID(note) && $0.noteUID == note.uid && $0.pageUID != nil }.flatMap { $0.elementList.map(\.id) })
        let missing = replay.steps.flatMap(\.added).filter { !added.contains($0.element.id) }
        if missing.isEmpty { return true }
        let copied = Set(copiedLeafElements(note.uid, replay: replay, pieces: all).map(\.id))
        let excluded = WritingRule.erasedBodies(pieces: all.map(WritingRule.piece), changes: allChanges.map(WritingRule.change), excludingNote: note.uid)
        return missing.allSatisfy { copied.contains($0.element.id) && excluded.contains($0.element.body) }
    }

    func noteHandwritingMoved(_ note: Note) -> Bool {
        guard leaf(handwritingLeafUID(note)) != nil else { return false }
        if LeafMigrationCache.of(context).index(self).completed.contains(note.uid) { return true }
        let stored = revisions(of: note.uid)
        if !stored.contains(where: { !DrawingFormat.references(in: $0.body).isEmpty }) { return true }
        let all = readableWritingPieces()
        if leafMoveCompleted(note.uid, pieces: all) { return true }
        guard LeafMigrationCache.of(context).held[note.uid] == nil, let replay = LeafMigrationCache.of(context).replays[note.uid], replay.complete else { return false }
        guard replay.covers(stored.map { LeafMigration.Revision(uid: $0.uid, parents: [$0.parentUID].compactMap { $0 } + $0.mergedUIDs, body: $0.body, at: $0.createdAt) }) else { return false }
        let changes = studyWritingChanges()
        guard ambiguousLeafCopy(note.uid, replay: replay, pieces: all, changes: changes) == nil else { return false }
        return leafMigrationCovered(note, replay: replay, all: all, allChanges: changes)
    }

    func acceptedLeafPieces(_ pieces: [WritingPiece]) -> [WritingPiece] {
        // A journal day's own pieces (lane journal) have no note, and the index accepts every piece without one
        // (`Coverage.accepts`): rows that are all a day's own are taken as they are, and a save of a day's page
        // never builds the index to learn that.
        if !pieces.isEmpty, pieces.allSatisfy(\.isJournalDays) { return pieces }
        // Lane page-move-freeze: the index is asked only about a note's piece that came from the move of its
        // handwriting (`Coverage.asksTheIndex`, the first test `accepts` makes). Rows with none of those are all
        // accepted, whatever the index holds, so it isn't built to say so: a sermon's page written in the box
        // holds only what he wrote there, and its save built the index (every piece and every note revision of
        // the study read on the main thread, three times in a new sermon's first save: about 90% of a save of
        // 0.47-0.83 s on a copy of his study in the gate's simulator, 2026-12-05) whenever a save or an arrival
        // had dropped it, or the sermon's leaf, made with its first writing, was waiting in the context. "It
        // freezes before it lets me move" (2026-11-04) was that save.
        // The cache is still asked for first: its check for writing arrived from another device runs here, where
        // it always ran (before a save's own rows are in the context), and the rows are counted for that check
        // as a build would have counted them.
        let cache = LeafMigrationCache.of(context)
        guard pieces.contains(where: LeafMigrationCache.Coverage.asksTheIndex) else { cache.countIfUncounted(context); return pieces }
        return pieces.filter(cache.index(self).accepts)
    }
    func acceptedLeafChanges(_ changes: [WritingChange]) -> [WritingChange] {
        // As `acceptedLeafPieces`: a change that didn't come from the move is accepted without the index.
        let cache = LeafMigrationCache.of(context)
        guard changes.contains(where: LeafMigrationCache.Coverage.asksTheIndex) else { cache.countIfUncounted(context); return changes }
        return changes.filter(cache.index(self).accepts)
    }
    /// Every writing change, fetched once until the next save or remote change, and fresh while
    /// the context holds unsaved edits. The first chapter fetched them all once per leaf.
    func studyWritingChanges() -> [WritingChange] {
        guard !context.hasChanges else { return fetch(WritingChange.self) }
        let cache = LeafMigrationCache.of(context)
        if let known = cache.changes { return known }
        ReaderWork.count("writingChangesFetched")
        let made = fetch(WritingChange.self); cache.changes = made; return made
    }
    /// The accepted readable pieces and the accepted changes as the rule reads them, kept as
    /// `studyWritingChanges` is.
    func acceptedLeafReading() -> (pieces: [WritingPiece], changes: [WritingRule.Change]) {
        // The index first: it counts the study's rows before it reads them, and the arrival check drops what is
        // kept when that count has moved. Built after this read's own fetch (as it was when the index wasn't
        // built yet), a batch that arrived between the fetch and the count was counted and never in the reading,
        // and no check ever dropped it (lane launch-speed's data-safety review).
        let read = {
            // Built here, the index has just read the very rows this does, after its count: the same rows, once.
            var rows: [WritingPiece]?
            _ = LeafMigrationCache.of(self.context).index(self) { rows = $0 }
            return (pieces: self.acceptedLeafPieces(rows ?? self.readableWritingPieces()), changes: self.acceptedLeafChanges(self.studyWritingChanges()).map(WritingRule.change))
        }
        guard !context.hasChanges else { return read() }
        let cache = LeafMigrationCache.of(context)
        if let known = cache.reading { return known }
        let made = LaunchPhases.span(.reading) { read() }; cache.reading = made
        cache.noteTrashed(Set(fetch(Note.self, #Predicate { $0.deletedAt != nil }).map(\.uid)), container: context.container)
        return made
    }
    /// The accepted reading as the rule's study-wide inputs (`WritingRule.Sources`), kept with it: each leaf's
    /// elements worked them out from every piece in the study again (lane speed-audit-11). Its `rows` are the
    /// reading's pieces, so a leaf's pieces taken from them are among its sources.
    func acceptedLeafRuleSources() -> WritingRule.Sources {
        let reading = acceptedLeafReading()
        guard !context.hasChanges else { return WritingRule.Sources(rows: reading.pieces, changes: reading.changes) }
        let cache = LeafMigrationCache.of(context)
        if let known = cache.ruleSources { return known }
        ReaderWork.count("leafRuleSourcesBuilt")
        let made = LaunchPhases.span(.reading) { WritingRule.Sources(rows: reading.pieces, changes: reading.changes) }
        // Kept only beside the reading it was made from (an arrival check in `of` may have just dropped it).
        if cache.reading != nil { cache.ruleSources = made }
        return made
    }
    /// Every note, for going through many sermon leaves: each asked for its own, and a note fetch resolves every
    /// note's copies. Nil with unsaved edits. Kept until a save or arrival of notes (`stamp`).
    func noteRowsKept() -> [Note]? {
        guard !context.hasChanges else { return nil }
        let cache = LeafMigrationCache.of(context), stamp = LeafMigrationCache.stamp(of: ["Note"], for: context)
        // The rows belong to the context that read them: a throwaway context's (the reminders') die with it.
        if let kept = cache.everyNote, kept.stamp == stamp, kept.context === context { return kept.notes }
        ReaderWork.count("everyNoteRead")
        let notes = fetch(Note.self)
        cache.everyNote = (stamp, context, notes)
        return notes
    }
    func lateLeafCopyAncestry(_ note: String) -> [WritingRule.Piece] { LeafMigrationCache.of(context).index(self).ancestry[note] ?? [] }
    func leafMoveSnapshot(_ note: String) -> LeafMoveSnapshot? { LeafMigrationCache.of(context).index(self).snapshots[note] }
    func leafDrawingRoot(_ note: String, drawing: String) -> String? {
        leafMoveSnapshot(note)?.roots[drawing] ?? LeafMigrationCache.of(context).replays[note]?.roots[drawing]
    }
    func editedOnOlderDevice(_ note: String) -> Bool { LeafMigrationCache.of(context).index(self).older.contains(note) }
    /// Current legacy pages kept separately, either edited after the move or still arriving.
    func legacyNoteDrawings(_ note: Note, body: String? = nil) -> [String] {
        let raw = LeafMigrationCache.of(context).index(self).raw[note.uid] ?? []
        return body.map { text in DrawingFormat.references(in: text).filter(raw.contains) } ?? raw
    }

    /// Used by explicit ops/tests; background calls provide the worker's replay.
    @discardableResult func moveNoteHandwriting(_ note: Note, replay supplied: LeafMigration.Replay? = nil, saving: Bool = true) throws -> Bool {
        try requireHistoryNow()
        guard note.resource == StudyBible.id || Reading.BookID(resource: note.resource) != nil || SermonRecord.isPage(note.resource) else { return false }
        let cache = LeafMigrationCache.of(context)
        let all = readableWritingPieces()
        if leafMoveCompleted(note.uid, pieces: all) { cache.held[note.uid] = nil; return true }
        let replay = supplied ?? LeafMigration.replay(leafInput(note)), allChanges = fetch(WritingChange.self)
        if let reason = replay.held {
            cache.replays[note.uid] = replay
            cache.held[note.uid] = reason
            return false
        }
        cache.replays[note.uid] = replay
        let knownRevisions = Set(fetch(NoteRevision.self).map(\.uid))
        if fetch(WorkInProgress.self).contains(where: { $0.noteUID == note.uid && $0.baseRevision.map { !knownRevisions.contains($0) } == true }) {
            cache.held[note.uid] = "A possible copied page is waiting for its source revision"; return false
        }
        let proofs = recoveredLeafCopyProofs(note.uid, replay: replay)
        let provedIDs = Set(proofs.flatMap { $0.ancestry.keys })
        if let reason = ambiguousLeafCopy(note.uid, replay: replay, pieces: all, changes: allChanges, proving: provedIDs) {
            cache.held[note.uid] = reason; return false
        }
        cache.held[note.uid] = nil
        guard !replay.roots.isEmpty else { return false }
        let session = SermonRecord.sermonUID(of: note.resource)
        if session != nil, !Store.n4Backup, !context.container.configurations.allSatisfy(\.isStoredInMemoryOnly) {
            cache.held[note.uid] = "A checked backup is needed before moving sermon handwriting"; return false
        }
        if let session, sermon(session) == nil { cache.held[note.uid] = "The sermon has not arrived"; return false }
        let uid = handwritingLeafUID(note)
        let target = try session.flatMap(sermon).map { try sermonLeaf($0, saving: false, includingRemoved: true) } ?? leaf(uid) ?? WritingLeaf(uid: uid, anchor: leafAnchor(after: note.anchor), noteUID: note.uid, title: note.title, at: note.createdAt)
        if leaf(uid) == nil { context.insert(target) }
        let excluded = WritingRule.erasedBodies(pieces: all.map(WritingRule.piece), changes: allChanges.map(WritingRule.change), excludingNote: note.uid)
        let copied = Set(copiedLeafElements(note.uid, replay: replay, pieces: all).map(\.id)).union(provedIDs)
        // The uids a note's move could make again: every one is a note's piece, so the study's rows hold them
        // all (lane journal: not every journal day's piece read to move one note).
        var pieces = Set(studyWritingPieces().map(\.uid)), ids = Set(allChanges.map(\.uid))
        // Index identities only; each removal and return keeps its original per-element UID.
        var removals: [String: [WritingChange]] = [:]
        for change in allChanges where change.placeUID == uid && change.action == "remove" {
            for element in change.elementIDs { removals[element, default: []].append(change) }
        }
        func insert(_ change: WritingChange) {
            guard ids.insert(change.uid).inserted else { return }
            context.insert(change)
            if change.action == "remove" {
                for element in change.elementIDs { removals[element, default: []].append(change) }
            }
        }
        for proof in proofs {
            let id = WritingRule.contentUID(["leaf-copy-proof", note.uid, proof.page, WritingRule.json(proof.ancestry)])
            guard pieces.insert(id).inserted, let revision = replay.coveredRevisions[proof.revision] else { continue }
            let piece = WritingPiece(uid: id, placeKind: "leaf", placeUID: uid, anchor: target.anchor, space: "drawing-1000",
                elements: [], noteUID: note.uid, replaces: proof.ancestry, sourceRecordUID: "leaf-revision/" + proof.revision, createdAt: revision.at, device: "")
            piece.pageUID = handwritingPageUID(note, root: proof.page); piece.sessionUID = session; context.insert(piece)
        }
        // Copy roots whose additions were withheld still have erase ancestry. Persist them
        // undrawn, so completion remains safe before the detached replay cache warms on launch.
        let seeds = replay.firstElements.values.flatMap { $0 }.filter { copied.contains($0.id) }.sorted { $0.id < $1.id }
        if !seeds.isEmpty {
            let id = WritingRule.contentUID(["leaf-copy-seed", note.uid] + seeds.map(\.id))
            if pieces.insert(id).inserted {
                let seed = WritingPiece(uid: id, placeKind: "leaf", placeUID: uid, anchor: target.anchor, space: "drawing-1000",
                    elements: seeds, noteUID: note.uid, sourceRecordUID: "leaf-copy-seed/" + note.uid, createdAt: note.createdAt, device: "")
                seed.sessionUID = session; context.insert(seed)
            }
        }
        for step in replay.steps {
            let kept = step.added.filter { !copied.contains($0.element.id) || !excluded.contains($0.element.body) }
            for source in replay.pagesByRevision[step.uid] ?? [] {
                let page = source.root, values = kept.filter { $0.pageUID == page }.map(\.element)
                let id = LeafMoveSnapshot.pieceUID(note:note.uid,step:step.uid,root:page,elements:values)
                if pieces.insert(id).inserted {
                    let piece = WritingPiece(uid: id, placeKind: "leaf", placeUID: uid, anchor: target.anchor, space: "drawing-1000",
                        elements: values, noteUID: note.uid, sourceRecordUID: "leaf-revision/" + step.uid, createdAt: step.at, device: "")
                    piece.pageUID = handwritingPageUID(note, root: page); piece.sessionUID = session; piece.pageGeometryJSON = WritingLeaves.Geometry(source.drawing).json
                    context.insert(piece)
                }
            }
        }
        for step in replay.steps {
            for element in step.removed.sorted() {
                insert(WritingChange(uid: WritingRule.contentUID(["leaf-drop", note.uid, step.uid, element]), placeUID: uid,
                    action: "remove", elementIDs: [element], sourceRecordUID: "leaf-revision/" + step.uid, createdAt: step.at, device: ""))
            }
            for element in step.returned.sorted() {
                // Only ancestor legacy drops are restored; independent erases are never undone.
                for removal in removals[element] ?? [] where
                    removal.sourceRecordUID.map({ step.ancestors.contains(String($0.dropFirst("leaf-revision/".count))) && $0.hasPrefix("leaf-revision/") }) == true {
                    insert(WritingChange(uid: WritingRule.contentUID(["leaf-return", note.uid, step.uid, removal.uid]), placeUID: uid,
                        action: "restore", undoes: removal.uid, sourceRecordUID: "leaf-revision/" + step.uid, createdAt: step.at, device: ""))
                }
            }
        }
        guard leafMigrationCovered(note, replay: replay, all: readableWritingPieces(), allChanges: fetch(WritingChange.self)) else {
            cache.held[note.uid] = "Handwriting counts did not match"; return false
        }
        let withheld = Set(replay.steps.flatMap(\.added).filter { copied.contains($0.element.id) && excluded.contains($0.element.body) }.map { $0.element.id })
        let snapshot = LeafMoveSnapshot(replay,note:note.uid,excluded:withheld)
        let marker = WritingPiece(uid: snapshot.uid(note.uid), placeKind: "leaf", placeUID: uid,
            anchor: target.anchor, space: "drawing-1000", elements: [], noteUID: note.uid,
            sourceRecordUID: "leaf-moved/" + note.uid, createdAt: note.createdAt, device: "")
        marker.sessionUID = session
        marker.leafMoveJSON = snapshot.json
        context.insert(marker); cache.coverage = nil
        if saving, context.hasChanges { try context.save() }
        try moveLeafFlags(note, replay: replay, leaf: target, saving: saving)
        return true
    }
}

extension AppModel {
    @discardableResult
    func moveLeavesInBackground(replaying: @escaping @Sendable (LeafMigration.Input) async -> LeafMigration.Replay = { input in
        await Task.detached(priority: .utility) { LeafMigration.replay(input) }.value
    }) -> Task<Void, Never>? {
        guard historyIsNow, !defersLeafStartup else { return nil }
        let study = studyAccess
        guard let cache = study.withActions({ LeafMigrationCache.of($0.context) }) else { return nil }
        guard Store.n3Backup else { pulse.ledger.leavesWait = true; return nil }
        pulse.ledger.sermonLeavesWait = !Store.n4Backup
        if cache.running { cache.again = true; return nil }
        cache.running = true
        return Task { @MainActor [weak self] in
            defer {
                cache.running = false
                if cache.again { cache.again = false; self?.moveLeavesInBackground() }
            }
            guard self?.defersLeafStartup == false else { return }
            let heldBefore = cache.held
            let uids: [String] = study.withActions { actions -> [String] in
                // Only revisions whose words can hold a drawing's link are read whole (every link
                // has "](drawing:"; the pattern still decides), and the completed notes come from
                // the coverage index finishLeafStartup has already built from the same pieces.
                let handwritten = Set(actions.fetch(NoteRevision.self, #Predicate { $0.body.contains("](drawing:") })
                    .filter { !DrawingFormat.references(in: $0.body).isEmpty }.map(\.noteUID))
                let completed = cache.index(actions).completed
                cache.held = cache.held.filter { !completed.contains($0.key) }
                return actions.fetch(Note.self).filter { handwritten.contains($0.uid) && ($0.resource == StudyBible.id || Reading.BookID(resource: $0.resource) != nil || (Store.n4Backup && SermonRecord.isPage($0.resource))) && !completed.contains($0.uid) }.map(\.uid)
            } ?? []
            var attempted = false
            for uid in uids {
                // Typed-only notes never reach this loop; every candidate yields before its
                // actor-bound metadata/bytes are captured, including missing/held pages.
                await Task.yield()
                guard !Task.isCancelled else { return }
                guard let input = study.withActions({ actions -> LeafMigration.Input? in
                    guard !cache.index(actions).completed.contains(uid) else { return nil }
                    return actions.note(uid).map { actions.leafInput($0) }
                }) ?? nil else { if study.isAvailable { continue }; return }
                guard !input.bytes.isEmpty || input.revisions.contains(where: { !DrawingFormat.references(in: $0.body).isEmpty }) else { continue }
                let replay: LeafMigration.Replay
                if cache.signatures[uid] == input.signature, let known = cache.replays[uid] { replay = known }
                else {
                    replay = await replaying(input)
                    guard !Task.isCancelled else { return }
                }
                guard self?.historyIsNow == true else { return }
                // A model, actions or a strong container reference must never cross the wait.
                // Re-fetch the original study; a closed/reset study simply has no work to apply.
                guard let _ = study.withActions({ actions in
                    guard !cache.index(actions).completed.contains(uid), let note = actions.note(uid),
                          actions.leafInput(note).signature == input.signature else { return }
                    attempted = true
                    cache.signatures[uid] = input.signature
                    do { _ = try actions.moveNoteHandwriting(note, replay: replay) }
                    catch { cache.held[uid] = "Writing could not be saved: " + error.localizedDescription }
                }) else { return }
                await Task.yield()
            }
            guard study.isAvailable, let self else { return }
            // Each of these is observed: set only what changed, and redraw the writing only after a
            // move was tried or what is held changed. A pass with nothing to move (every launch
            // once the study has moved) built the reader again for nothing (lane N3's gate).
            let older = study.withActions { cache.index($0).older.count } ?? 0
            if pulse.ledger.heldLeaves != cache.held.count { pulse.ledger.heldLeaves = cache.held.count }
            let olderChanged = pulse.ledger.olderDeviceLeaves != older
            if olderChanged { pulse.ledger.olderDeviceLeaves = older }
            if attempted || cache.held != heldBefore || olderChanged { writingRevision += 1 }
        }
    }
}
