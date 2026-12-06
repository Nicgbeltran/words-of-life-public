import SwiftData
import XCTest

/// Finished on a book (lane Lib, docs/lanes/library.md): marked on every copy of its reading place,
/// never deleting one; a book is Finished when the latest Finished across the copies is later than
/// the latest reopening (StudyActions.isFinished), and the archive carries both so an export and
/// restore keeps it. Made-up books only.
@MainActor
final class ReadingFinishedTests: XCTestCase {
    let book = "book:made-up"
    let t0 = Date(timeIntervalSince1970: 1_792_000_000)

    func fresh() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func place(_ context: ModelContext, number: Int = 2, paragraph: Int = 1, updated: Date, title: String = "Chapter 1") -> ReadingPlace {
        let p = ReadingPlace(uid: book, key: "made-up", number: number, paragraph: paragraph, title: title)
        p.openedAt = t0
        p.updatedAt = updated
        context.insert(p)
        return p
    }

    func placeRow(_ context: ModelContext) throws -> [String: Any] {
        let archive = try StudyExport.build(context)
        let places = try XCTUnwrap((archive["book_study"] as? [String: Any])?["places"] as? [[String: Any]])
        XCTAssertEqual(places.count, 1, "one row a book, however many copies")
        return try XCTUnwrap(places.first)
    }

    func testFinishingMarksEveryCopyAndReopeningNeverClearsIt() throws {
        let container = try fresh(), context = container.mainContext
        let actions = StudyActions(context: context, device: "Test")
        let a = place(context, updated: t0), b = place(context, number: 3, updated: t0 + 1)
        try context.save()
        XCTAssertFalse(actions.isFinished(book))
        XCTAssertTrue(try actions.setFinished(book, finished: true, at: t0 + 10))
        XCTAssertEqual([a.finishedAt, b.finishedAt], [t0 + 10, t0 + 10])
        XCTAssertEqual([a.updatedAt, b.updatedAt], [t0, t0 + 1], "each copy keeps its own time: the newest still holds where he is")
        XCTAssertTrue(actions.isFinished(book))
        XCTAssertTrue(try actions.setFinished(book, finished: false, at: t0 + 20))
        XCTAssertFalse(actions.isFinished(book))
        XCTAssertEqual([a.finishedAt, b.finishedAt], [t0 + 10, t0 + 10], "reopening sets reopenedAt; Finished is never cleared")
        XCTAssertEqual([a.reopenedAt, b.reopenedAt], [t0 + 20, t0 + 20])
        XCTAssertEqual(actions.readingPlaces(of: book).count, 2, "nothing deleted")
        // Finished again after the reopening.
        try actions.setFinished(book, finished: true, at: t0 + 30)
        XCTAssertTrue(actions.isFinished(book))
        // A book he hasn't opened: nothing made, nothing marked.
        XCTAssertFalse(try actions.setFinished("book:never-opened", finished: true, at: t0))
        XCTAssertTrue(actions.readingPlaces(of: "book:never-opened").isEmpty)
        // Each change is in History.
        XCTAssertEqual(actions.fetch(HistoryEvent.self).filter { $0.itemUID == book }.map(\.kind).sorted(),
                       ["book-finished", "book-finished", "book-reopened"])
    }

    /// Codex's case 1: copy A finished on one device; copy B, made on another before they synced,
    /// scrolled later with no reopening. Still Finished, live and in the archive.
    func testAFinishedCopyStaysFinishedAfterANewerScrollOnAnother() throws {
        let container = try fresh(), context = container.mainContext
        let a = place(context, updated: t0)
        a.finishedAt = t0 + 10
        let b = place(context, number: 5, paragraph: 4, updated: t0 + 60, title: "Chapter 4")
        try context.save()
        XCTAssertTrue(StudyActions.isFinished([a, b]))
        let row = try placeRow(context)
        XCTAssertEqual(row["number"] as? Int, 5, "the newest copy's place")
        XCTAssertEqual(row["paragraph"] as? Int, 4)
        XCTAssertEqual(WebImport.date(row["finished_at"]), t0 + 10, "the latest Finished of any copy")
        XCTAssertTrue(row["reopened_at"] is NSNull)
        // The duplicate cleanup keeps the newest and takes the others' Finished into it.
        StudyActions.mergeFinish(into: b, from: [a])
        context.delete(a)
        try context.save()
        XCTAssertEqual(b.finishedAt, t0 + 10)
        XCTAssertTrue(StudyActions.isFinished([b]))
    }

