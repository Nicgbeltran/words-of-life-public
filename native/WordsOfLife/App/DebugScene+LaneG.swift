import Foundation
import SwiftUI

#if DEBUG
/// Debug steps for questions and ink (docs/newcomer-walkthrough.md ideas 16, 18, 22, 23, 34, 60),
/// kept apart from DebugScene.swift, each named `laneg-…`:
///   laneg-sermon     a sermon heard on Romans 8:28 with a long handwritten page (two questions
///                    flagged on it, one with words), a My study page with a typed "?" line, and a
///                    note on 8:28 in its Discussion asking another (answered)
///   laneg-page       open the sermon's handwritten page in the editor (its questions under it)
///   laneg-box        open the drawing box on that page (its question badges)
///   laneg-focus      open its lower question from the list: the box at the flag
///   laneg-today      Today, with the questions
///   laneg-prayers    after laneg-sermon: prayers on any note (docs/redesign.md): one marked by hand
///                    on the handwritten page (its words as if read from the ink) and one with no
///                    words, and a My study page with a "Prayer:" line and an "Answered:" one
/// In the box, `WOL_DRAWING_OPEN` takes `question` (Question pressed: the banner and the layer
/// that takes the mark), `prayer` (Prayer pressed), `write,flag-prayer` (handwriting traced onto
/// the page, chosen with the lasso and marked a prayer: its words read into the badge's menu) and
/// `overview` (the page overview open, this run only).
/// With WOL_SNAPSHOT on the Mac: sermon-questions.png (SermonQuestions, as the sermon page will
/// show it), question-sheet.png (Answer… on the first open question), and after laneg-prayers
/// sermon-prayers.png (SermonPrayers) and note-questions-prayers.png (the handwritten page's
/// Questions and Prayers, as under the note's words).
extension DebugScene {
    static var laneGSermon: String?

