import Foundation

/// Sermons by topic (lane sermon-search): every transcribed sermon in his vault and all of Spurgeon's
/// searched at once. Two words of a topic ("ceremonial jars") are found thousands of words apart in a
/// long sermon, so the search climbs a ladder, the words as a phrase, then close, then near, then
/// anywhere, and each sermon is shown and opened at the paragraph where they are closest.
enum SermonSearch {
    /// How close together a sermon has the words; the search's order.
    enum Closeness: Int, Comparable, Hashable, Sendable {
        case phrase, close, near, anywhere
        static func < (a: Closeness, b: Closeness) -> Bool { a.rawValue < b.rawValue }
        var isTogether: Bool { self <= .close }
    }

    struct Rung: Equatable {
        var closeness: Closeness
        var match: String
    }

    /// Where a hit opens.
    enum Place: Hashable, Sendable {
        case vault(id: Int, at: Int?, block: Int?)
        case spurgeon(id: Int, block: Int?)
        /// SermonIndex's (lane content-sermonindex): opens in its own sermon tab at the paragraph.
        case sermonIndex(id: Int, block: Int?)
    }

    struct Hit: Identifiable, Hashable, Sendable {
        var place: Place
        var closeness: Closeness
        /// The From menu's name for where it comes from.
        var source: String
        var title: String
        var line: String
        var excerpt: String
        /// The vault's card for a vault sermon (the vault browser's rows).
        var card: VaultData.Card? = nil
        var id: Place { place }
    }

    /// One source's answer: the sermons shown, and how many hold the words.
    struct Found: Sendable {
        var hits: [Hit] = []
        var total = 0
    }

    /// The name of Spurgeon's in the From menu.
    static let spurgeon = "Spurgeon"
    /// The most each source lists: the rest are counted, and another word narrows them.
    static let most = 30
    /// How far apart, in words, "close" and "near" reach.
    static let closeWords = 12, nearWords = 60

    /// A search asked for in the Search tab's Sermons scope.
    struct Opening: Identifiable, Hashable {
        let id = UUID()
        var query: String
    }

    // MARK: The ladder

    /// The FTS5 queries to run, closest first. A word in "quotes" means just that, so it has one rung.
    static func ladder(_ given: String) -> [Rung] {
        let typed = quotesFolded(given)
        if typed.contains("\"") {
            let match = Sermons.ftsQuery(typed)
            return match.isEmpty ? [] : [Rung(closeness: .phrase, match: match)]
        }
        let every = terms(typed, keepingSmall: true), kept = terms(typed, keepingSmall: false)
        guard !kept.isEmpty else { return [] }
        if kept.count == 1 && every.count == 1 { return [Rung(closeness: .phrase, match: "\"\(kept[0])\"")] }
        let quoted = kept.map { "\"\($0)\"" }.joined(separator: " ")
        var rungs = [Rung(closeness: .phrase, match: "\"\(every.joined(separator: " "))\"")]
        if kept.count > 1 {
            rungs.append(Rung(closeness: .close, match: "NEAR(\(quoted), \(closeWords))"))
            rungs.append(Rung(closeness: .near, match: "NEAR(\(quoted), \(nearWords))"))
        }
        rungs.append(Rung(closeness: .anywhere, match: quoted))
        return rungs
    }

    /// Curly quotes as straight ones: a keyboard's smart punctuation means "just that phrase" too.
    static func quotesFolded(_ typed: String) -> String {
        typed.replacing(#/[“”„]/#, with: "\"")
    }

    /// The words of a search: its small words left out unless it's nothing but them.
    static func terms(_ typed: String, keepingSmall: Bool) -> [String] {
        let words = typed.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }.map(String.init)
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
        if keepingSmall { return Array(words.prefix(12)) }
        let kept = words.filter { !VaultData.stop.contains($0) }
        return Array((kept.isEmpty ? words : kept).prefix(12))
    }

    /// Runs the ladder through `run` (a rung's query, how many it may bring, and the rows it brings
    /// back as ids and hits made from them), each sermon once, on its closest rung.
    static func climb(_ typed: String, most: Int, count: (String) -> Int, run: (Rung, Int, Set<Place>) -> [Hit]) -> Found {
        let rungs = ladder(typed)
        guard let last = rungs.last else { return Found() }
        var found = Found(total: count(last.match))
        guard found.total > 0 else { return found }
        var seen = Set<Place>()
        for rung in rungs where found.hits.count < most {
            for hit in run(rung, most - found.hits.count, seen) where found.hits.count < most && seen.insert(hit.place).inserted {
                found.hits.append(hit)
            }
        }
        return found
    }

