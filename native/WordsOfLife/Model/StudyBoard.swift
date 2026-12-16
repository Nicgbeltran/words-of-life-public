import Foundation
import SwiftData

/// Spatial Cross-Reference Canvas / Study Board (Wave 4, Decision 214).
/// Strictly CloudKit-safe: every attribute defaulted or optional, no `.unique`, private fields
/// annotated with `.allowsCloudEncryption`, and append-only immutable version rows (`versionUID`)
/// so concurrent offline edits on Mac and iPad NEVER overwrite each other in CloudKit — both
/// rows sync cleanly and union-merge per card and per arrow with tombstone-only soft deletion.
@Model
final class StudyBoard {
    #Index<StudyBoard>([\.uid])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    /// Unique identifier for this immutable CloudKit-synced version row of `uid`.
    var versionUID: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var summary: String = ""
    @Attribute(.allowsCloudEncryption) var cardsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var arrowsJSON: String = "[]"
    /// The board's book (lane study-board-zones; "" for a board of no book). Read as the newest
    /// non-empty value across every version row (`mergedRow`), so an older build's row, which has
    /// none, never empties it. A book can be changed, never emptied.
    var book: String = ""
    /// The zones' places on the board, `[StudyBoardZone]` as JSON, merged per zone across rows like
    /// cards (`mergeZones`). Kept apart from the cards: an older build decodes the whole cards array
    /// and would show an empty board on a kind it doesn't know.
    @Attribute(.allowsCloudEncryption) var zonesJSON: String = "[]"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(
        uid: String = UUID().uuidString.lowercased(),
        versionUID: String = UUID().uuidString.lowercased(),
        title: String,
        summary: String = "",
        cardsJSON: String = "[]",
        arrowsJSON: String = "[]",
        book: String = "",
        zonesJSON: String = "[]",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        deletedAt: Date? = nil
    ) {
        self.uid = uid
        self.versionUID = versionUID
        self.title = title
        self.summary = summary
        self.cardsJSON = cardsJSON
        self.arrowsJSON = arrowsJSON
        self.book = book
        self.zonesJSON = zonesJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

/// One card pinned onto a Study Board canvas. Carries `updatedAt` and `deletedAt` tombstones so
/// removing a card never permanently erases its writing and concurrent edits across devices merge per card.
struct StudyBoardCard: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        case passage
        case note
        case clipping
        case text
    }

    var id: String = UUID().uuidString.lowercased()
    var kind: Kind
    var title: String
    var body: String = ""
    /// Passage locator (when `kind == .passage`).
    var book: String? = nil
    var chapter: Int? = nil
    var start: Int? = nil
    var end: Int? = nil
    /// Linked Study object UID (when `kind == .note` or `.clipping`).
    var noteUID: String? = nil
    var clippingUID: String? = nil
    /// Spatial canvas coordinates (points in board space).
    var x: Double
    var y: Double
    var width: Double = 240
    /// Palette accent ("gold", "blue", "green", "rose", "purple", "orange").
    var color: String = "gold"
    /// How a passage card is drawn on a book's board (lane study-board-zones): "chip" small, its
    /// reference only; "card" shown full; "" as before. Never cleared back to "" once set, and kept
    /// as the newest non-empty value across rows (`mergeCards`), since an older build drops the key.
    var style: String = ""
    /// A text card's least height, in board units (lane board-text-boxes); 0 as tall as its words. Never cleared once
    /// set, and kept across an older build's row as `style` is.
    var height: Double = 0
    /// When its title and words were last typed, apart from `updatedAt` (its place, size, colour and removal), so a
    /// card moved on one device never takes back words typed on the other (`mergeCards`). Nil until it's edited.
    var wordsAt: Date? = nil
    /// The `wordsAt` of the words these were typed over (the last few): two copies neither of which was typed over the
    /// other were typed apart, and both are shown (`keepingBoth`).
    var wordsPast: [Date]? = nil
    var updatedAt: Date = Date.now
    var deletedAt: Date? = nil

