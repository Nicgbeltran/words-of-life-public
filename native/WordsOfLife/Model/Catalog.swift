import Foundation

/// Every work in the library as one list (decision 115, docs/lanes/library.md; lane reshelving): the
/// Bibles, the commentaries and study Bibles, reference works, the classic books and his vault's,
/// lives and letters, the sermon collections, the devotionals, the confessions, the hymns and his own
/// writing in the vault. Each answers the same questions: what it is (one of eleven kinds), when and
/// who (a tradition, from shared/library-traditions.json; one spelling of each author, from
/// shared/library-kinds.json), what it's about (subjects) and, by kind, what it covers or its
/// approach. A work that exists twice (his vault's copy of a classic book, Faith's Checkbook as a
/// book and a devotional) is one work with editions. The Library page filters it; ⌘K finds in it.
/// Built in the app from the reference files each time they load, so a vault read again is never out
/// of date. Read only.
enum Catalog {
    /// What a work is: eleven kinds, one each (the Library's first filter; lane reshelving). A kind
    /// says what a work is, never what it's about (About) or who wrote it (When and who).
    enum Kind: String, CaseIterable, Identifiable, Hashable {
        case bibles, studyBibles, commentaries, reference, books, lives, sermons, devotionals, confessions, hymns, mine
        var id: String { rawValue }

        var name: String {
            switch self {
            case .bibles: "Bibles"
            case .studyBibles: "Study Bibles"
            case .commentaries: "Commentaries"
            case .reference: "Reference"
            case .books: "Books"
            case .lives: "Lives and letters"
            case .sermons: "Sermons"
            case .devotionals: "Devotionals"
            case .confessions: "Confessions"
            case .hymns: "Hymns"
            case .mine: "Mine"
            }
        }

        /// The label on a work's cover.
        var label: String {
            switch self {
            case .bibles: "BIBLE"
            case .studyBibles: "STUDY BIBLE"
            case .commentaries: "COMMENTARY"
            case .reference: "REFERENCE"
            case .books: "BOOK"
            case .lives: "LIFE AND LETTERS"
            case .sermons: "SERMONS"
            case .devotionals: "DEVOTIONAL"
            case .confessions: "CONFESSION"
            case .hymns: "HYMNS"
            case .mine: "MINE"
            }
        }

        // w1-wave: `content` (ContentKind) retired: every kind's colour is its cover's (`coverLine`, `coverGround`,
        // CatalogCovers.swift), ⌘K's work dot included (lane w1-library's merger step 1).

        /// From shared/library-kinds.json's names ("sermons", "lives"…).
        init?(file: String) { self.init(rawValue: file) }
    }

    /// When and who: the second filter, across every kind.
    struct Tradition: Hashable, Identifiable {
        var id: String
        var name: String
    }

    /// Where a work opens (docs/lanes/library.md › "Where each kind opens").
    enum Opens: Hashable {
        /// A reader tab: a commentary, a study Bible's notes, a classic or vault book, a sermon collection.
        case reader(Reading.BookID)
        /// The Bible tab, with this Bible as the page's text.
        case bible(String)
        /// Its page inside the Library tab.
        case page(OpenLibrary.Page)
        /// A scanned book (FacsimileViews.swift).
        case facsimile(String)
        /// A work read verse by verse elsewhere (Context, Today): a page saying where.
        case about(String)
        /// One of his own documents in the vault (Mine): the vault document's page.
        case vault(Int)
        /// One sermon, in a tab of its own (lane sermon-items, SermonItems.swift).
        case sermon(Reading.PageID)
        /// The sermons from one source: the Sermons kind narrowed to it (a source's card).
        case from(String)
    }

    /// How many works are about each area, in one pass over the works, not one per area at each redraw
    /// (lane speed-audit-15). A work counts once in an area, however many of its subjects it's about.
    static func areaCounts(_ areas: [Subjects.Area], works: [Catalog.Work]) -> [String: Int] {
        var areasOf: [String: [String]] = [:]
        for area in areas { for subject in area.subjects { areasOf[subject.id, default: []].append(area.id) } }
        var counts: [String: Int] = [:]
        for work in works {
            var seen = Set<String>()
            for key in work.about.keys { for area in areasOf[key] ?? [] where seen.insert(area).inserted { counts[area, default: 0] += 1 } }
        }
        return counts
    }

    /// How many works belong to each subject id, in one pass over `works`.
    static func subjectCounts(_ works: [Catalog.Work]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for work in works {
            for key in work.about.keys { counts[key, default: 0] += 1 }
        }
        return counts
    }

