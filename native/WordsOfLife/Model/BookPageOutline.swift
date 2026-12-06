import Foundation
import SwiftData

// A book's outline, his own (lane w1-bookpage, docs/lanes/w1-bookpage.md; newcomer audit § 5.4, § 5.5):
// outline paragraphs, each starting at a verse and running to the next, titled by him (NASB95's section
// heading there, muted, until he does); divisions grouping them; the book's purpose in one line; key
// verses; and which of his layouts is the book's. Kept as append-only versions: every change is a new
// `BookOutlineEntry` row, a removal (Join, Ungroup, Remove key verse) is a version with `removed`, and
// the newest version of each item is what shows. Nothing is overwritten in place or deleted for good,
// so two devices never lose each other's titles: the older stays as an earlier title.

/// One version of one item of a book's outline. CloudKit-safe: every attribute defaulted or optional,
/// no unique constraint, no relationships (items by `entryID`, layouts by uid), typed text encrypted.
@Model
final class BookOutlineEntry {
    /// This version's own id.
    var uid: String = ""
    /// The item it is a version of: "Romans|paragraph|1|18", "Romans|division|<uuid>", "Romans|purpose",
    /// "Romans|key|8|28|8|30", "Romans|layout".
    var entryID: String = ""
    var book: String = ""
    /// paragraph, division, purpose, key or layout.
    var kind: String = ""
    var chapter: Int = 0
    var verse: Int = 0
    var endChapter: Int?
    var endVerse: Int?
    /// A paragraph title, a division's title, the purpose; "" for none (a paragraph then shows NASB95's heading).
    @Attribute(.allowsCloudEncryption) var text: String = ""
    /// The layout (StudyArrangement uid) the book's layout points to.
    var layoutUID: String?
    var removed: Bool = false
    /// The version this one was typed against (a stale one keeps both: the older is an earlier title).
    var basedOn: String?
    var deviceID: String = ""
    var byClaude: Bool = false
    var createdAt: Date = Date.now

    init(_ v: BookOutline.Version) {
        uid = v.uid
        entryID = v.entryID
        book = v.book
        kind = v.kind.rawValue
        chapter = v.start.chapter
        verse = v.start.verse
        endChapter = v.end?.chapter
        endVerse = v.end?.verse
        text = v.text
        layoutUID = v.layoutUID
        removed = v.removed
        basedOn = v.basedOn
        deviceID = v.deviceID
        byClaude = v.byClaude
        createdAt = v.createdAt
    }

    /// A Sendable copy, for the pure logic and the chart's PDF on a worker.
    var value: BookOutline.Version {
        BookOutline.Version(uid: uid, entryID: entryID, book: book, kind: BookOutline.Kind(rawValue: kind) ?? .paragraph,
                            start: BookPlace(chapter: chapter, verse: verse),
                            end: endChapter.flatMap { c in endVerse.map { BookPlace(chapter: c, verse: $0) } },
                            text: text, layoutUID: layoutUID, removed: removed, basedOn: basedOn, deviceID: deviceID,
                            byClaude: byClaude, createdAt: createdAt)
    }
}

/// A verse in a book: chapter and verse, in Bible order.
struct BookPlace: Hashable, Comparable, Sendable, Codable {
    var chapter: Int
    var verse: Int
    static func < (a: BookPlace, b: BookPlace) -> Bool { (a.chapter, a.verse) < (b.chapter, b.verse) }
    /// "3:21".
    var label: String { "\(chapter):\(verse)" }
}

enum BookOutline {
    enum Kind: String, Sendable, CaseIterable {
        case paragraph, division, purpose, key, layout
    }

    struct Version: Hashable, Sendable {
        var uid: String = UUID().uuidString.lowercased()
        var entryID: String
        var book: String
        var kind: Kind
        var start: BookPlace
        var end: BookPlace?
        var text: String = ""
        var layoutUID: String?
        var removed = false
        var basedOn: String?
        var deviceID: String = ""
        var byClaude = false
        var createdAt: Date = .now
    }

    // MARK: Item ids

    static func paragraphID(_ book: String, _ at: BookPlace) -> String { "\(book)|paragraph|\(at.chapter)|\(at.verse)" }
    static func divisionID(_ book: String, _ id: String = UUID().uuidString.lowercased()) -> String { "\(book)|division|\(id)" }
    static func purposeID(_ book: String) -> String { "\(book)|purpose" }
    static func keyID(_ book: String, _ from: BookPlace, _ to: BookPlace) -> String {
        "\(book)|key|\(from.chapter)|\(from.verse)|\(to.chapter)|\(to.verse)"
    }
    static func layoutID(_ book: String) -> String { "\(book)|layout" }

