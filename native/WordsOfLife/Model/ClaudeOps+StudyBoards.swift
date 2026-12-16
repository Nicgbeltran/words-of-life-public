import Foundation

/// Full non-destructive Study Board ops for Claude (Wave 4, Decision 214, docs/claude-ops.md):
/// - `createStudyBoard`: creates a Study Board (skips duplicates within the store OR earlier in the same batch).
/// - `addStudyBoardCard`: pins a passage, note, clipping, or text card onto a board.
/// - `moveStudyBoardCard`: moves an existing live card to new (x, y) coordinates.
/// - `resizeStudyBoardCard`: sizes a live card (its width, 120–600; the card scales whole about its centre). A text card
///   re-wraps to the width at the usual type and takes a least `height` too (lane board-text-boxes).
/// - `editStudyBoardCard`: a text card's words or any card's colour; `expected` refuses when the words moved on.
/// - `connectStudyBoardCards`: draws a labeled arrow (optional `as` alias) between two validated cards on the same board (spawning a synced `PassageLink` for distinct passages).
/// - `removeStudyBoardCard` / `restoreStudyBoardCard`: soft-tombstone removal and recovery.
/// - `removeStudyBoardArrow` / `restoreStudyBoardArrow`: soft-tombstone removal and recovery.
/// Nothing is ever deleted for good, and every op simulates full sequential card/arrow lifecycle
/// and capacity limits (250 cards / 400 arrows) strictly during dry-run BEFORE any op executes.
extension ClaudeOps {
    static let studyBoardOpNames: Set<String> = [
        "createStudyBoard",
        "addStudyBoardCard",
        "moveStudyBoardCard",
        "resizeStudyBoardCard",
        "editStudyBoardCard",
        "connectStudyBoardCards",
        "removeStudyBoardCard",
        "restoreStudyBoardCard",
        "removeStudyBoardArrow",
        "restoreStudyBoardArrow",
        "renameStudyBoard",
        "setStudyBoardBook",
        "studyBoardZone",
    ]

