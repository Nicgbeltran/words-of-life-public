import AppKit
import SwiftData
import XCTest

/// Cited verses marked in the reader's text (Model/SermonCitations.swift; docs/redesign.md ›
/// Follow-ups built): which verses of the chapter showing a sermon's cited passages take in, only
/// while that sermon is open and never its own passage, and the mark itself standing before the
/// verse's number, outside its words.
@MainActor
final class SermonCitationsTests: XCTestCase {
    func ref(_ chapter: Int, _ verse: Int?, to endVerse: Int? = nil, chapter endChapter: Int? = nil, book: String = "Romans") -> PassageRef {
        PassageRef(book: book, chapter: chapter, verse: verse, endChapter: endChapter, endVerse: endVerse)
    }

    func testCitedPassagesBecomeTheChaptersVerses() {
        func verses(_ refs: [PassageRef], chapter: Int = 8, last: Int = 39) -> [Int] {
            SermonCitations.verses(refs, book: "Romans", chapter: chapter, last: last).sorted()
        }
        XCTAssertEqual(verses([ref(8, 28)]), [28])
        XCTAssertEqual(verses([ref(8, 35, to: 37), ref(8, 31)]), [31, 35, 36, 37])
        XCTAssertEqual(verses([ref(8, nil)]), Array(1...39), "a chapter cited whole: every verse")
        // Running in from the chapter before, and on into the next.
        XCTAssertEqual(verses([ref(7, 24, to: 2, chapter: 8)]), [1, 2])
        XCTAssertEqual(verses([ref(7, 24, to: 2, chapter: 8)], chapter: 7, last: 25), [24, 25])
        XCTAssertEqual(verses([ref(8, 38, to: 5, chapter: 9)]), [38, 39])
        XCTAssertEqual(verses([ref(8, 38, to: 5, chapter: 9)], chapter: 9, last: 33), [1, 2, 3, 4, 5])
        XCTAssertEqual(verses([ref(7, nil, chapter: 9)]), Array(1...39), "whole chapters run through")
        // Not this chapter or book; past the chapter's end, kept to it.
        XCTAssertEqual(verses([ref(9, 1), ref(8, 28, book: "John"), ref(10, nil)]), [])
        XCTAssertEqual(verses([ref(8, 37, to: 50)]), [37, 38, 39])
        XCTAssertEqual(verses([ref(8, 28)], last: 0), [], "a chapter without verses")
    }