    /// The newest version of each item: the latest `createdAt`, a tie settled by `uid`, so every
    /// device resolves the same versions the same way.
    static func resolve(_ versions: [Version]) -> [String: Version] {
        var newest: [String: Version] = [:]
        for v in versions {
            if let known = newest[v.entryID], !isNewer(v, than: known) { continue }
            newest[v.entryID] = v
        }
        return newest
    }

    static func isNewer(_ a: Version, than b: Version) -> Bool {
        a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.uid > b.uid
    }

    /// Every title an item had before its newest, newest first, each once (Earlier Titles).
    static func earlierTitles(_ entryID: String, in versions: [Version]) -> [String] {
        let mine = versions.filter { $0.entryID == entryID }.sorted { isNewer($0, than: $1) }
        guard let newest = mine.first else { return [] }
        var seen: Set<String> = [newest.text], out: [String] = []
        for v in mine.dropFirst() where !v.text.isEmpty && seen.insert(v.text).inserted { out.append(v.text) }
        return out
    }

    /// The last title an item had (what Restore and Split Here bring back). A removal carries the
    /// title it had, and a title typed on an item removed meanwhile (a stale field, another device) is
    /// a removed version with that title, so the newest non-empty title of any version is the one kept.
    static func lastKeptText(_ entryID: String, in versions: [Version]) -> String {
        versions.filter { $0.entryID == entryID && !$0.text.isEmpty }.max { isNewer($1, than: $0) }?.text ?? ""
    }

    // MARK: The outline as it stands

    struct Paragraph: Hashable, Identifiable, Sendable {
        var start: BookPlace
        var end: BookPlace
        /// His title ("" for none).
        var title: String
        /// NASB95's section heading at its start, if any.
        var heading: String?
        var entryID: String
        /// The newest version's uid, when he has one (what an edit is based on).
        var version: String?
        var byClaude = false
        var id: String { entryID }
        /// What it's called: his title, else NASB95's heading, else "".
        var shown: String { title.isEmpty ? (heading ?? "") : title }
        var isHis: Bool { !title.isEmpty }
        /// "1:18–3:20", "2:1–16".
        var range: String {
            start.chapter == end.chapter
                ? (start.verse == end.verse ? "\(start.chapter):\(start.verse)" : "\(start.chapter):\(start.verse)–\(end.verse)")
                : "\(start.label)–\(end.label)"
        }
    }

    struct Division: Hashable, Identifiable, Sendable {
        var entryID: String
        var start: BookPlace
        var end: BookPlace
        var title: String
        var version: String
        /// Indexes of its paragraphs.
        var paragraphs: Range<Int>
        var id: String { entryID }
    }

    struct KeyVerse: Hashable, Identifiable, Sendable {
        var from: BookPlace
        var to: BookPlace
        var entryID: String
        var id: String { entryID }
        func reference(_ book: String) -> String {
            from == to ? "\(book) \(from.label)" : from.chapter == to.chapter ? "\(book) \(from.label)–\(to.verse)" : "\(book) \(from.label)–\(to.label)"
        }
    }

    /// An item whose newest version removed it, and what Restore brings back.
    struct Removed: Hashable, Identifiable, Sendable {
        var entryID: String
        var kind: Kind
        var label: String
        var id: String { entryID }
    }

    struct Built: Sendable, Equatable {
        var book: String
        var paragraphs: [Paragraph] = []
        var divisions: [Division] = []
        var purpose: String = ""
        var purposeVersion: String?
        var keyVerses: [KeyVerse] = []
        var layoutUID: String?
        var removed: [Removed] = []

        /// The division a paragraph is in, if any.
        func division(of index: Int) -> Division? { divisions.first { $0.paragraphs.contains(index) } }
        func paragraph(at start: BookPlace) -> Int? { paragraphs.firstIndex { $0.start == start } }
        /// The paragraph a verse is in.
        func paragraph(containing place: BookPlace) -> Int? { paragraphs.lastIndex { $0.start <= place } }
    }