    /// What to call it where a name is needed (Restore, VoiceOver): its title, else its first words.
    var name: String {
        if !title.isEmpty { return title }
        let first = body.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        // Without its Markdown marks: "# Who we **are**" is called "Who we are".
        let line = first.replacing(#/^(\#{1,3} |> |\d+\. |[-*] (\[[ xX]\] )?)/#, with: "").replacing("**", with: "").replacing("==", with: "")
        return line.isEmpty ? "Card" : line.count > 40 ? line.prefix(40).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    var dailyPassage: Daily.Passage? {
        guard kind == .passage, let book, !book.isEmpty, let chapter, chapter > 0, let start, start > 0 else { return nil }
        return Daily.Passage(book: book, chapter: chapter, start: start, end: max(start, end ?? start))
    }

    var passageRef: PassageRef? {
        guard let p = dailyPassage else { return nil }
        return PassageRef(book: p.book, chapter: p.chapter, verse: p.start, endVerse: p.end == p.start ? nil : p.end)
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body, book, chapter, start, end, noteUID, clippingUID, x, y, width, color, style, height, wordsAt, wordsPast, updatedAt, deletedAt
    }

    init(
        id: String = UUID().uuidString.lowercased(),
        kind: Kind,
        title: String,
        body: String = "",
        book: String? = nil,
        chapter: Int? = nil,
        start: Int? = nil,
        end: Int? = nil,
        noteUID: String? = nil,
        clippingUID: String? = nil,
        x: Double,
        y: Double,
        width: Double = 240,
        color: String = "gold",
        style: String = "",
        height: Double = 0,
        wordsAt: Date? = nil,
        updatedAt: Date = .now,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.style = style
        self.height = height
        self.wordsAt = wordsAt
        self.kind = kind
        self.title = title
        self.body = body
        self.book = book
        self.chapter = chapter
        self.start = start
        self.end = end
        self.noteUID = noteUID
        self.clippingUID = clippingUID
        self.x = x
        self.y = y
        self.width = width
        self.color = color
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        book = try c.decodeIfPresent(String.self, forKey: .book)
        chapter = try c.decodeIfPresent(Int.self, forKey: .chapter)
        start = try c.decodeIfPresent(Int.self, forKey: .start)
        end = try c.decodeIfPresent(Int.self, forKey: .end)
        noteUID = try c.decodeIfPresent(String.self, forKey: .noteUID)
        clippingUID = try c.decodeIfPresent(String.self, forKey: .clippingUID)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 240
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "gold"
        style = try c.decodeIfPresent(String.self, forKey: .style) ?? ""
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        wordsAt = try c.decodeIfPresent(Date.self, forKey: .wordsAt)
        wordsPast = try c.decodeIfPresent([Date].self, forKey: .wordsPast)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
    }

    /// As the synthesized encoder, with `style`, `height`, `wordsAt` and `wordsPast` only when set: a card without them is
    /// stored exactly as before their lanes.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(kind, forKey: .kind); try c.encode(title, forKey: .title); try c.encode(body, forKey: .body)
        try c.encodeIfPresent(book, forKey: .book); try c.encodeIfPresent(chapter, forKey: .chapter)
        try c.encodeIfPresent(start, forKey: .start); try c.encodeIfPresent(end, forKey: .end)
        try c.encodeIfPresent(noteUID, forKey: .noteUID); try c.encodeIfPresent(clippingUID, forKey: .clippingUID)
        try c.encode(x, forKey: .x); try c.encode(y, forKey: .y); try c.encode(width, forKey: .width); try c.encode(color, forKey: .color)
        if !style.isEmpty { try c.encode(style, forKey: .style) }
        // A number JSON can't hold would fail the whole board's encoding (`StudyBoards.encode` gives "[]").
        if height.isFinite, height > 0 { try c.encode(height, forKey: .height) }
        try c.encodeIfPresent(wordsAt, forKey: .wordsAt); try c.encodeIfPresent(wordsPast, forKey: .wordsPast)
        try c.encode(updatedAt, forKey: .updatedAt); try c.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }
}

/// A directional labeled arrow connecting two cards on a Study Board, with `updatedAt`, `deletedAt`,
/// and `removedByCardID` tombstones so card removal/restoration never revives an independently removed arrow.
struct StudyBoardArrow: Identifiable, Codable, Hashable, Sendable {
    var id: String = UUID().uuidString.lowercased()
    var fromCardID: String
    var toCardID: String
    var label: String = ""
    var passageLinkUID: String? = nil
    var updatedAt: Date = Date.now
    var deletedAt: Date? = nil
    /// Non-nil only when this arrow was cascaded into removal by removing `removedByCardID`;
    /// nil when live or when explicitly removed by the user.
    var removedByCardID: String? = nil
    /// The board the arrow's end is on when it isn't this one (lane study-board-zones, slice 2).
    /// Never changed once set; kept as the newest non-empty value across rows (`mergeArrows`).
    var toBoardUID: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, fromCardID, toCardID, label, passageLinkUID, updatedAt, deletedAt, removedByCardID, toBoardUID
    }

    init(
        id: String = UUID().uuidString.lowercased(),
        fromCardID: String,
        toCardID: String,
        label: String = "",
        passageLinkUID: String? = nil,
        updatedAt: Date = .now,
        deletedAt: Date? = nil,
        removedByCardID: String? = nil
    ) {
        self.id = id
        self.fromCardID = fromCardID
        self.toCardID = toCardID
        self.label = label
        self.passageLinkUID = passageLinkUID
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.removedByCardID = removedByCardID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        fromCardID = try c.decode(String.self, forKey: .fromCardID)
        toCardID = try c.decode(String.self, forKey: .toCardID)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        passageLinkUID = try c.decodeIfPresent(String.self, forKey: .passageLinkUID)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        removedByCardID = try c.decodeIfPresent(String.self, forKey: .removedByCardID)
        toBoardUID = try c.decodeIfPresent(String.self, forKey: .toBoardUID)
    }
}

enum StudyBoards {
    static let maxCardsPerBoard = 250
    static let maxArrowsPerBoard = 400

    /// A card's usual width, in board units: a card is laid out at this width and drawn at `width / cardBase` of
    /// it, type and all, so its corner grip sizes it like a photo (lane board-card-grip; the author, 2026-12-07:
    /// "let me size it and it stays that way"). The size is kept in `width`, which every build keeps.
    static let cardBase: Double = 240
    /// The widths the corner grip and Claude's op give: half to two and a half times the usual.
    static let cardWidths: ClosedRange<Double> = 120...600

    /// How big a card draws, its width over the usual, held in the grip's range: a width from elsewhere (an
    /// import, an older store) that is zero, negative or huge still draws a card he can reach and remove.
    static func cardScale(_ width: Double) -> Double {
        guard width.isFinite else { return 1 }
        return min(max(width, cardWidths.lowerBound), cardWidths.upperBound) / cardBase
    }

