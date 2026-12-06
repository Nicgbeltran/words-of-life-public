import Foundation
import SwiftData

// A sermon's writing: the drawing box, every tool of it, in the sermon's tab (lane sermon-box;
// the author, 2026-11-03: "I like the old drawing box better. I do like the fact that the sermon is
// just a tab I can move around."). The tab is `TabPage.sermonScroll` (its saved name, so layouts
// saved by 0.125–0.133 keep working); the iPhone, with no tiles, has the box over the whole screen.
//
// `drawing` is this box only while its tab is in front of its tile: behind another tab the page is
// saved and the box parks, so the app has no open box to wait for (decision 181: a tab behind another
// isn't writing).

extension AppModel {
    /// Where a parked box comes back to. A page never written on keeps its first page here.
    struct ParkedSermonBox: Equatable {
        var leaf: String
        var page: String
        var blank: DrawingData?
    }

    /// What a sermon's tab found when it took the Notes tab's place: every split's shares, and as fitted.
    struct TookNotes {
        var before: [[Double]]
        var fitted: [[Double]]
    }

    struct QueuedSermonBox {
        var sermon: String
        var leaf: String?
        var page: String?
        var focus: CGRect?
        var newPage: Bool
        var template: String?
    }

    /// Whichever waits for the open box to finish before opening.
    var sermonOpenWaiting: Bool { sermonScrollQueued != nil || sermonBoxQueued != nil }

    /// The sermon whose box is hosted in a tab (Mac and iPad), if that's what's open.
    var sermonBoxInTab: String? { Device.isPhone ? nil : drawing?.sermonUID }

    func bringSermonTabForward(_ uid: String) {
        if sermonTabTakesNotes { takeNotesTab(uid) }
        // w1-launch-sermon: the tab it opened over, which End sermon goes back to (SermonNotes.swift).
        let fronts = tiles.tiles.map { (tile: $0.id, front: $0.front) }
        let opening = !tiles.contains(TabPage.sermonScroll(uid).id)
        guard !Device.isPhone else { return }
        openPage(.sermonScroll(uid))
        if opening { noteSermonCameFrom(uid, before: fronts) }
    }

    private func takeNotesTab(_ uid: String) {
        let tab = TabPage.sermonScroll(uid).id
        guard !Device.isPhone, tiles.contains(Tiles.Tab.study), !tiles.contains(tab) else { return }
        let before = tiles.allShares
        tiles.replace(Tiles.Tab.study, with: tab)
        // Notes' tile is narrower than the box needs: without room it would fold into the Bible's.
        if tilesRoom.width > 0, tilesRoom.height > 0 { tiles.fit(in: tilesRoom) }
        sermonTabsTookNotes[uid] = TookNotes(before: before, fitted: tiles.allShares)
    }

    /// Write on the sermon's page in the Notes tab: the writing takes that tab over, rather than opening
    /// a tab somewhere else, and Done gives it back (the author, 2026-11-04: "I don't get why clicking write
    /// in sermon opens it in a new tab instead of taking that tab over").
    func writeInSermonHere(_ sermon: SermonSession, leaf: String? = nil, page: String? = nil) {
        sermonTabTakesNotes = true
        defer { sermonTabTakesNotes = false }
        // One of its pages, asked for by name (Sermon capture's Page N); else where it was left.
        if let page { openSermonBox(sermon, leaf: leaf, page: page) } else { resumeSermonCapture(sermon) }
    }

    /// The sermon's tab goes: Notes comes back in its place if that's where it came from.
    func leaveSermonTab(_ uid: String) {
        let tab = TabPage.sermonScroll(uid).id
        if let took = sermonTabsTookNotes.removeValue(forKey: uid), !tiles.contains(Tiles.Tab.study) {
            tiles.replace(tab, with: Tiles.Tab.study)
            // The tiles as they were, unless he has moved a divider since.
            if tiles.allShares == took.fitted { tiles.restoreShares(took.before) }
            sermonSession.cameFrom[uid] = nil
        } else {
            // w1-launch-sermon: back on the tab it came from, not the neighbouring one.
            let tile = tiles.tile(holding: tab)?.id
            tiles.close(tab)
            returnToSermonCameFrom(uid, tile: tile)
        }
    }

