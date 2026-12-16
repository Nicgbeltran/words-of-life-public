import Foundation
import Observation

// Lane board-text-boxes: a text card's words, typed in place on the Study Board (the author, 2026-12-15: "You add a box that
// you can do markdown on and resize"). What's typed is kept here: every pause in a recovery file, and in the board (one
// version row, the whole board in it) when typing ends, at most once a minute before that, and whenever the app or the
// page goes away. Drawn by Views/BoardTextCardViews.swift; merged by `StudyBoards.mergeCards` (`wordsAt`).

extension StudyBoards {
    static let cardWordsLimit = 20_000

    /// A card's title and words as one text to type in: an older card's title is its first line.
    static func typed(title: String, body: String) -> String {
        title.isEmpty ? body : body.isEmpty ? title : title + "\n" + body
    }

    /// Back again: a card that has a title keeps its first line as the title; one without stays without.
    static func parts(_ text: String, titled: Bool) -> (title: String, body: String) {
        guard titled else { return ("", text) }
        guard let end = text.firstIndex(where: \.isNewline) else { return (text, "") }
        return (String(text[..<end]), String(text[text.index(after: end)...]))
    }

    static func blank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
}

extension StudyActions {
    enum BoardWords: Equatable {
        case same                    // nothing had changed
        case saved
        case beside(cardID: String)  // changed elsewhere meanwhile: the other words are in a card beside it
        case onRemoved               // removed elsewhere meanwhile: saved on the removed card, which Restore brings back
        case left                    // emptied here, changed elsewhere meanwhile: the card stays, with those words
    }

    /// The words typed in a card, saved against the ones typing began from. Never empty (an emptied card is removed
    /// with its last words kept), and never over words he hasn't seen: those go in a card of their own beside it.
    /// `baseAt`: the `wordsAt` of the words typing began from, which these are typed over too.
    @discardableResult
    func writeStudyBoardCard(_ board: StudyBoard, cardID: String, title: String, body: String,
                             from base: (title: String, body: String), baseAt: Date? = nil) throws -> BoardWords {
        guard title != base.title || body != base.body else { return .same }
        guard !StudyBoards.blank(title + body) else { throw Problem.message("A card needs some words") }
        guard title.count + body.count <= StudyBoards.cardWordsLimit else {
            throw Problem.message("Keep a card to \(StudyBoards.cardWordsLimit.formatted()) characters")
        }
        var cards = boardCards(board, includeDeleted: true)
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { throw Problem.message("That card isn’t on this study board") }
        let was = cards[i]
        if was.title == title, was.body == body { return was.deletedAt == nil ? .same : .onRemoved }
        cards[i].title = title
        cards[i].body = body
        // Later than the words before it even on a clock that runs behind; its place is as it was, so `updatedAt` only
        // steps on (an older build picks its card by it) and never outruns a move made on the other device.
        cards[i].wordsAt = max(.now, (was.wordsAt ?? .distantPast).addingTimeInterval(0.001))
        // The ones just typed over always; of the older ones, the last few.
        let over = Set([was.wordsAt, baseAt].compactMap { $0 })
        let past = Set(was.wordsPast ?? []).subtracting(over).sorted().suffix(6) + over.sorted()
        cards[i].wordsPast = past.isEmpty ? nil : Array(past)
        cards[i].updatedAt = was.updatedAt.addingTimeInterval(0.001)
        var outcome: BoardWords = was.deletedAt == nil ? .saved : .onRemoved
        if was.title != base.title || was.body != base.body {
            // His own earlier words, beside the other device's since the rows met (`keepingBoth`): these go over them.
            if let baseAt { cards.removeAll { $0.id == StudyBoards.apartID(cardID, baseAt) } }
            var other = was
            other.id = UUID().uuidString.lowercased()
            other.x = was.x + StudyBoards.textWidth(was.width) + 24
            other.wordsAt = .now; other.wordsPast = nil; other.updatedAt = .now
            cards.append(other)
            // Changed there and then removed: both stay removed, his words on the card Restore brings back.
            if was.deletedAt == nil { outcome = .beside(cardID: other.id) }
        }
        try updateStudyBoard(board, cards: cards)
        return outcome
    }

