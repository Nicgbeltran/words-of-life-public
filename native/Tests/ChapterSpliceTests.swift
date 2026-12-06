import AppKit
import SwiftData
import XCTest

/// The chapter's text changed in place (ChapterSplice; lane N1, docs/lanes/n1-verse-blocks.md): a
/// spliced text is exactly a fresh build's, in its characters and attributes and as TextKit lays it
/// out; a change reaches no further than the verse it's on; and a save of ink or writing on the page
/// leaves the chapter's layout as it was. Before N1 the text was set again after every save, a new pen
/// shifted every later verse's target index, and the chips under the words never compared equal.
@MainActor
final class ChapterSpliceTests: XCTestCase {
    /// A chapter of 30 verses with headings before verses 1 and 12 and in the middle of verse 20,
    /// footnote letters in 3 and 15 and italics in 5: what a splice has to get exactly right.
    static let chapter: Library.Chapter = {
        let words = ["grace", "and", "peace", "to", "you", "from", "God", "our", "Father", "the", "Lord", "Jesus", "Christ",
                     "who", "gave", "Himself", "for", "sins", "that", "He", "might", "rescue", "us", "this", "present", "evil", "age"]
        var verses: [Library.Verse] = []
        for n in 1...30 {
            let count = 9 + (n * 7) % 13
            let text = (0..<count).map { words[(n * 5 + $0 * 3) % words.count] }.joined(separator: " ") + "."
            verses.append(Library.Verse(number: n, text: text.prefix(1).uppercased() + text.dropFirst(), missing: false))
        }
        return Library.Chapter(book: "Example", chapter: 9, sha256: "splice-fixture", verses: verses)
    }()

    static let extras: ChapterExtras = {
        var nasb = NasbChapter()
        nasb.headings = [
            NasbHeading(verse: 1, at: 0, kind: .section, text: "The Gospel of Grace"),
            NasbHeading(verse: 12, at: 0, kind: .section, text: "The LORD Is Near"),
            NasbHeading(verse: 20, at: 10, kind: .section, text: "Mid-verse Heading"),
        ]
        nasb.verses[3] = NasbVerse(italics: [], notes: [NasbNote(offset: 6, letter: "a", text: "Lit one")])
        nasb.verses[15] = NasbVerse(italics: [], notes: [NasbNote(offset: 12, letter: "b", text: "Or two")])
        nasb.verses[5] = NasbVerse(italics: [4..<9], notes: [])
        var extras = ChapterExtras()
        extras.nasb = nasb
        return extras
    }()

    static func anchor(_ start: Int, _ end: Int, from: Int? = nil, to: Int? = nil) -> Anchor {
        let last = chapter.verses.first { $0.number == end }!.text.utf16.count
        return Anchor(book: "Example", chapter: 9, start: start, end: end, sourceHash: chapter.sha256, quote: "",
                      startOffset: from ?? 0, endOffset: to ?? last)
    }

    static func layout(marks: [Mark] = [], notes: [Note] = [], room: [Int: CGFloat] = [:], width: CGFloat? = nil,
                       extras: ChapterExtras = extras) -> ChapterLayout {
        ChapterLayout(chapter: chapter, marks: marks, notes: notes, fontSize: 20, dark: false, extras: extras, room: room)
    }