    /// The Notes tab says what it shows: a sermon's page is that sermon's ("Why is the tab called Notes?",
    /// 2026-11-04).
    var notesTabTitle: String {
        guard editing == nil, showingSermon, let sermon = currentSermon else { return "Notes" }
        // Its writing's own tab beside it, parked: two tabs, one name otherwise.
        return tiles.contains(TabPage.sermonScroll(sermon.uid).id) ? sermon.displayTitle + " · Page" : sermon.displayTitle
    }

    /// Opens a sermon in the box: on the place asked for, else where it was left, else the page last
    /// written in, else a first page. `leaf` with `page`: a page uid alone doesn't name a leaf.
    ///
    /// A journal day (JournalDays.swift) opens in the same box, with what makes it no sermon: it never
    /// becomes the sermon you're in, it isn't begun by being opened (its first save begins it,
    /// `beginJournalDay`), it has no start line, its first page is the same on every device and starts
    /// on the journal's own page (the SWORD section, plain paper), never a sermon template.
    func openSermonBox(_ given: SermonSession, leaf: String? = nil, page: String? = nil, focus: CGRect? = nil,
                       newPage: Bool = false, template: String? = nil) {
        guard historyReturnToNow() else { return }
        // A journal day's newest copy decides whether it is in the Trash (two devices may each have made the day).
        let sermon = given.isJournalDay ? (actions.sermon(given.uid) ?? given) : given
        let journalDay = sermon.journalDay
        guard sermon.deletedAt == nil else { problem = sermon.isJournalDay ? JournalBox.inTrash : "Restore the sermon first"; return }
        // A page recovered at launch is the box until it shows (LaunchBox.swift): never set aside for this one.
        if recoveredPageWaits() { return }
        let phase = LaunchPhases.begin(.box)
        defer { LaunchPhases.end(phase) }
        // Writing from the scroll that was waiting for this sermon to arrive.
        if sermonScrollInput.waitingSessions.contains(sermon.uid) { Task { await settleWaitingScrollWriting() } }
        if let open = drawing {
            if open.sermonUID == sermon.uid {
                bringSermonTabForward(sermon.uid)
                if !newPage, page == nil || (page == open.pageUID && (leaf == nil || leaf == open.leafUID)) { return }
                guard saveSermonBoxToMove() else { return }
                closeSermonBoxKeepingTab()
            } else if open.leafTab != nil {
                // A leaf's page being written in its tab parks, saved, and its tab stays (lane leaf-tabs).
                guard parkLeafBox(saying: true) else { return }
            } else {
                sermonBoxQueued = QueuedSermonBox(sermon: sermon.uid, leaf: leaf, page: page, focus: focus, newPage: newPage, template: template)
                ownController(open)?.finishForSermonScroll += 1
                return
            }
        }
        guard canReplaceEditor(then: { [weak self] in
            self?.openSermonBox(sermon, leaf: leaf, page: page, focus: focus, newPage: newPage, template: template)
        }) else { return }
        do {
            // A journal day isn't begun by being opened, and is never the sermon you're in.
            let starting = !sermon.isJournalDay && sermon.startedAt == nil
            if !sermon.isJournalDay {
                if historyIsNow { try actions.startSermonScroll(sermon) }
                enterSermon(sermon.uid)
            }
            let own = SermonScroll.leafUID(sermon.uid)
            // A journal day's first page: the day's own, so two devices' first strokes land on one page.
            let firstPage = journalDay.map(JournalDays.firstPage)
            let parked = newPage || page != nil ? nil : sermonBoxParked[sermon.uid]
            sermonBoxParked[sermon.uid] = nil
            var place: (leaf: String, page: String)
            if newPage {
                place = (leaf ?? own, UUID().uuidString.lowercased())
            } else if let parked {
                place = (parked.leaf, parked.page)
            } else if let page {
                place = (leaf ?? actions.sermonLeaf(holding: page, in: sermon) ?? own, page)
            } else {
                place = actions.sermonLastWritten(sermon) ?? (own, firstPage ?? UUID().uuidString.lowercased())
            }
            let target = actions.leaf(place.leaf)
            let targetRows = target.map { actions.writingPieces(place: $0.uid) }
            if let target, actions.unsupportedLeafPages(target, pieces: targetRows).contains(place.page) {
                problem = WritingLeaves.newerPageMessage
                return
            }
            if let target, target.removedAt != nil { problem = "Restore the leaf first"; return }
            let saved = target.flatMap { t in actions.leafPage(t, page: place.page, pieces: targetRows) }
            let pageElements = target.map { actions.leafElements($0, page: place.page, pieces: targetRows) } ?? []
            // Its writing is here but not the page it continues: a blank canvas saved over it would
            // read as all of it erased.
            if saved == nil, !pageElements.isEmpty {
                problem = "This page is still arriving from your other device. Its writing is safe; try again in a moment."
                return
            }
            var initial: DrawingData
            var baseline = pageElements
            if let journalDay {
                // The journal's own page: the SWORD section on the day's first page, nothing printed on a later
                // one, always plain paper and never his sermon template.
                let start = !newPage && place.page == firstPage ? JournalDays.startPage(paper: "plain") : JournalDays.blankPage(paper: "plain")
                initial = saved ?? parked?.blank ?? start
                if saved != nil { initial.height = max(initial.height, JournalDays.height) }
                // The printed headings are what the page holds already, under ids every device gives them:
                // the box's first save then writes none of them as new, and the study gets them once
                // (`beginJournalDay`). Only while the page is as printed and nothing of it is saved here.
                if saved == nil, pageElements.isEmpty, place.page == firstPage, initial.texts == JournalDays.headingBoxes() {
                    baseline = JournalDays.headingElements(journalDay)
                }
            } else {
                let first = template.flatMap { actions.pageTemplate($0) }?.page
                    ?? actions.pageTemplate(defaultSermonTemplateID)?.page
                let tools = DrawingTools.load()
                initial = saved ?? parked?.blank ?? first ?? DrawingData(width: SermonTemplates.blankWidth, height: SermonTemplates.blankHeight, paper: tools.paper, strokes: [])
                // The scroll's pages are as tall as their writing. Here there's room to write on, as on any
                // sermon's page; nothing on it moves, and the page is only kept taller once it's written on.
                if saved != nil { initial.height = max(initial.height, SermonTemplates.blankHeight) }
            }
            let context = Editing(noteUID: nil, anchor: SermonRecord.anchor(sermon.uid), highlightUID: nil, body: "", original: "",
                                  notebookUID: filingNotebookUID, tags: [])
            editing = context
            var request = DrawingRequest(initial: initial, focus: focus, leafUID: place.leaf, pageUID: place.page,
                                         leafBaseline: baseline,
                                         leafEditingContext: context)
            request.sermonUID = sermon.uid
            if journalDay == nil { noteStartLine(sermon) }  // w1-launch-sermon: the start line, decided once per run
            drawing = request
            bringSermonTabForward(sermon.uid)
            // Coming back to the tab changes nothing in the study: the reader isn't worked out again.
            if starting { changed() }
        } catch { report(error) }
    }

