import Foundation

/// Scope for Ask My Notes & Library (Wave 2 Research Mode, Decision 210).
enum AskScope: String, CaseIterable, Identifiable, Codable, Sendable {
    case notesOnly
    case notesAndLibrary
    case libraryOnly

    var id: String { rawValue }
    var title: String {
        switch self {
        case .notesOnly: "My Notes"
        case .notesAndLibrary: "Notes + Library"
        case .libraryOnly: "Library"
        }
    }
    var includesNotes: Bool { self == .notesOnly || self == .notesAndLibrary }
    var includesLibrary: Bool { self == .notesAndLibrary || self == .libraryOnly }
}

/// Which library shelves Research Mode searches (persisted per device in `AppModel.viewDefaults`).
struct AskLibraryFilter: Equatable, Codable, Sendable {
    var commentaries = true
    var books = true
    var sermons = true
    var vault = true
    var confessions = true

    var hasAny: Bool { commentaries || books || sermons || vault || confessions }

    static let storageKey = "ask.libraryFilter"
}

/// Hybrid retrieval over the author's personal study AND chosen offline library works (commentaries,
/// classic books, Spurgeon's sermons, Obsidian vault, confessions/dictionaries) for Research Mode.
/// All SQLite reference queries run off the main actor on a worker task, bounded before materialization,
/// and every excerpt is strictly bounded (`<= 420` chars).
@MainActor
final class AskLibrarySearch: AskSearching {
    let model: AppModel
    let scope: AskScope
    let filter: AskLibraryFilter
    let most: Int
    private let notesSearch: StudyNotesSearch

    init(model: AppModel, scope: AskScope, filter: AskLibraryFilter = AskLibraryFilter(),
         byMeaning: Bool = Meaning.available, most: Int = 10) {
        self.model = model
        self.scope = scope
        self.filter = filter
        self.most = most
        self.notesSearch = StudyNotesSearch(model: model, byMeaning: byMeaning, most: scope == .notesOnly ? most : max(4, most / 2))
    }

    func search(_ query: String) async -> [AskHit] {
        if scope == .notesOnly {
            return await notesSearch.search(query)
        }
        var hits: [AskHit] = []
        if scope.includesNotes {
            hits += await notesSearch.search(query)
        }
        if scope.includesLibrary, filter.hasAny {
            let libraryBudget = max(4, most - min(hits.count, most / 2))
            let libraryHits = await searchLibrary(query, limit: libraryBudget)
            hits += libraryHits
        }
        var seen = Set<AskSource.Target>()
        var out: [AskHit] = []
        for hit in hits where seen.insert(hit.target).inserted {
            out.append(hit)
            if out.count >= most { break }
        }
        return out
    }

    /// Plain value snapshot of a parsed passage query so worker retrieval never touches `@MainActor`.
    struct PassageSpec: Sendable {
        var book: String
        var chapter: Int
        var start: Int
        var end: Int
    }

