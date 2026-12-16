import SwiftData
import SwiftUI
import XCTest

/// Back after a jump, a peek's quote and Add to note, and the open note kept when it's opened
/// again (Codex's iPad review, 2026-10-06).
@MainActor
final class ReaderNavigationTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    /// Use real AppKit mouse tracking. characterIndexForInsertion alone gave the right answer
    /// even when dragging in a narrow pane selected words several places away.
    func testDragInSplitBible() throws {
        let sample = "One bird skipped along the edge of the water. Several others moved past the tree, circling the meadow as they arrived."
        let chapter = Library.Chapter(book: "Example", chapter: 4, sha256: "drag",
                                      verses: (1...18).map { Library.Verse(number: $0, text: sample, missing: false) })
        var extras = ChapterExtras()
        extras.nasb = NasbChapter(headings: [NasbHeading(verse: 1, at: 0, kind: .section, text: "On the water")])
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras)
        for lane in [MarginLane.note, .off] {
            let plan = PageRoom.plan(pageWidth: 622, side: 28, measure: 680, map: .top, glosses: false, lane: lane)
            var last: AppModel.Selection?
            let margin = lane == .off ? nil : ChapterMargin(gap: PageRoom.glossGap, width: plan.gutter,
                                                              key: "margin", leftWidth: plan.leftGutter) { _, _, reuse in
                reuse ?? NSView()
            }
            var cards = 0
            let reader = ChapterTextView(layout: layout, key: "Example 4", endRoom: 100, onSelect: { last = $0 },
                                         measure: plan.measure, margin: margin, wordCard: { _, _ in cards += 1; return nil })
            let host = NSHostingView(rootView: reader)
            let window = NSWindow(contentRect: NSRect(x: 110, y: 100, width: 622, height: 355),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.alphaValue = 0
            window.orderBack(nil)
            defer { window.orderOut(nil); window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
            func findText(_ node: NSView) -> ChapterTextView.QuotingTextView? {
                if let text = node as? ChapterTextView.QuotingTextView { return text }
                for child in node.subviews {
                    if let text = findText(child) { return text }
                }
                return nil
            }
            let view = try XCTUnwrap(findText(host))
            window.makeFirstResponder(view)
            let manager = try XCTUnwrap(view.layoutManager)
            let container = try XCTUnwrap(view.textContainer)
            manager.ensureLayout(for: container)
            XCTAssertEqual(view.textContainerOrigin.x, 28 + plan.leftGutter, accuracy: 0.5)
            func position(_ index: Int) -> CGPoint {
                let glyph = manager.glyphIndexForCharacter(at: index)
                let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let offset = manager.location(forGlyphAt: glyph)
                let p = NSPoint(x: view.textContainerOrigin.x + line.minX + offset.x + 0.5,
                                y: view.textContainerOrigin.y + line.midY)
                return view.convert(p, to: nil)
            }
            func send(_ type: NSEvent.EventType, _ location: CGPoint) throws {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(e)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.016))
            }
            let verse = try XCTUnwrap(layout.verseRanges[2])
            func drag(_ word: String, backwards: Bool = false) throws {
                view.setSelectedRange(NSRange(location: 0, length: 0))
                let range = (layout.text.string as NSString).range(of: word, options: [], range: verse)
                let anchor = backwards ? NSMaxRange(range) : range.location
                let start = position(anchor)
                let end = position(backwards ? range.location : NSMaxRange(range))
                XCTAssertTrue(host.hitTest(start) === view)
                try send(.leftMouseDown, start)
                XCTAssertEqual(view.selectedRange(), NSRange(location: anchor, length: 0), word)
                try send(.leftMouseDragged, CGPoint(x: (start.x + end.x) / 2, y: start.y))
                try send(.leftMouseDragged, end)
                try send(.leftMouseUp, end)
                XCTAssertEqual(view.selectedRange(), range, word)
                XCTAssertEqual(last.flatMap(layout.range(of:)), range, word)
                XCTAssertEqual(cards, 0)
            }
            for word in ["others", "tree", "water", "moved", "along", "circling"] {
                try drag(word)
            }
            if lane == .note {
                let scroll = try XCTUnwrap(view.enclosingScrollView as? ChapterTextView.ChapterScrollView)
                scroll.sidewaysByHand = true
                let x = view.visibleRect.minX - 100
                scroll.contentView.scroll(to: NSPoint(x: x, y: 0))
                XCTAssertEqual(view.visibleRect.minX, x, accuracy: 0.5)
                try drag("tree", backwards: true)
            }
            // A single-click card is deferred while the reader waits for a double-click.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            XCTAssertEqual(cards, 0)
        }
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testBackReturnsToTheSelectedWordsAfterAJump() throws {
        let model = makeModel()
        model.selection = .init(start: 2, end: 2)
        model.show(PassageRef(book: "Example", chapter: 2, verse: 1))
        XCTAssertEqual(model.location.chapter, 2)
        XCTAssertEqual(model.backStack.last?.label, "Example 1:2")
        // Reading on chapter by chapter isn't a jump.
        model.go(-1)
        model.go(1)
        XCTAssertEqual(model.backStack.count, 1)
        model.goBack()
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
        XCTAssertEqual(model.selection?.start, 2)
        XCTAssertTrue(model.backStack.isEmpty)
        // Showing verses in the same chapter isn't a jump either.
        model.show(PassageRef(book: "Example", chapter: 1, verse: 4))
        XCTAssertTrue(model.backStack.isEmpty)
    }

    /// The sidebar's books and Recent (and a note's way back to its words) are jumps too.
    func testAChapterChosenFromAListCountsForBack() {
        let model = makeModel()
        model.selection = .init(start: 2, end: 2)
        model.jump(to: .init(book: "Example", chapter: 2))
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 2))
        XCTAssertEqual(model.backStack.last?.label, "Example 1:2")
        model.jump(to: .init(book: "Example", chapter: 2))
        XCTAssertEqual(model.backStack.count, 1, "choosing where you are already isn't a jump")
        model.goBack()
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
        XCTAssertEqual(model.selection?.start, 2)
    }

    /// No iCloud account reads as that, not as Core Data's "Cocoa error 134400".
    func testNoICloudAccountIsSaidPlainly() {
        let none = NSError(domain: NSCocoaErrorDomain, code: 134400)
        XCTAssertTrue(AppModel.syncProblemWords(none, otherwise: "x").contains("isn’t signed in to iCloud"))
        XCTAssertEqual(AppModel.syncProblemWords(NSError(domain: NSCocoaErrorDomain, code: 1), otherwise: "Disk full"), "Disk full")
        XCTAssertEqual(AppModel.syncProblemWords(nil, otherwise: "unknown error"), "unknown error")
    }

    func testOpeningAPassageLeavesToday() {
        let model = makeModel()
        model.showToday()
        model.show(PassageRef(book: "Example", chapter: 2, verse: 1))
        XCTAssertFalse(model.showingToday)
        model.showToday()
        model.goChapter(-1)
        XCTAssertFalse(model.showingToday)
        XCTAssertEqual(model.location.chapter, 1)
    }

    func testOpeningTheOpenNoteAgainKeepsItsUnsavedWords() throws {
        let model = makeModel()
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        model.editorText = "Saved words"
        model.save()
        let note = try XCTUnwrap(model.notesInChapter().first)
        model.editorText = "Saved words, and more not saved yet"
        model.open(note)
        XCTAssertEqual(model.editing?.body, "Saved words, and more not saved yet")
        model.reveal(note)
        XCTAssertEqual(model.editing?.body, "Saved words, and more not saved yet")
    }

    func testAPeekQuotesWholeVersesAndAddsThemToTheNote() throws {
        let model = makeModel()
        XCTAssertEqual(model.passageQuote(.init(book: "Example", chapter: 2, start: 1, end: 2)),
                       "First phrase, with “punctuation” and <script>literal</script>. Another phrase of grace.\nExample 2:1–2 (NASB95)")
        // Verse 3 is missing in the source: nothing is quoted rather than a quote with a gap.
        XCTAssertNil(model.passageQuote(.init(book: "Example", chapter: 2, start: 2, end: 4)))
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        model.editorText = "A thought"
        model.addPassageToNote(.init(book: "Example", chapter: 2, start: 4, end: 4))
        XCTAssertEqual(model.editing?.body, "A thought\n\nGrace and gracious words.\nExample 2:4 (NASB95)")
        XCTAssertEqual(model.editing?.body, model.editing?.original, "Add to note saves the note")
    }

    /// On the Mac, selected words dragged to another app (or copied from the Edit menu) carry
    /// their quote and reference, as on the iPad; words that can't be quoted go as they are.
    func testTheMacChapterTextWritesTheQuoteForDragsAndCopy() {
        let view = ChapterTextView.QuotingTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.string = "Some words here"
        view.setSelectedRange(NSRange(location: 5, length: 5))
        view.quote = { $0 == NSRange(location: 5, length: 5)
            ? CopiedText(plain: "words\nExample 1:1 (NASB95)", markup: "*words*\nExample 1:1 (NASB95)", rtf: Data("{\\rtf1 words}".utf8), html: "<i>words</i>") : nil }
        let board = NSPasteboard(name: .init("WordsOfLifeTests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertTrue(view.writeSelection(to: board, types: [.string]))
        XCTAssertEqual(board.string(forType: .string), "words\nExample 1:1 (NASB95)")
        // The same words for apps that keep more: a note's markup, RTF and HTML.
        XCTAssertEqual(CopiedText.markup(on: board), "*words*\nExample 1:1 (NASB95)")
        XCTAssertEqual(board.data(forType: .rtf), Data("{\\rtf1 words}".utf8))
        XCTAssertEqual(board.string(forType: .html), "<i>words</i>")
        // Words that can't be quoted go as a plain text view would send them.
        view.setSelectedRange(NSRange(location: 0, length: 4))
        let plain = NSTextView(frame: view.frame)
        plain.string = view.string
        plain.setSelectedRange(NSRange(location: 0, length: 4))
        let other = NSPasteboard(name: .init("WordsOfLifeTests-\(UUID().uuidString)"))
        defer { other.releaseGlobally() }
        XCTAssertEqual(view.writeSelection(to: board, types: [.string]), plain.writeSelection(to: other, types: [.string]))
        XCTAssertNotEqual(board.string(forType: .string), "words\nExample 1:1 (NASB95)")
    }

    /// The Mac's chapter in its scroll view, built by hand now (for the quoting text view): the
    /// text wraps to the view's width as the window resizes, and scrolls down, as
    /// NSTextView.scrollableTextView()'s did.
    func testTheMacChapterScrollViewWrapsAndScrolls() throws {
        let (scroll, view) = ChapterTextView.scrollable()
        XCTAssertNotNil(view.layoutManager, "TextKit 1, so clicks find letters")
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        view.string = String(repeating: "Therefore there is now no condemnation for those who are in Christ Jesus. ", count: 40)
        let layout = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        XCTAssertLessThanOrEqual(used.width, 400.5, "the text wraps to the view's width")
        view.sizeToFit()
        XCTAssertGreaterThan(view.frame.height, 300, "the text runs on below and scrolls")
        scroll.frame = NSRect(x: 0, y: 0, width: 250, height: 300)
        layout.ensureLayout(for: container)
        XCTAssertLessThanOrEqual(layout.usedRect(for: container).width, 250.5, "and wraps again when the window is narrower")
    }

    /// The Mac's chapter keeps the system's scroll bars, at the tile's edges (lane scroll-bars): its
    /// sideways scroller is a subclass, and one that doesn't call itself compatible with overlay
    /// scrollers makes AppKit draw both bars always; and the room under the last line, an inset of
    /// the scroll view's, moved the bars up by as much, the sideways one across the page.
    func testTheMacChapterKeepsTheSystemsScrollBarsAtTheTilesEdges() throws {
        let (scroll, view) = ChapterTextView.scrollable()
        let chapter = try XCTUnwrap(scroll as? ChapterTextView.ChapterScrollView)
        let sideways = try XCTUnwrap(scroll.horizontalScroller), down = try XCTUnwrap(scroll.verticalScroller)
        XCTAssertTrue(type(of: sideways).isCompatibleWithOverlayScrollers, "or the whole scroll view gets the always-drawn bars")
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        // A page taller than its tile, and wider (as with the margins on).
        view.string = String(repeating: "Therefore there is now no condemnation for those who are in Christ Jesus. ", count: 40)
        view.setFrameSize(NSSize(width: 900, height: 2000))
        chapter.setEndRoom(64)
        XCTAssertEqual(scroll.contentInsets.bottom, 64, "the room under the last line is still there")
        for style in [NSScroller.Style.overlay, .legacy] {
            scroll.scrollerStyle = style
            scroll.tile()
            XCTAssertEqual(scroll.scrollerStyle, style, "the style asked for is the one drawn")
            XCTAssertEqual(sideways.frame.maxY, 300, accuracy: 0.5, "the sideways bar lies along the tile's bottom edge, not across the page")
            XCTAssertGreaterThanOrEqual(down.frame.maxY, sideways.frame.minY - 0.5, "and the other one runs down to it")
        }
        chapter.setEndRoom(0)
        scroll.tile()
        XCTAssertEqual(scroll.contentInsets.bottom, 0)
        XCTAssertEqual(sideways.frame.maxY, 300, accuracy: 0.5, "a paged book has no room and the bars stay put")
    }

    /// Each window has a model of its own over the same study: its own passage and note, the
    /// same pulse (a save in one redraws the other), and its own slot for an unsaved note.
    func testWindowsHaveTheirOwnPassageAndNoteButShareTheStudy() throws {
        let first = makeModel()
        // The model's own defaults (a suite of this test's), never `.standard`, which another test
        // process writes too (lane gate-evidence; the flaky window test, wol-1016).
        let savedPlace = defaults.data(forKey: "location")
        XCTAssertNotNil(savedPlace, "the model keeps its place in the defaults it was given")
        let elsewhere = UserDefaults.standard.data(forKey: "location")  // read, never written
        let second = first.anotherWindow(at: .init(book: "Example", chapter: 2), slot: 1)
        XCTAssertEqual(first.location.chapter, 1)
        XCTAssertEqual(second.location.chapter, 2)
        XCTAssertEqual(defaults.data(forKey: "location"), savedPlace, "opening a window doesn't move where the app reopens")
        XCTAssertEqual(UserDefaults.standard.data(forKey: "location"), elsewhere, "the model wrote `.standard`, not its own defaults")
        XCTAssertTrue(first.pulse === second.pulse)

        // A note saved in the second window: the first's study (and its redraws) see it.
        let before = first.revision
        XCTAssertTrue(second.newNote(on: try StudyActions.anchor(in: XCTUnwrap(second.chapter), start: 1, end: 1)))
        second.editorText = "Written in the second window"
        second.save()
        XCTAssertGreaterThan(first.revision, before)
        XCTAssertNil(first.editing, "the first window's editor isn't the second's")
        first.location = .init(book: "Example", chapter: 2)
        XCTAssertEqual(first.notesInChapter().count, 1)

        // Unsaved words in both windows: each in its own slot, each recovered by its own window.
        XCTAssertTrue(first.newNote(on: try StudyActions.anchor(in: XCTUnwrap(first.chapter), start: 2, end: 2)))
        first.editorText = "Unsaved in the first"
        second.editorText = "Written in the second window, more not saved"
        XCTAssertNotEqual(first.unsavedKey, second.unsavedKey)
        let again = makeModel()
        again.recoverUnsavedNote()
        XCTAssertEqual(again.editing?.body, "Unsaved in the first")
        let other = again.anotherWindow(slot: 1)
        XCTAssertEqual(other.editing?.body, "Written in the second window, more not saved")
    }

    /// The unsaved note's key names the store from the app's home, so an update that moves the
    /// app's container (iPhone, iPad) still finds it; a note kept under the old full path comes
    /// across at the next launch.
    func testAnUnsavedNoteSurvivesTheContainerMoving() throws {
        XCTAssertEqual(AppModel.storeName("/var/mobile/Containers/Data/Application/AAA/Library/Application Support/Words of Life/Native",
                                          home: "/var/mobile/Containers/Data/Application/AAA"),
                       "~/Library/Application Support/Words of Life/Native")
        XCTAssertEqual(AppModel.storeName("/tmp/scratch", home: "/Users/someone"), "/tmp/scratch")
        let model = makeModel()
        let name = AppModel.storeName(Store.folder.path)
        guard name.hasPrefix("~/") else { throw XCTSkip("the test store isn't under the home folder") }
        // Kept by the app before an update, under its old container's full path.
        let old = "unsavedNote:/old/container/UUID" + name.dropFirst()
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        model.editorText = "Words from before the update"
        let data = try XCTUnwrap(defaults.data(forKey: model.unsavedKey))
        defaults.removeObject(forKey: model.unsavedKey)
        defaults.set(data, forKey: old)
        let after = makeModel()
        after.recoverUnsavedNote()
        XCTAssertEqual(after.editing?.body, "Words from before the update")
        XCTAssertNil(defaults.data(forKey: old), "the old key goes")
    }

    /// A chapter is the same chapter only by its whole name: "Acts 10" after "Acts 1" is another, so
    /// the text view opens it at its top with no selection kept (the new-user walk, 2026-10-20).
    func testAnotherChapterWhoseNameStartsTheSameIsAnotherChapter() {
        XCTAssertTrue(ChapterLayout.sameChapter("Acts 1#marks|a", "Acts 1#other|b"))
        XCTAssertFalse(ChapterLayout.sameChapter("Acts 1#marks|a", "Acts 10#marks|a"))
        XCTAssertFalse(ChapterLayout.sameChapter("Psalms 11#x", "Psalms 119#x"))
        XCTAssertFalse(ChapterLayout.sameChapter(nil, "Acts 1#x"))
    }

    // MARK: Lane reader-nav (W1-09, W1-26)

    /// W1-09: a new chapter doesn't keep the old one's verse as the verse being read, which a
    /// reading place (`placeVerse`, synced) would carry into the new chapter.
    func testAChapterChangeForgetsTheOldChaptersVerse() {
        let model = makeModel()
        model.readingVerse = 3
        model.go(1)
        XCTAssertNil(model.readingVerse, "the old chapter's verse was carried into the new one")
        XCTAssertEqual(model.placeVerse, 0)
    }

    /// W1-09: the line at the top is the verse being read, whether or not a column follows it.
    func testTheTopLineIsTheVerseBeingRead() {
        let model = makeModel()
        model.readerScrolled(to: .init(verse: 3, offset: 0))
        XCTAssertEqual(model.readingVerse, 3)
        model.readerScrolled(to: nil)
        XCTAssertEqual(model.readingVerse, 1, "at the chapter's top the verse being read is its first")
        // A late measure can't name a verse the chapter hasn't (Psalm 119's 150 in Psalm 120).
        model.readerScrolled(to: .init(verse: 150, offset: 0))
        XCTAssertEqual(model.readingVerse, model.chapter?.verses.last?.number)
    }

    /// W1-09: what sets the verse right after moving (a book leading the Bible, Every work) keeps it.
    func testAVerseSetRightAfterAChapterChangeStays() {
        let model = makeModel()
        model.location = .init(book: "Example", chapter: 2)
        model.readingVerse = 3
        XCTAssertEqual(model.readingVerse, 3)
        XCTAssertEqual(model.placeVerse, 3)
    }

    /// The card's Mark Read only marks: a second tap (or a card behind a read synced from the iPad)
    /// never takes today's reading back (decision 111's spirit; data-safety review).
    func testTheCardsMarkReadNeverUnmarks() throws {
        let model = makeModel()
        model.markReadToday()
        model.markReadToday()
        XCTAssertTrue(model.isReadToday)
        let entries = try container.mainContext.fetch(FetchDescriptor<ReadingEntry>())
        XCTAssertEqual(entries.filter { $0.book == "Example" && $0.chapter == 1 }.count, 1)
    }

    /// W1-09: a Recent chip reopens the chapter at the verse that was at the top when it was left;
    /// a chapter chosen from a list (a chapter-only jump) opens at its top.
    func testARecentChipReopensAtTheVerseLeftAtTheTop() {
        let model = makeModel()
        model.readerScrolled(to: .init(verse: 3, offset: 0))
        model.jump(to: .init(book: "Example", chapter: 2))
        let token = model.bibleSpotToken
        model.jump(to: .init(book: "Example", chapter: 1), resuming: true)
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertEqual(model.bibleSpot?.verse, 3, "the Recent chip opened at the chapter's top")
        XCTAssertEqual(model.bibleSpotToken, token + 1)
        // A chapter-only jump: the top, no spot asked for.
        model.jump(to: .init(book: "Example", chapter: 2))
        XCTAssertEqual(model.bibleSpotToken, token + 1)
        // Resuming a chapter left at its top asks for no spot either.
        model.jump(to: .init(book: "Example", chapter: 1), resuming: true)
        model.jump(to: .init(book: "Example", chapter: 2), resuming: true)
        XCTAssertEqual(model.bibleSpotToken, token + 2, "chapter 1's verse 3 again, chapter 2 (left at its top) nothing")
    }

    /// W1-26: Back keeps a Forward list; a new jump clears it, as a browser's does.
    func testForwardReturnsAfterBackAndANewJumpClearsIt() {
        let model = makeModel()
        model.selection = .init(start: 2, end: 2)
        model.show(PassageRef(book: "Example", chapter: 2, verse: 1))
        model.goBack()
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertEqual(model.forwardStack.map(\.label), ["Example 2:1"])
        model.goForward()
        XCTAssertEqual(model.location.chapter, 2)
        XCTAssertEqual(model.selection?.start, 1)
        XCTAssertTrue(model.forwardStack.isEmpty)
        XCTAssertEqual(model.backStack.map(\.label), ["Example 1:2"])
        model.goBack()
        XCTAssertFalse(model.forwardStack.isEmpty)
        model.jump(to: .init(book: "Example", chapter: 2))
        XCTAssertTrue(model.forwardStack.isEmpty, "a new jump keeps a stale Forward")
        // Reading on chapter by chapter keeps it (it isn't a jump).
        model.goBack()
        model.go(1)
        XCTAssertFalse(model.forwardStack.isEmpty)
    }

    /// W1-26: going to a place in the history list goes back (or forward) that many steps at once.
    func testAPlaceInTheHistoryGoesThereInOneStep() {
        let model = makeModel()
        model.show(PassageRef(book: "Example", chapter: 2, verse: 1))
        model.show(PassageRef(book: "Example", chapter: 1, verse: 3))
        model.show(PassageRef(book: "Example", chapter: 2, verse: 4))
        XCTAssertEqual(model.backStack.count, 3)
        model.goBack(steps: 3)
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertTrue(model.backStack.isEmpty)
        XCTAssertEqual(model.forwardStack.count, 3)
        model.goForward(steps: 2)
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertEqual(model.selection?.start, 3)
        XCTAssertEqual(model.forwardStack.count, 1)
    }

    /// Lane gate-evidence: this device's reading (Recent, each book's last chapter, Recent's spots) is
    /// kept in the defaults the model was given and read back from them by the next model.
    func testTheDevicesReadingIsKeptInTheModelsOwnDefaults() {
        let model = makeModel()
        model.readerScrolled(to: .init(verse: 3, offset: 0))
        model.go(1)
        let again = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        XCTAssertEqual(again.location, .init(book: "Example", chapter: 2), "the place comes back from the model's defaults")
        XCTAssertEqual(again.recent.prefix(2), [.init(book: "Example", chapter: 2), .init(book: "Example", chapter: 1)])
        XCTAssertEqual(again.lastChapters["Example"], 2)
        XCTAssertEqual(again.recentSpots[AppModel.recentKey(.init(book: "Example", chapter: 1))]?.verse, 3)
    }
}
