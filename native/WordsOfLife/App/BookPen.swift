import Foundation

// The Pen on a book's page (lane Pen on books, docs/lanes/pen-on-books.md): the Bible's ink, the
// highlighter's stroke and the eraser on every page the reader opens (a classic book, his books and
// sermons in the vault, a commentary read through, Spurgeon's sermons). The page is laid out as a
// chapter, each paragraph a verse (BookText.swift), in the same text view and ink layer as the
// Bible; what's kept is a `ScriptureInk` whose `resource` names the book, and `book` and `chapter`
// the page, as notes and highlights on books are. The window's one Pen (`scriptureInk`) writes on
// every page; each page's text view carries its own page (`InkPlace`), so a stroke is kept on the
// page it was drawn on whatever the tile shows by then. Nothing drawn on a book goes into the note
// being written into (`noteForNewMarks`): nothing on a book's page shows that note, and a mark would
// quietly attach it there (the UX review of the lane; the notes rewrite's foundation 3).

extension AppModel {
    /// A book's page: an open session's (the tiles' or the column beside the Bible's) as it shows,
    /// else read from the shelf.
    func readingPage(_ id: Reading.PageID) -> Reading.Page? {
        if let open = (openBooks + Array(besideBooks.values)).lazy.compactMap({ $0.page }).first(where: { $0.id == id }) { return open }
        return shelf.page(id)
    }

    /// Where ink drawn on a book session's page now goes: the page and the highlighter's colour (as
    /// `inkPlace` is the Bible's), in no note.
    func inkPlace(_ session: BookSession) -> InkPlace? {
        session.page.map {
            InkPlace(book: $0.id.key, chapter: $0.id.number, note: nil, highlightColor: scriptureInk.highlightColor ?? lastColor,
                     resource: $0.id.book.resource)
        }
    }

    /// A book page's ink, placed for its text view: each mark on its word as the page reads now. On a
    /// page whose text changed since (another build of the book), a mark finds its word again by its
    /// quote and the words either side (Reading.locateExactly); one whose word is gone, or can't be
    /// told from another, isn't drawn, and is kept.
    func inkOnPage(_ page: Reading.Page) -> [PlacedInk] {
        let key = "\(page.id.id) \(page.sha256.prefix(12)) \(revision) \(inkRevision)"
        let cache = scriptureInk.bookCache
        if let found = cache.entries[page.id.id], found.key == key { return found.placed }
        let placed = actions.inks(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number).compactMap { ink -> PlacedInk? in
            guard let at = Reading.locateExactly(ink.anchor, in: page) else { return nil }
            return PlacedInk(id: ink.uid, verse: at.start, offset: at.startOffset, strokes: actions.drawnStrokes(ink), kind: ink.inkKind,
                             endVerse: at.end, endOffset: at.endOffset)
        }
        // The pages open in this window, a few more at most (a long read keeps no page it left).
        if cache.entries.count > 24 { cache.entries = cache.entries.filter { k, _ in (openBooks + Array(besideBooks.values)).contains { $0.page?.id.id == k } } }
        cache.entries[page.id.id] = (key, placed)
        return placed
    }

    /// The pages of books in the iPhone's column below the Bible (its BookReader beside the text has no
    /// ink bar of its own: the Bible's counts and undoes theirs too). None on the Mac and the iPad,
    /// whose column things are tabs with their own bars.
    var booksBelowTheBible: [Reading.Page] {
        guard !AppModel.columnsAreTabs, besideOpen else { return [] }
        return besideColumns.compactMap { besideBooks[$0]?.page }.filter { !$0.paragraphs.isEmpty }
    }

    /// What a book session's text view shows of ink now: its page's marks and the window's Pen.
    func inkOnBook(_ session: BookSession, dark: Bool, pencil: Bool = false) -> ChapterInk? {
        guard let page = session.page, !page.paragraphs.isEmpty else { return nil }
        var ink = inkInHand(dark: dark, pencil: pencil)
        ink.chapter = page.id.id
        ink.inks = inkOnPage(page)
        ink.handwriting = handwritingDecorations.filter { $0.resource == page.id.book.resource && $0.chapter == page.id.id }
        ink.note = nil
        return ink
    }

