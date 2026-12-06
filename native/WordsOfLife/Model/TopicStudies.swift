import Foundation
import Observation
import SwiftData

/// One item of a topic study (server/studies.py): a passage, your note, a topic, an article, a
/// confession section, a church father's excerpt or a vault document. `locator` finds it again
/// after the library is rebuilt; `snapshot` is what was chosen, so the study reads the same.
struct StudyItem {
    var kind: String
    var locator: [String: Any]
    var snapshot: [String: Any]
    var addedAt: String

    /// The fields that say which thing an item is, per kind (studies.py `KINDS`).
    static let identity: [String: [String]] = [
        "passage": ["book", "chapter", "start", "end"], "note": ["note_id"], "topic": ["key"], "article": ["source", "key"],
        "confession": ["creed", "ord"], "father": ["father", "book", "start", "finish"], "vault": ["path"],
    ]

    var key: String { kind + ":" + (Self.identity[kind] ?? []).map { "\(locator[$0] ?? "")" }.joined(separator: "|") }
    func text(_ field: String) -> String { snapshot[field] as? String ?? "" }
    func place(_ field: String) -> String { locator[field] as? String ?? "" }
    func number(_ field: String) -> Int { (locator[field] as? Int) ?? Int("\(locator[field] ?? "")") ?? 0 }
    /// "Romans 8:28–30" for a passage, else the label it was saved with.
    var reference: String {
        if kind == "passage" {
            return "\(place("book")) \(number("chapter")):\(number("start"))" + (number("end") != number("start") ? "–\(number("end"))" : "")
        }
        return text("label")
    }
}

enum TopicStudies {
    static let mostItems = 300

    /// The one confirmation of an add (the Topic Guide's, Cross refs', lane library-fixes): "Added 3 to
    /// “Prayer”", with what it held already and what isn't on this device.
    static func addedLine(_ r: StudyActions.StudyAddition, to title: String) -> String {
        var line = "Added \(r.added) to “\(title)”"
        if r.alreadyThere > 0 { line += "; \(r.alreadyThere) \(r.alreadyThere == 1 ? "was" : "were") there already" }
        if !r.notInLibrary.isEmpty { line += "; not in your library: " + r.notInLibrary.joined(separator: ", ") }
        return line
    }
    static let snapshotLimit = 20000

    /// A save refused: the field changed since the words were typed (StudyActions.updateStudy's `expected…`).
    struct ChangedElsewhere: LocalizedError {
        var errorDescription: String? { "This study changed in another window or on another device since you began typing." }
    }

    static func items(_ study: TopicStudy) -> [StudyItem] {
        let rows = (try? JSONSerialization.jsonObject(with: Data(study.itemsJSON.utf8)) as? [[String: Any]]) ?? []
        return rows.compactMap { row in
            guard let kind = row["kind"] as? String, let locator = row["locator"] as? [String: Any] else { return nil }
            return StudyItem(kind: kind, locator: locator, snapshot: row["snapshot"] as? [String: Any] ?? [:], addedAt: row["added_at"] as? String ?? "")
        }
    }

    static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    static func encode(_ items: [StudyItem]) -> String {
        json(items.map { ["kind": $0.kind, "locator": $0.locator, "snapshot": $0.snapshot, "added_at": $0.addedAt] as [String: Any] })
    }

