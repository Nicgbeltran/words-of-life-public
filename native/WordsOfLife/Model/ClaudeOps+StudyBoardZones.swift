import Foundation

/// Lane study-board-zones (docs/claude-ops.md › Study boards): Claude's ops for a book's board and its
/// zones. None deletes for good, and none writes ink (Claude never draws).
/// - `renameStudyBoard {board, title}`
/// - `setStudyBoardBook {board, book}`: changes the board's book, never empties it.
/// - `studyBoardZone {board, zone?, title?, chapters?, x?, y?, width?, height?, remove?, restore?, as?}`:
///   with no `zone`, makes one (title, chapters and a place are needed); with `zone` (its id, its name on
///   the board, or an alias from earlier in the batch), renames it, changes its chapters, moves or sizes
///   it, removes it (`remove: true`; its ink stays) or restores it (`restore: true`).
extension ClaudeOps {
    private func boardBook(forKey key: String, plan: Plan) -> String {
        if let book = plan.boardBooks[key] { return book }
        return actions.studyBoard(key).map { actions.boardBook($0) } ?? ""
    }

    func checkRenameStudyBoard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        guard Set(op.keys).isSubset(of: ["op", "board", "title"]) else { throw Problem.message("Unknown field in renameStudyBoard (board, title)") }
        guard let boardRef = op["board"] as? String, plannedBoardKey(boardRef, plan: plan) != nil else {
            throw Problem.message("No study board “\(op["board"] as? String ?? "")”")
        }
        let title = (op["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { throw Problem.message("“title” must be 1–160 characters") }
        if let board = resolveLiveBoard(boardRef, plan: plan), board.title == title {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "The board is already “\(title)”", made: ["board": board.uid]), run: nil)
        }
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Rename study board “\(boardRef)” to “\(title)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            try actions.renameStudyBoard(board, title: title)
            return Outcome(index: index, op: name, status: "did", detail: "Renamed the board “\(title)”", made: ["board": board.uid])
        }
    }

    func checkSetStudyBoardBook(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        guard Set(op.keys).isSubset(of: ["op", "board", "book"]) else { throw Problem.message("Unknown field in setStudyBoardBook (board, book)") }
        guard let boardRef = op["board"] as? String, let key = plannedBoardKey(boardRef, plan: plan) else {
            throw Problem.message("No study board “\(op["board"] as? String ?? "")”")
        }
        let book = (op["book"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !book.isEmpty else { throw Problem.message("A board's book can be changed, never emptied") }
        guard StudyBoards.isBook(book) else { throw Problem.message("“\(book)” isn’t a book of the Bible") }
        if boardBook(forKey: key, plan: plan) == book {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "The board is already \(book)'s"), run: nil)
        }
        plan.boardBooks[key] = book
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Make “\(boardRef)” a board for \(book)")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            try actions.setStudyBoardBook(board, book: book)
            return Outcome(index: index, op: name, status: "did", detail: "“\(board.title)” is now a board for \(book)", made: ["board": board.uid])
        }
    }

    /// Chapters as "5-7", "5, 7, 9" or [5, 7, 9].
    private func zoneChapters(_ value: Any?, book: String) throws -> [Int]? {
        switch value {
        case nil: return nil
        case let text as String: return try StudyBoards.parseChapters(text, book: book)
        case let numbers as [NSNumber]:
            guard numbers.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == Double($0.intValue) }) else {
                throw Problem.message("“chapters” are whole numbers")
            }
            return try StudyBoards.checkedChapters(numbers.map(\.intValue), book: book)
        default: throw Problem.message("“chapters” is \"5-7\", \"5, 7, 9\" or [5, 7, 9]")
        }
    }

    private func number(_ op: [String: Any], _ key: String) throws -> Double? {
        guard let value = op[key] else { return nil }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else {
            throw Problem.message("“\(key)” must be a number")
        }
        return n.doubleValue
    }

    func checkStudyBoardZone(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "board", "zone", "title", "chapters", "x", "y", "width", "height", "remove", "restore", "as"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in studyBoardZone (board, zone, title, chapters, x, y, width, height, remove, restore, as)")
        }
        guard let boardRef = op["board"] as? String, let key = plannedBoardKey(boardRef, plan: plan) else {
            throw Problem.message("No study board “\(op["board"] as? String ?? "")”")
        }
        let book = boardBook(forKey: key, plan: plan)
        guard !book.isEmpty else { throw Problem.message("Give the board a book to make zones (setStudyBoardBook)") }
        let remove = op["remove"] as? Bool == true, restore = op["restore"] as? Bool == true
        guard !(remove && restore) else { throw Problem.message("Remove or restore, not both") }
        let title = (op["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let title { _ = try StudyActions.checkedTitle(title) }
        let chapters = try zoneChapters(op["chapters"], book: book)
        let x = try number(op, "x"), y = try number(op, "y"), width = try number(op, "width"), height = try number(op, "height")
        let alias = (op["as"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let zoneRef = (op["zone"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !zoneRef.isEmpty else {
            // A new zone.
            guard !remove, !restore else { throw Problem.message("Name the zone to remove or restore") }
            guard let title, !title.isEmpty else { throw Problem.message("A new zone needs its “title”") }
            guard let chapters else { throw Problem.message("A new zone needs its “chapters”") }
            guard let x, let y, let width, let height else { throw Problem.message("A new zone needs its place: x, y, width, height") }
            _ = try StudyBoards.checkedFrame(x: x, y: y, width: width, height: height)
            let nameKey = key + "|" + title.lowercased()
            if let board = actions.studyBoard(key), let existing = actions.boardZones(board).first(where: { $0.leaf?.title.caseInsensitiveCompare(title) == .orderedSame }) {
                if let alias, !alias.isEmpty { plan.madeZones[alias] = existing.place.id }
                return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "The zone “\(title)” is already on the board",
                                             made: ["board": board.uid, "zone": existing.place.id]), run: nil)
            }
            guard plan.plannedZones.insert(nameKey).inserted else { throw Problem.message("The zone “\(title)” is made twice in this batch") }
            if let alias, !alias.isEmpty { plan.plannedZones.insert("alias:" + alias) }
            let label = "\(book) \(StudyBoards.chaptersLabel(chapters))"
            return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Make the zone “\(title)” (\(label)) on “\(boardRef)”")) {
                guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
                let leaf = try actions.addBoardZone(board, title: title, chapters: chapters, x: x, y: y, width: width, height: height)
                plan.madeZones[nameKey] = leaf.uid
                if let alias, !alias.isEmpty { plan.madeZones[alias] = leaf.uid }
                return Outcome(index: index, op: name, status: "did", detail: "Made the zone “\(title)” (\(label))", made: ["board": board.uid, "zone": leaf.uid])
            }
        }

        // An existing zone, or one made earlier in the batch.
        func resolve(_ board: StudyBoard) -> WritingLeaf? {
            if let uid = plan.madeZones[zoneRef] ?? plan.madeZones[key + "|" + zoneRef.lowercased()], let leaf = actions.leaf(uid) { return leaf }
            let all = actions.boardLeaves(board).filter { $0.kind == StudyBoards.zoneKind }
            return all.first { $0.uid == zoneRef } ?? all.first { $0.title.caseInsensitiveCompare(zoneRef) == .orderedSame && $0.removedAt == nil }
                ?? all.first { $0.title.caseInsensitiveCompare(zoneRef) == .orderedSame }
        }
        let planned = plan.madeZones[zoneRef] != nil || plan.plannedZones.contains(key + "|" + zoneRef.lowercased())
            || plan.plannedZones.contains("alias:" + zoneRef)
        if !planned {
            guard let board = actions.studyBoard(key), let leaf = resolve(board) else { throw Problem.message("No zone “\(zoneRef)” on study board “\(boardRef)”") }
            if remove, leaf.removedAt != nil { return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "The zone “\(leaf.title)” is already removed"), run: nil) }
            if restore, leaf.removedAt == nil { return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "The zone “\(leaf.title)” is on the board"), run: nil) }
            if !remove, !restore, leaf.removedAt != nil { throw Problem.message("Restore the zone “\(leaf.title)” first") }
        }
        let place = [x, y, width, height].contains { $0 != nil }
        guard remove || restore || title != nil || chapters != nil || place else {
            throw Problem.message("Say what to change: title, chapters, x, y, width, height, remove or restore")
        }
        let what = remove ? "Remove" : restore ? "Restore" : "Change"
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "\(what) the zone “\(zoneRef)” on “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            guard let leaf = resolve(board) else { throw Problem.message("No zone “\(zoneRef)” on study board “\(boardRef)”") }
            if remove || restore {
                try actions.removeBoardZone(board, zone: leaf, restore: restore)
            } else {
                if let title { try actions.renameBoardZone(leaf, title) }
                if let chapters { try actions.setBoardZoneChapters(leaf, chapters) }
                if place { try actions.placeBoardZone(board, zone: leaf.uid, x: x, y: y, width: width, height: height) }
            }
            if let alias, !alias.isEmpty { plan.madeZones[alias] = leaf.uid }
            return Outcome(index: index, op: name, status: "did", detail: "\(what == "Change" ? "Changed" : what + "d") the zone “\(leaf.title)”",
                           made: ["board": board.uid, "zone": leaf.uid])
        }
    }
}
