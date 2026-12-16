import Foundation

/// Writing on a study board (lane study-board-zones, slice 1). The board's writing is the app's one
/// drawing box (`AppModel.drawing`), opened on a zone's page or on the open area's (Book notes) and
/// hosted by the board itself (`DrawingRequest.boardUID`): its bars along the board's top and its canvas
/// laid over the zone at the board's zoom (Views/StudyBoardWriting.swift). Every tool of the box is
/// there because it is the box. One canvas per zone, as the spike decided: the zone written in has the
/// canvas; touching another zone saves this page and moves the box there.
extension AppModel {
    /// Whether a page of its own hosts this box (a sermon's tab, or the study board on screen), so the
    /// window's sheet and the iPad's box beside the app leave it alone. A board's box whose board isn't
    /// on screen (opened from search, say) opens as any leaf's does.
    func boxHostedByPage(_ request: DrawingRequest?) -> Bool {
        guard let request else { return false }
        return request.sermonUID != nil || request.leafTab != nil || (request.boardUID != nil && request.boardUID == boardOnScreen)
    }

    /// The page a board leaf opens on when it has none yet (and Pages › New Page): a zone's is the zone's
    /// own size on blank zone paper; the open area's is the whole board sheet. Never the box's 1000-tall
    /// default, and never grown by itself afterwards (`DrawingFormat.growsByItself`).
    func boardBlankPage(_ leaf: WritingLeaf) -> DrawingData {
        if leaf.kind == StudyBoards.zoneKind, let boardUID = leaf.boardUID, let board = actions.studyBoard(boardUID),
           let place = (actions.mergedBoard(board)?.zones ?? StudyBoards.decodeZones(board.zonesJSON)).first(where: { $0.id == leaf.uid }) {
            let w = min(DrawingFormat.zoneWidths.upperBound, max(DrawingFormat.zoneWidths.lowerBound, Int(place.width.rounded())))
            let h = min(DrawingFormat.zoneHeights.upperBound, max(DrawingFormat.zoneHeights.lowerBound, Int(place.height.rounded())))
            return DrawingData(width: w, height: h, paper: DrawingFormat.zonePaper, strokes: [])
        }
        return DrawingData(width: Int(StudyBoards.sheet.width), height: Int(StudyBoards.sheet.height), paper: DrawingFormat.zonePaper, strokes: [])
    }

    /// A zone's page at least as big as the zone stands on the board (a corner drag made it bigger, or a
    /// page made before): only its size grows, never a point of its ink. A page bigger than the zone
    /// (Add room) keeps its size.
    func boardPageAtZoneSize(_ page: DrawingData, leaf: WritingLeaf) -> DrawingData {
        let zone = boardBlankPage(leaf)
        guard DrawingFormat.isZone(page.paper), zone.width > page.width || zone.height > page.height else { return page }
        var grown = page
        grown.width = max(page.width, zone.width)
        grown.height = max(page.height, zone.height)
        return grown
    }

    /// The leaf the board's box writes on for a target: a zone's leaf, or (nil) the open area's, made the
    /// first time the board is written on.
    func boardWritingLeaf(_ board: StudyBoard, zone: String?) -> WritingLeaf? {
        if let zone {
            guard let leaf = actions.leaf(zone), leaf.removedAt == nil, leaf.kind == StudyBoards.zoneKind, leaf.boardUID == board.uid else { return nil }
            return leaf
        }
        do {
            let leaf = try actions.openAreaLeaf(board)
            return leaf
        } catch { report(error); return nil }
    }

    /// Writes on the board at a target (a zone's leaf uid, or nil for the open area): opens the box there,
    /// or moves it there from another page of this board, saving that page first. A box open elsewhere
    /// (a leaf on the Bible, a sermon's tab) is left alone: the board offers Write Here Instead. False
    /// when the box isn't on the target afterwards.
    ///
    /// `firstStroke`: the stroke whose touch moved the writing there (lane study-board-zones: the first stroke in
    /// another zone is kept, never dropped), in the target's own units. It is kept on the target's page (its
    /// first, the page the box opens on) before this page is saved, so it never waits on that; a page that can't
    /// take it (a full zone) has it waiting (`boardStrokeWaiting`) to go on the box's canvas there as unsaved
    /// ink when it loads, where its save, recovery copy and the full zone's word hold it.
    @discardableResult
    func writeOnBoard(_ board: StudyBoard, zone: String?, firstStroke: DrawingData.Stroke? = nil) -> Bool {
        guard historyReturnToNow() else { return false }
        keepBoardStrokesAside()
        if let request = drawing, request.boardUID != board.uid { return false }
        if let request = drawing, request.leafUID == (zone ?? StudyBoards.openAreaUID(board.uid)), firstStroke == nil { return true }
        guard let leaf = boardWritingLeaf(board, zone: zone) else {
            if firstStroke != nil { problem = "That zone isn't on the board anymore, so the stroke begun there couldn't be kept" }
            return false
        }
        // The first stroke goes on its own zone's page first: it doesn't wait on this page's save (data-safety S2).
        // A page that can't take it (a full zone) has it put on the box's canvas there as unsaved ink.
        if let firstStroke, !keepFirstBoardStroke(firstStroke, on: leaf) { boardStrokesWaiting.append((leaf.uid, firstStroke)) }
        if drawing != nil {
            guard saveAndCloseOpenBox(said: nil) else {
                if !boardStrokesWaiting.isEmpty { problem = (problem ?? "This page couldn't be saved") + ". Your stroke in the other zone waits until its box opens." }
                return false
            }
        }
        openLeaf(leaf)
        return drawing?.leafUID == leaf.uid
    }