    /// A text card's size: the width its words wrap to and its least height, its left edge and top where `x` and `y`
    /// put them (a drag on its left or top side moves them). One version row; nothing when nothing changed.
    func sizeStudyBoardTextCard(_ board: StudyBoard, cardID: String, x: Double, y: Double, width: Double, height: Double) throws {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite, StudyBoards.cardWidths.contains(width),
              (0...StudyBoards.cardHeightLimit).contains(height) else { throw Problem.message("That size doesn’t fit a card") }
        var cards = boardCards(board, includeDeleted: true)
        guard let i = cards.firstIndex(where: { $0.id == cardID && $0.deletedAt == nil }) else {
            throw Problem.message("That card isn’t on this study board")
        }
        let was = cards[i]
        guard was.x != x || was.y != y || was.width != width || was.height != height else { return }
        cards[i].x = x; cards[i].y = y; cards[i].width = width; cards[i].height = max(1, height)
        cards[i].updatedAt = StudyBoards.later(than: was.updatedAt)
        try updateStudyBoard(board, cards: cards)
    }

    func recolorStudyBoardCard(_ board: StudyBoard, cardID: String, color: String) throws {
        guard ChapterLayout.inkColors[color] != nil else { throw Problem.message("“\(color)” isn’t a card colour") }
        var cards = boardCards(board, includeDeleted: true)
        guard let i = cards.firstIndex(where: { $0.id == cardID && $0.deletedAt == nil }) else {
            throw Problem.message("That card isn’t on this study board")
        }
        guard cards[i].color != color else { return }
        cards[i].color = color
        cards[i].updatedAt = StudyBoards.later(than: cards[i].updatedAt)
        try updateStudyBoard(board, cards: cards)
    }
}

extension StudyBoards {
    static let cardHeightLimit: Double = 4000

    /// The width a text card's words wrap to: its own width, held in the grip's range.
    static func textWidth(_ width: Double) -> Double { cardBase * cardScale(width) }
}

/// Which part of a text card a drag sizes: a side, the bottom, or the corner.
enum BoardCardSide: Equatable { case left, right, bottom, corner }

extension StudyBoards {
    /// A text card sized by a drag (`by` in board units): the side he doesn't hold stays put, and the height changes only
    /// where he means it to (the bottom; the corner once it's 8 units up or down), from the height it shows (`tall`).
    static func sized(_ card: StudyBoardCard, side: BoardCardSide, by: CGSize, tall: Double) -> StudyBoardCard {
        var c = card
        let was = textWidth(card.width)
        let pull = side == .bottom ? 0 : side == .left ? -Double(by.width) : Double(by.width)
        let width = min(max((was + pull).rounded(), cardWidths.lowerBound), cardWidths.upperBound)
        c.width = width
        c.x = card.x + (side == .left ? -1 : 1) * (width - was) / 2
        if side == .bottom || (side == .corner && abs(by.height) >= 8) {
            c.height = min(max((tall + Double(by.height)).rounded(), 40), cardHeightLimit)
        }
        return c
    }

    /// About how tall a text card is, for stepping other cards off it without drawing it: its words at its width.
    static func aboutTall(_ card: StudyBoardCard) -> Double {
        let across = max(8, (textWidth(card.width) - 20) / 6.2)
        let lines = typed(title: card.title, body: card.body).split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0.0) { $0 + max(1, (Double($1.count) / across).rounded(.up)) }
        return max(card.height, lines * 19 + 20)
    }

    /// Never less than a text card is drawn, whatever its words: for whether any of it can be in view. Never the size
    /// measured from its drawing, which is there only while it's drawn (a card at the board's top edge would come and
    /// go for ever).
    static func mostTall(_ card: StudyBoardCard) -> Double {
        let bytes = card.title.utf8.count + card.body.utf8.count
        let lines = card.body.utf8.reduce(3) { $1 == 10 ? $0 + 1 : $0 }
        let across = max(4, (textWidth(card.width) - 90) / 9)  // its insets, and the deepest bullet's indent
        return max(card.height, (Double(bytes) / across + Double(lines)) * 30 + 60)
    }
}

