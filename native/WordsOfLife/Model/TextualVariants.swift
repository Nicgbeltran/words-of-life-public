import Foundation

/// Textual variants (server/variants.py writes `variants.sqlite3` beside the other reference data;
/// docs/native-plan.md decision 68): where the Hebrew and Greek behind the translations differ, as
/// three kinds of evidence the file keeps apart and the panel shows apart:
/// - editorial ratings: the UBS Hebrew Old Testament Text Project (HOTTP), a committee's A–D rating
///   of the reading it preferred at each difficult place, and the factors that explain the others;
/// - printed editions compared: SBLGNT's apparatus (SBLGNT, Westcott–Hort, Tregelles, the NIV's
///   Greek, Robinson–Pierpont) and STEPBible's TAGNT (NA28, NA27, Tyndale House, SBL, WH,
///   Tregelles, TR, Byzantine), editions, not manuscripts;
/// - early manuscripts: CNTR's transcriptions, verse by verse, shown the epigraphic way Python
///   prepared (`[lost letters]`, a dot under damaged ones, overlined sacred names, `⟨corrections⟩`).
/// Read only. NASB95 stays the text studied: nothing here changes or fills it.
final class TextualVariants {
    struct Source: Hashable, Identifiable {
        var id: String, kind: String, name: String, short: String, licence: String, about: String
    }

    struct Factor: Hashable {
        var code: String
        var title: String
        var explanation: String
    }

    /// A modern translation the HOTTP committee compared (RSV, NEB, BJ, LUT, TOB), with its words.
    struct Version: Hashable {
        var siglum: String
        var rendering: String
    }

    struct RatedReading: Hashable, Identifiable {
        var id: String
        var text: String
        var literal: String
        var rating: String
        var factors: [Factor]
        var versions: [Version]
        /// The committee's choice carries the rating; the others carry the factors against them.
        var preferred: Bool { !rating.isEmpty }
    }

    struct RatedPlace: Hashable, Identifiable {
        var id: String, chapter: Int, verse: Int, endChapter: Int, endVerse: Int
        var hebrewRef: String, remark: String, suggestion: String
        var readings: [RatedReading]
    }

    struct EditionReading: Hashable, Identifiable {
        enum Kind: Hashable { case reading, adds, omits }
        var id: String
        var text: String
        var english: String
        var editions: [String]
        var kind: Kind
        var conjecture: Bool
    }

    struct EditionPlace: Hashable, Identifiable {
        var id: String, source: String, chapter: Int, verse: Int, endChapter: Int, endVerse: Int
        /// The place's words in the edition the source starts from (SBLGNT's own; NA28's for TAGNT).
        var base: String
        /// TAGNT's lower-case differences, too small to change a translation.
        var minor: Bool
        var note: String
        var readings: [EditionReading]
    }

    struct Witness: Hashable, Identifiable {
        var siglum: String
        var name: String
        /// CNTR's classes: 1 continuous-text manuscripts, 2 quotations in other manuscripts,
        /// 3 quotations in church writers.
        var cls: Int
        var id: String { siglum }
        /// 𝔓66, 01 ℵ, 05 D… as an apparatus names them.
        var short: String { TextualVariants.shortName(siglum, cls: cls) }
    }

    struct WitnessVerse: Hashable, Identifiable {
        enum State: String { case text, absent, absentApparently = "absent?", present, presentApparently = "present?" }
        var id: String
        var witness: Witness
        var verse: Int
        var state: State
        /// The line as CNTR transcribed it (Manuscript Encoding Specification).
        var mes: String
        /// The same, shown the epigraphic way (server/variants.py `mes_reading`).
        var reading: String
    }

    struct Passage: Equatable {
        var rated: [RatedPlace] = []
        var editions: [EditionPlace] = []
        var minor: [EditionPlace] = []
        var manuscripts: [WitnessVerse] = []
        /// The places where readings differ (ratings and editions, minor ones aside).
        var places: Int { rated.count + editions.count }
        var isEmpty: Bool { rated.isEmpty && editions.isEmpty && minor.isEmpty && manuscripts.isEmpty }
    }

