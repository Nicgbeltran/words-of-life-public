import Foundation

/// The web app's open library (README › Open library), read only from its `library.sqlite3`: on the
/// Mac in the web app's data folder, on iPhone and iPad from a copy in Documents/Reference (as
/// ReferenceData and VaultData read theirs). A port of the reading half of server/library.py
/// (`commentary`, `chapter_commentary`, `compare`, `fathers`, `topics_for`, `topic`,
/// `articles_for`, `article`, `introduction`, `confessions_for`, `creed`, `parallels_for`,
/// `devotional`, `senses`, `domain`, `counts`): the same queries and the same order. Sources are
/// read by kind from its `sources` table, so a work added to the library later shows up here
/// without more native work. Passages it points to are positions (Romans 8:28 is 8028), shown in
/// your NASB95 through `passage`. A missing file just turns these sections off. Its one connection
/// is read-only and serialized (SQLITE_OPEN_FULLMUTEX) and nothing else in it changes, so search
/// fields query it from a worker (`topicsNamed`, `articlesTitled`).
final class OpenLibrary: @unchecked Sendable {
    struct Source: Hashable, Identifiable {
        var id: String
        var kind = ""
        var name: String
        var short: String
        var licence: String
        var rows = 0
    }

    /// A passage the library points to, as the web app keeps them (positions: chapter × 1000 + verse;
    /// a whole chapter runs to verse 999).
    struct Ref: Hashable, Identifiable {
        var book: String
        var start: Int
        var finish: Int
        var id: String { "\(book) \(start)-\(finish)" }
        var label: String { OpenLibrary.label(book, start, finish) }
        var chapter: Int { start / 1000 }
        /// Where it opens in the reader: its first chapter, from its first verse (to its last, when
        /// it ends in that chapter).
        var opening: PassageRef {
            let (c1, v1) = OpenLibrary.unposition(start), (c2, v2) = OpenLibrary.unposition(finish)
            let first = max(1, v1)
            return PassageRef(book: book, chapter: c1, verse: first, endVerse: c2 == c1 && v2 < 999 && v2 > first ? v2 : nil)
        }
    }

    /// A passage with your library's words: within its first chapter and at most `most` verses
    /// (server/library.py `passage`).
    struct Passage: Hashable, Identifiable {
        var ref: Ref
        var chapter: Int
        var start: Int
        var end: Int
        var continues: Bool
        var verses: [Verse]
        var id: String { ref.id }
        var label: String { ref.label }
        var text: String { verses.map(\.text).joined(separator: " ") }
        var opening: PassageRef { PassageRef(book: ref.book, chapter: chapter, verse: start, endVerse: end > start ? end : nil) }
    }
    struct Verse: Hashable {
        var verse: Int
        var text: String
    }

    struct Comment: Hashable, Identifiable {
        var verse: Int
        var last: Int
        var text: String
        /// The nearest note before the verses, shown when a verse-by-verse commentary has none on them.
        var earlier = false
        /// The sermon it was printed with (Spurgeon's expositions), which opens at it.
        var sermon: Sermons.Link?
        var id: String { "\(verse)-\(last)-\(sermon?.id ?? 0)-\(text.prefix(24))" }

        /// "Verse 15", "Verses 10–16", "From verse 12" or "Verse 12 (the nearest note before these verses)".
        var label: String {
            if earlier { return "Verse \(verse) (the nearest note before these verses)" }
            if last >= 999 { return "From verse \(verse)" }
            return last > verse ? "Verses \(verse)–\(last)" : "Verse \(verse)"
        }
    }

    /// A dictionary article to open, as a chip (Tyndale's profiles and themes beside its notes).
    struct ArticleLink: Hashable, Identifiable {
        var id: Int
        var source: String
        var title: String
        /// In the column: the verse of the chapter it's about (1 when it starts earlier).
        var verse = 1
        var kindName: String { ["tyndale-profiles": "Profile", "tyndale-themes": "Theme", "macarthur-charts": "Chart", "ivp-articles": "Background"][source] ?? "Article" }
    }

    struct Commentary: Identifiable {
        var source: Source
        var comments: [Comment]
        /// The commentary's overview of the chapter (or psalm), when it has one.
        var overview: String?
        /// Whether it introduces the book, and its articles on these verses (Tyndale's profiles and themes, MacArthur's charts).
        var introduction = false
        var articles: [ArticleLink] = []
        var id: String { source.id }
    }

    struct Rendering: Identifiable {
        var source: Source
        /// Each verse, with its translators' footnotes (shown as †).
        var verses: [(verse: Int, text: String, notes: [String])]
        /// The translation's own number where it differs (the Vulgate's "Psalm 22:1" at Psalm 23:1).
        var numbers: [Int: String] = [:]
        var id: String { source.id }
        /// Greek (the Statistical Restoration), set in a face that has it.
        var greek: Bool { OpenLibrary.isGreek(verses.first?.text ?? "") }
    }

    /// A page of the library to open in its sheet (the web app's drawer cards).
    enum Page: Hashable, Identifiable {
        // What the library holds is the Library tab now (LibraryPage.swift, decision 115), not a page.
        case topic(Int)
        case article(Int)
        /// A confession or catechism, opened at one item.
        case creed(String, item: Int?)
        case introduction(book: String, source: String)
        /// The words with a meaning in one semantic domain.
        case domain(language: String, code: String)
        /// One of Spurgeon's sermons (Sermons.swift), opened at a paragraph.
        case sermon(Int, at: Int?)
        /// The Topic Guide for a theme, your topic studies, and one study (GuideViews.swift).
        case guide(String)
        case studies
        case study(String)
        /// The guide on a study's theme, to add more to that study.
        case addTo(String)
        /// Every one of the UBS Bible Routes (the Routes cover's page), and one on its map (AtlasViews.swift).
        case journeys
        case journey(Int)
        /// The classic books, and one book (at a section, opened at a paragraph) (BookViews.swift).
        case books
        case book(String, section: Int?, at: Int?)
        /// A picture (Doré's woodcut, Blake's plate, a UBS illustration or an old map), the old maps,
        /// the hymnal and one hymn (PictureViews.swift).
        case picture(Int)
        case maps
        case hymns
        case hymn(Int)
        /// The books outside the 66 (OtherBooksViews.swift); each opens in the books' reader
        /// (Reading.Kind.otherBook).
        case otherBooks
        /// The picture collections; one collection (a source's id, or "places" for the photos of
        /// places); one photo of a place (atlas.sqlite3, Geo.swift).
        case pictures
        case collection(String)
        case placePhoto(String)
        /// BDB's or LSJ's entry, or a grammar's article, at a place in it (LanguageViews.swift).
        case language(Int, anchor: String?)
        /// A grammar's articles in order.
        case grammar(String)
        /// Robertson's Harmony of the Gospels: its sections (nil), or one section with the Gospels
        /// side by side (HarmonyViews.swift).
        case harmony(String?)
        /// Side-by-Side Parallel & OT-in-NT Synopsis with Brenton Septuagint and word-diff highlighting (SynopsisViews.swift).
        case synopsis(book: String, chapter: Int, start: Int, end: Int)
        /// Interactive Offline Biblical Timeline synced to the chapter being read (BiblicalTimelineViews.swift).
        case timeline
        /// Spatial Cross-Reference Canvas / Study Board (StudyBoardViews.swift, Wave 4 Decision 212).
        case studyBoard(String?)
        /// Voice-to-Verse Quick Capture (VoiceCaptureViews.swift, Wave 5 Decision 213).
        case voiceCapture
        /// Dynamic Topical Reading Plans (TopicalPlanViews.swift, Wave 5 Decision 213).
        case topicalPlans
        /// 66-Book / 1,189-Chapter Study Density Heatmap (StudyHeatmapViews.swift, Wave 5 Decision 213).
        case heatmap
        /// Tap-Your-Handwriting Sermon Audio Replay (SermonAudioReplayViews.swift, Wave 6 Design 1 Decision 214).
        case sermonReplay(String?)
        /// Visual Phrasing, Arcing & Discourse Flow (DiscourseArcViews.swift, Wave 6 Design 2 Decision 214).
        case discourseArc(book: String, chapter: Int, start: Int, end: Int)
        // w1-bookpage: a book's Book Overview, Whole Book and Book Chart (BookPageView.swift).
        case bookOverview(book: String, part: BookOverviewPart)
        // MARK: w1-doctrine: a subject's Doctrine page (DoctrineViews.swift); "" lists the subjects.
        case doctrine(String)
        var id: String { "\(self)" }
        /// Pages laid out wider than the others (Harmony, Synopsis, Timeline, Study Board, Heatmap, Sermon Replay, Discourse Arc).
        var isWide: Bool {
            switch self {
            case .harmony(.some), .synopsis, .timeline, .studyBoard, .heatmap, .sermonReplay, .discourseArc: true
            case .bookOverview(_, let part): part == .chart // w1-bookpage
            default: false
            }
        }
    }

    static let attribution = "The library: public-domain and openly licensed works (README › Open library); each names its source."
    /// The licence line under a commentary, as the web app writes it.
    static func credit(_ source: Source) -> String {
        "\(source.name): \(source.licence)"
            + (["CrossWire", "LaParola", "Tyndale", "SermonIndex", "Xiphos", "MacArthur", "Crossway", "STEM", "CCEL", "Gutenberg"]
                .contains { source.licence.contains($0) }
               || ["vault", "pictures", "maps", "atlas", "hymns"].contains(source.kind)
               ? "." : ". Via the Free Use Bible API (bible.helloao.org).")
    }