    /// The book's outline: outline paragraphs from NASB95's section headings (`headings`, checked
    /// against the chapters' text by the caller) and his versions, divisions over them, the purpose,
    /// key verses and the book's layout. `lastVerses` gives each chapter's last verse.
    static func build(book: String, versions: [Version], headings: [(place: BookPlace, title: String)],
                      lastVerses: [Int: Int]) -> Built {
        var built = Built(book: book)
        let mine = versions.filter { $0.book == book }
        let live = resolve(mine)
        let lastChapter = lastVerses.keys.max() ?? 1
        func valid(_ p: BookPlace) -> Bool { p.verse >= 1 && (lastVerses[p.chapter].map { p.verse <= $0 } ?? false) }

        // Paragraph starts: the book's first verse always; each heading unless he joined it away; each
        // of his starts that isn't removed.
        var starts: [BookPlace: (heading: String?, his: Version?)] = [:]
        let first = BookPlace(chapter: 1, verse: 1)
        starts[first] = (nil, nil)
        for h in headings where valid(h.place) {
            let id = paragraphID(book, h.place)
            if let v = live[id], v.removed, h.place != first { continue }
            if starts[h.place]?.heading == nil { starts[h.place] = (h.title, starts[h.place]?.his) }
        }
        for v in live.values where v.kind == .paragraph && valid(v.start) {
            if v.removed { continue }
            starts[v.start] = (starts[v.start]?.heading, v)
        }
        // The first verse's own version (titled), even when its newest says removed (it can't be joined).
        if starts[first]?.his == nil, let v = live[paragraphID(book, first)] {
            let kept = v.removed ? lastKeptText(v.entryID, in: mine) : v.text
            starts[first] = (starts[first]?.heading, Version(uid: v.uid, entryID: v.entryID, book: book, kind: .paragraph, start: first, text: kept))
        }
        let sorted = starts.keys.sorted()
        func before(_ p: BookPlace) -> BookPlace {
            if p.verse > 1 { return BookPlace(chapter: p.chapter, verse: p.verse - 1) }
            let c = max(1, p.chapter - 1)
            return BookPlace(chapter: c, verse: lastVerses[c] ?? 1)
        }
        let bookEnd = BookPlace(chapter: lastChapter, verse: lastVerses[lastChapter] ?? 1)
        built.paragraphs = sorted.enumerated().map { i, start in
            let info = starts[start]!
            let end = i + 1 < sorted.count ? before(sorted[i + 1]) : bookEnd
            return Paragraph(start: start, end: max(end, start), title: info.his?.text ?? "", heading: info.heading,
                             entryID: paragraphID(book, start), version: info.his?.uid, byClaude: info.his?.byClaude ?? false)
        }

        // Divisions: the newest first, each kept unless it overlaps one kept already; then in order.
        // One hidden by a newer one over it (two devices grouping at once) is offered under Removed,
        // so Restore always reaches it.
        var taken = IndexSet()
        var divisions: [Division] = []
        var hidden: [Removed] = []
        for v in live.values.filter({ $0.kind == .division && !$0.removed }).sorted(by: { isNewer($0, than: $1) }) {
            guard let end = v.end, v.start <= end else { continue }
            let indexes = built.paragraphs.indices.filter { built.paragraphs[$0].start >= v.start && built.paragraphs[$0].start <= end }
            guard let lo = indexes.first, let hi = indexes.last else { continue }
            let range = lo..<(hi + 1)
            if taken.intersects(integersIn: range) {
                hidden.append(Removed(entryID: v.entryID, kind: .division,
                                      label: "Division " + (v.text.isEmpty ? "at \(v.start.label)" : "“\(v.text)”") + " (under a newer one)"))
                continue
            }
            taken.insert(integersIn: range)
            divisions.append(Division(entryID: v.entryID, start: v.start, end: end, title: v.text, version: v.uid, paragraphs: range))
        }
        built.divisions = divisions.sorted { $0.paragraphs.lowerBound < $1.paragraphs.lowerBound }

        if let p = live[purposeID(book)], !p.removed {
            built.purpose = p.text
            built.purposeVersion = p.uid
        }
        built.keyVerses = live.values.filter { $0.kind == .key && !$0.removed && valid($0.start) }
            .map { KeyVerse(from: $0.start, to: $0.end ?? $0.start, entryID: $0.entryID) }
            .sorted { ($0.from, $0.to) < ($1.from, $1.to) }
        if let l = live[layoutID(book)], !l.removed { built.layoutUID = l.layoutUID }

        // What Restore offers: items whose newest version removed them.
        built.removed = live.values.filter(\.removed).compactMap { v -> Removed? in
            switch v.kind {
            case .paragraph:
                guard v.start != first else { return nil }
                let title = lastKeptText(v.entryID, in: mine)
                let heading = headings.first { $0.place == v.start }?.title
                return Removed(entryID: v.entryID, kind: .paragraph,
                               label: "Paragraph at \(v.start.label)" + ((title.isEmpty ? heading : Optional(title)).map { ", “\($0)”" } ?? ""))
            case .division:
                let title = lastKeptText(v.entryID, in: mine)
                return Removed(entryID: v.entryID, kind: .division, label: "Division " + (title.isEmpty ? "at \(v.start.label)" : "“\(title)”"))
            case .key:
                return Removed(entryID: v.entryID, kind: .key,
                               label: "Key verse " + KeyVerse(from: v.start, to: v.end ?? v.start, entryID: v.entryID).reference(book))
            case .purpose:
                return Removed(entryID: v.entryID, kind: .purpose, label: "Purpose")
            case .layout:
                return nil
            }
        }
        built.removed = (built.removed + hidden).sorted { $0.label < $1.label }
        return built
    }