    /// Keeps every finger's stroke set aside while the Pencil wrote (`ZoneTouchRouter.Step.setInkAside`), each on its own
    /// zone's page, without moving the writing. Called when the Pencil lifts, before the writing moves or its box closes,
    /// and when the board or the app is left; never while the Pencil is down (a save could hold up its stroke). A page
    /// that can't take one (a full zone) has it waiting for that zone's box, as a first stroke does.
    func keepBoardStrokesAside() {
        guard !boardStrokesAside.isEmpty, historyIsNow else { return }
        let held = boardStrokesAside
        boardStrokesAside = []
        for s in held {
            guard let board = actions.studyBoard(s.board), let leaf = boardWritingLeaf(board, zone: s.zone) else {
                problem = "That zone isn't on the board anymore, so the stroke a finger drew there couldn't be kept"
                continue
            }
            if let request = drawing, request.leafUID == leaf.uid {
                // Its box is open: on its canvas, whose next save is the whole page's.
                if let box = ownController(request), box.loaded, let surface = box.surface { surface.addStrokes([s.stroke]) }
                else { boardStrokesWaiting.append((leaf.uid, s.stroke)) }
            } else if !keepFirstBoardStroke(s.stroke, on: leaf) {
                boardStrokesWaiting.append((leaf.uid, s.stroke))
                problem = (problem ?? "That zone's page couldn't be saved") + ". The stroke a finger drew there waits until its box opens."
            }
        }
    }