    /// The verses the sermon you're in cites, not its own passage; none with no sermon open; and
    /// the reader's page set again when that changes.
    func testOnlyTheSermonYoureInMarksItsCitedVerses() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "wol-sermon-citations-\(UUID().uuidString)"))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(model.chapter)
        func example(_ verse: Int, _ end: Int? = nil) -> PassageRef { ref(1, verse, to: end, book: "Example") }

        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today, passage: example(1, 2))
        try model.actions.cite(example(4), in: sermon)
        try model.actions.cite(example(2), in: sermon)
        model.changed()
        XCTAssertNil(model.citedInSermon(chapter), "no sermon open: no marks")
        XCTAssertFalse(model.layout(chapter, dark: false).layout.targets.contains { if case .cited = $0 { true } else { false } })

        model.enterSermon(sermon.uid)
        let cited = try XCTUnwrap(model.citedInSermon(chapter))
        XCTAssertEqual(cited.verses, [2, 4], "its cited verses; its own passage (1–2) isn't, though 2 is cited as well")
        XCTAssertEqual(cited.words, "Cited in “Held by God”")
        let marked = model.layout(chapter, dark: false).layout
        XCTAssertEqual(marked.targets.compactMap { if case .cited(let n) = $0 { n } else { nil } }, [2, 4])
        // A click or tap on the mark (a long press on the iPad) says so.
        model.open(.cited(4))
        XCTAssertEqual(model.message, "Example 1:4 is cited in “Held by God”")
        XCTAssertNil(model.selection, "it selects nothing")

        model.closeSermon()
        XCTAssertNil(model.citedInSermon(chapter))
        XCTAssertFalse(model.layout(chapter, dark: false).layout.targets.contains { if case .cited = $0 { true } else { false } },
                       "closed: the page is set again without them")
        // Another chapter's citations mark nothing here.
        let other = try model.actions.startSermon(title: "Elsewhere", heldOn: model.today, passage: nil)
        try model.actions.cite(PassageRef(book: "Example", chapter: 2, verse: 1, endChapter: nil, endVerse: nil), in: other)
        model.enterSermon(other.uid)
        XCTAssertNil(model.citedInSermon(chapter))
    }

    /// The mark stands just before its verse's number, outside the verse's words, so selections,
    /// anchors and the verses' places are as they were; it says what it is.
    func testTheMarkStandsBeforeItsNumberOutsideTheVerse() throws {
        let chapter = Library.Chapter(book: "Example", chapter: 3, sha256: "made-up", verses: [
            .init(number: 1, text: "In the beginning was the Word.", missing: false),
            .init(number: 2, text: "He was in the beginning with God.", missing: false),
            .init(number: 3, text: "All things came into being through Him.", missing: false),
        ])
        let plain = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        let cited = CitedVerses(verses: [2], sermon: "Held by God")
        let marked = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, cited: cited)
        let string = marked.text.string as NSString

        // Where the mark is: the attachment, then a word joiner, then the number 2.
        let attachment = string.range(of: "\u{FFFC}")
        XCTAssertNotEqual(attachment.location, NSNotFound)
        XCTAssertEqual(marked.target(at: attachment.location), .cited(2))
        XCTAssertEqual(string.substring(with: NSRange(location: attachment.location + 1, length: 2)), "\u{2060}2")
        XCTAssertEqual(marked.target(at: attachment.location + 2), .verse(2), "the number still selects its verse")
        XCTAssertEqual(marked.text.attribute(.toolTip, at: attachment.location, effectiveRange: nil) as? String, "Cited in “Held by God”")
        let image = (marked.text.attribute(.attachment, at: attachment.location, effectiveRange: nil) as? NSTextAttachment)?.image
        XCTAssertEqual(image?.accessibilityDescription, "Cited in “Held by God”", "what VoiceOver reads")
        XCTAssertEqual(string.components(separatedBy: "\u{FFFC}").count, 2, "one mark, on the cited verse only")

        // The verses' words and their mapping are untouched.
        for verse in chapter.verses {
            let range = try XCTUnwrap(marked.verseRanges[verse.number])
            XCTAssertEqual(string.substring(with: range), verse.text)
        }
        let all = NSRange(location: 0, length: marked.text.length)
        XCTAssertEqual(marked.selection(for: all), plain.selection(for: NSRange(location: 0, length: plain.text.length)))
        XCTAssertNil(marked.selection(for: attachment), "the mark alone selects no words")
    }

    /// VoiceOver's rotor: named for the sermon, stepping through the cited verses (mark, number and
    /// words), each said as "Verse N, cited in “…”"; none on a page with nothing cited.
    func testVoiceOverStepsThroughTheCitedVerses() throws {
        let chapter = Library.Chapter(book: "Example", chapter: 3, sha256: "made-up", verses: [
            .init(number: 1, text: "In the beginning was the Word.", missing: false),
            .init(number: 2, text: "He was in the beginning with God.", missing: false),
            .init(number: 3, text: "All things came into being through Him.", missing: false),
        ])
        let cited = CitedVerses(verses: [1, 3], sermon: "Held by God")
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, cited: cited)
        let items = layout.citedRanges
        XCTAssertEqual(items.map(\.verse), [1, 3])
        let string = layout.text.string as NSString
        for (item, verse) in zip(items, [chapter.verses[0], chapter.verses[2]]) {
            let words = string.substring(with: item.range)
            XCTAssertTrue(words.hasPrefix("\u{FFFC}"), "from the mark")
            XCTAssertTrue(words.hasSuffix(verse.text), "to the verse's last word")
        }
        XCTAssertEqual(CitedRotor.step(items, from: nil, next: true)?.verse, 1)
        XCTAssertEqual(CitedRotor.step(items, from: items[0].range.location, next: true)?.verse, 3)
        XCTAssertNil(CitedRotor.step(items, from: items[1].range.location, next: true))
        XCTAssertEqual(CitedRotor.step(items, from: nil, next: false)?.verse, 3)
        XCTAssertEqual(CitedRotor.step(items, from: items[1].range.location, next: false)?.verse, 1)

        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.textStorage?.setAttributedString(layout.text)
        CitedRotor.attach(to: view, layout: layout)
        let rotor = try XCTUnwrap(view.accessibilityCustomRotors().first)
        XCTAssertEqual(rotor.label, "Cited in “Held by God”")
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .next
        let first = try XCTUnwrap(rotor.itemSearchDelegate?.rotor(rotor, resultFor: search))
        XCTAssertEqual(first.customLabel, "Verse 1, cited in “Held by God”")
        XCTAssertEqual(first.targetRange, items[0].range)
        search.currentItem = first
        XCTAssertEqual(rotor.itemSearchDelegate?.rotor(rotor, resultFor: search)?.customLabel, "Verse 3, cited in “Held by God”")
        search.searchDirection = .previous
        search.currentItem = nil
        XCTAssertEqual(rotor.itemSearchDelegate?.rotor(rotor, resultFor: search)?.customLabel, "Verse 3, cited in “Held by God”",
                       "back from the end")

        CitedRotor.attach(to: view, layout: ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false))
        XCTAssertTrue(view.accessibilityCustomRotors().isEmpty, "nothing cited: no rotor")
    }
}