    struct Work: Identifiable, Hashable {
        /// A reader work's resource ("book:…", "commentary:…", "vault:…", "sermons:…"), else
        /// "source:<id>", "creed:<id>" or "facsimile:<id>".
        var id: String
        var kind: Kind
        var title: String
        var author: String
        /// "1835", "1540–1564", "c. 390": as the source gives it.
        var when: String
        var tradition: String?
        /// What it is about (subjects.sqlite3, Subjects.swift): subject id → how much, its own most.
        var about: [String: Double] = [:]
        /// Commentaries: how it reads (Preaching and exposition, On the Greek text, Verse by verse).
        var approach: String?
        /// A commentary's whole-Bible scope, from its group.
        var wholeBible = false
        var fromVault = false
        /// Also in his vault (the same title and author there).
        var alsoInVault = false
        /// A book the person added with Add a Book…, or a work with their own copy among its editions
        /// (lane own-books): Yours › Added by me, and the "added by you" tag on its cover.
        var addedByMe = false
        /// The other copies this one work stands for (the vault's copy of a classic book, Faith's
        /// Checkbook's book; `Catalog.editions`), by key.
        var aliases: [String] = []
        /// Every copy, itself first, with where each opens (the work's Editions menu).
        var editions: [Edition] = []
        /// A work that is one place in a reference file (a Mine document's or a vault sermon's path,
        /// Spurgeon's sermon's id), for its subjects; `placeKind` the placings' kind for it.
        var place: String?
        var placeKind = "vault"
        /// A sermon's source ("Gospel in Life", "Spurgeon’s sermons"): the From filter (lane sermon-items).
        var from: String?
        /// "3,541 sermons", "26 sections".
        var size: String = ""
        var licence: String = ""
        var opens: Opens
        /// The key of its cover image in coverimages.sqlite3 (CoverImages.swift, lane library-covers), set when
        /// the catalog is built; nil keeps the drawn label. A single sermon's is its source card's.
        var coverImage: String?

        /// The cover image its own cover shows: none on a single sermon (its title tells it apart; its
        /// source's card shows the image) or on Mine.
        var shownCoverImage: String? { sermonPage == nil && kind != .mine ? coverImage : nil }

        /// The reader book, for reading places, notes and tabs.
        var book: Reading.BookID? { if case .reader(let id) = opens { id } else { nil } }
        /// A sermon's page in its source (never its source's `book`: Finished on one sermon isn't the
        /// whole collection's).
        var sermonPage: Reading.PageID? { if case .sermon(let page) = opens { page } else { nil } }
        /// The commentary source id (for "has something on the passage").
        var commentarySource: String? { book?.kind == .commentary ? book?.id : nil }

        /// The first 3- or 4-digit year in `when`, parsed without regex allocation.
        var year: Int? {
            var run = 0, value = 0
            for byte in when.utf8 {
                if byte >= 48 && byte <= 57 {
                    if run < 4 { value = value * 10 + Int(byte - 48); run += 1 }
                    else { return value }
                } else {
                    if run >= 3 { return value }
                    run = 0; value = 0
                }
            }
            return run >= 3 ? value : nil
        }

        /// The title before its subtitle ("Generous Justice"), and the subtitle after the first colon
        /// ("How God’s Grace Makes Us Just"), shown on a second line.
        var mainTitle: String { Catalog.splitTitle(title).main }
        var subtitle: String? { Catalog.splitTitle(title).sub }

        /// Its writers, one by one ("Timothy Keller and Kathy Keller" is two; "Ante-Nicene and Nicene
        /// and Post-Nicene Fathers" stays one): the Authors list and an author's works.
        var authors: [String] { Catalog.authors(in: author) }

        /// Lower-cased words of its title and author, for search.
        var searchText: String { (title + " " + author + " " + kind.name + " " + (approach ?? "")).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

        /// Zero-allocation ASCII fast-path search across title, author, kind and approach
        /// (falls back to full ICU diacritic-insensitive folding only when non-ASCII bytes appear).
        func matchesSearchTerms(_ terms: [String]) -> Bool {
            for term in terms {
                if Catalog.containsFolded(title, term)
                    || Catalog.containsFolded(author, term)
                    || Catalog.containsFolded(kind.name, term)
                    || (approach.map { Catalog.containsFolded($0, term) } ?? false) {
                    continue
                }
                return false
            }
            return true
        }
    }

    /// One copy of a work and where it opens.
    struct Edition: Hashable, Identifiable {
        var id: String
        var name: String
        var opens: Opens
    }

