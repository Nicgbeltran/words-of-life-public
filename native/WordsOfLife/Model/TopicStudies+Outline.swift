import Foundation
import SwiftData

// A topic study's shape beyond its items (lane w1-doctrine, docs/lanes/w1-doctrine.md): the headings he
// groups its items under, the summary he writes last, each passage's verse before and after, and the
// study read in Bible order with bands where each covenant begins. The items stay in the study's own
// `itemsJSON`, in his order (the data); headings only name which items sit under them, by their keys.

/// A name a topic study's items are grouped under, in order. Its own record (not a field of the study),
/// so headings added on two devices both survive CloudKit's merge; removing one only sets `removedAt`
/// and keeps its items, so Restore groups them again. It refers to its study by uid, as other records do.
/// The items under one heading are one field (`itemKeysJSON`), so grouping under the same heading is
/// last-write-wins across devices: Put under on two devices at once into one heading keeps one device's
/// list, and the other item goes back to No heading (nothing is lost, only where it was grouped).
@Model
final class TopicStudyHeading {
    var uid: String = ""
    var studyUID: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    /// Its place among the study's headings, lowest first.
    var position: Double = 0
    /// The keys (`StudyItem.key`) of the items under it, as JSON.
    @Attribute(.allowsCloudEncryption) var itemKeysJSON: String = "[]"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), studyUID: String, title: String, position: Double) {
        self.uid = uid
        self.studyUID = studyUID
        self.title = title
        self.position = position
    }
}

extension TopicStudies {
    // MARK: Headings, as values

    /// A heading as the outline reads it (a value, so the rules are plain functions with tests).
    struct Heading: Equatable, Identifiable {
        var uid: String
        var title: String
        var position: Double
        var keys: [String]
        var createdAt: Date
        var updatedAt: Date
        var removed: Bool
        var id: String { uid }
    }