    // MARK: The chart's rows

    /// The columns in rows of at most `perRow` (a long book wraps).
    static func rows(columns: Int, perRow: Int) -> [Range<Int>] {
        guard columns > 0 else { return [] }
        let n = max(1, perRow)
        return stride(from: 0, to: columns, by: n).map { $0..<min(columns, $0 + n) }
    }

    /// The division bands over one row: each division's part in it, and whether it began in an earlier
    /// row (its title is repeated there, "continued").
    static func bands(in row: Range<Int>, divisions: [Division]) -> [(division: Division, columns: Range<Int>, continued: Bool)] {
        divisions.compactMap { d in
            let lo = max(d.paragraphs.lowerBound, row.lowerBound), hi = min(d.paragraphs.upperBound, row.upperBound)
            guard lo < hi else { return nil }
            return (d, lo..<hi, d.paragraphs.lowerBound < row.lowerBound)
        }
    }
}

// MARK: Changing the outline (each a new version, logged in History)

extension StudyActions {
    func outlineEntries(book: String) -> [BookOutlineEntry] {
        fetch(BookOutlineEntry.self, #Predicate<BookOutlineEntry> { $0.book == book })
    }

    func outlineVersions(book: String) -> [BookOutline.Version] { outlineEntries(book: book).map(\.value) }

    /// The newest version of one item.
    func outlineItem(_ entryID: String) -> BookOutline.Version? {
        let book = String(entryID.split(separator: "|").first ?? "")
        return BookOutline.resolve(outlineVersions(book: book).filter { $0.entryID == entryID })[entryID]
    }

    /// Adds one version. Every change to the outline comes through here: nothing is ever deleted.
    @discardableResult
    func appendOutline(_ version: BookOutline.Version) throws -> BookOutlineEntry {
        try requireHistoryNow()
        var v = version
        v.deviceID = v.deviceID.isEmpty ? Device.id : v.deviceID
        // Never older than the item's newest (a clock behind another device's still wins on this one),
        // and newer by a whole millisecond as the archive writes it (StudyExport.iso keeps
        // milliseconds), so an export and a restore, or `wol book-outline`, never see a tie.
        if let newest = BookOutline.resolve(outlineVersions(book: v.book).filter { $0.entryID == v.entryID })[v.entryID] {
            let next = Self.outlineNextMillisecond(after: newest.createdAt)
            if v.createdAt < next { v.createdAt = next }
        }
        let row = BookOutlineEntry(v)
        context.insert(row)
        log("book-outline", row.uid, "\(v.kind.rawValue) \(v.entryID)\(v.removed ? " removed" : "")")
        try context.save()
        return row
    }

    /// A paragraph's title ("" goes back to NASB95's heading). `basedOn` is the version it was typed
    /// against: a newer one since stays as an earlier title. A title saved on a paragraph joined away
    /// meanwhile keeps it joined (only Split Here and Restore bring a start back); Restore brings the
    /// title back with it.
    @discardableResult
    func titleParagraph(book: String, at start: BookPlace, title: String, basedOn: String?, byClaude: Bool = false) throws -> BookOutlineEntry {
        let text = Self.outlineText(title)
        let id = BookOutline.paragraphID(book, start)
        let removed = start != BookPlace(chapter: 1, verse: 1) && (outlineItem(id)?.removed ?? false)
        return try appendOutline(.init(entryID: id, book: book, kind: .paragraph, start: start,
                                       text: text, removed: removed, basedOn: basedOn, byClaude: byClaude))
    }

    /// Split Here: a new paragraph starts at the verse (its last title, if it had one before).
    @discardableResult
    func splitParagraph(book: String, at start: BookPlace, title: String? = nil, byClaude: Bool = false) throws -> BookOutlineEntry {
        let id = BookOutline.paragraphID(book, start)
        let text = title.map { Self.outlineText($0) } ?? BookOutline.lastKeptText(id, in: outlineVersions(book: book))
        return try appendOutline(.init(entryID: id, book: book, kind: .paragraph, start: start, text: text,
                                       basedOn: outlineItem(id)?.uid, byClaude: byClaude))
    }

    /// Join with the One Before: the paragraph's start is removed (a version; its title kept for Restore).
    @discardableResult
    func joinParagraph(book: String, at start: BookPlace, byClaude: Bool = false) throws -> BookOutlineEntry {
        guard start != BookPlace(chapter: 1, verse: 1) else { throw Problem.message("The book's first paragraph has none before it") }
        let id = BookOutline.paragraphID(book, start)
        let current = outlineItem(id)
        return try appendOutline(.init(entryID: id, book: book, kind: .paragraph, start: start, text: current?.text ?? "",
                                       removed: true, basedOn: current?.uid, byClaude: byClaude))
    }

    /// Group as Division: the paragraphs `from` through `through` (paragraph indexes in `outline`) as one
    /// division. A division wholly inside is ungrouped (a version); one partly inside is trimmed to
    /// what's outside (a version); one running past both ends keeps both sides (its head trimmed, its
    /// tail a new division with its title), so divisions never overlap and no paragraph that was in a
    /// division leaves one.
    @discardableResult
    func groupDivision(book: String, outline: BookOutline.Built, from: Int, through: Int, title: String = "",
                       byClaude: Bool = false) throws -> BookOutlineEntry {
        let ps = outline.paragraphs
        guard ps.indices.contains(from), ps.indices.contains(through), from <= through else { throw Problem.message("Choose paragraphs of the book") }
        for d in outline.divisions where d.paragraphs.overlaps(from..<(through + 1)) {
            let lo = d.paragraphs.lowerBound, hi = d.paragraphs.upperBound - 1
            var v = BookOutline.Version(entryID: d.entryID, book: book, kind: .division, start: d.start, end: d.end, text: d.title,
                                        basedOn: d.version, byClaude: byClaude)
            if lo >= from && hi <= through {
                v.removed = true
            } else if lo < from && hi > through {
                v.end = ps[from - 1].end
                try appendOutline(v)
                try appendOutline(.init(entryID: BookOutline.divisionID(book), book: book, kind: .division, start: ps[through + 1].start,
                                        end: d.end, text: d.title, byClaude: byClaude))
                continue
            } else if lo < from {
                v.end = ps[from - 1].end
            } else {
                v.start = ps[through + 1].start
            }
            try appendOutline(v)
        }
        return try appendOutline(.init(entryID: BookOutline.divisionID(book), book: book, kind: .division, start: ps[from].start,
                                       end: ps[through].end, text: Self.outlineText(title), byClaude: byClaude))
    }

    @discardableResult
    func renameDivision(book: String, entryID: String, title: String, basedOn: String?, byClaude: Bool = false) throws -> BookOutlineEntry {
        guard let current = outlineItem(entryID), current.kind == .division else { throw Problem.message("No such division in \(book)") }
        // An ungrouped division stays ungrouped (a stale Rename… sheet, a field saved after Ungroup):
        // the title is kept for Restore. Only Restore brings it back.
        var v = current
        v.uid = UUID().uuidString.lowercased()
        v.text = Self.outlineText(title)
        v.basedOn = basedOn
        v.byClaude = byClaude
        v.deviceID = ""
        v.createdAt = .now
        return try appendOutline(v)
    }

    @discardableResult
    func ungroupDivision(book: String, entryID: String, byClaude: Bool = false) throws -> BookOutlineEntry {
        guard let current = outlineItem(entryID), current.kind == .division else { throw Problem.message("No such division in \(book)") }
        var v = current
        v.uid = UUID().uuidString.lowercased()
        v.removed = true
        v.basedOn = current.uid
        v.byClaude = byClaude
        v.deviceID = ""
        v.createdAt = .now
        return try appendOutline(v)
    }

    @discardableResult
    func setPurpose(book: String, text: String, basedOn: String?, byClaude: Bool = false) throws -> BookOutlineEntry {
        try appendOutline(.init(entryID: BookOutline.purposeID(book), book: book, kind: .purpose, start: .init(chapter: 1, verse: 1),
                                text: Self.outlineText(text, limit: 400), basedOn: basedOn, byClaude: byClaude))
    }

    @discardableResult
    func keyVerse(book: String, from: BookPlace, to: BookPlace, add: Bool, byClaude: Bool = false) throws -> BookOutlineEntry {
        guard from <= to else { throw Problem.message("A key verse's range runs forward") }
        let id = BookOutline.keyID(book, from, to)
        return try appendOutline(.init(entryID: id, book: book, kind: .key, start: from, end: to, removed: !add,
                                       basedOn: outlineItem(id)?.uid, byClaude: byClaude))
    }

    /// The book's layout: a pointer to one of his layouts (nil for none).
    @discardableResult
    func setBookLayout(book: String, layoutUID: String?, byClaude: Bool = false) throws -> BookOutlineEntry {
        let id = BookOutline.layoutID(book)
        return try appendOutline(.init(entryID: id, book: book, kind: .layout, start: .init(chapter: 1, verse: 1), layoutUID: layoutUID,
                                       removed: layoutUID == nil, basedOn: outlineItem(id)?.uid, byClaude: byClaude))
    }

    /// Restore: a newer version of a removed item, with its last kept title. A division (removed, or
    /// hidden under a newer one) comes back in front: the divisions it overlaps are ungrouped (versions,
    /// so they're under Removed in turn), as Group as Division does.
    @discardableResult
    func restoreOutline(_ entryID: String, byClaude: Bool = false) throws -> BookOutlineEntry {
        guard let current = outlineItem(entryID) else { throw Problem.message("Nothing to restore there") }
        guard current.removed || current.kind == .division else { throw Problem.message("That isn't removed") }
        let book = current.book
        if current.kind == .division, let end = current.end {
            for other in BookOutline.resolve(outlineVersions(book: book)).values
            where other.kind == .division && !other.removed && other.entryID != entryID {
                guard let otherEnd = other.end, other.start <= end, current.start <= otherEnd else { continue }
                try ungroupDivision(book: book, entryID: other.entryID, byClaude: byClaude)
            }
        }
        var v = current
        v.uid = UUID().uuidString.lowercased()
        v.removed = false
        v.text = BookOutline.lastKeptText(entryID, in: outlineVersions(book: book))
        if current.kind == .layout { throw Problem.message("Choose a layout instead") }
        v.basedOn = current.uid
        v.byClaude = byClaude
        v.deviceID = ""
        v.createdAt = .now
        return try appendOutline(v)
    }

    /// Half a millisecond into the millisecond after `date`'s: newer than `date` however the archive's
    /// milliseconds are cut (truncated or rounded).
    static func outlineNextMillisecond(after date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: ((date.timeIntervalSinceReferenceDate * 1000).rounded(.down) + 1.5) / 1000)
    }

