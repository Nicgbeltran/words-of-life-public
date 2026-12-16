import Foundation

/// How a Bible translates a Hebrew or Greek word across the Bible, gathered into the ways it's
/// rendered (the word study's chart): NASB95, the ESV or the NIV from `renderings.sqlite3`
/// (server/bible_renderings.py: NASB95's and the NIV's words linked by rules, the ESV's by Tyndale House's
/// tags), or the Berean Standard Bible from its word-by-word tables. Each occurrence comes with its
/// English and what the grammar adds around it: "of Jesus" (a genitive), "your God" (a suffix),
/// "[the] Lord" (a word supplied). Those are one rendering, "Jesus", "God", "Lord"; a different word
/// stays apart ("master", "gods"). Nothing is generated: every count and spelling is that Bible's.
enum Renderings {
    /// How NASB95, the ESV and the NIV render each word: `python3 -m server.bible_renderings` (derived).
    static let fileName = "renderings.sqlite3"

    /// A Bible whose renderings can be counted.
    enum Bible: String, CaseIterable, Identifiable {
        case nasb95 = "NASB95", esv = "ESV", niv = "NIV", bsb = "BSB"
        var id: String { rawValue }

        /// Where its counts come from, for the chart's caption.
        var basis: String {
            switch self {
            case .nasb95: "NASB95’s words linked to the Hebrew and Greek by rules from open data"
            case .esv: "the ESV’s words as Tyndale House tagged them (STEPBible, CC BY-NC)"
            case .niv: "the NIV’s words linked to the Hebrew and Greek by rules from open data"
            case .bsb: "the Berean Standard Bible’s word-by-word tables (public domain)"
            }
        }

        /// The Bible a word study counts, from the one it was opened on (`WordAt.bible`, a library
        /// source's id): that one when it can be counted, else NASB95, else whichever is here.
        static func counted(_ opened: String?, available: [Bible]) -> Bible? {
            if let opened, let bible = Bible(rawValue: opened), available.contains(bible) { return bible }
            return available.contains(.nasb95) ? .nasb95 : available.first
        }
    }

    /// One way the word is rendered.
    struct Rendering: Identifiable, Hashable {
        /// The rendering as shown ("Jesus"); "" for the times it isn't a word of its own.
        var label: String
        var count: Int
        /// The English as the BSB has it, most used first ("Jesus" 779, "of Jesus" 52…).
        var spellings: [Spelling]
        /// Every verse it's rendered so in (once each), in the Bible's order.
        var places: [ReferenceData.Place]
        var id: String { label }
        /// Not a word of its own: left untranslated ("-"), or folded into the words beside it.
        var unrendered: Bool { label.isEmpty }
    }
    struct Spelling: Hashable {
        var english: String
        var count: Int
    }
    struct Breakdown: Equatable {
        /// Every occurrence the BSB has, the untranslated ones included.
        var total: Int
        /// The renderings, most used first; the untranslated times last.
        var renderings: [Rendering]

        /// The rendering an English phrase of the BSB belongs to ("of Jesus" → "Jesus").
        func rendering(of english: String) -> Rendering? {
            if let r = renderings.first(where: { $0.spellings.contains { $0.english == english } }) { return r }
            guard let key = Renderings.core(english) else { return renderings.first(where: \.unrendered) }
            return renderings.first { $0.label == key || $0.label == key.lowercased() }
        }
    }

    /// The BSB's marks for a word with no English of its own: "-" untranslated, "vvv" rendered with
    /// the next word, ". . ." rendered within the phrase beside it.
    static let unrenderedMarks: Set<String> = ["", "-", "vvv", ". . .", "...", "…"]

