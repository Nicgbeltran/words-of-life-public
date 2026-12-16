import Foundation
import SwiftData

// One verse, every commentary (docs/native-plan.md decision 90; the design board
// (link withheld)). The Commentary tab read one work at a time
// down its verses; the author wanted the other way round: "for any specific verse … all the
// commentaries' takes on that one verse as I scroll through". So every work with something on the
// verse is a card in one stack: its opening words on the verse (its "take"), how closely it keeps
// to the verse, Read more for the rest in place, and Quote, Clip and Open as a book.
//
// - **How closely.** A note on the verse alone, a note on a passage taking it in (Calvin on
//   8:28–30), or a work's words on the chapter or a section running to its end (Darby, Pulpit).
//   The first two show by default; chapter introductions are a tap away. Works whose nearest note
//   is earlier are only named at the foot.
// - **The part on the verse.** A passage's note often has the verse's own head inside it ("28.",
//   "Verse 28", "Romans 8:28"); the take starts there.
// - **Order.** Your order (his works top first, then the rest in his order, then the library's:
//   CommentaryOrder.swift, synced; several templates since lane Commentary templates), by the library's groups with his works first (his recent picks
//   while he has none), oldest first (each work's own date where the licence gives one, else the
//   date it was written, from `written`), or shortest first.
// - **Your works.** The stack shows all works or only his.
// - **Read ticks** are his, so they sync (`CommentaryRead`, CloudKit-safe); everything else here is
//   worked out from the library each time.
// - **Where they differ** is prepared ahead (Differences, differ.sqlite3) and shown only with the
//   quotes that are really in each work's text.

enum EveryWork {
    /// In `besideColumns`: the column beside the text shows every work on the verse being read.
    static let columnID = "every-work"

    /// How closely a work's note keeps to the verses.
    enum Tier: Int, Comparable, Sendable {
        /// On the verses alone (or inside them).
        case verse
        /// On a passage that takes them in: "on 8:28–30".
        case passage
        /// On the chapter, or from a verse to the chapter's end.
        case chapter
        /// Nothing on them; its nearest note is earlier.
        case earlier

        static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
    }

    /// One work's card.
    struct Item: Identifiable, Equatable {
        var source: OpenLibrary.Source
        /// What the card shows: its notes taking in the verses (Spurgeon's several), the closest first.
        var comments: [OpenLibrary.Comment]
        var tier: Tier
        var group: String
        var groupOrder: Int
        /// Where the work came in the library's order.
        var order: Int
        /// "1706", "1832–1885", "c. 390", "d. 1882" (nil: the library doesn't say).
        var date: String?
        /// For oldest first.
        var year: Int?
        /// Words in the notes shown.
        var words: Int
        /// The chapter's overview, for a work with only that.
        var overview: String?
        var id: String { source.id }
        var comment: OpenLibrary.Comment? { comments.first }

        /// The work's one line on the verses, At a glance's card and Everything's Commentaries alike
        /// (lane Everything commentary card): what its closest note says first (`opening` passes over
        /// the verse it reprints), from the verse's own head inside a passage's note; else the
        /// chapter's overview.
        func line(place: VersePlace, opening: (OpenLibrary.Comment) -> String) -> String {
            EveryWork.take(comment.map(opening) ?? overview ?? "", verse: place.start, chapter: place.chapter,
                           from: comment?.verse ?? 1, about: 90)
        }

        static func == (a: Item, b: Item) -> Bool {
            a.source.id == b.source.id && a.comments == b.comments && a.tier == b.tier && a.words == b.words
        }
    }

    enum Order: String, CaseIterable, Identifiable, Sendable {
        case mine, group, oldest, shortest
        var id: String { rawValue }
        var title: String {
            switch self {
            case .mine: "Your order"
            case .group: "By group"
            case .oldest: "Oldest first"
            case .shortest: "Shortest first"
            }
        }
    }

    /// Which tiers show.
    struct Showing: Equatable, Sendable {
        var verse = true
        var passage = true
        var chapter = false

        func shows(_ tier: Tier) -> Bool {
            switch tier {
            case .verse: verse
            case .passage: passage
            case .chapter: chapter
            case .earlier: false
            }
        }
    }

    struct Section: Identifiable, Equatable {
        var title: String
        var items: [Item]
        var id: String { title.isEmpty ? "all" : title }
    }

    // MARK: Building the cards

