import SwiftData
import XCTest

/// Lane N2 (docs/lanes/n2-writing-pieces.md): writing kept as pieces, never overwritten. What a place
/// shows is a pure function of its rows, so every order of the same rows shows the same page.
@MainActor
final class WritingPiecesTests: XCTestCase {
    typealias Piece = WritingRule.Piece
    typealias Change = WritingRule.Change

    func element(_ id: String) -> WritingElement { WritingElement(id: id, kind: "stroke", body: "{\"n\":\"\(id)\"}") }
    func piece(_ uid: String, _ ids: [String], replaces: [String: [String]] = [:], at t: Double) -> Piece {
        Piece(uid: uid, elements: ids.map(element), replaces: replaces, createdAt: Date(timeIntervalSince1970: t))
    }
    func shown(_ pieces: [Piece], _ changes: [Change]) -> [String] { WritingRule.shown(pieces: pieces, changes: changes).map(\.id) }

    // MARK: The rule

    /// Two devices write to one place before they hear of each other: both sides' strokes show
    /// (with one blob per place, the last writer won and the other's strokes were lost).
    func testTwoDevicesWritingOnePlaceBothShow() {
        let mac = piece("p-mac", ["a", "b"], at: 1), ipad = piece("p-ipad", ["c"], at: 2)
        XCTAssertEqual(Set(shown([mac, ipad], [])), ["a", "b", "c"])
        XCTAssertEqual(shown([ipad, mac], []), shown([mac, ipad], []), "order changed the page")
    }

    /// Two removals of one stroke and one restore: still removed. A restore of the one removal: back.
    func testARemovalIsTakenBackOnlyByARestoreNamingIt() {
        let p = piece("p", ["a"], at: 1)
        let r1 = Change(uid: "r1", remove: true, elementIDs: ["a"]), r2 = Change(uid: "r2", remove: true, elementIDs: ["a"])
        let back1 = Change(uid: "u1", remove: false, elementIDs: [], undoes: "r1")
        XCTAssertEqual(shown([p], [r1, r2, back1]), [])
        XCTAssertEqual(shown([p], [r1, back1]), ["a"])
    }

    /// A lasso move on one device and an erase on another: the stroke stays erased, not moved.
    /// Erasing one stroke of a moved group hides only that stroke. Erase vs two moves in a row: erased.
    func testAMoveNeverBringsBackAnErasedStroke() {
        let p = piece("p", ["a", "b"], at: 1)
        let move = piece("m", ["a2", "b2"], replaces: ["a2": ["a"], "b2": ["b"]], at: 2)
        let moved = Change(uid: "mv", remove: true, elementIDs: ["a", "b"], byPiece: "m")
        let erase = Change(uid: "er", remove: true, elementIDs: ["a"])
        XCTAssertEqual(shown([p, move], [moved, erase]), ["b2"], "the erased stroke came back moved")
        let second = piece("m2", ["a3"], replaces: ["a3": ["a2"]], at: 3)
        let moved2 = Change(uid: "mv2", remove: true, elementIDs: ["a2"], byPiece: "m2")
        XCTAssertEqual(shown([p, move, second], [moved, moved2, erase]), ["b2"], "two moves brought it back")
        let eraseMoved = Change(uid: "er2", remove: true, elementIDs: ["b2"])
        XCTAssertEqual(shown([p, move], [moved, eraseMoved]), ["a2"])
    }

    /// Two devices replacing one stroke at once (a move and a recolour): both results show.
    func testConcurrentReplacementsBothShow() {
        let p = piece("p", ["a"], at: 1)
        let move = piece("m", ["a-moved"], replaces: ["a-moved": ["a"]], at: 2)
        let recolour = piece("c", ["a-blue"], replaces: ["a-blue": ["a"]], at: 2)
        let changes = [Change(uid: "x", remove: true, elementIDs: ["a"], byPiece: "m"), Change(uid: "y", remove: true, elementIDs: ["a"], byPiece: "c")]
        XCTAssertEqual(Set(shown([p, move, recolour], changes)), ["a-moved", "a-blue"])
    }

    /// A "history-remove" (lane N7's Bring Back of a place to a moment) hides only what it names:
    /// a move of that element made on another device still shows; a restore takes it back.
    func testAHistoryRemoveHidesOnlyWhatItNames() {
        let p = piece("p", ["a", "b"], at: 1)
        let move = piece("m", ["a2"], replaces: ["a2": ["a"]], at: 2)
        let moved = Change(uid: "mv", remove: true, elementIDs: ["a"], byPiece: "m")
        let back = Change(uid: "h", remove: true, elementIDs: ["a", "b"], carries: false)
        XCTAssertEqual(shown([p, move], [moved, back]), ["a2"], "the move made elsewhere was hidden")
        let erase = Change(uid: "e", remove: true, elementIDs: ["a"])
        XCTAssertEqual(shown([p, move], [moved, erase]), ["b"], "an ordinary erase is still carried")
        XCTAssertEqual(Set(shown([p], [back, Change(uid: "u", remove: false, elementIDs: [], undoes: "h")])), ["a", "b"])
    }