/// The one text card being typed in on a board's page: its words, what they were when typing began, and where they
/// go. It holds the board's and the card's own ids, so a late save lands where it was typed whatever the page shows by
/// then, and keeps its words until a save says they're kept.
@MainActor @Observable final class BoardCardTyping {
    struct Draft: Codable, Equatable {
        var boardUID: String
        var card: StudyBoardCard
        /// Not on the board yet: made by the first words kept, never if he types none.
        var isNew: Bool
        var baseTitle: String
        var baseBody: String
        var text: String
        var titled: Bool
        /// The base words' `wordsAt`, whole: the recovery file keeps a Date to the second only.
        var baseAt: Double?
    }

    @ObservationIgnored private(set) var draft: Draft? { didSet { words = draft?.text ?? "" } }
    /// The card typed in, as it was when typing began, and its board: what the board's page reads, so a key typed
    /// redraws the editor and not the whole board.
    private(set) var card: StudyBoardCard?
    private(set) var boardUID: String?
    private var words = ""
    var text: String {
        get { words }
        set {
            guard draft != nil, draft?.text != newValue else { return }
            draft?.text = newValue
            typed()
        }
    }
    var cardID: String? { card?.id }

    @ObservationIgnored var pause: Duration = .seconds(2)
    @ObservationIgnored var rowEvery: TimeInterval = 60
    @ObservationIgnored var now: () -> Date = { .now }
    @ObservationIgnored private var actions: () -> StudyActions?
    @ObservationIgnored private(set) var recovery: URL?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var lastRow = Date.distantPast
    /// What a save before the last one found (the card changed or removed on the other device), until typing ends and
    /// he's told.
    @ObservationIgnored private var found = StudyActions.BoardWords.same
    @ObservationIgnored private static let live = NSHashTable<BoardCardTyping>.weakObjects()

    /// `recovery`: the file this page keeps its unsaved words in; nil keeps them in memory only.
    init(recovery: URL? = nil, actions: @escaping () -> StudyActions? = { nil }) {
        self.recovery = recovery
        self.actions = actions
        Self.live.add(self)
    }

    /// The page is on a board: where its unsaved words go from now on. Nothing changes while a card is open.
    func use(recovery: URL, actions: @escaping () -> StudyActions?) {
        guard draft == nil else { return }
        self.recovery = recovery
        self.actions = actions
    }

    /// Quitting or going to the background (AppModel.flushAllUnsaved).
    static func flushAllLive() { for typing in live.allObjects { _ = typing.keep() } }

    func begin(_ card: StudyBoardCard, on boardUID: String, isNew: Bool) {
        draft = Draft(boardUID: boardUID, card: card, isNew: isNew, baseTitle: card.title, baseBody: card.body,
                      text: StudyBoards.typed(title: card.title, body: card.body), titled: !card.title.isEmpty,
                      baseAt: card.wordsAt?.timeIntervalSinceReferenceDate)
        self.card = card
        self.boardUID = boardUID
        lastRow = now()
    }

    /// The page goes away with words a save refused: closed, the words left in the recovery file for the next time the
    /// board opens.
    func park() {
        guard let d = draft else { return }
        if !StudyBoards.blank(d.text), let recovery { StudyDrafts.write(d, recovery) }
        close()
    }

    private func close() {
        timer?.cancel(); timer = nil
        draft = nil; card = nil; boardUID = nil
        found = .same
    }