    /// When an item was added, as the web app writes times.
    static var now: String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: .now)
    }

    // MARK: From the guide (src/Guide.tsx `items`)

    static func item(_ p: TopicGuide.KeyPassage) -> StudyItem {
        StudyItem(kind: "passage", locator: ["book": p.passage.ref.book, "chapter": p.passage.chapter, "start": p.passage.start, "end": p.passage.end],
                  snapshot: ["label": p.passage.label, "reasons": (p.closeness != nil ? ["close in meaning"] : []) + p.reasons.map(\.label)], addedAt: now)
    }

    /// A passage chosen from somewhere else (a cross reference, a clipping), with why it's there. One
    /// that runs on into the next chapter keeps its first chapter to its end and says it continues
    /// (lane library-fixes), never cut short without a word.
    static func item(book: String, chapter: Int, start: Int, end: Int, continues: Bool = false, lastVerse: Int? = nil,
                     reason: String) -> StudyItem {
        let last = continues ? max(end, lastVerse ?? end) : end
        let label = "\(book == "Psalms" ? "Psalm" : book) \(chapter):\(start)" + (last != start ? "–\(last)" : "")
        let reasons = [reason] + (continues ? ["continues into chapter \(chapter + 1)"] : [])
        return StudyItem(kind: "passage", locator: ["book": book, "chapter": chapter, "start": start, "end": last],
                         snapshot: ["label": label, "reasons": reasons], addedAt: now)
    }

    /// A reference's passages for a topic study: one item, or, for one running into the next chapter,
    /// its first chapter to the end and the next chapter's verses to where it ends (`lastVerse` the
    /// first chapter's last; the review of lane library-fixes: never only the first part).
    static func items(book: String, chapter: Int, start: Int, end: Int, endChapter: Int?, endVerse: Int?, lastVerse: Int?,
                      reason: String) -> [StudyItem] {
        guard let endChapter, endChapter > chapter, let endVerse, let lastVerse else {
            return [item(book: book, chapter: chapter, start: start, end: end, reason: reason)]
        }
        let first = item(book: book, chapter: chapter, start: start, end: max(end, lastVerse), reason: reason)
        let rest = item(book: book, chapter: chapter + 1, start: 1, end: endChapter == chapter + 1 ? max(1, endVerse) : 1, reason: reason)
        return [first, rest]
    }

    static func item(note: Note, body: String) -> StudyItem {
        StudyItem(kind: "note", locator: ["note_id": note.uid], snapshot: ["label": note.anchor.reference, "body": body], addedAt: now)
    }

    static func item(_ t: TopicGuide.TopicHit) -> StudyItem {
        StudyItem(kind: "topic", locator: ["key": t.key],
                  snapshot: ["label": t.row.name, "name": t.row.name, "source": t.row.source,
                             "source_name": TopicGuide.sourceNames[t.row.source] ?? t.row.source, "headings": t.row.headings], addedAt: now)
    }

    static func item(_ a: TopicGuide.ArticleHit) -> StudyItem {
        StudyItem(kind: "article", locator: ["source": a.row.source, "key": a.key],
                  snapshot: ["label": a.row.title, "title": a.row.title, "source": a.row.source,
                             "source_name": TopicGuide.sourceNames[a.row.source] ?? a.row.source, "snippet": a.row.snippet], addedAt: now)
    }

    static func item(_ c: TopicGuide.ConfessionHit) -> StudyItem {
        StudyItem(kind: "confession", locator: ["creed": c.item.creed, "ord": c.item.ord],
                  snapshot: ["document": c.item.document, "label": c.item.label, "title": c.item.title, "question": c.item.question,
                             "text": c.item.text], addedAt: now)
    }

    static func item(_ f: TopicGuide.FatherHit) -> StudyItem {
        StudyItem(kind: "father", locator: ["father": f.entry.father, "book": f.ref.book, "start": f.ref.start, "finish": f.ref.finish,
                                            "title": f.entry.title],
                  snapshot: ["label": "\(f.entry.father) on \(f.passage)", "father": f.entry.father, "year": f.entry.year.map { $0 as Any } ?? NSNull(),
                             "on": f.passage, "title": f.entry.title, "text": f.entry.text, "url": f.entry.url], addedAt: now)
    }

    static func item(_ d: VaultData.Card) -> StudyItem {
        StudyItem(kind: "vault", locator: ["path": d.path],
                  snapshot: ["label": d.title, "title": d.title, "kind": d.kind, "collection": d.collection, "date": d.date ?? NSNull(),
                             "excerpt": d.excerpt.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")], addedAt: now)
    }

    // MARK: The archive (topic_studies, topic_study_items: archive 8's extra section)

    @MainActor
    static func exportRows(_ studies: [TopicStudy]) -> (studies: [[String: Any]], items: [[String: Any]]) {
        var rows: [[String: Any]] = [], items: [[String: Any]] = []
        // w1-doctrine: each study's summary and headings ride in its own row (the web restore reads only
        // the keys it knows; the verified restore takes a row's keys as they are).
        let allHeadings = (try? studies.first?.modelContext?.fetch(FetchDescriptor<TopicStudyHeading>())) ?? []
        let headingsByStudy = Dictionary(grouping: allHeadings, by: \.studyUID)
        for s in studies.sorted(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }) {
            let headings = (headingsByStudy[s.uid] ?? []).sorted { ($0.position, $0.createdAt, $0.uid) < ($1.position, $1.createdAt, $1.uid) }
            rows.append(["id": s.uid, "title": s.title, "query": s.query, "introduction": s.introduction, "created_at": StudyExport.iso(s.createdAt),
                         "updated_at": StudyExport.iso(s.updatedAt), "deleted_at": StudyExport.iso(s.deletedAt),
                         "summary": s.summary, "headings": headings.map(headingRow)])
            for (i, item) in Self.items(s).enumerated() {
                items.append(["study_id": s.uid, "position": i, "kind": item.kind, "locator": json(item.locator), "snapshot": json(item.snapshot),
                              "added_at": item.addedAt])
            }
        }
        return (rows, items)
    }

    /// Studies from an archive, by ID; those already here are left alone. Returns how many came in.
    @MainActor
    static func importRows(_ studies: [[String: Any]], _ items: [[String: Any]], context: ModelContext) -> Int {
        let have = Set(((try? context.fetch(FetchDescriptor<TopicStudy>())) ?? []).map(\.uid))
        var byStudy: [String: [(Int, StudyItem)]] = [:]
        for r in items {
            guard let study = r["study_id"] as? String, let kind = r["kind"] as? String, StudyItem.identity[kind] != nil,
                  let locator = (r["locator"] as? String).flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }) else { continue }
            let snapshot = (r["snapshot"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
            byStudy[study, default: []].append((r["position"] as? Int ?? 0, StudyItem(kind: kind, locator: locator, snapshot: snapshot,
                                                                                       addedAt: r["added_at"] as? String ?? "")))
        }
        var added = 0
        for r in studies {
            guard let uid = r["id"] as? String, let title = r["title"] as? String else { continue }
            // w1-doctrine: headings are their own records. A study already here (CloudKit brought it back
            // before its headings went up) still takes the archive's headings it lacks; importHeadings
            // skips every uid that is here, removed ones too, so nothing doubles and nothing removed returns.
            _ = importHeadings(r["headings"] as? [[String: Any]] ?? [], study: uid, context: context)
            guard !have.contains(uid) else { continue }
            let s = TopicStudy(uid: uid, title: title, query: r["query"] as? String ?? title)
            s.introduction = r["introduction"] as? String ?? ""
            s.summary = r["summary"] as? String ?? ""
            s.itemsJSON = encode((byStudy[uid] ?? []).sorted { $0.0 < $1.0 }.map(\.1))
            s.createdAt = WebImport.date(r["created_at"]) ?? .now
            s.updatedAt = WebImport.date(r["updated_at"]) ?? s.createdAt
            s.deletedAt = WebImport.date(r["deleted_at"])
            context.insert(s)
            added += 1
        }
        return added
    }
}