    /// Codex's case 2: reopened at t3, then a stale Finished copy (finished at t1 < t3) arrives
    /// from another device. Not Finished, live, after the cleanup and in the archive.
    func testAReopeningBeatsAStaleFinishedCopyArrivingLater() throws {
        let container = try fresh(), context = container.mainContext
        let a = place(context, updated: t0 + 30)
        a.finishedAt = t0 + 10
        a.reopenedAt = t0 + 30
        let stale = place(context, updated: t0 + 10)
        stale.finishedAt = t0 + 10
        try context.save()
        XCTAssertFalse(StudyActions.isFinished([a, stale]))
        XCTAssertFalse(StudyActions.isFinished([stale, a]))
        let row = try placeRow(context)
        XCTAssertEqual(WebImport.date(row["finished_at"]), t0 + 10)
        XCTAssertEqual(WebImport.date(row["reopened_at"]), t0 + 30)
        XCTAssertFalse(StudyActions.isFinished(finishedAt: WebImport.date(row["finished_at"]), reopenedAt: WebImport.date(row["reopened_at"])))
        // Whichever copy the cleanup keeps, the answer is the same.
        StudyActions.mergeFinish(into: stale, from: [a])
        XCTAssertFalse(StudyActions.isFinished([stale]))
        XCTAssertEqual(stale.reopenedAt, t0 + 30)
    }

    /// Export → restore keeps Finished, by both imports; an archive from before Finished still
    /// imports, and its places show as already here, not conflicting.
    func testFinishedSurvivesExportAndRestore() throws {
        let container = try fresh(), context = container.mainContext
        _ = place(context, updated: t0)
        try context.save()
        try StudyActions(context: context).setFinished(book, finished: true, at: t0 + 10)
        let data = try StudyExport.data(context)

        let additive = try fresh()
        _ = try WebImport.run(data, context: additive.mainContext)
        XCTAssertTrue(StudyActions(context: additive.mainContext).isFinished(book))

        let restored = try fresh()
        _ = try WebImport.run(data, context: restored.mainContext, mode: .verifiedFreshRestore)
        let back = try XCTUnwrap(StudyActions(context: restored.mainContext).readingPlaces(of: book).first)
        XCTAssertEqual(back.finishedAt, t0 + 10)
        XCTAssertNil(back.reopenedAt)
        XCTAssertTrue(StudyActions.isFinished([back]))

        // An archive written before Finished: no finished_at or reopened_at.
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        books["places"] = try XCTUnwrap(books["places"] as? [[String: Any]]).map { row in
            var row = row
            row["finished_at"] = nil
            row["reopened_at"] = nil
            return row
        }
        archive["book_study"] = books
        let older = try JSONSerialization.data(withJSONObject: archive)
        let oldStudy = try fresh()
        _ = try WebImport.run(older, context: oldStudy.mainContext, mode: .verifiedFreshRestore)
        XCTAssertEqual(StudyActions(context: oldStudy.mainContext).readingPlaces(of: book).count, 1)
        XCTAssertFalse(StudyActions(context: oldStudy.mainContext).isFinished(book))
        let preview = try WebImport.preview(older, context: oldStudy.mainContext)
        XCTAssertEqual(preview.skipped.filter { $0.section == "book_study.places" }.map(\.uid), [book])
        XCTAssertTrue(preview.conflicting.filter { $0.section == "book_study.places" }.isEmpty)
    }

    /// An additive import into a study that has the place already keeps its page and paragraph,
    /// and takes the archive's later Finished, as another device's copy would.
    func testAnAdditiveImportTakesALaterFinishedIntoAKeptPlace() throws {
        let source = try fresh()
        _ = place(source.mainContext, number: 9, updated: t0)
        try source.mainContext.save()
        try StudyActions(context: source.mainContext).setFinished(book, finished: true, at: t0 + 50)
        let data = try StudyExport.data(source.mainContext)

        let target = try fresh()
        let kept = place(target.mainContext, number: 2, paragraph: 7, updated: t0 + 100)
        try target.mainContext.save()
        _ = try WebImport.run(data, context: target.mainContext)
        XCTAssertEqual(StudyActions(context: target.mainContext).readingPlaces(of: book).count, 1)
        XCTAssertEqual([kept.number, kept.paragraph], [2, 7], "the place kept here stays")
        XCTAssertEqual(kept.finishedAt, t0 + 50)
        XCTAssertTrue(StudyActions(context: target.mainContext).isFinished(book))
        // A reopening here later than the archive's Finished still wins after another import.
        try StudyActions(context: target.mainContext).setFinished(book, finished: false, at: t0 + 200)
        _ = try WebImport.run(data, context: target.mainContext)
        XCTAssertFalse(StudyActions(context: target.mainContext).isFinished(book))
    }
}
