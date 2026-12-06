import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for a mark's kind and the page overview's marks (docs/redesign.md, "Follow-ups
/// built" › Handwriting marks), after `laneg-sermon,laneg-prayers` (DebugScene+LaneG.swift):
///   marks-demo     the sermon's handwritten page gets an action (done, with what was done) and one
///                  to do, and its labelled question and prayer are answered: every kind, open and
///                  answered, for the overview
///   marks-change   the page's unlabelled question changed to an action from the list (Change to
///                  Action: AppModel.changeQuestionKind), as he would after marking the wrong kind
/// In the box, `WOL_DRAWING_OPEN` takes `kind-lasso` (the Mac: the lasso round the first mark's
/// writing, so the Object Menu shows what it's marked as), `kind-question`, `kind-prayer` and
/// `kind-action` (the marks the lasso holds, or else the first mark, changed to that kind, as
/// Change to … does) and `undo` (the canvas's Undo takes the change back).
/// With WOL_SNAPSHOT on the Mac: note-marks.png (the page's Questions, Prayers and Actions, as
/// under the note's words), sermon-actions.png, and overview-marks.png (the overview's marks, each
/// kind open and answered, drawn large).
extension DebugScene {
    static func markKindStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case "marks-demo":
            guard let page = markKindPage(model), let drawing = DrawingFormat.references(in: model.actions.body(page)).first else { return true }
            do {
                let a = model.actions
                let done = try a.flagQuestion(on: page, drawing: drawing, region: CGRect(x: 60, y: 1590, width: 560, height: 90),
                                              label: "Call Sam about Romans 8", purpose: .action)
                try a.answer(markItem(a, done.uid), text: "Called him on Monday.")
                try a.flagQuestion(on: page, drawing: drawing, region: CGRect(x: 640, y: 1980, width: 64, height: 64), purpose: .action)
                for item in a.questions(of: page) where item.kind == .ink && !item.text.isEmpty && item.purpose != .action {
                    try a.answer(item, text: item.purpose == .prayer ? "We saw it this spring." : "Those God calls to faith.")
                }
                model.changed()
            } catch {
                model.problem = "marks-demo: \(error)"
            }
        case "marks-change":
            guard let page = markKindPage(model),
                  let item = model.actions.questions(of: page, purpose: .question).first(where: { $0.kind == .ink && $0.text.isEmpty }) else { return true }
            model.changeQuestionKind(item, to: .action)
        default: return false
        }
        return true
    }

    /// The laneg sermon's handwritten page.
    private static func markKindPage(_ model: AppModel) -> Note? {
        guard let uid = laneGSermon, let s = model.actions.sermon(uid) else { return nil }
        return model.actions.items(in: s).first?.note
    }

    private static func markItem(_ a: StudyActions, _ id: String) throws -> QuestionItem {
        guard let item = a.question(id) else { throw StudyActions.Problem.message("no mark \(id)") }
        return item
    }

    /// The drawing box's `kind-…` steps (DrawingSheet.debugOpen).
    static func markKindBoxStep(_ step: String, controller: DrawingController) {
        switch step {
        case "kind-lasso":
            #if os(macOS)
            guard let store = controller.surface as? StrokeStore, let first = controller.questions.first else { return }
            var tools = DrawingTools()
            tools.select(.lasso)
            tools.lassoStyle = .rectangle
            let r = first.rect.insetBy(dx: -30, dy: -30)
            store.begin([r.minX, r.minY, 0.5], tools: tools)
            store.extend([r.midX, r.midY, 0.5], tools: tools)
            store.extend([r.maxX, r.maxY, 0.5], tools: tools)
            store.end(height: store.pageHeight, tools: tools, at: [r.maxX, r.maxY, 0.5])
            #endif
        case let k where k.hasPrefix("kind-"):
            guard let purpose = QuestionPurpose(rawValue: String(k.dropFirst(5))) else { return }
            let chosen = controller.marksChosen()
            let ids = chosen.isEmpty ? controller.questions.prefix(1).map(\.id) : chosen.map(\.id)
            controller.changeKind(ids, to: purpose)
        default: break
        }
    }

    /// Renders that need a window (macOS), before the app quits.
    static func markKindHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard let page = markKindPage(model), let uid = laneGSermon else { return }
        await renderHosted("note-marks", ScrollView { NoteQuestionsAndPrayers(note: page).padding(16) }, model: model,
                           size: CGSize(width: 560, height: 1100), into: dir)
        await renderHosted("sermon-actions", ScrollView { SermonActions(sermonUID: uid).padding(16) }, model: model,
                           size: CGSize(width: 560, height: 520), into: dir)
        // The overview's marks drawn large: each kind, open then answered.
        let grid = VStack(alignment: .leading, spacing: 10) {
            ForEach(QuestionPurpose.allCases, id: \.self) { kind in
                HStack(spacing: 18) {
                    OverviewMark(purpose: kind).scaleEffect(3).frame(width: 44, height: 44)
                    OverviewMark(purpose: kind, answered: true).scaleEffect(3).frame(width: 44, height: 44)
                    Text("\(kind.name): open, \(kind.answeredWord.lowercased())").font(.callout).foregroundStyle(Theme.ink)
                }
            }
        }
        .padding(16)
        await renderHosted("overview-marks", grid, model: model, size: CGSize(width: 360, height: 210), into: dir)
        #endif
    }
}
#endif