    private func searchLibrary(_ query: String, limit: Int) async -> [AskHit] {
        let terms = AskRetrieval.terms(query, isPassage: { [model] in model.passageQuery($0) != nil })
        let passage: PassageSpec? = terms.compactMap { model.passageQuery($0) }.first.map { p in
            let ch = p.chapters?.lowerBound ?? 1
            let s = p.verses?.lowerBound ?? p.firstVerse ?? 1
            let e = p.verses?.upperBound ?? p.lastVerse ?? s
            return PassageSpec(book: p.book, chapter: ch, start: s, end: e)
        }
        // Extract non-passage keywords (stripping shelf meta-words like "books", "sermons", "library")
        // so natural-language questions ("What do my books say about assurance?") match cleanly.
        let shelfFiller: Set<String> = [
            "book", "books", "sermon", "sermons", "commentary", "commentaries",
            "library", "note", "notes", "vault", "confession", "confessions", "dictionary", "dictionaries",
        ]
        let rawKeywords = terms.filter { model.passageQuery($0) == nil }
        let filteredKeywords = rawKeywords.filter { !shelfFiller.contains($0.lowercased()) }
        let keywordTerms = filteredKeywords.isEmpty ? rawKeywords : filteredKeywords
        let searchPhrase = keywordTerms.isEmpty ? query : keywordTerms.joined(separator: " ")

        let openLibrary = model.openLibrary
        let classicBooks = model.classicBooks
        let sermons = model.sermons
        let vault = model.vault
        let filter = self.filter

        // Run all lexical & passage SQLite queries off the main actor.
        var out = await Task.detached(priority: .userInitiated) {
            Self.retrieveLexical(
                query: query,
                searchPhrase: searchPhrase,
                keywordTerms: keywordTerms,
                passage: passage,
                filter: filter,
                openLibrary: openLibrary,
                classicBooks: classicBooks,
                sermons: sermons,
                vault: vault
            )
        }.value

        // On-device Search by Meaning supplement when FTS/passage results are sparse.
        if out.count < limit, Meaning.available, Meaning.hasVectors, query.count >= 4 {
            var kinds = Set<String>()
            if filter.books { kinds.insert("section") }
            if filter.sermons { kinds.insert("sermondoc") }
            if filter.confessions { kinds.insert("article"); kinds.insert("creed") }
            if !kinds.isEmpty, let ranked = try? await model.meaningRank(query, kinds: kinds, limit: 6) {
                let semanticHits = await Task.detached(priority: .userInitiated) {
                    Self.resolveSemantic(
                        ranked: ranked,
                        searchPhrase: searchPhrase,
                        filter: filter,
                        openLibrary: openLibrary,
                        classicBooks: classicBooks,
                        sermons: sermons
                    )
                }.value
                out += semanticHits
            }
        }

        return Array(out.prefix(limit))
    }

    // MARK: - Off-main-actor SQLite retrieval