    /// A card's frame on the board, about 120 tall at the usual width, both scaled with it.
    static func cardRect(_ card: StudyBoardCard) -> CGRect {
        // A text card wraps to its width and is as tall as its words, drawn down from 60 above its `y`.
        if card.kind == .text {
            return CGRect(x: card.x - textWidth(card.width) / 2, y: card.y - 60, width: textWidth(card.width), height: max(120, aboutTall(card)))
        }
        let s = cardScale(card.width)
        let w = cardBase * s, h = 120 * s
        return CGRect(x: card.x - w / 2, y: card.y - h / 2, width: w, height: h)
    }

    /// The width a corner-grip drag gives, scaling about the card's centre so the grip follows the finger along
    /// the card's diagonal. `half`: the card's half size on the screen when the drag began; `drag`: the finger's
    /// move on the screen. Whole units, in the grip's range.
    static func gripWidth(from width: Double, half: CGSize, drag: CGSize) -> Double {
        let hw = max(1, Double(half.width)), hh = max(1, Double(half.height))
        let k = ((hw + Double(drag.width)) * hw + (hh + Double(drag.height)) * hh) / (hw * hw + hh * hh)
        let w = (cardBase * cardScale(width) * k).rounded()
        return min(max(w, cardWidths.lowerBound), cardWidths.upperBound)
    }

