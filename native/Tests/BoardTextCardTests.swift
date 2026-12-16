import Foundation
import SwiftData
import XCTest

/// Lane board-text-boxes: a text card's words are never lost: merged apart from its place, kept against the copy he
/// opened, and never written empty (docs/lanes/board-text-boxes.md, Data safety).
@MainActor
final class BoardTextCardTests: XCTestCase {
    private func makeActions() throws -> StudyActions {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        self.container = container
        return StudyActions(context: container.mainContext)
    }

    private var container: ModelContainer?

    /// How many version rows the board has: each is the whole board.
    private func rows(_ board: StudyBoard) throws -> Int {
        let uid = board.uid
        return try XCTUnwrap(container).mainContext.fetchCount(FetchDescriptor<StudyBoard>(predicate: #Predicate { $0.uid == uid }))
    }

    private func at(_ s: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + s) }

    private func card(_ body: String, x: Double = 0, moved: TimeInterval, typed: TimeInterval? = nil, removed: TimeInterval? = nil) -> StudyBoardCard {
        StudyBoardCard(id: "c", kind: .text, title: "", body: body, x: x, y: 0, wordsAt: typed.map(at), updatedAt: at(moved), deletedAt: removed.map(at))
    }

    private func permutations<T>(_ list: [T]) -> [[T]] {
        list.count < 2 ? [list] : list.indices.flatMap { i -> [[T]] in
            var rest = list; let one = rest.remove(at: i)
            return permutations(rest).map { [one] + $0 }
        }
    }

    // MARK: Merging

    /// The Mac types after the iPad last saw the card, then an iPad on an older build moves it: its row is the newest and
    /// carries the old words. The place is the iPad's, the words stay the Mac's, whatever order the rows arrive in.
    func testAMoveFromAnOlderBuildNeverTakesBackNewerWords() throws {
        let rows = [card("W1", moved: 0), card("W2", moved: 0.001, typed: 10), card("W1", x: 300, moved: 20),
                    card("W2", x: 300, moved: 20.5), card("W3", moved: 20.6, typed: 30), card("W2", x: 340, moved: 40)]
        for order in permutations(rows) {
            let one = try XCTUnwrap(order.dropFirst().reduce([order[0]]) { StudyBoards.mergeCards(local: $0, incoming: [$1]) }.first)
            XCTAssertEqual(one.body, "W3")
            XCTAssertEqual(one.x, 340)
        }
    }

    func testEqualStampsMergeTheSameBothWays() {
        let a = card("Alpha", moved: 5, typed: 5), b = card("Beta", moved: 5, typed: 5)
        XCTAssertEqual(StudyBoards.mergeCards(local: [a], incoming: [b]).first?.body, "Beta")
        XCTAssertEqual(StudyBoards.mergeCards(local: [b], incoming: [a]).first?.body, "Beta")
    }

    func testARemovalStandsAndKeepsTheNewestWords() {
        let typed = card("Typed", moved: 1.001, typed: 9), gone = card("Old", moved: 8, removed: 8)
        for pair in [[typed, gone], [gone, typed]] {
            let one = StudyBoards.mergeCards(local: [pair[0]], incoming: [pair[1]]).first
            XCTAssertNotNil(one?.deletedAt)
            XCTAssertEqual(one?.body, "Typed")
        }
    }

    func testAHeightSurvivesAnOlderBuildsRowAndAPlainCardIsStoredAsBefore() throws {
        var tall = card("W", moved: 1); tall.height = 320
        XCTAssertEqual(StudyBoards.mergeCards(local: [tall], incoming: [card("W", x: 9, moved: 2)]).first?.height, 320)
        let plain = StudyBoards.encode([card("W", moved: 1)])
        XCTAssertFalse(plain.contains("height") || plain.contains("wordsAt"))
        var odd = card("W", moved: 1); odd.height = .infinity
        XCTAssertNotEqual(StudyBoards.encode([odd]), "[]", "one bad number never empties the board")
        XCTAssertEqual(StudyBoards.decodeCards(StudyBoards.encode([tall])).first?.height, 320)
    }

    /// The iPad, offline, and the Mac each change one card before either has the other's: the newer words stay in the card
    /// and the older ones are in a card beside it, the same one on every device, and once he removes it, it's gone.
    func testWordsTypedOnTwoDevicesBeforeTheyMeetAreBothOnTheBoard() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 100, y: 0))
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "One, see 4:1", from: ("", "One"))
        let mac = try XCTUnwrap(actions.boardCards(board).first)
        // The iPad's row, from the card as it was before: typed earlier, arrived later.
        var pad = made; pad.body = "One, and the sermon's point"; pad.wordsAt = mac.wordsAt?.addingTimeInterval(-60); pad.updatedAt = made.updatedAt.addingTimeInterval(0.001)
        try XCTUnwrap(container).mainContext.insert(StudyBoard(uid: board.uid, title: board.title, cardsJSON: StudyBoards.encode([pad]),
                                                               createdAt: board.createdAt, updatedAt: .now.addingTimeInterval(-60)))
        let both = actions.boardCards(board)
        XCTAssertEqual(both.map(\.body), ["One, see 4:1", "One, and the sermon's point"])
        XCTAssertNotEqual(both.first?.x, both.last?.x)
        XCTAssertEqual(actions.boardCards(board).map(\.id), both.map(\.id), "the same card each time the rows are read")
        // More typed in the card: still one card beside it, not a new one each time.
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "One, see 4:1 and 5:2", from: ("", "One, see 4:1"))
        XCTAssertEqual(actions.boardCards(board).map(\.body), ["One, see 4:1 and 5:2", "One, and the sermon's point"])
        try actions.removeStudyBoardCard(board, cardID: try XCTUnwrap(both.last?.id))
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "One more", from: ("", "One, see 4:1 and 5:2"))
        XCTAssertEqual(actions.boardCards(board).map(\.body), ["One more"])
    }

    /// Words typed one after another are one card, however the rows arrive and whichever are still missing.
    func testWordsTypedOverOthersAreNeverApart() {
        var one = card("W1", moved: 0.001, typed: 1), two = card("W2", moved: 0.002, typed: 2), three = card("W3", moved: 0.003, typed: 3)
        one.wordsPast = nil; two.wordsPast = [at(1)]; three.wordsPast = [at(1), at(2)]
        for rows in permutations([one, two, three]) + [[one, three], [three, one]] {
            let merged = rows.dropFirst().reduce([rows[0]]) { StudyBoards.mergeCards(local: $0, incoming: [$1]) }
            XCTAssertEqual(StudyBoards.keepingBoth(merged, typed: rows).map(\.body), ["W3"])
        }
        var pad = card("The iPad's", moved: 0.002, typed: 2.5); pad.wordsPast = [at(1)]
        for rows in permutations([one, two, three, pad]) {
            let merged = rows.dropFirst().reduce([rows[0]]) { StudyBoards.mergeCards(local: $0, incoming: [$1]) }
            XCTAssertEqual(StudyBoards.keepingBoth(merged, typed: rows).map(\.body), ["W3", "The iPad's"])
        }
    }

    /// Words a removed card's remover never saw stay on the board, and never land on a card already beside it.
    func testWordsApartFromARemovedCardStayAndNeverHideUnderAnother() {
        var mac = card("The Mac's", moved: 5, typed: 2), pad = card("The iPad's", moved: 0.001, typed: 1)
        mac.deletedAt = at(5)
        var out = StudyBoards.keepingBoth(StudyBoards.mergeCards(local: [pad], incoming: [mac]), typed: [pad, mac])
        XCTAssertEqual(out.filter { $0.deletedAt == nil }.map(\.body), ["The iPad's"])
        pad.deletedAt = at(4)
        out = StudyBoards.keepingBoth(StudyBoards.mergeCards(local: [pad], incoming: [mac]), typed: [pad, mac])
        XCTAssertTrue(out.allSatisfy { $0.deletedAt != nil })

        mac.deletedAt = nil; pad.deletedAt = nil
        let beside = StudyBoardCard(id: "d", kind: .text, title: "", body: "There already", x: StudyBoards.textWidth(240) + 24, y: 0)
        out = StudyBoards.keepingBoth(StudyBoards.mergeCards(local: [pad], incoming: [mac]) + [beside], typed: [pad, mac])
        XCTAssertEqual(Set(out.map(\.x)).count, 3)
    }

    /// Typed on in an editor left open while the other device kept typing: the words it began from are always known as old.
    func testTheWordsTypingBeganFromAreNeverForgotten() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        var made = StudyBoardCard(kind: .text, title: "", body: "The Mac's", x: 0, y: 0)
        made.wordsAt = at(100); made.wordsPast = (10..<18).map { at(Double($0)) }
        made = try actions.addStudyBoardCard(board, card: made)
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "Mine", from: ("", "My first"), baseAt: at(1))
        let past = try XCTUnwrap(actions.boardCards(board).first { $0.id == made.id }?.wordsPast)
        XCTAssertTrue(past.contains(at(1)) && past.contains(at(100)))
        XCTAssertEqual(past.count, 8)
    }

    /// A board typed in for weeks: 300 rows of 250 cards, read in one go.
    func testABoardOfManyRowsMergesInTime() {
        let rows = (0..<300).map { r in
            StudyBoard(uid: "b", title: "B", cardsJSON: StudyBoards.encode((0..<250).map { n -> StudyBoardCard in
                var c = StudyBoardCard(id: "c\(n)", kind: .text, title: "", body: "Words \(n) at \(n == r % 250 ? r : 0)", x: Double(n), y: 0)
                c.wordsAt = at(Double(n == r % 250 ? r + 1 : 0)); c.wordsPast = n == r % 250 ? [at(0)] : nil; c.updatedAt = at(Double(r))
                return c
            }), updatedAt: at(Double(r)))
        }
        let start = ContinuousClock.now
        let merged = StudyBoards.mergedRow(for: rows)
        let took = ContinuousClock.now - start
        print("board-merge: 300 rows of 250 cards in \(took)")
        XCTAssertGreaterThanOrEqual(merged?.cards.count ?? 0, 250)
        XCTAssertLessThan(took, .seconds(6))  // 0.4 s alone, a debug build
    }

    /// Never less than it's drawn: a card judged out of view is one no part of which could show.
    func testACardsMostHeightCoversItsWords() {
        var c = card(Array(repeating: "", count: 40).joined(separator: "\n"), moved: 1)
        XCTAssertGreaterThan(StudyBoards.mostTall(c), StudyBoards.aboutTall(c))
        c.body = String(repeating: "grace ", count: 400); c.width = StudyBoards.cardWidths.lowerBound
        XCTAssertGreaterThan(StudyBoards.mostTall(c), StudyBoards.aboutTall(c))
        c.body = "One"; c.height = 900
        XCTAssertGreaterThanOrEqual(StudyBoards.mostTall(c), 900)
    }

    // MARK: Saving

    func testWordsTypedAreLaterThanTheOnesBeforeThemOnASlowClock() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        var first = StudyBoardCard(kind: .text, title: "", body: "One", x: 10, y: 20)
        first.wordsAt = Date.now.addingTimeInterval(300)  // the other device's clock is five minutes ahead
        first = try actions.addStudyBoardCard(board, card: first)
        XCTAssertEqual(try actions.writeStudyBoardCard(board, cardID: first.id, title: "", body: "Two", from: ("", "One")), .saved)
        let now = try XCTUnwrap(actions.boardCards(board).first)
        XCTAssertEqual(now.body, "Two")
        XCTAssertGreaterThan(try XCTUnwrap(now.wordsAt), try XCTUnwrap(first.wordsAt))
        XCTAssertEqual(now.updatedAt.timeIntervalSince(first.updatedAt), 0.001, accuracy: 0.0005, "typing never outruns a move")
        XCTAssertEqual([now.x, now.y], [10, 20])
    }

    func testUnchangedWordsWriteNothingAndEmptyOnesAreRefused() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0))
        let before = try rows(board)
        XCTAssertEqual(try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "One", from: ("", "One")), .same)
        XCTAssertThrowsError(try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: " \n ", from: ("", "One")))
        XCTAssertEqual(try rows(board), before)
    }

    func testWordsChangedElsewhereMeanwhileAreKeptInACardBeside() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0))
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "The iPad's", from: ("", "One"))
        guard case .beside(let other) = try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "The Mac's", from: ("", "One"))
        else { return XCTFail("both are kept") }
        let cards = actions.boardCards(board)
        XCTAssertEqual(cards.first { $0.id == made.id }?.body, "The Mac's")
        XCTAssertEqual(cards.first { $0.id == other }?.body, "The iPad's")
    }

    // MARK: Typing

    private func typing(_ actions: StudyActions, file: URL? = nil) -> BoardCardTyping {
        BoardCardTyping(recovery: file) { actions }
    }

    private func recoveryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "board-card-\(UUID().uuidString).json")
    }

    func testANewCardLeftEmptyIsNeverMadeAndWordsMakeOne() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let before = try rows(board)
        let t = typing(actions)
        t.begin(StudyBoardCard(kind: .text, title: "", x: 5, y: 6), on: board.uid, isNew: true)
        XCTAssertNil(t.end().problem)
        XCTAssertEqual(try rows(board), before)
        t.begin(StudyBoardCard(kind: .text, title: "", x: 5, y: 6), on: board.uid, isNew: true)
        t.text = "In Christ"
        XCTAssertEqual(t.end().words, .saved)
        XCTAssertNil(t.draft)
        XCTAssertEqual(actions.boardCards(board).map(\.body), ["In Christ"])
        XCTAssertNotNil(actions.boardCards(board).first?.wordsAt)
    }

    /// Select all, delete, wait, quit, Restore: the words return.
    func testAnEmptiedCardIsRemovedWithItsWordsKept() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "Keep me", x: 0, y: 0))
        let t = typing(actions)
        t.begin(made, on: board.uid, isNew: false)
        t.text = ""
        BoardCardTyping.flushAllLive()
        XCTAssertEqual(actions.boardCards(board).first?.body, "Keep me", "never written empty, never removed while he's in it")
        XCTAssertNil(t.end().problem)
        XCTAssertTrue(actions.boardCards(board).isEmpty)
        try actions.restoreStudyBoardCard(board, cardID: made.id)
        XCTAssertEqual(actions.boardCards(board).first?.body, "Keep me")
    }

    func testWordsTypedInACardRemovedElsewhereAreKeptOnIt() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0))
        let t = typing(actions)
        t.begin(made, on: board.uid, isNew: false)
        t.text = "One and more"
        try actions.removeStudyBoardCard(board, cardID: made.id)
        XCTAssertEqual(t.end().words, .onRemoved)
        XCTAssertTrue(actions.boardCards(board).isEmpty)
        XCTAssertEqual(actions.boardCards(board, includeDeleted: true).first?.body, "One and more")
    }

    /// What an earlier save found (at background, or after a minute) is still told when typing ends.
    func testWhatASaveFoundWhileTypingIsToldAtTheEnd() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0))
        let t = typing(actions)
        t.begin(made, on: board.uid, isNew: false)
        t.text = "One and more"
        try actions.removeStudyBoardCard(board, cardID: made.id)
        BoardCardTyping.flushAllLive()
        XCTAssertEqual(t.end().words, .onRemoved)

        try actions.restoreStudyBoardCard(board, cardID: made.id)
        var clock = Date.now; t.now = { clock }
        t.begin(try XCTUnwrap(actions.boardCards(board).first), on: board.uid, isNew: false)
        t.text = "Mine"
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "The iPad's", from: ("", "One and more"))
        clock += 61; t.paused()
        t.text = "Mine, and on"
        guard case .beside = t.end().words else { return XCTFail("the card beside it is told") }
        XCTAssertEqual(Set(actions.boardCards(board).map(\.body)), ["Mine, and on", "The iPad's"])
        t.begin(try XCTUnwrap(actions.boardCards(board).first { $0.id == made.id }), on: board.uid, isNew: false)
        XCTAssertEqual(t.end().words, .same, "told once")
    }

    /// Changed on the other device and then removed there: the card he removed stays removed, with his words on it.
    func testACardChangedThenRemovedElsewhereNeverComesBackByItself() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0))
        let t = typing(actions)
        t.begin(made, on: board.uid, isNew: false)
        t.text = "Mine"
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "Two", from: ("", "One"))
        try actions.removeStudyBoardCard(board, cardID: made.id)
        XCTAssertEqual(t.end().words, .onRemoved)
        XCTAssertTrue(actions.boardCards(board).isEmpty)
        XCTAssertEqual(Set(actions.boardCards(board, includeDeleted: true).map(\.body)), ["Mine", "Two"])
        try actions.restoreStudyBoardCard(board, cardID: made.id)
        XCTAssertEqual(actions.boardCards(board).map(\.body), ["Mine"])
    }

    /// This device's clock is five minutes behind the one that last moved the card: what he does here still counts.
    func testRemovingAndMovingOnASlowClockStand() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0, updatedAt: .now.addingTimeInterval(300)))
        try actions.moveStudyBoardCard(board, cardID: made.id, x: 70, y: 0)
        XCTAssertEqual(actions.boardCards(board).first?.x, 70)
        try actions.removeStudyBoardCard(board, cardID: made.id)
        XCTAssertTrue(actions.boardCards(board).isEmpty)
        try actions.restoreStudyBoardCard(board, cardID: made.id)
        XCTAssertEqual(actions.boardCards(board).count, 1)
    }

    func testEmptyingACardNeverRemovesWordsHeHasNotSeen() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "", body: "One", x: 0, y: 0))
        let t = typing(actions)
        t.begin(made, on: board.uid, isNew: false)
        t.text = ""
        try actions.writeStudyBoardCard(board, cardID: made.id, title: "", body: "One\nand the iPad's", from: ("", "One"))
        XCTAssertEqual(t.end(), BoardCardTyping.Kept(words: .left, empty: true))
        XCTAssertEqual(actions.boardCards(board).map(\.body), ["One\nand the iPad's"])
    }

    /// A pause writes the recovery file, not a board row (each is the whole board); a minute on, a row too.
    func testAPauseGoesToTheRecoveryFileAndARowAtMostOnceAMinute() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let file = recoveryFile(); defer { try? FileManager.default.removeItem(at: file) }
        var clock = Date.now
        var t: BoardCardTyping? = typing(actions, file: file); t?.now = { clock }
        t?.begin(StudyBoardCard(kind: .text, title: "", x: 0, y: 0), on: board.uid, isNew: true)
        let before = try rows(board)
        for i in 1...20 { t?.text += "word \(i) "; clock += 2; t?.paused() }
        XCTAssertEqual(try rows(board), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        clock += 30; t?.text += "end"; t?.paused()
        XCTAssertEqual(try rows(board), before + 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        // The app dies after a few more words: the next run finds them, and they reach the board.
        clock += 2; t?.text += " and more"; t?.paused()
        XCTAssertEqual(try rows(board), before + 1)
        let typed = try XCTUnwrap(t?.text)
        XCTAssertEqual(StudyDrafts.read(BoardCardTyping.Draft.self, file)?.text, typed, "the pause alone kept them")
        t?.park()  // what's left of it here: an object let go may live a moment longer, a stopped app never does
        t = nil
        let next = typing(actions, file: file)
        XCTAssertFalse(next.recover(on: "another board"))
        XCTAssertTrue(next.recover(on: board.uid))
        XCTAssertEqual(next.text, typed)
        XCTAssertEqual(next.end().words, .saved)
        XCTAssertEqual(actions.boardCards(board).map(\.body), [typed])
    }

    func testARefusedSaveKeepsTheWordsAndTheDraft() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Full")
        let file = recoveryFile(); defer { try? FileManager.default.removeItem(at: file) }
        _ = try actions.addStudyBoardCards(board, cards: (0..<StudyBoards.maxCardsPerBoard).map {
            StudyBoardCard(kind: .text, title: "", body: "\($0)", x: Double($0), y: 0)
        })
        let t = typing(actions, file: file)
        t.begin(StudyBoardCard(kind: .text, title: "", x: 0, y: 0), on: board.uid, isNew: true)
        t.text = "One too many"
        XCTAssertNotNil(t.end().problem)
        XCTAssertEqual(t.text, "One too many")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testATitledCardIsTypedAsOneTextAndKeepsItsTitle() throws {
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "Ephesians")
        let made = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .text, title: "Walk", body: "4:1", x: 0, y: 0))
        let t = typing(actions)
        t.begin(made, on: board.uid, isNew: false)
        XCTAssertEqual(t.text, "Walk\n4:1")
        t.text = "Walk worthy\n4:1\n5:2"
        XCTAssertEqual(t.end().words, .saved)
        let now = try XCTUnwrap(actions.boardCards(board).first)
        XCTAssertEqual([now.title, now.body], ["Walk worthy", "4:1\n5:2"])
    }

    // MARK: Markdown

    /// The side he doesn't hold stays where it is, the words' width stays in range, and only the bottom or a real up or
    /// down of the corner sets a height.
    func testASideSizesTheCardAndTheOtherSideStays() {
        var c = card("W", x: 300, moved: 1); c.width = 240
        let right = StudyBoards.sized(c, side: .right, by: CGSize(width: 100, height: 40), tall: 90)
        XCTAssertEqual(right.width, 340); XCTAssertEqual(right.x - right.width / 2, 180); XCTAssertEqual(right.height, 0)
        let left = StudyBoards.sized(c, side: .left, by: CGSize(width: -100, height: 0), tall: 90)
        XCTAssertEqual(left.width, 340); XCTAssertEqual(left.x + left.width / 2, 420)
        XCTAssertEqual(StudyBoards.sized(c, side: .left, by: CGSize(width: 900, height: 0), tall: 90).width, StudyBoards.cardWidths.lowerBound)
        let foot = StudyBoards.sized(c, side: .bottom, by: CGSize(width: 50, height: 60), tall: 90)
        XCTAssertEqual(foot.width, 240); XCTAssertEqual(foot.x, 300); XCTAssertEqual(foot.height, 150)
        XCTAssertEqual(StudyBoards.sized(c, side: .corner, by: CGSize(width: 20, height: 5), tall: 90).height, 0)
        XCTAssertEqual(StudyBoards.sized(c, side: .corner, by: CGSize(width: 20, height: 30), tall: 90).height, 120)
        XCTAssertEqual(StudyBoards.cardRect(c).minY, c.y - 60, "a text card hangs from its top")
    }

    /// A tab that's gone left words behind: the board takes them up from its file, never from one in use.
    func testWordsLeftByATabThatIsGoneComeBackOnTheirBoard() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cards-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let actions = try makeActions()
        let board = try actions.createStudyBoard(title: "B", summary: "")
        let gone = StudyDrafts.boardCard(folder, slot: 1, host: "x", board: board.uid), own = StudyDrafts.boardCard(folder, slot: 0, host: "y", board: board.uid)
        let one = BoardCardTyping(recovery: gone) { actions }
        one.begin(StudyBoardCard(kind: .text, title: "", body: "", x: 300, y: 300), on: board.uid, isNew: true)
        one.text = "Half a thought"; one.paused()
        let two = BoardCardTyping(recovery: own) { actions }
        let files = StudyDrafts.boardCards(folder, board: board.uid)
        XCTAssertEqual(files.count, 1)
        XCTAssertFalse(two.recover(on: board.uid, others: files), "still typed in over there")
        one.park()
        XCTAssertNil(one.cardID)
        XCTAssertFalse(two.recover(on: "another", others: files))
        XCTAssertTrue(two.recover(on: board.uid, others: files))
        XCTAssertEqual(two.text, "Half a thought")
        XCTAssertEqual(two.end().words, .saved)
        XCTAssertEqual(actions.boardCards(board).map(\.body), ["Half a thought"])
        XCTAssertTrue(StudyDrafts.boardCards(folder, board: board.uid).isEmpty)
    }

    func testACardsMarkdownReadsAsLines() {
        let lines = BoardCardText.lines("# In Christ\n- chosen **before**\n  - holy\n1. sealed\n- [x] 1:3\n- [ ] 1:15\n\n> walk\n---\n#notaheading\n2 Corinthians\n\n")
        XCTAssertEqual(lines.map(\.kind), [.heading(1), .bullet, .bullet, .number("1."), .box(done: true), .box(done: false), .gap, .quote, .rule, .plain, .plain])
        XCTAssertEqual(lines.map(\.depth), [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(lines[1].text, "chosen **before**")
        XCTAssertEqual(lines[5].text, "1:15")
    }
}