    func openQueuedSermonBox() {
        guard drawing == nil, let queued = sermonBoxQueued, let sermon = actions.sermon(queued.sermon) else { return }
        sermonBoxQueued = nil
        openSermonBox(sermon, leaf: queued.leaf, page: queued.page, focus: queued.focus, newPage: queued.newPage, template: queued.template)
    }

    /// The canvas read and kept in the study, ready to leave. Never reads a canvas not yet loaded: it
    /// reads empty, and saved that would take every stroke off the page.
    private func saveSermonBoxToMove() -> Bool {
        guard let request = drawing else { return true }
        // Only this request's own canvas (lane leaf-tabs): a leaf's box that parked a moment ago is still built.
        guard let controller = ownController(request), controller.loaded, let surface = controller.surface else { return false }
        let data = surface.drawing(width: controller.pageWidth, height: controller.pageHeight, paper: controller.pagePaper)
        if request.hasUnsavedRecovery || controller.modified(data, from: request.initial) {
            guard keepLeafDrawing(data, close: false, for: request.id) else { return false }
            controller.saved(data)
        }
        return true
    }

    private func closeSermonBoxKeepingTab() {
        sermonBoxKeepsTab = true
        DrawingCheckpoint.clear(in: continuity.folder, slot: slot)
        drawing = nil
        sermonBoxKeepsTab = false
    }

