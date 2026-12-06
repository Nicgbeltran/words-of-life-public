import Foundation

// Claude's ops on writing on the page (PageWriting.swift; docs/claude-ops.md › Writing on the page):
// fold or open a margin section (or a chapter's), rename its heading, remove or restore a piece, open
// room under a verse with as many lines as asked (Make room), size room in lines, add a section with
// a heading or typed lines, set a section's typed lines (the Mac's margin lines, as he asks), and bring
// back the strokes last erased from a piece (his own, kept as removals; lane N2).
// Claude never writes strokes: the ink is the author's.
extension ClaudeOps {
    static let pageWritingOpNames: Set<String> = ["pageWriting"]

    func checkPageWritingOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "writing", "fold", "title", "remove", "restore", "foldAll", "passage", "openRoom", "lines", "section", "text",
                                    "earlier", "side"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the pageWriting op") }
        func text(_ key: String) -> String? {
            guard let value = op[key], !(value is NSNull) else { return nil }
            let t = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        func did(_ detail: String, _ made: [String: String] = [:]) -> Outcome { Outcome(index: index, op: name, status: "did", detail: detail, made: made) }
        func step(_ detail: String, _ run: @escaping () throws -> Outcome) -> Step {
            Step(outcome: Outcome(index: index, op: name, status: "did", detail: detail), run: run)
        }
        func skip(_ detail: String) -> Step { Step(outcome: Outcome(index: index, op: name, status: "skip", detail: detail), run: nil) }
        let lineEms = PageWritings.lineEms(ReadingLook.shared.style)

        // How many ruled lines, when given (openRoom, or sizing a room).
        func lineCount() throws -> Int? {
            guard let value = op["lines"], !(value is NSNull) else { return nil }
            guard let n = value as? Int, (1...PageWritings.mostLines).contains(n) else {
                throw Problem.message("“lines”: 1 to \(PageWritings.mostLines)")
            }
            return n
        }
        // Room opened on purpose under a passage's last verse (Make room): `lines` high, or room already
        // there set to that size (never below its writing).
        if let passage = text("openRoom") {
            let (chapter, start, end) = try verses(passage)
            let asked = try lineCount()
            let lines = asked ?? PageWritings.roomLines
            plan.touched.insert("\(chapter.book)|\(chapter.chapter)")
            let where_ = "\(chapter.book) \(chapter.chapter):\(end)"
            return step("Open room under \(where_)") {
                let room: PageWriting
                if asked != nil {
                    room = try actions.makeRoom(book: chapter.book, chapter: chapter.chapter, start: start, end: end, lines: lines,
                                                lineEms: lineEms)
                } else {
                    room = try actions.openRoom(book: chapter.book, chapter: chapter.chapter, start: start, end: end, lines: lines,
                                                lineEms: lineEms, keep: true)
                }
                let now = PageWritings.lines(height: room.height, lineEms: lineEms)
                return did("Opened room under \(where_) (\(PageWritings.linesLabel(now)), kept open while empty)", ["writing": room.uid])
            }
        }
        // A margin section with a heading, typed lines, or both.
        if let passage = text("section") {
            let (chapter, start, end) = try verses(passage)
            let title = try StudyActions.checkedTitle(text("title") ?? "")
            let typed = try PageWritings.checkedText(op["text"] as? String ?? "")
            guard !title.isEmpty || !typed.isEmpty else {
                throw Problem.message("A new margin section needs its heading (“title”) or typed lines (“text”)")
            }
            // Which margin (lane side-margins): "left", or the right margin when left out.
            let side: PageWritings.Side
            switch text("side") {
            case nil, "right": side = .right
            case "left": side = .left
            default: throw Problem.message("“side”: \"left\" or \"right\"")
            }
            plan.touched.insert("\(chapter.book)|\(chapter.chapter)")
            let name = title.isEmpty ? "with typed lines" : "“\(title)”"
            let margin = side == .left ? "the left margin" : "the margin"
            return step("Add a section in \(margin) \(name) beside \(chapter.book) \(chapter.chapter):\(start)") {
                let section = try actions.addSection(book: chapter.book, chapter: chapter.chapter, start: start, end: end, title: title,
                                                     text: typed, height: typed.isEmpty ? lineEms * 2 : 0, side: side)
                return did("Added a section in \(margin) \(name) beside \(section.reference)", ["writing": section.uid])
            }
        }
        // Fold or open a chapter's sections.
        if let fold = op["foldAll"] as? Bool {
            guard let passage = text("passage") else { throw Problem.message("foldAll needs the chapter (“passage”)") }
            let (chapter, _, _) = try verses(passage)
            let sections = actions.pageWritings(book: chapter.book, chapter: chapter.chapter).filter { $0.kind == .margin && $0.folded != fold }
            if sections.isEmpty { return skip("Every margin section on \(chapter.book) \(chapter.chapter) is \(fold ? "folded" : "open") already") }
            plan.touched.insert("\(chapter.book)|\(chapter.chapter)")
            return step("\(fold ? "Fold" : "Open") \(sections.count) margin sections on \(chapter.book) \(chapter.chapter)") {
                try actions.fold(sections, fold)
                return did("\(fold ? "Folded" : "Opened") \(sections.count) margin sections on \(chapter.book) \(chapter.chapter)")
            }
        }
        guard let ref = text("writing") else {
            throw Problem.message("pageWriting needs “writing” (an ID from page_writing), “openRoom”, “section” or “foldAll”")
        }
        let found = try byID(actions.fetch(PageWriting.self), ref, uid: \.uid, what: "writing")
        plan.touched.insert("\(found.book)|\(found.chapter)")
        let piece = found.kind == .margin ? "the margin section on \(found.reference)" : "the room under \(found.reference)"
        // The strokes last erased (an eraser or a save over it took them), added back; nothing it holds goes.
        if let value = op["earlier"] {
            guard value as? Bool == true else { throw Problem.message("“earlier”: true brings back strokes its earlier writing had") }
            guard Set(op.keys).isSubset(of: ["op", "writing", "earlier"]) else {
                throw Problem.message("Bring back earlier writing by itself (“earlier” alone)")
            }
            if found.removedAt != nil { return skip("\(piece.prefix(1).uppercased() + piece.dropFirst()) is removed (restore it first)") }
            // Its standing removals, or (before it moves into pieces) earlier versions an older build
            // kept, which the move turns into removals (lane N2).
            guard !actions.standingRemovals(found.uid).isEmpty || actions.earlierToBringBack(found) != nil else {
                return skip("No earlier writing of \(piece) has strokes it doesn't hold now")
            }
            return step("Bring back the writing last erased from \(piece)") {
                let before = PageWritings.strokes(actions.drawnDrawing(found)).count
                guard try actions.bringBackEarlier(found, lineEms: lineEms) else {
                    return Outcome(index: index, op: name, status: "skip", detail: "Nothing earlier is missing from \(piece)")
                }
                let count = PageWritings.strokes(actions.drawnDrawing(found)).count - before
                return did("Brought back \(count == 1 ? "1 stroke" : "\(count) strokes") last erased from \(piece) (what it holds stays; again brings back the erasing before)",
                           ["writing": found.uid])
            }
        }
        if op["restore"] as? Bool == true {
            if found.removedAt == nil { return skip("\(piece.prefix(1).uppercased() + piece.dropFirst()) isn't removed") }
            return step("Restore \(piece)") {
                try actions.remove(found, restore: true)
                return did("Restored \(piece)", ["writing": found.uid])
            }
        }
        if op["remove"] as? Bool == true {
            if found.removedAt != nil { return skip("\(piece.prefix(1).uppercased() + piece.dropFirst()) is removed already") }
            return step("Remove \(piece) (restorable)") {
                try actions.remove(found)
                return did("Removed \(piece); pageWriting restore brings it back", ["writing": found.uid])
            }
        }
        // Room set to a number of ruled lines (never below its writing; never deletes it).
        if let asked = try lineCount() {
            guard found.kind == .room else { throw Problem.message("Only room under a verse is sized in “lines”") }
            guard op["fold"] == nil, op["title"] == nil else { throw Problem.message("Size room by itself (“lines” alone)") }
            if found.removedAt != nil { return skip("\(piece.prefix(1).uppercased() + piece.dropFirst()) is removed (restore it first)") }
            let target = PageWritings.roomLines(asked, least: PageWritings.leastLines(actions.drawnDrawing(found), lineEms: lineEms))
            let now = PageWritings.lines(height: found.height, lineEms: lineEms)
            if target == now && found.keep { return skip("\(piece.prefix(1).uppercased() + piece.dropFirst()) is \(PageWritings.linesLabel(now)) already") }
            let note = target != asked ? " (its writing needs \(PageWritings.linesLabel(target)))" : ""
            return step("Make \(piece) \(PageWritings.linesLabel(target))\(note)") {
                let lines = try actions.resizeRoom(found, lines: asked, lineEms: lineEms)
                return did("Made \(piece) \(PageWritings.linesLabel(lines))\(note)", ["writing": found.uid])
            }
        }
        var changes: [String] = []
        var fold: Bool?
        if let value = op["fold"] {
            guard let f = value as? Bool else { throw Problem.message("“fold”: true or false") }
            guard found.kind == .margin else { throw Problem.message("Only margin sections fold") }
            if f != found.folded { fold = f; changes.append(f ? "fold it" : "open it") }
        }
        var title: String?
        if op["title"] != nil {
            guard found.kind == .margin else { throw Problem.message("Only margin sections have headings") }
            let t = try StudyActions.checkedTitle(op["title"] as? String ?? "")
            if t != found.title { title = t; changes.append(t.isEmpty ? "take its heading off" : "head it “\(t)”") }
        }
        var typed: String?
        if op["text"] != nil {
            guard found.kind == .margin else { throw Problem.message("Only margin sections have typed lines") }
            guard op["text"] is String || op["text"] is NSNull else { throw Problem.message("“text”: the typed lines (\"\" for none)") }
            let t = try PageWritings.checkedText(op["text"] as? String ?? "")
            if t != (found.text ?? "") { typed = t; changes.append(t.isEmpty ? "take its typed lines off" : "type “\(PageWritings.firstWords(t))”") }
        }
        if changes.isEmpty { return skip("\(piece.prefix(1).uppercased() + piece.dropFirst()) is so already") }
        return step("Change \(piece): " + changes.joined(separator: ", ")) {
            if let title { try actions.retitle(found, title) }
            if let typed { try actions.type(found, typed) }
            if let fold { try actions.fold([found], fold) }
            return did("Changed \(piece): " + changes.joined(separator: ", "), ["writing": found.uid])
        }
    }
}
