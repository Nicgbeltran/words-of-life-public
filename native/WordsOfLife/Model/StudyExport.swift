import Darwin
import Foundation
import SwiftData

/// The study as the web app's archive v8 (server/store.py export_study), so a native backup can be
/// restored into the web app, read by `wol`, or imported again here.
@MainActor
enum StudyExport {
    /// One row per uid (lane N2: CloudKit can hold two records of one uid): the newest by `date`,
    /// then the first by record order where they're equal. Order kept.
    nonisolated static func onePerUID<T>(_ rows: [T], _ uid: KeyPath<T, String>, _ date: KeyPath<T, Date>) -> [T] {
        var best: [String: T] = [:]
        for row in rows {
            if let kept = best[row[keyPath: uid]], kept[keyPath: date] >= row[keyPath: date] { continue }
            best[row[keyPath: uid]] = row
        }
        var seen = Set<String>()
        return rows.compactMap { row in
            let id = row[keyPath: uid]
            guard seen.insert(id).inserted, let kept = best[id] else { return nil }
            return kept
        }
    }

    private static let isoLock = NSLock()
    nonisolated(unsafe) private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated static func iso(_ date: Date?) -> Any {
        guard let date else { return NSNull() }
        isoLock.lock()
        defer { isoLock.unlock() }
        return isoFormatter.string(from: date)
    }

    static func anchorRow(_ a: Anchor) -> [String: Any] {
        var row: [String: Any] = ["resource": a.resource, "book": a.book, "chapter": a.chapter, "start": a.start, "end": a.end,
         "source_hash": a.sourceHash, "quote": a.quote, "start_offset": a.startOffset, "end_offset": a.endOffset,
         "context_before": a.contextBefore, "context_after": a.contextAfter]
        if let chapter = a.endChapter {
            row.merge(["end_chapter": chapter, "end_verse": a.endVerse ?? 0, "end_verse_offset": a.endVerseOffset ?? 0,
                       "tail_quote": a.tailQuote, "tail_context_after": a.tailContextAfter,
                       "tail_source_hashes": a.tailSourceHashes.map { ["chapter": $0.chapter, "hash": $0.hash] as [String: Any] }]) { $1 }
        }
        return row
    }

    /// Only immutable values cross to the worker: serialized metadata and raw drawing bytes.
    /// No SwiftData model or context is read outside its actor.
    struct Snapshot: Sendable {
        struct DrawingBytes: Sendable {
            let uid: String
            let bytes: Data
            let createdAt: Date
        }
        /// An earlier version of a piece of page writing, as raw bytes: its rows (`page_writing.earlier`,
        /// `book_study.earlier_writing`) are written on the worker, never on the model's actor, where
        /// every version once was fetched and decoded one by one (lane ni-fixes' review: 1.8 s of the
        /// main actor at 1,500 versions, after every change on the Mac).
        struct EarlierBytes: Sendable {
            let id: String
            let writingID: String
            let drawingID: String
            let bytes: Data
            let keptAt: Date
            let device: String
            var onBook = false
        }
        fileprivate let metadata: Data
        fileprivate let drawings: [DrawingBytes]
        fileprivate var earlier: [EarlierBytes] = []
        /// Photos' bytes by uid (PagePhotos.swift), put into `page_photos`' rows as base64 on the worker.
        fileprivate var photos: [String: Data] = [:]
        /// Own books' pages by uid (OwnBooksArchive.swift), put into `own_books`' rows as base64 on the worker.
        fileprivate var ownBookContents: [String: Data] = [:]
        /// The writing's pieces, changes and unmoved blobs (WritingArchive.swift), built into their
        /// rows on the worker: `writing_pieces`, `writing_changes`, `legacy_writing`, and book_study's.
        fileprivate var writing: WritingArchive.Capture? = nil

        nonisolated func object() throws -> [String: Any] {
            guard var rows = try JSONSerialization.jsonObject(with: metadata) as? [String: Any] else {
                throw ScriptureError.invalid("The study snapshot can't be read; nothing was exported")
            }
            if let writing {
                let stamp = ISO8601DateFormatter()
                stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let made = WritingArchive.rows(from: writing, iso: { date in date.map { stamp.string(from: $0) } ?? NSNull() })
                rows["writing_pieces"] = made.bible["pieces"] ?? []
                rows["writing_changes"] = made.bible["changes"] ?? []
                rows["legacy_writing"] = made.bible["legacy"] ?? [:]
                if var books = rows["book_study"] as? [String: Any] {
                    books["pieces"] = made.books["pieces"] ?? []
                    books["piece_changes"] = made.books["changes"] ?? []
                    books["legacy_writing"] = made.books["legacy"] ?? [:]
                    rows["book_study"] = books
                }
                // Zones' and open areas' writing (lane study-board-zones), only when there is some, so an
                // archive without any reads in a build from before the lane's verified restore too.
                if var boards = rows["board_writing"] as? [String: Any] {
                    boards["pieces"] = made.boards["pieces"] ?? []
                    boards["piece_changes"] = made.boards["changes"] ?? []
                    rows["board_writing"] = boards
                }
            }
            if let boards = rows["board_writing"] as? [String: Any],
               ["leaves", "pieces", "piece_changes"].allSatisfy({ (boards[$0] as? [Any] ?? []).isEmpty }) {
                rows["board_writing"] = nil
            }
            rows["drawings"] = try drawings.map { drawing -> [String: Any] in
                guard let decoded = try? DrawingFormat.decode(drawing.bytes),
                      let text = try? StudyExport.serverJSON(DrawingFormat.checked(decoded)) else {
                    throw ScriptureError.invalid("A drawing in the study (\(drawing.uid.prefix(8))) can't be read; nothing was exported")
                }
                return ["id": drawing.uid, "data": text, "created_at": StudyExport.iso(drawing.createdAt)]
            }
            // Earlier page writing, oldest first: the Bible's in `page_writing.earlier` (only when there
            // are any, so an archive with none reads in apps from before they were kept), books' in
            // `book_study.earlier_writing`.
            func row(_ e: EarlierBytes) -> [String: Any] {
                ["id": e.id, "writing_id": e.writingID, "drawing_id": e.drawingID, "drawing": String(decoding: e.bytes, as: UTF8.self),
                 "kept_at": StudyExport.iso(e.keptAt), "device": e.device]
            }
            let onBible = earlier.filter { !$0.onBook }.map(row)
            if !onBible.isEmpty, var section = rows["page_writing"] as? [String: Any] {
                section["earlier"] = onBible
                rows["page_writing"] = section
            }
            if var books = rows["book_study"] as? [String: Any] {
                books["earlier_writing"] = earlier.filter(\.onBook).map(row)
                rows["book_study"] = books
            }
            rows["own_books"] = (rows["own_books"] as? [[String: Any]] ?? []).map { row in
                var row = row
                row["content"] = (row["id"] as? String).flatMap { ownBookContents[$0] }?.base64EncodedString() ?? ""
                return row
            }
            rows["page_photos"] = (rows["page_photos"] as? [[String: Any]] ?? []).map { row in
                var row = row
                row["data"] = (row["id"] as? String).flatMap { photos[$0] }?.base64EncodedString() ?? ""
                return row
            }
            return rows
        }

        nonisolated func data() throws -> Data {
            try JSONSerialization.data(withJSONObject: object(), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        }
    }

    /// Every read must succeed. Capture one consistent state on the model's actor; decoding
    /// drawings, validation and archive serialization can then run on a worker.
    static func snapshot(_ context: ModelContext) throws -> Snapshot { try snapshot(context, writing: nil) }

    /// The writing's rows and the pieces and changes copied off them, read beforehand by
    /// `snapshotPaced` in steps (lane speed-audit-7); the rest of the snapshot reads as before.
    struct WritingRead {
        var rows: StudyActions.WritingRows
        var capture: WritingArchive.Capture
        var inks: [ScriptureInk]? = nil
        var writing: [PageWriting]? = nil
        /// Sections read beforehand too, in their own steps, from the same rows: what the body's own
        /// expression for each gives (nil: the body reads it).
        var scriptureInk: [String: Any]? = nil
        var bookInk: [[String: Any]]? = nil
        var pageWriting: [String: Any]? = nil
        var bookWriting: [[String: Any]]? = nil
        var retained: Any? = nil
        var prayers: Any? = nil
        var questions: Any? = nil
    }

