import Foundation

/// The Cross refs band's line saying where the New Testament uses a verse (lane used-in-the-nt;
/// docs/lanes/used-in-the-nt.md). The author, 2026-11-27: "go M5" (marks for where the New Testament
/// quotes an Old Testament verse, from Beale and Carson's links). Decision 178 keeps markers off the
/// verses, so it's a line in the band: "Used in the New Testament: Matt 1:23 · Luke 1:27" on an Old
/// Testament verse, "From the Old Testament: Isa 7:14" on a New Testament one. The pairs come from
/// the library's `nt_uses` table (OpenLibrary.ntUses). Pure logic, tested in NTUsesLineTests; the
/// views are in Views/ColumnCrossRefs.swift.
enum NTUsesLine {
    /// The most references the folded line shows before "+N more" (the band's own wording).
    static let most = 3

    /// A use's label the band's short way ("Matt 1:23", StudyColumn.short), across chapters too
    /// ("Isa 52:13–53:12", as the Python read prints it; the review, 2026-11-27).
    static func label(_ use: OpenLibrary.NTUse) -> String {
        let p = passage(use)
        let first = p.verse ?? 1
        if let endChapter = p.endChapter { return StudyColumn.short(p.book, p.chapter, first, first) + "–\(endChapter):\(p.endVerse ?? 1)" }
        return StudyColumn.short(p.book, p.chapter, first, p.endVerse ?? first)
    }

    /// The whole passage a use names, across chapters too, for its link.
    static func passage(_ use: OpenLibrary.NTUse) -> PassageRef {
        let (c1, v1) = OpenLibrary.unposition(use.ref.start), (c2, v2) = OpenLibrary.unposition(use.ref.finish)
        let first = max(1, v1)
        if c2 != c1 { return PassageRef(book: use.ref.book, chapter: c1, verse: first, endChapter: c2, endVerse: max(1, v2)) }
        return PassageRef(book: use.ref.book, chapter: c1, verse: first, endVerse: v2 > first ? v2 : nil)
    }

    /// The uses' part of a line: the first `shown` labels, then "+N more" for the rest.
    static func row(_ uses: [OpenLibrary.NTUse], shown: Int = most) -> String {
        let labels = uses.prefix(shown).map(label)
        let more = uses.count - labels.count
        return (labels + (more > 0 ? ["+\(more) more"] : [])).joined(separator: " · ")
    }

    /// Each label's passage link (PassageLinks), for CrossReferencePreview.linked.
    static func links(_ uses: [OpenLibrary.NTUse]) -> [String: String] {
        Dictionary(uses.map { (label($0), PassageLinks.url(passage($0)).absoluteString) }, uniquingKeysWith: { a, _ in a })
    }

    /// The cross references left for the band's strongest line: none that the uses line shows, so a
    /// reference is never in one band twice (a cross reference inside a use's passage is that use).
    static func rest(_ refs: [ReferenceData.CrossRef], without uses: [OpenLibrary.NTUse]) -> [ReferenceData.CrossRef] {
        refs.filter { r in
            let at = OpenLibrary.position(r.chapter, r.start)
            return !uses.contains { $0.ref.book == r.book && $0.ref.start <= at && at <= $0.ref.finish }
        }
    }

    /// The Beale and Carson link's choices on an Old Testament verse: each use it discusses, by its
    /// section ("Beale–Carson on Matt 1:23"); none on a New Testament verse, where Every work's card
    /// and the commentary menu already reach it.
    static func discussions(_ found: OpenLibrary.NTUses) -> [(title: String, section: Int)] {
        guard found.old else { return [] }
        var seen = Set<Int>()
        return found.uses.compactMap { use in
            guard let section = use.section, seen.insert(section).inserted else { return nil }
            return ("Beale–Carson on \(label(use))", section)
        }
    }

    /// The folded band's uses in a row of `letters` letters: up to three that fit after the heading,
    /// then "+N more" (GlossLayout.referenceRows, so the count is never cut off in a slim stacked
    /// tile or beside the drawing box), and the letters left for the strongest line after it (its dots
    /// counted); under 12 there's no room for one more reference, so 0.
    static func folded(_ uses: [OpenLibrary.NTUse], heading: String, letters: Int) -> (row: String, restLetters: Int) {
        let room = max(12, letters - heading.count - 2)
        let row = GlossLayout.referenceRows(uses.prefix(most).map(label), total: uses.count, letters: room, rows: 1).first ?? ""
        let left = letters - (heading.count + 2 + row.count + 3)
        return (row, left >= 12 ? left : 0)
    }
}