    /// "Generous Justice: How God’s Grace Makes Us Just" → ("Generous Justice", "How God’s Grace Makes
    /// Us Just"); a title without a colon, or one where either side would be empty, is all main.
    static func splitTitle(_ title: String) -> (main: String, sub: String?) {
        guard let colon = title.firstIndex(of: ":") else { return (title, nil) }
        let main = title[..<colon].trimmingCharacters(in: .whitespaces)
        let sub = title[title.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !main.isEmpty, !sub.isEmpty else { return (title, nil) }
        return (main, sub)
    }

    /// A work's writers: split at " and " or " & " only when every part is a name of two words or
    /// more (so "Ante-Nicene and Nicene and Post-Nicene Fathers" stays whole).
    static func authors(in author: String) -> [String] {
        let trimmed = author.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        let parts = trimmed.replacingOccurrences(of: " & ", with: " and ").components(separatedBy: " and ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count > 1, parts.allSatisfy({ $0.split(separator: " ").count >= 2 }) else { return [trimmed] }
        return parts
    }

    /// A title as sorted: "The" or "A" at its start left out ("The Four Loves" by F).
    static func sortTitle(_ title: String) -> String {
        for article in ["The ", "A ", "An "] where title.hasPrefix(article) { return String(title.dropFirst(article.count)) }
        return title
    }

    // MARK: Kinds, names and editions (shared/library-kinds.json)

    struct Kinds {
        /// A work whose source puts it in the wrong kind, by key.
        var kinds: [String: Kind] = [:]
        /// A work's author when its source spells it short or adds a compiler.
        var authors: [String: String] = [:]
        /// An author as a source writes it short (a vault folder's "Keller") → the full form.
        var names: [String: String] = [:]
        /// The copies that are one work, the work's own key first (beyond his vault's copies of
        /// classic books, which are found by title and author).
        var editions: [[String]] = []

        /// The author as the Library shows it: the work's own, else the full form of a short one.
        func author(key: String, _ written: String) -> String {
            if let own = authors[key] { return own }
            return names[written.trimmingCharacters(in: .whitespaces)] ?? written
        }

        static func load(_ data: Data?) -> Kinds {
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Kinds() }
            var out = Kinds()
            for (key, value) in json["kinds"] as? [String: String] ?? [:] { if let kind = Kind(file: value) { out.kinds[key] = kind } }
            out.authors = json["authors"] as? [String: String] ?? [:]
            out.names = json["names"] as? [String: String] ?? [:]
            out.editions = (json["editions"] as? [[String]] ?? []).filter { $0.count > 1 }
            return out
        }

        /// The app's copy, bundled from shared/.
        static let bundled: Kinds = load(Bundle.main.url(forResource: "library-kinds", withExtension: "json").flatMap { try? Data(contentsOf: $0) })
    }

    // MARK: Traditions (shared/library-traditions.json)

    struct Traditions {
        var list: [Tradition] = []
        var authors: [String: String] = [:]
        var works: [String: (tradition: String?, when: String?)] = [:]

        func name(_ id: String) -> String? { list.first { $0.id == id }?.name }

        /// The tradition for a work: its own entry, else its author's (by full name, then by surname).
        func tradition(key: String, author: String) -> String? {
            if let own = works[key]?.tradition { return own }
            if let found = authors[author] { return found }
            let trimmed = author.trimmingCharacters(in: .whitespaces)
            if let found = authors.first(where: { trimmed.localizedCaseInsensitiveContains($0.key) && $0.key.count > 3 })?.value { return found }
            return nil
        }

        static func load(_ data: Data?) -> Traditions {
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Traditions() }
            var out = Traditions()
            for row in json["traditions"] as? [[String: Any]] ?? [] {
                if let id = row["id"] as? String, let name = row["name"] as? String { out.list.append(Tradition(id: id, name: name)) }
            }
            out.authors = json["authors"] as? [String: String] ?? [:]
            for (key, value) in json["works"] as? [String: Any] ?? [:] {
                if let row = value as? [String: Any] {
                    out.works[key] = (row["tradition"] as? String, row["when"] as? String)
                } else if let id = value as? String {
                    out.works[key] = (id, nil)
                }
            }
            return out
        }

        /// The app's copy, bundled from shared/.
        static let bundled: Traditions = load(Bundle.main.url(forResource: "library-traditions", withExtension: "json").flatMap { try? Data(contentsOf: $0) })
    }

    // MARK: Building it

    /// The kinds of library source that fall under each kind. Commentaries come from the reading
    /// shelf (they open in the reader); the rest from the library's sources.
    static func kind(ofSource kind: String) -> Kind? {
        switch kind {
        case "translation", "septuagint", "apocrypha", "harmony": .bibles
        case "dictionary", "lexicon", "grammar", "topics", "senses", "parallels", "pictures", "maps", "atlas": .reference
        // The fathers by verse are comments on the verses (approach Fathers and Reformers).
        case "fathers": .commentaries
        case "creeds": .confessions
        case "devotional", "calendar": .devotionals
        case "hymns": .hymns
        default: nil  // commentaries (the shelf has them), the interlinear's alignment (not a work to read)
        }
    }

    /// Commentary groups that name an approach (the rest name a scope or a tradition).
    static let approaches = ["Preaching and exposition": "Preaching and exposition", "Greek New Testament": "On the Greek text",
                             "Fathers and Reformers": "Fathers and Reformers"]
    /// Commentaries' approaches, in the filter's order.
    static let approachNames = ["Verse by verse", "Preaching and exposition", "On the Greek text", "Fathers and Reformers"]

