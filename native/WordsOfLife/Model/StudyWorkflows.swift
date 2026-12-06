import Foundation
import SwiftData

struct StudyMethodStep: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var instruction: String
    var opens: String?
}

@Model final class StudyMethod {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var summary: String = ""
    @Attribute(.allowsCloudEncryption) var stepsJSON: String = "[]"
    /// Origin only: a saved copy never replaces the built-in.
    var builtInID: String?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?
    init(uid: String = UUID().uuidString.lowercased(), title: String, summary: String, steps: [StudyMethodStep], builtInID: String? = nil) {
        self.uid = uid; self.title = title; self.summary = summary
        self.stepsJSON = StudyWorkflows.encode(steps); self.builtInID = builtInID
    }
    var steps: [StudyMethodStep] { StudyWorkflows.decode(stepsJSON) ?? [] }
}

@Model final class StudyRun {
    var uid: String = ""
    var methodUID: String?
    var builtInID: String?
    @Attribute(.allowsCloudEncryption) var title: String = ""
    /// Freeze the method at start; subsequent method edits cannot remove an answer's step.
    @Attribute(.allowsCloudEncryption) var stepsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var anchorJSON: String = ""
    var sermonUID: String?
    var currentStepID: String = ""
    var status: String = "active"
    var startedAt: Date = Date.now
    var updatedAt: Date = Date.now
    var completedAt: Date?
    var deletedAt: Date?
    /// The topic study a run of Study a topic or Trace a theme fills (w1-wave review, finding 7): set
    /// when its guide first makes or finds it, so a renamed study is still found and two runs on one
    /// verse never share one. Empty for every other run, and for a run from before the link (found by
    /// its title then, and linked).
    var topicStudyUID: String = ""
    init(uid: String = UUID().uuidString.lowercased(), method: StudyMethodChoice, title: String, anchor: Anchor, sermonUID: String? = nil) {
        self.uid = uid; self.methodUID = method.recordUID; self.builtInID = method.builtInID
        self.title = title; self.stepsJSON = StudyWorkflows.encode(method.steps)
        self.anchorJSON = StudyWorkflows.encode(anchor); self.sermonUID = sermonUID
        self.currentStepID = method.steps.first?.id ?? ""
    }
    var steps: [StudyMethodStep] { StudyWorkflows.decode(stepsJSON) ?? [] }
    var anchor: Anchor? { StudyWorkflows.decode(anchorJSON) }
    var stepNumber: Int { (steps.firstIndex { $0.id == currentStepID } ?? 0) + 1 }
}

@Model final class StudyRunAnswer {
    var uid: String = ""
    var runUID: String = ""
    var stepID: String = ""
    var noteUID: String?
    var skipped: Bool = false
    var updatedAt: Date = Date.now
    var deletedAt: Date?
    init(runUID: String, stepID: String) {
        self.uid = runUID + "/" + stepID; self.runUID = runUID; self.stepID = stepID
    }
}

struct StudyMethodChoice: Identifiable, Equatable, Codable {
    var id: String
    var title: String
    var summary: String
    var steps: [StudyMethodStep]
    var builtInID: String?
    var recordUID: String?
}

/// A logical answer combines the latest navigation state with its latest saved note link.
/// Reading this value never changes a managed record or starts a save.
struct StudyWorkflowAnswerState {
    var uid: String
    var runUID: String
    var stepID: String
    var noteUID: String?
    var skipped: Bool
    var updatedAt: Date
    var deletedAt: Date?
}

enum StudyWorkflows {
    @MainActor static func reconciledAnswer(_ records: [StudyRunAnswer]) -> StudyWorkflowAnswerState? {
        let ordered = records.sorted { (a: StudyRunAnswer, b: StudyRunAnswer) in
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return (a.noteUID ?? "") > (b.noteUID ?? "")
        }
        guard let newest = ordered.first else { return nil }
        let linked = ordered.first { $0.noteUID != nil && $0.deletedAt == nil }
        return StudyWorkflowAnswerState(uid: newest.uid, runUID: newest.runUID, stepID: newest.stepID,
            noteUID: newest.noteUID ?? linked?.noteUID, skipped: newest.skipped,
            updatedAt: newest.updatedAt, deletedAt: newest.deletedAt)
    }

