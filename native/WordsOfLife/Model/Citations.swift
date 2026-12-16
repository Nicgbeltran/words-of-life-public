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
        /// A few lines of it (lane Everything blurbs): the paragraph citing the verses, cut to its
        /// first sentences. Only one place of a work has them (`linesAt`).
        var blurb = ""
        /// Where those lines are read from, for a place whose text is in a file (read for the works a
        /// group shows first; the rest when it is shown whole). None for a footnote's place: the
        /// paragraph a note hangs on may be about something else.
        var lines: Lines?
    }

    /// Where a place's few lines are: a book section's paragraph, a sermon's (from its opening when
    /// nil), a dictionary article around the verse.
    enum Lines: Hashable, Sendable {
        case section(Int, para: Int)
        case sermon(Int, para: Int?)
        case article(Int, chapter: Int, verse: Int)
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
        /// A writer's first comment on the verses, cut so (the church fathers'): it stands for the
        /// writer under the name, and his places in his works stay title lines.
        var blurb = ""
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
        /// Each work's few lines read too (lane Everything blurbs); off only to time the gathering without them.
        var blurbs = true
        /// The words of the two verses each side, for passing over a comment's opening quote of its
        /// passage (a father's on Romans 8:28–30 opens with verse 29).
        var around: Set<String> = []
        /// His commentaries first (`CommentaryOrder.Template.leading`): the five Everything shows
        /// first have their lines read as it gathers, the rest when it shows them all.
        var leading: [String] = []
    }

    /// `gather` on a worker (lane speed-audit, fix 3): the Everything tab and At a glance gathered
    /// on the main actor, a read of every reader each time. The library is shared (its one
    /// connection is serialized and its memos locked); the books, sermons and vault get readers of
    /// their own, as CitationSpread does, since the main actor's keep caches. `commentaries`: what
    /// each commentary says on the verses, when read already (Every work's), else read here too.
    static func gatherLater(book: String, chapter: Int, start: Int, end: Int, library: OpenLibrary,
                            commentaries: [OpenLibrary.Commentary]? = nil, words: Set<String>, around: Set<String> = [],
                            leading: [String] = [], folder: URL = ReferenceData.folder, most: Int = 6) async -> [Group] {
        await LatestSearch.onWorker {
            let sermons = Sermons(folder: folder)
            // As AppModel.commentaries reads them: the library's, then Spurgeon's expositions.
            let read = commentaries ?? (library.commentaries(book: book, chapter: chapter, start: start, end: end)
                                        + [sermons.commentary(book: book, chapter: chapter, start: start, end: end)].compactMap { $0 })
            let sources = Sources(library: library, sermons: sermons, vault: VaultData(folder: folder), books: Books(folder: folder),
                                  commentaries: read, words: words, around: around, leading: leading)
            return gather(book: book, chapter: chapter, start: start, end: end, from: sources, most: most)
        }
    }

    /// The groups with anything in them, in the tab's order.
    static func gather(book: String, chapter: Int, start: Int, end: Int, from s: Sources, most: Int = 6) -> [Group] {
        let inVault = vaultEntries(book, chapter, start, end, s, most)
        let groups = [
            mine(inVault["mine"] ?? []),
            classicBooks(book, chapter, start, end, s, most, vaultBooks: inVault["book"] ?? []),
            fathers(book, chapter, start, end, s, most),
            commentaries(book, chapter, start, end, s),
            sermons(book, chapter, start, end, s, most, vaultSermons: inVault["sermon"] ?? []),
            confessions(book, chapter, start, end, s, most),
            articles(book, chapter, start, end, s, most),
            topics(book, chapter, start, end, s, most),
        ].compactMap { $0 }.filter { !$0.entries.isEmpty }
        guard s.blurbs else { return groups }
        // Only the works each group shows first: reading every work's (208 on Romans 8:28) more
        // than doubled the gathering, 139 ms to 315; the rest are read when a group is shown whole.
        return groups.map { g in
            var g = g
            let first = Set(firstShown(g).map(\.id))
            g.entries = g.entries.map { first.contains($0.id) ? withLines($0, s.library, s.sermons, s.books, s.words, around: s.around) : $0 }
            return g
        }
    }

    /// How many works a group shows before its All N: the fathers 8, the others 5.
    static func shownFirst(_ group: String) -> Int { group == "fathers" ? 8 : 5 }

    /// The works a group shows first: in order, except the fathers, where it's those citing the
    /// verses most (Augustine, say), still oldest first.
    static func firstShown(_ group: Group) -> [Entry] {
        let limit = shownFirst(group.id)
        guard group.id == "fathers", group.entries.count > limit else { return Array(group.entries.prefix(limit)) }
        let most = Set(group.entries.enumerated().sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }
            .prefix(limit).map(\.offset))
        return group.entries.enumerated().filter { most.contains($0.offset) }.map(\.element)
    }

    /// The works shown whole that have no lines yet, read on a worker (a group's All N, At a
    /// glance's), by their first place's id.
    static func linesLater(_ entries: [Entry], library: OpenLibrary, words: Set<String>, around: Set<String> = [],
                           folder: URL = ReferenceData.folder) async -> [String: String] {
        let wanted = entries.compactMap { e in linesAt(e).map { (e, $0) } }
        guard !wanted.isEmpty else { return [:] }
        return await LatestSearch.onWorker {
            let sermons = Sermons(folder: folder), books = Books(folder: folder)
            var found: [String: String] = [:]
            for (e, i) in wanted where !Task.isCancelled {
                let place = withLines(e, library, sermons, books, words, around: around).items[i]
                if !place.blurb.isEmpty { found[place.id] = place.blurb }
            }
            return found
        }
    }

    /// The place of a work whose few lines are still to read: the first of the three it shows with
    /// lines to read (a place cited only in a footnote has none), while the work has no lines yet.
    static func linesAt(_ e: Entry) -> Int? {
        guard e.blurb.isEmpty, e.items.allSatisfy(\.blurb.isEmpty) else { return nil }
        return e.items.prefix(3).firstIndex { $0.lines != nil }
    }

    // MARK: A few lines of each work (lane Everything blurbs)

    /// About how many characters a work's few lines run to: two or three lines of the column.
    static let blurbAbout = 200

    /// A place's few lines: the first of its paragraphs that says more than the verse itself (one
    /// that only prints the verse again is passed over), from its first real sentence, cut to
    /// whole sentences as Every source's take is (EveryWork.take).
    static func blurb(_ paragraphs: [String], verseWords: Set<String>, around: Set<String> = []) -> String {
        for paragraph in paragraphs {
            let flat = paragraph.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Prose: a few real words, not the vault's line for a bare link in a list.
            guard flat.count >= 12, !flat.contains(" — listed under “"), OpenLibrary.words(in: [flat]).count >= 4,
                  !onlyTheVerse(flat, verseWords) else { continue }
            let said = pastTheVerse(EveryWork.lead(flat), verseWords.union(around))
            guard !said.isEmpty else { continue }
            let lines = EveryWork.sentences(said, about: blurbAbout)
            // A paragraph a page break began mid-sentence says so.
            return lines.first?.isLowercase == true ? "…" + lines : lines
        }
        return ""
    }

    /// The text from its first sentence that isn't the verse again: a father's comment often opens
    /// by quoting it ("And we know that all things work together for good…"; Clement, Origen,
    /// Jerome on Romans 8:28), and his few lines are what he says of it. Four sentences at most; ""
    /// when it is nothing but the passage again (Clement's "comment" on Romans 8:28 is 8:28–30).
    static func pastTheVerse(_ text: String, _ verseWords: Set<String>) -> String {
        guard !verseWords.isEmpty else { return text }
        var start = text.startIndex, skipped = 0, onlyThePassage = true
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { sentence, range, _, stop in
            guard let sentence else { return }
            guard skipped < 4, onlyTheVerse(sentence, verseWords) else {
                onlyThePassage = false
                stop = true
                return
            }
            start = range.upperBound
            skipped += 1
        }
        if onlyThePassage && skipped > 0 { return "" }
        let rest = text[start...].trimmingCharacters(in: .whitespaces)
        return rest.count >= 20 ? rest : text
    }

    /// A paragraph that is the verse again, in any translation: three in four of its words are the
    /// verse's, and it has few more words than the verse. Words match by their first five letters,
    /// so an older wording counts ("foreknow", "predestinate" for "foreknew", "predestined").
    static func onlyTheVerse(_ text: String, _ verseWords: Set<String>) -> Bool {
        guard !verseWords.isEmpty else { return false }
        let words = OpenLibrary.words(in: [text])
        guard !words.isEmpty, words.count <= verseWords.count + 6 else { return false }
        let stems = Set(verseWords.map { $0.prefix(5) })
        return Double(words.filter { stems.contains($0.prefix(5)) }.count) >= 0.75 * Double(words.count)
    }

    /// The entry with its place's few lines read from where they are (`linesAt`; a writer's comment,
    /// or lines read already, stand).
    static func withLines(_ e: Entry, _ library: OpenLibrary, _ sermons: Sermons, _ books: Books, _ words: Set<String>,
                          around: Set<String> = []) -> Entry {
        guard let i = linesAt(e), let lines = e.items[i].lines else { return e }
        let paragraphs: [String]
        switch lines {
        case .section(let id, let para): paragraphs = books.paragraphs(section: id, from: para)
        case .sermon(let id, let para): paragraphs = sermons.paragraphs(sermon: id, from: para)
        case .article(let id, let chapter, let verse): paragraphs = [library.around(article: id, chapter: chapter, verse: verse)]
        }
        var e = e
        e.items[i].blurb = blurb(paragraphs, verseWords: words, around: around)
        return e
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
                var entry = Entry(id: "vault-\(group.id)-\(key)", name: name, byline: byline, count: here.count,
                                  items: here.prefix(most).map { c in
                                      Item(id: "vault-\(c.id)", title: c.title,
                                           detail: [c.date, c.label.map { "on \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                           open: .vault(VaultData.Opening(id: c.id, at: c.at)))
                                  })
                // The document's paragraph citing the verses, which the vault's index keeps.
                if s.blurbs, let first = here.first, !entry.items.isEmpty {
                    entry.items[0].blurb = blurb([first.excerpt], verseWords: s.words, around: s.around)
                }
                entries.append(entry)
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
             open: .page(.book(book, section: hit.section.id, at: hit.para)), inNote: hit.inNote,
             lines: hit.inNote ? nil : .section(hit.section.id, para: hit.para))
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
        let said = comments.isEmpty || !s.blurbs ? [:] : s.library.firstComments(book: book, chapter: chapter, start: start, end: end)
        for (name, text) in said where byName[name] != nil {
            byName[name]?.blurb = blurb([text], verseWords: s.words, around: s.around)
        }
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
    /// A work with only the chapter's overview stays out (At a glance's card counts it), so the two
    /// counts can differ. Each line is At a glance's (`commentaryLine`).
    static func commentaries(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources) -> Group? {
        var entries = s.commentaries.compactMap { c -> Entry? in
            let n = c.comments.filter { !$0.earlier }.count
            guard n > 0 else { return nil }
            return Entry(id: "commentary-\(c.source.id)", name: c.source.name, short: c.source.short, byline: n == 1 ? "" : "\(n) comments",
                         count: n, open: .commentary(c.source.id))
        }
        if s.blurbs {
            // Only the five shown first: every one's (58 on Romans 8:28) took 110 ms, Hodge's long
            // notes alone 18 (PrintedVerse); the rest are read when he shows them all.
            let first = Set(firstCommentaries(entries, leading: s.leading).compactMap(commentaryID))
            let lines = commentaryLines(first, place: VersePlace(book: book, chapter: chapter, start: start, end: end),
                                        commentaries: s.commentaries, library: s.library)
            for i in entries.indices { entries[i].blurb = lines[entries[i].id] ?? "" }
        }
        return Group(id: "commentaries", name: "Commentaries", icon: "text.book.closed", entries: entries)
    }

    /// The lines of the commentaries named, by their entries' ids, each from the note Every source
    /// and At a glance choose for it (EveryWork.items).
    static func commentaryLines(_ ids: Set<String>, place: VersePlace, commentaries: [OpenLibrary.Commentary], library: OpenLibrary) -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        var found: [String: String] = [:]
        for item in EveryWork.items(commentaries.filter { ids.contains($0.source.id) }, place: place, groups: [:])
        where item.tier != .earlier && !Task.isCancelled {
            let line = commentaryLine(item, place: place, library: library)
            if !line.isEmpty { found["commentary-\(item.id)"] = line }
        }
        return found
    }

    /// The commentaries' lines still to read (All N, or his order changed), on a worker.
    static func commentaryLinesLater(_ ids: Set<String>, place: VersePlace, library: OpenLibrary,
                                     folder: URL = ReferenceData.folder) async -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        return await LatestSearch.onWorker {
            let read = library.commentaries(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
                + [Sermons(folder: folder).commentary(book: place.book, chapter: place.chapter, start: place.start, end: place.end)].compactMap { $0 }
            return commentaryLines(ids, place: place, commentaries: read, library: library)
        }
    }

    /// A commentary's line on the verses, the one At a glance's card shows (`EveryWork.Item.line`),
    /// read off the main thread (PrintedVerse itself, not its main-thread memo).
    static func commentaryLine(_ item: EveryWork.Item, place: VersePlace, library: OpenLibrary) -> String {
        item.line(place: place) { PrintedVerse.opening($0, source: item.id, book: place.book, chapter: place.chapter, library: library) }
    }

    /// The commentary a work's entry opens.
    static func commentaryID(_ e: Entry) -> String? {
        if case .commentary(let id)? = e.open { return id }
        return nil
    }

    /// The commentaries in his order: his works and recent picks (`CommentaryOrder.Template.leading`)
    /// first, as Every source and At a glance put them, then the library's.
    static func inHisOrder(_ entries: [Entry], leading: [String]) -> [Entry] {
        let picks = leading.compactMap { id in entries.first { commentaryID($0) == id } }
        let picked = Set(picks.map(\.id))
        return picks + entries.filter { !picked.contains($0.id) }
    }

    /// The commentaries shown before All N: the first five in his order, as At a glance's card
    /// (VerseGlance.firstWorks): a work shown only when picked waits for All N.
    static func firstCommentaries(_ entries: [Entry], leading: [String], most: Int = 5) -> [Entry] {
        let picked = Set(leading)
        return Array(inHisOrder(entries, leading: leading).filter { e in
            guard let id = commentaryID(e) else { return true }
            return picked.contains(id) || !VerseGlance.onlyWhenPicked.contains(id)
        }.prefix(most))
    }

    /// The commentaries shown (his first five, or all of them) with no line read yet.
    static func linesToRead(_ groups: [Group], whole: Set<String>, open: Set<String>, leading: [String],
                            read: [String: String]) -> [String] {
        guard let g = groups.first(where: { $0.id == "commentaries" }) else { return [] }
        let shown = whole.contains(g.id) || open.contains(g.id) ? g.entries : firstCommentaries(g.entries, leading: leading)
        return shown.filter { $0.blurb.isEmpty && read[$0.id] == nil }.compactMap(commentaryID)
    }

    /// The commentaries' lines read since put in their places.
    static func with(commentaries read: [String: String], _ groups: [Group]) -> [Group] {
        guard !read.isEmpty else { return groups }
        return groups.map { g in
            guard g.id == "commentaries" else { return g }
            var g = g
            for i in g.entries.indices where g.entries[i].blurb.isEmpty {
                if let line = read[g.entries[i].id] { g.entries[i].blurb = line }
            }
            return g
        }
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
                // An exposition reads, and opens at, his note on the verses, not his reading's start.
                let at = c.note ?? c.at
                return Item(id: "sermon-\(c.id)-\(c.at ?? -1)", title: c.title, detail: c.line, open: .page(.sermon(c.id, at: at)),
                            lines: .sermon(c.id, para: at))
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
                Item(id: "sermon-\(c.id)-\(c.at ?? -1)", title: c.title, detail: c.preacher, open: .page(.sermon(c.id, at: c.at)),
                     lines: .sermon(c.id, para: c.at))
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
                         items: here.prefix(most).enumerated().map { n, c in
                             Item(id: c.id, title: [c.label, c.question.isEmpty ? c.title : c.question].filter { !$0.isEmpty }.joined(separator: " "),
                                  open: .page(.creed(c.creed, item: c.ord)),
                                  blurb: n == 0 && s.blurbs ? blurb([c.text], verseWords: s.words, around: s.around) : "")
                         },
                         open: .page(.creed(id, item: nil)))
        })
    }

    /// Dictionary articles citing the verses, dictionary by dictionary, those the verses name first.
    static func articles(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, _ s: Sources, _ most: Int) -> Group? {
        var order: [String] = [], bySource: [String: [OpenLibrary.ArticleRow]] = [:]
        for a in s.library.articles(book: book, chapter: chapter, start: start, end: end, words: s.words, includeSnippets: false) {
            if bySource[a.source] == nil { order.append(a.source) }
            bySource[a.source, default: []].append(a)
        }
        let names = Dictionary(s.library.sources(kind: "dictionary").map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return Group(id: "dictionary", name: "Dictionaries", icon: "character.book.closed", entries: order.map { source in
            let here = bySource[source] ?? []
            return Entry(id: "dictionary-\(source)", name: names[source] ?? s.library.dictionaryName(source), count: here.count,
                         items: here.prefix(most).map {
                             Item(id: "article-\($0.id)", title: $0.title, open: .page(.article($0.id)),
                                  lines: .article($0.id, chapter: chapter, verse: start))
                         })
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