extension TopicStudies {
    /// The study as Markdown (server/studies.py `markdown`): your introduction, then each item with its words and source.
    @MainActor
    static func markdown(_ study: TopicStudy, _ items: [StudyItem], model: AppModel) -> String {
        var lines = ["# \(study.title)", "", "*A topic study on “\(study.query)”, from Words of Life.*", ""]
        // w1-doctrine: the summary he wrote last comes first, then the introduction, then the items
        // under their headings (items under no heading first).
        if !study.summary.isEmpty { lines += ["**Summary.** " + study.summary, ""] }
        if !study.introduction.isEmpty { lines += [study.introduction, ""] }
        let sections = TopicStudies.outlined(items, headings: model.actions.studyHeadings(study.uid).map(TopicStudies.heading))
        let grouped = sections.contains { $0.heading != nil }
        let h2 = grouped ? "###" : "##"
        for section in sections {
            if let heading = section.heading { lines += ["## \(heading)", ""] }
            for item in section.items {
            switch item.kind {
            case "passage":
                let p = model.passage(OpenLibrary.Ref(book: item.place("book"), start: OpenLibrary.position(item.number("chapter"), item.number("start")),
                                                      finish: OpenLibrary.position(item.number("chapter"), item.number("end"))), most: 40)
                lines += ["\(h2) \(p.label)", "", p.verses.map { "<sup>\($0.verse)</sup>\($0.text)" }.joined(separator: " "), ""]
                if let reasons = item.snapshot["reasons"] as? [String], !reasons.isEmpty { lines += ["*" + reasons.joined(separator: "; ") + "*", ""] }
            case "note":
                let note = model.actions.note(item.place("note_id"))
                let body = note.flatMap { $0.deletedAt == nil ? model.actions.body($0) : nil } ?? item.text("body")
                lines += ["\(h2) Your note on \(item.text("label"))", "", body, ""]
            case "topic":
                let headings = (item.snapshot["headings"] as? [String] ?? []).joined(separator: "; ")
                lines += ["\(h2) Topic: \(item.text("name")) (\(item.text("source_name")))", ""] + (headings.isEmpty ? [] : [headings, ""])
            case "article":
                lines += ["\(h2) \(item.text("title")) (\(item.text("source_name")))", "", item.text("text").isEmpty ? item.text("snippet") : item.text("text"), ""]
            case "confession":
                lines += ["\(h2) \(item.text("document")) \(item.text("label"))", ""] + (item.text("question").isEmpty ? [] : ["**\(item.text("question"))**", ""])
                    + [item.text("text"), ""]
            case "father":
                lines += ["\(h2) \(item.text("father")) on \(item.text("on"))", "", item.text("text"), "", "*\(item.text("title"))*", ""]
            case "vault":
                let place = [item.text("collection"), item.text("date")].filter { !$0.isEmpty }.joined(separator: ", ")
                lines += ["\(h2) \(item.text("title"))" + (place.isEmpty ? "" : " (\(place))"), "", item.text("excerpt"), "",
                          "*From your Obsidian vault: \(item.place("path"))*", ""]
            default: break
            }
            }
        }
        lines += ["---", "Scripture: \(StudyBible.id). Library excerpts as they read when chosen; their sources are named with each."]
        return lines.joined(separator: "\n")
    }

