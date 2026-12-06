import SwiftData
import XCTest

/// Lane reader-phone: Bookmark says what it keeps and a bookmark is taken off by its uid (W1-64),
/// and the iPhone's tab bar never shrinks on Notes (W1-95, decision 8a).
@MainActor
final class ReaderPhoneTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    func makeModel() -> AppModel {
        let defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testBookmarkSaysWhatItKeeps() {
        let model = makeModel()
        XCTAssertEqual(model.bookmarkPlace, "Example 1")
        model.toggleBookmark()
        XCTAssertEqual(model.message, "Bookmarked Example 1")
        model.selection = .init(start: 2, end: 4)
        XCTAssertEqual(model.bookmarkPlace, "Example 1:2–4")
        model.toggleBookmark()
        XCTAssertEqual(model.message, "Bookmarked Example 1:2–4")
        model.toggleBookmark()
        XCTAssertEqual(model.message, "Bookmark removed")
        model.selection = .init(start: 3, end: 3)
        XCTAssertEqual(model.bookmarkPlace, "Example 1:3")
    }

    func testABookmarkIsTakenOffByItsUidAndSaysSoOnce() {
        let model = makeModel()
        model.toggleBookmark()  // the chapter
        model.selection = .init(start: 2, end: 2)
        model.toggleBookmark()  // verse 2
        let marks = model.bookmarks()
        XCTAssertEqual(marks.count, 2)
        let chapter = try! XCTUnwrap(marks.first { $0.start == nil })
        let uid = chapter.uid
        model.message = nil
        model.removeBookmark(uid)
        XCTAssertEqual(model.message, "Bookmark removed")
        XCTAssertEqual(model.bookmarks().map(\.start), [2], "the other bookmark stays")
        model.message = nil
        model.removeBookmark(uid)  // gone already (a second tap, a sync)
        XCTAssertNil(model.message, "nothing was there to remove")
        XCTAssertEqual(model.bookmarks().count, 1)
    }

    func testTheTabBarNeverShrinksOnAnyPhoneTab() {
        for tab in PhoneTab.allCases { XCTAssertFalse(PhoneTab.minimizes(tab), "never shrink on \(tab)") }
    }
}