    /// What the ink layer on a book's page asked for, kept on `place`'s page (the one it was drawn
    /// on): ink on a word, the highlighter's words, an erased mark or highlight, the eraser's switch.
    func bookInk(_ event: InkEvent, on place: InkPlace) {
        switch event {
        case let .add(uid, verse, start, end, strokes):
            guard let id = place.page, let page = readingPage(id) else { return }
            _ = savePage(ink: true) {
                // Its word and the words either side, unless they're on the page more than once.
                let anchor = Reading.placeable(try StudyActions.anchor(in: page.asChapter, start: verse, end: verse, startOffset: start,
                                                                       endOffset: end, resource: id.book.resource), in: page)
                let ink = try actions.addInk(on: anchor, strokes: strokes, kind: .free, noteUID: nil, uid: uid)
                scriptureInk.undo.append(.added(ink.uid))
                scriptureInk.trimUndo()
            }
        case let .append(uid, strokes): appendInk(uid, strokes: strokes)
        case let .highlight(span): highlightBook(span, on: place)
        case let .erase(uid): eraseInk(uid)
        case let .eraseHighlights(spans): eraseBookHighlights(spans, on: place)
        case .handwritingReference: break
        case .toggleEraser: toggleInkEraser()
        }
    }

    /// The highlighter's stroke on a book's page: the words it crossed highlighted there (a highlight
    /// on the book, as its selection bar makes), in the colour of when it was drawn, in no note.
    private func highlightBook(_ span: InkSpan, on place: InkPlace) {
        guard let id = place.page, let page = readingPage(id),
              let anchor = try? StudyActions.anchor(in: page.asChapter, start: span.start, end: span.end, startOffset: span.startOffset,
                                                    endOffset: span.endOffset, resource: id.book.resource) else { return }
        let color = place.highlightColor ?? scriptureInk.highlightColor ?? lastColor
        do {
            let target = actions.marks(on: anchor).first
            let action = try actions.highlighting(anchor, color: color, style: target?.style ?? "fill", preset: nil, additive: false,
                                                  target: target, notebookUID: filingNotebookUID, noteUID: nil, meaning: nil).action
            // A step of the bar's Undo on this page, by the change it made (Codex's branch review).
            scriptureInk.undo.append(.highlightChanges(page: id.id, actions: [action]))
            scriptureInk.trimUndo()
            changed()
        } catch { report(error) }
    }

    /// The eraser over a book's highlighted words: they come out of their highlights (the rest of each
    /// and its notes stay), as on the Bible; Undo in the ink bar brings them back.
    private func eraseBookHighlights(_ spans: [InkSpan], on place: InkPlace) {
        guard let id = place.page, let page = readingPage(id) else { return }
        let chapter = page.asChapter
        var done: [String] = []
        for span in spans {
            guard let anchor = try? StudyActions.anchor(in: chapter, start: span.start, end: span.end, startOffset: span.startOffset,
                                                         endOffset: span.endOffset, resource: id.book.resource) else { continue }
            do {
                // Each mark compared as the page shows it (Codex's plan review: never by stale numbers).
                if let action = try actions.erasing(anchor, in: chapter, shown: { Reading.locate($0, in: page) }).action { done.append(action) }
            } catch { report(error) }
        }
        guard !done.isEmpty else { return }
        scriptureInk.undo.append(.highlightChanges(page: id.id, actions: done))
        scriptureInk.trimUndo()
        changed()
    }
}

// MARK: Writing beside and under a book's paragraphs (lane Pen on books, step 2)

// The Bible's margin and rooms (Model/PageWriting.swift) on a book's page: Make room under a
// paragraph, the margin beside the book's text where it has room, written in with the Pen (the
// Mac's mouse) and the Pencil, typed on the Mac with the Pen off. A record's `resource` names the
// book, `book` and `chapter` the page, `start` and `end` its paragraphs, and its anchors (the
// page's hash, the paragraph's words and its neighbours') find its paragraph again when the book's
// text changes (Reading.paragraph); one whose paragraph is gone stands after the page's last
// paragraph, labelled. Strokes are kept as ops the moment they lift (StrokeOps), through the
// window's one queue, each op naming its record or its page. Nothing goes into a note.

