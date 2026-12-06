import AppKit
import SwiftData
import XCTest

/// Lane ni-fixes (2026-10-22): the logic of three of its fixes that the other test files don't hold.
/// W1-16, each highlight style drawn as the menu says; W1-03, which new notes take the keyboard as
/// their editor opens; W1-77, the verse at the top held through a change of the text above it.
@MainActor
final class NotesAndInkFixesTests: XCTestCase {

    // MARK: W1-16: the Styles menu says what the page draws

    /// Every one of the 71 styles is drawn on the page as the look the menu names, read from one
    /// table (HighlightStyle.Look), checked on the attributed string the reader shows.
    func testEachStyleIsDrawnAsItsMenuSays() throws {
        XCTAssertEqual(HighlightStyle.all.count, 71)
        let serif = NSFont(name: "Charter", size: 20) ?? NSFont.systemFont(ofSize: 20)
        for style in HighlightStyle.all {
            let text = NSMutableAttributedString(string: "grace and peace", attributes: [.font: serif])
            let mark = Mark(anchor: try anchor(), color: "blue", style: style.id)
            ChapterLayout.apply(mark, to: text, range: NSRange(location: 0, length: 5), serif: serif, dark: false)
            let a = text.attributes(at: 0, effectiveRange: nil)
            let underline = (a[.underlineStyle] as? Int) ?? 0
            for look in style.looks {
                switch look {
                case .highlight, .solid: XCTAssertNotNil(a[.backgroundColor], style.id)
                case .coloredWords: XCTAssertNotNil(a[.foregroundColor], style.id)
                case .underline: XCTAssertEqual(underline, NSUnderlineStyle.single.rawValue | NSUnderlineStyle.thick.rawValue, style.id)
                case .thinUnderline: XCTAssertEqual(underline, NSUnderlineStyle.single.rawValue, style.id)
                case .doubleUnderline: XCTAssertEqual(underline, NSUnderlineStyle.double.rawValue, style.id)
                case .thickDoubleUnderline: XCTAssertEqual(underline, NSUnderlineStyle.double.rawValue | NSUnderlineStyle.thick.rawValue, style.id)
                case .dashDotUnderline: XCTAssertNotEqual(underline & NSUnderlineStyle.patternDashDot.rawValue, 0, style.id)
                case .dottedUnderline: XCTAssertNotEqual(underline & NSUnderlineStyle.patternDot.rawValue, 0, style.id)
                case .strike: XCTAssertNotNil(a[.strikethroughStyle], style.id)
                case .bold: XCTAssertTrue((a[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true, style.id)
                case .italic: XCTAssertTrue((a[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) == true, style.id)
                case .larger: XCTAssertGreaterThan((a[.font] as? NSFont)?.pointSize ?? 0, 20, style.id)
                case .smallCaps:
                    // Charter has no small capitals, so the font alone showed nothing (the crawl): coloured too.
                    XCTAssertNotNil(a[.font], style.id)
                    XCTAssertNotNil(a[.foregroundColor], style.id)
                case .shadow, .glow, .fire: XCTAssertNotNil(a[.shadow], style.id)
                }
            }
            // Nothing beyond the mark's words, and no character added or taken (contract 108).
            XCTAssertEqual(text.string, "grace and peace")
            XCTAssertNil(text.attributes(at: 6, effectiveRange: nil)[.backgroundColor], style.id)
            // What the menu calls it: the name alone only when the page draws what it says.
            if style.shownAsNamed {
                XCTAssertEqual(style.menuTitle, style.label, style.id)
            } else {
                XCTAssertEqual(style.menuTitle, "\(style.label) — shows as \(style.looks.map(\.words).joined(separator: " and "))", style.id)
            }
        }
    }

    /// The styles the crawls found drawn as something else are named with what they show as.
    func testTheStylesThatPromiseMoreSayWhatTheyShowAs() throws {
        func title(_ id: String) throws -> String { try XCTUnwrap(HighlightStyle.named(id)).menuTitle }
        for id in ["box", "color-box", "double-box", "brackets", "margin-bar", "margin-pointer", "pointers", "outline"] {
            XCTAssertTrue(try title(id).hasSuffix(" — shows as a highlight"), id)
        }
        XCTAssertEqual(try title("block"), "New line before and after — shows as a solid background")
        XCTAssertEqual(try title("all-caps"), "All caps — shows as coloured words, in small capitals where the typeface has them")
        XCTAssertEqual(try title("small-caps"), "Small caps — shows as coloured words, in small capitals where the typeface has them")
        XCTAssertEqual(try title("wavy"), "Wavy underline — shows as a dash-dot underline")
        XCTAssertEqual(try title("exclamation"), "Exclamation — shows as an underline", "no ! is drawn")
        XCTAssertEqual(try title("study-atonement"), "Atonement — shows as an underline", "no ✝ is drawn")
        XCTAssertEqual(try title("study-god"), "God — shows as bold coloured words")
        for id in ["fill", "underline", "double-underline", "dotted", "strike", "glow"] {
            XCTAssertEqual(try title(id), try XCTUnwrap(HighlightStyle.named(id)).label, id)
        }
        XCTAssertFalse(HighlightStyle.all.contains { $0.menuTitle.contains("✝") }, "no symbol promised")
    }

    // MARK: W1-03: a new typed note takes the keyboard

    func testOnlyANewTypedNoteTakesTheKeyboard() throws {
        let a = try anchor()
        let new = AppModel.Editing(anchor: a, body: "", original: "")
        XCTAssertTrue(NewNoteFocus.wants(new, drawingOpen: false, handwriting: nil), "Note, ⇧⌘N")
        var otherBible = new
        otherBible.body = "In the beginning God\n\n"
        XCTAssertTrue(NewNoteFocus.wants(otherBible, drawingOpen: false, handwriting: nil), "⇧⌘N on another Bible's page: its words, then typing")
        XCTAssertFalse(NewNoteFocus.wants(new, drawingOpen: true, handwriting: nil), "Write by hand: the box is open")
        XCTAssertFalse(NewNoteFocus.wants(new, drawingOpen: false, handwriting: new.workLineage), "Write by hand's note")
        var saved = new
        saved.noteUID = "note-1"
        XCTAssertFalse(NewNoteFocus.wants(saved, drawingOpen: false, handwriting: nil), "a saved note (strip, page, list)")
        var recovered = new
        recovered.body = "Words typed before the app stopped"
        XCTAssertFalse(NewNoteFocus.wants(recovered, drawingOpen: false, handwriting: nil), "work brought back with words in it")
        var drawn = new
        drawn.body = DrawingFormat.reference("d-1")
        XCTAssertFalse(NewNoteFocus.wants(drawn, drawingOpen: false, handwriting: nil), "a note with handwriting in it")
        var workflow = new
        workflow.workflowRunUID = "run"
        XCTAssertFalse(NewNoteFocus.wants(workflow, drawingOpen: false, handwriting: nil), "a workflow answer has its own request")
        var draft = new
        draft.draftUID = "draft"
        XCTAssertFalse(NewNoteFocus.wants(draft, drawingOpen: false, handwriting: nil), "a draft from Claude")
        var sermon = new
        sermon.sermonPart = "capture"
        XCTAssertFalse(NewNoteFocus.wants(sermon, drawingOpen: false, handwriting: nil), "a sermon's page")
        // Once per editor in a run; the request names the editor, not a note.
        let first = try XCTUnwrap(NewNoteFocus.request(for: new, drawingOpen: false, handwriting: nil))
        XCTAssertEqual(first.noteUID, new.id)
        XCTAssertNotNil(first.token)
        XCTAssertNil(NewNoteFocus.request(for: new, drawingOpen: false, handwriting: nil), "not again for the same editor")
        XCTAssertNotNil(NewNoteFocus.request(for: AppModel.Editing(anchor: a, body: "", original: ""), drawingOpen: false, handwriting: nil),
                        "another new note")
    }

    // MARK: W1-77: the verse at the top, held

    /// A chapter of 20 long verses laid out at 300 points, verse 12 at the view's top. A line of
    /// another Bible under each verse puts lines above it: held by its verse, verse 12 comes back to
    /// the top, the same distance below the edge; kept by its pixel offset (as before this lane) the
    /// top shows an earlier verse.
    func testTheVerseAtTheTopIsHeldWhenTextAboveItGrows() throws {
        let chapter = try longChapter()
        let plain = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false)
        var extras = ChapterExtras()
        extras.beside = OpenLibrary.BesideText(id: "MADE", name: "A Made-up Bible", short: "MUB",
                                               verses: Dictionary(uniqueKeysWithValues: (1...20).map { ($0, "Made-up words under verse \($0), long enough to wrap onto a second line here.") }))
        let under = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false, extras: extras)
        XCTAssertGreaterThan(under.text.length, plain.text.length)
        let storage = NSTextStorage(attributedString: plain.text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        func lineTop(_ layout: ChapterLayout, verse: Int, offset: Int = 0) throws -> CGFloat {
            let range = try XCTUnwrap(layout.verseRanges[verse])
            return manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: range.location + offset), effectiveRange: nil).minY
        }
        func verse(at top: CGFloat, in layout: ChapterLayout) -> Int? {
            layout.verse(at: manager.characterIndexForGlyph(at: manager.glyphIndex(for: CGPoint(x: 20, y: top + 1), in: container)))
        }
        // Verse 12's second line at the top, partly above the edge.
        let top = try lineTop(plain, verse: 12, offset: 60) + 4
        let hold = try XCTUnwrap(plain.topHold(top: top, manager: manager, container: container))
        XCTAssertEqual(hold.spot.verse, 12)
        XCTAssertLessThan(hold.below, 0, "its line partly above the edge")

        storage.setAttributedString(under.text)
        manager.ensureLayout(for: container)
        XCTAssertLessThan(verse(at: top, in: under) ?? 99, 12, "the old pixel offset now shows an earlier verse (the bug)")
        let held = try XCTUnwrap(under.top(for: hold, manager: manager, container: container))
        XCTAssertEqual(verse(at: held, in: under), 12, "held: verse 12 at the top")
        XCTAssertEqual(held - (try lineTop(under, verse: 12, offset: hold.spot.offset)), -hold.below, accuracy: 0.5, "the same distance below the edge")

        // The top in the text under a verse holds the next verse's start, and back again it's there.
        let between = try lineTop(under, verse: 12) - 30
        XCTAssertEqual(verse(at: between, in: under), 12, "the line under verse 11, just above verse 12")
        let hold2 = try XCTUnwrap(under.topHold(top: between, manager: manager, container: container))
        XCTAssertEqual(hold2.spot.verse, 12)
        XCTAssertEqual(hold2.spot.offset, 0)
        XCTAssertEqual(hold2.below, 30, accuracy: 0.5)
        storage.setAttributedString(plain.text)
        manager.ensureLayout(for: container)
        let back = try XCTUnwrap(plain.top(for: hold2, manager: manager, container: container))
        XCTAssertEqual(try lineTop(plain, verse: 12) - back, 30, accuracy: 0.5, "verse 12 the same 30 points below the top")
        // At the chapter's very top nothing is held (it stays at the top).
        XCTAssertNil(plain.topHold(top: 0, manager: manager, container: container))
    }

