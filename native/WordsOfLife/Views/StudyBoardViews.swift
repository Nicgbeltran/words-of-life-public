import SwiftUI

/// Interactive Spatial Cross-Reference Canvas / Study Board (Wave 4, Decision 214).
/// Works across Mac, iPad, and iPhone: pan & pinch-zoom canvas (preserving prior zoom),
/// pin current passage or freeform note cards, drag cards smoothly, draw live curved arrows terminating
/// cleanly at card boundaries (creating real CloudKit-synced `PassageLink`s), recover removed cards,
/// and tap any passage card header to jump straight to that passage in the reader.
struct StudyBoardPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let initialBoardUID: String?
    let close: () -> Void

    @State private var selectedBoardUID: String?
    @State private var zoom: CGFloat = 1.0
    @State private var pinchBaseZoom: CGFloat? = nil
    @State private var pan: CGSize = .zero
    @State private var dragPan: CGSize = .zero
    @State private var activeCardDrag: (id: String, offset: CGSize)? = nil
    @State private var connectingFromCardID: String? = nil
    @State private var showingNewBoard = false
    @State private var newBoardTitle = ""
    @State private var newBoardError: String? = nil
    @State private var showingAddText = false
    @State private var newCardTitle = ""
    @State private var newCardBody = ""
    @State private var newCardColor = "gold"
    @State private var addCardError: String? = nil
    @State private var pendingArrowTarget: (from: String, to: String)? = nil
    @State private var arrowLabel = ""
    @State private var boardError: String? = nil
    /// Actual measured on-screen sizes per card ID so arrows terminate cleanly at real card bounds.
    @State private var cardSizes: [String: CGSize] = [:]
    // Lane study-board-zones: Set Up Zones (a mode with Done), the zone being dragged out, the zone sheet,
    // a zone being moved or sized, and the new board's book.
    @State private var settingUpZones = false
    @State private var zoneDraft: CGRect? = nil
    @State private var zoneSheet: ZoneSheetRequest? = nil
    /// The board whose name and book are being set (Board › Name and Book…).
    @State private var boardSheet: String? = nil
    @State private var zoneDrag: (id: String, offset: CGSize, resize: Bool)? = nil
    @State private var newBoardBook = ""
    // Lane study-board-zones, writing: the board's Pen (the Mac's writing, on while its icon fills; on the
    // iPad writing is on unless left with Done or Pen), a mode turned on that leaves the writing for a
    // while (not his Done), each zone page's height as last seen (Add room grows the zone with it), and the
    // touch on another zone that already moved the writing there.
    @State private var penOn = false
    @State private var padWritingOff = false
    @State private var leavingForMode = false
    @State private var seenPageHeights: [String: Int] = [:]
    @State private var movedThisTouch = false
    /// Each leaf's pages as last read, kept until the study's writing changes: a pan or a zoom redraws the
    /// board without reading every page again (the massive board's 107,068 strokes took 1.6 s a read).
    @State private var pageCache = BoardPageCache()
    /// The first stroke on another zone (or on Book notes while a zone is written in), as it is drawn: kept
    /// as ink there when it lifts, never dropped (`zoneTouched`).
    @State private var firstInk: FirstInk? = nil
    struct FirstInk {
        /// The zone's leaf uid, nil for Book notes.
        var zone: String?
        /// The target page's top left on the board, in board units.
        var origin: CGPoint
        var pen: PenInk
        var size: CGSize
        /// Where it touched down, on the board and on the screen: later points follow the finger on the screen.
        var startBoard: CGPoint
        var startScreen: CGPoint
    }

    private var boards: [StudyBoard] {
        _ = model.revision
        return pageCache.boards(model)
    }

    private var currentBoard: StudyBoard? {
        if let uid = selectedBoardUID, let found = boards.first(where: { $0.uid == uid }) { return found }
        if let initUID = initialBoardUID, let found = boards.first(where: { $0.uid == initUID }) { return found }
        return boards.first
    }

    var body: some View {
        watchingWriting(page)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            if let boardError {
                Label(boardError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if let board = currentBoard {
                toolbar(for: board)
                if let full = zoneFullHint(board) {
                    Label(full, systemImage: "rectangle.dashed.badge.record")
                        .font(.caption).foregroundStyle(.orange)
                        .accessibilityIdentifier("studyBoard.zoneFull")
                }
                canvasView(for: board)
                #if DEBUG
                // For StudyBoardZonesUITests (WOL_BOARD_SUMMARY): what each zone's pages hold. It reads every page, so
                // only when a test asks: a speed check measures the board without it.
                if Self.summaryWanted { inkSummary(board) }
                #endif
            } else {
                emptyState
            }
        }
        .onAppear {
            if selectedBoardUID == nil {
                selectedBoardUID = initialBoardUID ?? boards.first?.uid
            }
            model.boardOnScreen = currentBoard?.uid
            #if DEBUG
            // The board first drawn (the next turn of the main queue, after this frame), for the speed meter.
            DispatchQueue.main.async { SpeedMeter.mark("board-drawn") }
            // A debug run opens the board scrolled to a zone (WOL_BOARD_PAN_ZONE=<index>, the massive board's UI test).
            if let n = ProcessInfo.processInfo.environment["WOL_BOARD_PAN_ZONE"].flatMap(Int.init), let board = currentBoard {
                let zones = model.actions.boardZones(board)
                // Its bottom-right corner (where its size handle is) 420 points in from the board's top left, inside the
                // board's view even upright beside the Notes tile (at 600 it lay under that tile).
                if zones.indices.contains(n) { pan = CGSize(width: -(zones[n].place.frame.maxX - 420), height: -(zones[n].place.frame.maxY - 420)) }
            }
            #endif
        }
        // Leaving the board saves its page and closes the box (a tab going behind does the same).
        .onDisappear {
            if let board = currentBoard { leaveWriting(board) }
            if model.boardOnScreen == currentBoard?.uid { model.boardOnScreen = nil }
        }
        .onChange(of: currentBoard?.uid) { _, uid in model.boardOnScreen = uid }
        .sheet(isPresented: $showingNewBoard) { newBoardSheet }
        .sheet(isPresented: $showingAddText) { addTextCardSheet }
        .sheet(item: $zoneSheet) { request in zoneSheetView(request) }
        .sheet(isPresented: Binding(get: { boardSheet != nil }, set: { if !$0 { boardSheet = nil } })) {
            if let uid = boardSheet, let board = boards.first(where: { $0.uid == uid }) {
                BoardNameSheet(title: board.title, book: pageCache.data(board, model).book, save: { title, book in
                    let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty, clean != board.title { try model.actions.renameStudyBoard(board, title: clean) }
                    if !book.isEmpty, book != pageCache.data(board, model).book { try model.actions.setStudyBoardBook(board, book: book) }
                    model.changed(); boardSheet = nil
                }, cancel: { boardSheet = nil })
            }
        }
        .alert("Label Connection", isPresented: Binding(
            get: { pendingArrowTarget != nil },
            set: { if !$0 { pendingArrowTarget = nil; arrowLabel = "" } }
        )) {
            TextField("e.g. Fulfillment, Parallel, Ground…", text: $arrowLabel)
            Button("Connect") { commitArrow() }
            Button("Cancel", role: .cancel) { pendingArrowTarget = nil; arrowLabel = "" }
        } message: {
            Text("Connecting two passage cards also saves a synced Passage Link across your Mac, iPad, and iPhone.")
        }
    }

    // MARK: - Header & Board Switcher

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Study Board").font(.title2.weight(.semibold))
                Text("Spatial cross-reference canvas — arrows between passages create synced Passage Links.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !boards.isEmpty {
                Picker("Board", selection: Binding(
                    get: { currentBoard?.uid ?? "" },
                    set: { uid in
                        if let board = currentBoard { leaveWriting(board) }
                        selectedBoardUID = uid; connectingFromCardID = nil; settingUpZones = false; boardError = nil
                    }
                )) {
                    ForEach(boards, id: \.uid) { b in
                        // The title with the book under it ("The King Has Come · Matthew"); a menu row is one line.
                        let book = pageCache.data(b, model).book
                        Text(book.isEmpty || book == b.title ? b.title : "\(b.title) · \(book)").tag(b.uid)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 220)
                .accessibilityIdentifier("studyBoard.picker")
                // The board's own menu: its name and book (a book's board has zones).
                if let board = currentBoard, !Device.isPhone {
                    Menu {
                        Button("Name and Book…") { boardSheet = board.uid }
                    } label: {
                        Label("Board", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Board")
                    .accessibilityIdentifier("studyBoard.boardMenu")
                }
            }
            Button {
                newBoardTitle = ""
                newBoardBook = ""
                newBoardError = nil
                showingNewBoard = true
            } label: {
                Label("New Board", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("studyBoard.newBoard")
        }
    }

    // MARK: - Board Action Toolbar

    private func toolbar(for board: StudyBoard) -> some View {
        let passageLabel = currentPassageLabel
        let data = pageCache.data(board, model)
        let removedCards = data.removedCards
        let removedZones = data.removedZones
        let hasBook = !data.book.isEmpty
        let least = minZoom(board)
        // The zoom stays in reach at the toolbar's end however narrow the board is (upright beside Notes); the
        // rest scrolls.
        let zoomControls = HStack(spacing: 8) {
            Divider().frame(height: 18)
            Button { zoom = max(least, zoom - (zoom > 0.5 ? 0.15 : 0.1)) } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.bordered).controlSize(.small)
                .accessibilityIdentifier("studyBoard.zoomOut")
            Button("\(Int((zoom * 100).rounded()))%") { zoom = 1.0; pan = .zero }
                .buttonStyle(.bordered).controlSize(.small)
            Button { zoom = min(2.0, zoom + (zoom >= 0.5 ? 0.15 : 0.1)) } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.bordered).controlSize(.small)
                .accessibilityIdentifier("studyBoard.zoomIn")
        }
        return HStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    pinCurrentPassage(to: board)
                } label: {
                    Label("Pin \(passageLabel)", systemImage: "pin")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studyBoard.pinPassage")

                Button {
                    addCardError = nil
                    showingAddText = true
                } label: {
                    Label("Add Note Card", systemImage: "note.text.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studyBoard.addCard")

                Button {
                    if connectingFromCardID != nil {
                        connectingFromCardID = nil
                    } else {
                        settingUpZones = false
                        leaveWriting(board, forMode: true)
                        connectingFromCardID = ""
                    }
                } label: {
                    Label(connectingFromCardID != nil ? "Cancel Arrow" : "Connect", systemImage: "arrow.right.circle")
                }
                .buttonStyle(.bordered)
                .tint(connectingFromCardID != nil ? .orange : Theme.accent)
                .controlSize(.small)
                .accessibilityIdentifier("studyBoard.connect")

                // Set Up Zones (lane study-board-zones): on, it reads Done, orange like Cancel Arrow; a board
                // of no book has no zones.
                // The iPhone's board is read-only in slice 1: no zones to set up, no Pen.
                if !Device.isPhone {
                    setUpZonesButton(hasBook: hasBook, board: board)
                    penButton(board)
                }

                if !removedCards.isEmpty || !removedZones.isEmpty {
                    Menu("Removed (\(removedCards.count + removedZones.count))") {
                        ForEach(removedZones, id: \.uid) { zone in
                            Button("Restore zone “\(zone.title)”") {
                                do {
                                    try model.actions.removeBoardZone(board, zone: zone, restore: true)
                                    boardError = nil
                                    model.changed()
                                } catch {
                                    boardError = error.localizedDescription
                                }
                            }
                        }
                        ForEach(removedCards) { card in
                            Button("Restore “\(card.title)”") {
                                do {
                                    try model.actions.restoreStudyBoardCard(board, cardID: card.id)
                                    boardError = nil
                                    model.changed()
                                } catch {
                                    boardError = error.localizedDescription
                                }
                            }
                        }
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("studyBoard.removed")
                }

                if let fromID = connectingFromCardID {
                    Text(fromID.isEmpty ? "Tap where the arrow starts…" : "Now tap where it ends…")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.leading, 4)
                } else if settingUpZones {
                    Text("Setting up zones · drag on the board to make one")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.leading, 4)
                        .accessibilityIdentifier("studyBoard.settingUpZones")
                }
            }
        }
        zoomControls.fixedSize()
        }
    }

    /// The least zoom: a book's board goes down to 10% (its zones' whole sheet in view), any other to 50%.
    private func minZoom(_ board: StudyBoard) -> CGFloat {
        pageCache.data(board, model).book.isEmpty ? 0.5 : 0.1
    }

    // MARK: - Interactive Canvas

    private func canvasView(for board: StudyBoard) -> some View {
        let data = pageCache.data(board, model)
        let cards = data.cards
        let arrows = data.arrows
        let cardMap = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        let zones = data.zones
        let hosted = hostsBox(board)
        let inZone = hosted && model.drawing?.leafUID != StudyBoards.openAreaUID(board.uid)

        return GeometryReader { geo in
            // Only what's near the board's view is read and drawn (the massive board: 107,068 strokes).
            let near = nearBoardRect(geo.size)
            let ink = boardInkPages(board, zones: zones, near: near, skipping: hosted ? model.drawing?.leafUID : nil)
            ZStack(alignment: .topLeading) {
                // Subtle dotted study-board background (drag background to pan; pinch preserves prior zoom).
                Canvas { context, size in
                    let step: CGFloat = max(18, 28 * zoom)
                    let ox = (pan.width + dragPan.width).truncatingRemainder(dividingBy: step)
                    let oy = (pan.height + dragPan.height).truncatingRemainder(dividingBy: step)
                    var x = ox
                    while x < size.width {
                        var y = oy
                        while y < size.height {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(.secondary.opacity(0.22)))
                            y += step
                        }
                        x += step
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            // In Set Up Zones a drag on empty board draws out a zone; otherwise it pans.
                            if settingUpZones {
                                zoneDraft = CGRect(origin: boardPoint(value.startLocation), size: .zero)
                                    .union(CGRect(origin: boardPoint(value.location), size: .zero))
                            } else {
                                dragPan = value.translation
                            }
                        }
                        .onEnded { value in
                            if settingUpZones {
                                finishZoneDraft()
                            } else {
                                pan.width += value.translation.width
                                pan.height += value.translation.height
                                dragPan = .zero
                            }
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            let base = pinchBaseZoom ?? zoom
                            pinchBaseZoom = base
                            zoom = min(2.0, max(minZoom(board), base * scale))
                        }
                        .onEnded { _ in
                            pinchBaseZoom = nil
                        }
                )

                // Writing in a zone, a touch on the board outside every zone takes the writing to Book notes (the
                // open area); a stroke there is kept there (`zoneTouched`). Under the zones and cards.
                if inZone {
                    ZoneCatcher(fingerInks: fingerInks) { zoneTouched($0, board: board, zone: nil, at: .zero) }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .accessibilityHidden(true)
                }

                // Zones as blank paper, then the board's ink over them (never clipped to a zone), under the cards.
                // Only zones in the board's view are made at all.
                ForEach(zones.filter { screenRect($0.place).intersects(CGRect(origin: .zero, size: geo.size)) }, id: \.place.id) { zone in
                    zoneView(zone.place, leaf: zone.leaf, on: board, view: geo.size)
                }
                BoardInkTilesView(tiles: BoardInkTiles(pages: ink, zoom: zoom, pan: CGSize(width: pan.width + dragPan.width, height: pan.height + dragPan.height),
                                                       dark: scheme == .dark))
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if let draft = zoneDraft {
                    Rectangle()
                        .strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .frame(width: draft.width * zoom, height: draft.height * zoom)
                        .position(x: draft.midX * zoom + pan.width, y: draft.midY * zoom + pan.height)
                        .allowsHitTesting(false)
                }

                // Draggable cards layer (drawn beneath arrowheads; measures real bounds for exact arrow edges).
                // A card only where it's in the board's view, and touched only there: one past the board's top
                // edge took the toolbar's taps (the massive board: Set Up Zones "not hittable").
                ForEach(cards.filter { cardInView($0, geo.size, partly: true) }) { card in
                    let inside = cardInView(card, geo.size, partly: false)
                    boardCardView(card, on: board)
                        .background(
                            GeometryReader { cardProxy in
                                Color.clear.preference(key: StudyBoardCardSizeKey.self, value: [card.id: cardProxy.size])
                            }
                        )
                        .allowsHitTesting(inside)
                        .accessibilityHidden(!inside)
                        .position(cardCenter(card))
                }

                // Live curved arrows layer terminating cleanly at measured card rectangular bounds.
                Canvas { context, _ in
                    for arrow in arrows {
                        guard let from = cardMap[arrow.fromCardID], let to = cardMap[arrow.toCardID] else { continue }
                        let c1 = cardCenter(from)
                        let c2 = cardCenter(to)
                        let fromSize = cardSizes[from.id] ?? CGSize(width: CGFloat(from.width) * zoom, height: 100 * zoom)
                        let toSize = cardSizes[to.id] ?? CGSize(width: CGFloat(to.width) * zoom, height: 100 * zoom)
                        let start = Self.boundaryPoint(center: c1, toward: c2, halfW: fromSize.width * 0.5 + 3, halfH: fromSize.height * 0.5 + 3)
                        let end = Self.boundaryPoint(center: c2, toward: c1, halfW: toSize.width * 0.5 + 4, halfH: toSize.height * 0.5 + 4)
                        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 - 26 * zoom)
                        var path = Path()
                        path.move(to: start)
                        path.addQuadCurve(to: end, control: mid)
                        context.stroke(path, with: .color(Theme.accent.opacity(0.85)), lineWidth: max(1.6, 2.2 * zoom))

                        let angle = atan2(end.y - mid.y, end.x - mid.x)
                        var head = Path()
                        let size: CGFloat = 10 * zoom
                        head.move(to: end)
                        head.addLine(to: CGPoint(x: end.x - size * cos(angle - .pi / 6), y: end.y - size * sin(angle - .pi / 6)))
                        head.addLine(to: CGPoint(x: end.x - size * cos(angle + .pi / 6), y: end.y - size * sin(angle + .pi / 6)))
                        head.closeSubpath()
                        context.fill(head, with: .color(Theme.accent))
                    }
                }
                .allowsHitTesting(false)

                // Arrow label pills (tap × to soft-remove arrow).
                ForEach(arrows) { arrow in
                    if let from = cardMap[arrow.fromCardID], let to = cardMap[arrow.toCardID], !arrow.label.isEmpty {
                        let c1 = cardCenter(from)
                        let c2 = cardCenter(to)
                        let pos = CGPoint(x: (c1.x + c2.x) / 2, y: (c1.y + c2.y) / 2 - 18 * zoom)
                        let inside = CGRect(origin: .zero, size: geo.size).insetBy(dx: 40, dy: 12).contains(pos)
                        HStack(spacing: 4) {
                            Text(arrow.label).font(.caption2.weight(.semibold))
                            Button {
                                do {
                                    try model.actions.removeStudyBoardArrow(board, arrowID: arrow.id)
                                    boardError = nil
                                    model.changed()
                                } catch {
                                    boardError = error.localizedDescription
                                }
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 0.7))
                        .allowsHitTesting(inside)
                        .accessibilityHidden(!inside)
                        .position(pos)
                    }
                }
                // Set Up Zones: each zone's corner handle over everything (a card lying on the massive board's zone 28
                // corner took its drag).
                if settingUpZones {
                    ForEach(zones.filter { screenRect($0.place).intersects(CGRect(origin: .zero, size: geo.size)) }, id: \.place.id) { zone in
                        zoneHandle(zone.place, leaf: zone.leaf, on: board, view: geo.size)
                    }
                }
            }
            // The board's writing: the drawing box itself, its bars along the top and its canvas over the
            // zone written in (StudyBoardWriting.swift); or, while the box is open elsewhere, Write Here Instead.
            .overlay(alignment: .topLeading) {
                if hosted, let request = model.drawing {
                    DrawingSheet(request: request)
                        .id(request.id)
                        .environment(\.boardBoxHost, boxHost(board, zones: zones, view: geo.size))
                } else if writingWanted(board), let elsewhere = model.boxElsewhereName(board) {
                    BoardBoxElsewhere(name: elsewhere) { writeHereInstead(board) }
                        .padding(8)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .coordinateSpace(name: BoardBoxHost.space)
            .clipped()
            // Clipping doesn't stop touches: cards, pills and zones scrolled above the board's view took the
            // toolbar's (the massive board's UI test). The board's own rectangle is where it takes them.
            .contentShape(Rectangle())
            .onPreferenceChange(StudyBoardCardSizeKey.self) { sizes in
                if sizes != cardSizes { cardSizes = sizes }
            }
        }
        .frame(minHeight: 540)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.rule, lineWidth: 0.6))
        // A container: the box's tools, zones and cards on the board keep their own identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studyBoard.canvas")
    }

    /// Computes the intersection of ray `center -> toward` with a centered rectangle `(halfW, halfH)`,
    /// ensuring arrowheads terminate cleanly at card edges instead of hiding under opaque cards.
    static func boundaryPoint(center: CGPoint, toward: CGPoint, halfW: CGFloat, halfH: CGFloat) -> CGPoint {
        let dx = toward.x - center.x
        let dy = toward.y - center.y
        if abs(dx) < 0.001 && abs(dy) < 0.001 { return center }
        let tx = abs(dx) > 0.001 ? halfW / abs(dx) : .infinity
        let ty = abs(dy) > 0.001 ? halfH / abs(dy) : .infinity
        let t = min(1.0, min(tx, ty))
        return CGPoint(x: center.x + dx * t, y: center.y + dy * t)
    }

    private func cardCenter(_ card: StudyBoardCard) -> CGPoint {
        let drag = (activeCardDrag?.id == card.id) ? activeCardDrag!.offset : .zero
        return CGPoint(
            x: CGFloat(card.x) * zoom + pan.width + dragPan.width + drag.width,
            y: CGFloat(card.y) * zoom + pan.height + dragPan.height + drag.height
        )
    }

    private func boardCardView(_ card: StudyBoardCard, on board: StudyBoard) -> some View {
        let tint = cardAccent(card.color)
        let isSource = connectingFromCardID == card.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: card.kind == .passage ? "book.closed" : "note.text")
                    .font(.caption)
                    .foregroundStyle(tint)
                Button {
                    if let ref = card.passageRef {
                        close()
                        model.show(ref)
                    }
                } label: {
                    Text(card.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(card.kind == .passage ? Theme.accent : .primary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Button {
                    do {
                        try model.actions.removeStudyBoardCard(board, cardID: card.id)
                        boardError = nil
                        model.changed()
                    } catch {
                        boardError = error.localizedDescription
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if !card.body.isEmpty {
                Text(card.body)
                    .font(.reading(13))
                    .lineLimit(6)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(10)
        .frame(width: CGFloat(card.width) * zoom, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSource ? Color.orange : tint.opacity(0.65), lineWidth: isSource ? 2.2 : 1.1)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.08), radius: 5, y: 2)
        .onTapGesture {
            guard let mode = connectingFromCardID else { return }
            if mode.isEmpty {
                connectingFromCardID = card.id
            } else if mode != card.id {
                pendingArrowTarget = (from: mode, to: card.id)
                arrowLabel = ""
                connectingFromCardID = nil
            }
        }
        .gesture(
            DragGesture()
                .onChanged { value in
                    activeCardDrag = (card.id, value.translation)
                }
                .onEnded { value in
                    let nx = card.x + Double(value.translation.width / max(0.1, zoom))
                    let ny = card.y + Double(value.translation.height / max(0.1, zoom))
                    activeCardDrag = nil
                    try? model.actions.moveStudyBoardCard(board, cardID: card.id, x: nx, y: ny)
                    model.changed()
                }
        )
    }

    // MARK: - Writing on the board (lane study-board-zones; Model/BoardWriting.swift)

    #if DEBUG
    /// The strokes each zone and Book notes hold, the leaf being written in and the zones' frames, for UI tests
    /// (read from the study, never from the canvas).
    private static let summaryWanted = ProcessInfo.processInfo.environment["WOL_BOARD_SUMMARY"] != nil

    private func inkSummary(_ board: StudyBoard) -> some View {
        let zones = pageCache.data(board, model).zones.compactMap { z in z.leaf.map { (z.place, $0) } }
        // Worked out once per change to the writing or the zones, not at every pan (it reads every page).
        let key = "\(pageCache.version(model))|" + zones.map { "\($0.0.id)@\($0.0.frame)" }.joined(separator: ",")
        var parts = pageCache.summary(key) { zones.map { place, leaf in
            let pages = pageCache.pages(leaf, model).map(\.1)
            let ys = pages.flatMap(\.strokes).flatMap(\.points).map { $0[1] }
            let xs = pages.flatMap(\.strokes).flatMap(\.points).map { $0[0] }
            return "\(leaf.title)=\(pages.map(\.strokes.count).reduce(0, +))@\(Int(place.x)),\(Int(place.y)),\(Int(place.width)),\(Int(place.height))"
                + (ys.isEmpty ? "" : " y\(Int(ys.min()!))..\(Int(ys.max()!)) x\(Int(xs.min()!))..\(Int(xs.max()!))")
        } }
        let open = pageCache.data(board, model).open.map { pageCache.pages($0, model).map(\.1.strokes.count).reduce(0, +) } ?? 0
        parts.append("Book notes=\(open)")
        let writing = model.drawing.flatMap { r in r.boardUID == board.uid ? r.leafUID : nil }
            .map { uid in uid == StudyBoards.openAreaUID(board.uid) ? "Book notes" : (model.actions.leaf(uid)?.title ?? "?") } ?? "none"
        parts.append("writing=\(writing)")
        parts.append("zoom=\(String(format: "%.2f", zoom)) pan=\(Int(pan.width)),\(Int(pan.height))")
        parts.append("editing=\(model.editing.map { "\($0.title ?? "")/\($0.isUnsaved)" } ?? "none") problem=\(model.problem ?? "") message=\(model.message ?? "") boardError=\(boardError ?? "")")
        return Text(parts.joined(separator: "; "))
            .font(.system(size: 1)).opacity(0.01).frame(height: 1)
            .accessibilityIdentifier("studyBoard.inkSummary")
    }
    #endif

    /// A zone's page at its limit (10,000 strokes, or too detailed to save): the two ways to go on, his
    /// choice (the author, 2026-11-30: "Resize it bigger", "Keep all tools"). Never grown or split for him.
    private func zoneFullHint(_ board: StudyBoard) -> String? {
        guard hostsBox(board), let problem = model.problem,
              problem.contains("10,000 strokes") || problem.contains("too detailed to save"),
              let uid = model.drawing?.leafUID, uid != StudyBoards.openAreaUID(board.uid) else { return nil }
        let name = model.actions.leaf(uid)?.title ?? "This zone"
        return "This zone is full: “\(name)” takes no more on this page. Add a page (Zone Pages › New Page); for more room, make it bigger (Set Up Zones, drag its corner)."
    }

    /// The box is this board's, and this board is on screen.
    private func hostsBox(_ board: StudyBoard) -> Bool {
        model.drawing?.boardUID == board.uid && model.boardOnScreen == board.uid
    }

    /// Whether the board writes now: no mode on, and on the Mac the Pen on; on the iPad unless he left
    /// with Done or Pen. The iPhone's board is read-only.
    private func writingWanted(_ board: StudyBoard) -> Bool {
        guard !Device.isPhone, !settingUpZones, connectingFromCardID == nil, board.deletedAt == nil else { return false }
        return Device.kind == "Mac" ? penOn : !padWritingOff
    }

    /// The writing moves to a zone (or, nil, Book notes); said when it can't.
    private func writeAt(_ board: StudyBoard, zone: String?) {
        if zone == nil { pan = CGSize(width: min(0, pan.width), height: min(0, pan.height)) }  // Book notes' sheet starts at the board's corner
        model.writeOnBoard(board, zone: zone)
    }

    /// Whether a finger writes in the box now (Draw with Finger, or no Apple Pencil seen yet), as the box's
    /// canvas decides it; the Pencil always does.
    private var fingerInks: Bool {
        #if os(iOS)
        let tools = model.activeDrawing?.penTools ?? DrawingTools.load()
        return PadPenGestures.drawingPolicy(fingerDraws: tools.fingerDraws, pencilSeen: model.activeDrawing?.pencilSeen ?? false) != .pencilOnly
        #else
        return true
        #endif
    }

    /// The pens that write a stroke (not the eraser, lasso, text, shapes, tape or laser).
    private static let inkModes: Set<DrawingTools.Mode> = [.pen, .ball, .brush, .pencil, .marker]

    /// A touch on another zone (or, `zone` nil, on Book notes while a zone is written in), its point in its
    /// catcher's own space, the catcher's top left at `at` in the board's view. A stroke of the pen in hand is
    /// drawn as it goes and, when it lifts, kept on that zone's page as the writing moves there: the first
    /// stroke in another zone is never dropped. A tap, another tool, or a finger where fingers don't write
    /// only moves the writing there.
    private func zoneTouched(_ t: ZoneTouch, board: StudyBoard, zone: StudyBoardZone?, at: CGPoint) {
        let p = boardPoint(CGPoint(x: t.point.x + at.x, y: t.point.y + at.y))
        let origin = zone.map { CGPoint(x: $0.x, y: $0.y) } ?? .zero
        switch t.phase {
        case .began:
            guard !movedThisTouch else { return }
            movedThisTouch = true
            let tools = model.activeDrawing?.penTools ?? DrawingTools.load()
            guard t.inks, Self.inkModes.contains(tools.mode) else { return writeAt(board, zone: zone?.id) }
            var pen = PenInk(tools: tools, pressure: t.pressure != nil)
            pen.add(x: p.x - origin.x, y: p.y - origin.y, pressure: t.pressure, time: t.time)
            firstInk = FirstInk(zone: zone?.id, origin: origin, pen: pen,
                                size: zone.map { CGSize(width: $0.width, height: $0.height) } ?? StudyBoards.sheet,
                                startBoard: p, startScreen: t.screen)
        case .moved:
            guard var ink = firstInk else { return }
            let q = follow(ink, t)
            ink.pen.add(x: q.x - ink.origin.x, y: q.y - ink.origin.y, pressure: t.pressure, time: t.time)
            firstInk = ink
        case .ended, .cancelled:
            movedThisTouch = false
            guard var ink = firstInk else { return }
            let q = follow(ink, t)
            ink.pen.add(x: q.x - ink.origin.x, y: q.y - ink.origin.y, pressure: t.pressure, time: t.time)
            firstInk = nil
            let stroke = ink.pen.finished()
            // A tap (it moved under 4 points on the screen, as a tap may jitter): the writing moves, nothing is written.
            let xs = stroke.points.map { $0[0] }, ys = stroke.points.map { $0[1] }
            let reach = max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0)) * Double(zoom)
            guard stroke.points.count >= 2, reach >= 4 else { return writeAt(board, zone: ink.zone) }
            if ink.zone == nil { pan = CGSize(width: min(0, pan.width), height: min(0, pan.height)) }
            model.writeOnBoard(board, zone: ink.zone, firstStroke: stroke)
        }
    }

    /// A first stroke's point on the board, from how far the finger moved on the screen since it touched down: the
    /// board can pan under a touch (Book notes' sheet settling its scroll moved a tap 180 points into a stroke).
    private func follow(_ ink: FirstInk, _ t: ZoneTouch) -> CGPoint {
        let z = max(0.1, zoom)
        return CGPoint(x: ink.startBoard.x + (t.screen.x - ink.startScreen.x) / z, y: ink.startBoard.y + (t.screen.y - ink.startScreen.y) / z)
    }

    /// The board around its view, in board units, a quarter of the view out each way: what is read and drawn.
    private func nearBoardRect(_ view: CGSize) -> CGRect {
        StudyBoards.nearRect(view: view, zoom: zoom, pan: CGSize(width: pan.width + dragPan.width, height: pan.height + dragPan.height))
    }

    /// A zone's frame on the board's view, at the zoom and pan.
    private func screenRect(_ z: StudyBoardZone) -> CGRect {
        CGRect(x: z.x * zoom + pan.width + dragPan.width, y: z.y * zoom + pan.height + dragPan.height, width: z.width * zoom, height: z.height * zoom)
    }

    /// Whether a card is in the board's view (partly, or wholly), by its own width and the tallest a card
    /// draws (a title and six lines), never by a size measured from its drawing.
    private func cardInView(_ card: StudyBoardCard, _ view: CGSize, partly: Bool) -> Bool {
        let c = cardCenter(card)
        let size = CGSize(width: CGFloat(card.width) * zoom, height: (partly ? 200 : 60) * zoom)
        let r = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
        let v = CGRect(origin: .zero, size: view)
        return partly ? r.intersects(v) : v.contains(r)
    }

    private func writeHereInstead(_ board: StudyBoard) {
        if Device.kind == "Mac" { penOn = true } else { padWritingOff = false }
        pan = CGSize(width: min(0, pan.width), height: min(0, pan.height))
        model.writeHereInstead(board)
    }

    /// Saves the page and closes the box: for a mode (Set Up Zones, Connect), the board left, or another board.
    private func leaveWriting(_ board: StudyBoard, forMode: Bool = false) {
        guard hostsBox(board) || model.drawing?.boardUID == board.uid else { return }
        leavingForMode = forMode
        if !model.leaveBoardWriting(board) { leavingForMode = false }
    }

    /// The board's Pen: on, its icon fills and the box's bars show over the board; Pen again (or Done in
    /// the bar) leaves. On the iPad it starts on.
    private func penButton(_ board: StudyBoard) -> some View {
        let on = writingWanted(board)
        return Button {
            if on {
                if Device.kind == "Mac" { penOn = false } else { padWritingOff = true }
                leaveWriting(board)
            } else {
                settingUpZones = false; zoneDraft = nil; connectingFromCardID = nil
                if Device.kind == "Mac" { penOn = true } else { padWritingOff = false }
            }
        } label: {
            Label("Pen", systemImage: on ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
        }
        .buttonStyle(.bordered)
        .tint(on ? .orange : Theme.accent)
        .controlSize(.small)
        .disabled(Device.isPhone)
        .help(on ? "Stop writing on the board" : "Write on the board with every drawing-box tool")
        .accessibilityIdentifier("studyBoard.pen")
        .accessibilityValue(on ? "On" : "Off")
    }

    /// Where the box's canvas stands on the board, and what lies over it: the zone written in at the
    /// board's zoom, or (Book notes) the board's whole view, see-through; the other zones over it, each a
    /// touch away from taking the writing.
    private func boxHost(_ board: StudyBoard, zones: [(place: StudyBoardZone, leaf: WritingLeaf?)], view: CGSize) -> BoardBoxHost {
        let active = model.drawing?.leafUID
        let offset = CGSize(width: pan.width + dragPan.width, height: pan.height + dragPan.height)
        func screen(_ z: StudyBoardZone) -> CGRect {
            CGRect(x: z.x * zoom + offset.width, y: z.y * zoom + offset.height, width: z.width * zoom, height: z.height * zoom)
        }
        // Only zones in the board's view, and only their part in it: SwiftUI's clip doesn't stop touches, and a
        // big zone's catcher ran up over the board's toolbar.
        let others = zones.filter { $0.leaf != nil && $0.leaf?.uid != active && !screen($0.place).intersection(CGRect(origin: .zero, size: view)).isNull }
        // The zones over one, by the touch-down rule's order (`StudyBoards.zone(at:)`: higher z, then later).
        let order = Dictionary(zones.enumerated().map { ($0.element.place.id, ($0.element.place.z, $0.offset)) }, uniquingKeysWith: { a, _ in a })
        func above(_ z: StudyBoardZone) -> [StudyBoardZone] {
            guard let mine = order[z.id] else { return [] }
            return zones.filter { $0.leaf != nil && $0.place.id != z.id && (order[$0.place.id].map { $0 > mine } ?? false) }.map(\.place)
        }
        let inks = fingerInks
        let preview = firstInk.map { ink in
            BoardInkPicture(pages: [.init(origin: ink.origin, drawing: DrawingData(width: max(200, Int(ink.size.width)), height: max(100, Int(ink.size.height)),
                                                                                   paper: DrawingFormat.zonePaper, strokes: [ink.pen.stroke]))],
                            zoom: zoom, pan: offset)
        }
        let over: (CGRect) -> AnyView = { shown in AnyView(ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(others.filter { !screen($0.place).intersection(shown).isNull }, id: \.place.id) { zone in
                let r = screen(zone.place).intersection(shown)
                // What the zones above it cover (the one written in among them), in the catcher's own points.
                let covered = above(zone.place).map { screen($0).offsetBy(dx: -r.minX, dy: -r.minY) }
                ZoneCatcher(fingerInks: inks, covered: covered) { zoneTouched($0, board: board, zone: zone.place, at: r.origin) }
                    .frame(width: max(1, r.width), height: max(1, r.height))
                    .offset(x: r.minX, y: r.minY)
                    .accessibilityElement()
                    .accessibilityLabel("Write in \(zone.leaf?.title ?? "zone")")
                    .accessibilityIdentifier("studyBoard.zoneWrite")
            }
            // The first stroke on another zone as it's drawn (kept there when it lifts).
            if let preview { preview.frame(width: view.width, height: view.height).allowsHitTesting(false) }
        }) }
        if let zone = zones.first(where: { $0.leaf?.uid == active && active != nil }) {
            let z = zone.place
            // The board draws a zone's first page: room above or on the left of a later page grows that page alone,
            // the zone's corner staying where it is (moving it would move the first page's ink on the board).
            let firstPage = zone.leaf.flatMap { pageCache.pages($0, model).first?.0 }
            let onFirst = firstPage == nil || model.drawing?.pageUID == firstPage
            func grown(_ side: DrawingFormat.Side, _ dw: Double, _ dh: Double) -> CGRect? {
                switch side {
                case .top: onFirst ? CGRect(x: z.x, y: z.y - dh, width: z.width, height: z.height + dh) : nil
                case .left: onFirst ? CGRect(x: z.x - dw, y: z.y, width: z.width + dw, height: z.height) : nil
                case .bottom: CGRect(x: z.x, y: z.y, width: z.width, height: z.height + dh)
                case .right: CGRect(x: z.x, y: z.y, width: z.width + dw, height: z.height)
                }
            }
            func refusal(_ side: DrawingFormat.Side, _ dw: Double, _ dh: Double) -> String? {
                guard let frame = grown(side, dw, dh) else { return nil }
                if (try? StudyBoards.checkedFrame(x: Double(frame.minX), y: Double(frame.minY), width: Double(frame.width), height: Double(frame.height))) != nil { return nil }
                switch side {
                case .top: return "The zone is at the board's top: move it down (Set Up Zones) to add room above"
                case .left: return "The zone is at the board's left edge: move it right (Set Up Zones) to add room on the left"
                default: return "The zone is as big as a zone can be here (6000 by 24,000, on the board)"
                }
            }
            return BoardBoxHost(frame: screen(z), fit: z.width, seeThrough: false, space: BoardBoxHost.space, over: over,
                                roomAdded: { side, dw, dh in
                                    guard let frame = grown(side, dw, dh) else { return true }  // a later page grows alone
                                    do {
                                        try model.actions.placeBoardZone(board, zone: z.id, x: Double(frame.minX).rounded(), y: Double(frame.minY).rounded(),
                                                                         width: Double(frame.width).rounded(), height: Double(frame.height).rounded())
                                        boardError = nil
                                        model.changed()
                                        return true
                                    } catch {
                                        boardError = error.localizedDescription
                                        return false
                                    }
                                },
                                roomRefusal: { refusal($0, $1, $2) })
        }
        return BoardBoxHost(frame: CGRect(origin: .zero, size: view), fit: Double(view.width / max(0.1, zoom)), seeThrough: true,
                            space: BoardBoxHost.space, over: over)
    }

    /// The board's writing as it opens, closes and moves: the box opens when writing is wanted and free; his
    /// Done turns writing off; Book notes' canvas scrolls the board; Add room grows the zone.
    private func watchingWriting(_ content: some View) -> some View {
        content
        .task(id: "\(currentBoard?.uid ?? "")|\(currentBoard.map(writingWanted) ?? false)|\(model.drawing == nil)|\(model.boardOnScreen ?? "")") {
            // A turn later, so his Done (seen by the onChange below) has turned writing off first.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let board = currentBoard, model.boardOnScreen == board.uid, writingWanted(board), model.drawing == nil,
                  model.editing?.isUnsaved != true else { return }
            writeAt(board, zone: nil)
        }
        .onChange(of: model.drawing?.id) { old, new in
            // His Done in the box (not a mode, not a move to another zone): writing is off until Pen.
            guard old != nil, new == nil, let board = currentBoard, model.boardOnScreen == board.uid else { return }
            if leavingForMode { leavingForMode = false; return }
            if Device.kind == "Mac" { penOn = false } else { padWritingOff = true }
        }
        // Book notes' canvas is the board's view: its scrolling is the board's pan.
        .onChange(of: model.activeDrawing?.visible) { _, visible in
            guard let board = currentBoard, hostsBox(board), model.drawing?.leafUID == StudyBoards.openAreaUID(board.uid),
                  let visible, visible.width > 1 else { return }
            let next = CGSize(width: -visible.minX * zoom, height: -visible.minY * zoom)
            if abs(next.width - pan.width) > 0.5 || abs(next.height - pan.height) > 0.5 { pan = next }
        }
        // A first stroke its zone's page couldn't take goes on that zone's canvas as unsaved ink as it loads.
        .onChange(of: model.activeDrawing?.loaded) { _, loaded in
            guard loaded == true, let waiting = model.boardStrokeWaiting, model.drawing?.leafUID == waiting.leaf,
                  let surface = model.activeDrawing?.surface else { return }
            model.boardStrokeWaiting = nil
            surface.addStrokes([waiting.stroke])
        }
        // Book notes opens where the board stands.
        .onChange(of: model.activeDrawing?.loaded) { _, loaded in
            guard loaded == true, let board = currentBoard, hostsBox(board), model.drawing?.leafUID == StudyBoards.openAreaUID(board.uid) else { return }
            model.activeDrawing?.surface?.scroll(toPage: CGPoint(x: max(0, -pan.width / zoom), y: max(0, -pan.height / zoom)))
        }
        // Book notes at another zoom: the box opens again at the new one (its page saved first).
        .onChange(of: zoom) {
            guard let board = currentBoard, hostsBox(board), model.drawing?.leafUID == StudyBoards.openAreaUID(board.uid) else { return }
            leavingForMode = true
            if model.leaveBoardWriting(board) { writeAt(board, zone: nil) } else { leavingForMode = false }
        }
        // Add room grows the zone with its page; nothing else does (a corner drag in Set Up Zones).
        .task(id: "\(currentBoard?.uid ?? "")|\(model.writingRevision)|\(settingUpZones)") {
            guard let board = currentBoard, !settingUpZones else { return }
            var seen = seenPageHeights
            // Only the zone being written in can have had room added (the massive board: every zone's pages were
            // read at each change).
            for zone in pageCache.data(board, model).zones where zone.leaf?.uid == model.drawing?.leafUID {
                guard let leaf = zone.leaf, let first = model.actions.leafPages(leaf).first else { continue }
                let height = first.1.height
                defer { seen[leaf.uid] = height }
                guard let was = seen[leaf.uid], height > was, Double(height) > zone.place.height + 0.5 else { continue }
                try? model.actions.placeBoardZone(board, zone: zone.place.id, height: Double(height))
                model.changed()
            }
            if seen != seenPageHeights { seenPageHeights = seen }
        }
    }

    // MARK: - Zones (lane study-board-zones)

    /// A point on the screen as a point on the board (board units: one is one unit of a zone's page).
    private func boardPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - pan.width - dragPan.width) / max(0.1, zoom), y: (p.y - pan.height - dragPan.height) / max(0.1, zoom))
    }

    private func setUpZonesButton(hasBook: Bool, board: StudyBoard) -> some View {
        let button = Button {
            if settingUpZones {
                settingUpZones = false
                zoneDraft = nil
            } else {
                connectingFromCardID = nil
                leaveWriting(board, forMode: true)
                settingUpZones = true
            }
        } label: {
            Label(settingUpZones ? "Done" : "Set Up Zones", systemImage: settingUpZones ? "checkmark.circle" : "rectangle.dashed")
        }
        .buttonStyle(.bordered)
        .tint(settingUpZones ? .orange : Theme.accent)
        .controlSize(.small)
        .disabled(!hasBook && !settingUpZones)
        .help(hasBook ? "Make, move and size the board's zones" : "Give the board a book to make zones: Board › Name and Book…")
        .accessibilityIdentifier("studyBoard.setUpZones")
        #if os(macOS)
        return AnyView(settingUpZones ? AnyView(button.keyboardShortcut(.cancelAction)) : AnyView(button))
        #else
        return AnyView(button)
        #endif
    }

    /// A drag on empty board in Set Up Zones ends: its frame becomes a zone once it has a name and
    /// chapters. Too small, or off the board: said, never stretched or moved to fit.
    private func finishZoneDraft() {
        guard let draft = zoneDraft else { return }
        zoneDraft = nil
        do {
            _ = try StudyBoards.checkedFrame(x: draft.minX.rounded(), y: draft.minY.rounded(), width: draft.width.rounded(), height: draft.height.rounded())
            boardError = nil
            zoneSheet = ZoneSheetRequest(purpose: .new(CGRect(x: draft.minX.rounded(), y: draft.minY.rounded(),
                                                               width: draft.width.rounded(), height: draft.height.rounded())))
        } catch {
            boardError = "Drag a bigger area on the board: " + error.localizedDescription
        }
    }

    @ViewBuilder
    private func zoneSheetView(_ request: ZoneSheetRequest) -> some View {
        if let board = currentBoard {
            let book = model.actions.boardBook(board)
            switch request.purpose {
            case .new(let frame):
                ZoneSheet(book: book, start: ("", ""), save: { title, chapters in
                    try model.actions.addBoardZone(board, title: title, chapters: chapters, x: frame.minX, y: frame.minY,
                                                   width: frame.width, height: frame.height)
                    model.changed(); zoneSheet = nil
                }, cancel: { zoneSheet = nil })
            case .edit(let uid):
                if let leaf = model.actions.leaf(uid) {
                    ZoneSheet(book: book, start: (leaf.title, StudyBoards.chaptersLabel(model.actions.zoneChapters(leaf))), save: { title, chapters in
                        if title.trimmingCharacters(in: .whitespacesAndNewlines) != leaf.title { try model.actions.renameBoardZone(leaf, title) }
                        if chapters != model.actions.zoneChapters(leaf) { try model.actions.setBoardZoneChapters(leaf, chapters) }
                        model.changed(); zoneSheet = nil
                    }, cancel: { zoneSheet = nil })
                }
            }
        }
    }

    /// The pages drawn on the board: each live zone's first page at its place, and the open area's (not
    /// while its own canvas shows it: `skipping`).
    /// Only zones near the board's view (`near`, board units) are read: a zone far off is never read until the
    /// board comes near it. A zone's ink can run past its edge, so a zone counts as near by its ink's reach once
    /// read (`BoardPageCache.reach`), and by its frame and a margin before.
    private func boardInkPages(_ board: StudyBoard, zones: [(place: StudyBoardZone, leaf: WritingLeaf?)], near: CGRect,
                               skipping: String? = nil) -> [BoardInkTiles.Placed] {
        var placed: [BoardInkTiles.Placed] = []
        let version = pageCache.version(model)
        if let open = pageCache.data(board, model).open, open.removedAt == nil, open.uid != skipping,
           let page = pageCache.pages(open, model).first {
            placed.append(.init(id: open.uid, origin: .zero, drawing: page.1, version: version))
        }
        for zone in zones {
            guard let leaf = zone.leaf, leaf.uid != skipping else { continue }
            let offset = zoneDrag?.id == zone.place.id && zoneDrag?.resize == false ? zoneDrag!.offset : .zero
            let origin = CGPoint(x: zone.place.x + offset.width / max(0.1, zoom), y: zone.place.y + offset.height / max(0.1, zoom))
            guard StudyBoards.isNear(zone.place, origin: origin, reach: pageCache.reach(leaf.uid), near: near), let first = pageCache.pages(leaf, model).first else { continue }
            placed.append(.init(id: leaf.uid, origin: origin, drawing: first.1, version: version))
        }
        return placed
    }

    /// A zone on the board. In Set Up Zones it drags to move, its corner sizes it, and its menu renames,
    /// re-chapters or removes it; otherwise it is paper to write on. Only its part in the board's view takes
    /// touches and is seen by accessibility: SwiftUI's clip stops neither, and a big zone running up past the
    /// board's top took the toolbar's taps (the massive board: Set Up Zones "not hittable").
    private func zoneView(_ place: StudyBoardZone, leaf: WritingLeaf?, on board: StudyBoard, view: CGSize) -> some View {
        let drag = zoneDrag?.id == place.id ? zoneDrag : nil
        let moved = drag.map { $0.resize ? .zero : $0.offset } ?? .zero
        let grown = drag.map { $0.resize ? $0.offset : .zero } ?? .zero
        let size = CGSize(width: max(20, place.width * zoom + grown.width), height: max(10, place.height * zoom + grown.height))
        let origin = CGPoint(x: place.x * zoom + pan.width + dragPan.width + moved.width, y: place.y * zoom + pan.height + dragPan.height + moved.height)
        let frame = ZoneFrame(title: leaf?.title ?? "", chapters: leaf.map { StudyBoards.chaptersLabel(model.actions.zoneChapters($0)) } ?? "",
                              arrived: leaf != nil, settingUp: settingUpZones, size: size)
        let whole = CGRect(origin: origin, size: size)
        let seen = whole.intersection(CGRect(origin: .zero, size: view))
        let part = seen.isNull ? CGRect(origin: origin, size: .zero) : seen
        let label = leaf != nil ? "Zone \(leaf?.title ?? ""), chapters \(leaf.map { StudyBoards.chaptersLabel(model.actions.zoneChapters($0)) } ?? "")" : "Zone arriving"
        return AnyView(ZStack(alignment: .topLeading) {
            frame
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .position(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
            if settingUpZones, let leaf {
                // Its part in view: drag to move, the menu.
                Rectangle().fill(Color.clear)
                    .contentShape(Rectangle())
                    .frame(width: max(1, part.width), height: max(1, part.height))
                    .gesture(DragGesture(coordinateSpace: .named(BoardBoxHost.space))
                        .onChanged { zoneDrag = (place.id, $0.translation, false) }
                        .onEnded { value in
                            zoneDrag = nil
                            placeZone(board, place, x: place.x + Double(value.translation.width / max(0.1, zoom)),
                                      y: place.y + Double(value.translation.height / max(0.1, zoom)))
                        })
                    .contextMenu {
                        Button("Name and Chapters…") { zoneSheet = ZoneSheetRequest(purpose: .edit(leaf.uid)) }
                        Button("Remove Zone", role: .destructive) {
                            do { try model.actions.removeBoardZone(board, zone: leaf); boardError = nil; model.changed() } catch { boardError = error.localizedDescription }
                        }
                    }
                    .position(x: part.midX, y: part.midY)
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityIdentifier("studyBoard.zone")
            } else if !seen.isNull {
                Color.clear.frame(width: part.width, height: part.height)
                    .allowsHitTesting(false)
                    .position(x: part.midX, y: part.midY)
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityIdentifier("studyBoard.zone")
            }
        })
    }

    /// A zone's corner handle in Set Up Zones, when its corner is in the board's view. Drawn over every zone
    /// (a later zone lying over this one's corner took the drag on the massive board).
    @ViewBuilder
    private func zoneHandle(_ place: StudyBoardZone, leaf: WritingLeaf?, on board: StudyBoard, view: CGSize) -> some View {
        let drag = zoneDrag?.id == place.id ? zoneDrag : nil
        let moved = drag.map { $0.resize ? .zero : $0.offset } ?? .zero
        let grown = drag.map { $0.resize ? $0.offset : .zero } ?? .zero
        let left: CGFloat = CGFloat(place.x) * zoom + pan.width + dragPan.width + moved.width
        let top: CGFloat = CGFloat(place.y) * zoom + pan.height + dragPan.height + moved.height
        let width: CGFloat = max(20, CGFloat(place.width) * zoom + grown.width)
        let height: CGFloat = max(10, CGFloat(place.height) * zoom + grown.height)
        let corner = CGPoint(x: left + width - 7, y: top + height - 7)
        if settingUpZones, let leaf, CGRect(origin: .zero, size: view).contains(corner) {
            // A bigger place to take it than it's drawn.
            Rectangle().fill(Color.orange).frame(width: 14, height: 14)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
                // In the board's space: the handle moves with the drag, and a drag measured in its own space
                // came out about half as long (333 for 360).
                .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(BoardBoxHost.space))
                    .onChanged { zoneDrag = (place.id, $0.translation, true) }
                    .onEnded { value in
                        zoneDrag = nil
                        placeZone(board, place, width: place.width + Double(value.translation.width / max(0.1, zoom)),
                                  height: place.height + Double(value.translation.height / max(0.1, zoom)))
                    })
                .position(corner)
                .accessibilityLabel("Size zone \(leaf.title)")
        }
    }

    private func placeZone(_ board: StudyBoard, _ place: StudyBoardZone, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil) {
        do {
            try model.actions.placeBoardZone(board, zone: place.id, x: x.map { $0.rounded() }, y: y.map { $0.rounded() },
                                             width: width.map { $0.rounded() }, height: height.map { $0.rounded() })
            boardError = nil
            model.changed()
        } catch {
            boardError = error.localizedDescription
        }
    }

    // MARK: - Empty State & Sheets

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Create your first Study Board to arrange Bible passages and notes spatially and link them across books.")
                .font(.callout).foregroundStyle(.secondary)
            Button("New Board for \(model.location.book)") {
                do {
                    // A book's board (lane study-board-zones), titled with the book until he names it.
                    let b = try model.actions.createStudyBoard(title: "", book: StudyBoards.isBook(model.location.book) ? model.location.book : "")
                    selectedBoardUID = b.uid
                    boardError = nil
                    model.changed()
                } catch {
                    boardError = error.localizedDescription
                }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("studyBoard.quickStart")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private var newBoardSheet: some View {
        NavigationStack {
            Form {
                // A board for a book holds zones (lane study-board-zones); None makes a board of cards and Board notes.
                Picker("Book", selection: $newBoardBook) {
                    Text("None").tag("")
                    ForEach(LinksOut.books, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("studyBoard.newBoard.book")
                TextField(newBoardBook.isEmpty ? "Board title (e.g. Justification in Romans & Galatians)" : "Title (starts as \(newBoardBook))", text: $newBoardTitle)
                if let newBoardError {
                    Text(newBoardError).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("New Study Board")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingNewBoard = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        do {
                            let b = try model.actions.createStudyBoard(title: newBoardTitle, book: newBoardBook)
                            selectedBoardUID = b.uid
                            newBoardError = nil
                            model.changed()
                            showingNewBoard = false
                        } catch {
                            newBoardError = error.localizedDescription
                        }
                    }
                    .disabled(newBoardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && newBoardBook.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 220)
        #endif
    }

    private var addTextCardSheet: some View {
        NavigationStack {
            Form {
                TextField("Card title", text: $newCardTitle)
                TextEditor(text: $newCardBody).frame(minHeight: 100)
                Picker("Color", selection: $newCardColor) {
                    ForEach(["gold", "blue", "green", "rose", "purple", "orange"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                if let addCardError {
                    Text(addCardError).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("Add Note Card")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingAddText = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let board = currentBoard else { return }
                        let count = model.actions.boardCards(board, includeDeleted: false).count
                        let card = StudyBoardCard(
                            kind: .text,
                            title: newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                            body: newCardBody.trimmingCharacters(in: .whitespacesAndNewlines),
                            x: 180 + Double((count % 4) * 260),
                            y: 140 + Double((count / 4) * 180),
                            color: newCardColor
                        )
                        do {
                            _ = try model.actions.addStudyBoardCard(board, card: card)
                            addCardError = nil
                            newCardTitle = ""
                            newCardBody = ""
                            model.changed()
                            showingAddText = false
                        } catch {
                            // Retain the user's draft and display the error instead of dismissing.
                            addCardError = error.localizedDescription
                        }
                    }
                    .disabled(newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(width: 440, height: 320)
        #endif
    }

    // MARK: - Actions

    private var currentPassageLabel: String {
        let start = model.selection?.start ?? 1
        let end = model.selection?.end ?? start
        return end == start ? "\(model.location.book) \(model.location.chapter):\(start)" : "\(model.location.book) \(model.location.chapter):\(start)–\(end)"
    }

    private func pinCurrentPassage(to board: StudyBoard) {
        let b = model.location.book
        let c = model.location.chapter
        let s = model.selection?.start ?? 1
        let e = model.selection?.end ?? s
        let verses = model.library.verses(b, c, s, e, 6)
        let text = verses.map { "\($0.verse) \($0.text)" }.joined(separator: " ")
        let count = model.actions.boardCards(board, includeDeleted: false).count
        let card = StudyBoardCard(
            kind: .passage,
            title: currentPassageLabel,
            body: text,
            book: b,
            chapter: c,
            start: s,
            end: e,
            x: 180 + Double((count % 3) * 270),
            y: 130 + Double((count / 3) * 190),
            color: "blue"
        )
        do {
            _ = try model.actions.addStudyBoardCard(board, card: card)
            boardError = nil
            model.changed()
        } catch {
            boardError = error.localizedDescription
        }
    }

    private func commitArrow() {
        guard let board = currentBoard, let target = pendingArrowTarget else { return }
        do {
            _ = try model.actions.connectStudyBoardCards(board, from: target.from, to: target.to, label: arrowLabel)
            boardError = nil
            model.changed()
        } catch {
            boardError = error.localizedDescription
        }
        pendingArrowTarget = nil
        arrowLabel = ""
    }

    private func cardAccent(_ name: String) -> Color {
        let pair = ChapterLayout.inkColors[name] ?? ChapterLayout.inkColors["gold"]!
        return Color(hex: scheme == .dark ? pair.dark : pair.light)
    }
}

private struct StudyBoardCardSizeKey: PreferenceKey {
    static var defaultValue: [String: CGSize] = [:]
    static func reduce(value: inout [String: CGSize], nextValue: () -> [String: CGSize]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// A study board's leaf pages as last read, by the study's writing revision (lane study-board-zones): a body
/// that runs for a pan, a zoom or a drag reads them from here; a change to any writing reads them again.
final class BoardPageCache {
    private var revision = -1
    private var pages: [String: [(String, DrawingData)]] = [:]
    /// Each leaf's first page's ink reach (its page joined with its ink), in the page's units, as last read.
    /// Kept across writing changes: a zone's reach only says whether it's near the view.
    private var reaches: [String: CGRect] = [:]

    /// The study's writing as it stands: a leaf saved, a page kept as the box writes (`scrollRevision`), or anything else.
    @MainActor func version(_ model: AppModel) -> Int { model.writingRevision &+ model.scrollRevision &* 7_919 &+ model.revision &* 1_000_003 }

    @MainActor func pages(_ leaf: WritingLeaf, _ model: AppModel) -> [(String, DrawingData)] {
        let now = version(model)
        if now != revision { revision = now; pages = [:] }
        if let hit = pages[leaf.uid] { return hit }
        let read = model.actions.leafPages(leaf)
        pages[leaf.uid] = read
        if let first = read.first?.1 {
            let page = CGRect(x: 0, y: 0, width: first.width, height: first.height)
            reaches[leaf.uid] = WritingLeaves.bounds(first).map { $0.union(page) } ?? page
        }
        return read
    }

    func reach(_ uid: String) -> CGRect? { reaches[uid] }

    /// What the board page shows of the study's boards, read once per change (`version`): every board's
    /// version rows were fetched and merged several times at each frame of a pan (the massive board's stalls).
    struct BoardData {
        var cards: [StudyBoardCard]
        var arrows: [StudyBoardArrow]
        var zones: [(place: StudyBoardZone, leaf: WritingLeaf?)]
        var removedCards: [StudyBoardCard]
        var removedZones: [WritingLeaf]
        var book: String
        var open: WritingLeaf?
    }
    private var dataVersion = -1
    private var boardList: [StudyBoard]?
    private var boardData: [String: BoardData] = [:]

    @MainActor private func fresh(_ model: AppModel) {
        let now = version(model)
        if now != dataVersion { dataVersion = now; boardList = nil; boardData = [:] }
    }

    @MainActor func boards(_ model: AppModel) -> [StudyBoard] {
        fresh(model)
        if let boardList { return boardList }
        let read = model.actions.studyBoards()
        boardList = read
        return read
    }

    @MainActor func data(_ board: StudyBoard, _ model: AppModel) -> BoardData {
        fresh(model)
        if let hit = boardData[board.uid] { return hit }
        let all = model.actions.boardCards(board, includeDeleted: true)
        let read = BoardData(cards: all.filter { $0.deletedAt == nil }, arrows: model.actions.boardArrows(board, includeDeleted: false),
                             zones: model.actions.boardZones(board), removedCards: all.filter { $0.deletedAt != nil },
                             removedZones: model.actions.boardZones(board, removed: true).compactMap(\.leaf),
                             book: model.actions.boardBook(board), open: model.actions.leaf(StudyBoards.openAreaUID(board.uid)))
        boardData[board.uid] = read
        return read
    }

    private var summaryKey = ""
    private var summaryParts: [String] = []
    /// The debug summary's zone lines, worked out again only when `key` changes.
    func summary(_ key: String, _ make: () -> [String]) -> [String] {
        if key != summaryKey { summaryKey = key; summaryParts = make() }
        return summaryParts
    }
}
