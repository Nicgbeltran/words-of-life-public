import Foundation

// A leaf he writes on is its own tab (lane leaf-tabs; the author, 2026-12-05: "When I take notes by hand,
// leaves should act like independent tabs, just like sermons do right now"). The tab is `TabPage.leaf`, by
// the leaf's uid; its page is the drawing box, every tool of it (Views/LeafBoxTab.swift), as a sermon's
// tab is (Model/SermonBox.swift). The iPhone has no tiles: its box stays over the whole screen.
//
// One box is live in a window (`drawing`). A leaf's tab is that box only while it is in front of its tile
// and no other page is being written: behind another tab, or when another leaf or a sermon opens, its page
// is saved and the box parks, and the tab stays where he left it. Its × is Done.
//
// The host is decided once, when the request is set (`DrawingRequest.leafTab`), and kept on the request:
// a sermon's tab, a study board, a leaf's tab, or the sheet, the pane beside the app and the iPhone's cover
// for a page with no leaf yet. Two hosts never show one request.

/// Where each leaf's tab stands in one window. Keyed by the tab's id (`TabPage.leaf(uid).id`).
@MainActor
final class BoxTabState {
    /// Where a parked page comes back to. A page never written on keeps its first page here.
    struct Parked: Equatable {
        var page: String
        var blank: DrawingData?
    }

    /// What a tab gives back when it closes.
    struct Gave: Equatable {
        enum Kind: Equatable {
            /// It took the Notes tab's place (a note's page asked for from Notes): Notes comes back there.
            case tookNotes
            /// It made a tile of its own beside the Bible: the tile goes.
            case madeTile
            /// It joined a tile: the tab in front there before it comes forward again.
            case joined
        }
        var kind: Kind
        /// Every split's shares before it opened, and as fitted with it: sizes go back as they were unless
        /// he has moved a divider or a tab since.
        var before: [[Double]]
        var fitted: [[Double]]
        var cameFrom: String?
    }

    var parked: [String: Parked] = [:]
    var gave: [String: Gave] = [:]
    /// `drawing` is being set to nil by a park or a move to another page: the tab stays.
    var keepsTab = false
    /// The request whose box has appeared on screen (`boxAppeared`): only its canvas may hold ink.
    var appeared: UUID?
    /// The leaf this window is writing on, as the process-wide record has it.
    var writing: String?
    /// The window closed with this model kept (the Mac's first window): a waiting tab doesn't open its page by
    /// itself in a window nobody sees, which would take the leaf from the windows still open. Until it shows again.
    var windowGone = false

    /// Leaves being written in this process, each by its window's model: one leaf is never live in two.
    private struct Writer { weak var model: AppModel? }
    private static var writers: [String: Writer] = [:]

    static func writer(of leaf: String) -> AppModel? { writers[leaf]?.model }

    func write(_ leaf: String?, by model: AppModel) {
        guard leaf != writing else { return }
        if let old = writing, Self.writers[old]?.model === model { Self.writers[old] = nil }
        writing = leaf
        if let leaf { Self.writers[leaf] = Writer(model: model) }
    }
}

extension AppModel {
    /// What the model's savers find when they go to read the open box's canvas.
    enum BoxCanvas {
        /// This request's own canvas.
        case own(DrawingController)
        /// The box never appeared: nothing was written on it.
        case none
        /// The box appeared, but its canvas isn't reachable (built for another request, or gone): what is on
        /// it isn't known, so nothing is closed, cleared or parked.
        case unreachable
    }

    func boxCanvas(_ request: DrawingRequest) -> BoxCanvas {
        if let controller = activeDrawing, controller.requestID == nil || controller.requestID == request.id { return .own(controller) }
        return boxTabs.appeared == request.id ? .unreachable : .none
    }

    /// The open request's own controller, never another request's still-built box.
    func ownController(_ request: DrawingRequest?) -> DrawingController? {
        guard let request, case .own(let controller) = boxCanvas(request) else { return nil }
        return controller
    }

