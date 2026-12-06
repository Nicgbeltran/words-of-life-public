import Foundation

/// Leaf controls use the same drawing box and save queue as the rest of the page.
enum LeafEvent {
    case fold(String), open(String, String?), remove(String), retitle(String, String)
    case type(String, String, CGPoint, String)
    case olderDevice(String)
}

extension AppModel {
    /// Called by the first window's view task, after appearance and a frame's breathing room.
    /// The migration's bulk scan never runs in App.init. A cancelled task (its window gone, or
    /// the view built again) still ends the wait: the move then starts at once, never stranded.
    func finishLeafStartup() async {
        await afterLaunchHold()
        if defersLeafStartup {
            try? await Task.sleep(for: .milliseconds(250))
            endLeafDeferral()
        }
        await settleWaitingScrollWriting()
    }

    /// How long the launch holds the move back when no window's task ends the wait: a launch in
    /// the background, or one restoring no window, opens no window at all (the real-study trial
    /// of 2026-11-01 waited four minutes and moved nothing).
    static let leafDeferralLimit: TimeInterval = 5

    /// Ends the wait once it has lasted `leafDeferralLimit`: App.init schedules this, and every
    /// lifecycle maintenance asks too.
    func endLeafDeferralIfDue(at date: Date = .now) {
        guard defersLeafStartup else { return }
        guard let since = pulse.leafDeferredSince, date.timeIntervalSince(since) < Self.leafDeferralLimit else {
            return endLeafDeferral()
        }
    }

    /// The wait's one end: warm the coverage index, clear the flag (always, so nothing can leave
    /// it set), start the move. Nothing shown was held back (the reader projects leaves from its
    /// first layout), so nothing is built again here; the move redraws what it moves.
    func endLeafDeferral() {
        guard defersLeafStartup else { return }
        _ = studyAccess.withActions { actions in _ = LeafMigrationCache.of(actions.context).index(actions) }
        defersLeafStartup = false
        moveLeavesInBackground()
    }

    func leafBlocks(resource: String = StudyBible.id, book: String, chapter: Int, page: Reading.Page? = nil) -> [PageWritings.Block] {
        let leaves = actions.leaves(resource: resource, book: book, chapter: chapter).filter { leaf in
            guard let note = leaf.noteUID.flatMap(actions.note) else { return true }
            return actions.noteHandwritingMoved(note)
        }
        return leaves.flatMap { leaf -> [PageWritings.Block] in
            let found = page.flatMap { Reading.paragraph(leaf.afterVerse, anchoredAt: WritingAnchor(resource: leaf.resource, sourceHash: leaf.sourceHash, quote: leaf.quote, contextBefore: leaf.contextBefore, contextAfter: leaf.contextAfter), in: $0) }
            let verse = page.map { found ?? $0.paragraphs.count } ?? actions.sermonLeafAnchor(leaf).start
            let unplaced = page != nil && found == nil
            let folded = foldedLeaves.contains(leaf.uid)
            var pages = actions.leafPages(leaf)
            if pages.isEmpty {
                let page = pageWritingSession.emptyLeafPages[leaf.uid] ?? UUID().uuidString.lowercased()
                pageWritingSession.emptyLeafPages[leaf.uid] = page
                pages = [(page, DrawingData(height: 100, paper: "plain", strokes: []))]
            }
            if folded { pages = Array(pages.prefix(1)) }
            let geometries = actions.leafPageGeometries(leaf)
            let parents = Set(geometries.values.compactMap(\.continuationOf))
            return pages.enumerated().map { index, item in
                let (page, drawing) = item
                let encoded = actions.encodedLeafPage("leaf-page/" + leaf.uid + "/" + page, drawing)
                return PageWritings.Block(uid: "leaf-page/" + leaf.uid + "/" + page, place: .room,
                    start: verse, end: verse, title: leaf.sessionUID.flatMap(actions.sermon)?.displayTitle ?? leaf.title, folded: folded,
                    height: max(Double(drawing.height), index == 0 ? leaf.minHeight : 0), order: leaf.order,
                    drawing: encoded.bytes, noteUID: leaf.noteUID,
                    leafUID: leaf.uid, pageUID: page, leafWidth: Double(drawing.width), leafLowest: encoded.bounds.map { Double($0.maxY) }, leafFirst: index == 0, leafOlderDevice: index == 0 && actions.handwritingContributors(leaf).contains { actions.editedOnOlderDevice($0.uid) }, leafLast: index == pages.count - 1, leafContinuationOf: geometries[page]?.continuationOf, leafContinues: parents.contains(page),
                    leafJoin: LeafContinuation.join(height: drawing.height), unplaced: unplaced)
            }
        }
    }

