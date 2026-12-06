import Foundation

/// Everything on the selected verses, in one place (the Everything tab, CitationViews.swift): every
/// work the app has that cites or explains them, by kind and then work by work, the kinds as the
/// Library has them (lane reshelving): his own writing in the vault first (Mine); the books, classic
/// and his vault's; the church fathers, writer by writer, putting the comments on the verse
/// (library.sqlite3) and the places in their works citing it (books.sqlite3) together; the
/// commentaries; the sermons, his vault's and Spurgeon's; the confessions; the dictionaries and topics.
/// Read only, from the readers the other tabs use; Citations only gathers and orders.
enum Citations {
    /// Where a line opens.
    enum Open: Hashable {
        /// A page of the library's sheet: a book's section, a sermon, a creed, an article, a topic.
        case page(OpenLibrary.Page)
        /// A document of the Obsidian vault.
        case vault(VaultData.Opening)
        /// The Commentary tab, with this commentary chosen.
        case commentary(String)
        /// The Fathers tab, with this writer's comments.
        case fathers(String)
    }

    /// One place in a work: a section, a sermon, a catechism's question, a document.
    struct Item: Hashable, Identifiable {
        var id: String
        var title: String
        var detail = ""
        var open: Open
        /// Cited only in a footnote (the books' notes aren't shown).
        var inNote = false
    }

    /// A work (or a writer) on the verses: how many places, the first of them, and where it opens.
    struct Entry: Identifiable {
        var id: String
        var name: String
        /// A short name for a chip (the commentaries': "Calvin", "Henry").
        var short: String?
        var byline = ""
        var count: Int
        var items: [Item] = []
        var open: Open?
        /// For ordering the fathers (AD).
        var year: Int?
    }

    struct Group: Identifiable {
        var id: String
        var name: String
        var icon: String
        var entries: [Entry]
        /// Places across its entries.
        var total: Int { entries.reduce(0) { $0 + $1.count } }
    }

    struct Sources {
        var library: OpenLibrary
        var sermons: Sermons
        var vault: VaultData
        var books: Books
        /// What each commentary says on the verses (AppModel.commentaries: the library's, then Spurgeon's expositions).
        var commentaries: [OpenLibrary.Commentary]
        /// The verses' words, for putting the topics and articles they name first.
        var words: Set<String> = []
    }

    /// `gather` on a worker (lane speed-audit, fix 3): the Everything tab and At a glance gathered
    /// on the main actor, a read of every reader each time. The library is shared (its one
    /// connection is serialized and its memos locked); the books, sermons and vault get readers of
    /// their own, as CitationSpread does, since the main actor's keep caches. `commentaries`: what
    /// each commentary says on the verses, when read already (Every work's), else read here too.
    static func gatherLater(book: String, chapter: Int, start: Int, end: Int, library: OpenLibrary,
                            commentaries: [OpenLibrary.Commentary]? = nil, words: Set<String>,
                            folder: URL = ReferenceData.folder, most: Int = 6) async -> [Group] {
        await LatestSearch.onWorker {
            let sermons = Sermons(folder: folder)
            // As AppModel.commentaries reads them: the library's, then Spurgeon's expositions.
            let read = commentaries ?? (library.commentaries(book: book, chapter: chapter, start: start, end: end)
                                        + [sermons.commentary(book: book, chapter: chapter, start: start, end: end)].compactMap { $0 })
            let sources = Sources(library: library, sermons: sermons, vault: VaultData(folder: folder), books: Books(folder: folder),
                                  commentaries: read, words: words)
            return gather(book: book, chapter: chapter, start: start, end: end, from: sources, most: most)
        }
    }

    /// The groups with anything in them, in the tab's order.
    static func gather(book: String, chapter: Int, start: Int, end: Int, from s: Sources, most: Int = 6) -> [Group] {
        let inVault = vaultEntries(book, chapter, start, end, s, most)
        return [
            mine(inVault["mine"] ?? []),
            classicBooks(book, chapter, start, end, s, most, vaultBooks: inVault["book"] ?? []),
            fathers(book, chapter, start, end, s, most),
            commentaries(s),
            sermons(book, chapter, start, end, s, most, vaultSermons: inVault["sermon"] ?? []),
            confessions(book, chapter, start, end, s, most),
            articles(book, chapter, start, end, s, most),
            topics(book, chapter, start, end, s, most),
        ].compactMap { $0 }.filter { !$0.entries.isEmpty }
    }

