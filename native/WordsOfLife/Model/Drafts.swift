import Foundation
import SwiftData

/// Drafts from Claude (docs/native-plan.md, decision 19). `wol` and the MCP tools check a proposal
/// against a copy of this study (server/native.py) and write it to Native/Inbox/<id>.json as the
/// web app's `drafts` row; the Mac app takes it in, removes the file, and keeps the draft in the
/// study, where it waits under Drafts until accepted, edited and accepted, or dismissed.
@MainActor
enum DraftInbox {
    nonisolated static var folder: URL { Store.folder.appending(path: "Inbox", directoryHint: .isDirectory) }

    struct Report: Equatable {
        var taken = 0
        /// File name and reason for each proposal that couldn't be taken (moved to Inbox/Refused).
        var refused: [String] = []
    }

    /// Takes in every waiting proposal. `beforeRemoving` runs once the drafts are saved and before
    /// their files go, so the archive `wol` reads has them by then.
    static func take(from folder: URL = DraftInbox.folder, context: ModelContext, library: Library,
                     beforeRemoving: () -> Void = {}) -> Report {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return Report() }
        let actions = StudyActions(context: context)
        var report = Report()
        var done: [URL] = []
        var refused: [(URL, String)] = []
        for file in files {
            do {
                guard let data = ClaudeOps.checkedRegularFile(file),
                      let row = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw StudyActions.Problem.message("Not a draft")
                }
                if let uid = row["id"] as? String, actions.draft(uid) != nil {
                    done.append(file)  // taken already (the app stopped before removing the file)
                    continue
                }
                let draft = try actions.checkedDraft(row, library: library)
                context.insert(draft)
                actions.log("draft-received", draft.uid, draft.isNewNote ? draft.anchor.reference : "edit")
                done.append(file)
                report.taken += 1
            } catch {
                refused.append((file, error.localizedDescription))
            }
        }
        for (file, reason) in refused {
            actions.log("draft-refused", file.deletingPathExtension().lastPathComponent, reason)
            report.refused.append("\(file.lastPathComponent): \(reason)")
        }
        try? context.save()
        beforeRemoving()
        for file in done { try? fm.removeItem(at: file) }
        if !refused.isEmpty {
            let aside = folder.appending(path: "Refused", directoryHint: .isDirectory)
            try? fm.createDirectory(at: aside, withIntermediateDirectories: true)
            for (file, reason) in refused {
                let target = aside.appending(path: file.lastPathComponent)
                try? fm.removeItem(at: target)
                try? fm.moveItem(at: file, to: target)
                try? Data((reason + "\n").utf8).write(to: target.appendingPathExtension("txt"))
            }
        }
        return report
    }
}

extension StudyActions {
    func draft(_ uid: String) -> Draft? { fetch(Draft.self, #Predicate { $0.uid == uid }).first }

    /// Newest first.
    func drafts() -> [Draft] { fetch(Draft.self).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) } }

