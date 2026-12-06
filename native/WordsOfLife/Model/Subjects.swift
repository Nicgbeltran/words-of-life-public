import Foundation

/// What the library is about (docs/lanes/library-topics.md, server/subjects.py): the subjects in
/// their areas (shared/subjects.json), and where each classic book section, Spurgeon sermon and
/// vault document is placed among them, read from subjects.sqlite3. "Subject" is a place on this
/// map; "topic" stays the name of a Nave's, Torrey's, Thompson or Manser entry (the Topics group).
final class Subjects {
    struct Subject: Identifiable, Hashable {
        var id: String
        var area: String
        var name: String
        var about: String
        var order: Int
        /// Works it is among the subjects of, and places (sections, sermons, documents) on it.
        var works: Int
        var sections: Int
        var sermons: Int
        var documents: Int
        var places: Int { sections + sermons + documents }
    }

    struct Area: Identifiable, Hashable {
        var id: String
        var name: String
        var about: String
        var subjects: [Subject]
    }

    /// A section, sermon or vault document placed on a subject.
    struct Place: Identifiable, Hashable {
        /// "section" (item "book|ord"), "sermon" (its row id), "vault" (the document's path).
        var kind: String
        var item: String
        /// "book:<id>", "sermons:spurgeon", "vault:<collection>".
        var work: String
        var title: String
        var words: Int
        var score: Double
        var id: String { kind + ":" + item }
    }

    /// A work's place on a subject: its share of it over the library's (how much it is about it).
    struct WorkScore: Identifiable, Hashable {
        var work: String
        var subject: Subject
        var score: Double
        /// Its places on the subject.
        var items: Int
        var id: String { work + "|" + subject.id }
    }

