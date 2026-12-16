import Foundation
import SwiftData

/// Changes from Claude (docs/claude-ops.md), as the task tracker's ops files: `wol ops` and the MCP tool
/// `change_study` write a file to Native/Ops; the Mac app checks every op against the study (and
/// what earlier ops in the file will make), and only then runs them, each through StudyActions as
/// if the author had made the change: logged in History, synced, in the archive. A report goes back
/// to Native/Ops/Reports. Notes Claude writes are kept as accepted drafts, so a note's history
/// says who wrote it. Nothing is ever deleted for good: notes go to Trash, notebooks, tags,
/// links, plans and studies are removed (restorable).
@MainActor
struct ClaudeOps {
    nonisolated static var folder: URL { Store.folder.appending(path: "Ops", directoryHint: .isDirectory) }
    nonisolated static func reports(in folder: URL) -> URL { folder.appending(path: "Reports", directoryHint: .isDirectory) }

    let model: AppModel
    let id: String
    let author: String
    let modelName: String
    let request: String
    let sources: [String]
    var actions: StudyActions { model.actions }

    struct Outcome {
        var index: Int
        var op: String
        /// "did", "skip" (already so), "would" (a dry run's), or "problem".
        var status: String
        var detail: String
        var made: [String: String] = [:]

        var row: [String: Any] { ["index": index, "op": op, "status": status, "detail": detail, "made": made] }
    }

    struct Report {
        var id: String
        var dryRun = false
        var ran = false
        var outcomes: [Outcome] = []
        var problems: [String] = []
        /// Whether a note or highlight changed in this book and chapter (the reader reloads it).
        var archive: [String: Any]?
        var chapters: Set<String> = []

        var row: [String: Any] {
            var value: [String: Any] = ["id": id, "dry_run": dryRun, "ran": ran, "results": outcomes.map(\.row), "problems": problems,
             "changed": outcomes.filter { $0.status == "did" }.count, "finished_at": TopicStudies.now]
            if let archive { value["archive"] = archive }
            return value
        }
    }

    /// What earlier ops in the file will make, so later ones can use it before it exists.
    final class Plan {
        var bookOutlineSplits = Set<String>() // w1-bookpage: paragraph starts a split earlier in this plan makes
        var prayerValues: [String: PrayerOpValue] = [:]
        var prayerJoinTargets = Set<String>()
        var prayerWU2Versions: [String: [PrayerWU2OpVersion]] = [:]
        var prayerStateTransitions = Set<String>()
        var prayerIndex: PrayerOpIndex?
        var prayerExactOnly = false
        var prayerSourceOwners: [PrayerImportSource.Identity: String] = [:]
        // NFC identities; retain accepted source aliases after real path renames.
        var prayerImports: [String: [PrayerImportSource]] = [:]
        var prayerUpdates: [String: String] = [:]
        var prayerEvents = Set<String>()
        var prayerEventValues: [String: Prayers.Event] = [:]
        var prayerEventCancellations: [String: Bool] = [:]
        var prayerUpdateValues: [String: PrayerOpUpdateValue] = [:]
        var prayerPolicy: Prayers.Settings?
        var assumedPrayerUIDs = Set<String>()
        var meaningValues: [String: MeaningOpValue] = [:]
        var meaningAliases: [String: String] = [:]
        var notebooks = Set<String>()
        var tags = Set<String>()
        var studies = Set<String>()
        var boardTitles = Set<String>()
        var boardAliasToPlanKey: [String: String] = [:]
        var madeBoards: [String: String] = [:]
        var boardPlannedLiveCards: [String: Set<String>] = [:]
        var boardPlannedRemovedCards: [String: Set<String>] = [:]
        var boardPlannedCardLoaded = Set<String>()
        /// Cards whose words an earlier op of this batch changes, so `expected` is checked when the op runs.
        var boardEditedCards = Set<String>()
        var boardPlannedArrows: [String: [String: (from: String, to: String, live: Bool, removedByCardID: String?)]] = [:]
        var boardArrowAliasToKey: [String: String] = [:]
        var madeBoardCards: [String: String] = [:]
        var madeBoardArrows: [String: String] = [:]
        /// Lane study-board-zones: each planned or existing board's book (by its plan key), and the
        /// zones made in the batch by alias or name (board key + "|" + name, lowercased) → leaf uid.
        var boardBooks: [String: String] = [:]
        var plannedZones = Set<String>()
        var madeZones: [String: String] = [:]
        var arcAliases = Set<String>()
        var arcTitles = Set<String>()
        var arcAliasToPlanKey: [String: String] = [:]
        var arcTitleToPlanKey: [String: String] = [:]
        var arcPlannedProps: [String: [ArcProposition]] = [:]
        var arcPlannedRels: [String: [ArcRelation]] = [:]
        var arcRelationAliasToID: [String: String] = [:]
        var arcPlannedLoaded = Set<String>()
        var madeArcs: [String: String] = [:]
        var madeArcRelations: [String: String] = [:]
        var aliases = Set<String>()
        /// "as" names given to notes this run made, to their uids.
        var made: [String: String] = [:]
        /// Sermons earlier ops make: their "as" names, and their titles (as keys).
        var sermonAliases = Set<String>()
        var recordings: [String: (choice: SermonRecordings.Choice?, removed: Bool)] = [:]
        var sermonTitles = Set<String>()
        /// "as" names given to sermons this run made, to their uids.
        var madeSermons: [String: String] = [:]
        /// Chapters whose notes or highlights changed ("book|chapter"), for the reader to reload.
        var touched = Set<String>()
        /// Study arrangements earlier ops make (their names as keys), for `open`.
        var arrangements = Set<String>()
        /// `convertHandwriting`: the drawings ops in this run replaced (each Save of a page is a new
        /// drawing), old ID to new, so a later op on the same page finds it; and, while checking,
        /// each page's strokes as the earlier ops will leave them (by the ID the file was checked on).
        var replacedDrawings: [String: String] = [:]
        var convertedStrokes: [String: [DrawingData.Stroke]] = [:]
        func touch(_ anchor: Anchor) {
            guard anchor.resource == StudyBible.id else { return }
            for chapter in anchor.chapter...max(anchor.chapter, anchor.endChapter ?? anchor.chapter) { touched.insert("\(anchor.book)|\(chapter)") }
        }

        /// The drawing an ID has become after this run's conversions so far.
        func latest(_ drawing: String) -> String {
            var id = drawing, seen = Set<String>()
            while let next = replacedDrawings[id], seen.insert(id).inserted { id = next }
            return id
        }
    }

    struct Step {
        var outcome: Outcome
        /// Nil when there's nothing to do (already so).
        var run: (() throws -> Outcome)?
    }

    typealias Problem = StudyActions.Problem
    static let maxOps = 500

    // MARK: Files

    /// Runs every ops file waiting in the folder (oldest name first), writes each report and
    /// removes the file. `beforeReports` runs once the changes are saved and before the reports
    /// are written, so the archive `wol` reads has them when the report arrives.
    static let maxFileBytes = 4_000_000
    static let maxAnchorWords = 10_000

    /// Strictly confines report filenames to simple single-segment names inside `Reports/`.
    static func safeReportID(_ raw: String?, fallback: String) -> String {
        func clean(_ value: String) -> String? {
            let trimmed = String(value.prefix(100))
            guard !trimmed.isEmpty, !trimmed.hasPrefix("."), !trimmed.contains(".."),
                  trimmed.unicodeScalars.allSatisfy({ ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") || $0 == "." || $0 == "_" || $0 == "-" }) else {
                return nil
            }
            return trimmed
        }
        if let raw, let ok = clean(raw) { return ok }
        if let ok = clean(fallback) { return ok }
        return UUID().uuidString.lowercased()
    }

    /// Regular file (not a symlink) within `maxFileBytes`, so a FIFO, symlink, or huge file cannot stall the main thread.
    static func checkedRegularFile(_ url: URL, maxBytes: Int = maxFileBytes) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              (values.fileSize ?? 0) <= maxBytes else { return nil }
        guard let data = try? Data(contentsOf: url), data.count <= maxBytes else { return nil }
        return data
    }

    @discardableResult
    static func take(from folder: URL = ClaudeOps.folder, model: AppModel, beforeReports: () -> Void = {}) -> [Report] {
        // w1-navigation: Claude's changes keep no passing place tab (App/PlaceTabs.swift).
        model.changesNotHis += 1
        defer { model.changesNotHis -= 1 }
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return [] }
        var reports: [(URL, Report, Bool)] = []
        for file in files {
            let name = safeReportID(file.deletingPathExtension().lastPathComponent, fallback: UUID().uuidString.lowercased())
            guard let data = checkedRegularFile(file), let object = try? JSONSerialization.jsonObject(with: data) else {
                reports.append((file, Report(id: name, problems: ["The file isn't JSON"]), true))
                continue
            }
            reports.append((file, run(object, name: name, model: model), false))
        }
        if reports.contains(where: { $0.1.ran }) {
            model.changed()
            if reports.contains(where: { r in r.1.chapters.contains("\(model.location.book)|\(model.location.chapter)") }) {
                model.loadChapter()
            }
        }
        beforeReports()
        for i in reports.indices where reports[i].1.ran {
            reports[i].1.archive = model.keepsArchive ? NativeArchive.lastStatus : ["state": "off"]
        }
        let out = ClaudeOps.reports(in: folder)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let outDir = out.standardizedFileURL
        for i in reports.indices {
            let file = reports[i].0
            let malformed = reports[i].2
            if malformed {
                let aside = folder.appending(path: "Refused", directoryHint: .isDirectory)
                do {
                    try fm.createDirectory(at: aside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    var dest = aside.appending(path: file.lastPathComponent)
                    while fm.fileExists(atPath: dest.path) {
                        dest = aside.appending(path: file.deletingPathExtension().lastPathComponent + "-" + UUID().uuidString.prefix(8).lowercased() + ".json")
                    }
                    try fm.moveItem(at: file, to: dest)
                } catch {
                    // Never delete the malformed source on quarantine failure; preserve it and report the error.
                    reports[i].1.problems.append("Couldn't move malformed file into Ops/Refused; original kept in place: \(error.localizedDescription)")
                    Store.log.error("ClaudeOps quarantine failed for \(file.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            } else {
                try? fm.removeItem(at: file)
            }
            let report = reports[i].1
            let safeID = safeReportID(report.id, fallback: UUID().uuidString.lowercased())
            let hidden = outDir.appending(path: ".\(safeID).json.tmp").standardizedFileURL
            let target = outDir.appending(path: "\(safeID).json").standardizedFileURL
            if hidden.deletingLastPathComponent() == outDir, target.deletingLastPathComponent() == outDir,
               let data = try? JSONSerialization.data(withJSONObject: report.row, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: hidden)
                try? fm.removeItem(at: target)
                try? fm.moveItem(at: hidden, to: target)
            }
        }
        prune(out)
        return reports.map(\.1)
    }

    /// Reports older than 30 days go.
    static func prune(_ folder: URL, now: Date = .now) {
        let fm = FileManager.default
        for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(date) > 30 * 86_400 { try? fm.removeItem(at: file) }
        }
    }