    /// An action a later build adds is kept, goes out with the archive, and changes nothing shown.
    func testAnActionThisBuildDoesntKnowChangesNothingAndIsKept() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let actions = StudyActions(context: container.mainContext)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        try actions.addPiece(placeKind: "margin", place: "s", anchor: anchor, space: "page-ref18", elements: [element("a")])
        container.mainContext.insert(WritingChange(placeUID: "s", action: "fold-away", elementIDs: ["a"], device: "later"))
        try actions.removeElements(["a"], place: "s", onlyThese: true)
        try container.mainContext.save()
        XCTAssertTrue(actions.shownElements(place: "s").isEmpty, "the history-remove didn't hide it")
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        let rows = try XCTUnwrap(archive["writing_changes"] as? [[String: Any]])
        XCTAssertEqual(Set(rows.compactMap { $0["action"] as? String }), ["fold-away", "history-remove"])
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library)
        XCTAssertEqual(Set(StudyActions(context: fresh.mainContext).writingChanges(place: "s").map(\.action)), ["fold-away", "history-remove"],
                       "an action this build doesn't know was dropped on import")
        _ = fresh
    }

    /// Seeded random adds, removes, restores and moves over three devices, each order of their rows:
    /// every order shows the same set; nothing removed shows; nothing added and never removed is lost.
    func testEveryOrderOfTheSameRowsShowsTheSamePage() {
        var rng = SeededRandom(seed: 20261029)
        for _ in 0..<200 {
            var pieces: [Piece] = [], changes: [Change] = [], ids: [String] = []
            for step in 0..<Int(rng.next() % 30 + 5) {
                let device = "d\(rng.next() % 3)"
                switch rng.next() % 4 {
                case 0, 1:
                    let new = (0..<Int(rng.next() % 3 + 1)).map { "\(device)-e\(step)-\($0)" }
                    pieces.append(piece("\(device)-p\(step)", new, at: Double(step)))
                    ids += new
                case 2 where !ids.isEmpty:
                    changes.append(Change(uid: "\(device)-r\(step)", remove: true, elementIDs: [ids[Int(rng.next() % UInt64(ids.count))]]))
                case 3 where !changes.isEmpty:
                    let removals = changes.filter(\.remove)
                    if let r = removals.isEmpty ? nil : removals[Int(rng.next() % UInt64(removals.count))] {
                        changes.append(Change(uid: "\(device)-u\(step)", remove: false, elementIDs: [], undoes: r.uid))
                    }
                default:
                    if let old = ids.isEmpty ? nil : ids[Int(rng.next() % UInt64(ids.count))] {
                        let new = "\(device)-mv\(step)"
                        pieces.append(piece("\(device)-mp\(step)", [new], replaces: [new: [old]], at: Double(step)))
                        changes.append(Change(uid: "\(device)-mr\(step)", remove: true, elementIDs: [old], byPiece: "\(device)-mp\(step)"))
                        ids.append(new)
                    }
                }
            }
            let reference = Set(shown(pieces, changes))
            for _ in 0..<5 {
                XCTAssertEqual(Set(shown(pieces.shuffled(using: &rng), changes.shuffled(using: &rng))), reference, "an order changed the page")
            }
            let undone = Set(changes.filter { !$0.remove }.compactMap(\.undoes))
            let standing = Set(changes.filter { $0.remove && !undone.contains($0.uid) }.flatMap(\.elementIDs))
            XCTAssertTrue(reference.isDisjoint(with: standing), "a removed stroke shows")
            let replacing = Set(pieces.flatMap { $0.replaces.keys })
            let neverTouched = Set(pieces.flatMap { $0.elements.map(\.id) }).subtracting(changes.flatMap(\.elementIDs)).subtracting(replacing)
            XCTAssertTrue(neverTouched.isSubset(of: reference), "a stroke added and never removed was lost")
        }
    }

    // MARK: In the study

    /// Pieces whose kind, space or later-lane attributes this build doesn't know (N3's leaves, N4's
    /// scroll, a page-uid) are kept and drawn nowhere, never as margin ink on the Bible.
    func testUnknownPiecesAreKeptAndDrawnNowhere() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let actions = StudyActions(context: container.mainContext)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        try actions.addPiece(placeKind: "margin", place: "section-1", anchor: anchor, space: "page-ref18", elements: [element("known")])
        for (kind, space) in [("leaf", "page-ref18"), ("scroll", "page-ref18"), ("margin", "drawing-1000")] {
            try actions.addPiece(placeKind: kind, place: "section-1", anchor: anchor, space: space, elements: [element("\(kind)-\(space)")])
        }
        let later = try actions.addPiece(placeKind: "margin", place: "section-1", anchor: anchor, space: "page-ref18", elements: [element("paged")])
        later.pageUID = "leaf-page-1"
        try container.mainContext.save()
        XCTAssertEqual(actions.shownElements(place: "section-1").map(\.id), ["known"])
        XCTAssertEqual(actions.writingPieces(place: "section-1").count, 5, "a piece this build doesn't know was dropped")
    }
}

/// A small seeded generator, so the property test is the same every run.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
