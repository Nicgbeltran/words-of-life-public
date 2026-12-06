import Foundation

/// Scanned books kept as their printed pages (docs/native-plan.md decision 69): Moulton and
/// Milligan's Vocabulary of the Greek Testament, Trench's Synonyms (1857), Gesenius–Kautzsch–Cowley
/// (1910), Charles's Pseudepigrapha (1913, vol. II) and Strong's Systematic Theology I (1907).
/// server/facsimiles.py writes `facsimiles.sqlite3` and puts each PDF beside it
/// (`facsimile-<id>.pdf`); both reach iPhone and iPad with the library (ReferenceSync). The
/// index here is the only reading of them: the contents as printed (typed by hand from each
/// book's contents pages), printed page numbers, a Greek word's page (by Strong's number), a §,
/// and Charles's works by chapter. The scans' own text layers are OCR: searched, never shown as
/// checked text. The same file lists the WEB recording's chapters (ChapterAudio).
final class Facsimiles {
    struct Work: Identifiable, Hashable {
        var id: String
        var title: String
        var short: String
        var author: String
        var edition: String
        var about: String
        var licence: String
        var source: String
        var file: String
        var pages: Int
        var bytes: Int
        /// The scan has a text layer (OCR) PDFKit can search; Strong's page images have none.
        var searchable: Bool
        /// What it opens by, in words: "Greek word", "§", "work and chapter", "section".
        var opens: String
    }

    /// A place to open: a contents row, a Greek word's entry, a §, a chapter, a printed page.
    struct Place: Identifiable, Hashable {
        var facsimile: String
        var kind: String
        var key: String
        var title: String
        /// The scan's page (0-based), and the last it may be on when the index isn't sure.
        var page: Int
        var last: Int
        /// The page as printed ("379", "xiv"); empty for an unnumbered page.
        var printed: String
        var certain: Bool
        var depth = 0
        var id: String { "\(facsimile)|\(kind)|\(key)|\(page)|\(title)" }

        /// "p. 379", "pp. 379–380", or "scan page 12" for an unnumbered one.
        func pageLabel(_ facsimiles: Facsimiles) -> String {
            let first = printed.isEmpty ? "scan page \(page + 1)" : "p. \(printed)"
            guard last > page else { return first }
            let end = facsimiles.label(facsimile, page: last)
            return end.isEmpty || printed.isEmpty ? first : "pp. \(printed)–\(end)"
        }
    }

    static let shared = Facsimiles()

    private let db: SQLiteReader?
    let folder: URL
    var isAvailable: Bool { db != nil && !works().isEmpty }

    init(folder: URL = ReferenceData.folder) {
        self.folder = folder
        db = SQLiteReader(folder.appending(path: "facsimiles.sqlite3"))
    }

    func works() -> [Work] {
        var out: [Work] = []
        db?.query("SELECT id, title, short, author, edition, about, licence, source, file, pages, bytes, searchable, opens FROM facsimiles ORDER BY ord") { r in
            out.append(Work(id: r.text(0), title: r.text(1), short: r.text(2), author: r.text(3), edition: r.text(4), about: r.text(5),
                            licence: r.text(6), source: r.text(7), file: r.text(8), pages: r.int(9), bytes: r.int(10),
                            searchable: r.int(11) != 0, opens: r.text(12)))
        }
        return out
    }

    func work(_ id: String) -> Work? { works().first { $0.id == id } }

