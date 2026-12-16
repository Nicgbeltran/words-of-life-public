import CoreGraphics
import Foundation

// Lane board-zones-pin: Pin from the selection bar (its More row, and its own button while a board of the
// book shows) and from the board's own Pin, one action behind both (`pinNow`). The card goes into its
// chapter's zone; with no zone, the pin makes it (the author, 2026-12-06, picking "auto zone"). Only while a
// zone is still arriving, or the sheet is full, does it go to Book notes, the line offering Make Zone.
// Lane board-add-verses: the board's Pin field (typed verses, `pinTyped`) and the landing point (his last tap on open
// board) on top: with the board on screen, both pins place by the one rule in `StudyActions.pinPassages`.

extension AppModel {
    /// The boards the selected verses can be pinned to, the first the one to name: the board on screen when
    /// it is of this book or of no book, then this book's other boards, the most recently changed first. Never
    /// a board of another book; nothing for words that aren't Scripture (a book's, a commentary's).
    func pinBoards(for anchor: Anchor?) -> [StudyBoard] {
        guard let anchor, anchor.isScripture else { return [] }
        let all = actions.studyBoards()
        var list: [StudyBoard] = []
        if let uid = boardOnScreen, let on = all.first(where: { $0.uid == uid }) {
            let book = actions.boardBook(on)
            if book.isEmpty || book == anchor.book { list.append(on) }
        }
        list += all.filter { $0.uid != boardOnScreen && actions.boardBook($0) == anchor.book }
        return list
    }

    /// The board of this book showing in a tile, for the bar's own Pin button (as Add reference only shows
    /// while a sermon is open).
    func pinBoardShowing(for anchor: Anchor?) -> StudyBoard? {
        guard let anchor, anchor.isScripture, let uid = boardOnScreen, let board = actions.studyBoard(uid),
              actions.boardBook(board) == anchor.book else { return nil }
        return board
    }

    /// What a pin takes: the selection's own verses when they are Scripture (another Bible's map to NASB95's
    /// whole verses, `selectedAnchor`). Nothing selected: nothing (lane board-add-verses retired the board Pin's
    /// fallback to the chapter's first verse; the Pin field takes typed verses instead).
    func pinSelection() -> (book: String, chapter: Int, start: Int, end: Int)? {
        guard let anchor = selectedAnchor(), anchor.isScripture, anchor.start >= 1 else { return nil }
        return (anchor.book, anchor.chapter, anchor.start, max(anchor.start, anchor.end))
    }

    /// The selection as the Pin field's placeholder names it ("Romans 8:28"), nil with nothing selected.
    var pinSelectionLabel: String? {
        guard let p = pinSelection() else { return nil }
        return p.end == p.start ? "\(p.book) \(p.chapter):\(p.start)" : "\(p.book) \(p.chapter):\(p.start)–\(p.end)"
    }

    /// Where the board on screen places a card (lane board-add-verses): its landing point and the middle of its view,
    /// only for that board while it is on screen. A board not on screen (Pin from More to another board) places as
    /// before. Claude's ops never read these: they keep `place: "chapter"`.
    func placing(for board: StudyBoard) -> (landing: StudyBoards.Landing?, viewCentre: CGPoint?) {
        guard boardOnScreen == board.uid else { return (nil, nil) }
        let landing = boardLanding?.boardUID == board.uid ? boardLanding : nil
        let centre = boardViewCentre?.board == board.uid ? boardViewCentre?.centre : nil
        return (landing, centre)
    }

    /// A tap on open board that meant nothing else sets the landing point there, held on the sheet.
    func boardLandingTapped(_ board: StudyBoard, at point: CGPoint) {
        boardLanding = StudyBoards.Landing(boardUID: board.uid, point: StudyBoards.clamped(point))
    }

    func clearBoardLanding() { boardLanding = nil }

    /// A card was put at the landing point: the next goes 140 below it.
    func landed(on board: StudyBoard, last: CGPoint?) {
        guard let last, boardLanding?.boardUID == board.uid else { return }
        boardLanding?.last = last
        FeatureUse.count(.boardPlacedAtTap)
    }

    /// The Pin field's Return: what reads is pinned in one board row, where the landing point or the chapter's zone
    /// (or the middle of the view) puts each card, and the line says where they went. Returns what stays in the field
    /// and its problem.
    func pinTyped(_ text: String, to board: StudyBoard) -> (left: String, problem: String?) {
        let place = placing(for: board)
        let out = actions.pinTyped(text, to: board, library: library, books: books.map { (name: $0.name, chapters: $0.chapters) },
                                   landing: place.landing, viewCentre: place.viewCentre)
        guard let batch = out.batch else { return (out.left, out.problem) }
        FeatureUse.count(.boardPinTyped)
        landed(on: board, last: batch.lastAtLanding)
        changed()
        showMessage(Self.pinnedLine(batch, board: board, book: actions.boardBook(board)))
        return (out.left, out.problem)
    }