    /// Match the same chapter hash, verse range, offsets and exact quote as ordinary note import.
    /// Sermon pages have a canonical non-Scripture anchor. Bible writes require the local library.
    @MainActor static func checkedAnchor(_ given: Anchor, library: Library?) throws -> Anchor {
        if let uid = SermonRecord.sermonUID(of: given.resource) {
            let canonical = SermonRecord.anchor(uid)
            guard given == canonical else { throw StudyActions.Problem.message("The study's sermon page anchor is invalid") }
            return canonical
        }
        guard given.resource == StudyBible.id, let library,
              let chapter = library.chapter(given.book, given.chapter), chapter.sha256 == given.sourceHash,
              let exact = try? StudyActions.anchor(in: chapter, start: given.start, end: given.end,
                  startOffset: given.startOffset, endOffset: given.endOffset, resource: given.resource),
              exact.quote == given.quote else {
            throw StudyActions.Problem.message("The study's passage is not in this \(StudyBible.id) as quoted; no answer was written")
        }
        return exact
    }
    /// CloudKit can bring two physical records with one logical UID from offline devices.
    @MainActor static func latest<T>(_ records: [T], id: KeyPath<T, String>, updated: KeyPath<T, Date>) -> [T] {
        Array(Dictionary(records.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { a, b in
            a[keyPath: updated] >= b[keyPath: updated] ? a : b
        }).values)
    }
    static func encode<T: Encodable>(_ value: T) -> String {
        String(data: (try? JSONEncoder().encode(value)) ?? Data(), encoding: .utf8) ?? ""
    }
    static func decode<T: Decodable>(_ text: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(text.utf8)) }
    /// The twelve places a step can open (`toolOrder`, StudyWorkflowsTools.swift; lane w1-studies).
    static let tools: Set<String> = Set(toolOrder)
    /// Read closely, After the sermon and One word (their places and steps never change), then the
    /// eight role methods (StudyWorkflowsMethods.swift, lane w1-studies).
    static let builtIns: [StudyMethodChoice] = firstBuiltIns + roleBuiltIns
    static let firstBuiltIns: [StudyMethodChoice] = [
        .init(id: "builtin:read-closely", title: "Read closely", summary: "Read, ask, understand, and respond.", steps: [
            .init(id: "observe", title: "Notice", instruction: "Read slowly. What people, repeated words, commands, and connections do you notice?"),
            .init(id: "questions", title: "Ask", instruction: "Write the questions the passage raises. Leave room for what you do not understand yet."),
            .init(id: "first-readers", title: "First readers", instruction: "What was happening then? What would these words have meant to their first readers?", opens: "commentary"),
            .init(id: "scripture", title: "Read alongside", instruction: "Follow related passages. How do they help you understand this one?", opens: "crossrefs"),
            .init(id: "week", title: "This week", instruction: "What does this ask of you this week? Name a concrete response."),
            .init(id: "prayer", title: "Pray", instruction: "Put your response into a prayer in your own words.")
        ], builtInID: "read-closely"),
        .init(id: "builtin:after-sermon", title: "After the sermon", summary: "Return to what you heard and make time to study it.", steps: [
            .init(id: "main", title: "Main point", instruction: "State the sermon's main point in one sentence."),
            .init(id: "passages", title: "Passages", instruction: "Revisit the passages it cited. How did they support the main point?", opens: "citations"),
            .init(id: "questions", title: "Look into", instruction: "Which questions or claims do you want to look into?"),
            .init(id: "investigate", title: "Study further", instruction: "Read the passages and consult the sources. Write what you found and what remains uncertain.", opens: "commentary"),
            .init(id: "response", title: "Respond", instruction: "What will you do because of what you heard? Be specific."),
            .init(id: "prayer", title: "Pray", instruction: "Bring what you learned and what you need to God in prayer.")
        ], builtInID: "after-sermon"),
        .init(id: "builtin:one-word", title: "One word", summary: "Follow one word without losing its place in the passage.", steps: [
            .init(id: "choose", title: "Choose a word", instruction: "Choose a word in the passage. Why did it catch your attention?"),
            .init(id: "original", title: "Greek or Hebrew", instruction: "Open the words for this verse. Find the original word and read its meanings carefully.", opens: "words"),
            .init(id: "elsewhere", title: "Elsewhere", instruction: "Follow its other uses. What stays the same, and what changes with the context?", opens: "words"),
            .init(id: "here", title: "Here", instruction: "What does this word contribute to the sentence and the passage?"),
            .init(id: "remember", title: "Remember", instruction: "Write one sentence you want to remember about this passage.")
        ], builtInID: "one-word")
    ]
    /// `strict` (saving a method, starting a run): every tool one this app knows. Not strict (reading
    /// what's stored or synced, exporting, importing an archive): any well-formed tool name, so a
    /// newer device's method never stops this one's archive (lane w1-studies); the panel shows no
    /// button for a tool it doesn't know.
    static func checkedSteps(_ steps: [StudyMethodStep], strict: Bool = true) throws -> [StudyMethodStep] {
        guard (1...30).contains(steps.count), Set(steps.map(\.id)).count == steps.count else {
            throw StudyActions.Problem.message("Give 1 to 30 steps with different IDs")
        }
        for s in steps {
            guard !s.id.isEmpty, s.id.count <= 80, !s.id.contains("/"), !s.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  s.title.count <= 200, !s.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, s.instruction.count <= 4000,
                  s.opens == nil || (strict ? tools.contains(s.opens!) : isWellFormedTool(s.opens!)) else {
                throw StudyActions.Problem.message("Each step needs an ID, title, instruction, and a known tool if given")
            }
        }
        return steps
    }
}

