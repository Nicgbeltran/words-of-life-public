import SwiftUI
import SQLite3
import XCTest

/// One tap on a NASB95 word (decision 94): the words counted as server/nasb_align.py counts them,
/// the links read only for the verse text they were made for, and the word found under a tap.
/// Made-up verses, none of them Scripture.
final class WordCardTests: XCTestCase {
    let chapter = Library.Chapter(book: "Example", chapter: 3, sha256: "made-up", verses: [
        Library.Verse(number: 1, text: "The heron’s well-being waded, O LORD.", missing: false),
        Library.Verse(number: 2, text: "Reeds bent low.", missing: false),
    ])

    /// Exercise the Mac's event route. A direct showCard call misses failures in text tracking.
    @MainActor
    func testPlainClickOnBibleTextRequestsOneCard() throws {
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false)
        var requests: [String] = []
        let reader = ChapterTextView(layout: layout, key: "Example 3", onSelect: { _ in }, wordCard: { spot, _ in
            requests.append(spot.text)
            return nil
        })
        let host = NSHostingView(rootView: reader)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        func findText(_ node: NSView) -> ChapterTextView.QuotingTextView? {
            if let text = node as? ChapterTextView.QuotingTextView { return text }
            for child in node.subviews {
                if let text = findText(child) { return text }
            }
            return nil
        }
        let view = try XCTUnwrap(findText(host))
        let manager = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        manager.ensureLayout(for: container)
        let word = try XCTUnwrap(layout.word(verse: 2, number: 1))
        let glyphs = manager.glyphRange(forCharacterRange: word.range, actualCharacterRange: nil)
        let box = manager.boundingRect(forGlyphRange: glyphs, in: container)
        let point = NSPoint(x: view.textContainerOrigin.x + box.midX, y: view.textContainerOrigin.y + box.midY)
        let location = view.convert(point, to: nil)
        XCTAssertTrue(host.hitTest(location) === view)
        window.makeFirstResponder(view)
        func click(count: Int) throws {
            let time = ProcessInfo.processInfo.systemUptime
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: time,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                                clickCount: count, pressure: 1))
            }
            // AppKit can consume mouse-up inside mouseDown. Deliver it explicitly if still queued.
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            window.sendEvent(try event(.leftMouseDown))
            if let remaining = window.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
                window.sendEvent(remaining)
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        }
        try click(count: 1)
        XCTAssertEqual(requests, ["bent"])
        XCTAssertEqual(view.selectedRange().length, 0)
        requests.removeAll()
        try click(count: 2)
        XCTAssertEqual(view.selectedRange(), word.range)
        XCTAssertTrue(requests.isEmpty)
        try click(count: 1)
        XCTAssertEqual(view.selectedRange().length, 0)
        XCTAssertTrue(requests.isEmpty, "clearing the selection must not open a card")
    }

    func testWordsAreCountedAsTheBuilderCountsThem() {
        // tests/test_nasb_align.py checks Python gives the same five words.
        let text = "“The heron’s well-being, O LORD."
        let words = NasbWords.words(in: text).map { (text as NSString).substring(with: $0) }
        XCTAssertEqual(words, ["The", "heron’s", "well-being", "O", "LORD"])
    }

    func testTheHashIsTheBuildersHash() {
        // server/nasb_align.verse_hash("The heron waded."), the first 16 hex digits of its SHA-256.
        XCTAssertEqual(NasbWords.hash("The heron waded."), "9f88c47ccb7f8622")
    }

    func testATapFindsTheWordUnderItAndStepsOnAcrossVerses() throws {
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false)
        let start = try XCTUnwrap(layout.verseRanges[1]).location
        let heron = try XCTUnwrap(layout.word(at: start + 6))
        XCTAssertEqual(heron.text, "heron’s")
        XCTAssertEqual(heron.word, 1)
        XCTAssertEqual((layout.text.string as NSString).substring(with: heron.range), "heron’s")
        XCTAssertNil(layout.word(at: start + 3), "the space after The is no word")
        // Near a word on its line counts as on it (a 44-point target).
        XCTAssertEqual(layout.word(near: .zero) { $0.x == 0 ? nil : start + 1 }?.text, "The")
        let last = try XCTUnwrap(layout.word(verse: 1, number: 5))
        XCTAssertEqual(last.text, "LORD")
        XCTAssertEqual(layout.word(from: last, step: 1)?.text, "Reeds")
        XCTAssertEqual(layout.word(from: try XCTUnwrap(layout.word(verse: 2, number: 0)), step: -1)?.text, "LORD")
    }

    func testAnotherBiblesPageHasWordsToTap() throws {
        // Another Bible on the page (byVerse): its own words take a click, as NASB95's do (2026-10-19).
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false, byVerse: true, studyChapter: chapter)
        let start = try XCTUnwrap(layout.verseRanges[2]).location
        XCTAssertEqual(layout.word(at: start + 1)?.text, "Reeds")
        XCTAssertTrue(layout.verseTexts.isEmpty, "NASB95's links are never read against another Bible's words")
    }

    func testAnItalicWordIsSaidToBeSupplied() throws {
        var extras = ChapterExtras()
        extras.nasb = NasbChapter(verses: [2: NasbVerse(italics: [6..<10])])
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false, extras: extras)
        XCTAssertEqual(layout.word(verse: 2, number: 1)?.supplied, true)
        XCTAssertEqual(layout.word(verse: 2, number: 0)?.supplied, false)
    }

    func testLinksAreReadOnlyForTheTextTheyWereMadeFor() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-nasb-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: NasbWords.fileName).path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
            CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER, PRIMARY KEY(verse, word)) WITHOUT ROWID;
            INSERT INTO verses VALUES(1,'Example',3,1,3,'\(NasbWords.hash("The heron waded."))');
            INSERT INTO links VALUES(1,1,4,'G9001',0),(1,2,7,'G9002',1);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let data = ReferenceData(folder: folder)
        XCTAssertTrue(data.hasNasbLinks)
        let links = try XCTUnwrap(data.nasbLinks(book: "Example", chapter: 3, verse: 1, text: "The heron waded."))
        XCTAssertEqual(links[1], NasbWords.Link(position: 4, strong: "G9001", method: .here))
        XCTAssertEqual(links[2]?.method, .elsewhere)
        XCTAssertNil(links[0])
        XCTAssertNil(data.nasbLinks(book: "Example", chapter: 3, verse: 1, text: "The heron waded on."), "another text gets no links")
        XCTAssertNil(data.nasbLinks(book: "Example", chapter: 3, verse: 2, text: "Reeds bent low."))
    }
    /// W1-13: a word with nothing linked says so and where to go: the sentence's own words, or More.
    func testAnUnlinkedWordSaysWhereToGo() {
        XCTAssertEqual(WordCardInfo.unlinkedLine("x", language: "Hebrew", aligned: true, sentence: true),
                       "No Hebrew word is linked to “x” here: it may be one the English needs that the Hebrew doesn’t spell out. Tap its Hebrew word in the sentence below.")
        XCTAssertEqual(WordCardInfo.unlinkedLine("x", language: "Greek", aligned: false, sentence: false),
                       "No Greek word is linked to “x” here. Select the verse for More › Greek words….")
        XCTAssertFalse(WordCardInfo.unlinkedLine("x", language: "Greek", aligned: false, sentence: true).contains("was found"))
    }
}
