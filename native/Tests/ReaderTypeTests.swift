import AppKit
import SwiftData
import SwiftUI
import XCTest

@MainActor
final class ReaderTypeTests: XCTestCase {
    /// Lane Smaller type: the sizes go down to 8 points (the floors were 13 for books and 14 for
    /// the Bible), by one point to 20 and two above; saved sizes off the ladder step to neighbours.
    func testTheSizeLadderGoesDownToEightPoints() {
        XCTAssertEqual(ReaderType.smallest, 8)
        XCTAssertEqual(ReaderType.largest, 34)
        XCTAssertEqual(ReaderType.smaller(13), 12, "books stopped at 13")
        XCTAssertEqual(ReaderType.smaller(14), 13, "the Bible stopped at 14")
        XCTAssertEqual(ReaderType.smaller(9), 8)
        XCTAssertEqual(ReaderType.smaller(8), 8)
        XCTAssertEqual(ReaderType.larger(34), 34)
        XCTAssertEqual(ReaderType.larger(20), 22)
        XCTAssertEqual(ReaderType.smaller(22), 20)
        XCTAssertEqual(ReaderType.smaller(21), 20)
        XCTAssertEqual(ReaderType.larger(21), 22)
        XCTAssertEqual(ReaderType.larger(7), 8)
        var size = ReaderType.bookUsual, steps = 0
        while size > ReaderType.smallest { size = ReaderType.smaller(size); steps += 1 }
        XCTAssertEqual(steps, 10, "18 to 8 a point at a time")
        XCTAssertEqual(ReaderType.sizes, ReaderType.sizes.sorted())
        // A label's floor never stands over the text (headings were 14 at the least).
        XCTAssertEqual(ReaderType.least(14, 8.0), 8)
        XCTAssertEqual(ReaderType.least(14, 20.0), 14)
        XCTAssertEqual(max(ReaderType.least(14, CGFloat(8)), (CGFloat(8) * 0.86).rounded()), 8)
    }

    /// Beside the Study lane the text is set smaller, but never larger than the size chosen: the
    /// old 11-point floor made 10-point text 11 there.
    func testTheStudyLaneNeverSetsTextLargerThanChosen() {
        var plan = PageRoom.Plan(map: .top, glosses: false)
        plan.textScale = 0.85  // the retired Study lane's scale: the rule still holds for any scale below 1
        for size in ReaderType.sizes {
            XCTAssertLessThanOrEqual(PageRoom.textSize(CGFloat(size), plan: plan), CGFloat(size), "\(size) pt")
        }
        XCTAssertEqual(PageRoom.textSize(10, plan: plan), 10)
        XCTAssertEqual(PageRoom.textSize(12, plan: plan), 11)
        XCTAssertEqual(PageRoom.textSize(20, plan: plan), 17)
    }