    /// A study's file name (server/studies.py `safe_filename`), as the Archive and the web app's
    /// download name it.
    static func filename(_ title: String) -> String {
        let name = title.replacing(#/[\\\/:*?"<>|\x00-\x1f]/#, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let words = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String((words.isEmpty ? "Study" : words).prefix(100)) + ".md"
    }

    /// The study on white paper, as the web app prints it: title, introduction, then each item as
    /// it reads now (passages in your NASB95, notes as they are, excerpts as chosen).
    @MainActor
    static func printable(_ study: TopicStudy, _ items: [StudyItem], model: AppModel, drawing: (String) -> String = { _ in "" }) -> String {
        let h = StudyDocument.html
        var parts = ["<html><head><meta charset=\"utf-8\"><style>",
                     "body{font-family:\(ReadingStyle.printFontFamily);font-size:12pt;color:#1f2a25;background:#fff}",
                     "h1{font-size:20pt;margin:0} h2{font-size:13pt;color:#2f7d4f;margin:16pt 0 3pt}",
                     ".small{font-size:9pt;color:#666} .why{font-style:italic;font-size:10pt;color:#555}",
                     "</style></head><body>",
                     "<h1>\(h(study.title))</h1>",
                     "<p class=\"small\">A topic study on “\(h(study.query))” · \(items.count) \(items.count == 1 ? "item" : "items")</p>"]
        // w1-doctrine: summary, introduction, then the items under their headings.
        if !study.summary.isEmpty { parts.append("<p><b>Summary.</b> \(h(study.summary))</p>") }
        if !study.introduction.isEmpty { parts.append("<p>\(StudyDocument.noteHTML(study.introduction, drawing: drawing))</p>") }
        let sections = TopicStudies.outlined(items, headings: model.actions.studyHeadings(study.uid).map(TopicStudies.heading))
        let rows = sections.flatMap { section in
            (section.heading.map { [StudyItem(kind: "heading", locator: [:], snapshot: ["label": $0], addedAt: "")] } ?? []) + section.items
        }
        func paragraph(_ text: String) -> String { "<p>\(h(text).replacingOccurrences(of: "\n\n", with: "</p><p>").replacingOccurrences(of: "\n", with: "<br>"))</p>" }
        for item in rows {
            switch item.kind {
            case "passage":
                let p = model.passage(OpenLibrary.Ref(book: item.place("book"), start: OpenLibrary.position(item.number("chapter"), item.number("start")),
                                                      finish: OpenLibrary.position(item.number("chapter"), item.number("end"))), most: 40)
                parts.append("<h2>\(h(p.label))</h2>")
                parts.append("<p>" + p.verses.map { "<sup>\($0.verse)</sup>\(h($0.text))" }.joined(separator: " ") + "</p>")
                if let reasons = item.snapshot["reasons"] as? [String], !reasons.isEmpty { parts.append("<p class=\"why\">\(h(reasons.joined(separator: "; ")))</p>") }
            case "note":
                let note = model.actions.note(item.place("note_id"))
                let body = note.flatMap { $0.deletedAt == nil ? model.actions.body($0) : nil } ?? item.text("body")
                parts.append("<h2>Your note on \(h(item.text("label")))</h2>")
                parts.append("<p>\(StudyDocument.noteHTML(body, drawing: drawing))</p>")
            case "topic":
                parts.append("<h2>Topic: \(h(item.text("name"))) (\(h(item.text("source_name"))))</h2>")
                let headings = (item.snapshot["headings"] as? [String] ?? []).joined(separator: "; ")
                if !headings.isEmpty { parts.append("<p class=\"small\">\(h(headings))</p>") }
            case "article":
                parts.append("<h2>\(h(item.text("title"))) (\(h(item.text("source_name"))))</h2>")
                parts.append(paragraph(item.text("text").isEmpty ? item.text("snippet") : item.text("text")))
            case "confession":
                parts.append("<h2>\(h(item.text("document"))) \(h(item.text("label")))</h2>")
                if !item.text("question").isEmpty { parts.append("<p><b>\(h(item.text("question")))</b></p>") }
                parts.append(paragraph(item.text("text")))
            case "father":
                parts.append("<h2>\(h(item.text("father"))) on \(h(item.text("on")))</h2>")
                parts.append(paragraph(item.text("text")))
                parts.append("<p class=\"small\">\(h(item.text("title")))</p>")
            case "vault":
                let place = [item.text("collection"), item.text("date")].filter { !$0.isEmpty }.joined(separator: ", ")
                parts.append("<h2>\(h(item.text("title")))" + (place.isEmpty ? "" : " (\(h(place)))") + "</h2>")
                parts.append(paragraph(item.text("excerpt")))
                parts.append("<p class=\"small\">From your Obsidian vault: \(h(item.place("path")))</p>")
            case "heading":
                parts.append("<h1 style=\"font-size:16pt;margin-top:20pt\">\(h(item.text("label")))</h1>")
            default: break
            }
        }
        parts.append("<hr><p class=\"small\">Scripture: \(StudyBible.id). Library excerpts as they read when chosen; each names its source.</p></body></html>")
        return parts.joined(separator: "\n")
    }
}

extension StudyActions {
    func topicStudies() -> [TopicStudy] { fetch(TopicStudy.self).sorted { $0.updatedAt > $1.updatedAt } }
    func topicStudy(_ uid: String) -> TopicStudy? { fetch(TopicStudy.self, #Predicate { $0.uid == uid }).first }

    private func studyTitle(_ value: String) throws -> String {
        let title = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...120).contains(title.count) else { throw Problem.message("Give the study a title of up to 120 characters") }
        return title
    }

    /// Items checked as studies.py `check_item` checks them: a known kind, its reference there, a
    /// passage in the library, a note that exists (and the revision chosen); the same thing once,
    /// keeping when each was first added.
    func checkedItems(_ items: [StudyItem], library: Library, existing: [StudyItem] = []) throws -> [StudyItem] {
        guard items.count <= TopicStudies.mostItems else { throw Problem.message("A study holds up to \(TopicStudies.mostItems) items") }
        let added = Dictionary(existing.map { ($0.key, $0.addedAt) }, uniquingKeysWith: { a, _ in a })
        var out: [StudyItem] = [], seen = Set<String>()
        for var item in items {
            guard let fields = StudyItem.identity[item.kind] else { throw Problem.message("Unknown kind of study item") }
            if fields.contains(where: { "\(item.locator[$0] ?? "")".isEmpty }) {
                throw Problem.message("A \(item.kind) in the study is missing its reference")
            }
            guard TopicStudies.json(item.snapshot).count <= TopicStudies.snapshotLimit else { throw Problem.message("A study item is too long") }
            if item.kind == "passage" {
                let book = item.place("book"), chapter = item.number("chapter"), start = item.number("start"), end = item.number("end")
                guard end >= start, let c = library.chapter(book, chapter), c.verses.contains(where: { (start...end).contains($0.number) }) else {
                    throw Problem.message("A passage in the study is not in your library")
                }
                item.locator = ["book": book, "chapter": chapter, "start": start, "end": end]
            }
            if item.kind == "note" {
                guard let note = note(item.place("note_id")) else { throw Problem.message("A note in the study no longer exists") }
                item.locator = ["note_id": note.uid, "revision": (item.locator["revision"] as? String) ?? current(note)?.uid ?? ""]
            }
            guard seen.insert(item.key).inserted else { continue }
            item.addedAt = added[item.key] ?? (item.addedAt.isEmpty ? TopicStudies.now : item.addedAt)
            out.append(item)
        }
        return out
    }

    @discardableResult
    func createStudy(title: String, query: String, introduction: String, items: [StudyItem], library: Library) throws -> TopicStudy {
        try requireHistoryNow()

        let name = try studyTitle(title.isEmpty ? query : title)
        let intro = introduction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard intro.count <= 20000 else { throw Problem.message("The introduction is too long") }
        let study = TopicStudy(title: name, query: String(query.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200)))
        study.introduction = intro
        study.itemsJSON = TopicStudies.encode(try checkedItems(items, library: library))
        context.insert(study)
        log("study-created", study.uid, name)
        try context.save()
        return study
    }