    /// Words that only carry the grammar around a rendering ("of", "the", "your"): taken off the
    /// front while a word with more to it follows, so "of the Lord" is "Lord" but "in the" (ἐν) stays.
    static let carriers: Set<String> = [
        "of", "to", "in", "into", "from", "for", "by", "with", "on", "upon", "at", "unto", "as", "among",
        "about", "concerning", "through", "over", "under", "before", "after", "against", "toward", "towards", "around",
        "that", "is", "are", "was", "were", "be", "been", "may", "let", "will", "shall", "has", "have", "had",
        "the", "a", "an", "and", "but", "then", "so", "or", "nor", "yet", "even", "also", "now",
        "my", "your", "his", "her", "its", "our", "their", "thy", "o",
    ]

    private static let bracketMarks = CharacterSet(charactersIn: "[]{}")
    private static let edgeTrimSet = CharacterSet(charactersIn: ",.;:!?“”‘\"()—–").union(.whitespaces)

    /// What a BSB rendering comes down to: supplied words in brackets set aside, the carriers off
    /// the front, a possessive ending off the last word. Nil when it isn't a word of its own.
    static func core(_ english: String) -> String? {
        let trimmed = english.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !unrenderedMarks.contains(trimmed) else { return nil }
        // "[when] Jesus" is Jesus, "{do} not" (English idiom's words, in braces) is not; "[Him]" alone is Him.
        let text: String
        if trimmed.contains("[") || trimmed.contains("{") || trimmed.contains("]") || trimmed.contains("}") {
            let unsupplied = trimmed.replacing(#/\[[^\]]*\]|\{[^}]*\}/#, with: "")
            let source = unsupplied.trimmingCharacters(in: .whitespaces).isEmpty ? trimmed : unsupplied
            text = String(String.UnicodeScalarView(source.unicodeScalars.filter { !bracketMarks.contains($0) }))
        } else {
            text = trimmed
        }
        var words = text.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: edgeTrimSet) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        while words.count > 1, carriers.contains(words[0].lowercased()),
              words.dropFirst().contains(where: { !carriers.contains($0.lowercased()) }) {
            words.removeFirst()
        }
        if var last = words.last {
            for ending in ["’s", "'s", "’", "'"] where last.hasSuffix(ending) && last.count - ending.count >= 2 {
                last = String(last.dropLast(ending.count))
                break
            }
            words[words.count - 1] = last
        }
        return words.joined(separator: " ")
    }

