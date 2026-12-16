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
    /// A card's corner grip under way (lane board-card-grip): the card and the finger's move on the screen. A
    /// gesture state, so a drag the system cancels leaves no preview behind and writes nothing.
    @GestureState private var gripDrag: (id: String, drag: CGSize)? = nil
    @State private var connectingFromCardID: String? = nil
    @State private var showingNewBoard = false
    @State private var newBoardTitle = ""
    @State private var newBoardError: String? = nil
    // Lane board-text-boxes: the text card typed in, the card selected, a text card's side being dragged, the last click
    // (a second one soon after, in the same place, is a double click), the cursor's place, and where the board stood
    // before it moved to keep the cursor in view.
    @State private var typing = BoardCardTyping()
    @State private var selectedCardID: String? = nil
    @GestureState private var sideDrag: (id: String, side: BoardCardSide, drag: CGSize)? = nil
    @State private var sizing = SizingStart()
    @State private var lastClick: (at: TimeInterval, point: CGPoint, card: String?)? = nil
    @State private var caret: CGRect? = nil
    @State private var typingPan: (before: CGSize, now: CGSize)? = nil
    @FocusState private var cardKeys: Bool
    /// The last colour he gave a text card: the next one starts in it.
    @State private var lastCardColor = "gold"
    @Environment(\.pageTab) private var host
    /// How tall a text card was when a drag took its side: its height grows with the drag, so it can't be read then.
    final class SizingStart { var tall: Double = 0 }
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
    /// A zone being dragged in Set Up Zones: moved (`handle` nil) or sized from one of its eight handles.
    @State private var zoneDrag: (id: String, offset: CGSize, handle: StudyBoards.ZoneHandle?)? = nil
    @State private var newBoardBook = ""
    /// He picked the book (or None) himself: the title he types no longer moves it.
    @State private var bookPicked = false
    // Lane study-board-zones, writing: the board's Pen (the Mac's writing, on while its icon fills; on the
    // iPad writing is on unless left with Done or Pen), a mode turned on that leaves the writing for a
    // while (not his Done), each zone page's height as last seen (Add room grows the zone with it), and the
    // touch on another zone that already moved the writing there.
    @State private var penOn = false
    /// The zone catchers' touches, shared out by touch (lane board-finger-cards, `ZoneTouchRouter`): one ink owner,
    /// one finger owner. A finger where fingers don't write pans the board, or moves or sizes a card in another zone;
    /// a tap, lifted without moving, moves the writing there (lane board-fill-pan). In a box, so routing never redraws.
    @State private var touchRouter = BoardTouchRouter()
    /// A card or grip a finger holds with the Pen on (either route): the move so far on the screen, nothing written
    /// until it lifts, and when it was taken (a lift after the Pencil touched since writes nothing).
    @State private var fingerCard: (hit: BoardCardTouch.Hit, drag: CGSize, since: TimeInterval)? = nil
    #if DEBUG
    /// What the last finger pan did, for StudyBoardZonesUITests (WOL_BOARD_SUMMARY).
    @State private var fingerNote = ""
    #endif
    @State private var padWritingOff = false
    // Lane board-add-verses: the Pin field's text, the problem with the text it was said for (shown only while the
    // field still holds that text), its focus, and the board's outer width (its own row below 600 points).
    @State private var pinText = ""
    @State private var pinProblem: (words: String, text: String)? = nil
    @FocusState private var pinFocused: Bool
    @State private var pinWidth: CGFloat = 1000
    #if DEBUG
    /// Which of the toolbar's two layouts shows ("bar": the field on the buttons' row; "own": its own row), for the
    /// UI test's summary.
    @State private var pinRowShown = ""
    #endif
    @State private var leavingForMode = false
    @State private var seenPageHeights: [String: Int] = [:]
    /// Each leaf's pages as last read, kept until the study's writing changes: a pan or a zoom redraws the
    /// board without reading every page again (the massive board's 107,068 strokes took 1.6 s a read).
    @State private var pageCache = BoardPageCache()
    /// The first stroke on another zone (or on Book notes while a zone is written in), as it is drawn: kept
    /// as ink there when it lifts, never dropped (`zoneTouched`).
    @State private var firstInk: FirstInk? = nil
    @Environment(\.scenePhase) private var scenePhase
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
        watchingTyping(watchingWriting(page))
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
                    .zIndex(1)  // the Pin field's problem line hangs over the board, taking no room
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
        // The board's outer width as offered (never the toolbar's own): the Pin field's row comes from it.
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pinWidth = $0 }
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
            model.keepBoardStrokesAside()
            if let board = currentBoard { leaveWriting(board) }
            if model.boardOnScreen == currentBoard?.uid { model.boardOnScreen = nil }
            model.boardLanding = nil
            model.boardFieldFocused = false
        }
        .onChange(of: currentBoard?.uid) { _, uid in
            model.boardOnScreen = uid
            model.boardLanding = nil
        }
        .onChange(of: pinFocused) { _, focused in model.boardFieldFocused = focused }
        .onChange(of: model.boardFieldAway) { pinFocused = false }  // back to writing: the keyboard leaves
        .sheet(isPresented: $showingNewBoard) { newBoardSheet }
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
                        model.boardLanding = nil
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
                bookPicked = false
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
        let data = pageCache.data(board, model)
        let ownRow = Device.isPhone || pinWidth < 600
        let removedCards = data.removedCards
        let removedZones = data.removedZones
        let hasBook = !data.book.isEmpty
        let least = minZoom(board)
        // Every button stays whole and on screen at every width (branch review; the author: never drop or bury a tool).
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
        .fixedSize()
        // The field on its own row above the buttons, which wrap onto as many rows as they need.
        let stacked = VStack(alignment: .leading, spacing: 6) {
            pinField(board, ownRow: true)
            FlowLayout(spacing: 8) {
                toolbarButtons(board, hasBook: hasBook, removedCards: removedCards, removedZones: removedZones)
                zoomControls
            }
        }
        #if DEBUG
        .onAppear { pinRowShown = "own" }
        #endif
        return Group {
            // The iPhone and a board under 600 points: the field on its own row. Wider, one row with the field when it
            // all fits, else the field on its own row.
            if ownRow {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        pinField(board, ownRow: false)
                        toolbarButtons(board, hasBook: hasBook, removedCards: removedCards, removedZones: removedZones)
                        zoomControls
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    #if DEBUG
                    .onAppear { pinRowShown = "bar" }
                    #endif
                    stacked
                }
            }
        }
        // Connect's and Set Up Zones' orange line, under the toolbar's right end: no layout, so turning a mode on or off
        // never changes the row chosen or the toolbar's height (re-check of 0a63f5ea).
        .overlay(alignment: .bottomTrailing) { modeLine }
        .overlay(alignment: .bottomLeading) {
            // The problem under the field, over the board: no layout, so the board's height never jumps.
            if let problem = pinProblem, problem.text == pinText {
                Text(problem.words)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Theme.window, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("studyBoard.pinProblem")
                    .fixedSize()
                    // A frame of no height at the toolbar's foot, the line hanging below it (4 points down).
                    .frame(height: 0, alignment: .top)
                    .offset(y: 4)
                    .allowsHitTesting(false)
            }
        }
        .background {
            // Escape lets go of the landing point (the Mac), unless the box is open on the board (its Done has Escape)
            // or Set Up Zones is (its Done has it).
            // A card typed in or selected has Escape first.
            if model.boardLanding?.boardUID == board.uid, !settingUpZones, !hostsBox(board), typing.cardID == nil, selectedCardID == nil {
                Button("Clear Landing Point") { model.clearBoardLanding() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The line a mode shows while it's on ("Tap where the arrow starts…", "Setting up zones · …"), hung below the
    /// toolbar's foot like the problem line: it takes no room and no touches.
    private var modeLine: some View {
        Group {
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
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.window.opacity(connectingFromCardID != nil || settingUpZones ? 1 : 0), in: RoundedRectangle(cornerRadius: 6))
        .fixedSize()
        .frame(height: 0, alignment: .top)
        .offset(y: 4)
        .allowsHitTesting(false)
    }

    /// The toolbar's buttons after the Pin field (each whole: a row of its own when they don't all fit).
    @ViewBuilder private func toolbarButtons(_ board: StudyBoard, hasBook: Bool, removedCards: [StudyBoardCard],
                                             removedZones: [WritingLeaf]) -> some View {
        Button { newTextCard(board, at: nil) } label: { Label("Text Card", systemImage: "note.text.badge.plus") }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("A card to type in (or double-click the board)")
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
                    Button("Restore “\(card.name)”") {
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
    }

    /// The Pin field (lane board-add-verses): typed or Scribbled verses, pinned on Return or Pin; Pin with the field
    /// empty pins the Bible's selection, or with none puts the cursor in the field.
    private func pinField(_ board: StudyBoard, ownRow: Bool) -> some View {
        let prompt = model.pinSelectionLabel.map { "Pin \($0), or type verses" } ?? "Verses to pin: Rom 8:28; Ps 23"
        return HStack(spacing: 6) {
            TextField("Type verses to pin", text: $pinText, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($pinFocused)
                .onSubmit { submitPin(board) }
                .frame(minWidth: ownRow ? 0 : 180, idealWidth: ownRow ? nil : 240, maxWidth: ownRow ? .infinity : 260)
                .accessibilityLabel("Type verses to pin")
                .accessibilityIdentifier("studyBoard.pinField")
            Button { submitPin(board) } label: { Label("Pin", systemImage: "pin") }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studyBoard.pinPassage")
        }
    }

    /// Return or Pin: what reads is pinned, the bad pieces stay with their line; after a clean Return the field lets
    /// go so the keyboard leaves and the cards show.
    private func submitPin(_ board: StudyBoard) {
        let typed = pinText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            pinText = ""; pinProblem = nil
            if model.pinSelection() != nil { model.pinNow(to: board, fromBar: false) } else { pinFocused = true }
            return
        }
        let out = model.pinTyped(typed, to: board)
        pinText = out.left
        pinProblem = out.problem.map { ($0, out.left) }
        if out.left.isEmpty {
            pinFocused = false
        } else {
            DispatchQueue.main.async { pinFocused = true }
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
        let fingerInks = self.fingerInks
        let gripsAllowed = gripsShow(hosted: hosted, inZone: inZone, fingerInks: fingerInks)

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
                // Lane board-zones-pin: a tap on empty board in Set Up Zones makes a zone too, of the least size.
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            if settingUpZones {
                                finishZoneDraft(CGRect(origin: boardPoint(value.location), size: .zero))
                            } else if connectingFromCardID == nil {
                                boardClicked(board, at: value.location)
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
                    ZoneCatcher(fingerInks: fingerInks) { zoneTouched($0, board: board, zone: nil, at: .zero, view: geo.size) }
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
                if let drawn = zoneDraft {
                    let draft = StudyBoards.fittedFrame(drawn)
                    Rectangle()
                        .strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .frame(width: draft.width * zoom, height: draft.height * zoom)
                        .position(x: draft.midX * zoom + pan.width, y: draft.midY * zoom + pan.height)
                        .allowsHitTesting(false)
                }

                // Draggable cards layer (drawn beneath arrowheads; measures real bounds for exact arrow edges).
                // A card only where it's in the board's view, and touched only there: one past the board's top
                // edge took the toolbar's taps (the massive board: Set Up Zones "not hittable").
                ForEach(cards.map(shown).filter { cardInView($0, geo.size, partly: true) && $0.id != typing.cardID }) { card in
                    let inside = cardInView(card, geo.size, partly: false)
                    if card.kind == .text {
                        textCard(card, on: board, view: geo.size)
                    } else {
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
                    // Its corner grip right after it (lane board-card-grip): beside the card, so not scaled with it,
                    // and under every card drawn after it, so a card on top keeps its own touches. Where the card
                    // takes touches, or a finger moves it with the Pen on (Book notes' canvas over it, fingers
                    // scrolling: lane board-finger-cards); never in Set Up Zones or Connect, never on the iPhone.
                    if gripsAllowed, let stored = cardMap[card.id], gripShows(stored, geo.size) {
                        cardGrip(stored, on: board)
                        if stored.kind == .text, selectedCardID == card.id { cardSides(stored, on: board) }
                    }
                }
                typingLayer(board, view: geo.size)
                if let uid = selectedCardID, typing.cardID == nil, let card = cardMap[uid], card.kind == .text, connectingFromCardID == nil,
                   !settingUpZones, cardInView(card, geo.size, partly: true), activeCardDrag == nil, sideDrag == nil, gripDrag == nil {
                    cardBar(card, on: board, view: geo.size)
                }

                // Live curved arrows layer terminating cleanly at measured card rectangular bounds.
                Canvas { context, _ in
                    for arrow in arrows {
                        guard let from = cardMap[arrow.fromCardID], let to = cardMap[arrow.toCardID] else { continue }
                        let c1 = cardCenter(shown(from))
                        let c2 = cardCenter(shown(to))
                        // Measured at the usual width (the card is laid out at it, then scaled): times its own size
                        // and the zoom (lane board-card-grip).
                        let fromSize = cardScreenSize(shown(from))
                        let toSize = cardScreenSize(shown(to))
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
                    if let from = cardMap[arrow.fromCardID].map(shown), let to = cardMap[arrow.toCardID].map(shown), !arrow.label.isEmpty {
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
                // Lane board-add-verses: a small faint cross where the next card goes. Takes no touches.
                if let spot = landingCross(board, cards: cards, zones: zones) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 7)); path.addLine(to: CGPoint(x: 14, y: 7))
                        path.move(to: CGPoint(x: 7, y: 0)); path.addLine(to: CGPoint(x: 7, y: 14))
                    }
                    .stroke(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: 14, height: 14)
                    .position(x: spot.x * zoom + pan.width + dragPan.width, y: spot.y * zoom + pan.height + dragPan.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                // Set Up Zones: each zone's handles over everything (a card lying on the massive board's zone 28
                // corner took its drag).
                if settingUpZones {
                    ForEach(zones.filter { screenRect($0.place).intersects(CGRect(origin: .zero, size: geo.size)) }, id: \.place.id) { zone in
                        zoneHandles(zone.place, leaf: zone.leaf, on: board, view: geo.size)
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
            // Lane board-add-verses: the middle of the view, where a card goes on a board of no book; a pan or a zoom
            // that takes the cross out of view ends the landing point.
            .onChange(of: geo.size, initial: true) { _, size in
                noteViewCentre(board, size: size, from: nil)
                keepCaretInView(size)  // the iPad's keyboard came up, or the tile was sized
            }
            .onChange(of: caret) { keepCaretInView(geo.size) }
            .background { cardKeyCatcher(board) }
            // Pan and zoom as one view: 100% changes both at once, and each is compared with the view before it.
            .onChange(of: BoardView(pan: pan, zoom: zoom)) { old, _ in
                noteViewCentre(board, size: geo.size, from: (old.pan, Double(old.zoom)))
            }
        }
        #if os(macOS)
        // A two-finger scroll pans the board, the Pen on or off (lane board-fill-pan).
        .background { BoardScrollMonitor { scrollPan($0, board: board) } }
        #endif
        // Fills the rest of its tab (lane board-fill-pan); idealHeight keeps 540 where nothing gives a height
        // (DebugScene's fixed-size picture).
        .frame(minHeight: 300, idealHeight: 540, maxHeight: .infinity)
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
        let held = fingerCard.flatMap { $0.hit == BoardCardTouch.Hit(id: card.id, part: .card) ? $0.drag : nil }
        let drag = (activeCardDrag?.id == card.id) ? activeCardDrag!.offset : (held ?? .zero)
        // A text card is drawn down from its top, held in place however tall its words make it.
        let down = card.kind == .text ? cardScreenSize(card).height / 2 - BoardTextType.top * zoom : 0
        return CGPoint(
            x: CGFloat(card.x) * zoom + pan.width + dragPan.width + drag.width,
            y: CGFloat(card.y) * zoom + pan.height + dragPan.height + drag.height + down
        )
    }

    /// A card's rectangle on the board's view, as drawn.
    private func cardFrame(_ card: StudyBoardCard) -> CGRect {
        let c = cardCenter(card), size = cardScreenSize(card)
        return CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: - A card's corner grip (lane board-card-grip)

    /// The card as drawn: with the width its grip gives while the grip is dragged, by SwiftUI's drag or a finger with
    /// the Pen on (nothing is written until the end).
    private func shown(_ card: StudyBoardCard) -> StudyBoardCard {
        if let s = sideDrag, s.id == card.id { return sizedText(card, s.side, s.drag) }
        let drag: CGSize
        if let g = gripDrag, g.id == card.id {
            drag = g.drag
        } else if let f = fingerCard, f.hit == BoardCardTouch.Hit(id: card.id, part: .grip) {
            drag = f.drag
        } else {
            return card
        }
        if card.kind == .text { return sizedText(card, .corner, drag) }
        var c = card
        c.width = StudyBoards.gripWidth(from: card.width, half: halfOnScreen(card), drag: drag)
        return c
    }

    /// A card's size on the screen: its measured size at the usual width (a fallback before it is measured), times
    /// its own size and the zoom.
    private func cardScreenSize(_ card: StudyBoardCard) -> CGSize {
        if card.kind == .text {  // its words wrap to its width at the usual type, never scaled by it
            return CGSize(width: CGFloat(StudyBoards.textWidth(card.width)) * zoom, height: CGFloat(tall(card)) * zoom)
        }
        let f = zoom * CGFloat(StudyBoards.cardScale(card.width))
        let measured = cardSizes[card.id] ?? CGSize(width: CGFloat(StudyBoards.cardBase), height: 100)
        return CGSize(width: measured.width * f, height: measured.height * f)
    }

    private func halfOnScreen(_ card: StudyBoardCard) -> CGSize {
        let size = cardScreenSize(card)
        return CGSize(width: size.width / 2, height: size.height / 2)
    }

    /// Whether grips show at all: the board's own layer takes touches, or (Book notes' canvas over it) a finger moves
    /// cards with the Pen on, fingers scrolling (lane board-finger-cards); no mode that owns a drag; a board he can change.
    private func gripsShow(hosted: Bool, inZone: Bool, fingerInks: Bool) -> Bool {
        !Device.isPhone && !settingUpZones && connectingFromCardID == nil && (!hosted || inZone || !fingerInks)
    }

    /// A card's grip shows when the card is in the board's view (partly will do: a card sized past the view's edge
    /// can be sized back), wide enough on the screen to size by hand, and the knob itself is in the view.
    private func gripShows(_ card: StudyBoardCard, _ view: CGSize) -> Bool {
        let c = cardCenter(card), half = halfOnScreen(card)
        // The knob itself in the view too: past the board's edge it would take the touches of what lies there.
        let knob = CGPoint(x: c.x + half.width, y: c.y + half.height)
        return cardInView(card, view, partly: true) && cardScreenSize(card).width >= 60
            && CGRect(origin: .zero, size: view).insetBy(dx: 15, dy: 15).contains(knob)
    }

    /// The grip: a knob at the card's lower right; a drag scales the card about its centre, the knob following
    /// the finger along the card's diagonal. Written once, at the end, and only when the width changed.
    private func cardGrip(_ card: StudyBoardCard, on board: StudyBoard) -> some View {
        let live = shown(card)
        let half = halfOnScreen(live)
        let c = cardCenter(live)
        return ZoneKnob(corner: true, dimmed: false)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityIdentifier("studyBoard.cardGrip")
            .accessibilityLabel("Size \(card.name)")
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($gripDrag) { value, state, _ in
                        if state == nil { sizing.tall = tall(card) }
                        state = (card.id, value.translation)
                    }
                    .onEnded { value in
                        if card.kind == .text { return finishTextSize(board, card, .corner, value.translation) }
                        finishCardSize(board, card, StudyBoards.gripWidth(from: card.width, half: halfOnScreen(card), drag: value.translation))
                    }
            )
            .position(x: c.x + half.width, y: c.y + half.height)
    }

    private func finishCardSize(_ board: StudyBoard, _ card: StudyBoardCard, to: StudyBoardCard) {
        guard to.width != card.width || to.height != card.height || to.x != card.x else { return }
        do {
            if card.kind == .text {
                try model.actions.sizeStudyBoardTextCard(board, cardID: card.id, x: to.x, y: to.y, width: to.width, height: to.height)
            } else {
                try model.actions.resizeStudyBoardCard(board, cardID: card.id, width: to.width)
            }
            boardError = nil
            model.changed()
            FeatureUse.count(.boardCardSized)
        } catch {
            boardError = error.localizedDescription
        }
    }

    private func finishCardSize(_ board: StudyBoard, _ card: StudyBoardCard, _ width: Double) {
        var to = card
        to.width = width
        finishCardSize(board, card, to: to)
    }

    private func boardCardView(_ card: StudyBoardCard, on board: StudyBoard) -> some View {
        let tint = cardAccent(card.color)
        let isSource = connectingFromCardID == card.id, picked = selectedCardID == card.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if card.title.isEmpty {
                    cardWords(card)  // no title: its words start at the top
                } else {
                    Image(systemName: card.kind == .passage ? "book.closed" : "note.text")
                        .font(.system(size: CardType.icon))
                        .foregroundStyle(tint)
                    Button {
                        if let ref = card.passageRef {
                            close()
                            model.show(ref)
                        }
                    } label: {
                        Text(card.title)
                            .font(.system(size: CardType.title, weight: .semibold))
                            .foregroundStyle(card.kind == .passage ? Theme.accent : .primary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 4)
                removeButton(card, on: board)
            }
            if !card.title.isEmpty, !card.body.isEmpty { cardWords(card) }
        }
        .padding(10)
        // Laid out in board units with fixed-size type, then scaled as one piece: zooming makes the card bigger
        // or smaller whole and never re-wraps it (lane board-card-shape; it re-wrapped at `width * zoom`).
        .frame(width: CGFloat(StudyBoards.cardBase), alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSource ? Color.orange : picked ? Theme.accent : tint.opacity(0.65), lineWidth: isSource || picked ? 2.2 : 1.1)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.08), radius: 5, y: 2)
        .scaleEffect(zoom * CGFloat(StudyBoards.cardScale(card.width)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studyBoard.card")
        .onTapGesture { cardClicked(card, on: board) }
        .gesture(cardMove(card, on: board))
    }

    private func cardMove(_ card: StudyBoardCard, on board: StudyBoard) -> some Gesture {
        // In the board's view's points (global), not the scaled card's own.
        DragGesture(coordinateSpace: .global)
            .onChanged { value in
                activeCardDrag = (card.id, value.translation)
            }
            .onEnded { value in
                activeCardDrag = nil
                finishCardMove(board, card, by: value.translation)
            }
    }

    private func removeButton(_ card: StudyBoardCard, on board: StudyBoard) -> some View {
        Button { remove(card, from: board) } label: {
            Image(systemName: "xmark")
                .font(.system(size: CardType.close))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(card.name)")
    }

    private func cardWords(_ card: StudyBoardCard) -> some View {
        Text(card.body)
            .font(.custom(ReadingLook.shared.style.face.family, fixedSize: CardType.body))
            .lineLimit(6)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
    }

    // MARK: - Text cards (lane board-text-boxes; Model/BoardTextCard.swift, Views/BoardTextCardViews.swift)

    /// How tall a text card is drawn, in board units.
    private func tall(_ card: StudyBoardCard) -> Double {
        cardSizes[card.id].map { Double($0.height) } ?? StudyBoards.aboutTall(card)
    }

    private func sizedText(_ card: StudyBoardCard, _ side: BoardCardSide, _ drag: CGSize) -> StudyBoardCard {
        StudyBoards.sized(card, side: side, by: CGSize(width: drag.width / zoom, height: drag.height / zoom), tall: sizing.tall)
    }

    /// A text card: its words as Markdown, whole, wrapped to its width; scaled by the zoom from its top left.
    private func textCard(_ card: StudyBoardCard, on board: StudyBoard, view: CGSize) -> some View {
        let tint = cardAccent(card.color)
        let isSource = connectingFromCardID == card.id, picked = selectedCardID == card.id
        let at = cardFrame(card).origin
        return VStack(alignment: .leading, spacing: 6) {
            if !card.title.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "note.text").font(.system(size: CardType.icon)).foregroundStyle(tint)
                    Text(card.title).font(.system(size: CardType.title, weight: .semibold)).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !card.body.isEmpty { BoardCardWords(text: card.body, book: pageCache.data(board, model).book).allowsHitTesting(connectingFromCardID == nil) }  // in Connect a click on a reference joins the card
        }
        .padding(BoardTextType.insets)
        .frame(width: CGFloat(StudyBoards.textWidth(card.width)), alignment: .topLeading)
        .frame(minHeight: CGFloat(max(40, card.height)), alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSource ? Color.orange : picked ? Theme.accent : tint.opacity(0.65), lineWidth: isSource || picked ? 2.2 : 1.1)
        )
        .overlay(alignment: .topTrailing) { removeButton(card, on: board).padding(.top, 9).padding(.trailing, 9) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.08), radius: 5, y: 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studyBoard.textCard")
        .onTapGesture { cardClicked(card, on: board) }
        .gesture(cardMove(card, on: board))
        .background(GeometryReader { proxy in Color.clear.preference(key: StudyBoardCardSizeKey.self, value: [card.id: proxy.size]) })
        .scaleEffect(zoom, anchor: .topLeading)
        .offset(x: at.x, y: at.y)
        // The board's own size whatever the card's, so a tall card never stretches the board.
        .frame(width: view.width, height: view.height, alignment: .topLeading)
    }

    /// The card he's typing in, over the others.
    @ViewBuilder private func typingLayer(_ board: StudyBoard, view: CGSize) -> some View {
        if let card = typing.card, typing.boardUID == board.uid {
            let at = cardFrame(card).origin
            BoardCardEditor(typing: typing, cardID: card.id, width: CGFloat(StudyBoards.textWidth(card.width)), least: CGFloat(card.height), zoom: zoom,
                            tint: cardAccent(card.color), book: pageCache.data(board, model).book,
                            end: { endTyping(select: true) }, caret: { caret = $0 })
                .id(card.id)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: StudyBoardCardSizeKey.self,
                                           value: [card.id: CGSize(width: proxy.size.width / zoom, height: proxy.size.height / zoom)])
                })
                .offset(x: at.x, y: at.y)
                .frame(width: view.width, height: view.height, alignment: .topLeading)
        }
    }

    /// A selected text card's sides, a drag on one sizing it: the words re-wrap, the other side stays.
    private func cardSides(_ card: StudyBoardCard, on board: StudyBoard) -> some View {
        let f = cardFrame(shown(card)), thick: CGFloat = Device.kind == "Mac" ? 10 : 22
        return ForEach([BoardCardSide.left, .right, .bottom], id: \.self) { side in
            let across = side == .bottom
            Capsule().fill(Theme.accent).frame(width: across ? 22 : 4, height: across ? 4 : 22)
                .frame(width: across ? max(20, f.width - 40) : thick, height: across ? thick : max(20, f.height - 40))
                .contentShape(Rectangle())
                #if os(macOS)
                .pointerStyle(.frameResize(position: side == .left ? .leading : side == .right ? .trailing : .bottom))
                #endif
                .highPriorityGesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .updating($sideDrag) { value, state, _ in
                            if state == nil { sizing.tall = tall(card) }
                            state = (card.id, side, value.translation)
                        }
                        .onEnded { finishTextSize(board, card, side, $0.translation) }
                )
                .accessibilityElement()
                .accessibilityIdentifier("studyBoard.cardSide.\(side)")
                .accessibilityLabel(across ? "Height of \(card.name)" : "Width of \(card.name)")
                .position(x: side == .left ? f.minX : side == .right ? f.maxX : f.midX, y: across ? f.maxY : f.midY)
        }
    }

    private func finishTextSize(_ board: StudyBoard, _ card: StudyBoardCard, _ side: BoardCardSide, _ drag: CGSize) {
        finishCardSize(board, card, to: sizedText(card, side, drag))
    }

    private func cardBar(_ card: StudyBoardCard, on board: StudyBoard, view: CGSize) -> some View {
        let f = cardFrame(card)
        // Over the card; under it when its top is at the board's edge; held inside the view.
        let y = f.minY >= 44 ? f.minY - 22 : min(f.maxY + 24, view.height - 20)
        return BoardCardBar(color: card.color, accent: cardAccent, edit: { edit(card, on: board) }, recolor: { color in
            if onBoard({ try model.actions.recolorStudyBoardCard(board, cardID: card.id, color: color) }) { lastCardColor = color }
        }, remove: { remove(card, from: board) })
            .position(x: min(max(f.midX, 60), max(60, view.width - 60)), y: y)
    }

    /// A change to the board, redrawn; what stops it is said over the board.
    @discardableResult
    private func onBoard(_ change: () throws -> Void) -> Bool {
        do { try change(); boardError = nil; model.changed(); return true }
        catch { boardError = error.localizedDescription; return false }
    }

    /// Whether this click is the second of a double click: soon after the last, on the same card or the same place.
    private func clickedAgain(_ card: String?, at point: CGPoint = .zero) -> Bool {
        #if os(macOS)
        let soon = NSEvent.doubleClickInterval, near: CGFloat = 6
        #else
        let soon = 0.4, near: CGFloat = 24
        #endif
        let now = ProcessInfo.processInfo.systemUptime
        let again = lastClick.map { $0.card == card && now - $0.at <= soon && hypot($0.point.x - point.x, $0.point.y - point.y) <= near } ?? false
        lastClick = again ? nil : (now, point, card)
        return again
    }

    /// A click on open board (or a zone's paper): the second of two makes a text card there; one that ends typing or
    /// lets go of a card does nothing else; any other is where the next card goes (lane board-add-verses).
    private func boardClicked(_ board: StudyBoard, at point: CGPoint) {
        if clickedAgain(nil, at: point) { return newTextCard(board, at: boardPoint(point)) }
        if typing.cardID != nil { return endTyping() }
        if selectedCardID != nil { selectedCardID = nil; return }
        landingTapped(board, at: boardPoint(point))
    }

    /// A click on a card: Connect's, or it selects it; the second of two types in a text card.
    private func cardClicked(_ card: StudyBoardCard, on board: StudyBoard) {
        if let mode = connectingFromCardID {
            if mode.isEmpty {
                connectingFromCardID = card.id
            } else if mode != card.id {
                pendingArrowTarget = (from: mode, to: card.id)
                arrowLabel = ""
                connectingFromCardID = nil
            }
            return
        }
        guard !settingUpZones else { return }
        let again = clickedAgain(card.id)
        endTyping()
        guard typing.cardID == nil else { return }  // its words couldn't be kept: it stays open
        pinFocused = false
        if again, card.kind == .text { return edit(card, on: board) }
        if selectedCardID == card.id { cardKeys = true } else { selectedCardID = card.id }  // its keys: cardKeyCatcher
    }

    /// The Pen's writing is put by while a card is typed in, and comes back after, as for Connect.
    private func readyToType(_ board: StudyBoard) -> Bool {
        if case .asOf = model.historyMode { boardError = "You’re looking at an earlier day. Go back to now to change the board."; return false }
        endTyping()
        guard typing.cardID == nil, leaveWriting(board, forMode: true) else { return false }
        settingUpZones = false; zoneDraft = nil; connectingFromCardID = nil
        pinFocused = false; selectedCardID = nil; caret = nil; typingPan = nil
        typing.use(recovery: StudyDrafts.boardCard(Store.folder, slot: model.slot, host: host, board: board.uid)) { [weak model] in model?.actions }
        return true
    }

    private func edit(_ card: StudyBoardCard, on board: StudyBoard) {
        guard readyToType(board), let now = model.actions.boardCards(board).first(where: { $0.id == card.id }) else { return }
        boardError = nil
        typing.begin(now, on: board.uid, isNew: false)
    }

    /// A new text card, typed in at once: where he double-clicked, else (the button) the landing point or the middle of
    /// the view. Nothing is on the board until he types a word.
    private func newTextCard(_ board: StudyBoard, at point: CGPoint?) {
        guard readyToType(board) else { return }
        let cards = model.actions.boardCards(board)
        guard cards.count < StudyBoards.maxCardsPerBoard else {
            boardError = "A study board holds at most \(StudyBoards.maxCardsPerBoard) live cards"
            return
        }
        var centre: CGPoint
        if let point {
            // The first letter where he clicked.
            centre = StudyBoards.clamped(CGPoint(x: point.x + CGFloat(StudyBoards.cardBase) / 2 - BoardTextType.insets.leading,
                                                 y: point.y + BoardTextType.top - BoardTextType.insets.top - BoardTextType.body / 2))
            model.clearBoardLanding()
        } else {
            let place = model.placing(for: board)
            let spot = StudyBoards.noteSpot(landing: place.landing, viewCentre: place.viewCentre, cards: cards,
                                            zones: model.actions.boardZones(board).map(\.place.frame))
            centre = spot.center
            if spot.atLanding { model.landed(on: board, last: spot.center) }
        }
        boardError = nil
        typing.begin(StudyBoardCard(kind: .text, title: "", body: "", x: Double(centre.x), y: Double(centre.y), color: lastCardColor), on: board.uid, isNew: true)
    }

    /// Typing ends (Esc, a click elsewhere, another card): the words kept; a refused save keeps the card open and says why.
    private func endTyping(select: Bool = false) {
        guard let draft = typing.draft else { return }
        let kept = typing.end()
        if let problem = kept.problem { boardError = problem; return }
        boardError = nil
        if let held = typingPan, held.now == pan { pan = held.before }
        typingPan = nil; caret = nil
        model.changed()
        if kept.empty {
            if kept.words == .left {
                model.showMessage("This card was changed on another device, so it wasn’t removed.")
            } else if !draft.isNew { saidRemoved(draft.card, boardUID: draft.boardUID) }
            return
        }
        switch kept.words {
        case .same, .saved, .left: break
        case .beside: model.showMessage("This card was changed on another device too. Those words are in a card beside it.")
        case .onRemoved:
            model.showMessage("This card was removed on another device. Your words are kept on it.",
                              action: .init(title: "Restore") { restore(draft.card.id, boardUID: draft.boardUID) })
            return
        }
        if select { selectedCardID = draft.card.id }
    }

    private func remove(_ card: StudyBoardCard, from board: StudyBoard) {
        guard onBoard({ try model.actions.removeStudyBoardCard(board, cardID: card.id) }) else { return }
        if selectedCardID == card.id { selectedCardID = nil }
        saidRemoved(card, boardUID: board.uid)
    }

    private func saidRemoved(_ card: StudyBoardCard, boardUID: String) {
        model.showMessage("Removed “\(card.name)”", action: .init(title: "Undo") { restore(card.id, boardUID: boardUID) })
    }

    private func restore(_ cardID: String, boardUID: String) {
        onBoard {
            guard let board = model.actions.studyBoard(boardUID) else { return }
            try model.actions.restoreStudyBoardCard(board, cardID: cardID)
        }
    }

    /// The board moves just enough to keep the cursor in view (the iPad's keyboard, a card typed past the foot).
    private func keepCaretInView(_ view: CGSize) {
        guard let caret, let card = typing.card else { return }
        let top = cardFrame(card).minY + BoardTextType.insets.top * zoom + caret.minY, foot = top + caret.height
        let by: CGFloat = foot > view.height - 14 ? view.height - 14 - foot : top < 14 ? 14 - top : 0
        guard abs(by) > 0.5, view.height > 60 else { return }
        let was = typingPan?.before ?? pan
        pan.height += by
        typingPan = (was, pan)
    }

    /// The selected card's keys: Delete removes it, Return types in it, Esc lets go. A focus of its own, so a key pressed
    /// in a note beside the board never reaches it.
    private func cardKeyCatcher(_ board: StudyBoard) -> some View {
        let picked = typing.cardID == nil ? selectedCardID.flatMap { id in pageCache.data(board, model).cards.first { $0.id == id } } : nil
        return Color.clear.frame(width: 1, height: 1)
            .focusable(picked != nil)
            .focusEffectDisabled()
            .focused($cardKeys)
            // Only here, once it can take them: it isn't focusable in the turn that selects a card or ends typing, and
            // a request made then is dropped, taking a later one with it.
            .onChange(of: picked?.id) { _, id in
                guard id != nil else { return }
                Task { @MainActor in cardKeys = true }
            }
            // The Mac's Delete key sends U+007F, which isn't SwiftUI's `.delete` (U+0008).
            .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}"), .deleteForward, .return, .escape]) { press in
                guard let picked else { return .ignored }
                switch press.key {
                case .escape: selectedCardID = nil
                case .return: if picked.kind == .text { edit(picked, on: board) } else { return .ignored }
                default: remove(picked, from: board)
                }
                return .handled
            }
            .accessibilityHidden(true)
    }

    /// Words left unsaved on this board by the last run, back in their card.
    private func recoverTyping(_ uid: String?) {
        guard let uid, typing.cardID == nil else { return }
        typing.use(recovery: StudyDrafts.boardCard(Store.folder, slot: model.slot, host: host, board: uid)) { [weak model] in model?.actions }
        if typing.recover(on: uid, others: StudyDrafts.boardCards(Store.folder, board: uid)) { caret = nil; typingPan = nil }
    }

    /// Typing ends with the board, the page and every mode that isn't typing.
    private func watchingTyping(_ content: some View) -> some View {
        content
            .onAppear { recoverTyping(currentBoard?.uid) }
            .onDisappear { endTyping(); typing.park(); selectedCardID = nil }
            .onChange(of: currentBoard?.uid) { _, uid in
                endTyping(); typing.park(); selectedCardID = nil
                recoverTyping(uid)
            }
            .onChange(of: settingUpZones) { _, on in if on { endTyping(); selectedCardID = nil } }
            .onChange(of: connectingFromCardID) { _, from in if from != nil { endTyping(); selectedCardID = nil } }
            .onChange(of: model.drawing?.id) { _, id in if id != nil { selectedCardID = nil } }
    }

    // MARK: - Writing on the board (lane study-board-zones; Model/BoardWriting.swift)

    #if DEBUG
    /// The strokes each zone and Book notes hold, the leaf being written in and the zones' frames, for UI tests
    /// (read from the study, never from the canvas).
    private static let summaryWanted = ProcessInfo.processInfo.environment["WOL_BOARD_SUMMARY"] != nil

    private func inkSummary(_ board: StudyBoard) -> some View {
        let zones = pageCache.data(board, model).zones.compactMap { z in z.leaf.map { (z.place, $0) } }
        // Worked out once per change to the writing or the zones, not at every pan (it reads every page), nor at a card
        // moved (lane board-finger-cards: on the massive board that re-read every zone's ink, 0.8 s, at each card's lift).
        let key = "\(model.writingRevision)|\(model.scrollRevision)|" + zones.map { "\($0.0.id)@\($0.0.frame)" }.joined(separator: ",")
        var parts = pageCache.summary(key) { zones.map { place, leaf in
            let pages = pageCache.pages(leaf, model).map(\.1)
            let ys = pages.flatMap(\.strokes).flatMap(\.points).map { $0[1] }
            let xs = pages.flatMap(\.strokes).flatMap(\.points).map { $0[0] }
            return "\(leaf.title)=\(pages.map(\.strokes.count).reduce(0, +))@\(Int(place.x)),\(Int(place.y)),\(Int(place.width)),\(Int(place.height))"
                + (ys.isEmpty ? "" : " y\(Int(ys.min()!))..\(Int(ys.max()!)) x\(Int(xs.min()!))..\(Int(xs.max()!))")
        } }
        let open = pageCache.data(board, model).open.map { pageCache.pages($0, model).map(\.1.strokes.count).reduce(0, +) } ?? 0
        parts.append("Book notes=\(open)")
        // Lane board-zones-pin: where each card lies, to see a pin land in its chapter's zone.
        parts.append("cards=" + model.actions.boardCards(board).map { "\($0.name)@\(Int($0.x)),\(Int($0.y)),w\(Int($0.width))" }.joined(separator: ","))
        let writing = model.drawing.flatMap { r in r.boardUID == board.uid ? r.leafUID : nil }
            .map { uid in uid == StudyBoards.openAreaUID(board.uid) ? "Book notes" : (model.actions.leaf(uid)?.title ?? "?") } ?? "none"
        parts.append("writing=\(writing)")
        parts.append("zoom=\(String(format: "%.2f", zoom)) pan=\(Int(pan.width)),\(Int(pan.height))")
        parts.append("finger=\(fingerNote) radius=\(Int(model.activeDrawing?.lastFingerRadius ?? 0)) cardTrace=\(DrawingController.cardTrace)")
        parts.append("landing=" + (model.boardLanding.map { $0.boardUID == board.uid ? "\(Int($0.point.x)),\(Int($0.point.y))" : "none" } ?? "none"))
        parts.append("pinRow=\(pinRowShown) w\(Int(pinWidth))")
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
        guard !Device.isPhone, !settingUpZones, connectingFromCardID == nil, typing.cardID == nil, board.deletedAt == nil else { return false }
        return Device.kind == "Mac" ? penOn : !padWritingOff
    }

    /// The writing moves to a zone (or, nil, Book notes); said when it can't.
    private func writeAt(_ board: StudyBoard, zone: String?) {
        pinFocused = false  // back to writing: the Pin field lets go (branch review)
        if zone == nil { pan = CGSize(width: min(0, pan.width), height: min(0, pan.height)) }  // Book notes' sheet starts at the board's corner
        model.writeOnBoard(board, zone: zone)
    }

    /// Whether a finger writes in the box now (Draw with Finger, or no Apple Pencil seen yet), as the box's
    /// canvas decides it; the Pencil always does.
    private var fingerInks: Bool {
        #if os(iOS)
        let tools = model.activeDrawing?.penTools ?? DrawingTools.load()
        // The one finger rule (lane board-finger-cards): as the canvas's press, zoom tap and card recognizer decide it.
        return !PadPenGestures.fingersScroll(policy: PadPenGestures.drawingPolicy(fingerDraws: tools.fingerDraws, pencilSeen: model.activeDrawing?.pencilSeen ?? false))
        #else
        return true
        #endif
    }

    /// The pens that write a stroke (not the eraser, lasso, text, shapes, tape or laser).
    private static let inkModes: Set<DrawingTools.Mode> = [.pen, .ball, .brush, .pencil, .marker]

    /// A touch on another zone (or, `zone` nil, on Book notes while a zone is written in), its point in its
    /// catcher's own space, the catcher's top left at `at` in the board's view (`view` its size). A stroke of the pen
    /// in hand is drawn as it goes and, when it lifts, kept on that zone's page as the writing moves there: the first
    /// stroke in another zone is never dropped. A tap, another tool, or a finger where fingers don't write only moves
    /// the writing there; such a finger's drag pans the board, or (lane board-finger-cards) moves or sizes a card it
    /// touched down on in that zone. The touches are shared out by touch (`ZoneTouchRouter`): a palm on one zone
    /// never joins the Pencil's stroke on another, nor pans under it.
    private func zoneTouched(_ t: ZoneTouch, board: StudyBoard, zone: StudyBoardZone?, at: CGPoint, view: CGSize) {
        let here = CGPoint(x: t.point.x + at.x, y: t.point.y + at.y)
        let p = boardPoint(here)
        let origin = zone.map { CGPoint(x: $0.x, y: $0.y) } ?? .zero
        let drawing = model.activeDrawing
        if t.pencil {
            // The Pencil clock: the Pencil on a catcher counts as on the canvas; its touch-down puts back a held card.
            drawing?.lastPencilAt = t.time
            if t.phase == .began { drawing?.cancelHeldCard() }
        } else {
            drawing?.lastFingerRadius = t.radius
        }
        let phase: ZoneTouchRouter.Event.Phase
        switch t.phase {
        case .began:
            phase = .began
            #if DEBUG
            fingerNote = "began inks=\(t.inks)"
            #endif
            // A preview no finger on the catchers holds (the canvas's, or one whose end was lost) goes.
            if touchRouter.fingerPan == nil, fingerCard != nil { fingerCard = nil }
        case .moved: phase = .moved
        case .ended: phase = .ended
        case .cancelled: phase = .cancelled
        }
        // A finger touching down on a card in this zone (never on Book notes, where the cards take their own touches):
        // the card it may take, and the one rule, asked again on every move.
        let card = t.phase == .began && !t.inks && zone != nil ? cardTouch(here, board: board, view: view) : nil
        let moving = dragPan != .zero || pinchBaseZoom != nil || (drawing?.surface?.pageMoving ?? false)
        let takes = BoardCardTouch.mayTake(fingers: t.fingers, pencilDown: t.pencilDown, radius: t.radius, hovering: BoardPencilHover.shared.anywhere,
                                           lastPencilAt: drawing?.lastPencilAt, now: t.time, boardMoving: moving, objectOnTop: false)
        #if DEBUG
        if t.phase == .began, !t.inks {
            DrawingController.cardTrace = String((DrawingController.cardTrace + " B@\(Int(here.x)),\(Int(here.y)) z=\(zone != nil) card=\(card.map { "\($0.part)" } ?? "nil") takes=\(takes) f\(t.fingers) p\(t.pencilDown) r\(Int(t.radius)) m\(moving)").suffix(400))
        }
        #endif
        let event = ZoneTouchRouter.Event(token: t.token, phase: phase, inks: t.inks, pencil: t.pencil, pencilDown: t.pencilDown, screen: t.screen)

        /// This touch's first stroke: drawn as it goes, kept where it lifts.
        func inkBegan() {
            let tools = model.activeDrawing?.penTools ?? DrawingTools.load()
            guard Self.inkModes.contains(tools.mode) else { return writeAt(board, zone: zone?.id) }
            var pen = PenInk(tools: tools, pressure: t.pressure != nil)
            pen.add(x: p.x - origin.x, y: p.y - origin.y, pressure: t.pressure, time: t.time)
            firstInk = FirstInk(zone: zone?.id, origin: origin, pen: pen,
                                size: zone.map { CGSize(width: $0.width, height: $0.height) } ?? StudyBoards.sheet,
                                startBoard: p, startScreen: t.screen)
        }
        func inkMoved() {
            guard var ink = firstInk else { return }
            let q = follow(ink, t)
            ink.pen.add(x: q.x - ink.origin.x, y: q.y - ink.origin.y, pressure: t.pressure, time: t.time)
            firstInk = ink
        }
        /// The stroke ends (or, `lost`, a new one begins before its end came: kept as it stands, without this touch's point).
        func inkEnded(lost: Bool) {
            guard var ink = firstInk else { return }
            if !lost {
                let q = follow(ink, t)
                ink.pen.add(x: q.x - ink.origin.x, y: q.y - ink.origin.y, pressure: t.pressure, time: t.time)
            }
            firstInk = nil
            let stroke = ink.pen.finished()
            // A tap (it moved under 4 points on the screen, as a tap may jitter): the writing moves, nothing is written.
            guard StudyBoards.isInk(stroke, zoom: zoom) else {
                if ink.zone == nil { landingTapped(board, at: ink.startBoard) }
                return writeAt(board, zone: ink.zone)
            }
            if ink.zone == nil { pan = CGSize(width: min(0, pan.width), height: min(0, pan.height)) }
            pinFocused = false  // ink kept: back to writing, the Pin field lets go (it skips writeAt)
            model.writeOnBoard(board, zone: ink.zone, firstStroke: stroke)
        }

        /// A finger's stroke the Pencil took over from: held as it stands (this event's point isn't its own) until the
        /// Pencil lifts, or dropped as a resting palm. The writing stays where it is and nothing is saved: the Pencil is down.
        func setInkAside() {
            guard let ink = firstInk else { return }
            firstInk = nil
            let stroke = ink.pen.finished()
            guard StudyBoards.isInk(stroke, zoom: zoom) else { return }
            model.boardStrokesAside.append(BoardStrokeAside(board: board.uid, zone: ink.zone, origin: ink.origin, size: ink.size, stroke: stroke))
        }

        // No Pencil down (it just lifted, or a finger came after): what was set aside goes on its own page first.
        if !t.pencilDown { model.keepBoardStrokesAside() }
        for step in touchRouter.route(event, base: pan, card: card, mayTake: takes) {
            switch step {
            case .inkBegan: inkBegan()
            case .inkMoved: inkMoved()
            case .inkEnded: inkEnded(lost: false)
            case .closeInk: inkEnded(lost: true)
            case .setInkAside: setInkAside()
            case let .pan(d, base, ended): boardFingerPan(d, base: base, ended: ended, board: board)
            case let .card(hit, d, phase): fingerOnCard(board, hit, d, phase)
            case .tap:
                // On Book notes, the tap is also where the next card goes (lane board-add-verses); on a zone (a card in
                // it too) it only moves the writing there.
                if zone == nil { landingTapped(board, at: p) }
                writeAt(board, zone: zone?.id)
            }
        }
    }

    /// A finger's drag on the board while writing, `d` from where it touched down, in screen points. In Book notes
    /// the canvas's own scroll is the board's pan (`watchingWriting` follows `visible`); in a zone the board moves
    /// under the zone's canvas, which moves with it.
    private func boardFingerPan(_ d: CGSize, base: CGSize, ended: Bool, board: StudyBoard) {
        #if DEBUG
        fingerNote = "\(ended ? "end" : "move") d\(Int(d.width)),\(Int(d.height)) bookNotes=\(model.drawing?.leafUID == StudyBoards.openAreaUID(board.uid)) surface=\(model.activeDrawing?.surface != nil) visible=\(Int(model.activeDrawing?.visible.minX ?? -1)),\(Int(model.activeDrawing?.visible.minY ?? -1))"
        #endif
        if model.drawing?.leafUID == StudyBoards.openAreaUID(board.uid), let surface = model.activeDrawing?.surface {
            surface.scroll(toPage: CGPoint(x: max(0, -(base.width + d.width) / zoom), y: max(0, -(base.height + d.height) / zoom)))
            #if DEBUG
            let v = model.activeDrawing?.visible ?? .zero
            fingerNote += " after=\(Int(v.minX)),\(Int(v.minY)),\(Int(v.width))x\(Int(v.height)) loaded=\(model.activeDrawing?.loaded ?? false)"
            #endif
            // A pan opened while a zone was written in may end here: never left open.
            if ended { dragPan = .zero }
        } else {
            panBoard(d, ended: ended, from: base)
        }
    }

    /// A scroll on the Mac (`BoardScrollMonitor`): in Book notes its canvas scrolls (the board following, as a
    /// finger's pan does), anywhere else the board moves by it.
    private func scrollPan(_ d: CGSize, board: StudyBoard) {
        if hostsBox(board), model.drawing?.leafUID == StudyBoards.openAreaUID(board.uid), let surface = model.activeDrawing?.surface {
            let next = CGSize(width: min(0, pan.width + d.width), height: min(0, pan.height + d.height))
            pan = next
            surface.scroll(toPage: CGPoint(x: -next.width / zoom, y: -next.height / zoom))
        } else {
            pan = CGSize(width: pan.width + d.width, height: pan.height + d.height)
        }
    }

    /// The board moved by `d` from `base` (a drag under way while `ended` is false: only `dragPan` moves, so the
    /// board's ink and zones follow without a page read per point). The same rule as a drag on empty board: no
    /// stop at an edge (Book notes' canvas keeps its own, at its sheet's corner).
    private func panBoard(_ d: CGSize, ended: Bool, from base: CGSize) {
        if ended {
            pan = CGSize(width: base.width + d.width, height: base.height + d.height)
            dragPan = .zero
        } else {
            dragPan = CGSize(width: base.width + d.width - pan.width, height: base.height + d.height - pan.height)
        }
    }

    /// A first stroke's point on the board, from how far the finger moved on the screen since it touched down: the
    /// board can pan under a touch (Book notes' sheet settling its scroll moved a tap 180 points into a stroke).
    private func follow(_ ink: FirstInk, _ t: ZoneTouch) -> CGPoint {
        let z = max(0.1, zoom)
        return CGPoint(x: ink.startBoard.x + (t.screen.x - ink.startScreen.x) / z, y: ink.startBoard.y + (t.screen.y - ink.startScreen.y) / z)
    }

    // MARK: - A finger on a card with the Pen on (lane board-finger-cards, decision 265)

    /// The cards a finger may take on the board's view, as drawn: a card's body only where it lies wholly in the view
    /// (where the card itself takes touches), its grip where the grip shows.
    private func cardsOnScreen(_ board: StudyBoard, view: CGSize) -> [BoardCardTouch.Card] {
        let grips = !Device.isPhone && !settingUpZones && connectingFromCardID == nil
        return pageCache.data(board, model).cards.compactMap { card in
            guard cardInView(card, view, partly: true) else { return nil }
            let c = cardCenter(card), size = cardScreenSize(card)
            let body = cardInView(card, view, partly: false)
                ? CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
                    .intersection(CGRect(origin: .zero, size: view)) : nil
            let grip = grips && gripShows(card, view) ? CGRect(x: c.x + size.width / 2 - 15, y: c.y + size.height / 2 - 15, width: 30, height: 30) : nil
            return BoardCardTouch.Card(id: card.id, body: body, grip: grip)
        }
    }

    /// The card or grip under a point of the board's view; nothing in the zone being written in, whose paper hides
    /// the cards there (a finger pans).
    private func cardTouch(_ point: CGPoint, board: StudyBoard, view: CGSize) -> BoardCardTouch.Hit? {
        let active = pageCache.data(board, model).zones.first { $0.leaf?.uid == model.drawing?.leafUID && $0.leaf != nil }.map { screenRect($0.place) }
        return BoardCardTouch.hit(at: point, in: cardsOnScreen(board, view: view), writingIn: active)
    }

    /// A finger's drag of a card or its grip with the Pen on, from either route, `d` on the screen from where it
    /// touched down: followed as it goes, written once when it lifts (a move, or a size through the grip), put back
    /// on a cancel. A lift after the Pencil touched since the card was taken writes nothing, and so does a card
    /// gone by then.
    private func fingerOnCard(_ board: StudyBoard, _ hit: BoardCardTouch.Hit, _ d: CGSize, _ phase: BoardCardTouch.Phase) {
        switch phase {
        case .changed:
            if fingerCard?.hit != hit, let card = model.actions.boardCards(board).first(where: { $0.id == hit.id }) { sizing.tall = tall(card) }
            fingerCard = (hit, d, fingerCard?.hit == hit ? fingerCard!.since : ProcessInfo.processInfo.systemUptime)
        case .cancelled:
            fingerCard = nil
        case .ended:
            let since = fingerCard?.hit == hit ? fingerCard!.since : ProcessInfo.processInfo.systemUptime
            fingerCard = nil
            if let pencil = model.activeDrawing?.lastPencilAt, pencil >= since { return }
            guard let card = model.actions.boardCards(board).first(where: { $0.id == hit.id }) else { return }
            switch hit.part {
            case .card:
                if finishCardMove(board, card, by: d) { FeatureUse.count(.boardCardMovedPenOn) }
            case .grip where card.kind == .text: finishTextSize(board, card, .corner, d)
            case .grip:
                finishCardSize(board, card, StudyBoards.gripWidth(from: card.width, half: halfOnScreen(card), drag: d))
            }
        }
    }

    /// A card moved by `drag` on the screen, written once (the Pen-off drag and a finger with the Pen on alike);
    /// nothing under half a unit, checked before rounding. Whether it was written.
    @discardableResult
    private func finishCardMove(_ board: StudyBoard, _ card: StudyBoardCard, by drag: CGSize) -> Bool {
        guard let to = BoardCardTouch.moved(x: card.x, y: card.y, by: drag, zoom: zoom) else { return false }
        do {
            try model.actions.moveStudyBoardCard(board, cardID: card.id, x: to.x, y: to.y)
            boardError = nil
            model.changed()
            return true
        } catch {
            boardError = error.localizedDescription
            return false
        }
    }

    /// No card left following a finger: a card held on a catcher goes back (a pan there ends where it stood), and
    /// any card preview clears. When the writing moves, the box closes, or the Pencil touches down.
    private func clearCardPreviews() {
        for step in touchRouter.cancelFinger() {
            if case let .pan(d, base, ended) = step, let board = currentBoard { boardFingerPan(d, base: base, ended: ended, board: board) }
        }
        fingerCard = nil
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
        if card.kind == .text {  // a tall card takes touches wherever part of it shows
            let at = cardFrame(card), size = CGSize(width: at.width, height: CGFloat(StudyBoards.mostTall(card)) * zoom)
            return CGRect(origin: at.origin, size: size).intersects(CGRect(origin: .zero, size: view))
        }
        let c = cardCenter(card)
        let scale = CGFloat(StudyBoards.cardScale(card.width))
        let size = CGSize(width: CGFloat(StudyBoards.cardBase) * scale * zoom, height: (partly ? 200 : 60) * scale * zoom)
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
    /// False: the box couldn't close (its page not saved), and the writing stays.
    @discardableResult
    private func leaveWriting(_ board: StudyBoard, forMode: Bool = false) -> Bool {
        model.keepBoardStrokesAside()
        guard hostsBox(board) || model.drawing?.boardUID == board.uid else { return true }
        leavingForMode = forMode
        if !model.leaveBoardWriting(board) { leavingForMode = false; return false }
        return true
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
                endTyping()
                settingUpZones = false; zoneDraft = nil; connectingFromCardID = nil
                pinFocused = false  // the Pen on: the Pin field lets go, so the box's keys are the ink's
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
        // The stroke being drawn, and any finger's held until the Pencil lifts.
        func drawn(_ origin: CGPoint, _ size: CGSize, _ stroke: DrawingData.Stroke) -> BoardInkPicture.Placed {
            .init(origin: origin, drawing: DrawingData(width: max(200, Int(size.width)), height: max(100, Int(size.height)),
                                                       paper: DrawingFormat.zonePaper, strokes: [stroke]))
        }
        let drawing = model.boardStrokesAside.filter { $0.board == board.uid }.map { drawn($0.origin, $0.size, $0.stroke) }
            + (firstInk.map { [drawn($0.origin, $0.size, $0.pen.stroke)] } ?? [])
        let preview = drawing.isEmpty ? nil : BoardInkPicture(pages: drawing, zoom: zoom, pan: offset)
        let over: (CGRect) -> AnyView = { shown in AnyView(ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(others.filter { !screen($0.place).intersection(shown).isNull }, id: \.place.id) { zone in
                let r = screen(zone.place).intersection(shown)
                // What the zones above it cover (the one written in among them), in the catcher's own points.
                let covered = above(zone.place).map { screen($0).offsetBy(dx: -r.minX, dy: -r.minY) }
                ZoneCatcher(fingerInks: inks, covered: covered) { zoneTouched($0, board: board, zone: zone.place, at: r.origin, view: view) }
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
                                roomRefusal: { refusal($0, $1, $2) },
                                // A finger's drag on the zone's canvas pans the board under it (lane board-fill-pan);
                                // `pan` stands still during a drag (only `dragPan` moves), so it is the drag's start.
                                panBy: { d, ended in panBoard(d, ended: ended, from: pan) },
                                cardCancel: { clearCardPreviews() },
                                pencilLifted: { model.keepBoardStrokesAside() })
        }
        return BoardBoxHost(frame: CGRect(origin: .zero, size: view), fit: Double(view.width / max(0.1, zoom)), seeThrough: true,
                            space: BoardBoxHost.space, over: over,
                            // A finger tap on Book notes that meant nothing else on its canvas (lane board-add-verses):
                            // its page is the board, so the point is in board units.
                            tapped: { landingTapped(board, at: $0) },
                            // A finger on a card under the canvas, fingers scrolling (lane board-finger-cards): the card
                            // under a page point (board units, as `tapped`), and its drag, written once when it lifts.
                            cardAt: { u in cardTouch(CGPoint(x: u.x * zoom + pan.width + dragPan.width, y: u.y * zoom + pan.height + dragPan.height), board: board, view: view) },
                            cardDragged: { hit, d, phase in fingerOnCard(board, hit, d, phase) },
                            cardCancel: { clearCardPreviews() },
                            pencilLifted: { model.keepBoardStrokesAside() })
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
        // No card left following a finger when the writing moves or the box closes (lane board-finger-cards).
        .onChange(of: model.drawing?.id) { _, _ in
            clearCardPreviews()
            model.keepBoardStrokesAside()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.keepBoardStrokesAside() }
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
            guard loaded == true, let uid = model.drawing?.leafUID, let surface = model.activeDrawing?.surface else { return }
            let waiting = model.boardStrokesWaiting.filter { $0.leaf == uid }
            guard !waiting.isEmpty else { return }
            model.boardStrokesWaiting.removeAll { $0.leaf == uid }
            surface.addStrokes(waiting.map(\.stroke))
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
                // Only once the box has closed (its page saved): a refused leave keeps the writing.
                if leaveWriting(board, forMode: true) { settingUpZones = true }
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

    /// A drag (or a tap: `drawn`, of no size) on empty board in Set Up Zones ends: its frame becomes a zone once
    /// it has a name and chapters. Never refused for its size (lane board-zones-pin): a side under the least is
    /// raised to it, and the handles size it after.
    private func finishZoneDraft(_ drawn: CGRect? = nil) {
        guard let draft = drawn ?? zoneDraft else { return }
        zoneDraft = nil
        if StudyBoards.wasRaised(draft) { FeatureUse.count(.boardZoneTap) }
        boardError = nil
        zoneSheet = ZoneSheetRequest(purpose: .new(StudyBoards.fittedFrame(draft)))
    }

    @ViewBuilder
    private func zoneSheetView(_ request: ZoneSheetRequest) -> some View {
        if let board = currentBoard {
            let book = model.actions.boardBook(board)
            switch request.purpose {
            case .new(let frame):
                let zoned = pageCache.data(board, model).zones.compactMap { $0.leaf.map { model.actions.zoneChapters($0) } }
                let next = StudyBoards.nextChapter(book: book, zoned: zoned)
                ZoneSheet(book: book, start: next.map { ("\(book) \($0)", "\($0)") } ?? ("", ""), save: { title, chapters in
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
            let offset = zoneDrag?.id == zone.place.id && zoneDrag?.handle == nil ? zoneDrag!.offset : .zero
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
        let live = liveFrame(place, leaf: leaf)
        let size = CGSize(width: max(20, live.width * zoom), height: max(10, live.height * zoom))
        let origin = CGPoint(x: live.minX * zoom + pan.width + dragPan.width, y: live.minY * zoom + pan.height + dragPan.height)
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
                        .onChanged { zoneDrag = (place.id, $0.translation, nil) }
                        .onEnded { value in
                            zoneDrag = nil
                            moveZone(board, place, x: place.x + Double(value.translation.width / max(0.1, zoom)),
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

    /// A zone's frame on the board as it stands: during a drag, moved, or sized by a handle and stopped where
    /// it will be kept (the least, the most, the sheet's edge, its ink).
    private func liveFrame(_ place: StudyBoardZone, leaf: WritingLeaf?) -> CGRect {
        let f = CGRect(x: place.x, y: place.y, width: place.width, height: place.height)
        guard let drag = zoneDrag, drag.id == place.id else { return f }
        let delta = CGSize(width: drag.offset.width / max(0.1, zoom), height: drag.offset.height / max(0.1, zoom))
        guard let handle = drag.handle else { return f.offsetBy(dx: delta.width, dy: delta.height) }
        return StudyBoards.resized(f, by: handle, delta: delta, inkReach: inkReach(leaf))
    }

    /// How far a zone's ink reaches right and down on its first page (the one the board shows), in its units:
    /// a handle never sizes a zone smaller than its ink.
    private func inkReach(_ leaf: WritingLeaf?) -> CGSize {
        guard let leaf, let first = pageCache.pages(leaf, model).first, let ink = WritingLeaves.bounds(first.1) else { return .zero }
        return CGSize(width: max(0, ink.maxX), height: max(0, ink.maxY))
    }

    /// A zone's eight handles in Set Up Zones, drawn as a chosen photo's (lane photo-handles): white squares on
    /// the corners, blue rounds on the sides, the sides only when the zone is `ZoneKnob.sidesOnScreen` points
    /// across and down (smaller, they'd sit under a finger's corners). Drawn over every zone (a later zone over
    /// this one's corner took the drag on the massive board), corners last so they win where they meet a side.
    /// On a zone with writing the top and left ones are dimmed and take nothing: they'd carry its ink across
    /// the board with its top-left; Add room in the box grows it up or left with the ink kept in place.
    @ViewBuilder
    private func zoneHandles(_ place: StudyBoardZone, leaf: WritingLeaf?, on board: StudyBoard, view: CGSize) -> some View {
        if settingUpZones, let leaf {
            let live = liveFrame(place, leaf: leaf)
            let screen = CGRect(x: live.minX * zoom + pan.width + dragPan.width, y: live.minY * zoom + pan.height + dragPan.height,
                                width: live.width * zoom, height: live.height * zoom)
            let sides = min(screen.width, screen.height) >= ZoneKnob.sidesOnScreen
            let inked = pageCache.hasWriting(leaf, model)
            let handles = StudyBoards.ZoneHandle.allCases.filter { $0.isCorner || sides }.sorted { !$0.isCorner && $1.isCorner }
            ForEach(handles.filter { CGRect(origin: .zero, size: view).contains($0.point(in: screen)) }, id: \.self) { handle in
                let off = inked && handle.movesOrigin
                ZoneKnob(corner: handle.isCorner, dimmed: off)
                    // A bigger place to take it than it's drawn.
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    // In the board's space: the handle moves with the drag, and a drag measured in its own space
                    // came out about half as long (333 for 360).
                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(BoardBoxHost.space))
                        .onChanged { if !off { zoneDrag = (place.id, $0.translation, handle) } }
                        .onEnded { value in
                            // A dimmed handle moves nothing and says why (the iPad has no hover for .help).
                            guard !off else { model.showMessage(Self.dimmedHandleLine); return }
                            let delta = CGSize(width: value.translation.width / max(0.1, zoom), height: value.translation.height / max(0.1, zoom))
                            let f = StudyBoards.resized(CGRect(x: place.x, y: place.y, width: place.width, height: place.height),
                                                        by: handle, delta: delta, inkReach: inkReach(leaf))
                            zoneDrag = nil
                            placeZone(board, place, x: f.minX, y: f.minY, width: f.width, height: f.height)
                        })
                    .onTapGesture { if off { model.showMessage(Self.dimmedHandleLine) } }
                    .position(handle.point(in: screen))
                    .help(off ? Self.dimmedHandleLine : handle.label)
                    .accessibilityLabel(handle.label + " of \(leaf.title)")
                    .accessibilityIdentifier("studyBoard.zoneHandle.\(handle.rawValue)")
            }
        }
    }

    /// What a dimmed handle (top or left, on a zone with writing) says when he takes it.
    static let dimmedHandleLine = "A zone with writing grows up or left from Add room in the box"

    /// A zone moved: the cards lying on it go with it (`moveBoardZone`).
    private func moveZone(_ board: StudyBoard, _ place: StudyBoardZone, x: Double, y: Double) {
        do {
            try model.actions.moveBoardZone(board, zone: place.id, x: x.rounded(), y: y.rounded())
            boardError = nil
            model.changed()
        } catch {
            boardError = error.localizedDescription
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
        AskSheet(title: "New Study Board", action: "Create", actionID: "studyBoard.newBoard.create",
                 ready: !newBoardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !newBoardBook.isEmpty,
                 problem: newBoardError, cancel: { showingNewBoard = false }) {
            do {
                let b = try model.actions.createStudyBoard(title: newBoardTitle, book: newBoardBook)
                selectedBoardUID = b.uid
                newBoardError = nil
                model.changed()
                showingNewBoard = false
            } catch {
                newBoardError = error.localizedDescription
            }
        } content: {
            // A board for a book holds zones (lane study-board-zones); None makes a board of cards and Board notes.
            AskField(label: "Book", detail: newBoardBook.isEmpty ? "With no book, the board has no chapter zones." : "It can have a zone for each chapter.") {
                Picker("Book", selection: Binding(get: { newBoardBook }, set: { newBoardBook = $0; bookPicked = true })) {
                    Text("None").tag("")
                    ForEach(LinksOut.books, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("studyBoard.newBoard.book")
            }
            AskField(label: newBoardBook.isEmpty ? "Title" : "Title, optional") {
                TextField("Title", text: $newBoardTitle, prompt: Text(newBoardBook.isEmpty ? "Justification in Romans and Galatians" : newBoardBook))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("studyBoard.newBoard.title")
                    // Only a title that is a book's name fills in the book: a board's book can be changed, never taken off.
                    .onChange(of: newBoardTitle) {
                        if !bookPicked { newBoardBook = StudyBoards.bookNamed(newBoardTitle) ?? "" }
                    }
            }
        }
    }

    // MARK: - Actions

    // MARK: - The landing point (lane board-add-verses)

    /// Where the cross stands: the next card's place at the landing point, nil with none on this board.
    private func landingCross(_ board: StudyBoard, cards: [StudyBoardCard], zones: [(place: StudyBoardZone, leaf: WritingLeaf?)]) -> CGPoint? {
        guard let landing = model.boardLanding, landing.boardUID == board.uid else { return nil }
        return StudyBoards.landingSpot(landing, cards: cards, zones: zones.map(\.place.frame))
    }

    /// A tap on open board that meant nothing else: on the cross it clears the landing point, anywhere else sets it.
    private func landingTapped(_ board: StudyBoard, at point: CGPoint) {
        pinFocused = false
        let data = pageCache.data(board, model)
        if let cross = landingCross(board, cards: data.cards, zones: data.zones),
           hypot((cross.x - point.x) * zoom, (cross.y - point.y) * zoom) <= 22 {
            model.clearBoardLanding()
            return
        }
        model.boardLandingTapped(board, at: point)
    }

    /// The middle of the view for a card on a board of no book; after a pan or a zoom (`from`, the pan and zoom
    /// before it), the landing point ends when its cross went from inside the view to outside (branch review: a
    /// cascade may have put it below the view, and a scroll toward it must keep it).
    private func noteViewCentre(_ board: StudyBoard, size: CGSize, from old: (pan: CGSize, zoom: Double)?) {
        model.boardViewCentre = (board.uid, StudyBoards.viewCentre(size: size, pan: pan, zoom: Double(zoom)))
        guard let old else { return }
        let data = pageCache.data(board, model)
        guard let cross = landingCross(board, cards: data.cards, zones: data.zones) else { return }
        if StudyBoards.landingLeavesView(cross, size: size, from: old, to: (pan, Double(zoom))) { model.clearBoardLanding() }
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

/// A card's type, in board units at 100%: fixed sizes, one set on every device (a board is one synced sheet, so
/// a card is the same shape against his ink on the Mac and the iPad), and kept at any zoom and text size. The
/// iPad's .caption, .callout and .caption2 at the default text size, where he writes on the board.
private enum CardType {
    static let icon: CGFloat = 12, title: CGFloat = 16, close: CGFloat = 11, body: CGFloat = 13
}

private struct StudyBoardCardSizeKey: PreferenceKey {
    static var defaultValue: [String: CGSize] = [:]
    static func reduce(value: inout [String: CGSize], nextValue: () -> [String: CGSize]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// A study board's leaf pages as last read, by the study's writing revision (lane study-board-zones): a body
/// that runs for a pan, a zoom or a drag reads them from here; a change to any writing reads them again.
/// The zone catchers' router in a box (lane board-finger-cards): it changes on every touch, which must not redraw the
/// board.
final class BoardTouchRouter {
    private var router = ZoneTouchRouter()
    var fingerPan: ZoneTouchRouter.Finger? { router.fingerPan }
    func route(_ e: ZoneTouchRouter.Event, base: CGSize, card: BoardCardTouch.Hit?, mayTake: Bool) -> [ZoneTouchRouter.Step] {
        router.route(e, base: base, card: card, mayTake: mayTake)
    }
    func cancelFinger() -> [ZoneTouchRouter.Step] { router.cancelFinger() }
}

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
        if now != revision { revision = now; pages = [:]; writing = [:] }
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

    /// Whether a zone has writing (lane board-zones-pin: its top and left handles then stay put): any ink on any
    /// page, a page this build can't read, or the box open on it. Read once per change.
    private var writing: [String: Bool] = [:]
    @MainActor func hasWriting(_ leaf: WritingLeaf, _ model: AppModel) -> Bool {
        if model.drawing?.leafUID == leaf.uid { return true }
        let read = pages(leaf, model)
        if let hit = writing[leaf.uid] { return hit }
        let has = !model.actions.unsupportedLeafPages(leaf).isEmpty || read.contains { WritingLeaves.bounds($0.1) != nil }
        writing[leaf.uid] = has
        return has
    }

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

/// A zone's handle as lane photo-handles draws a photo's: a white square with a blue edge on a corner, a blue
/// round with a white edge on a side. Its own copy of the look, so the two lanes share no file.
private struct ZoneKnob: View {
    static let blue = Color(red: 0x2F / 255, green: 0x6F / 255, blue: 0xDE / 255)
    /// The least a zone shows across and down, in points, for its side handles to show beside its corners.
    static let sidesOnScreen: CGFloat = 64
    let corner: Bool
    let dimmed: Bool

    var body: some View {
        Group {
            if corner {
                Rectangle().fill(Color.white).frame(width: 11, height: 11)
                    .overlay(Rectangle().strokeBorder(Self.blue, lineWidth: 1.5))
            } else {
                Circle().fill(Self.blue).frame(width: 13, height: 13)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
        .opacity(dimmed ? 0.35 : 1)
    }
}

/// The board's pan and zoom as one value (lane board-add-verses, re-check of 0a63f5ea): 100% changes both in one
/// update, and the landing point is checked against the whole view before it.
private struct BoardView: Equatable {
    var pan: CGSize
    var zoom: CGFloat
}