    nonisolated static func retrieveLexical(
        query: String,
        searchPhrase: String,
        keywordTerms: [String],
        passage: PassageSpec?,
        filter: AskLibraryFilter,
        openLibrary: OpenLibrary,
        classicBooks: Books,
        sermons: Sermons,
        vault: VaultData
    ) -> [AskHit] {
        var out: [AskHit] = []

        // 1. Commentaries on a named passage (diverse authors for agree/differ comparison).
        if filter.commentaries, let p = passage {
            let commentaries = openLibrary.commentaries(book: p.book, chapter: p.chapter, start: p.start, end: p.end)
            for comm in commentaries.prefix(5) {
                let body = comm.comments.map { $0.text }.joined(separator: " ")
                let raw = body.isEmpty ? (comm.overview ?? "") : body
                let excerpt = AskRetrieval.excerpt(raw, most: 420)
                guard !excerpt.isEmpty else { continue }
                let verse = comm.comments.first?.verse ?? p.start
                out.append(AskHit(
                    target: .commentary(sourceID: comm.source.id, book: p.book, chapter: p.chapter, verse: verse),
                    kind: "Commentary",
                    heading: "\(comm.source.name) · \(p.book) \(p.chapter):\(verse)",
                    detail: comm.source.short,
                    text: excerpt
                ))
            }
        }

        // 2. Confessions & dictionaries on a passage or extracted keywords.
        if filter.confessions {
            if let p = passage {
                for item in openLibrary.confessions(book: p.book, chapter: p.chapter, start: p.start, end: p.end).prefix(2) {
                    let excerpt = AskRetrieval.excerpt((item.question.isEmpty ? "" : item.question + " ") + item.text, most: 380)
                    guard !excerpt.isEmpty else { continue }
                    out.append(AskHit(
                        target: .confession(creed: item.creed, ord: item.ord),
                        kind: "Confession",
                        heading: "\(item.document) \(item.label)",
                        detail: item.year,
                        text: excerpt
                    ))
                }
            } else {
                var articles = openLibrary.findArticles(searchPhrase, limit: 2)
                if articles.isEmpty {
                    for term in keywordTerms where articles.count < 2 {
                        for a in openLibrary.findArticles(term, limit: 2) where !articles.contains(where: { $0.id == a.id }) {
                            articles.append(a)
                            if articles.count >= 2 { break }
                        }
                    }
                }
                for article in articles.prefix(2) {
                    let snippet = openLibrary.snippet(article.id, size: 360)
                    let excerpt = AskRetrieval.excerpt(snippet.isEmpty ? article.title : snippet, most: 380)
                    out.append(AskHit(
                        target: .article(article.id),
                        kind: "Dictionary",
                        heading: article.title,
                        detail: article.source,
                        text: excerpt
                    ))
                }
            }
        }

        // 3. Classic books (extracted search terms + individual keyword fallback so natural-language questions match).
        if filter.books {
            var bookHits = classicBooks.search(searchPhrase, limit: 3)
            if bookHits.isEmpty {
                for term in keywordTerms where bookHits.count < 3 {
                    for hit in classicBooks.search(term, limit: 2)
                    where !bookHits.contains(where: { $0.book.id == hit.book.id && $0.section.order == hit.section.order }) {
                        bookHits.append(hit)
                        if bookHits.count >= 3 { break }
                    }
                }
            }
            for item in bookHits.prefix(2) {
                let excerpt = AskRetrieval.excerpt(item.snippet, most: 380)
                guard !excerpt.isEmpty else { continue }
                out.append(AskHit(
                    target: .classicSection(book: item.book.id, ord: item.section.order),
                    kind: "Book",
                    heading: "\(item.book.title) · \(item.section.title)",
                    detail: item.book.author,
                    text: excerpt
                ))
            }
        }

        // 4. Spurgeon's sermons (bounded SQLite queries + real exposition body excerpts).
        if filter.sermons {
            var added = 0
            if let p = passage, let onP = sermons.forPassage(book: p.book, chapter: p.chapter, start: p.start, end: p.end, quotingLimit: 0) {
                for card in onP.texts.prefix(2) {
                    // Fetch actual sermon body discussion rather than only the opening Scripture verse quote.
                    let (bodyText, atPara) = sermonBodyExcerpt(sermons: sermons, id: card.id, matching: searchPhrase)
                    let raw = bodyText ?? card.snippet ?? card.texts
                    let excerpt = AskRetrieval.excerpt(raw, most: 400)
                    guard !excerpt.isEmpty else { continue }
                    out.append(AskHit(
                        target: .sermon(id: card.id, at: atPara ?? card.at),
                        kind: "Sermon",
                        heading: "\(card.title) (\(card.label))",
                        detail: card.preacher,
                        text: excerpt
                    ))
                    added += 1
                }
            }
            if added == 0 {
                // Bounded SQLite FTS5 query (LIMIT 2 per rung — never materializes or sorts all matches).
                let rungs = SermonSearch.ladder(searchPhrase)
                var seenIDs = Set<Int>()
                outer: for rung in rungs {
                    for (card, blocks) in sermons.cards(matching: rung.match, limit: 3) {
                        guard seenIDs.insert(card.id).inserted else { continue }
                        let plains = blocks.map(\.plain)
                        let closest = SermonSearch.closest(in: plains, to: searchPhrase)
                        let raw = closest?.excerpt ?? plains.dropFirst().first(where: { $0.count > 40 }) ?? card.texts
                        let excerpt = AskRetrieval.excerpt(raw, most: 400)
                        guard !excerpt.isEmpty else { continue }
                        out.append(AskHit(
                            target: .sermon(id: card.id, at: closest?.paragraph),
                            kind: "Sermon",
                            heading: "\(card.title) (\(card.label))",
                            detail: card.preacher,
                            text: excerpt
                        ))
                        added += 1
                        if added >= 2 { break outer }
                    }
                }
            }
        }

        // 5. Obsidian vault documents (extracted keywords with fallback).
        if filter.vault {
            var cards = vault.search(searchPhrase, most: 2)
            if cards.isEmpty {
                for term in keywordTerms where cards.count < 2 {
                    for c in vault.search(term, most: 2) where !cards.contains(where: { $0.id == c.id }) {
                        cards.append(c)
                        if cards.count >= 2 { break }
                    }
                }
            }
            for card in cards.prefix(2) {
                let raw = card.excerpt.isEmpty ? card.title : card.excerpt
                let excerpt = AskRetrieval.excerpt(raw, most: 380)
                guard !excerpt.isEmpty else { continue }
                out.append(AskHit(
                    target: .vaultDoc(id: card.id, at: card.at),
                    kind: "Vault",
                    heading: card.title,
                    detail: card.group,
                    text: excerpt
                ))
            }
        }

        return out
    }

