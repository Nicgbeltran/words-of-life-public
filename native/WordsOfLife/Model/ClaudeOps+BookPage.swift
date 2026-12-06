import Foundation

/// `bookOutline` (docs/claude-ops.md; lane w1-bookpage): Claude's changes to a book's outline, as
/// the author makes them on Book Overview and Book Chart. Every action appends a version
/// (`BookOutlineEntry`); a removal (join, ungroup, unkeyVerse) is a version with `removed`, and
/// restore brings an item back with its last title. Nothing deletes. `base` (the version uid `wol
/// book-outline` showed) is checked: changed since it was read, the op is refused.
///
/// Actions: title {book, chapter, verse, title, base?} (a paragraph's title; with `division`, that
/// division's), split {book, chapter, verse, title?}, join {book, chapter, verse}, divide {book,
/// chapter, verse, endChapter, endVerse, title?} (the paragraphs starting in that range, as one
/// division), ungroup {book, division | chapter+verse}, purpose {book, text, base?}, keyVerse and
/// unkeyVerse {book, chapter, verse, endChapter?, endVerse?}, layout {book, layout (a layout's name
/// or id; "" for none)}, restore {book, entry | chapter+verse}.
extension ClaudeOps {
    static let bookOutlineOpNames: Set<String> = ["bookOutline"]
    static let bookOutlineActions: Set<String> = ["title", "split", "join", "divide", "ungroup", "purpose", "keyVerse", "unkeyVerse", "layout", "restore"]

