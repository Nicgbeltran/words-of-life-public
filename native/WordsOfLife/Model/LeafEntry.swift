import Foundation

extension AppModel {
    func switchLeafPage(_ leaf: WritingLeaf, page: String) {
        guard historyReturnToNow() else { return }
        let reopened = drawing?.hasUnsavedRecovery == true
        // Only the open request's own canvas is read (lane leaf-tabs): a box that parked a moment ago is still built.
        let own = ownController(drawing)
        if reopened, own?.surface == nil {
            problem = "Wait for the recovered page to open before switching pages"
            return
        }
        if let request = drawing, case .unreachable = boxCanvas(request) {
            problem = "Wait for the page to open before switching pages"
            return
        }
        // A canvas built and still loading its page reads empty: saved, that would take every stroke off the page.
        if let controller = own, controller.surface != nil, !controller.loaded {
            problem = "Wait for the page to open before switching pages"
            return
        }
        if let controller = own, let surface = controller.surface, let request = drawing {
            let data = surface.drawing(width: controller.pageWidth, height: controller.pageHeight, paper: controller.pagePaper)
            if reopened || controller.modified(data, from: request.initial) {
                guard keepLeafDrawing(data, close: false, for: request.id) else { return }
                controller.saved(data)
            }
        }
        DrawingCheckpoint.clear(in: continuity.folder, slot: slot)
        // The leaf's tab stays for its next page.
        boxTabs.keepsTab = true
        closeSavedDrawing()
        boxTabs.keepsTab = false
        openLeaf(leaf, page: page)
    }

    /// A new note's first page, opened in its leaf's tab (the Mac and iPad) or over the screen (the iPhone).
    /// `before`: the tiles before its note was made, so the Notes tab that making it brought forward goes
    /// back as it stood when the page takes a place of its own.
    private func openFirstLeafPage(_ request: DrawingRequest, before: Tiles) {
        var request = request
        request.leafTab = leafTabHost(for: request)
        drawing = request
        if let tab = request.leafTab { bringLeafTabForward(tab, takesNotes: true, before: before) }
    }

    func drawInNote() {
        guard historyReturnToNow() else { return }
        if recoveredPageWaits() { return }  // w1-launch-sermon: a page recovered at launch is the box until it shows (LaunchBox.swift)
        guard drawing == nil, let editor = editing else { return }
        if let uid = SermonRecord.sermonUID(of: editor.anchor.resource), let sermon = actions.sermon(uid) {
            if let note = editor.noteUID.flatMap(actions.note) { openNoteLeaf(note) } else { openSermonBox(sermon) }
            return
        }
        // New drafts must still pass through the editor's checked Accept path. Notes without a
        // Bible/book place keep their existing Drawing save path too.
        guard (editor.noteUID != nil || editor.draftUID == nil),
              editor.anchor.resource == StudyBible.id || Reading.BookID(resource: editor.anchor.resource) != nil else { drawing = DrawingRequest(); return }
        if let uid = editor.noteUID, let note = actions.note(uid) { openNoteLeaf(note); return }
        let uid = UUID().uuidString.lowercased(), tools = DrawingTools.load()
        openFirstLeafPage(DrawingRequest(initial: DrawingData(height: tools.height, paper: tools.paper, strokes: []),
            leafUID: WritingLeaves.noteUID(uid), pageUID: UUID().uuidString.lowercased(), leafNoteUID: uid), before: tiles)
    }

    func beginLeafHandwriting(on anchor: Anchor, verses: Bool = true) {
        guard historyReturnToNow() else { return }
        // A page being written in its tab parks for the new one (lane leaf-tabs); a box in the sheet finishes first.
        if drawing != nil { guard !recoveredPageWaits(), parkOpenBoxForAnother() else { return } }
        let before = tiles
        guard drawing == nil, newNote(on: anchor, highlightUID: actions.marks(on: anchor, in: unanchoredChapter).first?.uid) else { return }
        let uid = UUID().uuidString.lowercased()
        let tools = DrawingTools.load()
        let initial = verses ? pagePassage(anchor).map { DrawingTexts.versePage($0, paper: tools.paper, style: .verse()) } : nil
        studyColumn.handwritingNote = editing?.workLineage
        openFirstLeafPage(DrawingRequest(initial: initial ?? DrawingData(height: tools.height, paper: tools.paper, strokes: []),
            leafUID: WritingLeaves.noteUID(uid), pageUID: UUID().uuidString.lowercased(), leafNoteUID: uid), before: before)
    }