    /// "Romans 8:28 and John 3:16 pinned where you tapped; Galatians 3:1 pinned in Galatians 3", in the order pinned.
    static func pinnedLine(_ batch: StudyActions.PinnedBatch, board: StudyBoard, book: String) -> String {
        var groups: [(where: String, titles: [String])] = []
        for (card, place) in zip(batch.cards, batch.places) {
            let at: String
            switch place {
            case .landing: at = "where you tapped"
            case .zone(_, let title, _): at = batch.madeZones.contains(where: { $0.title == title }) ? "in a new zone, \(title)" : "in \(title)"
            case .view: at = "in the middle of the view"
            case .grid: at = "to \(board.title.isEmpty ? "the board" : board.title)"
            case .bookNotes(let chapter, _): at = "to Book notes (\(book) \(chapter) has no zone yet)"
            }
            if let i = groups.firstIndex(where: { $0.where == at }) { groups[i].titles.append(card.title) } else { groups.append((at, [card.title])) }
        }
        return groups.map { group in
            let names = group.titles.count <= 3 ? ListFormatter.localizedString(byJoining: group.titles) : "\(group.titles.count) cards"
            return "\(names) pinned \(group.where)"
        }.joined(separator: "; ")
    }

    /// Pins the selected passage to a board and says where it went, with Open Board, or Make Zone when its chapter
    /// had no zone. With the board on screen, the landing point and the middle of the view place it as the Pin field's
    /// cards. False: nothing was pinned (the reason said, or nothing selected).
    @discardableResult
    func pinNow(to board: StudyBoard, fromBar: Bool) -> Bool {
        guard let p = pinSelection() else { return false }
        let text = library.pinText(p.book, p.chapter, p.start, p.end)
        let place = placing(for: board)
        let pinned: StudyActions.Pinned
        do {
            pinned = try actions.pinPassage(board, book: p.book, chapter: p.chapter, start: p.start, end: p.end, text: text,
                                            landing: place.landing, viewCentre: place.viewCentre)
        } catch {
            showMessage(error.localizedDescription)
            return false
        }
        if fromBar { FeatureUse.count(.boardPinFromBar) }
        if case .landing(let c) = pinned.place { landed(on: board, last: c) }
        changed()
        let uid = board.uid, cardID = pinned.card.id
        let open = MessageAction(title: "Open Board") { [weak self] in self?.openLibraryPage(.studyBoard(uid)) }
        switch pinned.place {
        case .zone(_, let title, _) where pinned.madeZone != nil:
            showMessage("\(pinned.card.title) pinned to a new zone, \(title)", action: boardOnScreen == uid ? nil : open)
        case .zone(_, let title, _):
            showMessage("\(pinned.card.title) pinned to \(title)", action: boardOnScreen == uid ? nil : open)
        case .landing:
            showMessage("\(pinned.card.title) pinned where you tapped")
        case .view:
            showMessage("\(pinned.card.title) pinned in the middle of the view")
        case .grid:
            showMessage("\(pinned.card.title) pinned to \(board.title.isEmpty ? "the board" : board.title)", action: boardOnScreen == uid ? nil : open)
        case .bookNotes(let chapter, _):
            let book = actions.boardBook(board)
            showMessage("\(pinned.card.title) pinned to Book notes: \(book) \(chapter) has no zone yet, and none could be made",
                        action: MessageAction(title: "Make Zone for \(book) \(chapter)") { [weak self] in
                self?.makeZoneForPin(boardUID: uid, chapter: chapter, cardID: cardID)
            })
        }
        return true
    }

    /// The line's Make Zone: a zone for the chapter, the card moved into it, and the board opened when it isn't on
    /// screen (a pin from More, or to a new board, left no other way to it: the integration review).
    func makeZoneForPin(boardUID: String, chapter: Int, cardID: String) {
        guard let board = actions.studyBoard(boardUID) else { return }
        do {
            let zone = try actions.makeZoneForPin(board, chapter: chapter, cardID: cardID)
            changed()
            if boardOnScreen != boardUID { openLibraryPage(.studyBoard(boardUID)) }
            showMessage("Made the zone \(zone.title)")
        } catch {
            showMessage(error.localizedDescription)
        }
    }
}
