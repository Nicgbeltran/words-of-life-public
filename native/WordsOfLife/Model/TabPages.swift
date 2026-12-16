import Foundation

// Every feature a tab (lane Every tab, docs/lanes/every-tab.md; decision 118's tiles). The pages
// that were sheets over the window (Search, Clippings, Drafts from Claude, Sermons I heard, Trash,
// Ready for Sunday, Ask my notes, a word study, a vault document, the vault, a Library page such as
// the Topic Guide, a topic study, a map or a confession) are tabs: opened as before, moved like any
// tab, kept in layouts. Here is each kind in one place: its id in the tiles, its name, its mark,
// whether a window holds one or several, and whether it holds writing (kept built, TilesView).
//
// Ids are "page:<kind>[/<part>…]", each part percent-escaped, so a tab saved by this app reads back
// whole on another device. An id this app doesn't know (a newer app's kind, synced in a layout) is
// kept in what's saved and shown as a tab that says it needs a newer Words of Life (ReaderTab.unknown),
// never dropped and never drawn as another tab.

enum TabPage: Hashable {
    /// Search the Bible and the notes; its Greek and Hebrew search is a scope in it.
    case search
    case verseStory(History.Reference)
    case unanchored(History.Reference)
    case clippings
    case drafts
    /// Sermons I heard.
    case sermons
    case sermonScroll(String)
    /// A leaf he writes on, by the leaf's uid: the drawing box in a tab of its own (lane leaf-tabs,
    /// Model/BoxTabs.swift), as a sermon's writing is. The Mac and the iPad; the iPhone has no tiles.
    case leaf(String)
    case trash
    /// Ready for Sunday (AcrossDevicesViews.swift).
    case readiness
    /// My words (lane my-words).
    case myWords
    /// Ask my notes (Labs).
    case askNotes
    /// The Obsidian vault's documents, and one document at a place in it.
    case vault
    /// `block`: the paragraph a clipping was kept from, opened exactly there (ClippingSources.swift).
    case vaultDocument(id: Int, at: Int?, block: Int? = nil)
    /// A word, person, place or event (ReferencePage).
    case reference(ReferenceData.Item)
    /// One of the Library's own pages: the Topic Guide, the topic studies and one study, a topic,
    /// a dictionary article, a confession, a map, the hymns… (LibraryPageView).
    case library(OpenLibrary.Page)
    /// A work's About page in the Library (LibraryWorkPage), and a scanned book (FacsimileReader),
    /// opened at a page (a word study's place in a lexicon) or where it opens.
    case about(String)
    case facsimile(String, page: Int? = nil)
    /// What the column beside the text held, as a tab of its own on the Mac and the iPad (lane Every
    /// tab, E3): a commentary's column (a library commentary, Spurgeon's, the vault's), Every work on
    /// the verse ("every-work"), his handwriting ("handwriting:…") or a sermon's outline
    /// ("outline:…"), by the column's id; a commentary and Every work follow the Bible (linked).
    case column(String)
    /// The word tapped in the Bible, with its Greek sentence, following each tap (decision 108's
    /// word beside the text, as a tab).
    case word
    /// A cross reference opened in the tile to the Bible's right (lane Cross-reference tabs): its
    /// chapter, the reference washed and scrolled to. By its link (`PassageLinks.Target.id`, a
    /// wol-passage: URL), one tab a reference.
    case passage(String)
    // w1-writing: Manuscripts and one manuscript; Sermon preparations and one preparation.
    case manuscripts
    case manuscript(String)
    case sermonPreps
    case sermonPrep(String)
    // Lane w1-lesson: Group lessons, and one group lesson by its uid (Model/Lessons.swift).
    case lessons
    case lesson(String)
    /// The Journal page (lane journal): the list of journal days. One day's page is a
    /// `sermonScroll` whose uid is a journal day's (`JournalDays.isJournal`), in the sermon's box.
    case journal
    /// FASTER Scale Statistics (lane faster-stats): what the behaviours on his journal days show. His
    /// edition only: the public edition never reads the id (`init?(id:)`), so no tab of it is restored there.
    case fasterStats

    static let prefix = "page:"
    /// The journal's mark: its sidebar row, the Journal page's tab and a journal day's tab.
    /// Its own mark: `book.closed` is a book's (lane journal's branch review).
    static let journalSymbol = "pencil.and.list.clipboard"