    /// The box's view came on screen with its canvas (DrawingSheet).
    func boxAppeared(_ controller: DrawingController, request: DrawingRequest) {
        controller.requestID = request.id
        controller.requestOnBoard = request.boardUID != nil
        activeDrawing = controller
        guard drawing?.id == request.id else { return }
        boxTabs.appeared = request.id
        // Its window closed and came back with the page still its request (`windowClosedWithBox`): the leaf
        // is this window's again, unless another took it meanwhile.
        if request.leafTab != nil, let leaf = request.leafUID, BoxTabState.writer(of: leaf) == nil { boxTabs.write(leaf, by: self) }
    }

    /// `drawing` was set (its didSet). A canvas built for another request is let go, so a page opened a
    /// moment after one parked never reads the parked page's canvas as its own.
    ///
    /// A study board's canvas is not let go here: it stays the window's until the next box appears, as every
    /// canvas did before leaves had tabs. The board's view follows Book notes' canvas through `activeDrawing`
    /// (StudyBoardViews' `watchingWriting`), and let go early, the next redraw read Book notes' new canvas as
    /// moved to its first place: the board's view jumped to its top-left corner as the writing moved to a zone,
    /// and the next stroke landed in another zone (the release gate's massive board, 2026-12-05). No saver
    /// reads it for another request: `boxCanvas` goes by `requestID`.
    func boxRequestChanged(from old: DrawingRequest?) {
        if drawing?.id != old?.id {
            if let controller = activeDrawing, let id = controller.requestID, id != drawing?.id, !controller.requestOnBoard { activeDrawing = nil }
            if boxTabs.appeared != drawing?.id { boxTabs.appeared = nil }
        }
        // Only a page in a leaf's tab: a sermon's page and a board's keep the rules they had.
        boxTabs.write(drawing?.leafTab != nil ? drawing?.leafUID : nil, by: self)
    }

    // MARK: The host

    /// The leaf's tab that hosts a request, decided as the request is set. Nil for a sermon's page (its own
    /// tab), a board's (the board), a page with no leaf, and on the iPhone.
    func leafTabHost(for request: DrawingRequest) -> String? {
        guard !Device.isPhone, request.sermonUID == nil, request.boardUID == nil, let uid = request.leafUID else { return nil }
        if let leaf = actions.leaf(uid), WritingLeaves.onBoard(leaf) { return nil }
        return TabPage.leaf(uid).id
    }

    /// The tab that hosts a request, a sermon's or a leaf's.
    func boxTab(of request: DrawingRequest?) -> String? {
        guard let request, !Device.isPhone else { return nil }
        if let uid = request.sermonUID { return TabPage.sermonScroll(uid).id }
        return request.leafTab
    }

    /// A leaf's tab's name: the page being written in it while it's live (a page saved as a new note keeps
    /// its tab until it parks), else the leaf's.
    func leafTabTitle(_ uid: String) -> String {
        let tab = TabPage.leaf(uid).id
        if let live = drawing, live.leafTab == tab, live.leafUID != uid || actions.leaf(uid) == nil,
           let e = live.leafEditingContext ?? editing {
            return e.titleText.isEmpty ? writingHeading(e) : e.titleText
        }
        guard let leaf = actions.leaf(uid) else { return "Handwritten page" }
        if !leaf.title.isEmpty { return leaf.title }
        if let note = leaf.noteUID.flatMap(actions.note), !note.title.isEmpty { return note.title }
        return heading(leaf.anchor)
    }

    private func boxName(_ request: DrawingRequest) -> String {
        if let uid = request.sermonUID {
            // A journal day not yet begun has no record: its day names it, never "the sermon" (lane journal).
            let journal = JournalBox(sermonUID: uid).map { JournalDays.title($0.day) }
            return "“" + (actions.sermon(uid)?.displayTitle ?? journal ?? "the sermon") + "”"
        }
        if let tab = request.leafTab, case .leaf(let uid)? = TabPage(id: tab) { return "“" + leafTabTitle(uid) + "”" }
        return "the open page"
    }

    // MARK: Forward