    /// A draft row checked for its text and place. Incoming proposals require provenance;
    /// archives retain the saved provenance, including empty defaults from an older draft.
    func checkedDraft(_ row: [String: Any], library: Library, fromArchive: Bool = false) throws -> Draft {
        func text(_ key: String) -> String { (row[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func provenance(_ key: String) -> String { fromArchive ? row[key] as? String ?? "" : text(key) }
        guard let uid = row["id"] as? String, !uid.isEmpty, uid.count <= 100 else { throw Problem.message("The draft has no ID") }
        let kind = row["kind"] as? String ?? ""
        guard ["new-note", "note-edit"].contains(kind) else { throw Problem.message("Unknown kind of draft") }
        let status = row["status"] as? String ?? "pending"
        guard ["pending", "accepted", "dismissed"].contains(status) else { throw Problem.message("Unknown draft status") }
        let body = text("body")
        guard !body.isEmpty, body.count <= 100_000 else { throw Problem.message("Write a draft between 1 and 100,000 characters") }
        let author = provenance("author"), modelName = provenance("model"), request = provenance("request")
        guard author.count <= 60, modelName.count <= 100, request.count <= 2000,
              fromArchive || (!author.isEmpty && !modelName.isEmpty && !request.isEmpty) else {
            throw Problem.message("A draft names its author, model and request")
        }
        for id in DrawingFormat.references(in: body) where fetch(Drawing.self, #Predicate { $0.uid == id }).isEmpty {
            throw Problem.message("The draft refers to a drawing that isn't in this study")
        }
        let draft = Draft(uid: uid, kind: kind)
        if kind == "new-note" {
            guard let given = WebImport.anchor(row), given.endChapter == nil else { throw Problem.message("A proposal needs one chapter or no passage yet") }
            if given.isNoPassage {
                guard !given.resource.hasSuffix(":"), given == Anchor.noPassage(String(given.resource.dropFirst("thought:".count))) else { throw Problem.message("The note's capture place is incomplete") }
                draft.anchor = given
            } else {
                guard let chapter = library.chapter(given.book, given.chapter), chapter.sha256 == given.sourceHash,
                      let exact = try? Self.anchor(in: chapter, start: given.start, end: given.end,
                                                   startOffset: given.startOffset, endOffset: given.endOffset, resource: given.resource),
                      exact.quote == given.quote else { throw Problem.message("Its words aren't in this Mac's \(StudyBible.id) as quoted") }
                draft.anchor = exact
            }
            draft.highlightUID = row["highlight_id"] as? String
            draft.notebookUID = row["notebook_id"] as? String
            let tags = (row["tags_json"] as? String).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
            draft.tagsJSON = String(data: (try? JSONEncoder().encode(Array(tags.prefix(20)))) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        } else {
            guard let noteUID = row["note_id"] as? String, note(noteUID) != nil else {
                throw Problem.message("The note it changes isn't in this study")
            }
            draft.noteUID = noteUID
            if let base = row["base_revision"] as? String {
                guard revisions(of: noteUID).contains(where: { $0.uid == base }) else {
                    throw Problem.message("The revision it was written from isn't this note's")
                }
                draft.baseRevision = base
            }
        }
        let sources = (row["sources_json"] as? String).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
        draft.sourcesJSON = String(data: (try? JSONEncoder().encode(Array(sources.prefix(50)))) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        draft.status = status
        draft.body = body
        draft.author = author
        draft.modelName = modelName
        draft.request = request
        draft.createdAt = WebImport.date(row["created_at"]) ?? .now
        draft.decidedAt = WebImport.date(row["decided_at"])
        draft.resultNoteUID = row["result_note_id"] as? String
        draft.resultRevision = row["result_revision"] as? String
        draft.edited = (row["edited"] as? Int ?? 0) != 0
        return draft
    }

    /// Accepts a draft as it is (`body` nil), or with the author's changes. A one-click accept of an
    /// edit names the revision the reviewer was looking at (`reviewed`), and is refused if the note
    /// changed since, as the web app's is.
    @discardableResult
    func accept(_ draft: Draft, body: String? = nil, reviewed: String? = nil, from base: NoteRevision? = nil,
                resolving: [String] = []) throws -> NoteRevision {
        try requireHistoryNow()

        guard draft.status == "pending" else { throw Problem.message("This draft was already accepted or dismissed") }
        let words = (body ?? draft.body).trimmingCharacters(in: .whitespacesAndNewlines)
        let revision: NoteRevision
        if draft.isNewNote {
            // A notebook removed since the draft was written: accept it unfiled.
            let notebook = draft.notebookUID.flatMap { id in fetch(Notebook.self, #Predicate { $0.uid == id }).first }
            let note = try newNote(draft.anchor, body: words, highlightUID: draft.highlightUID,
                                   notebookUID: notebook?.deletedAt == nil ? notebook?.uid : nil, tags: draft.tags, draftUID: draft.uid)
            guard let first = current(note) else { throw Problem.message("The note wasn't saved") }
            revision = first
        } else {
            guard let uid = draft.noteUID, let note = note(uid) else { throw Problem.message("The note this draft changes is gone") }
            guard note.deletedAt == nil else { throw Problem.message("The note is in Trash. Restore it to accept this edit.") }
            let now = current(note)
            if body == nil {
                if let reviewed, reviewed != now?.uid {
                    throw Problem.message("This note changed while you were reviewing. Look at the draft again before accepting it.")
                }
                if now?.body.trimmingCharacters(in: .whitespacesAndNewlines) == words {
                    throw Problem.message("Your note already says exactly this. Dismiss the draft instead.")
                }
            }
            revision = try edit(note, from: base ?? now, body: words, resolving: resolving, draftUID: draft.uid)
        }
        draft.status = "accepted"
        draft.decidedAt = .now
        draft.resultNoteUID = revision.noteUID
        draft.resultRevision = revision.uid
        draft.edited = words != draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        log("draft-accepted", draft.uid, draft.edited ? "edited" : "")
        try context.save()
        return revision
    }

    /// Dismissing keeps the draft (under Earlier drafts), so it can go back to review.
    func dismiss(_ draft: Draft, restore: Bool = false) throws {
        try requireHistoryNow()

        guard draft.status == (restore ? "dismissed" : "pending") else {
            throw Problem.message("This draft can't be " + (restore ? "restored" : "dismissed"))
        }
        draft.status = restore ? "pending" : "dismissed"
        draft.decidedAt = restore ? nil : .now
        log(restore ? "draft-restored" : "draft-dismissed", draft.uid)
        try context.save()
    }
}

/// Word-level differences between a note and a proposed version of it (a port of src/diff.ts).
enum WordDiff {
    enum Kind { case same, added, removed }
    struct Part: Equatable {
        var kind: Kind
        var text: String
    }

    /// Runs of spaces and runs of other characters, as `/\s+|\S+/g`.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var space: Bool?
        for ch in text {
            let isSpace = ch.isWhitespace
            if space != nil && space != isSpace {
                out.append(current)
                current = ""
            }
            current.append(ch)
            space = isSpace
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Nil when the texts are too long to compare quickly; the caller then shows both in full.
    static func parts(_ before: String, _ after: String, limit: Int = 2_000_000) -> [Part]? {
        let a = tokens(before), b = tokens(after)
        guard a.count * b.count <= limit else { return nil }
        // lcs[i][j]: the longest common run of tokens in a[i...] and b[j...].
        var lcs = Array(repeating: [Int32](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var parts: [Part] = []
        func push(_ kind: Kind, _ text: String) {
            if parts.last?.kind == kind { parts[parts.count - 1].text += text } else { parts.append(Part(kind: kind, text: text)) }
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count && j < b.count && a[i] == b[j] {
                push(.same, a[i]); i += 1; j += 1
            } else if j >= b.count || (i < a.count && lcs[i + 1][j] >= lcs[i][j + 1]) {
                push(.removed, a[i]); i += 1
            } else {
                push(.added, b[j]); j += 1
            }
        }
        return parts
    }
}