    /// A text storage laid out by TextKit 1 at `width`, as the reader's text views lay it out.
    final class Laid {
        let storage: NSTextStorage
        let manager = NSLayoutManager()
        let container: NSTextContainer
        init(_ text: NSAttributedString, width: CGFloat) {
            storage = NSTextStorage(attributedString: text)
            container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
            storage.addLayoutManager(manager)
            manager.addTextContainer(container)
            manager.ensureLayout(for: container)
        }
        /// Every line: its rect and the characters on it.
        var lines: [String] {
            manager.ensureLayout(for: container)
            var out: [String] = []
            manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, _, _, glyphs, _ in
                let chars = self.manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                out.append("\(rect.integral) \(chars.location)+\(chars.length)")
            }
            return out
        }
    }

    func testTwoBuildsOfTheSameTextAreEqual() {
        XCTAssertNil(ChapterSplice.difference(Self.layout().text, Self.layout().text))
        // The chips under the words (original order) are made afresh each build, as attachments: they
        // compare by what they show, or no paragraph holding one would ever compare equal.
        var extras = Self.extras
        extras.words = [7: (1...4).map { ReferenceData.Word(verse: 7, position: $0, language: "G", original: "λόγος\($0)", translit: "logos",
                                                             gloss: "word", strong: "G3056", grammar: "N-NSM", lemma: "λόγος", lexicalGloss: "word") }]
        XCTAssertNil(ChapterSplice.difference(Self.layout(extras: extras).text, Self.layout(extras: extras).text),
                     "chips and their targets compare equal from one build to the next")
    }

    func testANewPenChangesOnlyItsOwnVerse() throws {
        let before = Self.layout()
        let note = Note(anchor: Self.anchor(6, 6, from: 0, to: 5))
        let after = Self.layout(notes: [note])
        let change = try XCTUnwrap(ChapterSplice.difference(before.text, after.text))
        let verse6 = try XCTUnwrap(before.verseRanges[6]), verse7 = try XCTUnwrap(before.verseRanges[7])
        // The pen goes in before verse 6's words and the note's line under its words: nothing past
        // verse 6 (until N1 every later verse's number held a target index the pen had shifted).
        let verse5 = try XCTUnwrap(before.verseRanges[5])
        XCTAssertLessThan(NSMaxRange(change.old), verse7.location, "the change ends within verse 6")
        XCTAssertGreaterThanOrEqual(change.old.location, NSMaxRange(verse5), "and starts after verse 5")
        XCTAssertLessThanOrEqual(change.old.location, verse6.location)
    }

    func testAHighlightChangesOnlyItsWords() throws {
        let before = Self.layout()
        let mark = Mark(anchor: Self.anchor(14, 14, from: 6, to: 20), color: "green", style: "fill")
        let after = Self.layout(marks: [mark])
        let change = try XCTUnwrap(ChapterSplice.difference(before.text, after.text))
        let words = try XCTUnwrap(before.ranges(mark.anchor).first)
        XCTAssertEqual(change.old, words, "just the highlighted words")
        XCTAssertEqual(change.new, words)
    }

    /// A spliced text is exactly a fresh build's, in characters, attributes and laid-out lines, through
    /// a long run of random highlights (bold and underlines included), notes, pens and room.
    func testSplicesEqualAFreshBuildThroughRandomChanges() throws {
        var seed: UInt64 = 1017
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        var marks: [Mark] = [], notes: [Note] = [], room: [Int: CGFloat] = [:]
        let styles = ["fill", "underline", "bold", "dotted", "text", "large", "strike"]
        for width: CGFloat in [520, 330] {
            var shown = Self.layout(marks: marks, notes: notes, room: room)
            let live = Laid(shown.text, width: width)
            for step in 0..<60 {
                switch next(7) {
                case 0, 1:
                    let start = 1 + next(30), end = min(30, start + next(3))
                    let last = Self.chapter.verses[end - 1].text.utf16.count
                    let from = next(8), to = max(from + 1, last - next(8))
                    marks.append(Mark(anchor: Self.anchor(start, end, from: start == end ? min(from, to - 1) : from, to: to),
                                      color: ["gold", "green", "blue", "rose"][next(4)], style: styles[next(styles.count)]))
                case 2:
                    if !marks.isEmpty { marks.remove(at: next(marks.count)) }
                case 3:
                    let start = 1 + next(30)
                    notes.append(Note(anchor: Self.anchor(start, min(30, start + next(2)))))
                case 4:
                    if !notes.isEmpty { notes.remove(at: next(notes.count)) }
                case 5:
                    room[1 + next(30)] = CGFloat(30 + next(200))
                default:
                    if let verse = room.keys.sorted().first { room[verse] = next(2) == 0 ? nil : CGFloat(30 + next(200)) }
                }
                let new = Self.layout(marks: marks, notes: notes, room: room)
                ChapterSplice.apply(new.text, shown: shown.text, to: live.storage)
                let fresh = Laid(new.text, width: width)
                XCTAssertTrue(live.storage.isEqual(to: fresh.storage), "step \(step) at \(width): the spliced text is a fresh build's")
                XCTAssertEqual(live.lines, fresh.lines, "step \(step) at \(width): laid out line for line as a fresh text")
                shown = new
            }
        }
    }

    func testASelectionAfterAChangeMovesWithTheText() {
        let change = ChapterSplice.Change(old: NSRange(location: 10, length: 2), new: NSRange(location: 10, length: 5))
        XCTAssertEqual(ChapterSplice.moved(NSRange(location: 2, length: 3), by: change), NSRange(location: 2, length: 3))
        XCTAssertEqual(ChapterSplice.moved(NSRange(location: 20, length: 4), by: change), NSRange(location: 23, length: 4))
        XCTAssertNil(ChapterSplice.moved(NSRange(location: 9, length: 4), by: change), "a selection the change touches is found afresh")
    }

    // MARK: A stroke under way (the text view)

    /// The text view showing `layout`, ink on, its strokes' events kept in `events`.
    final class Reader {
        let scroll: NSScrollView
        let view: ChapterTextView.QuotingTextView
        let coordinator = ChapterTextView.Coordinator()
        var events: [InkEvent] = []
        init() {
            (scroll, view) = ChapterTextView.scrollable()
            view.setFrameSize(NSSize(width: 600, height: 4000))
        }
        @MainActor func show(_ layout: ChapterLayout, key: String) {
            ChapterTextView(layout: layout, key: key, onSelect: { _ in }, ink: ChapterInk(active: true, color: "blue"),
                        onInk: { [weak self] in self?.events.append($0) }).update(scroll, coordinator: coordinator)
        }
        /// A short stroke across the start of the word at `index` (the text's characters).
        @MainActor func stroke(at index: Int, during: () -> Void = {}) {
            let manager = view.layoutManager!, container = view.textContainer!
            manager.ensureLayout(for: container)
            let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: index, length: 2), actualCharacterRange: nil)
            var rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
            rect = rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            view.inkLayer.began(CGPoint(x: rect.minX - 2, y: rect.midY))
            during()
            for x in stride(from: rect.minX, through: rect.maxX + 2, by: 2) { view.inkLayer.moved(CGPoint(x: x, y: rect.midY + 1)) }
            view.inkLayer.ended()
        }
    }

    /// A change to the text while a stroke is under way (a note's pen added in verse 1 from another
    /// window, or by Claude) waits whole until the stroke is kept: the stroke goes on the word it was
    /// drawn over, exactly as with nothing changing, and then the text takes the change. Codex's
    /// review of the N1 branch: only the splice waited; the ink's geometry took the new layout at
    /// once, so the stroke was read against the old text through the new text's verses, a word over.
    func testAStrokeUnderWayIsKeptAgainstTheTextItWasDrawnOn() throws {
        let before = Self.layout()
        let after = Self.layout(notes: [Note(anchor: Self.anchor(1, 1, from: 0, to: 5))])
        let verse = try XCTUnwrap(before.verseRanges[12])
        let text = before.text.string as NSString
        let space = text.range(of: " ", options: [], range: NSRange(location: verse.location + 3, length: verse.length - 3))
        let word = space.location + 1  // a word's first letter, well after verse 1
        // With nothing changing.
        let still = Reader()
        still.show(before, key: "Example 9|a")
        still.stroke(at: word)
        guard case let .add(_, verse0, start0, end0, strokes0)? = still.events.last else { return XCTFail("no mark: \(still.events)") }
        // With the pen added while the stroke is under way.
        let moving = Reader()
        moving.show(before, key: "Example 9|a")
        moving.stroke(at: word) { moving.show(after, key: "Example 9|b") }
        guard case let .add(_, verse1, start1, end1, strokes1)? = moving.events.last else { return XCTFail("no mark: \(moving.events)") }
        XCTAssertEqual([verse1, start1, end1], [verse0, start0, end0], "on the word it was drawn over")
        XCTAssertEqual(strokes1.first?.points.first ?? [], strokes0.first?.points.first ?? [], "placed from that word, as drawn")
        // Then the change comes in (the pen's characters: the text view keeps its own attributes).
        XCTAssertEqual(moving.view.string, before.text.string, "the text kept still while the stroke was under way")
        let end = Date().addingTimeInterval(2)
        while moving.view.string != after.text.string, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(moving.view.string, after.text.string, "the text takes the pen once the stroke is kept")
    }

    // MARK: A save doesn't lay out the chapter (the app model)

    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    func makeModel() throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-splice-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    /// Ink on the words and writing in the margin, kept: the chapter's layout key and layout stay as
    /// they were, and none is built (until N1 every save built the chapter again and set its text).
    func testKeepingInkOrMarginWritingBuildsNoChapterText() throws {
        try makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        let first = model.layout(chapter, dark: false)
        let builds = ReaderWork.count(of: "layoutBuilds")
        model.addInk(verse: 2, start: 18, end: 23, strokes: [InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 0.2, 0.5]])])
        XCTAssertEqual(model.chapterInk.count, 1, "the ink was kept")
        model.pageWriting(.newSection(verse: 1, strokes: [DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 10, 0.5], [60, 12, 0.5]])],
                                      height: 1))  // within its verse's line: no room in the text
        XCTAssertEqual(model.actions.pageWritings(book: "Example", chapter: 1).count, 1, "the writing was kept")
        let after = model.layout(chapter, dark: false)
        XCTAssertEqual(after.key, first.key, "the chapter's key is the same")
        XCTAssertEqual(ReaderWork.count(of: "layoutBuilds"), builds, "no chapter text was built")
        // A highlight does change the text: its words' verse is built again (and spliced in).
        model.selection = .init(start: 2, end: 2)
        model.highlight("gold")
        let highlighted = model.layout(chapter, dark: false)
        XCTAssertNotEqual(highlighted.key, first.key)
        let change = try XCTUnwrap(ChapterSplice.difference(first.layout.text, highlighted.layout.text))
        let verse2 = try XCTUnwrap(first.layout.verseRanges[2])
        XCTAssertTrue(NSLocationInRange(change.old.location, verse2) && NSMaxRange(change.old) <= NSMaxRange(verse2),
                      "only verse 2's words changed")
    }

    /// A mark handed over after the page turned (PencilKit hands a stroke over a moment after the
    /// lift; the text view waits for it) is kept on the page it was drawn on. Codex's second review
    /// of the N1 branch: it was anchored in the new chapter. Since decision 1a (lane ni-editor) it
    /// goes into no note by itself, whatever note was written into then or now.
    func testAMarkHandedOverAfterThePageTurnedIsKeptWhereItWasDrawn() throws {
        try makeModel()
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        // Writing into a note on chapter 2, while chapter 1 shows.
        let otherChapter = try XCTUnwrap(library.chapter("Example", 2))
        let note = try model.actions.newNote(try StudyActions.anchor(in: otherChapter, start: 1, end: 1, startOffset: 0, endOffset: 5),
                                             body: "Synthetic note")
        model.writeInto(note.uid)
        let drawnOn = try XCTUnwrap(model.inkPlace)
        XCTAssertNil(drawnOn.note, "a mark goes into no note by itself (decision 1a)")
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertEqual(model.chapter?.chapter, 2, "the page turned")
        let stroke = InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 0.2, 0.5]])
        model.ink(.add(uid: "late", verse: 2, start: 18, end: 23, strokes: [stroke]), drawnOn: drawnOn)
        let ink = try XCTUnwrap(model.actions.ink("late"))
        XCTAssertEqual(ink.anchor.reference, "Example 1:2", "on the page it was drawn on")
        XCTAssertNil(ink.noteUID, "in no note: only Add to note puts a mark in one")
        XCTAssertFalse(model.actions.noteShows(note, at: ink.anchor), "and the note isn't attached at its words")
        // Drawn on the page showing: there, as ever.
        model.ink(.add(uid: "here", verse: 2, start: 18, end: 23, strokes: [stroke]), drawnOn: model.inkPlace)
        XCTAssertEqual(try XCTUnwrap(model.actions.ink("here")).anchor.reference, "Example 2:2")
    }

    /// A highlighter stroke handed over after the page turned names words of the page it was drawn
    /// on: it's made there, never on the same verse of the new chapter (data-safety review of N1),
    /// and never dropped (Codex's review of the follow-up).
    func testAHighlightDrawnBeforeThePageTurnedIsMadeWhereItWasDrawn() throws {
        try makeModel()
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        let span = InkSpan(start: 2, end: 2, startOffset: 18, endOffset: 23)
        let drawnOn = try XCTUnwrap(model.inkPlace)
        let first = AppModel.Location(book: "Example", chapter: 1), next = AppModel.Location(book: "Example", chapter: 2)
        model.location = next
        model.ink(.highlight(span), drawnOn: drawnOn)
        XCTAssertTrue(model.marksInChapter().isEmpty, "nothing highlighted on the new chapter")
        model.location = first
        XCTAssertEqual(model.marksInChapter().count, 1, "highlighted where it was drawn (Codex's review of the follow-up: it was dropped)")
        // The eraser's rub over it, handed over after the page turned again: taken off there.
        model.location = next
        model.ink(.eraseHighlights([span]), drawnOn: drawnOn)
        model.location = first
        XCTAssertTrue(model.marksInChapter().isEmpty, "erased where it was rubbed")
        model.location = next
        model.ink(.highlight(span), drawnOn: model.inkPlace)
        XCTAssertEqual(model.marksInChapter().count, 1, "drawn on the page showing: highlighted as ever")
        // A rub handed over from a chapter the library doesn't have: nothing, never the page showing.
        model.ink(.eraseHighlights([span]), drawnOn: InkPlace(book: "Missing", chapter: 9, note: nil))
        XCTAssertEqual(model.marksInChapter().count, 1, "nothing erased here")
    }

    /// The ink bar's Undo takes back writing in a room or the margin, and an eraser go over it, one
    /// step each; never the ink before it (the UX review of N1: after erasing margin writing, Undo
    /// took the last ink mark off the words). Done puts the eraser back to taking everything.
    func testUndoTakesBackWritingAndItsErasingAndDoneResetsTheEraser() throws {
        try makeModel()
        model.setInking(true)
        model.addInk(verse: 2, start: 18, end: 23, strokes: [InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 0.2, 0.5]])])
        let mark = try XCTUnwrap(model.chapterInk.first)
        let room = try model.actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 4, lineEms: 1.5)
        model.strokeOps.hold = 0
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 20, 0.5], [70, 20, 0.5]])
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .add([line]), lineEms: 1.5))
        model.strokeOps.drain()
        let kept = PageWritings.strokes(room.drawn)
        XCTAssertEqual(kept.count, 1)
        // Erased, then Undo: back, and the ink mark stays.
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .remove(kept, seen: room.drawn), go: UUID(), lineEms: 1.5))
        model.strokeOps.drain()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn))
        model.undoInk()
        XCTAssertEqual(PageWritings.strokes(room.drawn), kept, "the erased writing back")
        XCTAssertNotNil(model.chapterInk.first { $0.id == mark.id }, "the ink before it untouched")
        // Undo again: the writing itself goes (kept as an earlier version), then the ink mark.
        model.undoInk()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "the writing taken back")
        XCTAssertFalse(model.actions.standingRemovals(room.uid).isEmpty, "kept, as a removal (lane N2)")
        model.undoInk()
        XCTAssertNil(model.chapterInk.first { $0.id == mark.id }, "then the ink mark")
        // Done: the eraser takes everything again.
        model.scriptureInk.eraserTakes = .writing
        model.setInking(false)
        XCTAssertEqual(model.scriptureInk.eraserTakes, .everything)
    }

    // MARK: Undo and the page's writing (Codex's review of the N1 follow-up)

    override func tearDown() {
        StudyActions.failSaves = false
        super.tearDown()
    }

    /// A room on Example 1:2, in ink mode, its ops kept as soon as they're drained.
    func roomForUndo(verse: Int = 2) throws -> PageWriting {
        if model == nil { try makeModel() }
        model.setInking(true)
        model.strokeOps.hold = 0
        return try model.actions.makeRoom(book: "Example", chapter: 1, start: verse, end: verse, lines: 4, lineEms: 1.5)
    }

    func line(_ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, y, 0.5], [70, y, 0.5]])
    }

    func write(_ room: PageWriting, _ stroke: DrawingData.Stroke) {
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .add([stroke]), lineEms: 1.5))
        model.strokeOps.drain()
    }

    /// Lets the queue finish anything it put back in line (a retry runs on the next turn of the run loop).
    func settle() {
        let end = Date().addingTimeInterval(2)
        repeat { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) } while !model.strokeOps.pending().isEmpty && Date() < end
    }

    func eraseKept(_ room: PageWriting, _ strokes: [DrawingData.Stroke], go: UUID = UUID()) {
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .remove(strokes, seen: room.drawn), go: go, lineEms: 1.5))
        model.strokeOps.drain()
    }

    /// Written, erased, then both taken back while saves fail: when saves work again the writing
    /// stays gone (the review: the retry put the Undo's restoring add back after the later Undo had
    /// taken the writing off).
    func testUndoWhileSavesFailNeverBringsWritingBack() throws {
        let room = try roomForUndo()
        write(room, line(20))
        let a = PageWritings.strokes(room.drawn)
        eraseKept(room, a)
        XCTAssertTrue(PageWritings.isEmpty(room.drawn))
        StudyActions.failSaves = true
        model.undoInk()  // the erasing taken back; its save fails
        model.undoInk()  // the writing taken back; its save fails too
        StudyActions.failSaves = false
        model.strokeOps.drain()
        settle()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "both steps taken back, in order: the writing gone")
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    /// An erase whose save failed, kept on a retry after the study was rolled back: one Undo step,
    /// which brings the stroke back once (the review: the retry recorded it twice, and Undo wrote it
    /// back twice).
    func testAnEraseKeptOnARetryIsOneStepThatBringsItBackOnce() throws {
        let room = try roomForUndo()
        write(room, line(20))
        let a = PageWritings.strokes(room.drawn)
        StudyActions.failSaves = true
        eraseKept(room, a)
        container.mainContext.rollback()  // another action's failed save
        StudyActions.failSaves = false
        model.strokeOps.drain()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn))
        XCTAssertEqual(model.scriptureInk.undo.count, 2, "the writing and its erasing, a step each")
        model.undoInk()
        XCTAssertEqual(PageWritings.strokes(room.drawn), a, "back once")
    }

    /// Undo pressed while the last stroke is still being kept takes that stroke back, not the ink
    /// mark drawn before it (the review: its step didn't exist yet).
    func testUndoWhileAStrokeIsBeingKeptTakesThatStrokeBack() throws {
        let room = try roomForUndo()
        model.addInk(verse: 2, start: 18, end: 23, strokes: [InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 0.2, 0.5]])])
        let mark = try XCTUnwrap(model.chapterInk.first)
        model.strokeOps.hold = 30
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .add([line(20)]), lineEms: 1.5))
        model.undoInk()
        XCTAssertNotNil(model.chapterInk.first { $0.id == mark.id }, "the ink mark before it stays")
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "the stroke taken back")
    }

    /// Erased writing brought back meanwhile (Bring Back Earlier Writing, in another window): Undo
    /// doesn't write it a second time (the review: it was added again regardless).
    func testUndoBringsBackOnlyErasedWritingStillMissing() throws {
        let room = try roomForUndo()
        write(room, line(20))
        let a = PageWritings.strokes(room.drawn)
        eraseKept(room, a)
        XCTAssertTrue(try model.actions.bringBackEarlier(room, lineEms: 1.5))
        XCTAssertEqual(PageWritings.strokes(room.drawn), a)
        model.undoInk()
        XCTAssertEqual(PageWritings.strokes(room.drawn), a, "once, not twice")
    }

    /// Undo of a stroke whose save still fails lets it go: it's never kept later.
    func testUndoOfAStrokeNotKeptYetLetsItGo() throws {
        let room = try roomForUndo()
        StudyActions.failSaves = true
        write(room, line(20))
        model.undoInk()
        StudyActions.failSaves = false
        model.strokeOps.drain()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "never kept")
        XCTAssertTrue(model.strokeOps.pending().isEmpty)
    }

    /// One eraser pass is one Undo step, whatever rooms it reached; the next pass in the same go is
    /// another (each pass is one stroke of the eraser).
    func testEachEraserPassIsOneUndoStep() throws {
        let room = try roomForUndo(), other = try roomForUndo(verse: 3)
        write(room, line(20)); write(other, line(20)); write(room, line(40))
        let a = PageWritings.strokes(room.drawn), b = PageWritings.strokes(other.drawn)
        let go = UUID(), first = UUID(), second = UUID()
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([a[0]], seen: room.drawn), go: go, lineEms: 1.5, pass: first))
        model.strokeOps.add(StrokeOp(target: .writing(uid: other.uid), change: .remove(b, seen: other.drawn), go: go, lineEms: 1.5, pass: first))
        model.strokeOps.drain()
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([a[1]], seen: room.drawn), go: go, lineEms: 1.5, pass: second))
        model.strokeOps.drain()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn) && PageWritings.isEmpty(other.drawn))
        model.undoInk()
        XCTAssertEqual(PageWritings.strokes(room.drawn), [a[1]], "the second pass taken back")
        XCTAssertTrue(PageWritings.isEmpty(other.drawn), "not the first")
        model.undoInk()
        let back = PageWritings.strokes(room.drawn)
        XCTAssertTrue(back.count == 2 && a.allSatisfy { back.contains($0) }, "the first pass, in both rooms at once")
        XCTAssertEqual(PageWritings.strokes(other.drawn), b)
    }

    /// A highlighter stroke handed over after another note was opened on the same page keeps the
    /// colour it was drawn in (Codex's second review of the follow-up: the note opened since took
    /// it). Since decision 1a (lane ni-editor) it goes into neither note by itself.
    func testAHighlightHandedOverAfterAnotherNoteOpenedKeepsItsColourAndNoNote() throws {
        try makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        let first = try model.actions.newNote(try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 0, endOffset: 5), body: "Synthetic A")
        let second = try model.actions.newNote(try StudyActions.anchor(in: chapter, start: 4, end: 4, startOffset: 0, endOffset: 5), body: "Synthetic B")
        model.writeInto(first.uid)
        model.scriptureInk.highlightColor = "green"
        let drawnOn = try XCTUnwrap(model.inkPlace)
        model.writeInto(second.uid)
        model.scriptureInk.highlightColor = "blue"
        model.ink(.highlight(InkSpan(start: 2, end: 2, startOffset: 18, endOffset: 23)), drawnOn: drawnOn)
        let mark = try XCTUnwrap(model.marksInChapter().first)
        XCTAssertNil(mark.noteUID, "in no note: the note opened since doesn't take it, nor the first")
        XCTAssertEqual(mark.color, "green", "in the colour it was drawn in")
    }

    /// A stroke whose save failed leaves its change waiting unsaved in the study; a writing op's
    /// failed save after it takes back that op alone (Codex's second review of the follow-up: the
    /// rollback threw the other change away).
    func testAFailedWritingSaveKeepsAnotherChangeWaitingUnsaved() throws {
        let room = try roomForUndo()
        let first = InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 0.2, 0.5]])
        model.addInk(verse: 2, start: 18, end: 23, strokes: [first])
        let mark = try XCTUnwrap(model.actions.ink(try XCTUnwrap(model.chapterInk.first).id))
        // Its next stroke's save failed (savePage reports it and leaves the change unsaved).
        container.mainContext.insert(WritingPiece(placeKind: "words", placeUID: mark.uid, anchor: mark.anchor, space: "word-em",
                                                  elements: [WritingElement.make(InkStroke(color: "red", width: 0.09, points: [[0, 1, 0.5], [2, 1.2, 0.5]]),
                                                                                 kind: "stroke")], device: ""))
        XCTAssertTrue(container.mainContext.hasChanges)
        StudyActions.failSaves = true
        write(room, line(20))
        StudyActions.failSaves = false
        XCTAssertEqual(mark.drawnInk.count, 2, "the other change kept")
        XCTAssertFalse(container.mainContext.hasChanges, "and saved")
        model.strokeOps.drain()
        XCTAssertEqual(PageWritings.strokes(room.drawn).count, 1, "the stroke kept on the retry")
    }

    /// Undo's putting back of erased writing waits (its save failed) while another window brings the
    /// writing back: kept later, it doesn't write it a second time (Codex's second review of the
    /// follow-up: what was missing was worked out once, when Undo queued it).
    func testUndoWaitingToBeKeptDoesntWriteBackWhatCameBackMeanwhile() throws {
        let room = try roomForUndo()
        write(room, line(20))
        let a = PageWritings.strokes(room.drawn)
        eraseKept(room, a)
        StudyActions.failSaves = true
        model.undoInk()
        StudyActions.failSaves = false
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "Undo's op waits")
        XCTAssertTrue(try model.actions.bringBackEarlier(room, lineEms: 1.5), "another window brings it back")
        model.strokeOps.drain()
        settle()
        XCTAssertEqual(PageWritings.strokes(room.drawn), a, "once")
    }

    /// The room an unsized room needs (its ink and a line) is spacing in the text, measured in the
    /// page's lines: another line spacing alone gives it again (Codex's review of the N1 branch: the
    /// text's inputs were cached by the study, the writing and the text size only, so the old room
    /// stayed). A margin section needs none since lane bible-space, so the test uses a room.
    func testTheRoomIsWorkedOutAgainForAnotherLineSpacing() throws {
        try makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        let room = try model.actions.openRoom(book: chapter.book, chapter: chapter.chapter, start: 1, end: 1, lineEms: model.pageLineEms)
        model.pageWriting(.write(uid: room.uid, strokes: [DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 10, 0.5], [60, 12, 0.5]])],
                                 height: room.height, base: room.drawn))
        let look = ReadingLook.shared
        let before = look.style.spacing
        defer { look.forThisRun { $0.style.spacing = before } }
        look.forThisRun { $0.style.spacing = .book }
        let book = model.textInputs(chapter, fontSize: 20).room
        XCTAssertFalse(book.isEmpty, "the room needs space")
        XCTAssertEqual(book, model.pageRoomSpacing(chapter, fontSize: 20))
        look.forThisRun { $0.style.spacing = .open }
        let open = model.textInputs(chapter, fontSize: 20).room
        XCTAssertEqual(open, model.pageRoomSpacing(chapter, fontSize: 20), "worked out again for the new spacing, as a fresh working out gives it")
    }
}