    /// The sermon's tab went behind another: the page is saved and the box parks. A failed save brings
    /// the tab back, with the page and its recovery copy; words typed and not saved keep the box open
    /// behind, built, as it stands beside the app.
    func parkSermonBox(_ uid: String) {
        guard let request = drawing, request.sermonUID == uid, !sermonOpenWaiting, editing?.isUnsaved != true else { return }
        guard saveSermonBoxToMove() else { bringSermonTabForward(uid); return }
        // Read after the save: its page has writing now, or is still only the page it opened on.
        guard let leaf = drawing?.leafUID, let page = drawing?.pageUID else { return }
        let inStudy = actions.leaf(leaf).map { t in actions.leafHasPage(t, page: page) } ?? false
        sermonBoxParked[uid] = ParkedSermonBox(leaf: leaf, page: page, blank: inStudy ? nil : drawing?.initial)
        closeSermonBoxKeepingTab()
    }

    /// The tab's ×: an open box finishes (Done's rules, with the tab in front so a failed save's question
    /// isn't asked on a hidden page) and the tab closes when the box has; a parked one just goes.
    /// False while that's under way.
    func closeSermonTab(_ uid: String) -> Bool {
        guard drawing?.sermonUID == uid else { sermonBoxParked[uid] = nil; return true }
        bringSermonTabForward(uid)
        ownController(drawing)?.finishForSermonScroll += 1
        return false
    }

    /// `drawing` ended (Done, a blank page, a discard, End sermon, Claude's close): the context goes with
    /// it, so an empty sermon page isn't left open, and the tab closes. Moving page or parking keeps it.
    func sermonBoxEnded(_ old: DrawingRequest) {
        guard let uid = old.sermonUID else { return }
        if let context = old.leafEditingContext, editing?.id == context.id, editing?.isUnsaved != true { editing = nil }
        guard !sermonBoxKeepsTab, !Device.isPhone else { return }
        sermonBoxParked[uid] = nil
        leaveSermonTab(uid)
        saveTabs()
    }

    /// The recording from when the open page was written, or from its start when that isn't known.
    func listenFromSermonPage(_ sermon: SermonSession) {
        let at = drawing?.pageUID.flatMap { actions.listeningStretches(sermon).moment(page: $0) }
        listenToSermon(sermon, from: at)
    }

    /// A sermon's box reopened from its recovery copy or another device's unfinished work.
    func sermonFor(leafUID: String?, editing context: Editing?) -> String? {
        if let leafUID, let session = actions.leaf(leafUID)?.sessionUID { return session }
        return context.flatMap { SermonRecord.sermonUID(of: $0.anchor.resource) }
    }

    /// An untouched sermon dated today: nothing written, typed, cited or named. New Sermon goes back to
    /// it rather than making another row each tap.
    func untouchedSermonToday() -> SermonSession? {
        actions.sermons().first { sermon in
            sermon.heldOn == today && sermon.title.isEmpty && sermon.speaker.isEmpty && sermon.mainPassage == nil
                && actions.items(in: sermon).isEmpty && actions.passages(of: sermon).isEmpty
                && actions.sermonPieces(sermon.uid).isEmpty
        }
    }

    // MARK: Writing still waiting from the scroll