    /// Both sources together: closest first, his vault's before Spurgeon's on a rung.
    static func merged(_ answers: [Found]) -> Found {
        var all = Found()
        for answer in answers {
            all.hits += answer.hits
            all.total += answer.total
        }
        let order = Dictionary(all.hits.enumerated().map { ($1.place, $0) }, uniquingKeysWith: { a, _ in a })
        all.hits.sort { a, b in
            a.closeness != b.closeness ? a.closeness < b.closeness : order[a.place, default: 0] < order[b.place, default: 0]
        }
        return all
    }

    // MARK: Where in the sermon

    /// The start of each word to look for, so "jars" finds "jar" and "washing" finds "washed", as
    /// the search's own stemming did. A miss costs only a less exact paragraph, never a sermon.
    static func stems(_ typed: String) -> [String] {
        let words = terms(quotesFolded(typed).replacingOccurrences(of: "\"", with: " "), keepingSmall: false)
        var out: [String] = []
        for word in words {
            let bare = word.replacingOccurrences(of: "’", with: "'")
            let stem: String
            if bare.count >= 6 { stem = String(bare.prefix(max(4, bare.count * 65 / 100))) }
            else if bare.count >= 4, bare.hasSuffix("s") { stem = String(bare.dropLast()) }
            else { stem = bare }
            if !out.contains(stem) { out.append(stem) }
        }
        return out
    }

    private static func isWordPart(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "’" }

    /// Whether a word of the sermon is one of the search's, with the short stems kept to whole words.
    private static func matches(_ word: String, _ stem: String) -> Bool {
        stem.count <= 3 ? word == stem || word == stem + "s" : word.hasPrefix(stem)
    }

    struct Passage: Equatable {
        var paragraph: Int
        var excerpt: String
    }

    /// The paragraph holding most of the words, the most tightly: its index and the words around them.
    static func closest(in paragraphs: [String], to typed: String, size: Int = 240) -> Passage? {
        let stems = stems(typed)
        guard !stems.isEmpty else { return nil }
        var best: (found: Int, span: Int, paragraph: Int, from: String.Index, to: String.Index)?
        for (i, text) in paragraphs.enumerated() {
            let low = text.lowercased().replacingOccurrences(of: "’", with: "'")
            guard stems.contains(where: low.contains) else { continue }
            // Each word of the search found here, in order, as (which stem, its place among the paragraph's words).
            let words = text.split { !isWordPart($0) }
            var hits: [(stem: Int, word: Int)] = []
            for (n, word) in words.enumerated() {
                let plain = word.lowercased().replacingOccurrences(of: "’", with: "'")
                if let stem = stems.firstIndex(where: { matches(plain, $0) }) { hits.append((stem, n)) }
            }
            guard !hits.isEmpty else { continue }
            // The smallest stretch holding every stem found here.
            let wanted = Set(hits.map(\.stem)).count
            var counts = [Int: Int](), left = 0
            var tightest: (span: Int, from: Int, to: Int)?
            for right in hits.indices {
                counts[hits[right].stem, default: 0] += 1
                while counts.count == wanted {
                    let span = hits[right].word - hits[left].word
                    if tightest == nil || span < tightest!.span { tightest = (span, hits[left].word, hits[right].word) }
                    counts[hits[left].stem]! -= 1
                    if counts[hits[left].stem] == 0 { counts[hits[left].stem] = nil }
                    left += 1
                }
            }
            guard let tightest else { continue }
            if best == nil || wanted > best!.found || (wanted == best!.found && tightest.span < best!.span) {
                best = (wanted, tightest.span, i, words[tightest.from].startIndex, words[tightest.to].endIndex)
            }
        }
        guard let best else { return nil }
        return Passage(paragraph: best.paragraph, excerpt: excerpt(paragraphs[best.paragraph], from: best.from, to: best.to, size: size))
    }

    /// The words around a stretch of a paragraph, on word boundaries, in one line.
    private static func excerpt(_ text: String, from: String.Index, to: String.Index, size: Int) -> String {
        let inner = text.distance(from: from, to: to)
        let around = max(40, (size - inner) / 2)
        var start = text.index(from, offsetBy: -around, limitedBy: text.startIndex) ?? text.startIndex
        var end = text.index(to, offsetBy: around, limitedBy: text.endIndex) ?? text.endIndex
        while start > text.startIndex, !text[text.index(before: start)].isWhitespace { start = text.index(before: start) }
        while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
        let words = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (start > text.startIndex ? "…" : "") + words + (end < text.endIndex ? "…" : "")
    }

