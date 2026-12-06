import SwiftData
import XCTest

/// Saved filters (NoteFilter.swift, SavedFilter): kept as the web app's filter definitions
/// (server/filters.py), so a filter saved in either app means the same in the other.
@MainActor
final class SavedFilterTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-filters-\(UUID().uuidString)")!,
                             keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testDefinitionsAreTheWebAppsAndComeBack() throws {
        let filter = NoteFilter(query: "grace", book: "group:Gospels", dates: .week, notebookUID: "nb", tagUID: "tg", dateField: "created", sort: "canon")
        let d = filter.definition
        XCTAssertEqual(d["view"] as? String, "Notes")
        XCTAssertEqual(d["book"] as? String, "group:Gospels")
        XCTAssertEqual(d["dates"] as? [String: String], ["field": "created", "preset": "7d"])
        XCTAssertEqual(NoteFilter(definition: d), filter)
        // A web filter with days of its own: from the first day's midnight to the day after the last.
        let web = NoteFilter(definition: ["view": "All", "dates": ["field": "edited", "from": "2026-01-01", "to": "2026-01-31"], "sort": "recent"])
        let calendar = Calendar.current
        XCTAssertEqual(web.since(), calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        XCTAssertEqual(web.until(), calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))
        XCTAssertNil(NoteFilter().since())
        XCTAssertEqual(NoteFilter(dates: .today).since(), calendar.startOfDay(for: .now))
    }

    func testSavingApplyingAndCarryingFilters() throws {
        let model = makeModel()
        let actions = model.actions
        let chapter = try XCTUnwrap(model.chapter)
        let first = try actions.newNote(StudyActions.anchor(in: chapter, start: 4, end: 4), body: "Grace again", tags: ["grace"])
        let second = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Grace first")
        let tag = try XCTUnwrap(actions.fetch(Tag.self).first)
        // Bible order, and only the tagged one.
        model.filter = NoteFilter(query: "grace", sort: "canon")
        XCTAssertEqual(model.allNotes().map(\.uid), [second.uid, first.uid])
        model.filter.tagUID = tag.uid
        XCTAssertEqual(model.allNotes().map(\.uid), [first.uid])
        model.filter.tagUID = ""
        model.filter.notebookUID = "unfiled"
        XCTAssertEqual(model.allNotes().count, 2)
        // Saved under a name; the same name again (any case) replaces it.
        model.saveFilter(named: "  Grace  in order ")
        XCTAssertEqual(model.savedFilters().map(\.name), ["Grace in order"])
        XCTAssertEqual(model.currentSavedFilter?.name, "Grace in order")
        model.filter.sort = "recent"
        XCTAssertNil(model.currentSavedFilter)
        model.saveFilter(named: "grace IN order")
        XCTAssertEqual(model.savedFilters().count, 1)
        XCTAssertEqual(model.savedFilters().first?.filter.sort, "recent")
        // In the archive as the web app's rows, and back again by ID.
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(archive["saved_filters"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["name"] as? String, "grace IN order")
        XCTAssertEqual(rows.first?["definition"] as? String, #"{"notebook":"unfiled","query":"grace","sort":"recent","view":"Notes"}"#)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext, library: library).filters, 1)
        model.removeFilter(try XCTUnwrap(model.savedFilters().first))
        XCTAssertTrue(model.savedFilters().isEmpty)
    }
}