    /// The cards for the verses, from every commentary's notes there (AppModel.commentaries).
    static func items(_ commentaries: [OpenLibrary.Commentary], place: VersePlace,
                      groups: [String: (name: String, order: Int)]) -> [Item] {
        commentaries.enumerated().compactMap { order, c in
            var tiered = c.comments.map { (comment: $0, tier: tier($0, place: place)) }
            tiered.sort { ($0.tier, distance($0.comment, place)) < ($1.tier, distance($1.comment, place)) }
            let best = tiered.first?.tier ?? (c.overview != nil ? .chapter : nil)
            guard let best else { return nil }
            // The notes as close as the closest (Spurgeon has a dozen on one verse).
            let shown = tiered.filter { $0.tier == best }.map(\.comment)
            let group = groups[c.source.id] ?? (c.source.id.hasPrefix("spurgeon") ? ("Preaching and exposition", 2) : ("Other", Int.max))
            let date = written(c.source)
            let text = shown.isEmpty ? (c.overview ?? "") : shown.map(\.text).joined(separator: "\n")
            return Item(source: c.source, comments: shown, tier: best, group: group.name, groupOrder: group.order, order: order,
                        date: date?.label, year: date?.year, words: wordCount(text),
                        overview: shown.isEmpty ? c.overview : nil)
        }
    }

    static func tier(_ c: OpenLibrary.Comment, place: VersePlace) -> Tier {
        if c.earlier { return .earlier }
        if c.last >= 999 { return .chapter }
        if c.verse >= place.start && max(c.verse, c.last) <= place.end { return .verse }
        return .passage
    }

    /// How far a note starts from the verses (nearer first among notes as close).
    private static func distance(_ c: OpenLibrary.Comment, _ place: VersePlace) -> Int {
        abs(c.verse - place.start) * 100 + max(0, c.last - c.verse)
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    /// What a Where they differ quote may be found in: each card's notes (a work with only an
    /// overview, that), never a nearest earlier note or a passage the card left for a closer note.
    static func notes(_ items: [Item]) -> [String: [Differences.Note]] {
        var out: [String: [Differences.Note]] = [:]
        for item in items where item.tier != .earlier {
            out[item.id] = item.comments.map { Differences.Note(id: $0.id, text: $0.text) }
                + (item.comments.isEmpty ? [item.overview].compactMap { $0 }.map { Differences.Note(id: "overview", text: $0) } : [])
        }
        return out
    }

    // MARK: The take

    /// A note's opening on the verses: from the verse's own head inside a passage's note, its first
    /// sentences up to about `about` characters (at least one sentence, at most twice that).
    static func take(_ text: String, verse: Int, chapter: Int, from start: Int, about: Int = 260) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let body = start < verse ? partOn(verse, chapter: chapter, in: flat) ?? flat : flat
        return sentences(lead(body), about: about)
    }

    /// The text from its first real sentence: headings before it ("ROMANS CHAPTER 8.", "VIII.",
    /// "Introduction.", "28.") and lone head words ("therefore.", "who walk") are passed over,
    /// at most four of them, and only while something follows.
    static func lead(_ text: String) -> String {
        var start = text.startIndex
        var skipped = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { sentence, range, _, stop in
            guard let sentence, skipped < 4, range.upperBound < text.endIndex else { stop = true; return }
            if isHeading(sentence) {
                start = range.upperBound
                skipped += 1
            } else {
                stop = true
            }
        }
        let rest = text[start...].trimmingCharacters(in: .whitespaces)
        return rest.count >= 20 ? rest : text
    }

    static func isHeading(_ sentence: String) -> Bool {
        let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = s.split(whereSeparator: { $0.isWhitespace })
        if words.count <= 3 { return true }
        let letters = s.filter(\.isLetter)
        return letters.count >= 4 && letters.allSatisfy { $0.isUppercase || !$0.isCased }
    }

    private static let partRegexLock = NSLock()
    nonisolated(unsafe) private static var partRegexCache: [String: [NSRegularExpression]] = [:]
    private static let diedRegex = try! NSRegularExpression(pattern: "died in (\\d{4})")
    private static let yearRegex = try! NSRegularExpression(pattern: "\\b(1[0-9]{3}|20[0-9]{2})(s|–[0-9]{2,4})?\\b")