    func checkBookOutlineOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "action", "book", "chapter", "verse", "endChapter", "endVerse", "title", "text", "layout",
                                    "division", "entry", "base"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in bookOutline (action, book, chapter, verse, endChapter, endVerse, title, text, layout, division, entry, base)")
        }
        guard let action = op["action"] as? String, Self.bookOutlineActions.contains(action) else {
            throw Problem.message("bookOutline action is " + Self.bookOutlineActions.sorted().joined(separator: ", ") + " (nothing deletes)")
        }
        guard let rawBook = op["book"] as? String, let book = bookName(rawBook) else { throw Problem.message("“book” is one of the 66 books") }
        let facts = model.bookFacts(book)
        guard !facts.lastVerses.isEmpty else { throw Problem.message("\(book) isn't in your library") }
        let outline = model.bookOutline(book)
        let versions = actions.outlineVersions(book: book)
        let live = BookOutline.resolve(versions)
        func text(_ key: String) -> String? { (op[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        func int(_ key: String) throws -> Int? {
            guard let v = op[key], !(v is NSNull) else { return nil }
            if let n = v as? Int { return n }
            if let s = v as? String, let n = Int(s) { return n }
            throw Problem.message("“\(key)” is a whole number")
        }
        func place(_ c: String = "chapter", _ v: String = "verse") throws -> BookPlace {
            guard let chapter = try int(c), let verse = try int(v) else { throw Problem.message("Give “\(c)” and “\(v)”") }
            let p = BookPlace(chapter: chapter, verse: verse)
            guard let last = facts.lastVerses[chapter], (1...last).contains(verse) else { throw Problem.message("\(book) \(p.label) isn't a verse here") }
            return p
        }
        func checkBase(_ current: String?) throws {
            // Over an item he has saved, the version read is required, so his words are never changed unseen.
            guard let base = text("base"), !base.isEmpty else {
                if current != nil { throw Problem.message("That item of \(book)'s outline is saved already: read it (wol book-outline \(book)) and give its version as “base”") }
                return
            }
            guard base == current else { throw Problem.message("That item of \(book)'s outline changed since it was read: read it again (wol book-outline \(book))") }
        }
        func division(_ ref: String?) throws -> BookOutline.Division {
            if let ref, !ref.isEmpty {
                if let d = outline.divisions.first(where: { $0.entryID == ref || $0.entryID.hasSuffix("|" + ref) || $0.title.caseInsensitiveCompare(ref) == .orderedSame }) { return d }
                throw Problem.message("No division “\(ref)” in \(book)")
            }
            let p = try place()
            guard let i = outline.paragraph(containing: p), let d = outline.division(of: i) else { throw Problem.message("\(book) \(p.label) isn't in a division") }
            return d
        }
        func step(_ detail: String, _ run: @escaping () throws -> BookOutlineEntry) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail)) {
                let row = try run()
                return Outcome(index: index, op: name, status: "did", detail: detail, made: ["version": row.uid, "entry": row.entryID])
            }
        }
        func skip(_ detail: String) -> Step { Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail), run: nil) }

        switch action {
        case "title":
            guard let title = text("title") ?? text("text") else { throw Problem.message("Give the “title” (\"\" goes back to NASB95's heading)") }
            if op["division"] != nil {
                let d = try division(text("division"))
                try checkBase(d.version)
                if d.title == StudyActions.outlineText(title) { return skip("The division is called that already") }
                return step("Call the division at \(d.start.label) “\(title)”") {
                    try self.actions.renameDivision(book: book, entryID: d.entryID, title: title, basedOn: d.version, byClaude: true)
                }
            }
            let at = try place()
            guard let p = outline.paragraph(at: at).map({ outline.paragraphs[$0] }) else {
                // A split earlier in this same call makes that paragraph: title it once the split has run.
                guard plan.bookOutlineSplits.contains(BookOutline.paragraphID(book, at)) else {
                    throw Problem.message("No paragraph starts at \(book) \(at.label) (split there first)")
                }
                try checkBase(nil)
                return step("Title the paragraph at \(book) \(at.label) “\(title)”") {
                    let made = self.actions.outlineItem(BookOutline.paragraphID(book, at))
                    return try self.actions.titleParagraph(book: book, at: at, title: title, basedOn: made?.uid, byClaude: true)
                }
            }
            try checkBase(p.version)
            if p.title == StudyActions.outlineText(title) { return skip("The paragraph at \(at.label) is titled that already") }
            return step("Title the paragraph at \(book) \(at.label) “\(title)”") {
                try self.actions.titleParagraph(book: book, at: at, title: title, basedOn: p.version, byClaude: true)
            }
        case "split":
            let at = try place()
            if outline.paragraph(at: at) != nil { return skip("A paragraph starts at \(book) \(at.label) already") }
            plan.bookOutlineSplits.insert(BookOutline.paragraphID(book, at))
            let title = text("title")
            return step("Start a paragraph at \(book) \(at.label)") {
                try self.actions.splitParagraph(book: book, at: at, title: title, byClaude: true)
            }
        case "join":
            let at = try place()
            guard at != BookPlace(chapter: 1, verse: 1) else { throw Problem.message("The book's first paragraph has none before it") }
            guard let i = outline.paragraph(at: at) else { return skip("No paragraph starts at \(book) \(at.label)") }
            try checkBase(outline.paragraphs[i].version)
            return step("Join the paragraph at \(book) \(at.label) with the one before (restore brings it back)") {
                try self.actions.joinParagraph(book: book, at: at, byClaude: true)
            }
        case "divide":
            let from = try place(), through = try place("endChapter", "endVerse")
            guard from <= through else { throw Problem.message("The range runs forward") }
            let indexes = outline.paragraphs.indices.filter { outline.paragraphs[$0].start >= from && outline.paragraphs[$0].start <= through }
            guard let lo = indexes.first, let hi = indexes.last else { throw Problem.message("No paragraph starts between \(from.label) and \(through.label)") }
            let title = text("title") ?? ""
            return step("Group \(hi - lo + 1) paragraph\(hi == lo ? "" : "s") from \(book) \(outline.paragraphs[lo].start.label) as a division") {
                let now = self.model.bookOutline(book)
                guard let a = now.paragraph(at: outline.paragraphs[lo].start), let b = now.paragraph(at: outline.paragraphs[hi].start) else {
                    throw Problem.message("\(book)'s paragraphs changed since this file was checked")
                }
                return try self.actions.groupDivision(book: book, outline: now, from: a, through: b, title: title, byClaude: true)
            }
        case "ungroup":
            let d = try division(text("division"))
            try checkBase(d.version)
            return step("Ungroup the division at \(book) \(d.start.label) (restore brings it back)") {
                try self.actions.ungroupDivision(book: book, entryID: d.entryID, byClaude: true)
            }
        case "purpose":
            guard let purpose = text("text") ?? text("title") else { throw Problem.message("Give the purpose (“text”)") }
            try checkBase(outline.purposeVersion)
            if outline.purpose == StudyActions.outlineText(purpose, limit: 400) { return skip("\(book)'s purpose says that already") }
            return step("Set \(book)'s purpose") {
                try self.actions.setPurpose(book: book, text: purpose, basedOn: outline.purposeVersion, byClaude: true)
            }
        case "keyVerse", "unkeyVerse":
            let from = try place()
            var to = from
            if op["endVerse"] != nil { to = try place(op["endChapter"] != nil ? "endChapter" : "chapter", "endVerse") }
            guard from <= to else { throw Problem.message("The range runs forward") }
            let add = action == "keyVerse"
            let id = BookOutline.keyID(book, from, to)
            let isKey = live[id].map { !$0.removed } ?? false
            if isKey == add { return skip(add ? "That's a key verse already" : "That isn't a key verse") }
            let label = BookOutline.KeyVerse(from: from, to: to, entryID: id).reference(book)
            return step(add ? "Add \(label) to the key verses" : "Take \(label) off the key verses (restore brings it back)") {
                try self.actions.keyVerse(book: book, from: from, to: to, add: add, byClaude: true)
            }
        case "layout":
            let wanted = text("layout") ?? ""
            let layouts = actions.arrangements()
            let chosen: StudyArrangement?
            if wanted.isEmpty { chosen = nil } else {
                guard let found = layouts.first(where: { $0.uid == wanted || $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) else {
                    throw Problem.message("No layout “\(wanted)” (Save Layout… makes one)")
                }
                chosen = found
            }
            if outline.layoutUID == chosen?.uid { return skip("That's \(book)'s layout already") }
            return step(chosen.map { "Use “\($0.name)” for \(book)" } ?? "\(book) has no layout of its own") {
                try self.actions.setBookLayout(book: book, layoutUID: chosen?.uid, byClaude: true)
            }
        default: // restore
            let entry: String
            if let e = text("entry"), !e.isEmpty { entry = e } else { let at = try place(); entry = BookOutline.paragraphID(book, at) }
            guard entry.hasPrefix(book + "|") else { throw Problem.message("“entry” is an item of \(book)'s outline") }
            guard let current = live[entry] else { throw Problem.message("Nothing in \(book)'s outline is “\(entry)”") }
            // A division hidden under a newer one (two devices grouping at once) is restorable too.
            let hidden = current.kind == .division && !outline.divisions.contains { $0.entryID == entry }
            guard current.removed || hidden else { return skip("That isn't removed") }
            guard current.kind != .layout else { throw Problem.message("Use the layout action to choose a layout") }
            return step("Restore \(entry)") { try self.actions.restoreOutline(entry, byClaude: true) }
        }
    }

    private func bookName(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = model.books.first(where: { $0.name.caseInsensitiveCompare(t) == .orderedSame }) { return exact.name }
        if case .passage(let ref)? = References.parse(t + " 1", books: model.books.map { ($0.name, $0.chapters) }) { return ref.book }
        return nil
    }
}
