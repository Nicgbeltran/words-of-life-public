import SwiftData
import XCTest

/// Lane board-add-verses (docs/lanes/board-add-verses.md): the Study board's Pin field reads typed verses
/// ("Rom 8:28-30; Jn 3:16; Ps 23") into cards, keeping only the bad pieces with the sermon box's words, and the
/// cards land where he last tapped the board (the landing point), else as a pin always placed them, the middle of
/// the view standing in for the count grid while the board is on screen. Synthetic verse counts and text only:
/// no Scripture in the repository.
@MainActor
final class BoardAddVersesTests: XCTestCase {
    private var books: [(name: String, chapters: Int)] = []
    private var container: ModelContainer!
    private var actions: StudyActions!

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: BoardAddVersesTests.self).url(forResource: "reference-cases", withExtension: "json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        books = try XCTUnwrap(cases["books"] as? [[Any]]).map { (name: $0[0] as! String, chapters: $0[1] as! Int) }
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }

    // MARK: Reading what he typed

    /// Made-up last verses (a chapter not listed has 30); Obadiah isn't on this device.
    private let counts: [String: [Int: Int]] = [
        "Romans": [1: 32, 3: 31, 8: 39, 9: 33], "John": [3: 36], "Psalms": [23: 6, 24: 10, 25: 22],
        "Matthew": [3: 17, 4: 25], "Jude": [1: 25], "Galatians": [2: 21, 3: 29],
    ]

    private func last(_ book: String, _ chapter: Int) -> Int? {
        if book == "Obadiah" { return nil }
        if let n = counts[book]?[chapter] { return n }
        guard let b = books.first(where: { $0.name == book }), (1...b.chapters).contains(chapter) else { return nil }
        return 30
    }

    private func read(_ typed: String) -> BoardAddVerses.Read {
        BoardAddVerses.read(typed, books: books, lastVerse: last)
    }

    private func card(_ book: String, _ chapter: Int, _ start: Int, _ end: Int? = nil, whole: Bool = false) -> BoardAddVerses.Card {
        BoardAddVerses.Card(book: book, chapter: chapter, start: start, end: end ?? start, whole: whole)
    }

    /// Fails before: the board's Pin took no typing at all.
    func testPassagesAChapterAndLowerCaseEachBecomeACard() {
        let r = read("Rom 8:28-30; Jn 3:16; Ps 23")
        XCTAssertEqual(r.cards, [card("Romans", 8, 28, 30), card("John", 3, 16), card("Psalms", 23, 1, 6, whole: true)])
        XCTAssertEqual(r.left, ""); XCTAssertNil(r.problem)
        XCTAssertEqual(r.cards[2].title, "Psalms 23", "a whole chapter is named for its chapter")
        XCTAssertNil(r.cards[0].title, "a passage takes its reference as its title when pinned")
        XCTAssertEqual(read("rom 8:28; jn 3:16").cards, [card("Romans", 8, 28), card("John", 3, 16)], "lower case, as typed on the Mac")
    }

    func testARangeAcrossChaptersIsACardPerChapter() {
        XCTAssertEqual(read("Rom 8:38–9:2").cards, [card("Romans", 8, 38, 39), card("Romans", 9, 1, 2)])
        XCTAssertEqual(read("Rom 8:38 — 9:2").cards, [card("Romans", 8, 38, 39), card("Romans", 9, 1, 2)], "the iPad's em dash")
        XCTAssertEqual(read("Ps 23–24").cards, [card("Psalms", 23, 1, 6, whole: true), card("Psalms", 24, 1, 10, whole: true)])
        XCTAssertEqual(read("Rom 8; 9:4").cards, [card("Romans", 8, 1, 39, whole: true), card("Romans", 9, 4)])
    }

    /// The tests review (A1, A2, A8): suffixes stay lower case, joiners are put back in lower case (the iPad
    /// capitalises each word), and Scribble's capitals read.
    func testSuffixesJoinersAndCapitalsRead() {
        XCTAssertEqual(BoardAddVerses.capitalised("rom 8:28a and 30; 1cor 13:4 esv; ii tim 3:16 Or 4"),
                       "Rom 8:28a and 30; 1Cor 13:4 ESV; II Tim 3:16 or 4")
        XCTAssertEqual(BoardAddVerses.capitalised("ROM 8:28A").utf16.count, "ROM 8:28A".utf16.count)
        let suffixed = read("Rom 8:28a; 3:16ff; 1cor 13:4")
        XCTAssertEqual(suffixed.cards, [card("Romans", 8, 28), card("Romans", 3, 16), card("1 Corinthians", 13, 4)])
        XCTAssertNil(suffixed.problem)
        let joined = read("Rom 8:28 And 30; Ps 23 Or 24")
        XCTAssertEqual(joined.cards, [card("Romans", 8, 28), card("Romans", 8, 30), card("Psalms", 23, 1, 6, whole: true),
                                      card("Psalms", 24, 1, 10, whole: true)])
        XCTAssertNil(joined.problem)
        let between = read("Rom 8:28 and Jn 3:16")
        XCTAssertEqual(between.cards, [card("Romans", 8, 28), card("John", 3, 16)])
        XCTAssertEqual(between.left, ""); XCTAssertNil(between.problem, "a joiner left between two references isn't a bad piece")
        let caps = read("ROM 8:28A; PS 23; JN 3:16")
        XCTAssertEqual(caps.cards, [card("Romans", 8, 28), card("Psalms", 23, 1, 6, whole: true), card("John", 3, 16)])
        XCTAssertNil(caps.problem)
        XCTAssertEqual(read("Jn 3:16 ESV").cards, [card("John", 3, 16)])
        XCTAssertNil(read("jn 3:16 esv").problem, "a version named after it is read, and ignored")
    }

    /// What reads is pinned; the field keeps only the bad pieces, with the sermon box's words (References.check
    /// and the verse check moved into Model).
    func testBadPiecesStayWithTheirProblem() {
        let one = read("Rom 8:28; Rom 17:1; Jn 3:16")
        XCTAssertEqual(one.cards, [card("Romans", 8, 28), card("John", 3, 16)])
        XCTAssertEqual(one.left, "Rom 17:1"); XCTAssertEqual(one.problem, "Romans has 16 chapters.")
        let two = read("Rom 17:1; Jn 30:1")
        XCTAssertEqual(two.cards, [])
        XCTAssertEqual(two.left, "Rom 17:1; Jn 30:1"); XCTAssertEqual(two.problem, "Romans has 16 chapters.", "split on ;, each parsed")
        let carried = read("Rom 8:28; 17:1")
        XCTAssertEqual(carried.cards, [card("Romans", 8, 28)])
        XCTAssertEqual(carried.left, "Romans 17:1", "a bad continuation keeps its book"); XCTAssertEqual(carried.problem, "Romans has 16 chapters.")
        let verse = read("Rom 8:99")
        XCTAssertEqual(verse.cards, []); XCTAssertEqual(verse.left, "Rom 8:99"); XCTAssertEqual(verse.problem, "Romans 8 has 39 verses.")
        let end = read("Rom 8:28-99")
        XCTAssertEqual(end.cards, []); XCTAssertEqual(end.problem, "Romans 8 has 39 verses.", "strict: no silent clamp")
        let psalm = read("Ps 23:1, 24")
        XCTAssertEqual(psalm.cards, [card("Psalms", 23, 1)]); XCTAssertEqual(psalm.left, "Psalms 23:24")
        XCTAssertEqual(psalm.problem, "Psalm 23 has 6 verses.")
        let words = read("hello")
        XCTAssertEqual(words.cards, []); XCTAssertEqual(words.left, "hello")
        XCTAssertEqual(words.problem, "“hello” isn't a passage: try John 3:16")
        let bare = read("Romans")
        XCTAssertEqual(bare.cards, [], "a bare book name isn't chapter 1"); XCTAssertEqual(bare.left, "Romans")
        XCTAssertEqual(bare.problem, "Romans needs a chapter: Romans 1.")
        let backwards = read("Rom 8:30-28")
        XCTAssertEqual(backwards.cards, []); XCTAssertEqual(backwards.problem, "The range ends before it starts.")
        let away = read("Obad 1:1")
        XCTAssertEqual(away.cards, []); XCTAssertEqual(away.problem, "Obadiah 1 isn't on this device yet.")
        let empty = read("  ")
        XCTAssertEqual(empty.cards, []); XCTAssertEqual(empty.problem, "Type verses to pin: Rom 8:28; Ps 23")
    }

    func testTwentyAtMostAndRepeatsOnce() {
        let flood = read("Ps 1–150")
        XCTAssertEqual(flood.cards, [], "nothing pinned"); XCTAssertEqual(flood.left, "Ps 1–150")
        XCTAssertEqual(flood.problem, "That's 150 cards: pin at most 20 at once.")
        XCTAssertEqual(read("Jn 3:16; Jn 3:16; John 3:16").cards, [card("John", 3, 16)], "exact repeats in one Return pin once")
    }

    /// Scan's own rules, kept as they are (the plan's known traps).
    func testTheKnownTraps() {
        XCTAssertEqual(read("Rom 8:28; 9").cards, [card("Romans", 8, 28), card("Romans", 8, 9)], "a bare number after a verse is a verse")
        XCTAssertEqual(read("Jude 3").cards, [card("Jude", 1, 3)])
        XCTAssertEqual(read("Jude 1").cards, [card("Jude", 1, 1, 25, whole: true)], "Jude 1 alone is the whole book")
        XCTAssertEqual(read("Jude 1").cards.first?.title, "Jude 1")
    }

    /// One passage checker: the sermon box's verse check is the board's, in Model, and checks the end verse too.
    func testOnePassageCheckForTheBoardAndTheSermonBox() throws {
        XCTAssertEqual(PassageCheck.problem(PassageRef(book: "Romans", chapter: 8, verse: 40), lastVerse: last), "Romans 8 has 39 verses.")
        XCTAssertEqual(PassageCheck.problem(PassageRef(book: "Romans", chapter: 8, verse: 28, endVerse: 40), lastVerse: last), "Romans 8 has 39 verses.")
        XCTAssertEqual(PassageCheck.problem(PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 34), lastVerse: last),
                       "Romans 9 has 33 verses.")
        XCTAssertNil(PassageCheck.problem(PassageRef(book: "Psalms", chapter: 23), lastVerse: last))
        let library = try BookPageFixture.library([4])
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: try XCTUnwrap(UserDefaults(suiteName: "BoardAddVersesTests-\(UUID().uuidString)")), keepsArchive: false)
        // Fails before: the sermon box let an end verse past the chapter's end through.
        guard case .failure(let problem) = model.checkedPassage("Example 1:2-9") else { return XCTFail("an end verse past the chapter") }
        XCTAssertEqual(problem.words, "Example 1 has 4 verses.")
        XCTAssertEqual(BoardAddVerses.read("Example 1:2-9", books: [(name: "Example", chapters: 1)], lastVerse: { _, _ in 4 }).problem,
                       problem.words, "the same words on the board")
    }

    // MARK: Card text

    func testCardTextIsTheLibrarysSkippingMissingVersesAndShowsWhereItWasCut() throws {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let text = library.pinText("Example", 1, 1, 4)
        XCTAssertTrue(text.hasPrefix("1 First phrase"), text)
        XCTAssertFalse(text.contains("Not present"), "a missing verse is skipped, never filled")
        XCTAssertFalse(text.contains(" 3 "), text)
        XCTAssertFalse(text.hasSuffix("…"), "all of it shows")
        let long = try BookPageFixture.library([10])
        let cut = long.pinText("Example", 1, 1, 10)
        XCTAssertEqual(StudyBoards.pinVerseLimit, 6, "a card's text stays short: a board row must stay under CloudKit's limit")
        XCTAssertTrue(cut.hasSuffix(" …"), cut)
        XCTAssertTrue(cut.contains("6 ") && !cut.contains("7 Tag"), cut)
    }

    // MARK: Where cards land

    private func rows(_ board: StudyBoard) throws -> Int {
        let uid = board.uid
        return try container.mainContext.fetch(FetchDescriptor<StudyBoard>(predicate: #Predicate { $0.uid == uid })).count
    }

    private func galatians() throws -> (StudyBoard, WritingLeaf, WritingLeaf) {
        let board = try actions.createStudyBoard(title: "", book: "Galatians")
        let one = try actions.addBoardZone(board, title: "Galatians 1", chapters: [1], x: 80, y: 80, width: 1000, height: 1400)
        let two = try actions.addBoardZone(board, title: "Galatians 2", chapters: [2], x: 1200, y: 80, width: 1000, height: 1400)
        return (board, one, two)
    }

    private func texts(_ n: Int) -> [String] { (0..<n).map { "\($0 + 1) words" } }

    /// The plan's rule, one row: a Return of three passages writes one board version row (fails before: three).
    func testOneReturnWritesOneRow() throws {
        let board = try actions.createStudyBoard(title: "Grace")
        let before = try rows(board)
        let passages = [card("Romans", 8, 28, 30), card("John", 3, 16), card("Psalms", 23, 1, 6, whole: true)]
        let batch = try actions.pinPassages(board, passages, texts: texts(3))
        XCTAssertEqual(try rows(board), before + 1)
        XCTAssertEqual(actions.boardCards(board).map(\.title), ["Romans 8:28–30", "John 3:16", "Psalms 23"])
        XCTAssertEqual(batch.cards.count, 3)
    }

    func testCardsLandAtTheLandingPointThenStepDown() throws {
        let board = try actions.createStudyBoard(title: "Grace")
        let landing = StudyBoards.Landing(boardUID: board.uid, point: CGPoint(x: 600, y: 500))
        let batch = try actions.pinPassages(board, [card("Romans", 8, 28), card("John", 3, 16), card("Psalms", 23, 1, 6, whole: true)],
                                            texts: texts(3), landing: landing)
        XCTAssertEqual(batch.cards.map { CGPoint(x: $0.x, y: $0.y) }, [CGPoint(x: 600, y: 500), CGPoint(x: 600, y: 640), CGPoint(x: 600, y: 780)])
        XCTAssertEqual(batch.places.first, .landing(center: CGPoint(x: 600, y: 500)))
        XCTAssertEqual(batch.lastAtLanding, CGPoint(x: 600, y: 780))
        // The next Return goes on below the last card put there.
        var next = landing; next.last = batch.lastAtLanding
        XCTAssertEqual(StudyBoards.landingSpot(next, cards: actions.boardCards(board), zones: []), CGPoint(x: 600, y: 920))
        let more = try actions.pinPassages(board, [card("John", 3, 17)], texts: texts(1), landing: next)
        XCTAssertEqual(more.cards.first.map { CGPoint(x: $0.x, y: $0.y) }, CGPoint(x: 600, y: 920))
    }

    /// His choice (2026-12-07): with a landing point, a pin goes there, not into its chapter's zone.
    func testTheLandingPointBeatsTheChaptersZone() throws {
        let (board, _, _) = try galatians()
        let landing = StudyBoards.Landing(boardUID: board.uid, point: CGPoint(x: 300, y: 2000))
        let pinned = try actions.pinPassage(board, book: "Galatians", chapter: 2, start: 20, end: 20, text: "20", landing: landing)
        XCTAssertEqual(pinned.place, .landing(center: CGPoint(x: 300, y: 2000)))
        XCTAssertEqual(actions.boardZones(board).count, 2, "no zone made")
        // A landing point of another board is never used.
        let other = StudyBoards.Landing(boardUID: "another-board", point: CGPoint(x: 300, y: 2000))
        let zoned = try actions.pinPassage(board, book: "Galatians", chapter: 2, start: 21, end: 21, text: "21", landing: other)
        guard case .zone = zoned.place else { return XCTFail("\(zoned.place)") }
    }

    func testALandingOnACardStepsDownAndNoCardLandsInAZoneBelow() throws {
        let board = try actions.createStudyBoard(title: "Grace")
        _ = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .note, title: "Here", body: "", x: 600, y: 500))
        let batch = try actions.pinPassages(board, [card("John", 3, 16)], texts: texts(1),
                                            landing: StudyBoards.Landing(boardUID: board.uid, point: CGPoint(x: 600, y: 520)))
        XCTAssertEqual(batch.cards.first.map { CGPoint(x: $0.x, y: $0.y) }, CGPoint(x: 600, y: 660))
        // A landing point 100 above a zone: the first card at his tap, the rest stepped past the zone.
        let (gal, _, _) = try galatians()
        let low = try actions.addBoardZone(gal, title: "Galatians 3", chapters: [3], x: 80, y: 1700, width: 1000, height: 400)
        let frame = try XCTUnwrap(actions.boardZones(gal).first { $0.place.id == low.uid }?.place.frame)
        let three = try actions.pinPassages(gal, [card("John", 3, 16), card("John", 3, 17), card("John", 3, 18)], texts: texts(3),
                                            landing: StudyBoards.Landing(boardUID: gal.uid, point: CGPoint(x: 580, y: 1600)))
        XCTAssertEqual(three.cards.first.map { CGPoint(x: $0.x, y: $0.y) }, CGPoint(x: 580, y: 1600))
        for c in three.cards { XCTAssertFalse(frame.contains(CGPoint(x: c.x, y: c.y)), "\(c.title) at \(c.x),\(c.y) in \(frame)") }
    }

    /// The middle of the view stands in for the count grid while the board is on screen; Claude's pin (no view)
    /// keeps the grid.
    func testABoardOfNoBookPinsToTheMiddleOfTheView() throws {
        let board = try actions.createStudyBoard(title: "Grace")
        let first = try actions.pinPassages(board, [card("John", 3, 16)], texts: texts(1), viewCentre: CGPoint(x: 900, y: 700))
        XCTAssertEqual(first.places, [.view(center: CGPoint(x: 900, y: 700))])
        let second = try actions.pinPassages(board, [card("John", 3, 17)], texts: texts(1), viewCentre: CGPoint(x: 900, y: 700))
        XCTAssertEqual(second.places, [.view(center: CGPoint(x: 900, y: 840))], "stepped off the card there")
        XCTAssertEqual(try actions.pinPassages(board, [card("John", 3, 18)], texts: texts(1)).places, [.grid(center: StudyBoards.gridCenter(liveCards: 2))])
    }

    /// Every place is held inside the sheet, as moveBoardZone holds a zone's cards.
    func testPlacesAreHeldInsideTheSheet() throws {
        let board = try actions.createStudyBoard(title: "Grace")
        let far = try actions.pinPassages(board, [card("John", 3, 16)], texts: texts(1),
                                          landing: StudyBoards.Landing(boardUID: board.uid, point: CGPoint(x: 5990, y: 23_990)))
        XCTAssertEqual(far.cards.first.map { CGPoint(x: $0.x, y: $0.y) }, CGPoint(x: 6000 - 120, y: 24_000 - 60))
        let view = try actions.pinPassages(board, [card("John", 3, 17)], texts: texts(1), viewCentre: CGPoint(x: -400, y: -50))
        XCTAssertEqual(view.cards.first.map { CGPoint(x: $0.x, y: $0.y) }, CGPoint(x: 120, y: 60))
    }

    /// The tests review (B3): a Return feeds its earlier cards into the zone's rule, so "Gal 2:20; 2:21" lands where
    /// two pins do.
    func testOneReturnLandsWhereTwoPinsWould() throws {
        let (board, _, two) = try galatians()
        let batch = try actions.pinPassages(board, [card("Galatians", 2, 20), card("Galatians", 2, 21)], texts: texts(2))
        XCTAssertEqual(batch.places, [.zone(id: two.uid, title: "Galatians 2", center: CGPoint(x: 2060, y: 160)),
                                      .zone(id: two.uid, title: "Galatians 2", center: CGPoint(x: 2060, y: 350))])
    }

    /// Two chapters with no zone: a zone each at the next free places, and with the cards one board row
    /// (the zone leaves inserted unsaved, then one write).
    func testAutoZonesForAReturnTakeTheNextPlacesInOneRow() throws {
        let (board, _, _) = try galatians()
        let before = try rows(board)
        let batch = try actions.pinPassages(board, [card("Galatians", 3, 1), card("Galatians", 4, 1)], texts: texts(2))
        XCTAssertEqual(batch.madeZones.map(\.title), ["Galatians 3", "Galatians 4"])
        XCTAssertEqual(actions.boardZones(board).first { $0.leaf?.title == "Galatians 3" }?.place.frame, CGRect(x: 2320, y: 80, width: 280, height: 150))
        XCTAssertEqual(actions.boardZones(board).first { $0.leaf?.title == "Galatians 4" }?.place.frame, CGRect(x: 2640, y: 80, width: 280, height: 150))
        XCTAssertEqual(try rows(board), before + 1)
        XCTAssertEqual(actions.boardCards(board).count, 2)
        // One chapter twice: one zone.
        let (again, _, _) = try galatians()
        _ = try actions.pinPassages(again, [card("Galatians", 3, 1), card("Galatians", 3, 2)], texts: texts(2))
        let threes = actions.boardZones(again).filter { $0.leaf?.title == "Galatians 3" }
        XCTAssertEqual(threes.count, 1)
        XCTAssertEqual(StudyBoards.cardsOn(try XCTUnwrap(threes.first).place.frame, cards: actions.boardCards(again)).count, 2)
    }

    /// The data-safety review (2): a card put at the view's middle in the same Return stays out of a zone made
    /// for the next passage, and the other way round.
    func testACardAtTheViewsMiddleAndANewZoneKeepApart() throws {
        let centre = CGPoint(x: 2460, y: 155)  // inside the first free auto zone's place
        let (board, _, _) = try galatians()
        let batch = try actions.pinPassages(board, [card("Romans", 8, 28), card("Galatians", 3, 1)], texts: texts(2), viewCentre: centre)
        let zone = try XCTUnwrap(actions.boardZones(board).first { $0.leaf?.title == "Galatians 3" }?.place.frame)
        XCTAssertEqual(StudyBoards.cardsOn(zone, cards: actions.boardCards(board)), [batch.cards[1].id], "only the Galatians card: \(zone)")
        let (other, _, _) = try galatians()
        let reverse = try actions.pinPassages(other, [card("Galatians", 3, 1), card("Romans", 8, 28)], texts: texts(2), viewCentre: centre)
        let made = try XCTUnwrap(actions.boardZones(other).first { $0.leaf?.title == "Galatians 3" }?.place.frame)
        XCTAssertEqual(StudyBoards.cardsOn(made, cards: actions.boardCards(other)), [reverse.cards[0].id], "\(made) \(reverse.cards[1])")
    }

    /// A range across chapters on a book's board: a zone each, apart; a chapter twice in one Return, one zone.
    func testARangeAcrossChaptersMakesTwoZonesApart() throws {
        let board = try actions.createStudyBoard(title: "", book: "Romans")
        _ = try actions.pinPassages(board, [card("Romans", 8, 38, 39), card("Romans", 9, 1, 2)], texts: texts(2))
        let zones = actions.boardZones(board).map(\.place.frame)
        XCTAssertEqual(zones.count, 2)
        XCTAssertFalse(zones[0].intersects(zones[1]), "\(zones)")
        let again = try actions.createStudyBoard(title: "Again", book: "Romans")
        _ = try actions.pinPassages(again, [card("Romans", 8, 28), card("Romans", 8, 31)], texts: texts(2))
        XCTAssertEqual(actions.boardZones(again).filter { $0.leaf?.title == "Romans 8" }.count, 1)
    }

    /// The cap is checked first: a Return over it writes nothing, no zone either.
    func testTheCapIsCheckedBeforeAnythingIsWritten() throws {
        let (board, _, _) = try galatians()
        let cards = (0..<(StudyBoards.maxCardsPerBoard - 1)).map {
            StudyBoardCard(kind: .note, title: "N\($0)", body: "", x: 3000, y: 3000 + Double($0), color: "gold")
        }
        try actions.updateStudyBoard(board, cards: cards)
        let before = (try rows(board), actions.boardZones(board).count, actions.boardLeaves(board).count)
        XCTAssertThrowsError(try actions.pinPassages(board, [card("Galatians", 3, 1), card("Galatians", 3, 2)], texts: texts(2))) {
            XCTAssertEqual($0.localizedDescription, "A study board holds at most 250 live cards (room for 1 more)")
        }
        XCTAssertEqual(try rows(board), before.0)
        XCTAssertEqual(actions.boardZones(board).count, before.1, "no zone made")
        XCTAssertEqual(actions.boardLeaves(board).count, before.2)
    }

    /// The data-safety review (3): two devices that each pinned near the cap merge past it; the board still moves a
    /// card (an edit that doesn't add to the count), and a new card is still refused. The same for arrows.
    func testABoardMergedPastTheCapsStillMovesACard() throws {
        let board = try actions.createStudyBoard(title: "Merged")
        let mine = (0..<130).map { StudyBoardCard(kind: .note, title: "A\($0)", body: "", x: 100, y: Double($0)) }
        let theirs = (0..<130).map { StudyBoardCard(kind: .note, title: "B\($0)", body: "", x: 400, y: Double($0)) }
        var arrows: [StudyBoardArrow] = []
        for i in 0..<130 { for j in 0..<4 { arrows.append(StudyBoardArrow(fromCardID: mine[i].id, toCardID: theirs[(i + j) % 130].id)) } }
        try actions.updateStudyBoard(board, cards: mine, arrows: Array(arrows.prefix(200)))
        // The other device's row, as it arrives: its own cards and arrows, merged with these by id.
        container.mainContext.insert(StudyBoard(uid: board.uid, versionUID: "other-device", title: board.title,
                                                cardsJSON: StudyBoards.encode(theirs), arrowsJSON: StudyBoards.encode(Array(arrows.suffix(220))),
                                                createdAt: board.createdAt, updatedAt: board.updatedAt.addingTimeInterval(60)))
        try container.mainContext.save()
        XCTAssertEqual(actions.boardCards(board).count, 260)
        XCTAssertEqual(actions.boardArrows(board).count, 420)
        // Fails before: "A study board holds at most 250 live cards".
        XCTAssertNoThrow(try actions.moveStudyBoardCard(board, cardID: mine[0].id, x: 700, y: 700))
        XCTAssertEqual(actions.boardCards(board).first { $0.id == mine[0].id }?.x, 700)
        XCTAssertThrowsError(try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .note, title: "More", body: "", x: 0, y: 0)))
        XCTAssertThrowsError(try actions.pinPassages(board, [card("John", 3, 16)], texts: texts(1)))
    }

    /// Add Note Card: the landing point, else the middle of the view, else the grid (no more rows of four).
    func testANoteCardGoesToTheLandingPointElseTheMiddleOfTheView() {
        let here = StudyBoardCard(kind: .note, title: "Here", body: "", x: 600, y: 500)
        let landing = StudyBoards.Landing(boardUID: "b", point: CGPoint(x: 600, y: 500))
        let at = StudyBoards.noteSpot(landing: landing, viewCentre: CGPoint(x: 10, y: 10), cards: [here], zones: [])
        XCTAssertEqual(at.center, CGPoint(x: 600, y: 640)); XCTAssertTrue(at.atLanding)
        let middle = StudyBoards.noteSpot(landing: nil, viewCentre: CGPoint(x: 900, y: 700), cards: [here], zones: [])
        XCTAssertEqual(middle.center, CGPoint(x: 900, y: 700)); XCTAssertFalse(middle.atLanding)
        XCTAssertEqual(StudyBoards.noteSpot(landing: nil, viewCentre: nil, cards: [here], zones: []).center, StudyBoards.gridCenter(liveCards: 1))
        XCTAssertEqual(StudyBoards.viewCentre(size: CGSize(width: 800, height: 600), pan: CGSize(width: -200, height: -100), zoom: 0.5),
                       CGPoint(x: 1200, y: 800))
    }

    // MARK: The Pin field's Return (Model)

    private func romansLibrary() throws -> Library {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(BookPageFixture.source(chapter: 8, verses: 39, book: "Romans"))))
        try library.add(try XCTUnwrap(ScriptureParser.parse(BookPageFixture.source(chapter: 3, verses: 29, book: "Galatians"))))
        return library
    }

    func testAReturnPinsWhatReadsAndKeepsTheRest() throws {
        let library = try romansLibrary()
        let board = try actions.createStudyBoard(title: "Grace")
        let before = try rows(board)
        let landing = StudyBoards.Landing(boardUID: board.uid, point: CGPoint(x: 600, y: 500))
        let out = actions.pinTyped("Rom 8:28-30; Rom 17:1; Rom 8:1", to: board, library: library, books: books, landing: landing)
        XCTAssertEqual(out.left, "Rom 17:1"); XCTAssertEqual(out.problem, "Romans has 16 chapters.")
        XCTAssertEqual(try rows(board), before + 1)
        let cards = actions.boardCards(board)
        XCTAssertEqual(cards.map(\.title), ["Romans 8:28–30", "Romans 8:1"])
        XCTAssertEqual(cards.map { CGPoint(x: $0.x, y: $0.y) }, [CGPoint(x: 600, y: 500), CGPoint(x: 600, y: 640)])
        XCTAssertTrue(cards[0].body.hasPrefix("28 Tag"), cards[0].body)
        XCTAssertEqual(out.batch?.lastAtLanding, CGPoint(x: 600, y: 640))
    }

    /// A passage refused leaves no zone: nothing is written for it, and a chapter not on the device is said.
    func testARefusedPassageLeavesNoZone() throws {
        let library = try romansLibrary()
        let (board, _, _) = try galatians()
        let before = (try rows(board), actions.boardZones(board).count)
        let out = actions.pinTyped("Gal 3:99; Gal 7:1", to: board, library: library, books: books)
        XCTAssertNil(out.batch); XCTAssertEqual(out.left, "Gal 3:99; Gal 7:1"); XCTAssertEqual(out.problem, "Galatians 3 has 29 verses.")
        let away = actions.pinTyped("Gal 4:1", to: board, library: library, books: books)
        XCTAssertNil(away.batch); XCTAssertEqual(away.problem, "Galatians 4 isn't on this device yet.")
        XCTAssertEqual(try rows(board), before.0); XCTAssertEqual(actions.boardZones(board).count, before.1)
        let three = actions.pinTyped("Gal 3:1", to: board, library: library, books: books)
        XCTAssertEqual(three.left, ""); XCTAssertNil(three.problem)
        XCTAssertEqual(actions.boardZones(board).count, before.1 + 1, "Galatians 3's zone, made with its card")
    }

    /// Branch review: the landing point ends only when a pan or a zoom takes its cross from inside the view to
    /// outside. A cascade that has pushed the cross below the view keeps it, and so does a scroll toward it.
    func testTheLandingPointEndsOnlyWhenItsCrossLeavesTheView() {
        let view = CGSize(width: 700, height: 600)
        // The cross below the view after a cascade, no pan yet: a scroll tick toward it keeps it, as does the scroll
        // that brings it in.
        let below = CGPoint(x: 160, y: 900)
        XCTAssertFalse(StudyBoards.landingLeavesView(below, size: view, from: (.zero, 1), to: (CGSize(width: 0, height: -20), 1)))
        XCTAssertFalse(StudyBoards.landingLeavesView(below, size: view, from: (CGSize(width: 0, height: -20), 1), to: (CGSize(width: 0, height: -400), 1)))
        // A scroll away from a cross already out of view keeps it too: it was never on screen to leave.
        XCTAssertFalse(StudyBoards.landingLeavesView(below, size: view, from: (.zero, 1), to: (CGSize(width: 0, height: 30), 1)))
        // In view, then panned out of it: it ends.
        let seen = CGPoint(x: 160, y: 300)
        XCTAssertTrue(StudyBoards.landingLeavesView(seen, size: view, from: (.zero, 1), to: (CGSize(width: 0, height: -400), 1)))
        // In view, then zoomed so it falls off the right: it ends; a zoom that keeps it in view keeps it.
        let right = CGPoint(x: 600, y: 300)
        XCTAssertTrue(StudyBoards.landingLeavesView(right, size: view, from: (.zero, 1), to: (.zero, 2)))
        XCTAssertFalse(StudyBoards.landingLeavesView(right, size: view, from: (.zero, 1), to: (.zero, 0.5)))
        // 100% sets the pan and the zoom in one change, compared as one view before and after (re-check of 0a63f5ea):
        // in view zoomed in, still in view at 100% keeps it; in view zoomed in, off the right at 100% ends it.
        XCTAssertFalse(StudyBoards.landingLeavesView(CGPoint(x: 600, y: 300), size: view, from: (CGSize(width: -400, height: 0), 1.5), to: (.zero, 1)))
        XCTAssertTrue(StudyBoards.landingLeavesView(CGPoint(x: 900, y: 300), size: view, from: (CGSize(width: -800, height: 0), 1.5), to: (.zero, 1)))
        // A small pan that keeps it in view keeps it.
        XCTAssertFalse(StudyBoards.landingLeavesView(seen, size: view, from: (.zero, 1), to: (CGSize(width: -30, height: -30), 1)))
    }
}