extension AppModel {
    /// Each paragraph's anchors on the session's page, worked out once per page's text.
    func writingAnchors(_ session: BookSession) -> [Int: WritingAnchor] {
        guard let page = session.page else { return [:] }
        let key = "\(page.id.id)#\(page.sha256)"
        if session.anchorsCache.key == key { return session.anchorsCache.anchors }
        let anchors = Reading.writingAnchors(in: page)
        session.anchorsCache = (key, anchors)
        return anchors
    }

    /// The writing on a book session's page (rooms and margin sections), placed at their paragraphs
    /// as the page reads now, worked out again only after a change.
    func bookWritingBlocks(_ session: BookSession) -> [PageWritings.Block] {
        guard let page = session.page, !page.paragraphs.isEmpty else { return [] }
        let key = "\(page.id.id)#\(page.sha256.prefix(12))#\(revision)#\(writingRevision)"
        if session.writingCache.key == key { return session.writingCache.blocks }
        let shown = actions.pageWritings(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number).filter {
            PageWritings.shows(place: $0.kind, empty: $0.isEmpty, keep: $0.keep, removed: false, verse: $0.end, highlighted: [],
                               openedThisVisit: false)
        }
        let last = page.paragraphs.count
        let blocks = shown.map { w -> PageWritings.Block in
            // Where it stands: a room under its last paragraph, a section beside its first.
            let at = w.kind == .room ? w.end : w.start
            let found = w.anchor.flatMap { Reading.paragraph(at, anchoredAt: $0, in: page) }
            let shift = (found ?? last) - at
            let start = found == nil ? last : min(last, max(1, w.start + shift)), end = found == nil ? last : min(last, max(start, w.end + shift))
            return PageWritings.Block(uid: w.uid, place: w.kind, start: start, end: end, title: w.title, folded: w.folded,
                                      height: w.height, order: w.order, drawing: actions.drawnDrawing(w), noteUID: w.noteUID,
                                      text: w.kind == .margin ? w.text ?? "" : "", keep: w.keep,
                                      unplaced: found == nil, side: w.margin)
        }
        let placed = blocks
        let leavesKey = "\(page.id.id)#\(page.sha256.prefix(12))#\(revision)#\(leavesRevision)"
        if session.leavesCache.key != leavesKey {
            ReaderWork.count("leafBlocksWorkedOut")
            session.leavesCache = (leavesKey, leafBlocks(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number, page: page))
        }
        let combined = placed + session.leavesCache.blocks
        session.writingCache = (key, combined)
        return combined
    }

    /// A book page's end overflow is its session's own (one per tile): the same page open in two tiles
    /// of different widths wraps differently, and one shared value would have them take turns.
    static func endOverflowKey(_ session: BookSession, _ id: Reading.PageID) -> String {
        PageWritingWhere(book: id.key, chapter: id.number, noteUID: nil, resource: id.book.resource).page + "#" + String(UInt(bitPattern: ObjectIdentifier(session).hashValue))
    }

    /// The room to open after each paragraph of a book session's page, in points of text at `fontSize`.
    func bookRoomSpacing(_ session: BookSession, fontSize: CGFloat, measureEms: Double? = nil) -> [Int: CGFloat] {
        guard let page = session.page else { return [:] }
        let blocks = bookWritingBlocks(session)
        guard !blocks.isEmpty else { return [:] }
        let measure = measureEms ?? ReadingLook.shared.style.measure.ems.map(Double.init)
        let spacing = PageWritings.spacing(blocks, lineEms: pageLineEms, textWidthEms: measure ?? 32, fontSize: Double(fontSize))
        let ems = PageWritings.withEndOverflow(spacing, overflow: pageWritingSession.endOverflow[Self.endOverflowKey(session, page.id)] ?? 0,
                                               last: page.paragraphs.isEmpty ? nil : page.paragraphs.count)
        return ems.mapValues { CGFloat($0) * fontSize }
    }

