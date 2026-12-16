import Foundation
import SwiftData

enum BibleHistoryMode: Equatable {
    case now, fresh, asOf(Date)
    var key: String {
        switch self { case .now: "now"; case .fresh: "fresh"; case .asOf(let date): "asof/\(date.timeIntervalSince1970)" }
    }
}

/// One per-window chronological stack; expected heads protect later edits from an old Undo.
enum HistoryUndo: Equatable {
    case note(uid: String, previous: String, expected: String)
    case highlight(action: String)
    case place(receipt: String)
}

/// Weakly-captured view gates; no store or preferences. The layer waits for PencilKit's handoff.
@MainActor
enum HistoryCanvasRegistry {
    typealias Gate = (@escaping () -> Void) -> Void
    static var gates: [String: Gate] = [:]
}

extension AppModel {
    var historyOwner: String { String(describing: ObjectIdentifier(self)) }
    var historyIsNow: Bool { historyMode == .now }
    var historyIsFresh: Bool { historyMode == .fresh }
    var historyGeneration: String { "\(revision)|\(inkRevision)|\(writingRevision)" }
    var historyData: History.Snapshot { HistoryCache.of(context).data(actions, generation: historyGeneration) }
    var historyPage: History.PageState? {
        guard case .asOf(let at) = historyMode else { return nil }
        return HistoryCache.of(context).page(actions, reference: .init(book: location.book, chapter: location.chapter), at: at, generation: historyGeneration)
    }
    func drainPageWritingChecked() -> Bool {
        drainPageWriting()
        guard pendingWordInk.isEmpty else {
            problem = "Ink could not be kept. The page stays open; try again after its save succeeds."
            return false
        }
        guard let queue = pageWritingSession.ops else { return true }
        guard queue.pending().isEmpty, !queue.entries.contains(where: { $0.state == .failed || $0.state == .saveFailed }) else {
            problem = "Writing could not be kept. The page stays open; try again after its save succeeds."
            return false
        }
        return true
    }
    /// Synchronous handoff from the native text field; failure leaves both field and canvas alive.
    func keepPageTyped(_ event: PageWritingEvent) -> Bool {
        guard historyIsNow else { problem = "Return to Now before editing writing"; return false }
        switch event {
        case .type(let uid, let text):
            guard let writing = actions.pageWriting(uid) else { problem = "This writing has not arrived"; return false }
            return save { try actions.type(writing, text) }
        case .newTyped(let verse, let text, let at):
            guard let at else { problem = "This writing's page is unavailable"; return false }
            return save {
                _ = try actions.addSection(book: at.book, chapter: at.chapter, start: verse, end: verse, text: text,
                    height: 0, noteUID: at.noteUID)
            }
        default: return false
        }
    }
    func prepareHistoryTransition(_ run: @escaping () -> Void) {
        let keep = { [weak self] in
            guard let self, self.drainPageWritingChecked() else { return }
            guard self.drawing == nil else { self.problem = "Finish the open drawing before changing the Bible's history view."; return }
            if self.historyIsNow, self.editing?.isUnsaved == true, !self.autosaveNote(quietly: false, keepingTyped: true) { return }
            run()
        }
        if let gate = HistoryCanvasRegistry.gates[historyOwner] { gate(keep) } else { keep() }
    }
    func showHistoryMode(_ mode: BibleHistoryMode) {
        prepareHistoryTransition { [weak self] in
            guard let self else { return }
            if mode != .now, self.historyIsNow {
                do { try self.actions.observeHistoryFields() } catch { self.problem = error.localizedDescription; return }
            }
            self.scriptureInk.active = false
            self.scriptureInk.erasing = false
            self.scriptureInk.highlighting = false
            self.historyMode = mode
            if mode == .now { self.moveLeavesInBackground() }
            HistoryCache.of(self.context).clear()
            self.revision += 1; self.writingRevision += 1; self.inkRevision += 1
        }
    }
    /// Synchronous action entry points must not outrun the pending canvas gate.
    @discardableResult
    func historyReturnToNow() -> Bool {
        guard !historyIsNow else { return true }
        showHistoryMode(.now)
        return historyIsNow
    }
    func openEarlierVersions(_ target: HistoryTarget) {
        prepareHistoryTransition { [weak self] in self?.historyTarget = target }
    }
    func showVerseStory(_ reference: History.Reference) {
        prepareHistoryTransition { [weak self] in
            guard let self else { return }
            if Self.columnsAreTabs { self.openPage(.verseStory(reference)) }
            else { self.historyStory = reference }
        }
    }
    func historyLinks() -> [(link: PassageLink, here: Daily.Passage, there: Daily.Passage)] {
        if historyIsFresh { return [] }
        guard case .asOf = historyMode, let page = historyPage else { return actions.links(book: location.book, chapter: location.chapter) }
        let dated = Dictionary(page.links.map { ($0.item, $0.detail) }, uniquingKeysWith: { a, _ in a })
        return actions.fetch(PassageLink.self).flatMap { link -> [(PassageLink, Daily.Passage, Daily.Passage)] in
            guard let note = dated[link.uid] else { return [] }
            let row = PassageLink(uid: link.uid, from: link.from, to: link.to, note: note)
            var pairs: [(PassageLink, Daily.Passage, Daily.Passage)] = []
            if link.from.book == location.book && link.from.chapter == location.chapter { pairs.append((row, link.from, link.to)) }
            else if link.to.book == location.book && link.to.chapter == location.chapter { pairs.append((row, link.to, link.from)) }
            return pairs
        }
    }
    /// Both card renderers use the same dated words. Never fall through to current bodies when
    /// a historical revision is absent (including references to drawings added after the cutoff).
    func noteCardWords(_ uid: String) -> (body: String, written: Date, heads: Int)? {
        if historyIsFresh { return nil }
        if case .asOf(let at) = historyMode {
            let heads = History.noteHeads(historyData.revisions.filter { $0.note == uid && $0.at <= at })
            return heads.first.map { ($0.body, $0.at, heads.count) }
        }
        return lookup().words[uid]
    }
    func historyNoteBody(_ uid: String) -> String? { historyPage?.notes.first { $0.0.id == uid }?.1.body }
    func historyBlocks() -> [PageWritings.Block]? {
        if historyIsFresh { return [] }
        guard let page = historyPage else { return nil }
        return page.places.filter { $0.0.kind != "words" }.flatMap { place, elements -> [PageWritings.Block] in
            if place.kind == "leaf", case .asOf(let at) = historyMode {
                let pages = History.leafPages(historyData, place: place.id, at: at)
                let parents = Set(pages.compactMap { $0.2?.continuationOf })
                return pages.enumerated().map { index, page in
                    let (uid, drawing, geometry) = page
                    return PageWritings.Block(uid: "leaf-page/" + place.id + "/" + uid, place: .room,
                        start: place.anchor.start, end: place.anchor.end, title: place.title, folded: false,
                        height: max(Double(drawing.height), index == 0 ? place.height : 0), order: place.order,
                        drawing: (try? DrawingFormat.encode(drawing)) ?? Data(), noteUID: place.note,
                        leafUID: place.id, pageUID: uid, leafWidth: Double(drawing.width), leafLowest: WritingLeaves.bounds(drawing).map { Double($0.maxY) },
                        leafFirst: index == 0, leafLast: index == pages.count - 1, leafContinuationOf: geometry?.continuationOf,
                        leafContinues: parents.contains(uid), leafJoin: LeafContinuation.join(height: drawing.height))
                }
            }
            var drawing = DrawingData(height: 100, paper: "plain", strokes: [])
            drawing.strokes = elements.compactMap { $0.kind == "stroke" ? $0.value(DrawingData.Stroke.self) : nil }
            drawing.texts = elements.compactMap { $0.kind == "text" ? $0.value(DrawingData.Text.self) : nil }
            drawing.shapes = elements.compactMap { $0.kind == "shape" ? $0.value(DrawingData.Shape.self) : nil }
            drawing.tapes = elements.compactMap { $0.kind == "tape" ? $0.value(DrawingData.Tape.self) : nil }
            let lowest = PageWritings.bounds(drawing.strokes).map(\.maxY).max() ?? 0
            drawing.width = max(1000, min(DrawingFormat.maxWidth, Int(ceil(WritingLeaves.bounds(drawing)?.maxX ?? 0))))
            drawing.height = max(100, Int(ceil(lowest)) + 20)
            return [PageWritings.Block(uid: place.id, place: PageWritings.Place(rawValue: place.kind) ?? .margin,
                start: place.anchor.start, end: place.anchor.end, title: place.title, folded: place.folded,
                height: max(place.height, Double(drawing.height) / PageWritings.referenceEm), order: place.order,
                drawing: (try? DrawingFormat.encode(drawing)) ?? Data(), text: place.text,
                side: PageWritings.Side(stored: place.side))]
        }
    }
    @discardableResult
    func performBringBack(_ target: HistoryTarget, version: String) -> Bool {
        guard historyReturnToNow(), drainPageWritingChecked() else { return false }
        return save {
            switch target.kind {
            case "note":
                guard let note = try actions.resolvedNote(target.item) else { throw StudyActions.Problem.message("That note is not here") }
                let old = actions.current(note).map(\.uid)
                let made = try actions.bringBackNote(target.item, version: version)
                if let old { historyUndo.append(.note(uid: target.item, previous: old, expected: made.uid)) }
                if let note = actions.note(target.item) { open(note) }
            case "highlight":
                var recorded: String?
                _ = try actions.bringBackHighlight(target.item, version: version, actionRecorded: { recorded = $0 })
                if let recorded { historyUndo.append(.highlight(action: recorded)) }
            default:
                guard let moment = History.placeMoments(historyData, place: target.item).first(where: { $0.id == version }) else {
                    throw StudyActions.Problem.message("That earlier writing moment is not here")
                }
                if let receipt = try actions.bringBackPlace(target.item, moment: moment) { historyUndo.append(.place(receipt: receipt)) }
            }
        }
    }
    func undoHistoryBringBack() {
        guard historyReturnToNow(), drainPageWritingChecked(), let undo = historyUndo.last else { return }
        guard editing?.isUnsaved != true else { problem = "Keep the current note changes before Undo Bring Back."; return }
        var advancedNote: (uid: String, replaced: String, head: String)?
        let succeeded = save {
            switch undo {
            case .place(let receipt): try actions.undoPlaceBringBack(receipt)
            case .highlight(let uid):
                guard let action = actions.fetch(HighlightAction.self).first(where: { $0.uid == uid }) else {
                    throw StudyActions.Problem.message("That Bring Back action has not arrived")
                }
                do { try actions.undo(action, saving: false); try actions.saveHistory() }
                catch { context.rollback(); throw error }
            case let .note(uid, previous, expected):
                guard actions.heads(of: uid).map(\.uid) == [expected] else {
                    throw StudyActions.Problem.message("This note changed after Bring Back. Its later writing stays; Undo cannot replace it.")
                }
                let revision = try actions.bringBackNote(uid, version: previous)
                advancedNote = (uid, previous, revision.uid)
                if editing?.noteUID == uid, let note = actions.note(uid) { open(note) }
            }
        }
        if succeeded {
            historyUndo.removeLast()
            if let advance = advancedNote,
               let index = historyUndo.lastIndex(where: { if case .note(let uid, _, _) = $0 { return uid == advance.uid }; return false }),
               case let .note(uid, previous, expected) = historyUndo[index], expected == advance.replaced {
                // Only this Undo's own replacement advances the older receipt. A real edit or
                // remote head never changes its expectation, so the next validation still refuses.
                historyUndo[index] = .note(uid: uid, previous: previous, expected: advance.head)
            }
        }
    }

}


extension AppModel {
    func historyVerseMenu(for selection: Selection) -> [WordMenuItem] {
        guard surface == nil, selection.start > 0 else { return [] }
        return TimingWork.span(.historyMenu) { verseMenu(for: selection) }
    }
    private func verseMenu(for selection: Selection) -> [WordMenuItem] {
        let reference = History.Reference(book: location.book, chapter: location.chapter, verse: selection.start)
        var menu = [WordMenuItem(title: "This Verse's History") { [weak self] in self?.showVerseStory(reference) }]
        let highlights = marksInChapter().filter { $0.start <= selection.end && $0.end >= selection.start && actions.markVersions(of: $0.uid).count > 1 }
        for mark in highlights {
            menu.append(WordMenuItem(title: "Earlier Versions…") { [weak self] in self?.openEarlierVersions(.init(kind: "highlight", item: mark.uid)) })
        }
        for group in actions.inkGroupsWithEarlier(on: reference) {
            menu.append(WordMenuItem(title: "Earlier Versions…") { [weak self] in self?.openEarlierVersions(.init(kind: "ink", item: group)) })
        }
        return menu
    }
}