    private func typed() {
        timer?.cancel()
        timer = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.paused()
        }
    }

    /// A pause in his typing: the words go to the recovery file, and to the board at most once a minute.
    func paused() {
        guard let draft else { return }
        if let recovery { StudyDrafts.write(draft, recovery) }
        if now().timeIntervalSince(lastRow) >= rowEvery { _ = keep() }
    }

    struct Kept: Equatable {
        var words: StudyActions.BoardWords = .same
        /// Emptied: nothing written while he's still in it.
        var empty = false
        var problem: String?
    }

    /// The words so far, in the board. The draft stays open; a refused save keeps it, and its file, whole.
    func keep() -> Kept {
        timer?.cancel(); timer = nil
        guard var d = draft else { return Kept() }
        guard !StudyBoards.blank(d.text) else { return Kept(empty: true) }
        let parts = StudyBoards.parts(d.text, titled: d.titled)
        do {
            // Accepted words may be kept after the window has gone to an earlier moment (`maintenance`).
            guard let actions = actions()?.maintenance, let board = actions.studyBoard(d.boardUID) else {
                throw StudyActions.Problem.message("That study board isn’t here any more")
            }
            var kept = Kept()
            if d.isNew {
                var card = d.card
                card.title = parts.title; card.body = parts.body
                card.wordsAt = .now
                d.card = try actions.addStudyBoardCard(board, card: card)
                d.isNew = false
                kept.words = .saved
                FeatureUse.count(.boardTextCard)
            } else {
                kept.words = try actions.writeStudyBoardCard(board, cardID: d.card.id, title: parts.title, body: parts.body,
                                                             from: (d.baseTitle, d.baseBody), baseAt: d.baseAt.map(Date.init(timeIntervalSinceReferenceDate:)))
                switch (kept.words, found) {
                case (.onRemoved, _), (.beside, .same): found = kept.words
                default: break
                }
            }
            if kept.words != .same {
                d.baseAt = actions.boardCards(board, includeDeleted: true).first { $0.id == d.card.id }?.wordsAt?.timeIntervalSinceReferenceDate
            }
            d.baseTitle = parts.title; d.baseBody = parts.body
            d.card.title = parts.title; d.card.body = parts.body
            draft = d
            lastRow = now()
            if let recovery { StudyDrafts.remove(recovery) }
            return kept
        } catch {
            if let recovery { StudyDrafts.write(d, recovery) }
            return Kept(problem: error.localizedDescription)
        }
    }

    /// Typing ends (Esc, a click outside, another card, another board): kept, and closed unless the save was refused. An
    /// emptied card is removed with its last words still on it, so Restore brings them back; a new one is never made.
    func end() -> Kept {
        guard let d = draft else { return Kept() }
        var kept = keep()
        if kept.empty, !d.isNew {
            do {
                guard let actions = actions()?.maintenance, let board = actions.studyBoard(d.boardUID) else {
                    throw StudyActions.Problem.message("That study board isn’t here any more")
                }
                if let now = actions.boardCards(board).first(where: { $0.id == d.card.id }) {
                    // Words he hasn't seen aren't his to clear.
                    if now.title == d.baseTitle, now.body == d.baseBody { try actions.removeStudyBoardCard(board, cardID: d.card.id) } else { kept.words = .left }
                }
            } catch { kept.problem = error.localizedDescription }
        } else if kept.words == .same || kept.words == .saved {
            let back = found == .onRemoved && actions().flatMap { a in a.studyBoard(d.boardUID).map { a.boardCards($0) } }?.contains { $0.id == d.card.id } == true
            if found != .same, !back { kept.words = found }
        }
        guard kept.problem == nil else { return kept }
        if let recovery { StudyDrafts.remove(recovery) }
        close()
        return kept
    }

    /// Words typed before and never got to the board (the app was stopped, or a save was refused): back in the card they
    /// were typed in, from this page's own file or one a window that's gone left (`others`), never one in use.
    func recover(on boardUID: String, others: [URL] = []) -> Bool {
        guard draft == nil, let own = recovery else { return false }
        let inUse = Set(Self.live.allObjects.filter { $0 !== self && $0.draft != nil }.compactMap { $0.recovery?.lastPathComponent })
        for url in [own] + others where !inUse.contains(url.lastPathComponent) {
            guard let d = StudyDrafts.read(Draft.self, url), d.boardUID == boardUID else { continue }
            recovery = url
            draft = d
            card = d.card
            self.boardUID = boardUID
            lastRow = now()
            return true
        }
        return false
    }
}