    /// Read here and by the styled works' lookups (StyledText.swift).
    let db: SQLiteReader?
    var isAvailable: Bool { db != nil }
    let styledSourcesMemo = StyledSourcesMemo()
    let abbreviationsMemo = AbbreviationsMemo()
    /// The sources, tables and chapters read once (OpenLibraryMemo.swift, lane speed-audit).
    let memo = OpenLibraryMemo()

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: "library.sqlite3"))
    }

    /// A query on library.sqlite3, for readers kept in their own files (TopicGuide.swift).
    func query(_ sql: String, _ args: [Any?] = [], row: (SQLiteReader.Row) -> Void) { db?.query(sql, args, row: row) }

    /// An article's id in this library from its durable key (`isbe|ADOPTION` is source and key).
    func articleID(source: String, key: String) -> Int? {
        var found: Int?
        db?.query("SELECT id FROM articles WHERE source=? AND key=?", [source, key]) { found = $0.int(0) }
        // A key saved while the source was read in the wrong encoding ("LORD\u{FFFD}S SUPPER", lane
        // Data honest): U+FFFD stands for one letter (ReplacementMatch), when exactly one key agrees.
        if found == nil, ReplacementMatch.holds(key) {
            var agreeing: [Int] = []
            db?.query("SELECT id, key FROM articles WHERE source=? AND length(key)=?", [source, (key as NSString).length]) { r in
                if ReplacementMatch.equal(key, r.text(1)) { agreeing.append(r.int(0)) }
            }
            if agreeing.count == 1 { found = agreeing[0] }
        }
        return found
    }

    /// {topic id: durable key}: its index and name ("nave|Adoption"), with a count for the few names
    /// an index uses twice, so references survive rebuilding the library (server/library.py `topic_keys`).
    func topicKeys() -> [Int: String] {
        memo.topicKeys {
            var keys: [Int: String] = [:], seen: [String: Int] = [:]
            db?.query("SELECT id,source,name FROM topics ORDER BY id") { r in
                let base = "\(r.text(1))|\(r.text(2))"
                seen[base, default: 0] += 1
                keys[r.int(0)] = seen[base] == 1 ? base : "\(base)|\(seen[base]!)"
            }
            return keys
        }
    }

    // MARK: Positions and passages

    static func position(_ chapter: Int, _ verse: Int) -> Int { chapter * 1000 + verse }
    static func unposition(_ value: Int) -> (Int, Int) { (value / 1000, value % 1000) }

    /// Romans 8:1, Romans 8:1–4, Genesis 1:1–2:3, Psalm 23 (a whole chapter).
    static func label(_ book: String, _ start: Int, _ finish: Int) -> String {
        let (c1, first) = unposition(start), (c2, v2) = unposition(finish)
        let name = book == "Psalms" && c1 == c2 ? "Psalm" : book
        if first <= 1 && v2 >= 999 && c1 == c2 { return "\(name) \(c1)" }
        let v1 = max(first, 1)
        if c1 == c2 { return "\(name) \(c1):\(v1)" + (v2 != v1 ? "–\(v2)" : "") }
        return v2 < 999 ? "\(name) \(c1):\(v1)–\(c2):\(v2)" : "\(name) \(c1):\(v1)–\(c2)"
    }

    /// `verses(book, chapter, first, last, limit)` gives your NASB95 (Library.verses).
    static func passage(_ ref: Ref, most: Int, verses: (String, Int, Int, Int, Int) -> [Verse]) -> Passage {
        let (chapter, v1) = unposition(ref.start), (lastChapter, v2) = unposition(ref.finish)
        let first = max(1, v1)
        let found = verses(ref.book, chapter, first, lastChapter != chapter ? 999 : v2, most + 1)
        let shown = Array(found.prefix(most))
        return Passage(ref: ref, chapter: chapter, start: first, end: shown.last?.verse ?? first,
                       continues: found.count > most || lastChapter != chapter, verses: shown)
    }

    /// The selected verses' words, lower case and crudely singular, for ranking titles they name.
    static func words(in texts: [String]) -> Set<String> {
        Set(asciiWords(texts.joined(separator: " ")).filter { $0.count > 2 }.map(singular))
    }

    static let smallWords: Set<String> = ["the", "and", "for", "with", "from", "that", "this", "his", "her", "its", "new", "old", "testament", "book"]

    /// True when a title's own words are in the verses (Rod, Shadow of Death, Shepherd).
    static func namedHere(_ title: String, _ words: Set<String>) -> Bool {
        let wanted = asciiWords(title).filter { $0.count > 2 && !smallWords.contains($0) }.map(singular)
        return !wanted.isEmpty && wanted.contains { words.contains($0) }
    }

    /// `re.findall(r"[a-z]+", text.lower())`.
    private static func asciiWords(_ text: String) -> [String] {
        var found: [String] = [], current = ""
        for scalar in text.lowercased().unicodeScalars {
            if scalar >= "a" && scalar <= "z" { current.unicodeScalars.append(scalar) } else if !current.isEmpty {
                found.append(current)
                current = ""
            }
        }
        if !current.isEmpty { found.append(current) }
        return found
    }

    /// `w.rstrip('s')`.
    private static func singular(_ word: String) -> String {
        var w = Substring(word)
        while w.hasSuffix("s") { w = w.dropLast() }
        return String(w)
    }

    // MARK: Sources

    /// Read once per kind for the library's lifetime (the tab strip asked twice per Bible tab per
    /// redraw, lane speed-audit).
    func sources(kind: String) -> [Source] {
        guard let db else { return [] }
        return memo.sources(kind: kind) {
            var found: [Source] = []
            db.query("SELECT id,kind,name,short,licence,rows FROM sources WHERE kind=? ORDER BY ord", [kind]) { r in
                found.append(Source(id: r.text(0), kind: r.text(1), name: r.text(2), short: r.text(3), licence: r.text(4), rows: r.int(5)))
            }
            return found
        }
    }

    /// Whether an id is one of the library's commentaries (the iPhone's Compare, lane BOOK).
    func isCommentary(_ id: String) -> Bool { sources(kind: "commentary").contains { $0.id == id } }
    /// The commentaries with notes in any of these books (Covers' testaments and books, W1-27).
    func commentarySources(books: [String]) -> [String] {
        guard let db, !books.isEmpty else { return [] }
        var found: [String] = []
        db.query("SELECT DISTINCT c.source FROM comments c WHERE c.book IN (\(books.map { _ in "?" }.joined(separator: ",")))", books.map { $0 as Any? }) {
            found.append($0.text(0))
        }
        return found
    }

    /// The commentaries with something on a chapter (or on one verse of it), in the library's order:
    /// the Library's "Has Romans 8" filter and the commentary menu (Catalog.swift, decision 115).
    func commentarySources(book: String, chapter: Int, verse: Int? = nil) -> [String] {
        guard let db else { return [] }
        var found: [String] = []
        if let verse {
            db.query("""
                SELECT DISTINCT c.source FROM comments c JOIN sources s ON s.id=c.source
                WHERE c.book=? AND c.chapter=? AND c.verse<=? AND c.last>=? ORDER BY s.ord
                """, [book, chapter, verse, verse]) { found.append($0.text(0)) }
        } else {
            db.query("SELECT DISTINCT c.source FROM comments c JOIN sources s ON s.id=c.source WHERE c.book=? AND c.chapter=? ORDER BY s.ord",
                     [book, chapter]) { found.append($0.text(0)) }
        }
        return found
    }

    /// A dictionary's articles or a topical index's topics by title, for the work's page in the
    /// Library (LibraryWorkPage): (id, title), the first `limit`, filtered by words in the title.
    func entries(source: String, kind: String, matching text: String = "", limit: Int = 400) -> [(id: Int, title: String)] {
        guard let db else { return [] }
        let table = kind == "topics" ? "topics" : "articles", column = kind == "topics" ? "name" : "title"
        var found: [(id: Int, title: String)] = []
        let words = text.split(whereSeparator: \.isWhitespace).map { "%\($0)%" }
        let filter = words.map { _ in " AND \(column) LIKE ?" }.joined()
        var args: [Any?] = [source]
        args += words.map { String($0) as Any? }
        db.query("SELECT id,\(column) FROM \(table) WHERE source=?\(filter) ORDER BY \(column) COLLATE NOCASE LIMIT \(limit)", args) {
            found.append(($0.int(0), $0.text(1)))
        }
        return found
    }

    /// `entries` for a work's page as its field is typed, off the main actor: a LIKE on every title
    /// (lane reader-fixes, wol-1015-library-body-queries).
    func entriesLater(source: String, kind: String, matching text: String) async -> [(id: Int, title: String)] {
        await LatestSearch.onWorker { self.entries(source: source, kind: kind, matching: text) }
    }

    /// The UBS Bible Routes, by number, read on a worker (the Journeys page).
    func journeys() async -> [Atlas.Route] {
        await LatestSearch.onWorker { Atlas.routes(self) }
    }

    /// Everything the library holds, by kind (the Library sheet's list).
    func allSources() -> [Source] {
        guard let db else { return [] }
        var found: [Source] = []
        db.query("SELECT id,kind,name,short,licence,rows FROM sources ORDER BY kind,ord") { r in
            found.append(Source(id: r.text(0), kind: r.text(1), name: r.text(2), short: r.text(3), licence: r.text(4), rows: r.int(5)))
        }
        return found
    }

    /// The kinds of work the library holds (commentary, fathers, topics…), read once.
    private(set) lazy var kinds: Set<String> = Set(allSources().map(\.kind))

    /// The licence line of the first source of a kind (the fathers, the confessions, the parallels).
    func licence(kind: String) -> String { sources(kind: kind).first?.licence ?? "" }

    /// Asked once per table (a `sqlite_master` query stood before every picture, hymn and
    /// Septuagint read, lane speed-audit). Not private: ContentPlans.swift reads people_groups.
    func hasTable(_ name: String) -> Bool {
        guard let db else { return false }
        return memo.hasTable(name) {
            var found = false
            db.query("SELECT 1 FROM sqlite_master WHERE name=?", [name]) { _ in found = true }
            return found
        }
    }

    // MARK: The word each verse turns on (server/verse_words.py)

    /// Each verse's key word in a chapter (docs/redesign.md › The word a verse turns on), from the
    /// `verse_words` table; none from a library built before it.
    func keyWords(book: String, chapter: Int) -> [Int: VerseKeyWord] {
        guard let db, hasTable("verse_words") else { return [:] }
        var found: [Int: VerseKeyWord] = [:]
        db.query("""
            SELECT verse,strong,original,position,IFNULL(english,''),IFNULL(gloss,''),IFNULL(why,''),IFNULL(agree,0)
            FROM verse_words WHERE book=? AND chapter=?
            """, [book, chapter]) { r in
            found[r.int(0)] = VerseKeyWord(verse: r.int(0), strong: r.text(1), original: r.text(2), position: r.int(3), english: r.text(4),
                                           gloss: r.text(5), byCommentators: r.text(6) == "commentators", agree: r.int(7))
        }
        return found
    }

    // MARK: How much there is on the verses (the study tabs)

    struct Counts: Equatable {
        var translations = 0, commentary = 0, fathers = 0, topics = 0, confessions = 0, parallels = 0, dictionary = 0
    }

    func counts(book: String, chapter: Int, start: Int, end: Int) -> Counts? {
        guard let db, start >= 1, end >= start else { return nil }
        let first = Self.position(chapter, start), last = Self.position(chapter, end)
        func one(_ sql: String, _ args: [Any?]) -> Int {
            var n = 0
            db.query(sql, args) { n = $0.int(0) }
            return n
        }
        return Counts(
            translations: one("SELECT COUNT(*) FROM sources WHERE kind='translation'", []),
            commentary: one("SELECT COUNT(DISTINCT source) FROM comments WHERE book=? AND chapter=? AND verse<=?", [book, chapter, end]),
            fathers: one("SELECT COUNT(*) FROM father_comments WHERE book=? AND start<=? AND finish>=?", [book, last, first]),
            topics: one("""
                SELECT COUNT(DISTINCT topic) FROM topic_refs WHERE book=? AND start<=? AND finish>=? AND finish-start<3000
                AND topic NOT IN (SELECT id FROM topics WHERE source='openbible')
                """, [book, last, first]),
            confessions: one("SELECT COUNT(*) FROM (SELECT DISTINCT creed,item FROM creed_proofs WHERE book=? AND start<=? AND finish>=?)", [book, last, first]),
            parallels: one("SELECT COUNT(DISTINCT grp) FROM parallels WHERE book=? AND start<=? AND finish>=?", [book, last, first]),
            dictionary: one("SELECT COUNT(DISTINCT article) FROM article_refs WHERE book=? AND start<=? AND finish>=?", [book, last, first]))
    }

    // MARK: Commentaries

    static let sectioned: Set<String> = ["matthew-henry", "keil-delitzsch", "john-calvin", "catena-aurea"]
    /// The articles a commentary shows as chips on the verses they're about (article_refs.main):
    /// Tyndale's profiles and themes, MacArthur's charts, Life Application's profiles and charts (decision 116),
    /// the Reformation Heritage KJV Study Bible's doctrinal articles on the chapters that point to them (server/rhb.py).
    static let articleChips: [String: [String]] = ["tyndale": ["tyndale-profiles", "tyndale-themes"], "ivp": ["ivp-articles"],
                                                   "macarthur": ["macarthur-charts"], "lasb": ["lasb-profiles", "lasb-charts"],
                                                   "rhb": ["rhb-articles"]]

    private static func placeholders(_ items: [String]) -> String { items.map { _ in "?" }.joined(separator: ",") }

    private func introduces(_ source: String, _ book: String) -> Bool {
        var found = false
        db?.query("SELECT 1 FROM intros WHERE source=? AND book=?", [source, book]) { _ in found = true }
        return found
    }

    private func overview(_ source: String, _ book: String, _ chapter: Int) -> String? {
        var found: String?
        db?.query("SELECT text FROM chapter_intros WHERE source=? AND book=? AND chapter=?", [source, book, chapter]) { found = $0.text(0) }
        return found
    }

    /// What each commentary says on the verses: every comment whose verses overlap them (those
    /// starting on them first), or the nearest earlier note, marked; with the chapter's overview and
    /// (Tyndale's) the profiles and themes on them. Commentaries with nothing to show are left out.
    /// `only`: just these sources (the iPhone's Compare, lane BOOK), in the library's order.
    func commentaries(book: String, chapter: Int, start: Int, end: Int, only: Set<String>? = nil) -> [Commentary] {
        guard let db, start >= 1, end >= start else { return [] }
        let wanted = sources(kind: "commentary").filter { only?.contains($0.id) ?? true }
        guard !wanted.isEmpty else { return [] }
        let wantedIDs = Set(wanted.map(\.id))

        // 1. Bulk overlapping comments across all commentary sources (1 query instead of ~60).
        var commentsBySource: [String: [Comment]] = [:]
        db.query("""
            SELECT source,verse,last,text FROM comments WHERE book=? AND chapter=? AND verse<=? AND last>=?
            ORDER BY source,verse,last,rowid
            """, [book, chapter, end, start]) { r in
            let src = r.text(0)
            guard wantedIDs.contains(src) else { return }
            commentsBySource[src, default: []].append(Comment(verse: r.int(1), last: r.int(2), text: r.text(3)))
        }
        for (src, var list) in commentsBySource {
            let wider = Self.sectionsFirst.contains(src) ? -1 : 1
            list.sort { ($0.verse < start ? 1 : 0, $0.verse, $0.last * wider) < ($1.verse < start ? 1 : 0, $1.verse, $1.last * wider) }
            commentsBySource[src] = list
        }

        // 2. Bulk fallback earlier comment for sources with no overlapping note (1 query instead of ~50).
        if start > 1 {
            let missing = wantedIDs.subtracting(commentsBySource.keys)
            if !missing.isEmpty {
                var best: [String: (verse: Int, rowid: Int, last: Int, text: String)] = [:]
                db.query("""
                    SELECT source,verse,last,text,rowid FROM comments WHERE book=? AND chapter=? AND verse<?
                    """, [book, chapter, start]) { r in
                    let src = r.text(0)
                    guard missing.contains(src) else { return }
                    let v = r.int(1), rowid = r.int(4)
                    if let cur = best[src], (cur.verse, cur.rowid) > (v, rowid) { return }
                    best[src] = (v, rowid, r.int(2), r.text(3))
                }
                for (src, hit) in best {
                    commentsBySource[src] = [Comment(verse: hit.verse, last: hit.last, text: hit.text, earlier: true)]
                }
            }
        }

        // 3. Bulk article chips across all wanted commentary sources (1 query instead of per-source).
        var chipToSources: [String: [String]] = [:]
        var allChips: [String] = []
        for s in wanted {
            if let chips = Self.articleChips[s.id] {
                for chip in chips {
                    if chipToSources[chip] == nil { allChips.append(chip) }
                    chipToSources[chip, default: []].append(s.id)
                }
            }
        }
        var articlesBySource: [String: [ArticleLink]] = [:]
        if !allChips.isEmpty {
            db.query("""
                SELECT DISTINCT a.id,a.source,a.title FROM article_refs r JOIN articles a ON a.id=r.article WHERE r.main=1
                AND r.book=? AND r.start<=? AND r.finish>=? AND a.source IN (\(Self.placeholders(allChips)))
                ORDER BY a.source DESC,a.title
                """, [book, Self.position(chapter, end), Self.position(chapter, start)] + allChips) { r in
                let link = ArticleLink(id: r.int(0), source: r.text(1), title: r.text(2))
                for owner in chipToSources[link.source] ?? [] {
                    articlesBySource[owner, default: []].append(link)
                }
            }
        }

        // 4. Bulk chapter overviews (1 query instead of ~60).
        var overviews: [String: String] = [:]
        db.query("SELECT source,text FROM chapter_intros WHERE book=? AND chapter=?", [book, chapter]) { r in
            let src = r.text(0)
            if wantedIDs.contains(src) { overviews[src] = r.text(1) }
        }

        // 5. Bulk book introductions (1 query instead of ~60).
        var introSources = Set<String>()
        db.query("SELECT DISTINCT source FROM intros WHERE book=?", [book]) { r in
            let src = r.text(0)
            if wantedIDs.contains(src) { introSources.insert(src) }
        }

        return wanted.compactMap { source in
            let comments = commentsBySource[source.id] ?? []
            let overview = overviews[source.id]
            let articles = articlesBySource[source.id] ?? []
            guard !comments.isEmpty || overview != nil || !articles.isEmpty else { return nil }
            return Commentary(source: source, comments: comments, overview: overview,
                              introduction: introSources.contains(source.id), articles: articles)
        }
    }

    /// A commentary for the column beside the text, with how much it has on the chapter.
    struct ColumnSource: Hashable, Identifiable {
        var source: Source
        var count: Int
        var overview: Bool
        var id: String { source.id }
    }

    /// One entry in the column: a commentary's note, or (`doc`) a vault document's words on the passage.
    struct ColumnEntry: Hashable, Identifiable {
        var verse: Int
        var last: Int
        var text: String
        var doc: VaultData.Card?
        /// The sermon it's from (Spurgeon's expositions and sermons), which opens at it.
        var sermon: Sermons.Link?
        /// On the chapter as a whole: listed after the verses, and followed by no verse in particular.
        var whole = false
        var id: String { "\(verse)-\(last)-\(doc?.id ?? 0)-\(sermon?.id ?? 0)-\(text.prefix(24))" }
    }

    struct ChapterCommentary {
        var source: Source
        var entries: [ColumnEntry]
        var overview: String?
        var introduction: Bool
        var articles: [ArticleLink]
        /// Whether any entry has Greek or Hebrew, found once when the chapter is read (the column
        /// scanned every entry's text on every redraw); nil where the reader didn't look (the vault's
        /// and Spurgeon's columns), and the view looks itself.
        var hasGreek: Bool? = nil
    }

    /// The commentaries' groups for the menus (server/library.py COMMENTARY_GROUPS: study notes, whole
    /// Bible, preaching, Greek New Testament…), by source: the group's name and place. A library built
    /// before groups has none.
    private(set) lazy var commentaryGroups: [String: (name: String, order: Int)] = {
        var found: [String: (name: String, order: Int)] = [:]
        if hasTable("source_groups") {
            db?.query("SELECT source,grp,grp_ord FROM source_groups") { found[$0.text(0)] = ($0.text(1), $0.int(2)) }
        }
        return found
    }()

    /// Items in the library's commentary groups, in the groups' order and each group in the items'
    /// order; those in no group come last, under "Other" (or, with no groups at all, alone and unnamed).
    static func grouped<T>(_ items: [T], id: (T) -> String, groups: [String: (name: String, order: Int)]) -> [(name: String, items: [T])] {
        guard !groups.isEmpty else { return items.isEmpty ? [] : [("", items)] }
        var out: [(name: String, order: Int, items: [T])] = []
        for item in items {
            let group = groups[id(item)] ?? ("Other", Int.max)
            if let i = out.firstIndex(where: { $0.name == group.name }) { out[i].items.append(item) } else { out.append((group.name, group.order, [item])) }
        }
        return out.sorted { $0.order < $1.order }.map { ($0.name, $0.items) }
    }

    /// The commentaries with their count on a chapter, so the reader can choose.
    func columnSources(book: String, chapter: Int) -> [ColumnSource] {
        guard let db else { return [] }
        // Read once per chapter (a GROUP BY over every comment on it, asked on every verse scrolled).
        return memo.columnSources(book: book, chapter: chapter) {
            var counts: [String: Int] = [:], overviews = Set<String>()
            db.query("SELECT source,COUNT(*) FROM comments WHERE book=? AND chapter=? GROUP BY source", [book, chapter]) { counts[$0.text(0)] = $0.int(1) }
            db.query("SELECT source FROM chapter_intros WHERE book=? AND chapter=?", [book, chapter]) { overviews.insert($0.text(0)) }
            return sources(kind: "commentary").map { ColumnSource(source: $0, count: counts[$0.id] ?? 0, overview: overviews.contains($0.id)) }
        }
    }

    /// A chapter's verses in the translations the older works quote (KJV, ASV, Geneva, Darby, YLT),
    /// as words: what a reprinted verse is known by (PrintedVerse). One read a chapter, kept.
    func printedVerseWords(book: String, chapter: Int) -> PrintedVerse.ChapterWords {
        guard let db else { return PrintedVerse.ChapterWords() }
        return memo.printedVerseWords(book: book, chapter: chapter) {
            var texts: [String: [Int: String]] = [:]
            let named = PrintedVerse.translations.map { "'\($0)'" }.joined(separator: ",")
            db.query("SELECT source,verse,text FROM bible WHERE book=? AND chapter=? AND source IN (\(named))", [book, chapter]) {
                texts[$0.text(0), default: [:]][$0.int(1)] = $0.text(2)
            }
            return PrintedVerse.ChapterWords(texts: PrintedVerse.translations.map { texts[$0] ?? [:] })
        }
    }

    /// A commentary on a whole chapter, for reading beside the text: every comment in verse order,
    /// the chapter's overview, whether it introduces the book, Tyndale's profiles and themes. Read
    /// once per chapter and source (the column asked again at every verse scrolled, lane speed-audit).
    func chapterCommentary(book: String, chapter: Int, source id: String) -> ChapterCommentary? {
        guard db != nil else { return nil }
        return memo.chapterCommentary(source: id, book: book, chapter: chapter) { readChapterCommentary(book: book, chapter: chapter, source: id) }
    }

    private func readChapterCommentary(book: String, chapter: Int, source id: String) -> ChapterCommentary? {
        guard let db, let source = sources(kind: "commentary").first(where: { $0.id == id }) else { return nil }
        var entries: [ColumnEntry] = []
        db.query("SELECT verse,last,text FROM comments WHERE source=? AND book=? AND chapter=? ORDER BY verse,last\(Self.sectionsFirst.contains(id) ? " DESC" : ""),rowid",
                 [id, book, chapter]) { entries.append(ColumnEntry(verse: $0.int(0), last: $0.int(1), text: $0.text(2))) }
        var articles: [ArticleLink] = []
        if let chips = Self.articleChips[id] {
            db.query("""
                SELECT DISTINCT a.id,a.source,a.title,r.start,r.finish FROM article_refs r JOIN articles a ON a.id=r.article
                WHERE r.main=1 AND r.book=? AND r.start<=? AND r.finish>=? AND a.source IN (\(Self.placeholders(chips)))
                ORDER BY r.start,a.title
                """, [book, Self.position(chapter, 999), Self.position(chapter, 0)] + chips) { r in
                guard !articles.contains(where: { $0.id == r.int(0) }) else { return }
                let (c1, v1) = Self.unposition(r.int(3))
                articles.append(ArticleLink(id: r.int(0), source: r.text(1), title: r.text(2), verse: c1 == chapter ? v1 : 1))
            }
        }
        return ChapterCommentary(source: source, entries: entries, overview: overview(id, book, chapter),
                                 introduction: introduces(id, book), articles: articles,
                                 hasGreek: entries.contains { CommentGreek.hasGreek($0.text) })
    }

    /// The entry that speaks to a verse (CommentaryBeside.tsx `entryFor`): of those taking it in,
    /// the one starting nearest it (on a tie the first, the shortest); failing that, the nearest
    /// before it; nil when every entry starts later.
    static func entry(for verse: Int, in entries: [ColumnEntry]) -> Int? {
        var covering: Int?, before: Int?
        for (i, e) in entries.enumerated() where e.verse <= verse && !e.whole {
            if before == nil || e.verse > entries[before!].verse { before = i }
            if e.last >= verse, covering == nil || e.verse > entries[covering!].verse { covering = i }
        }
        return covering ?? before
    }

    /// "The whole chapter", "Verses 3–8" (to the chapter's end at most), "Verse 4".
    static func span(_ e: ColumnEntry, lastVerse: Int) -> String {
        if e.verse <= 1 && e.last >= max(lastVerse, 999) { return "The whole chapter" }
        if e.last >= 999 || e.last >= lastVerse { return e.verse >= lastVerse ? "Verse \(e.verse)" : "Verses \(e.verse)–\(lastVerse)" }
        return e.last > e.verse ? "Verses \(e.verse)–\(e.last)" : "Verse \(e.verse)"
    }

    struct Introduction {
        var book: String
        var source: Source
        var text: String
        /// Every commentary introducing the book.
        var others: [Source]
    }

    /// A commentary's introduction to a book (Tyndale's unless another is asked for; the first
    /// there is when that one has none).
    func introduction(book: String, source wanted: String = "tyndale") -> Introduction? {
        guard let db else { return nil }
        var others: [Source] = []
        db.query("SELECT s.id,s.kind,s.name,s.short,s.licence FROM intros i JOIN sources s ON s.id=i.source WHERE i.book=? ORDER BY s.ord", [book]) { r in
            others.append(Source(id: r.text(0), kind: r.text(1), name: r.text(2), short: r.text(3), licence: r.text(4)))
        }
        for source in [others.first { $0.id == wanted }, others.first].compactMap({ $0 }) {
            var text: String?
            db.query("SELECT text FROM intros WHERE source=? AND book=?", [source.id, book]) { text = $0.text(0) }
            if let text { return Introduction(book: book, source: source, text: text, others: others) }
        }
        return nil
    }

    // MARK: Translations

    /// The verses in the other translations (up to 30 verses), each that has them.
    func translations(book: String, chapter: Int, start: Int, end: Int) -> [Rendering] {
        guard let db, start >= 1, end >= start else { return [] }
        let last = min(end, start + 29)
        let wanted = sources(kind: "translation").filter { $0.id != StudyBible.id }
        guard !wanted.isEmpty else { return [] }
        let wantedIDs = wanted.map(\.id)
        var bySource: [String: [(verse: Int, text: String, notes: [String])]] = [:]
        db.query("SELECT source,verse,text,notes FROM bible WHERE source IN (\(Self.placeholders(wantedIDs))) AND book=? AND chapter=? AND verse BETWEEN ? AND ? ORDER BY source,verse",
                 wantedIDs + [book, chapter, start, last]) { r in
            let src = r.text(0)
            let notes = r.optionalText(3).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] } ?? []
            bySource[src, default: []].append((r.int(1), r.text(2), notes))
        }
        return wanted.compactMap { source in
            guard let verses = bySource[source.id], !verses.isEmpty else { return nil }
            return Rendering(source: source, verses: verses,
                             numbers: numbers(source: source.id, book: book, chapter: chapter))
        }
    }

    /// One Septuagint verse at the NASB95 verse its map matches (server/septuagint.py `for_verses`):
    /// Brenton's Greek and English, its own reference, whether that's numbered differently, and
    /// whether the match is loose (its text differs).
    struct SeptuagintVerse: Hashable {
        var verse: Int
        var lxx: String
        var renumbered: Bool
        var greek: String
        var english: String
        var loose: Bool
    }
    static let looseMatch = 0.2

    func septuagintVerses(book: String, chapter: Int, start: Int, end: Int) -> [SeptuagintVerse] {
        guard let db, hasTable("lxx_map") else { return [] }
        var found: [SeptuagintVerse] = []
        db.query("""
            SELECT m.verse,m.lxx_book,m.lxx_chapter,m.lxx_verse,m.score,l.greek,l.english FROM lxx_map m
            LEFT JOIN lxx l ON l.book=m.lxx_book AND l.chapter=m.lxx_chapter AND l.verse=m.lxx_verse
            WHERE m.book=? AND m.chapter=? AND m.verse BETWEEN ? AND ? ORDER BY m.verse
            """, [book, chapter, start, end]) { r in
            let name = Self.septuagintNames[r.text(1)] ?? r.text(1)
            found.append(SeptuagintVerse(verse: r.int(0), lxx: "\(name == "Psalms" ? "Psalm" : name) \(r.int(2)):\(r.int(3))",
                                         renumbered: name != book || r.int(2) != chapter || r.int(3) != r.int(0),
                                         greek: r.text(5), english: r.text(6), loose: r.double(4) < Self.looseMatch))
        }
        return found
    }

    /// A whole chapter of another translation, read beside NASB95 verse by verse.
    struct BesideText: Equatable {
        var id: String
        var name: String
        var short: String
        var verses: [Int: String]
        /// The Septuagint's own reference where its numbering differs from NASB95's.
        var labels: [Int: String] = [:]
    }

    /// A translation's chapter as the page's whole text (the Bible switcher, decision 66): its
    /// verses at NASB95's numbers (as the library keeps every translation), its section headings
    /// (a verse's lines, as loaded) and its footnotes.
    struct BibleChapter: Equatable {
        var source: Source
        var verses: [Int: String]
        var headings: [Int: [String]] = [:]
        var notes: [Int: [String]] = [:]
        /// Where the Bible numbers its verses otherwise, a line at the first of each run naming its own
        /// numbers ("Vulgate: Psalm 22:1–6"), set as a psalm's title is, whatever the headings setting.
        var own: [Int: String] = [:]
    }

    /// The translations the reader can show as its text, in the library's order (NASB95, the study
    /// text, isn't one of them: it's in the study). Whatever translations the library holds.
    /// The Septuagint's three forms (Brenton's English, his Greek, the updated English) too, read at
    /// NASB95's verses through its verse map, as under each verse.
    func readingChoices() -> [Source] {
        sources(kind: "translation").filter { $0.id != StudyBible.id } + (hasTable("lxx_map") ? sources(kind: "septuagint") : [])
    }

    func bibleChapter(book: String, chapter: Int, source id: String) -> BibleChapter? {
        // The Septuagint: its verses mapped to NASB95's, its own numbers named above each run
        // ("LXX: Psalm 22:1–6"), no headings or notes of its own.
        if Self.septuagintColumns[id] != nil {
            guard let source = sources(kind: "septuagint").first(where: { $0.id == id }),
                  let mapped = chapterText(book: book, chapter: chapter, source: id) else { return nil }
            return BibleChapter(source: source, verses: mapped.verses, own: Self.ownNumbers(mapped.labels, short: source.short))
        }
        guard let db, let source = sources(kind: "translation").first(where: { $0.id == id }) else { return nil }
        var found = BibleChapter(source: source, verses: [:])
        db.query("SELECT verse,text,heading,notes FROM bible WHERE source=? AND book=? AND chapter=? ORDER BY verse", [id, book, chapter]) { r in
            let verse = r.int(0)
            found.verses[verse] = r.text(1)
            let heading = r.text(2).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !heading.isEmpty { found.headings[verse] = heading }
            if let data = r.text(3).data(using: .utf8), let notes = try? JSONDecoder().decode([String].self, from: data), !notes.isEmpty {
                found.notes[verse] = notes
            }
        }
        // A Bible numbered otherwise (the Vulgate's and the Douay's Psalms, Onkelos's Hebrew numbers) is
        // read at NASB95's verses; a line before each run says the text's own ("Vulgate: Psalm 22:1–6").
        found.own = Self.ownNumbers(numbers(source: id, book: book, chapter: chapter), short: source.short)
        return found.verses.isEmpty ? nil : found
    }

    /// Lines naming a text's own numbers, at the first verse of each run in one of its chapters:
    /// {1: "Vulgate: Psalm 22:1–6"} from {1: "Psalm 22:1", …, 6: "Psalm 22:6"}. A verse made of
    /// several of its own ("Revelation 12:18, Revelation 13:1") has a line of its own.
    static func ownNumbers(_ numbers: [Int: String], short: String) -> [Int: String] {
        var lines: [Int: String] = [:]
        var run: (start: Int, place: String, first: String, last: String, verse: Int)?
        func close() {
            guard let r = run else { return }
            lines[r.start] = "\(short): \(r.place):\(r.first)" + (r.last != r.first ? "–\(r.last)" : "")
        }
        for verse in numbers.keys.sorted() {
            let label = numbers[verse] ?? ""
            guard !label.contains(","), let colon = label.lastIndex(of: ":") else {
                close()
                run = nil
                lines[verse] = "\(short): \(label)"
                continue
            }
            let place = String(label[..<colon]), number = String(label[label.index(after: colon)...])
            if let r = run, r.place == place, r.verse + 1 == verse {
                run?.last = number
                run?.verse = verse
            } else {
                close()
                run = (verse, place, number, number, verse)
            }
        }
        close()
        return lines
    }

    /// What can be read beside NASB95: the translations, then the Septuagint (Old Testament only).
    func besideChoices() -> [Source] {
        sources(kind: "translation").filter { $0.id != StudyBible.id } + (hasTable("lxx_map") ? sources(kind: "septuagint") : [])
    }

    /// One translation's chapter by verse (server/library.py `chapter_text`). For the Septuagint,
    /// Brenton's English sits at the NASB95 verse its map matches, with the Septuagint's reference
    /// when that's numbered differently.
    func chapterText(book: String, chapter: Int, source id: String) -> BesideText? {
        guard let db, !id.isEmpty else { return nil }
        // The Septuagint in Brenton's English (LXX), his Greek (LXXG) or the updated English (LXXU).
        if let column = Self.septuagintColumns[id] {
            guard hasTable("lxx_map"), column != "updated" || hasColumn("lxx", "updated"),
                  let source = sources(kind: "septuagint").first(where: { $0.id == id }) ?? (id == "LXX" ? Source(id: id, name: "Brenton’s Septuagint", short: "LXX", licence: "") : nil)
            else { return nil }
            var verses: [Int: String] = [:], labels: [Int: String] = [:]
            db.query("""
                SELECT m.verse,m.lxx_book,m.lxx_chapter,m.lxx_verse,l.\(column) FROM lxx_map m
                LEFT JOIN lxx l ON l.book=m.lxx_book AND l.chapter=m.lxx_chapter AND l.verse=m.lxx_verse
                WHERE m.book=? AND m.chapter=? ORDER BY m.verse
                """, [book, chapter]) { r in
                let verse = r.int(0), english = r.text(4)
                guard !english.isEmpty else { return }
                let text = verses[verse]
                if text == nil || !(text ?? "").contains(english) {
                    verses[verse] = (text.map { $0 + " " } ?? "") + english
                    let name = Self.septuagintNames[r.text(1)] ?? r.text(1)
                    if name != book || r.int(2) != chapter || r.int(3) != verse {
                        if labels[verse] == nil { labels[verse] = "\(name == "Psalms" ? "Psalm" : name) \(r.int(2)):\(r.int(3))" }
                    }
                }
            }
            return verses.isEmpty ? nil : BesideText(id: id, name: source.name, short: id == "LXX" ? "LXX" : source.short,
                                                     verses: verses, labels: labels)
        }
        guard let source = sources(kind: "translation").first(where: { $0.id == id }) else { return nil }
        var verses: [Int: String] = [:]
        db.query("SELECT verse,text FROM bible WHERE source=? AND book=? AND chapter=? ORDER BY verse", [id, book, chapter]) {
            verses[$0.int(0)] = $0.text(1)
        }
        // A text numbered otherwise (the Douay's and the Vulgate's Psalms) shows its own number, as the Septuagint does.
        return verses.isEmpty ? nil : BesideText(id: id, name: source.name, short: source.short, verses: verses,
                                                 labels: numbers(source: id, book: book, chapter: chapter))
    }

    /// The Septuagint's three forms by source id (server/septuagint.py COLUMNS).
    static let septuagintColumns = ["LXX": "english", "LXXG": "greek", "LXXU": "updated"]

    private func hasColumn(_ table: String, _ column: String) -> Bool {
        memo.hasColumn(table, column) {
            var found = false
            db?.query("SELECT 1 FROM pragma_table_info(?) WHERE name=?", [table, column]) { _ in found = true }
            return found
        }
    }

    // MARK: The BSB's English, word by word (server/bsb.py)

    /// One word of the BSB's translation tables, in its English order.
    struct AlignedWord: Hashable, Identifiable {
        var position: Int
        var language: String
        var original: String
        var translit: String
        var parsing: String
        var strong: String
        /// The English rendering it ("" when it's rendered with the next word, or not at all).
        var english: String
        var withNext: Bool
        var unrendered: Bool
        var punct: String
        /// Its place in the original's order (the clause outline pairs words in that order, Syntax.swift).
        var order = 0
        var id: Int { position }
        var hebrew: Bool { language != "Greek" }
    }

    var hasBSBWords: Bool { hasTable("bsb_words") }

    /// The verses word by word in the BSB's English order: each English phrase with the original
    /// word it renders ("vvv": rendered with the next word; "-": not rendered).
    func bsbInterlinear(book: String, chapter: Int, start: Int, end: Int) -> [(verse: Int, words: [AlignedWord])] {
        guard let db, hasTable("bsb_words") else { return [] }
        var verses: [(verse: Int, words: [AlignedWord])] = []
        db.query("""
            SELECT verse,position,language,original,translit,parsing,strong,english,punct,original_order
            FROM bsb_words WHERE book=? AND chapter=? AND verse BETWEEN ? AND ? ORDER BY verse,position
            """, [book, chapter, start, end]) { r in
            let english = r.text(7)
            let word = AlignedWord(position: r.int(1), language: r.text(2), original: r.text(3), translit: r.text(4), parsing: r.text(5),
                                   strong: r.text(6), english: Self.unrendered.contains(english) ? "" : english,
                                   withNext: english == "vvv", unrendered: english == "-", punct: r.text(8), order: r.int(9))
            if verses.last?.verse == r.int(0) { verses[verses.count - 1].words.append(word) } else { verses.append((r.int(0), [word])) }
        }
        return verses
    }

    static let unrendered: Set<String> = ["-", "vvv", ""]

    struct BSBRenderings: Equatable {
        var total: Int
        var renderings: [(english: String, count: Int)]
        static func == (a: Self, b: Self) -> Bool { a.total == b.total && a.renderings.map(\.english) == b.renderings.map(\.english) && a.renderings.map(\.count) == b.renderings.map(\.count) }
    }

    /// How the BSB renders a Strong's number across the Bible, most often first. "For" opening a
    /// sentence counts with "for", shown in its usual (lower-case where it has one) spelling.
    func bsbRenderings(_ strong: String, limit: Int = 15) -> BSBRenderings? {
        guard let db, hasTable("bsb_words"), let match = strong.firstMatch(of: #/^([HG])(\d{1,4})/#), let number = Int(match.2) else { return nil }
        let bare = "\(match.1)" + String(format: "%04d", number)
        var order: [String] = [], counts: [String: Int] = [:], spellings: [String: [(String, Int)]] = [:]
        db.query("SELECT english FROM bsb_words WHERE strong=?", [bare]) { r in
            let english = r.text(0)
            guard !Self.unrendered.contains(english) else { return }
            let plain = english.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let key = plain.lowercased()
            if counts[key] == nil { order.append(key) }
            counts[key, default: 0] += 1
            var seen = spellings[key] ?? []
            if let i = seen.firstIndex(where: { $0.0 == plain }) { seen[i].1 += 1 } else { seen.append((plain, 1)) }
            spellings[key] = seen
        }
        guard !counts.isEmpty else { return nil }
        // Python's Counter.most_common: by count, ties in the order first seen.
        func mostCommon(_ items: [(String, Int)]) -> [(String, Int)] {
            items.enumerated().sorted { ($0.element.1, -$0.offset) > ($1.element.1, -$1.offset) }.map(\.element)
        }
        let ranked = mostCommon(order.map { ($0, counts[$0]!) }).prefix(limit)
        let rows = ranked.map { key, n -> (english: String, count: Int) in
            let top = mostCommon(spellings[key] ?? []).prefix(3)
            let shown = top.enumerated().min { a, b in
                let ka = (a.element.0 == a.element.0.lowercased() ? 0 : 1, -a.element.1, a.offset)
                let kb = (b.element.0 == b.element.0.lowercased() ? 0 : 1, -b.element.1, b.offset)
                return ka < kb
            }?.element.0 ?? key
            return (shown, n)
        }
        return BSBRenderings(total: counts.values.reduce(0, +), renderings: Array(rows))
    }

    /// Whether BSB has any rendering row for `strong` (O(1) index probe).
    func hasBSBRenderings(_ strong: String) -> Bool {
        guard let db, hasTable("bsb_words"), let bare = Self.bareStrong(strong) else { return false }
        var found = false
        db.query("SELECT 1 FROM bsb_words WHERE strong=? LIMIT 1", [bare]) { _ in found = true }
        return found
    }

    /// Every way the BSB renders a Strong's number, gathered into renderings with their verses
    /// (Renderings.swift), for the word study's chart.
    func bsbRenderingBreakdown(_ strong: String, order: [String: Int]) -> Renderings.Breakdown? {
        guard let db, hasTable("bsb_words"), let bare = Self.bareStrong(strong) else { return nil }
        var rows: [(english: String, place: ReferenceData.Place)] = []
        db.query("SELECT book,chapter,verse,english FROM bsb_words WHERE strong=? ORDER BY book,chapter,verse,original_order", [bare]) { r in
            rows.append((r.text(3), ReferenceData.Place(book: r.text(0), chapter: r.int(1), verse: r.int(2))))
        }
        return Renderings.breakdown(rows, order: order)
    }

    /// The BSB's English for a word in one verse: its `nth` time there in the original's order
    /// (0 the first), else the first. Nil when the BSB doesn't have the word in that verse.
    func bsbEnglish(_ strong: String, book: String, chapter: Int, verse: Int, nth: Int = 0) -> String? {
        guard let db, hasTable("bsb_words"), let bare = Self.bareStrong(strong) else { return nil }
        var found: [String] = []
        db.query("SELECT english FROM bsb_words WHERE book=? AND chapter=? AND verse=? AND strong=? ORDER BY original_order",
                 [book, chapter, verse, bare]) { found.append($0.text(0)) }
        return found.indices.contains(nth) ? found[nth] : found.first
    }

    // MARK: Church fathers

    struct Father: Hashable, Identifiable {
        var id: Int
        var father: String
        var year: Int?
        var category: String
        var title: String
        var url: String
        var note: String
        var on: String
        var text: String
    }
    struct Fathers {
        var total: Int
        var writers: [(name: String, count: Int, year: Int?)]
        var entries: [Father]
    }

    /// The church fathers on the verses, oldest first, a page at a time (all, or one writer's).
    /// Comments on a long passage (more than a chapter) come after those on these verses.
    func fathers(book: String, chapter: Int, start: Int, end: Int, father: String? = nil, offset: Int = 0, limit: Int = 10) -> Fathers? {
        guard let db, start >= 1, end >= start, hasTable("father_comments") else { return nil }
        var `where` = "c.book=? AND c.start<=? AND c.finish>=?"
        var args: [Any?] = [book, Self.position(chapter, end), Self.position(chapter, start)]
        var writers: [(String, Int, Int?)] = []
        db.query("SELECT c.father,COUNT(*) AS n,MIN(c.year) AS year FROM father_comments c WHERE \(`where`) GROUP BY c.father ORDER BY year,c.father", args) { r in
            writers.append((r.text(0), r.int(1), r.optionalInt(2)))
        }
        if let father, !father.isEmpty {
            `where` += " AND c.father=?"
            args.append(father)
        }
        var total = 0
        db.query("SELECT COUNT(*) FROM father_comments c WHERE \(`where`)", args) { total = $0.int(0) }
        var entries: [Father] = []
        db.query("""
            SELECT c.id,c.father,c.year,f.category,c.title,c.url,c.note,c.start,c.finish,c.text FROM father_comments c
            LEFT JOIN fathers f ON f.name=c.father WHERE \(`where`)
            ORDER BY (c.finish-c.start) > 1000, c.year, c.father, c.start LIMIT ? OFFSET ?
            """, args + [min(50, limit), max(0, offset)]) { r in
            let year = r.optionalInt(2)
            entries.append(Father(id: r.int(0), father: r.text(1), year: year.flatMap { $0 < 9999 ? $0 : nil }, category: r.text(3),
                                  title: r.text(4), url: r.text(5), note: r.text(6), on: Self.label(book, r.int(7), r.int(8)), text: r.text(9)))
        }
        return Fathers(total: total, writers: writers.map { (name: $0.0, count: $0.1, year: $0.2.flatMap { $0 < 9999 ? $0 : nil }) },
                       entries: entries)
    }

    // MARK: Topics (Nave's, Torrey's)

    struct TopicRow: Hashable, Identifiable {
        var id: Int
        var source: String
        var name: String
        var refs: Int
        var headings: [String] = []
        /// Nave, Torrey, Thompson or OpenBible: the index's short name.
        var index: String {
            ["nave": "Nave", "torrey": "Torrey", "openbible": "OpenBible", "macarthur-doctrines": "MacArthur", "manser": "Manser"][source]
                ?? source.capitalized
        }
    }
    struct TopicSection: Identifiable {
        var heading: String
        var level: Int
        var refs: [Ref]
        var id: String { "\(heading)|\(refs.first?.id ?? "")" }
    }
    struct Topic {
        var row: TopicRow
        var source: Source?
        var sections: [TopicSection]
        var also: [TopicRow]
        /// The verses its passages name (up to 60 verses each), for your notes on them.
        var places: [ReferenceData.Place]
        /// Its short definition, where the index gives one (Manser's `topics.about`).
        var about: String? = nil
    }

    /// Topics that list the verses: those named by the verses' own words first, then the most
    /// specific (listing fewest passages). Not OpenBible's: people search a few verses for almost
    /// anything, so its topics are found by name (server/library.py load_openbible).
    func topics(book: String, chapter: Int, start: Int, end: Int, words: Set<String> = []) -> [TopicRow] {
        guard let db, start >= 1, end >= start else { return [] }
        var rows: [TopicRow] = []
        db.query("""
            SELECT t.id,t.source,t.name,t.refs,GROUP_CONCAT(DISTINCT r.heading) AS headings
            FROM topic_refs r JOIN topics t ON t.id=r.topic WHERE r.book=? AND r.start<=? AND r.finish>=?
            AND r.finish-r.start < 3000 AND t.source<>'openbible' GROUP BY t.id ORDER BY t.refs
            """, [book, Self.position(chapter, end), Self.position(chapter, start)]) { r in
            rows.append(TopicRow(id: r.int(0), source: r.text(1), name: r.text(2), refs: r.int(3),
                                 headings: Array(r.text(4).split(separator: ",").map(String.init).filter { !$0.isEmpty }.prefix(3))))
        }
        if !words.isEmpty { rows = Self.stable(rows) { Self.namedHere($0.name, words) ? 0 : 1 } }
        return Array(rows.prefix(60))
    }

    /// Topics by name: exact, then starting with, then containing.
    func findTopics(_ text: String, limit: Int = 20) -> [TopicRow] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let db, !text.isEmpty else { return [] }
        var rows: [TopicRow] = []
        db.query("""
            SELECT id,source,name,refs FROM topics WHERE name LIKE ?
            ORDER BY name=? COLLATE NOCASE DESC, name LIKE ? DESC, refs DESC LIMIT ?
            """, ["%\(text)%", text, "\(text)%", limit]) { rows.append(TopicRow(id: $0.int(0), source: $0.text(1), name: $0.text(2), refs: $0.int(3))) }
        return rows
    }

    /// `findTopics` for a search field, off the main actor: its "containing" match reads every
    /// topic's name (wol-1015-topic-search-in-body).
    func topicsNamed(_ text: String, limit: Int = 20) async -> [TopicRow] {
        await LatestSearch.onWorker { self.findTopics(text, limit: limit) }
    }

    /// One topic: its headings with every passage under them, and the same name in the other index.
    func topic(_ id: Int) -> Topic? {
        guard let db else { return nil }
        var row: TopicRow?
        db.query("SELECT id,source,name,refs FROM topics WHERE id=?", [id]) { row = TopicRow(id: $0.int(0), source: $0.text(1), name: $0.text(2), refs: $0.int(3)) }
        guard let row else { return nil }
        var sections: [TopicSection] = [], places: [ReferenceData.Place] = []
        db.query("SELECT heading,level,book,start,finish FROM topic_refs WHERE topic=? ORDER BY ord", [id]) { r in
            let ref = Ref(book: r.text(2), start: r.int(3), finish: r.int(4))
            if sections.last?.heading != r.text(0) { sections.append(TopicSection(heading: r.text(0), level: r.int(1), refs: [])) }
            sections[sections.count - 1].refs.append(ref)
            let (c1, v1) = Self.unposition(ref.start), (c2, v2) = Self.unposition(ref.finish)
            if c1 == c2 && v2 - v1 < 60 && v2 >= max(v1, 1) {
                for v in max(v1, 1)...v2 { places.append(ReferenceData.Place(book: ref.book, chapter: c1, verse: v)) }
            }
        }
        var also: [TopicRow] = []
        db.query("SELECT id,source,name,refs FROM topics WHERE name=? COLLATE NOCASE AND id<>?", [row.name, id]) {
            also.append(TopicRow(id: $0.int(0), source: $0.text(1), name: $0.text(2), refs: $0.int(3)))
        }
        // A library built before the column (an iPad's older copy) still opens its topics.
        var about: String?
        if hasColumn("topics", "about") {
            db.query("SELECT about FROM topics WHERE id=?", [id]) { about = $0.text(0) }
        }
        about = about?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Topic(row: row, source: sources(kind: "topics").first { $0.id == row.source }, sections: sections, also: also, places: places,
                     about: about?.isEmpty == false ? about : nil)
    }

    // MARK: Bible dictionaries (Tyndale, ISBE, Smith's)

    struct ArticleRow: Hashable, Identifiable {
        var id: Int
        var source: String
        var title: String
        var refs: Int
        var snippet = ""
    }
    struct Article {
        var row: ArticleRow
        var text: String
        var source: Source?
        var refs: [Ref]
        var also: [ArticleRow]
    }

    /// Dictionaries' short names fixed here, where they differ or once did from the library's own
    /// (Tyndale's profiles and themes are "Tyndale profile" and "Tyndale theme", not both "Tyndale",
    /// and say whose beside the Life Application profiles).
    static let dictionaryNames = [
        "tyndale-dictionary": "Tyndale", "tyndale-profiles": "Tyndale profile", "tyndale-themes": "Tyndale theme", "isbe": "ISBE", "smith": "Smith",
        "macarthur-articles": "MacArthur", "macarthur-charts": "MacArthur chart",
        "rhb-articles": "Reformation Heritage", "rhb-helps": "Reformation Heritage",
        "easton": "Easton", "vine": "Vine", "ats": "ATS", "hitchcock": "Hitchcock",
        // Added 2026-10-07 (docs/native-plan.md decision 74).
        "morrish": "Morrish", "ubs-fauna": "UBS Fauna", "ubs-flora": "UBS Flora", "ubs-realia": "UBS Realia",
        "utley-topics": "Utley", "translation-words": "Translation Words", "translation-academy": "Translation Academy"]

    /// A dictionary's short name: its fixed one above, else its short name (or name) in the library's
    /// `sources`, so a dictionary added later is named with no Swift change (the badges and chips showed
    /// "nkjv-words" and "quest-articles"); the id only when the library doesn't list it.
    func dictionaryName(_ source: String) -> String {
        if let fixed = Self.dictionaryNames[source] { return fixed }
        guard let listed = sources(kind: "dictionary").first(where: { $0.id == source }) else { return source }
        return [listed.short, listed.name].first { !$0.isEmpty } ?? source
    }

    /// Not the instance method above: only the fixed label from `dictionaryNames`, else the raw id,
    /// never the library's own name for a dictionary. For DebugScene's summary alone; screens and models
    /// call `openLibrary.dictionaryName` (test_native_source holds every other caller to it).
    static func dictionaryName(_ source: String) -> String { dictionaryNames[source] ?? source }

    private static let dictionaryRank = ["tyndale-themes": 0, "tyndale-profiles": 0, "macarthur-charts": 0, "macarthur-articles": 1,
                                         "tyndale-dictionary": 1, "isbe": 2, "easton": 2,
                                         "vine": 2, "smith": 3, "ats": 3, "hitchcock": 4]

    /// The Greek lexicons' entries for a word (the Middle Liddell, Dodson), by Strong's number.
    func lexicons(strong: String) -> [(source: Source, headword: String, text: String)] {
        guard let db, hasTable("lexicon"), let bare = Self.bareStrong(strong) else { return [] }
        let named = Dictionary(sources(kind: "lexicon").map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [(source: Source, headword: String, text: String)] = []
        db.query("SELECT source,headword,text FROM lexicon WHERE strong=? ORDER BY source DESC", [bare]) { r in
            if let source = named[r.text(0)] { found.append((source, r.text(1), r.text(2))) }
        }
        return found
    }

    private static func formatSnippet(_ head: String, totalLength: Int, size: Int = 160) -> String {
        let first = head.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(first.prefix(size)) + (totalLength > size ? "…" : "")
    }

    /// Articles explaining a Greek word (Vine's, by Strong's number), for its word study.
    func articles(strong: String) -> [ArticleRow] {
        guard let db, hasTable("article_strongs"), let bare = Self.bareStrong(strong) else { return [] }
        var rows: [ArticleRow] = []
        db.query("""
            SELECT a.id,a.source,a.title,a.refs,substr(a.text,1,400),length(a.text) FROM article_strongs s JOIN articles a ON a.id=s.article
            WHERE s.strong=? ORDER BY a.title
            """, [bare]) {
            rows.append(ArticleRow(id: $0.int(0), source: $0.text(1), title: $0.text(2), refs: $0.int(3),
                                   snippet: Self.formatSnippet($0.text(4), totalLength: $0.int(5))))
        }
        return rows
    }

    /// Dictionary articles that cite the verses: those named by the verses' own words first, then by
    /// dictionary (Tyndale's, ISBE, Smith's), the most specific (citing fewest passages) first in each.
    func articles(book: String, chapter: Int, start: Int, end: Int, words: Set<String> = [], includeSnippets: Bool = true) -> [ArticleRow] {
        guard let db, start >= 1, end >= start else { return [] }
        var rows: [ArticleRow] = []
        if includeSnippets {
            db.query("""
                SELECT a.id,a.source,a.title,a.refs,substr(a.text,1,400),length(a.text) FROM articles a WHERE a.id IN (SELECT article FROM article_refs
                WHERE book=? AND start<=? AND finish>=?) ORDER BY a.refs,a.title
                """, [book, Self.position(chapter, end), Self.position(chapter, start)]) {
                rows.append(ArticleRow(id: $0.int(0), source: $0.text(1), title: $0.text(2), refs: $0.int(3),
                                       snippet: Self.formatSnippet($0.text(4), totalLength: $0.int(5))))
            }
        } else {
            db.query("""
                SELECT a.id,a.source,a.title,a.refs FROM articles a WHERE a.id IN (SELECT article FROM article_refs
                WHERE book=? AND start<=? AND finish>=?) ORDER BY a.refs,a.title
                """, [book, Self.position(chapter, end), Self.position(chapter, start)]) {
                rows.append(ArticleRow(id: $0.int(0), source: $0.text(1), title: $0.text(2), refs: $0.int(3)))
            }
        }
        return Array(Self.stable(rows) { (Self.namedHere($0.title, words) ? 0 : 1, Self.dictionaryRank[$0.source] ?? 4) }.prefix(60))
    }

    /// An article's words around its reference to this chapter and verse ("Rom. 8:28", "8:28"), from
    /// the start of that sentence (lane Everything blurbs); its opening when it names the verse no
    /// other way (a range, a whole chapter).
    func around(article id: Int, chapter: Int, verse: Int, size: Int = 420) -> String {
        var text = ""
        db?.query("SELECT text FROM articles WHERE id=?", [id]) { text = $0.text(0) }
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let at = flat.range(of: "(?<![\\d:])\(chapter):\(verse)(?!\\d)", options: .regularExpression)?.lowerBound else {
            return String(flat.prefix(size))
        }
        // The sentence it's in begins after the last full stop before it with a capital after the space
        // (a backwards regular-expression search found the first: Vine's Purpose began a word early).
        let before = flat[..<at]
        let stop = try? Regex("[.!?;] (?=[A-Z“\"‘'(])")
        let start = stop.flatMap { before.ranges(of: $0).last?.upperBound } ?? flat.startIndex
        return String(Self.withoutLabels(String(flat[start...])).prefix(size))
    }

    /// Vine's entry labels ("A-2 Noun Strongs 4286: ", "1 Strongs 2064: ") taken out of its text.
    static func withoutLabels(_ text: String) -> String {
        text.replacingOccurrences(of: "(?<![\\w:])(?:[A-Z]-)?\\d+ (?:[A-Z][a-z]+(?: (?:and )?[A-Z][a-z]+)* )?Strongs \\d+: ?",
                                  with: "", options: .regularExpression)
    }

    /// Each writer's first comment on the verses, in the Fathers tab's order (lane Everything blurbs).
    func firstComments(book: String, chapter: Int, start: Int, end: Int) -> [String: String] {
        guard let db, start >= 1, end >= start, hasTable("father_comments") else { return [:] }
        var found: [String: String] = [:]
        db.query("""
            SELECT c.father,c.text FROM father_comments c WHERE c.book=? AND c.start<=? AND c.finish>=?
            ORDER BY (c.finish-c.start) > 1000, c.year, c.father, c.start, c.id LIMIT 400
            """, [book, Self.position(chapter, end), Self.position(chapter, start)]) { r in
            if found[r.text(0)] == nil { found[r.text(0)] = r.text(1) }
        }
        return found
    }

    func snippet(_ id: Int, size: Int = 160) -> String {
        var text = ""
        db?.query("SELECT text FROM articles WHERE id=?", [id]) { text = $0.text(0) }
        let first = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(first.prefix(size)) + (text.count > size ? "…" : "")
    }

    /// Dictionary articles by title (or with exactly this title, Tyndale's first).
    func findArticles(_ text: String, limit: Int = 20, exact: Bool = false) -> [ArticleRow] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let db, !text.isEmpty else { return [] }
        var rows: [ArticleRow] = []
        let add: (SQLiteReader.Row) -> Void = { rows.append(ArticleRow(id: $0.int(0), source: $0.text(1), title: $0.text(2), refs: $0.int(3))) }
        if exact {
            db.query("""
                SELECT id,source,title,refs FROM articles WHERE title=? COLLATE NOCASE ORDER BY
                CASE source WHEN 'tyndale-dictionary' THEN 0 WHEN 'tyndale-profiles' THEN 1 WHEN 'tyndale-themes' THEN 2
                WHEN 'isbe' THEN 3 ELSE 4 END, LENGTH(text) DESC
                """, [text], row: add)
        } else {
            db.query("""
                SELECT id,source,title,refs FROM articles WHERE title LIKE ?
                ORDER BY title=? COLLATE NOCASE DESC, title LIKE ? DESC, LENGTH(text) DESC LIMIT ?
                """, ["%\(text)%", text, "\(text)%", limit], row: add)
        }
        return rows
    }

    /// `findArticles` for a search field, off the main actor: its "containing" match reads every
    /// title, and its order each matching article's length (wol-1015-topic-search-in-body).
    func articlesTitled(_ text: String, limit: Int = 20) async -> [ArticleRow] {
        await LatestSearch.onWorker { self.findArticles(text, limit: limit) }
    }

    /// One article: its text, the passages it cites (up to 300), and the same title elsewhere.
    func article(_ id: Int) -> Article? {
        guard let db else { return nil }
        var found: Article?
        db.query("SELECT id,source,title,refs,text FROM articles WHERE id=?", [id]) { r in
            found = Article(row: ArticleRow(id: r.int(0), source: r.text(1), title: r.text(2), refs: r.int(3)), text: r.text(4), refs: [], also: [])
        }
        guard var article = found else { return nil }
        db.query("SELECT book,start,finish FROM article_refs WHERE article=? ORDER BY rowid LIMIT 300", [id]) {
            article.refs.append(Ref(book: $0.text(0), start: $0.int(1), finish: $0.int(2)))
        }
        db.query("SELECT COUNT(*) FROM article_refs WHERE article=?", [id]) { article.row.refs = $0.int(0) }
        db.query("SELECT id,kind,name,short,licence FROM sources WHERE id=?", [article.row.source]) {
            article.source = Source(id: $0.text(0), kind: $0.text(1), name: $0.text(2), short: $0.text(3), licence: $0.text(4))
        }
        db.query("SELECT id,source,title FROM articles WHERE title=? COLLATE NOCASE AND id<>?", [article.row.title, id]) {
            article.also.append(ArticleRow(id: $0.int(0), source: $0.text(1), title: $0.text(2), refs: 0))
        }
        return article
    }

    // MARK: Confessions and catechisms

    static let creedOrder = ["westminster_confession_of_faith", "westminster_shorter_catechism", "westminster_larger_catechism",
                             "heidelberg_catechism", "london_baptist_1689", "belgic_confession_of_faith", "canons_of_dort",
                             "nicene_creed", "apostles_creed", "athanasian_creed", "chalcedonian_definition"]
    static func creedRank(_ id: String) -> Int { creedOrder.firstIndex(of: id) ?? creedOrder.count }

    struct ConfessionItem: Hashable, Identifiable {
        var creed: String
        var document: String
        var year: String
        var ord: Int
        var label: String
        var title: String
        var question: String
        var text: String
        var id: String { "\(creed)#\(ord)" }
    }
    struct CreedRow: Hashable, Identifiable {
        var id: String
        var title: String
        var year: String
        var items: Int
    }
    struct CreedItem: Identifiable {
        var ord: Int
        var label: String
        var title: String
        var question: String
        var text: String
        var proofs: [Ref]
        var id: Int { ord }
    }
    struct Creed {
        var row: CreedRow
        var format: String
        var authors: String
        var items: [CreedItem]
    }

    /// Confession sections and catechism answers that cite the verses as proof, the Westminster
    /// standards first (each answer's first 400 characters).
    func confessions(book: String, chapter: Int, start: Int, end: Int) -> [ConfessionItem] {
        guard let db, start >= 1, end >= start else { return [] }
        var items: [ConfessionItem] = []
        db.query("""
            SELECT DISTINCT c.id,c.title,c.year,i.ord,i.label,i.title,i.question,i.text
            FROM creed_proofs p JOIN creed_items i ON i.creed=p.creed AND i.ord=p.item JOIN creeds c ON c.id=p.creed
            WHERE p.book=? AND p.start<=? AND p.finish>=?
            """, [book, Self.position(chapter, end), Self.position(chapter, start)]) { r in
            let text = r.text(7)
            items.append(ConfessionItem(creed: r.text(0), document: r.text(1), year: r.text(2), ord: r.int(3), label: r.text(4),
                                        title: r.text(5), question: r.text(6), text: String(text.prefix(400)) + (text.count > 400 ? "…" : "")))
        }
        return Self.stable(items) { (Self.creedRank($0.creed), $0.year, $0.ord) }
    }

    func creeds() -> [CreedRow] {
        guard let db else { return [] }
        var rows: [CreedRow] = []
        db.query("SELECT id,title,year,items FROM creeds") { rows.append(CreedRow(id: $0.text(0), title: $0.text(1), year: $0.text(2), items: $0.int(3))) }
        return Self.stable(rows) { (Self.creedRank($0.id), $0.year) }
    }

    /// A whole confession or catechism, each item with its proof texts.
    func creed(_ id: String) -> Creed? {
        guard let db else { return nil }
        var found: Creed?
        db.query("SELECT id,title,year,items,format,authors FROM creeds WHERE id=?", [id]) { r in
            found = Creed(row: CreedRow(id: r.text(0), title: r.text(1), year: r.text(2), items: r.int(3)), format: r.text(4), authors: r.text(5), items: [])
        }
        guard var creed = found else { return nil }
        var proofs: [Int: [Ref]] = [:]
        db.query("SELECT item,book,start,finish FROM creed_proofs WHERE creed=? ORDER BY rowid", [id]) {
            proofs[$0.int(0), default: []].append(Ref(book: $0.text(1), start: $0.int(2), finish: $0.int(3)))
        }
        db.query("SELECT ord,label,title,question,text FROM creed_items WHERE creed=? ORDER BY ord", [id]) { r in
            creed.items.append(CreedItem(ord: r.int(0), label: r.text(1), title: r.text(2), question: r.text(3), text: r.text(4), proofs: proofs[r.int(0)] ?? []))
        }
        return creed
    }

    /// Single creed/confession item by `(creed, ord)` for bounded research citations.
    func creedItem(creed id: String, ord: Int) -> (document: String, year: String, label: String, question: String, text: String)? {
        guard let db else { return nil }
        var found: (String, String, String, String, String)?
        db.query("""
            SELECT c.title, c.year, i.label, i.question, i.text
            FROM creed_items i JOIN creeds c ON c.id = i.creed
            WHERE i.creed=? AND i.ord=? LIMIT 1
            """, [id, ord]) { r in
            found = (r.text(0), r.text(1), r.text(2), r.text(3), r.text(4))
        }
        return found
    }

    // MARK: Where the New Testament uses the Old (lane used-in-the-nt)

    /// One use: the passage on the other side, where the pair came from ("beale-carson", "ubs"), and
    /// the Beale and Carson book's section discussing it (books.sqlite3 `sections.ord`), when there is one.
    struct NTUse: Hashable, Identifiable {
        var ref: Ref
        var source: String
        var section: Int?
        var id: String { ref.id }
    }

    /// A verse's uses: on an Old Testament verse where the New Testament uses it, on a New Testament
    /// one the Old Testament texts it uses.
    struct NTUses: Hashable {
        var old: Bool
        var uses: [NTUse]
        /// The line's label (docs/glossary.md: never "NT"/"OT", never "Uses:").
        var heading: String { old ? "Used in the New Testament" : "From the Old Testament" }
    }

    /// The Beale and Carson book its sections are in (server/nt_use_of_ot.py BOOK_ID).
    static let ntUsesBook = "beale-carson-nt-use-of-ot"

    /// The `nt_uses` table's pairs touching these verses (server/library.py `nt_uses`, the same
    /// query and order): from the other side's passages in canonical order, the wider of two that
    /// start together first; a passage inside one already listed (the same, or 1 Peter 2:22 within
    /// 2:22–25) gives it its Beale and Carson section if it has none, and a passage two sections
    /// discuss keeps the first. Nil without the table (a library built before it) or with nothing there.
    func ntUses(book: String, chapter: Int, start: Int, end: Int) -> NTUses? {
        guard let db, start >= 1, end >= start, hasTable("nt_uses") else { return nil }
        let order = LinksOut.books
        let old = (order.firstIndex(of: book) ?? 99) < 39
        let (near, far) = old ? ("ot", "nt") : ("nt", "ot")
        let first = Self.position(chapter, start), last = Self.position(chapter, end)
        var rows: [NTUse] = []
        db.query("SELECT \(far)_book, \(far)_start, \(far)_finish, source, section FROM nt_uses " +
                 "WHERE \(near)_book=? AND \(near)_start<=? AND \(near)_finish>=?", [book, last, first]) {
            let section = $0.int(4)
            rows.append(NTUse(ref: Ref(book: $0.text(0), start: $0.int(1), finish: $0.int(2)), source: $0.text(3),
                              section: section >= 0 ? section : nil))
        }
        func key(_ u: NTUse) -> (Int, Int, Int, Int) {
            (order.firstIndex(of: u.ref.book) ?? 99, u.ref.start, -u.ref.finish, u.section ?? Int.max)
        }
        rows.sort { key($0) < key($1) }
        var uses: [NTUse] = []
        for use in rows {
            if let i = uses.firstIndex(where: { $0.ref.book == use.ref.book && $0.ref.start <= use.ref.start && use.ref.finish <= $0.ref.finish }) {
                if uses[i].section == nil, use.section != nil { uses[i].section = use.section; uses[i].source = use.source }
                continue
            }
            uses.append(use)
        }
        return uses.isEmpty ? nil : NTUses(old: old, uses: uses)
    }

    // MARK: Parallel passages

    struct ParallelSet: Identifiable {
        var here: String
        var refs: [Ref]
        var id: String { refs.map(\.id).joined(separator: ",") }
    }
    /// Brenton's Septuagint for an Old Testament passage quoted in the New.
    struct SeptuagintText: Hashable {
        var label: String
        var english: String
    }

    /// Parallel passages: the same events or words elsewhere, and Old Testament words quoted in the New.
    func parallels(book: String, chapter: Int, start: Int, end: Int) -> [ParallelSet] {
        guard let db, start >= 1, end >= start else { return [] }
        let first = Self.position(chapter, start), last = Self.position(chapter, end)
        var groups: [Int] = []
        db.query("SELECT DISTINCT grp FROM parallels WHERE book=? AND start<=? AND finish>=? ORDER BY grp", [book, last, first]) { groups.append($0.int(0)) }
        var sets: [ParallelSet] = [], seen = Set<[Ref]>()
        for group in groups.prefix(20) {
            var members: [Ref] = []
            db.query("SELECT book,start,finish FROM parallels WHERE grp=? ORDER BY rowid", [group]) {
                members.append(Ref(book: $0.text(0), start: $0.int(1), finish: $0.int(2)))
            }
            let here = members.filter { $0.book == book && $0.start <= last && $0.finish >= first }
            let others = members.filter { !here.contains($0) }
            guard !others.isEmpty, seen.insert(others).inserted else { continue }
            sets.append(ParallelSet(here: here.first?.label ?? "", refs: others))
        }
        return sets
    }

    /// Septuagint books by their USFM ids (server/septuagint.py's NAMES, and the 39 of the Old Testament).
    static let septuagintNames: [String: String] = {
        let ids = "GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM EZK DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL"
        let books = ["Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua", "Judges", "Ruth", "1 Samuel", "2 Samuel",
                     "1 Kings", "2 Kings", "1 Chronicles", "2 Chronicles", "Ezra", "Nehemiah", "Esther", "Job", "Psalms", "Proverbs",
                     "Ecclesiastes", "Song of Solomon", "Isaiah", "Jeremiah", "Lamentations", "Ezekiel", "Daniel", "Hosea", "Joel", "Amos",
                     "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk", "Zephaniah", "Haggai", "Zechariah", "Malachi"]
        var names = Dictionary(uniqueKeysWithValues: zip(ids.split(separator: " ").map(String.init), books))
        names.merge(["EZR": "2 Esdras", "ESG": "Esther (Greek)", "DAG": "Daniel (Greek)", "TOB": "Tobit", "JDT": "Judith",
                     "WIS": "Wisdom of Solomon", "SIR": "Sirach", "BAR": "Baruch", "LJE": "Letter of Jeremiah", "SUS": "Susanna",
                     "BEL": "Bel and the Dragon", "1MA": "1 Maccabees", "2MA": "2 Maccabees", "3MA": "3 Maccabees",
                     "4MA": "4 Maccabees", "1ES": "1 Esdras", "MAN": "Prayer of Manasseh"]) { _, new in new }
        return names
    }()

    /// Where the New Testament quotes the Old, the Septuagint is often the wording it follows:
    /// Brenton's English for an Old Testament passage's verses (server/septuagint.py `for_verses`).
    func septuagint(book: String, chapter: Int, start: Int, end: Int) -> SeptuagintText? {
        guard let db, hasTable("lxx_map") else { return nil }
        var labels: [String] = [], english: [String] = []
        db.query("""
            SELECT m.lxx_book,m.lxx_chapter,m.lxx_verse,l.english FROM lxx_map m
            LEFT JOIN lxx l ON l.book=m.lxx_book AND l.chapter=m.lxx_chapter AND l.verse=m.lxx_verse
            WHERE m.book=? AND m.chapter=? AND m.verse BETWEEN ? AND ? ORDER BY m.verse
            """, [book, chapter, start, end]) { r in
            var name = Self.septuagintNames[r.text(0)] ?? r.text(0)
            if name == "Psalms" { name = "Psalm" }
            let label = "\(name) \(r.int(1)):\(r.int(2))"
            if !labels.contains(label) { labels.append(label) }
            let text = r.text(3)
            if !text.isEmpty, !english.contains(text) { english.append(text) }
        }
        return labels.isEmpty ? nil : SeptuagintText(label: labels.joined(separator: ", "), english: english.joined(separator: " "))
    }

    // MARK: Devotionals (Spurgeon's Morning and Evening, Daily Light)

    struct Reading: Hashable, Identifiable {
        var source: String
        var day: String
        var time: String
        var title: String
        var quote: String
        var text: String
        var ref: Ref?
        var id: String { "\(source)|\(day)|\(time)" }
    }
    struct DailyLight: Hashable {
        var time: String
        var refs: [Ref]
    }
    struct Devotional {
        /// The devotionals there are, in the library's order (Spurgeon, then Daily Light).
        var sources: [Source]
        var readings: [Reading]
        var dailyLight: [DailyLight]
    }

    // MARK: Pictures and hymns (server/media.py)

    struct PictureRow: Hashable, Identifiable {
        var id: Int
        var source: String
        var title: String
    }
    struct Picture {
        var row: PictureRow
        var image: Data
        var refs: [Ref]
        var source: Source?
        /// Its own rights (server/media.py, since the content plan; empty in an older library):
        /// who made it, its licence and where that is, where it came from, and its caption.
        var creator = ""
        var licence = ""
        var licenceURL = ""
        var sourceURL = ""
        var caption = ""
    }
    struct HymnRow: Hashable, Identifiable {
        var id: Int
        var title: String
        /// Its opening words, without the stanza's number.
        var firstLine: String
        /// The hymn book it is from (its source's id: "open-hymnal", "little-flock-1881",
        /// "scottish-psalter", "scottish-paraphrases"), its printed number ("123", "27A", "D1"; none
        /// in the Open Hymnal) and metre (server/hymnals.py).
        var collection = "open-hymnal"
        var number = ""
        var metre = ""
    }
    struct Hymn {
        var row: HymnRow
        var stanzas: [String]
        var credits: String
        var copyright: String
        /// The score, as the Open Hymnal draws it (GIF).
        var score: Data?
        var refs: [Ref]
        /// Its hymn book.
        var source: Source?
    }

    /// How far a picture zooms (PictureViews.swift): up to two screen pixels for each of its own
    /// (Doré's scans are 478 to 2,301 pixels wide, the Smith atlas's 432), but always to 2× and never past 6×.
    static func zoomLimit(pixels: CGFloat, shown: CGFloat) -> CGFloat {
        guard shown > 0 else { return 2 }
        return min(6, max(2, 2 * pixels / shown))
    }

    /// The pictures of these verses (Doré's woodcuts, Blake's plates, the UBS illustrations: every
    /// source of kind "pictures"), collection by collection in the library's order.
    func pictures(book: String, chapter: Int, start: Int, end: Int) -> [PictureRow] {
        guard let db, hasTable("pictures") else { return [] }
        var found: [PictureRow] = []
        db.query("""
            SELECT DISTINCT p.id,p.source,p.title,s.ord,p.ord FROM picture_refs r JOIN pictures p ON p.id=r.picture
            JOIN sources s ON s.id=p.source
            WHERE s.kind='pictures' AND r.book=? AND r.start<=? AND r.finish>=? ORDER BY s.ord, p.source, p.ord
            """, [book, Self.position(chapter, end), Self.position(chapter, start)]) { found.append(PictureRow(id: $0.int(0), source: $0.text(1), title: $0.text(2))) }
        return found
    }

    /// The picture collections (sources of kind "pictures", then the old maps), each with its count.
    func pictureCollections() -> [Source] {
        sources(kind: "pictures") + sources(kind: "maps")
    }

    /// One collection's pictures in its order, those whose titles or captions have the words.
    func pictures(source: String, matching words: String = "") -> [PictureRow] {
        guard let db, hasTable("pictures") else { return [] }
        var found: [PictureRow] = []
        let like = "%\(words.trimmingCharacters(in: .whitespaces))%"
        let caption = hasPictureRights ? " OR IFNULL(caption,'') LIKE ?" : ""
        db.query("SELECT id,source,title FROM pictures WHERE source=? AND (title LIKE ?\(caption)) ORDER BY ord",
                 hasPictureRights ? [source, like, like] : [source, like]) { found.append(PictureRow(id: $0.int(0), source: $0.text(1), title: $0.text(2))) }
        return found
    }

    /// Pictures collection by collection, in the sources' order (a source not listed goes last).
    static func grouped(_ rows: [PictureRow], sources: [Source]) -> [(source: Source, rows: [PictureRow])] {
        var order = sources.map(\.id)
        for r in rows where !order.contains(r.source) { order.append(r.source) }
        return order.compactMap { id in
            let these = rows.filter { $0.source == id }
            guard !these.isEmpty else { return nil }
            return (sources.first { $0.id == id } ?? Source(id: id, kind: "pictures", name: id, short: id, licence: ""), these)
        }
    }

    /// The line under the chapter's pictures, naming what they are (each picture's own credits
    /// are on its page).
    static func picturesCredit(_ sources: [Source], photos: Bool, maps book: String?) -> String {
        let named: [String: String] = ["dore": "woodcuts by Gustave Doré", "blake-job": "engravings by William Blake (1825)",
                                       "ubs-images": "illustrations from the United Bible Societies"]
        var parts = sources.map { named[$0.id] ?? $0.name }
        if photos { parts.append("photos of places chosen by OpenBible.info") }
        var line = parts.isEmpty ? "" : parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst() + ". "
        if let book { line += "Maps that go with \(book). " }
        return line + (parts.isEmpty ? "" : "Each picture’s creator and licence are with it.")
    }

    /// Whether this library's pictures carry their own rights (built since the content plan).
    var hasPictureRights: Bool {
        guard let db else { return false }
        // Asked once (it was a PRAGMA before every picture read).
        return memo.hasTable("pictures.creator") {
            var found = false
            db.query("PRAGMA table_info(pictures)") { if $0.text(1) == "creator" { found = true } }
            return found
        }
    }

    /// The old maps: those that go with a book (server/media.py MAP_BOOKS), or all of them.
    func maps(book: String? = nil) -> [PictureRow] {
        guard let db, hasTable("pictures") else { return [] }
        var found: [PictureRow] = []
        // Sources of kind "maps" (the 1888 and 1915 atlases, MacArthur's maps), never the pictures.
        let sql = book == nil
            ? "SELECT p.id,p.source,p.title FROM pictures p JOIN sources s ON s.id=p.source WHERE s.kind='maps' ORDER BY p.source, p.ord"
            : """
              SELECT DISTINCT p.id,p.source,p.title FROM picture_refs r JOIN pictures p ON p.id=r.picture JOIN sources s ON s.id=p.source
              WHERE s.kind='maps' AND r.book=? ORDER BY p.source, p.ord
              """
        db.query(sql, book.map { [$0] } ?? []) { found.append(PictureRow(id: $0.int(0), source: $0.text(1), title: $0.text(2))) }
        return found
    }

    func picture(_ id: Int) -> Picture? {
        guard let db, hasTable("pictures") else { return nil }
        var found: Picture?
        db.query("SELECT id,source,title,image FROM pictures WHERE id=?", [id]) { r in
            found = Picture(row: PictureRow(id: r.int(0), source: r.text(1), title: r.text(2)), image: r.blob(3), refs: [], source: nil)
        }
        guard var picture = found else { return nil }
        db.query("SELECT book,start,finish FROM picture_refs WHERE picture=? ORDER BY rowid", [id]) {
            picture.refs.append(Ref(book: $0.text(0), start: $0.int(1), finish: $0.int(2)))
        }
        if hasPictureRights {
            db.query("SELECT creator,licence,licence_url,source_url,caption FROM pictures WHERE id=?", [id]) { r in
                (picture.creator, picture.licence, picture.licenceURL, picture.sourceURL, picture.caption) = (r.text(0), r.text(1), r.text(2), r.text(3), r.text(4))
            }
        }
        picture.source = (sources(kind: "pictures") + sources(kind: "maps")).first { $0.id == picture.row.source }
        return picture
    }

    /// A library built since the hymn books came in (0.61) has each hymn's collection, number and
    /// metre; an older one is all the Open Hymnal's.
    var hasHymnCollections: Bool { hasColumn("hymns", "collection") }

    /// The columns `hymnRow` reads, as either kind of library has them.
    private var hymnColumns: String {
        hasHymnCollections ? "h.id,h.title,h.text,h.collection,h.number,h.metre,h.first_line"
            : "h.id,h.title,h.text,'open-hymnal','','',''"
    }

    private static func hymnRow(_ r: SQLiteReader.Row) -> HymnRow {
        let first = r.text(2).split(separator: "\n").first.map(String.init) ?? ""
        let words = first.replacingOccurrences(of: #"^\d+\.\s*"#, with: "", options: .regularExpression)
        let printed = r.text(6)
        return HymnRow(id: r.int(0), title: r.text(1), firstLine: printed.isEmpty ? String(words.prefix(80)) : printed,
                       collection: r.text(3).isEmpty ? "open-hymnal" : r.text(3), number: r.text(4), metre: r.text(5))
    }

    /// The hymn books, in the library's order (the Open Hymnal, the Little Flock, the Scottish
    /// Psalter, the Paraphrases).
    func hymnCollections() -> [Source] { sources(kind: "hymns") }

    /// What each collection may be called in a lookup ("Little Flock 123", "LF 27A", "Psalter 23",
    /// "Paraphrase 2"), as server/hymnals.py COLLECTION_WORDS.
    static let hymnCollectionWords: [String: [String]] = [
        "little-flock-1881": ["little flock 1881", "little flock", "littleflock", "lf", "little-flock-1881", "little-flock"],
        "scottish-psalter": ["scottish metrical psalter", "scottish psalter", "metrical psalter", "psalter", "psalm", "psalms",
                             "scottish-psalter", "sp"],
        "scottish-paraphrases": ["scottish paraphrases", "translations and paraphrases", "paraphrases", "paraphrase",
                                 "scottish-paraphrases"],
        "open-hymnal": ["open hymnal", "openhymnal", "open-hymnal", "oh"],
    ]

    /// ("little-flock-1881", "123") for "Little Flock 123", ("scottish-psalter", "23") for "Psalter
    /// 23"; nil when the text isn't a collection and a number.
    static func hymnLookup(_ text: String) -> (collection: String, number: String)? {
        guard let m = text.wholeMatch(of: #/\s*(.*?)[\s#]*(\d+[Aa]?|[DdHh]\d+)\s*/#) else { return nil }
        let name = String(m.1).lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ").joined(separator: " ")
        guard !name.isEmpty, let collection = hymnCollectionWords.first(where: { $0.value.contains(name) })?.key else { return nil }
        return (collection, String(m.2).uppercased())
    }

    /// Hymns from every collection that draw on these verses, each collection's in its printed order.
    func hymns(book: String, chapter: Int, start: Int, end: Int) -> [HymnRow] {
        guard let db, hasTable("hymns") else { return [] }
        var found: [HymnRow] = []
        let order = hasHymnCollections ? "(SELECT ord FROM sources WHERE id=h.collection), h.ord, h.title" : "h.title"
        db.query("""
            SELECT \(hymnColumns) FROM hymns h WHERE h.id IN (SELECT hymn FROM hymn_refs WHERE book=? AND start<=? AND finish>=?)
            ORDER BY \(order)
            """, [book, Self.position(chapter, end), Self.position(chapter, start)]) { found.append(Self.hymnRow($0)) }
        return found
    }

    /// The hymns asked for: a collection and number ("Little Flock 123", or a bare number with a
    /// collection chosen); words in the title or text (within a collection if one is chosen); a
    /// collection in its printed order; or every hymn by title.
    func hymns(matching text: String = "", collection: String? = nil) -> [HymnRow] {
        guard let db, hasTable("hymns") else { return [] }
        let text = text.trimmingCharacters(in: .whitespaces)
        let collections = hasHymnCollections
        let chosen = collections ? collection.flatMap { $0.isEmpty ? nil : $0 } : nil
        var found: [HymnRow] = []
        let number: (String, String)? = collections
            ? Self.hymnLookup(text).map { ($0.collection, $0.number) }
                ?? (chosen.flatMap { c in text.wholeMatch(of: #/\d+[Aa]?|[DdHh]\d+/#).map { _ in (c, text.uppercased()) } })
            : nil
        if let number {
            db.query("SELECT \(hymnColumns) FROM hymns h WHERE h.collection=? AND h.number=? ORDER BY h.ord", [number.0, number.1]) {
                found.append(Self.hymnRow($0))
            }
        } else if text.isEmpty, let chosen {
            db.query("SELECT \(hymnColumns) FROM hymns h WHERE h.collection=? ORDER BY h.ord, h.title", [chosen]) { found.append(Self.hymnRow($0)) }
        } else if text.isEmpty {
            db.query("SELECT \(hymnColumns) FROM hymns h ORDER BY h.title") { found.append(Self.hymnRow($0)) }
        } else {
            let within = chosen.map { _ in "h.collection=? AND " } ?? ""
            let args: [Any?] = (chosen.map { [$0] } ?? []) + ["%\(text)%", "%\(text)%", "%\(text)%"]
            db.query("""
                SELECT \(hymnColumns) FROM hymns h WHERE \(within)(h.title LIKE ? OR h.text LIKE ?)
                ORDER BY h.title LIKE ? DESC, \(collections ? "h.collection, h.ord, " : "")h.title
                """, args) { found.append(Self.hymnRow($0)) }
        }
        return found
    }

    func hymn(_ id: Int) -> Hymn? {
        guard let db, hasTable("hymns") else { return nil }
        var found: Hymn?
        db.query("SELECT \(hymnColumns),h.credits,h.copyright,h.score FROM hymns h WHERE h.id=?", [id]) { r in
            let score = r.blob(9)
            let row = Self.hymnRow(r)
            found = Hymn(row: row, stanzas: r.text(2).components(separatedBy: "\n\n").filter { !$0.isEmpty },
                         credits: r.text(7), copyright: r.text(8), score: score.isEmpty ? nil : score, refs: [],
                         source: hymnCollections().first { $0.id == row.collection } ?? hymnCollections().first)
        }
        guard var hymn = found else { return nil }
        db.query("SELECT book,start,finish FROM hymn_refs WHERE hymn=? ORDER BY rowid", [id]) {
            hymn.refs.append(Ref(book: $0.text(0), start: $0.int(1), finish: $0.int(2)))
        }
        return hymn
    }

    /// A reading calendar's readings by day ("10-31": ["2 Kings 13", …]), as server/library.py
    /// read them: M'Cheyne's ("mcheyne"). A plan copies them in when it starts.
    func calendar(_ plan: String) -> [String: [String]] {
        memo.calendar(plan) {
            guard let db, hasTable("reading_calendar") else { return [:] }
            var days: [String: [String]] = [:]
            db.query("SELECT day,readings FROM reading_calendar WHERE plan=?", [plan]) { r in
                days[r.text(0)] = (try? JSONDecoder().decode([String].self, from: Data(r.text(1).utf8))) ?? []
            }
            return days
        }
    }

    /// Cheap cached presence check for a reading calendar so menus don't decode hundreds of JSON rows in `body`.
    func hasCalendar(_ plan: String) -> Bool {
        memo.hasCalendar(plan) {
            guard let db, hasTable("reading_calendar") else { return false }
            var found = false
            db.query("SELECT 1 FROM reading_calendar WHERE plan=? LIMIT 1", [plan]) { _ in found = true }
            return found
        }
    }

    /// The day's readings (MM-DD), morning first: each devotional's own reading, and Daily Light's
    /// chain of verses (kept as references, so they read in NASB95).
    func devotional(day: String) -> Devotional? {
        guard let db, day.count == 5 else { return nil }
        return memo.devotional(day) {
            var readings: [Reading] = []
            if hasTable("devotional") {
                db.query("SELECT source,day,time,title,quote,book,start,finish,text FROM devotional WHERE day=? ORDER BY time DESC", [day]) { r in
                    let ref = r.text(5).isEmpty ? nil : Ref(book: r.text(5), start: r.int(6), finish: r.int(7))
                    readings.append(Reading(source: r.text(0), day: r.text(1), time: r.text(2), title: r.text(3), quote: r.text(4), text: r.text(8), ref: ref))
                }
            }
            var light: [DailyLight] = []
            if hasTable("daily_light") {
                db.query("SELECT time,refs FROM daily_light WHERE day=? ORDER BY time DESC", [day]) { r in
                    let refs = ((try? JSONSerialization.jsonObject(with: Data(r.text(1).utf8))) as? [[Any]] ?? []).compactMap { item -> Ref? in
                        guard item.count == 3, let book = item[0] as? String, let a = item[1] as? Int, let f = item[2] as? Int else { return nil }
                        return Ref(book: book, start: a, finish: f)
                    }
                    light.append(DailyLight(time: r.text(0), refs: refs))
                }
            }
            guard !readings.isEmpty || !light.isEmpty else { return nil }
            return Devotional(sources: sources(kind: "devotional"), readings: readings, dailyLight: light)
        }
    }

    /// "10-04" for a date, in this device's calendar.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%02d-%02d", c.month ?? 1, c.day ?? 1)
    }

    // MARK: Greek and Hebrew meanings (the UBS dictionaries)

    struct Sense: Hashable, Identifiable {
        var lemma: String
        var code: String
        var domains: [Domain]
        var definition: String
        var glosses: [String]
        var comments: String
        var machine: Bool
        var count: Int
        var refs: [ReferenceData.Place]
        /// It has this meaning in the verse asked about (`senses(_:at:)`).
        var here = false
        /// Its number in the dictionary's entry (the `senses` table's `ord`), for the word study's
        /// checked articles (WordArticles.swift).
        var ord = -1
        var id: String { "\(lemma)|\(code)|\(glosses.first ?? "")|\(definition.prefix(20))" }
        struct Domain: Hashable { var code: String; var label: String }
    }
    struct Senses {
        var strong: String
        var language: String
        var senses: [Sense]
        var attribution: String
    }
    struct DomainWords {
        var language: String
        var code: String
        var label: String
        var description: String
        var parents: [(code: String, label: String)]
        var words: [(strong: String, lemma: String, gloss: String)]
        var attribution: String
    }

    /// H7225, G25, G0025a → H7225, G0025 (as the UBS dictionaries number them), or nil.
    static func bareStrong(_ value: String) -> String? {
        let v = value.trimmingCharacters(in: .whitespaces).uppercased()
        guard let lang = v.first, lang == "H" || lang == "G" else { return nil }
        var digits = v.dropFirst()
        if let last = digits.last, last.isLetter { digits = digits.dropLast() }
        guard (1...4).contains(digits.count), digits.allSatisfy(\.isASCII), let n = Int(digits) else { return nil }
        return "\(lang)" + String(format: "%04d", n)
    }

    /// The UBS dictionaries' markup in a definition, comment or gloss, as words to read:
    /// `{L:ἀγάπη<SDBG:ἀγάπη:000000>}` and `{L:Tyre<SDBH:צֹר>}` the word, `{S:04800402400038 04800402500006}`
    /// its verses ("Galatians 4:24, 25", which then link as any reference does), `{D:25.33}` the
    /// domain's number, `{A:BCE}` the abbreviation; `{N:001}`, a note the data doesn't carry, goes.
    /// Text without markup comes back as it was. server/library.py's `ubs_text` does the same.
    static func ubsText(_ text: String) -> String {
        guard text.contains("{") else { return text }
        // Closed markup first, then any the data leaves unclosed ("σπυρίς ({D:6.149).").
        return replacingUBS(replacingUBS(text, ubsMarkup), ubsUnclosed)
    }
    private static let ubsMarkup = try! NSRegularExpression(pattern: #"\{([A-Z]+):([^{}]*)\}"#)
    private static let ubsUnclosed = try! NSRegularExpression(pattern: #"\{([A-Z]+):([^{}\s)]*)"#)

    private static func replacingUBS(_ text: String, _ markup: NSRegularExpression) -> String {
        let ns = text as NSString
        var out = "", last = 0
        for m in markup.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let kind = ns.substring(with: m.range(at: 1)), body = ns.substring(with: m.range(at: 2))
            let word = String(body.prefix { $0 != "<" })
            switch kind {
            case "S": out += ubsVerses(body) ?? ""
            case "L": out += word.allSatisfy(\.isNumber) ? (ubsVerses(word) ?? "") : word
            case "N": break
            default: out += word
            }
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// UBS verse codes (book, chapter, verse and word: `04302101500046` is John 21:15's 23rd word),
    /// spaces between them and a hyphen for a range, as references: "John 21:15, 16, 17",
    /// "Deuteronomy 25:5–10". nil when none can be read.
    static func ubsVerses(_ codes: String) -> String? {
        func verse(_ code: Substring) -> (book: Int, chapter: Int, verse: Int)? {
            let digits = Array(code)
            guard digits.count >= 9, digits.prefix(9).allSatisfy(\.isNumber),
                  let b = Int(String(digits[0..<3])), let c = Int(String(digits[3..<6])), let v = Int(String(digits[6..<9])),
                  LinksOut.books.indices.contains(b - 1) else { return nil }
            return (b, c, v)
        }
        // Verses of one chapter run together ("John 21:15, 16"); a range across chapters stands alone.
        var groups: [(chapter: String, verses: [String])] = []
        for token in codes.split(whereSeparator: \.isWhitespace) {
            let ends = token.split(separator: "-")
            guard let start = ends.first.flatMap(verse) else { continue }
            let end = ends.count > 1 ? verse(ends[1]) : nil
            let name = "\(LinksOut.books[start.book - 1]) \(start.chapter)"
            if let end, end.book == start.book, end.chapter != start.chapter {
                groups.append(("", [start.verse > 0 && end.verse > 0 ? "\(name):\(start.verse)–\(end.chapter):\(end.verse)" : "\(name)–\(end.chapter)"]))
                continue
            }
            var verses = start.verse == 0 ? "" : "\(start.verse)"
            if let end, end.book == start.book, end.verse > start.verse, start.verse > 0 { verses += "–\(end.verse)" }
            if let i = groups.indices.last, groups[i].chapter == name {
                if !verses.isEmpty, groups[i].verses.last != verses { groups[i].verses.append(verses) }
            } else {
                groups.append((name, verses.isEmpty ? [] : [verses]))
            }
        }
        guard !groups.isEmpty else { return nil }
        return groups.map { g in
            g.chapter.isEmpty ? g.verses[0] : g.verses.isEmpty ? g.chapter : g.chapter + ":" + g.verses.joined(separator: ", ")
        }.joined(separator: "; ")
    }

    /// A word's meanings: each with its semantic domain, definition, glosses and the verses it has
    /// that meaning in (the first 200). `here`: a verse whose meanings are marked (`Sense.here`).
    func senses(_ strong: String, at here: ReferenceData.Place? = nil) -> Senses? {
        guard let db, let bare = Self.bareStrong(strong), hasTable("senses") else { return nil }
        let key = here.map { "\(bare)|\($0.book)|\($0.chapter)|\($0.verse)" } ?? bare
        return memo.senses(key) {
            var found: [Sense] = []
            db.query("SELECT lemma,code,domains,definition,glosses,comments,refs,machine,ord FROM senses WHERE strong=? ORDER BY lemma,ord", [bare]) { r in
                let domains = ((try? JSONSerialization.jsonObject(with: Data(r.text(2).utf8))) as? [[String: String]] ?? [])
                    .map { Sense.Domain(code: $0["code"] ?? "", label: $0["label"] ?? "") }
                let glosses = ((try? JSONSerialization.jsonObject(with: Data(r.text(4).utf8))) as? [String] ?? []).map(Self.ubsText)
                let refs = (try? JSONSerialization.jsonObject(with: Data(r.text(6).utf8))) as? [[Any]] ?? []
                let places = refs.prefix(200).compactMap { item -> ReferenceData.Place? in
                    guard item.count == 3, let b = item[0] as? String, let c = item[1] as? Int, let v = item[2] as? Int else { return nil }
                    return ReferenceData.Place(book: b, chapter: c, verse: v)
                }
                let isHere = here.map { h in
                    refs.contains { $0.count == 3 && $0[0] as? String == h.book && $0[1] as? Int == h.chapter && $0[2] as? Int == h.verse }
                } ?? false
                found.append(Sense(lemma: r.text(0), code: r.text(1), domains: domains, definition: Self.ubsText(r.text(3)), glosses: glosses,
                                   comments: Self.ubsText(r.text(5)), machine: r.int(7) != 0, count: refs.count, refs: places, here: isHere,
                                   ord: r.int(8)))
            }
            guard !found.isEmpty else { return nil }
            let language = String(bare.prefix(1))
            return Senses(strong: bare, language: language, senses: found, attribution: sources(kind: "senses").first { $0.id == "ubs-\(language)" }?.licence ?? "")
        }
    }

    /// Every word given a meaning in one semantic domain (Louw–Nida for Greek, SDBH for Hebrew).
    func domain(language: String, code: String) -> DomainWords? {
        guard let db, language == "G" || language == "H", !code.isEmpty, code.allSatisfy(\.isNumber), hasTable("domains") else { return nil }
        var d = DomainWords(language: language, code: code, label: "", description: "", parents: [], words: [],
                            attribution: sources(kind: "senses").first { $0.id == "ubs-\(language)" }?.licence ?? "")
        db.query("SELECT label,description FROM domains WHERE language=? AND code=?", [language, code]) {
            d.label = $0.text(0)
            d.description = Self.ubsText($0.text(1))
        }
        db.query("""
            SELECT strong,lemma,MIN(gloss) AS gloss FROM domain_words WHERE language=? AND code=? GROUP BY strong,lemma ORDER BY lemma LIMIT 300
            """, [language, code]) { d.words.append((strong: $0.text(0), lemma: $0.text(1), gloss: Self.ubsText($0.text(2)))) }
        db.query("SELECT code,label FROM domains WHERE language=? AND ? LIKE code || '%' AND code<>? ORDER BY LENGTH(code)", [language, code, code]) {
            d.parents.append((code: $0.text(0), label: $0.text(1)))
        }
        return d
    }

    // MARK: Helpers

    /// Python's `sorted(key=…)`: stable, by a comparable key.
    static func stable<T, K: Comparable>(_ items: [T], by key: (T) -> K) -> [T] {
        items.enumerated().sorted { (key($0.element), $0.offset) < (key($1.element), $1.offset) }.map(\.element)
    }
    static func stable<T, K1: Comparable, K2: Comparable>(_ items: [T], by key: (T) -> (K1, K2)) -> [T] {
        items.enumerated().sorted { a, b in
            let (x, y) = (key(a.element), key(b.element))
            return (x.0, x.1, a.offset) < (y.0, y.1, b.offset)
        }.map(\.element)
    }
    static func stable<T, K1: Comparable, K2: Comparable, K3: Comparable>(_ items: [T], by key: (T) -> (K1, K2, K3)) -> [T] {
        items.enumerated().sorted { a, b in
            let (x, y) = (key(a.element), key(b.element))
            return (x.0, x.1, x.2, a.offset) < (y.0, y.1, y.2, b.offset)
        }.map(\.element)
    }
}
