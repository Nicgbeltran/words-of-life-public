import Foundation

/// The Greek and Hebrew as clauses (docs/native-plan.md decision 72): each word's role in its
/// clause (subject, verb, object…), the clause it's in and where that clause stands, who a pronoun
/// or a verb's implied subject refers to, and a passage as a clause outline. Read only, from
/// `linguistics.sqlite3`, which server/syntax.py builds from MACULA Greek (SBLGNT) and MACULA
/// Hebrew (CC BY 4.0), with ETCBC's BHSA (CC BY-NC 4.0) kept apart as its own analysis. Every word
/// there is joined to the word study's own (STEPBible's) by verse and position, as
/// `ReferenceData.Word` is keyed. These are scholarly readings of the original, not the NASB95's.
final class SyntaxData {
    /// A MACULA word (Greek) or morpheme (Hebrew: a prefix, a word, a suffix), in text order.
    struct Unit: Hashable, Identifiable {
        var id: Int
        var verse: Int
        /// The STEPBible word's position in the verse; nil for a word the word study's text lacks.
        var position: Int?
        var strong: String
        var text: String
        var after: String
        var kind: String
        var role: String?
        var phrase: Int?
        var clause: Int?
        var refers: [Int]
        var subject: [Int]
        /// MACULA's Hebrew ids are below its Greek ones (server/syntax.py `unit_id`).
        var hebrew: Bool { id < 400_000_000_000 }
    }

    /// A line of the outline: a clause, or the part of one before another interrupts it.
    struct Line: Identifiable, Hashable {
        var id: Int
        var clause: Int?
        var depth: Int
        /// "main clause", "object clause", "clause within the subject"…
        var place: String
        /// The clause began on an earlier line (another clause came between).
        var resumes: Bool
        var verse: Int
        var units: [Unit]
        /// The BSB's English for the line, in its own order (`english(_:bsb:)`).
        var english = ""
        var text: String { SyntaxData.printed(units) }
    }

    /// A word a pronoun or an implied subject refers to.
    struct Target: Hashable, Identifiable {
        var id: Int
        var book: String
        var chapter: Int
        var verse: Int
        var position: Int?
        var strong: String
        /// The unit it points to, and the whole word it's part of (הָאָדָם for אָדָם).
        var text: String
        var word: String
        var label: String { "\(book == "Psalms" ? "Psalm" : book) \(chapter):\(verse == 0 ? "title" : String(verse))" }
        var hebrew: Bool { id < 400_000_000_000 }
    }

    struct Referent: Hashable, Identifiable {
        var unit: Unit
        /// A verb's implied subject, rather than a pronoun's referent.
        var implied: Bool
        var targets: [Target]
        var id: String { "\(unit.id)\(implied ? "s" : "r")" }
    }

    /// BHSA's phrase in a clause atom: its function (subject, predicate, time reference…) and type.
    struct Phrase: Hashable {
        var function: String
        var type: String
        var text: String
    }

    /// One of BHSA's clause atoms, indented as BHSA indents it (`tab`).
    struct Atom: Identifiable, Hashable {
        var id: Int
        var tab: Int
        var verse: Int
        var type: String
        var kind: String
        var relation: String
        var textType: String
        var text: String
        var phrases: [Phrase]
    }

    struct Outline {
        var hebrew = false
        var lines: [Line] = []
        var referents: [Referent] = []
        var atoms: [Atom] = []
        var isEmpty: Bool { lines.isEmpty }
    }

    /// One unit of a word, said in words: what it is, its role and the phrase carrying it, and
    /// its clause.
    struct Part: Hashable, Identifiable {
        var unit: Unit
        var kind: String
        var role: String?
        var phrase: [Unit]
        var clause: [Unit]
        var place: String
        var id: Int { unit.id }
    }

    /// BHSA's reading of one of its words (a prefix apart): its phrase's function and type, and
    /// its clause's type and kind.
    struct BHSAPart: Hashable {
        var text: String
        var function: String
        var phrase: String
        var clause: String
        var kind: String
        var textType: String
    }

    struct WordSyntax {
        var parts: [Part] = []
        var referents: [Referent] = []
        var bhsa: [BHSAPart] = []
        var isEmpty: Bool { parts.isEmpty && bhsa.isEmpty }
    }

