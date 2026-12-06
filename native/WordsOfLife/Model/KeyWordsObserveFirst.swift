import Foundation
import Observation

// Lane w1-inductive (audit § 5.3, Precept and Hendricks: commentaries last). Observe first is a
// mode: while a guided study's observing steps run, other writers' commentary in the column waits
// behind one line and Show anyway. Enter: a step before the study's first tool step. Tell: the line
// where the commentary would be. Leave: Show anyway, or moving on to the step that opens a tool.
// Kept: for that study, in memory only (gone at relaunch). Nothing here is the study.

enum ObserveFirst {
    /// What holds the commentaries back now: the study, the step it's on, and the step that opens a tool.
    struct Hold: Equatable {
        var runUID: String
        var study: String
        var step: String
        var until: String

        /// The line shown where the commentary would be.
        var line: String { "Commentaries wait while you notice what the text says yourself (\(study) · \(step))." }
    }

    /// The observing steps are every step before the first one that opens a tool (CROSS-LANE.md;
    /// lane studies tests the same rule on its side). Nil when `current` isn't one, or the method
    /// has no tool step at all (it holds nothing back).
    static func observing(_ steps: [StudyMethodStep], current: String) -> (step: StudyMethodStep, until: StudyMethodStep)? {
        guard let tool = steps.firstIndex(where: { $0.opens != nil }),
              let here = steps.firstIndex(where: { $0.id == current }), here < tool else { return nil }
        return (steps[here], steps[tool])
    }

    /// The hold for a study, unless it's finished, removed, past its observing steps or shown anyway.
    @MainActor static func hold(_ run: StudyRun?, shown: Set<String>) -> Hold? {
        guard let run, run.deletedAt == nil, run.status == "active", !shown.contains(run.uid),
              let (step, until) = observing(run.steps, current: run.currentStepID) else { return nil }
        let study = StudyWorkflows.builtIns.first { $0.builtInID != nil && $0.builtInID == run.builtInID }?.title
            ?? run.title.components(separatedBy: " · ").first ?? run.title
        return Hold(runUID: run.uid, study: study, step: step.title, until: until.title)
    }

    /// Whether a column tab is other writers' commentary that waits (the commentaries, Every work,
    /// Verse by verse, Spurgeon). His vault (`vault-…`: his notes, the sermons he heard, his books),
    /// his handwriting, a sermon's outline and a book read beside never wait.
    @MainActor static func holdsBack(column id: String) -> Bool {
        if id == EveryWork.columnID || id == VerseByVerse.columnID { return true }
        if id.hasPrefix("vault-") || HandwritingColumn.parse(id) != nil || OutlineColumn.parse(id) != nil { return false }
        return BesideTabs.book(id) == nil
    }
}

/// Show anyway, per study, in memory (this launch only), for every window.
@MainActor
@Observable
final class ObserveFirstMemory {
    static let shared = ObserveFirstMemory()
    private(set) var shown: Set<String> = []
    func showAnyway(_ runUID: String) { shown.insert(runUID) }
}

extension AppModel {
    /// The hold on the column's commentary now; nil shows it. Read under `revision`, so a step
    /// moved on lets the commentary back.
    var observeFirstHold: ObserveFirst.Hold? { observeFirstHold(ObserveFirstMemory.shared) }

    func observeFirstHold(_ memory: ObserveFirstMemory) -> ObserveFirst.Hold? {
        _ = revision
        guard let uid = studyColumn.workflowUID else { return nil }
        return ObserveFirst.hold(actions.workflowRun(uid), shown: memory.shown)
    }
}