    private let db: SQLiteReader?
    var isAvailable: Bool { db != nil }
    private var areasCache: [Area]?
    private var byID: [String: Subject] = [:]

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: Self.fileName))
    }

    static let fileName = "subjects.sqlite3"

    private static let columns = "id,area,name,about,ord,works,sections,sermons,documents"

    private static func subject(_ r: SQLiteReader.Row, from i: Int32 = 0) -> Subject {
        Subject(id: r.text(i), area: r.text(i + 1), name: r.text(i + 2), about: r.text(i + 3), order: r.int(i + 4),
                works: r.int(i + 5), sections: r.int(i + 6), sermons: r.int(i + 7), documents: r.int(i + 8))
    }

    /// The areas in their order, each with its subjects.
    func areas() -> [Area] {
        if let areasCache { return areasCache }
        guard let db else { return [] }
        var subjects: [String: [Subject]] = [:]
        db.query("SELECT \(Self.columns) FROM subjects ORDER BY ord") { r in
            let s = Self.subject(r)
            subjects[s.area, default: []].append(s)
            byID[s.id] = s
        }
        var out: [Area] = []
        db.query("SELECT id,name,about FROM areas ORDER BY ord") { r in
            out.append(Area(id: r.text(0), name: r.text(1), about: r.text(2), subjects: subjects[r.text(0)] ?? []))
        }
        areasCache = out
        return out
    }

    func subject(_ id: String) -> Subject? {
        if byID.isEmpty { _ = areas() }
        return byID[id]
    }

    func area(_ id: String) -> Area? { areas().first { $0.id == id } }

    /// Subjects a search names: its name first, then the words it goes by ("rapture", "the
    /// believer's standing"), then a word of the name. Needs three letters.
    func named(_ text: String, most: Int = 6) -> [Subject] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 3, let db else { return [] }
        var ranked: [(rank: Int, places: Int, id: String)] = []
        var seen = Set<String>()
        func add(_ id: String, _ rank: Int) {
            guard !seen.contains(id), let s = subject(id) else { return }
            seen.insert(id)
            ranked.append((rank, -s.places, id))
        }
        for s in areas().flatMap(\.subjects) {
            let name = s.name.lowercased()
            if name == q || name == "the " + q { add(s.id, 0) } else if name.hasPrefix(q) || name.hasPrefix("the " + q) { add(s.id, 1) }
        }
        db.query("SELECT subject FROM subject_words WHERE word=? OR word=?", [q, "the " + q]) { add($0.text(0), 2) }
        db.query("SELECT DISTINCT subject FROM subject_words WHERE word LIKE ? LIMIT 20", [q + "%"]) { add($0.text(0), 3) }
        for s in areas().flatMap(\.subjects) where s.name.lowercased().contains(q) { add(s.id, 4) }
        return ranked.sorted { ($0.rank, $0.places, $0.id) < ($1.rank, $1.places, $1.id) }.prefix(most).compactMap { subject($0.id) }
    }

    /// The subject a theme names: its name, or one of the words it goes by ("rapture" names The
    /// rapture, "breaking of bread" The Lord's Supper); nil when it only shares a word with one.
    func exactly(_ text: String) -> Subject? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 3 else { return nil }
        if let s = areas().flatMap(\.subjects).first(where: { let n = $0.name.lowercased(); return n == q || n == "the " + q || "the " + n == q }) {
            return s
        }
        var found: Subject?
        db?.query("SELECT subject FROM subject_words WHERE word=? OR word=? LIMIT 1", [q, "the " + q]) { found = self.subject($0.text(0)) }
        return found
    }

    /// `named` on a worker, for a search field after a pause (wol-1015-topic-search-in-body). The
    /// areas are read here first, so the worker only reads what the main actor filled.
    @MainActor func namedLater(_ text: String, most: Int = 3) async -> [Subject] {
        _ = areas()
        return await LatestSearch.onWorker { self.named(text, most: most) }
    }

    /// The works most about a subject, most first: how much of each is about it, weighed by how many
    /// of its places are (one passing chapter in a small collection doesn't top a book on it).
    func works(on subject: String, most: Int = 40) -> [WorkScore] {
        guard let db, let s = self.subject(subject) else { return [] }
        var out: [WorkScore] = []
        db.query("SELECT work,score,items FROM work_subjects WHERE subject=? ORDER BY score*MIN(items,6) DESC LIMIT ?", [subject, most]) { r in
            out.append(WorkScore(work: r.text(0), subject: s, score: r.double(1), items: r.int(2)))
        }
        return out
    }

    /// The places most about a subject, best first; `kinds` limits them ("section", "sermon", "vault").
    func places(on subject: String, kinds: Set<String>? = nil, work: String? = nil, most: Int = 30) -> [Place] {
        guard let db else { return [] }
        var out: [Place] = []
        var sql = "SELECT kind,item,work,title,words,score FROM placed WHERE subject=?"
        var args: [Any?] = [subject]
        if let kinds, !kinds.isEmpty {
            sql += " AND kind IN (\(kinds.map { _ in "?" }.joined(separator: ",")))"
            args += Array(kinds.sorted())
        }
        if let work {
            sql += " AND work=?"
            args.append(work)
        }
        sql += " ORDER BY score DESC LIMIT ?"
        args.append(most)
        db.query(sql, args) { r in
            out.append(Place(kind: r.text(0), item: r.text(1), work: r.text(2), title: r.text(3), words: r.int(4), score: r.double(5)))
        }
        return out
    }

    /// A work's subjects, its own most first (Catalog's keys: "book:…", "vault:…", "sermons:spurgeon").
    func subjects(ofWork work: String) -> [WorkScore] {
        guard let db else { return [] }
        var out: [WorkScore] = []
        db.query("SELECT subject,score,items FROM work_subjects WHERE work=? ORDER BY rank", [work]) { r in
            if let s = subject(r.text(0)) { out.append(WorkScore(work: work, subject: s, score: r.double(1), items: r.int(2))) }
        }
        return out
    }

    /// Every work's subjects at once, for the Library's About filter: work → subject id → score.
    func allWorkScores() -> [String: [String: Double]] {
        guard let db else { return [:] }
        var out: [String: [String: Double]] = [:]
        db.query("SELECT work,subject,score FROM work_subjects") { out[$0.text(0), default: [:]][$0.text(1)] = $0.double(2) }
        return out
    }

    /// Every place of a kind with its subjects and how much ("vault": each vault document by its path),
    /// for works that are single places (the Library's Mine; lane reshelving).
    func placedScores(kind: String) -> [String: [String: Double]] {
        guard let db else { return [:] }
        var out: [String: [String: Double]] = [:]
        db.query("SELECT item,subject,score FROM placed WHERE kind=?", [kind]) { out[$0.text(0), default: [:]][$0.text(1)] = $0.double(2) }
        return out
    }

    /// One place's subjects, best first (a section "book|ord", a sermon's id, a document's path).
    func subjects(ofPlace kind: String, item: String) -> [Subject] {
        guard let db else { return [] }
        var out: [Subject] = []
        db.query("SELECT subject FROM placed WHERE kind=? AND item=? ORDER BY rank", [kind, item]) { if let s = subject($0.text(0)) { out.append(s) } }
        return out
    }

    /// Subjects near this one: the map's own neighbours, then those on the same places.
    func neighbours(of subject: String, most: Int = 8) -> [Subject] {
        guard let db else { return [] }
        var out: [Subject] = []
        db.query("SELECT other FROM subject_links WHERE subject=? ORDER BY ord LIMIT ?", [subject, most]) { if let s = self.subject($0.text(0)) { out.append(s) } }
        return out
    }

    /// Which Bible books the places on a subject cite, in the Bible's order.
    func bible(of subject: String) -> [(book: String, refs: Int)] {
        rows("SELECT book,refs FROM subject_bible WHERE subject=?", subject)
    }

    /// Which Bible books a work cites, in the Bible's order.
    func bible(ofWork work: String) -> [(book: String, refs: Int)] {
        rows("SELECT book,refs FROM work_bible WHERE work=?", work)
    }

    private func rows(_ sql: String, _ key: String) -> [(book: String, refs: Int)] {
        var found: [String: Int] = [:]
        db?.query(sql, [key]) { found[$0.text(0), default: 0] += $0.int(1) }
        return OriginalSearch.books.compactMap { b in found[b].map { (b, $0) } }
    }

    /// When the file was built, and how much it placed (Settings › Library).
    func counts() -> (items: Int, placed: Int)? {
        var out: (Int, Int)?
        db?.query("SELECT value FROM meta WHERE key='counts'") { r in
            if let data = r.text(0).data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                out = (o["items"] as? Int ?? 0, o["placed"] as? Int ?? 0)
            }
        }
        return out
    }
}