    /// Gathers a word's occurrences (the BSB's English for each, and its verse) into renderings.
    /// A capitalised rendering joins its lower-case one when that's at least as common: "For"
    /// opening a sentence is "for", while "Lord" (God) stays apart from "lord" (a master).
    static func breakdown(_ rows: [(english: String, place: ReferenceData.Place)], order: [String: Int]) -> Breakdown? {
        guard !rows.isEmpty else { return nil }
        var cores: [String] = [], counts: [String: Int] = [:]
        var coreCache: [String: String] = [:]
        let keyed = rows.map { row -> String in
            let key: String
            if let cached = coreCache[row.english] { key = cached }
            else {
                key = core(row.english) ?? ""
                coreCache[row.english] = key
            }
            if counts[key] == nil { cores.append(key) }
            counts[key, default: 0] += 1
            return key
        }
        var merged: [String: String] = [:]
        for key in cores where !key.isEmpty {
            let lower = key.lowercased()
            if lower != key, key.dropFirst() == Substring(lower.dropFirst()), let n = counts[lower], n >= counts[key]! { merged[key] = lower }
        }
        // Capitals for an inscription ("JESUS" on the cross) join the usual spelling when it's
        // more common; "LORD" (Yahweh) stays apart from "Lord", being the more common for its word.
        for key in cores where key.count > 1 && key == key.uppercased() && key != key.lowercased() && merged[key] == nil {
            let usual = cores.filter { $0 != key && $0.lowercased() == key.lowercased() && $0 != $0.uppercased() && merged[$0] == nil }
                .max { counts[$0]! < counts[$1]! }
            if let usual, counts[usual]! >= counts[key]! { merged[key] = usual }
        }
        var groups: [String: (count: Int, spellings: [Spelling], spellingIndex: [String: Int], places: [ReferenceData.Place], seen: Set<ReferenceData.Place>)] = [:]
        var firstSeen: [String] = []
        for (row, key) in zip(rows, keyed) {
            let label = merged[key] ?? key
            if groups[label] == nil {
                groups[label] = (0, [], [:], [], [])
                firstSeen.append(label)
            }
            groups[label]!.count += 1
            if let i = groups[label]!.spellingIndex[row.english] {
                groups[label]!.spellings[i].count += 1
            } else {
                groups[label]!.spellingIndex[row.english] = groups[label]!.spellings.count
                groups[label]!.spellings.append(Spelling(english: row.english, count: 1))
            }
            if groups[label]!.seen.insert(row.place).inserted { groups[label]!.places.append(row.place) }
        }
        let renderings = firstSeen.enumerated().map { index, label -> (Int, Rendering) in
            let g = groups[label]!
            let spellings = g.spellings.enumerated().sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }.map(\.element)
            let places = g.places.sorted { (order[$0.book] ?? 99, $0.chapter, $0.verse) < (order[$1.book] ?? 99, $1.chapter, $1.verse) }
            return (index, Rendering(label: label, count: g.count, spellings: spellings, places: places))
        }
        // Most used first (ties as first met), the untranslated times last.
        let sorted = renderings.sorted { a, b in
            (a.1.unrendered ? 1 : 0, -a.1.count, a.0) < (b.1.unrendered ? 1 : 0, -b.1.count, b.0)
        }.map(\.1)
        return Breakdown(total: rows.count, renderings: sorted)
    }

    /// The chart's slices: the most used renderings (at most `slices`), the one that applies here
    /// among them even when it's less used, then the rest as one "other" slice and the
    /// untranslated times as their own.
    static func slices(_ breakdown: Breakdown, here: String?, slices: Int = 6) -> (shown: [Rendering], other: [Rendering]) {
        let words = breakdown.renderings.filter { !$0.unrendered }
        var shown = Array(words.prefix(slices))
        if let here, !shown.contains(where: { $0.label == here }), let r = words.first(where: { $0.label == here }) {
            if shown.count == slices { shown.removeLast() }
            shown.append(r)
        }
        // Folding just one rendering into "other" hides its name for nothing: show it.
        var other = words.filter { r in !shown.contains { $0.label == r.label } }
        if other.count == 1 {
            shown += other
            other = []
        }
        if let none = breakdown.renderings.first(where: \.unrendered) { shown.append(none) }
        return (shown, other)
    }
}

extension ReferenceData {
    /// The Bibles `renderings.sqlite3` counts, in the menu's order (BSB's counts are the library's).
    var renderingBibles: [Renderings.Bible] {
        guard let renderingRows else { return [] }
        var found = Set<String>()
        renderingRows.query("SELECT bible FROM source") { _ = found.insert($0.text(0)) }
        return Renderings.Bible.allCases.filter { found.contains($0.rawValue) }
    }

    /// Whether `bible` has any rendering row for `strong` (O(1) index probe, avoiding full breakdown decode).
    func hasRenderings(_ strong: String, bible: Renderings.Bible) -> Bool {
        guard let renderingRows, bible != .bsb, let bare = OpenLibrary.bareStrong(strong) else { return false }
        var found = false
        renderingRows.query("SELECT 1 FROM renderings WHERE bible=? AND strong=? LIMIT 1", [bible.rawValue, bare]) { _ in found = true }
        return found
    }

    /// Every way `bible` renders a Strong's number, gathered into renderings with their verses.
    func renderingBreakdown(_ strong: String, bible: Renderings.Bible, order: [String: Int]) -> Renderings.Breakdown? {
        guard let renderingRows, bible != .bsb, let bare = OpenLibrary.bareStrong(strong) else { return nil }
        var rows: [(english: String, place: ReferenceData.Place)] = []
        renderingRows.query("SELECT book, chapter, verse, english FROM renderings WHERE bible=? AND strong=? ORDER BY book, chapter, verse, position",
                            [bible.rawValue, bare]) { r in
            rows.append((r.text(3), ReferenceData.Place(book: r.text(0), chapter: r.int(1), verse: r.int(2))))
        }
        return Renderings.breakdown(rows, order: order)
    }