    /// Brings a leaf's tab forward where it is, or opens it by the placement rule (`placingBoxTab`,
    /// App/ColumnTabs.swift). `before`: the tiles before the page was asked for, when opening its note has
    /// since brought the Notes tab forward: the tab is placed on those, so Notes goes back as it stood.
    func bringLeafTabForward(_ tab: String, takesNotes: Bool = false, before: Tiles? = nil) {
        guard !Device.isPhone else { return }
        let placed = placingBoxTab(tab, on: before ?? tiles, takesNotes: takesNotes)
        if tiles != placed.tiles { tiles = placed.tiles }
        if var gave = placed.gave {
            gave.fitted = tiles.allShares
            boxTabs.gave[tab] = gave
        }
        column = .content
        saveTabs()
    }

    /// The tab that hosts a request, forward (a recovered page, Continue from another device).
    func bringBoxTabForward(_ request: DrawingRequest) {
        if let uid = request.sermonUID { bringSermonTabForward(uid) }
        else if let tab = request.leafTab {
            let note = request.leafUID.flatMap { actions.leaf($0) }?.noteUID != nil || request.leafNoteUID != nil
            bringLeafTabForward(tab, takesNotes: note)
        }
    }

    /// A page being written always has its tab (`tiles`' didSet): a layout applied, a tile closed or a
    /// window's tabs put back without it gets it back where it was, so the box isn't torn down with ink on it.
    func keepLiveBoxTab(from old: Tiles) {
        guard !Device.isPhone, let tab = drawing?.leafTab, !tiles.contains(tab) else { return }
        var next = tiles
        if let tile = old.tile(holding: tab)?.id, next.tiles.contains(where: { $0.id == tile }) {
            next.open(tab, in: tile)
        } else {
            next.open(tab, in: next.readingTile)
        }
        tiles = next
    }

    // MARK: Parking

    /// The canvas read and kept in the study, ready for the box to leave. False when it can't (why, in
    /// `why`): a canvas not loaded reads empty, and saved that would take every stroke off the page; a
    /// lasso holding strokes has them off their places.
    private func saveLeafBoxToMove(_ request: DrawingRequest, why: inout String?) -> Bool {
        let name = boxName(request)
        switch boxCanvas(request) {
        case .unreachable:
            why = "Wait for \(name) to open first"
            return false
        case .none:
            // Never on screen: nothing was written on it. A recovered page has writing only its box holds.
            if request.hasUnsavedRecovery { why = "Wait for \(name) to open first"; return false }
            return true
        case .own(let controller):
            guard controller.loaded, let surface = controller.surface else { why = "Wait for \(name) to open first"; return false }
            guard !controller.lassoMoving else { why = "Put down what the lasso holds in \(name) first"; return false }
            let data = surface.drawing(width: controller.pageWidth, height: controller.pageHeight, paper: controller.pagePaper)
            // Nothing written since it opened (a new note's first page with only its verses too): nothing to save,
            // as Done saves nothing.
            guard request.hasUnsavedRecovery || controller.questionsChanged || controller.modified(data, from: request.initial) else { return true }
            problem = nil
            guard keepLeafDrawing(data, close: false, for: request.id) else {
                why = problem
                keepBoxCheckpoint(request, data: data, controller: controller)
                return false
            }
            controller.saved(data)
            return true
        }
    }

    /// A page that couldn't be saved as its tab went behind: its recovery copy is written now, so what's on
    /// the canvas outlives the app whatever happens next.
    private func keepBoxCheckpoint(_ request: DrawingRequest, data: DrawingData, controller: DrawingController) {
        guard let e = editing ?? request.leafEditingContext else { return }
        let copy = try? DrawingCheckpoint(editing: e, replacing: request.replacing, drawing: data, savedAt: .now, questions: controller.questions,
                                          questionsBaseline: controller.questionsBaseline,
                                          questionsNeedingComparison: controller.questionsNeedingComparison.sorted(),
                                          leafNoteUID: request.leafNoteUID, leafUID: request.leafUID, pageUID: request.pageUID,
                                          leafBaseline: WritingElement.encode(request.leafBaseline), leafReplacements: controller.leafReplacements,
                                          leafCanvasSnapshot: request.leafUID == nil ? nil : controller.leafHistory.recovery,
                                          legacyOnly: request.legacyOnly).encoded()
        if let copy { try? DrawingCheckpoint.write(copy, in: continuity.folder, slot: slot) }
    }