    static func build(shelf: ReadingShelf, library: OpenLibrary, facsimiles: Facsimiles, traditions: Traditions = .bundled,
                      kinds: Kinds = .bundled) -> [Work] {
        var works: [Work] = []
        func tradition(_ key: String, _ author: String) -> String? { traditions.tradition(key: key, author: author) }
        func when(_ key: String, _ fallback: String) -> String { traditions.works[key]?.when ?? fallback }

        // Classic books (books.sqlite3). Their groups ("Brethren writers", "Theology") are a tradition
        // and subjects mixed, so the Library doesn't show them (lane reshelving).
        let classics = shelf.classic.books()
        for b in classics where !OwnBooks.isOwn(b.id) {
            let id = Reading.BookID(kind: .classic, id: b.id)
            works.append(Work(id: id.resource, kind: .books, title: b.title, author: kinds.author(key: id.resource, b.author),
                              when: when(id.resource, b.written), tradition: tradition(id.resource, b.author),
                              size: b.sections == 1 ? "1 section" : "\(b.sections) sections", licence: b.licence, opens: .reader(id)))
        }
        // Books the person added (lane own-books): in Books, under Yours › Added by me. A copy of a
        // work already here (same title and author) is one of its editions, not a second row (decision 194).
        for b in classics where OwnBooks.isOwn(b.id) {
            let id = Reading.BookID(kind: .classic, id: b.id)
            if let i = works.firstIndex(where: { $0.kind == .books && same($0.title, b.title) && sameAuthor($0.author, b.author) }) {
                works[i].aliases.append(id.resource)
                works[i].addedByMe = true
                continue
            }
            var work = Work(id: id.resource, kind: .books, title: b.title, author: b.author, when: b.written, tradition: nil,
                            size: b.sections == 1 ? "1 section" : "\(b.sections) sections", licence: b.licence, opens: .reader(id))
            work.addedByMe = true
            works.append(work)
        }
        // His vault's books; one already a classic book shows once. A sermon collection isn't a work:
        // each of its sermons is (below; lane sermon-items).
        for info in shelf.books(.vault) where info.group != "Sermons in your vault" {
            if let i = works.firstIndex(where: { $0.kind == .books && isCopy(info, title: $0.title, author: $0.author) }) {
                works[i].alsoInVault = true
                // His notes, place and Finished on the vault's copy count for the one entry.
                works[i].aliases.append(info.id.resource)
                continue
            }
            let key = info.id.resource
            works.append(Work(id: key, kind: .books, title: info.title, author: kinds.author(key: key, info.author), when: when(key, ""),
                              tradition: tradition(key, info.author), fromVault: true, size: "\(info.pages) chapters", opens: .reader(info.id)))
        }
        // Every sermon its own work: his vault's, Spurgeon's (lane sermon-items) and SermonIndex's (lane content-sermonindex).
        for e in SermonItems.list(shelf: shelf, kinds: kinds) {
            let key = e.id, vault = e.page.book.kind == .vault
            works.append(Work(id: key, kind: .sermons, title: e.title, author: e.preacher, when: e.date,
                              tradition: tradition(key, e.preacher) ?? (vault ? "modern" : "c18-19"), fromVault: vault,
                              place: vault ? e.page.key : String(e.page.number), placeKind: vault ? "vault" : "sermon",
                              from: e.from, size: e.words > 0 ? "\(e.words.formatted()) words" : "", opens: .sermon(e.page)))
        }
        // Commentaries and study Bibles' notes.
        let groups = library.commentaryGroups
        for source in library.sources(kind: "commentary") {
            let id = Reading.BookID(kind: .commentary, id: source.id)
            let group = groups[source.id]?.name ?? ""
            let study = group == "Study notes"
            works.append(Work(id: id.resource, kind: study ? .studyBibles : .commentaries, title: source.name, author: kinds.author(key: id.resource, source.short),
                              when: when(id.resource, ""), tradition: tradition(id.resource, source.short),
                              approach: study ? nil : (approaches[group] ?? "Verse by verse"), wholeBible: group == "Whole Bible" || study,
                              licence: source.licence, opens: .reader(id)))
        }
        // The library's other sources.
        let readable = Set(library.readingChoices().map(\.id))
        for source in library.allSources() {
            guard let kind = kind(ofSource: source.kind) else { continue }
            let key = "source:" + source.id
            let opens: Opens
            switch source.kind {
            case "translation", "septuagint": opens = readable.contains(source.id) ? .bible(source.id) : .about(source.id)
            case "apocrypha": opens = .page(.otherBooks)
            case "harmony": opens = .page(.harmony(nil))
            case "grammar": opens = .page(.grammar(source.id))
            case "hymns": opens = .page(.hymns)
            case "pictures": opens = .page(.collection(source.id))
            case "maps": opens = .page(.pictures)
            // The routes are the journeys, not a picture collection (lane reader-fixes,
            // wol-walk-1020-ubs-routes-dead); the base map's layer says where it shows.
            case "atlas": opens = source.id == "ubs-routes" ? .page(.journeys) : .about(source.id)
            case "creeds": continue  // each confession is its own work, below
            default: opens = .about(source.id)
            }
            works.append(Work(id: key, kind: kind, title: source.kind == "apocrypha" ? "Books outside the 66" : source.name, author: source.short == source.name ? "" : source.short,
                              when: when(key, ""), tradition: tradition(key, source.short),
                              approach: source.kind == "fathers" ? "Fathers and Reformers" : nil, licence: source.licence, opens: opens))
        }
        // Each confession and catechism.
        for creed in library.creeds() {
            let key = "creed:" + creed.id
            works.append(Work(id: key, kind: .confessions, title: creed.title, author: "", when: creed.year,
                              tradition: tradition(key, "") ?? Self.creedTradition(creed.year),
                              size: "\(creed.items) items", opens: .page(.creed(creed.id, item: nil))))
        }
        // The scanned books.
        if facsimiles.isAvailable {
            for work in facsimiles.works() {
                let key = "facsimile:" + work.id
                works.append(Work(id: key, kind: .books, title: work.title, author: work.author, when: when(key, work.edition),
                                  tradition: tradition(key, work.author), size: "\(work.pages) pages · scanned", licence: work.licence,
                                  opens: .facsimile(work.id)))
            }
        }
        // His own writing in the vault (Mine): each research note, lesson, topic hub, reference and
        // verse note, opening its page. Keys "mine:<document>", never "vault:…" (a vault book's).
        if shelf.vault.isAvailable {
            shelf.vault.query("SELECT id, title, kind, date, path FROM documents WHERE grp='mine' ORDER BY kind, title") { r in
                let kindName = VaultData.kindNames[r.text(2)] ?? r.text(2)
                var work = Work(id: "mine:\(r.int(0))", kind: .mine, title: r.text(1), author: "", when: r.optionalText(3) ?? "",
                                tradition: nil, size: kindName, opens: .vault(r.int(0)))
                work.place = r.text(4)
                works.append(work)
            }
        }
        // Each work in its own kind where its source has it in the wrong one.
        for i in works.indices { if let kind = kinds.kinds[works[i].id] { works[i].kind = kind } }
        return withEditions(works, kinds: kinds)
    }