    private let db: SQLiteReader?
    var isAvailable: Bool { db != nil }

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: "variants.sqlite3"))
    }

    // MARK: What the file holds

    private lazy var sourceRows: [Source] = {
        var found: [Source] = []
        db?.query("SELECT id,kind,name,short,licence,about FROM sources ORDER BY ord") { r in
            found.append(Source(id: r.text(0), kind: r.text(1), name: r.text(2), short: r.text(3), licence: r.text(4), about: r.text(5)))
        }
        return found
    }()
    var sources: [Source] { sourceRows }
    func source(_ id: String) -> Source? { sourceRows.first { $0.id == id } }

    /// Each source's sigla and what they stand for: ["sblgnt": ["WH": ("Westcott–Hort (1881)", "…")]].
    private lazy var siglaRows: [String: [String: (name: String, about: String)]] = {
        var found: [String: [String: (name: String, about: String)]] = [:]
        db?.query("SELECT source,siglum,name,about FROM sigla ORDER BY ord") { r in
            found[r.text(0), default: [:]][r.text(1)] = (r.text(2), r.text(3))
        }
        return found
    }()
    func siglum(_ source: String, _ siglum: String) -> (name: String, about: String)? { siglaRows[source]?[siglum] }

    private lazy var factorRows: [String: (title: String, text: String)] = {
        var found: [String: (title: String, text: String)] = [:]
        db?.query("SELECT code,title,text FROM factors WHERE source='hottp'") { found[$0.text(0)] = ($0.text(1), $0.text(2)) }
        return found
    }()

    private lazy var ratingRows: [String: String] = {
        var found: [String: String] = [:]
        db?.query("SELECT code,meaning FROM ratings WHERE source='hottp'") { found[$0.text(0)] = $0.text(1) }
        return found
    }()
    /// The committee's own words for a rating ("This form of the text probably represents…").
    func ratingMeaning(_ rating: String) -> String { ratingRows[String(rating.prefix(1)).uppercased()] ?? "" }

    // MARK: A passage

    /// Units of `table` overlapping chapter:start–end (a psalm's title, verse 0, comes with verse 1).
    private func overlapping(_ table: String, columns: String, book: String, chapter: Int, start: Int, end: Int,
                             row: (SQLiteReader.Row) -> Void) {
        db?.query("""
            SELECT \(columns) FROM \(table) WHERE book=? AND chapter*1000+verse <= ? AND end_chapter*1000+end_verse >= ?
            ORDER BY chapter, verse, word
            """, [book, chapter * 1000 + end, chapter * 1000 + (start == 1 ? 0 : start)], row: row)
    }

    func passage(book: String, chapter: Int, start: Int, end: Int) -> Passage {
        guard let db, start >= 1, end >= start else { return Passage() }
        var found = Passage()
        overlapping("rated_units", columns: "id,chapter,verse,end_chapter,end_verse,hebrew_ref,remark,suggestion",
                    book: book, chapter: chapter, start: start, end: end) { r in
            found.rated.append(RatedPlace(id: r.text(0), chapter: r.int(1), verse: r.int(2), endChapter: r.int(3), endVerse: r.int(4),
                                          hebrewRef: r.text(5), remark: r.text(6), suggestion: r.text(7), readings: []))
        }
        for i in found.rated.indices {
            db.query("SELECT id,text,literal,rating,factors,versions FROM rated_readings WHERE unit=? ORDER BY ord", [found.rated[i].id]) { r in
                let codes = (try? JSONSerialization.jsonObject(with: Data(r.text(4).utf8)) as? [String]) ?? []
                let versions = (try? JSONSerialization.jsonObject(with: Data(r.text(5).utf8)) as? [[String]]) ?? []
                found.rated[i].readings.append(RatedReading(
                    id: r.text(0), text: r.text(1), literal: r.text(2), rating: r.text(3),
                    factors: codes.map { code in
                        // "12(?)" and "4 (for …)" are factor 12 and factor 4, as the committee qualified them.
                        let number = String(code.prefix { $0.isNumber })
                        let known = factorRows[number]
                        return Factor(code: code, title: known?.title ?? "", explanation: known?.text ?? "")
                    },
                    versions: versions.compactMap { $0.count == 2 ? Version(siglum: $0[0], rendering: $0[1]) : nil }))
            }
        }
        var places: [EditionPlace] = []
        overlapping("edition_units", columns: "id,source,chapter,verse,end_chapter,end_verse,base,minor,note",
                    book: book, chapter: chapter, start: start, end: end) { r in
            places.append(EditionPlace(id: r.text(0), source: r.text(1), chapter: r.int(2), verse: r.int(3), endChapter: r.int(4),
                                       endVerse: r.int(5), base: r.text(6), minor: r.int(7) != 0, note: r.text(8), readings: []))
        }
        for i in places.indices {
            db.query("SELECT id,text,english,editions,kind FROM edition_readings WHERE unit=? ORDER BY ord", [places[i].id]) { r in
                let kind = r.text(4)
                places[i].readings.append(EditionReading(
                    id: r.text(0), text: r.text(1), english: r.text(2), editions: r.text(3).split(separator: " ").map(String.init),
                    kind: kind.hasPrefix("omit") ? .omits : kind.hasPrefix("add") ? .adds : .reading, conjecture: kind.contains("conjecture")))
            }
        }
        found.editions = places.filter { !$0.minor }
        found.minor = places.filter(\.minor)
        db.query("""
            SELECT w.id,w.witness,IFNULL(n.name,w.witness),IFNULL(n.class,1),w.verse,w.state,w.mes,w.reading FROM witness_verses w
            LEFT JOIN witnesses n ON n.source=w.source AND n.siglum=w.witness
            WHERE w.book=? AND w.chapter=? AND w.verse BETWEEN ? AND ? ORDER BY w.verse, n.ord, w.id
            """, [book, chapter, start, end]) { r in
            found.manuscripts.append(WitnessVerse(id: r.text(0), witness: Witness(siglum: r.text(1), name: r.text(2), cls: r.int(3)),
                                                  verse: r.int(4), state: WitnessVerse.State(rawValue: r.text(5)) ?? .text,
                                                  mes: r.text(6), reading: r.text(7)))
        }
        return found
    }

    /// How many places differ on these verses and how many manuscripts have them, for the study
    /// strip's chip (two counts, without reading the readings).
    func counts(book: String, chapter: Int, start: Int, end: Int) -> (places: Int, manuscripts: Int) {
        guard let db, start >= 1, end >= start else { return (0, 0) }
        let low = chapter * 1000 + (start == 1 ? 0 : start), high = chapter * 1000 + end
        var places = 0, manuscripts = 0
        db.query("""
            SELECT (SELECT COUNT(*) FROM rated_units WHERE book=?1 AND chapter*1000+verse <= ?2 AND end_chapter*1000+end_verse >= ?3)
              + (SELECT COUNT(*) FROM edition_units WHERE book=?1 AND minor=0 AND chapter*1000+verse <= ?2 AND end_chapter*1000+end_verse >= ?3),
              (SELECT COUNT(DISTINCT witness) FROM witness_verses WHERE book=?1 AND chapter=?4 AND verse BETWEEN ?5 AND ?6)
            """, [book, high, low, chapter, start, end]) { r in
            places = r.int(0)
            manuscripts = r.int(1)
        }
        return (places, manuscripts)
    }

    // MARK: Words for the panel

    /// The HOTTP ratings in plain words (the committee's own wording is `ratingMeaning`): how sure
    /// it was that the reading is the earliest text that can be reached.
    static func ratingWords(_ rating: String) -> String {
        switch rating.prefix(1).uppercased() {
        case "A": "very probably the earliest text"
        case "B": "probably the earliest text, with some doubt"
        case "C": "possibly the earliest text, with much doubt"
        case "D": "highly uncertain"
        default: "rated " + rating
        }
    }

    /// An apparatus's short name for a manuscript: 𝔓66 for a papyrus, the letter beside the
    /// number for the great codices (01 ℵ, the letter-like aleph, which reads left to right in a list), else CNTR's siglum.
    static func shortName(_ siglum: String, cls: Int) -> String {
        if cls == 1, siglum.hasPrefix("P"), siglum.dropFirst().allSatisfy(\.isNumber) { return "𝔓" + siglum.dropFirst() }
        let letters = ["01": "ℵ", "02": "A", "03": "B", "04": "C", "05": "D", "032": "W"]
        if cls == 1, let letter = letters[siglum] { return "\(siglum) \(letter)" }
        return cls == 2 ? "TM \(siglum)" : siglum
    }

    enum RunKind { case text, lost, note, gap }

    /// A manuscript's reading in runs to style: text, [lost letters supplied] (with their brackets),
    /// ⟨a correction's note⟩ (in English) and ⋯ (a gap). Combining marks stay with their letters.
    static func runs(_ reading: String) -> [(text: String, kind: RunKind)] {
        var out: [(text: String, kind: RunKind)] = []
        var current = "", kind = RunKind.text
        func flush() {
            if !current.isEmpty { out.append((current, kind)) }
            current = ""
        }
        for ch in reading {
            switch ch {
            case "⟨":
                flush(); kind = .note; current.append(ch)
            case "⟩":
                current.append(ch); flush(); kind = .text
            case "[" where kind != .note:
                flush(); kind = .lost; current.append(ch)
            case "]" where kind == .lost:
                current.append(ch); flush(); kind = .text
            case "⋯" where kind == .text:
                flush(); out.append(("⋯", .gap))
            default:
                current.append(ch)
            }
        }
        flush()
        return out
    }

    /// NASB's own notes on these verses that speak of manuscripts or versions, in verse order.
    static func textualNotes(_ chapter: NasbChapter?, start: Int, end: Int) -> [(verse: Int, note: NasbNote)] {
        guard let chapter, start <= end else { return [] }
        return (start...end).flatMap { verse in
            (chapter.verses[verse]?.notes ?? []).filter { isTextualNote($0.text) }.map { (verse, $0) }
        }
    }

    /// Whether one of NASB's notes speaks of manuscripts or ancient versions ("Later mss add…",
    /// "M.T. reads…", "So with ancient versions"), as server/variants.py `TEXTUAL_NOTE` decides.
    static func isTextualNote(_ text: String) -> Bool {
        text.range(of: #"\bmss?\b|\bM\.T\.|\bDSS\b|\bLXX\b|\bversions?\b|\bSyr\b|\bVg\b|\bTarg|\bHeb (?:omits|adds|lacks)\b|\bGr\b but not|\bGr (?:reads|adds|omits)\b"#,
                   options: .regularExpression) != nil
    }
}
