import Foundation

/// At a glance: everything the app has on one verse, in the column beside the text (decision 90;
/// the design board's "The middle column, fuller"). The author: "for a verse, you can really see a lot in
/// there." Tiles count each kind and jump to it; below them the Greek words that carry the verse,
/// Where they differ, the commentaries (one line each), his notes, sermons, confessions, the
/// fathers, books and dictionaries. Its cross references went to the band above it in the column's tab
/// (lane Cross refs in the column: one list of them). Nothing new is read: the Words tab's reference
/// files, Every work's cards, his notes, and the Everything tab's gathering (Citations). Here is the
/// arranging, kept out of the view so it's tested.
enum VerseGlance {
    enum Section: String, CaseIterable, Identifiable, Sendable {
        case words, works, notes, sermons, confessions, fathers, books, dictionaries
        var id: String { rawValue }

        var title: String {
            switch self {
            case .words: "Greek words"
            case .works: "Commentaries"
            case .notes: "Your notes"
            case .sermons: "Sermons"
            case .confessions: "Confessions"
            case .fathers: "Fathers"
            case .books: "Books"
            case .dictionaries: "Dictionaries"
            }
        }

        var kind: ContentKind {
            switch self {
            case .words: .original
            case .works, .confessions, .fathers, .books: .commentary
            case .notes: .note
            case .sermons: .sermon
            case .dictionaries: .context
            }
        }
    }

    struct Tile: Identifiable, Equatable {
        var section: Section
        var count: Int
        var id: String { section.rawValue }
    }

    /// One line in a section: a title, what it is, and where it opens.
    struct Line: Identifiable, Equatable {
        var id: String
        var title: String
        var detail: String
        var open: Citations.Open?
    }

    /// The words that carry a verse: its Greek or Hebrew less the article, conjunctions and the like
    /// (kept for a word study from the Words tab), each Strong's number once.
    static let functionWords: Set<String> = [
        "G3588", "G2532", "G3754", "G1519", "G1722", "G1537", "G1223", "G2596", "G4314", "G1510", "G846", "G3739",
        "G1063", "G3767", "G5100", "G3361", "G3756", "G1487", "G2443", "G5613", "G0846", "G0575", "G5259",
        "H0853", "H3588", "H0834", "H5921", "H0413", "H3605", "H1961", "H0518", "H3808", "H4480",
    ]

    static func carrying(_ words: [ReferenceData.Word]) -> [ReferenceData.Word] {
        var seen = Set<String>(), out: [ReferenceData.Word] = []
        for w in words {
            let strong = String(w.strong.prefix(5))
            guard !strong.isEmpty, !functionWords.contains(strong), !w.gloss.hasPrefix("<"), seen.insert(strong).inserted else { continue }
            out.append(w)
        }
        return out
    }

    /// What the gathered groups hold, by section: the vault's sermon collections and Spurgeon's
    /// sermons together; the classic books and the vault's books together; the rest as gathered.
    static func lines(_ groups: [Citations.Group], most: Int = 4) -> [Section: (count: Int, lines: [Line])] {
        var out: [Section: (count: Int, lines: [Line])] = [:]
        func add(_ section: Section, _ entries: [Citations.Entry], count: (Citations.Entry) -> Int, line: (Citations.Entry) -> Line) {
            guard !entries.isEmpty else { return }
            let had = out[section] ?? (0, [])
            out[section] = (had.count + entries.reduce(0) { $0 + count($1) }, had.lines + entries.map(line))
        }
        func first(_ e: Citations.Entry) -> Line {
            let item = e.items.first
            return Line(id: e.id, title: item?.title ?? e.name,
                        detail: [e.name == item?.title ? nil : e.name, item?.detail.isEmpty == false ? item?.detail : nil,
                                 e.count > 1 ? "\(e.count) here" : nil].compactMap { $0 }.joined(separator: " · "),
                        open: item?.open ?? e.open)
        }
        for group in groups {
            switch group.id {
            // Sermons count sermons; books, confessions, the fathers and dictionaries count works.
            case "sermons": add(.sermons, group.entries, count: \.count, line: first)
            case "books": add(.books, group.entries, count: { _ in 1 }, line: first)
            case "confessions": add(.confessions, group.entries, count: { _ in 1 }, line: first)
            case "fathers":
                add(.fathers, group.entries, count: { _ in 1 }) { e in
                    Line(id: e.id, title: e.name, detail: [e.year.map { "AD \($0)" }, "\(e.count)"].compactMap { $0 }.joined(separator: " · "),
                         open: e.items.first?.open ?? e.open)
                }
            case "dictionary", "topics": add(.dictionaries, group.entries, count: { _ in 1 }, line: first)
            default: break
            }
        }
        return out.mapValues { ($0.count, Array($0.lines.prefix(most))) }
    }

    /// All N at a card's foot (lane Everything beside): the section's count when it has more than
    /// the lines shown, else nil. The card was a dead end ("Books · 23", four lines).
    static func allCount(count: Int, shown: Int) -> Int? { count > shown ? count : nil }

    /// The Everything groups a section's All N opens whole, the first the one scrolled to; none for
    /// the sections that aren't the gathering's (words, commentaries, his notes).
    static func everythingGroups(_ section: Section) -> [String] {
        switch section {
        case .sermons: ["sermons"]
        case .books: ["books"]
        case .confessions: ["confessions"]
        case .fathers: ["fathers"]
        case .dictionaries: ["dictionary", "topics"]
        case .words, .works, .notes: []
        }
    }

    /// His own writing in the vault (Everything's Mine), which joins his notes in the app.
    static func vaultNotes(_ groups: [Citations.Group], most: Int = 3) -> [Line] {
        guard let mine = groups.first(where: { $0.id == "mine" }) else { return [] }
        return mine.entries.flatMap { e in
            e.items.map { Line(id: $0.id, title: $0.title, detail: [e.name, $0.detail].filter { !$0.isEmpty }.joined(separator: " · "), open: $0.open) }
        }.prefix(most).map { $0 }
    }

    /// The tiles, every section in order with its count (0: shown faint, not a jump).
    static func tiles(words: Int, works: Int, notes: Int, lines: [Section: (count: Int, lines: [Line])]) -> [Tile] {
        Section.allCases.map { s in
            switch s {
            case .words: Tile(section: s, count: words)
            case .works: Tile(section: s, count: works)
            case .notes: Tile(section: s, count: notes)
            default: Tile(section: s, count: lines[s]?.count ?? 0)
            }
        }
    }

    /// Works that fill the rows only once he has picked them (his works or a recent pick): SIL's
    /// translator's notes are thick with Greek and Hebrew, and he asked for cross references over
    /// Greek. Every work and the commentary column still have them (lane content-wiring).
    static let onlyWhenPicked: Set<String> = ["sil-translators-notes"]

    /// The commentaries for one-line rows: his recent picks first, then the library's order.
    static func firstWorks(_ items: [EveryWork.Item], recent: [String], most: Int = 5) -> [EveryWork.Item] {
        let shown = items.filter { $0.tier != .earlier }
        let picks = recent.compactMap { id in shown.first { $0.id == id } }
        let rest = shown.filter { item in !onlyWhenPicked.contains(item.id) && !picks.contains { $0.id == item.id } }
        return Array((picks + rest).prefix(most))
    }
}