    static func keys(_ json: String) -> [String] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String]) ?? []
    }

    static func heading(_ h: TopicStudyHeading) -> Heading {
        Heading(uid: h.uid, title: h.title, position: h.position, keys: keys(h.itemKeysJSON), createdAt: h.createdAt,
                updatedAt: h.updatedAt, removed: h.removedAt != nil)
    }

    /// Live headings in their order (position, then when made).
    static func ordered(_ headings: [Heading]) -> [Heading] {
        headings.filter { !$0.removed }.sorted { ($0.position, $0.createdAt, $0.uid) < ($1.position, $1.createdAt, $1.uid) }
    }

    /// The live heading an item shows under: of those naming it, the one changed last (a merge of two
    /// devices can leave an item under two; the next grouping clears the other).
    static func owner(of key: String, among headings: [Heading]) -> Heading? {
        headings.filter { !$0.removed && $0.keys.contains(key) }.max { ($0.updatedAt, $0.uid) < ($1.updatedAt, $1.uid) }
    }

    /// One part of the study's outline: the items under no heading (`heading` nil, always first), then
    /// each live heading with its items, every part in his order.
    struct Section: Identifiable {
        var heading: Heading?
        /// Each item with its place in the study's own list.
        var items: [(index: Int, item: StudyItem)]
        var id: String { heading?.uid ?? "" }
    }

    static func outline(_ items: [StudyItem], headings: [Heading]) -> [Section] {
        let live = ordered(headings)
        var under: [String: [(Int, StudyItem)]] = [:], loose: [(Int, StudyItem)] = []
        for (i, item) in items.enumerated() {
            if let h = owner(of: item.key, among: live) { under[h.uid, default: []].append((i, item)) } else { loose.append((i, item)) }
        }
        return [Section(heading: nil, items: loose)] + live.map { Section(heading: $0, items: under[$0.uid] ?? []) }
    }

    /// The study's items as the outline shows them (loose first, then heading by heading): what Markdown,
    /// print and `wol` follow.
    static func outlined(_ items: [StudyItem], headings: [Heading]) -> [(heading: String?, items: [StudyItem])] {
        outline(items, headings: headings).compactMap { s in
            s.heading == nil && s.items.isEmpty ? nil : (s.heading?.title, s.items.map(\.item))
        }
    }

    /// The study's list with one item moved up or down within its part of the outline (it trades places
    /// with its neighbour there); nil when it is already at that end.
    static func moving(_ items: [StudyItem], at index: Int, by step: Int, headings: [Heading]) -> [StudyItem]? {
        guard items.indices.contains(index) else { return nil }
        guard let section = outline(items, headings: headings).first(where: { $0.items.contains { $0.index == index } }),
              let at = section.items.firstIndex(where: { $0.index == index }) else { return nil }
        let other = at + step
        guard section.items.indices.contains(other) else { return nil }
        var next = items
        next.swapAt(index, section.items[other].index)
        return next
    }

    // MARK: Bible order and the covenants

    /// Where a covenant begins in the canon (books where the Bible puts them, never dated).
    struct Band: Equatable, Identifiable {
        var id: String
        var title: String
        /// Its first chapter: the book's place among the 66, and the chapter.
        var book: Int
        var chapter: Int
    }

    static let bands: [Band] = [
        Band(id: "creation", title: "Creation to the flood", book: 0, chapter: 1),
        Band(id: "noah", title: "The covenant with Noah", book: 0, chapter: 6),
        Band(id: "abraham", title: "The covenant with Abraham", book: 0, chapter: 12),
        Band(id: "moses", title: "The covenant with Moses at Sinai", book: 1, chapter: 19),
        Band(id: "david", title: "The covenant with David", book: 9, chapter: 7),
        Band(id: "new", title: "The new covenant", book: 39, chapter: 1),
    ]

    static func canon(_ book: String) -> Int? { OriginalSearch.bookIndex[book == "Psalm" ? "Psalms" : book] }

    /// The band a chapter falls in; nil for a book outside the 66.
    static func band(book: String, chapter: Int) -> Band? {
        guard let b = canon(book) else { return nil }
        return bands.last { ($0.book, $0.chapter) <= (b, chapter) }
    }

    /// Where an item sits in the Bible: a passage's first verse, a note's NASB95 words (`notePlace`, nil
    /// for a note on a book or no longer here); nil for everything else.
    static func place(_ item: StudyItem, notePlace: (String) -> (book: String, chapter: Int, verse: Int)?) -> (book: String, chapter: Int, verse: Int)? {
        switch item.kind {
        case "passage": return (item.place("book"), item.number("chapter"), item.number("start"))
        case "note": return notePlace(item.place("note_id"))
        default: return nil
        }
    }

    /// The study in Bible order: each covenant's band with its items (Genesis to Revelation, then his
    /// order), bands with nothing left out; then what is on no one passage, in his order. A view only.
    struct BibleOrder {
        var bands: [(band: Band, items: [(index: Int, item: StudyItem)])]
        var other: [(index: Int, item: StudyItem)]
    }

    static func bibleOrder(_ items: [StudyItem], notePlace: (String) -> (book: String, chapter: Int, verse: Int)?) -> BibleOrder {
        var placed: [(key: (Int, Int, Int, Int), band: Band, index: Int, item: StudyItem)] = []
        var other: [(index: Int, item: StudyItem)] = []
        for (i, item) in items.enumerated() {
            if let p = place(item, notePlace: notePlace), let b = canon(p.book), let found = band(book: p.book, chapter: p.chapter) {
                placed.append(((b, p.chapter, p.verse, i), found, i, item))
            } else {
                other.append((i, item))
            }
        }
        placed.sort { (l, r) -> Bool in l.key < r.key }
        var out: [(band: Band, items: [(index: Int, item: StudyItem)])] = []
        for each in bands {
            var mine: [(index: Int, item: StudyItem)] = []
            for p in placed where p.band.id == each.id { mine.append((index: p.index, item: p.item)) }
            if !mine.isEmpty { out.append((band: each, items: mine)) }
        }
        return BibleOrder(bands: out, other: other)
    }

    // MARK: A passage's verse before and after

    struct ContextVerse: Equatable {
        var reference: String
        var text: String
    }

    /// The verse before a passage and the verse after it, in NASB95; at a chapter's edge the neighbouring
    /// chapter's (its last verse before, its first after), with its reference. `verse` reads one verse
    /// (nil where the library hasn't it), `lastVerse` a chapter's last verse number.
    static func context(book: String, chapter: Int, start: Int, end: Int,
                        verse: (String, Int, Int) -> String?, lastVerse: (String, Int) -> Int?) -> (before: ContextVerse?, after: ContextVerse?) {
        let name = book == "Psalms" ? "Psalm" : book
        var before: ContextVerse?, after: ContextVerse?
        if start > 1, let text = verse(book, chapter, start - 1) {
            before = ContextVerse(reference: "\(name) \(chapter):\(start - 1)", text: text)
        } else if start <= 1, chapter > 1, let last = lastVerse(book, chapter - 1), let text = verse(book, chapter - 1, last) {
            before = ContextVerse(reference: "\(name) \(chapter - 1):\(last)", text: text)
        }
        if let text = verse(book, chapter, end + 1) {
            after = ContextVerse(reference: "\(name) \(chapter):\(end + 1)", text: text)
        } else if let last = lastVerse(book, chapter), end >= last, let text = verse(book, chapter + 1, 1) {
            after = ContextVerse(reference: "\(name) \(chapter + 1):1", text: text)
        }
        return (before, after)
    }

    /// The passages whose verse before and after aren't read yet (`have`: the keys read), each once.
    /// A passage's context hangs on the passage alone, so a read is kept by its key across ↑ ↓, Put
    /// under and removals; only a passage new to the study is read.
    static func contextToRead(_ items: [StudyItem], have: Set<String>) -> [StudyItem] {
        var seen = have
        return items.filter { $0.kind == "passage" && seen.insert($0.key).inserted }
    }

    /// Work cut into runs of `size`, each run one MainSteps turn (native/AGENTS.md: pace main-actor work).
    static func batches<T>(_ all: [T], of size: Int) -> [[T]] {
        stride(from: 0, to: all.count, by: max(1, size)).map { Array(all[$0..<min($0 + max(1, size), all.count)]) }
    }

    // MARK: The archive: a study's summary and headings ride in its topic_studies row

    static func headingRow(_ h: TopicStudyHeading) -> [String: Any] {
        ["id": h.uid, "title": h.title, "position": h.position, "items": keys(h.itemKeysJSON), "created_at": StudyExport.iso(h.createdAt),
         "updated_at": StudyExport.iso(h.updatedAt), "removed_at": StudyExport.iso(h.removedAt)]
    }

    /// A study's headings from its archive row; those already here (by uid) are left alone.
    @MainActor
    static func importHeadings(_ rows: [[String: Any]], study: String, context: ModelContext) -> Int {
        let have = Set(((try? context.fetch(FetchDescriptor<TopicStudyHeading>())) ?? []).map(\.uid))
        var added = 0
        for r in rows {
            guard let uid = r["id"] as? String, !uid.isEmpty, !have.contains(uid), let title = r["title"] as? String else { continue }
            let h = TopicStudyHeading(uid: uid, studyUID: study, title: title, position: (r["position"] as? NSNumber)?.doubleValue ?? 0)
            h.itemKeysJSON = json((r["items"] as? [String]) ?? [])
            h.createdAt = WebImport.date(r["created_at"]) ?? .now
            h.updatedAt = WebImport.date(r["updated_at"]) ?? h.createdAt
            h.removedAt = WebImport.date(r["removed_at"])
            context.insert(h)
            added += 1
        }
        return added
    }
}