    /// The ESV's or the NIV's words of a verse linked to the original (the word card on that Bible's
    /// page), by word as `NasbWords.words` counts them: nil without the file, for a verse it doesn't
    /// link, or when the verse's text isn't the one the links were made for. Tyndale House's tags
    /// read as Linked.
    func bibleLinks(_ bible: Renderings.Bible, book: String, chapter: Int, verse: Int, text: String) -> [Int: NasbWords.Link]? {
        guard let renderingRows, bible == .esv || bible == .niv else { return nil }
        var id: Int?, hash = ""
        renderingRows.query("SELECT id, hash FROM verses WHERE bible=? AND book=? AND chapter=? AND verse=?",
                            [bible.rawValue, book, chapter, verse]) { r in
            id = r.int(0)
            hash = r.text(1)
        }
        guard let id, hash == NasbWords.hash(text) else { return nil }
        var found: [Int: NasbWords.Link] = [:]
        renderingRows.query("SELECT word, position, strong, method FROM links WHERE verse=?", [id]) { r in
            let method = r.int(3) == 3 ? NasbWords.Method.here : NasbWords.Method(rawValue: r.int(3)) ?? .between
            found[r.int(0)] = NasbWords.Link(position: r.int(1), strong: r.text(2), method: method)
        }
        return found
    }

    /// `bible`'s English for the original word at `position` in a verse (STEPBible's place), if linked.
    func renderingEnglish(_ strong: String, bible: Renderings.Bible, book: String, chapter: Int, verse: Int, position: Int) -> String? {
        guard let renderingRows, bible != .bsb, let bare = OpenLibrary.bareStrong(strong) else { return nil }
        var found: String?
        renderingRows.query("SELECT english FROM renderings WHERE bible=? AND strong=? AND book=? AND chapter=? AND verse=? AND position=?",
                            [bible.rawValue, bare, book, chapter, verse, position]) { found = $0.text(0) }
        return found
    }
}

extension WordAt {
    /// The place for one word's study, its Bible kept only when the place is that word's own: a study
    /// in a tab of its own reads the place last chosen (`studyingAt`), which may be another word's in
    /// the same verse, chosen on another Bible.
    func keepingBible(forWordAt position: Int) -> WordAt {
        var place = self
        if let own = self.position, own != position { place.bible = nil }
        return place
    }
}

extension NasbWords.Link {
    /// The verse's original word this link names: by place and number, since a verse joined from two
    /// (1 John 2:13's parts) can hold two words at one place; by place alone when none has its number.
    func word(in words: [ReferenceData.Word]) -> ReferenceData.Word? {
        let number = OpenLibrary.bareStrong(strong)
        let here = words.filter { $0.position == position }
        return here.first { OpenLibrary.bareStrong($0.strong) == number } ?? here.first
    }
}

// MARK: - Side by side (lane renderings-side-by-side)

extension Renderings {
    /// Up to three Bibles' English for one word, use by use (the word study's Side by side). Every use
    /// is one of the original text's words (the nth of the verse's uses, `token`); NASB95's, the ESV's
    /// and the NIV's rows name its place, and the BSB's nth use in a verse is the verse's nth, as
    /// nasb_align matches them. A verse joined from two (1 John 2:13) can hold two words at one place:
    /// a link naming that place can't say which, so it counts as unlinked. A use a Bible doesn't link
    /// has no English for it.
    struct SideBySide: Equatable {
        struct Row: Identifiable, Equatable {
            var place: ReferenceData.Place
            /// Which of the verse's uses (0 the first, in the original's order).
            var token: Int
            /// Each Bible's English for this use; a Bible missing here doesn't link it.
            var english: [Bible: String]
            var id: String { "\(place.id)#\(token)" }
        }
        var bibles: [Bible]
        var rows: [Row]

