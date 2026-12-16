import CoreGraphics
import Foundation

// Lane board-zones-pin (docs/lanes/board-zones-pin.md): a zone is never refused for its size (a tap or a
// small drag makes one of the least size), it sizes from eight handles drawn as a photo's are, and a
// passage pinned from the selection bar or the board's Pin goes into its chapter's zone. A chapter with no
// zone gets one made by the pin, the least that holds the card, at the first free place (the author,
// 2026-12-06, picking "auto zone"; decision 262 amended). Only while a zone is still arriving from his other
// device, or the sheet is full, does the pin go to Book notes with Make Zone offered. Moving a zone carries
// the cards on it.

extension StudyBoards {
    /// The least and the most a zone is, as its page (DrawingFormat's zone limits).
    static let leastZone = CGSize(width: Double(DrawingFormat.zoneWidths.lowerBound), height: Double(DrawingFormat.zoneHeights.lowerBound))
    static let mostZone = CGSize(width: Double(DrawingFormat.zoneWidths.upperBound), height: Double(DrawingFormat.zoneHeights.upperBound))

    /// A drag in Set Up Zones (or a tap: a rect of no size) as a zone's frame: each side under the least
    /// raised to it from the drag's top-left, over the most brought down to it, and kept on the sheet by
    /// moving it back from the edge. Whole units. Only the view raises: `checkedFrame` stays strict, so an op
    /// or an import with a bad frame is still refused.
    static func fittedFrame(_ r: CGRect) -> CGRect {
        let w = min(mostZone.width, max(leastZone.width, r.width.rounded()))
        let h = min(mostZone.height, max(leastZone.height, r.height.rounded()))
        let x = min(max(0, r.minX.rounded()), sheet.width - w)
        let y = min(max(0, r.minY.rounded()), sheet.height - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Whether a frame was raised to fit (a tap or a drag smaller than the least): the counter's question.
    static func wasRaised(_ r: CGRect) -> Bool { r.width.rounded() < leastZone.width || r.height.rounded() < leastZone.height }

    /// A zone's eight handles in Set Up Zones, as lane photo-handles draws a photo's: squares on the corners,
    /// rounds on the sides. A corner sizes from the opposite corner, freely (a zone has no shape to keep);
    /// a side moves that side only.
    enum ZoneHandle: String, CaseIterable, Hashable, Sendable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
        var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
        var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
        var isCorner: Bool { self == .topLeft || self == .topRight || self == .bottomRight || self == .bottomLeft }
        /// Moves the zone's top-left, so its ink (in the zone's own units) would move across the board with it:
        /// off on a zone with ink, where Add room in the box grows it up or left with the ink kept in place.
        var movesOrigin: Bool { movesLeft || movesTop }

        /// Where it sits on a frame.
        func point(in r: CGRect) -> CGPoint {
            CGPoint(x: movesLeft ? r.minX : movesRight ? r.maxX : r.midX, y: movesTop ? r.minY : movesBottom ? r.maxY : r.midY)
        }

        /// VoiceOver.
        var label: String {
            switch self {
            case .topLeft: return "Size zone from the top left corner"
            case .topRight: return "Size zone from the top right corner"
            case .bottomRight: return "Size zone from the bottom right corner"
            case .bottomLeft: return "Size zone from the bottom left corner"
            case .top: return "Move the zone's top edge"
            case .bottom: return "Move the zone's bottom edge"
            case .left: return "Move the zone's left edge"
            case .right: return "Move the zone's right edge"
            }
        }
    }

    /// A zone's frame after a handle is dragged `delta` board units: the handle's sides move, the others stay.
    /// Each moving side stops at the least size, the most size and the sheet's edge, never refused; the right
    /// and bottom ones also stop at the zone's ink's reach (`inkReach`, in the zone's own units), so a resize
    /// never cuts off ink the zone covers now; ink already running past its edge (a stroke may) pushes nothing
    /// on (a drag out to 240 stays 240 though the ink reaches 243). Whole units.
    static func resized(_ f: CGRect, by handle: ZoneHandle, delta: CGSize, inkReach: CGSize = .zero) -> CGRect {
        let dx = delta.width.rounded(), dy = delta.height.rounded()
        var minX = f.minX.rounded(), maxX = f.maxX.rounded(), minY = f.minY.rounded(), maxY = f.maxY.rounded()
        if handle.movesRight {
            let least = min(mostZone.width, max(leastZone.width, min(f.width.rounded(), inkReach.width.rounded(.up))))
            maxX = min(max(maxX + dx, minX + least), min(sheet.width, minX + mostZone.width))
        } else if handle.movesLeft {
            minX = max(min(minX + dx, maxX - leastZone.width), max(0, maxX - mostZone.width))
        }
        if handle.movesBottom {
            let least = min(mostZone.height, max(leastZone.height, min(f.height.rounded(), inkReach.height.rounded(.up))))
            maxY = min(max(maxY + dy, minY + least), min(sheet.height, minY + mostZone.height))
        } else if handle.movesTop {
            minY = max(min(minY + dy, maxY - leastZone.height), max(0, maxY - mostZone.height))
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The first chapter of the book no zone has yet: the zone sheet's suggestion. Nil when every chapter has one.
    static func nextChapter(book: String, zoned: [[Int]]) -> Int? {
        guard let count = chapterCounts[book] else { return nil }
        let taken = Set(zoned.joined())
        return (1...count).first { !taken.contains($0) }
    }

    /// Where a pinned passage goes on a board.
    enum PinPlace: Equatable {
        /// Inside the chapter's zone (`id`), the card's centre at `center`.
        case zone(id: String, title: String, center: CGPoint)
        /// On the board's grid: a board of no book, or a passage of another book than the board's.
        case grid(center: CGPoint)
        /// A book's board with no zone for the chapter: in Book notes (the open area). `pinPassage` makes the
        /// chapter's zone instead whenever it can; this stays only while a zone is arriving or the sheet is full.
        case bookNotes(chapter: Int, center: CGPoint)
        /// At his landing point (lane board-add-verses), or below the last card put there.
        case landing(center: CGPoint)
        /// The middle of the view, a board of no book (or another book) on screen.
        case view(center: CGPoint)

        var center: CGPoint {
            switch self {
            case .zone(_, _, let c), .grid(let c), .bookNotes(_, let c), .landing(let c), .view(let c): return c
            }
        }
    }

    /// The landing point (lane board-add-verses): his last tap on open board that meant nothing else, in board units,
    /// with the board it was on (never used for another), and the last card put there, the next one going 140 below.
    /// View state only: on `AppModel`, never stored or synced.
    struct Landing: Equatable {
        var boardUID: String
        var point: CGPoint
        var last: CGPoint? = nil
    }

    /// How far below the last card at the landing point the next one goes.
    static let landingStep: Double = 140
    /// A card's text from the Bible: its first verses, then "…" (a board row must stay well under CloudKit's limit).
    static let pinVerseLimit = 6

    /// A card's centre held on the sheet, the whole usual card on it (as `moveBoardZone` holds a zone's cards).
    static func clamped(_ p: CGPoint) -> CGPoint {
        let halfW = cardBase / 2, halfH = 60.0
        return CGPoint(x: min(max(halfW, p.x.rounded()), sheet.width - halfW), y: min(max(halfH, p.y.rounded()), sheet.height - halfH))
    }

    /// A usual card's rect at a centre.
    static func cardRect(at p: CGPoint) -> CGRect { CGRect(x: p.x - cardBase / 2, y: p.y - 60, width: cardBase, height: 120) }

    /// The first place at or below `p`, in steps of 140, where a usual card meets no live card (10 apart) and no
    /// frame in `zones` (20 apart). Thirty steps at most, then where it got to; held on the sheet.
    static func clearSpot(_ p: CGPoint, cards: [StudyBoardCard], zones: [CGRect]) -> CGPoint {
        let taken = cards.filter { $0.deletedAt == nil }.map { cardRect($0).insetBy(dx: -10, dy: -10) } + zones.map { $0.insetBy(dx: -20, dy: -20) }
        var spot = clamped(p)
        for _ in 0..<30 {
            guard taken.contains(where: { $0.intersects(cardRect(at: spot)) }) else { return spot }
            let next = clamped(CGPoint(x: spot.x, y: spot.y + landingStep))
            if next == spot { return spot }  // at the sheet's foot
            spot = next
        }
        return spot
    }

    /// Where the next card at the landing point goes: the first at his tap (stepped off cards only: it is his own
    /// spot, a zone's paper included), each later one 140 below the last put there, stepped off cards and zones.
    static func landingSpot(_ landing: Landing, cards: [StudyBoardCard], zones: [CGRect]) -> CGPoint {
        guard let last = landing.last else { return clearSpot(landing.point, cards: cards, zones: []) }
        return clearSpot(CGPoint(x: last.x, y: last.y + landingStep), cards: cards, zones: zones)
    }

    /// Whether a pan or a zoom takes the landing point's cross from inside the board's view to outside it (lane
    /// board-add-verses, branch review): only then does the point end. Pans are the board's screen offsets.
    static func landingLeavesView(_ spot: CGPoint, size: CGSize, from old: (pan: CGSize, zoom: Double),
                                  to new: (pan: CGSize, zoom: Double)) -> Bool {
        let view = CGRect(origin: .zero, size: size)
        func onScreen(_ s: (pan: CGSize, zoom: Double)) -> CGPoint {
            CGPoint(x: spot.x * s.zoom + s.pan.width, y: spot.y * s.zoom + s.pan.height)
        }
        return view.contains(onScreen(old)) && !view.contains(onScreen(new))
    }

    /// The middle of what the board shows, in board units: a view `size` points, panned `pan`, at `zoom`.
    static func viewCentre(size: CGSize, pan: CGSize, zoom: Double) -> CGPoint {
        let z = max(0.01, zoom)
        return CGPoint(x: ((size.width / 2 - pan.width) / z).rounded(), y: ((size.height / 2 - pan.height) / z).rounded())
    }

    /// A new text card's place: the landing point, else the middle of the view (stepped off cards and zones), else the
    /// count grid. `atLanding`: it went to the landing point, which then moves on.
    static func noteSpot(landing: Landing?, viewCentre: CGPoint?, cards: [StudyBoardCard], zones: [CGRect]) -> (center: CGPoint, atLanding: Bool) {
        if let landing { return (landingSpot(landing, cards: cards, zones: zones), true) }
        if let viewCentre { return (clearSpot(viewCentre, cards: cards, zones: zones), false) }
        return (clamped(gridCenter(liveCards: cards.filter { $0.deletedAt == nil }.count)), false)
    }

    /// One zone as the pin sees it: its place, its name and chapters (nil: its leaf hasn't arrived).
    struct PinZone: Equatable {
        var place: StudyBoardZone
        var title: String
        var chapters: [Int]?
        var inkReach: CGSize = .zero
    }

    static let pinCardWidth: Double = StudyBoards.cardBase
    static let pinRowHeight: Double = 190

    /// Today's grid (the board's Pin before this lane): three across from the board's top-left, by the live
    /// cards' count.
    static func gridCenter(liveCards: Int) -> CGPoint {
        CGPoint(x: 180 + Double((liveCards % 3) * 270), y: 130 + Double((liveCards / 3) * 190))
    }

    /// Where a pin of `book` `chapter` goes on a board of `boardBook`. The zone is the topmost live one whose
    /// chapters include it (as the touch-down rule picks: highest `z`, then the later one). In the zone the
    /// card goes down its right edge, a column per zone height, each further column to the left, clear of the
    /// zone's ink where the zone is wide enough; the cards already on the zone count.
    static func pinPlace(boardBook: String, book: String, chapter: Int, zones: [PinZone], cards: [StudyBoardCard]) -> PinPlace {
        let live = cards.filter { $0.deletedAt == nil }
        guard !boardBook.isEmpty, boardBook == book else { return .grid(center: gridCenter(liveCards: live.count)) }
        let holding = zones.enumerated().filter { $0.element.chapters?.contains(chapter) == true }
        guard let zone = holding.max(by: { ($0.element.place.z, $0.offset) < ($1.element.place.z, $1.offset) })?.element else {
            return .bookNotes(chapter: chapter, center: bookNotesCenter(zones: zones, liveCards: live.count))
        }
        let f = zone.place.frame
        let onIt = live.filter { f.contains(CGPoint(x: $0.x, y: $0.y)) }.count
        let rows = max(1, Int((f.height - 40) / pinRowHeight))
        let column = onIt / rows, row = onIt % rows
        let half = pinCardWidth / 2
        let first = f.maxX - 20 - half
        // Clear of the ink when there's room for the card beside it; never past the zone's left edge.
        let least = max(min(f.minX + zone.inkReach.width + 20 + half, first), f.minX + min(half, f.width / 2))
        // The columns that fit between the right edge and that line. Past them a card doesn't land on an earlier
        // one: it cascades 40 down in the last column, its title showing (the data-safety review).
        let fit = max(1, Int(((first - least) / (pinCardWidth + 20)).rounded(.down)) + 1)
        let layer = max(0, column - (fit - 1))
        let x = max(first - Double(min(column, fit - 1)) * (pinCardWidth + 20), least)
        let y = min(f.minY + 30 + 50 + Double(row) * pinRowHeight + Double(layer) * 40, f.maxY - 20)
        return .zone(id: zone.place.id, title: zone.title, center: CGPoint(x: x, y: y))
    }

    /// A card for Book notes: on today's grid if no zone lies there, else under the lowest zone on the left.
    static func bookNotesCenter(zones: [PinZone], liveCards: Int) -> CGPoint {
        let grid = gridCenter(liveCards: liveCards)
        let card = CGRect(x: grid.x - pinCardWidth / 2, y: grid.y - 60, width: pinCardWidth, height: 120)
        guard zones.contains(where: { $0.place.frame.intersects(card) }) else { return grid }
        let bottom = zones.map { $0.place.frame.maxY }.max() ?? 0
        let y = min(bottom + 100 + Double(liveCards % 3) * 10, sheet.height - 80)
        return CGPoint(x: 180 + Double(liveCards % 3) * 270, y: y)
    }

    /// The zone a pin makes for a chapter with none: the least that holds one card (the card 240 wide, 20 each
    /// side; its centre 80 down, 50 above the foot), which he sizes from the handles.
    static let autoZone = CGSize(width: pinCardWidth + 40, height: 150)

    /// Where a pin (or the line's Make Zone) makes a chapter's zone: the first free place in reading order, rows
    /// from the top and left to right on a step of the zone plus 40 across and 80 down (room for its name), clear
    /// by 40 of every zone, a place still arriving included, and every live card (Book notes' pins of other
    /// chapters stay off it: the data-safety review). `cards`: the live cards other than the one moving in.
    /// `also`: more frames to keep clear of (removed zones' places: he may restore one). Nil when the sheet has no
    /// such place (then he makes it in Set Up Zones).
    static func autoZoneFrame(zones: [PinZone], cards: [StudyBoardCard] = [], also: [CGRect] = []) -> CGRect? {
        let taken = zones.map { $0.place.frame } + also
            + cards.filter { $0.deletedAt == nil }.map { StudyBoards.cardRect($0) }
        var y = 80.0
        while y + autoZone.height <= sheet.height {
            var x = 80.0
            while x + autoZone.width <= sheet.width {
                let frame = CGRect(x: x, y: y, width: autoZone.width, height: autoZone.height)
                let room = frame.insetBy(dx: -40, dy: -40)
                guard let hit = taken.filter({ $0.intersects(room) }).max(by: { $0.maxX < $1.maxX }) else { return frame }
                // Past the widest thing in the way, on the step.
                x = max(x + autoZone.width + 40, 80 + ((hit.maxX + 40 - 80) / (autoZone.width + 40)).rounded(.up) * (autoZone.width + 40))
            }
            y += autoZone.height + 80
        }
        return nil
    }

    /// Cards whose centre lies in a zone's frame: they move with it.
    static func cardsOn(_ frame: CGRect, cards: [StudyBoardCard]) -> [String] {
        cards.filter { $0.deletedAt == nil && frame.contains(CGPoint(x: $0.x, y: $0.y)) }.map(\.id)
    }
}

extension StudyActions {
    /// What a pin did: the card, and where it went.
    struct Pinned {
        let card: StudyBoardCard
        let place: StudyBoards.PinPlace
        /// The zone this pin made for its chapter, if it made one.
        var madeZone: WritingLeaf? = nil
    }

    /// What one Return (or one pin) did: its cards, where each went, the zones made for them, and the last card put
    /// at the landing point (the next goes 140 below it).
    struct PinnedBatch {
        var cards: [StudyBoardCard] = []
        var places: [StudyBoards.PinPlace] = []
        var madeZones: [WritingLeaf] = []
        var lastAtLanding: CGPoint?
    }

    /// Pins passages to a board in one version row (the Pin field's Return; a single pin too). Every place is worked
    /// out before the first write: the cap, each card's place (the landing point; else its chapter's zone, or a zone
    /// made for it at the next free place, kept clear of the cards and zones placed before it in the same Return; else
    /// the middle of the view when the board is on screen; else the count grid) and every zone's frame, so a refused
    /// Return writes nothing. The zones' leaves are inserted unsaved, then one `updateStudyBoard` writes the cards and
    /// the zones' places and saves both. `texts` go with `passages`, one each.
    @discardableResult
    func pinPassages(_ board: StudyBoard, _ passages: [BoardAddVerses.Card], texts: [String], landing: StudyBoards.Landing? = nil,
                     viewCentre: CGPoint? = nil, color: String? = nil) throws -> PinnedBatch {
        guard board.deletedAt == nil else { throw Problem.message("Restore the board before pinning to it") }
        guard !passages.isEmpty, passages.count == texts.count,
              passages.allSatisfy({ $0.start >= 1 && $0.end >= $0.start }) else { throw Problem.message("Pick the verses to pin") }
        try requireHistoryNow()
        let saved = boardCards(board, includeDeleted: false)
        let room = StudyBoards.maxCardsPerBoard - saved.count
        guard passages.count <= room else {
            let more = passages.count > 1 && room > 0 ? " (room for \(room) more)" : ""
            throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards\(more)")
        }
        let book = boardBook(board)
        let landing = landing?.boardUID == board.uid ? landing : nil
        var last = landing?.last
        var pending: [StudyBoardCard] = []
        var places: [StudyBoards.PinPlace] = []
        var planned: [(zone: StudyBoardZone, title: String, chapter: Int)] = []
        var lastAtLanding: CGPoint?
        let removedFrames = boardZones(board, removed: true).map { $0.place.frame }
        let arriving = zonesStillArriving(board, pinZones(board))
        var top = (mergedBoard(board)?.zones ?? []).map(\.z).max() ?? -1
        for (p, text) in zip(passages, texts) {
            let seen = saved + pending
            let zones = pinZones(board, inkFor: p.chapter)
                + planned.map { StudyBoards.PinZone(place: $0.zone, title: $0.title, chapters: [$0.chapter]) }
            var place: StudyBoards.PinPlace
            if let landing {
                let spot = StudyBoards.landingSpot(StudyBoards.Landing(boardUID: board.uid, point: landing.point, last: last), cards: seen,
                                                   zones: zones.map { $0.place.frame })
                place = .landing(center: spot)
                last = spot; lastAtLanding = spot
            } else {
                place = StudyBoards.pinPlace(boardBook: book, book: p.book, chapter: p.chapter, zones: zones, cards: seen)
                if case .bookNotes = place, !arriving,
                   let frame = StudyBoards.autoZoneFrame(zones: zones, cards: seen, also: removedFrames) {
                    // Checked before anything is written, as addBoardZone checks it.
                    _ = try StudyBoards.checkedChapters([p.chapter], book: book)
                    _ = try Self.checkedTitle("\(p.book) \(p.chapter)")
                    _ = try StudyBoards.checkedFrame(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
                    top += 1
                    let zone = StudyBoardZone(id: UUID().uuidString.lowercased(), x: frame.minX, y: frame.minY, width: frame.width,
                                              height: frame.height, z: top)
                    planned.append((zone, "\(p.book) \(p.chapter)", p.chapter))
                    place = StudyBoards.pinPlace(boardBook: book, book: p.book, chapter: p.chapter,
                                                 zones: zones + [StudyBoards.PinZone(place: zone, title: "\(p.book) \(p.chapter)", chapters: [p.chapter])],
                                                 cards: seen)
                } else if case .grid = place, let viewCentre {
                    place = .view(center: StudyBoards.clearSpot(viewCentre, cards: seen, zones: zones.map { $0.place.frame }))
                }
            }
            let center = StudyBoards.clamped(place.center)
            let label = p.end == p.start ? "\(p.book) \(p.chapter):\(p.start)" : "\(p.book) \(p.chapter):\(p.start)–\(p.end)"
            let named = p.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            pending.append(StudyBoardCard(kind: .passage, title: named.isEmpty ? label : named, body: text, book: p.book, chapter: p.chapter,
                                          start: p.start, end: p.end, x: center.x, y: center.y, color: color ?? "blue"))
            places.append(place)
        }
        // Every place known: the zones' leaves (unsaved), then one row for the cards and the zones' places.
        var made: [WritingLeaf] = []
        for z in planned {
            made.append(try insertZoneLeaf(board, title: z.title, chapters: [z.chapter], uid: z.zone.id))
        }
        var zones: [StudyBoardZone]? = nil
        if !planned.isEmpty { zones = (mergedBoard(board)?.zones ?? []) + planned.map(\.zone) }
        let written = try addStudyBoardCards(board, cards: pending, zones: zones)
        return PinnedBatch(cards: written, places: places, madeZones: made, lastAtLanding: lastAtLanding)
    }

    /// Adds cards (and, with `zones`, sets the zones' places) in one version row: the cap checked, each card stamped.
    @discardableResult
    func addStudyBoardCards(_ board: StudyBoard, cards: [StudyBoardCard], zones: [StudyBoardZone]? = nil) throws -> [StudyBoardCard] {
        var allCards = boardCards(board, includeDeleted: true)
        guard allCards.filter({ $0.deletedAt == nil }).count + cards.count <= StudyBoards.maxCardsPerBoard else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards")
        }
        let now = Date.now
        let stamped = cards.map { card -> StudyBoardCard in
            var c = card; c.updatedAt = now; c.deletedAt = nil; return c
        }
        allCards += stamped
        try updateStudyBoard(board, cards: allCards, zones: zones)
        return stamped
    }

    /// Whether a zone is still on its way from his other device, so no zone is made for a pin (it may be this
    /// chapter's: never a second): a place whose leaf hasn't arrived (listed with no chapters), or a live zone
    /// leaf whose place hasn't (its board row still syncing: the data-safety review).
    func zonesStillArriving(_ board: StudyBoard, _ zones: [StudyBoards.PinZone]) -> Bool {
        if zones.contains(where: { $0.chapters == nil }) { return true }
        let places = Set((mergedBoard(board)?.zones ?? StudyBoards.decodeZones(board.zonesJSON)).map(\.id))
        return boardLeaves(board).contains { $0.kind == StudyBoards.zoneKind && $0.removedAt == nil && !places.contains($0.uid) }
    }

    /// How far a zone's ink reaches right and down on its first page (the one the board shows), in its units.
    func zoneInkReach(_ leaf: WritingLeaf) -> CGSize {
        guard let first = leafPages(leaf).first, let ink = WritingLeaves.bounds(first.1) else { return .zero }
        return CGSize(width: max(0, ink.maxX), height: max(0, ink.maxY))
    }

    /// The zones of a board as the pin sees them. A place whose leaf hasn't arrived is listed with no chapters.
    /// The ink's reach is read only for the zones holding `inkFor` (the pin's chapter): the rest never need it.
    func pinZones(_ board: StudyBoard, inkFor chapter: Int? = nil) -> [StudyBoards.PinZone] {
        let places = mergedBoard(board)?.zones ?? StudyBoards.decodeZones(board.zonesJSON)
        let live = Dictionary(boardLeaves(board).filter { $0.kind == StudyBoards.zoneKind }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        return places.compactMap { place in
            guard let leaf = live[place.id] else { return StudyBoards.PinZone(place: place, title: "", chapters: nil) }
            guard leaf.removedAt == nil else { return nil }
            let chapters = zoneChapters(leaf)
            let reach = chapter.map { chapters.contains($0) } == true ? zoneInkReach(leaf) : .zero
            return StudyBoards.PinZone(place: place, title: leaf.title, chapters: chapters, inkReach: reach)
        }
    }

    /// Pins a passage to a board (the selection bar's Pin, the board's Pin, Claude's `addStudyBoardCard` with
    /// `place: "chapter"`): one card, in its chapter's zone on a book's board, on the grid on a board of no book
    /// or for another book. A chapter with no zone gets one made here, the least that holds the card, at the
    /// first free place (decision 262 amended); in Book notes only while a zone is still arriving (it may be this
    /// chapter's, made on his other device: never a second) or the sheet has no room. The card cap is checked
    /// first, so a refused pin changes nothing.
    @discardableResult
    func pinPassage(_ board: StudyBoard, book: String, chapter: Int, start: Int, end: Int, text: String,
                    title: String? = nil, color: String? = nil, landing: StudyBoards.Landing? = nil,
                    viewCentre: CGPoint? = nil) throws -> Pinned {
        let card = BoardAddVerses.Card(book: book, chapter: chapter, start: start, end: end, title: title)
        let batch = try pinPassages(board, [card], texts: [text], landing: landing, viewCentre: viewCentre, color: color)
        guard let pinned = batch.cards.first, let place = batch.places.first else { throw Problem.message("Pick the verses to pin") }
        return Pinned(card: pinned, place: place, madeZone: batch.madeZones.first)
    }

    /// Make Zone for <Book> <chapter>, offered on the pin's line when the pin couldn't make the zone (one was
    /// still arriving, or no room): a zone of that chapter, named for it, at the first free place, and the
    /// pinned card moved into it.
    @discardableResult
    func makeZoneForPin(_ board: StudyBoard, chapter: Int, cardID: String?) throws -> WritingLeaf {
        let book = boardBook(board)
        // Made in Set Up Zones meanwhile, or the line tapped twice: the card goes into that zone, no second one.
        let zones = pinZones(board, inkFor: chapter)
        if let made = zones.filter({ $0.chapters?.contains(chapter) == true }).max(by: { $0.place.z < $1.place.z }),
           let leaf = leaf(made.place.id) {
            if let cardID, case .zone(_, _, let c) = StudyBoards.pinPlace(boardBook: book, book: book, chapter: chapter, zones: zones,
                                                                          cards: boardCards(board).filter { $0.id != cardID }) {
                try moveStudyBoardCard(board, cardID: cardID, x: c.x.rounded(), y: c.y.rounded())
            }
            return leaf
        }
        // A zone whose leaf hasn't arrived may be this chapter's (made on the other device): wait, never a second.
        guard !zonesStillArriving(board, zones) else {
            throw Problem.message("A zone is still arriving from your other device: try Make Zone again in a moment")
        }
        guard let frame = StudyBoards.autoZoneFrame(zones: zones, cards: boardCards(board).filter { $0.id != cardID },
                                                    also: boardZones(board, removed: true).map { $0.place.frame }) else {
            throw Problem.message("The board has no room left for a zone: make this one in Set Up Zones")
        }
        let leaf = try addBoardZone(board, title: "\(book) \(chapter)", chapters: [chapter], x: frame.minX, y: frame.minY,
                                    width: frame.width, height: frame.height)
        if let cardID, let fresh = studyBoard(board.uid),
           case .zone(_, _, let c) = StudyBoards.pinPlace(boardBook: book, book: book, chapter: chapter, zones: pinZones(fresh, inkFor: chapter),
                                                         cards: boardCards(fresh).filter { $0.id != cardID }) {
            try moveStudyBoardCard(fresh, cardID: cardID, x: c.x.rounded(), y: c.y.rounded())
        }
        return leaf
    }

    /// Moves a zone and the cards on it together, in one version row (Set Up Zones' drag): the cards whose
    /// centre lay in its frame move by the same amount, kept on the sheet.
    func moveBoardZone(_ board: StudyBoard, zone id: String, x: Double, y: Double) throws {
        var zones = mergedBoard(board)?.zones ?? []
        guard let i = zones.firstIndex(where: { $0.id == id }), leaf(id)?.removedAt == nil else { throw Problem.message("That zone isn't on this board") }
        let old = zones[i]
        let frame = try StudyBoards.checkedFrame(x: x, y: y, width: old.width, height: old.height)
        let dx = frame.minX - old.x, dy = frame.minY - old.y
        let now = max(Date.now, old.updatedAt.addingTimeInterval(0.001))
        zones[i].x = frame.minX; zones[i].y = frame.minY; zones[i].updatedAt = now
        let carried = Set(StudyBoards.cardsOn(old.frame, cards: boardCards(board)))
        guard !carried.isEmpty, dx != 0 || dy != 0 else { try updateStudyBoard(board, zones: zones); return }
        var cards = boardCards(board, includeDeleted: true)
        for j in cards.indices where carried.contains(cards[j].id) {
            cards[j].x = min(max(0, cards[j].x + dx), StudyBoards.sheet.width)
            cards[j].y = min(max(0, cards[j].y + dy), StudyBoards.sheet.height)
            cards[j].updatedAt = StudyBoards.later(than: cards[j].updatedAt)
        }
        try updateStudyBoard(board, cards: cards, zones: zones)
    }
}