    func newLeafAfterSelection() {
        guard historyReturnToNow() else { return }
        if let book = surface { newLeafOnBook(book); return }
        guard let selection, let chapter, let anchor = try? StudyActions.anchor(in: chapter, start: selection.end, end: selection.end) else { return }
        do { let leaf = try actions.addLeaf(anchor); changed(); openLeaf(leaf) } catch { report(error) }
    }

    func leafMenu(for chosen: Selection) -> [WordMenuItem] {
        guard !showsOtherBible, chosen.end > 0 else { return [] }
        return [WordMenuItem(title: "New Leaf After \(location.chapter):\(chosen.end)") { [weak self] in
            guard let self else { return }; self.selection = chosen; self.newLeafAfterSelection()
        }]
    }

    /// The drawing box on a leaf's page. On the Mac and iPad the box is in the leaf's own tab (lane leaf-tabs,
    /// Model/BoxTabs.swift): a page being written in another tab parks first, saved, and this one opens where
    /// the placement rule says (`placingBoxTab`). A study board's leaf is hosted by its board, a sermon's by
    /// the sermon's tab, and the iPhone's box is over the screen. The leaf/page destination is captured
    /// before editing starts.
    func openLeaf(_ leaf: WritingLeaf, page: String? = nil, focus: CGRect? = nil, adding: DrawingRequest.AddedWords? = nil) {
        guard historyReturnToNow() else { return }
        if let uid = leaf.sessionUID, let sermon = actions.sermon(uid) { openSermonBox(sermon, leaf: leaf.uid, page: page, focus: focus); return }
        // A sermon note's page is written in the sermon's tab, as `openNoteLeaf` sends it: one host a request.
        if let note = leaf.noteUID.flatMap(actions.note), let uid = SermonRecord.sermonUID(of: note.resource), let sermon = actions.sermon(uid) {
            if let page = page ?? actions.leafPageUIDs(leaf).first { openSermonBox(sermon, leaf: leaf.uid, page: page, focus: focus) }
            else { openSermonBox(sermon, leaf: leaf.uid, focus: focus, newPage: true) }
            return
        }
        if recoveredPageWaits() { return }  // w1-launch-sermon (LaunchBox.swift)
        let onBoard = WritingLeaves.onBoard(leaf)
        let tab = Device.isPhone || onBoard ? nil : TabPage.leaf(leaf.uid).id
        if let open = drawing, let host = open.leafTab, open.leafUID == leaf.uid {
            // Its own page, open in its tab: forward, and on the page asked for. Words to add wait for Done.
            bringLeafTabForward(host)
            guard adding == nil else { message = "Close the drawing box first (Done)"; return }
            if let page, page != open.pageUID { switchLeafPage(leaf, page: page) }
            return
        }
        guard drawing == nil || tab != nil else { message = "Close the drawing box first (Done)"; return }
        guard leaf.removedAt == nil else { problem = "Restore the leaf first"; return }
        if let other = BoxTabState.writer(of: leaf.uid), other !== self {
            problem = "“\(leafTabTitle(leaf.uid))” is being written in another window. Finish it there first (Done)."
            return
        }
        let note = leaf.noteUID.flatMap(actions.note)
        if let note, note.deletedAt != nil { problem = "Note is in Trash. Restore it first."; return }
        let parked = tab.flatMap { boxTabs.parked[$0] }
        let rows = actions.writingPieces(place: leaf.uid)
        let empty = actions.nothingWritten(on: leaf, rows: rows)  // then nothing of the study is read for it (lane ipad-2x)
        let pageUIDs = empty ? [] : actions.leafPageUIDs(leaf, pieces: rows)
        let pageUID = page ?? parked?.page ?? pageUIDs.first ?? UUID().uuidString.lowercased()
        guard !actions.unsupportedLeafPages(leaf, pieces: rows).contains(pageUID) else { problem = WritingLeaves.newerPageMessage; return }
        let saved = empty ? nil : actions.leafPage(leaf, page: pageUID, pieces: rows)
        let baseline = empty ? [] : actions.leafElements(leaf, page: pageUID, pieces: rows)
        // Its writing is here but not the page it continues: a blank canvas saved over it would read as all
        // of it erased (as a sermon's page is refused, Model/SermonBox.swift).
        if saved == nil, !baseline.isEmpty {
            problem = "This page is still arriving from your other device. Its writing is safe; try again in a moment."
            return
        }
        // Everything that could refuse this page is checked: now the page open in another tab parks.
        if drawing != nil { guard parkOpenBoxForAnother() else { return } }
        let before = tiles
        if let note {
            if editing?.noteUID != note.uid { open(note) }
            guard editing?.noteUID == note.uid else { return }
        }
        // A board's leaf (lane study-board-zones): a new page is the zone's size on zone paper, and the
        // board hosts the box.
        var data = saved ?? (parked?.page == pageUID ? parked?.blank : nil)
            ?? (onBoard ? boardBlankPage(leaf) : DrawingData(height: 1000, paper: DrawingTools.load().paper, strokes: []))
        // A zone made bigger with a corner drag: its page opens at the zone's size, its ink untouched.
        if onBoard, leaf.kind == StudyBoards.zoneKind { data = boardPageAtZoneSize(data, leaf: leaf) }
        // Finish the unrelated editor by its usual leave rules. This leaf owns the box's words,
        // anchor and recovery context; opening it still makes no Note and leaves the reader in
        // front. newNote would select Notes on the phone underneath the drawing box.
        var leafContext: Editing?
        if leaf.noteUID == nil {
            let uid = leaf.uid
            guard canReplaceEditor(then: { [weak self] in
                guard let self, let leaf = actions.leaf(uid) else { return }
                openLeaf(leaf, page: page, focus: focus, adding: adding)
            }) else { return }
            let own = Editing(noteUID: nil, anchor: leaf.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [], title: leaf.title)
            editing = own; leafContext = own
        }
        var request = DrawingRequest(initial: data, focus: focus, adding: adding, leafUID: leaf.uid, pageUID: pageUID,
                                     leafBaseline: baseline, leafEditingContext: leafContext,
                                     boardUID: onBoard ? leaf.boardUID : nil)
        // The host, decided once: the leaf's tab, or (a board's leaf, the iPhone) as before.
        request.leafTab = tab
        if let tab { boxTabs.parked[tab] = nil }
        drawing = request
        if let tab { bringLeafTabForward(tab, takesNotes: note != nil, before: before) }
    }

