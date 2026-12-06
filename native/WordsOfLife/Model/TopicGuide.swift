import Foundation

/// Topic Guide (server/guide.py; the web app's 0.20): one page for a theme ("assurance",
/// "forgiveness", "the Holy Spirit's work"). Your own notes first, then the key passages (verses
/// close in meaning, and those the topical indexes, Tyndale's theme articles and the confessions
/// list for it, ranked by how many agree, each with its reasons), the topics, articles, confession
/// sections, church fathers and your Obsidian vault on it. Meanings come from Ollama on the Mac
/// (Meaning.swift); without it, names and words alone, as on the web. The same thresholds and
/// order as the Python, so both apps find the same.
enum TopicGuide {
    static let limitPassages = 18
    static let close: Float = 0.3
    static let noteClose: Float = 0.38
    static let nearBest: Float = 0.07
    static let fair: Float = 0.5
    static let stop: Set<String> = Set("""
        about above after again against also among because been before being between both cannot could does doing
        during each from further have having here into itself more most myself once only other ought ourselves over same should
        some such than that their theirs them themselves then there these they this those through under until very were what
        when where which while whom will with would your yours yourself the and for are but not you all any can had her him his
        how its our out who god lord bible verse verses
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    static let sourceNames = ["nave": "Nave’s Topical Bible", "torrey": "Torrey’s New Topical Textbook",
                              "thompson": "Thompson Chain-Reference", "openbible": "OpenBible.info Topical Bible",
                              "tyndale-themes": "Tyndale Open Study Notes", "tyndale-profiles": "Tyndale Open Study Notes",
                              "tyndale-dictionary": "Tyndale Open Bible Dictionary", "isbe": "International Standard Bible Encyclopedia",
                              "smith": "Smith’s Bible Dictionary", "easton": "Easton’s Bible Dictionary",
                              "vine": "Vine’s Expository Dictionary", "ats": "American Tract Society Bible Dictionary",
                              "hitchcock": "Hitchcock’s Bible Names", "manser": "Manser’s Dictionary of Bible Themes"]

    struct Reason: Hashable {
        /// "topic", "article" or "creed": what opens when it's tapped.
        var kind: String
        var label: String
        var id: String
        var item: Int?
    }

    struct KeyPassage: Identifiable {
        var passage: OpenLibrary.Passage
        var closeness: Float?
        var reasons: [Reason]
        var value: Float
        var id: String { passage.id }
    }
    struct NoteHit: Identifiable {
        var uid: String
        var score: Float?
        /// "meaning", "words" or "passage" (a note on a key passage).
        var why: String
        var id: String { uid }
    }
    struct TopicHit: Identifiable {
        var row: OpenLibrary.TopicRow
        var key = ""
        var why: String
        var score: Float?
        var id: Int { row.id }
    }
    struct ArticleHit: Identifiable {
        var row: OpenLibrary.ArticleRow
        var key = ""
        var why: String
        var score: Float?
        var id: Int { row.id }
    }
    struct ConfessionHit: Identifiable {
        var item: OpenLibrary.ConfessionItem
        var score: Float?
        var id: String { item.id }
    }
    struct FatherHit: Identifiable {
        var entry: OpenLibrary.Father
        var passage: String
        var ref: OpenLibrary.Ref
        var id: Int { entry.id }
    }

    struct Result {
        var query: String
        var installed = true
        var meaning = true
        var reason: String?
        var notes: [NoteHit] = []
        var passages: [KeyPassage] = []
        var topics: [TopicHit] = []
        var articles: [ArticleHit] = []
        var confessions: [ConfessionHit] = []
        var fathers: [FatherHit] = []
        var hub: VaultData.Card?
        var documents: [VaultData.Card] = []
        var versesIndexed = false
        var libraryIndexed = false
        /// The library's subject the theme names (Subjects.swift), for In the library.
        var subject: Subjects.Subject?
        /// The classic books' sections closest in meaning ("book|ord"), when it names none.
        var sections: [(score: Float, ident: String)] = []
    }

    /// The theme's words that can name a topic or an article.
    static func words(_ query: String) -> [String] {
        query.matches(of: #/[A-Za-z][A-Za-z'’-]+/#).map { String($0.0) }.filter { $0.count >= 4 && !stop.contains($0.lowercased()) }
    }

    /// The matches within `nearBest` of the best one, none weaker than `floor`.
    static func nearBest(_ scored: [(score: Float, ident: String)], floor: Float = fair) -> [(score: Float, ident: String)] {
        guard let best = scored.first?.score else { return [] }
        return scored.filter { $0.score >= max(floor, best - nearBest) }
    }

    static func ftsQuery(_ query: String) -> String {
        words(query).map { $0.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }.map { "\"\($0)\"" }.joined(separator: " OR ")
    }

    static func clean(_ query: String) -> String? {
        let q = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (2...200).contains(q.count) ? q : nil
    }

    private static func hasTable(_ lib: OpenLibrary, _ name: String) -> Bool {
        var found = false
        lib.query("SELECT 1 FROM sqlite_master WHERE name=?", [name]) { _ in found = true }
        return found
    }

    // MARK: The guide

    @MainActor
    static func guide(_ text: String, model: AppModel) async -> Result? {
        guard let query = clean(text) else { return nil }
        #if DEBUG
        if Store.isScratch, ProcessInfo.processInfo.environment["WOL_GUIDE_QUERY_FIXTURE"] == "1" {
            let suffixes = query == "firsttheme" ? ["first", "common"] : ["common", "second"]
            return Result(query: query, meaning: false, notes: suffixes.map { NoteHit(uid: "qa-guide-" + $0, why: "words") })
        }
        #endif
        var out = Result(query: query)
        let lib = model.openLibrary
        guard lib.isAvailable else {
            out.installed = false
            return out
        }
        var ranked: [String: [(score: Float, ident: String)]] = [:]
        if Meaning.available {
            do {
                ranked = try await model.meaningRank(query, kinds: ["verse", "note", "topic", "article", "creed", "section"], limit: 200)
            } catch {
                out.meaning = false
                out.reason = error.localizedDescription
            }
        } else {
            out.meaning = false
            out.reason = "The meaning model comes from the Mac with the library"
        }
        out.versesIndexed = !(ranked["verse"] ?? []).isEmpty
        out.libraryIndexed = !(ranked["topic"] ?? []).isEmpty || !(ranked["article"] ?? []).isEmpty
        out.topics = pickTopics(lib, query, ranked["topic"] ?? [])
        out.articles = pickArticles(lib, query, ranked["article"] ?? [])
        out.confessions = pickConfessions(lib, ranked["creed"] ?? [], query: query)
        out.passages = keyPassages(model, ranked["verse"] ?? [], out.topics, out.articles, out.confessions)
        out.notes = yourNotes(model, ranked["note"] ?? [], out.passages, words: out.meaning ? nil : words(query))
        out.fathers = fathersOn(lib, Array(out.passages.prefix(4)))
        (out.hub, out.documents) = await forTheme(model.vault, query)
        out.subject = model.subjects.exactly(query)
        if out.subject == nil { out.sections = Array((ranked["section"] ?? []).filter { $0.score >= 0.4 }.prefix(30)) }
        return out
    }

    /// Topics named by the theme or one of its words, then those closest in meaning.
    static func pickTopics(_ lib: OpenLibrary, _ query: String, _ scored: [(score: Float, ident: String)], most: Int = 10) -> [TopicHit] {
        var found: [TopicHit] = [], seen = Set<Int>()
        var named = query.count >= 4 ? lib.findTopics(query, limit: 4) : []
        for w in words(query) {
            lib.query("""
                SELECT id,source,name,refs FROM topics WHERE name=? COLLATE NOCASE OR name LIKE ? OR name LIKE ? ORDER BY refs DESC LIMIT 2
                """, [w, "\(w) (%", "\(w), %"]) { named.append(OpenLibrary.TopicRow(id: $0.int(0), source: $0.text(1), name: $0.text(2), refs: $0.int(3))) }
        }
        for t in named where !seen.contains(t.id) && found.count < 6 {
            found.append(TopicHit(row: t, why: "name", score: nil))
            seen.insert(t.id)
        }
        let keys = lib.topicKeys()
        let ids = Dictionary(keys.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for hit in nearBest(scored) {
            if found.count >= most { break }
            guard let id = ids[hit.ident], !seen.contains(id) else { continue }
            lib.query("SELECT id,source,name,refs FROM topics WHERE id=?", [id]) { r in
                found.append(TopicHit(row: OpenLibrary.TopicRow(id: r.int(0), source: r.text(1), name: r.text(2), refs: r.int(3)),
                                      why: "meaning", score: hit.score))
                seen.insert(id)
            }
        }
        for i in found.indices {
            found[i].key = keys[found[i].row.id] ?? ""
            var headings: [String] = []
            lib.query("SELECT heading FROM topic_refs WHERE topic=? AND heading<>'' GROUP BY heading ORDER BY MIN(ord) LIMIT 3",
                      [found[i].row.id]) { headings.append($0.text(0)) }
            found[i].row.headings = headings
        }
        return found
    }

    static let articleOrder = ["tyndale-themes": 0, "tyndale-profiles": 1, "tyndale-dictionary": 2, "isbe": 3, "smith": 4]

    /// Theme articles and dictionary entries named by the theme or its words, then closest in
    /// meaning, then (a few, or all when meaning is off) by their words; Tyndale's first.
    static func pickArticles(_ lib: OpenLibrary, _ query: String, _ scored: [(score: Float, ident: String)], most: Int = 12) -> [ArticleHit] {
        var found: [ArticleHit] = [], seen = Set<Int>()
        var named = Array(lib.findArticles(query, exact: true).prefix(4))
        for w in words(query) { named += lib.findArticles(w, exact: true).prefix(3) }
        for a in named where !seen.contains(a.id) && found.count < 6 {
            found.append(ArticleHit(row: a, why: "name", score: nil))
            seen.insert(a.id)
        }
        for hit in nearBest(scored, floor: 0.52) {
            if found.count >= most { break }
            guard let bar = hit.ident.firstIndex(of: "|") else { continue }
            let source = String(hit.ident[..<bar]), key = String(hit.ident[hit.ident.index(after: bar)...])
            lib.query("SELECT id,source,title,refs FROM articles WHERE source=? AND key=?", [source, key]) { r in
                guard !seen.contains(r.int(0)) else { return }
                found.append(ArticleHit(row: OpenLibrary.ArticleRow(id: r.int(0), source: r.text(1), title: r.text(2), refs: r.int(3)),
                                        why: "meaning", score: hit.score))
                seen.insert(r.int(0))
            }
        }
        let match = ftsQuery(query)
        if !match.isEmpty && hasTable(lib, "articles_fts") {
            var extra = scored.isEmpty ? most : 3
            let said = words(query).map { $0.lowercased() }
            var rows: [(OpenLibrary.ArticleRow, String)] = []
            lib.query("""
                SELECT a.id,a.source,a.title,a.refs,a.text FROM articles_fts f JOIN articles a ON a.id=f.rowid
                WHERE articles_fts MATCH ? ORDER BY bm25(articles_fts, 10.0, 1.0) LIMIT 30
                """, [match]) { r in
                rows.append((OpenLibrary.ArticleRow(id: r.int(0), source: r.text(1), title: r.text(2), refs: r.int(3)), r.text(4)))
            }
            for (row, body) in rows {
                if extra <= 0 || found.count >= most { break }
                // The stemmer joins words that only look alike ("assurance" and Assur): keep articles using the word itself.
                let text = scored.isEmpty ? "\(row.title) \(body.prefix(3000))".lowercased() : row.title.lowercased()
                if !seen.contains(row.id), said.contains(where: { text.contains($0) }) {
                    found.append(ArticleHit(row: row, why: "words", score: nil))
                    seen.insert(row.id)
                    extra -= 1
                }
            }
        }
        for i in found.indices {
            found[i].row.snippet = lib.snippet(found[i].row.id, size: 180)
            lib.query("SELECT key FROM articles WHERE id=?", [found[i].row.id]) { found[i].key = $0.text(0) }
        }
        let order = ["name": 0, "meaning": 1, "words": 2]
        return OpenLibrary.stable(found) { (order[$0.why] ?? 3, articleOrder[$0.row.source] ?? 5, -($0.score ?? 1)) }
    }

    /// Confession sections closest in meaning to the theme, or by its words when meaning is off.
    static func pickConfessions(_ lib: OpenLibrary, _ scored: [(score: Float, ident: String)], most: Int = 6, query: String) -> [ConfessionHit] {
        var pairs: [(score: Float?, ident: String)] = nearBest(scored, floor: 0.5).map { (score: $0.score, ident: $0.ident) }
        let match = ftsQuery(query)
        if pairs.isEmpty && !match.isEmpty && hasTable(lib, "creeds_fts") {
            lib.query("SELECT creed,ord FROM creeds_fts WHERE creeds_fts MATCH ? ORDER BY bm25(creeds_fts) LIMIT ?", [match, most]) {
                pairs.append((score: nil, ident: "\($0.text(0))|\($0.int(1))"))
            }
        }
        var found: [ConfessionHit] = []
        for pair in pairs {
            if found.count >= most { break }
            let parts = pair.ident.split(separator: "|").map(String.init)
            guard parts.count == 2, let ord = Int(parts[1]) else { continue }
            lib.query("""
                SELECT c.id,c.title,c.year,i.ord,i.label,i.title,i.question,i.text FROM creed_items i JOIN creeds c ON c.id=i.creed
                WHERE i.creed=? AND i.ord=?
                """, [parts[0], ord]) { r in
                found.append(ConfessionHit(item: OpenLibrary.ConfessionItem(creed: r.text(0), document: r.text(1), year: r.text(2), ord: r.int(3),
                                                                             label: r.text(4), title: r.text(5), question: r.text(6), text: r.text(7)),
                                           score: pair.score))
            }
        }
        return found
    }

    /// Verses close in meaning and verses the guide's topics, theme articles and confessions list,
    /// each scored by its closeness plus a share for every source that agrees, then joined into
    /// passages where neighbours both made the cut.
    @MainActor
    static func keyPassages(_ model: AppModel, _ verses: [(score: Float, ident: String)], _ topics: [TopicHit],
                            _ articles: [ArticleHit], _ confessions: [ConfessionHit]) -> [KeyPassage] {
        struct Candidate { var score: Float = 0; var reasons: [Reason] = [] }
        var candidates: [String: Candidate] = [:], order: [String] = []
        func key(_ book: String, _ chapter: Int, _ verse: Int) -> String { "\(book)|\(chapter)|\(verse)" }
        func touch(_ k: String) { if candidates[k] == nil { candidates[k] = Candidate(); order.append(k) } }
        func add(_ book: String, _ chapter: Int, _ verse: Int, _ reason: Reason) {
            let k = key(book, chapter, verse)
            touch(k)
            if !candidates[k]!.reasons.contains(where: { $0.label == reason.label }) { candidates[k]!.reasons.append(reason) }
        }
        for hit in verses.prefix(200) {
            let parts = hit.ident.split(separator: "|")
            guard parts.count == 3, let c = Int(parts[1]), let v = Int(parts[2]) else { continue }
            let k = key(String(parts[0]), c, v)
            touch(k)
            candidates[k]!.score = hit.score
        }
        func spread(_ book: String, _ start: Int, _ finish: Int, _ reason: Reason) {
            let (c1, v1) = OpenLibrary.unposition(start), (c2, v2) = OpenLibrary.unposition(finish)
            guard c1 == c2, (0...5).contains(v2 - v1), max(1, v1) <= v2 else { return }
            for v in max(1, v1)...v2 { add(book, c1, v, reason) }
        }
        let lib = model.openLibrary
        for t in topics.prefix(6) {
            let name = ["nave": "Nave's", "torrey": "Torrey's"][t.row.source] ?? t.row.index
            lib.query("SELECT book,start,finish FROM topic_refs WHERE topic=?", [t.row.id]) {
                spread($0.text(0), $0.int(1), $0.int(2), Reason(kind: "topic", label: "\(name): \(t.row.name)", id: String(t.row.id)))
            }
        }
        for a in articles where ["tyndale-themes", "tyndale-profiles"].contains(a.row.source) {
            lib.query("SELECT book,start,finish FROM article_refs WHERE article=?", [a.row.id]) {
                spread($0.text(0), $0.int(1), $0.int(2), Reason(kind: "article", label: "Tyndale: \(a.row.title)", id: String(a.row.id)))
            }
        }
        for c in confessions.prefix(5) {
            let short = c.item.document.replacing(#/^The /#, with: "").replacingOccurrences(of: "Confession of Faith", with: "Confession")
            lib.query("SELECT book,start,finish FROM creed_proofs WHERE creed=? AND item=?", [c.item.creed, c.item.ord]) {
                spread($0.text(0), $0.int(1), $0.int(2), Reason(kind: "creed", label: "\(short) \(c.item.label)", id: c.item.creed, item: c.item.ord))
            }
        }
        func value(_ c: Candidate) -> Float { (c.score >= close ? c.score : 0) + 0.12 * Float(min(c.reasons.count, 4)) }
        // With meanings, a passage must be close in meaning or listed by several sources; without
        // them (Ollama off), the indexes' own passages are all there is, ranked by how many agree.
        let cut: Float = verses.isEmpty ? 0.1 : 0.42
        let ranked = OpenLibrary.stable(order.compactMap { k -> (Float, String)? in
            let v = value(candidates[k]!)
            return v > cut ? (v, k) : nil
        }) { -$0.0 }.prefix(limitPassages * 2)
        let chosen = Dictionary(ranked.map { ($0.1, $0.0) }, uniquingKeysWith: { a, _ in a })
        var passages: [KeyPassage] = [], used = Set<String>()
        for (v, k) in ranked {
            if used.contains(k) { continue }
            let parts = k.split(separator: "|")
            let book = String(parts[0]), chapter = Int(parts[1])!, verse = Int(parts[2])!
            var first = verse, last = verse
            while chosen[key(book, chapter, first - 1)] != nil && !used.contains(key(book, chapter, first - 1)) { first -= 1 }
            while chosen[key(book, chapter, last + 1)] != nil && !used.contains(key(book, chapter, last + 1)) { last += 1 }
            var reasons: [Reason] = [], best: Float = 0
            for n in first...last {
                let nk = key(book, chapter, n)
                used.insert(nk)
                let item = candidates[nk]!
                best = max(best, item.score)
                for r in item.reasons where !reasons.contains(where: { $0.label == r.label }) { reasons.append(r) }
            }
            let shown = model.passage(OpenLibrary.Ref(book: book, start: OpenLibrary.position(chapter, first), finish: OpenLibrary.position(chapter, last)), most: 6)
            guard !shown.verses.isEmpty else { continue }
            passages.append(KeyPassage(passage: shown, closeness: best >= close ? best : nil, reasons: reasons, value: v))
            if passages.count >= limitPassages { break }
        }
        return passages
    }

    /// Your notes close in meaning (or, with meaning off, those using every word of the theme),
    /// and any on the key passages.
    @MainActor
    static func yourNotes(_ model: AppModel, _ scored: [(score: Float, ident: String)], _ passages: [KeyPassage], most: Int = 8,
                          words: [String]? = nil) -> [NoteHit] {
        var found: [NoteHit] = [], seen = Set<String>()
        for hit in scored {
            if hit.score < noteClose || found.count >= most { break }
            found.append(NoteHit(uid: hit.ident, score: hit.score, why: "meaning"))
            seen.insert(hit.ident)
        }
        let live = model.actions.fetch(Note.self, #Predicate { $0.deletedAt == nil })
        if let words, !words.isEmpty {
            let newest = live.map { ($0, model.actions.current($0)) }.sorted { ($0.1?.createdAt ?? .distantPast) > ($1.1?.createdAt ?? .distantPast) }
            for (note, revision) in newest where found.count < most {
                let text = "\(revision?.body ?? "") \(note.quote)".lowercased()
                if words.allSatisfy({ text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: $0.lowercased()), options: .regularExpression) != nil }) {
                    found.append(NoteHit(uid: note.uid, score: nil, why: "words"))
                    seen.insert(note.uid)
                }
            }
        }
        for p in passages {
            for note in live where note.book == p.passage.ref.book && note.chapter == p.passage.chapter && note.start <= p.passage.end
                && note.end >= p.passage.start && !seen.contains(note.uid) && found.count < most + 4 {
                found.append(NoteHit(uid: note.uid, score: nil, why: "passage"))
                seen.insert(note.uid)
            }
        }
        return found.filter { model.actions.note($0.uid) != nil }
    }

    /// The oldest church-father excerpt on each of the first key passages.
    static func fathersOn(_ lib: OpenLibrary, _ passages: [KeyPassage]) -> [FatherHit] {
        passages.flatMap { p -> [FatherHit] in
            let found = lib.fathers(book: p.passage.ref.book, chapter: p.passage.chapter, start: p.passage.start, end: p.passage.end, limit: 1)
            return (found?.entries ?? []).map { e in
                var e = e
                if e.text.count > 2000 { e.text = String(e.text.prefix(2000)) + "…" }
                return FatherHit(entry: e, passage: p.passage.label,
                                 ref: OpenLibrary.Ref(book: p.passage.ref.book, start: OpenLibrary.position(p.passage.chapter, p.passage.start),
                                                      finish: OpenLibrary.position(p.passage.chapter, p.passage.end)))
            }
        }
    }

    /// Your topic hub named like the theme, and the vault documents that speak to it most: by
    /// meaning when the vault is indexed and the model runs, then by their words; your study notes,
    /// then sermons, then books (server/vault.py `for_theme`).
    static func forTheme(_ vault: VaultData, _ query: String, most: Int = 8) async -> (VaultData.Card?, [VaultData.Card]) {
        guard vault.isAvailable else { return (nil, []) }
        var close: [String: [VaultData.Card]] = [:]
        if Meaning.available, let docs = try? await vault.meaningSearch(query, most: 60) {
            for d in docs where d.kind != "topic" { close[d.group, default: []].append(d) }
        }
        let hub = vault.search(query, group: "mine", most: 20).first {
            $0.kind == "topic" && ($0.title.caseInsensitiveCompare(query) == .orderedSame || $0.title.localizedCaseInsensitiveContains(query))
        }
        var found: [VaultData.Card] = []
        for (group, _) in VaultData.groups {
            var room = group == "mine" ? most : max(3, most / 2)
            var picked = Array((close[group] ?? []).prefix(room))
            if !close.isEmpty { room = min(room, picked.count + 2) }
            if picked.count < room {
                let have = Set(picked.map(\.id))
                picked += vault.search(query, group: group, most: room).filter { $0.kind != "topic" && !have.contains($0.id) }.prefix(room - picked.count)
            }
            found += picked
        }
        return (hub, found)
    }
}