    /// The search's words in a line of text, to light them.
    static func lit(_ text: String, typed: String) -> [Range<String.Index>] {
        let stems = stems(typed)
        return text.split { !isWordPart($0) }.compactMap { word in
            let plain = word.lowercased().replacingOccurrences(of: "’", with: "'")
            return stems.contains { matches(plain, $0) } ? word.startIndex..<word.endIndex : nil
        }
    }

    /// A vault paragraph as it reads: without its timestamp's link and the Markdown around its words.
    static func readable(_ markdown: String) -> String {
        var text = markdown.replacing(#/\[\*\*[0-9:]+\*\*\]\([^)]*\)/#, with: "")
        text = text.replacing(#/\[\[(?:[^\]|]*\|)?([^\]]*)\]\]/#) { String($0.1) }
        text = text.replacing(#/\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "*", with: "")
        return text.trimmingCharacters(in: .whitespaces)
    }
}

extension VaultData {
    /// What each block says, for choosing a paragraph; the index is the document page's.
    private static func spoken(_ block: VaultText.Block) -> String {
        switch block {
        case .heading(_, let text), .paragraph(let text, _): SermonSearch.readable(text)
        case .quote(_, _, let body): SermonSearch.readable(body)
        case .list(_, let items): SermonSearch.readable(items.map(\.text).joined(separator: " "))
        default: ""
        }
    }

    /// The transcribed sermons holding a search's words, closest first (`SermonSearch.climb`).
    func sermonHits(_ typed: String, collection: String? = nil, most: Int = SermonSearch.most) -> SermonSearch.Found {
        let filter = collection.map { _ in " AND d.collection=?" } ?? ""
        let also: [Any?] = collection.map { [$0] } ?? []
        return SermonSearch.climb(typed, most: most, count: { match in
            var total = 0
            query("SELECT COUNT(*) FROM documents_fts f JOIN documents d ON d.id=f.rowid WHERE documents_fts MATCH ? AND d.grp='sermon'\(filter)", [match] + also) { total = $0.int(0) }
            return total
        }, run: { rung, room, seen in
            var rows: [(card: Card, body: String)] = []
            sermonRows(match: rung.match, filter: filter, also: also, limit: room + seen.count) { rows.append(($0, $1)) }
            return rows.compactMap { row in
                let card = row.card
                if seen.contains(where: { if case .vault(card.id, _, _) = $0 { true } else { false } }) { return nil }
                let blocks = VaultText.blocks(row.body)
                let passage = SermonSearch.closest(in: blocks.map(Self.spoken), to: typed)
                var at: Int?
                if let i = passage?.paragraph, case .paragraph(_, let moment) = blocks[i] { at = moment }
                let parts = [card.collection, card.author ?? "", card.date ?? "", at.map { "at \(VaultText.clock($0))" } ?? ""]
                var listed = card
                listed.at = at
                listed.block = passage?.paragraph
                listed.excerpt = passage?.excerpt ?? ""
                return SermonSearch.Hit(place: .vault(id: card.id, at: at, block: passage?.paragraph), closeness: rung.closeness, source: card.collection,
                                        title: card.title, line: parts.filter { !$0.isEmpty }.joined(separator: " · "), excerpt: listed.excerpt, card: listed)
            }
        })
    }

    /// The collections his transcribed sermons are in, for the From menu.
    func sermonCollections() -> [String] {
        var names: [String] = []
        query("SELECT DISTINCT collection FROM documents WHERE grp='sermon' ORDER BY collection") { names.append($0.text(0)) }
        return names
    }
}

extension Sermons {
    /// Spurgeon's sermons holding a search's words, closest first (`SermonSearch.climb`).
    func hits(_ typed: String, most: Int = SermonSearch.most) -> SermonSearch.Found {
        SermonSearch.climb(typed, most: most, count: { self.count(matching: $0) }, run: { rung, room, seen in
            self.cards(matching: rung.match, limit: room + seen.count).compactMap { card, blocks -> SermonSearch.Hit? in
                if seen.contains(where: { if case .spurgeon(card.id, _) = $0 { true } else { false } }) { return nil }
                let passage = SermonSearch.closest(in: blocks.map(\.plain), to: typed)
                return SermonSearch.Hit(place: .spurgeon(id: card.id, block: passage?.paragraph), closeness: rung.closeness, source: SermonSearch.spurgeon,
                                        title: card.title, line: ([SermonSearch.spurgeon, card.line]).joined(separator: " · "), excerpt: passage?.excerpt ?? "")
            }
        })
    }
}