    func openNoteLeaf(_ note: Note? = nil, drawingUID: String? = nil) {
        guard historyReturnToNow() else { return }
        if recoveredPageWaits() { return }  // w1-launch-sermon (LaunchBox.swift)
        guard drawing == nil, let note = note ?? writingIntoNote ?? editing?.noteUID.flatMap(actions.note) else { return }
        let links = DrawingFormat.references(in: actions.body(note))
        do {
            let leafID = actions.handwritingLeafUID(note)
            if let id = drawingUID, let leaf = actions.leaf(leafID), WritingLeaves.pageUID(id, leaf: leafID) != id {
                openLeaf(leaf,page:WritingLeaves.pageUID(id,leaf:leafID)); return
            }
            let pending = actions.legacyNoteDrawings(note)
            if actions.noteHandwritingMoved(note), let old = drawingUID.flatMap({ pending.contains($0) ? $0 : nil }) ?? (drawingUID == nil ? pending.first : nil) {
                if editing?.noteUID != note.uid { open(note) }
                if editing?.noteUID == note.uid { editDrawing(old) }
                return
            }
            let hasLegacy = actions.revisions(of: note.uid).contains { !DrawingFormat.references(in: $0.body).isEmpty }
            if hasLegacy, !actions.noteHandwritingMoved(note) {
                if editing?.noteUID != note.uid { open(note) }
                if let old = drawingUID ?? links.first, editing?.noteUID == note.uid { editDrawing(old) }
                else if editing?.noteUID == note.uid { drawing = DrawingRequest() }
                moveLeavesInBackground()
                return
            }
            if let uid = SermonRecord.sermonUID(of: note.resource), let sermon = actions.sermon(uid) {
                let root = drawingUID.flatMap { actions.leafDrawingRoot(note.uid, drawing: $0) }
                let page = root.map { actions.handwritingPageUID(note, root: $0) } ?? drawingUID
                openSermonBox(sermon, leaf: actions.sermonLeaf(holding: page ?? "", in: sermon), page: page); return
            }
            let leaf = try actions.addLeaf(note.anchor, title: note.title, noteUID: note.uid)
            let page = drawingUID.flatMap { drawing in
                actions.leafDrawingRoot(note.uid, drawing: drawing) ?? actions.leafPages(leaf).first { $0.0 == drawing }?.0
            }
            openLeaf(leaf, page: page)
        } catch { report(error) }
    }