    /// `writing`: read beforehand, with no save since (the paced read checks); nil reads it here.
    static func snapshot(_ context: ModelContext, writing read: WritingRead?) throws -> Snapshot {
        let actions = StudyActions(context: context)
        // Hundreds of dates in one snapshot share one formatter. It stays local to this
        // actor's capture; a worker never shares a mutable formatter with the main thread.
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func iso(_ date: Date?) -> Any {
            guard let date else { return NSNull() }
            return stamp.string(from: date)
        }
        func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        let everyNote = NoteRows.resolved(try all(Note.self)).sorted { $0.createdAt < $1.createdAt }
        // Removed highlights (lane N2) stay out of `highlights`, which the web restore reads; they
        // go in `removed_highlights` with what they were filed under, and every version in
        // `mark_versions` (and book_study's of each). One row per uid in each.
        let markRows = try all(Mark.self).sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        let everyMark = StudyExport.onePerUID(markRows.filter { $0.removedAt == nil }, \.uid, \.updatedAt)
        // A highlight an older build deleted outright, whose versions are here: out as removed, from its
        // newest version (made here, never put in the study), so a restore keeps it and can bring it back.
        let orphanRecords = actions.orphanMarks()
        let orphans = orphanRecords.map { o -> Mark in
            let m = o.snapshot.make()
            m.removedAt = o.at
            m.builtFrom = MarkVersions.hash(MarkVersions.canonical(o.snapshot))
            return m
        }
        let liveMarkUIDs = Set(everyMark.map(\.uid))
        let removedMarks = StudyExport.onePerUID(markRows.filter { $0.removedAt != nil } + orphans, \.uid, \.updatedAt)
            .filter { !liveMarkUIDs.contains($0.uid) }
        let orphanDeletions = orphanRecords.map { StudyActions.deletion(of: $0.snapshot.uid, snapshot: $0.snapshot, at: $0.at, heads: $0.heads) }
        let versionRows = StudyExport.onePerUID((try all(MarkVersion.self) + orphanDeletions).sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) },
                                                \.uid, \.createdAt)
        let markOnBook = Dictionary((markRows + orphans).map { ($0.uid, $0.resource.contains(":")) }, uniquingKeysWith: { a, b in a || b })
        let everyRevision = try all(NoteRevision.self).sorted { $0.createdAt < $1.createdAt }
        // Notes and highlights on books (Reading.swift) go in a section of their own, `book_study`:
        // the web app's restore (and so `wol`) checks every anchor against NASB95 and would refuse
        // the whole archive for one on a book. This app's own import reads both.
        // A sermon's own pages (SermonRecord.swift) go in `sermon_study`, with the sermons, the
        // passages they cited and what's in them, for the same reason: they have no Scripture words.
        let notes = everyNote.filter { !$0.resource.contains(":") }
        let marks = everyMark.filter { !$0.resource.contains(":") }
        let bookNotes = everyNote.filter { $0.resource.contains(":") && !SermonRecord.isPage($0.resource) }
        let bookMarks = everyMark.filter { $0.resource.contains(":") && !SermonRecord.isPage($0.resource) }
        let sermonPages = everyNote.filter { SermonRecord.isPage($0.resource) }
        // Ink on books' words (lane Pen on books) goes with them too: `scripture_ink` keeps the Bible's,
        // which `wol ink` reads by passage (a commentary's John 3 is book John, chapter 3).
        let everyInk = try read?.inks ?? all(ScriptureInk.self)
        // What each ink group and section shows (lane N2: pieces, the legacy blob until it moves).
        // Every place's pieces and changes read once for the whole snapshot (lane speed-audit): what each
        // ink group, section and unmoved record shows was two or three fetches per record before.
        let writingRows = read?.rows ?? actions.writingRows()
        func inkShown(_ ink: ScriptureInk) -> Data {
            guard actions.hasPieces(ink.uid, rows: writingRows) else { return ink.strokes }
            return (try? JSONEncoder().encode(actions.drawnStrokes(ink, rows: writingRows))) ?? ink.strokes
        }
        func writingShown(_ w: PageWriting) -> Data { actions.drawnDrawing(w, rows: writingRows, fromLiveStore: true) }
        let bookInk = everyInk.filter { !$0.anchor.isScripture }
        // And writing beside and under books' paragraphs (lane Pen on books), with its earlier versions.
        let everyWriting = try read?.writing ?? all(PageWriting.self)
        // Writing whose file is missing (DrawingFiles) stops the export as a drawing's does (lane N2).
        if let lost = (DrawingFiles.missingPageWriting(in: context).union(DrawingFiles.missingPieces(in: context))).first {
            throw ScriptureError.invalid("Writing on the page (\(lost.prefix(8))) has lost its file; nothing was exported")
        }
        let bookWriting = everyWriting.filter { $0.resource.contains(":") }
        // The pieces and changes themselves, and unmoved records' real blobs (WritingArchive.swift).
        // The pieces, changes and unmoved blobs: copied off the models here, built into rows and
        // serialized on the worker (`WritingArchive.rows(from:iso:)`, lane speed-audit).
        var writingCapture: WritingArchive.Capture
        if let read {
            writingCapture = read.capture
            WritingArchive.addLegacy(&writingCapture, actions, inks: everyInk, writing: everyWriting)
        } else {
            writingCapture = WritingArchive.capture(actions, inks: everyInk, writing: everyWriting, rows: writingRows)
        }
        let onBookWriting = Set(bookWriting.map(\.uid))
        // Raw bytes only: the worker writes their rows (Snapshot.object).
        let earlierWriting = actions.earlierWritingBytes().map { e -> Snapshot.EarlierBytes in
            var e = e
            e.onBook = onBookWriting.contains(e.writingID)
            return e
        }
        let onBooks = Set(bookNotes.map(\.uid) + bookMarks.map(\.uid))
        let onSermons = Set(sermonPages.map(\.uid))
        let revisions = everyRevision.filter { !onBooks.contains($0.noteUID) && !onSermons.contains($0.noteUID) }
        let bookRevisions = everyRevision.filter { onBooks.contains($0.noteUID) }
        let sermonRevisions = everyRevision.filter { onSermons.contains($0.noteUID) }
        var notebookItems: [[String: Any]] = []
        for n in everyNote { if let b = n.notebookUID { notebookItems.append(["item_type": "note", "item_id": n.uid, "notebook_id": b, "assigned_at": iso(n.createdAt)]) } }
        for m in everyMark { if let b = m.notebookUID { notebookItems.append(["item_type": "highlight", "item_id": m.uid, "notebook_id": b, "assigned_at": iso(m.createdAt)]) } }
        let live = Set(notes.map(\.uid) + marks.map(\.uid))
        let referenced = Set(everyRevision.flatMap { DrawingFormat.references(in: $0.body) })
        // Each note's current revision (StudyActions reads them on its own, quietly): a note that has
        // revisions but no current one means a read failed.
        let revisionGroups = Dictionary(grouping: everyRevision, by: \.noteUID)
        let current = revisionGroups.compactMapValues { StudyActions.heads(among: $0).first?.uid }
        guard current.count == revisionGroups.count else { throw ScriptureError.invalid("A note revision graph has no head; nothing was exported") }
        // Photos on handwritten pages: a photo whose file is missing stops the export as a drawing's
        // does (DrawingFiles); their bytes go to the worker, which writes them as base64.
        let everyPhoto = try all(PagePhoto.self)
        var photoBytes: [String: Data] = [:]
        for p in everyPhoto {
            guard let bytes = actions.photoBytes(p) else {
                throw ScriptureError.invalid("A photo in the study (\(p.uid.prefix(8))) has lost its file; nothing was exported")
            }
            photoBytes[p.uid] = bytes
        }
        let drawings = try all(Drawing.self).filter { referenced.contains($0.uid) }.sorted { $0.createdAt < $1.createdAt }.map { d -> Snapshot.DrawingBytes in
            // A drawing whose file is missing (DrawingFiles) stops the export as an unreadable one
            // does: the last whole archive keeps its picture. Reading its `data` would trap.
            guard let bytes = actions.drawingBytes(d) else {
                throw ScriptureError.invalid("A drawing in the study (\(d.uid.prefix(8))) has lost its picture file; nothing was exported")
            }
            return Snapshot.DrawingBytes(uid: d.uid, bytes: bytes, createdAt: d.createdAt)
        }
        func noteRow(_ n: Note) -> [String: Any] {
            var row = anchorRow(n.anchor)
            row["id"] = n.uid
            row["revision"] = current[n.uid] ?? NSNull()
            row["created_at"] = iso(n.createdAt)
            row["deleted_at"] = iso(n.deletedAt)
            row["state_version"] = n.stateVersion
            row["state_changed_at"] = iso(n.stateChangedAt)
            row["state_change_id"] = n.stateChangeUID
            row["state_deleted"] = n.stateDeleted.map { $0 as Any } ?? NSNull()
            // Only a shown highlight (the web restore refuses a note linked to one it hasn't); a link
            // to a removed one goes in `removed_highlight_items` (lane N2, Codex's review).
            row["highlight_id"] = n.highlightUID.flatMap { liveMarkUIDs.contains($0) ? $0 : nil } ?? NSNull()
            // The note's title (idea 6): the web app's restore takes only the keys it knows, so it
            // passes over this one; `wol` reads it from the archive (server/native.py).
            row["title"] = n.title
            return row
        }
        // `merges`: the other heads a revision replaced when a note edited on two devices was put
        // back together (decision 6). Without them a restore opened every resolved conflict again.
        // The web app's restore takes only the keys it knows, so it passes over this one.
        func revisionRow(_ r: NoteRevision) -> [String: Any] {
            ["id": r.uid, "note_id": r.noteUID, "parent": r.parentUID ?? NSNull(), "body": r.body,
             "created_at": iso(r.createdAt), "draft_id": r.draftUID ?? NSNull(), "merges": r.mergedUIDs, "leaf_version": r.leafVersion]
        }
        func markRow(_ m: Mark) -> [String: Any] {
            var row = anchorRow(m.anchor)
            row.merge(["id": m.uid, "color": m.color, "style": m.style, "created_at": iso(m.createdAt), "updated_at": iso(m.updatedAt),
                       "preset_id": m.presetUID ?? NSNull(), "preset_name": m.presetName, "preset_palette": m.presetPalette]) { $1 }
            // The note it went into and its role there (NoteLayer.swift); the web app's restore passes over both.
            row["meaning"] = m.meaningUID ?? NSNull()
            row["note_uid"] = m.noteUID ?? NSNull()
            row["role"] = m.role
            if m.removedAt != nil { row["removed_at"] = iso(m.removedAt) }
            row["built_from"] = m.builtFrom ?? NSNull()
            return row
        }
        func versionRow(_ v: MarkVersion) -> [String: Any] {
            var row: [String: Any] = ["id": v.uid, "mark_id": v.markUID, "base": v.baseUID ?? NSNull(), "merges": v.merges, "source_mark_id": v.sourceMarkUID ?? NSNull(),
             "snapshot": v.snapshot, "removed": v.removed, "adopted": v.adopted, "created_at": iso(v.createdAt), "device": v.device]
            if let assigned = v.meaningAssignedAt { row["meaning_assigned_at"] = iso(assigned) }
            if let source = v.meaningSourceUID { row["meaning_source_id"] = source }
            return row
        }
        let filings = try all(Filing.self).filter { $0.removedAt == nil }
        // What a removed highlight was filed under (its notebook, tags, review), kept with it.
        let reviews = try all(ReviewState.self).sorted { $0.uid < $1.uid }
        func reviewRow(_ s: ReviewState) -> [String: Any] {
            ["item_type": s.itemType, "item_id": s.itemUID, "due_on": s.dueOn, "interval_days": s.intervalDays, "reviews": s.reviews,
             "last_reviewed_on": s.lastReviewedOn ?? NSNull(), "last_reviewed_at": iso(s.lastReviewedAt), "retired_at": iso(s.retiredAt)]
        }
        // A removed highlight's notebook, tags and review state (lane N2), which `notebook_items`,
        // `tag_items` and `review_items` keep for shown ones only.
        var tagsByHighlight: [String: [String]] = [:]
        for f in filings where f.itemType == "highlight" { tagsByHighlight[f.itemUID, default: []].append(f.tagUID) }
        var reviewByHighlight: [String: ReviewState] = [:]
        for r in reviews where r.itemType == "highlight" && reviewByHighlight[r.itemUID] == nil { reviewByHighlight[r.itemUID] = r }
        var notesByHighlight: [String: [String]] = [:]
        for n in everyNote { if let h = n.highlightUID { notesByHighlight[h, default: []].append(n.uid) } }
        func removedItemRow(_ m: Mark) -> [String: Any] {
            ["id": m.uid, "notebook_id": m.notebookUID ?? NSNull(),
             "tag_ids": (tagsByHighlight[m.uid] ?? []).sorted(),
             "review": reviewByHighlight[m.uid].map(reviewRow) ?? NSNull(),
             "note_ids": (notesByHighlight[m.uid] ?? []).sorted()]
        }
        func filingRow(_ f: Filing) -> [String: Any] {
            ["item_type": f.itemType, "item_id": f.itemUID, "tag_id": f.tagUID, "assigned_at": iso(f.assignedAt)]
        }
        let captures = Set(bookNotes.filter { $0.anchor.isNoPassage }.map(\.uid))
        func captureDraft(_ d: Draft) -> Bool { d.anchor.isNoPassage || d.noteUID.map(captures.contains) == true }
        let everyLeaf = try all(WritingLeaf.self)
        let everyFeatureUse = try all(FeatureUse.self)
        let everyDraft = try all(Draft.self)
        let topicStudies = TopicStudies.exportRows(try all(TopicStudy.self))
        // Own books (lane own-books): their rows here, their pages added as base64 on the worker (object()).
        let ownBooks = try all(OwnBook.self)
        let rows: [String: Any] = try [
            "schema_version": 8,
            "sermon_recordings": SermonRecordingArchive.uniqueRecordings(try all(SermonRecording.self)).map(SermonRecordingArchive.recordingRow),
            "listening_spans": SermonRecordingArchive.uniqueSpans(try all(ListeningSpan.self)).map(SermonRecordingArchive.spanRow),
            "writing_leaves": WritingLeaves.exportRows(everyLeaf.filter { $0.resource == StudyBible.id }, iso: iso),
            // A study board's zones and open area (lane study-board-zones); the pieces filled on the worker.
            "board_writing": [
                "leaves": WritingLeaves.exportRows(everyLeaf.filter { WritingArchive.onBoard($0.resource) }, iso: iso),
                "pieces": [[String: Any]](), "piece_changes": [[String: Any]](),
            ] as [String: Any],
            "feature_use": FeatureUseArchive.rows(everyFeatureUse),
            "feature_use_started": FeatureUseArchive.starts(everyFeatureUse),
            // Up next (lane reshelving): one row per (uid, device), that pair's winning copy.
            "up_next": UpNextArchive.rows(try all(UpNextEntry.self)),
            "clippings": Clippings.exportRows(context),
            // w1-writing: manuscripts and sermon preparations, sections of their own that the web
            // app's restore passes over (`wol manuscripts`, `wol preps`).
            "manuscripts": Manuscripts.exportRows(context),
            "sermon_prep": SermonPreps.exportRows(context),
            "book_study": [
                "leaves": WritingLeaves.exportRows(everyLeaf.filter { $0.resource != StudyBible.id && !WritingArchive.onBoard($0.resource) }, iso: iso),
                "version": 1,
                "notes": bookNotes.map(noteRow),
                "drafts": drafts(everyDraft.filter(captureDraft), notes: Set(bookNotes.map(\.uid))),
                "revisions": bookRevisions.map(revisionRow),
                "highlights": bookMarks.map(markRow),
                "removed_highlights": removedMarks.filter { $0.resource.contains(":") && !SermonRecord.isPage($0.resource) }.map(markRow),
                "removed_highlight_items": removedMarks.filter { $0.resource.contains(":") && !SermonRecord.isPage($0.resource) }.map(removedItemRow),
                "mark_versions": versionRows.filter { markOnBook[$0.markUID] == true }.map(versionRow),
                "notebook_items": notebookItems.filter { onBooks.contains($0["item_id"] as? String ?? "") },
                "tag_items": filings.filter { onBooks.contains($0.itemUID) }.map(filingRow),
                "review_items": reviews.filter { onBooks.contains($0.itemUID) }.map(reviewRow),
                // Ink drawn on books' words, rows as `scripture_ink`'s (lane Pen on books).
                "ink": read?.bookInk ?? (ScriptureInks.exportRows(bookInk, strokes: inkShown)["inks"] as? [[String: Any]] ?? []),
                "writing": read?.bookWriting ?? (PageWritings.exportRows(bookWriting, drawing: writingShown)["writing"] as? [[String: Any]] ?? []),
                "earlier_writing": [[String: Any]](),  // filled on the worker (Snapshot.object)
                "pieces": [[String: Any]](),  // the three filled on the worker (Snapshot.object, WritingArchive.rows)
                "piece_changes": [[String: Any]](),
                "legacy_writing": [String: Any](),
                // Where he is in each book: one row a book, the newest of any copies two devices made
                // before they synced, with the latest Finished and reopening among them all
                // (StudyActions.isFinished), so a newer scroll on one copy never loses the other's Finished.
                "places": Dictionary(grouping: try all(ReadingPlace.self), by: \.uid).values
                    .compactMap { copies in copies.max { $0.updatedAt < $1.updatedAt }.map { ($0, copies) } }
                    .sorted { ($0.0.updatedAt, $0.0.uid) > ($1.0.updatedAt, $1.0.uid) }.map { newest, copies in
                        ["book": newest.uid, "key": newest.key, "number": newest.number, "paragraph": newest.paragraph, "title": newest.title,
                         "opened_at": iso(newest.openedAt), "updated_at": iso(newest.updatedAt),
                         "finished_at": iso(copies.compactMap(\.finishedAt).max()),
                         "reopened_at": iso(copies.compactMap(\.reopenedAt).max())] as [String: Any]
                    },
            ] as [String: Any],
            // Books the person added (lane own-books): one row per book, its pages, never its file
            // (written once beside the archive, OwnBooksArchive.swift).
            "own_books": OwnBooksArchive.exportRows(ownBooks, withContent: false),
            // One row per uid, its newest copy, sermons and journal days, Trash included (`everySession`):
            // the import keeps one per uid, so two copies written out made export, restore, export differ.
            "sermon_study": SermonRecord.exportRows(sermons: actions.everySession(), passages: try all(SermonPassage.self),
                                                    entries: try all(SermonEntry.self), starts: actions.sessionStarts()).merging([
                "version": 1,
                "notes": sermonPages.map(noteRow),
                "revisions": sermonRevisions.map(revisionRow),
                "notebook_items": notebookItems.filter { onSermons.contains($0["item_id"] as? String ?? "") },
                "tag_items": filings.filter { onSermons.contains($0.itemUID) }.map(filingRow),
                "review_items": reviews.filter { onSermons.contains($0.itemUID) }.map(reviewRow),
                // Page templates he made or edited, and the church's outlines kept with sermons (a
                // file's bytes as base64), removed ones too (SermonTemplates.swift, SermonOutlines.swift).
                "templates": SermonTemplates.exportRows(try all(SermonTemplate.self)),
                "outlines": SermonOutlines.exportRows(try all(SermonAttachment.self)),
            ] as [String: Any]) { a, _ in a },
            // Pen sets and study arrangements (StudySetups.swift): made to use on any device, so a
            // backup keeps them. The web app's restore leaves the section alone.
            "study_setups": StudySetups.exportRows(pens: try all(PenSet.self), arrangements: try all(StudyArrangement.self)),
            // Every work's read ticks (EveryWork.swift), unmarked ones too; the web app's restore leaves it alone.
            "commentary_reads": CommentaryReads.exportRows(try all(CommentaryRead.self)),
            // Every work's order and picks (CommentaryOrder.swift); the web app's restore leaves it alone.
            "commentary_order": CommentaryOrders.exportRows(try all(CommentaryOrder.self)),
            // Handwriting as words (idea 56, HandwritingIndex.swift): his corrections, every one (the
            // newest per drawing is the one used), which this app's import reads back; and what this
            // device read in each drawing, derived, so `wol` and Claude can search handwriting too.
            // The web app's restore leaves the section alone.
            "reference_choices": ReferenceChoice.exportRows(try all(ReferenceChoice.self), iso: iso),
            "handwriting": [
                "version": 1,
                "corrections": onePerUID(try all(HandwritingCorrection.self).filter { $0.pieceUID != nil || referenced.contains($0.drawingUID) }
                    .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }, \.uid, \.createdAt).map {
                        ["id": $0.uid, "drawing_id": $0.drawingUID, "piece_id": $0.pieceUID as Any? ?? NSNull(), "text": $0.text, "recognized": $0.recognized, "device": $0.device,
                         "created_at": iso($0.createdAt)] as [String: Any]
                    },
                "read": Dictionary(uniqueKeysWithValues: referenced.sorted().compactMap { uid in
                    HandwritingIndex.current?.legacyLines(uid).map { (uid, HandwritingReading.text($0)) }
                }),
            ] as [String: Any],
            // Questions flagged on handwriting, and typed ones answered (Questions.swift): a section
            // of their own, which the web app's restore leaves alone; `wol questions` reads it.
            "study_workflows": StudyWorkflows.exportRows(context),
            // Lane w1-lesson: group lessons (Lessons.swift), a section the web app's restore leaves alone.
            "lessons": try Lessons.exportRows(context),
            "question_study": try read?.questions ?? Questions.exportRows(try all(QuestionFlag.self)),
            "prayer_study": try read?.prayers ?? Prayers.exportRows(context),
            "note_attachments": NoteAttachments.exportRows(try all(NoteAttachment.self)),
            // Photos put on handwritten pages, their bytes as base64 (PagePhotos.swift): a section of
            // their own, which the web app's restore leaves alone; this app's import reads it first.
            "page_photos": PagePhotos.exportRows(everyPhoto),
            "retained_study_context": try read?.retained ?? StudyRetainedContext.exportRows(try all(HistoryEvent.self)),
            // Ink drawn on the chapter's words (ScriptureInk.swift), anchored as highlights are;
            // its own section too, for the same reason (`wol ink` reads it).
            "scripture_ink": read?.scriptureInk ?? ScriptureInks.exportRows(everyInk.filter { $0.anchor.isScripture }, strokes: inkShown),
            // Writing on the page beside and under verses (PageWriting.swift): its own section, which
            // the web app's restore leaves alone (`wol writing` reads it).
            // Its earlier versions too (Bring Back Earlier Writing), which no note names.
            // Its earlier versions are added on the worker (Snapshot.object).
            "page_writing": read?.pageWriting ?? PageWritings.exportRows(everyWriting.filter { !$0.resource.contains(":") }, drawing: writingShown),
            "writing_pieces": [[String: Any]](),  // the three filled on the worker (Snapshot.object, WritingArchive.rows)
            "writing_changes": [[String: Any]](),
            "legacy_writing": [String: Any](),
            "exported_at": iso(.now),
            "resources": [["id": StudyBible.id, "title": "New American Standard Bible", "edition": "1995"]],
            "notes": notes.map(noteRow),
            "revisions": revisions.map(revisionRow),
            "highlights": marks.map(markRow),
            "removed_highlights": removedMarks.filter { !$0.resource.contains(":") }.map(markRow),
            "removed_highlight_items": removedMarks.filter { !$0.resource.contains(":") }.map(removedItemRow),
            "mark_versions": versionRows.filter { markOnBook[$0.markUID] != true }.map(versionRow),
            "meaning_versions": MeaningVersions.unique(try all(MeaningVersion.self)).map(\.archiveRow),
            "style_presets": all(StylePreset.self).sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
                ["id": $0.uid, "name": $0.name, "palette": $0.palette, "color": $0.color, "style": $0.style,
                 "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt)] as [String: Any]
            },
            "notebooks": all(Notebook.self).sorted { $0.createdAt < $1.createdAt }.map {
                ["id": $0.uid, "name": $0.name, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt), "deleted_at": iso($0.deletedAt),
                 "description": $0.introduction] as [String: Any]
            },
            "tags": all(Tag.self).sorted { $0.createdAt < $1.createdAt }.map {
                ["id": $0.uid, "name": $0.name, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt), "deleted_at": iso($0.deletedAt),
                 "description": $0.introduction] as [String: Any]
            },
            "notebook_items": notebookItems.filter { live.contains($0["item_id"] as? String ?? "") },
            "tag_items": filings.filter { live.contains($0.itemUID) }.map(filingRow),
            "bookmarks": all(Bookmark.self).map {
                ["id": $0.uid, "resource": $0.resource, "book": $0.book, "chapter": $0.chapter, "start": $0.start ?? NSNull(),
                 "end": $0.end ?? NSNull(), "label": $0.label, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt)] as [String: Any]
            },
            "drafts": drafts(everyDraft.filter { !captureDraft($0) }, notes: Set(notes.map(\.uid))),
            // Topic studies (archive 8's extra section, server/studies.py).
            "topic_studies_version": 1,
            "topic_studies": topicStudies.studies,
            "topic_study_items": topicStudies.items,
            // Spatial Study Boards (StudyBoard.swift, Wave 4 Decision 214).
            "study_boards": StudyBoards.exportRows(try all(StudyBoard.self), iso: iso),
            // w1-bookpage: every version of every book's outline (BookPageArchive.swift).
            "book_outline": BookOutlineArchive.exportRows(try all(BookOutlineEntry.self), iso: iso),
            // Visual Phrasing & Discourse Arcs (DiscourseArc.swift, Wave 6 Decision 214).
            "discourse_arcs": DiscourseArcs.exportRows(try all(DiscourseArc.self), iso: iso),
            // w1-inductive: words highlighted through a book (KeyWordsArchive.swift).
            MarkedWordsArchive.key: MarkedWordsArchive.exportRows(try all(MarkedWord.self), iso: iso),
            "saved_filters": all(SavedFilter.self).sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
                ["id": $0.uid, "name": $0.name, "definition": $0.definition, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt)] as [String: Any]
            },
            "drawings": [],
            // Daily study (archive 8). Review states only for notes and highlights that exist.
            "review_items": reviews.filter { live.contains($0.itemUID) }.map(reviewRow),
            "reading_log": all(ReadingEntry.self).sorted { ($0.readOn, $0.createdAt) < ($1.readOn, $1.createdAt) }.map {
                ["id": $0.uid, "resource": $0.resource, "book": $0.book, "chapter": $0.chapter, "read_on": $0.readOn,
                 "created_at": iso($0.createdAt)] as [String: Any]
            },
            "reading_plans": all(ReadingPlan.self).sorted { $0.createdAt < $1.createdAt }.map {
                ["id": $0.uid, "kind": $0.kind, "name": $0.name, "tracks": $0.tracks, "start_on": $0.startOn, "end_on": $0.endOn,
                 "created_at": iso($0.createdAt), "finished_at": iso($0.finishedAt), "removed_at": iso($0.removedAt),
                 // Its reading days (lane Plan reading days): "" every day.
                 "reading_days": $0.readingDays, "reading_days_from": $0.readingDaysFrom] as [String: Any]
            },
            // Days skipped on purpose: one row per day (the newest copy), undone ones kept as tombstones.
            "reading_plan_skips": PlanSkips.current(try all(ReadingPlanSkip.self)).sorted { $0.uid < $1.uid }.map {
                ["id": $0.uid, "plan_id": $0.planUID, "day": $0.day, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt),
                 "device": $0.device, "removed_at": iso($0.removedAt)] as [String: Any]
            },
            "memory_verses": all(MemoryVerse.self).sorted { $0.createdAt < $1.createdAt }.map {
                ["id": $0.uid, "resource": $0.resource, "book": $0.book, "chapter": $0.chapter, "start": $0.start, "end": $0.end,
                 "source_hash": $0.sourceHash, "created_at": iso($0.createdAt), "due_on": $0.dueOn, "interval_days": $0.intervalDays,
                 "ease": $0.ease, "reps": $0.reps, "lapses": $0.lapses, "last_reviewed_on": $0.lastReviewedOn ?? NSNull(),
                 "retired_at": iso($0.retiredAt)] as [String: Any]
            },
            // My words (MyWords.swift): one merged row per word, removed ones too; the web app's restore leaves it alone.
            "studied_words": MyWords.exportRows(all(StudiedWord.self)),
            "passage_links": all(PassageLink.self).sorted { $0.createdAt < $1.createdAt }.map {
                ["id": $0.uid, "resource": $0.resource, "from_book": $0.fromBook, "from_chapter": $0.fromChapter, "from_start": $0.fromStart,
                 "from_end": $0.fromEnd, "to_book": $0.toBook, "to_chapter": $0.toChapter, "to_start": $0.toStart, "to_end": $0.toEnd,
                 "note": $0.note, "created_at": iso($0.createdAt), "updated_at": iso($0.updatedAt), "deleted_at": iso($0.deletedAt)] as [String: Any]
            },
        ]
        var made = Snapshot(metadata: try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .withoutEscapingSlashes]),
                            drawings: drawings, earlier: earlierWriting, photos: photoBytes, writing: writingCapture)
        made.ownBookContents = OwnBooksArchive.contents(ownBooks)
        return made
    }

    /// The snapshot with the main actor let go between its reads (lane speed-audit-7): the writing's
    /// rows (the fetch of every piece, of every change) and their copies, in chunks, and five sections
    /// that read on their own, each followed by `pause`; then the rest of the snapshot at once, with
    /// them. Between two steps a save in any context, any change arriving from elsewhere (the store's
    /// change notice, `LeafMigrationCache.remoteChanges`), or unsaved changes in this context start it
    /// over; the body then runs in one piece right after the last check. After
    /// `tries`, with unsaved changes at the start, or with a writing file missing (the body refuses such
    /// a study before reading a byte; the steps would read the missing bytes first, a trap), it's the
    /// snapshot at once, as before. At once, his study's snapshot held the Mac 0.44–0.58 s (1.5–2 s after
    /// a gate) after every change.
    ///
    /// A journal day's own pieces (lane journal-speed) are read on a worker (`journal`, `journalPieces`), between
    /// the study's other pieces and the writing changes: the journal soon holds most of the study's pieces, and one
    /// main-actor fetch of them all held the iPad seconds after every change on a journal of five years. They draw
    /// nothing of the older ink and page writing the body reads through `rows`, so `rows` is built from the others.
    /// Read before the changes, so a change in the archive can only be newer than its pieces (an erase of a stroke
    /// not in it yet), never older (a stroke without its erase). A worker read that gives nothing back spoils the
    /// try, as a save does: the archive never takes it for a journal with no pieces.
    static func snapshotPaced(_ context: ModelContext, tries: Int = 3, chunk: Int = 1_500,
                              pause: @MainActor () async -> Void = { try? await Task.sleep(for: .milliseconds(8)) },
                              journal: @escaping @Sendable (ModelContainer, Set<String>) async -> [WritingArchive.Capture.Piece]? = {
                                  await StudyExport.journalPieces($0, lost: $1)
                              }) async throws -> Snapshot {
        struct Spoiled: Error {}
        let actions = StudyActions(context: context)
        // A study with a writing file missing reads at once, which refuses it cleanly (the data-safety review).
        if !DrawingFiles.missingPageWriting(in: context).union(DrawingFiles.missingPieces(in: context)).isEmpty {
            ReaderWork.count("snapshotAtOnce")
            return try snapshot(context)
        }
        for _ in 0..<tries {
            guard !context.hasChanges else { break }
            let saves = LeafMigrationCache.saves(for: context), remote = LeafMigrationCache.remoteChanges
            func step() async throws {
                await pause()
                try Task.checkCancellation()  // quitting: its own write takes over
                guard !context.hasChanges, LeafMigrationCache.saves(for: context) == saves,
                      LeafMigrationCache.remoteChanges == remote else { throw Spoiled() }
            }
            do {
                let lost = DrawingFiles.missingPieces(in: context)
                // (a) Every piece but a journal day's own, here, as the body's rows need them.
                let every = actions.studyWritingPieces()
                try await step()
                // (b) A journal day's own, on a worker, as values; nothing back is a spoiled try, never none.
                guard let journalPieces = await journal(context.container, lost) else {
                    ReaderWork.count("snapshotJournalUnread")
                    throw Spoiled()
                }
                // A journal day's piece on anything but its own leaf (ink on a verse's words) is left out of the rows
                // the older ink and page-writing sections draw from: the snapshot at once, which reads every piece.
                guard journalPieces.allSatisfy({ $0.placeKind == "leaf" }) else {
                    ReaderWork.count("snapshotJournalNotLeaf")
                    break
                }
                try await step()
                // (c) Only then the changes: none older than the pieces read.
                let changes = actions.fetch(WritingChange.self)
                try await step()
                let rows = StudyActions.writingRows(every: every, changes: changes, lost: lost)
                let readable = WritingArchive.readablePieces(rows)
                var capture = WritingArchive.Capture()
                for start in stride(from: 0, to: every.count, by: chunk) {
                    try await step()
                    capture.pieces += every[start..<min(start + chunk, every.count)].map { WritingArchive.capturePiece($0, readable: readable) }
                }
                capture.pieces += journalPieces
                let grouped = rows.changes.values.flatMap { $0 }
                for start in stride(from: 0, to: grouped.count, by: chunk) {
                    try await step()
                    capture.changes += grouped[start..<min(start + chunk, grouped.count)].map(WritingArchive.captureChange)
                }
                // The dearest sections, each in a step of its own, as the body would read them.
                var read = WritingRead(rows: rows, capture: capture)
                try await step()
                let inks = try context.fetch(FetchDescriptor<ScriptureInk>())
                read.inks = inks
                let inkShown: (ScriptureInk) -> Data = {
                    guard actions.hasPieces($0.uid, rows: rows) else { return $0.strokes }
                    return (try? JSONEncoder().encode(actions.drawnStrokes($0, rows: rows))) ?? $0.strokes
                }
                read.scriptureInk = ScriptureInks.exportRows(inks.filter { $0.anchor.isScripture }, strokes: inkShown)
                read.bookInk = ScriptureInks.exportRows(inks.filter { !$0.anchor.isScripture }, strokes: inkShown)["inks"] as? [[String: Any]] ?? []
                try await step()
                let writing = try context.fetch(FetchDescriptor<PageWriting>())
                read.writing = writing
                let writingShown: (PageWriting) -> Data = { actions.drawnDrawing($0, rows: rows, fromLiveStore: true) }
                read.pageWriting = PageWritings.exportRows(writing.filter { !$0.resource.contains(":") }, drawing: writingShown)
                read.bookWriting = PageWritings.exportRows(writing.filter { $0.resource.contains(":") }, drawing: writingShown)["writing"] as? [[String: Any]] ?? []
                try await step()
                read.retained = StudyRetainedContext.exportRows(try context.fetch(FetchDescriptor<HistoryEvent>()))
                try await step()
                read.prayers = try Prayers.exportRows(context)
                try await step()
                read.questions = Questions.exportRows(try context.fetch(FetchDescriptor<QuestionFlag>()))
                try await step()
                ReaderWork.count("snapshotPaced")
                return try snapshot(context, writing: read)
            } catch is Spoiled {
                ReaderWork.count("snapshotRestarted")
            }
        }
        ReaderWork.count("snapshotAtOnce")
        return try snapshot(context)
    }

    /// A journal day's own pieces as the archive captures them, read on a worker through a context of its own that
    /// only reads (nothing is inserted, saved or deleted through it, and no row leaves the worker). A store that
    /// refuses the scoped read is read whole here and the journal's taken from it. Nil when the read failed: never
    /// "no pieces". `lost`: the pieces whose file is missing, read on the main actor first.
    nonisolated static func journalPieces(_ container: ModelContainer, lost: Set<String>) async -> [WritingArchive.Capture.Piece]? {
        await WritingRule.onDeepStack {
            let reading = ModelContext(container)
            reading.autosaveEnabled = false
            let rows: [WritingPiece]
            if let scoped = try? reading.fetch(FetchDescriptor<WritingPiece>(predicate: JournalWriting.inside())) {
                rows = scoped
            } else {
                JournalWriting.readWhole()
                guard let all = try? reading.fetch(FetchDescriptor<WritingPiece>()) else { return nil }
                rows = all.filter(\.isJournalDays)
            }
            return rows.map { WritingArchive.capturePiece($0, lost: lost.contains($0.uid)) }
        }
    }

    /// Explicit exports and ops still have a synchronous path. Automatic backups finish their
    /// captured snapshot on a worker.
    static func build(_ context: ModelContext) throws -> [String: Any] {
        try snapshot(context).object()
    }

    /// Drafts as the web app's rows, leaving out any the web app's restore would refuse (an edit of
    /// a note that isn't here), so one stray draft can never stop `wol` reading the study.
    static func drafts(_ drafts: [Draft], notes: Set<String>) -> [[String: Any]] {
        drafts.filter { d in
            (d.isNewNote || d.noteUID.map(notes.contains) == true) && d.resultNoteUID.map(notes.contains) != false
        }
        .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
        .map { d in
            var row = anchorRow(d.anchor)
            if !d.isNewNote {
                for key in row.keys { row[key] = NSNull() }
            }
            row.merge(["id": d.uid, "kind": d.kind, "status": d.status, "note_id": d.noteUID ?? NSNull(),
                       "base_revision": d.baseRevision ?? NSNull(), "highlight_id": d.highlightUID ?? NSNull(), "body": d.body,
                       "notebook_id": d.notebookUID ?? NSNull(), "tags_json": d.tagsJSON, "author": d.author, "model": d.modelName,
                       "request": d.request, "sources_json": d.sourcesJSON, "created_at": iso(d.createdAt), "decided_at": iso(d.decidedAt),
                       "result_note_id": d.resultNoteUID ?? NSNull(), "result_revision": d.resultRevision ?? NSNull(),
                       "edited": d.status == "accepted" ? (d.edited ? 1 : 0) : NSNull()]) { $1 }
            return row
        }
    }

    static func data(_ context: ModelContext) throws -> Data {
        try snapshot(context).data()
    }

    /// A drawing exactly as server/drawings.py stores it (`json.dumps(..., separators=(',', ':'))`
    /// with its key order): the web app's restore checks the text, not just the meaning.
    nonisolated static func serverJSON(_ d: DrawingData) -> String {
        func number(_ v: Double) -> String { "\(v)" }
        let strokes = d.strokes.map { s in
            let points = s.points.map { "[" + $0.map(number).joined(separator: ",") + "]" }.joined(separator: ",")
            // A line style and optional audio timestamp only when present (check_drawing's key order).
            let dash = s.dash.map { #","dash":"\#($0)""# } ?? ""
            let time = s.recordedAtOffset.map { #","t":\#(number($0))"# } ?? ""
            return #"{"tool":"\#(s.tool)","color":"\#(s.color)","size":\#(number(s.size)),"points":[\#(points)]\#(dash)\#(time)}"#
        }
        // Pasted texts, only when there are some, in check_drawing's key order.
        let texts = d.texts.isEmpty ? "" : #","texts":["# + d.texts.map { t in
            var style = ""
            if t.font != "classic" { style += #","font":"\#(t.font)""# }
            if t.bold { style += #","bold":true"# }
            if t.italic { style += #","italic":true"# }
            if t.underline { style += #","underline":true"# }
            if t.strike { style += #","strike":true"# }
            if t.align != "left" { style += #","align":"\#(t.align)""# }
            if t.spacing != 1.25 { style += #","spacing":\#(number(t.spacing))"# }
            if !t.list.isEmpty { style += #","list":"\#(t.list)""# }
            if let fill = t.fill { style += #","fill":"\#(fill)""# }
            if let border = t.border { style += #","border":"\#(border)""# }
            if t.borderWidth != 0 { style += #","borderWidth":\#(number(t.borderWidth))"# }
            if t.radius != 0 { style += #","radius":\#(number(t.radius))"# }
            if t.padding != 16 { style += #","padding":\#(number(t.padding))"# }
            if t.shadow { style += #","shadow":true"# }
            if t.angle != 0 { style += #","angle":\#(number(t.angle))"# }
            if let height = t.height { style += #","height":\#(number(height))"# }
            if t.front { style += #","front":true"# }
            if t.locked { style += #","locked":true"# }
            // A photo's uid (PagePhotos.swift), last in check_drawing's order.
            if let photo = t.photo { style += #","photo":"\#(photo)""# }
            // Its crop (PhotoCrop.swift), after it, as check_drawing orders it.
            if let crop = t.crop { style += #","crop":["# + crop.map(number).joined(separator: ",") + "]" }
            return #"{"x":\#(number(t.x)),"y":\#(number(t.y)),"width":\#(number(t.width)),"size":\#(number(t.size)),"color":"\#(t.color)","text":\#(pythonString(t.text))\#(style)}"#
        }.joined(separator: ",") + "]"
        // Shapes and tapes (DrawingShapes, DrawingTape), only when there are some, in check_shape's
        // and check_tape's key order.
        func pairs(_ points: [[Double]]) -> String { points.map { "[" + $0.map(number).joined(separator: ",") + "]" }.joined(separator: ",") }
        let shapes = d.shapes.isEmpty ? "" : #","shapes":["# + d.shapes.map { s in
            let fill = s.fill.map { #","fill":"\#($0)""# } ?? ""
            return #"{"kind":"\#(s.kind)","points":[\#(pairs(s.points))],"color":"\#(s.color)","size":\#(number(s.size))\#(fill)}"#
        }.joined(separator: ",") + "]"
        let tapes = d.tapes.isEmpty ? "" : #","tapes":["# + d.tapes.map { t in
            let pattern = t.pattern.isEmpty ? "" : #","pattern":"\#(t.pattern)""#
            return #"{"color":"\#(t.color)"\#(pattern),"size":\#(number(t.size)),"points":[\#(pairs(t.points))]}"#
        }.joined(separator: ",") + "]"
        return #"{"v":1,"width":\#(d.width),"height":\#(d.height),"paper":"\#(d.paper)","strokes":[\#(strokes.joined(separator: ","))]\#(texts)\#(shapes)\#(tapes)}"#
    }

    /// A JSON string as Python's json.dumps writes it: everything outside printable ASCII escaped
    /// (\uXXXX, lowercase, a surrogate pair past U+FFFF), so the archive's drawings are byte for byte
    /// what server/drawings.py makes of them.
    nonisolated static func pythonString(_ s: String) -> String {
        var out = "\""
        for unit in s.utf16 {
            switch unit {
            case 0x22: out += "\\\""
            case 0x5c: out += "\\\\"
            case 0x0a: out += "\\n"
            case 0x0d: out += "\\r"
            case 0x09: out += "\\t"
            case 0x08: out += "\\b"
            case 0x0c: out += "\\f"
            case 0x20...0x7e: out.unicodeScalars.append(Unicode.Scalar(unit)!)
            default: out += String(format: "\\u%04x", unit)
            }
        }
        return out + "\""
    }
}

/// The study kept current as web archive v7 in Native/Archive/study.json on the Mac, which
/// `wol --native` and the MCP server's `--native` mode read (server/native.py; decision 9).
@MainActor
enum NativeArchive {
    nonisolated static var file: URL { Store.folder.appending(path: "Archive/study.json") }
    private static var generation = 0
    /// Guards atomic file writes off the main actor so a delayed background write can never overwrite
    /// a newer synchronous `write()` or newer async write.
    private nonisolated static let diskLock = NSLock()
    private nonisolated(unsafe) static var latestGeneration = 0
    static var lastStatus: [String: Any] = [:]

    struct StoreStamp: Equatable, Sendable {
        var storeMtime: TimeInterval
        var storeSize: Int64
        var walMtime: TimeInterval?
        var walSize: Int64?

        var latestDate: Date {
            Date(timeIntervalSince1970: max(storeMtime, walMtime ?? 0))
        }
    }

    nonisolated static func storeStamp(for storeURL: URL) -> StoreStamp? {
        let fm = FileManager.default
        guard let storeAttrs = try? fm.attributesOfItem(atPath: storeURL.path),
              let storeDate = storeAttrs[.modificationDate] as? Date else { return nil }
        let walAttrs = try? fm.attributesOfItem(atPath: storeURL.path + "-wal")
        let walDate = walAttrs?[.modificationDate] as? Date
        let walSize = (walAttrs?[.size] as? NSNumber)?.int64Value
        return StoreStamp(
            storeMtime: storeDate.timeIntervalSince1970,
            storeSize: (storeAttrs[.size] as? NSNumber)?.int64Value ?? 0,
            walMtime: walDate?.timeIntervalSince1970,
            walSize: walSize
        )
    }

    private nonisolated static func stampArchiveFreshness(file: URL, storeURL: URL?, capturedStamp: StoreStamp?, capturedAt: Date) {
        guard let storeURL else { return }
        let afterStamp = storeStamp(for: storeURL)
        let targetDate: Date
        if let capturedStamp, let afterStamp, afterStamp == capturedStamp {
            // No intervening save occurred while capturing/encoding: clamp archive mtime so it does not
            // outrun a save arriving right after capture, while still standing >= the captured store state.
            targetDate = max(capturedStamp.latestDate, capturedAt)
        } else if let afterStamp {
            // An intervening save modified the store or WAL during capture/encoding: backdate the archive
            // strictly behind the newer store state so a relaunch after crash always repairs the stale mirror.
            targetDate = afterStamp.latestDate.addingTimeInterval(-2)
        } else {
            return
        }
        try? FileManager.default.setAttributes([.modificationDate: targetDate], ofItemAtPath: file.path)
    }

    private static func onDiskStoreURL(for context: ModelContext, override: URL? = nil) -> URL? {
        if let override { return override }
        guard let config = context.container.configurations.first, !config.isStoredInMemoryOnly else { return nil }
        return config.url
    }

    /// Writes `data` to a sibling hidden temp file, stamps its freshness mtime BEFORE publishing
    /// atomically via POSIX `rename(2)`, and re-checks freshness once after replacement. This closes
    /// the crash window (Codex F12) where `Archive/study.json` could otherwise exist on disk with an
    /// unstamped post-write mtime and masquerade as fresh after an intervening store save.
    nonisolated static func writeAtomically(_ data: Data, to file: URL, storeURL: URL?, capturedStamp: StoreStamp?, capturedAt: Date) throws {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appending(path: ".\(file.lastPathComponent).\(UUID().uuidString.lowercased()).tmp")
        var published = false
        defer {
            if !published { try? fm.removeItem(at: tmp) }
        }
        try data.write(to: tmp, options: [])
        stampArchiveFreshness(file: tmp, storeURL: storeURL, capturedStamp: capturedStamp, capturedAt: capturedAt)
        guard Darwin.rename(tmp.path, file.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        published = true
        stampArchiveFreshness(file: file, storeURL: storeURL, capturedStamp: capturedStamp, capturedAt: capturedAt)
    }

    /// Replaces the archive only with a whole export; if the study can't be read in full, the last
    /// good archive stays as it was.
    static func write(_ context: ModelContext, to file: URL = NativeArchive.file, storeURL: URL? = nil) {
        let revision = UUID().uuidString.lowercased()
        lastStatus = PrayerArchiveStatus.record("pending", revision: revision, beside: file)
        generation += 1  // A delayed automatic export must not replace this newer ops result.
        let current = generation
        let resolvedStore = onDiskStoreURL(for: context, override: storeURL)
        let capturedStamp = resolvedStore.flatMap(storeStamp(for:))
        let capturedAt = Date.now
        do {
            let data = try StudyExport.data(context)
            try diskLock.withLock {
                latestGeneration = current
                try writeAtomically(data, to: file, storeURL: resolvedStore, capturedStamp: capturedStamp, capturedAt: capturedAt)
            }
            lastStatus = PrayerArchiveStatus.record("ready", revision: revision, beside: file)
        } catch {
            lastStatus = PrayerArchiveStatus.record("failed", revision: revision, beside: file)
            Store.log.error("Archive not written, the last one kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The automatic mirror, without decoding all drawings or writing to disk on the main actor.
    /// The commit is ordered by generation under `diskLock`, so an older worker never replaces a
    /// newer synchronous ops export.
    /// `paced`: the snapshot lets the main actor go between its reads (`snapshotPaced`), for the write
    /// after a change (`keepArchiveSoon`); the others read at once.
    static func writeAsynchronously(_ context: ModelContext, to file: URL = NativeArchive.file, alsoBackup: URL? = nil, paced: Bool = false,
                                    storeURL: URL? = nil,
                                    encode: @escaping @Sendable (StudyExport.Snapshot) throws -> Data = { try $0.data() }) async {
        generation += 1
        let expected = generation
        diskLock.withLock { if expected > latestGeneration { latestGeneration = expected } }
        let revision = UUID().uuidString.lowercased()
        lastStatus = PrayerArchiveStatus.record("pending", revision: revision, beside: file)
        let resolvedStore = onDiskStoreURL(for: context, override: storeURL)
        let capturedStamp = resolvedStore.flatMap(storeStamp(for:))
        let capturedAt = Date.now
        do {
            let snapshot = paced ? try await StudyExport.snapshotPaced(context) : try StudyExport.snapshot(context)
            guard generation == expected else { return }  // a newer write (an op's) came while it was read
            // Own books' files not yet beside the archive or today's backup: read once, written on the worker.
            let sidecars = OwnBooksArchive.missingSidecars(context, beside: [file.deletingLastPathComponent()]
                + (alsoBackup.map { [$0.deletingLastPathComponent()] } ?? []))
            let wrote = try await Task.detached(priority: .utility) { () throws -> Bool in
                let data = try encode(snapshot)
                try Task.checkCancellation()
                let committed: Bool = try NativeArchive.diskLock.withLock {
                    guard NativeArchive.latestGeneration == expected else { return false }
                    try NativeArchive.writeAtomically(data, to: file, storeURL: resolvedStore, capturedStamp: capturedStamp, capturedAt: capturedAt)
                    return true
                }
                guard committed else { return false }
                OwnBooksArchive.writeSidecars(sidecars)
                // Today's daily copy from the same bytes (Backups.todaysCopy), written and pruned off the main actor.
                if let alsoBackup {
                    try? FileManager.default.createDirectory(at: alsoBackup.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if !FileManager.default.fileExists(atPath: alsoBackup.path) { try? data.write(to: alsoBackup, options: .atomic) }
                    Backups.prune(alsoBackup.deletingLastPathComponent())
                }
                return true
            }.value
            guard wrote, !Task.isCancelled, generation == expected else { return }
            lastStatus = PrayerArchiveStatus.record("ready", revision: revision, beside: file)
        } catch is CancellationError {
            return  // quitting: `write` took over, as a cancelled encode always did
        } catch {
            guard generation == expected else { return }
            lastStatus = PrayerArchiveStatus.record("failed", revision: revision, beside: file)
            Store.log.error("Archive not written, the last one kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// True when the on-disk archive is already at least as recent as `storeURL` and its WAL.
    nonisolated static func isFresh(storeURL: URL, file: URL = NativeArchive.file) -> Bool {
        guard let archAttrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let archDate = archAttrs[.modificationDate] as? Date,
              ((archAttrs[.size] as? NSNumber)?.int64Value ?? 0) > 0,
              let stamp = storeStamp(for: storeURL) else {
            return false
        }
        return archDate >= stamp.latestDate
    }

    /// True when the on-disk archive is already at least as recent as `Study.store` and its WAL.
    /// Never skips for in-memory, dirty, or non-production test contexts.
    static func isFresh(for context: ModelContext, file: URL = NativeArchive.file) -> Bool {
        let storeURL = Store.folder.appending(path: "Study.store")
        guard !context.hasChanges,
              let config = context.container.configurations.first,
              !config.isStoredInMemoryOnly,
              config.url.standardizedFileURL == storeURL.standardizedFileURL else { return false }
        return isFresh(storeURL: storeURL, file: file)
    }

    private static var scheduled: [ObjectIdentifier: Task<Void, Never>] = [:]
    @discardableResult
    static func schedule(_ context: ModelContext) -> Task<Void, Never> {
        let key = ObjectIdentifier(context)
        if let existing = scheduled[key] { return existing }
        let task = Task { @MainActor in
            // Coalesce callers in the same burst before doing any main-actor capture.
            await Task.yield()
            if !isFresh(for: context) {
                await writeAsynchronously(context, paced: true)
            }
            scheduled.removeValue(forKey: key)
        }
        scheduled[key] = task
        return task
    }
}

/// Daily copies of the study, 30 daily and 12 monthly, as in the task tracker (decision 10). Kept in the
/// native folder for now; iCloud Drive once sync is on.
@MainActor
enum Backups {
    nonisolated static var folder: URL { Store.folder.appending(path: "Backups", directoryHint: .isDirectory) }
    private static var pending: [URL: Task<Void, Never>] = [:]

    /// Today's copy, where it would go, when it isn't there yet: the Mac's archive write makes it from
    /// the same snapshot (lane speed-audit: a day's first copy was a second snapshot of the study on the
    /// main actor, 11 s on his study under load), so the daily check then finds it made.
    static func todaysCopy(now: Date = .now, folder: URL = Backups.folder) -> URL? {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        let target = folder.appending(path: "study-\(day.string(from: now)).json")
        return FileManager.default.fileExists(atPath: target.path) ? nil : target
    }

    /// Automatic launch backups: take a consistent, immutable snapshot on the main actor,
    /// then validate/serialize drawings and write it on a worker. The date is captured once.
    @discardableResult
    static func scheduleIfDue(_ context: ModelContext, now: Date = .now, folder: URL = Backups.folder,
                              encode: @escaping @Sendable (StudyExport.Snapshot) throws -> Data = { try $0.data() }) -> Task<Void, Never>? {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        let target = folder.appending(path: "study-\(day.string(from: now)).json")
        guard !FileManager.default.fileExists(atPath: target.path), pending[target] == nil,
              hasStudy(context) else { return nil }
        let task = Task { @MainActor in
            defer { pending[target] = nil }
            do {
                // In pieces, as the archive reads it: the daily copy's read held the main thread up to 2 s (lane speed-audit-16).
                let snapshot = try await StudyExport.snapshotPaced(context)
                // Own books' files beside the backups, the first time each is backed up (lane own-books).
                let sidecars = OwnBooksArchive.missingSidecars(context, beside: [folder])
                try await Task.detached(priority: .utility) {
                    let data = try encode(snapshot)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    OwnBooksArchive.writeSidecars(sidecars)
                    if !FileManager.default.fileExists(atPath: target.path) {
                        try data.write(to: target, options: .atomic)
                    }
                    prune(folder, now: now)
                }.value
            } catch {
                Store.log.error("Backup not written, earlier copies kept: \(error.localizedDescription, privacy: .public)")
            }
        }
        pending[target] = task
        return task
    }

    static func runIfDue(_ context: ModelContext, now: Date = .now, folder: URL = Backups.folder) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        let target = folder.appending(path: "study-\(day.string(from: now)).json")
        if !fm.fileExists(atPath: target.path), hasStudy(context), let data = try? StudyExport.data(context) {
            OwnBooksArchive.writeSidecars(OwnBooksArchive.missingSidecars(context, beside: [folder]))
            try? data.write(to: target, options: .atomic)
        }
        prune(folder, now: now)
    }

    /// A study containing only standalone prayers or person prayer events still needs a backup.
    static func hasStudy(_ context: ModelContext) -> Bool {
        func count<T: PersistentModel>(_ type: T.Type) -> Int { (try? context.fetchCount(FetchDescriptor<T>())) ?? 0 }
        return count(Note.self) > 0 || count(QuestionFlag.self) > 0 || count(PrayerDetails.self) > 0
            || count(PrayerEvent.self) > 0 || count(PrayerHand.self) > 0 || count(PrayerUpdate.self) > 0
            || count(PrayerRevision.self) > 0 || count(PrayerImportItem.self) > 0 || count(PrayerSettings.self) > 0
            || count(PrayerWritingDraft.self) > 0 || count(PrayerPersonCard.self) > 0 || count(PrayerNamedView.self) > 0
            || count(PrayerSharedReading.self) > 0 || count(PrayerDisclosureBoundary.self) > 0 || count(PrayerReminderPolicy.self) > 0
            || count(ClippingCollection.self) > 0 || count(Clipping.self) > 0 || count(ClippingCommentRevision.self) > 0
            || count(CommentaryRead.self) > 0 || count(CommentaryOrder.self) > 0
            || count(ManuscriptRevision.self) > 0 || count(SermonPrep.self) > 0  // w1-writing
            || count(Mark.self) > 0 || count(LessonWriting.self) > 0 || count(BookOutlineEntry.self) > 0  // w1-wave review
            || count(MarkedWord.self) > 0 || count(TopicStudy.self) > 0
    }

    /// Keeps the newest 30 days, and the last copy of each of the 12 months before them.
    nonisolated static func prune(_ folder: URL, now: Date = .now) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix("study-") && $0.hasSuffix(".json") }.sorted(by: >)
        var keep = Set(names.prefix(30))
        var months = Set<String>()
        for name in names.dropFirst(30) {
            let month = String(name.dropFirst(6).prefix(7))
            if months.count < 12, !months.contains(month) {
                months.insert(month)
                keep.insert(name)
            }
        }
        for name in names where !keep.contains(name) { try? fm.removeItem(at: folder.appending(path: name)) }
        // Own books' files that no kept copy names any more (lane own-books).
        OwnBooksArchive.pruneSidecars(inBackups: folder)
    }
}