    /// Rename, rewrite the introduction, or replace the items (in their new order). `expectedTitle`,
    /// `expectedIntroduction`: the field as it was saved when his words were begun; changed since
    /// (another window, another device), the save is refused, so it's never written over unseen (lane
    /// Every tab, Codex). Per field: an item moved or the other field saved doesn't count.
    func updateStudy(_ study: TopicStudy, title: String? = nil, introduction: String? = nil, items: [StudyItem]? = nil,
                     expectedTitle: String? = nil, expectedIntroduction: String? = nil,
                     expectedSummary: String? = nil, summary: String? = nil, library: Library) throws {
        try requireHistoryNow()

        guard study.deletedAt == nil else { throw Problem.message("That study is not found (it may be removed)") }
        if let expectedTitle, study.title != expectedTitle { throw TopicStudies.ChangedElsewhere() }
        if let expectedIntroduction, study.introduction != expectedIntroduction { throw TopicStudies.ChangedElsewhere() }
        if let expectedSummary, study.summary != expectedSummary { throw TopicStudies.ChangedElsewhere() }
        if let title { study.title = try studyTitle(title) }
        if let introduction {
            let text = introduction.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count <= 20000 else { throw Problem.message("The introduction is too long") }
            study.introduction = text
        }
        if let summary {
            let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count <= 20000 else { throw Problem.message("The summary is too long") }
            study.summary = text
        }
        if let items { study.itemsJSON = TopicStudies.encode(try checkedItems(items, library: library, existing: TopicStudies.items(study))) }
        study.updatedAt = .now
        log("study-changed", study.uid, study.title)
        try context.save()
    }