    @discardableResult func leafEvent(_ event: LeafEvent) -> Bool {
        guard historyReturnToNow() else { return false }
        drainPageWriting()
        switch event {
        case .olderDevice(let uid):
            guard let leaf = actions.leaf(uid), let note = actions.handwritingContributors(leaf).first(where: { actions.editedOnOlderDevice($0.uid) }) else { return false }
            guard let old = actions.legacyNoteDrawings(note).first else { message = "That older revision has no drawing link. Earlier Versions keeps its history."; return true }
            openNoteLeaf(note, drawingUID: old)
        case .fold(let uid): toggleLeaf(uid)
        case let .open(uid, page): if let leaf = actions.leaf(uid) { openLeaf(leaf, page: page) }
        case .remove(let uid):
            guard let leaf = actions.leaf(uid) else { return false }
            if leaf.noteUID != nil { leafRemoval = uid }
            else { _ = save { try actions.remove(leaf) } }
        case let .type(uid, page, point, text):
            guard let leaf = actions.leaf(uid), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return save { try actions.typeOnLeaf(leaf, page: page, point: point, text: text) }
        case let .retitle(uid, title): if let leaf = actions.leaf(uid) { _ = save { try actions.retitle(leaf, title) } }
        }
        return true
    }

    func confirmLeafRemoval() {
        guard let uid = leafRemoval, let leaf = actions.leaf(uid) else { return }
        leafRemoval = nil; _ = save { try actions.remove(leaf) }
    }

    func newLeafOnBook(_ session: BookSession) {
        guard historyReturnToNow() else { return }
        guard let page = session.page, let chosen = session.selection,
              let anchor = try? StudyActions.anchor(in: page.asChapter, start: chosen.end, end: chosen.end, resource: page.id.book.resource) else { return }
        do { let leaf = try actions.addLeaf(anchor); changed(); openLeaf(leaf) } catch { report(error) }
    }
}

extension StudyActions {
    /// Type through the same page limit and source-scale continuation rule as inline ink.
    func typeOnLeaf(_ leaf: WritingLeaf, page: String, point: CGPoint, text: String) throws {
        try requireHistoryNow()
        try saveWaiting()
        let source = leafPages(leaf).first { $0.0 == page }?.1 ?? DrawingData(height: 100, paper: "plain", strokes: [])
        guard point.x.isFinite, point.y.isFinite, (0...Double(source.width)).contains(point.x), point.y >= 0,
              point.y < LeafContinuation.limit * Double(DrawingFormat.maxStrokes) else { throw Problem.message("This text box is outside the leaf") }
        let typed = DrawingData.Text(x: point.x, y: point.y, width: min(700, max(100, Double(source.width) - point.x)),
                                     size: 20, color: "ink", text: text)
        // The page's own band ends at its reach (6000 unless he has grown it past that); what is typed
        // below goes on continuation pages, 6000 units each (LeafContinuation.reach).
        let geometries = leafPageGeometries(leaf)
        let reach = LeafContinuation.reach(height: source.height, continues: geometries.values.contains { $0.continuationOf == page })
        let parts = try LeafContinuation.textParts(typed, reach: reach)
        let lowest = Double(DrawingTexts.bounds(typed).maxY)
        let index = max(parts.map(\.index).max() ?? 0, LeafContinuation.lastBand(lowest, reach: reach)), id = UUID()
        guard index < DrawingFormat.maxStrokes else { throw Problem.message("This text needs too many leaf pages") }
        let geometry = WritingLeaves.Geometry(source, continuationOf: geometries[page]?.continuationOf)
        do {
            for n in 0...index {
                let (uid, g) = LeafContinuation.page(source: page, geometry: geometry, index: n, id: id)
                let baseline = leafElements(leaf, page: uid)
                var drawing = n == 0 ? source : g.drawing
                // Overflowed past a tall page's reach: the page is kept that tall in this save, so the
                // new page joins where the words were split (writeLeaf keeps a geometry-only piece
                // when nothing else on the page changed).
                if n == 0, index > 0 { drawing.height = LeafContinuation.grown(geometry, reach: reach).height }
                drawing.texts += parts.filter { $0.index == n }.map(\.text)
                drawing = WritingLeaves.drawing(WritingLeaves.elements(drawing), original: drawing)
                try writeLeaf(leaf, page: uid, baseline: baseline, drawing: drawing, saving: false, continuationOf: g.continuationOf)
            }
            #if DEBUG
            if Self.failSaves { throw SaveFailed(reason: "The test's save failed") }
            #endif
            try context.save()
        } catch { context.rollback(); throw error }
    }
}

