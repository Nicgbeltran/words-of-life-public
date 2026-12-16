import CoreGraphics
import Foundation
import SwiftData

// Lane study-board-zones (docs/lanes/study-board-zones.md): a book's Study Board holds zones he makes
// before writing, each a leaf of kind "zone" with its own pages, and the board's open area ("Book
// notes"), a leaf of kind "board". The zone's place on the board is in the board's version rows
// (`zonesJSON`, merged per zone); its name, chapters and removal are on its leaf only.

/// Where a zone is on its board, in board units (one unit is one unit of the zone's page: a zone 800
/// wide has a page 800 wide). `id` is its leaf's uid. Merged per id across version rows, the newest
/// `updatedAt` winning, like cards.
struct StudyBoardZone: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Its order among overlapping zones: higher is on top, and takes a stroke begun where both are.
    var z: Double = 0
    var updatedAt: Date = .now

    init(id: String, x: Double, y: Double, width: Double, height: Double, z: Double = 0, updatedAt: Date = .now) {
        self.id = id; self.x = x; self.y = y; self.width = width; self.height = height; self.z = z; self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case id, x, y, width, height, z, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        x = try c.decode(Double.self, forKey: .x); y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width); height = try c.decode(Double.self, forKey: .height)
        z = try c.decodeIfPresent(Double.self, forKey: .z) ?? 0
        // As cards store it (seconds since 2001), or as an archive or Python writes it (ISO 8601).
        if let seconds = try? c.decode(Double.self, forKey: .updatedAt) {
            updatedAt = Date(timeIntervalSinceReferenceDate: seconds)
        } else if let text = try? c.decode(String.self, forKey: .updatedAt), let date = StudyBoards.isoDate(text) {
            updatedAt = date
        } else {
            updatedAt = .distantPast
        }
    }

    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension StudyBoards {
    static let resourcePrefix = "board:"
    static let zoneKind = "zone"
    static let openAreaKind = "board"
    /// The board sheet, in units: the most a page is (6000 by 24,000), from the start, never grown.
    static let sheet = CGSize(width: DrawingFormat.maxWidth, height: DrawingFormat.maxHeight)

    static func resource(_ board: String) -> String { resourcePrefix + board }

    /// The open area's leaf: one uid per board, worked out from it as the sermon leaf's is, so two
    /// devices that each start writing there make one leaf.
    static func openAreaUID(_ board: String) -> String { "leaf/" + WritingRule.contentUID(["study-board-open-area", board]) }

    /// What the open area is called: the board's book filled in ("Matthew · Book notes"), or "Board
    /// notes" on a board of no book (the author, 2026-11-30).
    static func openAreaName(book: String) -> String { book.isEmpty ? "Board notes" : book + " · Book notes" }

    static func isoDate(_ text: String) -> Date? {
        let frac = ISO8601DateFormatter(); frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter(); plain.formatOptions = [.withInternetDateTime]
        return frac.date(from: text) ?? plain.date(from: text)
    }

    static func decodeZones(_ json: String) -> [StudyBoardZone] {
        guard let data = json.data(using: .utf8), let zones = try? JSONDecoder().decode([StudyBoardZone].self, from: data) else { return [] }
        return zones
    }

    /// Merges zones by id, as `mergeCards` does: newest `updatedAt` wins per zone; with `additiveOnly`,
    /// a zone already here is never overwritten.
    nonisolated static func mergeZones(local: [StudyBoardZone], incoming: [StudyBoardZone], additiveOnly: Bool = false) -> [StudyBoardZone] {
        var order: [String] = [], byID: [String: StudyBoardZone] = [:]
        for z in local {
            if byID[z.id] == nil { order.append(z.id) }
            byID[z.id] = z
        }
        for z in incoming {
            if let existing = byID[z.id] {
                if !additiveOnly && z.updatedAt > existing.updatedAt { byID[z.id] = z }
            } else {
                order.append(z.id); byID[z.id] = z
            }
        }
        return order.compactMap { byID[$0] }
    }

    // MARK: Books and chapters

    /// Each book of the Bible and its number of chapters (the NASB95's).
    static let chapterCounts: [String: Int] = {
        let counts = [50, 40, 27, 36, 34, 24, 21, 4, 31, 24, 22, 25, 29, 36, 10, 13, 10, 42, 150, 31, 12, 8, 66, 52, 5, 48, 12, 14, 3, 9,
                      1, 4, 7, 3, 3, 3, 2, 14, 4, 28, 16, 24, 21, 28, 16, 16, 13, 6, 6, 4, 4, 5, 3, 6, 4, 3, 1, 13, 5, 5, 3, 5, 1, 1, 1, 22]
        return Dictionary(uniqueKeysWithValues: zip(LinksOut.books, counts))
    }()

    static func isBook(_ book: String) -> Bool { chapterCounts[book] != nil }

    /// The book a board's title names by itself ("ephesians"), never one among other words ("Justification in Romans").
    static func bookNamed(_ title: String) -> String? {
        let said = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return said.isEmpty ? nil : chapterCounts.keys.first { $0.caseInsensitiveCompare(said) == .orderedSame }
    }

    static func decodeChapters(_ json: String) -> [Int] {
        (try? JSONDecoder().decode([Int].self, from: Data(json.utf8))) ?? []
    }

    static func encodeChapters(_ chapters: [Int]) -> String {
        "[" + chapters.map(String.init).joined(separator: ",") + "]"
    }

    /// Chapters as he writes them: one ("5"), a range ("5-7", "5–7") or picked ("5, 7, 9"; "13, 15, 18"),
    /// or mixed ("1-3, 7"); sorted, each once, all in the book.
    static func parseChapters(_ text: String, book: String) throws -> [Int] {
        guard let count = chapterCounts[book] else { throw StudyActions.Problem.message("Give the board a book to make zones") }
        var picked = Set<Int>()
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let bits = part.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
                .split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
            guard (1...2).contains(bits.count), let low = Int(bits[0]), let high = Int(bits.last!), low >= 1, high >= low else {
                throw StudyActions.Problem.message("Chapters are a number, a range or a list: “5”, “5–7”, “5, 7, 9”")
            }
            guard high <= count else { throw StudyActions.Problem.message("\(book) has \(count) chapters") }
            picked.formUnion(low...high)
        }
        guard !picked.isEmpty else { throw StudyActions.Problem.message("Give the zone its chapters") }
        return picked.sorted()
    }

    static func checkedChapters(_ chapters: [Int], book: String) throws -> [Int] {
        guard let count = chapterCounts[book] else { throw StudyActions.Problem.message("Give the board a book to make zones") }
        let clean = Array(Set(chapters)).sorted()
        guard !clean.isEmpty else { throw StudyActions.Problem.message("Give the zone its chapters") }
        guard clean.allSatisfy({ (1...count).contains($0) }) else { throw StudyActions.Problem.message("\(book) has \(count) chapters") }
        return clean
    }

    /// Chapters as the board shows them: "5–7", "5, 7, 9", "1–3, 7".
    static func chaptersLabel(_ chapters: [Int]) -> String {
        var runs: [(Int, Int)] = []
        for c in chapters.sorted() {
            if let last = runs.last, c == last.1 + 1 { runs[runs.count - 1].1 = c } else { runs.append((c, c)) }
        }
        return runs.map { $0.0 == $0.1 ? String($0.0) : "\($0.0)–\($0.1)" }.joined(separator: ", ")
    }

    /// A zone's frame checked: its size a zone page's (200–6000 by 100–24,000) and wholly on the sheet.
    /// Never clamped: a frame that doesn't fit is refused with what's wrong.
    static func checkedFrame(x: Double, y: Double, width: Double, height: Double) throws -> CGRect {
        guard [x, y, width, height].allSatisfy(\.isFinite) else { throw StudyActions.Problem.message("A zone's place must be a number") }
        guard Double(DrawingFormat.zoneWidths.lowerBound)...Double(DrawingFormat.zoneWidths.upperBound) ~= width,
              Double(DrawingFormat.zoneHeights.lowerBound)...Double(DrawingFormat.zoneHeights.upperBound) ~= height else {
            throw StudyActions.Problem.message("A zone is 200–6000 wide and 100–24,000 tall")
        }
        guard x >= 0, y >= 0, x + width <= sheet.width, y + height <= sheet.height else {
            throw StudyActions.Problem.message("A zone stays on the board (6000 by 24,000)")
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Which zone a point on the board falls in: the topmost (highest `z`, then the later one) that has
    /// its leaf here and live. Nil: the open area. A zone whose leaf hasn't arrived (sync order) takes
    /// nothing (the pitch's rabbit hole: an empty outline until its leaf arrives).
    static func zone(at point: CGPoint, among zones: [StudyBoardZone], live: Set<String>) -> StudyBoardZone? {
        zones.enumerated().filter { live.contains($0.element.id) && $0.element.frame.contains(point) }
            .max { ($0.element.z, $0.offset) < ($1.element.z, $1.offset) }?.element
    }
}

extension StudyActions {
    /// A board as its version rows give it, merged (book, zones, cards, arrows).
    func mergedBoard(_ board: StudyBoard) -> StudyBoards.Merged? {
        let uid = board.uid
        let copies = fetch(StudyBoard.self, #Predicate { $0.uid == uid })
        return StudyBoards.mergedRow(for: copies.isEmpty ? [board] : copies)
    }

    /// The board's book: the newest non-empty one across its rows, without decoding cards/arrows/zones JSON.
    func boardBook(_ board: StudyBoard) -> String {
        let uid = board.uid
        let copies = fetch(StudyBoard.self, #Predicate { $0.uid == uid })
        return StudyBoards.book(for: copies.isEmpty ? [board] : copies) ?? board.book
    }

    /// Every leaf of a board (its zones and its open area), removed ones too.
    func boardLeaves(_ board: StudyBoard) -> [WritingLeaf] {
        let resource = StudyBoards.resource(board.uid)
        return WritingLeaves.resolved(fetch(WritingLeaf.self, #Predicate { $0.resource == resource })).filter(WritingLeaves.onBoard)
    }

    /// The board's zones with their places, in the board's order. `leaf` nil: its place came before its
    /// leaf (sync order) and it takes no ink. With `removed`, the removed ones instead.
    func boardZones(_ board: StudyBoard, removed: Bool = false) -> [(place: StudyBoardZone, leaf: WritingLeaf?)] {
        let leaves = Dictionary(boardLeaves(board).filter { $0.kind == StudyBoards.zoneKind }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let places = mergedBoard(board)?.zones ?? StudyBoards.decodeZones(board.zonesJSON)
        return places.compactMap { place in
            let leaf = leaves[place.id]
            if removed { return leaf?.removedAt != nil ? (place, leaf) : nil }
            return leaf?.removedAt != nil ? nil : (place, leaf)
        }
    }

    /// The live zone leaves' uids, as the touch-down rule and Connect count them.
    func liveZoneIDs(_ board: StudyBoard) -> Set<String> { Set(boardZones(board).compactMap { $0.leaf?.uid }) }

    func zoneChapters(_ leaf: WritingLeaf) -> [Int] { StudyBoards.decodeChapters(leaf.chaptersJSON) }

    /// The open area's leaf, made the first time it is written on (never before).
    @discardableResult func openAreaLeaf(_ board: StudyBoard, saving: Bool = true) throws -> WritingLeaf {
        try requireHistoryNow()
        let uid = StudyBoards.openAreaUID(board.uid)
        if let existing = leaf(uid) { return existing }
        // Named as the box's head and the notes column say it ("Matthew · Book notes"), not "Matthew 0:0".
        let leaf = WritingLeaf(uid: uid, anchor: boardAnchor(board, book: boardBook(board), chapter: 0),
                               title: StudyBoards.openAreaName(book: boardBook(board)), device: device)
        leaf.kind = StudyBoards.openAreaKind
        leaf.boardUID = board.uid
        context.insert(leaf); keepHistoryField(leaf.uid, historyField(leaf), at: leaf.createdAt); log("board-open-area", uid, board.title)
        if saving { try context.save() }
        return leaf
    }

    private func boardAnchor(_ board: StudyBoard, book: String, chapter: Int) -> Anchor {
        Anchor(resource: StudyBoards.resource(board.uid), book: book, chapter: chapter, start: 0, end: 0, sourceHash: "", quote: "",
               startOffset: 0, endOffset: 0)
    }

    /// Makes a zone (Set Up Zones' drag, or Claude's `studyBoardZone`): its leaf, with its name and
    /// chapters, and its place in a new version row of the board, in one save. A board of no book has no
    /// zones.
    @discardableResult
    func addBoardZone(_ board: StudyBoard, title: String, chapters: [Int], x: Double, y: Double, width: Double, height: Double,
                      uid: String = UUID().uuidString.lowercased()) throws -> WritingLeaf {
        try requireHistoryNow()
        guard board.deletedAt == nil else { throw Problem.message("Restore the board before making zones on it") }
        guard !boardBook(board).isEmpty else { throw Problem.message("Give the board a book to make zones") }
        _ = try StudyBoards.checkedChapters(chapters, book: boardBook(board))
        let frame = try StudyBoards.checkedFrame(x: x, y: y, width: width, height: height)
        let leaf = try insertZoneLeaf(board, title: title, chapters: chapters, uid: uid)
        var zones = mergedBoard(board)?.zones ?? []
        let top = (zones.map(\.z).max() ?? -1) + 1
        zones.append(StudyBoardZone(id: uid, x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, z: top))
        try updateStudyBoard(board, zones: zones)
        FeatureUse.count(.boardZoneAdd)  // a zone made by him; Claude's op counts as Claude's
        return leaf
    }

    /// A zone's leaf, checked and inserted with its history and log line, unsaved: its place goes into the board's
    /// next version row, whose save saves both (`addBoardZone`; a Return of the Pin field, lane board-add-verses).
    func insertZoneLeaf(_ board: StudyBoard, title: String, chapters: [Int], uid: String) throws -> WritingLeaf {
        try requireHistoryNow()
        guard board.deletedAt == nil else { throw Problem.message("Restore the board before making zones on it") }
        let book = boardBook(board)
        guard !book.isEmpty else { throw Problem.message("Give the board a book to make zones") }
        let clean = try StudyBoards.checkedChapters(chapters, book: book)
        guard leaf(uid) == nil else { throw Problem.message("That zone is already made") }
        let name = try Self.checkedTitle(title)
        let leaf = WritingLeaf(uid: uid, anchor: boardAnchor(board, book: book, chapter: clean[0]), title: name, device: device)
        leaf.kind = StudyBoards.zoneKind
        leaf.boardUID = board.uid
        leaf.chaptersJSON = StudyBoards.encodeChapters(clean)
        context.insert(leaf); keepHistoryField(leaf.uid, historyField(leaf), at: leaf.createdAt)
        log("board-zone-added", uid, "\(book) \(StudyBoards.chaptersLabel(clean))")
        return leaf
    }

    func renameBoardZone(_ leaf: WritingLeaf, _ title: String) throws {
        guard leaf.kind == StudyBoards.zoneKind else { throw Problem.message("That isn't a zone") }
        try retitle(leaf, title)
    }

    func setBoardZoneChapters(_ leaf: WritingLeaf, _ chapters: [Int]) throws {
        try requireHistoryNow()
        guard leaf.kind == StudyBoards.zoneKind, let boardUID = leaf.boardUID, let board = studyBoard(boardUID) else { throw Problem.message("That isn't a zone") }
        let clean = try StudyBoards.checkedChapters(chapters, book: boardBook(board))
        keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
        leaf.chaptersJSON = StudyBoards.encodeChapters(clean); leaf.chapter = clean[0]; leaf.book = boardBook(board); leaf.updatedAt = .now
        keepHistoryField(leaf.uid, historyField(leaf)); log("board-zone-chapters", leaf.uid, StudyBoards.chaptersLabel(clean)); try context.save()
    }

    /// Moves or sizes a zone (its place only: its ink is in its own units and moves with it; sizing
    /// never touches a point). `raise` puts it on top of the others.
    func placeBoardZone(_ board: StudyBoard, zone id: String, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil,
                        raise: Bool = false) throws {
        var zones = mergedBoard(board)?.zones ?? []
        guard let i = zones.firstIndex(where: { $0.id == id }), leaf(id)?.removedAt == nil else { throw Problem.message("That zone isn't on this board") }
        let z = zones[i]
        let frame = try StudyBoards.checkedFrame(x: x ?? z.x, y: y ?? z.y, width: width ?? z.width, height: height ?? z.height)
        zones[i].x = frame.minX; zones[i].y = frame.minY; zones[i].width = frame.width; zones[i].height = frame.height
        if raise { zones[i].z = (zones.map(\.z).max() ?? 0) + 1 }
        zones[i].updatedAt = max(Date.now, z.updatedAt.addingTimeInterval(0.001))
        try updateStudyBoard(board, zones: zones)
    }

    /// Remove Zone: tombstones its leaf (its pages and ink stay), and the arrows ending on it as removing
    /// a card does (`removedByCardID`). Restore brings both back. Nothing is deleted for good.
    func removeBoardZone(_ board: StudyBoard, zone leaf: WritingLeaf, restore: Bool = false) throws {
        guard leaf.kind == StudyBoards.zoneKind, leaf.boardUID == board.uid else { throw Problem.message("That zone isn't on this board") }
        try requireHistoryNow()
        let now = Date.now
        var arrows = boardArrows(board, includeDeleted: true), changed = false
        if restore {
            keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
            leaf.removedAt = nil; leaf.updatedAt = now
            keepHistoryField(leaf.uid, historyField(leaf)); log("board-zone-restored", leaf.uid, leaf.title)
            let live = Set(boardCards(board).map(\.id)).union(liveZoneIDs(board))
            for i in arrows.indices where arrows[i].deletedAt != nil && arrows[i].removedByCardID == leaf.uid
                && live.contains(arrows[i].fromCardID) && live.contains(arrows[i].toCardID) {
                arrows[i].deletedAt = nil; arrows[i].removedByCardID = nil; arrows[i].updatedAt = now; changed = true
            }
        } else {
            keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
            leaf.removedAt = now; leaf.updatedAt = now
            keepHistoryField(leaf.uid, historyField(leaf)); log("board-zone-removed", leaf.uid, leaf.title)
            for i in arrows.indices where (arrows[i].fromCardID == leaf.uid || arrows[i].toCardID == leaf.uid) && arrows[i].deletedAt == nil {
                arrows[i].deletedAt = now; arrows[i].removedByCardID = leaf.uid; arrows[i].updatedAt = now; changed = true
            }
        }
        if changed { try updateStudyBoard(board, arrows: arrows) } else { try context.save() }
    }

    func renameStudyBoard(_ board: StudyBoard, title: String) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count <= 160 else { throw Problem.message("Keep a study board title to 160 characters") }
        try updateStudyBoard(board, title: clean)
    }

    /// Board › Book…: changes the board's book (never empties it). Its zones' and open area's leaves
    /// take the new book; a zone's chapters past the new book's last are refused first.
    func setStudyBoardBook(_ board: StudyBoard, book: String) throws {
        try requireHistoryNow()
        let clean = book.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw Problem.message("A board's book can be changed, never emptied") }
        guard let count = StudyBoards.chapterCounts[clean] else { throw Problem.message("“\(clean)” isn’t a book of the Bible") }
        let leaves = boardLeaves(board)
        for leaf in leaves where leaf.kind == StudyBoards.zoneKind && leaf.removedAt == nil && zoneChapters(leaf).contains(where: { $0 > count }) {
            throw Problem.message("The zone “\(leaf.title)” has chapters past \(clean)'s \(count); change them first")
        }
        for leaf in leaves where leaf.book != clean {
            keepHistoryField(leaf.uid, historyField(leaf), baseline: true)
            leaf.book = clean; leaf.updatedAt = .now
            keepHistoryField(leaf.uid, historyField(leaf))
        }
        try updateStudyBoard(board, book: clean)
    }
}