    /// What adding to a study did: how many went in, how many it held already, the passages not in
    /// this device's library (named, left out).
    struct StudyAddition: Equatable {
        var added = 0
        var alreadyThere = 0
        var notInLibrary: [String] = []
    }

    /// Adds items after what a study holds (lane library-fixes: the Topic Guide's Add, Cross refs'
    /// chosen references, a clipping's passage), reading the study's items now, in this call, never a
    /// list captured earlier (updateStudy replaces the whole list, and every window shares one
    /// context). Items it holds are left out; a passage not in the library is named and left out; the
    /// room is counted after that, and a batch that doesn't fit is refused whole.
    @discardableResult
    func addToStudy(_ uid: String, items: [StudyItem], library: Library) throws -> StudyAddition {
        try requireHistoryNow()

        guard let study = topicStudy(uid), study.deletedAt == nil else { throw Problem.message("That study is not found (it may be removed)") }
        let held = TopicStudies.items(study)
        let heldKeys = Set(held.map(\.key))
        var result = StudyAddition(), fresh: [StudyItem] = [], seen = heldKeys
        for item in items {
            if seen.contains(item.key) {
                if heldKeys.contains(item.key) { result.alreadyThere += 1 }
                continue
            }
            if item.kind == "passage" {
                let start = item.number("start"), end = item.number("end")
                guard end >= start, let c = library.chapter(item.place("book"), item.number("chapter")),
                      c.verses.contains(where: { (start...end).contains($0.number) }) else {
                    result.notInLibrary.append(item.reference)
                    continue
                }
            }
            seen.insert(item.key)
            fresh.append(item)
        }
        let room = max(0, TopicStudies.mostItems - held.count)
        guard fresh.count <= room else {
            throw Problem.message("“\(study.title)” has room for \(room) more; untick \(fresh.count - room)")
        }
        guard !fresh.isEmpty else { return result }
        try updateStudy(study, items: held + fresh, library: library)
        result.added = fresh.count
        return result
    }

