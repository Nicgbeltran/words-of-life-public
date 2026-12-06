import Foundation

#if DEBUG
/// `seed-page`: the chapter showing made a well-used one, for measuring what a save costs (lane N1's
/// Time Profiler runs, docs/lanes/n1-verse-blocks.md), on a scratch study only (`WOL_STORE_DIR`):
/// a highlight on every third verse, a mark of ink on a word of every other verse, room with three
/// lines of writing under four verses, a margin section with writing beside six, and three notes.
/// Every stroke is made from fixed numbers, so the run before a change and the run after it profile
/// the same page.
@MainActor
extension DebugScene {
    static func seedPageStep(_ step: String, _ model: AppModel) async -> Bool {
        guard step == "seed-page" || step == "seed-leaves" else { return false }
        guard Store.isScratch, let chapter = model.chapter else { return true }
        if step == "seed-leaves" {
            guard let anchor = try? StudyActions.anchor(in: chapter, start: 2, end: 2) else { return true }
            let pages = await Task.detached(priority: .utility) {
                (0..<4).map { page in
                    let strokes: [DrawingData.Stroke] = (0..<200).map { line in
                        let points: [[Double]] = (0..<180).map { point in
                            let x = 40.0 + Double(point % 90) * 13
                            let y = 40.0 + Double(line) * 7 + Double(point % 2) * 5
                            return [x, y, 0.5]
                        }
                        return DrawingData.Stroke(tool: "pen", color: page % 2 == 0 ? "blue" : "red", size: 4, points: points)
                    }
                    return DrawingData(width: 1300, height: 1500, paper: "grid", strokes: strokes)
                }
            }.value
            if let leaf = try? model.actions.addLeaf(anchor, title: "Scratch stack") {
                for page in pages { try? model.actions.writeLeaf(leaf, page: UUID().uuidString.lowercased(), baseline: [], drawing: page) }
            }
            model.changed(); return true
        }
        var seed: UInt64 = 1017
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31)
        }
        /// A scribbled word: a zigzag `width` across from (x, y), in whatever units the caller uses.
        func word(x: Double, y: Double, width: Double, height: Double) -> [[Double]] {
            (0...24).map { i in
                let t = Double(i) / 24
                return [x + t * width, y - (i % 2 == 0 ? 0 : height) * (0.6 + 0.4 * next()), 0.45 + 0.2 * next()]
            }
        }
        let actions = model.actions
        let lineEms = model.pageLineEms
        let verses = chapter.verses.filter { !$0.missing }.map(\.number)
        func anchor(_ v: Int) -> Anchor? {
            guard let text = chapter.verses.first(where: { $0.number == v })?.text else { return nil }
            // The verse's third word (or its first).
            let words = (text as NSString)
            var starts: [Int] = [0]
            for i in 0..<words.length where words.character(at: i) == 32 { starts.append(i + 1) }
            let start = starts.count > 2 ? starts[2] : 0
            var end = start
            while end < words.length, words.character(at: end) != 32 { end += 1 }
            return try? StudyActions.anchor(in: chapter, start: v, end: v, startOffset: start, endOffset: max(end, start + 1))
        }
        // Highlights on every third verse.
        let colors = ["gold", "green", "blue", "rose", "purple"]
        for (i, v) in verses.enumerated() where i % 3 == 0 {
            model.selection = .init(start: v, end: v)
            model.highlight(colors[i % colors.count])
        }
        model.selection = nil
        // Ink on a word of every other verse: an underline and a tick, as written by hand.
        for (i, v) in verses.enumerated() where i % 2 == 1 {
            guard let a = anchor(v) else { continue }
            let under = InkStroke(color: i % 4 == 1 ? "red" : "blue", width: 0.07,
                                  points: word(x: 0, y: 1.25, width: 3.2, height: 0.08), tool: "pen")
            let tick = InkStroke(color: "red", width: 0.07, points: word(x: -0.4, y: 0.2, width: 0.3, height: 0.5), tool: "pen")
            _ = try? actions.addInk(on: a, strokes: [under, tick])
        }
        // Room with three lines of writing under four verses.
        for v in [4, 11, 18, 28] where verses.contains(v) {
            guard let room = try? actions.makeRoom(book: chapter.book, chapter: chapter.chapter, start: v, end: v, lines: 6, lineEms: lineEms)
            else { continue }
            var strokes: [DrawingData.Stroke] = []
            for line in 0..<3 {
                var x = 20.0
                let y = (Double(line) + 0.75) * lineEms * PageWritings.referenceEm
                while x < 640 {
                    let w = 50 + 70 * next()
                    strokes.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 2.2, points: word(x: x, y: y, width: w, height: 9)))
                    x += w + 14
                }
            }
            try? actions.write(room, strokes: strokes, height: room.height)
        }
        // A margin section with writing beside six verses.
        for v in [2, 9, 15, 22, 31, 37] where verses.contains(v) {
            guard let section = try? actions.addSection(book: chapter.book, chapter: chapter.chapter, start: v, end: v, height: 0) else { continue }
            var strokes: [DrawingData.Stroke] = []
            for line in 0..<4 {
                var x = 8.0
                let y = (Double(line) + 0.75) * lineEms * PageWritings.referenceEm
                while x < 190 {
                    let w = 30 + 40 * next()
                    strokes.append(DrawingData.Stroke(tool: "pen", color: "blue", size: 2.0, points: word(x: x, y: y, width: w, height: 8)))
                    x += w + 10
                }
            }
            let lowest = PageWritings.bounds(strokes).map(\.maxY).max() ?? 0
            try? actions.write(section, strokes: strokes, height: (Double(lowest) + lineEms))
        }
        // Three notes, so their pens and lines under the words show.
        for v in [6, 14, 26] where verses.contains(v) {
            guard let a = try? StudyActions.anchor(in: chapter, start: v, end: v + 1 <= (verses.last ?? v) ? v + 1 : v) else { continue }
            _ = try? actions.newNote(a, body: "Seeded note on verse \(v) for the profile.")
        }
        model.changed()
        return true
    }
}
#endif
