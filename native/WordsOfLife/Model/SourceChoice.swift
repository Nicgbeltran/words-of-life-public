import Foundation

/// A commentary as the source chooser shows it (docs/newcomer-walkthrough.md ideas 37 and 38):
/// its short name, full title, group and era, and what it has on the passage, from the library's
/// own rows (not a guess): notes on the verses, a note on the chapter as a whole, notes elsewhere
/// in the chapter only, the chapter's overview only, or nothing.
struct SourceChoice: Identifiable, Hashable {
    enum Reach: Int, Comparable {
        case verses, wholeChapter, elsewhere, overview, nothing
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var id: String
    var short: String
    var name: String
    /// The library's group ("Whole Bible", "Study notes"…), or "Spurgeon", "Your Obsidian vault".
    var group: String
    var groupOrder: Int
    /// When it was written, from its licence line ("1706", "Exell, 1887–1910"), when it says.
    var era: String?
    /// Notes on the verses (not counting one on the whole chapter).
    var onVerses = 0
    /// Notes on the chapter as a whole (verse 1 to its end).
    var whole = 0
    /// Every note it has on the chapter.
    var inChapter = 0
    var overview = false
    /// Whether verses were given: without them, "on the verses" can't be said.
    var versesGiven = false
    /// The verse of the nearest note before the verses, when that is all it has (the tab's choices).
    var nearest: Int?

    var reach: Reach {
        if versesGiven && onVerses > 0 { return .verses }
        if whole > 0 { return .wholeChapter }
        if inChapter > 0 { return versesGiven ? .elsewhere : .verses }
        if overview { return .overview }
        return .nothing
    }

    /// Something to read on the chapter (its notes, or its overview).
    var hasChapter: Bool { inChapter > 0 || overview }

    /// What it has, in a few words: "3 notes on 8:28", "On Romans 8 as a whole", "12 notes on
    /// Romans 8, none on 8:28", "Overview of Romans 8 only", "Nothing on Romans 8".
    func reachText(chapter place: String, verses: String?) -> String {
        func notes(_ n: Int) -> String { n == 1 ? "1 note" : "\(n) notes" }
        switch reach {
        case .verses:
            if versesGiven, let verses { return (onVerses == 1 ? "On " : "\(notes(onVerses)) on ") + verses + (overview ? " + overview" : "") }
            return notes(inChapter) + " on " + place + (overview ? " + overview" : "")
        case .wholeChapter:
            return "On \(place) as a whole" + (inChapter > whole ? " (+\(notes(inChapter - whole)))" : "")
        case .elsewhere:
            if let nearest { return "Nearest note before \(verses ?? "these verses"): verse \(nearest)" }
            return notes(inChapter) + " on \(place), none on \(verses ?? "these verses")"
        case .overview: return "Overview of \(place) only"
        case .nothing: return "Nothing on \(place)"
        }
    }

    /// The years or edition in a licence line: the first bracket with a year in it
    /// ("Public domain (1706); CrossWire module" → "1706"), else a © year.
    static func era(fromLicence licence: String) -> String? {
        if let m = licence.firstMatch(of: #/\(([^()]*\d{3,4}[^()]*)\)/#) {
            return String(m.1).trimmingCharacters(in: .whitespaces)
        }
        if let m = licence.firstMatch(of: #/©\s*(\d{4})/#) { return String(m.1) }
        return nil
    }

    /// Choices in the library's groups' order, each group in the library's own order; those in
    /// no group come last under "Other".
    static func ordered(_ choices: [SourceChoice]) -> [(name: String, items: [SourceChoice])] {
        var out: [(name: String, order: Int, items: [SourceChoice])] = []
        for c in choices {
            if let i = out.firstIndex(where: { $0.name == c.group }) { out[i].items.append(c) } else { out.append((c.group, c.groupOrder, [c])) }
        }
        return out.enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map { ($0.element.name, $0.element.items) }
    }

    /// The chooser's three views: what's on the verses, what's on the chapter, everything.
    enum Scope: String, CaseIterable, Identifiable {
        case verses, chapter, all
        var id: String { rawValue }
    }

    static func filter(_ choices: [SourceChoice], scope: Scope, search: String) -> [SourceChoice] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        return choices.filter { c in
            let inScope: Bool = switch scope {
            case .verses: c.reach == .verses || (c.versesGiven ? false : c.hasChapter)
            case .chapter: c.hasChapter
            case .all: true
            }
            let text = "\(c.short) \(c.name) \(c.group) \(c.era ?? "")".lowercased()
            return inScope && words.allSatisfy { text.contains($0) }
        }
    }
}

extension OpenLibrary {
    /// How much each commentary has on a chapter and, when given, on its verses `start`–`end`.
    struct Coverage: Equatable {
        var onVerses = 0
        var whole = 0
        var inChapter = 0
        var overview = false
    }

