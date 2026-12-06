import Foundation

extension ClaudeOps {
    static let studyWorkflowOpNames: Set<String> = ["studyMethod", "studyRun", "trashSermon", "restoreSermon"]
    private struct WorkflowMethodValue: Codable { var choice: StudyMethodChoice; var removed: Bool }
    private struct WorkflowRunValue: Codable {
        var uid: String; var method: StudyMethodChoice; var anchor: Anchor; var sermonUID: String?
        var current: String; var status: String; var removed: Bool
    }
    /// The existing plan's string storage holds value snapshots, never managed objects or writes.
    /// Later workflow ops therefore validate against earlier ones in this same file.
    func checkStudyWorkflowOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func text(_ key: String) -> String? {
            (op[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        func required(_ key: String) throws -> String {
            guard let t = text(key) else { throw Problem.message("Give \(key) for \(name)") }; return t
        }
        func step(_ detail: String, _ work: @escaping () throws -> [String: String]) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: {
                Outcome(index: index, op: name, status: "did", detail: detail, made: try work())
            })
        }
        func ref(_ kind: String, _ raw: String) -> String { plan.made["workflow.\(kind).alias.\(raw)"] ?? raw }
        func alias(_ kind: String, _ uid: String) throws {
            if let a = text("as") {
                let key = "workflow.\(kind).alias.@" + a
                guard plan.made[key] == nil else { throw Problem.message("That workflow alias is already used") }
                plan.made[key] = uid
            }
        }
        func method(_ raw: String) throws -> WorkflowMethodValue {
            let id = ref("method", raw)
            if let saved = plan.made["workflow.method." + id], let value: WorkflowMethodValue = StudyWorkflows.decode(saved) { return value }
            if let choice = actions.workflowMethod(id) { return .init(choice: choice, removed: false) }
            if let m = actions.workflowMethodRecords().first(where: { $0.uid == id }) {
                return .init(choice: .init(id: m.uid, title: m.title, summary: m.summary, steps: m.steps, builtInID: m.builtInID, recordUID: m.uid), removed: m.deletedAt != nil)
            }
            throw Problem.message("No study method \(raw); use its full ID")
        }
        // Intercept only the existing sermon lifecycle ops to retain their preflight state.
        // Their changes still use the same sermon actions; no new operation is introduced.
        if name == "trashSermon" || name == "restoreSermon" {
            let raw = try required("sermon")
            let found = try? self.sermon(raw, plan: plan)
            if found == nil {
                try checkSermon(raw, plan: plan)
                guard raw.hasPrefix("@") else {
                    throw Problem.message("Use its @alias or full ID for a sermon created or renamed earlier in this batch")
                }
            }
            // A title stops resolving once an earlier step trashes the sermon. Keep the
            // identity checked here; only a sermon created earlier in this batch is deferred.
            let resolvedUID = found?.uid
            let key = "workflow.sermon.removed." + (found?.uid ?? raw)
            let removed = plan.made[key].map { $0 == "true" } ?? (found?.deletedAt != nil)
            let restore = name == "restoreSermon"
            plan.made[key] = restore ? "false" : "true"
            if removed == !restore {
                return Step(outcome: Outcome(index: index, op: name, status: "skip",
                    detail: restore ? "The sermon isn't in Trash" : "The sermon is in Trash already"), run: nil)
            }
            return step(restore ? "Take the sermon \(raw) out of Trash" : "Move the sermon \(raw) to Trash") {
                let sermon: SermonSession
                if let resolvedUID {
                    guard let existing = actions.sermon(resolvedUID) else { throw Problem.message("The sermon is not here") }
                    sermon = existing
                } else {
                    sermon = try self.sermon(raw, plan: plan)
                }
                try actions.trash(sermon, restore: restore)
                return ["sermon": sermon.uid]
            }
        }
        let action = text("action") ?? (name == "studyMethod" ? "make" : "start")
        if name == "studyMethod" {
            guard ["make", "edit", "copy", "trash", "restore"].contains(action) else { throw Problem.message("Unknown studyMethod action") }
            if action == "trash" || action == "restore" {
                var value = try method(required("method"))
                guard let uid = value.choice.recordUID else { throw Problem.message("Copy a built-in before editing or removing it") }
                value.removed = action == "trash"; plan.made["workflow.method." + uid] = StudyWorkflows.encode(value)
                return step("\(action == "trash" ? "Trash" : "Restore") study method \(value.choice.title)") {
                    guard let m = actions.workflowMethodRecords().first(where: { $0.uid == uid }) else { throw Problem.message("The method is not here") }
                    try actions.trashWorkflowMethod(m, restore: action == "restore"); return ["method": uid]
                }
            }
            let original = action == "make" ? nil : try method(required("method"))
            guard original?.removed != true else { throw Problem.message("Restore the method first") }
            if action == "edit", original?.choice.recordUID == nil { throw Problem.message("Edit a copy of the built-in") }
            let uid = action == "edit" ? original!.choice.id : text("uid") ?? UUID().uuidString.lowercased()
            guard !uid.hasPrefix("builtin:"), !uid.contains("/"), uid.count <= 100 else { throw Problem.message("Give a saved method ID up to 100 characters") }
            if action != "edit", actions.workflowMethodRecords().contains(where: { $0.uid == uid }) || plan.made["workflow.method." + uid] != nil {
                throw Problem.message("That method ID is already used; edit it instead")
            }
            let title = try StudyActions.cleanTitle(text("title") ?? original.map { action == "copy" ? $0.choice.title + " copy" : $0.choice.title } ?? "")
            let summary = op["summary"] as? String ?? original?.choice.summary ?? ""
            let steps = try op["steps"].map(StudyWorkflows.readSteps) ?? original?.choice.steps ?? []
            _ = try StudyWorkflows.checkedSteps(steps)
            guard !title.isEmpty, summary.count <= 4000 else { throw Problem.message("Give a title and a summary up to 4,000 characters") }
            let choice = StudyMethodChoice(id: uid, title: title, summary: summary, steps: steps, builtInID: original?.choice.builtInID, recordUID: uid)
            plan.made["workflow.method." + uid] = StudyWorkflows.encode(WorkflowMethodValue(choice: choice, removed: false)); try alias("method", uid)
            return step("Save study method \(title)") {
                _ = try actions.saveWorkflowMethod(uid: uid, title: title, summary: summary, steps: steps, builtInID: choice.builtInID)
                return ["method": uid]
            }
        }
        guard ["start", "answer", "skip", "go", "finish", "reopen", "trash", "restore"].contains(action) else { throw Problem.message("Unknown studyRun action") }
        if action == "start" {
            let method = try method(required("method"))
            _ = try StudyWorkflows.checkedSteps(method.choice.steps)
            guard !method.removed else { throw Problem.message("Restore the method first") }
            let sermon = try text("sermon").map { try self.sermon($0, plan: plan) }
            if let sermon {
                let removed = plan.made["workflow.sermon.removed." + sermon.uid].map { $0 == "true" } ?? (sermon.deletedAt != nil)
                guard !removed else { throw Problem.message("The sermon is in Trash; restore it before starting a study") }
            }
            if method.choice.steps.contains(where: { $0.opens == "citations" }), sermon == nil { throw Problem.message("This method needs a sermon") }
            guard sermon == nil || op["passage"] == nil else { throw Problem.message("Choose a passage or a sermon, not both") }
            let anchor = try sermon.map { SermonRecord.anchor($0.uid) } ?? self.anchor(op)
            guard anchor.resource == StudyBible.id || anchor.isSermonPage else { throw Problem.message("Start on a Bible passage or a sermon") }
            let title = try StudyActions.cleanTitle(text("title") ?? method.choice.title + " · " + (sermon?.displayTitle ?? anchor.reference))
            guard !title.isEmpty else { throw Problem.message("Give a study title") }
            let uid = text("uid") ?? UUID().uuidString.lowercased()
            guard uid.count <= 100, !uid.contains("/"), actions.workflowRun(uid) == nil, plan.made["workflow.run." + uid] == nil else { throw Problem.message("That study ID is already used or invalid") }
            let value = WorkflowRunValue(uid: uid, method: method.choice, anchor: anchor, sermonUID: sermon?.uid, current: method.choice.steps[0].id, status: "active", removed: false)
            plan.made["workflow.run." + uid] = StudyWorkflows.encode(value); try alias("run", uid)
            return step("Start \(title)") {
                _ = try actions.startWorkflow(value.method, anchor: anchor, sermonUID: value.sermonUID, title: title, uid: uid)
                return ["run": uid]
            }
        }
        let uid = ref("run", try required("run"))
        var value: WorkflowRunValue
        if let json = plan.made["workflow.run." + uid], let planned: WorkflowRunValue = StudyWorkflows.decode(json) { value = planned }
        else if let r = actions.workflowRun(uid), let anchor = r.anchor {
            value = .init(uid: uid, method: .init(id: r.methodUID ?? "", title: r.title, summary: "", steps: r.steps, builtInID: r.builtInID, recordUID: r.methodUID), anchor: anchor,
                          sermonUID: r.sermonUID, current: r.currentStepID, status: r.status, removed: r.deletedAt != nil)
        } else { throw Problem.message("No study run \(uid); use its full ID") }
        if action == "trash" || action == "restore" {
            value.removed = action == "trash"
            plan.made["workflow.run." + uid] = StudyWorkflows.encode(value)
            return step("\(action == "trash" ? "Trash" : "Restore") study \(uid)") {
                guard let r = actions.workflowRun(uid) else { throw Problem.message("The study is not here") }
                try actions.trashWorkflow(r, restore: action == "restore"); return ["run": uid]
            }
        }
        guard !value.removed else { throw Problem.message("Restore the study first") }
        if action == "finish" || action == "reopen" {
            value.status = action == "finish" ? "done" : "active"
            plan.made["workflow.run." + uid] = StudyWorkflows.encode(value)
            return step("\(action == "finish" ? "Finish" : "Reopen") study \(uid)") {
                guard let r = actions.workflowRun(uid) else { throw Problem.message("The study is not here") }
                try actions.finishWorkflow(r, reopen: action == "reopen"); return ["run": uid]
            }
        }
        let stepID = text("step") ?? value.current
        guard value.status == "active", value.method.steps.contains(where: { $0.id == stepID }) else { throw Problem.message("Reopen the study and choose an existing step") }
        if action == "answer" {
            let answer = actions.workflowAnswer(uid, stepID)
            let existing = answer?.noteUID.flatMap(actions.note)
            if answer?.noteUID != nil, existing == nil { throw Problem.message("The answer note is still arriving") }
            let exact = try StudyWorkflows.checkedAnchor(value.anchor, library: model.library)
            if let existing, existing.anchor != exact { throw Problem.message("The answer note belongs to another passage or sermon") }
            let body = try actions.checkBody(required("body"), note: existing)
            if existing?.deletedAt != nil { throw Problem.message("Restore the answer note first") }
            let base = text("base") ?? existing.flatMap { actions.current($0)?.uid }
            if let base, !actions.revisions(of: existing?.uid ?? "").contains(where: { $0.uid == base }) { throw Problem.message("The answer's base revision is not here") }
            let anchor = value.anchor
            plan.touch(anchor)
            return step("Answer \(stepID) in study \(uid)") {
                guard let r = actions.workflowRun(uid) else { throw Problem.message("The study is not here") }
                let current = actions.workflowAnswer(uid, stepID)?.noteUID.flatMap(actions.note)
                let draft = Draft(uid: UUID().uuidString.lowercased(), kind: current == nil ? "new-note" : "note-edit")
                draft.anchor = anchor; draft.noteUID = current?.uid; draft.baseRevision = base
                draft.body = body; draft.author = author; draft.modelName = modelName; draft.request = request
                draft.sourcesJSON = StudyWorkflows.encode(sources)
                let n = try actions.answerWorkflow(r, step: stepID, body: body, baseUID: base, draft: draft, library: model.library)
                return ["run": uid, "note": n.uid]
            }
        }
        if action == "skip", let i = value.method.steps.firstIndex(where: { $0.id == stepID }), i + 1 < value.method.steps.count { value.current = value.method.steps[i + 1].id }
        if action == "go" { value.current = stepID }
        plan.made["workflow.run." + uid] = StudyWorkflows.encode(value)
        return step("\(action == "skip" ? "Skip" : "Go to") \(stepID) in study \(uid)") {
            guard let r = actions.workflowRun(uid) else { throw Problem.message("The study is not here") }
            try actions.moveWorkflow(r, to: stepID, skip: action == "skip"); return ["run": uid]
        }
    }
}