// MARK: Changing headings and the summary

extension StudyActions {
    /// A study's headings, removed ones too, in their order.
    func studyHeadings(_ studyUID: String) -> [TopicStudyHeading] {
        fetch(TopicStudyHeading.self, #Predicate { $0.studyUID == studyUID })
            .sorted { ($0.position, $0.createdAt, $0.uid) < ($1.position, $1.createdAt, $1.uid) }
    }

    func studyHeading(_ uid: String) -> TopicStudyHeading? {
        fetch(TopicStudyHeading.self, #Predicate { $0.uid == uid }).first
    }

    private func headingTitle(_ value: String, study: TopicStudy, except: String? = nil) throws -> String {
        let title = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...120).contains(title.count) else { throw Problem.message("Give the heading a name of up to 120 characters") }
        if studyHeadings(study.uid).contains(where: { $0.removedAt == nil && $0.uid != except && $0.title.lowercased() == title.lowercased() }) {
            throw Problem.message("“\(study.title)” has a heading “\(title)” already")
        }
        return title
    }

    private func liveStudy(_ study: TopicStudy) throws {
        guard study.deletedAt == nil else { throw Problem.message("That study is not found (it may be removed)") }
    }

    /// A new heading after the study's others (empty until items are put under it).
    @discardableResult
    func addHeading(to study: TopicStudy, title: String) throws -> TopicStudyHeading {
        try requireHistoryNow()
        try liveStudy(study)
        let name = try headingTitle(title, study: study)
        let last = studyHeadings(study.uid).map(\.position).max() ?? 0
        let heading = TopicStudyHeading(studyUID: study.uid, title: name, position: last + 1)
        context.insert(heading)
        study.updatedAt = .now
        log("study-heading-added", heading.uid, name)
        try context.save()
        return heading
    }

    /// Renames a heading; `expectedTitle`: its name when his typing began (changed since, refused).
    func renameHeading(_ heading: TopicStudyHeading, title: String, expectedTitle: String? = nil) throws {
        try requireHistoryNow()
        guard let study = topicStudy(heading.studyUID) else { throw Problem.message("That heading's study isn't here") }
        try liveStudy(study)
        if let expectedTitle, heading.title != expectedTitle { throw TopicStudies.ChangedElsewhere() }
        heading.title = try headingTitle(title, study: study, except: heading.uid)
        heading.updatedAt = .now
        study.updatedAt = .now
        log("study-heading-renamed", heading.uid, heading.title)
        try context.save()
    }

    /// Moves a live heading up (-1) or down (+1) among the study's live headings.
    func moveHeading(_ heading: TopicStudyHeading, by step: Int) throws {
        try requireHistoryNow()
        guard let study = topicStudy(heading.studyUID) else { throw Problem.message("That heading's study isn't here") }
        try liveStudy(study)
        let live = studyHeadings(study.uid).filter { $0.removedAt == nil }
        guard let at = live.firstIndex(where: { $0.uid == heading.uid }) else { throw Problem.message("That heading is removed") }
        let other = at + step
        guard live.indices.contains(other) else { return }
        // Positions are renumbered in order, then the two trade, so equal positions (two devices) can't stick.
        for (i, h) in live.enumerated() where h.position != Double(i + 1) { h.position = Double(i + 1) }
        (live[at].position, live[other].position) = (live[other].position, live[at].position)
        live[at].updatedAt = .now
        live[other].updatedAt = .now
        study.updatedAt = .now
        log("study-heading-moved", heading.uid, heading.title)
        try context.save()
    }

    /// Removes a heading (kept, with its items' grouping, to restore) or restores it. Restored, it leaves
    /// out the items grouped under another heading since.
    func removeHeading(_ heading: TopicStudyHeading, restore: Bool = false) throws {
        try requireHistoryNow()
        guard let study = topicStudy(heading.studyUID) else { throw Problem.message("That heading's study isn't here") }
        try liveStudy(study)
        if restore {
            guard heading.removedAt != nil else { return }
            let others = studyHeadings(study.uid).filter { $0.removedAt == nil && $0.uid != heading.uid }
            guard !others.contains(where: { $0.title.lowercased() == heading.title.lowercased() }) else {
                throw Problem.message("“\(study.title)” has a heading “\(heading.title)” already: rename that one first")
            }
            let taken = Set(others.flatMap { TopicStudies.keys($0.itemKeysJSON) })
            heading.itemKeysJSON = TopicStudies.json(TopicStudies.keys(heading.itemKeysJSON).filter { !taken.contains($0) })
            heading.removedAt = nil
        } else {
            guard heading.removedAt == nil else { return }
            heading.removedAt = .now
        }
        heading.updatedAt = .now
        study.updatedAt = .now
        log(restore ? "study-heading-restored" : "study-heading-removed", heading.uid, heading.title)
        try context.save()
    }

    /// Puts items (by their keys, all in the study) under a heading, out of any other; `heading` nil takes
    /// them out of every heading. Returns how many changed place.
    @discardableResult
    func group(_ study: TopicStudy, keys: [String], under heading: TopicStudyHeading?) throws -> Int {
        try requireHistoryNow()
        try liveStudy(study)
        let held = Set(TopicStudies.items(study).map(\.key))
        guard !keys.isEmpty else { return 0 }
        guard keys.allSatisfy(held.contains) else { throw Problem.message("Only items in “\(study.title)” can be put under its headings") }
        if let heading {
            guard heading.studyUID == study.uid else { throw Problem.message("That heading is in another study") }
            guard heading.removedAt == nil else { throw Problem.message("That heading is removed: restore it first") }
        }
        let wanted = Set(keys)
        let before = TopicStudies.outline(TopicStudies.items(study), headings: studyHeadings(study.uid).map(TopicStudies.heading))
        let was = Dictionary(before.flatMap { s in s.items.map { ($0.item.key, s.heading?.uid ?? "") } }, uniquingKeysWith: { a, _ in a })
        for h in studyHeadings(study.uid) where h.removedAt == nil && h.uid != heading?.uid {
            let mine = TopicStudies.keys(h.itemKeysJSON)
            let kept = mine.filter { !wanted.contains($0) }
            if kept.count != mine.count {
                h.itemKeysJSON = TopicStudies.json(kept)
                h.updatedAt = .now
            }
        }
        if let heading {
            var list = TopicStudies.keys(heading.itemKeysJSON)
            for key in keys where !list.contains(key) { list.append(key) }
            heading.itemKeysJSON = TopicStudies.json(list)
            heading.updatedAt = .now
        }
        study.updatedAt = .now
        log("study-grouped", study.uid, heading?.title ?? "no heading")
        try context.save()
        return wanted.filter { (was[$0] ?? "") != (heading?.uid ?? "") }.count
    }
}