    /// Every commentary's coverage of the chapter in one query (comments on the verses, on the
    /// whole chapter, in all), with the chapters' overviews.
    func coverage(book: String, chapter: Int, start: Int?, end: Int?) -> [String: Coverage] {
        var found: [String: Coverage] = [:]
        let first = start ?? -1, last = end ?? start ?? -1
        query("""
            SELECT source, COUNT(*),
              SUM(CASE WHEN verse<=? AND last>=? AND NOT (verse<=1 AND last>=999) THEN 1 ELSE 0 END),
              SUM(CASE WHEN verse<=1 AND last>=999 THEN 1 ELSE 0 END)
            FROM comments WHERE book=? AND chapter=? GROUP BY source
            """, [last, first, book, chapter]) { r in
            found[r.text(0)] = Coverage(onVerses: r.int(2), whole: r.int(3), inChapter: r.int(1))
        }
        query("SELECT source FROM chapter_intros WHERE book=? AND chapter=?", [book, chapter]) { r in
            found[r.text(0), default: Coverage()].overview = true
        }
        return found
    }

    /// The library's commentaries as choices for a passage, in the menus' groups.
    func sourceChoices(book: String, chapter: Int, start: Int?, end: Int?) -> [SourceChoice] {
        let covered = coverage(book: book, chapter: chapter, start: start, end: end)
        let groups = commentaryGroups
        return sources(kind: "commentary").map { s in
            let c = covered[s.id] ?? Coverage()
            let group = groups[s.id] ?? (groups.isEmpty ? ("Commentaries", 0) : ("Other", Int.max))
            return SourceChoice(id: s.id, short: s.short, name: s.name, group: group.name, groupOrder: group.order,
                                era: SourceChoice.era(fromLicence: s.licence), onVerses: c.onVerses, whole: c.whole,
                                inChapter: c.inChapter, overview: c.overview, versesGiven: start != nil)
        }
    }
}

extension SourceChoice {
    /// A column source that isn't one of the library's commentaries (Spurgeon's expositions and
    /// sermons, a vault collection), its coverage counted from its entries on the chapter.
    static func column(_ source: OpenLibrary.ColumnSource, entries: [OpenLibrary.ColumnEntry], group: String, order: Int,
                       start: Int?, end: Int?) -> SourceChoice {
        let wholeEntries = entries.filter { $0.whole || ($0.verse <= 1 && $0.last >= 999) }
        let onVerses = start.map { s in
            entries.filter { e in !wholeEntries.contains(e) && e.verse <= (end ?? s) && max(e.last, e.verse) >= s }.count
        } ?? 0
        return SourceChoice(id: source.id, short: source.source.short, name: source.source.name, group: group, groupOrder: order,
                            era: era(fromLicence: source.source.licence), onVerses: onVerses, whole: wholeEntries.count,
                            inChapter: max(entries.count, source.count), overview: source.overview, versesGiven: start != nil)
    }

    /// The commentary tab's choices: the works with something on the verses (their notes on
    /// them, the nearest note before them, the chapter's overview).
    static func forVerses(_ commentaries: [OpenLibrary.Commentary], groups: [String: (name: String, order: Int)]) -> [SourceChoice] {
        commentaries.map { c in
            let group = groups[c.source.id]
                ?? (c.source.id.hasPrefix("spurgeon") ? ("Spurgeon", Int.max - 1) : groups.isEmpty ? ("Commentaries", 0) : ("Other", Int.max))
            let on = c.comments.filter { !$0.earlier }
            return SourceChoice(id: c.source.id, short: c.source.short, name: c.source.name, group: group.name, groupOrder: group.order,
                                era: era(fromLicence: c.source.licence), onVerses: on.filter { !($0.verse <= 1 && $0.last >= 999) }.count,
                                whole: on.filter { $0.verse <= 1 && $0.last >= 999 }.count, inChapter: c.comments.count,
                                overview: c.overview != nil, versesGiven: true,
                                nearest: on.isEmpty ? c.comments.first(where: \.earlier)?.verse : nil)
        }
    }
}