    func checkStudyBoardOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        switch name {
        case "createStudyBoard": return try checkCreateStudyBoard(index, name, op, plan)
        case "addStudyBoardCard": return try checkAddStudyBoardCard(index, name, op, plan)
        case "moveStudyBoardCard": return try checkMoveStudyBoardCard(index, name, op, plan)
        case "resizeStudyBoardCard": return try checkResizeStudyBoardCard(index, name, op, plan)
        case "editStudyBoardCard": return try checkEditStudyBoardCard(index, name, op, plan)
        case "connectStudyBoardCards": return try checkConnectStudyBoardCards(index, name, op, plan)
        case "removeStudyBoardCard": return try checkRemoveOrRestoreCard(index, name, op, plan, restore: false)
        case "restoreStudyBoardCard": return try checkRemoveOrRestoreCard(index, name, op, plan, restore: true)
        case "removeStudyBoardArrow": return try checkRemoveOrRestoreArrow(index, name, op, plan, restore: false)
        case "restoreStudyBoardArrow": return try checkRemoveOrRestoreArrow(index, name, op, plan, restore: true)
        case "renameStudyBoard": return try checkRenameStudyBoard(index, name, op, plan)
        case "setStudyBoardBook": return try checkSetStudyBoardBook(index, name, op, plan)
        case "studyBoardZone": return try checkStudyBoardZone(index, name, op, plan)
        default: throw Problem.message("Unknown study board op “\(name)”")
        }
    }

    /// Canonical planning key for a board reference (existing UID or lowercased planned title).
    func plannedBoardKey(_ ref: String, plan: Plan) -> String? {
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let mapped = plan.boardAliasToPlanKey[trimmed] { return mapped }
        if let existing = actions.studyBoards().first(where: { $0.uid == trimmed || $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing.uid
        }
        let lower = trimmed.lowercased()
        if plan.boardTitles.contains(lower) { return "planned:\(lower)" }
        return nil
    }

    func resolveLiveBoard(_ ref: String, plan: Plan) -> StudyBoard? {
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mapped = plan.madeBoards[trimmed], let found = actions.studyBoard(mapped) { return found }
        if let mapped = plan.madeBoards[trimmed.lowercased()], let found = actions.studyBoard(mapped) { return found }
        return actions.studyBoards().first { $0.uid == trimmed || $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    /// Lazily hydrates sequential planning state for an existing board on first touch in a batch.
    private func ensureBoardLoaded(_ key: String, plan: Plan) {
        guard !plan.boardPlannedCardLoaded.contains(key) else { return }
        plan.boardPlannedCardLoaded.insert(key)
        if !key.hasPrefix("planned:"), let b = actions.studyBoard(key) {
            for c in actions.boardCards(b, includeDeleted: true) {
                if c.deletedAt == nil {
                    plan.boardPlannedLiveCards[key, default: []].insert(c.id)
                } else {
                    plan.boardPlannedRemovedCards[key, default: []].insert(c.id)
                }
            }
            for a in actions.boardArrows(b, includeDeleted: true) {
                plan.boardPlannedArrows[key, default: [:]][a.id] = (
                    from: a.fromCardID,
                    to: a.toCardID,
                    live: a.deletedAt == nil,
                    removedByCardID: a.removedByCardID
                )
            }
        }
    }

    private func liveCardCount(forBoardKey key: String, plan: Plan) -> Int {
        ensureBoardLoaded(key, plan: plan)
        return (plan.boardPlannedLiveCards[key] ?? []).count
    }

    private func liveArrowCount(forBoardKey key: String, plan: Plan) -> Int {
        ensureBoardLoaded(key, plan: plan)
        return (plan.boardPlannedArrows[key] ?? [:]).values.filter(\.live).count
    }

    private func checkCreateStudyBoard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "title", "summary", "book", "as"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in createStudyBoard (title, summary, book, as)")
        }
        // A book's board (lane study-board-zones): its title is the book's name unless one is given.
        let book = (op["book"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !book.isEmpty, !StudyBoards.isBook(book) { throw Problem.message("“\(book)” isn’t a book of the Bible") }
        guard let rawTitle = (op["title"] as? String) ?? (book.isEmpty ? nil : book) else { throw Problem.message("“title” or “book” is required") }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? book : rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { throw Problem.message("“title” must be 1–160 characters") }
        let summary = (op["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let alias = (op["as"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = title.lowercased()

        // A book's board asked for by its book alone is the one already made for that book, whatever it
        // has been retitled (lane study-board-zones); otherwise a board is known by its title.
        let titled = (op["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let sameBook = book.isEmpty || titled ? nil : actions.studyBoards().first { actions.boardBook($0) == book }
        if let existing = sameBook ?? actions.studyBoards().first(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
            if let alias, !alias.isEmpty {
                plan.boardAliasToPlanKey[alias] = existing.uid
                plan.madeBoards[alias] = existing.uid
            }
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "Study board “\(existing.title)” already exists", made: ["board": existing.uid]), run: nil)
        }
        if plan.boardTitles.contains(lower) {
            let planKey = "planned:\(lower)"
            if let alias, !alias.isEmpty { plan.boardAliasToPlanKey[alias] = planKey }
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "Study board “\(title)” is already created earlier in this batch")) {
                if let alias, !alias.isEmpty, let uid = plan.madeBoards[lower] {
                    plan.madeBoards[alias] = uid
                }
                return Outcome(index: index, op: name, status: "skip", detail: "Study board “\(title)” already created earlier in this batch",
                               made: plan.madeBoards[lower].map { ["board": $0] } ?? [:])
            }
        }

        let planKey = "planned:\(lower)"
        plan.boardTitles.insert(lower)
        plan.boardBooks[planKey] = book
        if let alias, !alias.isEmpty { plan.boardAliasToPlanKey[alias] = planKey }

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Create study board “\(title)”" + (book.isEmpty ? "" : " for \(book)"))) {
            let board = try actions.createStudyBoard(title: title, summary: summary, book: book)
            if let alias, !alias.isEmpty { plan.madeBoards[alias] = board.uid }
            plan.madeBoards[lower] = board.uid
            return Outcome(index: index, op: name, status: "did", detail: "Created study board “\(board.title)”", made: ["board": board.uid])
        }
    }

    private func checkAddStudyBoardCard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "board", "kind", "title", "body", "book", "chapter", "start", "end", "x", "y", "width", "height", "color", "as", "place"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in addStudyBoardCard")
        }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan) else {
            throw Problem.message("No study board “\(op["board"] as? String ?? "")”")
        }
        ensureBoardLoaded(boardKey, plan: plan)
        guard liveCardCount(forBoardKey: boardKey, plan: plan) < StudyBoards.maxCardsPerBoard else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards")
        }

        let kindRaw = (op["kind"] as? String ?? "passage").lowercased()
        guard let kind = StudyBoardCard.Kind(rawValue: kindRaw) else {
            throw Problem.message("“kind” must be passage, note, clipping, or text")
        }
        let book = (op["book"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let chapter = (op["chapter"] as? NSNumber)?.intValue
        let start = (op["start"] as? NSNumber)?.intValue
        let end = (op["end"] as? NSNumber)?.intValue ?? start
        if kind == .passage {
            guard let b = book, !b.isEmpty, let c = chapter, c > 0, let s = start, s > 0, (end ?? s) >= s else {
                throw Problem.message("A passage card requires book, chapter, and valid start/end verses")
            }
        }
        let defaultTitle: String = {
            if kind == .passage, let b = book, let c = chapter, let s = start {
                let e = end ?? s
                return e == s ? "\(b) \(c):\(s)" : "\(b) \(c):\(s)–\(e)"
            }
            // A card of words needs no title; one with neither is still called something.
            return (op["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Card" : ""
        }()
        let title = ((op["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? defaultTitle
        let body = (op["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let x = (op["x"] as? NSNumber)?.doubleValue ?? 120.0
        let y = (op["y"] as? NSNumber)?.doubleValue ?? 120.0
        guard x.isFinite, y.isFinite else { throw Problem.message("Card coordinates x and y must be finite numbers") }
        // Lane board-card-grip: a card's size, as its corner grip gives it.
        let width = try Self.cardWidth(op["width"]) ?? StudyBoards.cardBase
        let height = try Self.cardHeight(op["height"], kind: kind) ?? 0
        let color = (op["color"] as? String)?.lowercased() ?? "gold"
        // Lane board-zones-pin: `place: "chapter"` pins a passage as the selection bar's Pin does, into its
        // chapter's zone on a book's board, a zone made for a chapter with none (decision 262 amended; Book notes
        // only while a zone is still arriving or the sheet is full); x and y are then the pin's, not given. His
        // landing point is view state and never reaches an op (lane board-add-verses).
        let place = (op["place"] as? String)?.lowercased()
        guard place == nil || place == "chapter" else { throw Problem.message("“place” is “chapter” or left out") }
        if place == "chapter" {
            guard kind == .passage else { throw Problem.message("Only a passage card is placed by chapter") }
            guard op["x"] == nil, op["y"] == nil else { throw Problem.message("A card placed by chapter takes no x or y") }
            guard op["width"] == nil else { throw Problem.message("A card placed by chapter is the usual size; size it after with resizeStudyBoardCard") }
        }
        let alias = (op["as"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plannedCardID = (alias?.isEmpty == false) ? alias! : "anon-card-\(index)"
        plan.boardPlannedLiveCards[boardKey, default: []].insert(plannedCardID)
        plan.boardPlannedRemovedCards[boardKey, default: []].remove(plannedCardID)

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Add \(title.isEmpty ? "an untitled card" : "card “\(title)”") to study board “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else {
                throw Problem.message("Study board “\(boardRef)” not found")
            }
            var cardBody = body
            if kind == .passage, cardBody.isEmpty, let b = book, let c = chapter, let s = start {
                let verses = model.library.verses(b, c, s, end ?? s, 6)
                cardBody = verses.map { "\($0.verse) \($0.text)" }.joined(separator: " ")
            }
            let added: StudyBoardCard
            if place == "chapter", let b = book, let c = chapter, let s = start {
                added = try actions.pinPassage(board, book: b, chapter: c, start: s, end: end ?? s, text: cardBody,
                                               title: op["title"] as? String, color: (op["color"] as? String).map { _ in color }).card
            } else {
                var card = StudyBoardCard(
                    kind: kind,
                    title: title,
                    body: cardBody,
                    book: book,
                    chapter: chapter,
                    start: start,
                    end: end,
                    x: x,
                    y: y,
                    width: width,
                    color: color
                )
                card.height = height
                if kind == .text { card.wordsAt = .now }
                added = try actions.addStudyBoardCard(board, card: card)
            }
            if let alias, !alias.isEmpty { plan.madeBoardCards[alias] = added.id }
            return Outcome(index: index, op: name, status: "did", detail: "Added card “\(added.name)” to “\(board.title)”",
                           made: ["board": board.uid, "card": added.id])
        }
    }

    private func checkMoveStudyBoardCard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "board", "card", "x", "y"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in moveStudyBoardCard (board, card, x, y)")
        }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan),
              let cardRef = op["card"] as? String, !cardRef.isEmpty,
              let x = (op["x"] as? NSNumber)?.doubleValue, let y = (op["y"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite else {
            throw Problem.message("moveStudyBoardCard requires board, card, and finite x, y")
        }
        ensureBoardLoaded(boardKey, plan: plan)
        guard (plan.boardPlannedLiveCards[boardKey] ?? []).contains(cardRef) else {
            throw Problem.message("No live card “\(cardRef)” on study board “\(boardRef)”")
        }
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Move card “\(cardRef)” on “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            let cid = plan.madeBoardCards[cardRef] ?? cardRef
            try actions.moveStudyBoardCard(board, cardID: cid, x: x, y: y)
            return Outcome(index: index, op: name, status: "did", detail: "Moved card on “\(board.title)”", made: ["board": board.uid, "card": cid])
        }
    }

    /// A card's width from an op: nil when not given; a problem unless a finite number in the grip's range.
    static func cardWidth(_ value: Any?) throws -> Double? {
        guard let value else { return nil }
        guard let w = (value as? NSNumber)?.doubleValue, w.isFinite, StudyBoards.cardWidths.contains(w) else {
            throw Problem.message("“width” is \(Int(StudyBoards.cardWidths.lowerBound)) to \(Int(StudyBoards.cardWidths.upperBound)) board units (\(Int(StudyBoards.cardBase)) the usual)")
        }
        return w
    }

    /// A text card's least height from an op: nil when not given.
    static func cardHeight(_ value: Any?, kind: StudyBoardCard.Kind) throws -> Double? {
        guard let value else { return nil }
        guard kind == .text else { throw Problem.message("Only a text card has a “height”; another card scales with its width") }
        guard let h = (value as? NSNumber)?.doubleValue, h.isFinite, (40...StudyBoards.cardHeightLimit).contains(h) else {
            throw Problem.message("“height” is 40 to \(Int(StudyBoards.cardHeightLimit)) board units, the least a text card stands (it grows to show every word)")
        }
        return h
    }

    /// The card as it is in the study now; nil for one made earlier in the batch.
    private func storedCard(_ ref: String, boardKey: String) -> StudyBoardCard? {
        actions.studyBoard(boardKey).flatMap { b in actions.boardCards(b).first { $0.id == ref } }
    }

    private func checkResizeStudyBoardCard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "board", "card", "width", "height"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in resizeStudyBoardCard (board, card, width, height)")
        }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan),
              let cardRef = op["card"] as? String, !cardRef.isEmpty, op["width"] != nil || op["height"] != nil else {
            throw Problem.message("resizeStudyBoardCard requires board, card and width (or a text card’s height)")
        }
        let width = try Self.cardWidth(op["width"])
        ensureBoardLoaded(boardKey, plan: plan)
        guard (plan.boardPlannedLiveCards[boardKey] ?? []).contains(cardRef) else {
            throw Problem.message("No live card “\(cardRef)” on study board “\(boardRef)”")
        }
        let height = try Self.cardHeight(op["height"], kind: storedCard(cardRef, boardKey: boardKey)?.kind ?? .text)
        let size = [width.map { "\(Int($0)) wide" }, height.map { "\(Int($0)) high" }].compactMap { $0 }.joined(separator: ", ")
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Size card “\(cardRef)” on “\(boardRef)” to \(size)")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            let cid = plan.madeBoardCards[cardRef] ?? cardRef
            if let height {
                guard let card = actions.boardCards(board).first(where: { $0.id == cid }), card.kind == .text else {
                    throw Problem.message("Only a text card has a “height”; another card scales with its width")
                }
                try actions.sizeStudyBoardTextCard(board, cardID: cid, x: card.x, y: card.y, width: width ?? card.width, height: height)
            } else if let width {
                try actions.resizeStudyBoardCard(board, cardID: cid, width: width)
            }
            return Outcome(index: index, op: name, status: "did", detail: "Sized card on “\(board.title)” to \(size)", made: ["board": board.uid, "card": cid])
        }
    }

    /// A text card's words, or any card's colour (lane board-text-boxes). `expected` is the body as it was last read: the op
    /// is refused when he (or another device) has changed the words since.
    private func checkEditStudyBoardCard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "board", "card", "title", "body", "color", "expected", "expectedTitle"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in editStudyBoardCard (board, card, title, body, color, expected, expectedTitle)")
        }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan),
              let cardRef = op["card"] as? String, !cardRef.isEmpty else {
            throw Problem.message("editStudyBoardCard requires board and card")
        }
        for key in ["title", "body", "color", "expected", "expectedTitle"] where op[key] != nil && !(op[key] is String) {
            throw Problem.message("“\(key)” is words")
        }
        let title = op["title"] as? String, body = op["body"] as? String, expected = op["expected"] as? String
        let expectedTitle = op["expectedTitle"] as? String
        let color = (op["color"] as? String)?.lowercased()
        guard title != nil || body != nil || color != nil else { throw Problem.message("editStudyBoardCard changes title, body or color") }
        if let color, ChapterLayout.inkColors[color] == nil { throw Problem.message("“\(color)” isn’t a card colour") }
        ensureBoardLoaded(boardKey, plan: plan)
        guard (plan.boardPlannedLiveCards[boardKey] ?? []).contains(cardRef) else {
            throw Problem.message("No live card “\(cardRef)” on study board “\(boardRef)”")
        }
        func check(_ card: StudyBoardCard) throws {
            guard title != nil || body != nil else { return }
            guard card.kind == .text else { throw Problem.message("Only a text card’s words can be edited; “\(card.name)” is a \(card.kind.rawValue) card") }
            guard let expected else { throw Problem.message("Give “expected”: the card’s body as you last read it") }
            guard expected == card.body else { throw Problem.message("“\(card.name)” has changed since you read it; read the board again") }
            // The title is words he types too: the first line of a card that has one.
            guard card.title.isEmpty || expectedTitle != nil else { throw Problem.message("Give “expectedTitle”: the card’s title as you last read it") }
            guard (expectedTitle ?? "") == card.title else { throw Problem.message("“\(card.name)”’s title has changed since you read it; read the board again") }
            guard !StudyBoards.blank((title ?? card.title) + (body ?? card.body)) else { throw Problem.message("A card needs some words; remove it with removeStudyBoardCard") }
            guard (title ?? card.title).count + (body ?? card.body).count <= StudyBoards.cardWordsLimit else {
                throw Problem.message("Keep a card to \(StudyBoards.cardWordsLimit.formatted()) characters")
            }
        }
        // One made, or edited, earlier in this batch is checked when it runs.
        if let card = storedCard(cardRef, boardKey: boardKey), !plan.boardEditedCards.contains(cardRef) { try check(card) }
        plan.boardEditedCards.insert(cardRef)
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Edit card “\(cardRef)” on “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            let cid = plan.madeBoardCards[cardRef] ?? cardRef
            guard let card = actions.boardCards(board).first(where: { $0.id == cid }) else { throw Problem.message("That card isn’t on this study board") }
            try check(card)
            if title != nil || body != nil {
                try actions.writeStudyBoardCard(board, cardID: cid, title: title ?? card.title, body: body ?? card.body, from: (card.title, card.body))
            }
            if let color { try actions.recolorStudyBoardCard(board, cardID: cid, color: color) }
            return Outcome(index: index, op: name, status: "did", detail: "Edited card on “\(board.title)”", made: ["board": board.uid, "card": cid])
        }
    }

    private func checkConnectStudyBoardCards(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = ["op", "board", "from", "to", "label", "as"]
        guard Set(op.keys).isSubset(of: allowed) else {
            throw Problem.message("Unknown field in connectStudyBoardCards (board, from, to, label, as)")
        }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan),
              let fromRef = op["from"] as? String, !fromRef.isEmpty,
              let toRef = op["to"] as? String, !toRef.isEmpty else {
            throw Problem.message("“board”, “from”, and “to” are required on an existing or planned board")
        }
        guard fromRef != toRef else { throw Problem.message("“from” and “to” must be different cards") }
        let label = (op["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard label.count <= 2000 else { throw Problem.message("Keep a connection label to 2,000 characters") }

        ensureBoardLoaded(boardKey, plan: plan)
        let liveCards = plan.boardPlannedLiveCards[boardKey] ?? []
        guard liveCards.count <= StudyBoards.maxCardsPerBoard else {
            throw Problem.message("Remove extra cards first: board “\(boardRef)” has \(liveCards.count) live cards (limit \(StudyBoards.maxCardsPerBoard))")
        }
        guard liveCards.contains(fromRef) else {
            throw Problem.message("Source card “\(fromRef)” does not exist on study board “\(boardRef)”")
        }
        guard liveCards.contains(toRef) else {
            throw Problem.message("Target card “\(toRef)” does not exist on study board “\(boardRef)”")
        }

        let alias = (op["as"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let alias, !alias.isEmpty, plan.boardArrowAliasToKey[alias] != nil {
            throw Problem.message("Duplicate arrow alias “\(alias)” in batch")
        }

        // Check prospective arrow count for EVERY connection (including updates on an overcapacity merged board).
        let existingPairKey = plan.boardPlannedArrows[boardKey]?.first(where: { $0.value.from == fromRef && $0.value.to == toRef })?.key
        let alreadyLive = existingPairKey.flatMap { plan.boardPlannedArrows[boardKey]?[$0]?.live } ?? false
        let prospectiveArrowCount = liveArrowCount(forBoardKey: boardKey, plan: plan) + (alreadyLive ? 0 : 1)
        guard prospectiveArrowCount <= StudyBoards.maxArrowsPerBoard else {
            throw Problem.message("A study board holds at most \(StudyBoards.maxArrowsPerBoard) live arrows")
        }
        // Always give every planned arrow a unique identity independent of caller aliases.
        let arrowPlanKey = existingPairKey ?? "planned-arrow-\(index)"
        plan.boardPlannedArrows[boardKey, default: [:]][arrowPlanKey] = (from: fromRef, to: toRef, live: true, removedByCardID: nil)
        if let alias, !alias.isEmpty { plan.boardArrowAliasToKey[alias] = arrowPlanKey }

        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Connect cards on “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else {
                throw Problem.message("Study board “\(boardRef)” not found")
            }
            let fromID = plan.madeBoardCards[fromRef] ?? fromRef
            let toID = plan.madeBoardCards[toRef] ?? toRef
            let arrow = try actions.connectStudyBoardCards(board, from: fromID, to: toID, label: label)
            if let alias, !alias.isEmpty { plan.madeBoardArrows[alias] = arrow.id }
            var made: [String: String] = ["board": board.uid, "arrow": arrow.id]
            if let linkUID = arrow.passageLinkUID { made["passage_link"] = linkUID }
            return Outcome(index: index, op: name, status: "did", detail: "Connected cards on “\(board.title)”", made: made)
        }
    }

    private func checkRemoveOrRestoreCard(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan, restore: Bool) throws -> Step {
        let allowed: Set<String> = ["op", "board", "card"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in \(name) (board, card)") }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan),
              let cardRef = op["card"] as? String, !cardRef.isEmpty else {
            throw Problem.message("\(name) requires board and card")
        }
        ensureBoardLoaded(boardKey, plan: plan)
        if restore {
            guard (plan.boardPlannedRemovedCards[boardKey] ?? []).contains(cardRef) else {
                throw Problem.message("No removed card “\(cardRef)” on study board “\(boardRef)”")
            }
            guard liveCardCount(forBoardKey: boardKey, plan: plan) < StudyBoards.maxCardsPerBoard else {
                throw Problem.message("A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards")
            }
            var nextLiveCards = plan.boardPlannedLiveCards[boardKey] ?? []
            nextLiveCards.insert(cardRef)
            let arrowsMap = plan.boardPlannedArrows[boardKey] ?? [:]
            let toRestore = arrowsMap.filter { _, entry in
                !entry.live && entry.removedByCardID != nil && nextLiveCards.contains(entry.from) && nextLiveCards.contains(entry.to)
            }
            guard liveArrowCount(forBoardKey: boardKey, plan: plan) + toRestore.count <= StudyBoards.maxArrowsPerBoard else {
                throw Problem.message("Restoring this card would exceed \(StudyBoards.maxArrowsPerBoard) live arrows")
            }
            plan.boardPlannedRemovedCards[boardKey, default: []].remove(cardRef)
            plan.boardPlannedLiveCards[boardKey, default: []].insert(cardRef)
            for (ak, entry) in toRestore {
                plan.boardPlannedArrows[boardKey, default: [:]][ak] = (entry.from, entry.to, true, nil)
            }
        } else {
            guard (plan.boardPlannedLiveCards[boardKey] ?? []).contains(cardRef) else {
                throw Problem.message("No live card “\(cardRef)” on study board “\(boardRef)”")
            }
            plan.boardPlannedLiveCards[boardKey, default: []].remove(cardRef)
            plan.boardPlannedRemovedCards[boardKey, default: []].insert(cardRef)
            for (ak, entry) in plan.boardPlannedArrows[boardKey] ?? [:] where entry.live && (entry.from == cardRef || entry.to == cardRef) {
                plan.boardPlannedArrows[boardKey, default: [:]][ak] = (entry.from, entry.to, false, cardRef)
            }
        }
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restore" : "Remove") card “\(cardRef)” on “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            let cid = plan.madeBoardCards[cardRef] ?? cardRef
            if restore {
                try actions.restoreStudyBoardCard(board, cardID: cid)
            } else {
                try actions.removeStudyBoardCard(board, cardID: cid)
            }
            return Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restored" : "Removed") card on “\(board.title)”",
                           made: ["board": board.uid, "card": cid])
        }
    }

    private func checkRemoveOrRestoreArrow(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan, restore: Bool) throws -> Step {
        let allowed: Set<String> = ["op", "board", "arrow"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in \(name) (board, arrow)") }
        guard let boardRef = op["board"] as? String, let boardKey = plannedBoardKey(boardRef, plan: plan),
              let arrowRef = op["arrow"] as? String, !arrowRef.isEmpty else {
            throw Problem.message("\(name) requires board and arrow ID or alias")
        }
        ensureBoardLoaded(boardKey, plan: plan)
        let arrowKey = plan.boardArrowAliasToKey[arrowRef] ?? arrowRef
        guard let entry = plan.boardPlannedArrows[boardKey]?[arrowKey] else {
            throw Problem.message("No arrow “\(arrowRef)” on study board “\(boardRef)”")
        }
        if restore && entry.live {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "Arrow is already live"), run: nil)
        }
        if !restore && !entry.live {
            return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "Arrow is already removed"), run: nil)
        }
        if restore {
            let liveCards = plan.boardPlannedLiveCards[boardKey] ?? []
            guard liveCards.contains(entry.from), liveCards.contains(entry.to) else {
                throw Problem.message("Restore both endpoint cards before restoring arrow “\(arrowRef)”")
            }
            guard liveArrowCount(forBoardKey: boardKey, plan: plan) < StudyBoards.maxArrowsPerBoard else {
                throw Problem.message("A study board holds at most \(StudyBoards.maxArrowsPerBoard) live arrows")
            }
            plan.boardPlannedArrows[boardKey, default: [:]][arrowKey] = (entry.from, entry.to, true, nil)
        } else {
            plan.boardPlannedArrows[boardKey, default: [:]][arrowKey] = (entry.from, entry.to, false, nil)
        }
        return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restore" : "Remove") arrow on “\(boardRef)”")) {
            guard let board = resolveLiveBoard(boardRef, plan: plan) else { throw Problem.message("Study board “\(boardRef)” not found") }
            let aid = plan.madeBoardArrows[arrowRef] ?? arrowRef
            if restore {
                try actions.restoreStudyBoardArrow(board, arrowID: aid)
            } else {
                try actions.removeStudyBoardArrow(board, arrowID: aid)
            }
            return Outcome(index: index, op: name, status: "did", detail: "\(restore ? "Restored" : "Removed") arrow on “\(board.title)”",
                           made: ["board": board.uid, "arrow": aid])
        }
    }
}
