import Foundation
import SwiftData

// Sermon preparations in the archive (lane w1-writing): the section `sermon_prep`, which the web
// app's restore passes over and `wol preps` reads (server/writing.py). Import adds what's missing by
// uid; it never replaces writing or a Trash state already here.

extension SermonPreps {
    static func passageRow(_ p: PassageRef?) -> Any {
        guard let p else { return NSNull() }
        return ["book": p.book, "chapter": p.chapter, "verse": p.verse ?? NSNull(), "end_chapter": p.endChapter ?? NSNull(),
                "end_verse": p.endVerse ?? NSNull(), "label": p.formatted] as [String: Any]
    }
    static func readPassage(_ value: Any?) throws -> PassageRef? {
        guard let row = value as? [String: Any] else { return nil }
        guard let book = row["book"] as? String, !book.isEmpty, let chapter = row["chapter"] as? Int, chapter > 0 else {
            throw StudyActions.Problem.message("A preparation's passage cannot be read")
        }
        return PassageRef(book: book, chapter: chapter, verse: row["verse"] as? Int, endChapter: row["end_chapter"] as? Int, endVerse: row["end_verse"] as? Int)
    }

    @MainActor static func exportRows(_ context: ModelContext) throws -> [String: Any] {
        let preps = resolved(try context.fetch(FetchDescriptor<SermonPrep>())).archiveOrdered(at: \.createdAt, uid: \.uid)
        let revisions = History.unique(try context.fetch(FetchDescriptor<SermonPrepRevision>()), id: \.uid)
            .archiveOrdered(at: \.createdAt, uid: \.uid)
        return ["version": 1, "preps": preps.map { p -> [String: Any] in
            ["id": p.uid, "title": p.title, "display_title": p.displayTitle, "passage": passageRow(p.passage), "target_minutes": p.targetMinutes,
             "links": p.links.map { ["note_id": $0.note, "step": $0.step] }, "manuscript_id": manuscriptUID(p.uid),
             "created_at": StudyExport.iso(p.createdAt), "updated_at": StudyExport.iso(p.updatedAt), "deleted_at": StudyExport.iso(p.deletedAt),
             "state_version": p.effectiveStateVersion, "state_changed_at": StudyExport.iso(p.stateChangedAt), "state_change_id": p.stateChangeUID]
        }, "revisions": revisions.map { r -> [String: Any] in
            ["id": r.uid, "prep_id": r.prepUID, "step": r.step, "parent_id": r.parentUID ?? NSNull(), "merges": r.mergedUIDs,
             "text": r.text, "created_at": StudyExport.iso(r.createdAt), "device": r.device, "author": r.author, "model": r.modelName, "request": r.request]
        }]
    }

    @MainActor static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        if section.isEmpty { return 0 }
        guard section["version"] as? Int == 1, let rows = section["preps"] as? [[String: Any]],
              let revisions = section["revisions"] as? [[String: Any]] else { throw StudyActions.Problem.message("The sermon preparation section cannot be read") }
        func text(_ r: [String: Any], _ key: String) throws -> String {
            guard let v = r[key] as? String, !v.isEmpty else { throw StudyActions.Problem.message("A preparation needs its \(key)") }; return v
        }
        let ids = Set(try rows.map { try text($0, "id") })
        var parsed: [SermonPrepRevision] = []
        for r in revisions {
            let uid = try text(r, "id"), owner = try text(r, "prep_id"), step = try text(r, "step")
            guard ids.contains(owner), SermonPrepField(rawValue: step) != nil, let body = r["text"] as? String, body.count <= maxCharacters else {
                throw StudyActions.Problem.message("A preparation's version cannot be read")
            }
            let rev = SermonPrepRevision(uid: uid, prepUID: owner, step: step, parentUID: r["parent_id"] as? String, text: body,
                                         createdAt: WebImport.date(r["created_at"]) ?? .now, merges: r["merges"] as? [String] ?? [],
                                         device: r["device"] as? String ?? "")
            rev.author = r["author"] as? String ?? ""; rev.modelName = r["model"] as? String ?? ""; rev.request = r["request"] as? String ?? ""
            parsed.append(rev)
        }
        var haveP = Set(try context.fetch(FetchDescriptor<SermonPrep>()).map(\.uid))
        var haveR = Set(try context.fetch(FetchDescriptor<SermonPrepRevision>()).map(\.uid))
        var count = 0
        for r in rows {
            let uid = try text(r, "id")
            let passage = try readPassage(r["passage"])
            guard !haveP.contains(uid) else { continue }
            let p = SermonPrep(uid: uid, passage: passage, title: try title(r["title"] as? String ?? ""), createdAt: WebImport.date(r["created_at"]) ?? .now)
            p.targetMinutes = max(0, min(600, r["target_minutes"] as? Int ?? 0))
            let links = (r["links"] as? [[String: Any]] ?? []).compactMap { l -> SermonPrepLink? in
                guard let note = l["note_id"] as? String, let step = l["step"] as? String, !note.isEmpty else { return nil }
                return SermonPrepLink(note: note, step: step)
            }
            p.linkedNotesJSON = encode(links)
            p.updatedAt = WebImport.date(r["updated_at"]) ?? p.createdAt
            p.deletedAt = WebImport.date(r["deleted_at"])
            p.stateVersion = r["state_version"] as? Int ?? 0
            p.stateChangedAt = WebImport.date(r["state_changed_at"])
            p.stateChangeUID = r["state_change_id"] as? String ?? ""
            context.insert(p); haveP.insert(uid); count += 1
        }
        for rev in parsed where !haveR.contains(rev.uid) { context.insert(rev); haveR.insert(rev.uid); count += 1 }
        return count
    }
}