    private static func partRegexes(chapter: Int, verse: Int) -> [NSRegularExpression] {
        let key = "\(chapter):\(verse)"
        partRegexLock.lock()
        if let hit = partRegexCache[key] {
            partRegexLock.unlock()
            return hit
        }
        partRegexLock.unlock()
        let v = String(verse)
        let compiled = [
            "(?<![\\d:.])\(v)\\. (?=[A-Z“\"‘'])",
            "\\b(?:Verses?|Ver\\.|Vv?\\.) ?\(v)\\b",
            "(?:\\b(?:[1-3] )?[A-Z][a-z]+\\.? |(?<![\\w:]))\(chapter):\(v)\\b(?![\\d–-])",
            "(?<=[,;:] )v\\. ?\(v)\\b(?![\\d–-])",
        ].compactMap { try? NSRegularExpression(pattern: $0) }
        partRegexLock.lock()
        if partRegexCache.count > 512 { partRegexCache.removeAll() }
        partRegexCache[key] = compiled
        partRegexLock.unlock()
        return compiled
    }

    /// The note from the verse's head on ("28.", "Verse 28", "Ver. 28", "V.28", "Romans 8:28"), when
    /// it has one after its start.
    static func partOn(_ verse: Int, chapter: Int, in text: String) -> String? {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var earliest: String.Index?
        for regex in partRegexes(chapter: chapter, verse: verse) {
            guard let found = regex.firstMatch(in: text, range: full),
                  let range = Range(found.range, in: text) else { continue }
            if earliest == nil || range.lowerBound < earliest! { earliest = range.lowerBound }
        }
        guard let earliest, earliest > text.startIndex else { return nil }
        return String(text[earliest...])
    }

    /// The first sentences, to about `about` characters.
    static func sentences(_ text: String, about: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > about else { return trimmed }
        var out = ""
        var count = 0
        trimmed.enumerateSubstrings(in: trimmed.startIndex..., options: [.bySentences, .localized]) { sentence, _, _, stop in
            guard let sentence else { return }
            if count > 0 && count + sentence.count > about * 2 { stop = true; return }
            out += sentence
            count += sentence.count
            if count >= about { stop = true }
        }
        out = out.trimmingCharacters(in: .whitespaces)
        if out.isEmpty || out.count > about * 2 {
            let cut = trimmed.prefix(about * 2)
            let word = cut.lastIndex(of: " ") ?? cut.endIndex
            return String(cut[..<word]) + "…"
        }
        return out.count < trimmed.count && !out.hasSuffix(".") && !out.hasSuffix("?") && !out.hasSuffix("!") ? out + "…" : out
    }

    // MARK: Dates

    /// When each work was written where its licence names only a translation's or editor's date,
    /// or none (the library keeps no writer's dates; StudyColumn.licenceLine shows the licence's).
    static let written: [String: (label: String, year: Int)] = [
        "chrysostom": ("c. 390", 390), "augustine": ("c. 400", 400), "catena-aurea": ("1263", 1263),
        "luther": ("1520s", 1520), "john-calvin": ("1540s", 1540), "geneva-notes": ("1599", 1599),
        "meyer": ("1832", 1832), "godet": ("1879", 1879), "lange": ("1857", 1857),
        "lightfoot-talmud": ("1658", 1658), "robertson": ("1930–1933", 1930), "tyndale": ("2017", 2017),
        // Added 2026-11-21 (lane content-wiring): Rossier and Dennett by when they wrote, not their deaths.
        "biblica": ("2023", 2023), "sil-translators-notes": ("2024", 2024), "tgc": ("2019–2023", 2019),
        "garland": ("2004–2026", 2004), "macdonald-ot-digest": ("1981", 1981),
        "rossier": ("1880s–1920s", 1880), "dennett": ("1883–1919", 1883),
    ]

    /// A work's date for its card and for oldest first: from `written`, else the licence's first
    /// year ("died in 1882" as "d. 1882").
    static func written(_ source: OpenLibrary.Source) -> (label: String, year: Int)? {
        if let known = written[source.id] { return known }
        return date(licence: source.licence)
    }

    static func date(licence: String) -> (label: String, year: Int)? {
        let ns = licence as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let m = diedRegex.firstMatch(in: licence, range: full),
           let year = Int(ns.substring(with: m.range(at: 1))) {
            return ("d. \(year)", year)
        }
        guard let m = yearRegex.firstMatch(in: licence, range: full),
              let year = Int(ns.substring(with: m.range(at: 1))) else { return nil }
        return (ns.substring(with: m.range), year)
    }

