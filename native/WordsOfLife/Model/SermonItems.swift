import Foundation

/// Every sermon its own item (lane sermon-items, docs/lanes/sermon-items.md): each of his vault's
/// transcribed sermons and each of Spurgeon's, as the Library lists them and as a tab of its own.
/// A sermon's page is its source's own page (`vault:<collection>` at the document's path, or
/// `sermons:spurgeon` at the sermon's id), so the notes, ink and page writing on it keep the keys
/// they always had; only the item, the tab and Finished and Up next on it are keyed by the sermon.
enum SermonItems {
    /// Not "sermon:", one letter from Spurgeon's "sermons:" (SermonRecord.swift avoids it so too).
    static let prefix = "preached:"
    /// Spurgeon's, in the From list and on each of his sermons.
    static let spurgeon = "Spurgeon’s sermons"

    /// One sermon: where it is, and what the Library shows of it.
    struct Entry: Hashable {
        var page: Reading.PageID
        var title: String
        /// The preacher, spelled once (library-kinds.json's names); empty when nobody is named.
        var preacher: String
        /// "2015-08-10", "1855": as the source gives it.
        var date: String
        var words: Int
        /// Where it comes from: its vault collection, or Spurgeon's.
        var from: String
        var id: String { SermonItems.id(page) }
    }

    /// "preached:vault:Gospel in Life#06 Media/…md", "preached:sermons:spurgeon#6519": the source and
    /// the page in it, so a tab's id reads back with no reference file at hand.
    static func id(_ page: Reading.PageID) -> String {
        prefix + page.book.resource + "#" + (page.book.kind == .vault ? page.key : String(page.number))
    }

    /// The page a sermon's id names; nil for any other id.
    static func page(_ id: String) -> Reading.PageID? {
        guard id.hasPrefix(prefix) else { return nil }
        let rest = id.dropFirst(prefix.count)
        guard let hash = rest.firstIndex(of: "#"), let book = Reading.BookID(resource: String(rest[..<hash])) else { return nil }
        let at = String(rest[rest.index(after: hash)...])
        guard !at.isEmpty else { return nil }
        switch book.kind {
        case .vault: return Reading.PageID(book: book, key: at, number: 1)
        case .sermons:
            guard let n = Int(at) else { return nil }
            return Reading.PageID(book: book, key: book.id, number: n)
        default: return nil
        }
    }

    static func isSermon(_ id: String) -> Bool { id.hasPrefix(prefix) }

    /// A feed's title without the tail it adds: "A World of Idols – Timothy Keller [Sermon]" →
    /// ("A World of Idols", "Timothy Keller"); "Unconditional Joy - Psalm 4 by Tim Keller [Trusting God
    /// in Difficult Times]" → ("Unconditional Joy - Psalm 4", "Tim Keller"). A name after a dash is
    /// taken only from a title that carries a feed's [tag], never from a plain title ("Jesus – The Good
    /// Shepherd" keeps its words).
    static func tidy(_ title: String) -> (title: String, preacher: String?) {
        var t = title.trimmingCharacters(in: .whitespaces)
        var tagged = false
        while let r = t.range(of: #"\s*\[[^\]]*\]$"#, options: .regularExpression) { t.removeSubrange(r); tagged = true }
        func isName(_ name: String) -> Bool {
            let words = name.split(separator: " ")
            return (2...4).contains(words.count) && words.allSatisfy { $0.first?.isUppercase == true }
        }
        func tidied(_ s: Substring) -> String { s.split(separator: " ").joined(separator: " ") }
        if let r = t.range(of: " by ", options: .backwards), isName(String(t[r.upperBound...])), !t[..<r.lowerBound].isEmpty {
            return (tidied(t[..<r.lowerBound]), tidied(t[r.upperBound...]))
        }
        if tagged, let r = t.range(of: #"\s*[–—-]\s*(?=[^–—-]+$)"#, options: .regularExpression),
           isName(tidied(t[r.upperBound...])), !t[..<r.lowerBound].isEmpty {
            return (tidied(t[..<r.lowerBound]), tidied(t[r.upperBound...]))
        }
        return (tidied(t[...]), nil)
    }

    /// Every sermon: his vault's, newest first within each collection, then Spurgeon's by number, then
    /// SermonIndex's, preacher by preacher.
    static func list(shelf: ReadingShelf, kinds: Catalog.Kinds = .bundled) -> [Entry] {
        var found: [Entry] = []
        shelf.vault.query("""
            SELECT path, collection, title, COALESCE(author,''), COALESCE(date,''), words FROM documents
            WHERE kind='sermon' ORDER BY collection, date DESC, ord
            """) { r in
            let (title, named) = tidy(r.text(2))
            let written = cleanName(r.text(3).isEmpty ? (named ?? "") : r.text(3))
            let book = Reading.BookID(kind: .vault, id: r.text(1))
            let page = Reading.PageID(book: book, key: r.text(0), number: 1)
            found.append(Entry(page: page, title: title, preacher: kinds.author(key: id(page), written), date: r.text(4),
                               words: r.int(5), from: ReadingShelf.splitAuthor(r.text(1), fallback: "").0))
        }
        if let sermons = shelf.sermons, sermons.isAvailable {
            let book = ReadingShelf.spurgeon
            for card in sermons.allCards() {
                let title = card.label.isEmpty ? card.title : "\(card.title) (\(card.label))"
                found.append(Entry(page: Reading.PageID(book: book, key: book.id, number: card.id), title: title, preacher: "C. H. Spurgeon",
                                   date: card.year ?? "", words: card.words, from: spurgeon))
            }
        }
        // SermonIndex's chosen preachers' sermons, each its own item from "SermonIndex" (lane content-sermonindex).
        if let index = shelf.sermons?.index, index.isAvailable {
            let book = SermonIndex.book
            for card in index.allCards() {
                let page = Reading.PageID(book: book, key: book.id, number: card.id)
                found.append(Entry(page: page, title: card.title, preacher: kinds.author(key: id(page), card.preacher), date: "",
                                   words: card.words, from: SermonIndex.name))
            }
        }
        // A source whose named sermons all have one preacher: its unnamed ones are theirs too.
        var named: [String: Set<String>] = [:]
        for e in found where !e.preacher.isEmpty { named[e.from, default: []].insert(e.preacher) }
        for i in found.indices where found[i].preacher.isEmpty {
            if let one = named[found[i].from], one.count == 1 { found[i].preacher = one.first! }
        }
        // One spelling for each preacher: the commonest of those differing only in capitals.
        var counts: [String: [String: Int]] = [:]
        for e in found where !e.preacher.isEmpty { counts[e.preacher.lowercased(), default: [:]][e.preacher, default: 0] += 1 }
        let usual = counts.mapValues { spellings in spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key }
        for i in found.indices where !found[i].preacher.isEmpty { found[i].preacher = usual[found[i].preacher.lowercased()] ?? found[i].preacher }
        return found
    }

    /// A preacher's name as a feed wrote it, tidied: a passage typed after it ("Dave Johnson; 1 Kings
    /// 22") and underscores ("Nathan_DeVaul") left out.
    static func cleanName(_ name: String) -> String {
        let cut = name.split(separator: ";", maxSplits: 1).first.map(String.init) ?? name
        return cut.replacingOccurrences(of: "_", with: " ").split(separator: " ").joined(separator: " ")
    }
}
