import Foundation

#if DEBUG
@MainActor
extension DebugScene {
    /// Only synthetic personal rows, only in an explicitly selected scratch study.
    static func historyStep(_ step: String, _ model: AppModel) async -> Bool {
        guard step == "history-seed" || step == "history-note" else { return false }
        guard Store.isScratch, let chapter = model.chapter else { return true }
        do {
            let actions = model.actions
            if step == "history-note" {
                if let note = actions.fetch(Note.self).first(where: { $0.title == "N7 history proof" }) { model.open(note) }
                return true
            }
            let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
            if !actions.fetch(Note.self).contains(where: { $0.title == "N7 history proof" }) {
                let note = try actions.newNote(anchor, body: "Earlier synthetic words", title: "N7 history proof")
                _ = try actions.edit(note, from: actions.current(note), body: "Later synthetic words")
                let length = (anchor.quote.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "").utf16.count
                let word = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 0, endOffset: max(1, length))
                _ = try actions.highlight(word, color: "gold", style: HighlightStyle.keyWord)
                let room = try actions.makeRoom(book: chapter.book, chapter: chapter.chapter, start: 2, end: 2, lines: 4, lineEms: model.pageLineEms)
                let one = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[40, 30, 0.5], [210, 30, 0.5]])
                let two = DrawingData.Stroke(tool: "pen", color: "blue", size: 2, points: [[40, 60, 0.5], [180, 60, 0.5]])
                try actions.write(room, strokes: [one], height: room.height)
                try actions.write(room, strokes: [one, two], height: room.height)
            }
            model.changed()
        } catch { model.problem = "History proof: \(error.localizedDescription)" }
        return true
    }
}
#endif