    let db: SQLiteReader?
    var isAvailable: Bool { db != nil }

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: "linguistics.sqlite3"))
    }

    /// The codes in words, from the file (server/syntax.py `labels`).
    private lazy var labels: [String: String] = {
        var found: [String: String] = [:]
        db?.query("SELECT field, code, label FROM labels") { found["\($0.text(0))|\($0.text(1))"] = $0.text(2) }
        return found
    }()

    func label(_ field: String, _ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return labels["\(field)|\(code)"] ?? code
    }

    /// Each source's attribution line ("macula-greek", "macula-hebrew", "bhsa").
    private lazy var attributions: [String: String] = {
        var found: [String: String] = [:]
        db?.query("SELECT id, attribution FROM sources") { found[$0.text(0)] = $0.text(1) }
        return found
    }()

    func attribution(hebrew: Bool) -> String { attributions[hebrew ? "macula-hebrew" : "macula-greek"] ?? "" }
    var bhsaAttribution: String { attributions["bhsa"] ?? "" }
    var hasBHSA: Bool { attributions["bhsa"] != nil }

    // MARK: Reading

    private static let unitColumns = "u.id,u.verse,u.position,u.strong,u.text,u.after,u.class,u.role,u.phrase,u.clause,u.refers,u.subject"

    private static func unit(_ r: SQLiteReader.Row) -> Unit {
        Unit(id: r.int(0), verse: r.int(1), position: r.optionalInt(2), strong: r.text(3), text: r.text(4), after: r.text(5),
             kind: r.text(6), role: r.optionalText(7), phrase: r.optionalInt(8), clause: r.optionalInt(9),
             refers: ids(r.text(10)), subject: ids(r.text(11)))
    }

    static func ids(_ text: String) -> [Int] { text.split(separator: " ").compactMap { Int($0) } }

    /// Units as printed: each followed by what follows it (a space, punctuation, a maqaf, or nothing
    /// inside a Hebrew word).
    static func printed(_ units: [Unit]) -> String {
        units.map { $0.text + $0.after }.joined().trimmingCharacters(in: .whitespaces)
    }

    /// What follows each word of a chapter ("verse.position" → ". "), from its last unit: the
    /// punctuation the Greek sentence is cut by (OriginalSentence.swift). Nil without the file or
    /// the chapter.
    func punctuation(book: String, chapter: Int) -> [String: String]? {
        guard let db else { return nil }
        var found: [String: String] = [:]
        db.query("SELECT verse,position,after FROM units WHERE book=? AND chapter=? AND position IS NOT NULL ORDER BY id",
                 [book, chapter]) { found["\($0.int(0)).\($0.int(1))"] = $0.text(2) }
        return found.isEmpty ? nil : found
    }

    /// A clause's place, in words, as server/syntax.py `describe` says it.
    func place(role: String?, inside: String?, parent: Int?) -> String {
        if let role = label("role", role) { return "\(role) clause" }
        if let inside = label("role", inside) { return "clause within the \(inside)" }
        return parent == nil ? "main clause" : "clause within the one above"
    }

    /// The clause outline of verses of one chapter: lines in the text's order, each a clause (or
    /// the part of one another interrupts), indented by how deep it sits (the shallowest at 0);
    /// the referents of its pronouns and implied subjects; for Hebrew, BHSA's clause atoms.
    func outline(book: String, chapter: Int, start: Int, end: Int) -> Outline {
        guard let db, start <= end else { return Outline() }
        var outline = Outline()
        var seen = Set<Int>()
        var units: [Unit] = []
        db.query("""
            SELECT \(Self.unitColumns),c.depth,c.role,c.inside,c.parent FROM units u LEFT JOIN clauses c ON c.id=u.clause
            WHERE u.book=? AND u.chapter=? AND u.verse BETWEEN ? AND ? ORDER BY u.id
            """, [book, chapter, start, end]) { r in
            let u = Self.unit(r)
            units.append(u)
            if let last = outline.lines.last, last.clause == u.clause {
                outline.lines[outline.lines.count - 1].units.append(u)
                return
            }
            let resumes = u.clause.map { !seen.insert($0).inserted } ?? false
            outline.lines.append(Line(id: outline.lines.count, clause: u.clause, depth: r.int(12),
                                      place: u.clause == nil ? "" : place(role: r.optionalText(13), inside: r.optionalText(14), parent: r.optionalInt(15)),
                                      resumes: resumes, verse: u.verse, units: [u]))
        }
        let least = outline.lines.map(\.depth).min() ?? 0
        for i in outline.lines.indices { outline.lines[i].depth -= least }
        outline.hebrew = units.first?.hebrew ?? false
        outline.referents = referents(of: units, book: book, chapter: chapter)
        if outline.hebrew { outline.atoms = atoms(book: book, chapter: chapter, start: start, end: end) }
        return outline
    }

    /// Who the units' pronouns and implied subjects refer to, as MACULA's annotators read it.
    func referents(of units: [Unit], book: String, chapter: Int) -> [Referent] {
        let wanted = Array(Set(units.flatMap { $0.refers + $0.subject })).sorted()
        guard let db, !wanted.isEmpty else { return [] }
        var targets: [Int: Target] = [:]
        db.query("SELECT id,book,chapter,verse,position,strong,text FROM units WHERE id IN (\(wanted.map { _ in "?" }.joined(separator: ",")))",
                 wanted) { r in
            targets[r.int(0)] = Target(id: r.int(0), book: r.text(1), chapter: r.int(2), verse: r.int(3), position: r.optionalInt(4),
                                       strong: r.text(5), text: r.text(6), word: r.text(6))
        }
        for (id, t) in targets {
            guard let position = t.position else { continue }
            var parts: [String] = []
            db.query("SELECT text FROM units WHERE book=? AND chapter=? AND verse=? AND position=? ORDER BY id",
                     [t.book, t.chapter, t.verse, position]) { parts.append($0.text(0)) }
            targets[id]?.word = parts.joined()
        }
        var found: [Referent] = []
        for u in units {
            for (implied, ids) in [(false, u.refers), (true, u.subject)] {
                let to = ids.compactMap { targets[$0] }
                if !to.isEmpty { found.append(Referent(unit: u, implied: implied, targets: to)) }
            }
        }
        return found
    }

    /// BHSA's clause atoms of the verses, each with its phrases' functions.
    func atoms(book: String, chapter: Int, start: Int, end: Int) -> [Atom] {
        guard let db else { return [] }
        struct Row { var unit: Unit; var atom: Int; var tab: Int; var type: String; var kind: String; var relation: String
                     var textType: String; var function: String; var phraseType: String }
        var rows: [Row] = []
        db.query("""
            SELECT w.slot,w.verse,w.text,w.after,w.phrase,w.atom,a.tab,a.typ,c.kind,c.rela,c.txt,p.function,p.typ
            FROM bhsa_words w LEFT JOIN bhsa_atoms a ON a.id=w.atom LEFT JOIN bhsa_clauses c ON c.id=w.clause
            LEFT JOIN bhsa_phrases p ON p.id=w.phrase WHERE w.book=? AND w.chapter=? AND w.verse BETWEEN ? AND ? ORDER BY w.slot
            """, [book, chapter, start, end]) { r in
            rows.append(Row(unit: Unit(id: r.int(0), verse: r.int(1), position: nil, strong: "", text: r.text(2), after: r.text(3),
                                       kind: "", role: nil, phrase: r.optionalInt(4), clause: nil, refers: [], subject: []),
                            atom: r.int(5), tab: r.int(6), type: label("bhsa.typ", r.optionalText(7)) ?? "",
                            kind: label("bhsa.kind", r.optionalText(8)) ?? "",
                            relation: r.text(9) == "NA" ? "" : (label("bhsa.rela", r.optionalText(9)) ?? ""), textType: textType(r.text(10)),
                            function: label("bhsa.function", r.optionalText(11)) ?? "", phraseType: label("bhsa.typ", r.optionalText(12)) ?? ""))
        }
        var found: [Atom] = []
        var i = 0
        while i < rows.count {
            var j = i
            while j < rows.count && rows[j].atom == rows[i].atom { j += 1 }
            var phrases: [Phrase] = []
            var k = i
            while k < j {
                var e = k
                while e < j && rows[e].unit.phrase == rows[k].unit.phrase { e += 1 }
                phrases.append(Phrase(function: rows[k].function, type: rows[k].phraseType, text: Self.printed(rows[k..<e].map(\.unit))))
                k = e
            }
            let r = rows[i]
            found.append(Atom(id: r.atom, tab: r.tab, verse: r.unit.verse, type: r.type, kind: r.kind, relation: r.relation,
                              textType: r.textType, text: Self.printed(rows[i..<j].map(\.unit)), phrases: phrases))
            i = j
        }
        return found
    }

    /// BHSA's text type ("?NQ": a quotation within a narrative) in words, innermost first.
    func textType(_ code: String) -> String {
        code.replacingOccurrences(of: "?", with: "").reversed().compactMap { label("bhsa.txt", String($0)) }.joined(separator: " within ")
    }

    /// One of the word study's words (book, chapter, verse, position): each of its units' role,
    /// phrase and clause, who it refers to, and BHSA's reading of it. `original` picks the word
    /// where two share a place (a psalm's title of two Hebrew verses).
    func word(book: String, chapter: Int, verse: Int, position: Int, original: String? = nil) -> WordSyntax {
        guard let db else { return WordSyntax() }
        var units: [Unit] = []
        var clauses: [Int: (role: String?, inside: String?, parent: Int?)] = [:]
        db.query("""
            SELECT \(Self.unitColumns),c.role,c.inside,c.parent FROM units u LEFT JOIN clauses c ON c.id=u.clause
            WHERE u.book=? AND u.chapter=? AND u.verse=? AND u.position=? ORDER BY u.id
            """, [book, chapter, verse, position]) { r in
            let u = Self.unit(r)
            units.append(u)
            if let c = u.clause { clauses[c] = (r.optionalText(12), r.optionalText(13), r.optionalInt(14)) }
        }
        units = Self.choose(units, original: original)
        var syntax = WordSyntax()
        for u in units {
            var phrase: [Unit] = [], clause: [Unit] = []
            if let p = u.phrase {
                db.query("SELECT \(Self.unitColumns) FROM units u WHERE u.book=? AND u.chapter=? AND u.phrase=? ORDER BY u.id", [book, chapter, p]) { phrase.append(Self.unit($0)) }
            }
            if let c = u.clause {
                db.query("SELECT \(Self.unitColumns) FROM units u WHERE u.clause=? ORDER BY u.id", [c]) { clause.append(Self.unit($0)) }
            }
            let c = u.clause.flatMap { clauses[$0] }
            syntax.parts.append(Part(unit: u, kind: label("class", u.kind) ?? u.kind, role: label("role", u.role), phrase: phrase,
                                     clause: clause, place: c.map { place(role: $0.role, inside: $0.inside, parent: $0.parent) } ?? ""))
        }
        syntax.referents = referents(of: units, book: book, chapter: chapter)
        db.query("""
            SELECT w.text,p.function,p.typ,c.typ,c.kind,c.txt FROM bhsa_words w LEFT JOIN bhsa_phrases p ON p.id=w.phrase
            LEFT JOIN bhsa_clauses c ON c.id=w.clause WHERE w.book=? AND w.chapter=? AND w.verse=? AND w.position=? ORDER BY w.slot
            """, [book, chapter, verse, position]) { r in
            syntax.bhsa.append(BHSAPart(text: r.text(0), function: label("bhsa.function", r.optionalText(1)) ?? "",
                                        phrase: label("bhsa.typ", r.optionalText(2)) ?? "", clause: label("bhsa.typ", r.optionalText(3)) ?? "",
                                        kind: label("bhsa.kind", r.optionalText(4)) ?? "", textType: textType(r.text(5))))
        }
        return syntax
    }

    // MARK: What the word card says (lane content-wordcard)

    /// A verb's role, from MACULA's semantic frame: "doer" (who does it), "what" (whom or what), "to"
    /// (to or for whom), with the word it points at and, for a pronoun there, who that is.
    struct FrameRole: Hashable {
        var role: String
        var label: String
        var target: Target
        var refers: [Target]
    }

    /// The Septuagint's word for a Hebrew word (MACULA Hebrew's equivalent; its New Testament
    /// Strong's number with TAGNT's dictionary form and gloss).
    struct Septuagint: Hashable {
        var strong: String
        var lemma: String
        var gloss: String
    }

    /// Everything the word card says of one word beyond its own entry: its roles, the Septuagint's
    /// word, CanIL's reading of an "if", and who is speaking (by NASB95's quotation marks).
    struct CardFacts: Hashable {
        var roles: [FrameRole] = []
        var septuagint: Septuagint?
        var ifLine: String?
        var speaker: String?
        var alternate: String?
        var isEmpty: Bool { roles.isEmpty && septuagint == nil && ifLine == nil && speaker == nil }
    }

    /// Each source's attribution line by id (also "nt-conditionals", "speaker-quotations").
    func attribution(_ source: String) -> String { attributions[source] ?? "" }

    /// The facts for one of the word study's words. An older file without the tables gives none
    /// (a failed query reads no rows).
    func cardFacts(book: String, chapter: Int, verse: Int, position: Int, original: String? = nil) -> CardFacts {
        guard let db else { return CardFacts() }
        var units: [Unit] = []
        db.query("SELECT \(Self.unitColumns) FROM units u WHERE u.book=? AND u.chapter=? AND u.verse=? AND u.position=? ORDER BY u.id",
                 [book, chapter, verse, position]) { units.append(Self.unit($0)) }
        units = Self.choose(units, original: original)
        guard !units.isEmpty else { return CardFacts() }
        var facts = CardFacts()
        let ids = units.map(\.id)
        let marks = ids.map { _ in "?" }.joined(separator: ",")
        var frames: [(role: String, target: Int)] = []
        db.query("SELECT role, target FROM frames WHERE unit IN (\(marks)) ORDER BY unit, seq", ids) { frames.append((role: $0.text(0), target: $0.int(1))) }
        if !frames.isEmpty {
            let targets = self.targets(frames.map(\.target))
            let pointed = Array(Set(targets.values.flatMap(\.refers))).sorted()
            let referred = self.targets(pointed)
            for f in frames {
                guard let t = targets[f.target] else { continue }
                facts.roles.append(FrameRole(role: f.role, label: label("frame", f.role) ?? f.role, target: t.target,
                                             refers: t.refers.compactMap { referred[$0]?.target }))
            }
        }
        db.query("SELECT s.strong, g.lemma, g.gloss FROM septuagint s JOIN greek_words g ON g.strong=s.strong WHERE s.book=? AND s.chapter=? AND s.verse=? AND s.position=?",
                 [book, chapter, verse, position]) { facts.septuagint = Septuagint(strong: $0.text(0), lemma: $0.text(1), gloss: $0.text(2)) }
        db.query("SELECT line FROM conditional_words WHERE unit IN (\(marks)) ORDER BY unit LIMIT 1", ids) { facts.ifLine = $0.text(0) }
        for id in ids where facts.speaker == nil {
            db.query("SELECT speaker, alternate FROM speeches WHERE start<=? AND end>=? ORDER BY end-start LIMIT 1", [id, id]) {
                facts.speaker = $0.text(0)
                facts.alternate = $0.optionalText(1)
            }
        }
        return facts
    }

    /// Units by id as targets (each with its whole word), and the ids each refers to.
    private func targets(_ ids: [Int]) -> [Int: (target: Target, refers: [Int])] {
        guard let db, !ids.isEmpty else { return [:] }
        var found: [Int: (target: Target, refers: [Int])] = [:]
        db.query("SELECT id,book,chapter,verse,position,strong,text,refers FROM units WHERE id IN (\(ids.map { _ in "?" }.joined(separator: ",")))", ids) { r in
            found[r.int(0)] = (Target(id: r.int(0), book: r.text(1), chapter: r.int(2), verse: r.int(3), position: r.optionalInt(4),
                                      strong: r.text(5), text: r.text(6), word: r.text(6)), Self.ids(r.text(7)))
        }
        for (id, t) in found {
            guard let position = t.target.position else { continue }
            var parts: [String] = []
            db.query("SELECT text FROM units WHERE book=? AND chapter=? AND verse=? AND position=? ORDER BY id",
                     [t.target.book, t.target.chapter, t.target.verse, position]) { parts.append($0.text(0)) }
            found[id]?.target.word = parts.joined()
        }
        return found
    }

    /// Where two words share a place (TAHOT numbers a psalm title's two Hebrew verses alike), the
    /// units spelling `original`.
    static func choose(_ units: [Unit], original: String?) -> [Unit] {
        guard let original, units.count > 1 else { return units }
        var groups: [[Unit]] = []
        for u in units {
            if let last = groups.last?.last, u.id / 10 == last.id / 10 {
                groups[groups.count - 1].append(u)
            } else {
                groups.append([u])
            }
        }
        guard groups.count > 1 else { return units }
        let hebrew = units[0].hebrew
        let want = key(original, hebrew: hebrew)
        return groups.first { key($0.map(\.text).joined(), hebrew: hebrew) == want } ?? units
    }

    // MARK: Spelling keys and pairing (as server/syntax.py)

    /// A Greek word without accents, breathings, case, punctuation or final sigma.
    static func greekKey(_ text: String) -> String {
        let plain = text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { CharacterSet.letters.contains($0) && !CharacterSet.nonBaseCharacters.contains($0) }
        return String(String.UnicodeScalarView(plain)).replacingOccurrences(of: "ς", with: "σ")
    }

    /// A Hebrew word's letters alone, final forms as others, without a paragraph mark after it.
    static func consonants(_ text: String) -> String {
        var text = text
        if let mark = text.range(of: #"\s+[\u{05E1}\u{05E4}]\s*$"#, options: .regularExpression) { text.removeSubrange(mark) }
        let finals: [Character: Character] = ["ך": "כ", "ם": "מ", "ן": "נ", "ף": "פ", "ץ": "צ"]
        return String(text.unicodeScalars.filter { $0.value >= 0x05D0 && $0.value <= 0x05EA }.map { finals[Character($0)] ?? Character($0) })
    }

    static func key(_ text: String, hebrew: Bool) -> String { hebrew ? consonants(text) : greekKey(text) }

    /// The pairs of a longest common subsequence of `a` and `b`, the earliest pairing where there's
    /// a choice: server/syntax.py `lcs_pairs`, step for step.
    static func pairs<A, B>(_ a: [A], _ b: [B], same: (A, B) -> Bool) -> [(Int, Int)] {
        let n = a.count, m = b.count
        guard n > 0, m > 0 else { return [] }
        var table = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = same(a[i], b[j]) ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var found: [(Int, Int)] = [], i = 0, j = 0
        while i < n && j < m {
            if same(a[i], b[j]) && table[i][j] == table[i + 1][j + 1] + 1 {
                found.append((i, j))
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return found
    }

    /// The BSB's English for each line, in the BSB's own order (server/syntax.py `assign_english`):
    /// in each verse its words, in the original's order, are paired with the word study's by the
    /// same Strong's number or spelling, and go to the line holding their partner; a BSB word with
    /// none (a variant it follows) goes with the word before it.
    static func english(_ lines: [Line], bsb: [(verse: Int, words: [OpenLibrary.AlignedWord])]) -> [Line] {
        let hebrew = lines.first?.units.first?.hebrew ?? false
        struct Mine { var verse: Int; var position: Int; var line: Int; var size: Int; var strong: String; var text: String; var key = "" }
        var words: [String: Mine] = [:]
        for line in lines {
            for u in line.units {
                guard let position = u.position else { continue }
                let k = "\(u.verse).\(position)"
                var w = words[k] ?? Mine(verse: u.verse, position: position, line: line.id, size: -1, strong: String(u.strong.prefix(5)), text: "")
                w.text += u.text
                if u.text.count > w.size {
                    w.line = line.id
                    w.size = u.text.count
                }
                words[k] = w
            }
        }
        var mine: [Int: [Mine]] = [:]
        for var w in words.values.sorted(by: { ($0.verse, $0.position) < ($1.verse, $1.position) }) {
            w.key = key(w.text, hebrew: hebrew)
            mine[w.verse, default: []].append(w)
        }
        var placed: [Int: [(verse: Int, position: Int, english: String)]] = [:]
        var last: Int?
        for verse in bsb.sorted(by: { $0.verse < $1.verse }) {
            let theirs = verse.words.sorted { $0.order < $1.order }
            let partners = mine[verse.verse] ?? []
            let paired = Dictionary(uniqueKeysWithValues: pairs(theirs, partners) { t, w in
                let strong = String(t.strong.prefix(5)), k = key(t.original, hebrew: hebrew)
                return (!strong.isEmpty && strong == w.strong) || (!k.isEmpty && k == w.key)
            })
            let first = (0..<theirs.count).first { paired[$0] != nil }.map { partners[paired[$0]!].line } ?? last
            for (k, t) in theirs.enumerated() {
                if let p = paired[k] { last = partners[p].line }
                guard let line = last ?? first, !t.english.isEmpty, !t.withNext, !t.unrendered else { continue }
                placed[line, default: []].append((verse.verse, t.position, t.english + t.punct))
            }
        }
        return lines.map { line in
            var line = line
            line.english = (placed[line.id] ?? []).sorted { ($0.verse, $0.position) < ($1.verse, $1.position) }.map(\.english).joined(separator: " ")
            return line
        }
    }
}
