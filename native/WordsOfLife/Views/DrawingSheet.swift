import SwiftUI
#if os(iOS)
import UIKit
#endif

extension EnvironmentValues {
    /// Slides the chapter in over the drawing box, where there's no room beside it (iPad's narrow
    /// windows, iPhone); nil where the chapter is already in sight.
    @Entry var showChapterOverDrawing: (() -> Void)? = nil
}

/// A box to write or draw in by hand (the web app's drawing box, natively). Save and close saves
/// the strokes in the shared format, puts the drawing into the note and saves the note; Save does
/// the same and keeps the box open. Beside the note's verse, the box says where the ink is kept: a
/// recovery copy on this device, or saved in the study (DrawingSaving.swift).
///
/// The tools work as GoodNotes' do: pen, highlighter and eraser, each with presets beside them.
/// Tap a colour or thickness to use it, and tap the chosen one again to change it; + adds a colour
/// (up to twelve). There is one pen, the ball pen's even line (the author, 2026-10-23, "I hate
/// fountain": the fountain pen went; DrawingTools.offered), then the brush pen and pencil. Apple Pencil's
/// double-tap and squeeze do what the iPad's Apple Pencil settings say. The page zooms and moves
/// as GoodNotes' does (DrawingCanvas); ⌘+, ⌘− and ⌘0 zoom from a keyboard. The pens are kept
/// between drawings, and the paper is white unless dark paper is asked for.
///
/// GoodNotes' other tools: the lasso (a loop or a rectangle; then drag, resize, turn, recolour,
/// duplicate, copy, cut, delete, paste, with ⌘D, ⌘C, ⌘X, ⌘V and Delete from a keyboard), draw and
/// hold for shapes (a switch in the paper menu), the eraser's filter (everything, pens only or
/// highlighter only) and, on the iPad, the Zoom Window.
///
/// Words paste onto the page (2026-10-06): the toolbar's Paste, ⌘V, or the page's own menu (a
/// finger held on the page on the iPad). A verse copied from the chapter comes with its
/// reference, so once the drawing is in the note, the note shows at that verse and links to it
/// (AppModel.noteMentions reads the words pasted into a note's drawings). Add to note on the
/// chapter's verses puts them on the page too, at its end, black at 14 points (decision 82).
///
/// Text boxes work as GoodNotes' do (its Text Tool guide): the Text tool (T) makes one where the
/// page is tapped, ready to type, then goes back to the lasso unless pinned; its bar sets the style
/// of new boxes (colour, size, font, format, alignment and spacing, list, Textbox Style) and Save as
/// Default keeps it. A chosen box gets the Object Menu above it (ObjectMenuBar): the same
/// formatting, Cut, Duplicate, Delete and More (Save as Default, Edit Text, Front, Back, Lock…).
struct DrawingSheet: View {
    @State private var showingClippings = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Set when the chapter can't stand beside the box (ChapterOver): the note line offers it.
    @Environment(\.showChapterOverDrawing) private var showChapter
    /// The request this box was made with. Read `request`, never this: a save goes to the model and to the box, and
    /// what holds the box isn't drawn again for it (`AppModel.keepSavedPage`), so this one's page falls behind.
    private let opened: AppModel.DrawingRequest
    init(request: AppModel.DrawingRequest) { opened = request }
    /// This box's request with the page as last saved, whoever asks and whenever.
    var request: AppModel.DrawingRequest { live }
    @State private var tools = DrawingTools.load()
    @State private var controller = DrawingController()
    @State private var confirmCancel = false
    @AppStorage(DrawingTools.darkPaperKey) private var darkPaper = false
    /// Dim paper (idea 24), kept on this device (not by a debug copy: AppModel.keepsViewSettings).
    @State private var dimPaper = UserDefaults.standard.bool(forKey: DrawingTools.dimPaperKey)
    @Environment(\.colorScheme) private var scheme
    /// The popover that is open, if any.
    @State private var editing: Editing?
    /// Apple Pencil Pro's squeeze palette, and where on the canvas it opens.
    @State private var palette = false
    @State private var paletteAt: CGPoint?
    /// A colour-wheel pick in the new-colour popover goes into one new preset, which later picks change.
    @State private var customSlot: Int?
    @State private var lastCustom: String?
    /// The box's width: beside the chapter on iPad (DrawingBeside) it can be narrow, and the footer
    /// then keeps only its buttons.
    @State private var boxWidth: CGFloat = 1000
    /// What was just pasted onto the page and what it will link the note to, shown for a while.
    @State private var pastedNote: String?
    /// The tool in hand before a paste took up the lasso: the next box opens with it again.
    @State private var toolBeforePaste: DrawingTools.Mode?
    /// The text style saved with Save as Default, to light its button when the Text tool's differs.
    @State private var savedText = TextStyle.saved()
    /// When the next recovery copy is due (CheckpointClock: a moment after writing pauses, and at
    /// most ten seconds into steady writing).
    @State private var clock = CheckpointClock()
    /// When the box next saves the page into its note by itself (lane S2 step 2, AutosaveClock).
    @State private var autosave = AutosaveClock()
    /// Done on a saved page the eraser emptied: take it out of the note, or keep it as last saved.
    @State private var confirmEmptied = false
    /// Done when the save failed: save the page as a new note on the same words, or keep writing.
    @State private var confirmFailed = false
    /// The save status's popover (what is kept where).
    @State private var statusOpen = false
    /// The one-time tip showing (WritingTips), whether one came unasked since the box opened, and
    /// the changes made here (a finger's writing, before any Pencil).
    @State private var tip: WritingTip?
    @State private var unaskedShown = false
    @State private var changesHere = 0
    /// Writing Tips: every tip, any time.
    @State private var helpOpen = false
    /// The iPad's typed words open above the tools (idea 25: folded to one line unless opened), and
    /// whether opening them should bring up the keyboard. Folded each time the box opens (lane S2,
    /// 2026-10-24: kept open, they took about 85 points of the page at every sermon).
    @State private var typedOpen = false
    @State private var typedFocusOnOpen = false
    @State private var toolsSaveTask: Task<Void, Never>?
    @State private var typedWords = DrawingTypedWords()
    /// Page only (lane S2, the author, 2026-10-23: "Make the actual white board space larger and allow
    /// all else to be hidden"; step 3, 2026-10-24: "make them like drop-downs so that I can open and
    /// close them"): the head folds to one slim line (the name, where the ink is, Tools, Done and
    /// Page only), the passage row, tabs, typed words and toolbar's rows away, the tools in the
    /// palette. Kept on this device in the windows' store (AppModel.viewDefaults); S1's DrawingBeside
    /// reads the same key to give the box the window.
    @AppStorage(DrawingSheet.pageOnlyKey) private var pageOnlyKept = false
    @Environment(\.tileSlim) private var tileSlim
    /// The iPhone's sermon page starting folded (W1-49): this box only, never the kept setting, so
    /// notes and later boxes open as Page only was last chosen (lane ni-ink's branch review).
    @State private var phoneSermonFold = false
    private var pageOnly: Bool { pageOnlyKept || phoneSermonFold }
    static let pageOnlyKey = "writingFocus"
    /// Page only hasn't been chosen on this device (the windows' store), so a default may apply.
    static var pageOnlyUnset: Bool { AppModel.viewDefaults.object(forKey: pageOnlyKey) == nil }
    /// The tools' palette (step 3, "how Goodnotes does it ... you just click a button to open or
    /// close it"), open or closed on this device: one row floating over the page's top edge,
    /// wherever the toolbar's rows aren't shown (`usesPalette`).
    @AppStorage(DrawingSheet.paletteKey) private var paletteOpen = true
    static let paletteKey = "drawingPaletteOpen"
    /// A sermon's page (lane C2, decision 57): the passage field's keyboard (writing on the page puts
    /// it away), and the simple sermon toolbar on its capture (idea 10), kept on this device.
    @FocusState private var passageFocused: Bool
    @State private var sermonSimple = SermonTools.simple()
    /// Whether the page is in its sermon's capture, as CapturePageWatch last found it (`onCapturePage`).
    @State private var capturePage: CapturePageFound?
    /// Whether the box's sermon is today's (End sermon shows), read once per change rather than fetched
    /// in the head's body at every stroke (lane speed-audit).
    @State private var sermonIsToday = false
    /// The sermon's tab open over the page (the redesign's Points, Questions, Prayer; on the Mac
    /// Text too: on the iPad Text is the typed words, `typedOpen`). Nil: the page alone.
    @State private var sermonPanel: SermonTab?
    /// The page being exported (HandwritingExportSheet.swift), from the ⋯ menu.
    @State private var exporting: HandwritingExport.Source?
    /// What the lasso holds, for Take Screenshot's or Convert to Text's sheet (SelectionSheets.swift).
    @State private var selectionJob: SelectionJob?
    /// Crop Photo, for the photo the Object Menu's Crop was pressed on (PhotoCropSheet.swift).
    @State private var cropJob: PhotoCrop.Job?
    /// The page is a leaf page with a continuation (read once as the box opens): no room is added at
    /// its foot (DrawingFormat.canAddRoom).
    @State private var pageContinues = false

    enum Editing: Hashable {
        case color(Int), newColor, size(Int), recolor, penSettings
    }

    var body: some View {
        #if DEBUG
        let _ = SpeedMeter.boxBody()
        #endif
        let named = TimingWork.started()
        defer { TimingWork.add(.boxBody, since: named) }
        return watchingSaves(watchingTips(layout))
            #if os(iOS)
            .modifier(DrawingCommandFocus())
            #endif
            .modifier(PenSetPrompt())  // a pen set's name (AcrossDevicesViews.swift)
            .modifier(PenGestureReturn(tools: $tools, controller: controller))  // after Circle to Lasso
            .modifier(VerseCardHooks(controller: controller))  // verse cards and maps (VerseCardViews.swift)
            .sheet(item: $exporting) { source in HandwritingExportSheet(source: source) }
            #if os(macOS)
            // In a sermon's or a leaf's tab the tile says how big (Tiles.sermonMinWidth, leafMinWidth).
            .frame(minWidth: request.sermonUID == nil && request.leafTab == nil && boardHost == nil ? 760 : 0, idealWidth: 980,
                   minHeight: request.sermonUID == nil && request.leafTab == nil && boardHost == nil ? 560 : 0, idealHeight: 720)
            #endif
    }

    /// Set when a study board hosts the box (StudyBoardWriting.swift, lane study-board-zones).
    @Environment(\.boardBoxHost) private var boardHost