    /// View › Larger/Smaller Text (⌘= ⌘−) sizes the Bible when no book is being read.
    func testTheViewMenuStepsTheBibleWithNoBookOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-reader-step-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaultsName = "wol-reader-step-\(UUID())"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: folder), classicBooks: Books(folder: folder))
        // The sizes are view settings the test host keeps in its standard defaults: a size left at 9
        // here laid out every later class's chapters at 9 (SermonScrollTests failed in the gate).
        let saved = (UserDefaults.standard.object(forKey: "fontSize"), UserDefaults.standard.object(forKey: "bookFontSize"))
        defer {
            for (key, value) in [("fontSize", saved.0), ("bookFontSize", saved.1)] {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        model.fontSize = 14
        model.bookFontSize = 13
        XCTAssertNil(model.currentBook)
        model.stepReadingSize(larger: false)
        XCTAssertEqual(model.fontSize, 13)
        XCTAssertEqual(model.bookFontSize, 13, "no book open: the book's size stays")
        for _ in 0..<10 { model.stepReadingSize(larger: false) }
        XCTAssertEqual(model.fontSize, 8)
        model.stepReadingSize(larger: true)
        XCTAssertEqual(model.fontSize, 9)
    }

    func testTheSystemBodyRatioKeepsTheBaseAndCapsAccessibilityGrowth() {
        let standard = ScriptureType.Metrics.standard
        XCTAssertEqual(ScriptureType.size(20, metrics: standard), 20)
        XCTAssertEqual(ScriptureType.size(28, metrics: standard), 28)
        XCTAssertEqual(ScriptureType.size(20, metrics: .init(body: 23, defaultBody: 17, maximumBody: 40)), 20 * 23 / 17, accuracy: 0.001)
        XCTAssertEqual(ScriptureType.size(20, metrics: .init(body: 40, defaultBody: 17, maximumBody: 40)), 20 * 40 / 17, accuracy: 0.001)
        XCTAssertEqual(ScriptureType.size(20, metrics: .init(body: 53, defaultBody: 17, maximumBody: 40)), 20 * 40 / 17, accuracy: 0.001)
        XCTAssertLessThan(ScriptureType.size(20, metrics: .init(body: 15, defaultBody: 17, maximumBody: 40)), 20)
    }

    /// The actual chapter representable, hosted with an accessibility environment. The Mac has
    /// no category-specific body metrics, so inject iOS body metrics at the root bridge only.
    func testAHostedChapterRelaysAtAccessibilitySizeWhileBooksKeepTheirSize() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-reader-type-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaultsName = "wol-reader-type-\(UUID())"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let fixture = BooksTests()
        try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let shelf = ReadingShelf(classic: fixture.books, vault: VaultData(folder: folder), library: OpenLibrary(folder: folder))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: folder), classicBooks: Books(folder: folder), shelf: shelf)
        model.continuity.folder = folder
        model.fontSize = 20
        model.bookFontSize = 22
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let bookID = Reading.BookID(kind: .classic, id: "made-up")
        let book = BookSession(book: bookID, page: .init(book: bookID, key: "made-up", number: 2), shelf: shelf, follow: .off)
        let bookWords = try XCTUnwrap(book.page?.paragraphs.first?.text)
        let originalBookKey = try XCTUnwrap(model.layout(book, dark: false)).key
        let originalKey = model.layout(chapter, dark: false).key
        let host = NSHostingView(rootView: Probe(model: model, chapter: chapter, book: book)
            .modifier(ScriptureTypeEnvironment(metrics: Self.phoneMetrics))
            .environment(model).environment(\.dynamicTypeSize, .large))
        host.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        pump(host)
        XCTAssertEqual(try textFont(in: host, chapter: chapter), 20, accuracy: 0.001)
        host.rootView = Probe(model: model, chapter: chapter, book: book)
            .modifier(ScriptureTypeEnvironment(metrics: Self.phoneMetrics))
            .environment(model).environment(\.dynamicTypeSize, .accessibility3)
        pump(host)
        XCTAssertEqual(try textFont(in: host, chapter: chapter), 20 * 40 / 17, accuracy: 0.001)
        XCTAssertNotEqual(model.layout(chapter, dark: false).key, originalKey, "the layout cache must change with system size")
        XCTAssertEqual(model.fontSize, 20, "A A remains the base")
        XCTAssertEqual(model.bookFontSize, 22)
        XCTAssertEqual(try textFont(in: host, words: bookWords), 22, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(model.layout(book, dark: false)).key, originalBookKey)
        // Return to default through the same mounted bridge, invalidating the layout again.
        host.rootView = Probe(model: model, chapter: chapter, book: book)
            .modifier(ScriptureTypeEnvironment(metrics: Self.phoneMetrics))
            .environment(model).environment(\.dynamicTypeSize, .large)
        pump(host)
        XCTAssertEqual(try textFont(in: host, chapter: chapter), 20, accuracy: 0.001)
        XCTAssertEqual(model.layout(chapter, dark: false).key, originalKey)
    }

    private struct Probe: View {
        let model: AppModel
        let chapter: Library.Chapter
        let book: BookSession
        var body: some View {
            let page = model.layout(chapter, dark: false)
            VStack {
                ChapterTextView(layout: page.layout, key: page.key, onSelect: { _ in })
                if let bookPage = model.layout(book, dark: false) {
                    ChapterTextView(layout: bookPage.layout, key: bookPage.key, onSelect: { _ in })
                }
            }
        }
    }

    private static func phoneMetrics(_ category: DynamicTypeSize) -> ScriptureType.Metrics {
        .init(body: category >= .accessibility3 ? 40 : 17, defaultBody: 17, maximumBody: 40)
    }

    private func pump(_ view: NSView) {
        for _ in 0..<8 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func textFont(in view: NSView, chapter: Library.Chapter) throws -> CGFloat {
        try textFont(in: view, words: XCTUnwrap(chapter.verses.first { $0.number == 2 }?.text))
    }

    private func textFont(in view: NSView, words: String) throws -> CGFloat {
        func find(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.string.contains(words) { return text }
            return view.subviews.compactMap { find($0) }.first
        }
        let text = try XCTUnwrap(find(view))
        let storage = try XCTUnwrap(text.textStorage)
        let range = (storage.string as NSString).range(of: words)
        return try XCTUnwrap(storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont).pointSize
    }
}
