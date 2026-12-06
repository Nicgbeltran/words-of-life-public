import Foundation

/// Inside the books (lane reshelving): the words inside the classic books and inside his vault's
/// books, one search for the Library's Inside the books and Search's group of that name. Sermons
/// keep their own (Inside the sermons, lane sermon-search), so nothing is searched twice. Read only;
/// run it on a worker.
enum InsideBooks {
    struct Hit: Identifiable, @unchecked Sendable {
        enum Opens {
            case classic(book: String, ord: Int, block: Int?)
            case vault(VaultData.Opening)
        }
        var id: String
        var title: String
        /// "Mere Christianity · C. S. Lewis".
        var byline: String
        var snippet: String
        var opens: Opens
    }

    /// The classic books' hits, then the vault books', each in its own search's order, up to `limit`
    /// of each (the books' search's own 30 when none is given).
    static func search(_ text: String, books: Books, vault: VaultData, limit: Int? = nil, kinds: Catalog.Kinds = .bundled) -> [Hit] {
        let classic = books.search(text, limit: limit ?? 30).map { f in
            Hit(id: "book-\(f.section.id)", title: f.section.title, byline: "\(f.book.title) · \(f.book.author)", snippet: f.snippet,
                opens: .classic(book: f.book.id, ord: f.section.order, block: f.at))
        }
        guard vault.isAvailable else { return classic }
        let inVault = vault.search(text, group: "book", most: limit ?? 50).map { c in
            let (title, author) = ReadingShelf.splitAuthor(c.collection, fallback: c.author ?? "")
            let byline = [title, kinds.author(key: "vault:" + c.collection, author)].filter { !$0.isEmpty }.joined(separator: " · ")
            return Hit(id: "vault-\(c.id)", title: c.title, byline: byline, snippet: c.excerpt, opens: .vault(VaultData.Opening(id: c.id, at: c.at)))
        }
        return classic + inVault
    }
}