    /// The works that are copies of another (Faith's Checkbook's book, the Harmony's book) folded into
    /// it, and every work with copies given its Editions, itself first. His vault's copies of classic
    /// books are folded in already (above, by title and author).
    static func withEditions(_ works: [Work], kinds: Kinds) -> [Work] {
        var works = works
        var folded: [String: Work] = [:]
        for group in kinds.editions {
            guard let own = works.firstIndex(where: { $0.id == group[0] }) else { continue }
            for key in group.dropFirst() {
                guard let i = works.firstIndex(where: { $0.id == key }) else { continue }
                folded[key] = works[i]
                works[own].aliases.append(key)
                works.remove(at: i)
            }
        }
        for i in works.indices where !works[i].aliases.isEmpty {
            let work = works[i]
            works[i].editions = [Edition(id: work.id, name: editionName(work.id, of: work), opens: work.opens)]
                + work.aliases.compactMap { key in
                    if let copy = folded[key] { return Edition(id: key, name: editionName(key, of: work), opens: copy.opens) }
                    return Reading.BookID(resource: key).map { Edition(id: key, name: editionName(key, of: work), opens: .reader($0)) }
                }
        }
        return works
    }

    /// An edition's name in a work's Editions menu.
    static func editionName(_ key: String, of work: Work) -> String {
        if key.hasPrefix("vault:") { return "Your vault’s copy" }
        if key.hasPrefix("book:own-") { return "Your copy" }
        if key.hasPrefix("book:") { return key == work.id ? "Classic edition" : "Read as a book" }
        if key.hasPrefix("source:") { return work.kind == .devotionals ? "By the day" : work.kind == .bibles ? "Side by side" : work.kind.name }
        return work.kind.name
    }

    /// A confession's era by its year (they're Reformation and Puritan documents mostly).
    static func creedTradition(_ year: String) -> String? {
        guard let r = year.range(of: #"\d{3,4}"#, options: .regularExpression), let y = Int(year[r]) else { return nil }
        switch y {
        case ..<700: return "fathers"
        case 1500..<1600: return "reformation"
        case 1600..<1700: return "puritans"
        case 1700..<1900: return "c18-19"
        case 1900...: return "modern"
        default: return nil
        }
    }

    /// A vault book is a classic book's copy when they share a title (case and accents aside) and
    /// an author: one entry, one book (lane BOOK, W1-65).
    static func isCopy(_ info: Reading.BookInfo, title: String, author: String) -> Bool {
        same(title, info.title) && sameAuthor(author, info.author)
    }

    /// Each copy of a book that stands for another, by resource: the vault's copy → the classic book's
    /// (the catalog's `aliases`, worked out without building the catalog, for the reading lists).
    static func aliasMap(shelf: ReadingShelf) -> [String: String] {
        let classics = shelf.books(.classic)
        var map: [String: String] = [:]
        for info in shelf.books(.vault) where info.group != "Sermons in your vault" {
            if let classic = classics.first(where: { isCopy(info, title: $0.title, author: $0.author) }) { map[info.id.resource] = classic.id.resource }
        }
        for group in Kinds.bundled.editions { for key in group.dropFirst() { map[key] = group[0] } }
        return map
    }

    static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }

    /// "C. S. Lewis" and "Lewis" are one author; so are "George Müller" and "Muller" (accents aside,
    /// as `aliasMap` and the catalog's fold must agree whichever spelling each has).
    static func sameAuthor(_ a: String, _ b: String) -> Bool {
        let last = { (s: String) in
            s.split(whereSeparator: { !$0.isLetter }).last.map { String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) } ?? ""
        }
        return !a.isEmpty && !b.isEmpty && last(a) == last(b)
    }

    // MARK: Filtering