    /// One ops file: `{"id", "author", "model", "request", "dryRun", "ops": […]}`, or a bare list of ops.
    static func run(_ object: Any, name: String, model: AppModel) -> Report {
        let file = object as? [String: Any] ?? [:]
        let ops = (object as? [Any]) ?? (file["ops"] as? [Any]) ?? []
        let id = safeReportID(file["id"] as? String, fallback: name)
        var report = Report(id: id, dryRun: (file["dryRun"] as? Bool) ?? (file["dry_run"] as? Bool) ?? false)
        guard model.historyIsNow else { report.problems = ["Back to Now before running ops."]; return report }
        func text(_ key: String) -> String { ((file[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let author = text("author").isEmpty ? "Claude" : text("author")
        let modelName = text("model"), request = text("request")
        guard (1...60).contains(author.count), (1...100).contains(modelName.count), (1...2000).contains(request.count) else {
            report.problems = ["An ops file names its model and the request it carries out (as a draft does)"]
            return report
        }
        guard !ops.isEmpty else { report.problems = ["The file has no ops"]; return report }
        guard ops.count <= maxOps else { report.problems = ["Up to \(maxOps) ops in a file"]; return report }
        let sources = (file["cites"] as? [String] ?? []).prefix(50).map { String($0.prefix(200)) }
        // Writing on the page waiting to be kept is kept first, so Claude reads and changes the study as it is.
        guard model.drainPageWritingChecked() else { report.problems = ["Keep pending writing before running ops"]; return report }
        let runner = ClaudeOps(model: model, id: id, author: author, modelName: modelName, request: request, sources: Array(sources))
        let assumptions = file["assumeUIDs"] as? [String] ?? []
        if let raw = file["assumeUIDs"], !(raw is [String]) || assumptions.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            report.problems = ["assumeUIDs must be a list of nonempty UID strings"]
            return report
        }
        return runner.run(ops, into: report, assumeUIDs: report.dryRun ? assumptions : [])
    }

    /// Check every op first; with no problems (and not a dry run), run them in order.
    func run(_ ops: [Any], into start: Report, assumeUIDs: [String] = []) -> Report {
        var report = start
        guard model.historyIsNow else { report.problems = ["Back to Now before running ops."]; return report }
        let plan = Plan()
        if report.dryRun { plan.assumedPrayerUIDs = Set(assumeUIDs) }
        var steps: [Step] = []
        for (i, raw) in ops.enumerated() {
            let op = raw as? [String: Any] ?? [:]
            let name = (op["op"] as? String) ?? "?"
            do {
                steps.append(try check(i + 1, name, op, plan))
            } catch {
                report.problems.append("op \(i + 1) (\(name)): \(error.localizedDescription)")
                report.outcomes.append(Outcome(index: i + 1, op: name, status: "problem", detail: error.localizedDescription))
            }
        }
        guard report.problems.isEmpty else { return report }
        if report.dryRun {
            report.outcomes = steps.map { s in var o = s.outcome; if s.run != nil { o.status = "would" }; return o }
            return report
        }
        if steps.allSatisfy({ $0.run == nil }) {
            report.ran = true
            report.outcomes = steps.map(\.outcome)
            return report
        }
        actions.log("claude-ops", id, String("\(modelName): \(request)".prefix(300)))
        try? model.context.save()
        report.ran = true
        for step in steps {
            guard let run = step.run else { report.outcomes.append(step.outcome); continue }
            do {
                var outcome = try FeatureUse.$isClaude.withValue(true) { try run() }
                if outcome.status == "did" { FeatureUse.countClaudeOperation(step.outcome.op) }
                outcome.index = step.outcome.index
                outcome.op = step.outcome.op
                report.outcomes.append(outcome)
            } catch {
                model.context.rollback()
                let message = "op \(step.outcome.index) (\(step.outcome.op)): \(error.localizedDescription) — the ops before it ran; none after it"
                report.problems.append(message)
                report.outcomes.append(Outcome(index: step.outcome.index, op: step.outcome.op, status: "problem", detail: error.localizedDescription))
                break
            }
        }
        report.chapters = plan.touched
        return report
    }

    // MARK: Values

    private func string(_ op: [String: Any], _ key: String) -> String? {
        guard let value = op[key], !(value is NSNull) else { return nil }
        let text = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func flag(_ op: [String: Any], _ key: String) -> Bool { (op[key] as? Bool) ?? false }

    /// A note's "title" (idea 6), tidied as the app keeps it: nil when the op gives none, "" to
    /// take one off.
    private func title(_ op: [String: Any]) throws -> String? {
        guard let value = op["title"], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw Problem.message("A title is text (“title”)") }
        return try StudyActions.cleanTitle(text)
    }

    private func number(_ op: [String: Any], _ key: String) throws -> Int? {
        guard let value = op[key], !(value is NSNull) else { return nil }
        if let n = value as? Int { return n }
        if let s = value as? String, let n = Int(s) { return n }
        throw Problem.message("“\(key)” should be a whole number")
    }

    private func strings(_ op: [String: Any], _ key: String) -> [String] {
        if let list = op[key] as? [Any] { return list.map { "\($0)".trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        return string(op, key).map { [$0] } ?? []
    }

    private func required(_ op: [String: Any], _ key: String, _ what: String) throws -> String {
        guard let value = string(op, key) else { throw Problem.message("Give \(what) (“\(key)”)") }
        return value
    }

    private func key(_ name: String) -> String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }

    /// Commentaries by id or name, in order, each once (lane Commentary order).
    private func commentaryWorks(_ given: [Any], field: String) throws -> [OpenLibrary.Source] {
        let library = model.commentaryWorks
        var works: [OpenLibrary.Source] = []
        for value in given {
            guard let asked = value as? String, !asked.isEmpty else { throw Problem.message("Each of “\(field)” is a commentary's id or name") }
            let byID = library.first { $0.id == asked }
            let byName = library.first { (w: OpenLibrary.Source) -> Bool in
                w.short.caseInsensitiveCompare(asked) == .orderedSame || w.name.caseInsensitiveCompare(asked) == .orderedSame
            }
            guard let work = byID ?? byName else { throw Problem.message("No commentary called “\(asked)” in the library") }
            if !works.contains(work) { works.append(work) }
        }
        return works
    }

    /// The commentary template an op names (`template`, by id or name; left out, Your order): its uid,
    /// or nil with the name for a new one (`making`). A name two kept templates share is refused, and
    /// a removed template's name never brings it back (a new one is made); its id is refused, so a
    /// template is never named after a uid. "Your order" names the first template even once renamed,
    /// while no other is called that.
    private func commentaryTemplate(_ op: [String: Any], making: Bool) throws -> (uid: String?, name: String) {
        let templates = actions.commentaryTemplates()
        let mine = templates.first { $0.uid == CommentaryOrder.mine }?.name ?? CommentaryOrder.firstName
        guard let asked = string(op, "template") else { return (CommentaryOrder.mine, mine) }
        if let byID = templates.first(where: { $0.uid == asked }) { return (byID.uid, byID.name) }
        if actions.removedCommentaryTemplates().contains(where: { $0.uid == asked }) {
            throw Problem.message("That template was removed; restoreCommentaryTemplate brings it back")
        }
        let named = templates.filter { $0.name.caseInsensitiveCompare(asked) == .orderedSame }
        if named.count > 1 { throw Problem.message("More than one template is called “\(asked)”; give its id") }
        if let one = named.first { return (one.uid, one.name) }
        if asked.caseInsensitiveCompare(CommentaryOrder.firstName) == .orderedSame { return (CommentaryOrder.mine, mine) }
        guard making else { throw Problem.message("No template called “\(asked)”") }
        return (nil, asked)
    }

    // MARK: Passages and words

    private var bookList: [(name: String, chapters: Int)] { model.books.map { ($0.name, $0.chapters) } }

    func passage(_ text: String) throws -> PassageRef {
        switch References.parse(text, books: bookList) {
        case .passage(let ref): return ref
        case .problem(let problem): throw Problem.message("“\(text)”: \(problem)")
        case nil: throw Problem.message("“\(text)” isn't a passage of the Bible here")
        }
    }

    func chapter(_ book: String, _ number: Int) throws -> Library.Chapter {
        guard let chapter = model.library.chapter(book, number) else { throw Problem.message("\(book) \(number) isn't in your library") }
        return chapter
    }

    /// Verses within one chapter: a whole chapter, or verse to verse.
    func verses(_ text: String) throws -> (chapter: Library.Chapter, start: Int, end: Int) {
        let ref = try passage(text)
        guard ref.endChapter == nil else { throw Problem.message("“\(text)” crosses chapters; keep it within one") }
        let chapter = try chapter(ref.book, ref.chapter)
        let start = ref.verse ?? 1
        let end = ref.endVerse ?? ref.verse ?? (chapter.verses.last?.number ?? 1)
        return (chapter, start, end)
    }

    /// The words a note or highlight sits on: whole verses, or `words` within them (server/drafts.py
    /// `anchor_for_words`: spacing and line breaks match any spacing, curly and straight quotes
    /// match each other, the anchor keeps the source's own text).
    func anchor(_ op: [String: Any]) throws -> Anchor {
        if string(op, "book") != nil { return try bookAnchor(op) }
        let reference = try passage(try required(op, "passage", "the passage, e.g. “Rom 8:28”"))
        if reference.endChapter != nil {
            guard string(op, "words") == nil else { throw Problem.message("Give a whole cross-chapter range without words") }
            return try StudyActions.anchor(in: model.library, passage: reference)
        }
        let place = try verses(try required(op, "passage", "the passage, e.g. “Rom 8:28”"))
        guard let words = string(op, "words") else {
            return try StudyActions.anchor(in: place.chapter, start: place.start, end: place.end)
        }
        return try Self.anchor(for: words, occurrence: try number(op, "occurrence"), in: place.chapter, start: place.start, end: place.end)
    }

    /// A book and its page (Reading.swift: your books, the classics, commentaries read through),
    /// from `book` (its title or resource), `page` (a classic's section title or number, a vault
    /// chapter's title, a commentary's "John 3"), `words` on it (`occurrence` when they come more
    /// than once) and `paragraph` to look in one paragraph only.
    func book(_ op: [String: Any]) throws -> (id: Reading.BookID, page: Reading.Page?) {
        let name = try required(op, "book", "the book, by its title")
        guard let id = model.shelf.findBook(name) else { throw Problem.message("No book called “\(name)” (the Library lists them)") }
        guard let pageName = string(op, "page") else { return (id, nil) }
        if id.kind == .otherBook, pageName.contains(":") {
            let parts = pageName.components(separatedBy: ":")
            guard parts.count == 2, let verse = Int(parts[1].trimmingCharacters(in: .whitespaces)), verse > 0 else {
                throw Problem.message("Give a chapter and verse such as Tobit 3:5, or a page with paragraph")
            }
            guard string(op, "op") == "attach", op["words"] == nil else {
                throw Problem.message("Give the chapter as page and the verse as paragraph when selecting words")
            }
            if let paragraph = try number(op, "paragraph"), paragraph != verse {
                throw Problem.message("The page's verse and paragraph must agree")
            }
        }
        guard let pageID = model.shelf.findPage(id, pageName), let page = model.shelf.page(pageID) else {
            throw Problem.message("No page “\(pageName)” in \(model.shelf.info(id)?.title ?? name)")
        }
        return (id, page)
    }

    func bookAnchor(_ op: [String: Any]) throws -> Anchor {
        let (id, found) = try book(op)
        guard let page = found else { throw Problem.message("Give the page (“page”) the words are on") }
        let words = try required(op, "words", "the exact words in the book")
        let paragraph = try number(op, "paragraph")
        if let paragraph, page.paragraph(paragraph) == nil { throw Problem.message("“\(page.title)” has \(page.paragraphs.count) paragraphs") }
        return try Self.anchor(for: words, occurrence: try number(op, "occurrence"), in: page.asChapter,
                               start: paragraph ?? 1, end: paragraph ?? page.paragraphs.count, resource: id.resource,
                               label: "“\(page.title)”")
    }

    static func anchor(for words: String, occurrence: Int?, in chapter: Library.Chapter, start: Int, end: Int,
                       resource: String = StudyBible.id, label given: String? = nil) throws -> Anchor {
        let verses = chapter.verses.filter { (start...max(start, end)).contains($0.number) }
        guard !verses.isEmpty, !verses.contains(where: \.missing) else {
            throw Problem.message("Choose verses that exist and are not missing from the source")
        }
        // Each UTF-16 unit of the verses joined by line breaks, and the verse and offset it stands for.
        var joined: [UInt16] = [], places: [(verse: Int, offset: Int)] = []
        for (i, verse) in verses.enumerated() {
            if i > 0 { joined.append(10); places.append((verse.number, 0)) }
            for (offset, unit) in verse.text.utf16.enumerated() {
                joined.append(unit)
                places.append((verse.number, offset))
            }
        }
        places.append((verses.last!.number, verses.last!.text.utf16.count))
        let folded = String(utf16CodeUnits: joined, count: joined.count).map(\.folded)
        guard words.count <= ClaudeOps.maxAnchorWords else { throw Problem.message("Too many words to anchor to") }
        let pattern = NoteFilter.fold(words).split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: #"\s+"#)
        guard !pattern.isEmpty, let regex = try? NSRegularExpression(pattern: pattern) else { throw Problem.message("Give the words to anchor to") }
        let haystack = folded.joined()
        // Folding lowercases, as the notes list's search does; the anchor is still the source's words.
        let found = regex.matches(in: haystack, range: NSRange(location: 0, length: (haystack as NSString).length))
        let label = given ?? ("\(chapter.book) \(chapter.chapter):\(start)" + (end != start ? "–\(end)" : ""))
        guard !found.isEmpty else { throw Problem.message("Those words are not in \(label)") }
        if occurrence == nil, found.count > 1 { throw Problem.message("Those words appear \(found.count) times in \(label); add “occurrence”: 1–\(found.count)") }
        if let occurrence, !(1...found.count).contains(occurrence) { throw Problem.message("Choose an occurrence from 1 to \(found.count)") }
        let match = found[(occurrence ?? 1) - 1].range
        guard match.location + match.length < places.count else { throw Problem.message("Those words are not in \(label)") }
        let (first, begin) = places[match.location]
        var (last, finish) = places[match.location + match.length]
        if finish == 0, last > first, let previous = verses.last(where: { $0.number < last }) {
            last = previous.number  // the match ended exactly at a verse break
            finish = previous.text.utf16.count
        }
        return try StudyActions.anchor(in: chapter, start: first, end: last, startOffset: begin, endOffset: finish, resource: resource)
    }

    // MARK: Finding things

    private func liveNotebook(_ name: String) -> Notebook? {
        let k = key(name)
        return actions.fetch(Notebook.self).first { $0.deletedAt == nil && ($0.uid == name || key($0.name) == k) }
    }

    private func removedNotebook(_ name: String) -> Notebook? {
        let k = key(name)
        return actions.fetch(Notebook.self).first { $0.deletedAt != nil && ($0.uid == name || key($0.name) == k) }
    }

    private func liveTag(_ name: String) -> Tag? {
        let k = key(String(name.drop { $0 == "#" }))
        return actions.fetch(Tag.self).first { $0.deletedAt == nil && ($0.uid == name || key($0.name) == k) }
    }

    private func removedTag(_ name: String) -> Tag? {
        let k = key(String(name.drop { $0 == "#" }))
        return actions.fetch(Tag.self).first { $0.deletedAt != nil && ($0.uid == name || key($0.name) == k) }
    }

    /// "none", "unfiled" or null: no notebook.
    private func isUnfiled(_ value: String?) -> Bool { value == nil || ["none", "unfiled", "null"].contains(value!.lowercased()) }

    /// By uid or a unique start of one (6 characters or more).
    func byID<T>(_ items: [T], _ ref: String, uid: (T) -> String, what: String) throws -> T {
        if let exact = items.first(where: { uid($0) == ref }) { return exact }
        guard ref.count >= 6 else { throw Problem.message("No \(what) with the ID “\(ref)”") }
        let found = items.filter { uid($0).hasPrefix(ref.lowercased()) }
        guard found.count == 1 else { throw Problem.message(found.isEmpty ? "No \(what) with the ID “\(ref)”" : "“\(ref)” starts more than one \(what)'s ID") }
        return found[0]
    }

    /// A note by ID, ID prefix, or "@name" (one this file made, `as`).
    func note(_ ref: String, plan: Plan) throws -> Note {
        if ref.hasPrefix("@") {
            guard let uid = plan.made[String(ref.dropFirst())], let note = actions.note(uid) else {
                throw Problem.message("“\(ref)” isn't a note made earlier in this file")
            }
            return note
        }
        return try byID(actions.fetch(Note.self), ref, uid: \.uid, what: "note")
    }

    private func checkNote(_ ref: String, plan: Plan) throws {
        if ref.hasPrefix("@") {
            guard plan.aliases.contains(String(ref.dropFirst())) else { throw Problem.message("“\(ref)” isn't a note made earlier in this file") }
        } else {
            _ = try note(ref, plan: plan)
        }
    }

    /// Notes and highlights: a list of IDs (or "@name"s), or `{"tag": …}`, `{"notebook": …}` (or
    /// "unfiled"), `{"passage": …}`, with `"kind": "note"|"highlight"` to narrow. Notes in Trash
    /// only when named by ID.
    func items(_ value: Any?, plan: Plan, checking: Bool) throws -> [StudyActions.Item] {
        if let list = value as? [Any] {
            return try list.map { raw in
                let ref = "\(raw)"
                if checking, ref.hasPrefix("@") {
                    guard plan.aliases.contains(String(ref.dropFirst())) else { throw Problem.message("“\(ref)” isn't a note made earlier in this file") }
                    return StudyActions.Item(type: "note", uid: ref)
                }
                if ref.hasPrefix("@") { return StudyActions.Item(type: "note", uid: try note(ref, plan: plan).uid) }
                if let n = try? byID(actions.fetch(Note.self), ref, uid: \.uid, what: "note") { return StudyActions.Item(type: "note", uid: n.uid) }
                let m = try byID(actions.liveMarks(), ref, uid: \.uid, what: "note or highlight")
                return StudyActions.Item(type: "highlight", uid: m.uid)
            }
        }
        guard let query = value as? [String: Any], !query.isEmpty else {
            throw Problem.message("Give “items”: a list of note or highlight IDs, or {\"tag\": …}, {\"notebook\": …} or {\"passage\": …}")
        }
        let kind = string(query, "kind") ?? "all"
        guard ["all", "note", "notes", "highlight", "highlights"].contains(kind) else { throw Problem.message("“kind” is note, highlight or all") }
        var notes = actions.fetch(Note.self).filter { $0.deletedAt == nil }
        var marks = actions.liveMarks()
        if let tag = string(query, "tag") {
            guard let t = liveTag(tag) else {
                if checking { return [] }  // made by an earlier op, or nothing tagged with it yet
                throw Problem.message("No tag named “\(tag)”")
            }
            let tagged = Set(actions.fetch(Filing.self).filter { $0.tagUID == t.uid && $0.removedAt == nil }.map(\.itemUID))
            notes = notes.filter { tagged.contains($0.uid) }
            marks = marks.filter { tagged.contains($0.uid) }
        }
        if query.keys.contains("notebook") {
            let name = string(query, "notebook")
            if isUnfiled(name) {
                notes = notes.filter { $0.notebookUID == nil }
                marks = marks.filter { $0.notebookUID == nil }
            } else if let nb = liveNotebook(name!) {
                notes = notes.filter { $0.notebookUID == nb.uid }
                marks = marks.filter { $0.notebookUID == nb.uid }
            } else if checking, plan.notebooks.contains(key(name!)) {
                return []
            } else {
                throw Problem.message("No notebook named “\(name!)”")
            }
        }
        if let text = string(query, "passage") {
            let ref = try passage(text)
            let last = ref.endChapter ?? ref.chapter
            // A passage means the Bible: a commentary's or a book's John 3 page has book "John" and
            // chapter 3 too, and a sermon's own pages aren't on any verse (AGENTS.md).
            func inside(_ a: Anchor) -> Bool {
                guard a.resource == StudyBible.id, a.book == ref.book, (ref.chapter...last).contains(a.chapter) else { return false }
                guard let verse = ref.verse, ref.endChapter == nil else { return true }
                return a.end >= verse && a.start <= (ref.endVerse ?? verse)
            }
            notes = notes.filter { inside($0.anchor) }
            marks = marks.filter { inside($0.anchor) }
        }
        let wantNotes = kind != "highlight" && kind != "highlights", wantMarks = kind != "note" && kind != "notes"
        return (wantNotes ? notes.map { StudyActions.Item(type: "note", uid: $0.uid) } : [])
            + (wantMarks ? marks.map { StudyActions.Item(type: "highlight", uid: $0.uid) } : [])
    }

    private func draft(_ ref: String) throws -> Draft { try byID(actions.drafts(), ref, uid: \.uid, what: "draft") }

    /// A question or a prayer (Questions.swift): `question`, a flag's ID (or a unique start of one)
    /// or a typed one's ID; or `note` and `text`, the words of a "?", "Prayer:" or "Answered:" line
    /// in it (or of a flag), with `purpose` ("question" or "prayer") when both have those words.
    func question(_ op: [String: Any], plan: Plan) throws -> QuestionItem {
        if let ref = string(op, "question") {
            if let item = actions.prayer(ref)?.questionItem ?? actions.question(ref) { return item }
            let flags = actions.fetch(QuestionFlag.self).filter { $0.removedAt == nil }
            let f = try byID(flags, ref, uid: \.uid, what: "question, prayer or action")
            guard let item = actions.prayer(f.uid)?.questionItem ?? actions.question(f.uid) else { throw Problem.message("That \(f.purposeKind.noun)'s note or drawing isn't here (in Trash, or not synced yet)") }
            return item
        }
        let noteRef = try required(op, "note", "the question, prayer or action (“question”: its ID), or its note and words (“note”, “text”)")
        let text = try required(op, "text", "the question's, prayer's or action's words (“text”)")
        let n = try note(noteRef, plan: plan)
        let only = try purpose(op)
        guard let item = actions.questionsAndPrayers(of: n).filter({ only == nil || $0.purpose == only }).first(where: { Questions.fold($0.text) == Questions.fold(text) }) else {
            throw Problem.message("The note on \(n.anchor.reference) has no \(only?.noun ?? "question, prayer or action") “\(text)”")
        }
        return item
    }

    /// Answer resolution includes standalone/detached prayers, without requiring a Note. Other
    /// question ops retain their existing scope; lane 5 adds the prayer-specific ops.
    private func prayerForAnswer(_ op: [String: Any], plan: Plan) throws -> PrayerItem? {
        if let ref = string(op, "question") {
            if let item = actions.prayer(ref) { return item }
            if actions.question(ref) != nil { return nil }
            let flags = actions.fetch(QuestionFlag.self).filter { $0.removedAt == nil }
            let flag = try byID(flags, ref, uid: \.uid, what: "question, prayer or action")
            return flag.purposeKind == .prayer ? actions.prayer(flag.uid) : nil
        }
        let item = try question(op, plan: plan)
        return item.purpose == .prayer ? PrayerItem(item, details: actions.prayerDetails(item.id)) : nil
    }

    /// `purpose`: "question", "prayer" or "action" (nil when not given).
    private func purpose(_ op: [String: Any]) throws -> QuestionPurpose? {
        guard let value = string(op, "purpose") else { return nil }
        guard let found = QuestionPurpose(rawValue: value.lowercased()) else { throw Problem.message("“purpose” is question, prayer or action") }
        return found
    }

    /// A sermon (SermonRecord.swift) by ID, a unique start of one, "@name" (one this file made, `as`),
    /// or its title (any case) when only one live sermon has it. Never a journal day (lane journal,
    /// JournalDays.swift): a day's record is a sermon's with a `journal-<day>` uid, and every op that
    /// names a sermon refuses one, by its ID, a start of its ID or a title, so none can retitle it,
    /// date it, give it a main passage (which would put its page on a chapter), put notes in it,
    /// keep an outline or a recording with it, or start a lesson or a study from it. The journal's own
    /// ops name a day (ClaudeOps+Journal.swift).
    func sermon(_ ref: String, plan: Plan) throws -> SermonSession {
        try refuseJournalDay(ref)
        if ref.hasPrefix("@") {
            guard let uid = plan.madeSermons[String(ref.dropFirst())], let found = actions.sermon(uid), !found.isJournalDay else {
                throw Problem.message("“\(ref)” isn't a sermon made earlier in this file")
            }
            return found
        }
        // Every record, Trash included, one per uid (two devices may each have made one), journal days left out.
        let all = actions.everySession().filter { !$0.isJournalDay }
        let titled = all.filter { $0.deletedAt == nil && !$0.title.isEmpty && key($0.title) == key(ref) }
        if titled.count == 1 { return titled[0] }
        if titled.count > 1 { throw Problem.message("\(titled.count) sermons are called “\(ref)”; name one by its ID") }
        // "journa", "journal": the start of every journal day's ID, and of no sermon's.
        if ref.count >= 6, JournalDays.prefix.hasPrefix(ref.lowercased()) { throw Problem.message(Self.journalNotSermon) }
        return try byID(all, ref, uid: \.uid, what: "sermon")
    }

    /// Checks a sermon named by an op is here (or made by an earlier op), and not in Trash.
    func checkSermon(_ ref: String, plan: Plan) throws {
        try refuseJournalDay(ref)
        if ref.hasPrefix("@") {
            guard plan.sermonAliases.contains(String(ref.dropFirst())) else { throw Problem.message("“\(ref)” isn't a sermon made earlier in this file") }
            return
        }
        if plan.sermonTitles.contains(key(ref)), (try? sermon(ref, plan: plan)) == nil { return }
        guard try sermon(ref, plan: plan).deletedAt == nil else { throw Problem.message("The sermon “\(ref)” is in Trash; restore it first") }
    }

    /// Where a note goes in a sermon: `part` (capture, study, discussion), `kind` (note, point) and
    /// `at` (1 for first in its part; last if none).
    private func placing(_ op: [String: Any]) throws -> (part: String, kind: String, index: Int?) {
        let part = string(op, "part") ?? "capture", kind = string(op, "kind") ?? "note"
        guard SermonRecord.parts.contains(part) else { throw Problem.message("“part” is capture, study or discussion") }
        guard SermonRecord.kinds.contains(kind) else { throw Problem.message("“kind” is note or point") }
        let at = try number(op, "at")
        if let at, at < 1 { throw Problem.message("“at” counts from 1") }
        return (part, kind, at.map { $0 - 1 })
    }

    /// A sermon's day: "2026-10-05" or "today"; "" or null clears it (`.some(nil)`); absent, nil.
    private func sermonDay(_ op: [String: Any]) throws -> String?? {
        guard op.keys.contains("date") else { return nil }
        guard let text = string(op, "date") else { return .some(nil) }
        let day = text.lowercased() == "today" ? model.today : text
        guard SermonRecord.day(day) != nil else { throw Problem.message("“date” is a day such as 2026-10-05, or today") }
        return .some(day)
    }

    /// A sermon's main passage: a passage, or "none" / null to clear it; absent, nil.
    /// The `sermon` op's `passages` (lane sermon-passages): a list, or one string split at `;` or
    /// new lines; each checked, the first the main passage. Never with `passage`, never empty (so
    /// it never clears or takes anything off).
    private func sermonPassages(_ op: [String: Any]) throws -> [PassageRef]? {
        guard op.keys.contains("passages") else { return nil }
        guard !op.keys.contains("passage") else {
            throw Problem.message("Give “passage” (the main one) or “passages” (the first main, the rest cited), not both")
        }
        let texts = strings(op, "passages").flatMap { $0.split(whereSeparator: { $0 == ";" || $0.isNewline }) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !texts.isEmpty else { throw Problem.message("“passages” is empty: give the main passage first, then any others") }
        var refs: [PassageRef] = []
        for text in texts {
            let r = try passage(text)
            _ = try chapter(r.book, r.chapter)
            if !refs.contains(where: { $0.formatted == r.formatted }) { refs.append(r) }
        }
        return refs
    }

    private func mainPassage(_ op: [String: Any]) throws -> PassageRef?? {
        guard op.keys.contains("passage") else { return nil }
        guard let text = string(op, "passage"), text.lowercased() != "none" else { return .some(nil) }
        let ref = try passage(text)
        _ = try chapter(ref.book, ref.chapter)
        return .some(ref)
    }

    private func plans() -> [ReadingPlan] { actions.fetch(ReadingPlan.self).sorted { $0.createdAt > $1.createdAt } }

    private func readingPlan(_ ref: String) throws -> ReadingPlan {
        if let named = plans().first(where: { key($0.name) == key(ref) }) { return named }
        return try byID(plans(), ref, uid: \.uid, what: "reading plan")
    }

    private func study(_ ref: String) -> TopicStudy? {
        actions.topicStudies().first { $0.uid == ref || key($0.title) == key(ref) }
    }

    private func color(_ value: String?) throws -> String? {
        guard let value else { return nil }
        guard DrawingFormat.highlightColors.contains(value.lowercased()) else {
            throw Problem.message("Highlight colours are " + DrawingFormat.highlightColors.sorted().joined(separator: ", "))
        }
        return value.lowercased()
    }

    private func style(_ value: String?) throws -> String {
        let style = value ?? "fill"
        guard style == "fill" || HighlightStyle.all.isEmpty || HighlightStyle.named(style) != nil else {
            throw Problem.message("“\(style)” isn't one of the highlight styles")
        }
        return style
    }

    private func json(_ list: [String]) -> String {
        String(data: (try? JSONEncoder().encode(list)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
    }

    // MARK: The ops

    func check(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        if name == "bringBack" { return try checkHistoryOp(index, name, op, plan) }
        if name == "restoreHighlight" {
            guard Set(op.keys).isSubset(of: ["op", "highlight"]) else { throw Problem.message("restoreHighlight needs only highlight") }
            return try checkHistoryOp(index, "bringBack", ["op": "bringBack", "highlight": op["highlight"] ?? "", "restore": true], plan)
        }
        if name == "pageWriting", op["earlier"] != nil {
            guard op["earlier"] as? Bool == true, Set(op.keys).isSubset(of: ["op", "writing", "earlier"]) else { throw Problem.message("pageWriting earlier is true, with writing only") }
            return try checkHistoryOp(index, "bringBack", ["op": "bringBack", "writing": op["writing"] ?? ""], plan)
        }
        if let leaf = try checkLeafWritingOp(index, name, op, plan) { return leaf }
        if Self.noteAttachmentOpNames.contains(name) { return try checkNoteAttachmentOp(index, name, op, plan) }
        if Self.noteLayerOpNames.contains(name) { return try checkNoteLayerOp(index, name, op, plan) }
        if Self.leafOpNames.contains(name) { return try checkLeafOp(index, name, op, plan) }
        if Self.studyWorkflowOpNames.contains(name) { return try checkStudyWorkflowOp(index, name, op, plan) }
        if Self.topicStudyOpNames.contains(name) { return try checkTopicStudyOp(index, name, op, plan) } // w1-doctrine
        if Self.lessonOpNames.contains(name) { return try checkLessonOp(index, name, op, plan) }  // Lane w1-lesson
        if Self.ownBookOpNames.contains(name) { return try checkOwnBookOp(index, name, op, plan) }  // Lane own-books
        if Self.journalOpNames.contains(name) { return try checkJournalOp(index, name, op, plan) }  // Lane journal
        if Self.clippingsOpNames.contains(name) { return try checkClippingsOp(index, name, op, plan) }
        if Self.writingOpNames.contains(name) { return try checkWritingOp(index, name, op, plan) }  // w1-writing
        if Self.pageWritingOpNames.contains(name) { return try checkPageWritingOp(index, name, op, plan) }
        if Self.verseCardOpNames.contains(name) { return try checkVerseCardOp(index, name, op, plan) }
        if Self.studyBoardOpNames.contains(name) { return try checkStudyBoardOp(index, name, op, plan) }
        if Self.bookOutlineOpNames.contains(name) { return try checkBookOutlineOp(index, name, op, plan) } // w1-bookpage
        if Self.discourseArcOpNames.contains(name) { return try checkDiscourseArcOp(index, name, op, plan) }
        // w1-inductive: a word highlighted through a book (ClaudeOps+KeyWords.swift).
        if Self.keyWordOpNames.contains(name) { return try checkKeyWordOp(index, name, op, plan) }
        if Self.prayerJoinOpNames.contains(name) { return try checkPrayerJoinOp(index, name, op, plan) }
        if Self.prayerOpNames.contains(name) { return try checkPrayerOp(index, name, op, plan) }
        func did(_ detail: String, _ made: [String: String] = [:]) -> Outcome { Outcome(index: index, op: name, status: "did", detail: detail, made: made) }
        func step(_ detail: String, _ run: @escaping () throws -> Outcome) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: run)
        }
        func skip(_ detail: String) -> Step { Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail), run: nil) }

        switch name {
        // MARK: Notebooks and tags
        case "notebook":
            let target = try string(op, "notebook") ?? required(op, "name", "the notebook's name")
            let rename = string(op, "rename"), introduction = op["introduction"] as? String
            let remove = flag(op, "remove"), restore = flag(op, "restore")
            if let rename { guard (1...80).contains(rename.count) else { throw Problem.message("Notebook names are 1 to 80 characters") } }
            if restore {
                guard liveNotebook(target) == nil else { return skip("“\(target)” is not removed") }
                guard let gone = removedNotebook(target) else { throw Problem.message("No removed notebook named “\(target)”") }
                plan.notebooks.insert(key(gone.name))
                return step("Restore the notebook “\(gone.name)”") { try actions.remove(gone, restore: true); return did("Restored the notebook “\(gone.name)”") }
            }
            let live = liveNotebook(target)
            let willExist = live != nil || plan.notebooks.contains(key(target))
            if remove {
                guard willExist else { throw Problem.message("No notebook named “\(target)”") }
                return step("Remove the notebook “\(target)” (everything filed in it stays, unfiled; Restore brings it back)") {
                    guard let nb = liveNotebook(target) else { throw Problem.message("No notebook named “\(target)”") }
                    try actions.remove(nb)
                    return did("Removed the notebook “\(nb.name)”")
                }
            }
            if let rename, let other = liveNotebook(rename), other.uid != live?.uid { throw Problem.message("A notebook named “\(other.name)” already exists") }
            guard (1...80).contains(target.count) else { throw Problem.message("Notebook names are 1 to 80 characters") }
            if live != nil, rename == nil || rename == live?.name, introduction == nil || introduction == live?.introduction {
                return skip("The notebook “\(live!.name)” is here already")
            }
            plan.notebooks.insert(key(rename ?? target))
            return step(live == nil ? "Make the notebook “\(target)”" : "Change the notebook “\(target)”") {
                let nb = try liveNotebook(target) ?? actions.notebook(named: target)
                var parts = [live == nil ? "Made the notebook “\(nb.name)”" : "The notebook “\(nb.name)”"]
                if let rename, rename != nb.name { try actions.rename(nb, to: rename); parts.append("renamed it “\(rename)”") }
                if let introduction {
                    nb.introduction = String(introduction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20000))
                    nb.updatedAt = .now
                    actions.log("notebook-introduced", nb.uid, nb.name)
                    try model.context.save()
                    parts.append("set its introduction")
                }
                return did(parts.joined(separator: ", "), ["notebook": nb.uid])
            }

        case "tagEdit", "tagInfo":
            let target = try string(op, "tag") ?? required(op, "name", "the tag's name")
            let rename = string(op, "rename"), introduction = op["introduction"] as? String
            if flag(op, "restore") {
                guard liveTag(target) == nil else { return skip("#\(target) is not removed") }
                guard let gone = removedTag(target) else { throw Problem.message("No removed tag named “\(target)”") }
                return step("Restore #\(gone.name)") { try actions.remove(gone, restore: true); return did("Restored #\(gone.name)") }
            }
            if flag(op, "remove") {
                guard liveTag(target) != nil else { throw Problem.message("No tag named “\(target)”") }
                return step("Remove #\(target) (everything stays, untagged; Restore brings it back)") {
                    guard let t = liveTag(target) else { throw Problem.message("No tag named “\(target)”") }
                    try actions.remove(t)
                    return did("Removed #\(t.name)")
                }
            }
            let live = liveTag(target)
            let name = String(target.drop { $0 == "#" })
            guard (1...40).contains(name.count), (rename ?? "x").count <= 40 else { throw Problem.message("Tag names are 1 to 40 characters") }
            if let rename, let other = liveTag(rename), other.uid != live?.uid { throw Problem.message("A tag named “\(other.name)” already exists") }
            if live != nil, rename == nil, introduction == nil { return skip("#\(live!.name) is here already") }
            plan.tags.insert(key(rename ?? name))
            return step(live == nil ? "Make #\(name)" : "Change #\(name)") {
                let tag: Tag
                if let found = liveTag(name) { tag = found } else {
                    tag = Tag(name: name)
                    model.context.insert(tag)
                    actions.log("tag-created", tag.uid, name)
                    try model.context.save()
                }
                if let rename, rename != tag.name { try actions.rename(tag, to: rename) }
                if let introduction {
                    tag.introduction = String(introduction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20000))
                    tag.updatedAt = .now
                    actions.log("tag-introduced", tag.uid, tag.name)
                    try model.context.save()
                }
                return did("#\(tag.name)" + (live == nil ? " made" : " changed"), ["tag": tag.uid])
            }

        case "file":
            let where_ = string(op, "notebook")
            if !isUnfiled(where_), liveNotebook(where_!) == nil, !plan.notebooks.contains(key(where_!)) {
                throw Problem.message("No notebook named “\(where_!)” (make it first with {\"op\": \"notebook\", \"name\": …})")
            }
            _ = try items(op["items"], plan: plan, checking: true)
            return step("File in " + (isUnfiled(where_) ? "no notebook" : "“\(where_!)”")) {
                let list = try items(op["items"], plan: plan, checking: false)
                let nb = isUnfiled(where_) ? nil : liveNotebook(where_!)
                if !isUnfiled(where_), nb == nil { throw Problem.message("No notebook named “\(where_!)”") }
                let moving = list.filter { item in
                    (item.type == "note" ? actions.note(item.uid)?.notebookUID : actions.mark(item.uid)?.notebookUID) != nb?.uid
                }
                guard !moving.isEmpty else {
                    return Outcome(index: index, op: name, status: "skip", detail: "All \(list.count) were filed there already")
                }
                _ = try actions.file(moving, in: nb)
                return did("Filed \(moving.count) in " + (nb.map { "“\($0.name)”" } ?? "no notebook")
                           + (moving.count < list.count ? " (\(list.count - moving.count) were there already)" : ""))
            }

        case "tag", "untag":
            let names = strings(op, "tag") + strings(op, "tags")
            guard !names.isEmpty else { throw Problem.message("Give the tag (“tag”)") }
            for n in names where !(1...40).contains(String(n.drop { $0 == "#" }).count) { throw Problem.message("Tag names are 1 to 40 characters") }
            if name == "untag" { for n in names where liveTag(n) == nil && !plan.tags.contains(key(n)) { throw Problem.message("No tag named “\(n)”") } }
            if name == "tag" { for n in names { plan.tags.insert(key(String(n.drop { $0 == "#" }))) } }
            _ = try items(op["items"], plan: plan, checking: true)
            return step((name == "tag" ? "Tag with " : "Take off ") + names.map { "#\($0)" }.joined(separator: ", ")) {
                let list = try items(op["items"], plan: plan, checking: false)
                var changed = 0
                for n in names {
                    if name == "tag" {
                        changed += try actions.tag(list, with: n).added.count
                    } else if let t = liveTag(n) {
                        changed += try actions.untag(list, tag: t).count
                    }
                }
                guard changed > 0 else {
                    return Outcome(index: index, op: name, status: "skip", detail: name == "tag" ? "All were tagged already" : "None had the tag")
                }
                return did((name == "tag" ? "Tagged \(changed)" : "Took the tag off \(changed)") + " with " + names.map { "#\($0)" }.joined(separator: ", "))
            }

        // MARK: Notes
        case "addNote", "note":
            // In a sermon (SermonRecord.swift): with no passage or book, a page of the sermon itself;
            // with one, a note on those words that is in the sermon as well.
            let sermonRef = string(op, "sermon")
            let place = try sermonRef.map { ref -> (part: String, kind: String, index: Int?) in
                try checkSermon(ref, plan: plan)
                return try placing(op)
            }
            if let sermonRef, let place, string(op, "passage") == nil, string(op, "book") == nil {
                let body = try required(op, "body", "the page's text")
                guard body.count <= 100_000 else { throw Problem.message("Write a note of up to 100,000 characters") }
                let pageTitle = try title(op)
                let nbName = string(op, "notebook")
                if let nbName, !isUnfiled(nbName), liveNotebook(nbName) == nil, !plan.notebooks.contains(key(nbName)) {
                    throw Problem.message("No notebook named “\(nbName)”")
                }
                let tags = strings(op, "tags") + strings(op, "tag")
                guard tags.count <= 20 else { throw Problem.message("Up to 20 tags on a note") }
                for t in tags { plan.tags.insert(key(String(t.drop { $0 == "#" }))) }
                if let alias = string(op, "as") {
                    guard !plan.aliases.contains(alias) else { throw Problem.message("“as”: “\(alias)” names another note in this file") }
                    plan.aliases.insert(alias)
                }
                if let found = try? sermon(sermonRef, plan: plan),
                   let same = actions.items(in: found).first(where: { $0.isPage && actions.body($0.note) == body.trimmingCharacters(in: .whitespacesAndNewlines) }) {
                    if let alias = string(op, "as") { plan.made[alias] = same.note.uid }
                    var outcome = Outcome(index: index, op: name, status: "skip", detail: "That page is in “\(found.displayTitle)” already")
                    outcome.made = ["note": same.note.uid]
                    return Step(outcome: outcome, run: nil)
                }
                return step("Add a page to the sermon \(sermonRef)") {
                    let found = try sermon(sermonRef, plan: plan)
                    let nb = nbName.flatMap { isUnfiled($0) ? nil : liveNotebook($0) }
                    let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "new-note")
                    draft.anchor = SermonRecord.anchor(found.uid)
                    draft.body = body
                    draft.notebookUID = nb?.uid
                    draft.tagsJSON = json(tags)
                    draft.sourcesJSON = json(sources)
                    draft.author = author
                    draft.modelName = modelName
                    draft.request = request
                    model.context.insert(draft)
                    let revision = try actions.accept(draft)
                    guard let note = actions.note(revision.noteUID) else { throw Problem.message("The page wasn't saved") }
                    if let pageTitle { try actions.retitle(note, to: pageTitle) }
                    try actions.put(note, in: found, part: place.part, kind: place.kind, at: place.index)
                    if let alias = string(op, "as") { plan.made[alias] = note.uid }
                    let part = SermonRecord.partNames[place.part] ?? place.part
                    return did("Added a page to “\(found.displayTitle)” (\(part))", ["note": note.uid, "sermon": found.uid])
                }
            }
            let anchor = try (string(op, "passage") == nil && string(op, "book") == nil ? Anchor.noPassage() : anchor(op))
            let body = try required(op, "body", "the note's text")
            guard body.count <= 100_000 else { throw Problem.message("Write a note of up to 100,000 characters") }
            let noteTitle = try title(op)
            let nbName = string(op, "notebook")
            if let nbName, !isUnfiled(nbName), liveNotebook(nbName) == nil, !plan.notebooks.contains(key(nbName)) {
                throw Problem.message("No notebook named “\(nbName)”")
            }
            let tags = strings(op, "tags") + strings(op, "tag")
            guard tags.count <= 20 else { throw Problem.message("Up to 20 tags on a note") }
            for t in tags { plan.tags.insert(key(String(t.drop { $0 == "#" }))) }
            let highlight = try color(string(op, "highlight")), style = try style(string(op, "style"))
            if let alias = string(op, "as") {
                guard !plan.aliases.contains(alias) else { throw Problem.message("“as”: “\(alias)” names another note in this file") }
                plan.aliases.insert(alias)
            }
            let same = actions.fetch(Note.self).first { $0.deletedAt == nil && ($0.anchor.sameWords(anchor) || (anchor.isNoPassage && $0.anchor.isNoPassage)) && actions.body($0) == body }
            if let same, let sermonRef, let place {
                // The note is here; it still goes in the sermon.
                if let alias = string(op, "as") { plan.made[alias] = same.uid }
                if let found = try? sermon(sermonRef, plan: plan), actions.items(in: found).contains(where: { $0.note.uid == same.uid }) {
                    var outcome = Outcome(index: index, op: name, status: "skip", detail: "\(anchor.reference): that note is in the sermon already")
                    outcome.made = ["note": same.uid]
                    return Step(outcome: outcome, run: nil)
                }
                return step("Put the note on \(anchor.reference) in the sermon \(sermonRef)") {
                    let found = try sermon(sermonRef, plan: plan)
                    try actions.put(same, in: found, part: place.part, kind: place.kind, at: place.index)
                    return did("Put the note on \(anchor.reference) in “\(found.displayTitle)”", ["note": same.uid, "sermon": found.uid])
                }
            }
            if let same, let noteTitle, noteTitle != same.title {
                // The note is here; only its title is new.
                if let alias = string(op, "as") { plan.made[alias] = same.uid }
                return step("Name the note on \(anchor.reference)") {
                    try actions.retitle(same, to: noteTitle)
                    return did("Named the note on \(anchor.reference) “\(noteTitle)”", ["note": same.uid])
                }
            }
            if let same {
                if let alias = string(op, "as") { plan.made[alias] = same.uid }
                var outcome = Outcome(index: index, op: name, status: "skip", detail: "\(anchor.reference): that note is here already")
                outcome.made = ["note": same.uid]
                return Step(outcome: outcome, run: nil)
            }
            return step("Add a note on \(anchor.reference)") {
                let nb = (nbName.flatMap { isUnfiled($0) ? nil : liveNotebook($0) })
                var markUID: String?
                if let highlight, !anchor.isNoPassage { markUID = try actions.highlight(anchor.firstChapter, color: highlight, style: style, notebookUID: nb?.uid).uid }
                let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "new-note")
                draft.anchor = anchor.firstChapter
                draft.body = body
                draft.highlightUID = markUID
                draft.notebookUID = nb?.uid
                draft.tagsJSON = json(tags)
                draft.sourcesJSON = json(sources)
                draft.author = author
                draft.modelName = modelName
                draft.request = request
                model.context.insert(draft)
                let revision = try actions.accept(draft)
                if anchor.endChapter != nil, let note = actions.note(revision.noteUID) {
                    note.anchor = anchor
                    try model.context.save()
                }
                if let alias = string(op, "as") { plan.made[alias] = revision.noteUID }
                if let noteTitle, let note = actions.note(revision.noteUID) { try actions.retitle(note, to: noteTitle) }
                plan.touch(anchor)
                var made = ["note": revision.noteUID] + (markUID.map { ["highlight": $0] } ?? [:])
                if let sermonRef, let place, let note = actions.note(revision.noteUID) {
                    let found = try sermon(sermonRef, plan: plan)
                    try actions.put(note, in: found, part: place.part, kind: place.kind, at: place.index)
                    made["sermon"] = found.uid
                    return did("Added a note on \(anchor.reference), in “\(found.displayTitle)”", made)
                }
                return did("Added a note on \(anchor.reference)", made)
            }

        case "editNote", "appendNote":
            let ref = try required(op, "note", "the note's ID")
            try checkNote(ref, plan: plan)
            let body = string(op, "body"), append = string(op, "append") ?? (name == "appendNote" ? string(op, "text") : nil)
            let newTitle = try title(op)
            guard body == nil || append == nil, body != nil || append != nil || newTitle != nil else {
                throw Problem.message("Give the whole new text (“body”) or words to add (“append”), or a “title”")
            }
            if body == nil, append == nil, let newTitle {
                // Only the title: changed in place, as the app's title field does (no revision).
                if !ref.hasPrefix("@"), let n = try? note(ref, plan: plan), n.title == newTitle {
                    return skip(newTitle.isEmpty ? "The note has no title already" : "The note is called that already")
                }
                return step(newTitle.isEmpty ? "Take the title off the note \(ref)" : "Name the note \(ref) “\(newTitle)”") {
                    let note = try note(ref, plan: plan)
                    try actions.retitle(note, to: newTitle)
                    return did(newTitle.isEmpty ? "Took the title off the note on \(note.anchor.reference)"
                               : "Named the note on \(note.anchor.reference) “\(newTitle)” (its words are as they were)", ["note": note.uid])
                }
            }
            return step("Change the note \(ref)") {
                let note = try note(ref, plan: plan)
                guard note.deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
                let named = try newTitle.map { try actions.retitle(note, to: $0) } ?? false
                let now = actions.current(note)
                let words = body ?? ((now?.body ?? "") + "\n\n" + append!)
                guard words.trimmingCharacters(in: .whitespacesAndNewlines) != now?.body.trimmingCharacters(in: .whitespacesAndNewlines) else {
                    if named { return did("Named the note on \(note.anchor.reference) “\(newTitle ?? "")” (its words were this already)", ["note": note.uid]) }
                    return Outcome(index: index, op: name, status: "skip", detail: "The note says exactly this already")
                }
                let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "note-edit")
                draft.noteUID = note.uid
                draft.baseRevision = now?.uid
                draft.body = words
                draft.sourcesJSON = json(sources)
                draft.author = author
                draft.modelName = modelName
                draft.request = request
                model.context.insert(draft)
                let revision = try actions.accept(draft, reviewed: now?.uid)
                plan.touch(note.anchor)
                return did("Changed the note on \(note.anchor.reference) (its earlier versions stay in its history)", ["note": note.uid, "revision": revision.uid])
            }