    /// What a book session's text view shows of writing on its page, for the page's plan (as
    /// `pageWritingSpec` is the Bible's): nil with no margin and nothing written.
    func bookWritingSpec(_ session: BookSession, plan: PageRoom.Plan, dark: Bool) -> PageWritingSpec? {
        guard let page = session.page, !page.paragraphs.isEmpty else { return nil }
        let blocks = bookWritingBlocks(session)
        var pagePen = scriptureInk.inkPen
        pagePen.color = scriptureInk.color
        ScriptureInks.pagePen = pagePen
        let lane = plan.lane != .off

        let model = self, id = page.id
        #if os(iOS)
        let editable = true
        #else
        let editable = scriptureInk.active
        #endif
        return PageWritingSpec(key: session.writingCache.key + "#\(plan.lane.rawValue)#\(Int(plan.gutter))#\(Int(plan.leftGutter))" + (editable ? "#pen" : ""),
                               blocks: blocks, lane: lane, laneGap: PageRoom.glossGap,
                               laneWidth: max(0, plan.gutter - PageRoom.glossGap), leftLane: plan.leftGutter > 0, lineEms: pageLineEms,
                               editable: editable, fingerDraws: scriptureInk.fingerDrawsNow || ScriptureInks.fingerIsPencil, erasing: scriptureInk.erasing,
                               at: PageWritingWhere(book: id.key, chapter: id.number, noteUID: nil, resource: id.book.resource,
                                                    anchors: writingAnchors(session)),
                               pen: pagePen, dark: dark, onEvent: { event in
            // After the view's own handling of the touch.
            DispatchQueue.main.async { model.bookWriting(event, on: id) }
        }, onOp: { op in model.strokeOps.add(op) },
           opState: { model.strokeOps.state(of: $0) },
           pendingOps: { model.strokeOps.pending() }, erasePending: { model.strokeOps.erase($0, go: $1, pass: $2) },
           recordLive: { uid in model.actions.pageWriting(uid).map { $0.removedAt == nil } ?? false },
           drain: { model.drainPageWriting() }, onLeaf: { [container = model.context.container] event in withExtendedLifetime(container) { model.leafEvent(event) } },
           onEndOverflow: { [weak session] ems in if let session { model.pageEndOverflow(ems, page: Self.endOverflowKey(session, id)) } })
    }

    /// The session showing a book's page, if one does.
    private func session(showing id: Reading.PageID) -> BookSession? {
        (openBooks + Array(besideBooks.values)).first { $0.page?.id == id }
    }

    /// What the writing layer on a book's page asked for, kept on `id`'s page (the one it was
    /// written on), whatever the session shows by then.
    func bookWriting(_ event: PageWritingEvent, on id: Reading.PageID) {
        drainPageWriting()
        let open = session(showing: id)
        let resource = id.book.resource
        switch event {
        case let .write(uid, strokes, height, base):
            guard let writing = actions.pageWriting(uid) else { return }
            if writing.kind == .margin { open?.writingIn = uid }
            _ = save { try actions.write(writing, strokes: strokes, height: height, base: base) }
        case let .newSection(verse, strokes, height, at, side):
            let anchor = at?.anchors[verse] ?? readingPage(id).map { Reading.writingAnchor(paragraph: verse, in: $0) }
            _ = save {
                let section = try actions.addSection(book: id.key, chapter: id.number, start: verse, end: verse, height: height, at: anchor, side: side)
                try actions.write(section, strokes: strokes, height: height)
                open?.writingIn = section.uid
            }
        case let .fold(uid, folded):
            guard let writing = actions.pageWriting(uid) else { return }
            if folded && uid == open?.writingIn { open?.writingIn = nil }
            _ = save { try actions.fold([writing], folded) }
        case .foldAll(let fold):
            guard let open else { return }
            let uids = Set(PageWritings.toFold(bookWritingBlocks(open), fold: fold, writing: open.writingIn))
            let writings = actions.pageWritings(resource: resource, book: id.key, chapter: id.number).filter { uids.contains($0.uid) }
            guard !writings.isEmpty else { return }
            _ = save { try actions.fold(writings, fold) }
        case let .retitle(uid, title):
            guard let writing = actions.pageWriting(uid) else { return }
            _ = save { try actions.retitle(writing, title) }
        case let .resize(uid, lines):
            guard let writing = actions.pageWriting(uid), writing.kind == .room else { return }
            _ = save { try actions.resizeRoom(writing, lines: lines, lineEms: pageLineEms) }
        case .remove(let uid):
            guard let writing = actions.pageWriting(uid) else { return }
            _ = save { try actions.remove(writing) }
        case .restore(let uid):
            guard let writing = actions.pageWriting(uid), writing.removedAt != nil else { return }
            _ = save { try actions.remove(writing, restore: true) }
        case let .type(uid, text):
            guard let writing = actions.pageWriting(uid) else { return }
            open?.writingIn = uid
            _ = save { try actions.type(writing, text) }
        case let .newTyped(verse, text, at):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let anchor = at?.anchors[verse] ?? readingPage(id).map { Reading.writingAnchor(paragraph: verse, in: $0) }
            _ = save {
                let section = try actions.addSection(book: id.key, chapter: id.number, start: verse, end: verse, text: text, height: 0, at: anchor)
                open?.writingIn = section.uid
            }
        }
    }