    // MARK: Your Obsidian vault

    /// His own writing in the vault (Mine), first: kind by kind (Research, Topic hub…).
    static func mine(_ entries: [Entry]) -> Group? {
        entries.isEmpty ? nil : Group(id: "mine", name: "Mine", icon: "square.and.pencil", entries: entries)
    }

    /// The vault's documents on the verses as entries, by its group ("mine", "book", "sermon"): his
    /// own writing kind by kind; his books and sermons collection by collection ("The Songs of Jesus
    /// (Keller)", "Example Bible Chapel"), for the Books and Sermons groups.
    static func vaultEntries(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> [String: [Entry]] {
        guard s.vault.isAvailable else { return [:] }
        var byGroup: [String: [Entry]] = [:]
        for group in s.vault.forPassage(book: book, chapter: chapter, start: start, end: end, most: 200) {
            var entries: [Entry] = []
            var order: [String] = [], cards: [String: [VaultData.Card]] = [:]
            for card in group.items {
                let key = group.id == "mine" ? card.kindName : card.collection
                if cards[key] == nil { order.append(key) }
                cards[key, default: []].append(card)
            }
            for key in order {
                let here = cards[key] ?? []
                let (title, author) = ReadingShelf.splitAuthor(key, fallback: "")
                let name = group.id == "book" ? title : key
                let byline = group.id == "book" ? Catalog.Kinds.bundled.author(key: "vault:" + key, author) : kindLabel(group.id)
                entries.append(Entry(id: "vault-\(group.id)-\(key)", name: name, byline: byline, count: here.count,
                                     items: here.prefix(most).map { c in
                                         Item(id: "vault-\(c.id)", title: c.title,
                                              detail: [c.date, c.label.map { "on \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                              open: .vault(VaultData.Opening(id: c.id, at: c.at)))
                                     }))
            }
            byGroup[group.id, default: []].append(contentsOf: entries)
        }
        return byGroup
    }

    private static func kindLabel(_ group: String) -> String {
        ["mine": "Mine", "sermon": "Sermons", "book": "Book"][group] ?? group
    }

    // MARK: The classic books

    /// The books: his vault's (Keller's Prayer…) and the classic books (Calvin's Institutes, Hodge,
    /// Owen, Edwards…), book by book; the Fathers are listed by writer under the church fathers instead.
    static func classicBooks(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int,
                             vaultBooks: [Entry] = []) -> Group? {
        let found = s.books.isAvailable ? s.books.forPassage(book: book, chapter: chapter, start: start, end: end, most: most)
            .filter { $0.book.id != fathersBook } : []
        guard s.books.isAvailable || !vaultBooks.isEmpty else { return nil }
        return Group(id: "books", name: "Books", icon: "book.closed", entries: vaultBooks + found.map { group in
            Entry(id: "book-\(group.book.id)", name: group.book.title, byline: group.book.author, count: group.total,
                  items: group.hits.map { item($0, book: group.book.id) },
                  open: .page(.book(group.book.id, section: nil, at: nil)))
        })
    }

    static let fathersBook = "early-church-fathers"

    private static func item(_ hit: Books.Hit, book: String) -> Item {
        Item(id: "section-\(hit.section.id)", title: hit.section.title, detail: hit.path.joined(separator: " › "),
             open: .page(.book(book, section: hit.section.id, at: hit.para)), inNote: hit.inNote)
    }

    // MARK: The church fathers

    /// Writer by writer, oldest first: their comments on the verses (the Fathers tab) and the
    /// sections of their works citing them (the Early Church Fathers).
    static func fathers(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> Group? {
        var byName: [String: Entry] = [:], comments: [String: Int] = [:], sections: [String: Int] = [:]
        if let found = s.library.fathers(book: book, chapter: chapter, start: start, end: end, limit: 1) {
            for w in found.writers {
                comments[w.name] = w.count
                byName[w.name] = Entry(id: "father-\(w.name)", name: w.name, count: w.count, open: .fathers(w.name), year: w.year)
            }
        }
        for w in s.books.fathers(book: book, chapter: chapter, start: start, end: end, most: most) {
            sections[w.name] = w.total
            var e = byName[w.name] ?? Entry(id: "father-\(w.name)", name: w.name, count: 0)
            e.count += w.total
            e.items = w.hits.map { item($0, book: fathersBook) }
            byName[w.name] = e
        }
        guard !byName.isEmpty else { return Group(id: "fathers", name: "Church fathers", icon: "building.columns", entries: []) }
        let years = writerYears(Array(byName.keys), in: s.library)
        var entries = Array(byName.values).map { e -> Entry in
            var e = e
            e.year = e.year ?? years[e.name]
            e.byline = [e.year.map { "AD \($0)" },
                        comments[e.name].map { $0 == 1 ? "a comment on the verse" : "\($0) comments on the verses" },
                        sections[e.name].map { $0 == 1 ? "cited in 1 place in his works" : "cited in \($0) places in his works" }]
                .compactMap { $0 }.joined(separator: " · ")
            return e
        }
        entries.sort { ($0.year ?? 9999, $0.name) < ($1.year ?? 9999, $1.name) }
        return Group(id: "fathers", name: "Church fathers", icon: "building.columns", entries: entries)
    }

    /// When each writer flourished, as the church fathers by verse date them (library.sqlite3's `fathers`).
    static func writerYears(_ names: [String], in library: OpenLibrary) -> [String: Int] {
        guard !names.isEmpty else { return [:] }
        var years: [String: Int] = [:]
        library.query("SELECT name, year FROM fathers WHERE name IN (\(names.map { _ in "?" }.joined(separator: ",")))", names) { r in
            if let year = r.optionalInt(1), year < 9999 { years[r.text(0)] = year }
        }
        return years
    }

    // MARK: Commentaries

    /// Each commentary with something on the verses themselves (not only its nearest note before
    /// them), as the Commentary tab's menu lists them.
    static func commentaries(_ s: Sources) -> Group? {
        let entries = s.commentaries.compactMap { c -> Entry? in
            let n = c.comments.filter { !$0.earlier }.count
            guard n > 0 else { return nil }
            return Entry(id: "commentary-\(c.source.id)", name: c.source.name, short: c.source.short, byline: n == 1 ? "" : "\(n) comments",
                         count: n, open: .commentary(c.source.id))
        }
        return Group(id: "commentaries", name: "Commentaries", icon: "text.book.closed", entries: entries)
    }

    // MARK: Spurgeon's sermons

    /// The sermons: his vault's collections (Example Chapel, Gospel in Life…), then Spurgeon's.
    static func sermons(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int,
                        vaultSermons: [Entry] = []) -> Group? {
        let indexed = indexEntries(book, chapter, start, end, s, most)
        guard s.sermons.isAvailable, let on = s.sermons.forPassage(book: book, chapter: chapter, start: start, end: end, quotingLimit: most)
        else {
            let entries = vaultSermons + indexed
            return entries.isEmpty ? nil : Group(id: "sermons", name: "Sermons", icon: "megaphone", entries: entries)
        }
        func items(_ cards: [Sermons.Card]) -> [Item] {
            cards.prefix(most).map { c in
                Item(id: "sermon-\(c.id)-\(c.at ?? -1)", title: c.title, detail: c.line, open: .page(.sermon(c.id, at: c.at)))
            }
        }
        var entries: [Entry] = vaultSermons
        if !on.texts.isEmpty {
            entries.append(Entry(id: "sermons-on", name: "Preached on these verses", byline: "C. H. Spurgeon", count: on.texts.count,
                                 items: items(on.texts)))
        }
        if !on.expositions.isEmpty {
            entries.append(Entry(id: "sermons-expositions", name: "His expositions", byline: "C. H. Spurgeon", count: on.expositions.count,
                                 items: items(on.expositions)))
        }
        if on.quotingTotal > 0 {
            entries.append(Entry(id: "sermons-citing", name: "Sermons citing them", byline: "C. H. Spurgeon", count: on.quotingTotal,
                                 items: items(on.quoting)))
        }
        entries += indexed
        return Group(id: "sermons", name: "Sermons", icon: "megaphone", entries: entries)
    }

    /// SermonIndex's sermons on the verses (lane content-sermonindex), with the same two names as
    /// Spurgeon's and "SermonIndex · <preacher>" as the byline; each opens in its own sermon tab.
    static func indexEntries(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> [Entry] {
        guard s.sermons.index.isAvailable, let on = s.sermons.index.forPassage(book: book, chapter: chapter, start: start, end: end, quotingLimit: most)
        else { return [] }
        func items(_ cards: [Sermons.Card]) -> [Item] {
            cards.prefix(most).map { c in
                Item(id: "sermon-\(c.id)-\(c.at ?? -1)", title: c.title, detail: c.preacher, open: .page(.sermon(c.id, at: c.at)))
            }
        }
        func byline(_ cards: [Sermons.Card]) -> String {
            let preachers = Array(Set(cards.map(\.preacher))).sorted()
            return ([SermonIndex.name] + (preachers.count == 1 ? preachers : [])).joined(separator: " · ")
        }
        var entries: [Entry] = []
        if !on.texts.isEmpty {
            entries.append(Entry(id: "sermonindex-on", name: "Preached on these verses", byline: byline(on.texts), count: on.texts.count,
                                 items: items(on.texts)))
        }
        if on.quotingTotal > 0 {
            entries.append(Entry(id: "sermonindex-citing", name: "Sermons citing them", byline: byline(on.quoting), count: on.quotingTotal,
                                 items: items(on.quoting)))
        }
        return entries
    }

    // MARK: Confessions, dictionaries, topics

    /// The confessions and catechisms proving their articles from the verses, document by document.
    static func confessions(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> Group? {
        var order: [String] = [], byCreed: [String: [OpenLibrary.ConfessionItem]] = [:]
        for c in s.library.confessions(book: book, chapter: chapter, start: start, end: end) {
            if byCreed[c.creed] == nil { order.append(c.creed) }
            byCreed[c.creed, default: []].append(c)
        }
        return Group(id: "confessions", name: "Confessions and catechisms", icon: "scroll", entries: order.map { id in
            let here = byCreed[id] ?? []
            return Entry(id: "creed-\(id)", name: here[0].document, byline: here[0].year, count: here.count,
                         items: here.prefix(most).map { c in
                             Item(id: c.id, title: [c.label, c.question.isEmpty ? c.title : c.question].filter { !$0.isEmpty }.joined(separator: " "),
                                  open: .page(.creed(c.creed, item: c.ord)))
                         },
                         open: .page(.creed(id, item: nil)))
        })
    }

    /// Dictionary articles citing the verses, dictionary by dictionary, those the verses name first.
    static func articles(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> Group? {
        var order: [String] = [], bySource: [String: [OpenLibrary.ArticleRow]] = [:]
        for a in s.library.articles(book: book, chapter: chapter, start: start, end: end, words: s.words) {
            if bySource[a.source] == nil { order.append(a.source) }
            bySource[a.source, default: []].append(a)
        }
        let names = Dictionary(s.library.sources(kind: "dictionary").map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return Group(id: "dictionary", name: "Dictionaries", icon: "character.book.closed", entries: order.map { source in
            let here = bySource[source] ?? []
            return Entry(id: "dictionary-\(source)", name: names[source] ?? OpenLibrary.dictionaryName(source), count: here.count,
                         items: here.prefix(most).map { Item(id: "article-\($0.id)", title: $0.title, open: .page(.article($0.id))) })
        })
    }

    /// Topical indexes listing the verses (Nave's, Torrey's, Thompson's), those the verses name first.
    static func topics(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> Group? {
        var order: [String] = [], bySource: [String: [OpenLibrary.TopicRow]] = [:]
        for t in s.library.topics(book: book, chapter: chapter, start: start, end: end, words: s.words) {
            if bySource[t.source] == nil { order.append(t.source) }
            bySource[t.source, default: []].append(t)
        }
        return Group(id: "topics", name: "Topics", icon: "tag", entries: order.map { source in
            let here = bySource[source] ?? []
            return Entry(id: "topics-\(source)", name: TopicGuide.sourceNames[source] ?? source.capitalized, count: here.count,
                         items: here.prefix(most).map { Item(id: "topic-\($0.id)", title: $0.name, open: .page(.topic($0.id))) })
        })
    }
}