    private var layout: some View {
        // On a study board the board shows round the page (its own colour, no box background).
        layoutWatches(AnyView(boardHost.map { AnyView(boardStack($0)) } ?? AnyView(boxStack.background(Theme.window)))
            .background { zoomKeys }
            // The lasso's keys where the toolbar (which has them) is folded away.
            .background { if usesPalette, tools.mode == .lasso, !controller.typing { selectionKeys } }
            // The width the box is given, never what a row asks for: `boxWidth` picks the rows, so a
            // row wider than the box made it measure wider, pick other rows, measure narrower, and so
            // on without end. The iPad hung that way, and was stopped, when its window was resized
            // with the box open (2026-10-11: 721 and 899 points, over and over).
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 })
    }

    /// The box on a study board: its head and tools along the board's top, on the window's colour, and
    /// its canvas over the zone (or the board's view, for Book notes), the board showing everywhere else
    /// and taking the touches there. The same head, tools, page and saves as everywhere: only where the
    /// canvas stands changes.
    private func boardStack(_ host: BoardBoxHost) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                if !usesPalette { toolbar }
            }
            .background(Theme.window)
            GeometryReader { g in
                let o = g.frame(in: .named(host.space)).origin
                ZStack(alignment: .topLeading) {
                    Color.clear.allowsHitTesting(false)
                    canvasWithOverlays
                        .overlay { Rectangle().strokeBorder(host.seeThrough ? Color.clear : Theme.pageEdge, lineWidth: 0.75).allowsHitTesting(false) }
                        .frame(width: max(1, host.frame.width), height: max(1, host.frame.height))
                        .offset(x: host.frame.minX - o.x, y: host.frame.minY - o.y)
                    host.over(CGRect(x: o.x, y: o.y, width: g.size.width, height: g.size.height))
                        .frame(width: g.size.width + o.x, height: g.size.height + o.y, alignment: .topLeading)
                        .offset(x: -o.x, y: -o.y)
                }
                .onChange(of: CGRect(x: o.x - host.frame.minX, y: o.y - host.frame.minY, width: g.size.width, height: g.size.height), initial: true) { _, clip in
                    controller.boardCanvasClip = clip
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
                .overlay(alignment: .top) { toolsPalette }
                .overlay(alignment: .topLeading) { undoPill }
            }
        }
        // One handover for every board closure, on a new fit, a new size of the canvas's frame or a change between Book
        // notes and a zone (lane board-finger-cards: a zone the view's size kept Book notes' cards, and a height-only
        // change missed the fit).
        .onChange(of: [host.fit, Double(host.frame.width), Double(host.frame.height), host.seeThrough ? 1 : 0], initial: true) { _, _ in
            controller.boardFit = host.fit
            // The board's pan for a finger on the zone's canvas (lane board-fill-pan): it only sets the board's own
            // state, so the host's first closure stays right while this box is open.
            controller.boardPanBy = host.panBy
            controller.boardTapped = host.tapped
            controller.boardCardAt = host.cardAt
            controller.boardCardDragged = host.cardDragged
            controller.boardCardCancel = host.cardCancel
            controller.boardPencilLifted = host.pencilLifted
        }
        .onDisappear { controller.boardPanBy = nil; controller.boardTapped = nil; controller.boardCardAt = nil; controller.boardCardDragged = nil; controller.boardCardCancel = nil; controller.boardPencilLifted = nil }
        .onChange(of: host.seeThrough, initial: true) { _, clear in controller.boardSeeThrough = clear }
    }

    private var boxStack: some View {
        VStack(spacing: 0) {
            // Page only folds the head to its slim line and the toolbar's rows away; the page keeps
            // its place in this stack, so its canvas (and the writing not yet saved) is never made
            // again by the switch.
            header
            if !usesPalette { toolbar }
            // No foot (decision 93 for a note's page, lane S2 step 3 for a sermon's): Done is in the
            // head, Add room with the tools, the zoom a pill on the page.
            pageOnDesk
                .overlay(alignment: .bottomTrailing) { zoomPill }
                .overlay(alignment: .topTrailing) { sermonDrawer }  // w1-launch-sermon: the sermon's tabs as a drawer (S13)
        }
        // The redesign's notebook (docs/redesign.md): the page lies on the window's colour as a
        // sheet of paper, the box's rows and tools around it (`layout`).
    }

    /// What the box watches and opens over itself, wherever it stands (in its own place or on a board).
    fileprivate func layoutWatches(_ content: some View) -> some View {
        content
        // Whether the page is in a sermon's capture, worked out beside the box (`onCapturePage`).
        .background { CapturePageWatch(page: AppModel.CapturePageKey(model.editing), found: $capturePage).equatable() }
        .task(id: "\(live.sermonUID ?? "")|\(model.sermonUID ?? "")|\(model.revision)|\(model.writingRevision)|\(model.scrollRevision)") {
            guard let uid = live.sermonUID else { sermonIsToday = false; return }
            // Never on a journal day (lane journal): Done only, whatever sermon is today's.
            sermonIsToday = model.actions.sermon(uid) != nil && JournalBox.doneEndsSermon(sermonUID: uid, todaysSermon: model.todaysSermon?.uid)
        }
        // Take Screenshot and Convert to Text (GoodNotes' lasso; SelectionSheets.swift).
        .popover(isPresented: $showingClippings) { ClippingsView().frame(idealWidth: 520, idealHeight: 650) }
        .sheet(item: $selectionJob) { job in
            switch job.kind {
            case .screenshot:
                SelectionScreenshotSheet(job: job, said: { model.message = $0 })
            case .convert:
                ConvertHandwritingSheet(job: job, style: tools.text, pageWidth: Double(tools.width)) { text in
                    controller.surface?.perform(.replaceHandwriting(text))
                }
            }
        }
        // Crop (lane photo-crop): applied only to the box it was opened on, as it was then.
        .sheet(item: $cropJob) { job in
            PhotoCropSheet(job: job) { crop in controller.surface?.perform(.setCrop(index: job.index, was: job.box, crop: crop)) }
        }
        .onAppear {
            // The iPhone's sermon: the page first (W1-49, lane ni-ink). Its head's passage, tabs and
            // panel took about 280 points above the page at 402 wide; a sermon's page starts in Page
            // only in this box (its lit chevron opens the head again, and that choice is kept) until
            // Page only has been chosen either way on this device. The iPad and the Mac open as before.
            if Device.isPhone, Self.pageOnlyUnset, SermonRecord.sermonUID(of: model.editing?.anchor.resource ?? "") != nil {
                phoneSermonFold = true
            }
            // Whether the page is a leaf page with a continuation, before its size is set.
            var continues = false
            if let uid = request.leafUID, let page = request.pageUID, let leaf = model.actions.leaf(uid) {
                continues = model.actions.leafPageContinues(leaf, page: page)
            }
            pageContinues = continues
            if let initial = request.initial {
                tools.paper = initial.paper
                tools.width = initial.width
                tools.height = initial.height
                // The iPad's and iPhone's box: room under ink that reaches the page's foot, as its canvas
                // gave any page at load before lane tall-pages (a page written inline in the reader is as
                // tall as its ink), where that is safe (DrawingFormat.roomAtOpen). The Mac's never did.
                if Device.kind != "Mac", DrawingFormat.growsByItself(initial.paper) {
                    tools.height = DrawingFormat.roomAtOpen(inkFoot: DrawingFormat.inkFoot(initial.strokes), height: initial.height, continues: continues)
                }
            } else if let height = request.height {
                tools.height = min(DrawingFormat.maxHeight, max(tools.height, height))
            }
            model.boxAppeared(controller, request: request)  // its canvas is this request's (lane leaf-tabs)
            controller.usesLeafHistory = request.leafUID != nil
            // A study board's quick save at a lift (lane study-board-zones), and a journal day's page (lane
            // journal): written on all day, each save takes only the new strokes.
            controller.leafHistory.quickAppends = (request.boardUID != nil || request.journal != nil) && !request.hasUnsavedRecovery
            controller.leafBaseline = request.leafBaseline
            controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
            controller.leafReplacements = request.leafReplacements
            if let snapshot = request.leafCanvasSnapshot { controller.leafHistory.recover(snapshot) }
            if model.noPassageQueued, controller.loaded { controller.finishForNoPassage += 1 }
            if model.sermonOpenWaiting, controller.loaded { controller.finishForSermonScroll += 1 }
            // The page's questions: the study's on this drawing, or as a recovery copy kept them.
            model.restoreMarkReading(controller, request: request)
            if request.leafUID != nil, request.pageUID != nil, request.questions == nil {
                controller.questionsBaseline = controller.questions
            }
            // An opened drawing is in the study already; one reopened from a recovery copy isn't.
            controller.saving.inStudy = (request.replacing != nil || (request.leafUID != nil && request.leafNoteUID == nil)) && !live.hasUnsavedRecovery
            controller.pencil = { action in pencil(action) }
            controller.pasted = { words in pasted(words) }
            controller.photosAdded = { count in photosAdded(count) }
            controller.chooseTool = { mode in tools.select(mode) }
            controller.pageViewportKey = request.pageUID ?? request.leafUID ?? request.replacing
            // A journal day's page (lane journal): a verse lands under Scripture, and it opens at its latest writing.
            controller.journalPage = request.journal != nil
            // GoodNotes' Auto-deselect, Take Screenshot and Convert to Text (SelectionTools.swift).
            controller.erased = { _ = tools.erased(available: Self.modes) }
            controller.screenshot = { data in selectionJob = SelectionJob(kind: .screenshot, data: data, title: selectionTitle) }
            controller.convert = { data in selectionJob = SelectionJob(kind: .convert, data: data, title: selectionTitle) }
            controller.cropPhoto = { job in cropJob = job }
            controller.saveTextDefault = { style in
                if AppModel.keepsViewSettings { style.save() }  // a debug copy's stays its own
                savedText = style
                tools.text = style
            }
            controller.grow = { height in
                // A zone's page never grows by itself (lane study-board-zones: "I choose whenever I add
                // space"): Add room or a corner drag on the board does it.
                guard DrawingFormat.growsByItself(tools.paper) else { return }
                if height > tools.height { offer(.pageGrows) }
                tools.height = max(tools.height, min(DrawingFormat.maxHeight, height))
            }
            #if DEBUG
            debugOpen()
            #endif
        }
        .task(id: request.id) {
            // A verse added to the note while the box was closed (AppModel.addToHandwrittenPage): on
            // the page once the canvas has loaded it, so the load can't take it off again, and has
            // said what part of the page shows, so a verse that lands below it is scrolled to.
            if let adding = request.adding {
                for _ in 0..<100 where !(controller.loaded && controller.visible.width > 0) { try? await Task.sleep(for: .milliseconds(50)) }
                if controller.loaded, let passage = adding.passage {
                    let took = controller.addPassage(passage, style: adding.style)
                    if took == 0 {
                        model.problem = PagePassage.refusal(texts: controller.surface?.texts().count ?? 0, on: model.drawingPageKind)
                    } else if passage.leftOff(took: took) {
                        model.message = "The page took the first \(took) of the \(passage.verses.count) verses: it holds no more."
                    }
                } else if controller.loaded, !controller.addVerse(adding.words, style: adding.style) {
                    model.problem = PagePassage.fullOfBoxes
                }
            }
            guard let focus = request.focus else { return }
            try? await Task.sleep(for: .milliseconds(400))  // the canvas lays out and loads its drawing first
            showRegion(focus)
        }
    }

    /// The one-time tips' moments (WritingTips).
    private func watchingTips(_ content: some View) -> some View {
        content
        // Scribble to Erase or Circle to Lasso just acted: what they do, and where to turn them off.
        .onChange(of: controller.gestureDone) { offer(.penGestures) }
        .onChange(of: controller.finishForSermonScroll) { if controller.loaded { finishBox() } }
        #if os(macOS)
        // A Mac's quit doesn't send a scene to the background, and a tab has no sheet to refuse it.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in keepLeafPageNow() }
        #endif
        .onChange(of: controller.finishForNoPassage) { if controller.loaded { finishBox() } }
        .onChange(of: controller.loaded) {
            // Lane w1-ink: the page as loaded is its own baseline, so what's shown starts from "nothing new".
            if controller.loaded { controller.checkedInk(false, at: controller.changes) }
            if controller.loaded, model.noPassageQueued || model.sermonOpenWaiting { finishBox() }
        }
        #if os(iOS)
        // The Pencil's first touch (or a finger's few strokes, before any Pencil, `strokeHappened`): what each does,
        // and which pen is which. Opening the Zoom Window: how its strip moves on.
        .onChange(of: controller.pencilSeen) { _, seen in if seen { offer(.pencil) } }
        .onChange(of: controller.zoomWindow) { _, open in if open { offer(.zoomWindow) } }
        // The note's words are at the top, clear of the keyboard, so the page stays as it is while
        // they're typed rather than shrinking above the keyboard and growing back after.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        #endif
    }

    /// The pens kept, the recovery copy, closing and the debug hooks.
    private func watchingSaves(_ content: some View) -> some View {
        content
        // Lane w1-ink: the only part of the box that hears each stroke (`controller.changes`): the recovery copy's
        // and the autosave's clocks and what a stroke puts away. In the box's own body, each stroke worked out the
        // whole box again (3,500 lines of it), and the Done label read the whole page with it.
        .background { strokeWatcher }
        #if DEBUG
        .onChange(of: controller.zoom) { debugDump() }
        .onChange(of: controller.selected) { debugDump() }
        // And twice a second, so a resize (which changes none of those) shows in the dump.
        .task {
            guard ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"] != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.5))
                debugDump()
            }
        }
        #endif
        .onChange(of: tools, initial: true) { old, now in
            controller.pageWidth = now.width; controller.pageHeight = now.height; controller.pagePaper = now.paper
            controller.penTools = now
            controller.insert = { [weak model, controller] in
                _ = model?.finishDrawing(controller.surface?.drawing(width: now.width, height: now.height, paper: now.paper)
                                         ?? DrawingData(width: now.width, height: now.height, paper: now.paper, strokes: []))
            }
            // The pens are kept; the paper and the page's size are this drawing's. A debug copy on
            // a scratch store keeps them to itself (it shares the real app's preferences).
            if AppModel.keepsViewSettings, !old.sameSavedSettings(as: now) {
                toolsSaveTask?.cancel()
                let snapshot = now
                toolsSaveTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    // Lane w1-ink: encoded and kept off the main thread (UserDefaults is thread-safe), in order.
                    TimingWork.span(.toolsKept) { Self.toolsKeeping.async { snapshot.save() } }
                }
            }
        }
        .onChange(of: tools.mode) { _, now in TimingLog.action("drawing box.tool"); if now != .lasso { toolBeforePaste = nil } }
        .onDisappear {
            toolsSaveTask?.cancel()
            toolsSaveTask = nil
            // Not a debug copy's (AppModel.keepsViewSettings): it shares the app's preferences.
            guard AppModel.keepsViewSettings else { return }
            // After any kept a moment ago on the worker (lane w1-ink), so the last pens chosen are the ones kept.
            if let before = toolBeforePaste, tools.mode == .lasso {
                var kept = tools
                kept.select(before)
                Self.toolsKeeping.async { kept.save() }
            } else {
                let kept = tools
                Self.toolsKeeping.async { kept.save() }
            }
        }
        .onChange(of: editing) { _, now in
            guard now == nil else { return }
            if let lastCustom { tools.remember(lastCustom) }
            lastCustom = nil
            customSlot = nil
        }
        .confirmationDialog(discardQuestion, isPresented: $confirmCancel) {
            Button("Discard", role: .destructive) { model.closeDrawingBox() }
        }
        .confirmationDialog("The page is empty", isPresented: $confirmEmptied) {
            // A new revision without the page (nothing deleted: the earlier ones keep it).
            Button("Take the Page Out of the Note", role: .destructive) { takePageOut() }
            Button("Keep the Page as Last Saved") { model.closeSavedDrawing("The page is as last saved", discardingRecovery: true) }
        } message: {
            Text("You erased everything on this page. Take it out of the note, or keep it as it was last saved?")
        }
        .confirmationDialog("The page couldn’t be saved in its note", isPresented: $confirmFailed) {
            Button("Save as a New Note") { saveAsNewNote() }
            Button("Keep Writing", role: .cancel) {}
        } message: {
            Text((controller.saving.problem?.detail ?? "") + " A new note on the same words keeps it; the recovery copy keeps it meanwhile.")
        }
        // Leaving the foreground: the recovery copy at once; going to the background, the page into
        // its note too (only the copy for a moment's switch: Control Center, the app switcher).
        .onChange(of: scenePhase) { _, now in
            if now != .active { checkpointNow() }
            if now == .background { saveInBackground() }
        }
        // ⌘S: Save, keeping the box open.
        .background { saveKey }
        .onDisappear {
            // Only when the box was closed (Done, a discard), not when the app quits or its window closes
            // with it open: then the recovery copy is written now, so the last second's strokes are kept.
            guard model.drawing?.id != request.id else {
                // A sheet can't be closed under the box, but a tab's window can, and the next view of
                // this request starts from `initial`: what's on the canvas goes into the study first.
                keepLeafPageNow()
                checkpointNow()
                // Writing that couldn't go into the study (a save refused, a lasso holding strokes): a leaf's
                // tab starts again from the recovery copy just written, never from the page it opened on.
                if live.leafTab != nil, controller.loaded, controller.modified(current, from: live.initial) { model.boxViewGone(request) }
                return
            }
            controller.generation += 1  // a recovery copy still being made is dropped
            model.clearClosedDrawingCheckpoint(request)
        }
    }

    // MARK: Lane w1-ink: the stroke watcher

    /// Where the pens are kept in the preferences, one after another, off the main thread.
    static let toolsKeeping = DispatchQueue(label: "wol.drawing-tools-kept", qos: .utility)

    /// What the box's tools and note are now, for the clocks' ids beside `controller.changes` (read in the watcher).
    private var clocksKey: String { "\(tools.width) \(tools.height) \(tools.paper) \(model.editing?.id ?? "")" }

    /// The one part of the box that reads `controller.changes`, so a stroke works out this little view and nothing
    /// else of the box (`BoxStrokeScope`). The two clocks keep their ids and their order as they were on the box.
    private var strokeWatcher: some View {
        let key = clocksKey
        return BoxStrokeScope {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .onChange(of: controller.changes) { strokeHappened() }
                // A lasso selection (the iPad's sets `selected` with no change) puts the board's Pin field away too.
                .onChange(of: controller.selected) { _, n in if n > 0, model.boardFieldFocused { model.boardFieldAway += 1 } }
                // The ink is kept beside the study as it's written (DrawingCheckpoint): a moment after the
                // writing pauses and at most ten seconds into steady writing (CheckpointClock), at once when
                // the app leaves the foreground, and let go when the box closes.
                // And again once a new note is saved (its id becomes the note's), so the copy names it.
                .task(id: "\(controller.changes) \(key)") { await checkpointLoop() }
                // Lane S2 step 2: the page saved into its note by itself as writing pauses (AutosaveClock),
                // after a lasso move is put down (its strokes are off the canvas until then).
                .task(id: "autosave \(controller.changes) \(key)") { await autosaveLoop() }
        }
    }

    /// A stroke (any change to the page): the keyboards put away, the Pencil's tip after a few strokes, the dump.
    private func strokeHappened() {
        #if os(iOS)
        // Writing on the page puts the keyboard away (and saves the typed words).
        if typing { typing = false }
        // A finger's few strokes, before any Pencil: what each does, and which pen is which.
        changesHere += 1
        if changesHere == 4 { offer(.pencil) }
        #endif
        // Writing on the page puts the sermon passage field's keyboard away, as it does the typed words'.
        if passageFocused { passageFocused = false }
        if model.sermonSession.startFieldFocused { model.sermonSession.startFieldsAway += 1 }  // w1-launch-sermon
        if model.boardFieldFocused { model.boardFieldAway += 1 }  // the study board's Pin field (lane board-add-verses)
        #if DEBUG
        debugDump()
        SpeedMeter.changes(controller.changes)
        #endif
    }

    private func checkpointLoop() async {
        clock.changed(at: .now)
        while let delay = clock.delay(now: .now) {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if Task.isCancelled { return }
            await checkpoint()
        }
    }

    private func autosaveLoop() async {
        if live.leafUID != nil {
            guard controller.loaded else { return }
            // As writing pauses, not at every lift: a save while the next stroke starts lags it
            // (lane sermon-box). Never longer than `leafSaveMost` after the first unsaved change,
            // so steady writing is kept; the recovery copy holds what's written till then.
            let since = controller.leafUnsavedSince ?? .now
            controller.leafUnsavedSince = since
            let most = Self.leafSaveMost - Date.now.timeIntervalSince(since)
            try? await Task.sleep(for: .seconds(max(0, min(Self.leafSavePause, most)) * Self.autosaveScale))
            if Task.isCancelled { return }
            // A lasso's strokes are off the canvas, or on their way: only once they're put down. Nor while
            // the page is moving: "it freezes before it lets me move" (2026-11-04). Nor in the middle of a
            // stroke (lane w1-ink): the save then held the stroke's own ink back. The recovery copy holds
            // what's written meanwhile; a stroke held down past `leafSaveWaitMost` doesn't hold the save.
            let waitBegan = Date.now
            while DrawingSaving.leafSaveWaits(lassoMoving: controller.lassoMoving, pageMoving: controller.surface?.pageMoving == true,
                                              strokeUnderWay: controller.surface?.strokeUnderWay == true,
                                              waited: Date.now.timeIntervalSince(waitBegan)) {
                try? await Task.sleep(for: .seconds(0.25))
                if Task.isCancelled { return }
            }
            await saveLeafAtLift()
            return
        }
        autosave.changed(at: .now)
        while let delay = autosave.delay(now: .now) {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay * Self.autosaveScale)) }
            if Task.isCancelled { return }
            if controller.lassoMoving { try? await Task.sleep(for: .seconds(2)); continue }
            autosaveNow()
        }
    }

    private var canvas: some View {
        #if os(iOS)
        DrawingCanvas(initial: request.initial, tools: tools, controller: controller, darkPaper: darkPaper, dim: dimPaper,
                      zoomWindow: controller.zoomWindow, ruler: controller.ruler)
        #else
        DrawingCanvas(initial: request.initial, tools: tools, controller: controller, darkPaper: darkPaper, dim: dimPaper)
        #endif
    }

    #if os(iOS)
    /// Whether a finger writes on the page now (Draw with Finger, or no Apple Pencil seen yet), as the canvas
    /// decides it. Then a FASTER stage's button takes its own taps; otherwise the canvas's finger tap opens it.
    private var fingersWrite: Bool {
        PadPenGestures.drawingPolicy(fingerDraws: tools.fingerDraws, pencilSeen: controller.pencilSeen) != .pencilOnly
    }
    #endif

    /// The canvas with what floats over it: the squeeze palette's anchor, the questions, the laser,
    /// the overview of a long page, the Object Menu, the paste and question banners, the tips.
    private var canvasWithOverlays: some View {
        canvas
            .overlay { HandwritingLeafGlow(controller: controller, leaf: request.leafUID, page: request.pageUID, penOn: tools.mode != .lasso) }
            .overlay(alignment: .topLeading) { paletteAnchor }
            #if os(iOS)
            // The dropdowns beside a journal day's FASTER stages (FasterStages.swift): on no other page, and
            // under the questions, so a mark being placed on a stage is the mark's.
            .overlay { if request.journal != nil { FasterStageOverlay(controller: controller, fingersWrite: fingersWrite) } }
            // The page's questions over the canvas (the Mac's are inside its page), cut off at its edges.
            .overlay { QuestionOverlay(controller: controller, page: pageSize) }
            .overlay { PageLaser(controller: controller).clipped() }  // the laser pointer (the Mac's is in its page)
            #endif
            // The whole page in small, to find your way on a long one (idea 16).
            .overlay(alignment: .topTrailing) {
                PageOverview(controller: controller, page: pageSize, paper: tools.paper, dark: paperIsDark).padding(.top, paletteShown ? 62 : 0)
            }
            #if os(iOS)
            .overlay { ObjectMenuOverlay(controller: controller, presets: tools.pen.colors, page: pageSize) }
            #endif
            .overlay(alignment: .top) { pastedBanner.padding(.top, paletteShown ? 62 : 0) }
            .overlay(alignment: .top) { QuestionPlacingBanner(controller: controller).padding(.top, paletteShown ? 62 : 0) }
            .overlay { tipBanner }
    }

    /// The page on the desk (the redesign's notebook): a little in from the box's edges, a hairline
    /// round it. No shadow here or on what floats over the page ("if it makes things harder and slower
    /// I want it gone", 2026-11-05): no mask or shadow near the canvas. On a wide iPad box on a sermon's
    /// capture page the simple tools stand in a dock outside it, on its right.
    private var pageOnDesk: some View {
        HStack(alignment: .top, spacing: 10) {
            canvasWithOverlays
                .overlay { Rectangle().strokeBorder(Theme.pageEdge, lineWidth: 0.75).allowsHitTesting(false) }
                .overlay(alignment: .topLeading) { undoPill }
                .overlay(alignment: .top) { toolsPalette }
        }
        .padding(.horizontal, pageOnly ? 4 : surroundInset)
        .padding(.top, pageOnly ? 4 : 2)
        .padding(.bottom, pageOnly ? 4 : surroundInset * 0.75)
    }

    /// How far the page sits in from the box's edges: less where the box is narrow beside the chapter.
    private var surroundInset: CGFloat { boxWidth >= 720 ? 16 : boxWidth >= 520 ? 10 : 6 }

    // MARK: Toolbar

    /// Everything on one row when the box is wide (860 points and up). Narrower (beside the chapter
    /// on the iPad), the paper and Clear go into a ⋯ menu and the colours and thicknesses get a row
    /// of their own under the tools, rather than scrolling out of sight (2026-10-05). The width the
    /// box is given decides, not what the row holds, so changing tool never moves the page. Dim
    /// paper and the Zoom Window (`quickSwitches`) are one tap at every width.
    ///
    /// A sermon's simple tools (the walkthrough's idea 10) and Page only have the palette instead
    /// (`usesPalette`, lane S2 step 3), built from the same pieces.
    private var toolbar: some View {
        Group {
            if boxWidth >= 860 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        // Lane C2: back to the sermon toolbar, first so it's in sight (this row scrolls).
                        if onCapturePage { simpleToolsButton; separator }
                        undoRedo
                        separator
                        toolButtons
                        questionButton(label: true)
                        separator
                        modeOptions
                        pasteButton(label: true)
                        PagePhotoMenu(controller: controller, label: true)
                        paperMenu
                        roomMenu
                        dimButton(label: true)
                        #if os(iOS)
                        zoomWindowButton(label: true)
                        RulerButton(controller: controller, label: true)
                        #endif
                        fingerChip
                        VerseCardToolbarMenu(controller: controller)  // the cards' menu while pasted verses are on the page (VerseCardViews.swift)
                        // Clippings, Pen Sets, Export, Writing Tips and Clear: until lane ni-ink (W1-33)
                        // this row had no ⋯, so the first three couldn't be reached at the Mac's width.
                        moreMenu(wide: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            } else {
                // Below 860 the tools and their options take two rows. A one-row toolbar for 720
                // to 859 went when the brush, pencil, Shapes, Tape and the question buttons made it
                // need more than 860 (about 936 points on the iPad, 846 on the Mac).
                narrowRows
            }
        }
        .buttonStyle(.plain)
        // Not while typing in a text box: Delete, ⌘C, ⌘X and ⌘V are the typing's then.
        .background { if tools.mode == .lasso, !controller.typing { selectionKeys } }
    }

    /// The tools on one row (slimmer, or scrolling, when they don't fit) and the chosen tool's
    /// options on a row of their own under them.
    private var narrowRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            // At the narrowest (420 points beside the chapter) the tools slim down to fit,
            // rather than pushing the box past the screen's edge.
            ViewThatFits(in: .horizontal) {
                narrowRow(slim: false)
                narrowRow(slim: true)
                // Too many tools for the width (the brush, pencil, Shapes and Tape joined them):
                // they scroll, each pen still one tap.
                narrowRow(slim: true, scrolls: true)
            }
            // As tall for every tool (the lasso's row was lower than the pens'), so changing
            // tool never moves the page. The quick switches stay at its end, in reach.
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { modeOptions } }
                quickSwitches
            }
            .frame(height: Self.optionsHeight)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    /// Undo and redo first, as in GoodNotes, so they stay in sight however narrow the box.
    private var undoRedo: some View { undoRedo(vertical: false) }

    /// The same, one over the other in the iPad's sermon dock.
    private func undoRedo(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            Button { controller.surface?.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 30, height: 30) }
                .keyboardShortcut(keysHere ? KeyboardShortcut("z", modifiers: .command) : nil)
                .help(Self.undoHelp)
                .accessibilityLabel("Undo")
            Button { controller.surface?.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 30, height: 30) }
                .keyboardShortcut(keysHere ? KeyboardShortcut("z", modifiers: [.command, .shift]) : nil)
                .help(Self.redoHelp)
                .accessibilityLabel("Redo")
        }
    }

    /// Undo and Redo name their gestures (W1-33): the writing tips' own words (WritingTips.swift).
    #if os(iOS)
    static let undoHelp = "Undo (⌘Z; two fingers double-tapped, or three swiped left)"
    static let redoHelp = "Redo (⇧⌘Z; three fingers swiped right)"
    #else
    static let undoHelp = "Undo (⌘Z)"
    static let redoHelp = "Redo (⇧⌘Z)"
    #endif

    private var toolButtons: some View { toolButtons(slim: false) }

    private func toolButtons(slim: Bool) -> some View {
        HStack(spacing: slim ? 0 : 2) {
            ForEach(Self.modes, id: \.self) { toolButton($0, width: slim ? 36 : 44) }
        }
    }

    private func narrowRow(slim: Bool, scrolls: Bool = false) -> some View {
        HStack(spacing: slim ? 4 : 8) {
            undoRedo
            separator
            if scrolls {
                ScrollView(.horizontal, showsIndicators: false) { toolButtons(slim: slim) }
            } else {
                toolButtons(slim: slim)
            }
            Spacer(minLength: 0)
            pasteButton(label: false)
            PagePhotoMenu(controller: controller)
            roomMenu
            moreMenu(wide: false)
        }
    }

    /// The chosen tool's colours (or the eraser's or lasso's options), then its thicknesses.
    @ViewBuilder private var modeOptions: some View {
        activeToolOptions
        if tools.mode != .lasso, tools.mode != .text, tools.mode != .laser {
            separator
            sizePresets
        }
        if boxWidth >= 860 { separator }
    }

    /// Keep each tool's view type out of the other branches. A ViewBuilder switch here made one
    /// deeply nested type containing every tool's controls; the Release iPad app exhausted its
    /// main-thread stack resolving it when a recovered drawing reopened with the lasso selected.
    /// Erase each branch before combining it with the toolbar, not the completed switch.
    private var activeToolOptions: AnyView {
        switch tools.mode {
        case .eraser: return AnyView(eraserOptions)
        case .lasso: return AnyView(lassoOptions)
        case .text: return AnyView(textToolOptions)
        case .shapes:
            return AnyView(Group {
                ShapeToolOptions(tools: $tools, compact: boxWidth < 860)
                colorPresets
            })
        case .tape:
            return AnyView(Group {
                TapeToolOptions(tools: $tools, controller: controller, compact: boxWidth < 860)
                colorPresets
            })
        case .laser: return AnyView(LaserOptions(style: $tools.laserStyle))
        default:
            return AnyView(Group {
                #if os(iOS)
                // Which of the pens this is (idea 69): their icons look alike. Not at the narrowest,
                // where it would push the thicknesses out of sight.
                if tools.writing, tools.mode != .marker, boxWidth >= 480 { penName }
                #endif
                colorPresets
            })
        }
    }

    /// GoodNotes' Active Tool Menu for the Text tool: the style of new boxes, Save as Default (lit
    /// when it differs from the saved one) and Pin Text Tool.
    private var textToolOptions: some View {
        HStack(spacing: 8) {
            TextStyleControls(style: tools.text, change: { $0.apply(to: &tools.text) }, presets: tools.pen.colors)
            separator
            Button {
                tools.text.save()
                savedText = tools.text
            } label: {
                Image(systemName: "heart.text.square").font(.system(size: 19)).frame(width: 34, height: 30)
            }
            .disabled(tools.text == savedText)
            .help("Save as Default: new text boxes start with this style")
            .accessibilityLabel("Save as Default")
            Button { tools.pinText.toggle() } label: {
                Label("Pin Text Tool", systemImage: tools.pinText ? "pin.fill" : "pin")
                    .labelStyle(.titleAndIcon).font(.callout)
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tools.pinText ? Theme.accentWash : Color.secondary.opacity(0.1)))
            }
            .help("Keep the Text tool after each box, to make many")
            .accessibilityAddTraits(tools.pinText ? .isSelected : [])
        }
    }

    #if os(iOS)
    /// The Zoom Window (idea 17): in sight at every width, named where there's room, and explained
    /// the first time it opens (WritingTip.zoomWindow). A sermon toolbar can take it as it is.
    private func zoomWindowButton(label: Bool) -> some View {
        Button { TimingLog.action("drawing box.zoom window"); controller.zoomWindow.toggle() } label: {
            Group {
                if label {
                    Label("Zoom Window", systemImage: "rectangle.and.text.magnifyingglass").labelStyle(.titleAndIcon)
                        .padding(.horizontal, 8)
                } else {
                    Image(systemName: "rectangle.and.text.magnifyingglass").frame(width: 34)
                }
            }
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(controller.zoomWindow ? Theme.accentWash : .clear))
            .contentShape(Rectangle())
        }
        .fixedSize()
        .help("Zoom Window: write large in a strip along the bottom")
        .accessibilityLabel("Zoom Window")
        .accessibilityAddTraits(controller.zoomWindow ? .isSelected : [])
    }

    /// The chosen pen's name, before its colours: the pens' icons look alike.
    private var penName: some View {
        let (name, help) = switch tools.mode {
        case .brush: ("Brush", "Brush pen: from a hairline to bold as you press")
        case .pencil: ("Pencil", "Pencil: graphite, darker as you press, broad as the Pencil tilts")
        default: ("Pen", "Pen: an even line, however you press")
        }
        return Text(name)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .help(help + " · tap the pen again for its settings")
            .accessibilityHidden(true)  // the tool button says it
    }
    #endif

    /// One tap each at every width, unnamed where the narrow rows have no room (their help and
    /// VoiceOver say what they are): the Zoom Window.
    @ViewBuilder private var quickSwitches: some View {
        questionButton(label: false)
        dimButton(label: false)
        #if os(iOS)
        zoomWindowButton(label: false)
        #endif
        fingerChip
    }

    /// Draw with Finger, while it's on (iPad and iPhone): it shows, and a tap turns it off (W1-33,
    /// lane ni-ink; its switch is under the paper's Pen Gestures). Off, nothing shows.
    @ViewBuilder private var fingerChip: some View {
        #if os(iOS)
        if tools.fingerDraws {
            Button { tools.fingerDraws = false } label: {
                Label("Draw with Finger", systemImage: "hand.draw")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(Capsule().fill(Theme.accentWash))
                    .contentShape(Capsule())
            }
            .fixedSize()
            .help("Draw with Finger is on: a finger writes. Tap to turn it off.")
            .accessibilityLabel("Draw with Finger")
            .accessibilityValue("On")
            .accessibilityHint("Turns it off")
            .accessibilityIdentifier("drawWithFingerOn")
        }
        #endif
    }

    // MARK: Questions, prayers and actions (idea 22, decision 81; Views/QuestionMarks.swift)

    /// Question, Prayer and Action: one tap, then a mark where it is (a tap, or a loop drawn round
    /// the writing; or the lasso's writing, marked at once and its words read). Side by side in a
    /// toolbar's row, one over the other in the sermon dock. A sermon toolbar takes them as they
    /// are, or `QuestionButton` itself.
    @ViewBuilder private func questionButton(label: Bool, vertical: Bool = false) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(QuestionPurpose.allCases, id: \.self) { purpose in
                QuestionButton(controller: controller, page: pageSize, label: label, purpose: purpose)
            }
        }
    }

    /// The page's size, in the format's units.
    private var pageSize: CGSize { CGSize(width: tools.width, height: tools.height) }

    /// Opens on a place on the page (a question opened from a list): it comes into view, a little
    /// below the top, once the canvas has loaded the drawing.
    private func showRegion(_ r: CGRect) {
        let v = controller.visible
        let w = v.width > 1 ? v.width : DrawingFormat.width, h = v.height > 1 ? v.height : 700
        controller.surface?.scroll(toPage: CGPoint(x: max(0, r.midX - w / 2), y: max(0, r.minY - h * 0.25)))
    }

    // MARK: Dim paper (idea 24)

    /// The page is dark now: Dim paper, or dark paper in Dark Mode (the paper menu's switch).
    private var paperIsDark: Bool { dimPaper || (darkPaper && scheme == .dark) }

    /// One tap from a bright page to a dark one and back, for a dim room. Turning it off in Dark
    /// Mode turns off Dark Paper in Dark Mode too, so the page is light, as the button shows.
    private func toggleDim() {
        if paperIsDark {
            setDim(false)
            if scheme == .dark { darkPaper = false }
        } else {
            setDim(true)
        }
    }

    private func setDim(_ on: Bool) {
        dimPaper = on
        if AppModel.keepsViewSettings { UserDefaults.standard.set(on, forKey: DrawingTools.dimPaperKey) }
    }

    /// A sermon toolbar can take it as it is.
    private func dimButton(label: Bool) -> some View {
        Button { toggleDim() } label: {
            Group {
                if label {
                    Label("Dim", systemImage: paperIsDark ? "moon.fill" : "moon").labelStyle(.titleAndIcon).padding(.horizontal, 8)
                } else {
                    Image(systemName: paperIsDark ? "moon.fill" : "moon").frame(width: 34)
                }
            }
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(paperIsDark ? Theme.accentWash : .clear))
            .contentShape(Rectangle())
        }
        .fixedSize()
        .help("Dim paper: a dark page for a dim room, on this \(Self.device) only. Your ink is saved as written; on dark paper it’s only shown lighter.")
        .accessibilityLabel("Dim paper")
        .accessibilityValue(paperIsDark ? "On" : "Off")
        .accessibilityIdentifier("dimPaper")
    }

    /// The toolbar's ⋯. Narrow: the paper, Zoom Window, the verse cards and Simple Sermon Tools
    /// too, which the narrow rows have no room for. Wide (`wide`): only what the wide row doesn't
    /// show itself, so nothing is there twice (lane ni-ink's review).
    private func moreMenu(wide: Bool) -> some View {
        Menu {
            Button("Clippings…") { showingClippings = true }.accessibilityIdentifier("clippings.drawingShelf")
            if !wide { paperChoices }
            // Named pen sets, on every device (StudySetups.swift).
            PenSetsMenu(tools: $tools)
            if !wide { VerseCardMenuItems(controller: controller) }  // Turn Pasted Verses into Cards (VerseCardViews.swift)
            #if os(iOS)
            if !wide {
                Divider()
                Toggle(isOn: Binding(get: { controller.zoomWindow }, set: { controller.zoomWindow = $0 })) {
                    Label("Zoom Window", systemImage: "rectangle.and.text.magnifyingglass")
                }
            }
            #endif
            Divider()
            // The page as it is now, saved or not, as a PDF or picture (HandwritingExportSheet.swift).
            Button { exportPage() } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                .disabled((controller.surface?.isEmpty ?? true) && (controller.surface?.texts().isEmpty ?? true))
            Button { helpOpen = true } label: { Label("Writing Tips", systemImage: "questionmark.circle") }
            // Lane C2: back to the simple sermon toolbar, on a sermon's capture page (the wide row
            // has its own button for it).
            if onCapturePage, !wide {
                Button { setSermonSimple(true) } label: { Label(simpleToolsName, systemImage: "rectangle.compress.vertical") }
            }
            Divider()
            Button(role: .destructive) { controller.surface?.clear() } label: { Label("Clear the Drawing", systemImage: "trash") }
        } label: {
            Image(systemName: controller.zoomWindow && !wide ? "ellipsis.circle.fill" : "ellipsis.circle")
                .font(.system(size: 19))
                .frame(width: 36, height: 34)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .fixedSize()
        .help(wide ? "Clippings, Pen Sets, Export, Writing Tips and Clear" : "Paper, Zoom Window, Clippings, Pen Sets, Export, Writing Tips and Clear")
        .accessibilityLabel(wide ? "More: Clippings, Pen Sets, Export, Writing Tips and Clear" : "More: paper (\(tools.paper)), Zoom Window, Clippings, Pen Sets, Export, Writing Tips and Clear")
        .accessibilityIdentifier("drawingMore")
        .popover(isPresented: $helpOpen) { tipsList }
    }

    /// What a screenshot of the lasso's selection is named after: the note's name.
    private var selectionTitle: String {
        if let journal { return journal.exportName }
        return model.editing.map { model.handwritingTitle($0.anchor, name: $0.titleText) } ?? "Handwriting"
    }

    /// The open box is a journal day's (lane journal): the one question the box's sermon-worded parts ask
    /// (`JournalBox` says what each shows then). Nil for a sermon's box, a note's or a board's.
    private var journal: JournalBox? { live.journal }

    /// The page as it is now (what's written since the last save too), under the note's name.
    private func exportPage() {
        let page = current
        guard !page.strokes.isEmpty || !page.texts.isEmpty || !page.shapes.isEmpty || !page.tapes.isEmpty else { return }
        let e = model.editing
        // A journal day's page is named for its day, "Journal 2026-12-02", never as a sermon's (lane journal).
        if let journal {
            exporting = HandwritingExport.Source(title: journal.exportName, subtitle: journal.exportSubtitle, drawings: [page])
            return
        }
        exporting = HandwritingExport.Source(
            title: e.map { model.handwritingTitle($0.anchor, name: $0.titleText) } ?? "Handwriting",
            subtitle: e.map { model.handwritingSubtitle($0.anchor, name: $0.titleText, written: $0.noteUID.flatMap { model.actions.note($0)?.createdAt } ?? .now) } ?? "",
            drawings: [page])
    }

    /// Precise or whole strokes, and GoodNotes' Erase Filter: everything, the pens only, or the
    /// highlighter only.
    private var eraserOptions: some View {
        HStack(spacing: 8) {
            Picker("Eraser", selection: $tools.eraserStyle) {
                Text("Precise").tag(DrawingTools.EraserStyle.precise)
                Text("Whole stroke").tag(DrawingTools.EraserStyle.stroke)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Menu {
                Picker("Erases", selection: $tools.eraseFilter) {
                    Label("Everything", systemImage: "square.stack").tag(DrawingTools.EraseFilter.everything)
                    Label("Pens Only", systemImage: "pencil.tip").tag(DrawingTools.EraseFilter.pens)
                    Label("Highlighter Only", systemImage: "highlighter").tag(DrawingTools.EraseFilter.highlighter)
                    Label("Tape Only", systemImage: "rectangle.on.rectangle.slash").tag(DrawingTools.EraseFilter.tape)
                }
                .pickerStyle(.inline)
            } label: {
                Label(Self.filterName(tools.eraseFilter), systemImage: "line.3.horizontal.decrease.circle")
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 6)
                    .frame(height: 30)
            }
            .menuStyle(.button)
            .fixedSize()
            .help("What the eraser takes")
            .accessibilityLabel("Erases: \(Self.filterName(tools.eraseFilter))")
            autoDeselectButton
        }
    }

    /// GoodNotes' Auto-deselect: once the eraser lifts, back to the tool before it (kept on this device).
    private var autoDeselectButton: some View {
        let back = tools.previous == .eraser || !Self.modes.contains(tools.previous) ? DrawingTools.Mode.ball : tools.previous
        return Button { tools.autoDeselect.toggle() } label: {
            Label("Auto-deselect", systemImage: "arrow.uturn.backward.circle")
                .labelStyle(.titleAndIcon).font(.callout)
                .padding(.horizontal, 8).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(tools.autoDeselect ? Theme.accentWash : Color.secondary.opacity(0.1)))
        }
        .fixedSize()
        .help("Auto-deselect: after each erase, back to the \(Self.shortTitle(back).lowercased())")
        .accessibilityLabel("Auto-deselect")
        .accessibilityValue(tools.autoDeselect ? "On" : "Off")
        .accessibilityAddTraits(tools.autoDeselect ? .isSelected : [])
        .accessibilityIdentifier("autoDeselect")
    }

    /// A tool's name in a few words (for Auto-deselect's help).
    static func shortTitle(_ mode: DrawingTools.Mode) -> String {
        switch mode {
        case .pen, .ball: "Pen"
        case .brush: "Brush pen"
        case .pencil: "Pencil"
        case .marker: "Highlighter"
        case .eraser: "Eraser"
        case .lasso: "Lasso"
        case .text: "Text tool"
        case .shapes: "Shapes tool"
        case .tape: "Tape tool"
        case .laser: "Laser pointer"
        }
    }

    static func filterName(_ filter: DrawingTools.EraseFilter) -> String {
        switch filter {
        case .everything: "Everything"
        case .pens: "Pens only"
        case .highlighter: "Highlighter only"
        case .tape: "Tape only"
        }
    }

    /// A loop or a rectangle; with strokes chosen, what can be done with them.
    private var lassoOptions: some View {
        HStack(spacing: 6) {
            Picker("Lasso", selection: $tools.lassoStyle) {
                Label("Freehand", systemImage: "lasso").tag(DrawingTools.LassoStyle.freehand)
                Label("Rectangle", systemImage: "rectangle.dashed").tag(DrawingTools.LassoStyle.rectangle)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .frame(width: 96)
            .help("Draw a loop, or drag a rectangle")
            includedInSelection
            if controller.selected > 0 {
                Button { editing = .recolor } label: { Image(systemName: "paintpalette").frame(width: 32, height: 30) }
                    .help("Colour").accessibilityLabel("Change the colour")
                    .popover(isPresented: showing(.recolor)) { recolorGrid.presentationCompactAdaptation(.popover) }
                selectionButton("camera.viewfinder", "Take Screenshot", .screenshot)
                // Question, Prayer and Action: what the lasso holds, marked, its words read (QuestionMarks.swift).
                flagButton(.question)
                flagButton(.prayer)
                flagButton(.action)
                selectionButton("plus.square.on.square", "Duplicate", .duplicate)
                // Narrow: Copy, Cut and Delete are the Object Menu's over the selection (and ⌘C, ⌘X,
                // Delete), so the row's Q/Prayer/Action keep room (W1-33, lane ni-ink).
                if boxWidth >= 860 {
                    selectionButton("doc.on.doc", "Copy", .copy)
                    selectionButton("scissors", "Cut", .cut)
                    selectionButton("trash", "Delete", .delete).foregroundStyle(.red)
                }
            } else {
                Text(tools.lassoStyle == .freehand ? "Draw round what to move" : "Drag across what to move")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            if controller.clipboardCount > 0 { selectionButton("doc.on.clipboard", "Paste", .paste) }
        }
    }

    /// GoodNotes' Included in Selection, named on the lasso's bar so what the lasso will take is in
    /// sight: "Everything", or the kinds it takes (lit then). The last kind on stays on.
    private var includedInSelection: some View {
        Menu {
            Section("Included in Selection") {
                ForEach(DrawingTools.LassoKind.allCases) { kind in
                    Toggle(isOn: Binding(get: { tools.lassoTakes(kind) }, set: { tools.setLasso(kind, takes: $0) })) {
                        Label(kind.title, systemImage: kind.symbol)
                    }
                }
            }
            if !tools.lassoTakesAll {
                Divider()
                Button { for kind in DrawingTools.LassoKind.allCases { tools.setLasso(kind, takes: true) } } label: {
                    Label("Everything", systemImage: "square.stack")
                }
            }
        } label: {
            Label(tools.lassoTakesSummary, systemImage: tools.lassoTakesAll ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.callout)
                .padding(.horizontal, 6)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(tools.lassoTakesAll ? Color.clear : Theme.accentWash))
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Included in Selection: what the lasso takes")
        .accessibilityLabel("Included in Selection: \(tools.lassoTakesSummary)")
        .accessibilityIdentifier("includedInSelection")
    }

    /// Marks what the lasso holds as a question, a prayer or an action, and reads its words for the lists.
    private func flagButton(_ purpose: QuestionPurpose) -> some View {
        Button { _ = controller.flagSelection(purpose, page: pageSize) } label: {
            Image(systemName: purpose.kind.symbol).foregroundStyle(purpose.kind.color).frame(width: 32, height: 30).contentShape(Rectangle())
        }
        .help("\(purpose.name): mark what the lasso holds as a \(purpose.noun); its words are read from the ink")
        .accessibilityLabel("Mark as \(purpose.name)")
        .accessibilityIdentifier("lasso" + purpose.name)
    }

    private func selectionButton(_ symbol: String, _ title: String, _ action: DrawingController.SelectionAction) -> some View {
        Button { controller.surface?.perform(action) } label: { Image(systemName: symbol).frame(width: 32, height: 30).contentShape(Rectangle()) }
            .help(title)
            .accessibilityLabel(title)
    }

    /// Recolouring what the lasso holds: the pen's and highlighter's presets, then every colour.
    private var recolorGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Colour").font(.headline)
            HStack(spacing: 6) {
                ForEach((tools.pen.colors + tools.marker.colors).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } },
                        id: \.self) { color in
                    Button { recolor(color) } label: { Swatch(color: color, size: 24).frame(width: 30, height: 30) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(DrawingTools.Palette.name(color))
                }
            }
            Divider()
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: DrawingTools.Palette.columns), spacing: 6) {
                ForEach(DrawingTools.Palette.colors, id: \.self) { color in
                    Button { recolor(color) } label: { Swatch(color: color, size: 24).frame(width: 30, height: 30) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(DrawingTools.Palette.name(color))
                }
            }
        }
        .padding(16)
        .frame(width: 10 * 36 + 32)
    }

    private func recolor(_ color: String) {
        controller.surface?.perform(.recolor(color))
        editing = nil
    }

    /// ⌘D, ⌘C, ⌘X and Delete for the lasso, from a keyboard on the iPad or the Mac: only while
    /// something is chosen and the note's words aren't being typed, so ⌘C on the chapter beside the
    /// box, or Delete in the note, still does what it says there. (⌘V is pasteKey's, with any tool.)
    @ViewBuilder private var selectionKeys: some View {
        if !typingNote, controller.selected > 0 {
            Group {
                Button("Duplicate") { controller.surface?.perform(.duplicate) }.keyboardShortcut(keysHere ? KeyboardShortcut("d", modifiers: .command) : nil)
                Button("Copy") { controller.surface?.perform(.copy) }.keyboardShortcut(keysHere ? KeyboardShortcut("c", modifiers: .command) : nil)
                Button("Cut") { controller.surface?.perform(.cut) }.keyboardShortcut(keysHere ? KeyboardShortcut("x", modifiers: .command) : nil)
                Button("Delete") { controller.surface?.perform(.delete) }.keyboardShortcut(keysHere ? KeyboardShortcut(.delete, modifiers: []) : nil)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    private var typingNote: Bool {
        #if os(iOS)
        typing
        #else
        false
        #endif
    }

    private var separator: some View { Divider().frame(height: 26) }

    /// A fixed height for the colours-and-sizes row, whatever it holds.
    static let optionsHeight: CGFloat = 36

    /// The tools in the toolbar and the squeeze palette: one pen, the ball pen (the fountain pen's
    /// `.pen` is never offered, DrawingTools.offered), the same on the Mac and the iPad.
    static var modes: [DrawingTools.Mode] { DrawingTools.offeredModes }

    /// GoodNotes: tap a pen that's in hand again for its settings (PenSettings.swift).
    private func toolButton(_ mode: DrawingTools.Mode, width: CGFloat = 44) -> some View {
        let chosen = tools.mode == mode
        let writes = DrawingTools.writingModes.contains(mode)
        return Button {
            if chosen, writes { editing = .penSettings } else { tools.select(mode) }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: Self.symbol(mode))
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                // Each pen shows its colour, as GoodNotes' toolbar does.
                let inkless = mode == .eraser || mode == .lasso || mode == .text || mode == .laser
                Capsule()
                    .fill(inkless ? Color.clear : Color(hex: DrawingFormat.shades(tools.presets(mode).currentColor).light))
                    .overlay(Capsule().stroke(inkless ? .clear : Color.primary.opacity(0.2), lineWidth: 0.5))
                    .frame(width: 18, height: 4)
            }
            .frame(width: width, height: 40)
            .background(RoundedRectangle(cornerRadius: 9).fill(chosen ? Theme.accentWash : .clear))
            .contentShape(Rectangle())
        }
        // The eraser says what it takes when that isn't everything (W1-33): seen with any tool chosen.
        .overlay(alignment: .topTrailing) {
            if mode == .eraser, tools.eraseFilter != .everything {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 11)).foregroundStyle(Theme.accent)
                    .offset(x: -2, y: 2)
                    .accessibilityHidden(true)
            }
        }
        .help(Self.title(mode) + (mode == .eraser && tools.eraseFilter != .everything ? " · Erases: \(Self.filterName(tools.eraseFilter))" : "")
              + (writes ? " · tap again for its settings" : ""))
        .accessibilityLabel(Self.title(mode))
        .accessibilityValue(mode == .eraser && tools.eraseFilter != .everything ? "Erases: \(Self.filterName(tools.eraseFilter))" : "")
        .accessibilityHint(chosen && writes ? "Tap again for this pen's settings" : "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .popover(isPresented: chosen && writes ? showing(.penSettings) : .constant(false)) {
            PenSettingsEditor(tools: $tools).presentationCompactAdaptation(.popover)
        }
    }

    static func symbol(_ mode: DrawingTools.Mode) -> String {
        switch mode {
        case .pen, .ball: "pencil.tip"
        case .brush: "paintbrush.pointed"
        case .pencil: "pencil"
        case .marker: "highlighter"
        case .eraser: "eraser"
        case .lasso: "lasso"
        case .text: "textformat"
        case .shapes: "square.on.circle"
        case .tape: "bandage"
        case .laser: "laser.burst"
        }
    }

    static func title(_ mode: DrawingTools.Mode) -> String {
        switch mode {
        case .pen, .ball: "Pen (an even line)"
        #if os(macOS)
        case .brush: "Brush pen (fuller as the mouse slows)"
        #else
        case .brush: "Brush pen (from a hairline to bold as you press)"
        #endif
        case .pencil: "Pencil (graphite that shades)"
        case .marker: "Highlighter"
        case .eraser: "Eraser"
        case .lasso: "Lasso (select to move, resize, turn or recolour)"
        case .text: "Text (tap the page for a text box)"
        case .shapes: "Shapes (draw one and it's made clean, or drag one out)"
        case .tape: "Tape (hide words to learn them; tap tape to see under it)"
        case .laser: "Laser pointer (shows, never saves)"
        }
    }

    // MARK: Colours

    private var colorPresets: some View { colorPresets(vertical: false) }

    /// The colours in a row, or in a column in the iPad's sermon dock.
    private func colorPresets(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            let colors = tools.presets.colors
            ForEach(Array(colors.enumerated()), id: \.offset) { i, color in
                let chosen = tools.presets.color == i
                Button {
                    if chosen { editing = .color(i) } else { tools.presets.color = i }
                } label: {
                    Swatch(color: color, chosen: chosen, size: 26)
                }
                .help(DrawingTools.Palette.name(color))
                .accessibilityLabel(DrawingTools.Palette.name(color))
                .accessibilityHint(chosen ? "Tap to change this colour" : "")
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .contextMenu {
                    Button("Change Colour…") { tools.presets.color = i; editing = .color(i) }
                    Button("Move Left") { tools.moveColor(at: i, by: -1) }.disabled(i == 0)
                    Button("Move Right") { tools.moveColor(at: i, by: 1) }.disabled(i == colors.count - 1)
                    Button("Remove", role: .destructive) { tools.removeColor(at: i) }.disabled(colors.count == 1)
                }
                .popover(isPresented: showing(.color(i))) { colorEditor(slot: i).presentationCompactAdaptation(.popover) }
            }
            if colors.count < DrawingTools.maxColors {
                Button { editing = .newColor } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .help("Add a colour")
                .accessibilityLabel("Add a colour")
                .popover(isPresented: showing(.newColor)) { colorEditor(slot: nil).presentationCompactAdaptation(.popover) }
            }
        }
    }

    /// The colour popover: the preset grid, recent colour-wheel picks, and the colour wheel itself
    /// (with its eyedropper and hex code). `slot` is nil when adding a colour.
    private func colorEditor(slot: Int?) -> some View {
        ColorPresetEditor(
            current: slot.map { tools.presets.colors[min($0, tools.presets.colors.count - 1)] },
            marker: tools.mode == .marker,
            recent: tools.recent,
            canRemove: slot != nil && tools.presets.colors.count > 1,
            choose: { color in
                if let slot { tools.setColor(color, at: slot) } else { tools.addColor(color) }
                editing = nil
            },
            wheel: { color in
                if let slot { tools.setColor(color, at: slot) }
                else if let customSlot { tools.setColor(color, at: customSlot) }
                else { tools.addColor(color); customSlot = tools.presets.colors.count - 1 }
                lastCustom = color
            },
            remove: { if let slot { tools.removeColor(at: slot) }; editing = nil },
            restore: { tools.restoreColors(); editing = nil })
    }

    // MARK: Thickness

    private var sizePresets: some View { sizePresets(vertical: false) }

    /// The thicknesses in a row, or in a column in the iPad's sermon dock.
    private func sizePresets(vertical: Bool) -> some View {
        let many = tools.presets.sizes.count > 3
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: many ? 2 : 4))
        return layout {
            ForEach(0..<tools.presets.sizes.count, id: \.self) { i in
                let size = tools.presets.sizes[i]
                let chosen = tools.presets.size == i
                Button {
                    if chosen { editing = .size(i) } else { tools.presets.size = i }
                } label: {
                    sizeDot(size, chosen: chosen, slot: i, width: many ? 28 : 34)
                }
                .help(Self.sizeName(i, of: tools.presets.sizes.count))
                .accessibilityLabel("\(Self.sizeName(i, of: tools.presets.sizes.count)), \(DrawingFormat.round1(size).formatted())" + Self.styleName(tools, slot: i))
                .accessibilityHint(chosen ? "Tap to change this thickness" : "")
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .popover(isPresented: showing(.size(i))) { sizeEditor(slot: i).presentationCompactAdaptation(.popover) }
            }
        }
    }

    /// Named from the thickest down: a pen's finer thicknesses come below Fine, Medium and Bold.
    static func sizeName(_ i: Int, of count: Int = 3) -> String {
        let names = ["Finest", "Extra Fine", "Fine", "Medium", "Bold"], at = names.count - count + i
        return names[min(max(0, at), names.count - 1)]
    }

    /// ", dashed" or ", dotted" for a pen's thickness preset that isn't solid.
    static func styleName(_ tools: DrawingTools, slot: Int) -> String {
        guard DrawingTools.styledModes.contains(tools.mode), tools.presets.styles.indices.contains(slot),
              tools.presets.styles[slot] != .solid else { return "" }
        return ", " + tools.presets.styles[slot].rawValue
    }

    /// A thickness preset: a dot as wide as its line (a ring for the eraser's circle); a dashed or
    /// dotted preset, a short line in its style (GoodNotes' stroke presets).
    private func sizeDot(_ size: Double, chosen: Bool, slot: Int? = nil, width: CGFloat = 34) -> some View {
        let eraser = tools.mode == .eraser
        let style = slot.map { tools.presets.styles.indices.contains($0) ? tools.presets.styles[$0] : .solid } ?? .solid
        let d = CGFloat(DrawingTools.dot(size, tools.mode))
        return Group {
            if style == .solid || !DrawingTools.styledModes.contains(tools.mode) {
                Circle()
                    .fill(eraser ? Color.clear : Color.primary)
                    .overlay(Circle().stroke(eraser ? Color.primary : .clear, lineWidth: 1.2))
                    .frame(width: d, height: d)
            } else {
                let w = min(d, 7)
                Path { p in p.move(to: CGPoint(x: w / 2, y: w / 2)); p.addLine(to: CGPoint(x: 26 - w / 2, y: w / 2)) }
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: w, lineCap: .round,
                                                              dash: style == .dotted ? [0, w * 1.9] : [w * 1.6, w * 1.7]))
                    .frame(width: 26, height: w)
            }
        }
        .frame(width: width, height: 34)
        .background(RoundedRectangle(cornerRadius: 8).fill(chosen ? Theme.accentWash : .clear))
        .contentShape(Rectangle())
    }

    private func sizeEditor(slot: Int) -> some View {
        SizePresetEditor(
            mode: tools.mode,
            color: tools.color,
            scale: controller.scale,
            size: Binding(get: { tools.presets.sizes[min(slot, tools.presets.sizes.count - 1)] },
                          set: { tools.setSize($0, at: slot) }),
            style: DrawingTools.styledModes.contains(tools.mode)
                ? Binding(get: { tools.presets.styles.indices.contains(slot) ? tools.presets.styles[slot] : .solid },
                          set: { tools.setStyle($0, at: slot) })
                : nil)
    }

    // MARK: Paper

    @ViewBuilder private var paperChoices: some View {
        Picker("Paper", selection: Binding(get: { DrawingFormat.ruling(tools.paper) }, set: { paper in
            // A zone's page keeps a zone paper ("zone-lined", …; lane study-board-zones), and isn't the
            // paper new drawings start on.
            if DrawingFormat.isZone(tools.paper) { tools.paper = DrawingFormat.zonePaper(ruling: paper); return }
            tools.paper = paper
            // New drawings start on the paper chosen last.
            if AppModel.keepsViewSettings { UserDefaults.standard.set(paper, forKey: DrawingTools.paperKey) }
        })) {
            Label("Plain", systemImage: "doc").tag("plain")
            Label("Lined", systemImage: "line.3.horizontal").tag("lined")
            Label("Grid", systemImage: "grid").tag("grid")
            Label("Dotted", systemImage: "circle.grid.3x3").tag("dotted")
        }
        .pickerStyle(.inline)
        Divider()
        Toggle("Dark Paper in Dark Mode", isOn: $darkPaper)
        Toggle("Dim Paper (Always Dark)", isOn: Binding(get: { dimPaper }, set: { setDim($0) }))
        Toggle("Draw and Hold for Shapes", isOn: $tools.snapShapes)
        PenGestureMenu(tools: $tools, controller: controller)
    }

    /// The paper's symbol, as its choice in the menu has it.
    private var paperSymbol: String {
        let paper = DrawingFormat.ruling(tools.paper)
        return paper == "grid" ? "grid" : paper == "lined" ? "line.3.horizontal" : paper == "dotted" ? "circle.grid.3x3" : "doc"
    }

    private var paperMenu: some View {
        Menu {
            paperChoices
        } label: {
            Label(DrawingFormat.ruling(tools.paper).capitalized, systemImage: paperSymbol)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 6)
                .frame(height: 30)
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityLabel("Paper: \(DrawingFormat.ruling(tools.paper))")
    }

    // MARK: Pasting words

    /// The system's Paste button, which reads what was copied without iOS asking leave each time:
    /// words go onto the page (a verse from the chapter with its reference).
    @ViewBuilder private func pasteButton(label: Bool) -> some View {
        let button = PasteButton(payloadType: String.self) { strings in
            guard let words = strings.first else { return }
            Task { @MainActor in controller.surface?.pasteText(words, at: nil) }
        }
        Group {
            if label { button.labelStyle(.titleAndIcon) } else { button.labelStyle(.iconOnly) }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .fixedSize()
        // The icon alone takes a set width. The system's button starts at no size and takes its
        // own a moment later, so in a ViewThatFits row each new copy first fitted the wider row,
        // then didn't: the simple sermon toolbar flipped between its named and unnamed rows for as
        // long as the box was open, and its buttons couldn't be tapped (iPad, 2026-10-06).
        .frame(width: label ? nil : 40, height: label ? nil : 30)
        .help("Paste the words you copied onto the page (a verse comes with its reference, and the note then links to it)")
        .accessibilityIdentifier("pasteOntoPage")
    }

    /// ⌘V with any tool: the lasso's copies if they're what was copied last, else the words on the
    /// pasteboard. Not while typing the note's words, which take their own paste.
    private func pasteFromKeyboard() {
        #if os(iOS)
        let board = UIPasteboard.general
        let newer = board.changeCount != DrawingController.clipboardChange || controller.clipboardCount == 0
        if newer, board.hasStrings, let words = board.string { return controller.surface?.pasteText(words, at: nil) ?? () }
        #else
        let board = NSPasteboard.general
        let newer = board.changeCount != DrawingController.clipboardChange || controller.clipboardCount == 0
        if newer, let words = board.string(forType: .string) { return controller.surface?.pasteText(words, at: nil) ?? () }
        #endif
        guard controller.clipboardCount > 0 else { return }
        tools.select(.lasso)
        controller.surface?.perform(.paste)
    }

    /// After a paste, however it came: the lasso holds the words so a drag puts them in place, and a
    /// line says what the note will link to.
    private func pasted(_ words: String) {
        if tools.mode != .lasso {
            toolBeforePaste = tools.mode
            tools.select(.lasso)
        }
        let own = model.editing.map { Daily.Passage(book: $0.anchor.book, chapter: $0.anchor.chapter, start: $0.anchor.start, end: $0.anchor.end) }
        let named = NoteMentions.passages(in: words, books: model.books.map { (name: $0.name, chapters: $0.chapters) }, own: own)
        // Add to note's verse (AppModel.addToHandwrittenPage), or words pasted.
        let done = controller.addingVerse ? "Added" : "Pasted"
        pastedNote = named.isEmpty
            ? "\(done). Drag it into place, then pick a pen to write."
            : "\(done) \(named.map(\.label).formatted()). Drag it into place; saving links the note to \(named.count == 1 ? "it" : "them")."
    }

    /// After Add Photo (PagePhotos.swift): as after a paste, the lasso holds them so a drag puts them
    /// in place, and Continue writing takes up the pen again.
    private func photosAdded(_ count: Int) {
        guard count > 0 else { return }
        if tools.mode != .lasso {
            toolBeforePaste = tools.mode
            tools.select(.lasso)
        }
        pastedNote = "Added \(count == 1 ? "a photo" : "\(count) photos"). Drag \(count == 1 ? "it" : "them") into place, then pick a pen to write."
    }

    /// What was pasted and what it links, with Continue writing (idea 72) while the lasso still
    /// holds it: the words stay where they are, and the pen in hand before the paste comes back.
    /// Only the button takes a touch.
    @ViewBuilder private var pastedBanner: some View {
        if let pastedNote {
            let offers = tools.mode == .lasso
            HStack(spacing: 10) {
                Text(pastedNote)
                    .font(.callout)
                    .multilineTextAlignment(offers ? .leading : .center)
                if offers { continueButton.hidden() }
            }
            .padding(.leading, 14)
            .padding(.trailing, offers ? 6 : 14)
            .padding(.vertical, 6)
            .frame(minHeight: 40)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.secondary.opacity(0.2)))
            .allowsHitTesting(false)
            .overlay(alignment: .trailing) { if offers { continueButton.padding(.trailing, 6) } }
            .padding(.top, 10)
            .padding(.horizontal, 16)
            .transition(.opacity)
            .task(id: pastedNote) {
                try? await Task.sleep(for: .seconds(12))
                withAnimation { self.pastedNote = nil }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// The pen to go back to after a paste: the one in hand before it, else the last writing tool.
    private var writingTool: DrawingTools.Mode {
        if let toolBeforePaste, toolBeforePaste != .lasso, toolBeforePaste != .text, toolBeforePaste != .eraser { return toolBeforePaste }
        return DrawingTools.writingModes.contains(tools.previous) && Self.modes.contains(tools.previous) ? tools.previous : .ball
    }

    private var continueButton: some View {
        Button { continueWriting() } label: {
            Label("Continue writing", systemImage: Self.symbol(writingTool))
                .font(.callout.weight(.semibold))
                .lineLimit(1)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .fixedSize()
        .help("Leave the pasted words where they are and write with the \(writingTool == .ball ? "pen" : Self.title(writingTool).lowercased())")
        .accessibilityIdentifier("continueWriting")
    }

    /// Lets go of the pasted words where they are and takes up the pen again.
    private func continueWriting() {
        controller.surface?.perform(.deselect)
        tools.select(writingTool)
        toolBeforePaste = nil
        withAnimation { pastedNote = nil }
    }

    // MARK: Tips (ideas 11, 15, 17, 69)

    /// Shows a tip once on this device (WritingTips), and only one of those that come unasked each
    /// time the box opens, so a sermon is interrupted at most once.
    private func offer(_ tip: WritingTip) {
        #if os(macOS)
        if tip == .pencil || tip == .zoomWindow { return }  // no Pencil, no Zoom Window
        #endif
        let tips = WritingTips.standard
        guard self.tip == nil, tips.shouldShow(tip, unaskedShown: unaskedShown) else { return }
        tips.markSeen(tip)
        if tip.unasked { unaskedShown = true }
        withAnimation(.easeOut(duration: 0.2)) { self.tip = tip }
    }

    /// The tip, at the foot of the page (in its middle for the Zoom Window, whose box is at the top
    /// of what shows and its strip below). Only its × takes a touch, so writing under it goes on as
    /// usual; it goes by itself after a while.
    @ViewBuilder private var tipBanner: some View {
        if let tip {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: tip.symbol).foregroundStyle(.tint)
                    Text(tip.words(pencil: controller.pencilSeen))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                .padding(.leading, 14)
                .padding(.trailing, 38)
                .frame(maxWidth: 520, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.25)))
                .allowsHitTesting(false)
                .overlay(alignment: .topTrailing) {
                    Button { withAnimation { self.tip = nil } } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
                            .frame(width: 34, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss the tip")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                if tip == .zoomWindow { Spacer(minLength: 0) }
            }
            .padding(.bottom, tip == .zoomWindow ? 120 : 0)
            .transition(.opacity)
            .task(id: tip) {
                try? await Task.sleep(for: .seconds(10))
                withAnimation(.easeOut(duration: 0.3)) { self.tip = nil }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// Writing Tips: every tip, whenever it's wanted (the footer may have no room for its hint).
    private var tipsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Writing Tips").font(.headline)
                ForEach(Self.helpTips) { tip in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: tip.symbol).foregroundStyle(.tint).frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tip.title).font(.subheadline.weight(.semibold))
                            Text(tip.words(pencil: controller.pencilSeen)).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text("Save puts the drawing in your study and keeps the box open; Save and close does the same and closes it. "
                     + "Until then a recovery copy is kept on this \(Self.device) as you write.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
        .frame(width: 360)
        .frame(maxHeight: 700)
        .presentationCompactAdaptation(.popover)
    }

    static var helpTips: [WritingTip] {
        #if os(macOS)
        [.pageGrows]
        #else
        WritingTip.allCases
        #endif
    }

    // MARK: Apple Pencil

    private func pencil(_ action: DrawingController.PencilAction) {
        editing = nil
        switch action {
        case .toggleEraser: tools.toggleEraser()
        case .previousTool: tools.switchToPrevious()
        case .showColors:
            if tools.mode == .eraser || tools.mode == .lasso {
                tools.select(tools.previous == .eraser || tools.previous == .lasso ? .pen : tools.previous)
            }
            editing = .color(tools.presets.color)
        case .showSizes: editing = .size(tools.presets.size)
        case .palette(let at):
            paletteAt = at
            palette = true
        }
    }

    /// A point to open the squeeze palette from: where the Pencil hovers, or the canvas's top middle.
    private var paletteAnchor: some View {
        GeometryReader { geo in
            let at = paletteAt ?? CGPoint(x: geo.size.width / 2, y: 24)
            // A clear point (not hit-testable, so writing goes on underneath) for the popover to point at.
            Color.clear
                .frame(width: 1, height: 1)
                .popover(isPresented: $palette) { squeezePalette.presentationCompactAdaptation(.popover) }
                .position(x: min(max(at.x, 1), max(geo.size.width - 1, 1)), y: min(max(at.y, 1), max(geo.size.height - 1, 1)))
        }
    }

    /// GoodNotes' squeeze palette: the tools, colours and thicknesses, beside the Pencil.
    private var squeezePalette: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Self.modes, id: \.self) { mode in
                    Button { tools.select(mode) } label: {
                        Image(systemName: Self.symbol(mode))
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 44, height: 36)
                            .background(RoundedRectangle(cornerRadius: 8).fill(tools.mode == mode ? Theme.accentWash : .clear))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Self.title(mode))
                }
            }
            if tools.mode != .eraser, tools.mode != .lasso {
                HStack(spacing: 6) {
                    ForEach(Array(tools.presets.colors.enumerated()), id: \.offset) { i, color in
                        Button { tools.presets.color = i } label: { Swatch(color: color, chosen: tools.presets.color == i, size: 26) }
                            .accessibilityLabel(DrawingTools.Palette.name(color))
                    }
                }
            }
            if tools.mode != .lasso { HStack(spacing: 4) {
                ForEach(0..<tools.presets.sizes.count, id: \.self) { i in
                    Button { tools.presets.size = i } label: {
                        sizeDot(tools.presets.sizes[i], chosen: tools.presets.size == i, slot: i)
                    }
                    .accessibilityLabel(Self.sizeName(i, of: tools.presets.sizes.count))
                }
            } }
        }
        .buttonStyle(.plain)
        .padding(14)
    }

    private func showing(_ e: Editing) -> Binding<Bool> {
        Binding(get: { editing == e }, set: { open in
            if open { editing = e } else if editing == e { editing = nil }
        })
    }

    // MARK: Header


    /// Above the tools: the verse the drawing is for, so you see what you're writing about, with
    /// where the ink is kept (and Save) beside it; then, on the iPad, the note's typed words.
    ///
    /// Each line is a row of its own, so more can go between them without moving the others: the
    /// sermon capture's passage field (idea 19) and its passage strip (idea 20) belong after
    /// `headerTitleRow`, as rows like it, before the typed words.
    @ViewBuilder private var header: some View {
        Group {
            if let open = model.editing {
                VStack(alignment: .leading, spacing: 6) {
                    if let sermon = SermonRecord.sermonUID(of: open.anchor.resource) {
                        // A sermon's page: the redesign's sermon header and tabs (at the end of this file).
                        sermonHeader(open, sermonUID: sermon)
                    } else {
                        headerTitleRow(open)
                        if let leaf = live.leafUID { LeafPagesMenu(leaf: leaf) }
                        #if os(iOS)
                        // Folded, the typed words are a chip on the row above.
                        if typedOpen, !pageOnly, live.boardUID == nil { typedWordsEditor }
                        #endif
                    }
                }
            } else {
                // No note open with it (a page recovered before its note came back): still a way out.
                HStack(spacing: 8) {
                    saveStatus.layoutPriority(1)
                    Spacer(minLength: 0)
                    if usesPalette { paletteButton }
                    closeButtons
                    pageOnlyButton
                }
                .frame(height: 34)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, slimSermonHead ? 0 : pageOnly ? 4 : 8)
        .padding(.bottom, slimSermonHead ? 0 : 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("box.head")
    }

    /// Opens or folds the typed words (the iPad's), kept on this device; opened by a tap, the
    /// keyboard comes up, and folding them saves what was typed.
    private func setTypedOpen(_ open: Bool, focus: Bool = true) {
        #if os(iOS)
        if !open { typedWords.folded(); typing = false }
        typedFocusOnOpen = open && focus
        #endif
        withAnimation(.easeOut(duration: 0.15)) { typedOpen = open }
    }

    /// Page only on or off: the keyboard put away first; the tool in hand stays as it is.
    private func setPageOnly(_ on: Bool) {
        #if os(iOS)
        if on { typedWords.folded(); typing = false }
        #endif
        if on, passageFocused { passageFocused = false }
        withAnimation(.easeOut(duration: 0.2)) {
            pageOnlyKept = on
            phoneSermonFold = false
        }
    }

    /// Page only, at the trailing end of the head (a sermon's page and a note's alike), a drop-down's
    /// chevron (step 3): the head folds to its slim line, the toolbar's rows go, the tools are in the
    /// palette and the page has the room; the same button opens it all again.
    private var pageOnlyButton: some View {
        Button { setPageOnly(!pageOnly) } label: {
            Label("Page only", systemImage: pageOnly ? "chevron.down" : "chevron.up")
                .labelStyle(HeadLabelStyle(iconOnly: compactHead))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, compactHead ? 9 : 10)
                .frame(height: 28)
                .background(Capsule().fill(pageOnly ? Theme.accentWash : Color.secondary.opacity(0.12)))
                .frame(minHeight: 34)
                .foregroundStyle(pageOnly ? Theme.accent : Theme.ink.opacity(0.8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(pageOnly ? "Open the head again: the passage, the tabs and the toolbar"
              : "Page only: fold the head to one line, for more of the page")
        .accessibilityLabel("Page only")
        .accessibilityValue(pageOnly ? "On" : "Off")
        .accessibilityAddTraits(pageOnly ? .isSelected : [])
        .accessibilityIdentifier("pageOnly")
    }

    /// The note's verse and words, the save status (and Save), and Show Bible where the chapter
    /// can't stand beside the box. (A sermon's page has the sermon's header instead: `sermonHeader`.)
    ///
    /// One row (decision 93): the verse, the typed words' chip (iPad), where the ink is, and Cancel
    /// and Save and close, which were the foot's. Where the box is narrow (beside the chapter) the
    /// two buttons take a second row. The box's given width decides, never what the row holds.
    private func headerTitleRow(_ open: AppModel.Editing) -> some View {
        // Page only's slim line is one row at every width (the typed words' chip folded away).
        if boxWidth >= 640 || pageOnly {
            return AnyView(HStack(spacing: 8) {
                reference(open)
                // A study board's page is no note: no typed words to keep (lane study-board-zones).
                if !pageOnly, live.boardUID == nil { typedChip }
                Spacer(minLength: 0)
                saveStatus.layoutPriority(1)
                if let showChapter { showBibleButton(showChapter) }
                if usesPalette { paletteButton }
                closeButtons
                pageOnlyButton
            }
            .frame(height: 34))
        }
        return AnyView(VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                reference(open)
                // A study board's page is no note: no typed words to keep (lane study-board-zones).
                if !pageOnly, live.boardUID == nil { typedChip }
                Spacer(minLength: 0)
                saveStatus.layoutPriority(1)
                if let showChapter { showBibleButton(showChapter) }
                pageOnlyButton
            }
            .frame(height: 34)
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                if usesPalette { paletteButton }
                closeButtons
            }
        })
    }

    /// The note's verse; its words too where the chapter isn't beside the box to read them in.
    private func reference(_ open: AppModel.Editing) -> some View {
        HStack(spacing: 6) {
            KindIcon(kind: .handwriting, size: 13)
            // A board's zone by its name (StudyBoards.placeName), not its leaf's "Matthew 8:0".
            Text(model.writingHeading(open)).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.handwriting.color)
                .lineLimit(1).fixedSize()
            if quotesVerse {
                Text(Quotation.marked(open.anchor.quote)).font(.reading(13).italic()).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("For your note on \(model.writingHeading(open))")
        .accessibilityIdentifier("drawingReference")
    }

    /// The verse's words in the head: on the Mac, and on the iPad when the chapter isn't beside the box.
    private var quotesVerse: Bool {
        #if os(iOS)
        showChapter != nil
        #else
        true
        #endif
    }

    /// The typed words, folded to a chip with their first words (iPad); a tap opens them under the row.
    @ViewBuilder private var typedChip: some View {
        #if os(iOS)
        let empty = typedPreview == Self.typedPlaceholder
        Button { setTypedOpen(!typedOpen) } label: {
            HStack(spacing: 5) {
                Image(systemName: typedOpen ? "chevron.down" : "character.cursor.ibeam")
                    .font(.caption2.weight(.bold))
                Text(typedOpen || empty ? "Typed words" : typedPreview).font(.caption.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(typedOpen ? Theme.accent : Theme.ink.opacity(0.75))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(typedOpen ? Theme.accentWash : Color.secondary.opacity(0.12)))
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 220, alignment: .leading)
        .fixedSize(horizontal: empty || typedOpen, vertical: false)
        .accessibilityLabel(typedOpen ? "Typed words, open" : "Typed words: \(typedPreview)")
        .accessibilityHint(typedOpen ? "Folds the typed words away" : "Opens the note’s typed words to type or paste into")
        .accessibilityIdentifier("typedWords")
        #endif
    }

    /// Done (lane S2 step 2): the page is saved into its note by itself as it's written, and as the
    /// box closes, so one button closes it (Close when there's nothing new; Put in note for a draft
    /// or a note with versions to choose between, which then waits for its own Accept or choice).
    /// Discarding what's new since the last save is in the save status's popover.
    private var closeButtons: some View { doneButton }

    /// In its own scope (lane w1-ink, `BoxStrokeScope`): its label and `.id` follow each stroke without the box's body.
    private var doneButton: some View {
        BoxStrokeScope { doneButtonNow }
    }

    private var doneButtonNow: some View {
        Button(doneTitle) { finishBox() }
            .buttonStyle(.borderedProminent)
            .disabled(!controller.loaded)
            #if os(iOS)
            .keyboardShortcut(model.wordStudyPopup?.ownsEscape == true || inTab ? nil : .cancelAction)
            #else
            // The Mac box is an attached sheet: the popup's monitor defers to it. A tab isn't (a sermon's
            // or a leaf's): Esc in another tile isn't Done.
            .keyboardShortcut(inTab ? nil : .cancelAction)
            #endif
            .id(controller.changes)
            .fixedSize()
            .help("Close the box, the page saved in its note")
            .accessibilityIdentifier("saveAndClose")
    }

    private var doneTitle: String {
        // A sermon page's Done is never "Close" (w1-launch-sermon, S12): finishBox still closes a blank page unsaved.
        if closesOnly, live.sermonUID == nil { return "Close" }
        return model.drawingWaits != nil ? "Put in note" : "Done"
    }

    /// Done only closes the box, saving nothing (finishBox's own cases): a page blank as it opened,
    /// or a page from the note with nothing new. A new page that isn't blank is always saved, even
    /// unchanged since it opened, so it never reads Close.
    /// What's shown only (lane w1-ink): from the last comparison (`shownInkToKeep`), never a read of the page.
    /// finishBox decides by what's on the page.
    private var closesOnly: Bool {
        if shownEmptyLeafEdit { return false }
        return pageBlank ? !(live.replacing != nil && shownInkToKeep) : (live.replacing != nil && !shownInkToKeep)
    }

    /// Zoomed in or out: the percentage on the page's corner, a tap back to the page's width.
    @ViewBuilder private var zoomPill: some View {
        if abs(controller.zoom - 1) > 0.005 {
            let percent = Int((controller.zoom * 100).rounded())
            Button { controller.surface?.zoom(to: 1) } label: {
                Text("\(percent)%").font(.caption.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, surroundInset + 10)
            .padding(.bottom, surroundInset + 10)
            .help("Fit the page to the width (⌘0)")
            .accessibilityLabel("Zoomed to \(percent) percent. Fit the page to the width")
        }
    }

    /// Add room on any side, from the tools (the foot's arrows, decision 93).
    private var roomMenu: some View {
        Menu {
            ForEach([DrawingFormat.Side.top, .bottom, .left, .right], id: \.self) { side in
                Button { addRoom(side) } label: {
                    Label("Add Room \((Self.roomName[side] ?? "").capitalized)", systemImage: Self.roomSymbol[side] ?? "plus")
                }
                .disabled(!canAddRoom(side))
                // On a study board's zone, why a side can't take room (lane study-board-zones).
                if let reason = boardRoomRefusal(side) { Text(reason) }
            }
        } label: {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 16))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add room to the page: above, below, on the left or on the right")
        .accessibilityLabel("Add room to the page")
        .accessibilityIdentifier("addRoom")
    }

    /// No room for the chapter beside the box: it slides in over it (ChapterOver).
    private func showBibleButton(_ show: @escaping () -> Void) -> some View {
        Button { show() } label: {
            Label("Show Bible", systemImage: "book").labelStyle(HeadLabelStyle(iconOnly: compactHead))
                .font(.caption.weight(.semibold)).lineLimit(1)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Show Bible")
        .controlSize(.small)
        .fixedSize()
        .layoutPriority(1)
        .help("Show the chapter over the drawing; Back to writing puts it away")
    }

    // MARK: Saving (ideas 12, 13, 14, 68: "did that save?")

    static var device: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    private var saveSummary: DrawingSaveState.Summary? {
        var state = controller.saving
        state.waits = model.drawingWaits
        return state.summary(writing: controller.writing || shownEmptyLeafEdit, empty: pageBlank && !shownEmptyLeafEdit, device: Self.device)
    }

    /// The page differs from what's in the study and Save can put it there.
    private var canSave: Bool {
        model.drawingWaits == nil && (!pageBlank || emptyLeafEdit) && (emptyLeafEdit || controller.writing || !controller.saving.inStudy)
    }

    /// Where the ink is: a recovery copy on this device, or saved in the study (and when), or a
    /// failure, which stays until a later copy or Save works. A tap says it in full. Save beside it
    /// puts the drawing into the note and keeps the box open.
    /// In its own scope (lane w1-ink): it follows each stroke's "writing" without the box's body.
    private var saveStatus: some View {
        BoxStrokeScope { saveStatusNow }
    }

    @ViewBuilder private var saveStatusNow: some View {
        if let s = saveSummary {
            HStack(spacing: 6) {
                Button { statusOpen = true } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(s.short, systemImage: s.symbol).labelStyle(.titleAndIcon).fixedSize()
                        Image(systemName: s.symbol)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Self.toneColor(s.tone))
                    .lineLimit(1)
                    .padding(.horizontal, 2)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $statusOpen) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(s.short, systemImage: s.symbol).font(.headline).foregroundStyle(Self.toneColor(s.tone))
                        Text(s.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                        // What Cancel did (lane S2 step 2): close without what's new since the last save.
                        if shownInkToKeep {
                            Button(role: .destructive) {
                                statusOpen = false
                                confirmCancel = true
                            } label: {
                                Label(controller.saving.savedAt.map { "Discard Changes Since \(DrawingSaveState.clock($0))" } ?? "Discard This Page",
                                      systemImage: "arrow.uturn.backward")
                            }
                            .accessibilityIdentifier("discardDrawingChanges")
                        }
                    }
                    .padding(16)
                    .frame(width: 320, alignment: .leading)
                    .presentationCompactAdaptation(.popover)
                }
                .help(s.detail)
                .accessibilityLabel(s.detail)
                .accessibilityIdentifier("drawingSaveStatus")
                // No Save button since lane S2 step 2: the page saves itself (⌘S still saves at once).
            }
        }
    }

    static func toneColor(_ tone: DrawingSaveState.Tone) -> Color {
        switch tone {
        case .quiet: Theme.muted
        // Saved: his writing's green (ContentKind), as the board's "✓ Saved".
        case .good: ContentKind.note.color
        case .waiting: ContentKind.today.color
        case .bad: .red
        }
    }

    /// ⌘S, from a keyboard on the iPad or the Mac: Save, not while typing.
    @ViewBuilder private var saveKey: some View {
        Button("Save") { if canSave { saveNow() } }
            .keyboardShortcut(keysHere ? KeyboardShortcut("s", modifiers: .command) : nil)
            .disabled(typingNote || controller.typing)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    /// The request as the model has it now: Save changes what it replaces (keeping its id), and
    /// this view's copy can be a render behind (the Mac's sheet), so saving reads the model's.
    private var live: AppModel.DrawingRequest {
        _ = model.drawingSaves
        if let now = model.drawing, now.id == opened.id { return now }
        if let saved = controller.savedRequest, saved.id == opened.id { return saved }  // closed or parked a moment ago
        return opened
    }

    /// This box's request is the one open. A tab's box stays built for a moment after its page parks:
    /// nothing it saves late may land on the page open now.
    private var isOpen: Bool { model.drawing?.id == request.id }
    /// The box is in a tab of its own (a sermon's or a leaf's), not the sheet or the pane beside the app.
    private var inTab: Bool { live.sermonUID != nil || live.leafTab != nil }

    /// Save (idea 13): the drawing into the note and the note saved, the box left open on it.
    /// Nothing new since the last Save makes nothing (no revision for nothing).
    @discardableResult
    private func saveNow(byItself: Bool = false) -> Bool {
        // A canvas not yet loaded reads empty: saved, it would take every stroke off the page.
        guard controller.loaded else { return false }
        guard model.drawingWaits == nil, controller.surface != nil, !pageBlank || emptyLeafEdit else { return false }
        if controller.saving.inStudy, !hasInkToKeep {
            controller.changesChecked = controller.changes
            autosave.nothingToSave()
            return true
        }
        let data = current, started = Date.now
        // Automatic page saves belong to the typed editing session even after a stroke has
        // hidden its keyboard. An explicit Save with no typing focus still tidies the words.
        // A box still built after its page parked saves nothing onto the page open now (lane leaf-tabs).
        guard isOpen else { return false }
        if model.keepDrawing(data, keepingTyped: typedWords.keepingTyped(focused: typingNote, automatically: byItself)) {
            controller.saved(data)
            clock.wrote(startedAt: .now)
            autosave.saved(startedAt: started)
            DrawingCheckpoint.clear(in: Store.folder, slot: model.slot)
            return true
        } else {
            checkpointNow()
            controller.saving.problem = .save(model.problem)
            autosave.failed()
            return false
        }
    }

    /// Debug builds: `WOL_AUTOSAVE_SCALE` shortens the autosave clock's waits for UI tests (0.01
    /// makes two minutes 1.2 seconds); 1 otherwise.
    static var autosaveScale: Double {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["WOL_AUTOSAVE_SCALE"].flatMap(Double.init), s > 0 { return s }
        #endif
        return 1
    }

    /// Lane S2 step 2: the page saved into its note by itself, when it still belongs to this box (this
    /// request, the box open) and there's nothing to decide first: never for a draft from Claude or a
    /// note with versions to choose between (another version arriving meanwhile stops it,
    /// AppModel.noticeOtherVersions), never a blank page, and only when the page differs from what's
    /// in the study. It says nothing when it works (the status says Saved); a failure shows in the
    /// status, keeps the recovery copy and pauses it until a save by hand works.
    private func autosaveNow() {
        guard model.drawing?.id == request.id, controller.surface != nil else { return autosave.nothingToSave() }
        model.noticeOtherVersions()
        guard model.drawingWaits == nil, !pageBlank || emptyLeafEdit, hasInkToKeep else { return autosave.nothingToSave() }
        let (message, problem) = (model.message, model.problem)
        saveNow(byItself: true)
        model.message = message
        model.problem = problem
    }

    /// Going to the background: the page into its note (the recovery copy was written a moment
    /// before), inside a background task so iPadOS lets it finish.
    private func saveInBackground() {
        // Leaf pages already saved by `saveLeafAtLift()` with no newer changes need not rescan the page.
        if live.leafUID != nil, controller.leafUnsavedSince == nil, controller.changes == controller.changesChecked { return }
        #if os(iOS)
        let task = UIApplication.shared.beginBackgroundTask(withName: "Save the page in its note")
        defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
        #endif
        autosaveNow()
    }

    /// Done (lane S2 step 2): the page goes into its note as it closes, so this is the one way out.
    /// By what's on the page, never by the counters (they lag behind a first stroke on a saved
    /// drawing): a page that's blank closes (asking first when the eraser emptied a saved page); a
    /// page that's what's in the study closes; otherwise it's saved, and closes once that works. A
    /// failed save offers a new note on the same words.
    private func finishBox() {
        // Only the open request's own box finishes it (lane leaf-tabs): one still built after its page parked doesn't.
        guard isOpen else { return }
        defer { if model.drawing == nil { model.openQueuedNoPassage(); model.openQueuedSermonScroll(); model.openQueuedSermonBox() } }
        // A canvas not yet loaded reads empty: saved, it would take every stroke off the page.
        guard controller.loaded else { return }
        // Capture the canvas snapshot once so Done doesn't re-export PKDrawing 3×.
        let snapshot = current
        // A sermon's page read and not written on: no piece, so it doesn't become the page last written in.
        if live.sermonUID != nil, !live.hasUnsavedRecovery, !live.leafBaseline.isEmpty, !controller.modified(snapshot, from: live.initial) {
            model.closeSavedDrawing("Drawing unchanged")
            return
        }
        let changesAt = controller.changes
        let differs = controller.modified(snapshot, from: live.initial)
        controller.checkedInk(differs, at: changesAt)
        let inkToKeep = live.hasUnsavedRecovery || differs
        if pageBlank, !emptyLeafEdit {
            if live.replacing != nil, inkToKeep { confirmEmptied = true } else { model.closeDrawingBox() }
            return
        }
        if live.replacing != nil, !inkToKeep {
            model.closeSavedDrawing(controller.saving.savedAt == nil ? "Drawing unchanged" : "Drawing saved")
            return
        }
        if model.finishDrawing(snapshot) {
            autosave.saved(startedAt: .now)
        } else {
            checkpointNow()
            controller.saving.problem = .save(model.problem)
            autosave.failed()
            // A sermon's page has no note to save it in instead: it stays open, with its recovery copy.
            if model.drawingWaits == nil, live.sermonUID == nil { confirmFailed = true }
        }
    }

    /// The eraser emptied a saved page, and Done was asked to take it out of the note: a new revision
    /// of the note without the page's link (the earlier ones keep it; nothing is deleted).
    private func takePageOut() {
        guard isOpen else { return }
        guard let uid = live.replacing else { return model.closeDrawingBox() }
        // A draft from Claude or a note with versions to choose between: only the link comes out of
        // the words; saving waits for Accept or the choice, as always.
        if model.drawingWaits != nil {
            model.removeDrawing(uid)
            model.finishDrawingRecovery(live) // Explicitly confirmed removal of this empty page.
            model.drawing = nil
            return
        }
        let rest = DrawingFormat.removing(uid, from: model.editing?.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty, let note = model.editing?.noteUID {
            // A note that held only this page: to Trash, where it can be restored (no empty note).
            model.finishDrawingRecovery(live)
            model.drawing = nil
            model.trash(note)
            return
        }
        model.removeDrawing(uid)
        model.save()
        if model.editing.map({ $0.body == $0.original }) == true { model.closeSavedDrawing("The page was taken out of the note", discardingRecovery: true) }
    }

    /// The save failed (the note went to Trash elsewhere, the page it replaced is gone from it…): the
    /// page as a new note on the same words (AppModel.saveDrawingAsNewNote); if that fails too, the
    /// recovery copy stays and the box stays open.
    private func saveAsNewNote() {
        guard isOpen else { return }
        let started = Date.now
        if model.saveDrawingAsNewNote(current) {  // the controller's baseline too (controller.saved)
            clock.wrote(startedAt: .now)
            autosave.saved(startedAt: started)
            DrawingCheckpoint.clear(in: Store.folder, slot: model.slot)
        } else {
            checkpointNow()
            controller.saving.problem = .save(model.problem)
        }
    }

    private var discardQuestion: String {
        if let at = controller.saving.savedAt { return "Discard what you wrote since \(DrawingSaveState.clock(at))?" }
        return live.initial == nil ? "Discard this drawing?" : "Discard your changes to this drawing?"
    }

    /// Nothing on the page but what a new one opened with: no ink at all, or a sermon template's
    /// printed headings untouched (lane H, decision 60), which aren't writing to save or lose.
    /// Read in the view's body as the Pencil writes, so nothing is converted: a template prints
    /// no strokes, and only its few text boxes, the paper and the page's size are compared.
    private var pageBlank: Bool {
        guard let surface = controller.surface else { return true }
        if surface.isEmpty { return true }
        guard live.replacing == nil, let initial = live.initial, initial.strokes.isEmpty, !surface.hasStrokes,
              !controller.questionsChanged,
              initial.width == tools.width, initial.height == tools.height, initial.paper == tools.paper else { return false }
        return surface.texts() == (controller.baselineTexts ?? initial.texts)
    }

    #if os(iOS)
    @FocusState private var typing: Bool
    /// The note's typed words: one line ("Typed words" and their first line) until it's tapped
    /// (idea 25), so the page has the room while writing by hand; tapped, the words open to type or
    /// paste into, and tapping the line again folds them away (saving them). Never folded by
    /// writing on the page: the page moving under the Pencil would be worse than the room.
    private var noteWords: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { setTypedOpen(!typedOpen) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(typedOpen ? 90 : 0))
                        .frame(width: 12)
                    Text("Typed words").font(.caption.weight(.semibold))
                    if !typedOpen {
                        Text(typedPreview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(typedOpen ? "Typed words, open" : "Typed words: \(typedPreview)")
            .accessibilityHint(typedOpen ? "Folds the typed words away" : "Opens the note’s typed words to type or paste into")
            .accessibilityIdentifier("typedWords")
            if typedOpen { typedWordsEditor }
        }
    }

    /// The first line of the typed words (drawings left out), or what the line is for.
    private var typedPreview: String {
        let lines = model.editorText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.first { !$0.isEmpty && !$0.hasPrefix("[✎") } ?? Self.typedPlaceholder
    }

    static let typedPlaceholder = "Type or paste into the note"

    /// A text box, not a growing TextField: pasting into SwiftUI's vertical TextField made iOS ask
    /// "Words of Life would like to paste from Words of Life" every time (simulator, 2026-10-05),
    /// while the note editor's TextEditor pastes straight in.
    private var typedWordsEditor: some View {
        TextEditor(text: Binding(get: { model.editorText }, set: { words in
            model.editorText = words
            typedWords.changed()
        }))
            .font(.callout)
            .scrollContentBackground(.hidden)
            .focused($typing)
            .frame(height: 76)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(alignment: .topLeading) {
                if model.editorText.isEmpty {
                    Text("Type or paste into the note").font(.callout).foregroundStyle(.tertiary)
                        .padding(.horizontal, 11).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
            .onChange(of: typing) { _, now in if !now { saveTypedWords() } }
            // The iPad keyboard's hide key leaves the box in use, so its hiding saves too, and so
            // does closing the box (Cancel keeps the words; it discards only the drawing).
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                if typing { saveTypedWords() }
            }
            .onDisappear { saveTypedWords() }
            // Opened by a tap on its line: the keyboard comes up to type.
            .task { if typedFocusOnOpen { typedFocusOnOpen = false; try? await Task.sleep(for: .seconds(0.15)); typing = true } }
            .accessibilityLabel("The note’s words")
    }

    /// Typed or pasted words are saved once you're back at the drawing (the keyboard hidden, or the
    /// Pencil on the page), so a pasted verse links the note at once (NoteMentions reads saved
    /// words); a draft from Claude, or a note with versions to choose between, waits for its own
    /// Accept or Save, as Add to note does. The words stay as typed, a space or Return at their
    /// end included, since the cursor may still be there (AppModel.save(keepingTyped:)).
    private func saveTypedWords() {
        guard typedWords.changedHere, let e = model.editing, e.body != e.original, e.draftUID == nil, e.otherHeads.isEmpty,
              !e.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        typedWords.saved()
        model.save(keepingTyped: true)
    }
    #endif

    // MARK: Footer

    /// The drawing as it is now.
    private var current: DrawingData {
        controller.surface?.drawing(width: tools.width, height: tools.height, paper: tools.paper)
            ?? DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: [])
    }

    /// Ink not yet in the study: different from what the box opened with, or reopened from a
    /// checkpoint after the app stopped.
    /// For actions only (lane w1-ink: a source guard keeps it out of what the body reaches): it reads and compares the
    /// whole page, and records what it found for what's shown.
    private var hasInkToKeep: Bool {
        live.hasUnsavedRecovery || pageDiffers()
    }

    /// The whole page compared with what the study holds, now, and the answer kept for what's shown.
    private func pageDiffers() -> Bool {
        let changesAt = controller.changes
        let differs = controller.modified(current, from: live.initial)
        controller.checkedInk(differs, at: changesAt)
        return differs
    }

    /// The same for what's shown (Done or Close, the save status): the last comparison, or "writing" once the
    /// page has changed since. Never reads the page (`DrawingController.shownInkDiffers`).
    private var shownInkToKeep: Bool {
        live.hasUnsavedRecovery || controller.shownInkDiffers(width: tools.width, height: tools.height, paper: tools.paper, initial: live.initial)
    }

    /// An erase-all edit is a leaf delta, even while a lift's save is pending or has failed.
    /// It must reach the same checked save as nonempty writing before Done can clear recovery.
    private var emptyLeafEdit: Bool { live.leafUID != nil && pageBlank && hasInkToKeep }
    private var shownEmptyLeafEdit: Bool { live.leafUID != nil && pageBlank && shownInkToKeep }

    /// Keeps the recovery copy (DrawingCheckpoint) of what the page holds, or lets it go when the
    /// page is what's in the study. The strokes are converted, compared and encoded off the main
    /// thread, since this runs while the Pencil writes; the file is written on it, in order, and
    /// only if no Save or close came meanwhile and no newer copy is already written.
    /// How long writing has paused before a leaf's page is saved.
    static var leafSavePause: Double { 1.5 }
    static var leafSaveMost: Double { 5 }

    /// What's on a leaf's canvas into the study now: a window closing, the Mac quitting. Nothing for
    /// a canvas not loaded (it reads empty) or a canvas that has nothing new.
    private func keepLeafPageNow() {
        guard live.leafUID != nil, controller.loaded, controller.surface != nil, !controller.lassoMoving, model.historyIsNow else { return }
        let data = current
        guard controller.modified(data, from: live.initial) else { return }
        if model.keepLeafDrawing(data, close: false, for: request.id) { controller.saved(data); controller.leafUnsavedSince = nil }
    }

    /// The same immutable leaf delta on each lift; conversion runs from a value snapshot. Whether the
    /// page differs from the study is decided there too: converting it here first, to decide, and
    /// then again on the worker held the next word behind two conversions of the whole page (lane
    /// speed-audit; `PencilConversion.LoadedStrokes` then remembers each stroke's conversion).
    private func saveLeafAtLift() async {
        guard let surface = controller.surface, controller.loaded else { return }
        let generation = controller.generation, changes = controller.changes, id = live.id
        let make = surface.strokeSnapshot(), texts = surface.texts(), shapes = surface.shapes(), tapes = surface.tapes()
        let width = tools.width, height = tools.height, paper = tools.paper
        let initial = live.initial, questionsChanged = controller.questionsChanged
        let (baseline, baselineTexts) = (controller.baseline, controller.baselineTexts)
        let (baselineShapes, baselineTapes) = (controller.baselineShapes, controller.baselineTapes)
        let data = await Task.detached(priority: .userInitiated) { () -> DrawingData? in
            let made = DrawingData(width: width, height: height, paper: paper, strokes: make(), texts: texts, shapes: shapes, tapes: tapes)
            let differs = questionsChanged || DrawingController.modified(made, from: initial, baseline: baseline, baselineTexts: baselineTexts,
                                                                           baselineShapes: baselineShapes, baselineTapes: baselineTapes)
            return differs ? made : nil
        }.value
        guard !Task.isCancelled, live.id == id, controller.generation == generation, controller.changes == changes else { return }
        // Lane w1-ink: what this comparison found is what's shown (Done or Close) until the page changes again.
        guard let data else { return controller.checkedInk(false, at: changes) }
        if model.keepLeafDrawing(data, close: false, for: request.id) {
            controller.saved(data); controller.leafUnsavedSince = nil
            DrawingCheckpoint.clear(in: Store.folder, slot: model.slot)
        }
    }

    private func checkpoint() async {
        guard let e = model.editing, let surface = controller.surface else { return clock.wrote(startedAt: .now) }
        let started = Date.now
        controller.copiesBegun += 1
        let seq = controller.copiesBegun, generation = controller.generation, changesAt = controller.changes
        // Reserve the per-slot generation at snapshot capture time (before encoding off-main) so if an
        // older snapshot finishes encoding after a newer one starts, it can never invalidate or overwrite it.
        let folder = Store.folder, slot = model.slot
        let slotGen = DrawingCheckpoint.beginSlotGeneration(in: folder, slot: slot)
        let make = surface.strokeSnapshot(), texts = surface.texts(), shapes = surface.shapes(), tapes = surface.tapes()
        let (width, height, paper) = (tools.width, tools.height, tools.paper)
        let (initial, replacing) = (live.initial, live.replacing)
        let (baseline, baselineTexts) = (controller.baseline, controller.baselineTexts)
        let (baselineShapes, baselineTapes) = (controller.baselineShapes, controller.baselineTapes)
        let reopened = live.hasUnsavedRecovery
        let (questions, questionsChanged) = (controller.questions, controller.questionsChanged)
        let questionsBaseline = controller.questionsBaseline, needingComparison = controller.questionsNeedingComparison.sorted()
        let leafNoteUID = live.leafNoteUID, leafUID = live.leafUID, pageUID = live.pageUID, baselineElements = live.leafBaseline
        let legacyOnly = live.legacyOnly  // read here, not on the worker: a save sets the request meanwhile
        let leafReplacements = controller.leafReplacements
        let leafSnapshot = live.leafUID == nil ? nil : controller.leafHistory.recovery
        let made = await Task.detached(priority: .utility) { () -> Result<Data?, Error> in
            let drawing = DrawingData(width: width, height: height, paper: paper, strokes: make(), texts: texts, shapes: shapes, tapes: tapes)
            guard reopened || questionsChanged
                    || DrawingController.modified(drawing, from: initial, baseline: baseline, baselineTexts: baselineTexts,
                                                  baselineShapes: baselineShapes, baselineTapes: baselineTapes) else {
                return .success(nil)
            }
            return Result<Data?, Error> {
                try DrawingCheckpoint(editing: e, replacing: replacing, drawing: drawing, savedAt: started, questions: questions,
                                      questionsBaseline: questionsBaseline, questionsNeedingComparison: needingComparison, leafNoteUID: leafNoteUID, leafUID: leafUID, pageUID: pageUID,
                                      leafBaseline: WritingElement.encode(baselineElements), leafReplacements: leafReplacements, leafCanvasSnapshot: leafSnapshot, legacyOnly: legacyOnly).encoded()
            }
        }.value
        // Not a copy of a new note that was saved while it was being made: it would name no note,
        // and reopen the ink on another after a crash (the task makes a new one for the saved note).
        guard generation == controller.generation, seq > controller.copyWritten, model.editing?.id == e.id else {
            return clock.wrote(startedAt: started)
        }
        // Write or clear the checkpoint file off the main actor using the slot generation reserved at
        // snapshot capture, so stalled encodes/writes cannot overwrite newer snapshots or cleared files.
        let persisted: Result<(committed: Bool, data: Data?), Error> = await Task.detached(priority: .utility) {
            Result {
                if let data = try made.get() {
                    let ok = try DrawingCheckpoint.write(data, in: folder, slot: slot, expectedGeneration: slotGen)
                    return (ok, data)
                } else {
                    let ok = DrawingCheckpoint.clear(in: folder, slot: slot, expectedGeneration: slotGen)
                    return (ok, nil)
                }
            }
        }.value
        guard generation == controller.generation, seq > controller.copyWritten, model.editing?.id == e.id else {
            return clock.wrote(startedAt: started)
        }
        recordWritten(persisted, folder: folder, slot: slot, slotGen: slotGen, seq: seq, changesAt: changesAt, started: started)
    }

    private func recordWritten(_ result: Result<(committed: Bool, data: Data?), Error>, folder: URL, slot: Int, slotGen: Int, seq: Int, changesAt: Int, started: Date) {
        let named = TimingWork.started()
        defer { TimingWork.add(.recoveryCopy, since: named) }
        do {
            let outcome = try result.get()
            guard outcome.committed else { return clock.wrote(startedAt: started) }
            controller.copyWritten = seq
            DrawingCheckpoint.notifyChanged(in: folder, slot: slot, data: outcome.data, expectedGeneration: slotGen)
            if outcome.data != nil {
                controller.saving.recoveryAt = started
                controller.saving.inStudy = false
            } else {
                controller.saving.recoveryAt = nil
                controller.saving.inStudy = live.replacing != nil || (live.leafUID != nil && live.leafNoteUID == nil)
            }
            if controller.saving.problem != nil { controller.saving.problem = nil }
            controller.changesChecked = changesAt
            controller.checkedInk(outcome.data != nil, at: changesAt)  // w1-ink: the copy's comparison, made off the main thread
            clock.wrote(startedAt: started)
        } catch {
            controller.copyWritten = seq
            controller.saving.problem = .recovery(error, device: Self.device)
            clock.failed(at: .now)
        }
    }

    /// The same at once, on the main thread: the app is leaving the foreground (the cover closed,
    /// another app), and may be suspended before work elsewhere finished.
    private func checkpointNow() {
        guard let e = model.editing, controller.surface != nil else { return }
        controller.copiesBegun += 1
        let seq = controller.copiesBegun, started = Date.now, changesAt = controller.changes
        let made: Result<Data?, Error> = hasInkToKeep
            ? Result<Data?, Error> {
                try DrawingCheckpoint(editing: e, replacing: live.replacing, drawing: current, savedAt: started, questions: controller.questions,
                                      questionsBaseline: controller.questionsBaseline, questionsNeedingComparison: controller.questionsNeedingComparison.sorted(), leafNoteUID: live.leafNoteUID, leafUID: live.leafUID, pageUID: live.pageUID,
                                      leafBaseline: WritingElement.encode(live.leafBaseline), leafReplacements: controller.leafReplacements, leafCanvasSnapshot: live.leafUID == nil ? nil : controller.leafHistory.recovery, legacyOnly: live.legacyOnly).encoded()
            }
            : .success(nil)
        record(made, seq: seq, changesAt: changesAt, started: started)
    }

    /// Writes the copy made (or lets the file go when none was needed), and says so in the status.
    private func record(_ made: Result<Data?, Error>, seq: Int, changesAt: Int, started: Date) {
        let named = TimingWork.started()
        defer { TimingWork.add(.recoveryCopy, since: named) }
        controller.copyWritten = seq
        do {
            if let data = try made.get() {
                try DrawingCheckpoint.write(data, in: Store.folder, slot: model.slot)
                controller.saving.recoveryAt = started
                controller.saving.inStudy = false
            } else {
                DrawingCheckpoint.clear(in: Store.folder, slot: model.slot)
                controller.saving.recoveryAt = nil
                // Unchanged: an opened or saved drawing is what's in the study; a new one is empty.
                controller.saving.inStudy = live.replacing != nil || (live.leafUID != nil && live.leafNoteUID == nil)
            }
            if controller.saving.problem != nil { controller.saving.problem = nil }
            controller.changesChecked = changesAt
            clock.wrote(startedAt: started)
        } catch {
            controller.saving.problem = .recovery(error, device: Self.device)
            clock.failed(at: .now)
        }
    }


    static let roomSymbol: [DrawingFormat.Side: String] = [
        .top: "arrow.up.to.line", .bottom: "arrow.down.to.line", .left: "arrow.left.to.line", .right: "arrow.right.to.line",
    ]
    static let roomName: [DrawingFormat.Side: String] = [.top: "above", .bottom: "below", .left: "on the left", .right: "on the right"]

    private func canAddRoom(_ side: DrawingFormat.Side) -> Bool {
        DrawingFormat.canAddRoom(side, width: tools.width, height: tools.height, continues: pageContinues) && boardRoomRefusal(side) == nil
    }

    /// Why a study board's zone can't take room on this side (StudyBoardWriting.swift), or nil.
    private func boardRoomRefusal(_ side: DrawingFormat.Side) -> String? {
        guard let refusal = boardHost?.roomRefusal else { return nil }
        let grown = DrawingFormat.adding(DrawingFormat.roomStep, on: side, width: tools.width, height: tools.height)
        return refusal(side, Double(grown.width - tools.width), Double(grown.height - tools.height))
    }

    private func addRoom(_ side: DrawingFormat.Side) {
        let grown = DrawingFormat.adding(DrawingFormat.roomStep, on: side, width: tools.width, height: tools.height)
        // On a study board's zone, the zone's frame grows with the room (StudyBoardWriting.swift); a zone that can't
        // grow that way keeps its page as it is, so no ink moves on the board.
        if let grow = boardHost?.roomAdded, !grow(side, Double(grown.width - tools.width), Double(grown.height - tools.height)) { return }
        controller.surface?.shift(dx: grown.dx, dy: grown.dy)
        controller.shiftQuestions(dx: grown.dx, dy: grown.dy)
        tools.width = grown.width
        tools.height = grown.height
    }

    /// ⌘+, ⌘− and ⌘0, from a keyboard on the iPad or the Mac.
    private var zoomKeys: some View {
        Group {
            Button("Zoom In") { controller.surface?.zoom(to: controller.zoom * 1.25) }
                .keyboardShortcut(keysHere ? KeyboardShortcut("=", modifiers: .command) : nil)
            Button("Zoom Out") { controller.surface?.zoom(to: controller.zoom / 1.25) }
                .keyboardShortcut(keysHere ? KeyboardShortcut("-", modifiers: .command) : nil)
            Button("Fit Width") { controller.surface?.zoom(to: 1) }
                .keyboardShortcut(keysHere ? KeyboardShortcut("0", modifiers: .command) : nil)
            pasteKey
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// ⌘V (pasteFromKeyboard), off while the note's words are being typed on the iPad.
    @ViewBuilder private var pasteKey: some View {
        #if os(iOS)
        Button("Paste") { pasteFromKeyboard() }.keyboardShortcut(keysHere ? KeyboardShortcut("v", modifiers: .command) : nil).disabled(typing || controller.typing)
        #else
        Button("Paste") { pasteFromKeyboard() }.keyboardShortcut(keysHere ? KeyboardShortcut("v", modifiers: .command) : nil).disabled(controller.typing)
        #endif
    }


    /// What double-tap does, from the iPad's Apple Pencil settings.
    static var doubleTapHint: String {
        #if os(iOS)
        switch UIPencilInteraction.preferredTapAction {
        case .switchEraser: " · double-tap the Pencil for the eraser"
        case .switchPrevious: " · double-tap the Pencil for the last tool"
        case .showColorPalette: " · double-tap the Pencil for colours"
        case .showInkAttributes: " · double-tap the Pencil for thickness"
        default: ""
        }
        #else
        ""
        #endif
    }

    #if DEBUG
    /// `WOL_DRAWING_DUMP=<file>` (debug builds) writes the strokes, height, pens and zoom there after
    /// each change, so drawing by simulated touch can be checked.
    private func debugDump() {
        guard let path = ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"] else { return }
        struct Dump: Encodable {
            let width: Int; let height: Int; let zoom: Double; let mode: String; let selected: Int; let view: String
            let strokes: [DrawingData.Stroke]
            let texts: [DrawingData.Text]
            let banner: String?
            let typing: Bool
            let menu: String?
            /// The save status's words (DrawingSaveState), and the request's drawing once saved.
            let status: String?
            let replacing: String?
            /// The page's questions, whether Question is waiting for its mark, and the part of the
            /// page in view [x, y, width, height] (QuestionMarks.swift, PageOverview.swift).
            let questions: [QuestionMark]
            let placingQuestion: Bool
            let visible: [Double]
            /// The Shapes and Tape tools' (decision 76), how many tapes are lifted, and the paper.
            var shapes: [DrawingData.Shape] = []
            var tapes: [DrawingData.Tape] = []
            var revealed = 0
            var paper = ""
            /// The width the box was given (its rows are chosen by it; EditingStressUITests).
            var box = 0.0
            /// Navigation regressions check that the mounted drawing did not get replaced.
            var request = ""
            var controller = ""
            /// The page's size on screen, in points (the part in view at this zoom), and Page only
            /// (lane S2's WritingRoomUITests).
            var canvas: [Double] = []
            var pageOnly = false
            /// The tools' palette shown (step 3), and the ink's bounds on the page [minX, minY, maxX,
            /// maxY] in the format's units (opening or closing a band never moves it).
            var palette = false
            var inkBounds: [Double] = []
            /// Last successfully kept ink, independent of whether its page is a Drawing or a leaf.
            var keptStrokes: [DrawingData.Stroke] = []
            var leafUID: String?
        }
        let v = controller.visible
        var dump = Dump(width: tools.width, height: tools.height, zoom: Double(controller.zoom), mode: tools.mode.rawValue,
                        selected: controller.selected, view: controller.debugInfo, strokes: controller.surface?.strokes() ?? [],
                        texts: controller.surface?.texts() ?? [], banner: pastedNote, typing: controller.typing,
                        menu: controller.menu.map { "\($0.texts) texts \($0.strokes) strokes at \(Int($0.rect.minX)),\(Int($0.rect.minY))" + ($0.editing ? " typing" : "") },
                        status: saveSummary.map(\.short), replacing: model.drawing?.replacing,
                        questions: controller.questions, placingQuestion: controller.placingQuestion,
                        visible: [v.minX, v.minY, v.width, v.height].map { Double($0) })
        dump.shapes = controller.surface?.shapes() ?? []
        dump.keptStrokes = controller.baseline ?? []
        dump.leafUID = live.leafUID
        dump.tapes = controller.surface?.tapes() ?? []
        dump.revealed = controller.revealedTapes
        dump.paper = tools.paper
        dump.box = Double(boxWidth)
        dump.canvas = [Double(v.width * controller.pageScale), Double(v.height * controller.pageScale)]
        // From the store itself: the dump's twice-a-second task holds the view as it first was.
        dump.pageOnly = AppModel.viewDefaults.bool(forKey: Self.pageOnlyKey)
        let paletteOpen = AppModel.viewDefaults.object(forKey: Self.paletteKey) as? Bool ?? true
        dump.palette = paletteOpen && (showsSermonTools || dump.pageOnly)
        if let ink = DrawingSelection.bounds(dump.strokes) {
            dump.inkBounds = [ink.minX, ink.minY, ink.maxX, ink.maxY].map { Double($0) }
        }
        dump.request = request.id.uuidString
        dump.controller = String(describing: ObjectIdentifier(controller))
        if let data = try? JSONEncoder().encode(dump) { try? data.write(to: URL(fileURLWithPath: path)) }
    }

    /// `WOL_DRAWING_OPEN` (debug builds) opens a popover or presses Apple Pencil, for screenshots:
    /// color, newcolor, size, palette, tap (double-tap), pen, ball, marker, eraser, zoom (to 200%), fit, undo,
    /// out (to the smallest zoom), room-top, room-bottom, room-left, room-right (More room), lasso,
    /// rectangle, zoomwindow, chapter (the chapter over the box), and the lasso's duplicate, copy, paste,
    /// delete, recolor; pastetext puts Copy's words for verse 28 of the chapter (or verse 2) on the page,
    /// as the toolbar's Paste does, and pastekey presses ⌘V (after `copytext` copied them); savenow
    /// presses Save (the box stays open), saveclose Save and close, status opens the save status;
    /// write, autodeselect, lasso-texts, screenshot and convert are the eraser's and lasso's extras;
    /// question, prayer and action press Question, Prayer or Action, flag-question, flag-prayer and
    /// flag-action mark what the lasso holds (after write: the words "Held by God / Romans 8 28" read
    /// into its label); loop-question, loop-prayer and loop-action mark a loop drawn round the
    /// page's first, second or third band of writing, as a loop drawn after the button would; and
    /// scroll=<y> scrolls the page's point y to the top (marks above it are cut off at the canvas);
    /// faster-add=<stage>x<count> and faster-open=<stage> are a journal day's FASTER stages' (lane journal).
    private func debugOpen() {
        guard let what = ProcessInfo.processInfo.environment["WOL_DRAWING_OPEN"] else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            for step in what.split(separator: ",") {
                switch step {
                case "color": editing = .color(tools.presets.color)
                case "newcolor": editing = .newColor
                case "size": editing = .size(tools.presets.size)
                case "pen": tools.select(.pen)
                case "ball": tools.select(.ball)
                case "palette": pencil(.palette(CGPoint(x: 420, y: 260)))
                case "tap": pencil(.toggleEraser)
                case "zoom": controller.surface?.zoom(to: 2)
                case "fit": controller.surface?.zoom(to: 1)
                case "undo": controller.surface?.undo()
                case "out": controller.surface?.zoom(to: 0)
                case let room where room.hasPrefix("room-"):
                    if let side = DrawingFormat.Side(rawValue: String(room.dropFirst(5))) { addRoom(side) }
                case "marker": tools.select(.marker)
                // The other pens and their settings (decision 79): the brush, the pencil; the chosen
                // preset dashed or dotted; the pen's stabilization or sensitivity up; the
                // highlighter's straight line; the pen's settings open.
                case "brush": tools.select(.brush)
                case "pencil": tools.select(.pencil)
                case "dashed": tools.setStyle(.dashed, at: tools.presets.size)
                case "dotted": tools.setStyle(.dotted, at: tools.presets.size)
                case "steady": tools.feel.stabilization = 0.8
                case "sensitive": tools.feel.sensitivity = 1
                case "straight": tools.straightMarker = true
                case "pensettings": editing = .penSettings
                case "eraser": tools.select(.eraser)
                case "lasso": tools.select(.lasso)
                case "filter-pens": tools.eraseFilter = .pens
                case "filter-highlighter": tools.eraseFilter = .highlighter
                case "rectangle": tools.select(.lasso); tools.lassoStyle = .rectangle
                case "zoomwindow": controller.zoomWindow = true
                case "question": controller.placingQuestion = true  // Question pressed (QuestionMarks.swift)
                case "prayer": controller.ask(.prayer, page: pageSize)  // Prayer pressed
                case "action": controller.ask(.action, page: pageSize)  // Action pressed
                // What the lasso holds (after `write`) marked, its words read from the ink.
                case "flag-question": controller.flagSelection(.question, page: pageSize)
                case "flag-prayer": controller.flagSelection(.prayer, page: pageSize)
                case "flag-action": controller.flagSelection(.action, page: pageSize)
                case let loop where loop.hasPrefix("loop-"):
                    guard let purpose = QuestionPurpose(rawValue: String(loop.dropFirst(5))) else { break }
                    let band = Double(QuestionPurpose.allCases.firstIndex(of: purpose) ?? 0)
                    let path = (0..<64).map { k -> CGPoint in
                        let a = Double(k) / 64 * 2 * .pi, wobble = 1 + 0.06 * sin(3 * a)
                        return CGPoint(x: 330 + 300 * wobble * cos(a), y: 150 + band * 240 + 85 * wobble * sin(a))
                    }
                    let mark = Questions.mark(path: path, page: pageSize, purpose: purpose)
                    controller.addQuestion(mark)
                    controller.readWords(in: mark, page: pageSize)
                // A moment named in the speed meter's log, for a bench's windows (lane w1-ink).
                case let mark where mark.hasPrefix("mark="): SpeedMeter.mark(String(mark.dropFirst(5)))
                case let wait where wait.hasPrefix("wait="):
                    if let seconds = Double(wait.dropFirst(5)) { try? await Task.sleep(for: .seconds(seconds)) }
                case let to where to.hasPrefix("scroll="):
                    if let y = Double(to.dropFirst(7)) { controller.surface?.scroll(toPage: CGPoint(x: 0, y: y)) }
                // A journal day's FASTER stages (lane journal): faster-add=<stage>x<count> taps the first
                // <count> behaviours of a stage's list, and faster-open=<stage> opens its list.
                case let add where add.hasPrefix("faster-add="):
                    let n = add.dropFirst("faster-add=".count).split(separator: "x").compactMap { Int($0) }
                    if n.count == 2, JournalDays.fasterStages.indices.contains(n[0]),
                       let stage = FasterScale.stages.first(where: { FasterScale.same($0.name, JournalDays.fasterStages[n[0]]) }) {
                        // As the list does: one already under the stage is ticked, and not added again.
                        for words in stage.behaviours.prefix(n[1]) {
                            let texts = controller.surface?.texts() ?? []
                            guard let under = FasterScale.placed(texts, stages: FasterScale.stages).first(where: { $0.id == n[0] }),
                                  !FasterScale.ticked(texts, under: under).contains(FasterScale.key(words)) else { continue }
                            controller.surface?.addBehaviour(words, stage: n[0])
                        }
                    }
                case let open where open.hasPrefix("faster-open="):
                    controller.fasterOpen = Int(open.dropFirst("faster-open=".count))
                case "chapter": showChapter?()
                case "duplicate": controller.surface?.perform(.duplicate)
                case "copy": controller.surface?.perform(.copy)
                case "paste": controller.surface?.perform(.paste)
                case "delete": controller.surface?.perform(.delete)
                case "recolor": controller.surface?.perform(.recolor("#dc2626"))
                case "pastetext", "copytext":
                    if let chapter = model.chapter, let verse = chapter.verses.count >= 28 ? 28 : chapter.verses.count >= 2 ? 2 : nil,
                       let anchor = try? StudyActions.anchor(in: chapter, start: verse, end: verse) {
                        let words = NoteMentions.quoted(anchor)
                        if step == "copytext" {
                            #if os(iOS)
                            UIPasteboard.general.string = words
                            #else
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(words, forType: .string)
                            #endif
                        } else {
                            controller.surface?.pasteText(words, at: nil)
                        }
                    }
                case "pastekey": pasteFromKeyboard()
                // Save (keeping the box open), and Save and close.
                case "savenow": saveNow()
                case "saveclose": finishBox()
                case "status": statusOpen = true
                // A tip as it would first show (tip-pencil, tip-pageGrows, tip-zoomWindow), never
                // remembered as seen; help opens Writing Tips.
                case let t where t.hasPrefix("tip-"): tip = WritingTip(rawValue: String(t.dropFirst(4)))
                case "help": helpOpen = true
                // Dim paper for this run only (setDim keeps nothing in a debug copy).
                case "dim": setDim(true)
                case "continue": continueWriting()
                case "typed": setTypedOpen(true, focus: false)
                // Page only for this run (a debug copy's view settings are its own, AppModel.viewDefaults).
                case "pageonly": setPageOnly(true)
                case "edittext": controller.surface?.perform(.editText)
                case "texttool": tools.select(.text)
                // Tape, shapes and dotted paper (decision 76; App/DebugScene+TapeShapes.swift).
                case let s where s.hasPrefix("ts-"): DebugScene.tapeShapesStep(String(s), tools: &tools, controller: controller)
                // A photo put on the page through Add Photo's path (App/DebugScene+PagePhotos.swift).
                case "photo": DebugScene.addPhotoStep(model: model, controller: controller)
                // Crop (lane photo-crop): Crop Photo for the chosen photo.
                case "crop": controller.surface?.perform(.cropPhoto)
                // A mark's kind changed in the box (App/DebugScene+MarkKind.swift).
                case let k where k.hasPrefix("kind-"): DebugScene.markKindBoxStep(String(k), controller: controller)
                // GoodNotes' eraser and lasso extras (SelectionTools.swift): handwriting traced onto
                // the page and chosen with the lasso; Auto-deselect on; the lasso taking text boxes
                // only; Take Screenshot; Convert to Text.
                case "write":
                    DrawingController.clipboard = DebugScene.traced(["Held by God", "Romans 8 28"]).strokes
                    DrawingController.clipboardTexts = []
                    DrawingController.clipboardShapes = []
                    DrawingController.clipboardTapes = []
                    tools.select(.lasso)
                    controller.surface?.perform(.paste)
                // A page as full as his fullest sermon's, about 450 strokes (SpeedUITests.testWritingOnAFullPage).
                case "fullpage":
                    DrawingController.clipboard = DebugScene.traced((1...12).map { "The steadfast love of the Lord \($0)" }).strokes
                    DrawingController.clipboardTexts = []
                    DrawingController.clipboardShapes = []
                    DrawingController.clipboardTapes = []
                    tools.select(.lasso)
                    controller.surface?.perform(.paste)
                case "autodeselect": tools.autoDeselect = true
                case "lasso-texts":
                    tools.select(.lasso)
                    tools.setLasso(.text, takes: true)
                    tools.setLasso(.handwriting, takes: false)
                    tools.setLasso(.highlighter, takes: false)
                    tools.setLasso(.shapes, takes: false)
                    tools.setLasso(.tape, takes: false)
                case "screenshot": controller.surface?.perform(.screenshot)
                case "convert": controller.surface?.perform(.convertToText)
                #if os(macOS)
                // The Mac's mouse, without the mouse: a lasso round the sample's first line, a drag
                // down, and a wobbly circle held still.
                case "mac-lasso", "mac-move", "mac-shape":
                    guard let store = controller.surface as? StrokeStore else { break }
                    var t = tools
                    t.mode = step == "mac-shape" ? .pen : .lasso
                    let path: [[Double]] = switch step {
                    case "mac-lasso": [[40, 140], [900, 140], [900, 280], [40, 280], [40, 140]]
                    case "mac-move": [[470, 210], [470, 400], [470, 800]]
                    default: (0...40).map { k in
                        let a = Double(k) / 40 * 2 * .pi, r = 120 + 6 * sin(5 * a)
                        return [500 + r * cos(a), 900 + r * sin(a)]
                    }
                    }
                    store.begin(path[0] + [0.5], tools: t)
                    for p in path.dropFirst() { store.extend(p + [0.5], tools: t) }
                    if step == "mac-shape" { try? await Task.sleep(for: .seconds(0.8)) }
                    store.end(height: tools.height, tools: t)
                // Each new pen written with the mouse, as PenDemo moves it (PenSettings.swift).
                case "mac-pens":
                    if let store = controller.surface as? StrokeStore { PenDemo.write(on: store, tools: tools) }
                // Lane tall-pages: whether the Mac's box draws and keeps up with a long page, its window's
                // own pictures and the timings into WOL_TALL_BENCH (App/DebugScene+TallBench.swift).
                case "mac-tall-bench":
                    if let store = controller.surface as? StrokeStore {
                        await DebugScene.tallBench(store: store, controller: controller, tools: tools, save: { saveNow() })
                    }
                #endif
                // Pen gestures and the laser (PenGestureDebug.swift).
                case let g where g.hasPrefix("gest-"): await PenGestureDebug.step(String(g), controller: controller, tools: $tools)
                #if os(iOS)
                // The lasso bench (CanvasTools): a page like his sermon page, then a timed lasso move
                // round everything on the boxes, or (column) down the boxes alone.
                case "bench-seed": (controller.surface as? DrawingCanvas.Coordinator)?.extras.benchSeed()
                // Lane w1-ink: strokes written from inside, as a lift writes them (SpeedUITests.testInkOnAFullPage).
                case "ink-bench": await (controller.surface as? DrawingCanvas.Coordinator)?.benchInk()
                case "lasso-bench", "lasso-bench-column":
                    tools.select(.lasso)
                    try? await Task.sleep(for: .milliseconds(400))
                    await (controller.surface as? DrawingCanvas.Coordinator)?.extras.benchLasso(column: step == "lasso-bench-column")
                // Lane tall-pages, on the page as seeded (WOL_BENCH_HEIGHT): Add Room Below, then a stroke
                // near the new foot, then Save; what each left, written beside the dump as `<dump>.tall.json`.
                case "tall-bench":
                    guard let path = CanvasTools.benchPath else { break }
                    var result: [String: Any] = ["heightBefore": tools.height, "canAddRoom": canAddRoom(.bottom)]
                    if canAddRoom(.bottom) { addRoom(.bottom) }
                    try? await Task.sleep(for: .milliseconds(400))
                    result["heightAfterRoom"] = tools.height
                    result["footY"] = (controller.surface as? DrawingCanvas.Coordinator)?.extras.benchFootStroke() ?? -1
                    try? await Task.sleep(for: .seconds(1))
                    result["heightAfterStroke"] = tools.height
                    result["drawnLowest"] = (controller.surface?.strokes() ?? []).flatMap(\.points).map { $0[1] }.max() ?? -1
                    saveNow()
                    try? await Task.sleep(for: .seconds(3))
                    result["keptLowest"] = (controller.baseline ?? []).flatMap(\.points).map { $0[1] }.max() ?? -1
                    result["strokes"] = controller.surface?.strokes().count ?? -1
                    // The guard's edge (the branch review's P2-1): a wide marker ending on the page's foot, its
                    // outline 15 units past it, as a page read from its ink opens (the page is cut back to the
                    // marker's line here; only this bench ever makes a page shorter). Then a fine stroke 10 units
                    // below the foot: its outline is above the marker's, its own points past the foot. It gets
                    // room and is kept where it was drawn, not flattened onto the foot.
                    let coordinator = controller.surface as? DrawingCanvas.Coordinator
                    let edgeFoot = Double(tools.height - 100)
                    _ = coordinator?.extras.benchFootStroke(at: edgeFoot, size: 30, tool: "marker")
                    try? await Task.sleep(for: .milliseconds(600))
                    tools.height = Int(edgeFoot)
                    try? await Task.sleep(for: .milliseconds(600))
                    result["edgeFoot"] = edgeFoot
                    result["edgeY"] = coordinator?.extras.benchFootStroke(at: edgeFoot + 10) ?? -1
                    try? await Task.sleep(for: .seconds(1))
                    result["heightAfterEdge"] = tools.height
                    result["drawnLowestAfterEdge"] = (controller.surface?.strokes() ?? []).flatMap(\.points).map { $0[1] }.max() ?? -1
                    saveNow()
                    try? await Task.sleep(for: .seconds(3))
                    result["keptLowestAfterEdge"] = (controller.baseline ?? []).flatMap(\.points).map { $0[1] }.max() ?? -1
                    result["done"] = true
                    if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                        try? data.write(to: URL(fileURLWithPath: path + ".tall.json"))
                    }
                // What each action costs on the page as seeded (CanvasTools.benchScale).
                case "scale-bench": await (controller.surface as? DrawingCanvas.Coordinator)?.extras.benchScale()
                case "lasso-safety":
                    tools.select(.lasso)
                    try? await Task.sleep(for: .milliseconds(400))
                    await (controller.surface as? DrawingCanvas.Coordinator)?.extras.benchSafety()
                #endif
                default: debugSermonToolsStep(String(step))  // lane C2's c2-… steps
                }
                debugDump()
                try? await Task.sleep(for: .seconds(0.6))
            }
        }
    }
    #endif
}

#if os(iOS)
/// GoodNotes' Object Menu above what's chosen (or the text box being typed in), clear of its
/// handles; below it when there's no room above. A view of its own that reads the menu itself:
/// the menu follows what's chosen through every frame of a scroll or zoom, and read in the box's
/// body it redrew the whole box each frame (2026-10-12). The Mac's is in its page (MouseCanvas).
private struct ObjectMenuOverlay: View {
    let controller: DrawingController
    let presets: [String]
    /// The page's size, in the format's units, for marking what's chosen as a question.
    let page: CGSize
    @State private var menuSize = CGSize(width: 300, height: 52) // offered-space: measures only the floating menu position; its width is bounded by the canvas offer

    var body: some View {
        if let menu = controller.menu {
            GeometryReader { geo in
                let badges = controller.questionBadgeFrames(page: page, side: 44)
                if let frame = ObjectMenuPlacement.frame(selection: menu.rect, size: menuSize,
                                                         bounds: CGRect(origin: .zero, size: geo.size), badges: badges) {
                    ObjectMenuBar(menu: menu, presets: presets, compact: geo.size.width < 640,
                                  perform: { controller.surface?.perform($0) }, saveDefault: { controller.saveTextDefault?($0) },
                                  flag: { _ = controller.flagSelection($0, page: page) },
                                  marked: controller.marksChosen(), changeKind: { controller.changeKind($0, to: $1) })
                        .frame(maxWidth: max(1, geo.size.width - 16))
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { menuSize = $0 } // offered-space: only positions a bounded floating menu; never chooses the canvas size
                        .position(x: frame.midX, y: frame.midY)
                        .accessibilityIdentifier("drawing.objectMenu")
                }
            }
        }
    }
}
#endif

/// Picking a colour for a preset: forty to choose from, recent colour-wheel picks, and the wheel.
struct ColorPresetEditor: View {
    let current: String?
    let marker: Bool
    let recent: [String]
    let canRemove: Bool
    let choose: (String) -> Void
    let wheel: (String) -> Void
    let remove: () -> Void
    let restore: () -> Void
    @State private var custom = Color.black

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(current == nil ? "Add a Colour" : "Colour").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: DrawingTools.Palette.columns), spacing: 6) {
                ForEach(DrawingTools.Palette.colors, id: \.self) { color in
                    Button { choose(color) } label: { Swatch(color: color, chosen: color == current, size: 24).frame(width: 30, height: 30) }
                        .buttonStyle(.plain)
                        .help(DrawingTools.Palette.name(color))
                        .accessibilityLabel(DrawingTools.Palette.name(color))
                }
            }
            if !recent.isEmpty {
                Text("Recent").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(recent, id: \.self) { color in
                        Button { choose(color) } label: { Swatch(color: color, chosen: color == current, size: 24).frame(width: 30, height: 30) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(DrawingTools.Palette.name(color))
                    }
                }
            }
            Divider()
            HStack {
                ColorPicker("Custom colour (wheel, sliders or hex)", selection: Binding(get: { custom }, set: { color in
                    custom = color
                    wheel(Self.hex(color))
                }), supportsOpacity: false)
            }
            if marker {
                Text("Highlighter ink is see-through, so lighter colours show the words under them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if canRemove { Button("Remove This Colour", role: .destructive, action: remove) }
                Spacer()
                Button("Restore Defaults", action: restore).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(16)
        .frame(width: 10 * 36 + 32)
        .onAppear { if let current { custom = Color(hex: DrawingFormat.shades(current).light) } }
    }

    static func hex(_ color: Color) -> String {
        #if os(iOS)
        let (r, g, b) = PencilConversion.rgb(UIColor(color))
        #else
        let (r, g, b) = PencilConversion.rgb(NSColor(color))
        #endif
        return PencilConversion.hex(r, g, b)
    }
}

/// Changing a thickness preset: GoodNotes' Solid, Dashed or Dotted (the pens and the brush), and a
/// slider, with a sample of the line it draws.
struct SizePresetEditor: View {
    let mode: DrawingTools.Mode
    let color: String
    let scale: CGFloat
    @Binding var size: Double
    /// The preset's line style, for the pens and the brush.
    var style: Binding<DrawingTools.LineStyle>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Thickness").font(.headline)
                Spacer()
                Text(DrawingFormat.round1(size).formatted()).monospacedDigit().foregroundStyle(.secondary)
            }
            if let style {
                Picker("Line", selection: style) {
                    Text("Solid").tag(DrawingTools.LineStyle.solid)
                    Text("Dashed").tag(DrawingTools.LineStyle.dashed)
                    Text("Dotted").tag(DrawingTools.LineStyle.dotted)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Line style")
            }
            Canvas { context, area in
                if mode == .eraser {
                    let r = CGFloat(size) * scale / 2
                    context.stroke(Path(ellipseIn: CGRect(x: area.width / 2 - r, y: area.height / 2 - r, width: r * 2, height: r * 2)),
                                   with: .color(.secondary), lineWidth: 1)
                } else if mode == .shapes || mode == .tape {
                    // A shape's outline or a strip of tape: as wide as the thickness.
                    var line = Path()
                    line.move(to: CGPoint(x: 16, y: area.height * 0.62))
                    line.addCurve(to: CGPoint(x: area.width - 16, y: area.height * 0.38),
                                  control1: CGPoint(x: area.width * 0.35, y: area.height * 0.05),
                                  control2: CGPoint(x: area.width * 0.65, y: area.height * 0.95))
                    context.stroke(line, with: .color(Color(hex: DrawingFormat.shades(color).light)),
                                   style: StrokeStyle(lineWidth: CGFloat(size) * scale, lineCap: mode == .tape ? .butt : .round, lineJoin: .round))
                } else {
                    // The line itself, as the pen draws it (its pressure rising and falling, its style).
                    let sample = PenSample.stroke(mode: mode, color: color, size: size, style: style?.wrappedValue ?? .solid,
                                                  in: area, scale: scale)
                    context.withCGContext { cg in
                        cg.scaleBy(x: scale, y: scale)
                        StrokeArt.draw(sample, in: cg, dark: false)
                    }
                }
            }
            .frame(height: 90)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            Slider(value: $size, in: DrawingTools.range(mode)) {
                Text("Thickness")
            } minimumValueLabel: {
                Image(systemName: "circle.fill").font(.system(size: 5))
            } maximumValueLabel: {
                Image(systemName: "circle.fill").font(.system(size: 14))
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

// MARK: - A sermon's capture (lane C2, docs/native-plan.md decision 57: ideas 10, 19, 20)

/// On a sermon's page the box gets a passage row under its title line (SermonCapture.swift), and
/// on its capture a simpler toolbar: Undo and Redo, Pen, Highlighter and Eraser by name, the
/// Question button's place, the chosen pen's colours and thicknesses, Dim, the Zoom Window, Paste,
/// and All tools. It's as tall as the full toolbar at the same width (56 points, or 92 in the two
/// rows of a narrow box), so switching never moves the page; the choice is kept on this device.
extension DrawingSheet {
    /// The box is on a page of a sermon's capture: as CapturePageWatch last found it for this page,
    /// else asked here (the box's first draw, or a draw before the watch has looked at a page
    /// that changed). Asked in every draw, it fetched the page's sermon entry several times a draw
    /// and redrew the whole box after each change to any sermon's entries (2026-10-12).
    private var onCapturePage: Bool {
        let page = AppModel.CapturePageKey(model.editing)
        if let found = capturePage, found.page == page { return found.capture }
        return model.isCapturePage(page)
    }

    /// The simple sermon toolbar shows: on a capture page, unless All tools was chosen on this device.
    private var showsSermonTools: Bool { sermonSimple && onCapturePage }

    /// The box's keys belong to it in a sheet or beside the app. In a sermon's tab only while its tile
    /// is the active one: ⌘V in Search beside it isn't a paste on the page.
    var keysHere: Bool {
        // The study board's Pin field has the keys while it has focus (lane board-add-verses): the box's arrows, Delete
        // and letters stand aside so they type in it.
        if model.boardFieldFocused { return false }
        if let tab = live.leafTab { return model.tiles.activeFront == tab }  // a leaf's tab the same (lane leaf-tabs)
        guard let uid = live.sermonUID else { return true }
        return model.tiles.activeFront == TabPage.sermonScroll(uid).id
    }

    /// A sermon's passage row under the title line: the field and the strip.
    @ViewBuilder private func sermonRows(_ open: AppModel.Editing) -> some View {
        if let uid = SermonRecord.sermonUID(of: open.anchor.resource) {
            SermonPassageRow(sermonUID: uid, narrow: boxWidth < 560 || slimSermonHead, focus: $passageFocused)
                .equatable()
                // w1-ink: writing on the page puts the field's keyboard away in `strokeHappened` (the stroke watcher),
                // so the box's head doesn't hear each stroke.
        }
    }

    // MARK: The sermon's header and tabs (the redesign, docs/redesign.md › "The iPad in church")

    /// A sermon's page: the sermon header (the microphone tile, the title in the reading face with
    /// the speaker, the day, the part and what's being read under it, the save state,
    /// End sermon), the passage row (lane C2's field and chips), and the sermon's tabs with
    /// the page's ruling at their end; a tab chosen opens over the page, the page alone otherwise.
    /// Each row is as tall whatever it holds, so nothing in them moves the page by itself.
    private func sermonHeader(_ open: AppModel.Editing, sermonUID: String) -> some View {
        VStack(alignment: .leading, spacing: slimSermonHead ? 0 : 8) {
            if slimSermonHead {
                slimSermonRow(open, sermonUID: sermonUID)
            } else {
                sermonTitleRow(sermonUID)
                if !pageOnly {
                    sermonRows(open)  // lane C2: the passage field and strip (ideas 19, 20, 64)
                    sermonTabsRow(sermonUID)
                }
            }
            // The iPad's Text tab (the page's typed words) stays in the head; the other tabs are the drawer over the
            // page's edge (w1-launch-sermon, S13: `sermonDrawer`).
            #if os(iOS)
            if !pageOnly, typedOpen { typedWordsEditor }
            #endif
        }
    }

    // MARK: w1-launch-sermon: one Done, and the sermon's tabs as a drawer

    /// Done, and joined to it the menu holding End sermon (while the sermon is today's, as the pill showed).
    /// A journal day's Done is Done alone (lane journal): no End sermon, so no end card.
    private func sermonDone(_ today: Bool) -> some View {
        HStack(spacing: 0) {
            doneButton
            if today, journal == nil { SermonDoneMenu { endSermon() } }
        }
        .fixedSize()
    }

    /// The tab open over the page: Points, Questions, Prayer, Actions (and the Mac's Text, whose box has no typed
    /// words of its own). Nil in Page only, and for the iPad's Text, which is the typed words in the head.
    private var drawerTab: SermonTab? {
        guard !pageOnly, let tab = sermonPanel, model.editing.flatMap({ SermonRecord.sermonUID(of: $0.anchor.resource) }) != nil else { return nil }
        #if os(iOS)
        if tab == .text { return nil }
        #endif
        return tab
    }

    /// The drawer: over the page's trailing edge, under the head, min(340, 45% of the box) wide (the whole width on
    /// the iPhone), with a ×. An overlay beside the canvas, never on it: the page and its frame don't move, and no
    /// gesture is added to the view holding the page (native/AGENTS.md). `AnyView`, as the head's rows are: it hangs off
    /// the box's main body, whose deep generic type once overflowed the 1 MB main stack in Release (0.71.1).
    private var sermonDrawer: AnyView {
        guard let tab = drawerTab, let uid = model.editing.flatMap({ SermonRecord.sermonUID(of: $0.anchor.resource) }) else {
            return AnyView(EmptyView())
        }
        return AnyView(VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(tab.name).font(Theme.label.weight(.semibold)).foregroundStyle(ContentKind.sermon.color)
                    Spacer(minLength: 0)
                    Button { sermonPanel = nil } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Close \(tab.name)")
                        .accessibilityIdentifier("sermonDrawer.close")
                }
                ScrollView {
                    drawerContent(tab, sermonUID: uid)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            // The card fills whatever it's offered (StudyCard's maxWidth .infinity), so the drawer's width comes after
            // it: on the iPad and the Mac it covered the whole page with its words at the leading edge (seen 2026-11-28).
            .studyCard(.sermon, padding: 10)
            .frame(width: Device.isPhone ? nil : min(340, max(240, boxWidth * 0.45)))
            .frame(maxWidth: Device.isPhone ? .infinity : nil, maxHeight: .infinity, alignment: .top)
            .padding(8)
            .transition(.move(edge: .trailing).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sermonDrawer"))
    }

    private func drawerContent(_ tab: SermonTab, sermonUID: String) -> AnyView {
        switch tab {
        case .points: return AnyView(SermonPointsPanel(sermonUID: sermonUID, opens: false))
        case .questions: return AnyView(SermonQuestions(sermonUID: sermonUID, compact: true))
        case .prayer: return AnyView(SermonPrayers(sermonUID: sermonUID, compact: true))
        case .actions: return AnyView(SermonActions(sermonUID: sermonUID, compact: true))
        case .text:
            #if os(macOS)
            return AnyView(SermonTextPanel(sermonUID: sermonUID))
            #else
            return AnyView(EmptyView())
            #endif
        }
    }

    /// A slim tile's sermon, where its one row fits (lane tiles-slim): under this width the rows above stay.
    static let slimSermonLeast: CGFloat = 1280
    /// The head's rows are one, and the pens sit closer to it. By the width and the tile's height given.
    private var slimSermonHead: Bool { tileSlim && !pageOnly && boxWidth >= Self.slimSermonLeast && live.sermonUID != nil }

    /// The name and what's being read, the passage field and chips, the sermon's tabs, the page's ruling and the
    /// head's buttons, on one 42-point row: each of the rows it stands for, all there.
    private func slimSermonRow(_ open: AppModel.Editing, sermonUID: String) -> AnyView {
        let today = sermonIsToday
        let journal = self.journal != nil  // a journal day: no microphone tile (nothing is recorded or preached)
        return AnyView(HStack(alignment: .center, spacing: 8) {
            if !journal { KindTile(kind: .sermon, size: 26) }
            SermonWritingContext(sermonUID: sermonUID, large: false).equatable()
                .frame(maxWidth: 140, alignment: .leading)
            // Saved as its icon (the words in its popover): the room is the passages'.
            saveStatus.frame(maxWidth: 26)
            sermonRows(open)
                .frame(minWidth: 300)
            SermonTabBar(sermonUID: sermonUID, selected: selectedSermonTab, compact: true, fits: true) { chooseSermonTab($0) }
                .layoutPriority(1)
            if live.leafUID != nil { SermonPagesMenu(sermonUID: sermonUID) }
            Button { showingClippings = true } label: { Image(systemName: "rectangle.stack") }
                .buttonStyle(.borderless).accessibilityLabel("Clippings").accessibilityIdentifier("clippings.sermonShelf")
            paperRulingMenu
            if let showChapter { showBibleButton(showChapter) }
            if usesPalette { paletteButton }
            sermonDone(today)
            pageOnlyButton
        }
        .frame(height: 42))
    }

    /// The sermon's title line, which is the slim line Page only folds the head to (step 3): slimmer
    /// then, the tile and End sermon left out. Done is here: a sermon's page has no foot.
    private func sermonTitleRow(_ sermonUID: String) -> some View {
        let wide = boxWidth >= 560 && !pageOnly
        // Under 480 points (a narrow window) the tile and End sermon leave the row (End sermon stays
        // on the sermon's page), so the row fits the box: wider, it pushed the tabs off the window.
        let roomy = boxWidth >= 480 && !pageOnly
        let today = sermonIsToday  // End sermon is in Done's menu at every width (w1-launch-sermon)
        let journal = self.journal != nil  // a journal day: no microphone tile (nothing is recorded or preached)
        return HStack(alignment: .center, spacing: wide ? 12 : 8) {
            if roomy, !journal { KindTile(kind: .sermon, size: wide ? 40 : 30) }
            SermonWritingContext(sermonUID: sermonUID, large: wide).equatable()
            saveStatus.layoutPriority(1)
            Spacer(minLength: 0)
            if let showChapter { showBibleButton(showChapter) }
            if usesPalette { paletteButton }
            sermonDone(today)
            pageOnlyButton
        }
        .frame(height: pageOnly ? 34 : wide ? 50 : 40)
    }

    /// The tabs, and the page's ruling at their end (the paper menu's choices, here on a capture
    /// page too, where the simple tools leave the paper out). The tabs fit the width the ruling
    /// leaves them: compact, then scrolling, where their counts make them too wide for a narrow
    /// box (2026-10-12; SermonTabBar's `fits`). The row is as tall in each, so the page never moves.
    private func sermonTabsRow(_ sermonUID: String) -> some View {
        HStack(spacing: 8) {
            SermonTabBar(sermonUID: sermonUID, selected: selectedSermonTab, compact: boxWidth < 560, fits: true) { chooseSermonTab($0) }
                // Offered the row less the ruling's width first, so the ruling stays in reach.
                .layoutPriority(1)
            Spacer(minLength: 0)
            if live.leafUID != nil { SermonPagesMenu(sermonUID: sermonUID) }
            Button { showingClippings = true } label: { Image(systemName: "rectangle.stack") }
                .buttonStyle(.borderless).accessibilityLabel("Clippings").accessibilityIdentifier("clippings.sermonShelf")
            paperRulingMenu
        }
        .frame(height: 36)
    }

    /// The tab open: on the iPad, Text is the page's typed words (idea 25's fold, open).
    private var selectedSermonTab: SermonTab? {
        #if os(iOS)
        if typedOpen { return .text }
        #endif
        return sermonPanel
    }

    /// A tab opens over the page; the open one, chosen again, closes.
    private func chooseSermonTab(_ tab: SermonTab) {
        let chosen: SermonTab? = selectedSermonTab == tab ? nil : tab
        #if os(iOS)
        if (chosen == .text) != typedOpen { setTypedOpen(chosen == .text) }
        sermonPanel = chosen == .text ? nil : chosen
        #else
        sermonPanel = chosen
        #endif
    }

    /// The page's ruling ("Lined") at the end of the tabs: the paper menu, named by its ruling.
    private var paperRulingMenu: some View {
        Menu { paperChoices } label: {
            HStack(spacing: 6) {
                Image(systemName: paperSymbol)
                if boxWidth >= 560 { Text(tools.paper.capitalized) }
            }
            .font(Theme.label)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("The page's ruling (plain, lined, grid or dotted), dark and dim paper")
        // Not "Paper: …", which names the toolbar's ⋯ menu (SermonCaptureUITests finds it so).
        .accessibilityLabel("Page ruling: \(tools.paper)")
        .accessibilityIdentifier("sermonPaper")
    }

    /// End sermon: this page saved as Save and close saves it (a blank page has nothing to keep),
    /// the box closed, and the sermon done with (AppModel.endSermon). A save that fails says so
    /// and leaves everything open.
    private func endSermon() {
        // A journal day never ends a sermon (lane journal): `model.endSermon` ends the one he's in, Sunday's.
        guard journal == nil else { return }
        if pageBlank {
            model.finishDrawingRecovery(live)
            model.drawing = nil
        } else if live.replacing != nil, !hasInkToKeep {
            model.closeSavedDrawing("Drawing saved")
        } else if !model.finishDrawing(current) {
            return
        }
        model.endSermon()
    }

    // MARK: The tools' palette (lane S2 step 3: "how Goodnotes does it")

    /// The palette stands in for the toolbar's rows wherever they aren't shown: a sermon's capture
    /// page with the simple tools (the iPad's dock beside the page and the sermon toolbar's row
    /// retired into it), and any page in Page only.
    private var usesPalette: Bool { showsSermonTools || pageOnly }

    /// The tools out over the page (what floats at its top goes under them).
    private var paletteShown: Bool { usesPalette && paletteOpen }

    /// A narrow box (beside the chapter, or a narrow window): Pen and Page only show their icons
    /// alone, so the head's row (a sermon's title, where the ink is, End sermon, Pen, Done, Page
    /// only) fits the width it's given; wider than the box, it pushed the tabs under it off the
    /// window's edge (EditingStressUITests at 470 points). The given width decides.
    private var compactHead: Bool { boxWidth < 640 || slimSermonHead }

    /// Pen, in the head (as the Bible's head has it: its icon filled while its tools are out): the
    /// tools opened or closed over the page. Closed, the pen in hand stays in hand. Read out as
    /// "Pens", apart from the pen itself in the tools.
    private var paletteButton: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { paletteOpen.toggle() } } label: {
            Label("Pen", systemImage: paletteOpen ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                .labelStyle(HeadLabelStyle(iconOnly: compactHead))
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .frame(height: 34)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(paletteOpen ? Theme.accent : Theme.ink.opacity(0.8))
        .fixedSize()
        .help(paletteOpen ? "Put the pens away (the pen in hand stays in hand)" : "The pens: the pen, highlighter, eraser, lasso, colours and thicknesses")
        .accessibilityLabel("Pens")
        .accessibilityValue(paletteOpen ? "Open" : "Closed")
        .accessibilityAddTraits(paletteOpen ? .isSelected : [])
        .accessibilityIdentifier("toolsPalette")
    }

    /// One row floating over the page's top edge: the pen, highlighter and eraser; Question, Prayer
    /// and Action; the chosen tool's colours (or the eraser's choices) and thicknesses; Add room,
    /// Dim, the Zoom Window, Paste and (a sermon's simple tools) All tools. It scrolls where the page
    /// is narrower than it. Over the page, not beside it: opening or closing it never moves the page.
    @ViewBuilder private var toolsPalette: some View {
        if usesPalette, paletteOpen {
            ViewThatFits(in: .horizontal) {
                paletteRow
                ScrollView(.horizontal, showsIndicators: false) { paletteRow }
            }
            .background(Capsule(style: .continuous).fill(.regularMaterial))
            .overlay(Capsule(style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
            .clipShape(Capsule(style: .continuous))
            .buttonStyle(.plain)
            .padding(.top, slimSermonHead ? 1 : 8)
            // Clear of the Undo pill at the top left (its 74 points and their margin: a narrow box's
            // scrolling row covered Redo); the page's overview moves down under the row.
            .padding(.leading, 92)
            .padding(.trailing, 12)
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("The pens")
            .accessibilityIdentifier("toolsPaletteRow")
        }
    }

    /// `AnyView`, as the sermon toolbar's rows are: twice in a `ViewThatFits`, a deep generic type
    /// here ran the 1 MB stack out (0.71.1).
    private var paletteRow: AnyView {
        AnyView(HStack(spacing: 6) {
            sermonToolButton(sermonPen, "Pen", .none)
            sermonToolButton(.marker, "Highlighter", .none)
            sermonToolButton(.eraser, "Eraser", .none)
            sermonToolButton(.lasso, "Lasso", .none)
            paletteRule
            questionButton(label: false)
            paletteRule
            if tools.mode == .eraser { dockEraserMenu } else { colorPresets(vertical: false) }
            if tools.mode != .lasso, tools.mode != .text, tools.mode != .laser {
                paletteRule
                sizePresets(vertical: false)
            }
            paletteRule
            roomMenu
            dimButton(label: false)
            #if os(iOS)
            zoomWindowButton(label: false)
            #endif
            pasteButton(label: false)
            PagePhotoMenu(controller: controller)
            if showsSermonTools { allToolsButton(label: false) }
        }
        .padding(.horizontal, 12)
        .frame(height: slimSermonHead ? 44 : 50))
    }

    private var paletteRule: some View {
        Rectangle().fill(Theme.rule).frame(width: 0.75, height: 26)
    }

    /// Undo and Redo, a small pill at the page's top left, wherever the palette stands in for the
    /// toolbar (which has them), whether the palette is open or not.
    @ViewBuilder private var undoPill: some View {
        if usesPalette {
            undoRedo
                .padding(.horizontal, 6)
                .frame(height: 40)
                .background(Capsule(style: .continuous).fill(.regularMaterial))
                .overlay(Capsule(style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
                .buttonStyle(.plain)
                .padding(slimSermonHead ? 3 : 8)
                // The lasso and Text tool aren't in the palette: a sermon's simple tools start with a pen.
                .onAppear { if showsSermonTools, !Self.sermonModes.contains(tools.mode) { tools.select(sermonPen) } }
        }
    }

    /// The eraser's choices, which the toolbar's row has beside its thicknesses: precise or whole
    /// strokes, what it takes, and Auto-deselect, in a menu that fits the palette's row.
    private var dockEraserMenu: some View {
        Menu {
            Picker("Eraser", selection: $tools.eraserStyle) {
                Text("Precise").tag(DrawingTools.EraserStyle.precise)
                Text("Whole stroke").tag(DrawingTools.EraserStyle.stroke)
            }
            .pickerStyle(.inline)
            Picker("Erases", selection: $tools.eraseFilter) {
                Label("Everything", systemImage: "square.stack").tag(DrawingTools.EraseFilter.everything)
                Label("Pens Only", systemImage: "pencil.tip").tag(DrawingTools.EraseFilter.pens)
                Label("Highlighter Only", systemImage: "highlighter").tag(DrawingTools.EraseFilter.highlighter)
                Label("Tape Only", systemImage: "rectangle.on.rectangle.slash").tag(DrawingTools.EraseFilter.tape)
            }
            .pickerStyle(.inline)
            Toggle("Auto-deselect", isOn: $tools.autoDeselect)
        } label: {
            Image(systemName: tools.eraseFilter == .everything ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 19))
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .fixedSize()
        .help("The eraser: precise or whole strokes, what it takes, Auto-deselect")
        .accessibilityLabel("Eraser options: \(tools.eraserStyle == .precise ? "precise" : "whole stroke"), erases \(Self.filterName(tools.eraseFilter).lowercased())")
    }

    /// Simple tools or all, kept on this device. The simple toolbar has no lasso or Text tool, so
    /// going back to it lets go of anything the lasso holds and takes up the pen.
    private func setSermonSimple(_ on: Bool) {
        if on, !Self.sermonModes.contains(tools.mode) {
            controller.surface?.perform(.deselect)
            tools.select(sermonPen)
        }
        sermonSimple = on
        SermonTools.keep(simple: on)
    }

    private static var sermonModes: [DrawingTools.Mode] { [.ball, .marker, .eraser, .lasso] }

    /// The pen the simple toolbar's Pen takes up: the one pen, the ball pen.
    private var sermonPen: DrawingTools.Mode { .ball }

    private enum ToolNames { case beside, under, none }

    /// A tool by name (the full toolbar's are icons alone), with its colour under its icon.
    private func sermonToolButton(_ mode: DrawingTools.Mode, _ name: String, _ names: ToolNames) -> AnyView {
        let chosen = tools.mode == mode
        let inkless = mode == .eraser || mode == .lasso  // no colour under these
        let colour = Capsule()
            .fill(inkless ? Color.clear : Color(hex: DrawingFormat.shades(tools.presets(mode).currentColor).light))
            .overlay(Capsule().stroke(inkless ? .clear : Color.primary.opacity(0.2), lineWidth: 0.5))
            .frame(width: 18, height: 3)
        return AnyView(Button { tools.select(mode) } label: {
            Group {
                switch names {
                case .beside:
                    HStack(spacing: 6) {
                        VStack(spacing: 3) { Image(systemName: Self.symbol(mode)).font(.system(size: 18, weight: .medium)).frame(height: 22); colour }
                        Text(name).font(.callout.weight(.medium)).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 10)
                case .under:
                    VStack(spacing: 2) {
                        Image(systemName: Self.symbol(mode)).font(.system(size: 16, weight: .medium)).frame(height: 18)
                        colour
                        Text(name).font(.system(size: 10, weight: .medium)).lineLimit(1).fixedSize()
                    }
                    .frame(width: 64)
                case .none:
                    VStack(spacing: 3) { Image(systemName: Self.symbol(mode)).font(.system(size: 19, weight: .medium)).frame(height: 22); colour }
                        .frame(width: 40)
                }
            }
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 9).fill(chosen ? Theme.accentWash : .clear))
            .contentShape(Rectangle())
        }
        .help(Self.title(mode))
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("sermonTool \(name)"))
    }

    private func allToolsButton(label: Bool) -> some View {
        Button {
            setSermonSimple(false)
            if pageOnly { setPageOnly(false) }  // the full toolbar's rows are in the head
        } label: {
            Group {
                if label {
                    Label("All tools", systemImage: "square.grid.2x2").labelStyle(.titleAndIcon).font(.callout).padding(.horizontal, 8)
                } else {
                    Image(systemName: "square.grid.2x2").font(.system(size: 17)).frame(width: 36)
                }
            }
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .fixedSize()
        .help("All the drawing tools: the lasso, Text, both pens, the paper and more (⋯ › \(simpleToolsName) comes back)")
        .accessibilityLabel("All tools")
        .accessibilityIdentifier("sermonAllTools")
    }

    /// In the full toolbar on a capture page, where it's wide enough to have no ⋯: back to simple.
    private var simpleToolsButton: some View {
        Button { setSermonSimple(true) } label: {
            Label(simpleToolsName, systemImage: "rectangle.compress.vertical").labelStyle(.titleAndIcon).font(.callout)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
                .contentShape(Rectangle())
        }
        .fixedSize()
        .help(journal == nil ? "The simple sermon toolbar: Pen, Highlighter, Eraser and Undo, by name" : "The simple toolbar: Pen, Highlighter, Eraser and Undo, by name")
        .accessibilityIdentifier("sermonSimpleTools")
    }

    /// The simple toolbar's name in the menus: a sermon's, and on a journal day's page (which has the same
    /// simple tools) not called one (lane journal).
    private var simpleToolsName: String { journal == nil ? "Simple Sermon Tools" : "Simple Tools" }

    #if DEBUG
    /// WOL_DRAWING_OPEN's lane C2 steps: c2-alltools, c2-simple (kept for this run only in a debug
    /// copy), c2-marker; and the redesign's sermon tabs: tab-text, tab-points, tab-questions,
    /// tab-prayer (a tab open over the page, as a tap on it opens it).
    private func debugSermonToolsStep(_ step: String) {
        switch step {
        case "c2-alltools": setSermonSimple(false)
        case "c2-simple": setSermonSimple(true)
        case "c2-marker": tools.select(.marker)
        case let t where t.hasPrefix("tab-"):
            if let tab = SermonTab(rawValue: String(t.dropFirst(4))), selectedSermonTab != tab { chooseSermonTab(tab) }
        default: break
        }
    }
    #endif
}

/// The head's Pen and Page only: their icon and name, or the icon alone in a narrow box (lane S2
/// step 3), chosen as the box's width changes.
private struct HeadLabelStyle: LabelStyle {
    let iconOnly: Bool

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 5) { configuration.icon; configuration.title }
        }
    }
}

/// A page, and whether it's in its sermon's capture, as CapturePageWatch found it.
private struct CapturePageFound: Equatable {
    var page: AppModel.CapturePageKey?
    var capture: Bool
}

/// Works out whether the box's page is in its sermon's capture (AppModel.isCapturePage) and tells
/// the box when the page or the answer changes. A view of its own (2026-10-12), so what can move a
/// page out of the capture redraws this alone, not the whole box: the entry it fetches, and the
/// study's changes (the page moved to another part, its entry put away or arriving by sync, each
/// bumping the revision). The page's words changing as they're typed don't redraw it at all.
private struct CapturePageWatch: View, Equatable {
    @Environment(AppModel.self) private var model
    let page: AppModel.CapturePageKey?
    @Binding var found: CapturePageFound?

    nonisolated static func == (a: Self, b: Self) -> Bool { a.page == b.page }

    var body: some View {
        let _ = model.revision
        Color.clear
            .onChange(of: CapturePageFound(page: page, capture: model.isCapturePage(page)), initial: true) { _, now in
                if found != now { found = now }
            }
    }
}

/// Lane w1-ink: a scope of its own for what follows each stroke. Its content is worked out in this view's body, so
/// what the content reads (`controller.changes`, the save status) is this view's to hear, and a stroke works out
/// this view alone, not the drawing box around it (`DrawingSheet.strokeWatcher`, its Done button and save status).
struct BoxStrokeScope<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}