    /// Keeps a stroke on a board leaf's first page (made, at the zone's size, when it has none) as one new
    /// piece, the page's other ink untouched. Reported, not thrown: the box opens there either way.
    @discardableResult
    func keepFirstBoardStroke(_ stroke: DrawingData.Stroke, on leaf: WritingLeaf) -> Bool {
        let pages = actions.leafPages(leaf)
        let pageUID = pages.first?.0 ?? UUID().uuidString.lowercased()
        guard !actions.unsupportedLeafPages(leaf).contains(pageUID) else { problem = WritingLeaves.newerPageMessage; return false }
        var page = pages.first?.1 ?? boardBlankPage(leaf)
        if leaf.kind == StudyBoards.zoneKind { page = boardPageAtZoneSize(page, leaf: leaf) }
        let saved = pages.first?.1
        var next = page
        next.strokes.append(stroke)
        do {
            // Only the new stroke is checked and written when the page is as saved (`appendedTo`).
            try actions.writeLeaf(leaf, page: pageUID, baseline: actions.leafElements(leaf, page: pageUID), drawing: next,
                                  appendedTo: saved == page ? saved : nil)
            pageChanged(ink: false, strokesOnly: true)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Write Here Instead: the box open elsewhere is saved and closed (a sermon's tab parks, as a tab going
    /// behind does), then the board's writing opens at the target.
    @discardableResult
    func writeHereInstead(_ board: StudyBoard, zone: String? = nil) -> Bool {
        if let request = drawing, request.boardUID != board.uid {
            guard saveAndCloseOpenBox(said: nil) else { return false }
        }
        return writeOnBoard(board, zone: zone)
    }

    /// Leaves the board's writing (Done in the box closes it by itself; this is the board's own way:
    /// a mode turned on, the board left, Pen turned off). Saves first.
    @discardableResult
    func leaveBoardWriting(_ board: StudyBoard) -> Bool {
        keepBoardStrokesAside()
        guard let request = drawing, request.boardUID == board.uid else { return true }
        return saveAndCloseOpenBox(said: nil)
    }

    /// Saves the open box's page and closes it, the way moving to another page does (`switchLeafPage`):
    /// a leaf's page is kept if it changed, a sermon's box parks. A page that can't be saved keeps the box
    /// open, with the reason said. False then.
    @discardableResult
    func saveAndCloseOpenBox(said: String? = "Saved") -> Bool {
        keepBoardStrokesAside()
        guard let request = drawing else { return true }
        if let uid = request.sermonUID {
            parkSermonBox(uid)
            if drawing != nil { problem = "Finish the sermon's page first (Done)" }
            return drawing == nil
        }
        // A leaf's page in its tab parks, as a sermon's does (lane leaf-tabs): saved, its tab left where it is.
        if request.leafTab != nil { return parkLeafBox(saying: true) }
        guard request.leafUID != nil, request.pageUID != nil else {
            problem = "Finish the page that's open with Done first"
            return false
        }
        // Only the open request's own canvas is read; one that appeared and can't be reached closes nothing.
        let own = ownController(request)
        if request.hasUnsavedRecovery, own?.surface == nil {
            problem = "Wait for the recovered page to open first"
            return false
        }
        if case .unreachable = boxCanvas(request) {
            problem = "Wait for the page to open first"
            return false
        }
        // A canvas built and still loading its page reads empty: saved, that would take every stroke off the page.
        if let controller = own, controller.surface != nil, !controller.loaded {
            problem = "Wait for the page to open first"
            return false
        }
        if let controller = own, let surface = controller.surface {
            let data = surface.drawing(width: controller.pageWidth, height: controller.pageHeight, paper: controller.pagePaper)
            if request.hasUnsavedRecovery || controller.modified(data, from: request.initial) {
                guard keepLeafDrawing(data, close: false, for: request.id) else { return false }
                controller.saved(data)
            }
        }
        DrawingCheckpoint.clear(in: continuity.folder, slot: slot)
        let context = request.leafEditingContext
        drawing = nil
        if let said { message = said }
        // The leaf's own context goes with its box: a board's page is no note, and has no typed words to keep.
        if let context, let e = editing, e.id == context.id, e.noteUID == nil { editing = nil }
        return true
    }

    /// A board's box ended (Done, or a move): the leaf's own context goes with it, so no empty "New note"
    /// editor is left in the notes column. Typed words, which a board leaf doesn't keep, would keep it.
    func boardBoxEnded(_ old: DrawingRequest) {
        guard old.boardUID != nil, let e = editing, e.noteUID == nil,
              e.id == old.leafEditingContext?.id || StudyBoards.placeName(e.anchor) != nil else { return }
        editing = nil
    }

    /// Where the open box is when it isn't on this board, for the board's line ("Writing in Romans 8").
    func boxElsewhereName(_ board: StudyBoard) -> String? {
        guard let request = drawing, request.boardUID != board.uid else { return nil }
        if let uid = request.sermonUID { return actions.sermon(uid).map { "the sermon “\($0.displayTitle)”" } ?? "a sermon" }
        if let uid = request.leafUID, let leaf = actions.leaf(uid) {
            if WritingLeaves.onBoard(leaf) { return leaf.title.isEmpty ? "another board" : "“\(leaf.title)” on another board" }
            return leaf.chapter > 0 ? "\(leaf.book) \(leaf.chapter)" : (leaf.title.isEmpty ? "a leaf" : "“\(leaf.title)”")
        }
        return "a note's page"
    }
}

/// A finger's stroke the Pencil took over from (lane board-finger-cards, `ZoneTouchRouter.Step.setInkAside`), held while
/// the Pencil writes: its board, its zone's leaf (nil for Book notes), where that page stands on the board (to draw it
/// meanwhile) and the ink, in the page's own units.
struct BoardStrokeAside: Equatable {
    var board: String
    var zone: String?
    var origin: CGPoint
    var size: CGSize
    var stroke: DrawingData.Stroke
}

/// What the board reads and draws: only what is near its view (lane study-board-zones; the massive board's
/// 107,068 strokes took 1.4–1.6 s to read whole). Shared by the board page and its speed tests.
extension StudyBoards {
    /// Whether a first stroke is ink and not a tap or a resting palm: two points, and 4 screen points across.
    static func isInk(_ stroke: DrawingData.Stroke, zoom: CGFloat) -> Bool {
        let xs = stroke.points.map { $0[0] }, ys = stroke.points.map { $0[1] }
        let reach = max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0)) * Double(zoom)
        return stroke.points.count >= 2 && reach >= 4
    }

    /// How a board's page is named where a note's place would be (the box's head, Notes' "Writing on …"): a zone
    /// by its name, one with none by its book and first chapter ("Matthew 8"), Book notes by its name; never
    /// the leaf anchor's "Matthew 8:0". Nil off a board.
    static func placeName(_ anchor: Anchor, title: String = "") -> String? {
        guard anchor.resource.hasPrefix(resourcePrefix) else { return nil }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return anchor.chapter > 0 ? "\(anchor.book) \(anchor.chapter)" : openAreaName(book: anchor.book)
    }

    /// The board around a view of `view` points at `zoom` and `pan`, in board units, a quarter of the view out
    /// each way.
    static func nearRect(view: CGSize, zoom: CGFloat, pan: CGSize) -> CGRect {
        let z = max(0.1, zoom)
        let r = CGRect(x: -pan.width / z, y: -pan.height / z, width: view.width / z, height: view.height / z)
        return r.insetBy(dx: -r.width / 4, dy: -r.height / 4)
    }

    /// Whether a zone at `origin` is near: by its ink's reach once read (`reach`, in the zone's own units; ink
    /// runs past a zone's edge), else by its frame and a 300-unit margin.
    static func isNear(_ zone: StudyBoardZone, origin: CGPoint, reach: CGRect?, near: CGRect) -> Bool {
        let r = reach?.offsetBy(dx: origin.x, dy: origin.y)
            ?? CGRect(origin: origin, size: CGSize(width: zone.width, height: zone.height)).insetBy(dx: -300, dy: -300)
        return r.intersects(near)
    }
}