    func removeStudy(_ study: TopicStudy, restore: Bool = false) throws {
        try requireHistoryNow()

        study.deletedAt = restore ? nil : .now
        study.updatedAt = .now
        log(restore ? "study-restored" : "study-removed", study.uid, study.title)
        try context.save()
    }
}

/// The guide and its foot bar share one query/selection state. A cancelled result cannot reset it.
@Observable final class GuideSelection {
    var picked: [String: StudyItem] = [:]
    var title = ""
    var into: String?
    var saveAsked = 0
    var savedLine = ""
    var savedUID: String?
    var looking = false
    private var suggestedTitle = ""
    private var savedKeys: Set<String> = []
    private var savedTitle: String?
    private var requestID = UUID()
    var canSave: Bool { !looking && !picked.isEmpty && (Set(picked.keys) != savedKeys || title != savedTitle) }

    @discardableResult
    func beginQuery(_ query: String) -> UUID {
        requestID = UUID()
        let followsQuery = title.isEmpty || title == suggestedTitle
        suggestedTitle = query.prefix(1).uppercased() + query.dropFirst()
        if followsQuery { title = suggestedTitle }
        looking = !query.isEmpty
        if query.isEmpty { picked = [:] }
        savedLine = ""; savedUID = nil
        savedKeys = []; savedTitle = nil
        return requestID
    }
    @discardableResult
    func receive(_ shown: [StudyItem], for request: UUID) -> Bool {
        guard request == requestID, looking else { return false }
        let visible = Dictionary(shown.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        picked = picked.compactMapValues { visible[$0.key] }
        looking = false
        return true
    }
    func didSave() { savedKeys = Set(picked.keys); savedTitle = title }
}