    var id: String { Self.prefix + parts.map(Self.escape).joined(separator: "/") }

    private var parts: [String] {
        switch self {
        case .search: ["search"]
        case .verseStory(let ref): ["verse-story", ref.resource, ref.book, String(ref.chapter), String(ref.verse ?? 1)]
        case .unanchored(let ref): ["unanchored", ref.book, String(ref.chapter)]
        case .clippings: ["clippings"]
        case .drafts: ["drafts"]
        case .sermons: ["sermons"]
        case .sermonScroll(let uid): ["sermon-scroll", uid]
        case .leaf(let uid): ["leaf", uid]
        case .trash: ["trash"]
        case .readiness: ["readiness"]
        case .myWords: ["mywords"]
        case .askNotes: ["ask"]
        case .vault: ["vault"]
        case .vaultDocument(let id, let at, let block):
            ["vaultdoc", String(id)] + (at == nil && block == nil ? [] : [at.map(String.init) ?? ""]) + (block.map { [String($0)] } ?? [])
        case .reference(let item): ["ref", item.kind.rawValue, item.id, item.name]
        case .library(let page): ["lib"] + Self.parts(of: page)
        case .about(let source): ["about", source]
        case .facsimile(let id, let page): ["facsimile", id] + (page.map { [String($0)] } ?? [])
        case .column(let id): ["column", id]
        case .word: ["word"]
        case .passage(let link): ["passage", link]
        case .manuscripts: ["manuscripts"]  // w1-writing
        case .manuscript(let uid): ["manuscript", uid]
        case .sermonPreps: ["sermon-prep"]
        case .sermonPrep(let uid): ["sermon-prep", uid]
        // Lane w1-lesson
        case .lessons: ["lessons"]
        case .lesson(let uid): ["lesson", uid]
        case .journal: ["journal"]  // Lane journal
        case .fasterStats: ["faster"]  // Lane faster-stats
        }
    }