extension LeafContinuation {
    struct TextPart { var index: Int; var text: DrawingData.Text }

    /// Plain inline typing uses the painter's line breaks, retaining the original characters
    /// (including repeated spaces and explicit newlines). A line is indivisible: if its ink
    /// straddles the join it stays at its original origin and paints over the join. Later lines
    /// belong to the next page. No glyph is clamped, shifted down, or saved at a negative origin.
    /// `reach`: where the source page's own band ends (`reach(height:continues:)`; 6000 for a page
    /// that never grew); later bands are 6000 units each.
    static func textParts(_ text: DrawingData.Text, reach: Double = limit) throws -> [TextPart] {
        guard text.text.unicodeScalars.count <= DrawingFormat.maxTextLength else {
            throw StudyActions.Problem.message("A pasted text needs 1–5,000 characters")
        }
        let lines = DrawingTexts.lines(text), units = Array(text.text.utf16)
        var cursor = 0, out: [TextPart] = []
        for (i, line) in lines.enumerated() {
            let start = cursor
            for c in line.text.utf16 {
                if c == 32 {
                    guard cursor < units.count, units[cursor] == 32 else { throw StudyActions.Problem.message("This text's line breaks could not be kept") }
                    while cursor < units.count, units[cursor] == 32 { cursor += 1 }
                } else {
                    while cursor < units.count, units[cursor] == 32 { cursor += 1 }
                    guard cursor < units.count, units[cursor] == c else { throw StudyActions.Problem.message("This text's line breaks could not be kept") }
                    cursor += 1
                }
            }
            while cursor < units.count, units[cursor] == 32 { cursor += 1 }
            if cursor < units.count, units[cursor] == 10 { cursor += 1 }
            let raw = String(decoding: units[start..<cursor], as: UTF16.self)
            let y = text.y + Double(i) * DrawingTexts.lineHeight(text)
            let (index, top) = band(y, reach: reach)
            if out.last?.index == index { out[out.count - 1].text.text += raw }
            else {
                var part = text; part.y = y - top; part.text = raw
                out.append(TextPart(index: index, text: part))
            }
        }
        guard cursor == units.count else { throw StudyActions.Problem.message("This text's line breaks could not be kept") }
        // DrawingFormat refuses a whitespace-only box. Keep such characters with their
        // adjacent words instead of silently dropping them at a page boundary. A leading
        // blank run keeps its original origin; the painting extent includes that overflow.
        var kept: [TextPart] = [], leading: TextPart?
        for part in out {
            if part.text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !kept.isEmpty { kept[kept.count - 1].text.text += part.text.text }
                else if var prefix = leading { prefix.text.text += part.text.text; leading = prefix }
                else { leading = part }
            } else if var prefix = leading {
                prefix.text.text += part.text.text; kept.append(prefix); leading = nil
            } else { kept.append(part) }
        }
        return kept
    }
}
