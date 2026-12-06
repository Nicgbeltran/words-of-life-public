import Foundation

/// A. T. Robertson's Harmony of the Gospels (1922, on Broadus's), as server/harmony.py reads it
/// into library.sqlite3: fourteen parts, each with Robertson's period, and 184 sections (with § 54's
/// and § 64's parts) in his order, each with the Gospel passages it sets side by side and his notes.
/// The Harmony view (HarmonyViews.swift) opens a section with the Gospels side by side in your
/// NASB95; Robertson printed the Revised Version, which stays in the book (Classic books). The order
/// and the dates are his reconstruction, and the view says so.
extension OpenLibrary {
    struct HarmonySection: Hashable, Identifiable {
        var id: String
        /// "72", "128a", "64.1a" (a part of § 64).
        var label: String
        var title: String
        /// The section a part belongs to ("64" for "64.1a").
        var parent: String?
        var part: Int
        var refs: [Ref]
    }
    struct HarmonyPart: Identifiable {
        var part: Int
        /// "Part VIII"
        var label: String
        var title: String
        /// Robertson's sections and dates for the part ("§§ 72-95. (Probably Passover in A.D. 29 …)").
        var period: String
        var intro: String
        var sections: [HarmonySection]
        var id: Int { part }
    }
    struct HarmonyDetail {
        var section: HarmonySection
        var part: HarmonyPart?
        var notes: [String]
        /// § 64's parts, for § 64.
        var children: [HarmonySection]
        /// The numbered sections before and after it.
        var previous: String?
        var next: String?
        var source: Source?
    }

    static let harmonySource = "robertson-harmony"

    var hasHarmony: Bool {
        var found = false
        query("SELECT 1 FROM sqlite_master WHERE name='harmony_sections'") { _ in found = true }
        return found
    }

    private func harmonyRefs() -> [String: [Ref]] {
        var refs: [String: [Ref]] = [:]
        query("SELECT section,book,start,finish FROM harmony_passages WHERE source=? ORDER BY section, ord", [Self.harmonySource]) {
            refs[$0.text(0), default: []].append(Ref(book: $0.text(1), start: $0.int(2), finish: $0.int(3)))
        }
        return refs
    }

    private static func harmonySection(_ r: SQLiteReader.Row, refs: [Ref]) -> HarmonySection {
        let parent = r.text(3)
        return HarmonySection(id: r.text(0), label: r.text(1), title: r.text(2), parent: parent.isEmpty ? nil : parent, part: r.int(4), refs: refs)
    }

    /// The parts in order, each with its sections in Robertson's order.
    func harmonyParts() -> [HarmonyPart] {
        guard hasHarmony else { return [] }
        let refs = harmonyRefs()
        var parts: [HarmonyPart] = []
        query("SELECT part,label,title,period,intro FROM harmony_parts WHERE source=? ORDER BY part", [Self.harmonySource]) {
            parts.append(HarmonyPart(part: $0.int(0), label: $0.text(1), title: $0.text(2), period: $0.text(3), intro: $0.text(4), sections: []))
        }
        var index = Dictionary(uniqueKeysWithValues: parts.enumerated().map { ($0.element.part, $0.offset) })
        query("SELECT id,label,title,parent,part FROM harmony_sections WHERE source=? ORDER BY ord", [Self.harmonySource]) { r in
            let s = Self.harmonySection(r, refs: refs[r.text(0)] ?? [])
            if let i = index[s.part] { parts[i].sections.append(s) } else {
                index[s.part] = parts.count
                parts.append(HarmonyPart(part: s.part, label: "Part \(s.part)", title: "", period: "", intro: "", sections: [s]))
            }
        }
        return parts
    }

    /// One section with its part, Robertson's notes, its own parts and its neighbours.
    func harmonySection(_ id: String) -> HarmonyDetail? {
        guard hasHarmony else { return nil }
        var refs: [Ref] = []
        query("SELECT book,start,finish FROM harmony_passages WHERE source=? AND section=? ORDER BY ord", [Self.harmonySource, id]) {
            refs.append(Ref(book: $0.text(0), start: $0.int(1), finish: $0.int(2)))
        }
        var found: HarmonyDetail?, order = 0
        query("SELECT id,label,title,parent,part,notes,ord FROM harmony_sections WHERE source=? AND id=?", [Self.harmonySource, id]) { r in
            found = HarmonyDetail(section: Self.harmonySection(r, refs: refs),
                                  notes: r.text(5).components(separatedBy: "\n\n").filter { !$0.isEmpty }, children: [])
            order = r.int(6)
        }
        guard var detail = found else { return nil }
        let all = harmonyRefs()
        query("SELECT id,label,title,parent,part FROM harmony_sections WHERE source=? AND parent=? ORDER BY ord", [Self.harmonySource, id]) {
            detail.children.append(Self.harmonySection($0, refs: all[$0.text(0)] ?? []))
        }
        query("SELECT part,label,title,period,intro FROM harmony_parts WHERE source=? AND part=?", [Self.harmonySource, detail.section.part]) {
            detail.part = HarmonyPart(part: $0.int(0), label: $0.text(1), title: $0.text(2), period: $0.text(3), intro: $0.text(4), sections: [])
        }
        query("SELECT id FROM harmony_sections WHERE source=? AND parent IS NULL AND ord<? ORDER BY ord DESC LIMIT 1", [Self.harmonySource, order]) {
            detail.previous = $0.text(0)
        }
        query("SELECT id FROM harmony_sections WHERE source=? AND parent IS NULL AND ord>? ORDER BY ord LIMIT 1", [Self.harmonySource, order]) {
            detail.next = $0.text(0)
        }
        detail.source = sources(kind: "harmony").first
        return detail
    }

    /// The sections setting these verses beside the other Gospels, the most particular first
    /// (§ 64.1a before § 64): the way from a Gospel passage to the harmony.
    func harmonySections(book: String, chapter: Int, start: Int, end: Int) -> [HarmonySection] {
        guard hasHarmony else { return [] }
        let all = harmonyRefs()
        var found: [HarmonySection] = []
        query("""
            SELECT DISTINCT s.id,s.label,s.title,s.parent,s.part,s.ord FROM harmony_passages p
            JOIN harmony_sections s ON s.source=p.source AND s.id=p.section
            WHERE p.source=? AND p.book=? AND p.start<=? AND p.finish>=? ORDER BY s.parent IS NULL, s.ord
            """, [Self.harmonySource, book, Self.position(chapter, end), Self.position(chapter, start)]) {
            found.append(Self.harmonySection($0, refs: all[$0.text(0)] ?? []))
        }
        return found
    }

    /// A passage's verses in your NASB95, across chapters where it runs on ("John 2:23–3:21"):
    /// [(chapter, verse)], at most `most`.
    static func verses(of ref: Ref, most: Int = 120, verses: (String, Int, Int, Int, Int) -> [Verse]) -> [(chapter: Int, verse: Verse)] {
        let (c1, v1) = unposition(ref.start), (c2, v2) = unposition(ref.finish)
        var found: [(chapter: Int, verse: Verse)] = []
        for c in c1...max(c1, c2) where found.count < most {
            let first = c == c1 ? max(1, v1) : 1, last = c == c2 ? v2 : 999
            found += verses(ref.book, c, first, last, most - found.count).map { (c, $0) }
        }
        return found
    }
}