    static func laneGStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case "laneg-sermon":
            model.drawing = nil
            model.editing = nil
            do {
                let a = model.actions
                let sermon = try a.startSermon(title: "Called according to His purpose", speaker: "Pastor Ann", heldOn: Day.string(.now),
                                               passage: PassageRef(book: "Romans", chapter: 8, verse: 28, endChapter: nil, endVerse: 30))
                laneGSermon = sermon.uid
                let drawing = try a.saveDrawing(studySermonPage)
                let page = try a.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
                try a.flagQuestion(on: page, drawing: drawing.uid, region: CGRect(x: 60, y: 420, width: 420, height: 90), label: "What does “called” mean here?")
                try a.flagQuestion(on: page, drawing: drawing.uid, region: CGRect(x: 600, y: 1380, width: 64, height: 64))
                try a.addPage(to: sermon, body: "Summary typed on Monday.\n? Who are the called: everyone, or those who love Him?", part: "study")
                if let chapter = model.library.chapter("Romans", 8), let anchor = try? StudyActions.anchor(in: chapter, start: 28, end: 28) {
                    let note = try a.newNote(anchor, body: "Purpose, not chance.\n? Is His purpose the same as His plan?")
                    try a.put(note, in: sermon, part: "discussion")
                    if let q = a.questions(of: note).first { try a.answer(q, text: "Ephesians 1:11 answers it.") }
                }
                model.changed()
            } catch {
                model.problem = "laneg-sermon: \(error)"
            }
        case "laneg-prayers":
            guard let uid = laneGSermon, let s = model.actions.sermon(uid), let page = model.actions.items(in: s).first?.note,
                  let drawing = DrawingFormat.references(in: model.actions.body(page)).first else { return true }
            do {
                let a = model.actions
                try a.flagQuestion(on: page, drawing: drawing, region: CGRect(x: 60, y: 820, width: 520, height: 90),
                                   label: "That the church would grow in love", purpose: .prayer)
                try a.flagQuestion(on: page, drawing: drawing, region: CGRect(x: 600, y: 1100, width: 64, height: 64), purpose: .prayer)
                try a.addPage(to: s, body: "Praying through Romans 8 this week.\nPrayer: That I would trust Him with the job\n"
                              + "**Answered:** Peace before the surgery", part: "study")
                model.changed()
            } catch {
                model.problem = "laneg-prayers: \(error)"
            }
        case "laneg-page":
            if let uid = laneGSermon, let s = model.actions.sermon(uid), let page = model.actions.items(in: s).first?.note { model.open(page) }
        case "laneg-box":
            if let uid = model.editing?.noteUID, let note = model.actions.note(uid),
               let drawing = DrawingFormat.references(in: model.actions.body(note)).first {
                model.editDrawing(drawing)
            }
        case "laneg-focus":
            if let uid = laneGSermon, let s = model.actions.sermon(uid),
               let item = model.actions.questions(of: s, purpose: .question).first(where: { $0.kind == .ink && $0.text.isEmpty }) {
                model.drawing = nil
                model.openQuestion(item)
            }
        case "laneg-today": model.showToday()
        case "laneg-ink":
            // Ink on Romans 8:28 as a Pencil might leave it: “called” circled with an arrow down from
            // it, “purpose” underlined in blue (strokes in ems from each word).
            guard let chapter = model.chapter, let verse = chapter.verses.first(where: { $0.number == 28 }) else { return true }
            let text = verse.text as NSString
            for (word, color, strokes) in [("called", "red", laneGCircle + laneGArrow), ("purpose", "blue", laneGUnderline)] {
                let r = text.range(of: word)
                guard r.location != NSNotFound else { continue }
                model.addInk(verse: 28, start: r.location, end: NSMaxRange(r),
                             strokes: strokes.map { InkStroke(color: color, width: ScriptureInks.width, points: $0) })
            }
            model.scriptureInk.undo = []
        case "laneg-inkmode": model.setInking(true)
        case "laneg-erasing": model.scriptureInk.erasing = true
        case let s where s.hasPrefix("laneg-textsize="):
            // This run only: the size the user had comes back as the app quits (DebugScene.putBackPreferences).
            if restoreOnQuit["fontSize"] == nil { restoreOnQuit["fontSize"] = .some(UserDefaults.standard.object(forKey: "fontSize")) }
            if let size = Double(s.dropFirst(15)) { model.fontSize = size }
        default: return false
        }
        return true
    }

    /// A loose circle round a word about 2.7 ems wide, an arrow down from it, an underline.
    static var laneGCircle: [[[Double]]] {
        [(0...36).map { i in
            let a = Double(i) / 36 * 2.15 * .pi - 0.3
            return [1.35 + cos(a) * 1.75, 0.72 + sin(a) * 0.72, 0.5]
        }]
    }
    static let laneGArrow: [[[Double]]] = [[[1.3, 1.5, 0.5], [1.15, 2.4, 0.6], [1.0, 3.3, 0.6]],
                                           [[0.7, 2.95, 0.5], [1.0, 3.35, 0.6], [1.35, 3.0, 0.5]]]
    static let laneGUnderline: [[[Double]]] = [[[-0.05, 1.3, 0.5], [1.6, 1.36, 0.6], [3.4, 1.3, 0.5]]]

    /// Renders that need a window (macOS), before the app quits.
    static func laneGHosted(_ model: AppModel, into dir: URL) async {
        #if os(macOS)
        guard let uid = laneGSermon else { return }
        await renderHosted("sermon-questions", ScrollView { SermonQuestions(sermonUID: uid).padding(16) }, model: model,
                           size: CGSize(width: 560, height: 760), into: dir)
        if let s = model.actions.sermon(uid), let item = model.actions.questions(of: s).first(where: { $0.kind == .ink }) {
            await renderHosted("question-sheet", QuestionSheet(item: item), model: model, size: CGSize(width: 520, height: 470), into: dir)
        }
        if let s = model.actions.sermon(uid), !model.actions.questions(of: s, purpose: .prayer).isEmpty {
            await renderHosted("sermon-prayers", ScrollView { SermonPrayers(sermonUID: uid).padding(16) }, model: model,
                               size: CGSize(width: 560, height: 760), into: dir)
            if let page = model.actions.items(in: s).first?.note {
                await renderHosted("note-questions-prayers", ScrollView { NoteQuestionsAndPrayers(note: page).padding(16) }, model: model,
                                   size: CGSize(width: 560, height: 900), into: dir)
            }
        }
        #endif
    }
}
#endif
