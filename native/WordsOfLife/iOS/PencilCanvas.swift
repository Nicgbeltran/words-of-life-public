import PencilKit
import SwiftUI

/// PencilKit's canvas: low latency, Apple Pencil pressure, and palm rejection. Fingers scroll once
/// a Pencil has written on this iPad (or with the system's "Only Draw with Apple Pencil"), unless
/// Draw with Finger is on (DrawingInput); in the simulator anything draws.
///
/// The drawing lives in the shared format's own space, 1000 points wide (more when room was added at
/// the sides), and the canvas zooms it, moving the way GoodNotes does: pinch to zoom (from half, or
/// the whole of a wider page, to five times the width that fits,
/// settling on the fitted width when close to it), drag the page in any direction once Apple
/// Pencil has written (fingers then only move it), double-tap the page with a finger to zoom in
/// there or back out, double-tap with two fingers to undo and with three to redo. Pens are sized
/// in the page's units, so writing while zoomed in writes smaller, as on paper. The lasso, held
/// shapes, the filtered eraser and the Zoom Window are CanvasTools'.
struct DrawingCanvas: UIViewRepresentable {
    let initial: DrawingData?
    let tools: DrawingTools
    let controller: DrawingController
    /// Dark paper in Dark Mode; otherwise the page is white, and PencilKit keeps the inks as chosen.
    var darkPaper = false
    /// Dim paper: dark whatever the system appearance, for a dim room (this device only).
    var dim = false
    /// The Zoom Window's strip is open along the bottom.
    var zoomWindow = false
    /// PencilKit's ruler is on the page (PenGestureViews' Ruler).
    var ruler = false

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    /// The canvas over its paper. The paper sits behind the canvas, not inside it (PencilKit's zoom
    /// moves what is inside), and follows its scrolling and zoom.
    /// PencilKit's own menu (Select All, Insert Space) came up over the page on the author's iPad
    /// (2026-10-05). The lasso (CanvasTools) does selecting here, so the canvas offers neither.
    /// It offers Paste instead, whenever there are words to paste (2026-10-06: the author couldn't
    /// paste a verse into his handwriting): in that menu, the one a finger's long press brings up,
    /// and ⌘V. The system's own Paste reads the pasteboard without asking permission.
    final class QuietCanvas: PKCanvasView {
        /// Pastes words onto the page, at a point in units (where the menu was asked for) or nil.
        var pasteWords: ((String, CGPoint?) -> Void)?
        /// Where the page's menu was last asked for, in units.
        var menuPoint: CGPoint?
        /// True while a text box is being typed in: PencilKit takes first responder when touched,
        /// which would end the typing at the very tap that started it.
        var keepsTyping: (() -> Bool)?

        override var canBecomeFirstResponder: Bool { !(keepsTyping?() ?? false) }

        /// Gone with the Pencil still over it (the writing moved to another zone, the box or the board's tab closed): UIKit
        /// may never send the hover's end, and a flag left on would keep every finger off the board's cards.
        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil { BoardPencilHover.shared.canvas(ObjectIdentifier(self).hashValue, false) }
        }