        /// One Bible's words for a verse's uses, in order, "—" for a use it doesn't link, so the
        /// Bibles' words line up ("love · —"); "—" with none.
        static func words(_ bible: Bible, _ rows: [Row]) -> String {
            rows.isEmpty ? "—" : rows.map { $0.english[bible] ?? "—" }.joined(separator: " · ")
        }

        /// The rows by verse (place id → its uses, in order), for Every use's rows, which are verses.
        var byPlace: [String: [Row]] {
            Dictionary(grouping: rows, by: \.place.id).mapValues { $0.sorted { $0.token < $1.token } }
        }

        /// Whether the Bibles put this use in different English words (by what each comes down to,
        /// `core`, case aside: "Lovingkindness" and "lovingkindness" agree, "kindness" doesn't).
        func differs(_ row: Row) -> Bool {
            Set(bibles.compactMap { row.english[$0] }.map { (Renderings.core($0) ?? $0).lowercased() }).count > 1
        }
    }

    /// One Bible's English for one use: the original word's place in the verse, and once matched to
    /// the verse's uses (`tokens`) which of them it is.
    struct Use: Equatable {
        var place: ReferenceData.Place
        var position: Int
        var english: String
        var token: Int? = nil
    }

    /// Which of a verse's uses (`places`, by place id, in order) is at `position`: nil when none is,
    /// or when two are (a joined verse) and a place alone can't tell them apart.
    static func token(_ place: ReferenceData.Place, position: Int, places: [String: [Int]]) -> Int? {
        let at = places[place.id] ?? []
        let found = at.indices.filter { at[$0] == position }
        return found.count == 1 ? found[0] : nil
    }

    /// Uses that name a place (NASB95's, the ESV's, the NIV's) matched to the verse's uses; a place
    /// matching none, or two, left out.
    static func tokenUses(_ uses: [Use], places: [String: [Int]]) -> [Use] {
        uses.compactMap { use in
            token(use.place, position: use.position, places: places).map { var u = use; u.token = $0; return u }
        }
    }

    /// The most Bibles Compare shows at once.
    static let compareLimit = 3
    /// Why Side by side's add pills are off with three on, said as text (no hover on the iPad).
    static let compareFullReason = "Three at most: turn one off"

    /// Three Bibles are on and another could be added: the add pills are off, and say why.
    static func compareIsFull(_ shown: [Bible], available: [Bible]) -> Bool {
        shown.count >= compareLimit && available.contains { !shown.contains($0) }
    }

    /// The Bibles to compare: the one the study counts first, then the chosen ones that render the
    /// word, in the chooser's order, three at most.
    static func compared(_ counted: Bible, chosen: [Bible], available: [Bible]) -> [Bible] {
        var found = [counted]
        for b in chosen where b != counted && available.contains(b) && found.count < compareLimit { found.append(b) }
        return found
    }

    /// The chosen Bibles kept as text (`@AppStorage`): "ESV,NIV"; unknown names skipped. Nothing
    /// chosen yet (""): every Bible, so the first two counted besides the study's own come in; "-":
    /// none besides the study's own (every chip turned off).
    static func comparedFromSetting(_ text: String) -> [Bible] {
        if text.isEmpty { return Bible.allCases }
        return text.split(separator: ",").compactMap { Bible(rawValue: String($0)) }
    }

    /// The setting for the Bibles chosen besides the study's own (`comparedFromSetting` reads it back).
    static func comparedSetting(_ chosen: [Bible], counted: Bible) -> String {
        let others = chosen.filter { $0 != counted }
        return others.isEmpty ? "-" : others.map(\.rawValue).joined(separator: ",")
    }