    static func decodeCards(_ json: String) -> [StudyBoardCard] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([StudyBoardCard].self, from: data) else { return [] }
        return decoded
    }

    static func decodeArrows(_ json: String) -> [StudyBoardArrow] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([StudyBoardArrow].self, from: data) else { return [] }
        return decoded
    }

    static func cards(of board: StudyBoard, includeDeleted: Bool = false) -> [StudyBoardCard] {
        decodeCards(board.cardsJSON).filter { includeDeleted || $0.deletedAt == nil }
    }

    static func arrows(of board: StudyBoard, includeDeleted: Bool = false) -> [StudyBoardArrow] {
        decodeArrows(board.arrowsJSON).filter { includeDeleted || $0.deletedAt == nil }
    }

    static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let str = String(data: data, encoding: .utf8) else { return "[]" }
        return str
    }

    /// Deterministic ordering key for immutable `StudyBoard` version rows (independent of SwiftData fetch order).
    static func versionRank(_ row: StudyBoard) -> (Date, Int, String) {
        (row.updatedAt, row.deletedAt != nil ? 1 : 0, row.versionUID.isEmpty ? row.uid : row.versionUID)
    }

    /// Merges two card arrays by `card.id` so concurrent additions on Mac and iPad are BOTH preserved
    /// (newest `updatedAt` wins per card; when `additiveOnly` is true, existing local cards are never overwritten).
    nonisolated static func mergeCards(local: [StudyBoardCard], incoming: [StudyBoardCard], additiveOnly: Bool = false) -> [StudyBoardCard] {
        var order: [String] = []
        var byID: [String: StudyBoardCard] = [:]
        for c in local {
            if byID[c.id] == nil { order.append(c.id) }
            byID[c.id] = c
        }
        for c in incoming {
            if let existing = byID[c.id] {
                if additiveOnly {
                    if existing.style.isEmpty, !c.style.isEmpty { byID[c.id]?.style = c.style }
                } else {
                    let newer = c.updatedAt > existing.updatedAt || (c.updatedAt == existing.updatedAt && (c.deletedAt != nil && existing.deletedAt == nil))
                    byID[c.id] = newer ? oneCard(c, over: existing) : oneCard(existing, over: c)
                }
            } else {
                order.append(c.id)
                byID[c.id] = c
            }
        }
        return order.compactMap { byID[$0] }
    }

    /// One card from two copies: `card`'s place, size, colour and removal (it has the newer `updatedAt`), and the words
    /// typed last (lane board-text-boxes). An older build can't edit words and drops `wordsAt`, so a copy without one
    /// never beats a copy with one, whenever it was written; two typed at the same moment go by the words themselves.
    nonisolated private static func oneCard(_ card: StudyBoardCard, over other: StudyBoardCard) -> StudyBoardCard {
        var one = card
        // An older build's row drops `style` and `height`: the newest one set stands (data-safety item 6).
        if one.style.isEmpty { one.style = other.style }
        if one.height <= 0 { one.height = other.height }
        let theirs: Bool
        switch (other.wordsAt, card.wordsAt) {
        case (nil, _): theirs = false
        case (_, nil): theirs = true
        case let (a?, b?): theirs = a > b || (a == b && (other.title, other.body) > (card.title, card.body))
        }
        if theirs { one.title = other.title; one.body = other.body; one.wordsAt = other.wordsAt; one.wordsPast = other.wordsPast }
        return one
    }

    /// Now, or just after `date` on a clock that runs behind the other device's: a change made after another is newer.
    nonisolated static func later(than date: Date) -> Date { max(.now, date.addingTimeInterval(0.001)) }

    /// The card that shows words typed apart from a card's own: the same id on every device, so it's one card however
    /// often the rows are merged, and once he removes it, it stays removed.
    nonisolated static func apartID(_ cardID: String, _ stamp: Date) -> String {
        cardID + "-" + String(stamp.timeIntervalSinceReferenceDate.bitPattern, radix: 16)
    }

    /// Words typed in one card on two devices before either had the other's: `mergeCards` keeps the newer ones in the
    /// card, and here the others go in a card of their own beside it, so nothing typed leaves the board. `typed` is
    /// every row's copy that has a `wordsAt`; words another copy was typed over are old, not apart.
    nonisolated static func keepingBoth(_ merged: [StudyBoardCard], typed: [StudyBoardCard]) -> [StudyBoardCard] {
        guard typed.count > 1 else { return merged }
        let copies = Dictionary(grouping: typed, by: \.id)
        let here = Set(merged.map(\.id))
        var out: [StudyBoardCard] = []
        for card in merged {
            out.append(card)
            guard let all = copies[card.id], all.count > 1, let newest = card.wordsAt else { continue }
            let over = Set(all.flatMap { $0.wordsPast ?? [] })
            var seen: Set<Date> = [newest], step = 1.0
            for copy in all.sorted(by: { $0.wordsAt ?? .distantPast < $1.wordsAt ?? .distantPast }) {
                guard let at = copy.wordsAt, !over.contains(at), seen.insert(at).inserted,
                      copy.title != card.title || copy.body != card.body else { continue }
                let id = apartID(card.id, at)
                guard !here.contains(id) else { continue }
                var apart = card
                apart.id = id
                apart.title = copy.title; apart.body = copy.body
                apart.wordsAt = at; apart.wordsPast = copy.wordsPast; apart.updatedAt = at
                // Removed only where those words were: ones he hasn't seen stay on the board.
                apart.deletedAt = all.contains { $0.wordsAt == at && $0.deletedAt != nil } ? card.deletedAt : nil
                // The first place beside it that no card has.
                repeat { apart.x = card.x + step * (textWidth(card.width) + 24); step += 1 }
                while merged.contains { $0.deletedAt == nil && abs($0.x - apart.x) < 20 && abs($0.y - apart.y) < 20 }
                out.append(apart)
            }
        }
        return out
    }

    /// Merges two arrow arrays by `arrow.id` (preserving concurrent additions across devices).
    nonisolated static func mergeArrows(local: [StudyBoardArrow], incoming: [StudyBoardArrow], additiveOnly: Bool = false) -> [StudyBoardArrow] {
        var order: [String] = []
        var byID: [String: StudyBoardArrow] = [:]
        for a in local {
            if byID[a.id] == nil { order.append(a.id) }
            byID[a.id] = a
        }
        for a in incoming {
            if let existing = byID[a.id] {
                if !additiveOnly && (a.updatedAt > existing.updatedAt || (a.updatedAt == existing.updatedAt && (a.deletedAt != nil && existing.deletedAt == nil))) {
                    var winner = a
                    // An older build's row drops `toBoardUID`: the first one set stands (data-safety item 6).
                    if winner.toBoardUID?.isEmpty != false { winner.toBoardUID = existing.toBoardUID }
                    byID[a.id] = winner
                } else if existing.toBoardUID?.isEmpty != false, a.toBoardUID?.isEmpty == false {
                    byID[a.id]?.toBoardUID = a.toBoardUID
                }
            } else {
                order.append(a.id)
                byID[a.id] = a
            }
        }
        return order.compactMap { byID[$0] }
    }

    /// Fast winner selection without decoding cards/arrows/zones JSON.
    static func winnerRow(for copies: [StudyBoard]) -> StudyBoard? {
        copies.max { versionRank($0) < versionRank($1) }
    }

    /// Fast newest non-empty book across all version rows without decoding cards/arrows/zones JSON.
    static func book(for copies: [StudyBoard]) -> String? {
        copies.filter { !$0.book.isEmpty }.max { versionRank($0) < versionRank($1) }?.book
    }

    /// Deterministically reconciles all immutable CloudKit version rows of the same `uid` by merging
    /// cards and arrows per ID across every version row (never discarding concurrent offline additions).
    static func mergedRow(for copies: [StudyBoard]) -> Merged? {
        let ordered = copies.sorted { versionRank($0) < versionRank($1) }
        guard let newest = ordered.last else { return nil }
        guard ordered.count > 1 else {
            let cs = decodeCards(newest.cardsJSON)
            let ars = decodeArrows(newest.arrowsJSON)
            return Merged(winner: newest, cards: cs, arrows: ars, cardsJSON: newest.cardsJSON, arrowsJSON: newest.arrowsJSON,
                          zones: decodeZones(newest.zonesJSON), book: newest.book)
        }
        var mergedCards: [StudyBoardCard] = []
        var typed: [StudyBoardCard] = []
        var mergedArrows: [StudyBoardArrow] = []
        var mergedZones: [StudyBoardZone] = []
        var book = ""
        for copy in ordered {
            let cards = decodeCards(copy.cardsJSON)
            mergedCards = mergeCards(local: mergedCards, incoming: cards)
            typed += cards.filter { $0.wordsAt != nil }
            mergedArrows = mergeArrows(local: mergedArrows, incoming: decodeArrows(copy.arrowsJSON))
            mergedZones = mergeZones(local: mergedZones, incoming: decodeZones(copy.zonesJSON))
            // The newest non-empty book across every row, never the winner's alone: an older build's
            // row carries none (data-safety item 3).
            if !copy.book.isEmpty { book = copy.book }
        }
        mergedCards = keepingBoth(mergedCards, typed: typed)
        return Merged(winner: newest, cards: mergedCards, arrows: mergedArrows, cardsJSON: encode(mergedCards), arrowsJSON: encode(mergedArrows),
                      zones: mergedZones, book: book)
    }

    /// A board as all its version rows give it: the newest row's title, summary and dates, every card,
    /// arrow and zone merged per id, and the newest non-empty book.
    struct Merged {
        var winner: StudyBoard
        var cards: [StudyBoardCard]
        var arrows: [StudyBoardArrow]
        var cardsJSON: String
        var arrowsJSON: String
        var zones: [StudyBoardZone]
        var book: String
    }

    // MARK: - Archive v8 Export & Import

    static func exportRows(_ boards: [StudyBoard], iso: (Date?) -> Any) -> [[String: Any]] {
        let grouped = Dictionary(grouping: boards.filter { !$0.uid.isEmpty }, by: \.uid)
        var out: [(created: Date, uid: String, row: [String: Any])] = []
        for (uid, copies) in grouped {
            guard let merged = mergedRow(for: copies) else { continue }
            let b = merged.winner
            out.append((b.createdAt, uid, [
                "id": b.uid,
                "version_id": b.versionUID,
                "title": b.title,
                "summary": b.summary,
                "cards_json": merged.cardsJSON,
                "arrows_json": merged.arrowsJSON,
                "book": merged.book,
                "zones_json": encode(merged.zones),
                "created_at": iso(b.createdAt),
                "updated_at": iso(b.updatedAt),
                "deleted_at": iso(b.deletedAt),
            ]))
        }
        return out.sorted { ($0.created, $0.uid) < ($1.created, $1.uid) }.map(\.row)
    }

    /// Additive, non-destructive import: new boards are inserted whole; existing boards with the same UID
    /// keep all local metadata, local cards, and local arrows untouched while appending a new immutable
    /// version row containing any missing cards or arrows from the archive.
    @MainActor @discardableResult
    static func importRows(_ rows: [[String: Any]], context: ModelContext) -> Int {
        guard !rows.isEmpty else { return 0 }
        let existing = (try? context.fetch(FetchDescriptor<StudyBoard>())) ?? []
        let grouped = Dictionary(grouping: existing.filter { !$0.uid.isEmpty }, by: \.uid)
        var currentByUID: [String: (winner: StudyBoard, cards: [StudyBoardCard], arrows: [StudyBoardArrow], zones: [StudyBoardZone], book: String)] = [:]
        for (uid, copies) in grouped {
            if let merged = mergedRow(for: copies) {
                currentByUID[uid] = (merged.winner, merged.cards, merged.arrows, merged.zones, merged.book)
            }
        }

        let fmtFrac = ISO8601DateFormatter()
        fmtFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fmtPlain = ISO8601DateFormatter()
        fmtPlain.formatOptions = [.withInternetDateTime]
        func parseDate(_ raw: Any?) -> Date? {
            guard let s = raw as? String, !s.isEmpty else { return nil }
            return fmtFrac.date(from: s) ?? fmtPlain.date(from: s)
        }

        var imported = 0
        for row in rows {
            guard let uid = row["id"] as? String, !uid.isEmpty else { continue }
            let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let summary = row["summary"] as? String ?? ""
            let cardsJSON = row["cards_json"] as? String ?? "[]"
            let arrowsJSON = row["arrows_json"] as? String ?? "[]"
            let zonesJSON = row["zones_json"] as? String ?? "[]"
            let book = (row["book"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let createdAt = parseDate(row["created_at"]) ?? .now
            let updatedAt = parseDate(row["updated_at"]) ?? createdAt
            let deletedAt = parseDate(row["deleted_at"])

            if let current = currentByUID[uid] {
                let incomingCards = decodeCards(cardsJSON)
                let mergedCards = mergeCards(local: current.cards, incoming: incomingCards, additiveOnly: true)
                let incomingArrows = decodeArrows(arrowsJSON)
                let mergedArrows = mergeArrows(local: current.arrows, incoming: incomingArrows, additiveOnly: true)
                // Zones and the book too (lane study-board-zones): a row whose only news is a zone or
                // the board's book still adds a version row, never overwriting what is here.
                let mergedZones = mergeZones(local: current.zones, incoming: decodeZones(zonesJSON), additiveOnly: true)
                let mergedBook = current.book.isEmpty ? book : current.book
                if mergedCards.count > current.cards.count || mergedArrows.count > current.arrows.count
                    || mergedZones.count > current.zones.count || mergedBook != current.book {
                    let appended = StudyBoard(
                        uid: uid,
                        versionUID: UUID().uuidString.lowercased(),
                        title: current.winner.title,
                        summary: current.winner.summary,
                        cardsJSON: encode(mergedCards),
                        arrowsJSON: encode(mergedArrows),
                        book: mergedBook,
                        zonesJSON: encode(mergedZones),
                        createdAt: current.winner.createdAt,
                        updatedAt: max(current.winner.updatedAt, updatedAt),
                        deletedAt: current.winner.deletedAt
                    )
                    context.insert(appended)
                    currentByUID[uid] = (appended, mergedCards, mergedArrows, mergedZones, mergedBook)
                    imported += 1
                }
            } else {
                let versionUID = (row["version_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString.lowercased()
                let board = StudyBoard(
                    uid: uid,
                    versionUID: versionUID,
                    title: title,
                    summary: summary,
                    cardsJSON: cardsJSON,
                    arrowsJSON: arrowsJSON,
                    book: book,
                    zonesJSON: zonesJSON,
                    createdAt: createdAt,
                    updatedAt: updatedAt,
                    deletedAt: deletedAt
                )
                context.insert(board)
                currentByUID[uid] = (board, decodeCards(cardsJSON), decodeArrows(arrowsJSON), decodeZones(zonesJSON), book)
                imported += 1
            }
        }
        return imported
    }
}

extension StudyActions {
    private func boardCopies(_ uid: String) -> [StudyBoard] {
        fetch(StudyBoard.self, #Predicate { $0.uid == uid })
    }

    func studyBoards(includeDeleted: Bool = false) -> [StudyBoard] {
        let grouped = Dictionary(grouping: fetch(StudyBoard.self).filter { !$0.uid.isEmpty }, by: \.uid)
        var winners: [StudyBoard] = []
        for (_, copies) in grouped {
            guard let winner = StudyBoards.winnerRow(for: copies) else { continue }
            if includeDeleted || winner.deletedAt == nil {
                winners.append(winner)
            }
        }
        return winners.sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }
    }

    func studyBoard(_ uid: String) -> StudyBoard? {
        guard !uid.isEmpty else { return nil }
        let copies = boardCopies(uid)
        return StudyBoards.winnerRow(for: copies)
    }

    /// Returns the deterministically merged cards across all immutable CloudKit version rows for `board.uid`.
    func boardCards(_ board: StudyBoard, includeDeleted: Bool = false) -> [StudyBoardCard] {
        let copies = boardCopies(board.uid)
        let merged = StudyBoards.mergedRow(for: copies.isEmpty ? [board] : copies)?.cards ?? StudyBoards.decodeCards(board.cardsJSON)
        return merged.filter { includeDeleted || $0.deletedAt == nil }
    }

    /// Returns the deterministically merged arrows across all immutable CloudKit version rows for `board.uid`.
    func boardArrows(_ board: StudyBoard, includeDeleted: Bool = false) -> [StudyBoardArrow] {
        let copies = boardCopies(board.uid)
        let merged = StudyBoards.mergedRow(for: copies.isEmpty ? [board] : copies)?.arrows ?? StudyBoards.decodeArrows(board.arrowsJSON)
        return merged.filter { includeDeleted || $0.deletedAt == nil }
    }

    @discardableResult
    func createStudyBoard(title: String, summary: String = "", book: String = "") throws -> StudyBoard {
        try requireHistoryNow()
        let cleanBook = book.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBook.isEmpty { guard StudyBoards.isBook(cleanBook) else { throw Problem.message("“\(cleanBook)” isn’t a book of the Bible") } }
        // A book's board is titled with the book's name until he names it otherwise.
        let given = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = given.isEmpty ? cleanBook : given
        guard !cleanTitle.isEmpty else { throw Problem.message("Give the study board a title") }
        guard cleanTitle.count <= 160 else { throw Problem.message("Keep a study board title to 160 characters") }
        let board = StudyBoard(title: cleanTitle, summary: summary.trimmingCharacters(in: .whitespacesAndNewlines), book: cleanBook)
        context.insert(board)
        try context.save()
        return board
    }

    /// Appends a NEW immutable `StudyBoard` version row for `board.uid` so CloudKit syncs every device's
    /// edit as an independent record and never overwrites concurrent offline edits on another device.
    @discardableResult
    func updateStudyBoard(_ board: StudyBoard, title: String? = nil, summary: String? = nil,
                          cards: [StudyBoardCard]? = nil, arrows: [StudyBoardArrow]? = nil,
                          zones: [StudyBoardZone]? = nil, book: String? = nil,
                          deletedAt: Date?? = nil) throws -> StudyBoard {
        try requireHistoryNow()
        let copies = boardCopies(board.uid)
        let current = StudyBoards.mergedRow(for: copies.isEmpty ? [board] : copies)
        let base = current?.winner ?? board
        let resolvedTitle: String
        if let title {
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw Problem.message("Give the study board a title") }
            resolvedTitle = clean
        } else {
            resolvedTitle = base.title
        }
        let resolvedSummary = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? base.summary
        let resolvedCards = cards ?? current?.cards ?? StudyBoards.decodeCards(base.cardsJSON)
        let resolvedArrows = arrows ?? current?.arrows ?? StudyBoards.decodeArrows(base.arrowsJSON)

        let baseLiveCards = (current?.cards ?? StudyBoards.decodeCards(base.cardsJSON)).filter { $0.deletedAt == nil }.count
        let liveCards = resolvedCards.filter { $0.deletedAt == nil }.count
        // Two devices that each add near a cap can merge past it: an edit that adds nothing (a move, a size) still
        // goes through, so the board never sticks (lane board-add-verses, the data-safety review).
        guard liveCards <= StudyBoards.maxCardsPerBoard || liveCards <= baseLiveCards else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards")
        }
        let baseLiveArrows = (current?.arrows ?? StudyBoards.decodeArrows(base.arrowsJSON)).filter { $0.deletedAt == nil }.count
        let liveArrows = resolvedArrows.filter { $0.deletedAt == nil }.count
        guard liveArrows <= StudyBoards.maxArrowsPerBoard || liveArrows <= baseLiveArrows else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxArrowsPerBoard) live arrows")
        }

        let resolvedZones = zones ?? current?.zones ?? StudyBoards.decodeZones(base.zonesJSON)
        let currentBook = current?.book ?? base.book
        let resolvedBook: String
        if let book {
            let clean = book.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty || currentBook.isEmpty else { throw Problem.message("A board's book can be changed, never emptied") }
            resolvedBook = clean
        } else {
            resolvedBook = currentBook
        }
        let resolvedDeleted: Date? = deletedAt ?? base.deletedAt
        let nextUpdated = max(Date.now, base.updatedAt.addingTimeInterval(0.001))
        let nextVersion = StudyBoard(
            uid: base.uid,
            versionUID: UUID().uuidString.lowercased(),
            title: resolvedTitle,
            summary: resolvedSummary,
            cardsJSON: StudyBoards.encode(resolvedCards),
            arrowsJSON: StudyBoards.encode(resolvedArrows),
            book: resolvedBook,
            zonesJSON: StudyBoards.encode(resolvedZones),
            createdAt: base.createdAt,
            updatedAt: nextUpdated,
            deletedAt: resolvedDeleted
        )
        context.insert(nextVersion)
        try context.save()
        return nextVersion
    }

    @discardableResult
    func addStudyBoardCard(_ board: StudyBoard, card: StudyBoardCard) throws -> StudyBoardCard {
        var allCards = boardCards(board, includeDeleted: true)
        guard allCards.filter({ $0.deletedAt == nil }).count < StudyBoards.maxCardsPerBoard else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards")
        }
        var stamped = card
        stamped.updatedAt = .now
        stamped.deletedAt = nil
        allCards.append(stamped)
        try updateStudyBoard(board, cards: allCards)
        return stamped
    }

    /// Sizes a card by its corner grip or Claude's op (lane board-card-grip): its width only, about its centre, so
    /// it stays in its zone (zones carry the cards whose centre they hold) and its place is untouched. One version
    /// row; nothing written when the width is already that (a tap on the grip writes nothing).
    func resizeStudyBoardCard(_ board: StudyBoard, cardID: String, width: Double) throws {
        guard width.isFinite, StudyBoards.cardWidths.contains(width) else {
            throw Problem.message("A card is \(Int(StudyBoards.cardWidths.lowerBound)) to \(Int(StudyBoards.cardWidths.upperBound)) wide; \(Int(StudyBoards.cardBase)) is the usual size")
        }
        var allCards = boardCards(board, includeDeleted: true)
        guard let idx = allCards.firstIndex(where: { $0.id == cardID && $0.deletedAt == nil }) else {
            throw Problem.message("That card isn’t on this study board")
        }
        guard allCards[idx].width != width else { return }
        allCards[idx].width = width
        allCards[idx].updatedAt = StudyBoards.later(than: allCards[idx].updatedAt)
        try updateStudyBoard(board, cards: allCards)
    }

    func moveStudyBoardCard(_ board: StudyBoard, cardID: String, x: Double, y: Double) throws {
        var allCards = boardCards(board, includeDeleted: true)
        guard let idx = allCards.firstIndex(where: { $0.id == cardID && $0.deletedAt == nil }) else {
            throw Problem.message("That card isn’t on this study board")
        }
        allCards[idx].x = x
        allCards[idx].y = y
        allCards[idx].updatedAt = StudyBoards.later(than: allCards[idx].updatedAt)
        try updateStudyBoard(board, cards: allCards)
    }

    /// Connects two live cards on a Study Board with a directional arrow. Validates capacity limits BEFORE
    /// creating any synced `PassageLink` so a rejected connection never leaves side effects behind.
    @discardableResult
    func connectStudyBoardCards(_ board: StudyBoard, from fromID: String, to toID: String, label: String = "") throws -> StudyBoardArrow {
        try requireHistoryNow()
        guard fromID != toID else { throw Problem.message("Connect two different cards") }
        let liveCards = boardCards(board, includeDeleted: false)
        guard liveCards.count <= StudyBoards.maxCardsPerBoard else {
            throw Problem.message("Remove extra cards first: this board has \(liveCards.count) live cards (limit \(StudyBoards.maxCardsPerBoard))")
        }
        guard let fromCard = liveCards.first(where: { $0.id == fromID }),
              let toCard = liveCards.first(where: { $0.id == toID }) else {
            throw Problem.message("Both cards must be live on this board")
        }

        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanLabel.count <= 2000 else { throw Problem.message("Keep a connection label to 2,000 characters") }

        var allArrows = boardArrows(board, includeDeleted: true)
        let existingIdx = allArrows.firstIndex(where: { $0.fromCardID == fromID && $0.toCardID == toID })
        let willAddLiveArrow = existingIdx == nil || allArrows[existingIdx!].deletedAt != nil
        let prospectiveArrowCount = allArrows.filter { $0.deletedAt == nil }.count + (willAddLiveArrow ? 1 : 0)
        guard prospectiveArrowCount <= StudyBoards.maxArrowsPerBoard else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxArrowsPerBoard) live arrows")
        }

        var linkUID: String? = nil
        if let p1 = fromCard.dailyPassage, let p2 = toCard.dailyPassage, p1 != p2 {
            let created = try link(p1, to: p2, note: cleanLabel.isEmpty ? "Linked on board “\(board.title)”" : cleanLabel)
            linkUID = created.uid
        }

        if let existingIdx {
            allArrows[existingIdx].label = cleanLabel
            allArrows[existingIdx].deletedAt = nil
            allArrows[existingIdx].removedByCardID = nil
            allArrows[existingIdx].updatedAt = .now
            if let linkUID { allArrows[existingIdx].passageLinkUID = linkUID }
            try updateStudyBoard(board, arrows: allArrows)
            return allArrows[existingIdx]
        }

        let arrow = StudyBoardArrow(
            fromCardID: fromID,
            toCardID: toID,
            label: cleanLabel,
            passageLinkUID: linkUID,
            updatedAt: .now,
            deletedAt: nil,
            removedByCardID: nil
        )
        allArrows.append(arrow)
        try updateStudyBoard(board, arrows: allArrows)
        return arrow
    }

    /// Non-destructive soft removal (tombstone): preserves the card's writing and marks ONLY currently-live
    /// incident arrows with `removedByCardID = cardID` so independently removed arrows stay removed on restore.
    func removeStudyBoardCard(_ board: StudyBoard, cardID: String) throws {
        var allCards = boardCards(board, includeDeleted: true)
        guard let idx = allCards.firstIndex(where: { $0.id == cardID }) else {
            throw Problem.message("Card not found on this board")
        }
        let now = StudyBoards.later(than: allCards[idx].updatedAt)
        allCards[idx].deletedAt = now
        allCards[idx].updatedAt = now
        var allArrows = boardArrows(board, includeDeleted: true)
        for i in allArrows.indices where (allArrows[i].fromCardID == cardID || allArrows[i].toCardID == cardID) && allArrows[i].deletedAt == nil {
            allArrows[i].deletedAt = now
            allArrows[i].removedByCardID = cardID
            allArrows[i].updatedAt = now
        }
        try updateStudyBoard(board, cards: allCards, arrows: allArrows)
    }

    /// Restores a previously removed card and ONLY arrows that were cascaded into removal by removing this card.
    func restoreStudyBoardCard(_ board: StudyBoard, cardID: String) throws {
        var allCards = boardCards(board, includeDeleted: true)
        guard let idx = allCards.firstIndex(where: { $0.id == cardID }) else {
            throw Problem.message("Removed card not found on this board")
        }
        if allCards[idx].deletedAt != nil {
            let liveCardsCount = allCards.filter { $0.deletedAt == nil }.count
            guard liveCardsCount < StudyBoards.maxCardsPerBoard else {
                throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards")
            }
        }
        let now = StudyBoards.later(than: allCards[idx].updatedAt)
        allCards[idx].deletedAt = nil
        allCards[idx].updatedAt = now
        // A live zone is an arrow's end as a live card is (lane study-board-zones, review item 5).
        let liveIDs = Set(allCards.filter { $0.deletedAt == nil }.map(\.id)).union(liveZoneIDs(board))
        var allArrows = boardArrows(board, includeDeleted: true)
        let toRestoreIndices = allArrows.indices.filter { i in
            allArrows[i].deletedAt != nil
                && allArrows[i].removedByCardID != nil
                && liveIDs.contains(allArrows[i].fromCardID)
                && liveIDs.contains(allArrows[i].toCardID)
        }
        let liveArrowCount = allArrows.filter { $0.deletedAt == nil }.count
        guard liveArrowCount + toRestoreIndices.count <= StudyBoards.maxArrowsPerBoard else {
            throw Problem.message("Restoring this card would exceed \(StudyBoards.maxArrowsPerBoard) live arrows")
        }
        for i in toRestoreIndices {
            allArrows[i].deletedAt = nil
            allArrows[i].removedByCardID = nil
            allArrows[i].updatedAt = now
        }
        try updateStudyBoard(board, cards: allCards, arrows: allArrows)
    }

    /// Non-destructive soft removal (tombstone) of an arrow. Clears `removedByCardID` so restoring
    /// an endpoint card later will never silently revive this explicitly removed arrow.
    func removeStudyBoardArrow(_ board: StudyBoard, arrowID: String) throws {
        var allArrows = boardArrows(board, includeDeleted: true)
        guard let idx = allArrows.firstIndex(where: { $0.id == arrowID }) else {
            throw Problem.message("Arrow not found on this board")
        }
        allArrows[idx].deletedAt = .now
        allArrows[idx].removedByCardID = nil
        allArrows[idx].updatedAt = .now
        try updateStudyBoard(board, arrows: allArrows)
    }

    /// Restores a previously removed arrow when both of its endpoint cards are live.
    func restoreStudyBoardArrow(_ board: StudyBoard, arrowID: String) throws {
        let liveIDs = Set(boardCards(board, includeDeleted: false).map(\.id)).union(liveZoneIDs(board))
        var allArrows = boardArrows(board, includeDeleted: true)
        guard let idx = allArrows.firstIndex(where: { $0.id == arrowID }) else {
            throw Problem.message("Removed arrow not found on this board")
        }
        guard liveIDs.contains(allArrows[idx].fromCardID), liveIDs.contains(allArrows[idx].toCardID) else {
            throw Problem.message("Restore both of its ends before restoring this arrow")
        }
        if allArrows[idx].deletedAt != nil {
            let liveCount = allArrows.filter { $0.deletedAt == nil }.count
            guard liveCount < StudyBoards.maxArrowsPerBoard else {
                throw Problem.message("A study board holds at most \(StudyBoards.maxArrowsPerBoard) live arrows")
            }
        }
        allArrows[idx].deletedAt = nil
        allArrows[idx].removedByCardID = nil
        allArrows[idx].updatedAt = .now
        try updateStudyBoard(board, arrows: allArrows)
    }

    /// Soft-deletes a study board via an immutable tombstone version row (never hard-deletes).
    func trashStudyBoard(_ board: StudyBoard) throws {
        try updateStudyBoard(board, deletedAt: .some(.now))
    }
}