    /// The recovery copy is cleared and read where the model keeps it (`continuity.folder`, the store's folder
    /// in the app): a test's model has its own folder, and the Mac's test host would otherwise reach the
    /// study's own (xctest runs from /Applications, so `StoreStartup` takes it for the installed app).
    private func closeLeafBoxKeepingTab() {
        boxTabs.keepsTab = true
        DrawingCheckpoint.clear(in: continuity.folder, slot: slot)
        drawing = nil
        boxTabs.keepsTab = false
    }

    /// The leaf's tab went behind another, or another page is opening: its page is saved and the box parks,
    /// its tab left where it is. False when the box stays open: words typed and not saved (it stays open
    /// behind, built, as a sermon's does), a canvas still loading, a lasso holding strokes, or a save that
    /// failed, which brings the tab back with the page and its recovery copy. `saying`: the reason is said
    /// (another page was asked for); a tab only going behind says nothing.
    @discardableResult
    func parkLeafBox(saying: Bool = false) -> Bool {
        guard let request = drawing, let tab = request.leafTab else { return true }
        guard !sermonOpenWaiting else { return false }
        if editing?.isUnsaved == true {
            if saying { problem = "Finish \(boxName(request)) first (Done): its typed words aren’t saved" }
            return false
        }
        var why: String?
        guard saveLeafBoxToMove(request, why: &why) else {
            if tiles.contains(tab) { tiles.select(tab); saveTabs() }
            if saying || why?.hasPrefix("Wait") == false { problem = why ?? "This page couldn’t be saved" }
            return false
        }
        // Read after the save: the page is in the study now, or is still only the page it opened on.
        guard let now = drawing, now.id == request.id, let leafUID = now.leafUID, let page = now.pageUID else { return drawing == nil }
        guard let leaf = actions.leaf(leafUID) else {
            // A new note's first page with nothing written on it: closed, as Done closes a blank page (its empty
            // editor too). No note was made, and no recovery copy of a page erased back to nothing stays.
            DrawingCheckpoint.clear(in: continuity.folder, slot: slot)
            closeDrawingBox()
            return true
        }
        // Its leaf was removed while the page was open, and nothing on it needed saving: the box and its tab go,
        // so no tab is left on a leaf that is gone (2026-12-07).
        if leaf.removedAt != nil { closeDrawingBox(); return true }
        let inStudy = actions.leafHasPage(leaf, page: page)
        let context = now.leafEditingContext
        closeLeafBoxKeepingTab()
        // The tab is the leaf's it wrote on last (a page saved as a new note in this tab).
        var standing = tab
        let own = TabPage.leaf(leafUID).id
        if own != tab {
            if tiles.contains(own) { tiles.close(tab) } else { tiles.replace(tab, with: own) }
            boxTabs.gave[own] = boxTabs.gave.removeValue(forKey: tab) ?? boxTabs.gave[own]
            boxTabs.parked[tab] = nil
            standing = own
            saveTabs()
        }
        boxTabs.parked[standing] = BoxTabState.Parked(page: page, blank: inStudy ? nil : now.initial)
        // A leaf's own context (no note) goes with its box, so no empty editor is left in Notes.
        if let context, let e = editing, e.id == context.id, e.noteUID == nil, !e.isUnsaved { editing = nil }
        return true
    }

    /// Another page is asked for while a box is open: a leaf's or a sermon's tab parks; a box in the sheet
    /// or the pane finishes with Done first, as before. False, with the reason said, when the open box stays.
    func parkOpenBoxForAnother() -> Bool {
        guard let open = drawing else { return true }
        if open.leafTab != nil { return parkLeafBox(saying: true) }
        if let uid = open.sermonUID, !Device.isPhone {
            if editing?.isUnsaved == true { problem = "Finish \(boxName(open)) first (Done): its typed words aren’t saved"; return false }
            parkSermonBox(uid)
            if drawing != nil { problem = problem ?? "Wait for \(boxName(open)) to open first" }
            return drawing == nil
        }
        message = "Close the drawing box first (Done)"
        return false
    }