    static func outlineText(_ text: String, limit: Int = 200) -> String {
        String(text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}

// MARK: A title field's session (Book Overview's outline, BookPageOutlineView.swift)

/// A title field's editing session (paragraph titles and division names): what it was typed against,
/// kept from the moment the field took focus, and what was last saved from it.
enum BookOutlineTitleField {
    struct Session: Equatable {
        /// The paragraph's start (a division's start, unused there).
        var start: BookPlace
        /// The version the next save is based on: the one showing when the field took focus, then each
        /// version saved from it.
        var basedOn: String?
        /// What the item was called when the field took focus, then what was last saved.
        var was: String
    }

    /// Saves `typed` when it differs from what the session last held, through `write` (which returns
    /// the new version's uid). Returns the session to keep (nil once `ending`: the field left or the
    /// row gone) and whether it saved. With no session (the field never took focus) nothing is saved.
    @MainActor static func commit(_ session: Session?, typed: String, ending: Bool,
                       write: (Session, String) throws -> String) rethrows -> (session: Session?, saved: Bool) {
        guard var s = session else { return (nil, false) }
        let text = StudyActions.outlineText(typed)
        var saved = false
        if text != s.was {
            s.basedOn = try write(s, text)
            s.was = text
            saved = true
        }
        return (ending ? nil : s, saved)
    }

    @MainActor static func save(_ editing: inout Session?, typed: String, ending: Bool, model: AppModel,
                                write: (Session, String) throws -> String) {
        do {
            let (next, saved) = try commit(editing, typed: typed, ending: ending, write: write)
            editing = next
            if saved { model.changed() }
        } catch {
            if ending { editing = nil }
            model.report(error)
        }
    }
}
