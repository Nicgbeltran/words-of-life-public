import Foundation

extension ClaudeOps {
    func leafAnchor(_ op: [String: Any]) throws -> Anchor {
        if op["book"] as? String != nil {
            let (id, found) = try book(op)
            guard let page = found, let paragraph = op["paragraph"] as? Int, page.paragraph(paragraph) != nil else { throw Problem.message("Give a book page and the paragraph the leaf follows") }
            return try StudyActions.anchor(in: page.asChapter, start: paragraph, end: paragraph, resource: id.resource)
        }
        guard let passage = op["passage"] as? String else { throw Problem.message("Give the verse the leaf follows") }
        let (chapter, _, last) = try verses(passage)
        return try StudyActions.leafAnchor(in: chapter, after: last)
    }
    static let leafOpNames: Set<String> = ["leaf", "showNotePage"]
    func checkLeafOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func outcome(_ detail: String, _ made: [String: String] = [:]) -> Outcome {
            Outcome(index: index, op: name, status: "did", detail: detail, made: made)
        }
        if name == "showNotePage" {
            guard Set(op.keys).isSubset(of: ["op", "note", "open"]) else { throw Problem.message("Unknown showNotePage field") }
            if let value = op["open"], !(value is Bool) { throw Problem.message("open is true or false") }
            if op["open"] as? Bool == false {
                return Step(outcome: outcome("Close the leaf's drawing box"), run: {
                    if model.sermonScrollUID != nil {
                        guard model.flushSermonScroll?() != false else { throw Problem.message("The scroll has unsaved writing: retry it first") }
                        model.doneSermonScroll()
                    }
                    if let request = model.drawing, request.leafUID != nil {
                        // Checkpointing advances the comparison counter without saving in the
                        // study. Only the saved canvas baseline can authorize this close.
                        guard !request.hasUnsavedRecovery else { throw Problem.message("The leaf has unsaved writing: use Done in its drawing box") }
                        if let box = model.activeDrawing, let surface = box.surface {
                            let data = surface.drawing(width: box.pageWidth, height: box.pageHeight, paper: box.pagePaper)
                            guard !box.modified(data, from: request.initial) else { throw Problem.message("The leaf has unsaved writing: use Done in its drawing box") }
                        }
                        model.closeSavedDrawing("Leaf closed")
                    }
                    return outcome("Closed the leaf's drawing box")
                })
            }
            let ref = op["note"] as? String
            if let ref { try checkLiveNote(ref, plan: plan) }
            return Step(outcome: outcome("Open the note's leaf"), run: {
                guard let found = try ref.map({ try note($0, plan: plan) }) ?? model.editing?.noteUID.flatMap(actions.note) else { throw Problem.message("Give a live note") }
                guard model.drawing == nil else { throw Problem.message("Close the drawing box first") }
                model.openNoteLeaf(found)
                guard model.drawing != nil || model.sermonScrollUID != nil else { throw Problem.message(model.problem ?? "The leaf could not be opened") }
                return outcome("Opened the note's handwriting", ["note": found.uid, "leaf": model.drawing?.leafUID ?? ""])
            })
        }
        guard Set(op.keys).isSubset(of: ["op", "action", "leaf", "passage", "book", "page", "paragraph", "words", "title", "order"]), let action = op["action"] as? String else {
            throw Problem.message("leaf needs action: add, retitle, move, remove or restore")
        }
        if action == "add" {
            let anchor = try leafAnchor(op)
            let title = try StudyActions.checkedTitle(op["title"] as? String ?? "")
            return Step(outcome: outcome("Add a leaf after \(anchor.reference)"), run: {
                let made = try actions.addLeaf(anchor, title: title)
                return outcome("Added a leaf after \(anchor.reference)", ["leaf": made.uid])
            })
        }
        guard let ref = op["leaf"] as? String else { throw Problem.message("Give the leaf's ID") }
        let found = try byID(WritingLeaves.resolved(actions.fetch(WritingLeaf.self)), ref, uid: \.uid, what: "leaf")
        // A journal day's page is the day's (lane journal): never retitled, moved after a verse (which
        // would show a private page on that chapter) or removed as a leaf. The day goes to Trash whole.
        guard !JournalDays.isJournal(found.sessionUID) else {
            throw Problem.message("That leaf is a journal day's page; the day goes to Trash and back whole (trashJournalDay, restoreJournalDay)")
        }
        switch action {
        case "retitle":
            guard let title = op["title"] as? String else { throw Problem.message("retitle needs title") }
            let checked = try StudyActions.checkedTitle(title)
            return Step(outcome: outcome("Retitle the leaf"), run: { try actions.retitle(found, checked); return outcome("Leaf retitled", ["leaf": found.uid]) })
        case "move":
            let anchor = try leafAnchor(op), order = op["order"] as? Double
            guard order?.isFinite != false else { throw Problem.message("order must be finite") }
            return Step(outcome: outcome("Move the leaf"), run: { try actions.move(found, after: anchor, order: order); return outcome("Leaf moved", ["leaf": found.uid]) })
        case "remove", "restore":
            return Step(outcome: outcome("\(action.capitalized) the leaf"), run: {
                model.drainPageWriting(); try actions.remove(found, restore: action == "restore")
                return outcome("Leaf \(action == "restore" ? "restored" : "removed; its writing is kept")", ["leaf": found.uid])
            })
        default: throw Problem.message("Unknown leaf action")
        }
    }
}