    // MARK: Sections

    /// The cards in order: in his order (his works, then the others in his order), under
    /// headings by group (his works first, or his recent picks while he has none), oldest or
    /// shortest first; only his works when `onlyChosen` (and he has picked some).
    static func sections(_ items: [Item], order: Order, showing: Showing, recent: [String],
                         template: CommentaryOrder.Template = .init(), onlyChosen: Bool = false) -> [Section] {
        let chosen = Set(template.works)
        let only = onlyChosen && !chosen.isEmpty
        let shown = items.filter { showing.shows($0.tier) && (!only || chosen.contains($0.id)) }
        switch order {
        case .mine:
            let yours = template.works.compactMap { id in shown.first { $0.id == id } }
            // The works not his in his order (lane Commentary templates), then the library's.
            let others = shown.filter { !chosen.contains($0.id) }
                .sorted { template.otherRank($0.id, library: $0.order) < template.otherRank($1.id, library: $1.order) }
            if chosen.isEmpty || only { return shown.isEmpty ? [] : [Section(title: "", items: yours + others)] }
            return (yours.isEmpty ? [] : [Section(title: "Your works", items: yours)])
                + (others.isEmpty ? [] : [Section(title: "Others", items: others)])
        case .group:
            let picks = (chosen.isEmpty ? recent : template.works).compactMap { id in shown.first { $0.id == id } }
            var out: [Section] = picks.isEmpty ? [] : [Section(title: chosen.isEmpty ? "Your recent picks" : "Your works", items: picks)]
            let rest = shown.filter { item in !picks.contains { $0.id == item.id } }
            let names = Dictionary(rest.map { ($0.group, $0.groupOrder) }, uniquingKeysWith: { a, _ in a })
            for (name, _) in names.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }) {
                out.append(Section(title: name, items: rest.filter { $0.group == name }.sorted { $0.order < $1.order }))
            }
            return out
        case .oldest:
            return shown.isEmpty ? [] : [Section(title: "", items: shown.sorted { ($0.year ?? Int.max, $0.order) < ($1.year ?? Int.max, $1.order) })]
        case .shortest:
            return shown.isEmpty ? [] : [Section(title: "", items: shown.sorted { ($0.words, $0.order) < ($1.words, $1.order) })]
        }
    }

    /// Whether a drop in Every source moves a work between Your works and the rest (lane Commentary
    /// templates): when the sections show the Your works heading, under Your order or By group.
    static func dropCrosses(_ sections: [Section]) -> Bool {
        sections.contains { $0.title == "Your works" }
    }

    /// How many in each tier: (verse, passage, chapter).
    static func counts(_ items: [Item]) -> (verse: Int, passage: Int, chapter: Int) {
        (items.filter { $0.tier == .verse }.count, items.filter { $0.tier == .passage }.count, items.filter { $0.tier == .chapter }.count)
    }

    /// "Tyndale (nearest note 8:26), Luther (8:21–22)": works with nothing on the verses.
    static func nothingHere(_ items: [Item], chapter: Int) -> String {
        items.filter { $0.tier == .earlier }.enumerated().map { i, item in
            let c = item.comment
            let at = c.map { "\(chapter):\($0.verse)" + ($0.last > $0.verse && $0.last < 999 ? "–\($0.last)" : "") } ?? ""
            return "\(item.source.short) (\(i == 0 ? "nearest note " : "")\(at))"
        }.joined(separator: ", ")
    }
}

/// A quote from Where they differ to mark in a work's card, and the note it was found in.
struct EveryWorkMark: Equatable {
    var quote: String
    var comment: String?
    /// Each jump its own, so the same quote clicked again (after paging the card to another note)
    /// still turns the card back to its note (Codex review, round 2).
    var token = UUID()
}

// MARK: Read ticks (his, so they sync)

/// A work marked read on some verses: one per verses and work, the newest change winning when two
/// devices made the same one before they synced. Unmarking keeps the record (read false).
@Model
final class CommentaryRead {
    /// "NASB95|Romans|8|28|28|john-calvin".
    var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    /// The work's id in the library ("john-calvin", "spurgeon-expositions").
    var source: String = ""
    var read: Bool = true
    var changedAt: Date = Date.now