    // MARK: Closing

    /// The tab's ×: an open box finishes (Done's rules, the tab in front so a failed save's question isn't
    /// asked on a hidden page) and the tab closes when the box has; a parked one just goes. False while
    /// that's under way.
    func closeLeafTab(_ tab: String) -> Bool {
        guard let request = drawing, request.leafTab == tab else { boxTabs.parked[tab] = nil; return true }
        if tiles.contains(tab) { tiles.select(tab) }
        ownController(request)?.finishForSermonScroll += 1
        return false
    }

    /// The tab goes, and what it took comes back: the Notes tab in its place, the tile it made, or the tab it
    /// opened in front of; the tiles' sizes as they were, unless he has moved a divider or a tab since.
    func leaveLeafTab(_ tab: String) {
        let gave = boxTabs.gave.removeValue(forKey: tab)
        boxTabs.parked[tab] = nil
        guard tiles.contains(tab) else { return }
        let stands = gave.map { tiles.allShares == $0.fitted } ?? false
        switch gave?.kind {
        case .tookNotes? where !tiles.contains(Tiles.Tab.study):
            tiles.replace(tab, with: Tiles.Tab.study)
            if stands, let gave { tiles.restoreShares(gave.before) }
        case .madeTile?:
            tiles.close(tab)
            if stands, let gave { tiles.restoreShares(gave.before) }
        default:
            let tile = tiles.tile(holding: tab)?.id
            tiles.close(tab)
            if let back = gave?.cameFrom, let tile, tiles.tile(holding: back)?.id == tile { tiles.select(back) }
        }
    }

    /// `drawing` ended (Done, a blank page, a discard, Claude's close): the tab closes, and a leaf's own
    /// context goes with it. Parking or moving to another page keeps the tab.
    func leafBoxEnded(_ old: DrawingRequest) {
        guard let tab = old.leafTab else { return }
        if let context = old.leafEditingContext, let e = editing, e.id == context.id, e.noteUID == nil, !e.isUnsaved { editing = nil }
        guard !boxTabs.keepsTab, !Device.isPhone else { return }
        leaveLeafTab(tab)
        saveTabs()
    }

    // MARK: Opening from the tab

    /// Whether a box's tab has a page to open: its sermon or leaf is here and not removed.
    private func boxTabOpens(_ tab: String) -> Bool {
        switch TabPage(id: tab) {
        case .sermonScroll(let uid)?: return actions.sermon(uid).map { $0.deletedAt == nil } ?? false
        case .leaf(let uid)?: return actions.leaf(uid).map { $0.removedAt == nil } ?? false
        default: return false
        }
    }

    /// The tab whose box opens when no box is open: of the boxes' tabs in front of their tiles, the active
    /// tile's, else the first. The model picks, so two tabs in front never both open.
    var boxTabPick: String? {
        let fronts = tiles.fronts.filter { TabPage(id: $0)?.isBoxTab == true && boxTabOpens($0) }
        if let active = tiles.activeFront, fronts.contains(active) { return active }
        return fronts.first
    }

    /// Whether a leaf's tab shows "Opening the page…": the launch's box is waiting, and this tab could open.
    func leafTabWaitsForLaunch(_ uid: String) -> Bool {
        (launchBox.waits || launchBox.recovered?.leafTab == TabPage.leaf(uid).id) && drawing == nil
    }

    /// The one way a leaf's tab opens its box (LeafBoxTab), as `openSermonTabWhenFree` is a sermon's: on the
    /// page it parked on, else the page last written in. `now`: his tap on the waiting page, which never
    /// waits for the launch or for the pick.
    func openLeafTabWhenFree(_ uid: String, now: Bool = false) {
        let tab = TabPage.leaf(uid).id
        if launchBox.recovered != nil {
            if now { openWaitingBox() }
            return
        }
        guard drawing == nil, !sermonOpenWaiting, tiles.contains(tab), let leaf = actions.leaf(uid), leaf.removedAt == nil else { return }
        // A tap opens it (and a tap is only in a window on screen); by itself, never in a window that closed.
        if now { boxTabs.windowGone = false }
        guard now || (boxTabPick == tab && !boxTabs.windowGone) else { return }
        if launchBox.waits, !now {
            if !launchBox.asked.contains(tab) { launchBox.asked.append(tab) }
            return
        }
        launchBox.asked.removeAll { $0 == tab }
        openLeaf(leaf, page: boxTabs.parked[tab]?.page ?? actions.leafLastWritten(leaf))
    }