    enum Status: String, CaseIterable, Identifiable {
        case upNext, reading, finished, notStarted, withNotes, inVault, addedByMe
        var id: String { rawValue }
        var name: String {
            switch self {
            case .upNext: "Up next"
            case .inVault: "In my vault"
            case .addedByMe: "Added by me"
            case .reading: "Reading"
            case .finished: "Finished"
            case .notStarted: "Not started"
            case .withNotes: "With my notes"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case recent, title, author, written
        var id: String { rawValue }
        var name: String {
            switch self {
            case .recent: "Recently opened"
            case .title: "Title"
            case .author: "Author"
            case .written: "When written"
            }
        }
    }

    /// What's chosen on the Library page.
    struct Filter: Equatable {
        var kind: Kind?
        var tradition: String?
        /// About: an area of the library's subjects, then one subject (Subjects.swift ids); the
        /// area's subjects, set with it.
        var area: String?
        var areaSubjects: Set<String> = []
        var about: String?
        var approach: String?
        var status: Status?
        /// One writer's works (Authors…), by the name as the Library shows it.
        var author: String?
        /// What a commentary covers (lane library-fixes, W1-27): one choice, never two at once. Whole
        /// Bible reads the works' own kind; the others narrow by `covering`, the sources with notes there.
        var covers: Covers = .any
        var wholeBible: Bool { covers == .wholeBible }
        /// Works with something on this passage: commentaries, classic books, sermons, the vault's
        /// collections (their ids, as Work.id).
        var covering: Set<String>?
        var text = ""
        /// Sermons from one source (lane sermon-items): Gospel in Life's, Spurgeon's.
        var from: String?

        var isEmpty: Bool {
            kind == nil && tradition == nil && area == nil && about == nil && approach == nil && status == nil && author == nil && covers == .any
                && from == nil
                && covering == nil && text.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// Covers' choices: any, the whole Bible, a testament ("OT", "NT"), a book, a chapter ("Romans 8").
    enum Covers: Hashable {
        case any, wholeBible, testament(String), book(String), chapter(book: String, chapter: Int)

        var name: String {
            switch self {
            case .any: "Any"
            case .wholeBible: "Whole Bible"
            case .testament(let t): t == "OT" ? "Old Testament" : "New Testament"
            case .book(let b): "Has \(b == "Psalms" ? "the Psalms" : b)"
            case .chapter(let b, let c): "Has \(b == "Psalms" ? "Psalm" : b) \(c)"
            }
        }
    }

    /// What the page knows of his reading: places (opened, finished) and books with his notes.
    struct ReadingState {
        var opened: [String: Date] = [:]
        var finished: Set<String> = []
        var withNotes: Set<String> = []
        /// The works on Up next (their work ids), and when each went on.
        var upNext: [String: Date] = [:]
        /// Newest reading place per book resource, populated in `catalogReading()` so cover progress
        /// bars never issue N+1 SwiftData fetches per card.
        var places: [String: ReadingPlace] = [:]

        /// A work's state counts its other sources too (the same book in his vault; Codex, 2026-10-18).
        func opened(_ w: Work) -> Date? { ([w.id] + w.aliases).compactMap { opened[$0] }.max() }
        func isFinished(_ w: Work) -> Bool { ([w.id] + w.aliases).contains(where: finished.contains) }
        func hasNotes(_ w: Work) -> Bool { ([w.id] + w.aliases).contains(where: withNotes.contains) }
        /// A sermon is being read while its source's place is on it (lane sermon-items).
        func isReading(_ w: Work) -> Bool { opened(w) != nil && !isFinished(w) && (w.book != nil || w.sermonPage != nil) }
        func isUpNext(_ w: Work) -> Bool { ([w.id] + w.aliases).contains { upNext[$0] != nil } }
        /// The copy he has written in (notes on it, or notes attached to it), for the copy a work opens.
        func writtenIn(_ w: Work) -> String? { w.editions.map(\.id).first(where: withNotes.contains) }
    }

    /// What filters, in words (W1-27): the Library heading's line at every width ("Commentaries ·
    /// Puritans · Has Romans 8 · “grace”"). The tradition's and subject's names are passed in.
    static func summary(_ f: Filter, tradition: String?, about: String?) -> String {
        var parts: [String] = []
        if let kind = f.kind { parts.append(kind.name) }
        if let tradition { parts.append(tradition) }
        if let about { parts.append("About \(about.lowercased())") }
        if let a = f.approach { parts.append(a) }
        if let author = f.author { parts.append("By \(author)") }
        if let from = f.from { parts.append("From \(from)") }
        if let status = f.status { parts.append(status.name) }
        if f.covers != .any { parts.append(f.covers.name) }
        let words = f.text.trimmingCharacters(in: .whitespaces)
        if !words.isEmpty { parts.append("“\(words)”") }
        return parts.joined(separator: " · ")
    }

    static func terms(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).filter { !$0.isEmpty }
    }

    static func matches(_ work: Work, _ filter: Filter, reading: ReadingState) -> Bool {
        matches(work, filter, reading: reading, precomputedTerms: nil)
    }

    static func filtered(_ works: [Work], _ filter: Filter, reading: ReadingState) -> [Work] {
        let words = terms(filter.text)
        return works.filter { matches($0, filter, reading: reading, precomputedTerms: words) }
    }

    private static func matches(_ work: Work, _ filter: Filter, reading: ReadingState, precomputedTerms: [String]?) -> Bool {
        if let kind = filter.kind, work.kind != kind { return false }
        if let t = filter.tradition, work.tradition != t { return false }
        if let s = filter.about, work.about[s] == nil { return false }
        if filter.area != nil, filter.about == nil, !work.about.keys.contains(where: filter.areaSubjects.contains) { return false }
        if let a = filter.approach, work.approach != a { return false }
        if let author = filter.author, !work.authors.contains(author) { return false }
        if let from = filter.from, work.from != from { return false }
        if filter.wholeBible, !work.wholeBible { return false }
        if let covering = filter.covering, !(covering.contains(work.id) || work.aliases.contains(where: covering.contains)) { return false }
        if let status = filter.status {
            switch status {
            case .reading: if reading.opened(work) == nil || reading.isFinished(work) { return false }
            case .finished: if !reading.isFinished(work) { return false }
            case .notStarted: if reading.opened(work) != nil || reading.isFinished(work) { return false }
            case .withNotes: if !reading.hasNotes(work) { return false }
            case .upNext: if !reading.isUpNext(work) { return false }
            // His vault's books and sermon collections (what From my vault showed).
            case .inVault: if !(work.fromVault || work.alsoInVault) || work.kind == .mine { return false }
            case .addedByMe: if !work.addedByMe { return false }
            }
        }
        let words = precomputedTerms ?? terms(filter.text)
        if !words.isEmpty, !work.matchesSearchTerms(words) { return false }
        return true
    }

    /// Fast case/diacritic-insensitive substring test where `foldedNeedle` is already folded.
    /// Zero-allocation UTF-8 scan for ASCII needles (treating UTF-8 General Punctuation `U+2000..U+207F`
    /// such as curly quotes `‘’“”` and dashes `–—` as non-matching rather than bailing to ICU);
    /// falls back to exact ICU `.folding` only when real diacritics/non-ASCII letters appear.
    static func containsFolded(_ haystack: String, _ foldedNeedle: String) -> Bool {
        guard !foldedNeedle.isEmpty else { return true }
        guard !haystack.isEmpty else { return false }
        var hay = haystack
        var ndl = foldedNeedle
        let asciiResult: Bool? = hay.withUTF8 { hBuf in
            ndl.withUTF8 { nBuf in
                let hLen = hBuf.count, nLen = nBuf.count
                for i in 0..<nLen where nBuf[i] >= 128 { return nil }
                var idx = 0
                while idx < hLen {
                    let b = hBuf[idx]
                    if b >= 128 {
                        // General Punctuation U+2000..U+207F (0xE2 0x80..0x81 0x80..0xBF): curly quotes, dashes, ellipsis.
                        if b == 0xE2, idx + 2 < hLen, hBuf[idx + 1] == 0x80 || hBuf[idx + 1] == 0x81 {
                            idx += 3
                            continue
                        }
                        return nil
                    }
                    idx += 1
                }
                guard nLen <= hLen else { return false }
                let first = nBuf[0]
                let limit = hLen - nLen
                var i = 0
                while i <= limit {
                    var hb = hBuf[i]
                    if hb >= 65 && hb <= 90 { hb &+= 32 }
                    if hb == first {
                        var j = 1
                        while j < nLen {
                            var b = hBuf[i + j]
                            if b >= 65 && b <= 90 { b &+= 32 }
                            if b != nBuf[j] { break }
                            j += 1
                        }
                        if j == nLen { return true }
                    }
                    i += 1
                }
                return false
            }
        }
        if let asciiResult { return asciiResult }
        return haystack.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(foldedNeedle)
    }

    /// Fast prefix check matching `haystack.folding(.caseInsensitive + .diacriticInsensitive).hasPrefix(foldedNeedle)`.
    static func hasPrefixFolded(_ haystack: String, _ foldedNeedle: String) -> Bool {
        guard !foldedNeedle.isEmpty else { return true }
        var hay = haystack, ndl = foldedNeedle
        let asciiResult: Bool? = hay.withUTF8 { hBuf in
            ndl.withUTF8 { nBuf in
                let nLen = nBuf.count
                guard nLen <= hBuf.count else { return false }
                for i in 0..<nLen {
                    let nb = nBuf[i], hb0 = hBuf[i]
                    if nb >= 128 || hb0 >= 128 { return nil }
                    var hb = hb0
                    if hb >= 65 && hb <= 90 { hb &+= 32 }
                    if hb != nb { return false }
                }
                return true
            }
        }
        if let asciiResult { return asciiResult }
        return haystack.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).hasPrefix(foldedNeedle)
    }

    /// `startHere`: Start here's works, in slot order (`StartHere.picks`), for a new study (lane
    /// w1-library): Recently opened lists those not yet opened right after what has been opened, so
    /// a new study doesn't start with "Books outside the 66". Empty (the default) changes nothing.
    static func sorted(_ works: [Work], by sort: Sort, reading: ReadingState, startHere: [String] = []) -> [Work] {
        switch sort {
        case .recent:
            // Opened ones, latest first; then Start here's (a new study's); then the rest by kind
            // (Bibles first), in the library's own order within each.
            let order = Dictionary(uniqueKeysWithValues: Kind.allCases.enumerated().map { ($1, $0) })
            let first = Dictionary(startHere.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            var opened: [(Work, Date)] = []
            var picked: [(Work, Int)] = []
            var rest: [(Work, Int, Int)] = []
            opened.reserveCapacity(16)
            rest.reserveCapacity(works.count)
            for (offset, w) in works.enumerated() {
                if let when = reading.opened(w) {
                    opened.append((w, when))
                } else if let slot = first[w.id] {
                    picked.append((w, slot))
                } else {
                    rest.append((w, order[w.kind] ?? 0, offset))
                }
            }
            opened.sort { $0.1 > $1.1 }
            picked.sort { $0.1 < $1.1 }
            rest.sort { ($0.1, $0.2) < ($1.1, $1.2) }
            return opened.map(\.0) + picked.map(\.0) + rest.map(\.0)
        case .title:
            let keyed = works.map { (work: $0, title: sortTitle($0.title)) }
            return keyed.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map(\.work)
        case .author:
            let keyed = works.map { (work: $0, surname: $0.authors.first.map(surname) ?? "~", title: sortTitle($0.title)) }
            return keyed.sorted { ($0.surname, $0.title) < ($1.surname, $1.title) }.map(\.work)
        case .written:
            let keyed = works.map { (work: $0, year: $0.year ?? 9999) }
            return keyed.sorted { ($0.year, $0.work.title) < ($1.year, $1.work.title) }.map(\.work)
        }
    }

    static func surname(_ author: String) -> String {
        author.split(whereSeparator: { !$0.isLetter && $0 != "’" && $0 != "'" }).last.map { String($0).lowercased() } ?? author.lowercased()
    }

    /// The kinds' order for rows of works: his own writing first when asked (Works About It), else as listed.
    static func kindOrder(mineFirst: Bool) -> [Kind] {
        mineFirst ? [.mine] + Kind.allCases.filter { $0 != .mine } : Kind.allCases
    }

    /// Every writer, with how many works (the Authors list), by surname.
    static func authorCounts(_ works: [Work]) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for w in works where w.kind != .mine { for a in w.authors { counts[a, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { (surname($0.name), $0.name) < (surname($1.name), $1.name) }
    }

    // MARK: Sermons (lane sermon-items)

    /// Where sermons come from, with how many each has and its preacher when one preached them all.
    struct SermonSource: Identifiable, Hashable {
        var name: String
        var preacher: String
        var count: Int
        /// Its reader book (Continue: where he is in it).
        var book: Reading.BookID
        var id: String { "from:" + name }
    }

    /// The sources of the sermons given, in the order first met (his vault's by name, then Spurgeon's).
    static func sermonSources(_ works: [Work]) -> [SermonSource] {
        var order: [String] = [], counts: [String: Int] = [:], preachers: [String: Set<String>] = [:], books: [String: Reading.BookID] = [:]
        for w in works {
            guard let from = w.from, let page = w.sermonPage else { continue }
            if counts[from] == nil { order.append(from); books[from] = page.book }
            counts[from, default: 0] += 1
            preachers[from, default: []].insert(w.author)
        }
        return order.map { name in
            let all = preachers[name] ?? []
            return SermonSource(name: name, preacher: all.count == 1 ? all.first ?? "" : "", count: counts[name] ?? 0, book: books[name]!)
        }
    }

    /// Single sermons folded into one card for each source, where other kinds show beside them (the
    /// sermons listed one by one only in the Sermons kind, from a source, or for words or a passage):
    /// each card stands where its source's first sermon stood.
    static func foldingSermons(_ works: [Work]) -> [Work] {
        let sources = Dictionary(uniqueKeysWithValues: sermonSources(works).map { ($0.name, $0) })
        var placed: Set<String> = []
        var out: [Work] = []
        for w in works {
            guard let from = w.from, w.sermonPage != nil, let source = sources[from] else { out.append(w); continue }
            guard placed.insert(from).inserted else { continue }
            out.append(Work(id: source.id, kind: .sermons, title: source.name, author: source.preacher, when: "", tradition: w.tradition,
                            from: source.name, size: "\(source.count.formatted()) sermons", opens: .from(source.name),
                            coverImage: w.coverImage))
        }
        return out
    }

    /// Whether a filter lists sermons one by one: the Sermons kind or a source chosen, words or a
    /// passage looked for, or a short list of his own (Up next, Reading, Finished, With my notes).
    static func listsSermons(_ f: Filter) -> Bool {
        if f.kind == .sermons || f.from != nil || f.covering != nil || !f.text.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        switch f.status {
        case .upNext?, .reading?, .finished?, .withNotes?: return true
        default: return false
        }
    }

    /// How many works of each kind there are (the facets' counts).
    static func counts(_ works: [Work]) -> [Kind: Int] {
        var counts: [Kind: Int] = [:]
        for w in works { counts[w.kind, default: 0] += 1 }
        return counts
    }
}