    /// 0.125–0.133's scroll kept a stroke's recovery copy beside the store until it was written, and only
    /// the scroll's own view read it back. With no scroll on screen this writes every sermon's. Any
    /// that can't be written yet (a sermon not arrived) stay in the copy for the next try, and the
    /// copy goes only when it's empty. Keep this until no device can have such a file.
    func settleWaitingScrollWriting() async {
        let input = sermonScrollInput
        input.model = self
        input.takeUpOtherWindows()
        input.recover()
        var failed = false
        for session in input.waitingSessions {
            input.session = session
            input.recover()
            var tries = 0
            while !input.flush() {
                tries += 1
                if tries >= 25 || !input.isConverting { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if input.hasUnsaved(session: session) {
                failed = true
                _ = input.setAside(session: session)
            }
            input.problem = nil
        }
        input.session = ""
        if failed { message = "Some sermon writing is still waiting for its sermon to arrive; it's kept" }
    }
}

extension StudyActions {
    /// The page written in last across a sermon's leaves, by the newest writing still shown there.
    /// Uses metadata-only `leafPageUIDs` so ordinary sermon opening never decodes every page's strokes.
    func sermonLastWritten(_ sermon: SermonSession) -> (leaf: String, page: String)? {
        var shown: [String: Set<String>] = [:]
        var rowsByLeaf: [String: [WritingPiece]] = [:]
        for piece in sermonPieces(sermon.uid).reversed() where piece.placeKind == "leaf" {
            guard let page = piece.pageUID, !piece.elementList.isEmpty, let target = leaf(piece.placeUID), target.removedAt == nil else { continue }
            let rows = rowsByLeaf[target.uid] ?? writingPieces(place: target.uid)
            rowsByLeaf[target.uid] = rows
            let pages = shown[target.uid] ?? Set(leafPageUIDs(target, pieces: rows))
            shown[target.uid] = pages
            if pages.contains(page), !leafElements(target, page: page, pieces: rows).isEmpty { return (target.uid, page) }
        }
        return nil
    }

    func sermonLastWrittenAt(_ sermon: SermonSession) -> Date? {
        sermonPieces(sermon.uid).last { $0.placeKind == "leaf" && !$0.elementList.isEmpty }?.createdAt
    }

    func sermonLeaf(holding page: String, in sermon: SermonSession) -> String? {
        sermonPieces(sermon.uid).last { $0.placeKind == "leaf" && $0.pageUID == page }?.placeUID
    }

    /// The sermon's pages written in the drawing box, in the order they were begun, each with what
    /// it shows, for Sermon capture on the sermon's page (lane sermon-box-page: written only in the
    /// box, a sermon's page said "Nothing written yet", since the box's pages are its leaf's, not
    /// notes). A page that shows nothing (all of it erased, or still arriving) is left out. Read only:
    /// no leaf is made (`sermonLeaf` would make one).
    /// `number` is the page's place in `sermonPageList`, as the box's Pages menu numbers it.
    func sermonBoxPages(_ sermon: SermonSession) -> [(number: Int, leaf: String, page: String, data: DrawingData)] {
        var built: [String: [(String, DrawingData)]] = [:]
        return sermonPageList(sermon.uid).enumerated().compactMap { index, place in
            guard let target = leaf(place.leaf), target.removedAt == nil else { return nil }
            let pages = built[place.leaf] ?? leafPages(target)
            built[place.leaf] = pages
            guard let data = pages.first(where: { $0.0 == place.page })?.1,
                  !(data.strokes.isEmpty && data.texts.isEmpty && data.shapes.isEmpty) else { return nil }
            return (index + 1, place.leaf, place.page, data)
        }
    }

    /// The sermon's pages in the order they were begun, each with its leaf. Pieces only: no strokes
    /// are read to list them, so it can sit in the head.
    func sermonPageList(_ uid: String) -> [(leaf: String, page: String)] {
        var seen = Set<String>(), out: [(leaf: String, page: String)] = []
        for piece in fetch(WritingPiece.self, #Predicate { $0.sessionUID == uid }).sorted(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }) {
            guard piece.placeKind == "leaf", let page = piece.pageUID, !page.hasPrefix("kept/"),
                  seen.insert(piece.placeUID + "|" + page).inserted else { continue }
            out.append((piece.placeUID, page))
        }
        return out
    }
}
