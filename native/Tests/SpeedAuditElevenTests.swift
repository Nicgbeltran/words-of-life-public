import SwiftData
import XCTest

/// Lane speed-audit-11 (2026-11-08): the rule's study-wide inputs (`WritingRule.Sources`: every piece as
/// the rule reads it, each element's owners, the erases outside a note) are worked out once per reading
/// and kept with it, not again for each leaf. Kept, patched or rebuilt, they show what the whole rule shows.
@MainActor final class SpeedAuditElevenTests: XCTestCase {
    typealias Piece = WritingRule.Piece
    typealias Change = WritingRule.Change
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-11-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }
    private static let strokes: [DrawingData.Stroke] = (0..<4).map { (n: Int) -> DrawingData.Stroke in
        let x: Double = 10 + Double(n) * 7, y: Double = 30 + Double(n) * 5
        let points: [[Double]] = [[x, 10, 0.5], [40, y, 0.7]]
        return DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: points)
    }
    private func element(_ id: String, body n: Int) -> WritingElement { WritingElement.make(Self.strokes[n % Self.strokes.count], kind: "stroke", id: id) }
    private func row(_ uid: String, place: String, note: String?, elements: [WritingElement], replaces: [String: [String]] = [:], at step: Int) throws -> WritingPiece {
        let made = WritingPiece(uid: uid, placeKind: "leaf", placeUID: place, anchor: try anchor(), space: "drawing-1000", elements: elements,
                                noteUID: note, replaces: replaces, createdAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(step)), device: "Test")
        made.pageUID = "page-1"  // a leaf's piece is drawn on a page
        return made
    }

    /// Seeded writing over three places and four owners (one without a note): new strokes, cross-note copies
    /// (a replacement naming another note's stroke, often with its very body), standing erases and their undos.
    /// For each place the kept sources show exactly what the rule shows from every piece, with and without
    /// copy seeds as ancestry; sources built in two parts (`adding`, as a patch adds) are the same as built at once.
    func testTheKeptSourcesShowWhatTheWholeRuleShows() throws {
        var rng = SeededRandom(seed: 20261108)
        let notes: [String?] = ["n0", "n1", "n2", nil], places = ["leaf-a", "leaf-b", "leaf-c"]
        var compared = 0, copiedSeen = 0
        for round in 0..<120 {
            var rows: [WritingPiece] = [], changes: [Change] = [], ids: [(id: String, body: Int)] = []
            for step in 0..<Int(rng.next() % 28 + 6) {
                let note = notes[Int(rng.next() % 4)], place = places[Int(rng.next() % 3)]
                switch rng.next() % 6 {
                case 0, 1:
                    let new = (0..<Int(rng.next() % 3 + 1)).map { (id: "r\(round)-e\(step)-\($0)", body: Int(rng.next() % 4)) }
                    rows.append(try row("r\(round)-p\(step)", place: place, note: note, elements: new.map { element($0.id, body: $0.body) }, at: step))
                    ids += new
                case 2 where !ids.isEmpty:
                    let old = ids[Int(rng.next() % UInt64(ids.count))]
                    let new = (id: "r\(round)-c\(step)", body: rng.next() % 3 == 0 ? Int(rng.next() % 4) : old.body)
                    rows.append(try row("r\(round)-cp\(step)", place: place, note: note, elements: [element(new.id, body: new.body)],
                                        replaces: [new.id: [old.id]], at: step))
                    ids.append(new)
                case 3 where !ids.isEmpty:
                    changes.append(Change(uid: "r\(round)-x\(step)", remove: true, elementIDs: [ids[Int(rng.next() % UInt64(ids.count))].id]))
                case 4 where !changes.isEmpty:
                    let removals = changes.filter(\.remove)
                    if let r = removals.isEmpty ? nil : removals[Int(rng.next() % UInt64(removals.count))] {
                        changes.append(Change(uid: "r\(round)-u\(step)", remove: false, elementIDs: [], undoes: r.uid))
                    }
                default:
                    if !ids.isEmpty {  // a move's removal (by a piece) and a history-remove: neither is a standing erase
                        let id = ids[Int(rng.next() % UInt64(ids.count))].id
                        changes.append(Change(uid: "r\(round)-m\(step)", remove: true, elementIDs: [id], byPiece: rng.next() % 2 == 0 ? "r\(round)-p0" : nil,
                                              carries: rng.next() % 2 == 0))
                    }
                }
            }
            let sources = WritingRule.Sources(rows: rows, changes: changes)
            let k = rows.isEmpty ? 0 : Int(rng.next() % UInt64(rows.count + 1)), j = changes.isEmpty ? 0 : Int(rng.next() % UInt64(changes.count + 1))
            let parts = WritingRule.Sources(rows: Array(rows[..<k]), changes: Array(changes[..<j]))
                .adding(rows: Array(rows[k...]), changes: Array(changes[j...]))
            XCTAssertEqual(parts.owners, sources.owners, "owners built in two parts")
            XCTAssertEqual(parts.pieces, sources.pieces)
            XCTAssertEqual(parts.changes, sources.changes)
            XCTAssertEqual(parts.rows.map(\.uid), rows.map(\.uid))
            for place in places {
                let mine = rows.filter { $0.placeUID == place }
                let seeds: [Piece] = mine.filter { _ in rng.next() % 3 == 0 }.map { var p = WritingRule.piece($0); p.copiedIDs = Set(p.elements.map(\.id)); return p }
                for ancestry in [[], seeds] {
                    let whole = WritingRule.shown(pieces: mine.map(WritingRule.piece), changes: changes,
                                                  eraseSources: rows.map(WritingRule.piece), ancestrySources: ancestry)
                    XCTAssertEqual(WritingRule.shown(pieces: sources.pieces { $0.placeUID == place }, sources: sources, ancestrySources: ancestry), whole,
                                   "round \(round), \(place): the kept sources")
                    XCTAssertEqual(WritingRule.shown(pieces: parts.pieces { $0.placeUID == place }, sources: parts, ancestrySources: ancestry), whole,
                                   "round \(round), \(place): sources built in two parts")
                    compared += 1
                }
                let ordered = mine.map(WritingRule.piece)
                if !WritingRule.copiedIDs(pieces: ordered, sources: rows.map(WritingRule.piece)).isEmpty { copiedSeen += 1 }
            }
            for note in notes {
                XCTAssertEqual(sources.erasedBodies(excludingNote: note), WritingRule.erasedBodies(pieces: rows.map(WritingRule.piece), changes: changes, excludingNote: note))
                XCTAssertEqual(sources.erasedBodies(excludingNote: note), sources.erasedBodies(excludingNote: note), "kept answers the same")
            }
        }
        XCTAssertGreaterThan(compared, 600)
        XCTAssertGreaterThan(copiedSeen, 50, "the seeded writing reaches the copy rule")
    }

    /// The sources are kept with the reading: built once for every leaf, patched with a page's own announced
    /// writing (the same as built again from the patched reading), and gone with a save that drops the reading.
    func testTheSourcesAreKeptPatchedAndDroppedWithTheReading() throws {
        let leafA = WritingLeaf(uid: "speed-11-a", anchor: try anchor(2)), leafB = WritingLeaf(uid: "speed-11-b", anchor: try anchor(4))
        context.insert(leafA); context.insert(leafB)
        context.insert(try row("speed-11-pa", place: leafA.uid, note: nil, elements: [element("speed-11-pa/0", body: 0)], at: 1))
        context.insert(try row("speed-11-pb", place: leafB.uid, note: nil, elements: [element("speed-11-pb/0", body: 1)], at: 2))
        try context.save()
        let built = count("leafRuleSourcesBuilt")
        XCTAssertEqual(actions.leafElements(leafA).map(\.id), ["speed-11-pa/0"])
        XCTAssertEqual(actions.leafElements(leafB).map(\.id), ["speed-11-pb/0"])
        XCTAssertEqual(count("leafRuleSourcesBuilt"), built + 1, "one build for both leaves")
        let first = actions.acceptedLeafRuleSources()
        XCTAssertTrue(actions.acceptedLeafRuleSources() === first, "kept")
        XCTAssertEqual(Set(first.rows.map(\.uid)), ["speed-11-pa", "speed-11-pb"])

        // A page's own announced writing: the reading and the sources take its row in.
        context.insert(try row("speed-11-pa2", place: leafA.uid, note: nil, elements: [element("speed-11-pa2/0", body: 2)], at: 3))
        actions.announceWritingSave(place: leafA.uid)
        try context.save()
        let patched = actions.acceptedLeafRuleSources()
        XCTAssertEqual(count("leafRuleSourcesBuilt"), built + 1, "patched, not built again")
        XCTAssertFalse(patched === first)
        let reading = actions.acceptedLeafReading()
        let rebuilt = WritingRule.Sources(rows: reading.pieces, changes: reading.changes)
        XCTAssertEqual(patched.rows.map(\.uid), reading.pieces.map(\.uid), "the sources' rows are the patched reading")
        XCTAssertEqual(patched.pieces, rebuilt.pieces)
        XCTAssertEqual(patched.owners, rebuilt.owners)
        XCTAssertEqual(patched.changes, rebuilt.changes)
        XCTAssertEqual(actions.leafElements(leafA).map(\.id), ["speed-11-pa/0", "speed-11-pa2/0"])
        LeafMigrationCache.of(context).dropForTests()
        XCTAssertEqual(actions.leafElements(leafA).map(\.id), ["speed-11-pa/0", "speed-11-pa2/0"], "the same once rebuilt")
        XCTAssertEqual(count("leafRuleSourcesBuilt"), built + 2)

        // A save nobody announced drops the reading, and the sources with it.
        _ = actions.acceptedLeafRuleSources()
        context.insert(try row("speed-11-pb2", place: leafB.uid, note: nil, elements: [element("speed-11-pb2/0", body: 3)], at: 4))
        try context.save()
        XCTAssertNil(LeafMigrationCache.of(context).ruleSources)
        XCTAssertEqual(Set(actions.acceptedLeafRuleSources().rows.map(\.uid)), ["speed-11-pa", "speed-11-pa2", "speed-11-pb", "speed-11-pb2"])
        XCTAssertEqual(count("leafRuleSourcesBuilt"), built + 3)
    }

    /// With unsaved edits nothing is kept: the sources are built from what the context holds now.
    func testUnsavedEditsBuildFreshSourcesAndKeepNone() throws {
        let leaf = WritingLeaf(uid: "speed-11-u", anchor: try anchor(2))
        context.insert(leaf)
        context.insert(try row("speed-11-pu", place: leaf.uid, note: nil, elements: [element("speed-11-pu/0", body: 0)], at: 1))
        try context.save()
        _ = actions.acceptedLeafRuleSources()
        context.insert(try row("speed-11-pu2", place: leaf.uid, note: nil, elements: [element("speed-11-pu2/0", body: 1)], at: 2))
        XCTAssertTrue(context.hasChanges)
        XCTAssertEqual(Set(actions.acceptedLeafRuleSources().rows.map(\.uid)), ["speed-11-pu", "speed-11-pu2"], "what the context holds now")
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), ["speed-11-pu/0", "speed-11-pu2/0"])
        XCTAssertEqual(actions.leafElements(leaf, page: "page-1").count, 2, "a page's share, from the same reading")
        context.rollback()
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), ["speed-11-pu/0"], "the kept reading, unchanged by the rolled-back edit")
    }
}