    /// Write Here Instead on a waiting tab: the page open elsewhere parks, and this one opens. A page that has
    /// no tab to park in (a board's, the sheet's or the pane's) is saved and closed the board's way, and its
    /// refusal is an alert: the toast doesn't show over such a box.
    func writeInLeafTabInstead(_ uid: String) {
        guard let leaf = actions.leaf(uid) else { return }
        if let open = drawing {
            if open.leafTab != nil || open.sermonUID != nil { guard parkOpenBoxForAnother() else { return } }
            else { guard saveAndCloseOpenBox(said: nil) else { return } }
        }
        let tab = TabPage.leaf(uid).id
        openLeaf(leaf, page: boxTabs.parked[tab]?.page ?? actions.leafLastWritten(leaf))
    }

    /// A sermon's tab in front while another page is live: a leaf's or another sermon's page parks, saved, and
    /// the sermon's opens here. Any other page (a board's, the sheet's or the pane's) finishes by Done's rules
    /// first and then the sermon's opens, as the Sermon button does over it (`openSermonBox`).
    func writeInSermonTabInstead(_ uid: String) {
        guard let sermon = actions.sermon(uid), sermon.deletedAt == nil else { return }
        if let open = drawing, open.sermonUID != uid, open.leafTab != nil || open.sermonUID != nil {
            guard parkOpenBoxForAnother() else { return }
        }
        openSermonBox(sermon)
    }

    /// Where the open box is, for a waiting tab's line ("Writing in John 3:16").
    var boxElsewhereName: String? { drawing.map(boxName) }

    // MARK: A window closed

    /// The window closed (the Mac lets it, now that no sheet covers it): a leaf's page live in it is saved and
    /// goes behind, its tab kept in the window's layout, and the leaf is free for another window whatever the
    /// save said. A page that couldn't be saved stays this window's request, with its recovery copy, and is
    /// this window's again when its box next shows (`boxAppeared`).
    func windowClosedWithBox() {
        boxTabs.windowGone = true
        if drawing?.leafTab != nil { parkLeafBox() }
        boxTabs.write(nil, by: self)
    }

    /// The window is on screen (again): its tabs open their pages as usual.
    func windowShownForBoxes() { boxTabs.windowGone = false }

    // MARK: A box torn down while it was live

    /// The box's view went while its request was still open, with writing that couldn't go into the study
    /// (DrawingSheet's `onDisappear`, after it wrote the recovery copy). The request starts again from that
    /// copy, as `recoverDrawing` builds it, never from the page it opened on; the tab and the copy stay.
    func boxViewGone(_ request: DrawingRequest) {
        guard let open = drawing, open.id == request.id, let tab = open.leafTab,
              let checkpoint = DrawingCheckpoint.read(in: continuity.folder, slot: slot),
              checkpoint.leafUID == open.leafUID, checkpoint.pageUID == open.pageUID else { return }
        var next = recoveredRequest(checkpoint)
        next.leafTab = tab
        next.leafEditingContext = open.leafEditingContext
        drawing = next
    }
}

extension StudyActions {
    /// The page of a leaf written in last, by the newest writing still shown there; its first page when
    /// none shows writing. Metadata only (`leafPageUIDs`), as `sermonLastWritten` reads a sermon's.
    func leafLastWritten(_ leaf: WritingLeaf) -> String? {
        let rows = writingPieces(place: leaf.uid)
        let pages = leafPageUIDs(leaf, pieces: rows)
        let shown = Set(pages)
        for piece in rows.sorted(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }).reversed() {
            guard let page = piece.pageUID, !piece.elementList.isEmpty, shown.contains(page),
                  !leafElements(leaf, page: page, pieces: rows).isEmpty else { continue }
            return page
        }
        return pages.first
    }
}