    nonisolated static func resolveSemantic(
        ranked: [String: [(score: Float, ident: String)]],
        searchPhrase: String,
        filter: AskLibraryFilter,
        openLibrary: OpenLibrary,
        classicBooks: Books,
        sermons: Sermons
    ) -> [AskHit] {
        var out: [AskHit] = []

        if filter.books, let sections = ranked["section"] {
            for item in sections.filter({ $0.score >= Meaning.close }).prefix(2) {
                let parts = item.ident.split(separator: "|")
                guard parts.count == 2, let ord = Int(parts[1]) else { continue }
                let bookID = String(parts[0])
                guard let found = classicBooks.sectionExcerpt(book: bookID, ord: ord, matching: searchPhrase, maxChars: 400) else { continue }
                let workTitle = classicBooks.book(bookID)?.title ?? bookID
                out.append(AskHit(
                    target: .classicSection(book: bookID, ord: ord),
                    kind: "Book",
                    heading: "\(workTitle) · \(found.title)",
                    detail: "By meaning",
                    text: found.excerpt
                ))
            }
        }

        if filter.sermons, let docs = ranked["sermondoc"] {
            for card in sermons.byDocumentMeaning(docs.filter { $0.score >= Meaning.close }, most: 2) {
                let (bodyText, atPara) = sermonBodyExcerpt(sermons: sermons, id: card.id, matching: searchPhrase)
                let raw = bodyText ?? card.snippet ?? card.texts
                let excerpt = AskRetrieval.excerpt(raw, most: 400)
                guard !excerpt.isEmpty else { continue }
                out.append(AskHit(
                    target: .sermon(id: card.id, at: atPara ?? card.at),
                    kind: "Sermon",
                    heading: "\(card.title) (\(card.label))",
                    detail: card.preacher,
                    text: excerpt
                ))
            }
        }

        if filter.confessions {
            if let articles = ranked["article"] {
                for item in articles.filter({ $0.score >= Meaning.close }).prefix(2) {
                    guard let id = Int(item.ident), let article = openLibrary.article(id) else { continue }
                    let snippet = openLibrary.snippet(id, size: 380)
                    let excerpt = AskRetrieval.excerpt(snippet.isEmpty ? article.text : snippet, most: 380)
                    guard !excerpt.isEmpty else { continue }
                    out.append(AskHit(
                        target: .article(id),
                        kind: "Dictionary",
                        heading: article.row.title,
                        detail: article.source?.name ?? OpenLibrary.dictionaryName(article.row.source),
                        text: excerpt
                    ))
                }
            }
            if let creeds = ranked["creed"] {
                for item in creeds.filter({ $0.score >= Meaning.close }).prefix(2) {
                    let parts = item.ident.split(separator: "|")
                    guard parts.count == 2, let ord = Int(parts[1]) else { continue }
                    let creedID = String(parts[0])
                    guard let entry = openLibrary.creedItem(creed: creedID, ord: ord) else { continue }
                    let raw = (entry.question.isEmpty ? "" : entry.question + " ") + entry.text
                    let excerpt = AskRetrieval.excerpt(raw, most: 380)
                    guard !excerpt.isEmpty else { continue }
                    out.append(AskHit(
                        target: .confession(creed: creedID, ord: ord),
                        kind: "Confession",
                        heading: "\(entry.document) \(entry.label)",
                        detail: entry.year,
                        text: excerpt
                    ))
                }
            }
        }

        return out
    }

    private nonisolated static func sermonBodyExcerpt(sermons: Sermons, id: Int, matching query: String) -> (String?, Int?) {
        guard let full = sermons.sermon(id) else { return (nil, nil) }
        let plains = full.blocks.map(\.plain)
        guard !plains.isEmpty else { return (nil, nil) }
        if !query.isEmpty, let match = SermonSearch.closest(in: plains, to: query), !match.excerpt.isEmpty {
            return (match.excerpt, match.paragraph)
        }
        // Skip opening scripture quotation/heading paragraphs when finding the preacher's exposition.
        for (idx, para) in plains.enumerated() {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 60 && trimmed != full.quote.trimmingCharacters(in: .whitespacesAndNewlines) {
                return (trimmed, idx)
            }
        }
        return (plains.first, 0)
    }
}