    /// A box opened before the first move follows its stored source identities into N3.
    /// An independently opened later legacy drawing always saves through the legacy path.
    @discardableResult func redirectMovedDrawing() -> Bool {
        guard var request = drawing, request.leafUID == nil, !request.legacyOnly,
              let note = editing?.noteUID.flatMap(actions.note), actions.noteHandwritingMoved(note),
              let leaf = actions.leaf(actions.handwritingLeafUID(note)) else { return true }
        let page: String
        if let replacing = request.replacing {
            if actions.editedOnOlderDevice(note.uid) && actions.legacyNoteDrawings(note).contains(replacing) {
                request.legacyOnly = true; drawing = request; return true
            }
            guard let root = actions.leafDrawingRoot(note.uid, drawing: replacing) else {
                request.legacyOnly = true; drawing = request; return true
            }
            guard let stored = actions.drawing(replacing) else {
                problem = "This page's saved writing is still arriving. Keep the drawing box open and save again."
                return false
            }
            page = actions.handwritingPageUID(note, root: root)
            // The box retains raw canvas values after Save. Use the immutable checked Drawing,
            // including its rounding, and wait if those bytes have not arrived on this device.
            request.leafBaseline = LeafMigration.elements(stored, note: note.uid, root: root)
        } else { page = UUID().uuidString.lowercased() }
        request.leafUID = leaf.uid; request.pageUID = page
        activeDrawing?.leafBaseline = request.leafBaseline
        if let controller = activeDrawing { controller.usesLeafHistory = true; controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline) }
        drawing = request
        return true
    }

    func saveLeafAsNewNote(_ data: DrawingData) -> Bool {
        guard historyIsNow else { problem = "Back to Now before changing a leaf"; return false }
        guard var request = drawing, let leafContext = request.leafEditingContext ?? editing else { return false }
        let old = editing?.id == leafContext.id ? (editing ?? leafContext) : leafContext
        // Keep the box and its observed mark state together while the destination changes.
        let controller = activeDrawing
        let observed = controller?.questions ?? request.questions ?? []
        let baseline = controller?.questionsBaseline ?? request.questionsBaseline ?? []
        let comparing = controller?.questionsNeedingComparison ?? Set(request.questionsNeedingComparison ?? [])
        // A real stored Drawing is the copy baseline. A post-move page has no N3 lineage:
        // copy it explicitly as an independent seed, never infer a root on the source leaf.
        var rescueSeeds: [WritingElement] = []
        if let source = request.replacing, let noteUID = old.noteUID {
            guard let stored = actions.drawing(source) else {
                problem = "This page's writing is still arriving. Save as a new note when it is ready."; return false
            }
            let savedRoot = actions.leafDrawingRoot(noteUID, drawing: source)
            if let note = actions.note(noteUID), actions.noteHandwritingMoved(note), savedRoot == nil,
               !request.legacyOnly && !(actions.editedOnOlderDevice(noteUID) && actions.legacyNoteDrawings(note).contains(source)) {
                problem = "This page's history is still arriving. Save as a new note when it is ready."; return false
            }
            let root = savedRoot ?? source
            request.leafBaseline = LeafMigration.elements(stored, note: noteUID, root: root)
            rescueSeeds = request.leafBaseline
            if let note = actions.note(noteUID), actions.leafDrawingRoot(noteUID, drawing: source) != nil { request.pageUID = actions.handwritingPageUID(note, root: root) }
        }
        if request.replacing == nil, request.pageUID != nil, let noteUID = old.noteUID,
           !DrawingFormat.references(in: old.body).isEmpty, actions.leafMoveSnapshot(noteUID) == nil {
            problem = "This page's history is still arriving. Save as a new note when it is ready."
            return false
        }
        var staged = false
        do {
            try actions.saveWaiting()
            let data = try DrawingFormat.checked(data)
            let recovered = LeafWritingHistory()
            if let snapshot = request.leafCanvasSnapshot { recovered.recover(snapshot) }
            let history = controller?.leafHistory ?? recovered
            if request.replacing != nil { history.adoptBaseline(request.leafBaseline) }
            let sourceSnapshot = request.replacing != nil ? history.capture(data, baseline: request.leafBaseline) : controller?.leafSnapshot(data)
            let sourceElements = sourceSnapshot?.elements ?? request.leafCanvasSnapshot?.elements ?? request.leafBaseline
            let sourceEdges = sourceSnapshot?.replacements ?? request.leafCanvasSnapshot?.replacements ?? [:]
            try actions.checkQuestionSave(observed, baseline: baseline, requiringComparison: comparing)
            let uid = UUID().uuidString.lowercased(), leafUID = WritingLeaves.noteUID(uid), page = UUID().uuidString.lowercased()
            var words = old.body
            if let replacing = request.replacing { words = DrawingFormat.removing(replacing, from: words) }
            // A moved page opens without `replacing`; its frozen link still names the same
            // lineage. Reconcile it before the copy's first revision can be replayed.
            if let page = request.pageUID, let noteUID = old.noteUID,
               let snapshot = actions.leafMoveSnapshot(noteUID) {
                for link in DrawingFormat.references(in: words) where snapshot.roots[link].map({ root in old.noteUID.flatMap(actions.note).map { actions.handwritingPageUID($0, root: root) } ?? root }) == page {
                    words = DrawingFormat.removing(link, from: words)
                }
            }
            if let leaf = request.leafUID { words = words.replacingOccurrences(of: "![Handwritten note](leaf:" + leaf + ")", with: "") }
            words += "\n\n![Handwritten note](leaf:" + leafUID + ")"
            staged = true
            let marks = observed.map { mark -> QuestionMark in var copy = mark; copy.id = UUID().uuidString.lowercased(); return copy }
            var copied: [WritingElement] = [], baseUID: String?
            try actions.withLeafQuestionSave(marks: marks, baseline: []) {
                let note = try actions.newNote(old.anchor, body: words, notebookUID: old.notebookUID, tags: old.tags, title: old.titleText, uid: uid, saving: false)
                let leaf = try actions.addLeaf(old.anchor, title: old.titleText, noteUID: uid, saving: false)
                copied = LeafMigration.elements(data, note: uid, root: page)
                if !rescueSeeds.isEmpty {
                    let seeds = rescueSeeds.sorted { $0.id < $1.id }
                    context.insert(WritingPiece(uid: WritingRule.contentUID(["leaf-copy-seed", uid] + seeds.map(\.id)),
                        placeKind: "leaf", placeUID: leafUID, anchor: leaf.anchor, space: "drawing-1000", elements: seeds,
                        noteUID: uid, sourceRecordUID: "leaf-copy-seed/" + uid, createdAt: note.createdAt, device: ""))
                }
                let copyAncestry = copiedLeafAncestry(copied, observed: sourceElements, edges: sourceEdges,
                    pieces: actions.studyWritingPieces())  // a note's ancestry is never in a journal day's pieces (lane journal)
                // Store the observed writing even when an erase hides it. The rule follows
                // exact source IDs (and canonical exclusions) on every read, including late sync.
                let piece = WritingPiece(placeKind: "leaf", placeUID: leafUID, anchor: leaf.anchor, space: "drawing-1000", elements: copied,
                    noteUID: uid, replaces: copyAncestry, sourceRecordUID: "leaf-revision/" + (actions.current(note)?.uid ?? uid), device: actions.device)
                piece.pageUID = page; context.insert(piece)
                piece.pageGeometryJSON = WritingLeaves.Geometry(data).json
                // The new note, writing and copied flags save together. The original flags stay put.
                try actions.recordLeafQuestions(marks, baseline: [], leaf: leaf, page: page)
                baseUID = actions.current(note)?.uid
            }
            staged = false
            var next = Editing(noteUID: uid, anchor: old.anchor, highlightUID: nil, body: words, original: words, notebookUID: old.notebookUID, tags: old.tags, title: old.titleText, savedTitle: old.titleText)
            next.baseUID = baseUID
            request.leafUID = leafUID; request.pageUID = page; request.replacing = nil; request.initial = data; request.legacyOnly = false
            request.leafNoteUID = nil; request.adding = nil
            request.leafEditingContext = nil
            request.leafCanvasSnapshot = nil
            request.leafBaseline = copied; request.leafReplacements = [:]
            request.questions = marks; request.questionsBaseline = marks; request.questionsNeedingComparison = []
            if let controller {
                controller.usesLeafHistory = true
                controller.questions = marks
                controller.questionsBaseline = marks
                controller.leafBaseline = request.leafBaseline
                controller.leafReplacements = [:]
                controller.leafHistory.rebase(copied)
                controller.saved(data)
                if let savedLeaf = actions.leaf(leafUID) { adoptLeafMarkReading(controller, leaf: savedLeaf, page: page, drawing: data) }
            }
            finishDrawingRecovery(request)
            controller?.savedRequest = request
            editing = next; drawing = request
            changed(); message = "The leaf is saved as a new note"; return true
        } catch { if staged { context.rollback() }; report(error); return false }
    }

    /// A copied version has its own ID, but erasing any observed source ancestor still
    /// reaches it. Flatten the actual edges; never infer lineage from an object's position.
    private func copiedLeafAncestry(_ copied: [WritingElement], observed: [WritingElement],
                                    edges: [String: [String]], pieces: [WritingPiece]) -> [String: [String]] {
        var graph = edges
        for piece in pieces { for (id, parents) in piece.replaces { graph[id, default: []] += parents } }
        func key(_ e: WritingElement) -> String { e.kind + "|" + e.body }
        var available = Dictionary(grouping: observed, by: key), result: [String: [String]] = [:]
        for element in copied {
            let k = key(element)
            guard var matches = available[k], !matches.isEmpty else { continue }
            let source = matches.removeFirst(); available[k] = matches
            var ancestors = Set<String>(), visit = [source.id]
            while let id = visit.popLast() {
                if ancestors.insert(id).inserted { visit += graph[id] ?? [] }
            }
            result[element.id] = ancestors.sorted()
        }
        return result
    }

    /// `for`: the request the caller's canvas belongs to (lane leaf-tabs). A box still built after its page
    /// parked, saving late, is refused: nothing of it is written on the page open now.
    func keepLeafDrawing(_ data: DrawingData, close: Bool, for id: UUID? = nil) -> Bool {
        if let id, drawing?.id != id { return false }
        return TimingWork.span(.leafSave) { keepLeafDrawingNamed(data, close: close) }  // w1-ink: named in the timing log
    }

    private func keepLeafDrawingNamed(_ data: DrawingData, close: Bool) -> Bool {
        guard historyIsNow else { problem = "Back to Now before changing a leaf"; return false }
        guard var request = drawing, let uid = request.leafUID, let page = request.pageUID else { return false }
        // Only this request's own box: its marks, history and baseline (never a parked page's, still built).
        let controller = ownController(request)
        let unsaved = editing?.id, work = continuity.workUID
        let marks = controller?.questions ?? request.questions ?? []
        let markBaseline = controller?.questionsBaseline ?? request.questionsBaseline ?? []
        let comparing = controller?.questionsNeedingComparison ?? Set(request.questionsNeedingComparison ?? [])
        // A journal day's first page exactly as it was printed, with nothing of it saved yet (JournalDays.swift):
        // there is nothing to keep. A day he only looked at then has no leaf, no piece and no start, whatever
        // asked for this save. Only the page as the box opened it on a new day: its headings alone, as printed.
        if let session = request.sermonUID, let day = JournalDays.day(of: session), page == JournalDays.firstPage(day),
           marks.isEmpty, markBaseline.isEmpty, data == JournalDays.startPage(paper: data.paper),
           (controller?.canvasLeafBaseline ?? request.leafBaseline).map(\.id) == JournalDays.headingElements(day).map(\.id),
           actions.leaf(uid) == nil {
            controller?.saved(data)
            finishDrawingRecovery(request)
            drawing = close ? nil : request
            return true
        }
        // A leaf removed while its page was open, here or on another device (the author, 2026-12-07: two leaves removed
        // with their tabs open left the box unable to save, park or close, its alert back at every turn and its
        // recovery copy reopening it at launch). The leaf stays removed and its writing is kept with it, so Restore
        // brings back every stroke; with nothing new on the page there is nothing to keep. The box closes only when
        // its caller closes it (Done, the tab's ×) or it parks (`parkLeafBox` closes it and its tab): a save at a
        // pause in the writing never takes the box from under the Pencil.
        let removedLeaf = actions.leaf(uid).map { $0.removedAt != nil } ?? false
        if removedLeaf, !request.hasUnsavedRecovery, controller?.questionsChanged != true,
           !(controller.map { $0.modified(data, from: request.initial) } ?? (data != request.initial)) {
            controller?.saved(data)
            if close { closeDrawingBox() }
            return true
        }
        // Whether this save began a journal day (its first writing): the journal's lists and Today's line
        // follow the study's revision, moved once for it below.
        var journalBegan = false
        var staged = false
        do {
            let empty = data.strokes.isEmpty && data.texts.isEmpty && data.shapes.isEmpty && data.tapes.isEmpty
            // A board page with only new strokes since it was last saved (lane study-board-zones): `writeLeaf`
            // checks just those, so the near-full page isn't checked again here.
            // A journal day's page too (lane journal: a day of writing is saved hundreds of times, and its page is
            // full by evening): `writeLeaf` takes a journal leaf's new strokes alone, as a board's. When it can't
            // (an erase, a lasso move) it saves the page whole and checks it itself, so nothing goes unchecked here.
            let quick = request.boardUID != nil || JournalDays.isJournal(request.sermonUID)
            // Never from a recovered box or one continued from another device (lane journal's data-safety review):
            // it opened on the unsaved page while its baseline is the page as saved, and "only new strokes since
            // `initial`" would be told of a page the baseline doesn't describe. Its first save goes whole.
            let appendedTo = quick && request.leafNoteUID == nil && !request.hasUnsavedRecovery ? request.initial : nil
            let onlyAdded = appendedTo.map { WritingLeaves.appendedStrokes(data, after: $0) != nil } ?? false
            if !empty, !onlyAdded { _ = try DrawingFormat.checked(data) }
            try actions.checkQuestionSave(marks, baseline: markBaseline, requiringComparison: comparing)
            try actions.saveWaiting(); staged = true
            if onlyAdded, let appendedTo { controller?.leafHistory.noteSaved(appendedTo) }
            _ = controller?.leafSnapshot(data)
            var savedEditor: Editing?
            var kept: [WritingElement] = []
            try actions.withLeafQuestionSave(marks: marks, baseline: markBaseline) {
                // A sermon's own leaf is made with its first writing: an untouched sermon draws no blank block on the Bible.
                if actions.leaf(uid) == nil, let session = request.sermonUID, let sermon = actions.sermon(session), uid == SermonScroll.leafUID(session) {
                    _ = try actions.sermonLeaf(sermon, saving: false)
                }
                if actions.leaf(uid) == nil, let pending = request.leafNoteUID, var editor = editing {
                    guard editor.noteUID == nil || editor.noteUID == pending else {
                        throw StudyActions.Problem.message("The note changed while this page was open. Keep the drawing open or save it as a new note.")
                    }
                    let body = editor.body + "\n\n![Handwritten note](leaf:" + uid + ")"
                    let note: Note
                    if let existing = actions.note(pending) {
                        note = existing
                        if actions.body(existing) != body { _ = try actions.edit(existing, from: editor.baseUID.flatMap { base in actions.revisions(of: pending).first { $0.uid == base } }, body: body, saving: false) }
                    } else if editor.workflowRunUID != nil {
                        editor.body = body
                        try saveNewWorkflowAnswer(&editor, noteUID: pending, saving: false)
                        guard let answer = editor.noteUID.flatMap(actions.note) else { throw StudyActions.Problem.message("The answer note could not be kept") }
                        note = answer
                    } else {
                        note = try actions.newNote(editor.anchor, body: body, highlightUID: editor.highlightUID, notebookUID: editor.notebookUID, tags: editor.tags, title: editor.titleText, uid: pending, saving: false)
                    }
                    if let runUID = editor.workflowRunUID, let step = editor.workflowStepID {
                        guard let run = actions.workflowRun(runUID) else { throw StudyActions.Problem.message("The study for this answer is not here yet") }
                        try actions.attachWorkflowAnswer(run, step: step, note: note, saving: false)
                    }
                    _ = try actions.addLeaf(editor.anchor, title: editor.titleText, noteUID: pending, saving: false)
                    editor.noteUID = pending; editor.baseUID = actions.current(note)?.uid
                    editor.body = body; editor.original = body; editor.savedTitle = editor.titleText
                    savedEditor = editor
                }
                guard let leaf = actions.leaf(uid) else { throw StudyActions.Problem.message("The leaf is still arriving") }
                // A journal day's first writing (JournalDays.swift): the day begins in this save, not when it was
                // opened, and its printed section goes in as one piece every device makes alike. Before the page's
                // own save, so that save finds the headings kept and announces every new row together.
                if let session = request.sermonUID, JournalDays.isJournal(session), let day = actions.sermon(session) {
                    journalBegan = try actions.beginJournalDay(day, leaf: leaf, page: page)
                }
                kept = try actions.writeLeaf(leaf, page: page, baseline: controller?.canvasLeafBaseline ?? request.leafBaseline, drawing: data,
                                      replaces: controller?.leafReplacements ?? request.leafReplacements, history: controller?.leafHistory, saving: false,
                                      appendedTo: appendedTo, toRemoved: removedLeaf)
                try actions.recordLeafQuestions(marks, baseline: markBaseline, leaf: leaf, page: page, requiringComparison: comparing)
            }
            staged = false
            if let savedEditor { editing = savedEditor }
            request.leafNoteUID = nil; request.initial = data; request.leafBaseline = kept
            controller?.leafReplacements = [:]
            controller?.leafBaseline = request.leafBaseline
            request.leafReplacements = [:]
            request.questions = marks; request.questionsBaseline = marks; request.questionsNeedingComparison = []
            controller?.saved(data)
            if let controller, let leaf = actions.leaf(uid) {
                // w1-ink: a page with no marks, saved with none and holding no saved reading, asks the study for no
                // leases (they read every mark in the study): the same answer, an empty one, without the read.
                if marks.isEmpty, markBaseline.isEmpty, controller.savedMarkLeases.isEmpty {
                    controller.savedDrawingUID = "leaf-page/" + leaf.uid + "/" + page
                    controller.adoptSavedMarks([:], drawing: data)
                } else {
                    TimingWork.span(.leases) { adoptLeafMarkReading(controller, leaf: leaf, page: page, drawing: data) }
                }
                // end w1-ink
                request.questions = controller.questions; request.questionsBaseline = controller.questionsBaseline
            }
            finishDrawingRecovery(request)
            controller?.savedRequest = request
            if close { drawing = nil } else { keepSavedPage(request) }
            if journalBegan { journalChanged(); changed() }
            if let savedEditor {
                if let unsaved { workSaved(savedEditor, was: unsaved, work: work); noteSavedForDrawing(savedEditor, was: unsaved) }
                // The answer link was committed with the leaf above; only presentation remains.
                if let run = savedEditor.workflowRunUID { studyColumn.workflowUID = run }
                sermonPageSaved(savedEditor)
                changed()
            } else if close {
                // A sermon's own page is in no note's words, so no note's handwriting is read again for it
                // (every note's, in the reader's body: three-quarters of End sermon's freeze, 2026-11-04).
                pageChanged(ink: false, strokesOnly: request.sermonUID != nil && !page.hasPrefix("sermon-page/"))
            } else {
                // The box goes on: the reader behind or beside it works its leaves out again when it
                // closes or goes behind, not for every pause in the writing (1.5 s on the iPad simulator).
                scrollWritten(ink: false, leaf: true)
            }
            if removedLeaf, close { message = "Kept with the removed leaf (Restore brings it back)" }
            else if close { message = "Leaf saved" }
            return true
        } catch { if staged { context.rollback() }; report(error); return false }
    }

    func toggleLeaf(_ uid: String) {
        drainPageWriting()
        if foldedLeaves.contains(uid) { foldedLeaves.remove(uid) } else { foldedLeaves.insert(uid) }
        if Self.keepsViewSettings { defaults.set(foldedLeaves.sorted(), forKey: "foldedLeaves") }
        writingRevision += 1
    }

    func noteLeafOpen(_ note: Note) -> Bool { drawing?.leafUID == WritingLeaves.noteUID(note.uid) }
}
