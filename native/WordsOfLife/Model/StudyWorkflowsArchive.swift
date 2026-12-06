import Foundation
import SwiftData

extension StudyWorkflows {
    static func stepRows(_ steps: [StudyMethodStep]) -> [[String: Any]] {
        steps.map { s in ["id": s.id, "title": s.title, "instruction": s.instruction, "opens": s.opens ?? NSNull()] }
    }
    static func readSteps(_ value: Any?) throws -> [StudyMethodStep] { try readSteps(value, strict: true) }
    /// `strict: false` for an archive's rows (a newer device's tools read; w1-studies).
    static func readSteps(_ value: Any?, strict: Bool) throws -> [StudyMethodStep] {
        guard let rows = value as? [[String: Any]] else { throw StudyActions.Problem.message("Steps must be a list") }
        let steps = try rows.map { r -> StudyMethodStep in
            guard let id = r["id"] as? String, let title = r["title"] as? String, let instruction = r["instruction"] as? String,
                  r["opens"] == nil || r["opens"] is NSNull || r["opens"] is String else { throw StudyActions.Problem.message("A step cannot be read") }
            return StudyMethodStep(id: id, title: title, instruction: instruction, opens: r["opens"] as? String)
        }
        return try checkedSteps(steps, strict: strict)
    }
    @MainActor static func exportRows(_ context: ModelContext) throws -> [String: Any] {
        let methods = try latest(context.fetch(FetchDescriptor<StudyMethod>()), id: \.uid, updated: \.updatedAt).sorted { $0.uid < $1.uid }
        let runs = try latest(context.fetch(FetchDescriptor<StudyRun>()), id: \.uid, updated: \.updatedAt).sorted { $0.uid < $1.uid }
        let records = try context.fetch(FetchDescriptor<StudyRunAnswer>())
        let answers = Dictionary(grouping: records, by: \.uid).values.compactMap(reconciledAnswer).sorted { $0.uid < $1.uid }
        return ["version": 1, "methods": try methods.map { m -> [String: Any] in
            let steps = try checkedSteps(m.steps, strict: false)
            return ["id": m.uid, "title": m.title, "summary": m.summary, "steps": stepRows(steps), "built_in_id": m.builtInID ?? NSNull(),
                    "created_at": StudyExport.iso(m.createdAt), "updated_at": StudyExport.iso(m.updatedAt), "deleted_at": StudyExport.iso(m.deletedAt)]
        }, "runs": try runs.map { r -> [String: Any] in
            guard let anchor = r.anchor else { throw StudyActions.Problem.message("A study run's passage cannot be exported") }
            let steps = try checkedSteps(r.steps, strict: false)
            return ["id": r.uid, "method_id": r.methodUID ?? NSNull(), "built_in_id": r.builtInID ?? NSNull(), "title": r.title,
                    "steps": stepRows(steps), "anchor": StudyExport.anchorRow(anchor), "sermon_id": r.sermonUID ?? NSNull(),
                    "current_step_id": r.currentStepID, "status": r.status, "started_at": StudyExport.iso(r.startedAt),
                    "updated_at": StudyExport.iso(r.updatedAt), "completed_at": StudyExport.iso(r.completedAt), "deleted_at": StudyExport.iso(r.deletedAt),
                    "topic_study_id": r.topicStudyUID.isEmpty ? NSNull() as Any : r.topicStudyUID as Any]
        }, "answers": answers.map { a -> [String: Any] in
            ["id": a.uid, "run_id": a.runUID, "step_id": a.stepID, "note_id": a.noteUID ?? NSNull(), "skipped": a.skipped,
             "updated_at": StudyExport.iso(a.updatedAt), "deleted_at": StudyExport.iso(a.deletedAt)]
        }]
    }
    @MainActor static func importRows(_ section: [String: Any], context: ModelContext, library: Library? = nil) throws -> Int {
        if section.isEmpty { return 0 }
        guard section["version"] as? Int == 1, let methods = section["methods"] as? [[String: Any]],
              let runs = section["runs"] as? [[String: Any]], let answers = section["answers"] as? [[String: Any]] else {
            throw StudyActions.Problem.message("The study workflows section cannot be read")
        }
        func text(_ r: [String: Any], _ key: String) throws -> String {
            guard let v = r[key] as? String, !v.isEmpty else { throw StudyActions.Problem.message("A workflow needs its \(key)") }; return v
        }
        var haveM = Set(try context.fetch(FetchDescriptor<StudyMethod>()).map(\.uid))
        var haveR = Set(try context.fetch(FetchDescriptor<StudyRun>()).map(\.uid))
        var haveA = Set(try context.fetch(FetchDescriptor<StudyRunAnswer>()).map(\.uid))
        var count = 0
        for r in methods {
            let uid = try text(r, "id"), steps = try readSteps(r["steps"], strict: false), title = try text(r, "title")
            if haveM.contains(uid) { continue }
            let m = StudyMethod(uid: uid, title: title, summary: r["summary"] as? String ?? "", steps: steps, builtInID: r["built_in_id"] as? String)
            m.createdAt = WebImport.date(r["created_at"]) ?? .now; m.updatedAt = WebImport.date(r["updated_at"]) ?? m.createdAt
            m.deletedAt = WebImport.date(r["deleted_at"]); context.insert(m); haveM.insert(uid); count += 1
        }
        for r in runs {
            let uid = try text(r, "id"), steps = try readSteps(r["steps"], strict: false), current = try text(r, "current_step_id"), status = try text(r, "status")
            guard steps.contains(where: { $0.id == current }), ["active", "done"].contains(status),
                  let row = r["anchor"] as? [String: Any], let anchor = WebImport.anchor(row),
                  anchor.resource == StudyBible.id || anchor.isSermonPage, anchor.isSermonPage || (anchor.start >= 1 && anchor.end >= anchor.start) else {
                throw StudyActions.Problem.message("A study run's step or passage cannot be read")
            }
            let exact = try checkedAnchor(anchor, library: library)
            if haveR.contains(uid) { continue }
            let method = StudyMethodChoice(id: r["method_id"] as? String ?? "", title: "", summary: "", steps: steps,
                                           builtInID: r["built_in_id"] as? String, recordUID: r["method_id"] as? String)
            let run = StudyRun(uid: uid, method: method, title: try text(r, "title"), anchor: exact, sermonUID: r["sermon_id"] as? String)
            run.currentStepID = current; run.status = status; run.startedAt = WebImport.date(r["started_at"]) ?? .now
            run.updatedAt = WebImport.date(r["updated_at"]) ?? run.startedAt; run.completedAt = WebImport.date(r["completed_at"])
            run.deletedAt = WebImport.date(r["deleted_at"])
            // Older archives have no link: found by its title then (StudyRoleHooks.topicStudy).
            run.topicStudyUID = r["topic_study_id"] as? String ?? ""
            context.insert(run); haveR.insert(uid); count += 1
        }
        let actions = StudyActions(context: context)
        for r in answers {
            let uid = try text(r, "id"), runID = try text(r, "run_id"), step = try text(r, "step_id")
            guard uid == runID + "/" + step, let run = actions.workflowRun(runID), run.steps.contains(where: { $0.id == step }),
                  let skipped = r["skipped"] as? Bool else { throw StudyActions.Problem.message("A study answer cannot be read") }
            if let noteID = r["note_id"] as? String, let note = actions.note(noteID), note.anchor != run.anchor {
                throw StudyActions.Problem.message("A workflow answer note belongs to another passage or sermon")
            }
            if haveA.contains(uid) { continue }
            let answer = StudyRunAnswer(runUID: runID, stepID: step); answer.noteUID = r["note_id"] as? String; answer.skipped = skipped
            // Records can arrive before their note through sync; keep its UID, never create a replacement.
            answer.updatedAt = WebImport.date(r["updated_at"]) ?? .now; answer.deletedAt = WebImport.date(r["deleted_at"])
            context.insert(answer); haveA.insert(uid); count += 1
        }
        return count
    }
}