    init?(id: String) {
        guard id.hasPrefix(Self.prefix) else { return nil }
        let p = id.dropFirst(Self.prefix.count).split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).removingPercentEncoding ?? String($0) }
        guard let first = p.first else { return nil }
        switch (first, p.count) {
        case ("search", 1): self = .search
        case ("verse-story", 5):
            guard let chapter = Int(p[3]), let verse = Int(p[4]), chapter > 0, verse > 0 else { return nil }
            self = .verseStory(.init(resource: p[1], book: p[2], chapter: chapter, verse: verse))
        case ("unanchored", 3):
            guard let chapter = Int(p[2]), chapter > 0 else { return nil }
            self = .unanchored(.init(book: p[1], chapter: chapter))
        case ("clippings", 1): self = .clippings
        case ("drafts", 1): self = .drafts
        case ("sermons", 1): self = .sermons
        case ("sermon-scroll", 2): self = .sermonScroll(p[1])
        case ("leaf", 2) where !p[1].isEmpty: self = .leaf(p[1])
        case ("trash", 1): self = .trash
        case ("readiness", 1): self = .readiness
        case ("mywords", 1): self = .myWords
        case ("ask", 1): self = .askNotes
        case ("vault", 1): self = .vault
        case ("vaultdoc", 2...4):
            guard let n = Int(p[1]) else { return nil }
            self = .vaultDocument(id: n, at: p.count >= 3 ? Int(p[2]) : nil, block: p.count == 4 ? Int(p[3]) : nil)
        case ("ref", 4):
            guard let kind = ReferenceData.Item.Kind(rawValue: p[1]) else { return nil }
            self = .reference(.init(kind: kind, id: p[2], name: p[3]))
        case ("lib", 2...):
            guard let page = Self.page(Array(p.dropFirst())) else { return nil }
            self = .library(page)
        case ("about", 2): self = .about(p[1])
        case ("facsimile", 2...3): self = .facsimile(p[1], page: p.count == 3 ? Int(p[2]) : nil)
        case ("column", 2) where !p[1].isEmpty: self = .column(p[1])
        case ("word", 1): self = .word
        case ("passage", 2) where PassageLinks.target(of: p[1]) != nil: self = .passage(p[1])
        case ("manuscripts", 1): self = .manuscripts  // w1-writing
        case ("manuscript", 2) where !p[1].isEmpty: self = .manuscript(p[1])
        case ("sermon-prep", 1): self = .sermonPreps
        case ("sermon-prep", 2) where !p[1].isEmpty: self = .sermonPrep(p[1])
        // Lane w1-lesson
        case ("lessons", 1): self = .lessons
        case ("lesson", 2) where !p[1].isEmpty: self = .lesson(p[1])
        case ("journal", 1): self = .journal  // Lane journal
        case ("faster", 1) where JournalDays.printsFaster: self = .fasterStats  // Lane faster-stats
        default: return nil
        }
    }

    /// A look-up (lane TABS, W1-25): a person, place or other reference item, a dictionary article,
    /// a topic, a journey, a picture, a word's domain. One opened while a look-up tab is in the tile
    /// it goes to turns that tab into it (Back returns), so casual look-ups don't pile up; the pages
    /// he keeps (a topic study, Clippings, the Topic Guide, a confession) never are.
    var isLookUp: Bool {
        switch self {
        case .reference(let item): item.kind != .word
        case .library(.topic), .library(.article), .library(.picture), .library(.journey), .library(.domain): true
        case .library(.doctrine): true // w1-doctrine: a subject's Doctrine page is a look-up
        default: false
        }
    }

    /// One tab of this kind per window (opening another brings it forward): the places, not the
    /// pages of a thing.
    var onePerWindow: Bool {
        switch self {
        case .sermonScroll, .search, .clippings, .drafts, .sermons, .trash, .readiness, .myWords, .askNotes, .vault: true
        case .manuscripts, .sermonPreps: true  // w1-writing
        case .library(.guide), .library(.studies): true
        case .column(EveryWork.columnID), .column(VerseByVerse.columnID), .word: true
        case .lessons: true  // Lane w1-lesson
        case .journal: true  // Lane journal: the list, a place; each day's page is its own tab
        case .fasterStats: true  // Lane faster-stats
        default: false
        }
    }

    /// It holds his writing (Clippings' comments, a topic study's title and introduction, a new study
    /// begun in the Topic Guide, Ask my notes' question not asked yet). What's unsaved there is kept in recovery files as it's typed
    /// (ClippingCommentEditing, StudyDrafts), never by the page staying built, so a closed page tab is
    /// let go like any other (its × says what's written stays).
    var holdsWriting: Bool {
        switch self {
        case .clippings, .askNotes: true
        case .library(.guide), .library(.study), .library(.addTo): true
        // w1-writing: unsaved words are kept in a recovery file as they're typed (WritingRecovery),
        // saved when the page goes, on the background and on quitting (WritingState.flushAll).
        case .manuscript, .sermonPrep: true
        case .lesson: true  // Lane w1-lesson: its unsaved words are flushed when the page goes (LessonPendingSaves)
        default: false
        }
    }

    /// The drawing box in a tab (Model/BoxTabs.swift): a sermon's writing or a leaf's. One box is live in a
    /// window, so these wait for each other, and nothing else opens in front of the one being written in.
    var isBoxTab: Bool {
        switch self {
        case .sermonScroll, .leaf: true
        default: false
        }
    }

    /// Its mark in the strip (SF Symbols), as its row or button has it elsewhere.
    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .verseStory: "clock.arrow.circlepath"
        case .unanchored: "exclamationmark.triangle"
        case .clippings: "rectangle.stack"
        case .drafts: "sparkles"
        case .sermons: "mic"
        // A journal day's page is the sermon's box on a day's record: the journal's mark (lane journal).
        case .sermonScroll(let uid): JournalDays.isJournal(uid) ? Self.journalSymbol : "mic"
        case .leaf: "pencil.line"
        case .journal: Self.journalSymbol
        case .fasterStats: "chart.bar"
        case .trash: "trash"
        case .readiness: "checklist"
        case .myWords: "star"
        case .askNotes: "text.bubble"
        case .vault, .vaultDocument: "books.vertical"
        case .about: "info.circle"
        case .facsimile: "doc.richtext"
        case .word: "character.book.closed"
        case .passage: "arrow.left.arrow.right"
        case .manuscripts, .manuscript: "doc.text"  // w1-writing
        case .sermonPreps, .sermonPrep: "text.book.closed"
        // Lane w1-lesson; w1-wave review: the list and one lesson apart, each a sidebar icon's width.
        case .lessons: "person.2"
        case .lesson: "questionmark.bubble"
        case .column(let id):
            if id == EveryWork.columnID { "square.stack.3d.up" }
            else if id == VerseByVerse.columnID { "list.bullet.indent" }
            else if HandwritingColumn.parse(id) != nil { "pencil.and.scribble" }
            else if OutlineColumn.parse(id) != nil { "list.bullet.indent" }
            else { "text.book.closed" }
        case .reference(let item):
            switch item.kind {
            case .word: "character.book.closed"
            case .person: "person"
            case .place: "mappin.and.ellipse"
            case .event: "calendar"
            }
        case .library(let page):
            switch page {
            case .guide, .addTo: "safari"
            case .studies, .study: "list.bullet.rectangle"
            case .maps, .journeys, .journey: "map"
            case .hymns, .hymn: "music.note"
            case .picture, .pictures, .collection, .placePhoto: "photo"
            case .creed: "text.book.closed"
            case .doctrine: "building.columns" // w1-doctrine
            case .language, .grammar, .domain: "character.book.closed"
            default: "doc.text"
            }
        }
    }

    // MARK: A Library page's parts

    private static func parts(of page: OpenLibrary.Page) -> [String] {
        func n(_ v: Int?) -> String { v.map(String.init) ?? "" }
        switch page {
        case .topic(let id): return ["topic", String(id)]
        case .article(let id): return ["article", String(id)]
        case .creed(let id, let item): return ["creed", id, n(item)]
        case .introduction(let book, let source): return ["introduction", book, source]
        case .domain(let language, let code): return ["domain", language, code]
        case .sermon(let id, let at): return ["sermon", String(id), n(at)]
        case .guide(let query): return ["guide", query]
        case .studies: return ["studies"]
        case .study(let uid): return ["study", uid]
        case .addTo(let uid): return ["addto", uid]
        case .journeys: return ["journeys"]
        case .journey(let id): return ["journey", String(id)]
        case .books: return ["books"]
        case .book(let id, let section, let at): return ["book", id, n(section), n(at)]
        case .picture(let id): return ["picture", String(id)]
        case .maps: return ["maps"]
        case .hymns: return ["hymns"]
        case .hymn(let id): return ["hymn", String(id)]
        case .otherBooks: return ["otherbooks"]
        case .pictures: return ["pictures"]
        case .collection(let id): return ["collection", id]
        case .placePhoto(let id): return ["placephoto", id]
        case .language(let id, let anchor): return ["language", String(id), anchor ?? ""]
        case .grammar(let source): return ["grammar", source]
        case .harmony(let id): return ["harmony", id ?? ""]
        case .synopsis(let book, let chapter, let start, let end): return ["synopsis", book, String(chapter), String(start), String(end)]
        case .timeline: return ["timeline"]
        case .studyBoard(let id): return ["studyboard", id ?? ""]
        case .voiceCapture: return ["voicecapture"]
        case .topicalPlans: return ["topicalplans"]
        case .heatmap: return ["heatmap"]
        case .sermonReplay(let id): return ["sermonreplay", id ?? ""]
        case .discourseArc(let book, let chapter, let start, let end): return ["discoursearc", book, String(chapter), String(start), String(end)]
        case .bookOverview(let book, let part): return ["bookoverview", book, part.rawValue] // w1-bookpage
        case .doctrine(let id): return ["doctrine", id] // w1-doctrine
        }
    }

    private static func page(_ p: [String]) -> OpenLibrary.Page? {
        func int(_ i: Int) -> Int? { i < p.count ? Int(p[i]) : nil }
        func str(_ i: Int) -> String? { i < p.count ? p[i] : nil }
        func opt(_ i: Int) -> String? { str(i).flatMap { $0.isEmpty ? nil : $0 } }
        switch p[0] {
        case "topic": return int(1).map { .topic($0) }
        case "article": return int(1).map { .article($0) }
        case "creed": return str(1).map { .creed($0, item: int(2)) }
        case "introduction": return str(1).flatMap { b in str(2).map { .introduction(book: b, source: $0) } }
        case "domain": return str(1).flatMap { l in str(2).map { .domain(language: l, code: $0) } }
        case "sermon": return int(1).map { .sermon($0, at: int(2)) }
        case "guide": return .guide(str(1) ?? "")
        case "studies": return .studies
        case "study": return str(1).map { .study($0) }
        case "addto": return str(1).map { .addTo($0) }
        case "journeys": return .journeys
        case "journey": return int(1).map { .journey($0) }
        case "books": return .books
        case "book": return str(1).map { .book($0, section: int(2), at: int(3)) }
        case "picture": return int(1).map { .picture($0) }
        case "maps": return .maps
        case "hymns": return .hymns
        case "hymn": return int(1).map { .hymn($0) }
        case "otherbooks": return .otherBooks
        // The retired side-by-side chapter page (before lane notes-outside-the-66): its list.
        case "otherbook": return .otherBooks
        case "pictures": return .pictures
        case "collection": return str(1).map { .collection($0) }
        case "placephoto": return str(1).map { .placePhoto($0) }
        case "language": return int(1).map { .language($0, anchor: opt(2)) }
        case "grammar": return str(1).map { .grammar($0) }
        case "harmony": return .harmony(opt(1))
        case "synopsis":
            guard let b = str(1), !b.isEmpty, let c = int(2), let s = int(3), let e = int(4), c > 0, s > 0, e >= s else { return nil }
            return .synopsis(book: b, chapter: c, start: s, end: e)
        case "timeline": return .timeline
        case "studyboard": return .studyBoard(opt(1))
        case "voicecapture": return .voiceCapture
        case "topicalplans": return .topicalPlans
        case "heatmap": return .heatmap
        case "sermonreplay": return .sermonReplay(opt(1))
        case "discoursearc":
            guard let b = str(1), !b.isEmpty, let c = int(2), let s = int(3), let e = int(4), c > 0, s > 0, e >= s else { return nil }
            return .discourseArc(book: b, chapter: c, start: s, end: e)
        // w1-bookpage
        case "bookoverview":
            guard let b = str(1), !b.isEmpty, let part = str(2).flatMap(BookOverviewPart.init(rawValue:)) else { return nil }
            return .bookOverview(book: b, part: part)
        case "doctrine": return .doctrine(str(1) ?? "") // w1-doctrine
        default: return nil
        }
    }

    private static let safe: CharacterSet = {
        var s = CharacterSet.alphanumerics
        s.insert(charactersIn: "-._~")
        return s
    }()

    private static func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe) ?? s }
}

