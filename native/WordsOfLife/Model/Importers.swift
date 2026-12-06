import Foundation
import SwiftData

/// Getting Scripture into the app (docs/native-plan.md, decision 4).
@MainActor
enum ScriptureImport {
    /// The NASB95 folder in the author's Obsidian vault, read only. The public edition has no vault: a
    /// path that never exists, so no launch, button or op reads his notes, even outside the sandbox.
    #if PUBLIC_EDITION
    static let vault = URL(fileURLWithPath: "/dev/null/no-vault-in-the-public-edition")
    #else
    static let vault = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "40 Notes 3.0 (obsidian)/01 Bible/NASB95")
    #endif

    struct Report: Equatable {
        var added = 0
        var refreshed = 0
        var skipped = 0
        var problems: [String] = []
    }

    enum Outcome { case added, refreshed, same, kept }

    /// True when a note, highlight or memory verse (Trash included) points at this chapter's
    /// words, so its text must not change under them. A failed count counts as anchored.
    static func anchored(_ resource: String, _ book: String, _ chapter: Int, context: ModelContext) -> Bool {
        let notes = (try? context.fetchCount(FetchDescriptor<Note>(predicate: #Predicate {
            $0.resource == resource && $0.book == book && $0.chapter <= chapter && ($0.endChapter ?? $0.chapter) >= chapter }))) ?? 1
        let marks = (try? context.fetchCount(FetchDescriptor<Mark>(predicate: #Predicate {
            $0.resource == resource && $0.book == book && $0.chapter == chapter }))) ?? 1
        let memory = (try? context.fetchCount(FetchDescriptor<MemoryVerse>(predicate: #Predicate {
            $0.resource == resource && $0.book == book && $0.chapter == chapter }))) ?? 1
        let attachments = (try? context.fetchCount(FetchDescriptor<NoteAttachment>(predicate: #Predicate {
            $0.resource == resource && $0.book == book && $0.chapter <= chapter && ($0.endChapter ?? $0.chapter) >= chapter }))) ?? 1
        return notes + marks + memory + attachments > 0
    }

    /// Adds a chapter, or puts a repaired one (the vault corrected) in place of the old one when
    /// nothing is anchored to its words; a chapter with notes on it keeps the text they were made on.
    static func take(_ parsed: ParsedChapter, library: Library, context: ModelContext, report: inout Report) throws -> Outcome {
        guard let existing = library.hash(book: parsed.book, chapter: parsed.chapter, resource: parsed.resource) else {
            try library.add(parsed)
            report.added += 1
            return .added
        }
        if existing == parsed.sha256 {
            report.skipped += 1
            return .same
        }
        if anchored(parsed.resource, parsed.book, parsed.chapter, context: context) {
            report.problems.append("Kept \(parsed.book) \(parsed.chapter) as it was: notes or highlights are on its words")
            return .kept
        }
        try library.replace(parsed)
        report.refreshed += 1
        return .refreshed
    }

    /// Sizes and dates of a folder's chapter files: the Mac app reads the vault again at launch
    /// when they change (a repair), without reading the files themselves.
    static func stamp(_ folder: URL) -> String {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "md" }
            .sorted { $0.path < $1.path }
        let lines = files.map { file -> String in
            let values = try? file.resourceValues(forKeys: Set(keys))
            return "\(file.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        return ScriptureParser.sha256(Data(lines.joined(separator: "\n").utf8))
    }

    /// Reads every chapter file under `folder`, keeps each as a SourceChapter (so it can sync) and
    /// adds it to this device's library. Files are never written.
    /// `keepRecords: false` (the public edition's bundled chapters) only fills this device's library:
    /// every device has the same files, so nothing is sent through sync.
    static func fromFolder(_ folder: URL, context: ModelContext, library: Library, keepRecords: Bool = true) -> Report {
        var report = Report()
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "md" }
            .sorted { $0.path < $1.path }
        var known = Set((try? context.fetch(FetchDescriptor<SourceChapter>()))?.map(\.uid) ?? [])
        for file in files {
            do {
                guard let data = try? Data(contentsOf: file), let parsed = try ScriptureParser.parse(data, name: file.lastPathComponent) else { continue }
                let outcome = try take(parsed, library: library, context: context, report: &report)
                if outcome == .kept || !keepRecords { continue }
                let record = SourceChapter(resource: parsed.resource, book: parsed.book, chapter: parsed.chapter,
                                           bookOrder: parsed.bookOrder, testament: parsed.testament,
                                           sha256: parsed.sha256, original: parsed.original)
                if !known.contains(record.uid) {
                    context.insert(record)
                    known.insert(record.uid)
                }
                if outcome == .refreshed {
                    // The repaired chapter's record replaces the old one, so other devices take it in too.
                    let (resource, book, chapter, sha) = (parsed.resource, parsed.book, parsed.chapter, parsed.sha256)
                    for old in (try? context.fetch(FetchDescriptor<SourceChapter>(predicate: #Predicate {
                        $0.resource == resource && $0.book == book && $0.chapter == chapter && $0.sha256 != sha }))) ?? [] {
                        known.remove(old.uid)
                        context.delete(old)
                    }
                }
            } catch {
                report.problems.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        try? context.save()
        return report
    }

    /// Builds this device's library from synced chapters it doesn't have yet, checking each hash.
    /// One record per chapter text. Two devices that each imported the same files before sync
    /// joined them sent every chapter up twice, under the same uid (resource, book, chapter and
    /// hash); this keeps the earliest of each and deletes the rest, and the deletions sync. Only
    /// the Mac runs it (Scripture comes from its vault): two devices choosing at once could each
    /// delete the copy the other kept. Returns how many went.
    @discardableResult
    static func removeDuplicateRecords(context: ModelContext) throws -> Int {
        var kept: [String: SourceChapter] = [:]
        var extra: [SourceChapter] = []
        for record in try context.fetch(FetchDescriptor<SourceChapter>()) {
            guard let other = kept[record.uid] else { kept[record.uid] = record; continue }
            // The earliest stays; equal dates keep the first read.
            if record.importedAt < other.importedAt {
                kept[record.uid] = record
                extra.append(other)
            } else {
                extra.append(record)
            }
        }
        guard !extra.isEmpty else { return 0 }
        for record in extra { context.delete(record) }
        try context.save()
        return extra.count
    }

    static func fromRecords(context: ModelContext, library: Library) -> Report {
        var report = Report()
        // A repaired chapter's record replaces the old one; until that deletion arrives, the newest wins.
        var newest: [String: SourceChapter] = [:]
        for record in (try? context.fetch(FetchDescriptor<SourceChapter>())) ?? [] {
            let key = "\(record.resource)/\(record.book)/\(record.chapter)"
            if let other = newest[key], other.importedAt >= record.importedAt { continue }
            newest[key] = record
        }
        for record in newest.values.sorted(by: { ($0.bookOrder, $0.chapter) < ($1.bookOrder, $1.chapter) }) {
            if library.hash(book: record.book, chapter: record.chapter, resource: record.resource) == record.sha256 {
                report.skipped += 1
                continue
            }
            do {
                guard ScriptureParser.sha256(record.original) == record.sha256,
                      let parsed = try ScriptureParser.parse(record.original, name: "\(record.book) \(record.chapter)") else {
                    report.problems.append("\(record.book) \(record.chapter): the synced copy doesn't match its hash")
                    continue
                }
                _ = try take(parsed, library: library, context: context, report: &report)
            } catch {
                report.problems.append("\(record.book) \(record.chapter): \(error.localizedDescription)")
            }
        }
        return report
    }
}