        /// PencilKit's own selection interaction answers a finger's tap a moment later by making its
        /// tiled view first responder, which ended typing in a text box (2026-10-06, found by a UI
        /// test), and offers only the Select All / Insert Space menu refused above. The lasso and the
        /// page's own menu (Paste) do its work here, so it goes, wherever PencilKit has put it.
        func dropSelectionInteraction() {
            var views: [UIView] = [self]
            while let view = views.popLast() {
                for interaction in view.interactions where NSStringFromClass(type(of: interaction)).contains("PKSelectionInteraction") {
                    view.removeInteraction(interaction)
                }
                views += view.subviews
            }
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            let name = NSStringFromSelector(action).lowercased()
            if name == "selectall:" || name.contains("insertspace") { return false }
            if action == #selector(UIResponderStandardEditActions.paste(_:)) {
                return pasteWords != nil && UIPasteboard.general.hasStrings
            }
            return super.canPerformAction(action, withSender: sender)
        }

        /// The page's three-finger swipes are its own (PenGesturesPad.swift); the system's would undo twice.
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

        override func paste(_ sender: Any?) {
            guard let words = UIPasteboard.general.string else { return }
            pasteWords?(words, menuPoint)
            menuPoint = nil
        }
    }

    final class Host: UIView {
        let canvas = QuietCanvas()
        let paper = PaperView()
        /// After each layout: a new width (the iPad's divider moved, or the iPad turned) re-fits the
        /// page, which updateUIView alone wouldn't hear of.
        var onLayout: (() -> Void)?
        /// On the study board, the part of the canvas that shows (DrawingController.boardCanvasClip): a touch
        /// outside it goes on to what's there (the box's bars, the board's toolbar), never to the canvas.
        var clip: (() -> CGRect?)?
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            if let shown = clip?(), !shown.contains(point) { return false }
            return super.point(inside: point, with: event)
        }
        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            // Around the page when zoomed out: a grey desk, as in GoodNotes.
            backgroundColor = UIColor { trait in UIColor(hex: trait.userInterfaceStyle == .dark ? "#111614" : "#e4e7eb") }
            addSubview(paper)
            canvas.frame = bounds
            canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            addSubview(canvas)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    func makeUIView(context: Context) -> Host {
        let c = context.coordinator
        let host = Host()
        let canvas = host.canvas
        // Draw with Finger, or Apple Pencil only once it has been used here (PenGesturesPad.swift).
        canvas.drawingPolicy = PadPenGestures.drawingPolicy(fingerDraws: tools.fingerDraws, pencilSeen: controller.pencilSeen)
        canvas.alwaysBounceVertical = true
        canvas.bouncesZoom = true
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.delegate = c
        // Once Apple Pencil touches the box, only the Pencil draws and fingers scroll (as on the web),
        // unless Draw with Finger is on; this device remembers it (DrawingInput).
        let pencilSeen = { [weak canvas, weak controller, weak c] in
            guard let canvas, let controller, !controller.pencilSeen else { return }
            controller.pencilSeen = true
            DrawingInput.notePencilUsed()
            canvas.drawingPolicy = PadPenGestures.drawingPolicy(fingerDraws: c?.tools.fingerDraws ?? false, pencilSeen: true)
        }
        canvas.addGestureRecognizer(PencilWatcher(seen: pencilSeen))
        c.extras.pencilSeen = pencilSeen
        c.extras.pencilDelegate = c
        // Double-tap (and Apple Pencil Pro's squeeze) do what the iPad's Apple Pencil settings say.
        canvas.addInteraction(UIPencilInteraction(delegate: c))
        // Finger taps: one finger twice zooms; two fingers twice undo; three fingers twice redo.
        for (fingers, action) in [(1, #selector(Coordinator.zoomTap(_:))), (2, #selector(Coordinator.undoTap)), (3, #selector(Coordinator.redoTap))] {
            let tap = UITapGestureRecognizer(target: c, action: action)
            tap.numberOfTapsRequired = 2
            tap.numberOfTouchesRequired = fingers
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            tap.cancelsTouchesInView = false
            tap.delegate = c
            canvas.addGestureRecognizer(tap)
            if fingers == 1 { c.zoomTapRecognizer = tap }
        }
        // A finger's long press on the page (while fingers don't draw, or with the lasso) brings
        // up the page's menu, with Paste in it.
        let press = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.pressed(_:)))
        press.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        press.cancelsTouchesInView = false
        press.delegate = c
        canvas.addGestureRecognizer(press)
        c.pressRecognizer = press
        let menu = UIEditMenuInteraction(delegate: c)
        canvas.addInteraction(menu)
        c.menu = menu
        canvas.pasteWords = { [weak c] words, at in c?.pasteText(words, at: at) }
        canvas.keepsTyping = { [weak c] in c?.extras.editing != nil }
        c.canvas = canvas
        c.paper = host.paper
        host.onLayout = { [weak c] in c?.layout() }
        host.clip = { [weak controller] in controller?.boardCanvasClip }
        c.initial = initial
        controller.surface = c
        c.extras.install(in: host, canvas: canvas)
        c.gestures.install(on: canvas, extras: c.extras, setDrawing: { [weak c] in c?.setDrawing($0) })
        // A finger's double-tap on a text box types in it rather than zooming.
        if let fingers = c.extras.fingerRecognizer { c.zoomTapRecognizer?.require(toFail: fingers) }
        // On a study board, writing in a zone (lane board-fill-pan): the zone's canvas has nothing of its own to
        // scroll, so a finger's drag (two fingers where fingers draw) pans the board under it, as a finger scrolls
        // a sermon's page. On only while a zone is written in (`updateUIView`).
        let boardPan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.boardPanned(_:)))
        boardPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        boardPan.maximumNumberOfTouches = 2
        boardPan.delegate = c
        boardPan.isEnabled = false
        // A finger on a text box or a choice moves that, not the board.
        if let fingers = c.extras.fingerRecognizer { boardPan.require(toFail: fingers) }
        canvas.addGestureRecognizer(boardPan)
        c.boardPanRecognizer = boardPan
        // A single tap waits to see it isn't the first of a double-tap (which zooms).
        if let zoomTap = c.zoomTapRecognizer { c.extras.pageTapRecognizer.require(toFail: zoomTap) }
        c.extras.setDrawingUndoing = { [weak c] in c?.setDrawing($0, undoTo: $1) }
        c.extras.appendOwnStrokes = { [weak c] in c?.appendOwnStrokes($0) }
        canvas.dropSelectionInteraction()
        // A stroke of the app's own ink (OwnInk.swift) is a stroke to the pen gestures too.
        c.extras.aroundOwnStroke = { [weak c] add in
            c?.gestures.began()
            c?.gestures.ended()
            add()
            c?.gestures.drawingChanged()
        }
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        let c = context.coordinator
        let canvas = host.canvas
        let geometryChanged = c.tools.width != tools.width || c.tools.height != tools.height || c.tools.paper != tools.paper
        c.tools = tools
        let policy = PadPenGestures.drawingPolicy(fingerDraws: tools.fingerDraws, pencilSeen: controller.pencilSeen)
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
        c.gestures.tools = tools
        if canvas.isRulerActive != ruler { canvas.isRulerActive = ruler }
        // Book notes on a study board (lane study-board-zones): no paper or desk, the board under the ink.
        let seeThrough = controller.boardSeeThrough
        if host.paper.isHidden != seeThrough {
            host.paper.isHidden = seeThrough
            host.backgroundColor = seeThrough ? .clear : UIColor { trait in UIColor(hex: trait.userInterfaceStyle == .dark ? "#111614" : "#e4e7eb") }
        }
        // A new board fit (Book notes at another zoom) lays the page out again.
        if c.laidOutBoardFit != controller.boardFit { DispatchQueue.main.async { c.layout() } }
        // On a study board (lane board-finger-cards): the card recognizer, the Pencil clock and hover, installed once, on
        // a board's box only. A finger moves and sizes cards under Book notes only, and only where fingers scroll.
        if controller.boardFit != nil, !c.boardCardsInstalled { c.installBoardCards(host: host, canvas: canvas) }
        if let card = c.boardCardRecognizer {
            let cardsWanted = seeThrough && controller.boardFit != nil && PadPenGestures.fingersScroll(policy: policy)
            if card.isEnabled != cardsWanted { card.isEnabled = cardsWanted }
        }
        // A zone written in on a study board: a finger pans the board (lane board-fill-pan), and the canvas doesn't
        // rubber-band under it.
        let zoneOnBoard = controller.boardFit != nil && !seeThrough
        if let pan = c.boardPanRecognizer {
            if pan.isEnabled != zoneOnBoard { pan.isEnabled = zoneOnBoard }
            let least = policy == .pencilOnly ? 1 : 2
            if pan.minimumNumberOfTouches != least { pan.minimumNumberOfTouches = least }
        }
        if canvas.alwaysBounceVertical == zoneOnBoard { canvas.alwaysBounceVertical = !zoneOnBoard }
        let wantedStyle: UIUserInterfaceStyle = dim ? .dark : darkPaper ? .unspecified : .light
        if host.overrideUserInterfaceStyle != wantedStyle { host.overrideUserInterfaceStyle = wantedStyle }
        if !c.isLoaded || geometryChanged {
            DispatchQueue.main.async { c.layout() }
        }
        // Widths are in the page's units (the drawing's own space), whatever the zoom.
        let toolKey = Coordinator.ToolKey(mode: tools.mode, color: tools.color, size: tools.size, eraserStyle: tools.eraserStyle)
        if c.appliedToolKey != toolKey {
            c.appliedToolKey = toolKey
            let named = TimingWork.started()
            defer { TimingWork.add(.toolApply, since: named) }
            switch tools.mode {
            case .eraser:
                canvas.tool = tools.eraserStyle == .stroke ? PKEraserTool(.vector) : PKEraserTool(.bitmap, width: tools.size)
            case .marker:
                canvas.tool = PKInkingTool(.marker, color: PencilConversion.inkColor(tools.color), width: tools.size)
            case .pen, .ball:
                // The shared format's pen is size × (0.35 + 0.95 × pressure) wide: at middle pressure, 0.825 × size.
                // The ball pen's even ink draws that width however hard the Pencil presses.
                canvas.tool = PKInkingTool(tools.mode == .ball ? .monoline : .pen, color: PencilConversion.inkColor(tools.color),
                                           width: tools.size * 0.825)
            case .brush:
                // The app's own ink draws the brush (OwnInk); PencilKit's pen is the nearest for the
                // Zoom Window's strip and the Pencil's hover, at the brush's middle width.
                canvas.tool = PKInkingTool(.pen, color: PencilConversion.inkColor(tools.color),
                                           width: DrawingFormat.penWidth(tool: "brush", size: tools.size, pressure: 0.5))
            case .pencil:
                // PencilKit's own pencil: graphite's grain, darker as it's pressed, broad when the Pencil tilts.
                canvas.tool = PKInkingTool(.pencil, color: PencilConversion.inkColor(tools.color), width: tools.size * PencilConversion.pencilWidth)
            case .lasso, .text, .shapes, .tape, .laser:
                break  // CanvasTools takes the touches; PencilKit's own drawing is off
            }
        }
        c.extras.update(tools: tools, zoomWindow: zoomWindow)
    }

    /// Last scroll corner and relative zoom remembered per page id during this session.
    @MainActor private static var savedViewports: [String: (corner: CGPoint, relativeZoom: CGFloat)] = [:]

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate,
                             UIEditMenuInteractionDelegate, DrawingSurface {
        struct ToolKey: Equatable {
            let mode: DrawingTools.Mode
            let color: String
            let size: Double
            let eraserStyle: DrawingTools.EraserStyle
        }
        let controller: DrawingController
        weak var canvas: QuietCanvas?
        weak var paper: PaperView?
        weak var zoomTapRecognizer: UITapGestureRecognizer?
        weak var pressRecognizer: UILongPressGestureRecognizer?
        /// A finger's drag on a zone's canvas, panning the study board (lane board-fill-pan).
        weak var boardPanRecognizer: UIPanGestureRecognizer?
        /// A finger moving or sizing a Study Board card under Book notes (lane board-finger-cards), once installed.
        weak var boardCardRecognizer: BoardCardGesture?
        private(set) var boardCardsInstalled = false
        /// A card drag under way that hasn't ended: a reset or a cancel puts its card back.
        private var cardDragLive = false
        private weak var heldPicture: UIView?
        var menu: UIEditMenuInteraction?
        var tools = DrawingTools()
        var appliedToolKey: ToolKey?
        private var loaded = false
        var isLoaded: Bool { loaded }
        private var loadedStrokes = PencilConversion.LoadedStrokes()
        /// The lowest the foot of the ink's outline has been since the page loaded (nil: no ink yet),
        /// set from the page as it loads: the page is asked to grow only when the ink goes lower than
        /// that (DrawingFormat.room(below:was:)). Never raised again by what takes ink off for a while
        /// (the lasso's lift, the eraser and its Undo): ink put back where it was is not ink moved down.
        private var lowestInk: Double?
        private var laidOutSize: CGSize = .zero
        /// The zoom at which the page fills the canvas's width.
        private var fit: CGFloat = 1
        /// The board fit the page was last laid out at (lane study-board-zones).
        var laidOutBoardFit: Double?
        var initial: DrawingData?
        /// The lasso, held shapes, the filtered eraser and the Zoom Window.
        lazy var extras: CanvasTools = {
            let tools = CanvasTools(controller: controller)
            tools.loadedStrokeValues = { [weak self] drawing in
                guard let self else { return [] }
                return self.loadedStrokes.strokes(drawing, width: DrawingFormat.width, height: self.tools.height,
                    pageWidth: self.tools.width, clampingToPage: false)
            }
            return tools
        }()
        /// Scribble to Erase, Circle to Lasso, three-finger swipes, the laser's hover.
        lazy var gestures = PadPenGestures(controller: controller)

        init(controller: DrawingController) { self.controller = controller }

        /// Fits the page to the canvas width (keeping the zoom it had, relatively, after a resize),
        /// and loads the drawing being edited once it has a width.
        ///
        /// A new size (the iPad turned, the window or the divider beside the chapter moved, the
        /// toolbar took another row) keeps the part of the page that was at the view's top left
        /// there. Setting `zoomScale` alone zooms about the old middle of the view and leaves the
        /// offset wherever that puts it, so each resize moved the page a little further off, down and
        /// to the side (2026-10-06: 250 page units to the right after three resizes at 200%).
        func layout() {
            guard let canvas, canvas.bounds.width > 0 else { return }
            let size = canvas.bounds.size
            let resized = abs(size.width - laidOutSize.width) > 0.5 || abs(size.height - laidOutSize.height) > 0.5
            let refit = laidOutBoardFit != controller.boardFit
            laidOutBoardFit = controller.boardFit
            UIView.performWithoutAnimation {
                if abs(size.width - laidOutSize.width) > 0.5 || refit {
                    let first = laidOutSize.width == 0
                    let relative = first ? 1 : canvas.zoomScale / fit
                    let corner = first ? .zero : pagePoint(at: .zero)
                    // On the study board (lane study-board-zones) the canvas is the zone's own size at the
                    // board's zoom: the zone's width fills it.
                    fit = size.width / CGFloat(controller.boardFit ?? DrawingFormat.width)
                    setZoomRange()
                    canvas.zoomScale = min(max(fit * relative, canvas.minimumZoomScale), canvas.maximumZoomScale)
                    sizeContent()
                    show(corner)
                } else {
                    setZoomRange()  // the page may have grown sideways
                }
                laidOutSize = size
                if !loaded {
                    loaded = true
                    // The page given to the canvas, timed for a launch that restores the box (LaunchPhases.swift).
                    let phase = LaunchPhases.begin(.canvas)
                    defer { LaunchPhases.end(phase); LaunchPhases.mark(.canvas) }
                    if let initial {
                        PagePhotos.prewarm(PagePhotos.uids(in: initial))
                        let shown = PencilConversion.pencilKit(initial, width: DrawingFormat.width)
                        // Before the canvas takes it: its own change must not count as ink moved down.
                        lowestInk = shown.strokes.isEmpty || shown.bounds.isNull ? nil : Double(shown.bounds.maxY)
                        canvas.drawing = shown
                        loadedStrokes = PencilConversion.LoadedStrokes(initial.strokes, shown: canvas.drawing)
                        extras.loadTexts(initial.texts)
                        extras.loadObjects(shapes: initial.shapes, tapes: initial.tapes)
                    }
                    controller.baseline = strokes()
                    controller.baselineTexts = texts()
                    controller.baselineShapes = shapes()
                    controller.baselineTapes = tapes()
                    controller.checkedInk(false, at: controller.changes)  // w1-ink: the page as loaded is its own baseline (what's shown)
                    controller.leafNativeStrokeKeys = canvas.drawing.strokes.map { String($0.path.creationDate.timeIntervalSinceReferenceDate) }
                    _ = controller.leafSnapshot(DrawingData(height: tools.height, paper: tools.paper, strokes: controller.baseline ?? [], texts: texts(), shapes: shapes(), tapes: tapes()))
                    if let key = controller.pageViewportKey, let saved = DrawingCanvas.savedViewports[key] {
                        let targetZoom = min(max(fit * saved.relativeZoom, canvas.minimumZoomScale), canvas.maximumZoomScale)
                        if abs(canvas.zoomScale - targetZoom) > 0.001 {
                            canvas.zoomScale = targetZoom
                            sizeContent()
                        }
                        show(saved.corner)
                    } else if controller.journalPage,
                              let corner = JournalBox.opening(ink: latestInk(), texts: initial?.texts ?? [],
                                                              view: CGSize(width: size.width / max(canvas.zoomScale, 0.001),
                                                                           height: size.height / max(canvas.zoomScale, 0.001))) {
                        // A journal day's page with no view remembered (the views are kept in memory only, so
                        // after a relaunch): at its latest writing, at the zoom the page opens with (lane journal).
                        // Only where the page is scrolled to, once, as a remembered view is: the page given to
                        // PencilKit above is the page as it is, never moved.
                        show(corner)
                    } else {
                        show(.zero)
                    }
                }
                sizeContent()
                // Taller or shorter (the keyboard, a row of the toolbar): still within the page.
                if resized, !canvas.isTracking, !canvas.isZooming, !canvas.isDecelerating { show(pagePoint(at: .zero)) }
            }
            #if DEBUG
            controller.debugInfo = "host \(canvas.superview?.frame ?? .zero) canvas \(canvas.frame) content \(canvas.contentSize) offset \(canvas.contentOffset) inset \(canvas.contentInset.left) zoom \(canvas.zoomScale) fit \(fit)"
            #endif
        }

        /// The page point (in the format's units) under a point of the view.
        private func pagePoint(at point: CGPoint) -> CGPoint {
            guard let canvas else { return .zero }
            let zoom = max(canvas.zoomScale, 0.001)
            return CGPoint(x: (canvas.contentOffset.x + point.x) / zoom, y: (canvas.contentOffset.y + point.y) / zoom)
        }

        /// Scrolls so that this page point is at the view's top left, as near as the page allows.
        private func show(_ corner: CGPoint) {
            guard let canvas else { return }
            let zoom = canvas.zoomScale, inset = canvas.contentInset
            let x = min(max(corner.x * zoom, -inset.left), max(-inset.left, canvas.contentSize.width + inset.right - canvas.bounds.width))
            let y = min(max(corner.y * zoom, -inset.top), max(-inset.top, canvas.contentSize.height + inset.bottom - canvas.bounds.height))
            let offset = CGPoint(x: x.rounded(), y: y.rounded())
            if canvas.contentOffset != offset { canvas.contentOffset = offset }
        }

        /// Out until a wide page shows whole, in to five times the fitted width.
        private func setZoomRange() {
            guard let canvas else { return }
            // On the study board the board zooms, never the canvas inside a zone.
            let range = controller.boardFit != nil ? 1...1 : DrawingController.zoomRange(width: tools.width)
            if canvas.minimumZoomScale != fit * range.lowerBound { canvas.minimumZoomScale = fit * range.lowerBound }
            if canvas.maximumZoomScale != fit * range.upperBound { canvas.maximumZoomScale = fit * range.upperBound }
        }

        /// The page at this zoom: as wide as the drawing's width, as tall as its height (the paper
        /// itself goes on down the screen), and centred when zoomed out past the width.
        private func sizeContent() {
            guard let canvas, let paper else { return }
            let zoom = canvas.zoomScale
            // PencilKit takes writing only inside its content, so the content goes on down to the
            // foot of the view, under all the paper that shows; writing there grows the page.
            let size = CGSize(width: CGFloat(tools.width) * zoom, height: max(CGFloat(tools.height) * zoom, canvas.bounds.height))
            if canvas.contentSize != size { canvas.contentSize = size }
            let side = max(0, (canvas.bounds.width - size.width) / 2)
            if canvas.contentInset.left != side { canvas.contentInset = UIEdgeInsets(top: 0, left: side, bottom: 0, right: side) }
            // Tall enough to fill the view below the page, even pulled past the end.
            paper.show(tools.paper, zoom: zoom, size: CGSize(width: size.width, height: max(size.height, canvas.bounds.height) + canvas.bounds.height))
            follow()
            controller.scale = zoom
            let relative = (zoom / fit * 100).rounded() / 100
            if controller.zoom != relative { controller.zoom = relative }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { sizeContent() }

        // Lane w1-ink: moving the page is named in the timing log, so its stalls aren't "no named action near it".
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { TimingLog.action("drawing box.scroll") }
        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { TimingLog.action("drawing box.zoom") }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { follow() }

        /// Keeps the paper under the page as it scrolls.
        private func follow() {
            guard let canvas, let paper else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            paper.frame.origin = CGPoint(x: -canvas.contentOffset.x, y: -canvas.contentOffset.y)
            CATransaction.commit()
            extras.refresh()
            reportView()
        }

        // MARK: Where the page is (Questions.swift's badges, the page overview)

        /// What part of the page shows, and where it sits in the view, for the question badges laid
        /// over the canvas and the overview (only those read it). Set only when it moved.
        private func reportView() {
            guard let canvas else { return }
            let zoom = max(canvas.zoomScale, 0.001)
            let corner = pagePoint(at: .zero)
            let shown = CGRect(x: corner.x, y: corner.y, width: canvas.bounds.width / zoom, height: canvas.bounds.height / zoom)
            let origin = CGPoint(x: -canvas.contentOffset.x, y: -canvas.contentOffset.y)
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.5 }
            let v = controller.visible
            if !(near(v.minX, shown.minX) && near(v.minY, shown.minY) && near(v.width, shown.width) && near(v.height, shown.height)) {
                controller.visible = shown
            }
            if !(near(controller.pageOrigin.x, origin.x) && near(controller.pageOrigin.y, origin.y)) { controller.pageOrigin = origin }
            if abs(controller.pageScale - zoom) > 0.0005 { controller.pageScale = zoom }
            if loaded, let key = controller.pageViewportKey, fit > 0 {
                DrawingCanvas.savedViewports[key] = (corner: corner, relativeZoom: zoom / fit)
            }
        }

        var handwritingTapView: InkBaseView? { canvas }
        var pageMoving: Bool { canvas.map { $0.isDragging || $0.isDecelerating || $0.isZooming } ?? false }
        /// Lane w1-ink: between PencilKit's beginning and end of using the tool (the Pencil or a finger writing).
        private(set) var strokeUnderWay = false
        func scroll(toPage point: CGPoint) { show(point) }
        func selectionBounds() -> CGRect? { extras.selectionBox }
        func selectionLoop() -> [CGPoint]? { extras.chosenLoop }
        func latestInk() -> CGRect? { canvas?.drawing.strokes.last?.renderBounds }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            // Close to the fitted width: settle on it.
            if abs(scale / fit - 1) < 0.08, scale != fit { scrollView.setZoomScale(fit, animated: true) }
        }

        /// Writing on the page ends typing in a text box, as a tap elsewhere does.
        func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
            #if DEBUG
            // When PencilKit last finished drawing the page, for the lasso bench (CanvasTools.benchLasso).
            extras.renderedAt = CACurrentMediaTime()
            #endif
            letPictureGo()
            extras.pageDrawn()
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            TimingLog.action("drawing box.stroke")
            strokeUnderWay = true
            // A palm that began moving a card puts it back as soon as the Pencil writes (lane board-finger-cards).
            cancelCard()
            extras.commitEditing()
            gestures.began()
        }

        /// PencilKit's eraser lifted (the filtered one is CanvasTools'): Auto-deselect. A stroke
        /// written: a scribble over writing, or a loop round it (PenGesturesPad.swift)?
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            TimingLog.action("drawing box.stroke")
            strokeUnderWay = false
            if canvasView.tool is PKEraserTool { controller.erased?() }
            gestures.ended()
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            let drawing = canvas.drawing
            let strokes = drawing.strokes
            // Exactly one stroke written after the strokes there were (a Pencil's lift, a brush's, a single stroke put
            // down): what follows reads that stroke alone (lane w1-ink). Anything else reads the whole page as before.
            let appended = strokes.count == controller.leafNativeStrokeKeys.count + 1
                && (strokes.count == 1 || String(strokes[strokes.count - 2].path.creationDate.timeIntervalSinceReferenceDate) == controller.leafNativeStrokeKeys.last)
            if appended {
                controller.leafNativeStrokeKeys.append(String(strokes[strokes.count - 1].path.creationDate.timeIntervalSinceReferenceDate))
            } else {
                controller.leafNativeStrokeKeys = strokes.map { String($0.path.creationDate.timeIntervalSinceReferenceDate) }
            }
            controller.changes += 1
            extras.drawingChanged()
            extras.mainDrawingChanged()
            gestures.drawingChanged()
            let named = TimingWork.started()
            defer { TimingWork.add(.room, since: named) }
            guard !strokes.isEmpty else { return }
            // Lane w1-ink: one stroke written reads only its own outline and points, by the whole page's rule
            // (DrawingFormat.roomAfterAppend: the same answer while the page had room for what was on it).
            if appended, let stroke = strokes.last, let before = lowestInk {
                let lowest = Double(stroke.renderBounds.maxY)
                let own = stroke.renderBounds.maxY > CGFloat(tools.height) ? ownLowest([stroke]) : nil
                lowestInk = max(before, lowest)
                let height = DrawingFormat.roomAfterAppend(strokeLowest: lowest, strokeOwn: own, was: before, height: tools.height)
                if height > tools.height { controller.grow?(height) }
                return
            }
            let bounds = drawing.bounds
            guard !bounds.isNull else { return }
            // Room only when the ink goes lower than it has been. The bounds are the whole page's, a
            // stroke's width included: a full page's are past its foot already, and asked at every
            // change a stroke at its top grew it and saved a new size (lane tall-pages).
            let before = lowestInk, lowest = Double(bounds.maxY)
            lowestInk = max(before ?? lowest, lowest)
            // And whenever a stroke has a point of its own below the foot, outline moved or not: under a
            // wide stroke whose outline is already past the foot, a finer one dipping below the foot
            // got no room and was flattened onto the foot when the page was read (`strokes()`).
            let height = DrawingFormat.room(below: lowest, was: before, own: ownLowestPastFoot(strokes), height: tools.height)
            if height > tools.height { controller.grow?(height) }
        }

        /// The lowest point of their own (a path point as the page keeps it, not the outline) among the
        /// strokes whose outline reaches past the page's foot; nil when none does. Only those few are
        /// read, each as the page's saves read it (a loaded stroke exactly as kept, so one that ends on
        /// the foot reads on the foot).
        private func ownLowestPastFoot(_ strokes: [PKStroke]) -> Double? {
            let foot = CGFloat(tools.height)
            let low = strokes.filter { $0.renderBounds.maxY > foot }
            guard !low.isEmpty else { return nil }
            return ownLowest(low)
        }

        /// The lowest own coordinate of these strokes, each read as the page's saves read it.
        private func ownLowest(_ strokes: [PKStroke]) -> Double? {
            let read = loadedStrokes.strokes(PKDrawing(strokes: strokes), width: DrawingFormat.width, height: tools.height,
                                             pageWidth: tools.width, clampingToPage: false)
            return read.flatMap(\.points).compactMap { $0.count > 1 ? $0[1] : nil }.max()
        }

        #if DEBUG
        /// Lane w1-ink's bench (SpeedUITests.testInkOnAFullPage): strokes written from inside the app as a lift
        /// writes them (PencilKit's begin, its end, then the stroke in the drawing), pausing as a person does, each
        /// window named in the speed meter's log. Touches from XCUITest bring its accessibility pass with them,
        /// which reads every stroke on the canvas and is most of what a full page's touch bench measures.
        func benchInk(rounds: Int = 5, perRound: Int = 3) async {
            guard let canvas else { return }
            for round in 0..<rounds {
                for line in 0..<perRound {
                    SpeedMeter.mark("stroke")
                    canvasViewDidBeginUsingTool(canvas)
                    try? await Task.sleep(for: .milliseconds(150))
                    let y = 300 + Double(line) * 50 + Double(round) * 12
                    let points = (0...24).map { k in [120 + Double(k) * 9, y + Double(k) * 0.5, 0.5] }
                    let data = DrawingData(height: tools.height, paper: tools.paper,
                                           strokes: [DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: points)])
                    let written = PencilConversion.pencilKit(data, width: DrawingFormat.width).strokes
                    canvasViewDidEndUsingTool(canvas)
                    canvas.drawing.strokes.append(contentsOf: written)
                    try? await Task.sleep(for: .milliseconds(350))
                }
                SpeedMeter.mark("pause")
                try? await Task.sleep(for: .seconds(1.7))
            }
            SpeedMeter.mark("ink-done")
        }
        #endif

        /// The page's marks changed alone (a mark's kind): one step on the canvas's UndoManager, as a
        /// lasso move's marks are.
        func marksChanged(_ before: [QuestionMark]) {
            if let undo = canvas?.undoManager { controller.registerMarksUndo(before, undo: undo) }
        }

        // A lasso move under way is put back first (CanvasTools.cancelDrag): what it lifted must
        // still be where its indices say when it's put down.
        func undo() {
            TimingLog.action("drawing box.undo")
            extras.cancelDrag()
            let before = drawing(width: tools.width, height: tools.height, paper: tools.paper)
            canvas?.undoManager?.undo()
            controller.leafObjectsRestored(from: before, to: drawing(width: tools.width, height: tools.height, paper: tools.paper))
            controller.changes += 1
        }
        func redo() {
            extras.cancelDrag()
            let before = drawing(width: tools.width, height: tools.height, paper: tools.paper)
            canvas?.undoManager?.redo()
            controller.leafObjectsRestored(from: before, to: drawing(width: tools.width, height: tools.height, paper: tools.paper))
            controller.changes += 1
        }
        func clear() {
            extras.deselect()
            setDrawing(PKDrawing())
            extras.setTexts([])
            extras.setShapes([])
            extras.setTapes([])
        }

        /// Fast incremental append for OwnInk strokes: avoids converting all existing strokes on the
        /// page twice per lift while keeping full Undo support.
        func addStrokes(_ strokes: [DrawingData.Stroke]) {
            guard page != nil, !strokes.isEmpty else { return }
            let data = DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: strokes)
            appendOwnStrokes(PencilConversion.pencilKit(data, width: DrawingFormat.width).strokes)
        }

        func appendOwnStrokes(_ added: [PKStroke]) {
            guard let canvas, !added.isEmpty else { return }
            let old = canvas.drawing
            canvas.drawing = PKDrawing(strokes: old.strokes + added)
            canvas.undoManager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated { target.setDrawing(old) }
            }
            controller.changes += 1
        }

        /// Replaces the drawing as one step to undo (PencilKit registers its own strokes, not this),
        /// which goes back to `undoTo` when given (a lasso move's: the page before the lift, not the
        /// canvas's drawing without the lifted strokes), else to the drawing as it was.
        func setDrawing(_ drawing: PKDrawing, undoTo: PKDrawing? = nil, leafSnapshot: LeafCanvasSnapshot? = nil) {
            guard let canvas else { return }
            let old = undoTo ?? canvas.drawing
            let before = DrawingData(height: tools.height, paper: tools.paper, strokes: loadedStrokes.strokes(old, width: DrawingFormat.width, height: tools.height, pageWidth: tools.width, clampingToPage: false))
            let oldSnapshot = controller.leafSnapshot(before, kinds: ["stroke"])
            canvas.drawing = drawing
            if let leafSnapshot { controller.leafHistory.restore(leafSnapshot) }
            else {
                let after = DrawingData(height: tools.height, paper: tools.paper, strokes: loadedStrokes.strokes(drawing, width: DrawingFormat.width, height: tools.height, pageWidth: tools.width, clampingToPage: false))
                _ = controller.leafSnapshot(after, kinds: ["stroke"])
            }
            canvas.undoManager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated { target.setDrawing(old, leafSnapshot: oldSnapshot) }
            }
            controller.changes += 1
        }

        func perform(_ action: DrawingController.SelectionAction) { extras.perform(action) }
        /// The page's strokes as they are: during a lasso move, the page as it was at the lift (the
        /// lifted strokes are off the canvas then, in the picture that follows the drag), so a
        /// recovery copy, a save or a check made mid-drag never misses them.
        private var page: PKDrawing? { extras.liftedFrom ?? canvas?.drawing }
        var isEmpty: Bool { (page?.strokes.isEmpty ?? true) && extras.texts.isEmpty && extras.shapes.isEmpty && extras.tapes.isEmpty }
        /// Any ink at all: strokes, shapes or tape (a template's printed text boxes aren't).
        var hasStrokes: Bool { !(page?.strokes.isEmpty ?? true) || !extras.shapes.isEmpty || !extras.tapes.isEmpty }
        func texts() -> [DrawingData.Text] { extras.savedTexts }
        func shapes() -> [DrawingData.Shape] { extras.shapes }
        func tapes() -> [DrawingData.Tape] { extras.tapes }

        func strokes() -> [DrawingData.Stroke] {
            guard let page else { return [] }
            // A zone's ink past its edge is kept where it was drawn, never clamped (lane study-board-zones).
            return loadedStrokes.strokes(page, width: DrawingFormat.width, height: tools.height, pageWidth: tools.width,
                                         clampingToPage: !DrawingFormat.isZone(tools.paper))
        }

        /// PencilKit's drawing is a value: copied now, converted whenever the closure runs.
        func strokeSnapshot() -> () -> [DrawingData.Stroke] {
            guard let page else { return { [] } }
            let drawing = page, height = tools.height, pageWidth = tools.width, loadedStrokes = loadedStrokes
            let clamping = !DrawingFormat.isZone(tools.paper)
            return { loadedStrokes.strokes(drawing, width: DrawingFormat.width, height: height, pageWidth: pageWidth, clampingToPage: clamping) }
        }

        /// Room added above or to the left: move the strokes with replacement ancestry;
        /// Undo restores their exact earlier identities as well as their positions.
        func shift(dx: Double, dy: Double) {
            guard let canvas, dx != 0 || dy != 0 else { return }
            holdPicture()
            extras.cancelDrag()
            extras.shiftTexts(dx: dx, dy: dy)
            extras.shiftObjects(dx: dx, dy: dy)
            guard !canvas.drawing.strokes.isEmpty else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.letPictureGo() }
                return
            }
            let old = canvas.drawing
            let shifted = old.transformed(using: CGAffineTransform(translationX: dx, y: dy))
            // The ink moves with the page (Add room above): that isn't ink moved down on it.
            lowestInk = lowestInk.map { $0 + dy }
            let before = DrawingData(height: tools.height, paper: tools.paper, strokes: loadedStrokes.strokes(old, width: DrawingFormat.width, height: DrawingFormat.maxHeight, pageWidth: DrawingFormat.maxWidth))
            let after = DrawingData(height: tools.height, paper: tools.paper, strokes: loadedStrokes.strokes(shifted, width: DrawingFormat.width, height: DrawingFormat.maxHeight, pageWidth: DrawingFormat.maxWidth))
            controller.leafObjectsEdited(from: before, to: after, snapshot: controller.leafSnapshot(before, kinds: ["stroke"]))
            // setDrawing's Undo restores the actual before snapshot, rather than manufacturing
            // another replacement by applying an inverse translation.
            setDrawing(shifted, undoTo: old)
        }

        /// Room above or to the left moves the words at once, the marks a frame later and PencilKit's ink
        /// only once it has drawn, so for a moment they stood apart ("moving the question box to a random
        /// spot and then it coming back", 2026-11-04). A picture of the page stands in until the ink is
        /// drawn, and they all move together. It takes no touches, and goes by itself if no drawing comes.
        private func holdPicture() {
            guard heldPicture == nil, let canvas, let window = canvas.window,
                  let picture = window.snapshotView(afterScreenUpdates: false) else { return }
            let frame = canvas.convert(canvas.bounds, to: window)
            let held = UIView(frame: frame)
            held.clipsToBounds = true
            held.isUserInteractionEnabled = false
            picture.frame.origin = CGPoint(x: -frame.minX, y: -frame.minY)
            held.addSubview(picture)
            window.addSubview(held)
            heldPicture = held
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak held] in held?.removeFromSuperview() }
        }

        private func letPictureGo() {
            guard let held = heldPicture else { return }
            DispatchQueue.main.async { held.removeFromSuperview() }
        }

        // MARK: Pasting words

        /// A finger held on the page: the page's menu there, with Paste (QuietCanvas) when there are
        /// words to paste.
        @objc func pressed(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let canvas, UIPasteboard.general.hasStrings else { return }
            let at = press.location(in: canvas)
            canvas.menuPoint = CGPoint(x: at.x / canvas.zoomScale, y: at.y / canvas.zoomScale)
            canvas.becomeFirstResponder()
            menu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: at))
        }

        func pasteText(_ text: String, at: CGPoint?) { extras.pasteText(text, at: at) }
        func addText(_ text: String, style: TextStyle) { extras.pasteText(text, at: nil, style: style, atEnd: true) }
        func addPassage(_ passage: PagePassage, style: TextStyle) { extras.addPassage(passage, style: style) }
        @discardableResult
        func addBehaviour(_ words: String, stage: Int) -> Bool { extras.addBehaviour(words, stage: stage) }
        func addPhotos(_ photos: [PagePhotos.Placed]) { extras.addPhotos(photos) }

        /// The page's menu: what the responder chain offers (Paste, from QuietCanvas); should the
        /// system not offer it there, a Paste of our own.
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            func offersPaste(_ elements: [UIMenuElement]) -> Bool {
                elements.contains { element in
                    if let command = element as? UICommand { return command.action == #selector(UIResponderStandardEditActions.paste(_:)) }
                    if let menu = element as? UIMenu { return offersPaste(menu.children) }
                    return false
                }
            }
            guard !offersPaste(suggestedActions), UIPasteboard.general.hasStrings else { return UIMenu(children: suggestedActions) }
            let paste = UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
                guard let self, let canvas = self.canvas, let words = UIPasteboard.general.string else { return }
                self.pasteText(words, at: canvas.menuPoint)
                canvas.menuPoint = nil
            }
            return UIMenu(children: [paste] + suggestedActions)
        }

        // MARK: Moving about

        /// Zooms to `relative` times the fitted width, keeping the middle of the view where it is.
        func zoom(to relative: CGFloat) {
            guard let canvas else { return }
            let range = DrawingController.zoomRange(width: tools.width)
            let target = min(max(relative, range.lowerBound), range.upperBound) * fit
            let middle = CGPoint(x: canvas.bounds.midX / canvas.zoomScale, y: canvas.bounds.midY / canvas.zoomScale)
            zoom(target, around: middle)
        }

        /// Zooms so that `point` (in the page's units) sits in the middle of the view.
        private func zoom(_ target: CGFloat, around point: CGPoint) {
            guard let canvas else { return }
            let size = CGSize(width: canvas.bounds.width / target, height: canvas.bounds.height / target)
            canvas.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }

        /// GoodNotes' double-tap on the page: in to twice the fitted width there, or back to fitting.
        @objc func zoomTap(_ tap: UITapGestureRecognizer) {
            guard let canvas else { return }
            if abs(canvas.zoomScale / fit - 1) > 0.05 {
                canvas.setZoomScale(fit, animated: true)
            } else {
                let at = tap.location(in: canvas)
                zoom(fit * 2, around: CGPoint(x: at.x / canvas.zoomScale, y: at.y / canvas.zoomScale))
            }
        }

        /// The study board pans by the drag, in the window's points (the canvas moves with the board under it).
        @objc func boardPanned(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: nil)
            switch g.state {
            case .began:
                // Two fingers where fingers draw: the first finger's stroke is dropped, not left as a dot.
                if let canvas, canvas.drawingPolicy != .pencilOnly {
                    canvas.drawingGestureRecognizer.isEnabled = false
                    canvas.drawingGestureRecognizer.isEnabled = true
                }
            case .changed: controller.boardPanBy?(CGSize(width: t.x, height: t.y), false)
            case .ended, .cancelled, .failed: controller.boardPanBy?(CGSize(width: t.x, height: t.y), true)
            default: break
            }
        }

        // MARK: A finger on a Study Board card (lane board-finger-cards, decision 265)

        /// The card recognizer, the Pencil clock and the Pencil's hover, on a board's box (once, from updateUIView).
        /// The recognizer takes fingers only, so the Pencil writes over cards and grips exactly as before; the scroll and
        /// the page's tap wait on it only over a card (it fails at once anywhere else).
        func installBoardCards(host: Host, canvas: QuietCanvas) {
            boardCardsInstalled = true
            // The Pencil clock: when the Pencil last touched, any tool; its touch-down puts back a card a finger holds.
            let clock = PencilClock(noted: { [weak self] time, down in
                guard let self else { return }
                self.controller.lastPencilAt = time
                if down { self.controller.cancelHeldCard() }
            })
            // A turn later, so PencilKit has its stroke first.
            clock.lifted = { [weak self] in DispatchQueue.main.async { self?.controller.boardPencilLifted?() } }
            clock.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            canvas.addGestureRecognizer(clock)
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(pencilHovered(_:)))
            hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            hover.delegate = self
            canvas.addGestureRecognizer(hover)
            let card = BoardCardGesture(target: self, action: #selector(boardCardMoved(_:)))
            card.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            canvas.addGestureRecognizer(card)
            card.cancelsTouchesInView = false
            card.delegate = self
            card.isEnabled = false
            card.drawing = canvas.drawingGestureRecognizer
            card.takes = { [weak self, weak canvas] at in canvas.flatMap { self?.boardCard(at: at, $0) } }
            card.context = { [weak self, weak canvas] touch in
                guard let self, let canvas else { return .init(hovering: false, lastPencilAt: nil, boardMoving: true, objectOnTop: true) }
                let at = touch.location(in: canvas)
                let unit = CGPoint(x: at.x / canvas.zoomScale, y: at.y / canvas.zoomScale)
                return .init(hovering: BoardPencilHover.shared.anywhere, lastPencilAt: self.controller.lastPencilAt,
                             boardMoving: canvas.isDecelerating || canvas.isZooming,
                             objectOnTop: self.extras.ownsFinger(at: unit) || self.gestures.holdsLoop(at: at))
            }
            card.onReset = { [weak self] hit in self?.cardReset(hit) }
            #if DEBUG
            card.trace = { s in DrawingController.cardTrace = String((DrawingController.cardTrace + " " + s).suffix(400)) }
            #endif
            // A chosen text box, tape or lasso selection over a card keeps the finger.
            if let fingers = extras.fingerRecognizer { card.require(toFail: fingers) }
            canvas.panGestureRecognizer.require(toFail: card)
            extras.pageTapRecognizer.require(toFail: card)
            boardCardRecognizer = card
            controller.cardGestureCancel = { [weak self] in self?.cancelCard() }
        }

        /// The card or grip under a point of the canvas (its content's points): Book notes' page is the board, so its
        /// page point is in board units.
        func boardCard(at point: CGPoint, _ canvas: UIScrollView) -> BoardCardTouch.Hit? {
            let z = max(0.01, canvas.zoomScale)
            return controller.boardCardAt?(CGPoint(x: point.x / z, y: point.y / z))
        }

        @objc func boardCardMoved(_ g: BoardCardGesture) {
            guard let hit = g.hit else { return }
            controller.lastFingerRadius = g.radius
            #if DEBUG
            if g.state != .changed { g.trace?("state\(g.state.rawValue)") }
            #endif
            switch g.state {
            case .began, .changed:
                cardDragLive = true
                controller.boardCardDragged?(hit, g.translation, .changed)
            case .ended:
                cardDragLive = false
                controller.boardCardDragged?(hit, g.translation, .ended)
            case .cancelled, .failed:
                guard cardDragLive else { return }
                cardDragLive = false
                controller.boardCardDragged?(hit, .zero, .cancelled)
            default: break
            }
        }

        /// The recognizer reset with a drag that never ended: its card goes back, nothing written.
        private func cardReset(_ hit: BoardCardTouch.Hit?) {
            guard cardDragLive else { return }
            cardDragLive = false
            if let hit { controller.boardCardDragged?(hit, .zero, .cancelled) }
        }

        /// Puts back a card a finger holds on the canvas (the Pencil wrote, or touched down): the recognizer is
        /// cancelled, so its action hears `.cancelled` and nothing is written.
        func cancelCard() {
            guard let g = boardCardRecognizer, g.isEnabled, g.state != .possible || g.hit != nil else { return }
            g.isEnabled = false
            g.isEnabled = true
        }

        @objc func pencilHovered(_ g: UIHoverGestureRecognizer) {
            guard let canvas = g.view else { return }
            BoardPencilHover.shared.canvas(ObjectIdentifier(canvas).hashValue, g.state == .began || g.state == .changed)
        }

        @objc func undoTap() { undo() }
        @objc func redoTap() { redo() }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let canvas else { return true }
            // The board's pan: not while a stroke is under way, and not on a later page taller than the zone, which
            // scrolls itself.
            if gesture === boardPanRecognizer {
                return controller.boardPanBy != nil && !strokeUnderWay && canvas.contentSize.height <= canvas.bounds.height + 1
            }
            // A finger on a card under Book notes (lane board-finger-cards): not while a stroke is under way (a palm).
            if gesture === boardCardRecognizer {
                #if DEBUG
                boardCardRecognizer?.trace?("begin? dragged=\(controller.boardCardDragged != nil) stroke=\(strokeUnderWay)")
                #endif
                return controller.boardCardDragged != nil && !strokeUnderWay
            }
            let fingersScroll = PadPenGestures.fingersScroll(policy: canvas.drawingPolicy)
            // A finger's long press brings up the menu where it doesn't write (or with the lasso).
            if gesture === pressRecognizer {
                // Not on a card under Book notes: a finger held there moves it, as on a text box (lane board-finger-cards).
                if boardCardRecognizer?.isEnabled == true, boardCard(at: gesture.location(in: canvas), canvas) != nil { return false }
                // Not on a text box: a finger held there is choosing or moving it.
                let at = gesture.location(in: canvas)
                guard !extras.hasText(at: CGPoint(x: at.x / canvas.zoomScale, y: at.y / canvas.zoomScale)) else { return false }
                // Held on a loop just drawn: that's Circle to Lasso's, not the menu.
                guard !gestures.holdsLoop(at: at) else { return false }
                return fingersScroll || tools.mode == .lasso
            }
            // A finger's double-tap only zooms while fingers don't draw, and not on a text box (a
            // second tap there types in it).
            guard gesture === zoomTapRecognizer else { return true }
            let at = gesture.location(in: canvas)
            if extras.hasText(at: CGPoint(x: at.x / canvas.zoomScale, y: at.y / canvas.zoomScale)) { return false }
            return fingersScroll
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // MARK: Apple Pencil

        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            if let action = Self.action(for: UIPencilInteraction.preferredTapAction, at: nil) { controller.pencil?(action) }
        }

        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard squeeze.phase == .ended else { return }
            // Where the Pencil hovers, in the visible part of the canvas (a scroll view).
            var point: CGPoint?
            if let canvas, let at = squeeze.hoverPose?.location {
                point = CGPoint(x: at.x - canvas.contentOffset.x, y: at.y - canvas.contentOffset.y)
            }
            if let action = Self.action(for: UIPencilInteraction.preferredSqueezeAction, at: point) { controller.pencil?(action) }
        }

        static func action(for preferred: UIPencilPreferredAction, at point: CGPoint?) -> DrawingController.PencilAction? {
            switch preferred {
            case .switchEraser: .toggleEraser
            case .switchPrevious: .previousTool
            case .showColorPalette: .showColors
            case .showInkAttributes: .showSizes
            case .showContextualPalette: .palette(point)
            default: nil  // Off, or a system shortcut the iPad runs itself
            }
        }
    }

    /// Notices Apple Pencil touches without taking part in any gesture.
    final class PencilWatcher: UIGestureRecognizer {
        let seen: () -> Void
        init(seen: @escaping () -> Void) {
            self.seen = seen
            super.init(target: nil, action: nil)
            // Only the Pencil: failed by a resting palm, it missed a Pencil landing after it.
            allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if touches.contains(where: { $0.type == .pencil }) { seen() }
            state = .failed
        }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    }

    /// The Pencil clock (lane board-finger-cards): notes when Apple Pencil touches down, moves and lifts, every tool,
    /// without taking part. It never begins and can't prevent or be prevented, as `StrokeTracker`, so PencilKit's or
    /// the app's own ink recognizing doesn't fail it before the lift (a palm slide just after a long stroke is still
    /// within the second).
    final class PencilClock: UIGestureRecognizer {
        let noted: (TimeInterval, Bool) -> Void
        /// It lifted, or the system took it.
        var lifted: () -> Void = {}
        init(noted: @escaping (TimeInterval, Bool) -> Void) {
            self.noted = noted
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }
        private func stamp(_ touches: Set<UITouch>, down: Bool) {
            guard let t = touches.first(where: { $0.type == .pencil }) else { return }
            noted(t.timestamp, down)
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { stamp(touches, down: true) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { stamp(touches, down: false) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            stamp(touches, down: false)
            lifted()
            if numberOfTouches <= touches.count { state = .failed }
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            stamp(touches, down: false)
            lifted()
            if numberOfTouches <= touches.count { state = .failed }
        }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    }

    /// A finger moving or sizing a Study Board card under Book notes (lane board-finger-cards, decision 265). Fingers
    /// only (`allowedTouchTypes`, set where it's made), so the Pencil never reaches it. At touch-down it asks once for
    /// the card under the finger (in the canvas's host, the board's view points) and fails at once off a card; it
    /// begins only past the card's slop (10 points, a grip's 4), and the one rule (`BoardCardTouch.mayTake`) is asked
    /// at touch-down and on every move: a second finger, a palm, the Pencil, or the page's own object on top fails it
    /// before it begins, or cancels it after (the card goes back, nothing written). A tap fails it, so the page's tap
    /// sets the landing point as before.
    final class BoardCardGesture: UIGestureRecognizer {
        struct Context {
            var hovering: Bool
            var lastPencilAt: TimeInterval?
            var boardMoving: Bool
            var objectOnTop: Bool
        }
        /// The card under a point of the canvas (its content's points), asked once at touch-down; what the rule needs
        /// besides the touches; and a reset with a card held (it goes back).
        var takes: ((CGPoint) -> BoardCardTouch.Hit?)?
        var context: ((UITouch) -> Context)?
        var onReset: ((BoardCardTouch.Hit?) -> Void)?
        #if DEBUG
        var trace: ((String) -> Void)?
        #endif
        /// PencilKit's drawing recognizer, which this never prevents.
        weak var drawing: UIGestureRecognizer?
        private(set) var hit: BoardCardTouch.Hit?
        /// The finger's move from where it touched down, in the window's points; and its contact size.
        private(set) var translation: CGSize = .zero
        private(set) var radius: CGFloat = 0
        private weak var tracking: UITouch?
        private var start: CGPoint = .zero

        /// `down`: at touch-down, where the page's own object on top counts; later moves pass over objects freely.
        private func allowed(_ t: UITouch, _ event: UIEvent, down: Bool) -> Bool {
            let contacts = (event.allTouches ?? [t]).map {
                BoardCardTouch.Contact(kind: $0.type == .pencil ? .pencil : .finger, live: $0.phase != .ended && $0.phase != .cancelled)
            }
            let live = BoardCardTouch.live(contacts)
            radius = t.majorRadius
            let c = context?(t) ?? Context(hovering: false, lastPencilAt: nil, boardMoving: true, objectOnTop: true)
            #if DEBUG
            trace?("rule f\(live.fingers) p\(live.pencilDown) r\(Int(t.majorRadius)) h\(c.hovering) m\(c.boardMoving) o\(c.objectOnTop)")
            #endif
            return BoardCardTouch.mayTake(fingers: live.fingers, pencilDown: live.pencilDown, radius: t.majorRadius, hovering: c.hovering,
                                          lastPencilAt: c.lastPencilAt, now: t.timestamp, boardMoving: c.boardMoving, objectOnTop: c.objectOnTop, down: down)
        }

        private var under: Bool { state == .began || state == .changed }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard tracking == nil, touches.count == 1, let t = touches.first else {
                // A second finger: before the card moved, two fingers pan or pinch the board; after, the card goes back.
                state = under ? .cancelled : .failed
                return
            }
            let found = takes?(t.location(in: view))
            #if DEBUG
            trace?("down@\(Int(t.location(in: view).x)),\(Int(t.location(in: view).y)) hit=\(found.map { "\($0.id.prefix(4))/\($0.part)" } ?? "nil")")
            #endif
            guard let found, allowed(t, event, down: true) else { state = .failed; return }
            tracking = t
            hit = found
            start = t.location(in: nil)
            translation = .zero
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = tracking, touches.contains(t), let hit else { return }
            guard allowed(t, event, down: false) else { state = under ? .cancelled : .failed; return }
            let at = t.location(in: nil)
            translation = CGSize(width: at.x - start.x, height: at.y - start.y)
            if under {
                state = .changed
            } else if hypot(translation.width, translation.height) >= BoardCardTouch.slop(hit.part) {
                state = .began
            }
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = tracking, touches.contains(t) else { return }
            state = under ? .ended : .failed
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            state = under ? .cancelled : .failed
        }
        override func reset() {
            onReset?(hit)
            tracking = nil
            hit = nil
            translation = .zero
            super.reset()
        }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
            preventedGestureRecognizer !== drawing && super.canPrevent(preventedGestureRecognizer)
        }
    }

    /// The paper behind the ink: a single O(1) tiled pattern image per (paper, zoom, appearance)
    /// so zooming on tall dotted/grid/lined pages never builds thousands of CAShapeLayer ellipses.
    final class PaperView: UIView {
        private let pattern = CALayer()
        private var shown: (paper: String, zoom: CGFloat, size: CGSize)?
        private var tileKey: (paper: String, gap: CGFloat, dark: Bool)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            layer.addSublayer(pattern)
            colorize()
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PaperView, _: UITraitCollection) in view.colorize() }
        }
        required init?(coder: NSCoder) { fatalError() }

        func show(_ given: String, zoom: CGFloat, size: CGSize) {
            let paper = DrawingFormat.ruling(given)  // a zone's paper as its ruling (lane study-board-zones)
            if let shown, shown.paper == paper, shown.zoom == zoom, shown.size == size { return }
            shown = (paper, zoom, size)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frame.size = size
            let gap = CGFloat(DrawingFormat.lineGap) * zoom
            if paper == "dotted", gap >= 2 {
                let inset = gap / 2
                pattern.frame = CGRect(x: inset, y: inset, width: max(0, size.width - inset), height: max(0, size.height - inset))
            } else {
                pattern.frame = bounds
            }
            updateTile(paper: paper, zoom: zoom, gap: gap)
            CATransaction.commit()
        }

        private func updateTile(paper: String, zoom: CGFloat, gap: CGFloat) {
            let dark = traitCollection.userInterfaceStyle == .dark
            let quantizedGap = (gap * 4).rounded() / 4
            let key = (paper: paper, gap: quantizedGap, dark: dark)
            if let tileKey, tileKey == key { return }
            tileKey = key
            guard paper != "plain", quantizedGap >= 2 else {
                pattern.backgroundColor = nil
                return
            }
            let colors = dark ? DrawingFormat.nativePaper.dark : DrawingFormat.nativePaper.light
            let rule = UIColor(hex: colors.rule)
            let tileSize = paper == "lined" ? CGSize(width: 4, height: quantizedGap) : CGSize(width: quantizedGap, height: quantizedGap)
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: tileSize, format: format).image { ctx in
                let cg = ctx.cgContext
                if paper == "dotted" {
                    let r = max(0.75, DrawingFormat.dotRadius * zoom)
                    cg.setFillColor(rule.cgColor)
                    cg.fillEllipse(in: CGRect(x: tileSize.width / 2 - r, y: tileSize.height / 2 - r, width: 2 * r, height: 2 * r))
                } else {
                    cg.setStrokeColor(rule.cgColor)
                    cg.setLineWidth(1)
                    cg.move(to: CGPoint(x: 0, y: tileSize.height - 0.5))
                    cg.addLine(to: CGPoint(x: tileSize.width, y: tileSize.height - 0.5))
                    if paper == "grid" {
                        cg.move(to: CGPoint(x: tileSize.width - 0.5, y: 0))
                        cg.addLine(to: CGPoint(x: tileSize.width - 0.5, y: tileSize.height))
                    }
                    cg.strokePath()
                }
            }
            pattern.backgroundColor = UIColor(patternImage: image).cgColor
        }

        private func colorize() {
            let colors = traitCollection.userInterfaceStyle == .dark ? DrawingFormat.nativePaper.dark : DrawingFormat.nativePaper.light
            backgroundColor = UIColor(hex: colors.fill)
            tileKey = nil
            if let shown {
                let gap = CGFloat(DrawingFormat.lineGap) * shown.zoom
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                updateTile(paper: shown.paper, zoom: shown.zoom, gap: gap)
                CATransaction.commit()
            }
        }
    }
}