    init(book: String, chapter: Int, start: Int, end: Int, source: String, read: Bool, at: Date = .now) {
        self.uid = Self.uid(book: book, chapter: chapter, start: start, end: end, source: source)
        self.book = book
        self.chapter = chapter
        self.start = start
        self.end = end
        self.source = source
        self.read = read
        self.changedAt = at
    }

    static func uid(resource: String = StudyBible.id, book: String, chapter: Int, start: Int, end: Int, source: String) -> String {
        "\(resource)|\(book)|\(chapter)|\(start)|\(end)|\(source)"
    }
}

/// Read ticks in the study's archive (`commentary_reads`, a section of its own the web app's restore
/// leaves alone): every record, unmarked ones too, with when it changed, so a restore brings the
/// ticks back and the newest change still wins.
@MainActor
enum CommentaryReads {
    static func exportRows(_ records: [CommentaryRead]) -> [String: Any] {
        // One row per verses and work (two devices can make the same record before they sync): the newest.
        var newest: [String: CommentaryRead] = [:]
        for r in records where (newest[r.uid]?.changedAt ?? .distantPast) <= r.changedAt { newest[r.uid] = r }
        return [
            "version": 1,
            "reads": newest.values.sorted { ($0.changedAt, $0.uid) < ($1.changedAt, $1.uid) }.map {
                ["id": $0.uid, "resource": $0.resource, "book": $0.book, "chapter": $0.chapter, "start": $0.start, "end": $0.end,
                 "source": $0.source, "read": $0.read, "changed_at": StudyExport.iso($0.changedAt)] as [String: Any]
            },
        ]
    }

    /// Brings in each record that's missing here or newer than this study's for the same verses and
    /// work; returns how many were added or changed.
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        var newest: [String: CommentaryRead] = [:]
        for r in try context.fetch(FetchDescriptor<CommentaryRead>()) where (newest[r.uid]?.changedAt ?? .distantPast) <= r.changedAt {
            newest[r.uid] = r
        }
        var changed = 0
        for row in section["reads"] as? [[String: Any]] ?? [] {
            guard let book = row["book"] as? String, !book.isEmpty, let chapter = row["chapter"] as? Int, chapter >= 1,
                  let start = row["start"] as? Int, start >= 1, let end = row["end"] as? Int, end >= start,
                  let source = row["source"] as? String, !source.isEmpty, let read = row["read"] as? Bool,
                  (row["resource"] as? String ?? StudyBible.id) == StudyBible.id else { continue }
            let at = WebImport.date(row["changed_at"]) ?? .distantPast
            let uid = CommentaryRead.uid(book: book, chapter: chapter, start: start, end: end, source: source)
            if let here = newest[uid] {
                guard at > here.changedAt else { continue }
                here.read = read
                here.changedAt = at
            } else {
                let record = CommentaryRead(book: book, chapter: chapter, start: start, end: end, source: source, read: read, at: at)
                context.insert(record)
                newest[uid] = record
            }
            changed += 1
        }
        return changed
    }
}

extension StudyActions {
    /// The works marked read on these verses (the newest record for each winning).
    func commentaryReads(book: String, chapter: Int, start: Int, end: Int) -> Set<String> {
        let records = fetch(CommentaryRead.self, #Predicate { $0.book == book && $0.chapter == chapter && $0.start == start && $0.end == end })
        var newest: [String: CommentaryRead] = [:]
        for r in records where r.resource == StudyBible.id {
            if let known = newest[r.source], known.changedAt >= r.changedAt { continue }
            newest[r.source] = r
        }
        return Set(newest.values.filter(\.read).map(\.source))
    }

    /// Marks a work read (or not) on the verses: the record is changed, never removed.
    @discardableResult
    func setCommentaryRead(book: String, chapter: Int, start: Int, end: Int, source: String, read: Bool, at: Date = .now) throws -> CommentaryRead {
        try requireHistoryNow()

        let uid = CommentaryRead.uid(book: book, chapter: chapter, start: start, end: end, source: source)
        let existing = fetch(CommentaryRead.self, #Predicate { $0.uid == uid }).sorted { $0.changedAt > $1.changedAt }
        let record: CommentaryRead
        if let first = existing.first {
            record = first
            record.read = read
            record.changedAt = at
        } else {
            record = CommentaryRead(book: book, chapter: chapter, start: start, end: end, source: source, read: read, at: at)
            context.insert(record)
        }
        log(read ? "commentary-read" : "commentary-unread", uid, "\(book) \(chapter):\(start)")
        try context.save()
        return record
    }
}
