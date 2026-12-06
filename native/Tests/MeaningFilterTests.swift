import XCTest

@MainActor
final class MeaningFilterTests: N5TestCase {
    func testHighlightSearchFindsFormerAndQuotedNamesByIdentity() throws {
        let meaning = try holy()
        let mark = try actions.highlight(anchor(), color: "gold", meaning: meaning)
        try actions.saveMeaning(identity: meaning.meaningUID, name: "Set apart", color: "blue")
        for query in ["highlight: Holy", "highlight: \"Set apart\""] {
            var filter = NoteFilter(); filter.query = query
            XCTAssertEqual(model.highlightsMatching([filter])[0].map(\.uid), [mark.uid])
            XCTAssertTrue(model.notesMatching([filter])[0].isEmpty)
        }
        var filter = NoteFilter(); filter.view = "Highlights"; filter.meaning = meaning.meaningUID
        XCTAssertEqual(NoteFilter(definition: filter.definition).meaning, meaning.meaningUID)
        XCTAssertEqual(model.highlightsMatching([filter])[0].map(\.uid), [mark.uid])
    }
    func testLegacyPaletteFilterRetainsConvertedAndUnconvertedMatches() throws {
        let style = try actions.savePreset(name: "Hope", palette: "My colours", color: "green", style: "fill")
        let mark = try actions.highlight(anchor(), color: "green", preset: style)
        let legacy = try actions.highlight(anchor(3), color: "green", preset: style)
        let meaning = try actions.saveMeaning(name: "Hope", color: "green", fromPresetUID: style.uid)
        try actions.assignMeaning(mark, identity: meaning.meaningUID)
        // The converted meaning also works when a future highlight has no preset snapshot.
        let future = try actions.highlight(anchor(4), color: "green", meaning: meaning)
        let filter = NoteFilter(definition: ["view": "Highlights", "palette": "My colours"])
        XCTAssertEqual(Set(model.highlightsMatching([filter])[0].map(\.uid)), Set([mark.uid, legacy.uid, future.uid]))
        XCTAssertThrowsError(try actions.savePreset(name: "Changed", palette: "My colours", color: "blue", style: "fill", editing: style))
    }
}