/// No Claude op for the landing point (the pitch's no-gos): Claude's `place: "chapter"` keeps its place whatever
/// the board on screen has set.
@MainActor
final class BoardAddVersesOpsTests: XCTestCase {
    func testClaudesChapterPinIgnoresTheLandingPoint() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext,
                             defaults: try XCTUnwrap(UserDefaults(suiteName: "BoardAddVersesOpsTests-\(UUID().uuidString)")), keepsArchive: false)
        func run(_ ops: [[String: Any]], id: String) -> ClaudeOps.Report {
            ClaudeOps.run(["id": id, "model": "claude-opus-5-5", "request": "pin Galatians 2:20 to my board", "ops": ops], name: id, model: model)
        }
        let made = run([["op": "createStudyBoard", "book": "Galatians", "as": "g"],
                        ["op": "studyBoardZone", "board": "g", "title": "Galatians 2", "chapters": [2], "x": 1200, "y": 80, "width": 1000, "height": 1400]],
                       id: "board")
        XCTAssertTrue(made.ran, made.outcomes.map(\.detail).joined(separator: "; "))
        let board = try XCTUnwrap(model.actions.studyBoards().first)
        model.boardOnScreen = board.uid
        model.boardLanding = StudyBoards.Landing(boardUID: board.uid, point: CGPoint(x: 300, y: 3000))
        model.boardViewCentre = (board.uid, CGPoint(x: 4000, y: 4000))
        let pin = run([["op": "addStudyBoardCard", "board": "Galatians", "book": "Galatians", "chapter": 2, "start": 20, "body": "20", "place": "chapter"]],
                      id: "pin")
        XCTAssertTrue(pin.ran, pin.outcomes.map(\.detail).joined(separator: "; "))
        let card = try XCTUnwrap(model.actions.boardCards(board).first)
        XCTAssertEqual(CGPoint(x: card.x, y: card.y), CGPoint(x: 2060, y: 160), "in the chapter's zone, as before")
        XCTAssertEqual(model.boardLanding?.last, nil, "Claude's pin doesn't move the landing point on")
    }
}