extension OpenLibrary.Page {
    /// A page's name where it has no name of its own (its tab's, its sheet's title).
    var name: String {
        switch self {
        case .topic: "Topic"
        case .article: "Dictionary"
        case .creed: "Confession"
        case .introduction: "Introduction"
        case .domain: "Meanings"
        case .sermon: "Sermon"
        case .guide: "Topic Guide"
        case .studies: "Topic studies"
        case .study: "Topic study"
        case .addTo: "Add from the guide"
        case .journeys: "Journeys"
        case .journey: "Journey"
        case .books: "Classic books"
        case .book: "Book"
        case .picture: "Picture"
        case .maps: "Old maps"
        case .hymns: "Hymns"
        case .hymn: "Hymn"
        case .otherBooks: "Books outside the 66"
        case .pictures: "Pictures"
        case .collection: "Pictures"
        case .placePhoto: "Photo"
        case .language: "Lexicon and grammar"
        case .grammar: "Grammar"
        case .harmony(nil): "Harmony of the Gospels"
        case .harmony: "Harmony"
        case .synopsis(let book, let chapter, let start, let end):
            start == end ? "Synopsis · \(book) \(chapter):\(start)" : "Synopsis · \(book) \(chapter):\(start)–\(end)"
        case .timeline: "Biblical Timeline"
        case .studyBoard: "Study Board"
        case .voiceCapture: "Voice-to-Verse"
        case .topicalPlans: "Topical Reading Plans"
        case .heatmap: "66-Book Study Heatmap"
        case .sermonReplay: "Sermon Audio Replay"
        case .discourseArc(let book, let chapter, let start, let end):
            start == end ? "Arc · \(book) \(chapter):\(start)" : "Arc · \(book) \(chapter):\(start)–\(end)"
        case .bookOverview(let book, let part): "\(book) · \(part.name)" // w1-bookpage
        case .doctrine(""): "Doctrine" // w1-doctrine
        case .doctrine: "Doctrine page"
        }
    }
}