extension StudyActions {
    func workflowMethodRecords() -> [StudyMethod] {
        StudyWorkflows.latest(fetch(StudyMethod.self), id: \.uid, updated: \.updatedAt)
    }
    func workflowMethods() -> [StudyMethodChoice] {
        StudyWorkflows.builtIns + workflowMethodRecords().filter { $0.deletedAt == nil }.sorted { $0.title < $1.title }.map {
            .init(id: $0.uid, title: $0.title, summary: $0.summary, steps: $0.steps, builtInID: $0.builtInID, recordUID: $0.uid)
        }
    }
    func workflowMethod(_ id: String) -> StudyMethodChoice? { workflowMethods().first { $0.id == id } }
    func workflowRun(_ uid: String) -> StudyRun? { fetch(StudyRun.self, #Predicate { $0.uid == uid }).max { $0.updatedAt < $1.updatedAt } }
    func workflowRuns(includeRemoved: Bool = false) -> [StudyRun] {
        StudyWorkflows.latest(fetch(StudyRun.self), id: \.uid, updated: \.updatedAt).filter { includeRemoved || $0.deletedAt == nil }.sorted { $0.updatedAt > $1.updatedAt }
    }
    private func workflowAnswerRecords(_ run: String, _ step: String) -> [StudyRunAnswer] {
        fetch(StudyRunAnswer.self, #Predicate { $0.runUID == run && $0.stepID == step })
    }
    func workflowAnswer(_ run: String, _ step: String) -> StudyWorkflowAnswerState? {
        let state = StudyWorkflows.reconciledAnswer(workflowAnswerRecords(run, step))
        return state?.deletedAt == nil ? state : nil
    }
    private func workflowAnswerForWriting(_ run: String, _ step: String) -> StudyRunAnswer {
        let records = workflowAnswerRecords(run, step)
        return records.filter { $0.deletedAt == nil }.max { $0.updatedAt < $1.updatedAt }
            ?? StudyRunAnswer(runUID: run, stepID: step)
    }
    private func workflowCommit<T>(saving: Bool = true, _ work: () throws -> T) throws -> T {
        try requireHistoryNow()

        if saving, context.hasChanges { throw Problem.message("Save the pending study change first") }
        // A leaf's outer transaction owns both commit and rollback when saving is false.
        do { let value = try work(); if saving { try context.save() }; return value }
        catch { if saving { context.rollback() }; throw error }
    }
    @discardableResult
    func saveWorkflowMethod(uid: String = UUID().uuidString.lowercased(), title: String, summary: String,
                            steps: [StudyMethodStep], builtInID: String? = nil) throws -> StudyMethod {
        try requireHistoryNow()

        let title = try Self.cleanTitle(title)
        guard !title.isEmpty, summary.count <= 4000 else { throw Problem.message("Give a method title and a summary up to 4,000 characters") }
        let steps = try StudyWorkflows.checkedSteps(steps)
        return try workflowCommit {
            let record = fetch(StudyMethod.self, #Predicate { $0.uid == uid }).max { $0.updatedAt < $1.updatedAt } ?? StudyMethod(uid: uid, title: title, summary: summary, steps: steps, builtInID: builtInID)
            guard record.deletedAt == nil else { throw Problem.message("Restore the method before editing it") }
            if record.modelContext == nil { context.insert(record) }
            record.title = title; record.summary = summary; record.stepsJSON = StudyWorkflows.encode(steps); record.updatedAt = .now
            log("study-method-saved", record.uid, title); return record
        }
    }
    func trashWorkflowMethod(_ record: StudyMethod, restore: Bool = false) throws {
        try requireHistoryNow()

        let target = workflowMethodRecords().first { $0.uid == record.uid } ?? record
        try workflowCommit { target.deletedAt = restore ? nil : .now; target.updatedAt = .now; log(restore ? "study-method-restored" : "study-method-trashed", target.uid, target.title) }
    }
    @discardableResult
    func startWorkflow(_ method: StudyMethodChoice, anchor: Anchor, sermonUID: String? = nil, title: String? = nil,
                       uid: String = UUID().uuidString.lowercased()) throws -> StudyRun {
        try requireHistoryNow()

        _ = try StudyWorkflows.checkedSteps(method.steps)
        if let id = method.recordUID {
            guard workflowMethodRecords().contains(where: { $0.uid == id && $0.deletedAt == nil }) else { throw Problem.message("The saved method is not here or is in Trash") }
        }
        guard (anchor.resource == StudyBible.id && anchor.chapter >= 1 && anchor.start >= 1 && anchor.end >= anchor.start)
                || (anchor.isSermonPage && SermonRecord.sermonUID(of: anchor.resource) == sermonUID) else {
            throw Problem.message("Choose a Bible passage or this sermon's own page")
        }
        if method.steps.contains(where: { $0.opens == "citations" }), sermonUID == nil { throw Problem.message("Open a sermon you heard to use this method") }
        let name = try Self.cleanTitle(title ?? method.title + " · " + (sermonUID.flatMap { sermon($0)?.displayTitle } ?? anchor.reference))
        guard !name.isEmpty else { throw Problem.message("Give the study a title") }
        if let sermonUID { guard let s = sermon(sermonUID), s.deletedAt == nil else { throw Problem.message("Restore the sermon before starting a study") } }
        if let existing = workflowRun(uid) { return existing }
        return try workflowCommit {
            let run = StudyRun(uid: uid, method: method, title: name, anchor: anchor, sermonUID: sermonUID)
            context.insert(run); log("study-run-started", run.uid, name); return run
        }
    }
    func checkWorkflowStep(_ run: StudyRun, _ step: String) throws {
        guard run.deletedAt == nil, run.status == "active", run.steps.contains(where: { $0.id == step }) else {
            throw Problem.message("Restore or reopen this study and choose one of its steps")
        }
    }
    func attachWorkflowAnswer(_ run: StudyRun, step: String, note: Note, saving: Bool = true) throws {
        try requireHistoryNow()

        guard run.steps.contains(where: { $0.id == step }) else { throw Problem.message("The answer step is not here") }
        guard note.deletedAt == nil, note.anchor == run.anchor else { throw Problem.message("The answer must be a live note on this study's passage or sermon") }
        if let existing = workflowAnswer(run.uid, step), existing.noteUID == note.uid, !existing.skipped { return }
        try workflowCommit(saving: saving) {
            let answer = workflowAnswerForWriting(run.uid, step)
            if answer.modelContext == nil { context.insert(answer) }
            answer.noteUID = note.uid; answer.skipped = false; answer.updatedAt = .now
            run.updatedAt = .now; log("study-step-answered", run.uid, step)
        }
    }
    /// Save words and their answer link in one commit. Existing note heads remain immutable;
    /// a stale base creates a second head, just as the ordinary editor does.
    @discardableResult
    func answerWorkflow(_ run: StudyRun, step: String, body: String, baseUID: String? = nil, draft: Draft? = nil,
                        title: String? = nil, notebookUID: String? = nil, tags: [String] = [], fromNewEditor: Bool = false, library: Library? = nil,
                        noteUID: String? = nil, highlightUID: String? = nil, saving: Bool = true) throws -> Note {
        try requireHistoryNow()

        try checkWorkflowStep(run, step)
        guard let given = run.anchor else { throw Problem.message("The study's passage cannot be read") }
        let anchor = try StudyWorkflows.checkedAnchor(given, library: library)
        let state = workflowAnswer(run.uid, step)
        let answer = workflowAnswerForWriting(run.uid, step)
        let existing = state?.noteUID.flatMap(note)
        if let noteUID {
            guard !noteUID.isEmpty, existing == nil || existing?.uid == noteUID else {
                throw Problem.message("Another device saved this answer. Keep the drawing open or save it as a new note to keep both.")
            }
            guard existing != nil || note(noteUID) == nil else { throw Problem.message("That note already exists") }
        }
        if state?.noteUID != nil, existing == nil { throw Problem.message("The answer note is still arriving; wait before editing it") }
        if let existing {
            guard existing.anchor == anchor else { throw Problem.message("The answer note belongs to another passage or sermon") }
            guard existing.deletedAt == nil else { throw Problem.message("Restore the answer note from Trash first") }
        }
        let text = try checkBody(body, note: existing)
        let noteTitle = try Self.cleanTitle(title ?? String((run.title + " · " + (run.steps.first { $0.id == step }?.title ?? step)).prefix(Self.titleLimit)))
        if let baseUID, !revisions(of: existing?.uid ?? "").contains(where: { $0.uid == baseUID }) { throw Problem.message("That answer revision is not here") }
        return try workflowCommit(saving: saving) {
            let n = existing ?? Note(uid: noteUID ?? UUID().uuidString.lowercased(), anchor: anchor)
            if existing == nil {
                n.title = noteTitle; n.notebookUID = notebookUID; context.insert(n)
                n.highlightUID = highlightUID.flatMap { mark($0) }.flatMap { $0.anchor.sameWords(anchor) ? $0.uid : nil }
                for tag in tags { try addTag(tag, to: "note", n.uid) }
            }
            let revision = NoteRevision(noteUID: n.uid, parentUID: fromNewEditor ? nil : baseUID ?? existing.flatMap { current($0)?.uid }, body: text, device: device)
            if let draft {
                draft.status = "accepted"; draft.noteUID = n.uid; draft.resultNoteUID = n.uid; draft.resultRevision = revision.uid; draft.decidedAt = .now
                revision.draftUID = draft.uid; context.insert(draft)
            }
            context.insert(revision)
            if answer.modelContext == nil { context.insert(answer) }
            answer.noteUID = n.uid; answer.skipped = false; answer.updatedAt = .now; run.updatedAt = .now
            if let sermonUID = run.sermonUID {
                let entry = SermonEntry(sermonUID: sermonUID, noteUID: n.uid, part: "study")
                if !fetch(SermonEntry.self).contains(where: { $0.uid == entry.uid }) { context.insert(entry) }
            }
            log(existing == nil ? "note-created" : "note-edited", n.uid, anchor.reference)
            log("study-step-answered", run.uid, step); return n
        }
    }
    func moveWorkflow(_ run: StudyRun, to step: String, skip: Bool = false) throws {
        try requireHistoryNow()

        try checkWorkflowStep(run, step)
        try workflowCommit {
            if skip {
                let state = workflowAnswer(run.uid, step)
                let answer = workflowAnswerForWriting(run.uid, step)
                answer.noteUID = state?.noteUID
                if answer.modelContext == nil { context.insert(answer) }
                answer.skipped = true; answer.updatedAt = .now
                if let i = run.steps.firstIndex(where: { $0.id == step }), i + 1 < run.steps.count { run.currentStepID = run.steps[i + 1].id }
            } else { run.currentStepID = step }
            run.updatedAt = .now; log(skip ? "study-step-skipped" : "study-step-opened", run.uid, step)
        }
    }
    func finishWorkflow(_ run: StudyRun, reopen: Bool = false) throws {
        try requireHistoryNow()

        guard run.deletedAt == nil else { throw Problem.message("Restore the study first") }
        try workflowCommit { run.status = reopen ? "active" : "done"; run.completedAt = reopen ? nil : .now; run.updatedAt = .now; log(reopen ? "study-run-reopened" : "study-run-finished", run.uid, run.title) }
    }
    /// Links a run to the topic study its guide made or found (finding 7). Never unlinks, and a run
    /// in Trash is left as it is.
    func linkWorkflowTopicStudy(_ run: StudyRun, to studyUID: String) throws {
        try requireHistoryNow()

        guard run.deletedAt == nil else { throw Problem.message("Restore the study first") }
        guard !studyUID.isEmpty else { throw Problem.message("The topic study is not here") }
        if run.topicStudyUID == studyUID { return }
        try workflowCommit { run.topicStudyUID = studyUID; run.updatedAt = .now; log("study-run-topic-study-linked", run.uid, run.title) }
    }
    func trashWorkflow(_ run: StudyRun, restore: Bool = false) throws {
        try requireHistoryNow()

        try workflowCommit { run.deletedAt = restore ? nil : .now; run.updatedAt = .now; log(restore ? "study-run-restored" : "study-run-trashed", run.uid, run.title) }
    }
}

extension AppModel {
    /// What Start a study says with no Bible chapter to begin on.
    static let noBiblePassageForStudy = "Open a chapter of the Bible to study, or a sermon you heard"

    /// The sermon Start a study takes: the one whose page the study column shows now, or one of
    /// whose pages is being written (a page of a sermon is a note on it). A sermon shown earlier,
    /// its flag still up behind another note opened since, isn't (lane reader-fixes, W1-86).
    var sermonForStudy: SermonSession? {
        guard showingSermon, !showingAll, let sermon = currentSermon else { return nil }
        if let e = editing, SermonRecord.sermonUID(of: e.anchor.resource) != sermon.uid { return nil }
        return sermon
    }

    /// Where Start a study begins in the Bible: the verses selected in it, else the chapter shown
    /// (as much of it as can be quoted whole). Always built from the NASB95 chapter in the reader,
    /// never from a book's or a commentary's selection, whose John 3 isn't the Bible's (W1-86).
    func bibleAnchorForStudy() -> Anchor? {
        guard let chapter else { return nil }
        if let s = selection {
            // Words on another Bible's page are its whole verses on NASB95 (BibleSwitcher.swift).
            if otherBible(chapter.book, chapter.chapter) != nil { return wholeVerseAnchor(s) }
            if let exact = try? StudyActions.anchor(in: chapter, start: s.start, end: s.end, startOffset: s.startOffset, endOffset: s.endOffset) {
                return exact
            }
        }
        return StudyActions.chapterAnchor(in: chapter)
    }

    func beginWorkflow(_ method: StudyMethodChoice) {
        guard canReplaceEditor(then: { [weak self] in self?.beginWorkflow(method) }) else { return }
        let sermon = sermonForStudy
        guard let anchor = sermon.map({ SermonRecord.anchor($0.uid) }) ?? bibleAnchorForStudy() else {
            problem = Self.noBiblePassageForStudy; return
        }
        if save({
            let run = try actions.startWorkflow(method, anchor: anchor, sermonUID: sermon?.uid)
            studyColumn.workflowUID = run.uid
        }) { editing = nil; showingToday = false; showingAll = false; column = .detail }
    }
    func resumeWorkflow(_ run: StudyRun) {
        guard canReplaceEditor(then: { [weak self] in self?.resumeWorkflow(run) }), run.deletedAt == nil else { return }
        editing = nil
        if let a = run.anchor, a.resource == StudyBible.id {
            show(PassageRef(book: a.book, chapter: a.chapter, verse: a.start, endVerse: a.end))
            selection = Selection(start: a.start, end: a.end, startOffset: a.startOffset, endOffset: a.endOffset)
        }
        if let sermon = run.sermonUID { enterSermon(sermon) }
        studyColumn.workflowUID = run.uid; showingToday = false; showingAll = false; column = .detail
    }
    func writeWorkflowAnswer(_ run: StudyRun, stepID: String? = nil, handwritten: Bool) {
        guard historyReturnToNow() else { return }
        let step = stepID ?? run.currentStepID
        let answer = actions.workflowAnswer(run.uid, step)
        let note = answer?.noteUID.flatMap(actions.note)
        if answer?.noteUID != nil, note == nil { problem = "The answer note is still arriving; wait before editing it"; return }
        guard drawing == nil else { problem = "Finish the open drawing first"; return }
        guard canReplaceEditor(with: note?.uid, then: { [weak self] in self?.writeWorkflowAnswer(run, stepID: step, handwritten: handwritten) }) else { return }
        do {
            try actions.checkWorkflowStep(run, step)
            guard let anchor = run.anchor else { throw StudyActions.Problem.message("The study's passage cannot be read") }
            let exact = try StudyWorkflows.checkedAnchor(anchor, library: library)
            if let note, note.anchor != exact { throw StudyActions.Problem.message("The answer note belongs to another passage or sermon") }
        } catch { report(error); return }
        if let note {
            guard note.deletedAt == nil else { problem = "Restore this answer note from Trash first"; return }
            open(note)
        } else if let anchor = run.anchor {
            guard newNote(on: anchor) else { return }
            if var e = editing { e.title = run.steps.first { $0.id == step }?.title; e.savedTitle = e.title; e.sermonPart = run.sermonUID == nil ? nil : "study"; editing = e }
        }
        guard var e = editing else { return }
        e.workflowRunUID = run.uid; e.workflowStepID = step; editing = e
        if handwritten {
            if let uid = DrawingFormat.references(in: e.body).first { editDrawing(uid) } else { drawInNote() }
        }
    }
    /// Initial note, revision, sermon entry and answer link share one save. A crash after it
    /// cannot leave a saved answer detached from its run.
    func saveNewWorkflowAnswer(_ editing: inout Editing, noteUID: String? = nil, saving: Bool = true) throws {
        guard let uid = editing.workflowRunUID, let step = editing.workflowStepID, let run = actions.workflowRun(uid),
              run.anchor == editing.anchor else { throw StudyActions.Problem.message("The study for this answer is not here yet") }
        let note = try actions.answerWorkflow(run, step: step, body: editing.body, title: editing.titleText,
                                             notebookUID: editing.notebookUID, tags: editing.tags, fromNewEditor: true, library: library,
                                             noteUID: noteUID ?? drawing?.leafNoteUID, highlightUID: editing.highlightUID, saving: saving)
        editing.noteUID = note.uid; editing.baseUID = actions.current(note)?.uid; editing.title = note.title
    }
    func workflowAnswerSaved(_ editing: Editing) throws {
        guard let runUID = editing.workflowRunUID, let step = editing.workflowStepID,
              let noteUID = editing.noteUID, let note = actions.note(noteUID) else { return }
        guard let run = actions.workflowRun(runUID) else { throw StudyActions.Problem.message("The note was saved; its study has not arrived yet") }
        try actions.attachWorkflowAnswer(run, step: step, note: note)
        studyColumn.workflowUID = run.uid
    }
}

#if DEBUG
extension AppModel {
    /// Synthetic, opt-in UI regression; cannot run on the real study or with sync enabled.
    func seedWorkflowLayoutRegression() {
        guard ProcessInfo.processInfo.environment["WOL_WORKFLOW_LONG_INSTRUCTION"] == "1",
              Store.isScratch, let storePath = ProcessInfo.processInfo.environment["WOL_STORE_DIR"], !Self.keepsViewSettings,
              ProcessInfo.processInfo.environment["WOL_LOCAL_ONLY"] == "1" else { return }
        let fixtureID = ProcessInfo.processInfo.environment["WOL_WORKFLOW_FIXTURE_ID"] ?? "workflow-layout-regression"
        guard actions.workflowRun(fixtureID) == nil else { return }
        do {
            let source = """
            ---
            book: "WorkflowFixture"
            chapter: 1
            testament: OT
            book_order: 1
            verses: 1
            translation: NASB95
            type: scripture
            ---
            # WorkflowFixture 1
            WorkflowFixture 1:1 — Synthetic words for checking a saved study layout. ^v1
            """
            let folder = URL(fileURLWithPath: storePath).appending(path: "WorkflowFixtureSource", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(source.utf8).write(to: folder.appending(path: "WorkflowFixture 01.md"))
            let imported = ScriptureImport.fromFolder(folder, context: context, library: library)
            guard imported.problems.isEmpty else { throw StudyActions.Problem.message(imported.problems.joined(separator: "; ")) }
            refreshLibrary()
            guard let chapter = library.chapter("WorkflowFixture", 1) else { return }
            let instruction = String(String(repeating: "Notice this synthetic detail and write what you think.\n", count: 90).prefix(4000))
            let method = try actions.saveWorkflowMethod(title: "Long instruction regression", summary: "Synthetic UI fixture", steps: [
                .init(id: "long", title: "Long instruction", instruction: instruction),
                .init(id: "next", title: "Next", instruction: "A short second instruction.")
            ])
            guard let choice = actions.workflowMethod(method.uid) else { return }
            let run = try actions.startWorkflow(choice, anchor: StudyActions.anchor(in: chapter, start: 1, end: 1), uid: fixtureID)
            _ = try actions.answerWorkflow(run, step: "long", body: "Synthetic saved answer for the layout check", library: library)
            resumeWorkflow(run)
            writeWorkflowAnswer(run, handwritten: false)
            changed()
        } catch { report(error) }
    }
}
#endif