/// Copies the web app's study (archive v1–v7, `Archive/study.json`) into this store, keeping every
/// ID. Anything already here (by ID) is left alone, so it can run again to bring over what's new.
/// Nothing is written back to the web app (decision 8).
@MainActor
enum WebImport {
    nonisolated static var archive: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["WOL_WEB_ARCHIVE"] { return URL(fileURLWithPath: path) }
        #endif
        return URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support/Words of Life/Archive/study.json")
    }

    struct Report: Equatable, CustomStringConvertible {
        var notes = 0, revisions = 0, highlights = 0, notebooks = 0, tags = 0, filings = 0, bookmarks = 0, drawings = 0
        /// Drafts from Claude, waiting or decided, and topic studies.
        var drafts = 0
        var studies = 0
        var clippings = 0
        var filters = 0
        /// Review states, chapters read, plans, memory verses and passage links (archive 8).
        var daily = 0
        /// Sermons, the passages they cited and the notes put in them (SermonRecord.swift).
        var sermons = 0
        /// Recording choices and immutable playing edges are separate imported families.
        var sermonRecordings = 0, listeningSpans = 0
        /// Pen sets and study arrangements (StudySetups.swift).
        var setups = 0
        /// Questions flagged on handwriting, and typed ones answered (Questions.swift).
        var questions = 0
        var prayers = 0
        var referenceChoices = 0
        var handwritingCorrections = 0
        var noteAttachments = 0
        /// Books the person added (lane own-books).
        var ownBooks = 0
        var retainedContext = 0
        /// Ink on the chapters' words (ScriptureInk.swift).
        var inks = 0
        /// Every work's read ticks (EveryWork.swift).
        var commentaryReads = 0
        /// Every work's order and picks (CommentaryOrder.swift).
        var commentaryOrders = 0
        /// My words (MyWords.swift): words added or brought up to date.
        var studiedWords = 0
        var problems: [String] = []
        var description: String {
            "\(notes) notes (\(revisions) revisions), \(highlights) highlights, \(notebooks) notebooks, \(tags) tags, "
                + "\(bookmarks) bookmarks, \(drawings) drawings, \(drafts) drafts, \(studies) topic studies, \(clippings) clipping records, \(filters) saved filters, "
                + "\(noteAttachments) note attachments, \(sermons) sermon records, "
                + "\(sermonRecordings) sermon recording\(sermonRecordings == 1 ? "" : "s"), \(listeningSpans) listening span\(listeningSpans == 1 ? "" : "s"), \(setups) pen sets and arrangements" + (questions > 0 ? ", \(questions) questions" : "") + (prayers > 0 ? ", \(prayers) prayer records" : "") + (retainedContext > 0 ? ", \(retainedContext) retained context records" : "") + (referenceChoices > 0 ? ", \(referenceChoices) reference answers" : "") + (handwritingCorrections > 0 ? ", \(handwritingCorrections) handwriting corrections" : "") + (ownBooks > 0 ? ", \(ownBooks) books you added" : "") + " and \(daily) daily-study records added"
        }
    }

    static func date(_ value: Any?) -> Date? {
        guard var text = value as? String else { return nil }
        // Python writes microseconds; ISO8601DateFormatter reads up to milliseconds.
        if let dot = text.firstIndex(of: "."), let zone = text[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
            let fraction = text[text.index(after: dot)..<zone]
            text = String(text[..<dot]) + "." + String(fraction.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0) + String(text[zone...])
        }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    static func anchor(_ row: [String: Any]) -> Anchor? {
        guard let book = row["book"] as? String, let chapter = row["chapter"] as? Int, let start = row["start"] as? Int,
              let end = row["end"] as? Int, let hash = row["source_hash"] as? String,
              chapter >= 1, start >= 1, end >= start,
              (row["start_offset"] as? Int ?? 0) >= 0, (row["end_offset"] as? Int ?? 0) >= 0 else { return nil }
        var result = Anchor(resource: row["resource"] as? String ?? StudyBible.id, book: book, chapter: chapter, start: start, end: end,
                      sourceHash: hash, quote: row["quote"] as? String ?? "", startOffset: row["start_offset"] as? Int ?? 0,
                      endOffset: row["end_offset"] as? Int ?? 0, contextBefore: row["context_before"] as? String ?? "",
                      contextAfter: row["context_after"] as? String ?? "")
        for key in ["end_chapter", "end_verse", "end_verse_offset"] where row[key] != nil && !(row[key] is NSNull) {
            guard row[key] is Int else { return nil }
        }
        result.endChapter = row["end_chapter"] as? Int; result.endVerse = row["end_verse"] as? Int
        result.endVerseOffset = row["end_verse_offset"] as? Int
        result.tailQuote = row["tail_quote"] as? String ?? ""; result.tailContextAfter = row["tail_context_after"] as? String ?? ""
        if let raw = row["tail_source_hashes"] {
            guard let hashes = raw as? [[String: Any]] else { return nil }
            for item in hashes {
                guard let chapter = item["chapter"] as? Int, let hash = item["hash"] as? String else { return nil }
                result.tailSourceHashes.append(.init(chapter: chapter, hash: hash))
            }
        }
        return result.validTail ? result : nil
    }

    /// Archive 8's daily study, by ID; records already here are left alone.
    static func importDaily(_ rows: (String) -> [[String: Any]], context: ModelContext) throws -> Int {
        func existing<T: PersistentModel>(_ type: T.Type, _ uid: KeyPath<T, String>) throws -> Set<String> {
            Set(try context.fetch(FetchDescriptor<T>()).map { $0[keyPath: uid] })
        }
        func day(_ value: Any?) -> String? { (value as? String).flatMap { Day.date($0) == nil ? nil : $0 } }
        func passage(_ row: [String: Any], _ side: String) -> Daily.Passage? {
            guard let book = row["\(side)book"] as? String, let chapter = row["\(side)chapter"] as? Int, let start = row["\(side)start"] as? Int,
                  let end = row["\(side)end"] as? Int, chapter >= 1, start >= 1, end >= start else { return nil }
            return Daily.Passage(book: book, chapter: chapter, start: start, end: end)
        }
        var added = 0
        var have = try existing(ReviewState.self, \.uid)
        for row in rows("review_items") {
            guard let type = row["item_type"] as? String, ["note", "highlight"].contains(type), let item = row["item_id"] as? String,
                  let due = day(row["due_on"]), !have.contains("\(type)/\(item)") else { continue }
            let s = ReviewState(itemType: type, itemUID: item)
            s.dueOn = due
            s.intervalDays = row["interval_days"] as? Int ?? 0
            s.reviews = row["reviews"] as? Int ?? 0
            s.lastReviewedOn = day(row["last_reviewed_on"])
            s.lastReviewedAt = date(row["last_reviewed_at"])
            s.retiredAt = date(row["retired_at"])
            context.insert(s)
            have.insert(s.uid)
            added += 1
        }
        have = try existing(ReadingEntry.self, \.uid)
        for row in rows("reading_log") {
            guard let uid = row["id"] as? String, !have.contains(uid), let book = row["book"] as? String,
                  let chapter = row["chapter"] as? Int, chapter >= 1, let readOn = day(row["read_on"]) else { continue }
            context.insert(ReadingEntry(uid: uid, book: book, chapter: chapter, readOn: readOn, createdAt: date(row["created_at"]) ?? .now))
            added += 1
        }
        have = try existing(ReadingPlan.self, \.uid)
        for row in rows("reading_plans") {
            guard let uid = row["id"] as? String, !have.contains(uid), let kind = row["kind"] as? String, let name = row["name"] as? String,
                  let tracks = (row["tracks"] as? String).flatMap({ try? JSONDecoder().decode([[String]].self, from: Data($0.utf8)) }),
                  let start = day(row["start_on"]), let end = day(row["end_on"]) else { continue }
            let plan = ReadingPlan(uid: uid, kind: kind, name: name, tracks: tracks, startOn: start, endOn: end)
            plan.createdAt = date(row["created_at"]) ?? .now
            plan.finishedAt = date(row["finished_at"])
            plan.removedAt = date(row["removed_at"])
            plan.readingDays = ReadingSchedule.text(ReadingSchedule.parse(row["reading_days"] as? String ?? ""))
            plan.readingDaysFrom = day(row["reading_days_from"]) ?? ""
            context.insert(plan)
            added += 1
        }
        // A plan's skipped days (lane Plan reading days): taken when missing here or newer than here.
        for row in rows("reading_plan_skips") {
            guard let uid = row["id"] as? String, let plan = row["plan_id"] as? String, let skipDay = day(row["day"]),
                  uid == PlanSkips.uid(plan: plan, day: skipDay) else { continue }
            let updated = date(row["updated_at"]) ?? date(row["created_at"]) ?? .now
            let here = try context.fetch(FetchDescriptor<ReadingPlanSkip>(predicate: #Predicate { $0.uid == uid }))
            if here.isEmpty {
                let skip = ReadingPlanSkip(planUID: plan, day: skipDay, device: row["device"] as? String ?? "")
                skip.createdAt = date(row["created_at"]) ?? updated
                skip.updatedAt = updated
                skip.removedAt = date(row["removed_at"])
                context.insert(skip)
                added += 1
            } else if let newest = PlanSkips.current(here).first, updated > newest.updatedAt {
                for copy in here { copy.removedAt = date(row["removed_at"]); copy.updatedAt = updated }
            }
        }
        have = try existing(MemoryVerse.self, \.uid)
        for row in rows("memory_verses") {
            guard let uid = row["id"] as? String, !have.contains(uid), let p = passage(row, ""), let hash = row["source_hash"] as? String,
                  let due = day(row["due_on"]) else { continue }
            let m = MemoryVerse(uid: uid, book: p.book, chapter: p.chapter, start: p.start, end: p.end, sourceHash: hash, dueOn: due)
            m.createdAt = date(row["created_at"]) ?? .now
            m.intervalDays = row["interval_days"] as? Int ?? 0
            m.ease = (row["ease"] as? NSNumber)?.doubleValue ?? 2.5
            m.reps = row["reps"] as? Int ?? 0
            m.lapses = row["lapses"] as? Int ?? 0
            m.lastReviewedOn = day(row["last_reviewed_on"])
            m.retiredAt = date(row["retired_at"])
            context.insert(m)
            added += 1
        }
        have = try existing(PassageLink.self, \.uid)
        for row in rows("passage_links") {
            guard let uid = row["id"] as? String, !have.contains(uid), let from = passage(row, "from_"), let to = passage(row, "to_") else { continue }
            let link = PassageLink(uid: uid, from: from, to: to, note: row["note"] as? String ?? "")
            link.createdAt = date(row["created_at"]) ?? .now
            link.updatedAt = date(row["updated_at"]) ?? link.createdAt
            link.deletedAt = date(row["deleted_at"])
            context.insert(link)
            added += 1
        }
        return added
    }

    enum Mode { case additiveImport, verifiedFreshRestore }

    /// The other heads an archived revision replaced, as an import keeps them. Itself, and a
    /// revision known to be another note's, are passed over: they say nothing true of this note.
    /// A revision neither here nor in the archive is kept: it was merged on another device and
    /// hadn't reached the one that exported, and when it comes it must come in merged, not open
    /// the conflict again. Dropping it also made a verified restore of that archive refuse
    /// (review-1015, Words of Life baa9e59). `revisionNote`: each revision here or coming in → its note.
    static func keptMerges(_ value: Any?, of uid: String, note: String, revisionNote: [String: String]) -> [String] {
        var seen = Set<String>()
        return (value as? [String] ?? []).filter { id in
            // Kept joined by commas (NoteRevision.merges), so an ID can't hold one.
            !id.isEmpty && !id.contains(",") && id != uid && (revisionNote[id] ?? note) == note && seen.insert(id).inserted
        }
    }

    /// `filesBeside`: the folder the archive was read from, where own books' files wait beside it
    /// (`own-books/<sha>`; lane own-books).
    static func run(_ data: Data, context: ModelContext, library: Library? = nil, mode: Mode = .additiveImport,
                    filesBeside: URL? = nil) throws -> Report {
        try StudyActions(context: context).prayerTransaction(preservingMetadata: false) {
            if mode == .verifiedFreshRestore {
                try validateRestoreSections(data)
                guard try freshRestoreIsEmpty(context) else { throw StudyActions.Problem.message("Verified restore requires a fresh study; choose additive import to retain this study") }
            }
            var report = try runUnchecked(data, context: context, library: library)
            // Books the person added: from their rows, whatever happens to their files (lane own-books).
            if let archive = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                report.ownBooks = OwnBooksArchive.importRows(archive, context: context, filesBeside: filesBeside)
            }
            // Highlights set from their versions, an older build's changes adopted (lane N2).
            try StudyActions(context: context).reconcileMarks(save: false)
            if mode == .verifiedFreshRestore && !report.problems.isEmpty { throw StudyActions.Problem.message("The backup could not be fully restored: " + report.problems.joined(separator: "; ")) }
            if mode == .verifiedFreshRestore { try verifyRestored(data, context: context) }
            // Every highlight it brought in that has no version yet gets its first one, in this same
            // transaction, before it can sync: one an older build later deletes stays recoverable
            // (lane N2; after the check, which compares with the archive as it was).
            try StudyActions(context: context).ensureFirstVersions(save: false)
            return report
        }
    }

    private static func runUnchecked(_ data: Data, context: ModelContext, library: Library?) throws -> Report {
        guard let archive = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = archive["schema_version"] as? Int, (1...8).contains(version) else {
            // Version 8 adds daily study (review, reading, memory, links), which the native app
            // doesn't hold yet; the notes, highlights and filing it shares come in as before.
            throw StudyActions.Problem.message("Not a Words of Life study export (versions 1–8)")
        }
        // Notes and highlights on books (StudyExport's `book_study`) come in with the Bible's, and so
        // do a sermon's own pages (`sermon_study`, whose sermons come in after them).
        let books = archive["book_study"] as? [String: Any] ?? [:]
        let sermons = archive["sermon_study"] as? [String: Any] ?? [:]
        func rows(_ key: String) -> [[String: Any]] {
            var bookRows = books[key] as? [[String: Any]] ?? []
            if key == "drafts" {
                let captures = Set((books["notes"] as? [[String: Any]] ?? []).filter { ($0["resource"] as? String)?.hasPrefix("thought:") == true }.compactMap { $0["id"] as? String })
                bookRows = bookRows.filter { ($0["resource"] as? String)?.hasPrefix("thought:") == true || ($0["note_id"] as? String).map(captures.contains) == true }
            }
            return (archive[key] as? [[String: Any]] ?? []) + bookRows + (sermons[key] as? [[String: Any]] ?? [])
        }
        // What's here already, read in full or not at all: a failed read must not make everything look new.
        func existing<T: PersistentModel>(_ type: T.Type, _ uid: KeyPath<T, String>) throws -> Set<String> {
            Set(try context.fetch(FetchDescriptor<T>()).map { $0[keyPath: uid] })
        }
        var report = Report()

        // Photos on handwritten pages first (PagePhotos.swift), so no page comes in pointing at nothing.
        _ = try PagePhotos.importRows(archive["page_photos"] as? [[String: Any]] ?? [], context: context)
        var have = try existing(Drawing.self, \.uid)
        for row in rows("drawings") {
            guard let uid = row["id"] as? String, !have.contains(uid), let text = row["data"] as? String,
                  let decoded = try? DrawingFormat.decode(Data(text.utf8)), (try? DrawingFormat.checked(decoded)) != nil else { continue }
            context.insert(Drawing(uid: uid, data: Data(text.utf8), createdAt: date(row["created_at"]) ?? .now))
            have.insert(uid)
            report.drawings += 1
        }
        let drawingsHere = have
        have = try existing(Notebook.self, \.uid)
        for row in rows("notebooks") {
            guard let uid = row["id"] as? String, !have.contains(uid), let name = row["name"] as? String else { continue }
            let n = Notebook(uid: uid, name: name)
            n.introduction = row["description"] as? String ?? ""
            n.createdAt = date(row["created_at"]) ?? .now
            n.updatedAt = date(row["updated_at"]) ?? n.createdAt
            n.deletedAt = date(row["deleted_at"])
            context.insert(n)
            have.insert(uid)
            report.notebooks += 1
        }
        let notebooksHere = have
        have = try existing(Tag.self, \.uid)
        for row in rows("tags") {
            guard let uid = row["id"] as? String, !have.contains(uid), let name = row["name"] as? String else { continue }
            let t = Tag(uid: uid, name: name)
            t.introduction = row["description"] as? String ?? ""
            t.createdAt = date(row["created_at"]) ?? .now
            t.updatedAt = date(row["updated_at"]) ?? t.createdAt
            t.deletedAt = date(row["deleted_at"])
            context.insert(t)
            have.insert(uid)
            report.tags += 1
        }
        let tagsHere = have
        // Filed only in a notebook that is here (or came with this archive).
        let filedIn = Dictionary(rows("notebook_items").compactMap { r -> (String, String)? in
            guard let item = r["item_id"] as? String, let book = r["notebook_id"] as? String, notebooksHere.contains(book) else { return nil }
            return (item, book)
        }, uniquingKeysWith: { a, _ in a })

        // A note's or highlight's words, checked against this library's Scripture as the web app's
        // restore does (server/store.py validate_anchor): the source text it was made on, verses
        // that exist, offsets inside them, and the quote they give. What doesn't match is left out
        // (and said so) rather than landing on other words. Without a library, only the shape is checked.
        func checkedAnchor(_ row: [String: Any], _ what: String) -> Anchor? {
            guard let given = anchor(row) else {
                report.problems.append("Left out a \(what) whose place can't be read")
                return nil
            }
            guard let library else { return given }
            // On a book: its words are found again by quote when the book is read (Reading.locate).
            guard given.isScripture else { return given }
            guard let chapter = library.chapter(given.book, given.chapter), chapter.sha256 == given.sourceHash,
                  let exact = try? StudyActions.anchor(in: chapter, start: given.start, end: given.end, startOffset: given.startOffset,
                                                       endOffset: given.endOffset, resource: given.resource),
                  (row["quote"] as? String).map({ $0 == exact.quote }) ?? true else {
                report.problems.append("Left out a \(what) on \(given.reference): its words aren't in this \(StudyBible.id) as quoted")
                return nil
            }
            do { try given.checked(in: library) } catch {
                report.problems.append("Left out a \(what) on \(given.reference): \(error.localizedDescription)"); return nil
            }
            return given
        }

        try FeatureUseArchive.restore(archive, context: context)
        // Up next only inserts a copy newer than every one here for its (uid, device) (UpNext.swift).
        try UpNextArchive.restore(archive, context: context)

        var meaningIDs = try existing(MeaningVersion.self, \.uid)
        for row in rows("meaning_versions") {
            guard let uid = row["id"] as? String, !meaningIDs.contains(uid),
                  let identity = row["meaning_id"] as? String, !identity.isEmpty,
                  let name = row["name"] as? String, let color = row["color"] as? String,
                  let style = row["style"] as? String, let at = date(row["created_at"]),
                  let order = row["order"] as? Double else { continue }
            try StudyActions.checkMeaning(name: name, color: color, style: style, order: order)
            context.insert(MeaningVersion(uid: uid, meaningUID: identity, baseUID: row["base"] as? String,
                                          merges: row["merges"] as? [String] ?? [], name: name, color: color, style: style, order: order,
                                          removed: row["removed"] as? Bool ?? false, fromPresetUID: row["from_preset_id"] as? String,
                                          createdAt: at, device: row["device"] as? String ?? ""))
            meaningIDs.insert(uid)
        }

        have = try existing(StylePreset.self, \.uid)
        for row in rows("style_presets") {
            guard let uid = row["id"] as? String, !have.contains(uid), let name = row["name"] as? String,
                  let color = row["color"] as? String, let style = row["style"] as? String else { continue }
            let preset = StylePreset(uid: uid, name: name, palette: row["palette"] as? String ?? "My styles", color: color, style: style)
            preset.createdAt = date(row["created_at"]) ?? .now
            preset.updatedAt = date(row["updated_at"]) ?? preset.createdAt
            context.insert(preset)
        }
        var marksHere: [String: Anchor] = [:]
        for m in try context.fetch(FetchDescriptor<Mark>()) { marksHere[m.uid] = m.anchor }
        for row in rows("highlights") {
            guard let uid = row["id"] as? String, marksHere[uid] == nil, let anchor = checkedAnchor(row, "highlight") else { continue }
            let m = Mark(uid: uid, anchor: anchor, color: row["color"] as? String ?? "gold", style: row["style"] as? String ?? "fill")
            m.meaningUID = row["meaning"] as? String
            m.builtFrom = row["built_from"] as? String
            m.presetName = row["preset_name"] as? String ?? ""
            m.presetUID = row["preset_id"] as? String
            m.presetPalette = row["preset_palette"] as? String ?? ""
            // The note it went into, and its role there (NoteLayer.swift; absent from older archives).
            m.noteUID = (row["note_uid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            m.role = row["role"] as? String ?? ""
            m.createdAt = date(row["created_at"]) ?? .now
            m.updatedAt = date(row["updated_at"]) ?? m.createdAt
            m.notebookUID = filedIn[uid]
            // What the row was last set from (lane N2), so the reconcile after this import tells a
            // change made to it since from one another device's version brings (Codex's review).
            m.builtFrom = row["built_from"] as? String
            context.insert(m)
            marksHere[uid] = anchor
            report.highlights += 1
        }
        // Removed highlights and every highlight's versions (lane N2), kept as they were: a removed
        // one comes back removed, with its notebook and tags.
        let removedItems = Dictionary(rows("removed_highlight_items").compactMap { r -> (String, [String: Any])? in
            (r["id"] as? String).map { ($0, r) }
        }, uniquingKeysWith: { a, _ in a })
        let removedTagsHere = try existing(Tag.self, \.uid), reviewsHere = try existing(ReviewState.self, \.uid)
        // Notes linked to a removed highlight (the archive keeps the link here, not in `highlight_id`).
        var removedLinks: [String: String] = [:]
        for (markUID, item) in removedItems { for note in item["note_ids"] as? [String] ?? [] { removedLinks[note] = markUID } }
        for row in rows("removed_highlights") {
            guard let uid = row["id"] as? String, marksHere[uid] == nil, let anchor = checkedAnchor(row, "highlight") else { continue }
            let m = Mark(uid: uid, anchor: anchor, color: row["color"] as? String ?? "gold", style: row["style"] as? String ?? "fill")
            m.meaningUID = row["meaning"] as? String
            m.builtFrom = row["built_from"] as? String
            m.presetName = row["preset_name"] as? String ?? ""
            m.presetUID = row["preset_id"] as? String
            m.presetPalette = row["preset_palette"] as? String ?? ""
            m.noteUID = (row["note_uid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            m.role = row["role"] as? String ?? ""
            m.createdAt = date(row["created_at"]) ?? .now
            m.updatedAt = date(row["updated_at"]) ?? m.createdAt
            m.removedAt = date(row["removed_at"]) ?? m.updatedAt
            m.builtFrom = row["built_from"] as? String
            if let item = removedItems[uid] {
                m.notebookUID = (item["notebook_id"] as? String).flatMap { notebooksHere.contains($0) ? $0 : nil }
                for tag in item["tag_ids"] as? [String] ?? [] where removedTagsHere.contains(tag) {
                    context.insert(Filing(itemType: "highlight", itemUID: uid, tagUID: tag))
                }
                if let r = item["review"] as? [String: Any], let due = r["due_on"] as? String, !reviewsHere.contains("highlight/\(uid)") {
                    let s = ReviewState(itemType: "highlight", itemUID: uid)
                    s.dueOn = due
                    s.intervalDays = r["interval_days"] as? Int ?? 0
                    s.reviews = r["reviews"] as? Int ?? 0
                    s.lastReviewedOn = r["last_reviewed_on"] as? String
                    s.lastReviewedAt = date(r["last_reviewed_at"])
                    s.retiredAt = date(r["retired_at"])
                    context.insert(s)
                }
            }
            context.insert(m)
            marksHere[uid] = anchor
        }
        let versionsHere = try existing(MarkVersion.self, \.uid)
        for row in rows("mark_versions") {
            guard let uid = row["id"] as? String, !versionsHere.contains(uid), let markUID = row["mark_id"] as? String,
                  let snapshot = row["snapshot"] as? String else { continue }
            context.insert(MarkVersion(uid: uid, markUID: markUID, baseUID: row["base"] as? String, merges: row["merges"] as? [String] ?? [],
                                       sourceMarkUID: row["source_mark_id"] as? String, snapshot: snapshot,
                                       removed: row["removed"] as? Bool ?? false, adopted: row["adopted"] as? Bool ?? false,
                                       createdAt: date(row["created_at"]) ?? .now, device: row["device"] as? String ?? "",
                                       meaningAssignedAt: date(row["meaning_assigned_at"]), meaningSourceUID: row["meaning_source_id"] as? String))
        }

        // Notes come in with their revisions or not at all. A revision needs its note, its parent
        // (a revision of the same note) and every drawing it shows; a new note needs its current
        // revision, as the web app's restore checks.
        let notesHere = try existing(Note.self, \.uid)
        var candidates: [String: (row: [String: Any], anchor: Anchor)] = [:]
        for row in rows("notes") {
            guard let uid = row["id"] as? String, !notesHere.contains(uid), candidates[uid] == nil,
                  let anchor = checkedAnchor(row, "note") else { continue }
            candidates[uid] = (row, anchor)
        }
        var revisionNote: [String: String] = [:]  // revision → its note, for those here and those coming in
        for r in try context.fetch(FetchDescriptor<NoteRevision>()) { revisionNote[r.uid] = r.noteUID }
        let revisionsHere = Set(revisionNote.keys)
        var pending = rows("revisions").filter { ($0["id"] as? String).map { !revisionsHere.contains($0) } ?? false }
        var accepted: [[String: Any]] = []
        // Oldest first, but a parent listed after its child still counts: go round until nothing more fits.
        var progress = true
        while progress, !pending.isEmpty {
            progress = false
            pending.removeAll { row in
                guard let uid = row["id"] as? String, let note = row["note_id"] as? String, let body = row["body"] as? String,
                      notesHere.contains(note) || candidates[note] != nil,
                      (row["parent"] as? String).map({ revisionNote[$0] == note }) ?? true,
                      DrawingFormat.references(in: body).allSatisfy(drawingsHere.contains) else { return false }
                revisionNote[uid] = note
                accepted.append(row)
                progress = true
                return true
            }
        }
        if !pending.isEmpty {
            report.problems.append("Left out \(pending.count) note revision\(pending.count == 1 ? "" : "s") whose note, earlier version or drawing isn't here")
        }
        var newNotes = Set<String>()
        for (uid, candidate) in candidates.sorted(by: { $0.key < $1.key }) {
            guard let head = candidate.row["revision"] as? String, revisionNote[head] == uid else {
                report.problems.append("Left out a note on \(candidate.anchor.reference): its current revision isn't in the archive")
                continue
            }
            let n = Note(uid: uid, anchor: candidate.anchor, createdAt: date(candidate.row["created_at"]) ?? .now)
            n.deletedAt = date(candidate.row["deleted_at"])
            do { try NoteRows.importState(candidate.row, into: n) }
            catch { report.problems.append("Left out note \(uid): \(error.localizedDescription)"); continue }
            // Linked only to a highlight that is here, on the same words.
            n.highlightUID = (candidate.row["highlight_id"] as? String ?? removedLinks[uid]).flatMap { id in
                marksHere[id].map { $0.sameWords(candidate.anchor.firstChapter) ? id : nil } ?? nil
            }
            n.notebookUID = filedIn[uid]
            // A title from the native app's own archive (the web app's has none).
            if let title = candidate.row["title"] as? String, let clean = try? StudyActions.cleanTitle(title) { n.title = clean }
            context.insert(n)
            newNotes.insert(uid)
            report.notes += 1
        }
        for row in accepted {
            guard let uid = row["id"] as? String, let note = row["note_id"] as? String, let body = row["body"] as? String,
                  notesHere.contains(note) || newNotes.contains(note) else { continue }
            // The heads it replaced (a conflict resolved), from this app's own archives; the web
            // app's and older ones have none.
            let merges = keptMerges(row["merges"], of: uid, note: note, revisionNote: revisionNote)
            let r = NoteRevision(uid: uid, noteUID: note, parentUID: row["parent"] as? String, body: body,
                                 createdAt: date(row["created_at"]) ?? .now, merges: merges, device: "Words of Life (web)")
            r.draftUID = row["draft_id"] as? String
            r.leafVersion = row["leaf_version"] as? Int ?? 0
            context.insert(r)
            report.revisions += 1
        }
        // Tags on notes and highlights that are here, from tags that are here.
        let itemsHere = notesHere.union(newNotes).union(marksHere.keys)
        have = try existing(Filing.self, \.uid)
        for row in rows("tag_items") {
            guard let type = row["item_type"] as? String, let item = row["item_id"] as? String, let tag = row["tag_id"] as? String,
                  !have.contains("\(type)/\(item)/\(tag)"), itemsHere.contains(item), tagsHere.contains(tag) else { continue }
            context.insert(Filing(itemType: type, itemUID: item, tagUID: tag, assignedAt: date(row["assigned_at"]) ?? .now))
            report.filings += 1
        }
        have = try existing(Bookmark.self, \.uid)
        for row in rows("bookmarks") {
            guard let uid = row["id"] as? String, !have.contains(uid), let book = row["book"] as? String,
                  let chapter = row["chapter"] as? Int else { continue }
            let b = Bookmark(uid: uid, book: book, chapter: chapter, start: row["start"] as? Int, end: row["end"] as? Int,
                             label: row["label"] as? String ?? "")
            b.createdAt = date(row["created_at"]) ?? .now
            b.updatedAt = date(row["updated_at"]) ?? b.createdAt
            context.insert(b)
            report.bookmarks += 1
        }
        // Where he was in each book, unless a place is kept here already (it may be newer). Finished
        // and reopened (archives since lane Lib; older ones have neither) come in either way: a place
        // kept here takes the archive's when they're later, as another device's copy would
        // (StudyActions.isFinished: the latest of each wins), its page and paragraph unchanged.
        have = try existing(ReadingPlace.self, \.uid)
        for row in rows("places") {
            // A book's, or a scanned book's page (lane BOOK, W1-29; the reader keeps it within the scan),
            // or one sermon's Finished (lane sermon-items: a `preached:` row, never a book's place).
            guard let book = row["book"] as? String,
                  Reading.BookID(resource: book) != nil || book.hasPrefix("facsimile:") || SermonItems.page(book) != nil else { continue }
            let finished = date(row["finished_at"]), reopened = date(row["reopened_at"])
            if have.contains(book) {
                guard finished != nil || reopened != nil else { continue }
                for place in try context.fetch(FetchDescriptor<ReadingPlace>(predicate: #Predicate { $0.uid == book })) {
                    if let finished, finished > (place.finishedAt ?? .distantPast) { place.finishedAt = finished }
                    if let reopened, reopened > (place.reopenedAt ?? .distantPast) { place.reopenedAt = reopened }
                }
                continue
            }
            guard let key = row["key"] as? String, let number = row["number"] as? Int else { continue }
            let place = ReadingPlace(uid: book, key: key, number: number, paragraph: row["paragraph"] as? Int ?? 1,
                                     title: row["title"] as? String ?? "")
            place.openedAt = date(row["opened_at"]) ?? .now
            place.updatedAt = date(row["updated_at"]) ?? place.openedAt
            place.finishedAt = finished
            place.reopenedAt = reopened
            context.insert(place)
            have.insert(book)
        }
        report.daily = try importDaily({ key in
            key == "review_items" ? rows(key).filter { ($0["item_id"] as? String).map(itemsHere.contains) ?? false } : rows(key)
        }, context: context)
        let attachments = try NoteAttachments.importRows(archive["note_attachments"] as? [[String: Any]] ?? [], context: context, library: library)
        report.noteAttachments = attachments.added
        report.problems += attachments.problems
        if let workflows = archive["study_workflows"] {
            guard let section = workflows as? [String: Any] else { throw StudyActions.Problem.message("The study workflows section cannot be read") }
            report.studies = try StudyWorkflows.importRows(section, context: context, library: library)
        }
        report.clippings = try Clippings.importRows(archive["clippings"] as? [String: Any] ?? [:], context: context)
        // w1-writing: manuscripts and sermon preparations, missing ones added by uid.
        report.studies += try Manuscripts.importRows(archive["manuscripts"] as? [String: Any] ?? [:], context: context)
            + SermonPreps.importRows(archive["sermon_prep"] as? [String: Any] ?? [:], context: context)
        // Lane w1-lesson: group lessons (Lessons.swift), counted with the studies.
        if let lessons = archive["lessons"] {
            guard let section = lessons as? [String: Any] else { throw StudyActions.Problem.message("The group lessons section cannot be read") }
            report.studies += try Lessons.importRows(section, context: context)
        }
        report.studies += TopicStudies.importRows(rows("topic_studies"), rows("topic_study_items"), context: context)
        report.studies += StudyBoards.importRows(rows("study_boards"), context: context)
        report.studies += BookOutlineArchive.importRows(rows("book_outline"), context: context) // w1-bookpage
        report.studies += DiscourseArcs.importRows(rows("discourse_arcs"), context: context)
        // w1-inductive: words highlighted through a book (KeyWordsArchive.swift).
        report.studies += MarkedWordsArchive.importRows(rows(MarkedWordsArchive.key), context: context)
        let listening = try SermonRecordings.importRows(recordings: rows("sermon_recordings"), spans: rows("listening_spans"), context: context)
        report.sermonRecordings = listening.recordings
        report.listeningSpans = listening.spans
        report.sermons = try SermonRecord.importRows(sermons, context: context)
            + SermonTemplates.importRows(sermons, context: context) + SermonOutlines.importRows(sermons, context: context)
        report.setups = try StudySetups.importRows(archive["study_setups"] as? [String: Any] ?? [:], context: context)
        // Every work's read ticks (EveryWork.swift), the newest change winning.
        report.commentaryReads = try CommentaryReads.importRows(archive["commentary_reads"] as? [String: Any] ?? [:], context: context)
        report.commentaryOrders = try CommentaryOrders.importRows(archive["commentary_order"] as? [String: Any] ?? [:], context: context)
        // My words (MyWords.swift), each group of fields newer-wins, never "already here, skip".
        report.studiedWords = try MyWords.importRows(archive["studied_words"] as? [[String: Any]] ?? [], context: context)
        // Questions flagged and answered (Questions.swift).
        try WritingLeaves.importRows((archive["writing_leaves"] as? [[String: Any]] ?? []) + (books["leaves"] as? [[String: Any]] ?? []), context: context)
        // A study board's zones and open area (lane study-board-zones), with their own leaf rule, and their
        // writing: the pieces and changes as the Bible's and books' come in, with no legacy records.
        let boardWriting = archive["board_writing"] as? [String: Any] ?? [:]
        if archive["board_writing"] != nil, archive["board_writing"] as? [String: Any] == nil {
            throw StudyActions.Problem.message("The study boards' writing cannot be read")
        }
        try WritingLeaves.importRows(boardWriting["leaves"] as? [[String: Any]] ?? [], context: context)
        _ = try WritingArchive.importRows(pieces: boardWriting["pieces"] as? [[String: Any]] ?? [],
                                          changes: boardWriting["piece_changes"] as? [[String: Any]] ?? [], legacy: [:],
                                          context: context, newInk: [], newWriting: [])
        report.questions = try Questions.importRows(archive["question_study"] as? [String: Any] ?? [:], context: context)
        report.prayers = try Prayers.importRows(archive["prayer_study"] as? [String: Any] ?? [:], context: context)
        let retained = try StudyRetainedContext.importRows(archive["retained_study_context"] as? [String: Any] ?? [:], context: context)
        report.retainedContext = retained.added
        report.problems += retained.problems
        // Records already here, so the writing pieces' import (below) touches only those this adds.
        let inkBefore = try existing(ScriptureInk.self, \.uid), writingBefore = try existing(PageWriting.self, \.uid)
        // Records whose writing comes as pieces or as a legacy blob: their current-view rows are only
        // the view (an unreadable legacy blob's view can't be checked), so they aren't refused for it.
        let legacyRows = [archive["legacy_writing"], books["legacy_writing"]].compactMap { $0 as? [String: Any] }
            .flatMap { ($0["ink"] as? [[String: Any]] ?? []) + ($0["writing"] as? [[String: Any]] ?? []) }
        let withPieces = Set((rows("writing_pieces") + (books["pieces"] as? [[String: Any]] ?? []) ).compactMap { $0["place_id"] as? String })
            .union(legacyRows.compactMap { $0["id"] as? String })
        // Ink on the chapters' words (ScriptureInk.swift), each anchor checked against the library.
        let inks = try ScriptureInks.importRows(archive["scripture_ink"] as? [String: Any] ?? [:], context: context, library: library,
                                                withPieces: withPieces)
        // And ink on books' words (book_study's `ink`; lane Pen on books), found by quote when read.
        let bookInks = try ScriptureInks.importRows(["inks": books["ink"] as? [[String: Any]] ?? []], context: context, library: library,
                                                    onBooks: true, withPieces: withPieces)
        report.inks = inks.added + bookInks.added
        if inks.problems + bookInks.problems > 0 {
            report.problems.append("\(inks.problems + bookInks.problems) ink marks whose words weren't found were left out")
        }
        // Writing on the page beside and under verses (PageWriting.swift).
        let bible = try PageWritings.importRows(archive["page_writing"] as? [String: Any] ?? [:], context: context, withPieces: withPieces)
        // And books' (book_study's `writing` and `earlier_writing`; lane Pen on books).
        let onBooks = try PageWritings.importRows(["writing": books["writing"] as? [[String: Any]] ?? [],
                                                   "earlier": books["earlier_writing"] as? [[String: Any]] ?? []], context: context,
                                                  withPieces: withPieces)
        let writing = (added: bible.added + onBooks.added, problems: bible.problems + onBooks.problems,
                       earlier: bible.earlier + onBooks.earlier, earlierProblems: bible.earlierProblems + onBooks.earlierProblems)
        if writing.problems > 0 { report.problems.append("\(writing.problems) pieces of writing on the page couldn't be read and were left out") }
        // Writing kept as pieces (lane N2, WritingArchive.swift): each record just added is set to its
        // legacy blob, or to its place only when its pieces came with it.
        let newInk = try context.fetch(FetchDescriptor<ScriptureInk>()).filter { !inkBefore.contains($0.uid) }
        let newWriting = try context.fetch(FetchDescriptor<PageWriting>()).filter { !writingBefore.contains($0.uid) }
        for (pieces, changes, legacy) in [(rows("writing_pieces"), rows("writing_changes"), archive["legacy_writing"] as? [String: Any] ?? [:]),
                                          (books["pieces"] as? [[String: Any]] ?? [], books["piece_changes"] as? [[String: Any]] ?? [],
                                           books["legacy_writing"] as? [String: Any] ?? [:])] {
            _ = try WritingArchive.importRows(pieces: pieces, changes: changes, legacy: legacy, context: context, newInk: newInk, newWriting: newWriting)
        }
        if writing.earlierProblems > 0 {
            report.problems.append("\(writing.earlierProblems) earlier versions of writing on the page couldn't be read and were left out")
        }
        have = try existing(SavedFilter.self, \.uid)
        for row in rows("saved_filters") {
            guard let uid = row["id"] as? String, !have.contains(uid), let name = row["name"] as? String,
                  let definition = row["definition"] as? String,
                  (try? JSONSerialization.jsonObject(with: Data(definition.utf8))) is [String: Any] else { continue }
            let f = SavedFilter(uid: uid, name: name, definition: definition)
            f.createdAt = date(row["created_at"]) ?? .now
            f.updatedAt = date(row["updated_at"]) ?? f.createdAt
            context.insert(f)
            report.filters += 1
        }
        // His words for handwriting (the native archive's `handwriting`, idea 56), by ID, for
        // legacy drawings or named pieces (including unresolved sync pointers). Recognition stays derived.
        if let corrections = (archive["handwriting"] as? [String: Any])?["corrections"] as? [[String: Any]], !corrections.isEmpty {
            var correctionsHere = try existing(HandwritingCorrection.self, \.uid)
            let drawingIDs = try existing(Drawing.self, \.uid)
            for row in corrections {
                guard let uid = row["id"] as? String, !correctionsHere.contains(uid), let drawing = row["drawing_id"] as? String,
                      (row["piece_id"] as? String)?.isEmpty == false || drawingIDs.contains(drawing), let text = row["text"] as? String, text.count <= StudyActions.handwritingLimit else { continue }
                context.insert(HandwritingCorrection(uid: uid, drawingUID: drawing, text: text, recognized: row["recognized"] as? String ?? "",
                                                     device: row["device"] as? String ?? "", createdAt: date(row["created_at"]) ?? .now, pieceUID: row["piece_id"] as? String))
                correctionsHere.insert(uid); report.handwritingCorrections += 1
            }
        }
        var choicesHere = try existing(ReferenceChoice.self, \.uid)
        for row in rows("reference_choices") {
            guard let uid = row["id"] as? String, !choicesHere.contains(uid) else { continue }
            guard let piece = row["piece_id"] as? String, !piece.isEmpty, let ref = row["reference"] as? String, !ref.isEmpty,
                  let ids = row["element_ids"] as? [String], !ids.isEmpty,
                  let action = row["action"] as? String, ["notReference", "takeBack"].contains(action),
                  action != "takeBack" || (row["undoes"] as? String)?.isEmpty == false else {
                throw StudyActions.Problem.message("A reference choice cannot be read")
            }
            context.insert(ReferenceChoice(uid: uid, pieceUID: piece, reference: ref, elementIDs: ids, action: action,
                undoes: row["undoes"] as? String, at: date(row["created_at"]) ?? .now, device: row["device"] as? String ?? ""))
            choicesHere.insert(uid); report.referenceChoices += 1
        }
        // Drafts, by ID, once the notes they change are in. A new note's words are checked against
        // this library when there is one; drafts it can't place are left out.
        if let library {
            let actions = StudyActions(context: context)
            for row in rows("drafts") {
                guard let uid = row["id"] as? String, actions.draft(uid) == nil,
                      let draft = try? actions.checkedDraft(row, library: library, fromArchive: true) else { continue }
                context.insert(draft)
                report.drafts += 1
            }
        }
        if report != Report() {
            context.insert(HistoryEvent(kind: "web-import", itemUID: "", detail: report.description, device: Device.name))
        }
        try StudyActions(context: context).savePrayerChanges()
        return report
    }
}