extension ClaudeOps {
    /// Existing drawing-box operations on a moved note use its pieces too. The frozen drawing
    /// links remain useful to older readers and for selecting a page by its former drawing ID.
    func checkLeafWritingOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step? {
        guard ["addToPage", "verseCards", "convertHandwriting"].contains(name), let ref = op["note"] as? String else { return nil }
        let note = try note(ref, plan: plan)
        // A note on a journal day's page would lead to the day's leaf: Claude never writes on the
        // journal (a leaf's pieces carry no author; lane journal, ClaudeOps+Journal.swift).
        guard !JournalDays.isJournal(SermonRecord.sermonUID(of: note.resource)) else {
            throw Problem.message("That note is on a journal day's page; \(name) doesn't write on the journal (journalCite cites a passage on the day)")
        }
        guard actions.noteHandwritingMoved(note), let leaf = actions.leaf(actions.handwritingLeafUID(note)) else { return nil }
        guard note.deletedAt == nil, leaf.removedAt == nil else { throw Problem.message("Restore the note and its leaf first") }
        var pages = actions.handwritingPages(note)
        if pages.isEmpty { pages = [(UUID().uuidString.lowercased(), DrawingData(height: 1000, paper: "plain", strokes: []))] }
        var selected = name == "verseCards" ? pages.map(\.0) : [name == "addToPage" ? pages.last!.0 : pages.first!.0]
        if let value = op["drawing"] {
            if let number = (value as? Int) ?? (value as? String).flatMap(Int.init) {
                guard pages.indices.contains(number - 1) else { throw Problem.message("Choose an existing leaf page, from 1") }
                selected = [pages[number - 1].0]
            } else if let id = value as? String {
                if actions.legacyNoteDrawings(note).contains(id) { return nil }
                let root = model.actions.leafDrawingRoot(note.uid, drawing: id) ?? WritingLeaves.pageUID(id, leaf: leaf.uid)
                let matches = pages.filter { $0.0 == root || $0.0.hasPrefix(root) }
                guard matches.count == 1 else { throw Problem.message("Give one leaf page ID or drawing ID") }
                selected = [matches[0].0]
            } else { throw Problem.message("drawing is a page number or ID") }
        }
        var passage: PagePassage?
        if name == "addToPage" {
            guard let text = op["passage"] as? String else { throw Problem.message("Give the passage to add") }
            let (chapter, start, end) = try verses(text)
            passage = model.pagePassage(Daily.Passage(book: chapter.book, chapter: chapter.chapter, start: start, end: end))
            guard passage != nil else { throw Problem.message("A verse is missing in the source") }
        }
        let region: CGRect?
        if let value = op["region"] {
            guard let numbers = value as? [Double], numbers.count == 4, numbers.allSatisfy(\.isFinite), numbers[2] > 0, numbers[3] > 0 else { throw Problem.message("region is [x, y, width, height]") }
            region = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        } else { region = nil }
        let given = op["text"] as? String, join = op["join"] as? Bool ?? false
        var readings: [String: [HandwritingReading.Line]] = [:]
        var readPlaces: [HandwritingPlace] = []
        if name == "convertHandwriting", given == nil {
            for page in pages where selected.contains(page.0) {
                guard let read = model.handwritingIndex?.places.first(where: { $0.source.place == leaf.uid && $0.source.page == page.0 }),
                      read.hasCurrentReading(model.handwritingInventory()) else {
                    model.handwritingIndex?.catchUp(model)
                    throw Problem.message("This page is being read on this device; try again shortly, or give text")
                }
                readings[page.0] = read.lines.map(\.reading)
                readPlaces.append(read)
            }
        }
        let cards = op["cards"] as? Bool ?? true, folded = op["fold"] as? Bool
        let outcome = Outcome(index: index, op: name, status: "did", detail: "\(name) on the note's leaf", made: ["leaf": leaf.uid])
        return Step(outcome: outcome, run: {
            // Planning and saving are separate phases. Check every selected page before the
            // first write, with no suspension through the writes that follow.
            guard note.deletedAt == nil, leaf.removedAt == nil else { throw Problem.message("Restore the note and its leaf first") }
            if !readPlaces.isEmpty {
                let inventory = model.handwritingInventory()
                guard readPlaces.allSatisfy({ $0.hasCurrentReading(inventory) }) else {
                    model.handwritingIndex?.catchUp(model)
                    throw Problem.message("The writing changed after this page was read; try again shortly, or give text")
                }
            }
            for page in selected {
                let baseline = actions.leafElements(leaf, page: page)
                let current = actions.leafPages(leaf).first { $0.0 == page }?.1 ?? pages.first { $0.0 == page }!.1
                var changed = current, replacements: [String: [String]] = [:]
                if let passage {
                    let proposed = DrawingTexts.verseBoxes(passage, style: .verse(), top: 0, pageWidth: Double(current.width))
                    if proposed.allSatisfy({ box in current.texts.contains { $0.text == box.text } }) { continue }
                    let boxes = DrawingTexts.addedVerses(passage, to: current, style: .verse())
                    guard boxes.count == passage.verses.count else { throw Problem.message("The page cannot hold every verse box") }
                    changed.texts += boxes
                } else if name == "verseCards" {
                    changed.texts = VerseCards.carding(current.texts, on: cards)
                    if let folded { changed.texts = changed.texts.map { var box = $0; if box.card { box.folded = folded }; return box } }
                    let old = baseline.filter { $0.kind == "text" }
                    for i in changed.texts.indices where changed.texts[i] != current.texts[i] && old.indices.contains(i) {
                        replacements[WritingElement.make(changed.texts[i], kind: "text").body] = [old[i].id]
                    }
                } else if name == "convertHandwriting" {
                    let indices = HandwritingConversion.handwriting(in: current, region: region)
                    guard !indices.isEmpty else { throw Problem.message("Choose handwriting and words that fit a text box") }
                    let reading = HandwritingConversion.reading(DrawingData(width: current.width, height: current.height, paper: "plain", strokes: indices.map { current.strokes[$0] }), lines: readings[page] ?? [])
                    let words = given ?? reading.words
                    guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, HandwritingConversion.fits(words, join: join) else { throw Problem.message("Give words that fit the text box") }
                    guard let box = HandwritingConversion.textBox(words, reading: reading, style: TextStyle.saved(), pageWidth: Double(current.width), join: join),
                          let converted = HandwritingConversion.replacing(current, strokes: indices, with: box) else { throw Problem.message("Those words do not fit on the page") }
                    changed = converted
                    let strokes = baseline.filter { $0.kind == "stroke" }
                    replacements[WritingElement.make(box, kind: "text").body] = indices.compactMap { strokes.indices.contains($0) ? strokes[$0].id : nil }
                }
                changed = WritingLeaves.drawing(WritingLeaves.elements(changed), original: changed)
                try actions.writeLeaf(leaf, page: page, baseline: baseline, drawing: changed, replaces: replacements)
            }
            plan.touch(note.anchor)
            return outcome
        })
    }
}
