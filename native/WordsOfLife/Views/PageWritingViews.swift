import SwiftUI

// The reader's side of writing on the page (Model/PageWriting.swift, PageWritingLayer.swift):
// what the chapter's text view is given, the lane's column in its margin, and Reader options'
// choices (kept on this device).

extension AppModel {
    /// What the chapter's text view shows of writing on the page, for this page's plan: nil on
    /// another Bible's page (the writing is on NASB95's verses) or without a chapter.
    func pageWritingSpec(plan: PageRoom.Plan, dark: Bool) -> PageWritingSpec? {
        // The open note's layer, for writing made now (lane 1's note layer).
        PageWritingSession.noteForNewWriting = { $0.noteForNewWriting }
        guard chapter != nil, !showsOtherBible, !historyIsFresh else { return nil }
        let at = historyIsNow ? chapter.map { PageWritingWhere(book: $0.book, chapter: $0.chapter, noteUID: PageWritingSession.noteForNewWriting(self)) } : nil
        let blocks = pageWritingBlocks()
        // The pen in hand on the Bible writes in the margin and room too (decision 105).
        var pagePen = scriptureInk.inkPen
        pagePen.color = scriptureInk.color
        ScriptureInks.pagePen = pagePen
        let lane = plan.lane != .off

        let model = self
        #if os(iOS)
        let editable = true
        #else
        // The Mac writes in the margin and in a room with the Pen (lane Write on the Bible): its
        // strokes go where they're begun, as the iPad's pens' do; with the Pen off the margin types.
        let editable = scriptureInk.active
        #endif
        return PageWritingSpec(key: pageWritingSession.cacheKey + "#\(plan.lane.rawValue)#\(Int(plan.gutter))#\(Int(plan.leftGutter))" + (editable ? "#pen" : ""),
                               blocks: blocks, lane: lane, laneGap: PageRoom.glossGap,
                               laneWidth: max(0, plan.gutter - PageRoom.glossGap), leftLane: plan.leftGutter > 0, lineEms: pageLineEms,
                               editable: editable && historyIsNow, fingerDraws: scriptureInk.fingerDrawsNow || ScriptureInks.fingerIsPencil, erasing: scriptureInk.erasing,
                               at: at,
                               pen: pagePen, dark: dark, onEvent: { event in
            // After the view's own handling of the touch.
            DispatchQueue.main.async { model.pageWriting(event) }
        }, keepTyped: { model.keepPageTyped($0) }, onOp: { op in model.strokeOps.add(op) },
           opState: { model.strokeOps.state(of: $0) },
           pendingOps: { model.strokeOps.pending() }, erasePending: { model.strokeOps.erase($0, go: $1, pass: $2) },
           recordLive: { uid in model.actions.pageWriting(uid).map { $0.removedAt == nil } ?? false },
           drain: { model.drainPageWriting() }, onLeaf: { [container = model.context.container] event in withExtendedLifetime(container) { model.leafEvent(event) } }, onSermon: { uid, page in
               if let sermon = model.actions.sermon(uid) { model.openSermonBox(sermon, leaf: page.flatMap { model.actions.sermonLeaf(holding: $0, in: sermon) }, page: page) }
           }, onListen: { uid, seconds in model.listenToSermon(uid, from: seconds) }, leafTypingAllowed: historyIsNow,
           onEndOverflow: { ems in if let at { model.pageEndOverflow(ems, page: at.page) } })
    }
}

enum PageLaneMargin {
    /// The text view's right margin for the plan: the glosses' column, or the writing lane (the
    /// glosses in it, under any writing), or nothing.
    /// With the margins on, the text's left keeps the left margin's room too (lane side-margins), and
    /// `locked` (Lock to the Text) holds the page still sideways.
    static func margin(_ glosses: ChapterMargin?, plan: PageRoom.Plan, locked: Bool = false) -> ChapterMargin? {
        guard plan.lane != .off else { return glosses }
        if var glosses {
            glosses.width = plan.gutter
            glosses.key += "|lane\(Int(plan.gutter))"
            glosses.leftWidth = plan.leftGutter
            glosses.lockedToText = locked
            return glosses
        }
        return ChapterMargin(gap: PageRoom.glossGap, width: plan.gutter, key: "lane\(Int(plan.gutter))",
                             leftWidth: plan.leftGutter, lockedToText: locked) { _, _, reuse in
            PageWritingLayer.emptyLane(reuse: reuse)
        }
    }
}

/// Reader options › Writing on the page: the margin lane's width. (0.77.0's "Room under highlights"
/// is gone: no highlight opens room by itself now; Make room on the selection does, on purpose.)
struct PageWritingOptions: View {
    @AppStorage(MarginLane.key, store: AppModel.viewDefaults) private var lane = MarginLane.note.rawValue
    @AppStorage(MarginLane.lockKey, store: AppModel.viewDefaults) private var lockedToText = false

    var body: some View {
        Picker("Writing margin", selection: $lane) {
            ForEach(MarginLane.allCases) { Text($0.name).tag($0.rawValue) }
        }
        .accessibilityIdentifier("options.writingMargin")
        // Lock to the Text (lane side-margins): the same setting as the ⋯ menu's and the View menu's.
        Toggle("Lock to the Text", isOn: $lockedToText)
            .disabled(MarginLane.chosen(lane) == .off)
            .accessibilityIdentifier("options.lockToText")
    }
}