    // MARK: Make room on a book's words

    /// Make room is offered for the book's selected words (its selection bar, its words' menu, the
    /// menu bar's Make Room Under Selection).
    var canMakeRoomOnBook: Bool {
        guard let session = surface, let page = session.page, !page.paragraphs.isEmpty else { return false }
        return session.selectedAnchor() != nil
    }

    /// Ruled room under the last selected paragraph of a book, as Make room does on the Bible, in no note.
    func makeRoomOnBook(lines asked: Int? = nil) {
        guard let session = surface, let page = session.page, let anchor = session.selectedAnchor() else { return }
        let lines = asked ?? PageWritings.autoRoomLines(verses: anchor.end - anchor.start + 1)
        do {
            // Room already under that paragraph as the page reads now (found by its anchors, even if the
            // book's text changed since it was made) takes the size; else new room there.
            if let shown = bookWritingBlocks(session).first(where: { $0.place == .room && !$0.unplaced && $0.end == anchor.end }),
               let room = actions.pageWriting(shown.uid) {
                try actions.resizeRoom(room, lines: lines, lineEms: pageLineEms)
            } else {
                try actions.makeRoom(book: page.id.key, chapter: page.id.number, start: anchor.start, end: anchor.end, lines: lines,
                                     lineEms: pageLineEms, noteUID: nil, at: Reading.writingAnchor(paragraph: anchor.end, in: page))
            }
            session.selection = nil
            session.deselectToken += 1
            pageChanged(ink: false, strokesOnly: true, pageOnly: true)  // this page's room alone, as on the Bible
        } catch { report(error) }
    }

    /// A book's words' menu (iPad edit menu, Mac right-click): Make Room, as on the Bible.
    func roomMenu(_ session: BookSession, for chosen: Selection) -> [WordMenuItem] {
        guard session.page?.paragraphs.isEmpty == false, chosen.start >= 1 else { return [] }
        let make = WordMenuItem(title: "Space to Write") { [weak self, weak session] in
            guard let self, let session else { return }
            session.selection = chosen
            self.surface = session
            self.makeRoomOnBook()
        }
        guard let id = session.page?.id else { return [make] }
        let leaf = WordMenuItem(title: "New Leaf After \(chosen.end)") { [weak self, weak session] in
            guard let self, let session else { return }; session.selection = chosen; self.newLeafOnBook(session)
        }
        return [make, leaf] + removedRooms(session, at: chosen.end).map { room in
            WordMenuItem(title: Self.restoreRoomTitle(room, long: false)) { [weak self] in self?.bookWriting(.restore(uid: room.uid), on: id) }
        }
    }

    /// A book page's removed rooms with writing under this paragraph, found where its live rooms
    /// would stand (their anchors, as `bookWritingBlocks` places them); one whose paragraph is gone
    /// stands after the last paragraph, so it's offered there (lane ni-ink, W1-17).
    func removedRooms(_ session: BookSession, at paragraph: Int) -> [PageWriting] {
        guard let page = session.page, !page.paragraphs.isEmpty else { return [] }
        let last = page.paragraphs.count
        let removed = actions.pageWritings(resource: page.id.book.resource, book: page.id.key, chapter: page.id.number, removed: true)
            .filter { $0.kind == .room && $0.removedAt != nil && !$0.isEmpty }
        return Self.newestRemovedFirst(removed.filter { w in
            let found = w.anchor.flatMap { Reading.paragraph(w.end, anchoredAt: $0, in: page) }
            return min(last, found ?? last) == paragraph
        })
    }
}
