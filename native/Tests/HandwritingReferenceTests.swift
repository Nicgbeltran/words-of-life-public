import Foundation
import SwiftData
import XCTest

@MainActor
final class HandwritingReferenceTests: XCTestCase {
    func fixture(resource: String = "NASB95", verse: Int = 28, kind: String = "leaf", end: Int? = nil) async throws -> HandwritingHit {
        let e = WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [200, 70, 0.5]]), kind: "stroke", id: "element")
        let s = HandwritingSourceSnapshot(uid: "piece", place: "leaf", kind: kind, resource: resource, book: "Romans", chapter: 8, verse: verse, offset: 0,
            space: "drawing-1000", page: "page", note: nil, session: kind == "sermon" ? "session" : nil, title: "Synthetic", created: .now,
            elements: WritingElement.encode([e]), replaces: "{}", geometry: nil, migrated: false, endVerse: end)
        let inventory = HandwritingInventory(sources: [s], changes: [])
        let places = try await Task.detached { try PieceHandwritingStore.places(inventory) }.value
        let indexed = try await PieceHandwritingStore(folder: nil).read(XCTUnwrap(places.first), recognize: { _ in [.init(text: "Lev 11:44", x: 8, y: 18, width: 200, height: 60)] })
        let hits = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: inventory, query: "Lev") }
        return try XCTUnwrap(hits.first)
    }
    let books = [(name: "Romans", chapters: 16), (name: "Leviticus", chapters: 27)]
    func testBibleLeafOffersBothEndpointsButMakesNoLink() async throws {
        let hit = try await fixture(), books = books
        let offers = await LatestSearch.onWorker { PieceHandwritingStore.references(hit, books: books, choices: []) }
        XCTAssertEqual(offers.first?.from.label, "Romans 8:28")
        XCTAssertEqual(offers.first?.to.label, "Leviticus 11:44")
        XCTAssertEqual(offers.first?.hit.line.elementIDs, ["element"])
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertTrue(StudyActions(context: container.mainContext).fetch(PassageLink.self).isEmpty, "reading a reference must not link it")
    }
    func testAnchoredRangeAndMovedSourceRequireTheOfferedEndpoints() async throws {
        let hit = try await fixture(kind: "room", end: 30), books = books
        let refs = await LatestSearch.onWorker { PieceHandwritingStore.references(hit, books: books, choices: []) }
        XCTAssertEqual(refs.first?.from.start, 28)
        XCTAssertEqual(refs.first?.from.end, 30)
        let offered = try XCTUnwrap(refs.first)
        var movedHit = hit; movedHit.place.source.verse = 29
        let moved = movedHit
        let now = await LatestSearch.onWorker { PieceHandwritingStore.references(moved, books: books, choices: []) }
        XCTAssertFalse(try XCTUnwrap(now.first).matches(offered), "moving the same ink cannot silently change the endpoints of an open confirmation")
    }
    func testBooksUnplacedSermonsAndPartlyErasedReferencesOfferNothing() async throws {
        let books = books
        let book = try await fixture(resource: "book:test"), unplaced = try await fixture(verse: 0, kind: "sermon")
        var erased = try await fixture(); erased.line.elementIDs.insert("erased")
        for hit in [book, unplaced, erased] {
            let refs = await LatestSearch.onWorker { PieceHandwritingStore.references(hit, books: books, choices: []) }
            XCTAssertTrue(refs.isEmpty)
        }
        let placedSermon = try await fixture(kind: "sermon")
        XCTAssertEqual(placedSermon.place.source.session, "session")
        let refs = await LatestSearch.onWorker { PieceHandwritingStore.references(placedSermon, books: books, choices: []) }
        XCTAssertEqual(refs.first?.from.start, 28)
    }
    func testConfirmTwiceKeepsOneBidirectionalLinkAndExistingNotes() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let from = Daily.Passage(book: "Romans", chapter: 8, start: 28, end: 28), to = Daily.Passage(book: "Leviticus", chapter: 11, start: 44, end: 44)
        let original = try actions.link(from, to: to, note: "My own words")
        XCTAssertEqual(try actions.link(to, to: from, note: "From your handwriting", keepNote: true).uid, original.uid)
        XCTAssertEqual(original.note, "My own words")
        try actions.remove(original)
        XCTAssertEqual(try actions.link(from, to: to, note: "From your handwriting", keepNote: true).uid, original.uid)
        XCTAssertNil(original.deletedAt); XCTAssertEqual(original.note, "My own words")
        XCTAssertEqual(actions.fetch(PassageLink.self).count, 1)
        _ = try actions.link(from, to: to, note: "The documented link op still updates")
        XCTAssertEqual(original.note, "The documented link op still updates")
        XCTAssertEqual(actions.links(book: "Romans", chapter: 8).count, 1)
        XCTAssertEqual(actions.links(book: "Leviticus", chapter: 11).count, 1)
    }
    func testDenialSurvivesCorrectionResetAndRecognizerBump() async throws {
        var hit = try await fixture(), books = books
        let choice = ReferenceChoice.Snapshot(uid: "answer", pieceUID: hit.pieceUID, reference: "Leviticus 11:44", elements: hit.line.elementIDs, action: "notReference", undoes: nil)
        hit.corrected = true
        let corrected = hit
        let during = await LatestSearch.onWorker { PieceHandwritingStore.references(corrected, books: books, choices: [choice]) }
        XCTAssertTrue(during.isEmpty)
        hit.corrected = false; hit.line.recognizerVersion += 1; hit.line.id = "new-recognition-line"
        let reread = hit
        let after = await LatestSearch.onWorker { PieceHandwritingStore.references(reread, books: books, choices: [choice]) }
        XCTAssertTrue(after.isEmpty, "a correction or new line identity cannot erase his answer")
    }

    func testTwoDevicesDenialsSurviveResegmentationMovesAndNamedTakeBack() {
        let first = ReferenceChoice.Snapshot(uid: "a", pieceUID: "old", reference: "Leviticus 11:44", elements: ["a1"], action: "notReference", undoes: nil)
        let second = ReferenceChoice.Snapshot(uid: "b", pieceUID: "other", reference: "Leviticus 11:44", elements: ["b1"], action: "notReference", undoes: nil)
        let undo = ReferenceChoice.Snapshot(uid: "undo", pieceUID: "old", reference: first.reference, elements: ["a1"], action: "takeBack", undoes: "a")
        let graph = ["new": ["a1"], "newer": ["new"], "bnew": ["b1"]]
        for choices in [[first, second], [second, first, first]] {
            XCTAssertTrue(ReferenceChoice.denied(reference: first.reference, elements: ["newer"], choices: choices, replacements: graph))
            XCTAssertTrue(ReferenceChoice.denied(reference: first.reference, elements: ["bnew"], choices: choices, replacements: graph))
            XCTAssertFalse(ReferenceChoice.denied(reference: "Romans 8:28", elements: ["newer"], choices: choices, replacements: graph))
        }
        for choices in [[undo, first, second], [second, first, undo]] {
            XCTAssertFalse(ReferenceChoice.denied(reference: first.reference, elements: ["newer"], choices: choices, replacements: graph))
            XCTAssertTrue(ReferenceChoice.denied(reference: first.reference, elements: ["bnew"], choices: choices, replacements: graph))
        }
    }
}