    /// The PDF on this device, if it's here (iPhone and iPad get it with the library).
    func url(of work: Work) -> URL? {
        let url = folder.appending(path: work.file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Pages as printed

    /// Each scan page's printed label (page index → "379", "xiv").
    func labels(_ id: String) -> [Int: String] {
        var out: [Int: String] = [:]
        db?.query("SELECT page, label FROM pages WHERE facsimile=?", [id]) { out[$0.int(0)] = $0.text(1) }
        return out
    }

    func label(_ id: String, page: Int) -> String {
        var found = ""
        db?.query("SELECT label FROM pages WHERE facsimile=? AND page=?", [id, page]) { found = $0.text(0) }
        return found
    }

    /// The scan page a printed page is on ("213", "xiv"), counted on from the nearest numbered page
    /// before it across an unnumbered stretch (server/facsimiles.py `page_of`).
    static func page(of printed: String, in labels: [Int: String], count: Int) -> Int? {
        let wanted = printed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return nil }
        if let exact = labels.filter({ $0.value.lowercased() == wanted }).map(\.key).min() { return exact }
        guard let n = Int(wanted) else { return nil }
        let before = labels.compactMap { page, label in Int(label).map { (page: page, number: $0) } }.filter { $0.number < n }
        guard let best = before.max(by: { $0.number < $1.number }) else { return nil }
        let page = best.page + n - best.number
        return page < count ? page : nil
    }

    func page(_ id: String, printed: String) -> Int? {
        Self.page(of: printed, in: labels(id), count: work(id)?.pages ?? 0)
    }

    // MARK: The index

    private func places(_ sql: String, _ args: [Any?]) -> [Place] {
        var out: [Place] = []
        db?.query(sql, args) { r in
            out.append(Place(facsimile: r.text(0), kind: r.text(1), key: r.text(2), title: r.text(3), page: r.int(4),
                             last: r.optionalInt(5) ?? r.int(4), printed: r.text(6), certain: r.int(7) != 0, depth: r.int(8)))
        }
        return out
    }

    private static let placeColumns = "e.facsimile, e.kind, e.key, e.title, e.page, e.last, COALESCE(p.label, ''), e.certain, 0 "
        + "FROM entries e LEFT JOIN pages p ON p.facsimile=e.facsimile AND p.page=e.page"

    /// Its contents as printed, each row with its depth (a part, a chapter, a §…).
    func contents(_ id: String) -> [Place] {
        places("SELECT c.facsimile, 'contents', COALESCE(c.key, ''), c.title, c.page, c.page, COALESCE(p.label, c.label), 1, c.depth "
               + "FROM contents c LEFT JOIN pages p ON p.facsimile=c.facsimile AND p.page=c.page WHERE c.facsimile=? ORDER BY c.ord", [id])
    }

    /// The entries for a Greek word (Moulton–Milligan's page, Trench's group), by its Strong's number
    /// (G3056, and G3056G for the same word told apart).
    func places(strong: String) -> [Place] {
        let base = String(strong.prefix(5))
        guard base.count == 5 else { return [] }
        return places("SELECT \(Self.placeColumns) WHERE e.kind='strong' AND (e.key=? OR e.key GLOB ?) ORDER BY e.facsimile='moulton-milligan' DESC, e.page",
                      [base, base + "[A-Z]"])
            .reduce(into: [Place]()) { found, p in
                if !found.contains(where: { $0.facsimile == p.facsimile && $0.page == p.page }) { found.append(p) }
            }
    }

    /// A Greek word as the alphabet sorts it: lower case, no accents or breathings, σ for ς
    /// (server/facsimiles.py `plain_greek`).
    static func plainGreek(_ word: String) -> String {
        // By scalars: a letter and its accent, decomposed, are still one Character.
        let letters = Set("αβγδεζηθικλμνξοπρστυφχψω".unicodeScalars)
        var out = String.UnicodeScalarView()
        for scalar in word.lowercased().decomposedStringWithCanonicalMapping.replacingOccurrences(of: "ς", with: "σ").unicodeScalars
        where letters.contains(scalar) { out.append(scalar) }
        return String(out)
    }

    /// The words whose plain spelling starts with what's typed (λογ → λόγος, λογίζομαι…), in one scan.
    func places(lemmaStartingWith key: String, in id: String, most: Int) -> [Facsimiles.Place] {
        guard !key.isEmpty else { return [] }
        let found = places("SELECT \(Self.placeColumns) WHERE e.facsimile=? AND e.kind='strong' ORDER BY e.page", [id])
        var seen = Set<String>()
        return found.filter { Self.plainGreek($0.title).hasPrefix(key) && seen.insert($0.title).inserted }
            .sorted { ($0.title.count, $0.page) < ($1.title.count, $1.page) }
            .prefix(most).map { $0 }
    }

    /// A § of Gesenius (52, 84a) or Trench (xii), or a section of Strong's by its number in the list.
    func section(_ id: String, _ key: String) -> Place? {
        let k = key.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "§ ")).lowercased()
        return places("SELECT \(Self.placeColumns) WHERE e.facsimile=? AND e.kind='section' AND lower(e.key)=?", [id, k]).first
    }

    /// One of Charles's works ("1-enoch") or its chapter ("1-enoch 6").
    func chapter(_ key: String) -> Place? {
        places("SELECT \(Self.placeColumns) WHERE e.kind=? AND e.key=?", [key.contains(" ") ? "chapter" : "work", key]).first
    }

    /// A work's chapters in order (Charles: "1-enoch" → 1 Enoch 1, 2…).
    func chapters(of work: String) -> [Place] {
        places("SELECT \(Self.placeColumns) WHERE e.kind='chapter' AND e.key LIKE ? ORDER BY e.page, e.rowid", [work + " %"])
            .sorted { (Int($0.key.split(separator: " ").last ?? "") ?? 0) < (Int($1.key.split(separator: " ").last ?? "") ?? 0) }
    }

    /// Typed words to a place: "1 Enoch 6", "Jubilees 21:3", "Testament of Levi 3" (Charles); "§ 52",
    /// "84a" (Gesenius), "xii" (Trench); or a printed page ("213", "p. 213").
    func find(_ id: String, _ typed: String) -> Place? {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if id == "charles-pseudepigrapha", let key = Self.charlesKey(text), let found = chapter(key) { return found }
        let bare = text.lowercased().replacingOccurrences(of: "p.", with: "").trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("§") || (id == "trench-synonyms" && Facsimiles.isRoman(bare) && !text.lowercased().hasPrefix("p")) {
            if let found = section(id, text) { return found }
        }
        if id == "gesenius-kautzsch-cowley", bare.last?.isLetter == true, let found = section(id, bare) { return found }
        if let page = page(id, printed: bare) {
            return Place(facsimile: id, kind: "page", key: bare, title: "p. \(bare)", page: page, last: page,
                         printed: label(id, page: page), certain: true)
        }
        return nil
    }

    static func isRoman(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { "ivxlcdm".contains($0) }
    }

    /// Charles's works by name ("1 Enoch 6" → "1-enoch 6"), as server/facsimiles.py `chapter_key`.
    static func charlesKey(_ typed: String) -> String? {
        var text = typed.lowercased().replacingOccurrences(of: ".", with: "").trimmingCharacters(in: .whitespaces)
        var number: String?
        if let m = text.range(of: #"\s(\d+)(:\d+)?$"#, options: .regularExpression) {
            number = String(text[m]).trimmingCharacters(in: .whitespaces).components(separatedBy: ":").first
            text = String(text[..<m.lowerBound])
        }
        for prefix in ["the book of ", "book of ", "the "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        let tribe = text.replacingOccurrences(of: "testament of ", with: "")
        let work: String?
        if tribes.contains(tribe), text.hasPrefix("testament") || tribe == text {
            work = "testament-\(tribe)"
        } else {
            work = charlesNames[text]
        }
        guard let work else { return nil }
        return number.map { "\(work) \($0)" } ?? work
    }

    static let tribes = ["reuben", "simeon", "levi", "judah", "issachar", "zebulun", "dan", "naphtali", "gad", "asher", "joseph", "benjamin"]
    static let charlesNames: [String: String] = [
        "jubilees": "jubilees", "jub": "jubilees", "aristeas": "aristeas", "letter of aristeas": "aristeas",
        "martyrdom of isaiah": "martyrdom-of-isaiah", "enoch": "1-enoch", "1 enoch": "1-enoch", "i enoch": "1-enoch",
        "2 enoch": "2-enoch", "ii enoch": "2-enoch", "secrets of enoch": "2-enoch", "assumption of moses": "assumption-of-moses",
        "2 baruch": "2-baruch", "ii baruch": "2-baruch", "3 baruch": "3-baruch", "iii baruch": "3-baruch", "4 ezra": "4-ezra",
        "iv ezra": "4-ezra", "2 esdras": "4-ezra", "psalms of solomon": "psalms-of-solomon", "4 maccabees": "4-maccabees",
        "iv maccabees": "4-maccabees", "pirke aboth": "pirke-aboth", "aboth": "pirke-aboth", "zadokite": "zadokite",
        "zadokite work": "zadokite", "damascus document": "zadokite", "sibylline oracles": "sibylline-oracles",
        "sibylline": "sibylline-oracles", "adam and eve": "adam-and-eve", "ahikar": "ahikar", "testaments": "testaments",
    ]

    /// Gesenius–Kautzsch–Cowley's §§ on a Hebrew verb's form, from its code ("HVpw3ms": a piel
    /// consecutive imperfect → § 52 Piʿēl and Puʿal, § 49 and § 111 Wāw consecutive): its stem's §,
    /// then the form's (as GKC sets them out, § 43–56) and its use (the syntax, § 106–116).
    static func gkcSections(forCode code: String) -> [String] {
        let body = code.first == "H" ? String(code.dropFirst()) : ""  // Hebrew only (GKC isn't an Aramaic grammar)
        guard let part = body.components(separatedBy: "/").first(where: { $0.first == "V" }), part.count >= 3 else { return [] }
        let c = Array(part)
        let stems: [Character: String] = ["q": "43", "N": "51", "p": "52", "P": "52", "h": "53", "H": "53", "t": "54"]
        let forms: [Character: [String]] = ["p": ["106"], "q": ["49", "112"], "i": ["47", "107"], "w": ["49", "111"],
                                            "u": ["47", "107"], "h": ["48", "108"], "j": ["48", "109"], "v": ["46", "110"],
                                            "r": ["50", "116"], "s": ["50", "116"], "a": ["113"], "c": ["45", "114"]]
        var out = [stems[c[1]] ?? "55"]
        if c[1] == "q", c[2] == "p" { out.append("44") }
        out += forms[c[2]] ?? []
        return out
    }

    // MARK: The WEB recording's chapters

    /// The recording's own details (title, reader, licence, where its files are).
    func audioInfo() -> [String: String] {
        var out: [String: String] = [:]
        db?.query("SELECT key, value FROM info WHERE key LIKE 'audio_%'") { out[$0.text(0)] = $0.text(1) }
        return out
    }

    func audioChapters() -> [ChapterAudio.Chapter] {
        var out: [ChapterAudio.Chapter] = []
        db?.query("SELECT book, chapter, file, bytes, sha256, seconds FROM audio ORDER BY ord") { r in
            out.append(ChapterAudio.Chapter(book: r.text(0), chapter: r.int(1), file: r.text(2), bytes: r.int(3), sha256: r.text(4),
                                            seconds: r.double(5)))
        }
        return out
    }
}

/// A facsimile to open (or the list of them, with no id), at a page.
struct FacsimileTarget: Identifiable, Hashable {
    var facsimile: String?
    var page: Int?
    var id: String { "\(facsimile ?? "list")@\(page ?? -1)" }
}
