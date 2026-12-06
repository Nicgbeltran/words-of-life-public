import Foundation

/// Your own writing in the Obsidian vault (verse notes, research, lessons, notebooks) brought into
/// the study as notes (docs/native-plan.md, decision 21): each on one passage it cites, filed in a
/// notebook and tagged Obsidian. What each document becomes (its note text, notebook and the
/// passages it could go on) is worked out by server/vault_import.py when the vault is read, into
/// `vault.sqlite3`'s `imports` table, so both apps bring a document in the same way. The vault is
/// never written; each note ends with the file it came from, which is how a second import knows
/// what is already in, here or brought over from the web app.
enum VaultImport {
    static let tag = "Obsidian"
    static let footer = "From Obsidian: "

    struct Passage: Hashable, Identifiable {
        /// "Romans|8|28|28": the book, chapter and whole verses it goes on.
        var key: String
        var label: String
        var count: Int
        var text: String
        var id: String { key }
        var place: (book: String, chapter: Int, first: Int, last: Int)? {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let c = Int(parts[1]), let f = Int(parts[2]), let l = Int(parts[3]), f >= 1, l >= f else { return nil }
            return (parts[0], c, f, l)
        }
    }

    struct Item: Identifiable {
        var card: VaultData.Card
        var words: Int
        var notebook: String
        var body: String
        var passages: [Passage]
        /// The passage it goes on unless another is chosen; nil when it names none (`reason`).
        var passage: String?
        var reason: String?
        var id: Int { card.id }
        /// The vault file named at the end of its note.
        var path: String { card.path.replacingOccurrences(of: "*", with: "") }
    }

    /// {vault path: note uid} for live notes whose text names the vault file they came from.
    @MainActor
    static func broughtIn(_ actions: StudyActions) -> [String: String] {
        var found: [String: String] = [:]
        for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }) {
            let body = actions.body(note)
            guard body.contains(footer) else { continue }
            for m in body.matches(of: #/From Obsidian: ([^*\n]+)\*/#) {
                let path = String(m.1).trimmingCharacters(in: .whitespaces)
                if found[path] == nil { found[path] = note.uid }
            }
        }
        return found
    }

    struct Report: Equatable {
        var added = 0
        var already = 0
        var problems: [String] = []
    }

    /// Brings each chosen document in as a new note on whole verses of its passage (the one chosen,
    /// else its own), filed in its notebook and tagged. One already in is left alone; one that
    /// can't be placed says why and the rest still come in.
    @MainActor
    static func bringIn(_ chosen: [(item: Item, passage: String?)], library: Library, actions: StudyActions) -> Report {
        var report = Report()
        var have = broughtIn(actions)
        for (item, picked) in chosen {
            if have[item.path] != nil {
                report.already += 1
                continue
            }
            let key = picked ?? item.passage
            guard let passage = item.passages.first(where: { $0.key == key }), let place = passage.place else {
                report.problems.append("\(item.card.title): \(item.reason ?? "Choose one of the passages it cites")")
                continue
            }
            do {
                guard let chapter = library.chapter(place.book, place.chapter) else {
                    throw StudyActions.Problem.message("\(place.book) \(place.chapter) isn’t in this device’s \(StudyBible.id)")
                }
                let anchor = try StudyActions.anchor(in: chapter, start: place.first, end: place.last)
                let notebook = try actions.notebook(named: item.notebook)
                let note = try actions.newNote(anchor, body: item.body, notebookUID: notebook.uid, tags: [tag])
                have[item.path] = note.uid
                report.added += 1
            } catch {
                report.problems.append("\(item.card.title): \(error.localizedDescription)")
            }
        }
        return report
    }
}

extension VaultData {
    /// Your own documents as they would come into the study, in the vault's order. Empty for a
    /// database built before the `imports` table (the web app rebuilds it when it next starts).
    func importItems() -> [VaultImport.Item] {
        guard isAvailable else { return [] }
        var items: [VaultImport.Item] = []
        query("""
            SELECT d.id,d.path,d.kind,d.grp,d.collection,d.title,d.author,d.date,d.url,d.words,d.plain,
              i.notebook,i.body,i.passages,i.passage,i.reason
            FROM imports i JOIN documents d ON d.id=i.doc ORDER BY d.ord
            """) { r in
            var card = VaultData.Card(id: r.int(0), path: r.text(1), kind: r.text(2), group: r.text(3), collection: r.text(4),
                                      title: r.text(5), author: r.optionalText(6), date: r.optionalText(7), url: r.optionalText(8))
            card.excerpt = String(r.text(10).prefix(240))
            let rows = (try? JSONSerialization.jsonObject(with: Data(r.text(13).utf8)) as? [[String: Any]]) ?? []
            let passages = rows.compactMap { p -> VaultImport.Passage? in
                guard let key = p["key"] as? String, let label = p["label"] as? String else { return nil }
                return VaultImport.Passage(key: key, label: label, count: p["count"] as? Int ?? 1, text: p["text"] as? String ?? "")
            }
            items.append(VaultImport.Item(card: card, words: r.int(9), notebook: r.text(11), body: r.text(12), passages: passages,
                                          passage: r.optionalText(14), reason: r.optionalText(15)))
        }
        return items
    }
}