    /// Rewrapped at another width (a pane closed): the same verse at the top.
    func testTheVerseAtTheTopIsHeldWhenTheLinesWrapAgain() throws {
        let layout = ChapterLayout(chapter: try longChapter(), marks: [], notes: [], fontSize: 18, dark: false)
        let storage = NSTextStorage(attributedString: layout.text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let range = try XCTUnwrap(layout.verseRanges[15])
        let top = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: range.location), effectiveRange: nil).minY
        let hold = try XCTUnwrap(layout.topHold(top: top, manager: manager, container: container))
        container.size = NSSize(width: 520, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let held = try XCTUnwrap(layout.top(for: hold, manager: manager, container: container))
        XCTAssertLessThan(held, top, "wider: less above it")
        // Verse 15 begins on the top line (after the end of 14, verses running on): it's held.
        XCTAssertEqual(hold.spot.verse, 15)
        XCTAssertEqual(hold.spot.offset, 0)
        let index = try XCTUnwrap(layout.index(of: hold.spot))
        let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: index), effectiveRange: nil)
        XCTAssertEqual(line.minY, held, accuracy: 0.5)
    }

    // MARK: Helpers

    private func anchor() throws -> Anchor {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        return try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
    }

    private func longChapter() throws -> Library.Chapter {
        var source = "---\nbook: \"Example\"\nchapter: 2\ntestament: OT\nbook_order: 1\nverses: 20\ntranslation: NASB95\ntype: scripture\n---\n# Example 2\n"
        for v in 1...20 {
            source += "Example 2:\(v) — Verse \(v) has words enough to run over several lines at this width, and then a few more words besides. ^v\(v)\n"
        }
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        return try XCTUnwrap(library.chapter("Example", 2))
    }
}
