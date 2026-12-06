import Foundation

// Your works, verse by verse (docs/lanes/verse-by-verse.md). The author, 2026-10-31: "let me click
// multiple commentaries and see verse by verse … it will mix all of them in the panel that looks
// like the one currently on the bottom left". A commentary tab reads one work down the chapter and
// Every work (decision 90) reads every work on one verse; this reads the works he picked (Your
// works, CommentaryOrder.swift, the one list Every work uses) down the chapter, each verse's comments
// together in his order.
//
// - **Where a comment goes.** Under the verse it starts on, once, saying its own span: Life
//   Application's 18–19 sits under 18 beside MacArthur's 18, never split.
// - **Order within a verse.** Your works' order, top first.
// - **On the chapter as a whole** (an entry marked `whole`, and a work's overview of the chapter,
//   which a commentary tab shows above its entries) comes last, in one group.
// - **The verse being read** is in the last group holding a comment that covers it, as a commentary
//   tab finds its entry (OpenLibrary.entry(for:in:)); else the last group starting before it.
// - Works with nothing on the chapter are named in the head, greyed, and leave no gap.

enum VerseByVerse {
    /// In the column's tabs: the column shows Your works, verse by verse.
    static let columnID = "verse-by-verse"

    /// One work's comment, with the work it's from.
    struct Item: Identifiable {
        var source: OpenLibrary.Source
        var entry: OpenLibrary.ColumnEntry
        /// Its place among its work's comments (two can share a span and opening words; Codex,
        /// round 1); the overview is -1.
        var index: Int
        var id: String { "\(source.id)|\(index)" }
    }

    /// The comments starting on one verse (`whole`: those on the chapter as a whole).
    struct Group: Identifiable {
        var verse: Int
        var whole: Bool
        var items: [Item]
        var id: String { whole ? "whole" : "verse-\(verse)" }
    }

    /// The works' comments on the chapter, a group per verse a comment starts on (in verse order),
    /// each group's comments in the works' order as given; those on the chapter as a whole last.
    static func groups(_ works: [OpenLibrary.ChapterCommentary]) -> [Group] {
        var byVerse: [Int: [Item]] = [:]
        var whole: [Item] = []
        for work in works {
            if let overview = work.overview {
                whole.append(Item(source: work.source, entry: .init(verse: 1, last: 999, text: overview, whole: true), index: -1))
            }
            for (index, entry) in work.entries.enumerated() {
                let item = Item(source: work.source, entry: entry, index: index)
                if entry.whole { whole.append(item) } else { byVerse[entry.verse, default: []].append(item) }
            }
        }
        var out = byVerse.keys.sorted().map { Group(verse: $0, whole: false, items: byVerse[$0] ?? []) }
        if !whole.isEmpty { out.append(Group(verse: 0, whole: true, items: whole)) }
        return out
    }

    /// The group holding the verse being read: the last with a comment covering it, else the last
    /// starting on or before it (nil when every group starts later, or there's no verse).
    static func current(_ groups: [Group], verse: Int?) -> Group.ID? {
        guard let verse else { return nil }
        let verses = groups.filter { !$0.whole && $0.verse <= verse }
        return (verses.last { $0.items.contains { max($0.entry.last, $0.entry.verse) >= verse } } ?? verses.last)?.id
    }

    /// What a work has on the chapter: its comments, and its overview.
    static func count(_ work: OpenLibrary.ChapterCommentary) -> Int {
        work.entries.count + (work.overview == nil ? 0 : 1)
    }

    /// Your works in your order, each read on the chapter; works that aren't here are left out.
    static func works(_ ids: [String], read: (String) -> OpenLibrary.ChapterCommentary?) -> [OpenLibrary.ChapterCommentary] {
        var seen = Set<String>()
        return ids.compactMap { id in seen.insert(id).inserted ? read(id) : nil }
    }
}