        case "quote":
            // A commentary's words in a note with where they come from (Quotation, newcomer idea 42):
            // the words are the library's own, found on the passage, never retyped.
            let ref = try required(op, "note", "the note's ID (or the “as” name of one this file adds)")
            try checkNote(ref, plan: plan)
            let named = try required(op, "source", "the commentary, by its name or short name (“Matthew Henry”, “JFB”)")
            let place = try verses(try required(op, "passage", "the verses its note is on, e.g. “Rom 8:28”"))
            let book = place.chapter.book, number = place.chapter.chapter
            let label = "\(book) \(number):\(place.start)" + (place.end != place.start ? "–\(place.end)" : "")
            let works = model.commentaries(book, number, place.start, place.end)
            let k = key(named)
            guard let work = works.first(where: { $0.source.id == named || key($0.source.short) == k || key($0.source.name) == k })
                ?? works.first(where: { key($0.source.name).contains(k) }) else {
                throw Problem.message("No commentary “\(named)” has a note on \(label)")
            }
            let on = work.comments.filter { !$0.earlier }
            guard let first = on.first else { throw Problem.message("\(work.source.short) has no note on \(label) (its nearest is on an earlier verse)") }
            var comment = first, words = first.text
            if let wanted = string(op, "words") {
                guard let hit = on.lazy.compactMap({ c in Quotation.find(wanted, in: c.text).map { (c, $0) } }).first else {
                    throw Problem.message("Those words are not in \(work.source.short)’s notes on \(label)")
                }
                (comment, words) = hit
            }
            guard words.count <= 20_000 else { throw Problem.message("Quote up to 20,000 characters (give “words” for a part)") }
            let quotation = Quotation(words: words, work: work.source.name,
                                      place: Quotation.place(book: book, chapter: number, verse: comment.verse, last: comment.last)
                                          + (comment.sermon.map { ", with the sermon “\($0.title)”" } ?? ""))
            return step("Quote \(work.source.short) on \(label) in the note \(ref)") {
                let note = try note(ref, plan: plan)
                guard note.deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
                let now = actions.current(note)
                guard !(now?.body.contains(quotation.text) ?? false) else {
                    return Outcome(index: index, op: name, status: "skip", detail: "The note quotes these words already")
                }
                let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "note-edit")
                draft.noteUID = note.uid
                draft.baseRevision = now?.uid
                draft.body = Quotation.appending(quotation, to: now?.body ?? "")
                draft.sourcesJSON = json(sources + ["\(work.source.name), \(quotation.place)"])
                draft.author = author
                draft.modelName = modelName
                draft.request = request
                model.context.insert(draft)
                let revision = try actions.accept(draft, reviewed: now?.uid)
                plan.touch(note.anchor)
                return did("Quoted \(work.source.short) \(quotation.place) in the note on \(note.anchor.reference)",
                           ["note": note.uid, "revision": revision.uid])
            }

        case "trashNote", "restoreNote":
            let ref = try required(op, "note", "the note's ID")
            try checkNote(ref, plan: plan)
            let restore = name == "restoreNote"
            if !ref.hasPrefix("@"), let n = try? note(ref, plan: plan), (n.deletedAt != nil) == !restore {
                return skip(restore ? "The note isn't in Trash" : "The note is in Trash already")
            }
            return step(restore ? "Take the note \(ref) out of Trash" : "Move the note \(ref) to Trash") {
                let note = try note(ref, plan: plan)
                try actions.trash(note, restore: restore)
                plan.touch(note.anchor)
                return did((restore ? "Restored the note on " : "Moved to Trash the note on ") + note.anchor.reference, ["note": note.uid])
            }

        // His words for a page of handwriting (HandwritingIndex.swift, idea 56): what search finds
        // in it; the ink is never changed, and earlier words stay in its history.
        case "referenceChoice":
            let action = op["action"] as? String ?? "notReference"
            guard ["notReference", "takeBack"].contains(action) else { throw Problem.message("Use notReference or takeBack") }
            if action == "takeBack" {
                let undoing = try required(op, "undoes", "the answer's ID")
                guard let old = actions.fetch(ReferenceChoice.self).first(where: { $0.uid == undoing && $0.action == "notReference" }) else { throw Problem.message("That answer isn't here") }
                return step("Take back Not a reference") {
                    let row = try actions.referenceChoice(piece: old.pieceUID, reference: old.reference, elements: old.snapshot.elements.sorted(), undoing: old.uid)
                    return did("Took back the reference answer", ["referenceChoice": row.uid])
                }
            }
            let piece = try required(op, "piece", "the writing piece's ID")
            let ref = try required(op, "reference", "the written reference")
            let books = model.library.books().map { ($0.name, $0.chapters) }
            let found = References.scan(ref, books: books)
            guard found.count == 1, let p = found.first?.passage, let verse = p.verse, p.endChapter == nil || p.endChapter == p.chapter,
                  let ids = op["elements"] as? [String], !ids.isEmpty, ids.allSatisfy({ !$0.isEmpty }) else { throw Problem.message("Give one reference and its element IDs") }
            let normalized = Daily.Passage(book: p.book, chapter: p.chapter, start: verse, end: p.endVerse ?? verse).label
            return step("Keep Not a reference") {
                let row = try actions.referenceChoice(piece: piece, reference: normalized, elements: ids)
                return did("Kept the reference answer", ["referenceChoice": row.uid])
            }
        case "correctHandwriting":
            if let piece = op["piece"] as? String {
                guard op["note"] == nil, let text = op["text"] as? String else { throw Problem.message("Give piece and text, or the legacy note and drawing") }
                return step("Correct the writing piece") {
                    let recognized = model.handwritingIndex?.places.flatMap(\.lines).filter { $0.pieceUIDs.contains(piece) }.map { $0.reading.text }.joined(separator: "\n") ?? ""
                    guard let row = try actions.correctPieceHandwriting(piece, to: text, recognized: recognized) else { return Outcome(index: index, op: name, status: "skip", detail: "The handwriting has these words already") }
                    return did("Kept words for the handwriting", ["piece": piece, "correction": row.uid])
                }
            }
            let ref = try required(op, "note", "the note's ID")
            try checkNote(ref, plan: plan)
            guard let text = op["text"] as? String else { throw Problem.message("Give the page's words (“text”; \"\" goes back to what's recognized)") }
            guard text.count <= StudyActions.handwritingLimit else { throw Problem.message("Up to \(StudyActions.handwritingLimit) characters for a page's words") }
            let which = op["drawing"]
            return step("Give the handwriting in the note \(ref) its words") {
                let note = try note(ref, plan: plan)
                let drawings = DrawingFormat.references(in: actions.body(note))
                guard !drawings.isEmpty else { throw Problem.message("The note on \(note.anchor.reference) has no drawing") }
                let uid: String
                if let n = which as? Int {
                    guard (1...drawings.count).contains(n) else { throw Problem.message("The note has \(drawings.count) drawing\(drawings.count == 1 ? "" : "s")") }
                    uid = drawings[n - 1]
                } else if let id = which as? String, !id.isEmpty {
                    guard let found = drawings.first(where: { $0 == id || $0.hasPrefix(id) }) else { throw Problem.message("No drawing “\(id)” in the note") }
                    uid = found
                } else {
                    uid = drawings[0]
                }
                let recognized = model.handwritingIndex?.lines(uid).map(HandwritingReading.text) ?? ""
                guard try actions.correctHandwriting(uid, to: text, recognized: recognized) != nil else {
                    return Outcome(index: index, op: name, status: "skip", detail: "The handwriting has these words already")
                }
                return did(text.isEmpty ? "The handwriting on \(note.anchor.reference) is searched as recognized again"
                           : "Gave the handwriting on \(note.anchor.reference) its words (the ink is as written)", ["note": note.uid, "drawing": uid])
            }

        // Handwriting turned into typed words (GoodNotes' Convert, SelectionTools.swift): the pen's
        // strokes in a region of a page (or all of it) become a text box in their place, read by
        // this Mac or as Claude gives them. A new drawing and a new revision of the note, so the page
        // as written stays in the note's history; its questions move to the new drawing.
        //
        // The words are Claude's, or what this Mac has read of the page in the background
        // (HandwritingIndex, as search reads it): no recognition runs here, on the main thread.
        // The page is found again when the op runs (an earlier op in the file may have converted
        // part of it, making a new drawing), and its strokes and size are worked out from it then.
        case "convertHandwriting":
            let ref = try required(op, "note", "the note's ID")
            let n = try note(ref, plan: plan)
            guard n.deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
            let ids = DrawingFormat.references(in: actions.body(n))
            guard !ids.isEmpty else { throw Problem.message("The note on \(n.anchor.reference) has no handwriting") }
            // Where the drawing is among the note's: a conversion keeps it in its place.
            let which: Int
            if let id = op["drawing"] as? String, Int(id) == nil, !id.isEmpty {
                guard let found = ids.firstIndex(where: { $0 == id || $0.hasPrefix(id) }) else { throw Problem.message("No drawing “\(id)” in the note") }
                which = found + 1
            } else {
                which = try number(op, "drawing") ?? 1
                guard (1...ids.count).contains(which) else { throw Problem.message("“drawing”: the note has \(ids.count) drawing\(ids.count == 1 ? "" : "s") (1 for the first)") }
            }
            let uid = ids[which - 1]
            guard let data = actions.drawing(uid) else { throw Problem.message("That drawing isn't on this Mac yet") }
            var region: CGRect?
            if let raw = op["region"], !(raw is NSNull) {
                let r = (raw as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
                guard r.count == 4, r[2] > 0, r[3] > 0 else { throw Problem.message("“region” is [x, y, width, height] in the drawing's units") }
                region = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
            }
            // The page as earlier ops in this file will leave it.
            var planned = data
            if let left = plan.convertedStrokes[uid] { planned.strokes = left }
            let strokes = HandwritingConversion.handwriting(in: planned, region: region)
            guard !strokes.isEmpty else {
                throw Problem.message(region == nil ? "The page has no handwriting to convert (the highlighter isn't converted)"
                                      : "No handwriting is inside that region (a stroke counts when most of it is; the drawing is \(data.width) wide, \(data.height) high)")
            }
            guard data.texts.count < DrawingFormat.maxTexts else { throw Problem.message("The page has as many text boxes as a page can hold") }
            let given = string(op, "text"), join = flag(op, "join")
            if let given, !HandwritingConversion.fits(given, join: join) {
                throw Problem.message("That's more than a text box holds (\(HandwritingConversion.length(given, join: join)) of \(DrawingFormat.maxTextLength) characters)")
            }
            let lines = model.handwritingIndex?.lines(uid)
            if given == nil, lines == nil {
                throw Problem.message("This Mac hasn't read that page's handwriting yet (it reads pages in the background, a while after they're saved): "
                                      + "try again shortly, or give the words as “text”")
            }
            let gone = Set(strokes)
            plan.convertedStrokes[uid] = planned.strokes.indices.filter { !gone.contains($0) }.map { planned.strokes[$0] }
            return step("Turn the handwriting in the note \(ref) into typed words") {
                let note = try note(ref, plan: plan)
                guard note.deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
                // The page as it is now: this file's earlier conversions made new drawings in its place.
                let target = plan.latest(uid)
                let now = DrawingFormat.references(in: actions.body(note))
                guard now.indices.contains(which - 1), now[which - 1] == target, let current = actions.drawing(target) else {
                    throw Problem.message("The note's drawings changed since this file was checked")
                }
                let replaced = HandwritingConversion.handwriting(in: current, region: region)
                guard !replaced.isEmpty else { throw Problem.message("No handwriting is left there to convert") }
                let reading = HandwritingConversion.reading(DrawingData(width: current.width, height: current.height, paper: "plain",
                                                                        strokes: replaced.map { current.strokes[$0] }), lines: lines ?? [])
                let words = given ?? reading.words
                guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw Problem.message("No words were read in that handwriting; give them as “text”")
                }
                guard HandwritingConversion.fits(words, join: join) else {
                    throw Problem.message("The words read there are more than a text box holds (\(DrawingFormat.maxTextLength) characters): convert a smaller region")
                }
                guard let box = HandwritingConversion.textBox(words, reading: reading, style: TextStyle.saved(), pageWidth: Double(current.width), join: join),
                      let page = HandwritingConversion.replacing(current, strokes: replaced, with: box) else {
                    throw Problem.message("Those words would run past the foot of the longest page (\(DrawingFormat.maxHeight) units): convert a smaller region")
                }
                let saved = try actions.saveDrawing(page)
                let revisionNow = actions.current(note)
                let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "note-edit")
                draft.noteUID = note.uid
                draft.baseRevision = revisionNow?.uid
                draft.body = DrawingFormat.replacing(target, with: saved.uid, in: revisionNow?.body ?? "")
                draft.sourcesJSON = json(sources)
                draft.author = author
                draft.modelName = modelName
                draft.request = request
                model.context.insert(draft)
                let revision = try actions.accept(draft, reviewed: revisionNow?.uid)
                try actions.recordQuestions(nil, noteUID: note.uid, drawing: saved.uid, replacing: target)
                plan.replacedDrawings[target] = saved.uid
                plan.touch(note.anchor)
                let count = max(1, box.text.components(separatedBy: "\n").count)
                return did("Turned \(join ? "the" : "\(count) line\(count == 1 ? "" : "s") of") handwriting on \(note.anchor.reference) into a text box: “\(String(box.text.prefix(80)))”"
                           + " (the page as written stays in the note's history)",
                           ["note": note.uid, "drawing": saved.uid, "revision": revision.uid, "text": box.text])
            }

        // Verses on a handwritten page, as Add to note puts them there (AppModel.addToHandwrittenPage,
        // decision 82, and PagePassage since 2026-10-17): each verse its own box at the end of the
        // page, black at 14 points, its number beside it, the passage's reference under the last. A
        // new drawing and a new revision of the note, as a conversion makes; the note then links to
        // the verses (noteMentions reads a page's words).
        case "addToPage":
            let ref = try required(op, "note", "the note's ID")
            let place = try verses(try required(op, "passage", "the verses, e.g. “Rom 8:28”"))
            let passage = Daily.Passage(book: place.chapter.book, chapter: place.chapter.chapter, start: place.start, end: place.end)
            guard let onPage = model.pagePassage(passage) else { throw Problem.message("A verse of \(passage.label) is missing in the source") }
            let n = try note(ref, plan: plan)
            guard n.deletedAt == nil else { throw Problem.message("The note is in Trash; restore it first") }
            let ids = DrawingFormat.references(in: actions.body(n))
            guard !ids.isEmpty else {
                throw Problem.message("The note on \(n.anchor.reference) has no handwriting: “quote” or “appendNote” adds to its typed words")
            }
            // Which page: the last, as Add to note takes, unless named.
            let which: Int
            if let id = op["drawing"] as? String, Int(id) == nil, !id.isEmpty {
                guard let found = ids.firstIndex(where: { $0 == id || $0.hasPrefix(id) }) else { throw Problem.message("No drawing “\(id)” in the note") }
                which = found + 1
            } else {
                which = try number(op, "drawing") ?? ids.count
                guard (1...ids.count).contains(which) else { throw Problem.message("“drawing”: the note has \(ids.count) drawing\(ids.count == 1 ? "" : "s") (1 for the first)") }
            }
            let uid = ids[which - 1]
            guard actions.drawing(uid) != nil else { throw Problem.message("That drawing isn't on this Mac yet") }
            return step("Put \(passage.label) on the handwritten page of the note \(ref)") {
                let note = try note(ref, plan: plan)
                // The page as it is now: an earlier op in this file may have made a new drawing in its place.
                let target = plan.latest(uid)
                let now = DrawingFormat.references(in: actions.body(note))
                guard now.indices.contains(which - 1), now[which - 1] == target, let current = actions.drawing(target) else {
                    throw Problem.message("The note's drawings changed since this file was checked")
                }
                // On it already: every verse's box as this would make it (the last with the reference).
                let made = DrawingTexts.verseBoxes(onPage, style: TextStyle.verse(), top: 0, pageWidth: Double(current.width))
                guard !made.allSatisfy({ box in current.texts.contains { $0.text == box.text } }) else {
                    return Outcome(index: index, op: name, status: "skip", detail: "The page has \(passage.label) on it already")
                }
                guard current.texts.count + onPage.verses.count <= DrawingFormat.maxTexts else {
                    throw Problem.message("The page can't hold \(onPage.verses.count) more text box\(onPage.verses.count == 1 ? "" : "es") (\(DrawingFormat.maxTexts) at most)")
                }
                let boxes = DrawingTexts.addedVerses(onPage, to: current, style: TextStyle.verse())
                guard boxes.count == onPage.verses.count, boxes.allSatisfy(HandwritingConversion.fitsOnPage) else {
                    throw Problem.message("There's no room left at the foot of the page for \(passage.label) (the longest is \(DrawingFormat.maxHeight) units)")
                }
                var page = current
                page.texts += boxes
                let lowest = boxes.map { Double(DrawingTexts.bounds($0).maxY) }.max() ?? 0
                page.height = max(current.height, DrawingFormat.room(below: lowest, height: current.height))
                let saved = try actions.saveDrawing(page)
                let revisionNow = actions.current(note)
                let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "note-edit")
                draft.noteUID = note.uid
                draft.baseRevision = revisionNow?.uid
                draft.body = DrawingFormat.replacing(target, with: saved.uid, in: revisionNow?.body ?? "")
                draft.sourcesJSON = json(sources)
                draft.author = author
                draft.modelName = modelName
                draft.request = request
                model.context.insert(draft)
                let revision = try actions.accept(draft, reviewed: revisionNow?.uid)
                try actions.recordQuestions(nil, noteUID: note.uid, drawing: saved.uid, replacing: target)
                plan.replacedDrawings[target] = saved.uid
                plan.touch(note.anchor)
                return did("Put \(passage.label) on the handwritten page of the note on \(note.anchor.reference), at its end"
                           + " (the page before stays in the note's history)",
                           ["note": note.uid, "drawing": saved.uid, "revision": revision.uid,
                            "text": boxes.map(\.text).joined(separator: "\n\n")])
            }

        // MARK: Highlights
        case "meaning":
            let action = string(op, "action") ?? "add"
            guard ["add", "rename", "recolour", "reorder", "remove", "restore"].contains(action) else { throw Problem.message("Unknown meaning action") }
            let rows = actions.meanings(includingRemoved: true).map(MeaningOpValue.init)
            let rawReference = string(op, "meaning") ?? string(op, "id")
            let reference = rawReference.map { ref in plan.meaningAliases[ref.hasPrefix("@") ? String(ref.dropFirst()) : ref] ?? ref }
            var value: MeaningOpValue
            if action == "add" {
                let label = try required(op, "name", "the meaning's name")
                let former = Set(actions.meaningVersions().filter { key($0.name) == key(label) }.map(\.meaningUID))
                let candidates = Dictionary((rows + Array(plan.meaningValues.values)).map { ($0.uid, $0) }, uniquingKeysWith: { _, b in b }).values
                    .filter { reference == $0.uid || reference == nil && (key($0.name) == key(label) || former.contains($0.uid)) }
                guard candidates.count <= 1 else { throw Problem.message("That meaning name is ambiguous; use its identity UID") }
                if let existing = candidates.first {
                    value = existing
                } else {
                    value = MeaningOpValue(uid: reference ?? "meaning/" + UUID().uuidString.lowercased(), name: label,
                                           color: try color(string(op, "color")) ?? "gold", style: try style(string(op, "style")),
                                           order: (op["order"] as? Double) ?? Double(rows.count), removed: false)
                }
            } else {
                guard let reference else { throw Problem.message("Name the meaning to change") }
                value = try meaningValue(reference, plan: plan)
            }
            let before = plan.meaningValues[value.uid] ?? rows.first { $0.uid == value.uid }
            switch action {
            case "rename": value.name = try required(op, "name", "the new name")
            case "recolour":
                value.color = try color(string(op, "color")) ?? value.color
                if string(op, "style") != nil { value.style = try style(string(op, "style")) }
            case "reorder":
                guard let order = op["order"] as? Double, order.isFinite else { throw Problem.message("Reorder needs a finite order") }; value.order = order
            case "remove": value.removed = true
            case "restore": value.removed = false
            default: break
            }
            guard value.uid.hasPrefix("meaning/"), value.uid.count > 8, PrayerTaskHandoff.validPrayerUID(value.uid) else {
                throw Problem.message("A new meaning identity begins with meaning/")
            }
            try StudyActions.checkMeaning(name: value.name, color: value.color, style: value.style, order: value.order)
            value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
            plan.meaningValues[value.uid] = value
            if let alias = string(op, "as") {
                guard (1...60).contains(alias.count), !alias.contains(where: { $0.isWhitespace }), !alias.hasPrefix("@"), plan.meaningAliases[alias].map({ $0 == value.uid }) ?? true else {
                    throw Problem.message("A meaning alias is a distinct name of 1–60 characters without spaces or @")
                }
                plan.meaningAliases[alias] = value.uid
            }
            if before == value { return skip("Meaning \(value.name) is so already") }
            let saved = value
            return step("\(action.capitalized) meaning \(saved.name)") {
                try actions.saveMeaning(identity: saved.uid, name: saved.name, color: saved.color, style: saved.style, order: saved.order, removed: saved.removed)
                return did("\(action.capitalized) meaning \(saved.name)", ["meaning": saved.uid])
            }

        case "highlight":
            let anchor = try anchor(op)
            let meaning = try string(op, "meaning").map { try meaningValue($0, plan: plan) }
            if meaning?.removed == true { throw Problem.message("Restore this meaning before using it") }
            let color = try meaning?.color ?? color(string(op, "color")) ?? "gold", style = try meaning?.style ?? style(string(op, "style"))
            let nbName = string(op, "notebook")
            if let nbName, !isUnfiled(nbName), liveNotebook(nbName) == nil, !plan.notebooks.contains(key(nbName)) {
                throw Problem.message("No notebook named “\(nbName)”")
            }
            // Into a note (NoteLayer.swift), as a highlight made while that note is written into.
            let noteRef = string(op, "note")
            if let noteRef { try checkLiveNote(noteRef, plan: plan) }
            if let mark = actions.marks(on: anchor, in: model.library.chapter(anchor.book, anchor.chapter)).first, mark.color == color, mark.style == style, mark.meaningUID == meaning?.uid,
               alreadyInto(noteRef, mark: mark, plan: plan) {
                return skip("\(anchor.reference) is highlighted so already")
            }
            return step("Highlight \(anchor.reference) (\(color), \(style))" + (noteRef.map { " into the note \($0)" } ?? "")) {
                let nb = nbName.flatMap { isUnfiled($0) ? nil : liveNotebook($0) }
                let into = try noteRef.map { try note($0, plan: plan) }
                let mark = try actions.highlight(anchor, color: color, style: style, notebookUID: nb?.uid, noteUID: into?.uid,
                                                 meaning: meaning.flatMap { value in actions.meanings().first { $0.meaningUID == value.uid } },
                                                 in: model.library.chapter(anchor.book, anchor.chapter))
                if let into {
                    if mark.noteUID == nil { try actions.changeMark(mark) { $0.noteUID = into.uid }; try model.context.save() }
                    try actions.joinNote(into.uid, at: anchor)
                }
                plan.touch(anchor)
                return did("Highlighted \(anchor.reference) (\(color), \(style))" + (into.map { " into the note on \($0.anchor.reference)" } ?? ""),
                           ["highlight": mark.uid] + (into.map { ["note": $0.uid] } ?? [:]))
            }

        case "placeMark":
            let ref = try required(op, "highlight", "the highlight's ID")
            let mark = try byID(actions.liveMarks(), ref, uid: \.uid, what: "highlight")
            guard actions.linkedNoteUID(for: mark) == nil else { throw Problem.message("Linked to a note: open the note instead.") }
            _ = try required(op, "words", "the selected words")
            let destination = try anchor(op)
            guard destination.resource == StudyBible.id, mark.resource == StudyBible.id, destination.endChapter == nil,
                  destination.book == mark.book, destination.chapter == mark.chapter else {
                throw Problem.message("Place a Bible highlight on words in its own chapter.")
            }
            if mark.style == HighlightStyle.keyWord, !StudyActions.isOneWord(destination) {
                throw Problem.message("A key word is one word of one verse in the Bible: select just that word.")
            }
            if mark.anchor == destination { return skip("The highlight is on these words already") }
            return step("Place highlight on \(destination.reference)") {
                let before = mark.anchor
                try actions.placeMark(mark, on: destination)
                plan.touch(before); plan.touch(destination)
                return did("Placed highlight on Selected Words", ["highlight": mark.uid])
            }

        case "removeHighlight":
            let ref = try required(op, "highlight", "the highlight's ID")
            let mark = try byID(actions.liveMarks(), ref, uid: \.uid, what: "highlight")
            return step("Take off the highlight on \(mark.anchor.reference)") {
                let anchor = mark.anchor
                try actions.remove(mark)
                plan.touch(anchor)
                return did("Took off the highlight on \(anchor.reference) (notes on its words stay; Undo in the reader brings it back)")
            }

        // MARK: Bookmarks
        case "bookmark", "removeBookmark":
            let ref = try passage(try required(op, "passage", "the chapter or verses"))
            guard ref.endChapter == nil else { throw Problem.message("A bookmark is a chapter, or verses within one") }
            _ = try chapter(ref.book, ref.chapter)
            let (book, number, start) = (ref.book, ref.chapter, ref.verse)
            let end = start == nil ? nil : (ref.endVerse ?? start)
            let place = "\(book) \(number)" + (start.map { ":\($0)" + (end != $0 ? "–\(end!)" : "") } ?? "")
            let existing = actions.fetch(Bookmark.self).first { $0.book == book && $0.chapter == number && $0.start == start && $0.end == end }
            let label = string(op, "label")
            if name == "removeBookmark" {
                guard let existing else { return skip("\(place) isn't bookmarked") }
                return step("Remove the bookmark on \(place)") { try actions.remove(existing); return did("Removed the bookmark on \(place)") }
            }
            if let label, label.count > 120 { throw Problem.message("Keep a bookmark's name to 120 characters") }
            if let existing, label == nil || label == existing.label { return skip("\(place) is bookmarked already") }
            return step("Bookmark \(place)") {
                let mark = try existing ?? actions.toggleBookmark(book: book, chapter: number, start: start, end: end)
                if let mark, let label { try actions.rename(mark, to: label) }
                return did("Bookmarked \(place)" + (label.map { " as “\($0)”" } ?? ""), mark.map { ["bookmark": $0.uid] } ?? [:])
            }

        // MARK: Reading
        case "markRead", "unmarkRead":
            let ref = try passage(try required(op, "passage", "the chapter(s), e.g. “Romans 8” or “Gen 1-3”"))
            let day = string(op, "on") ?? string(op, "date") ?? model.today
            guard Day.date(day) != nil else { throw Problem.message("“on” is a day as 2026-10-06") }
            let read = name == "markRead" && ((op["read"] as? Bool) ?? true)
            let chapters = Array(ref.chapter...(ref.endChapter ?? ref.chapter))
            for c in chapters { _ = try chapter(ref.book, c) }
            let days = actions.readDays()
            let change = chapters.filter { (days["\(ref.book)|\($0)"]?.contains(day) ?? false) != read }
            let label = "\(ref.book) " + (chapters.count == 1 ? "\(chapters[0])" : "\(chapters[0])–\(chapters.last!)")
            guard !change.isEmpty else { return skip("\(label) is \(read ? "marked read" : "not marked read") on \(day) already") }
            return step((read ? "Mark read " : "Take back read for ") + label) {
                for c in change { try actions.markRead(book: ref.book, chapter: c, today: day, read: read) }
                return did((read ? "Marked read " : "Took back read for ") + "\(change.count) chapter\(change.count == 1 ? "" : "s") of \(label) on \(day)")
            }

        // Every work on a verse (decision 90): a commentary read on some verses, or not.
        case "markCommentaryRead", "unmarkCommentaryRead":
            let ref = try passage(try required(op, "passage", "the verses, e.g. “Romans 8:28”"))
            guard let start = ref.verse, ref.endChapter == nil else { throw Problem.message("A commentary is marked read on verses within one chapter, e.g. “Romans 8:28”") }
            let end = ref.endVerse ?? start
            _ = try chapter(ref.book, ref.chapter)
            let asked = try required(op, "work", "the commentary, by its id or name (“john-calvin”, “Calvin”)")
            let works = model.openLibrary.sources(kind: "commentary") + [Sermons.expositions]
            guard let work = works.first(where: { $0.id == asked })
                    ?? works.first(where: { $0.short.caseInsensitiveCompare(asked) == .orderedSame || $0.name.caseInsensitiveCompare(asked) == .orderedSame }) else {
                throw Problem.message("No commentary called “\(asked)” in the library")
            }
            let read = name == "markCommentaryRead"
            let label = "\(work.short) on \(ref.book) \(ref.chapter):\(start)" + (end != start ? "–\(end)" : "")
            let now = actions.commentaryReads(book: ref.book, chapter: ref.chapter, start: start, end: end).contains(work.id)
            guard now != read else { return skip("\(label) is \(read ? "marked read" : "not marked read") already") }
            return step((read ? "Mark read " : "Take back read for ") + label) {
                let record = try actions.setCommentaryRead(book: ref.book, chapter: ref.chapter, start: start, end: end, source: work.id, read: read)
                return did((read ? "Marked read " : "Took back read for ") + label, ["commentaryRead": record.uid])
            }

        // Your works in Every work (lane Commentary order): the works he wants first, top first,
        // replacing the list; [] takes every work out (the record is changed, never removed). Lane
        // Commentary templates: `others` orders the rest (left out, they're kept), `template` names
        // the template (left out: Your order; a name no kept template has makes a new one).
        case "setCommentaryOrder":
            guard let given = op["works"] as? [Any] else {
                throw Problem.message("“works” is a list of commentaries, top first, by id or name (“john-calvin”, “Calvin”); [] for none")
            }
            let works = try commentaryWorks(given, field: "works")
            var othersGiven: [OpenLibrary.Source]?
            if let value = op["others"], !(value is NSNull) {
                guard let list = value as? [Any] else { throw Problem.message("“others” is a list of commentaries in your order, by id or name") }
                othersGiven = try commentaryWorks(list, field: "others")
            }
            let target = try commentaryTemplate(op, making: true)
            let current = target.uid.map { actions.commentaryOrder($0) } ?? CommentaryOrder.Template()
            let template = CommentaryOrder.Template(works: works.map(\.id), others: othersGiven.map { $0.map(\.id) } ?? current.others)
            let label = (works.isEmpty ? "no works" : works.map(\.short).joined(separator: ", "))
                + (othersGiven.map { " (then \($0.count) others in order)" } ?? "")
            if let uid = target.uid {
                guard current != template else { return skip("\(target.name)'s works are \(label) already") }
                return step("Set \(target.name)'s works to \(label)") {
                    let record = try actions.setCommentaryOrder(template, uid: uid)
                    return did("Set \(target.name)'s works to \(label)", ["commentaryOrder": record.uid])
                }
            }
            return step("Make the template \(target.name): \(label)") {
                // An earlier op in this file may have made it: that one is set, never a second of the name.
                let made = actions.commentaryTemplates().filter { $0.name.caseInsensitiveCompare(target.name) == .orderedSame }
                if made.count == 1 {
                    let others = othersGiven.map { $0.map(\.id) } ?? actions.commentaryOrder(made[0].uid).others
                    let record = try actions.setCommentaryOrder(CommentaryOrder.Template(works: works.map(\.id), others: others), uid: made[0].uid)
                    return did("Set \(made[0].name)'s works to \(label)", ["commentaryOrder": record.uid])
                }
                let record = try actions.newCommentaryTemplate(named: target.name, template)
                return did("Made the template \(target.name): \(label)", ["commentaryOrder": record.uid])
            }

        // A commentary template's name (lane Commentary templates); Your order's too.
        case "renameCommentaryTemplate":
            let target = try commentaryTemplate(op, making: false)
            let name = try required(op, "name", "the template's new name")
            guard let uid = target.uid else { throw Problem.message("No template called “\(target.name)”") }
            guard target.name != name else { return skip("The template is called \(name) already") }
            return step("Rename the template \(target.name) to \(name)") {
                let record = try actions.renameCommentaryTemplate(uid, to: name)
                return did("Renamed the template \(target.name) to \(name)", ["commentaryOrder": record.uid])
            }

        // Off the list, kept (every record gets `deletedAt`); Your order stays. Restore brings it back.
        case "removeCommentaryTemplate":
            let target = try commentaryTemplate(op, making: false)
            guard let uid = target.uid else { throw Problem.message("No template called “\(target.name)”") }
            guard uid != CommentaryOrder.mine else { throw Problem.message("Your order stays (rename it if you like)") }
            return step("Remove the template \(target.name) (it can be restored)") {
                let record = try actions.removeCommentaryTemplate(uid)
                return did("Removed the template \(target.name) (it can be restored)", ["commentaryOrder": record.uid])
            }

        case "restoreCommentaryTemplate":
            let asked = try required(op, "template", "the removed template, by name or id")
            let removed = actions.removedCommentaryTemplates().filter { $0.uid == asked || $0.name.caseInsensitiveCompare(asked) == .orderedSame }
            guard !removed.isEmpty else {
                if actions.commentaryTemplates().contains(where: { $0.uid == asked || $0.name.caseInsensitiveCompare(asked) == .orderedSame }) {
                    return skip("\(asked) isn't removed")
                }
                throw Problem.message("No removed template called “\(asked)”")
            }
            guard removed.count == 1 else { throw Problem.message("More than one removed template is called “\(asked)”; give its id") }
            let found = removed[0]
            return step("Restore the template \(found.name)") {
                let record = try actions.restoreCommentaryTemplate(found.uid)
                return did("Restored the template \(found.name)", ["commentaryOrder": record.uid])
            }

        // The Library's Finished (lane Lib): a work he has opened, marked Finished or taken up
        // again (`"finished": false`); its place is kept either way.
        case "finishBook":
            let resource = try required(op, "book", "the work, as its resource: “book:institutes”, “commentary:john-calvin”, “vault:…”, “sermons:spurgeon” or one sermon's “preached:…” (`wol library` lists them)")
            var finished = true
            if let value = op["finished"], !(value is NSNull) {
                guard let given = value as? Bool else { throw Problem.message("“finished” is true (Finished) or false (reading it again)") }
                finished = given
            }
            // One sermon (lane sermon-items): its own Finished, never its source's.
            if let page = SermonItems.page(resource) {
                guard model.catalog.contains(where: { $0.id == resource }) else {
                    throw Problem.message("No sermon “\(resource)” in the library (`wol library --kind sermons` lists them)")
                }
                let name = model.sermonTitle(page)
                guard actions.isFinished(resource) != finished else {
                    return skip("“\(name)” is \(finished ? "marked Finished" : "not marked Finished") already")
                }
                return step(finished ? "Mark “\(name)” Finished" : "Take up “\(name)” again (not Finished)") {
                    guard try actions.setSermonFinished(resource, page: page, title: name, finished: finished) else {
                        return Outcome(index: index, op: "finishBook", status: "skip",
                                       detail: "“\(name)” is \(finished ? "marked Finished" : "not marked Finished") already")
                    }
                    var leftUpNext = false
                    if finished { leftUpNext = try actions.removeFromUpNext(resource, copies: []) }
                    return did((finished ? "Marked “\(name)” Finished" : "Took up “\(name)” again; it's no longer Finished")
                               + (leftUpNext ? ", and took it off Up next" : ""), ["book": resource])
                }
            }
            guard let id = Reading.BookID(resource: resource) else {
                throw Problem.message("“\(resource)” isn't a work read in the reader: give book:…, commentary:…, vault:… or sermons:… (`wol library` lists them)")
            }
            let name = model.shelf.info(id)?.title ?? resource
            // The place may be on another copy of the work only (his vault's copy, an edition).
            var places = actions.readingPlaces(of: id.resource)
            if places.isEmpty { places = model.copies(of: id.resource).flatMap { actions.readingPlaces(of: $0) } }
            guard !places.isEmpty else {
                if !finished { return skip("“\(name)” isn't marked Finished") }
                throw Problem.message("He hasn't opened “\(name)” yet: a work is marked Finished once it has a reading place")
            }
            guard StudyActions.isFinished(places) != finished else {
                return skip("“\(name)” is \(finished ? "marked Finished" : "not marked Finished") already")
            }
            return step(finished ? "Mark “\(name)” Finished" : "Take up “\(name)” again (not Finished)") {
                // Every copy of the book with a place (his vault's and the Library's are one book,
                // lane BOOK), as the Library's Finished and reopening do; one time for all.
                let at = Date.now
                var any = false
                for copy in model.copies(of: id.resource) where finished || StudyActions.isFinished(actions.readingPlaces(of: copy)) {
                    if try actions.setFinished(copy, finished: finished, at: at) { any = true }
                }
                guard any else { throw Problem.message("“\(name)” has no reading place any more") }
                // Finished takes the work off Up next, once for the work, saved (lane reshelving).
                var leftUpNext = false
                if finished { leftUpNext = try actions.removeFromUpNext(model.workID(id.resource), copies: model.copies(of: id.resource)) }
                return did((finished ? "Marked “\(name)” Finished" : "Took up “\(name)” again; it's no longer Finished")
                           + (leftUpNext ? ", and took it off Up next" : ""), ["book": id.resource])
            }

        // Up next (lane reshelving): a work put on the hand-made list to read next, or taken off
        // (`"on": false`). Keyed by the work, whichever edition's id is given; nothing is deleted.
        case "upNext":
            let given = try required(op, "work", "the work, by its id or any edition's resource: “book:institutes”, “source:nave” (`wol library` lists them)")
            var on = true
            if let value = op["on"], !(value is NSNull) {
                guard let flag = value as? Bool else { throw Problem.message("“on” is true (put it on Up next) or false (take it off)") }
                on = flag
            }
            let work = model.workID(given)
            let copies = model.copies(of: given).filter { $0 != work }
            let found = model.catalog.first { $0.id == work || $0.id == given || $0.aliases.contains(given) }
            let seen = actions.upNextCopies([work] + copies)
            let name = found?.title ?? UpNext.winner(seen.filter { !$0.title.isEmpty })?.title ?? given
            if on, found == nil { throw Problem.message("No work “\(given)” in the library (`wol library` lists them)") }
            guard UpNext.isOn(seen) != on else { return skip("“\(name)” is \(on ? "on" : "not on") Up next already") }
            return step(on ? "Put “\(name)” on Up next" : "Take “\(name)” off Up next") {
                let changed: Bool
                if on { changed = try actions.addToUpNext(work, copies: copies, title: name) }
                else { changed = try actions.removeFromUpNext(work, copies: copies) }
                guard changed else {
                    return Outcome(index: index, op: "upNext", status: "skip", detail: "“\(name)” is \(on ? "on" : "not on") Up next already")
                }
                return did(on ? "Put “\(name)” on Up next" : "Took “\(name)” off Up next", ["work": work])
            }

        case "startPlan":
            let kind = try required(op, "kind", "the plan: " + (Daily.planKinds.map(\.kind)
                + ["mcheyne", "mcheyne-january", Daily.koechlin, Daily.fiveDay, Daily.horner, "custom", "days"]).joined(separator: ", "))
            let start = string(op, "start") ?? model.today
            guard Day.date(start) != nil else { throw Problem.message("“start” is a day as 2026-10-06") }
            var custom: [String] = [], days = 30, calendar: [[String]] = [], named = "", planKind = kind
            if kind == "days" {
                // A plan of his own days, as he wrote them (Advent 2026): `readings` holds each day's list,
                // whole chapters ("Luke 3") or verses of one chapter ("Acts 18:1-18"). Kept as a calendar
                // plan (the topical kind's tracks), so Today, Mark Read and skipped days work as for M'Cheyne.
                named = (string(op, "name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !named.isEmpty else { throw Problem.message("Give the plan a “name”") }
                guard let list = op["readings"] as? [Any], (1...1000).contains(list.count) else {
                    throw Problem.message("Give “readings”: each day's readings as a list, 1 to 1,000 days")
                }
                for day in list {
                    guard let codes = day as? [String] else { throw Problem.message("Each day in “readings” is a list of readings") }
                    calendar.append(try codes.map { code in
                        guard let r = Daily.calendarReading(code), let found = References.findBook(r.book, in: bookList),
                              (1...found.chapters).contains(r.chapter),
                              r.verses.map({ $0.range(of: #"^\d+(–\d+)?$"#, options: .regularExpression) != nil }) ?? true
                        else { throw Problem.message("“\(code)” isn't a chapter, or verses of one chapter, in your library") }
                        return "\(found.name) \(r.chapter)" + (r.verses.map { ":" + $0.replacingOccurrences(of: "–", with: "-") } ?? "")
                    })
                }
                guard calendar.contains(where: { !$0.isEmpty }) else { throw Problem.message("“readings” has no readings") }
                if actions.fetch(ReadingPlan.self).contains(where: { $0.kind == "topical" && $0.name == named && $0.removedAt == nil }) {
                    return skip("“\(named)” is a reading plan already")
                }
                planKind = "topical"
            } else if kind == "custom" {
                for b in strings(op, "books") {
                    guard let found = References.findBook(b, in: bookList) else { throw Problem.message("No book “\(b)” in your library") }
                    custom.append(found.name)
                }
                days = try number(op, "days") ?? 30
                guard !custom.isEmpty, (1...1000).contains(days) else { throw Problem.message("Give “books” and 1 to 1,000 “days”") }
            } else if kind == "mcheyne" || kind == "mcheyne-january" {
                let source = model.openLibrary.calendar("mcheyne")
                guard !source.isEmpty else { throw Problem.message("M‘Cheyne’s calendar isn't in the open library on this Mac") }
                let fromJanuary = kind == "mcheyne-january" || flag(op, "fromJanuary")
                calendar = Daily.calendarDays(source, start: model.today, fromJanuary: fromJanuary)
                named = fromJanuary ? "M‘Cheyne’s calendar, from 1 January" : "M‘Cheyne’s calendar"
                planKind = "mcheyne"
            } else if kind == Daily.koechlin {
                // Koechlin's Day by Day: its 1,825 days from Year 1, 1 January, starting on `start`.
                calendar = Daily.koechlinDays(model.openLibrary.calendar(Daily.koechlin))
                guard !calendar.isEmpty else { throw Problem.message("Day by Day isn't in the open library on this Mac") }
                named = Daily.koechlinName
                if actions.fetch(ReadingPlan.self).contains(where: { $0.kind == Daily.koechlin && $0.removedAt == nil && $0.finishedAt == nil }) {
                    return skip("“\(Daily.koechlinName)” is under way already (remove it first to start again)")
                }
            } else if kind == Daily.fiveDay {
                // The Five Day schedule from week 1, its readings Monday to Friday from `start` (lane content-plans).
                calendar = Daily.fiveDayDays(model.openLibrary.calendar(Daily.fiveDay), start: start)
                guard !calendar.isEmpty else { throw Problem.message("The Five Day Bible Reading Schedule isn't in the open library on this Mac") }
                named = Daily.fiveDayName
            } else if kind == Daily.horner {
                // Horner's ten lists: a year of ten chapters a day, each list round and round.
                calendar = Daily.hornerDays(books: model.books)
                guard !calendar.isEmpty else { throw Problem.message("Horner's lists need all 66 books in the library") }
                named = Daily.hornerName
            } else {
                guard Daily.planKinds.contains(where: { $0.kind == kind }) else { throw Problem.message("Unknown reading plan “\(kind)”") }
            }
            return step("Start the reading plan “\(kind)”") {
                let plan = try actions.startPlan(kind: planKind, books: model.books, custom: custom, days: days, calendar: calendar, named: named, today: start)
                return did("Started “\(plan.name)” (\(plan.startOn) to \(plan.endOn))", ["plan": plan.uid])
            }

        case "changePlan":
            let plan = try readingPlan(try required(op, "plan", "the plan's name or ID"))
            let extend = try number(op, "extend")
            let remove: Bool? = flag(op, "remove") ? true : flag(op, "restore") ? false : nil
            // Its reading days (lane Plan reading days): "readingDays" ("mon,tue,…", a list, or
            // "every day"), "keep": "end" (more a reading day) or "pace" (a later end).
            if let given = op["readingDays"] {
                guard extend == nil, remove == nil else { throw Problem.message("Change “readingDays” on its own") }
                guard !Daily.calendars.contains(plan.kind) else { throw Problem.message("“\(plan.name)” reads by date: skip a day instead (skipPlanDay)") }
                let text = (given as? [String])?.joined(separator: ",") ?? "\(given)"
                let weekdays = text.lowercased().contains("every") ? Set(ReadingSchedule.weekdayNames) : ReadingSchedule.parse(text)
                guard !weekdays.isEmpty else { throw Problem.message("“readingDays”: weekdays as mon, tue, wed, thu, fri, sat, sun, or \"every day\"") }
                let keep = StudyActions.Keep(rawValue: string(op, "keep") ?? "end")
                guard let keep else { throw Problem.message("“keep”: \"end\" or \"pace\"") }
                if ReadingSchedule.text(weekdays) == plan.readingDays { return skip("“\(plan.name)” is read on those days already") }
                return step("Read “\(plan.name)” on \(ReadingSchedule.text(weekdays).isEmpty ? "every day" : ReadingSchedule.text(weekdays))") {
                    let today = model.today
                    let chapters = Dictionary(model.books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
                    let now = Daily.status(plan, today: today, reads: actions.readDays(), chapters: chapters, schedule: actions.schedule(of: plan))
                    let shown = StudyActions.preview(plan, weekdays: weekdays, keep: keep, left: now.total - now.done,
                                              daysLeft: now.daysLeft, skipped: actions.skips(of: plan), today: today)
                    try actions.setReadingDays(plan, weekdays: weekdays, newEnd: keep == .pace ? shown.endOn : nil, today: today)
                    model.changed()
                    return did("“\(plan.name)”: about \(shown.perDay) a reading day, ends \(plan.endOn)", ["plan": plan.uid])
                }
            }
            guard extend != nil || remove != nil else { throw Problem.message("Give “extend” (days), “remove”, “restore” or “readingDays”") }
            if let extend, !(1...1000).contains(extend) { throw Problem.message("Extend by 1 to 1,000 days") }
            if extend == nil, (plan.removedAt != nil) == remove { return skip("“\(plan.name)” is \(remove! ? "removed" : "not removed") already") }
            return step("Change the reading plan “\(plan.name)”") {
                try actions.changePlan(plan, extend: extend, remove: remove, today: model.today)
                return did("“\(plan.name)”: " + [extend.map { "extended by \($0) days, to \(plan.endOn)" }, remove.map { $0 ? "removed" : "restored" }]
                    .compactMap { $0 }.joined(separator: ", "), ["plan": plan.uid])
            }

        // A day of a plan skipped on purpose, and taken back (lane Plan reading days). Neither touches
        // the reading log.
        case "skipPlanDay", "undoSkip":
            let plan = try readingPlan(try required(op, "plan", "the plan's name or ID"))
            let day = try required(op, "day", "the day, yyyy-MM-dd")
            guard Day.date(day) != nil else { throw Problem.message("“day” is yyyy-MM-dd") }
            let skipped = actions.skips(of: plan).contains(day)
            if name == "skipPlanDay" {
                guard day >= plan.startOn, day <= plan.endOn else { throw Problem.message("\(day) isn't in “\(plan.name)” (\(plan.startOn) to \(plan.endOn))") }
                if skipped { return skip("\(day) is skipped already in “\(plan.name)”") }
                return step("Skip \(day) in “\(plan.name)”") {
                    let made = try actions.skipPlanDay(plan, day: day)
                    model.changed()
                    return did("Skipped \(day) in “\(plan.name)”", ["plan": plan.uid, "skip": made.uid])
                }
            }
            if !skipped { return skip("\(day) isn't skipped in “\(plan.name)”") }
            return step("Take back the skip of \(day) in “\(plan.name)”") {
                try actions.undoSkip(plan, day: day)
                model.changed()
                return did("\(day) is a reading day of “\(plan.name)” again", ["plan": plan.uid])
            }

        // MARK: Memory and links
        case "memorize":
            let place = try verses(try required(op, "passage", "up to 5 verses, e.g. “Ps 23:1-3”"))
            let passage = Daily.Passage(book: place.chapter.book, chapter: place.chapter.chapter, start: place.start, end: place.end)
            guard place.end - place.start < 5 else { throw Problem.message("Memorise up to 5 verses at a time") }
            if actions.fetch(MemoryVerse.self).contains(where: { $0.retiredAt == nil && $0.book == passage.book && $0.chapter == passage.chapter && $0.start == passage.start && $0.end == passage.end }) {
                return skip("\(passage.label) is being memorised already")
            }
            return step("Memorise \(passage.label)") {
                let verse = try actions.memorize(passage, sourceHash: place.chapter.sha256, today: model.today)
                return did("Memorising \(verse.reference), first due today", ["memory": verse.uid])
            }

        case "link", "unlink", "restoreLink":
            func span(_ key: String) throws -> Daily.Passage {
                let p = try verses(try required(op, key, "a passage (“\(key)”)"))
                return Daily.Passage(book: p.chapter.book, chapter: p.chapter.chapter, start: p.start, end: p.end)
            }
            let all = actions.fetch(PassageLink.self)
            let found: PassageLink?
            if name != "link", let ref = string(op, "link") {
                found = try byID(all, ref, uid: \.uid, what: "link")
            } else {
                let (from, to) = (try span("from"), try span("to"))
                found = all.first { Set([$0.from, $0.to]) == Set([from, to]) }
                if name == "link" {
                    let note = string(op, "note") ?? ""
                    guard note.count <= 2000 else { throw Problem.message("Keep a link note to 2,000 characters") }
                    if let found, found.deletedAt == nil, note.isEmpty || note == found.note { return skip("\(from.label) and \(to.label) are linked already") }
                    return step("Link \(from.label) with \(to.label)") {
                        if let found, found.deletedAt != nil { try actions.remove(found, restore: true) }
                        let link = try actions.link(from, to: to, note: note)
                        return did("Linked \(from.label) with \(to.label)", ["link": link.uid])
                    }
                }
            }
            guard let found else { throw Problem.message("Those passages aren't linked") }
            let restore = name == "restoreLink"
            if (found.deletedAt != nil) == !restore { return skip(restore ? "The link is there already" : "The link is removed already") }
            return step((restore ? "Restore" : "Remove") + " the link \(found.from.label) ↔ \(found.to.label)") {
                try actions.remove(found, restore: restore)
                return did((restore ? "Restored" : "Removed") + " the link \(found.from.label) ↔ \(found.to.label)")
            }

        // MARK: Topic studies
        case "study":
            let target = try string(op, "study") ?? required(op, "title", "the study's title")
            let existing = study(target)
            if flag(op, "remove") || flag(op, "restore") {
                guard let existing else { throw Problem.message("No topic study “\(target)”") }
                let restore = flag(op, "restore")
                if (existing.deletedAt != nil) == !restore { return skip("“\(existing.title)” is \(restore ? "not removed" : "removed already")") }
                return step((restore ? "Restore" : "Remove") + " the study “\(existing.title)”") {
                    try actions.removeStudy(existing, restore: restore)
                    return did((restore ? "Restored" : "Removed") + " the study “\(existing.title)” (Removed keeps it to restore)")
                }
            }
            func studyItems(_ key: String) throws -> [StudyItem]? {
                guard let list = op[key] as? [Any] else { return nil }
                return try list.map { raw in
                    if let row = raw as? [String: Any], let ref = string(row, "note") {
                        try checkNote(ref, plan: plan)
                        return StudyItem(kind: "note", locator: ["note_id": ref], snapshot: [:], addedAt: TopicStudies.now)
                    }
                    let p = try verses(string(raw as? [String: Any] ?? [:], "passage") ?? "\(raw)")
                    let label = "\(p.chapter.book) \(p.chapter.chapter):\(p.start)" + (p.end != p.start ? "–\(p.end)" : "")
                    return StudyItem(kind: "passage", locator: ["book": p.chapter.book, "chapter": p.chapter.chapter, "start": p.start, "end": p.end],
                                     snapshot: ["label": label, "reasons": ["chosen by Claude"]], addedAt: TopicStudies.now)
                }
            }
            let replace = try studyItems("items"), add = try studyItems("addItems")
            let rename = string(op, "rename"), introduction = op["introduction"] as? String
            if let rename { guard (1...120).contains(rename.count) else { throw Problem.message("Give the study a title of up to 120 characters") } }
            if existing == nil { plan.studies.insert(key(target)) }
            return step(existing == nil ? "Make the topic study “\(target)”" : "Change the topic study “\(target)”") {
                @MainActor func resolved(_ items: [StudyItem]) throws -> [StudyItem] {
                    try items.map { item in
                        guard item.kind == "note" else { return item }
                        let note = try note(item.place("note_id"), plan: plan)
                        return TopicStudies.item(note: note, body: actions.body(note))
                    }
                }
                if let found = study(target) {
                    let items = try add.map { TopicStudies.items(found) + (try resolved($0)) } ?? replace.map { try resolved($0) }
                    try actions.updateStudy(found, title: rename, introduction: introduction, items: items, library: model.library)
                    return did("Changed the topic study “\(found.title)”", ["study": found.uid])
                }
                let made = try actions.createStudy(title: rename ?? target, query: string(op, "query") ?? target, introduction: introduction ?? "",
                                                   items: try resolved((replace ?? []) + (add ?? [])), library: model.library)
                return did("Made the topic study “\(made.title)” with \(TopicStudies.items(made).count) items", ["study": made.uid])
            }

        // MARK: Saved filters
        case "saveFilter", "removeFilter":
            let filterName = try required(op, "name", "the filter's name")
            if name == "removeFilter" {
                guard let saved = actions.savedFilters().first(where: { key($0.name) == key(filterName) }) else { return skip("No saved filter “\(filterName)”") }
                return step("Remove the saved filter “\(saved.name)”") { try actions.remove(saved); return did("Removed the saved filter “\(saved.name)”") }
            }
            let notebookName = string(op, "notebook"), tagName = string(op, "tag")
            if let n = notebookName, liveNotebook(n) == nil, !plan.notebooks.contains(key(n)) { throw Problem.message("No notebook named “\(n)”") }
            if let t = tagName, liveTag(t) == nil, !plan.tags.contains(key(String(t.drop { $0 == "#" }))) { throw Problem.message("No tag named “\(t)”") }
            let content = string(op, "content")?.lowercased()
            if let content, NoteFilter.Content(rawValue: content) == nil { throw Problem.message("“content” is typed, handwritten or mixed") }
            return step("Save the filter “\(filterName)”") {
                var definition: [String: Any] = ["view": string(op, "view") ?? "notes", "sort": string(op, "sort") ?? "canon"]
                if let q = string(op, "query") { definition["query"] = q }
                if let content { definition["content"] = content }
                if let b = string(op, "book") { definition["book"] = b }
                if let n = notebookName {
                    guard let nb = liveNotebook(n) else { throw Problem.message("No notebook named “\(n)”") }
                    definition["notebook"] = nb.uid
                }
                if let t = tagName {
                    guard let tag = liveTag(t) else { throw Problem.message("No tag named “\(t)”") }
                    definition["tag"] = tag.uid
                }
                let saved = try actions.saveFilter(NoteFilter(definition: definition), named: filterName)
                return did("Saved the filter “\(saved.name)”", ["filter": saved.uid])
            }

        // MARK: Drafts
        case "acceptDraft", "dismissDraft", "restoreDraft":
            let ref = try required(op, "draft", "the draft's ID, or “all”")
            let wanted = name == "restoreDraft" ? "dismissed" : "pending"
            let chosen = ref == "all" ? actions.drafts().filter { $0.status == wanted } : [try draft(ref)]
            if ref != "all", let only = chosen.first, only.status != wanted { throw Problem.message("That draft is \(only.status)") }
            guard !chosen.isEmpty else { return skip("No drafts are \(wanted)") }
            return step("\(name == "acceptDraft" ? "Accept" : name == "dismissDraft" ? "Dismiss" : "Restore") \(chosen.count) draft\(chosen.count == 1 ? "" : "s")") {
                var made: [String: String] = [:]
                for d in chosen where d.status == wanted {
                    if name == "acceptDraft" {
                        let r = try actions.accept(d, reviewed: d.noteUID.flatMap { actions.note($0) }.flatMap { actions.current($0) }?.uid)
                        made[d.uid] = r.noteUID
                        if let n = actions.note(r.noteUID) { plan.touch(n.anchor) }
                    } else {
                        try actions.dismiss(d, restore: name == "restoreDraft")
                    }
                }
                let verb = name == "acceptDraft" ? "Accepted" : name == "dismissDraft" ? "Dismissed" : "Put back to review"
                return did("\(verb) \(chosen.count) draft\(chosen.count == 1 ? "" : "s")", made)
            }

        // MARK: Sermons he heard (SermonRecord.swift)
        case "sermonRecording":
            let ref = try required(op, "sermon", "the sermon (its ID or title)")
            try checkSermon(ref, plan: plan)
            let found = try? sermon(ref, plan: plan)
            if found?.deletedAt != nil { throw Problem.message("Restore that sermon from Trash first") }
            let identity = found?.uid ?? key(ref)
            let saved = found.flatMap { actions.recording(of: $0, includingRemoved: true) }
            let old = plan.recordings[identity] ?? (choice: saved?.choice, removed: saved?.removedAt != nil)
            let action = string(op, "action") ?? (flag(op, "remove") ? "remove" : flag(op, "restore") ? "restore" : op["nudge"] != nil ? "nudge" : "set")
            func seconds(_ field: String, fallback: Double? = nil) throws -> Double {
                if op[field] == nil, let fallback { return fallback }
                guard let number = op[field] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
                    throw Problem.message("“\(field)” must be finite seconds")
                }
                return number.doubleValue
            }
            var next = old
            switch action {
            case "set":
                next = (try SermonRecordings.checked(.init(kind: string(op, "kind") ?? "audio",
                    link: required(op, "link", "the recording link"), vaultDocument: string(op, "vaultDocument") ?? "",
                    startsAt: seconds("startsAt", fallback: 0))), false)
            case "nudge":
                guard var choice = old.choice, !old.removed else { throw Problem.message("Choose a recording first") }
                choice.startsAt += try seconds(op["nudge"] == nil ? "seconds" : "nudge")
                next.choice = try SermonRecordings.checked(choice)
            case "remove", "restore":
                guard old.choice != nil else { throw Problem.message("Choose a recording first") }
                next.removed = action == "remove"
            default: throw Problem.message("sermonRecording action is set, nudge, remove or restore")
            }
            plan.recordings[identity] = next
            if old.choice == next.choice && old.removed == next.removed { return skip("The recording is already so") }
            let result = next
            return step("\(action) the recording of \(ref)") {
                let sermon = try self.sermon(ref, plan: plan)
                if action == "remove" { try actions.removeRecording(sermon) }
                else if action == "restore" { try actions.restoreRecording(sermon) }
                else if let choice = result.choice { _ = try actions.setRecording(sermon, choice: choice) }
                return did("Changed the recording of “\(sermon.displayTitle)”", ["sermon": sermon.uid])
            }

        case "sermon":
            if let step = try checkSermonScrollOp(index, op, plan) { return step }
            let started: Date?
            if op.keys.contains("startedAt") {
                guard let text = op["startedAt"] as? String, let date = WebImport.date(text) else { throw Problem.message("startedAt is an ISO 8601 date; it cannot be cleared") }
                started = date
            } else { started = nil }
            let title = string(op, "title"), speaker = string(op, "speaker"), reads = string(op, "speakerReads")
            if let title { guard title.count <= SermonRecord.titleLimit else { throw Problem.message("Keep a sermon's title to \(SermonRecord.titleLimit) characters") } }
            if let speaker { guard speaker.count <= SermonRecord.speakerLimit else { throw Problem.message("Keep the speaker's name to \(SermonRecord.speakerLimit) characters") } }
            if let reads { guard reads.count <= SermonRecord.translationLimit else { throw Problem.message("Keep the translation's name to \(SermonRecord.translationLimit) characters") } }
            let day = try sermonDay(op), list = try sermonPassages(op)
            let main: PassageRef?? = try list.map { .some($0[0]) } ?? mainPassage(op)
            let others = Array(list?.dropFirst() ?? [])
            if let list, list.count > SermonRecord.mostPassages {
                throw Problem.message("A sermon holds up to \(SermonRecord.mostPassages) passages")
            }
            guard let ref = string(op, "sermon") else {
                // A new sermon; the same title, speaker and day again is the one made already.
                let wantedDay: String? = day ?? nil
                if let alias = string(op, "as") {
                    guard !plan.sermonAliases.contains(alias) else { throw Problem.message("“as”: “\(alias)” names another sermon in this file") }
                    plan.sermonAliases.insert(alias)
                }
                if let title { plan.sermonTitles.insert(key(title)) }
                let clean = { (t: String?) in (t ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                // Never a journal day: a new sermon is neither matched against one nor made as one.
                if !clean(title).isEmpty, let same = actions.sermons().first(where: {
                    !$0.isJournalDay && $0.title == clean(title) && $0.speaker == clean(speaker) && $0.heldOn == wantedDay
                }) {
                    if let started, let kept = same.startedAt, started != kept { throw Problem.message("The sermon's start time is already kept") }
                    if let started, same.startedAt == nil {
                        return step("Keep the sermon's start time") {
                            try actions.startSermonScroll(same, at: started)
                            if let alias = string(op, "as") { plan.madeSermons[alias] = same.uid }
                            return did("Kept the sermon's start time", ["sermon": same.uid])
                        }
                    }
                    if let alias = string(op, "as") { plan.madeSermons[alias] = same.uid }
                    var outcome = Outcome(index: index, op: name, status: "skip", detail: "“\(same.displayTitle)” is here already")
                    outcome.made = ["sermon": same.uid]
                    return Step(outcome: outcome, run: nil)
                }
                return step("Start the sermon “\(title ?? "untitled")”") {
                    let made = try actions.startSermon(title: title ?? "", speaker: speaker ?? "", heldOn: wantedDay, passage: main ?? nil,
                                                       speakerReads: reads ?? "")
                    if !others.isEmpty { try actions.setPassages(made, main: made.mainPassage, cited: others) }
                    if let started { try actions.startSermonScroll(made, at: started) }
                    if let alias = string(op, "as") { plan.madeSermons[alias] = made.uid }
                    return did("Started the sermon “\(made.displayTitle)”", ["sermon": made.uid])
                }
            }
            try checkSermon(ref, plan: plan)
            if let title { plan.sermonTitles.insert(key(title)) }  // later ops may name it by its new title
            if let found = try? sermon(ref, plan: plan) {
                // Checked now, so nothing is half-made: in Trash, or more passages than it holds.
                if let main { _ = try actions.passagePlan(found, main: main, cited: others) }
                let cited = Set(actions.passages(of: found).map(\.label))
                if let started, let kept = found.startedAt, started != kept { throw Problem.message("The sermon's start time is already kept") }
                let same = (started.map { $0 == found.startedAt } ?? true) && (title.map { $0 == found.title } ?? true) && (speaker.map { $0 == found.speaker } ?? true)
                    && (reads.map { $0 == found.speakerReads } ?? true) && (day.map { $0 == found.heldOn } ?? true)
                    && (main.map { $0?.formatted == found.mainPassage?.formatted } ?? true)
                    && others.allSatisfy { cited.contains($0.formatted) }
                if same { return skip("“\(found.displayTitle)” says so already") }
            }
            return step("Change the sermon \(ref)") {
                let found = try sermon(ref, plan: plan)
                try actions.editSermon(found, title: title, speaker: speaker, heldOn: day, speakerReads: reads)
                if let started { try actions.startSermonScroll(found, at: started) }
                // The main passage it replaces stays cited (StudyActions.setPassages).
                if let main { try actions.setPassages(found, main: main, cited: others) }
                return did("Changed the sermon “\(found.displayTitle)”", ["sermon": found.uid])
            }

        case "trashSermon", "restoreSermon":
            let ref = try required(op, "sermon", "the sermon (its ID or title)")
            let restore = name == "restoreSermon"
            if !ref.hasPrefix("@") {
                let found = try sermon(ref, plan: plan)
                if (found.deletedAt != nil) == !restore { return skip(restore ? "The sermon isn't in Trash" : "The sermon is in Trash already") }
            } else {
                try checkSermon(ref, plan: plan)
            }
            return step(restore ? "Take the sermon \(ref) out of Trash" : "Move the sermon \(ref) to Trash") {
                let found = try sermon(ref, plan: plan)
                try actions.trash(found, restore: restore)
                return did((restore ? "Restored the sermon “" : "Moved to Trash the sermon “") + found.displayTitle + "” (its pages and passages stay with it)",
                           ["sermon": found.uid])
            }

        case "cite", "uncite", "moveCitation":
            let ref = try required(op, "sermon", "the sermon (its ID or title)")
            try checkSermon(ref, plan: plan)
            let texts = strings(op, "passages") + strings(op, "passage")
            guard !texts.isEmpty else { throw Problem.message("Give the passage (“passage”, or “passages”: a list)") }
            let refs = try texts.map { text -> PassageRef in
                let r = try passage(text)
                _ = try chapter(r.book, r.chapter)
                return r
            }
            let at = try number(op, name == "moveCitation" ? "to" : "at")
            if let at, at < 1 { throw Problem.message("Positions count from 1") }
            let found = try? sermon(ref, plan: plan)
            let cited = found.map { actions.passages(of: $0).map(\.label) } ?? []
            let labels = refs.map(\.formatted).joined(separator: ", ")
            switch name {
            case "cite":
                let noteRef = string(op, "note")
                if let noteRef { try checkNote(noteRef, plan: plan) }
                return step("Cite \(labels) in the sermon \(ref)") {
                    let s = try sermon(ref, plan: plan)
                    let noteUID = try noteRef.map { try note($0, plan: plan).uid }
                    var made: [String: String] = ["sermon": s.uid]
                    for (i, r) in refs.enumerated() {
                        let wanted = at.map { $0 - 1 + i }
                        let p = try actions.cite(r, in: s, at: wanted, from: noteUID)
                        if let wanted, actions.passages(of: s).firstIndex(where: { $0.uid == p.uid }) != wanted {
                            try actions.move(p, to: wanted)
                        }
                        made[r.formatted] = p.uid
                    }
                    return did("Cited \(labels) in “\(s.displayTitle)”", made)
                }
            case "uncite":
                guard found == nil || refs.contains(where: { cited.contains($0.formatted) }) else { return skip("\(labels): not cited") }
                return step("Take \(labels) off the sermon \(ref)'s passages") {
                    let s = try sermon(ref, plan: plan)
                    for p in actions.passages(of: s) where refs.contains(where: { $0.formatted == p.label }) { try actions.remove(p) }
                    return did("Took \(labels) off “\(s.displayTitle)”'s passages (citing it again brings it back)", ["sermon": s.uid])
                }
            default:
                guard refs.count == 1, let to = at else { throw Problem.message("Give one “passage” and where it goes (“to”, 1 for first)") }
                if let found, !cited.contains(refs[0].formatted) { throw Problem.message("\(labels) isn't cited in “\(found.displayTitle)”") }
                if cited.firstIndex(of: refs[0].formatted) == to - 1 { return skip("\(labels) is there already") }
                return step("Move \(labels) to place \(to) in the sermon \(ref)'s passages") {
                    let s = try sermon(ref, plan: plan)
                    guard let p = actions.passages(of: s).first(where: { $0.label == refs[0].formatted }) else {
                        throw Problem.message("\(labels) isn't cited in “\(s.displayTitle)”")
                    }
                    try actions.move(p, to: to - 1)
                    return did("Moved \(labels) to place \(to) in “\(s.displayTitle)”", ["sermon": s.uid])
                }
            }

        case "putInSermon", "takeOutOfSermon":
            let ref = try required(op, "sermon", "the sermon (its ID or title)")
            try checkSermon(ref, plan: plan)
            let noteRef = try required(op, "note", "the note's ID")
            try checkNote(noteRef, plan: plan)
            if name == "takeOutOfSermon" {
                if let s = try? sermon(ref, plan: plan), let n = try? note(noteRef, plan: plan) {
                    if SermonRecord.sermonUID(of: n.resource) == s.uid {
                        throw Problem.message("That page was written in the sermon; trash it (trashNote) instead")
                    }
                    if !actions.items(in: s).contains(where: { $0.note.uid == n.uid }) { return skip("The note isn't in “\(s.displayTitle)”") }
                }
                return step("Take the note \(noteRef) out of the sermon \(ref)") {
                    let s = try sermon(ref, plan: plan), n = try note(noteRef, plan: plan)
                    try actions.takeOut(n, of: s)
                    return did("Took the note on \(n.anchor.reference) out of “\(s.displayTitle)” (the note is unchanged)", ["sermon": s.uid, "note": n.uid])
                }
            }
            let place = try placing(op)
            if let s = try? sermon(ref, plan: plan), let n = try? note(noteRef, plan: plan),
               let item = actions.items(in: s).first(where: { $0.note.uid == n.uid }), item.entry != nil,
               item.part == place.part, item.kind == place.kind, place.index == nil {
                return skip("The note is in “\(s.displayTitle)” so already")
            }
            return step("Put the note \(noteRef) in the sermon \(ref)") {
                let s = try sermon(ref, plan: plan), n = try note(noteRef, plan: plan)
                try actions.put(n, in: s, part: place.part, kind: place.kind, at: place.index)
                let part = SermonRecord.partNames[place.part] ?? place.part
                return did("Put the note on \(n.anchor.reference) in “\(s.displayTitle)” (\(part)\(place.kind == "point" ? ", a main point" : ""))",
                           ["sermon": s.uid, "note": n.uid])
            }

        // MARK: Pen sets and study arrangements (StudySetups.swift)
        case "penSet":
            return try penSetStep(op, plan: plan, step: step, skip: skip, did: did)
        case "arrangement":
            return try arrangementStep(op, plan: plan, step: step, skip: skip, did: did)
        // The tabs beside the text (BesideTabs.swift): open, close, link, tile.
        case "beside":
            return try besideStep(op, step: step, skip: skip, did: did)

        // MARK: Questions (Questions.swift)
        case "flagQuestion":
            let noteRef = try required(op, "note", "the note's ID")
            let n = try note(noteRef, plan: plan)
            let pages = actions.notePages(n)
            let ids = pages.map(\.0)
            let which = try number(op, "drawing") ?? 1
            guard !ids.isEmpty else { throw Problem.message("The note on \(n.anchor.reference) has no handwriting to flag") }
            guard (1...ids.count).contains(which) else { throw Problem.message("“drawing”: the note has \(ids.count) drawing\(ids.count == 1 ? "" : "s") (1 for the first)") }
            let selected = ids[which - 1]
            let leaf = actions.noteHandwritingMoved(n) && !actions.legacyNoteDrawings(n).contains(selected) ? actions.leaf(WritingLeaves.noteUID(n.uid)) : nil
            let drawing = leaf.map { WritingLeaves.pageUID(selected,leaf:$0.uid) } ?? selected
            guard let data = pages[which - 1].1 else { throw Problem.message("That drawing isn't on this Mac yet") }
            let page = CGSize(width: data.width, height: data.height)
            let numbers = { (key: String) -> [Double]? in (op[key] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } }
            let region: CGRect
            var outline: [Double] = []
            if let loop = op["outline"] as? [Any] {
                // A loop round the writing: [[x, y], …] (or x, y, x, y, …), at least three points.
                var pairs: [Double] = []
                for item in loop {
                    if let xy = item as? [Any] { pairs += xy.compactMap { ($0 as? NSNumber)?.doubleValue } }
                    else if let n = item as? NSNumber { pairs.append(n.doubleValue) }
                }
                let points = Questions.keptOnPage(Questions.thinned(Questions.points(pairs)), page: page)
                guard points.count >= 3 else { throw Problem.message("“outline” is a loop round the writing: [[x, y], …], three points or more, in the drawing's units") }
                outline = Questions.flat(points)
                region = Questions.clamped(Questions.bounds(points), page: page)
            } else if let r = numbers("region") {
                guard r.count == 4, r[2] > 0, r[3] > 0 else { throw Problem.message("“region” is [x, y, width, height] in the drawing's units") }
                region = Questions.clamped(CGRect(x: r[0], y: r[1], width: r[2], height: r[3]), page: page)
            } else if let p = numbers("at") {
                guard p.count == 2 else { throw Problem.message("“at” is [x, y] in the drawing's units") }
                region = QuestionMark.spot(at: CGPoint(x: p[0], y: p[1]), page: page).rect
            } else {
                throw Problem.message("Give where on the page: “outline” [[x, y], …], “region” [x, y, width, height] or “at” [x, y] (the drawing is \(data.width) wide, \(data.height) high)")
            }
            let label = string(op, "label") ?? ""
            let what = try purpose(op) ?? .question
            let rounded = QuestionMark(rect: region).rect
            let marks: [QuestionMark]
            if let leaf {
                // Resolved marks follow the ink. Idempotence compares the original requested
                // region, so padding in the request need not equal the element's tight bounds.
                let live = Set(actions.leafQuestionMarks(leaf, page: drawing).map(\.id))
                marks = actions.fetch(QuestionFlag.self).filter { live.contains($0.uid) }.map(MarkLabel.mark)
            } else { marks = actions.questionMarks(onDrawing: drawing) }
            if let same = marks.first(where: { $0.rect == rounded && $0.purpose == what }) {
                var outcome = Outcome(index: index, op: name, status: "skip", detail: "A \(what.noun) is marked there already")
                outcome.made = ["question": same.id]
                return Step(outcome: outcome, run: nil)
            }
            return step("Mark a \(what.noun) on the note on \(n.anchor.reference)") {
                let resolved = try note(noteRef, plan: plan)
                let f: QuestionFlag
                if let leaf {
                    f = try actions.flagQuestion(on: resolved, leaf: leaf, page: drawing, region: region, label: label, purpose: what, outline: outline)
                } else {
                    f = try actions.flagQuestion(on: resolved, drawing: drawing, region: region, label: label, purpose: what, outline: outline)
                }
                return did("Marked a \(what.noun) on the note on \(n.anchor.reference)" + (label.isEmpty ? "" : ": “\(label)”"), ["question": f.uid])
            }

        case "labelQuestion":
            if flag(op, "reread"), flag(op, "all") {
                guard op["label"] == nil else { throw Problem.message("Give label or reread, not both") }
                return step("Read all machine labels again; keep corrections") {
                    model.rereadAllMarks()
                    return did("Requested local reading of all eligible marks; results arrive later and corrections stay")
                }
            }
            let item = try question(op, plan: plan)
            let noun = item.purpose.noun
            guard let f = item.flag, item.kind == .ink else { throw Problem.message("A typed \(noun)'s words are its line in the note: use editNote") }
            if flag(op, "reread") {
                guard op["label"] == nil else { throw Problem.message("Give label or reread, not both") }
                guard MarkLabel.canRead(label: f.wordLabel, origin: f.wordOrigin) else { return skip("Kept the \(noun)'s corrected or older words") }
                return step("Read the \(noun)'s marked ink again") {
                    model.rereadMarks([f.uid])
                    return did("Requested local reading; the label updates only if it is still machine-written", ["question": f.uid])
                }
            }
            let label = string(op, "label") ?? ""
            if f.wordLabel == label, f.wordOrigin == "user" { return skip("The \(noun) says so already") }
            return step("Give the \(noun) words") {
                try actions.label(f, label)
                return did(label.isEmpty ? "Took the \(noun)'s words off" : "The \(noun) reads “\(label)”", ["question": f.uid])
            }

        case "answerQuestion":
            if let item = try prayerForAnswer(op, plan: plan) {
                let text = string(op, "answer")
                let answerNote = try string(op, "answerNote").map { try note($0, plan: plan).uid }
                if item.isAnswered, text.map({ $0 == item.answer }) ?? true, answerNote.map({ $0 == item.answerNoteUID }) ?? true {
                    return skip("Answered already")
                }
                return step("Answer the prayer “\(item.title)”") {
                    let flag = try actions.answer(item, text: text, noteUID: answerNote.map { .some($0) })
                    return did("Answered “\(item.title)” (the prayer stays, marked answered)", ["question": flag.uid])
                }
            }
            let item = try question(op, plan: plan)
            let text = string(op, "answer")
            let answerNote = try string(op, "answerNote").map { try note($0, plan: plan).uid }
            if item.isAnswered, text.map({ $0 == item.answer }) ?? true, answerNote.map({ $0 == item.answerNoteUID }) ?? true {
                return skip("Answered already")
            }
            return step("Answer the \(item.purpose.noun) “\(item.title)”") {
                let f = try actions.answer(item, text: text, noteUID: answerNote.map { .some($0) })
                return did("Answered “\(item.title)” (the \(item.purpose.noun) stays, marked answered)", ["question": f.uid])
            }

        case "reopenQuestion":
            let item = try question(op, plan: plan)
            let noun = item.purpose.noun
            // An "Answered:" line is answered by its words: only changing the line opens it again.
            guard !item.answeredLine else { throw Problem.message("“\(item.text)” is a line starting “Answered:” in the note: change the line (editNote) to open it again") }
            guard let f = item.flag, item.isAnswered else { return skip("The \(noun) is open") }
            return step("Open the \(noun) “\(item.title)” again") {
                try actions.reopen(f)
                return did("“\(item.title)” is open again (its answer is kept)", ["question": f.uid])
            }

        case "changeQuestionKind":
            // A mark on his handwriting switched between question, prayer and action: the same flag
            // (its words, answer and place kept). A typed one's line says what it is.
            let item = try question(op, plan: plan)
            let target = try required(op, "to", "what it becomes (“to”: question, prayer or action)")
            guard let to = QuestionPurpose(rawValue: target.lowercased()) else { throw Problem.message("“to” is question, prayer or action") }
            guard let f = item.flag, item.kind == .ink else { throw Problem.message(item.purpose.typedRule(to: to) + ". editNote changes the line") }
            let was = item.purpose
            if was == to { return skip("“\(item.title)” is \(to == .action ? "an" : "a") \(to.noun) already") }
            return step("Change the \(was.noun) “\(item.title)” to \(to == .action ? "an" : "a") \(to.noun)") {
                try actions.changeKind(f, to: to)
                model.questionKindChanged(f.uid, from: was, to: to)
                return did("“\(item.title)” is \(to == .action ? "an" : "a") \(to.noun) now, its words and answer kept "
                           + "(changeQuestionKind with to: \(was.noun) changes it back)", ["question": f.uid])
            }

        case "unflagQuestion", "restoreQuestion":
            let ref = try required(op, "question", "the question's, prayer's or action's ID")
            let restore = name == "restoreQuestion"
            let flags = actions.fetch(QuestionFlag.self).filter { $0.kind == "ink" }
            let f = try byID(flags, ref, uid: \.uid, what: "marked question, prayer or action")
            let noun = f.purposeKind.noun
            if (f.removedAt != nil) == !restore { return skip(restore ? "The \(noun) is on the page" : "The \(noun) is off the page already") }
            return step(restore ? "Put the \(noun) back on the page" : "Take the \(noun) off the page") {
                try actions.unflag(f, restore: restore)
                return did(restore ? "Put the \(noun) back on the page" : "Took the \(noun) off the page (restoreQuestion puts it back)", ["question": f.uid])
            }

        // MARK: Ink on the chapters' words (ScriptureInk.swift): erased or brought back, never drawn
        case "eraseInk", "restoreInk":
            let ref = try required(op, "ink", "the ink's ID (wol ink lists them)")
            let restore = name == "restoreInk"
            let ink = try byID(actions.fetch(ScriptureInk.self), ref, uid: \.uid, what: "ink")
            if (ink.removedAt != nil) == !restore { return skip(restore ? "The ink is on the text" : "The ink is erased already") }
            return step(restore ? "Bring back the ink on \(ink.anchor.reference)" : "Erase the ink on \(ink.anchor.reference)") {
                try actions.erase(ink, restore: restore)
                plan.touch(ink.anchor)
                return did((restore ? "Brought back the ink on " : "Erased the ink on ") + "\(ink.anchor.reference) (\(Quotation.marked(ink.quote)))"
                           + (restore ? "" : "; restoreInk brings it back"), ["ink": ink.uid])
            }

        // MARK: Sermon page templates and outlines (SermonTemplates.swift, SermonOutlines.swift)
        case "sermonTemplate":
            return try sermonTemplateStep(op, step: step, skip: skip, did: did)
        case "outline":
            return try outlineStep(op, plan: plan, step: step, skip: skip, did: did)

        // MARK: The window
        case "open":
            // A journal day's page in the drawing box (lane journal, ClaudeOps+Journal.swift).
            if let journal = try openJournalStep(index, op, plan) { return journal }
            if let ref = string(op, "arrangement") {
                // What a study arrangement holds, opened in the window.
                guard actions.arrangement(named: ref) != nil || plan.arrangements.contains(key(ref)) else {
                    throw Problem.message("No study arrangement called “\(ref)”")
                }
                return step("Arrange the window as “\(ref)”") {
                    guard let found = actions.arrangement(named: ref) else { throw Problem.message("No study arrangement called “\(ref)”") }
                    model.use(found)
                    return did("Arranged the window as “\(found.name)”")
                }
            }
            if string(op, "book") != nil {
                // A book in the reader's tabs (or beside the Bible with "beside": true), at a page.
                let (id, page) = try book(op)
                let beside = (op["beside"] as? Bool) == true
                // "link": how it follows the Bible (lane BOOK): "both", "follow" (follows the Bible,
                // never moving it) or "off". Window state, not the study.
                let follow: BookFollow?
                switch string(op, "link") {
                case nil: follow = nil
                case "both": follow = .both
                case "follow", "bible": follow = .bible
                case "off": follow = .off
                default: throw Problem.message("“link”: \"both\", \"follow\" or \"off\"")
                }
                return step("Open \(model.shelf.info(id)?.title ?? id.id)" + (follow.map { " (\($0.name))" } ?? "")) {
                    model.openBook(id, page: page?.id, placement: beside ? .beside : .reader)
                    if let follow, let session = model.session(tab: id.resource) { model.setFollow(session, follow) }
                    return did("Opened \(model.shelf.info(id)?.title ?? id.id)" + (page.map { " at “\($0.title)”" } ?? "")
                               + (follow.map { " · \($0.name)" } ?? ""))
                }
            }
            if string(op, "bible") != nil || op["under"] != nil {
                // The Bible on the page (BibleSwitcher.swift): a translation the library holds, or
                // NASB95; "under", another under each verse ("" for none). With "passage", it opens there.
                let wanted = string(op, "bible").map { $0 == AppModel.studyBible ? "" : $0 }
                let reading = model.openLibrary.readingChoices()
                if let wanted, !wanted.isEmpty, !reading.contains(where: { $0.id == wanted }) {
                    throw Problem.message("“bible”: \(([AppModel.studyBible] + reading.map(\.id)).joined(separator: ", "))")
                }
                let under = op["under"].map { "\($0)" == "<null>" ? "" : "\($0)" }
                if let under, !under.isEmpty, under != AppModel.studyBible, !model.openLibrary.besideChoices().contains(where: { $0.id == under }) {
                    throw Problem.message("“under”: a translation here, \"\(StudyBible.id)\" (under another Bible) or \"\" for none")
                }
                let ref = try string(op, "passage").map { try passage($0) }
                if let ref { _ = try chapter(ref.book, ref.chapter) }
                let name = wanted.map { $0.isEmpty ? AppModel.studyBible : $0 }
                // "tab": true puts that Bible in a tab of its own, the others kept (decision 116).
                let newTab = (op["tab"] as? Bool) == true
                return step("Read " + (ref.map { "\($0.formatted) " } ?? "") + (name.map { "in \($0)" + (newTab ? " in its own tab" : "") } ?? "with \(under ?? "") under each verse")) {
                    if let name, newTab { model.openBibleTab(name) } else if let wanted { model.readBible(wanted) }
                    if let under { model.readerOptions.parallel = under }
                    if let ref { model.open(ref) }
                    return did("Showing " + (ref.map { "\($0.formatted) in " } ?? "") + model.pageBibleName, ["bible": wanted ?? model.readerOptions.bible])
                }
            }
            if let text = string(op, "passage") {
                let ref = try passage(text)
                _ = try chapter(ref.book, ref.chapter)
                return step("Open \(ref.formatted)") { model.open(ref); return did("Opened \(ref.formatted)") }
            }
            if let ref = string(op, "note") {
                try checkNote(ref, plan: plan)
                return step("Open the note \(ref)") {
                    let note = try note(ref, plan: plan)
                    model.reveal(note)
                    model.open(note)
                    return did("Opened the note on \(note.anchor.reference)")
                }
            }
            if let ref = string(op, "outline") {
                // A sermon's outline beside the text (SermonOutlines.swift), its sermon open too.
                let found = try byID(actions.fetch(SermonAttachment.self), ref, uid: { $0.uid }, what: "outline")
                return step("Show “\(found.name)” beside the text") {
                    if let s = actions.sermon(found.sermonUID), s.deletedAt == nil, !s.isJournalDay { model.openSermon(s.uid) }
                    model.showOutline(found.uid)
                    return did("Showed “\(found.name)” beside the text", ["outline": found.uid])
                }
            }
            if let ref = string(op, "sermon") {
                // A sermon's page in the notes column, as the sermon he's in (App/SermonModel.swift).
                try checkSermon(ref, plan: plan)
                return step("Open the sermon \(ref)") {
                    let found = try sermon(ref, plan: plan)
                    if op["scroll"] as? Bool == true { model.openSermonBox(found) } else { model.openSermon(found.uid) }
                    return did("Opened the sermon “\(found.displayTitle)”", ["sermon": found.uid])
                }
            }
            if let opening = try openLessonStep(index, op, plan) { return opening }  // Lane w1-lesson: view "lessons", or lesson
            let view = try required(op, "view", "what to open: “passage”, “bible”, “note”, “book”, “sermon”, “journal”, “outline”, or “view”: today, memory, notes, drafts, sermons, search, clippings, guide, studies, readiness or trash")
            switch view {
            case "today": return step("Open Today") { model.showToday(); return did("Opened Today") }
            case "memory": return step("Open Memory") { model.showMemory(); return did("Opened Memory") }
            case "notes": return step("Show the notes") { model.showNotes(); return did("Showed the notes") }
            case "drafts": return step("Open Drafts from Claude") { model.reviewingDrafts = true; return did("Opened Drafts from Claude") }
            case "sermons": return step("Open Sermons I heard") { model.browsingSermons = true; return did("Opened Sermons I heard") }
            // The pages that were sheets are tabs (lane Every tab): each opens as its tab.
            case "search": return step("Open Search") { model.searching = true; return did("Opened Search") }
            case "clippings": return step("Open Clippings") { model.showClippings(); return did("Opened Clippings") }
            case "guide": return step("Open the Topic Guide") { model.libraryOpening = .guide(""); return did("Opened the Topic Guide") }
            case "studies": return step("Open your topic studies") { model.libraryOpening = .studies; return did("Opened your topic studies") }
            case "readiness": return step("Open Ready for Sunday") { model.showingReadiness = true; return did("Opened Ready for Sunday") }
            case "mywords", "my words": return step("Open My words") { model.showingMyWords = true; return did("Opened My words") }
            case "trash": return step("Open Trash") { model.showTrash(); return did("Opened Trash") }
            default: throw Problem.message("“view” is today, memory, notes, drafts, sermons, search, clippings, guide, studies, readiness, mywords or trash")
            }

        // MARK: Handwriting as a file (HandwritingExport.swift): saved in Native/Exports; the study is unchanged
        case "exportHandwriting":
            let options = try exportOptions(op)
            let noteRef = string(op, "note"), sermonRef = string(op, "sermon")
            // A journal day's pages (lane journal): `journal`, today or a day; the file is "Journal <day>".
            let journal: (day: String, uid: String)? = try op.keys.contains("journal") ? journalDayNamed(op, "journal") : nil
            guard [noteRef != nil, sermonRef != nil, journal != nil].filter({ $0 }).count == 1 else {
                throw Problem.message("Give a note (“note”), a sermon (“sermon”) or a journal day (“journal”) whose handwriting to export")
            }
            if let noteRef { try checkNote(noteRef, plan: plan) }
            if let sermonRef { try checkSermon(sermonRef, plan: plan) }
            if let journal { try checkJournalDayToExport(journal.day, journal.uid, plan) }
            let which = op["drawing"], fileName = string(op, "name")
            let exported: String
            if let noteRef { exported = "the note \(noteRef)" }
            else if let journal { exported = JournalDays.title(journal.day) }
            else { exported = "the sermon \(sermonRef ?? "")" }
            return step("Export the handwriting of " + exported + " as \(options.format.title)") {
                let source: HandwritingExport.Source?
                if let noteRef {
                    let note = try note(noteRef, plan: plan)
                    let drawings = actions.notePages(note).map(\.0)
                    guard !drawings.isEmpty else { throw Problem.message("The note on \(note.anchor.reference) has no handwriting") }
                    var only: String?
                    if let n = which as? Int {
                        guard (1...drawings.count).contains(n) else { throw Problem.message("The note has \(drawings.count) drawing\(drawings.count == 1 ? "" : "s")") }
                        only = drawings[n - 1]
                    } else if let id = which as? String, !id.isEmpty {
                        guard let found = drawings.first(where: { $0 == id || $0.hasPrefix(id) }) else { throw Problem.message("No drawing “\(id)” in the note") }
                        only = found
                    }
                    source = model.handwritingSource(note, only: only)
                } else if let journal {
                    source = try journalHandwriting(journal.day)
                } else {
                    let found = try sermon(sermonRef ?? "", plan: plan)
                    guard let made = model.handwritingSource(found) else { throw Problem.message("“\(found.displayTitle)” has no handwriting on this Mac") }
                    source = made
                }
                guard let source else { throw Problem.message("The handwriting isn't on this Mac yet (it may still be coming from iCloud)") }
                // Pages there but blank say so (W1-34), never that they're still coming.
                guard !source.drawings.isEmpty else { throw Problem.message("“\(source.title)”: \(HandwritingExport.pagesLine(source).lowercased())") }
                let url = try HandwritingExport.save(source, options: options, name: fileName ?? journal.map { JournalDays.exportName($0.day) })
                let pages = source.drawings.count == 1 ? "1 page" : "\(source.drawings.count) pages"
                return did("Saved \(pages) of handwriting (“\(source.title)”) as \(options.format.title): \(url.path)", ["file": url.path])
            }

        // My words (lane my-words, MyWords.swift): keep, remove, restore and review on or off; never a grade.
        case "keepWord", "removeWord", "restoreWord", "reviewWord":
            let raw = try required(op, "strong", "a Strong’s number, e.g. “G26” or “H2617”")
            guard let strong = ReferenceData.normalized(raw) else { throw Problem.message("“\(raw)” isn’t a Strong’s number (G or H and up to four digits)") }
            let here = actions.studiedWord(strong)
            switch name {
            case "keepWord":
                guard let lemma = model.reference.wordStudy(strong, order: model.bookOrder)?.entry?.lemma, !lemma.isEmpty else {
                    throw Problem.message("\(strong) isn’t in the word study’s data on this device")
                }
                if let here, !here.removed { return skip("\(lemma) (\(strong)) is in My words already") }
                let place = try verses(try required(op, "passage", "the verse it was kept from, e.g. “1 Cor 13:4”"))
                let at = WordAt(book: place.chapter.book, chapter: place.chapter.chapter, verse: place.start)
                return step("Keep \(lemma) (\(strong)) in My words") {
                    let word = try actions.keepWord(strong: strong, lemma: lemma, at: at)
                    return did("\(word.lemma) (\(word.strong)) is in My words, kept from \(at.book) \(at.chapter):\(at.verse)", ["word": word.uid])
                }
            case "removeWord", "restoreWord":
                guard let here else { throw Problem.message("\(strong) isn’t in My words") }
                let removing = name == "removeWord"
                if here.removed == removing { return skip("\(here.lemma) (\(strong)) is \(removing ? "removed" : "in My words") already") }
                return step((removing ? "Remove " : "Restore ") + "\(here.lemma) (\(strong))" + (removing ? " from My words" : " to My words")) {
                    if removing { try actions.removeWord(strong) } else { try actions.restoreWord(strong) }
                    return did("\(here.lemma) (\(strong)) " + (removing ? "removed from My words (Restore brings it back)" : "is back in My words"), ["word": here.uid])
                }
            default:
                guard let here else { throw Problem.message("\(strong) isn’t in My words") }
                guard let on = op["on"] as? Bool else { throw Problem.message("“on” is true or false (review in Memory)") }
                if here.reviewing == on { return skip("Review of \(here.lemma) (\(strong)) is \(on ? "on" : "off") already") }
                return step("Turn review of \(here.lemma) (\(strong)) \(on ? "on" : "off")") {
                    try actions.reviewWord(strong, on: on, today: model.today)
                    return did("Review of \(here.lemma) (\(strong)) in Memory is \(on ? "on" : "off")", ["word": here.uid])
                }
            }

        default:
            throw Problem.message("Unknown op “\(name)” (docs/claude-ops.md lists them)")
        }
    }

    /// The export's choices from an op: the app's defaults for anything not given.
    private func exportOptions(_ op: [String: Any]) throws -> HandwritingExport.Options {
        var o = HandwritingExport.Options()
        if let value = string(op, "format") {
            guard let format = HandwritingExport.Format.allCases.first(where: { $0.rawValue.lowercased() == value.lowercased() }) else {
                throw Problem.message("“format” is letter, a4, onePage or picture")
            }
            o.format = format
        }
        if let value = string(op, "fit") {
            guard let fit = HandwritingExport.Fit(rawValue: value.lowercased()) else { throw Problem.message("“fit” is width (the paper's width, more sheets) or sheet (each page on one sheet)") }
            o.fit = fit
        }
        if let value = string(op, "sharpness") {
            guard let sharpness = HandwritingExport.Sharpness.allCases.first(where: { $0.title.lowercased() == value.lowercased() }) else {
                throw Problem.message("“sharpness” is standard or high")
            }
            o.sharpness = sharpness
        }
        let switches: [(String, WritableKeyPath<HandwritingExport.Options, Bool>)] = [
            ("landscape", \.landscape), ("trim", \.trim), ("lines", \.lines), ("heading", \.heading), ("revealTape", \.revealTape),
        ]
        for (key, path) in switches {
            guard let value = op[key], !(value is NSNull) else { continue }
            guard let on = value as? Bool else { throw Problem.message("“\(key)” is true or false") }
            o[keyPath: path] = on
        }
        return o
    }
}

private extension Character {
    /// The search's folding (NoteFilter.fold), one character for one, so offsets keep their places.
    var folded: String {
        let s = String(self)
        let f = NoteFilter.fold(s)
        return f.utf16.count == s.utf16.count ? f : s
    }
}

private func + (a: [String: String], b: [String: String]) -> [String: String] { a.merging(b) { x, _ in x } }