    /// The BSB's uses by the verse's uses: its nth use in a verse is the verse's nth (`places`, by
    /// place id, in order); its untranslated ones ("-") counted, then left out.
    static func bsbUses(_ rows: [(place: ReferenceData.Place, english: String)], places: [String: [Int]]) -> [Use] {
        var seen: [String: Int] = [:]
        return rows.compactMap { row in
            let nth = seen[row.place.id, default: 0]
            seen[row.place.id] = nth + 1
            guard let at = places[row.place.id], nth < at.count, Renderings.core(row.english) != nil else { return nil }
            return Use(place: row.place, position: at[nth], english: row.english, token: nth)
        }
    }

    /// The rows: one per use any of `bibles` links (their uses matched to the verses' uses, `token`),
    /// the use `first` (a verse and which of its uses) on top, then in the Bible's order.
    static func sideBySide(_ bibles: [Bible], uses: [Bible: [Use]], order: [String: Int],
                           first: (place: ReferenceData.Place, token: Int)? = nil) -> SideBySide {
        var rows: [String: SideBySide.Row] = [:]
        for bible in bibles {
            for use in uses[bible] ?? [] {
                guard let token = use.token else { continue }
                let id = "\(use.place.id)#\(token)"
                rows[id, default: SideBySide.Row(place: use.place, token: token, english: [:])].english[bible] = use.english
            }
        }
        let firstID = first.map { "\($0.place.id)#\($0.token)" }
        let sorted = rows.values.sorted { a, b in
            if a.id == firstID || b.id == firstID { return a.id == firstID && b.id != firstID }
            return (order[a.place.book] ?? 99, a.place.chapter, a.place.verse, a.token)
                < (order[b.place.book] ?? 99, b.place.chapter, b.place.verse, b.token)
        }
        return SideBySide(bibles: bibles, rows: sorted)
    }
}

extension ReferenceData {
    /// Every use `bible` links of a Strong's number, with the original word's place and its English.
    func renderingUses(_ strong: String, bible: Renderings.Bible) -> [Renderings.Use] {
        guard let renderingRows, bible != .bsb, let bare = OpenLibrary.bareStrong(strong) else { return [] }
        var found: [Renderings.Use] = []
        renderingRows.query("SELECT book, chapter, verse, position, english FROM renderings WHERE bible=? AND strong=? AND position >= 0",
                            [bible.rawValue, bare]) { r in
            found.append(Renderings.Use(place: ReferenceData.Place(book: r.text(0), chapter: r.int(1), verse: r.int(2)),
                                        position: r.int(3), english: r.text(4)))
        }
        return found
    }

    /// The places of a Strong's number in each verse (place id → STEPBible places, in the text's own
    /// order, not sorted: a joined verse runs 1, 9, 1), every extended number under the bare one, for
    /// matching the BSB's uses (its nth is the text's nth).
    func originalPlaces(_ strong: String) -> [String: [Int]] {
        guard let bare = OpenLibrary.bareStrong(strong) else { return [:] }
        var found: [String: [Int]] = [:]
        for use in uses(bare) {
            found[ReferenceData.Place(book: use.book, chapter: use.chapter, verse: use.verse).id, default: []].append(use.position)
        }
        return found
    }
}

extension OpenLibrary {
    /// The BSB's English for every use of a Strong's number, by verse and the original's order in it.
    func bsbUseRows(_ strong: String) -> [(place: ReferenceData.Place, english: String)] {
        guard let db, let bare = Self.bareStrong(strong) else { return [] }
        var table = false
        db.query("SELECT 1 FROM sqlite_master WHERE name='bsb_words'") { _ in table = true }
        guard table else { return [] }
        var found: [(place: ReferenceData.Place, english: String)] = []
        db.query("SELECT book, chapter, verse, english FROM bsb_words WHERE strong=? ORDER BY book, chapter, verse, original_order", [bare]) { r in
            found.append((ReferenceData.Place(book: r.text(0), chapter: r.int(1), verse: r.int(2)), r.text(3)))
        }
        return found
    }
}
