import Foundation

/// A place in a work citing somewhere in a chapter or a book: a classic book's section, one of
/// Spurgeon's sermons, a vault document (Books, Sermons and VaultData `citing`).
struct CitingRow: Hashable {
    var start: Int
    var finish: Int
    /// The place: "section-12", "sermon-3", "vault-9" (one place counts once however often it cites).
    var item: String
    /// Its work, as the catalog keys it: "book:owen-…", "sermons:spurgeon", "vault:<collection>".
    var work: String
    var name: String
    var byline: String
    var title: String
    var open: Citations.Open
}

/// Where the library cites a chapter or a whole Bible book (docs/lanes/library-topics.md): the
/// Everything group's Chapter and Book scopes. A bar for each verse (or chapter) counts the places
/// citing it; the works are ranked by how many of their places cite there. A whole chapter cited
/// at once ("Romans 8", an exposition of it) counts for the chapter, not for each of its verses.
enum CitationSpread {
    enum Scope: String, CaseIterable, Identifiable, Sendable {
        case verses, chapter, book
        var id: String { rawValue }
        var title: String {
            switch self {
            case .verses: "Verses"
            case .chapter: "Chapter"
            case .book: "Book"
            }
        }
    }

    struct Work: Identifiable, Hashable {
        var id: String
        var name: String
        var byline: String
        /// Places in it citing there.
        var count: Int
        /// The first of them, where a tap opens it, and what it is.
        var first: Citations.Open
        var firstTitle: String
    }

    struct Spread {
        /// Verse (or chapter) → places citing it.
        var bars: [Int: Int] = [:]
        /// Places citing the whole chapter at once (the Chapter scope).
        var whole = 0
        /// Places citing anywhere there, and the works they're in.
        var places = 0
        var works: [Work] = []
        var isEmpty: Bool { places == 0 }

        /// The verses (or chapters) cited most, most first: "8:28 (312)".
        func most(_ n: Int) -> [(at: Int, count: Int)] {
            bars.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(n).map { ($0.key, $0.value) }
        }
    }

    /// Ranges longer than this count only where they start (a passage, not its every verse).
    static let longest = 30

    /// The spread of `rows` over a chapter's verses, or (no chapter) over a book's chapters.
    static func spread(_ rows: [CitingRow], chapter: Int?) -> Spread {
        var out = Spread()
        var at: [Int: Set<String>] = [:], whole = Set<String>(), places = Set<String>()
        var works: [String: (row: CitingRow, items: Set<String>)] = [:]
        for row in rows {
            places.insert(row.item)
            if works[row.work] == nil { works[row.work] = (row, []) }
            works[row.work]?.items.insert(row.item)
            if let chapter {
                // The part of the reference inside this chapter: one that runs into it from the
                // chapter before starts at its first verse; one running on ends at its last.
                let first = row.start / 1000 < chapter ? 1 : row.start % 1000
                let last = row.finish / 1000 > chapter ? 999 : row.finish % 1000
                if first <= 1 && last >= 999 {
                    whole.insert(row.item)
                    continue
                }
                let end = last - first <= longest ? last : first
                for v in max(1, first)...max(max(1, first), min(end, 400)) { at[v, default: []].insert(row.item) }
            } else {
                // Every chapter it touches (Revelation 4:1–11:14 is on chapters 4 to 11).
                for c in (row.start / 1000)...max(row.start / 1000, row.finish / 1000) { at[c, default: []].insert(row.item) }
            }
        }
        out.bars = at.mapValues(\.count)
        out.whole = whole.count
        out.places = places.count
        out.works = works.map { key, value in
            Work(id: key, name: value.row.name, byline: value.row.byline, count: value.items.count, first: value.row.open,
                 firstTitle: value.row.title)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        return out
    }

    /// Everything the books, sermons and vault cite in a chapter (or a whole book).
    static func gather(book: String, chapter: Int?, books: Books, sermons: Sermons, vault: VaultData) -> Spread {
        var rows = books.citing(book: book, chapter: chapter)
        rows += sermons.citing(book: book, chapter: chapter)
        rows += vault.citing(book: book, chapter: chapter)
        // The first place of each work, in reading order (the earliest verse it cites there).
        rows.sort { $0.start != $1.start ? $0.start < $1.start : $0.item < $1.item }
        return spread(rows, chapter: chapter)
    }
}
