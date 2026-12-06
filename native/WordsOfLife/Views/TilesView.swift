import SwiftUI
#if os(macOS)
import AppKit
#endif

extension EnvironmentValues {
    /// This page is its tile's front tab (decision 118): a page behind another tab, or closed but
    /// kept built, doesn't report reading places or lead the Bible.
    @Entry var tileFront = true
    /// The tiles' room is taller than wide (an iPad held upright): the Bible's page puts the column
    /// beside the text below it (ReaderLayout.below).
    @Entry var tilesUpright = false
    /// This tile's page is short (Tiles.slim, lane tiles-slim): its head and tools take one row each.
    @Entry var tileSlim = false
    /// A tile showing is slim: every strip draws `BookTabs.slimBand` tall (one height per window).
    @Entry var stripsSlim = false
}

/// A tab being dragged (TilesView): which, and where the pointer is, in the tiles' own space.
@Observable final class TileDrag {
    var tab: String?
    var point: CGPoint = .zero
    /// Where the tab would land if let go now (Tiles.drop, lane Tab drop zones): worked out from the
    /// point and the place before it, so a place holds a little past its border.
    var target: Tiles.Drop = .none
    /// The line between tiles under the pointer or being dragged (its index in `Tiles.lines`),
    /// drawn darker (lane Write on the Bible).
    var line: Int?
    /// The Mac: the lines' places, where a press resizes (TileClickWatcher takes it).
    @ObservationIgnored var lines: [Tiles.Line] = []
    /// The pointer is outside the window (the Mac): a work let go there opens in a window of its own.
    var outside = false
    /// The faces as they were when the drag began: the strip's tabs slide apart to make room, and a
    /// place between two tabs is read from where they stood, never from the gap itself.
    @ObservationIgnored var startFaces: [String: CGRect] = [:]
    /// Where the tab was held, from its face's corner (lane Tab drag): its face rides at the pointer
    /// less this, so it doesn't jump to the pointer when it lifts.
    var grab: CGPoint = .zero
    /// The tab riding in a strip's row (Tiles.travel), and that strip's tile; nil while it's lifted off
    /// the strips (over a page, or outside the window).
    var travel: Tiles.Travel?
    var travelTile: String?
    /// How far each tab in the strips slides while a tab is dragged or settling: its own strip closes
    /// up over its place, the strip it rides in opens its room.
    var slides: [String: CGFloat] = [:]
    /// The tabs out of their row: the one dragged and the Bibles moving with it, until it settles.
    var leftRow: Set<String> = []
    /// Let go: the face slides from where it was let go into its place (or home, on a cancel), then
    /// the move is made (`done`).
    var settling: Settling?
    /// The move a settle makes when it ends.
    @ObservationIgnored var settled: (() -> Void)?
    /// When a drag's own move was made: the strip doesn't slide to its front tab after it.
    @ObservationIgnored var movedAt: Date?
    /// The Mac: the pointer is off this window's tiles (over the sidebar, outside, another window),
    /// where the app can't draw the face: the drag session's image shows it there.
    var offTiles = false

    struct Settling: Equatable {
        var tab: String
        var face: CGRect
        var tile: String
        let id = UUID()
        static func == (a: Settling, b: Settling) -> Bool { a.id == b.id && a.face == b.face && a.tab == b.tab && a.tile == b.tile }
    }
    /// What each showing strip draws (TileStrip): its tabs and their widths, and its scroll view's
    /// frame in the tiles' space and how far it's scrolled.
    struct Row {
        var tabs: [String] = []
        var widths: [CGFloat] = []
        var scroll: CGRect = .zero
        var offset: CGFloat = 0
        var faces: [String: CGRect] { StripRoom.faces(tabs: tabs, widths: widths, scroll: scroll, offset: offset) }
    }
    @ObservationIgnored var rows: [String: Row] = [:]
    /// Each tab's face in the tiles' space: where a drop between two tabs goes, and on the Mac which
    /// tab a press is on (TileClickWatcher takes it before the window does).
    var faces: [String: CGRect] {
        rows.values.reduce(into: [:]) { all, row in all.merge(row.faces) { first, _ in first } }
    }
    /// The part of each face that shows (a strip of nine or more scrolls, clipping the rest): where a
    /// press on the Mac is the tab's, never the + or the sidebar's button a hidden face lies under.
    var shownFaces: [String: CGRect] {
        rows.values.reduce(into: [:]) { all, row in
            all.merge(row.faces.mapValues { face in
                let part = face.intersection(row.scroll)
                return part.isNull ? .zero : part
            }) { first, _ in first }
        }
    }
    /// The Mac: the pointer went onto a tab or off the last (the window can't be moved from a tab,
    /// TileClickWatcher).
    @ObservationIgnored var onHover: ((Bool) -> Void)?
    @ObservationIgnored private var hovered: Set<String> = []

    func hover(_ tab: String, _ inside: Bool) {
        if inside { hovered.insert(tab) } else { hovered.remove(tab) }
        onHover?(!hovered.isEmpty)
    }

    /// A tab's menu for a finger (the iPad's TabMenuCard): shown from a still hold, in the tiles' own layer.
    struct TabMenu: Equatable {
        let tab: String
        /// Its tab's face, in the tiles' space.
        let face: CGRect
    }
    var menu: TabMenu?
    /// The tab a finger holds still (the iPad): one at a time.
    @ObservationIgnored var raised: String?
    /// How tall a strip is drawn just now (a slim window's is shorter): where a drop stops being on the strip.
    @ObservationIgnored var stripBand: CGFloat = TilesView.stripHeight

    /// Where a press ended that isn't a drop anywhere (Escape, a press left over): no tile holds it.
    static let nowhere = CGPoint(x: -100_000, y: -100_000)
}

/// The window right of the sidebar (decision 118, docs/lanes/tiles.md): its tiles, side by side or
/// stacked, each with its strip of tabs. Every tab's page is drawn once, in one layer, at its
/// tile's frame (Tiles.frames), so a tab moved to another tile isn't built again; the strips, the
/// lines between tiles and the drop zones of a drag are drawn above. Sizes come from the room
/// offered (never what a page asks for); tiles without their room fold into a neighbour's strip.
struct TilesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.columnsCollapsed) private var collapsed
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The sidebar is showing (the first strip leaves room for the traffic lights and the sidebar's
    /// button only when it isn't).
    var sidebarShown = true
    @State private var drag = TileDrag()
    @State private var keyboardUp = false
    /// The room with no keyboard up: the keyboard shrinking the tiles isn't a tile going slim (typing in Go to & cite
    /// would rebuild its own field and lose the focus).
    @State private var roomAtRest: CGSize = .zero
    /// Pages that hold writing, once built, stay built for the window's life (Codex, round 2).
    @State private var kept: Set<String> = []
    /// Pages actually shown in front during this window's session; non-front `tile.recent` pages
    /// are not constructed eagerly on cold launch until first visited (Wave 1).
    @State private var visitedPages: Set<String> = []

    static var stripHeight: CGFloat { BookTabs.height + 2 }

    var body: some View {
        // A mark of the launch (LaunchPhases.swift): the tiles' first body. One ask of its table from then on.
        let _ = LaunchPhases.mark(.tiles)
        @Bindable var model = model
        GeometryReader { geometry in
            let size = geometry.size
            // The room as given (never what the tiles drew): the iPad upright puts a commentary's new
            // tile below the Bible (App/ColumnTabs.swift). Kept out of observation.
            let _ = (model.tilesUpright = size.height > size.width)
            let _ = (model.tilesRoom = size)
            let _ = (model.tilesSingle = collapsed)
            let shown = model.tiles.shown(in: size, single: collapsed)
            let frames = shown.frames(in: size)
            let slimTiles = collapsed ? Set<String>() : Tiles.slim(keyboardUp && roomAtRest != .zero ? shown.frames(in: roomAtRest) : frames, strip: Self.stripHeight)
            let stripsSlim = BookTabs.drawsSlim && !slimTiles.isEmpty
            let _ = (drag.stripBand = stripsSlim ? BookTabs.slimBand : Self.stripHeight)  // Kept out of observation.
            // Lines between the tiles showing, folded or not (none with one shown alone, or compact):
            // a fold beside the drawing box once took every line away (the author, 2026-10-31).
            let lines = collapsed ? [] : model.tiles.shownLines(in: size)
            let drawsLines = !lines.isEmpty
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Theme.deskStyle)
                pages(shown, frames: frames, size: size, slim: slimTiles, band: stripsSlim ? BookTabs.slimBand : Self.stripHeight)
                ForEach(shown.tiles) { tile in
                    if let f = frames[tile.id] {
                        TileStrip(tile: tile, active: tile.id == shown.active, leading: f.minX < 1 && f.minY < 1,
                                  sidebarShown: sidebarShown, width: f.width, drag: drag, frames: frames, shown: shown,
                                  tilesRoom: size, single: collapsed)
                            .frame(width: f.width, height: Self.stripHeight)
                            .offset(x: f.minX, y: f.minY)
                            // Over the page's top, where a slim strip's tabs keep their touch.
                            .zIndex(stripsSlim ? 1.2 : 0)
                    }
                }
                if drawsLines {
                    // Above the front pages (zIndex 1), under a dragged tab's zones (2).
                    TileLines(lines: lines, drag: drag)
                        #if os(macOS)
                        .allowsHitTesting(false)  // the watcher takes the press
                        #endif
                        .zIndex(1.5)
                }
                if let moving = drag.tab {
                    DropZone(drag: drag, moving: moving, shown: shown, frames: frames,
                             room: CGRect(origin: .zero, size: size))
                        // Over the front pages (zIndex 1): under them it was hidden but on the strip.
                        .zIndex(2)
                }
                // The tab itself, riding in a strip's row or lifted off the strips, then settling (lane
                // Tab drag). Never taking a touch: the gesture stays the tab's own.
                if let tab = drag.tab ?? drag.settling?.tab, let face = movingFace(tab) {
                    DraggedTab(id: tab, face: face, riding: drag.travel != nil || drag.settling != nil,
                               others: drag.travel?.others ?? max(0, model.tiles.moving(tab).count - 1),
                               raised: drag.tab == tab)
                        .zIndex(3)
                }
                tabMenu(in: size)
            }
            #if os(macOS)
            // A click anywhere in a tile (the Bible's text too, which takes its own clicks) makes it
            // the active one; a press on a tab is the tab's, to select it or drag it.
            .background(TileClickWatcher(drag: drag, tabs: shown.tiles.flatMap(\.tabs),
                                         picture: { tab, size in Self.picture(of: tab, size: size, model: model) }) { point in
                if let id = frames.first(where: { $0.value.contains(point) })?.key, id != model.tiles.active {
                    model.tiles.activate(id)
                }
            } onTab: { id in
                model.selectTab(id)
            }.lines(lines, drag: drag) { line, point in
                model.dragLine(line, to: point)
            } ended: {
                model.saveTabs()
            } even: { line in
                model.evenLine(line)
            })
            #endif
            .environment(\.stripsSlim, stripsSlim)
            .coordinateSpace(.named(TileDrag.space))
            // The place follows the pointer (the place before it held a little past its border).
            .onChange(of: drag.point) { _, point in
                guard let moving = drag.tab else { return }
                follow(moving, at: point, shown: shown, frames: frames, size: size)
            }
            .onChange(of: drag.tab) { old, new in
                if old == nil, let new {
                    drag.leftRow = Set(model.tiles.moving(new))
                    if drag.settled != nil {
                        // A settle still running finishes at once (its move made); the faces are read
                        // once the strips are laid out again, never mid-slide (the branch review).
                        finishSettling()
                        drag.leftRow = Set(model.tiles.moving(new))
                        DispatchQueue.main.async {
                            guard drag.tab == new else { return }
                            drag.startFaces = drag.faces
                            follow(new, at: drag.point, shown: model.tiles.shown(in: size, single: collapsed),
                                   frames: model.tiles.shown(in: size, single: collapsed).frames(in: size), size: size)
                        }
                        return
                    }
                    drag.startFaces = drag.faces
                    follow(new, at: drag.point, shown: shown, frames: frames, size: size)
                    return
                }
                // Dropped: where the pointer was decides.
                guard new == nil, let old else { return }
                let target: Tiles.Drop = drag.point == TileDrag.nowhere ? .none
                    : place(at: drag.point, moving: old, shown: shown, frames: frames, size: size)
                // Where it rides at the very point let go (the last tick may be a step behind it).
                var travel: Tiles.Travel?
                if case .strip(let id, _?) = target, !drag.offTiles {
                    let faces = drag.startFaces.isEmpty ? drag.faces : drag.startFaces
                    travel = shown.travel(at: drag.point, grab: drag.grab, moving: old, in: id, frames: frames, faces: faces)
                }
                let lifted = movingFace(old, at: drag.point)
                drag.target = .none
                drag.outside = false
                drag.offTiles = false
                let room = CGRect(origin: .zero, size: size)
                if target != .none { Hints.shared.done(.dragTabs) }
                let refused = model.tiles.refusal(of: target, moving: old, room: room) != nil
                if case .strip(let tile, _?) = target, let travel, !refused {
                    // Into a strip: it slides into the room the others opened, then moves there.
                    settle(old, from: travel.face, to: travel.settle, tile: tile) { drop(old, target: target, room: room) }
                } else if target == .none || refused, let home = drag.startFaces[old], let from = travel?.face ?? lifted,
                          let tile = model.tiles.tile(holding: old)?.id, shown.tiles.contains(where: { $0.id == tile }) {
                    // A cancel: it slides home and the others back.
                    settle(old, from: from, to: home, tile: tile, home: true) {}
                } else {
                    drop(old, target: target, room: room)
                    clearDrag()
                }
            }
            #if os(iOS)
            // A tick as the place changes and as a tab is carried off.
            .modifier(TabDragFeedback(drag: drag))
            #else
            // The trackpad's alignment tick as the place changes (Apple: sparingly, with what's seen).
            .onChange(of: drag.target) { old, new in
                guard drag.tab != nil, old != new, new != .none else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            .onChange(of: drag.outside) { _, _ in
                // Off the window or back: the place follows (the pointer may not move again).
                guard let moving = drag.tab else { return }
                follow(moving, at: drag.point, shown: shown, frames: frames, size: size)
            }
            #endif
            #if DEBUG
            .onChange(of: drag.tab) { old, new in if old == nil, new != nil { TileDrag.debugStarts += 1 } }
            #endif
            #if os(iOS)
            // The iPad turned: the commentary's tile follows, below the Bible upright and at its right
            // turned back, as the column did (lane Every tab, E3). By the room given, never drawn.
            // The keyboard shrinks the room too (a field in a tile, the scroll's Go to): that's no turn.
            .onChange(of: size.height > size.width) { _, upright in if !keyboardUp { model.columnFollowsTurn(upright: upright) } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                keyboardUp = false
                roomAtRest = size  // turned with the keyboard up, the room at rest is the new one
            }
            #endif
            .onChange(of: size, initial: true) { _, room in
                model.tilesGotRoom(room)
                if !keyboardUp { roomAtRest = room }
            }
            // Pages that hold writing, once built, stay built (Codex, round 2).
            .onAppear {
                visitedPages.formUnion(shown.tiles.compactMap { $0.front.map(Self.page(of:)) })
                kept.formUnion(builtPages(shown).filter(Self.holdsWriting))
            }
            .onChange(of: shown.fronts) { _, fronts in
                visitedPages.formUnion(fronts.map(Self.page(of:)))
            }
            .onChange(of: builtPages(shown)) { _, now in kept.formUnion(now.filter(Self.holdsWriting)) }
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        // Show All Tabs (the strip's count, the tab menu, the menu bar), here where it's always built.
        .sheet(isPresented: $model.showingTabOverview) { TabOverview() }
        #if DEBUG
        // Where the tiles are in the window, for the debug copy's mouse drags (DebugScene+TabDrag).
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TileDrag.debugRoom = $0 }
        .onAppear { TileDrag.debugCurrent = drag }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tiles")
    }

    /// A tab's menu for a finger, over everything (the Mac's is the system's).
    @ViewBuilder private func tabMenu(in size: CGSize) -> some View {
        #if os(iOS)
        if let menu = drag.menu {
            TabMenuCard(menu: menu, drag: drag, room: size, single: collapsed).zIndex(4)
        }
        #endif
    }

    // MARK: Pages, in one layer

    @ViewBuilder
    private func pages(_ shown: Tiles, frames: [String: CGRect], size: CGSize, slim: Set<String>, band: CGFloat) -> some View {
        let built = builtPages(shown)
        ForEach(built, id: \.self) { page in
            let tile = shown.tiles.first { t in t.tabs.contains { Self.page(of: $0) == page } }
            let frame = tile.flatMap { frames[$0.id] } ?? CGRect(origin: .zero, size: size)
            let front = tile.map { t in t.front.map { Self.page(of: $0) == page } ?? false } ?? false
            TilePage(page: page, tileID: tile?.id)
                .environment(\.tileFront, front)
                .environment(\.tilesUpright, size.height > size.width)
                .environment(\.tileSlim, tile.map { slim.contains($0.id) } ?? false)
                .frame(width: frame.width, height: max(0, frame.height - band))
                .modifier(TilePageClip())
                .offset(x: frame.minX, y: frame.minY + band)
                .opacity(front ? 1 : 0)
                .allowsHitTesting(front)
                .accessibilityHidden(!front)
                // In front of the pages kept built behind it: a hidden page's text view (the Bible's,
                // kept for its writing) drawn later lay over the Library's filters, which UI tests
                // found "not hittable" (release gate, 2026-10-19).
                .zIndex(front ? 1 : 0)
                // No gesture on the page itself: a SwiftUI tap over UIKit's views (the Pencil's canvas,
                // the margin's glosses, the text's links) took or delayed their touches, and the
                // eraser and a gloss's tap failed in the release gate (2026-10-19). The Mac's clicks
                // are watched passively (TileClickWatcher); elsewhere a tile becomes active from its
                // strip or a selection in it.
        }
    }

    /// The page a tab is drawn on: the Bibles share one.
    static func page(of tab: String) -> String { Tiles.Tab.isBible(tab) ? "bible-page" : tab }

    /// Pages that hold writing are never let go once built. A page's tab (lane Every tab) keeps its
    /// unsaved words in a recovery file instead (Model/TabPages.swift), so it's let go when closed.
    static func holdsWriting(_ page: String) -> Bool {
        ["bible-page", Tiles.Tab.study, Tiles.Tab.today, Tiles.Tab.prayer, Tiles.Tab.memory].contains(page)
    }

    /// What's built: each tile's front and the last two it showed once visited this session (the
    /// Library only in front), and every writing page ever built. Open Search keeps its results and scroll for Back (W1-11).
    private func builtPages(_ shown: Tiles) -> [String] {
        var out: [String] = []
        for tile in shown.tiles {
            for (i, tab) in tile.recent.prefix(3).enumerated() {
                let page = Self.page(of: tab)
                if page == Tiles.Tab.library, i > 0 { continue }
                if i > 0, !visitedPages.contains(page) { continue }
                if !out.contains(page) { out.append(page) }
            }
            if let front = tile.front, !out.contains(Self.page(of: front)) { out.append(Self.page(of: front)) }
        }
        for page in kept.sorted() where !out.contains(page) { out.append(page) }
        if model.tiles.contains(TabPage.search.id), !out.contains(TabPage.search.id) { out.append(TabPage.search.id) }
        // The sermon's box left open behind (words typed and not saved): never rebuilt from its first page.
        if let uid = model.drawing?.sermonUID, !Device.isPhone {
            let page = TabPage.sermonScroll(uid).id
            if model.tiles.contains(page), !out.contains(page) { out.append(page) }
        }
        // A leaf's box the same (lane leaf-tabs): its canvas is never dropped while its request is open.
        if let page = model.drawing?.leafTab, model.tiles.contains(page), !out.contains(page) { out.append(page) }
        return out
    }

    // MARK: Dropping a dragged tab

    /// Where a tab let go at a point would land, as Tiles.drop decides it, with the place before
    /// it (held a little past its border). Outside the window (the Mac), a work's own window.
    private func place(at point: CGPoint, moving: String, shown: Tiles, frames: [String: CGRect], size: CGSize) -> Tiles.Drop {
        if drag.outside { return model.leavesWindow(moving) ? .newWindow : .none }
        let faces = drag.startFaces.isEmpty ? drag.faces : drag.startFaces
        return shown.drop(at: point, room: CGRect(origin: .zero, size: size), frames: frames, faces: faces,
                          stripHeight: drag.stripBand, moving: moving, previous: drag.target,
                          // A compact window shows one tile: a new one wouldn't show.
                          edges: !collapsed, grab: drag.grab)
    }

    /// The pointer moved with a tab held: where it would land, and whether it rides in a strip's row
    /// (Tiles.travel) or is lifted off the strips, its own strip closed up behind it.
    private func follow(_ moving: String, at point: CGPoint, shown: Tiles, frames: [String: CGRect], size: CGSize) {
        let target = place(at: point, moving: moving, shown: shown, frames: frames, size: size)
        drag.target = target
        let faces = drag.startFaces.isEmpty ? drag.faces : drag.startFaces
        var slides = shown.closedUp(moving: moving, faces: faces)
        if case .strip(let id, _?) = target, !drag.offTiles,
           let travel = shown.travel(at: point, grab: drag.grab, moving: moving, in: id, frames: frames, faces: faces) {
            slides.merge(travel.slides) { _, riding in riding }
            if drag.travel != travel { drag.travel = travel }
            if drag.travelTile != id { drag.travelTile = id }
        } else {
            if drag.travel != nil { drag.travel = nil }
            drag.travelTile = nil
        }
        if drag.slides != slides { drag.slides = slides }
    }

    /// Where the dragged tab's face is drawn: in the row while it rides, settling, or lifted off the
    /// strips at the pointer (on the iPad above the finger, which would hide it). On the Mac, off the
    /// tiles the system image shows it instead.
    private func movingFace(_ tab: String, at point: CGPoint? = nil) -> CGRect? {
        if let settling = drag.settling, settling.tab == tab { return settling.face }
        if point == nil, let travel = drag.travel { return travel.face }
        let p = point ?? drag.point
        guard p != TileDrag.nowhere, !drag.offTiles, let size = (drag.startFaces[tab] ?? drag.faces[tab])?.size else { return nil }
        #if os(iOS)
        return CGRect(x: p.x - drag.grab.x, y: p.y - 20 - size.height / 2, width: size.width, height: size.height)
        #else
        return CGRect(x: p.x - drag.grab.x, y: p.y - drag.grab.y, width: size.width, height: size.height)
        #endif
    }

    /// Let go: the face slides from where it was to `to` (150 ms), then `done` runs and the strips
    /// are put back, together with no animation, so nothing jumps after it (the integrator's change
    /// 4). On a cancel (`home`) the others slide back with it. Reduce Motion: at once.
    private func settle(_ tab: String, from: CGRect, to: CGRect, tile: String, home: Bool = false, then done: @escaping () -> Void) {
        drag.settled = done
        if home { drag.travel = nil }
        guard !reduceMotion, from != to else { finishSettling(); return }
        drag.settling = TileDrag.Settling(tab: tab, face: from, tile: tile)
        withAnimation(.easeOut(duration: 0.15)) {
            drag.settling?.face = to
            if home { drag.slides = [:] }
        } completion: { [id = drag.settling?.id] in
            if drag.settling?.id == id { finishSettling() }
        }
        // A backstop if the animation's end never comes: the tab must not stay out of its row.
        let id = drag.settling?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if drag.settling?.id == id { finishSettling() }
        }
    }

    /// The settle's end (or a new drag before it): its move, then the strips as laid out.
    private func finishSettling() {
        guard let done = drag.settled else { return }
        drag.settled = nil
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            drag.movedAt = Date()
            done()
            clearDrag()
        }
    }

    private func clearDrag() {
        drag.travel = nil
        drag.travelTile = nil
        drag.slides = [:]
        drag.leftRow = []
        drag.settling = nil
        drag.startFaces = [:]
    }

    #if os(macOS)
    /// The tab's face drawn to an image, for the Mac drag session off the tiles: the same drawing as
    /// in the strip (TabFaceLook), so the tab looks the same everywhere.
    @MainActor static func picture(of tab: String, size: CGSize, model: AppModel) -> NSImage? {
        let renderer = ImageRenderer(content: TabFaceLook(id: tab, selected: true, ribboned: false, active: true)
            .environment(model).frame(width: size.width, height: size.height))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        return renderer.nsImage
    }
    #endif

    private func drop(_ tab: String, target: Tiles.Drop, room: CGRect) {
        // A place that can't take it said so while it was dragged: letting go there does nothing.
        guard model.tiles.refusal(of: target, moving: tab, room: room) == nil else { return }
        switch target {
        case .strip(let tile, let index):
            // Let go on its own place: nothing moves, nothing is saved (lane Tab drag).
            var after = model.tiles
            after.move(tab, to: tile, at: index)
            if model.tiles.tile(holding: tab)?.id == tile,
               after.tile(holding: tab)?.tabs == model.tiles.tile(holding: tab)?.tabs { return }
            model.moveTab(tab, to: tile, at: index)
        case .edge(let tile, let edge): model.splitTab(tab, beside: tile, edge: edge)
        case .window(let edge): model.splitWindowTab(tab, edge: edge, room: room)
        case .newWindow:
            // A window of its own where it was let go; it leaves this one.
            guard model.leavesWindow(tab) else { return }
            openWindow(value: model.windowPlace(taking: tab))
            model.leftForNewWindow(tab)
        case .none: break
        }
    }
}

extension TileDrag {
    static let space = "tiles"
    #if DEBUG
    /// For the debug copy's mouse drags (DebugScene+TabDrag.swift): the tiles in the window, the
    /// window's drag, and how many drags started.
    @MainActor static var debugRoom: CGRect = .zero
    @MainActor static weak var debugCurrent: TileDrag?
    @MainActor static var debugStarts = 0
    @MainActor static var debugMovableAtPress: Bool?
    @MainActor static var debugLog: [String] = []
    @MainActor static var debugFollowed = 0
    #if os(macOS)
    /// A debug step's pointer for a held line (screen point, button down), read in place of the real
    /// one: a locked Mac moves no pointer (DebugScene+TabDrag `macline`).
    @MainActor static var debugPointer: (() -> (NSPoint, Bool))?
    #endif
    #endif
}
#if os(iOS)
/// The ticks of a drag: as the place changes, and as a tab is carried off (the Mac's trackpad has its
/// own, TileClickWatcher).
private struct TabDragFeedback: ViewModifier {
    let drag: TileDrag

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.selection, trigger: drag.target) { (old: Tiles.Drop, new: Tiles.Drop) -> Bool in
                old != new && new != Tiles.Drop.none
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: drag.tab) { (old: String?, new: String?) -> Bool in
                old == nil && new != nil
            }
    }
}
#endif

/// The dragged tab's own face (lane Tab drag): in a strip's row while it rides there, a little raised
/// while it's lifted off the strips, then settling into its place. Between riding and lifted it moves
/// in 120 ms (none with Reduce Motion), so it doesn't snap as the pointer passes the strip's hold.
/// Bibles moving with it show as a count. It never takes a touch or a click.
private struct DraggedTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    let face: CGRect
    let riding: Bool
    let others: Int
    /// Under the finger (the iPad): it rises, and shows it's held (lane tab-hold-drag).
    var raised = false

    private var lifted: Bool {
        #if os(iOS)
        raised
        #else
        false
        #endif
    }

    var body: some View {
        TabFaceLook(id: id, selected: model.tiles.tile(holding: id)?.front == id, ribboned: false, active: true)
            .frame(width: face.width, height: face.height)
            .overlay(alignment: .topTrailing) {
                if others > 0 {
                    Text("+\(others)").font(.caption2.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Theme.accent, in: Capsule())
                        .offset(x: 4, y: -4)
                }
            }
            .shadow(color: .black.opacity(riding ? 0.14 : 0.25), radius: riding ? 4 : 10, y: riding ? 1 : 4)
            .modifier(RaisedFace(raised: lifted))
            .position(x: face.midX, y: face.midY)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: riding)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Where a dragged tab would go, drawn as the pointer moves (lane Tab drop zones; as VS Code draws
/// it): what the drop will look like (the strip it goes into, whose tabs open a gap; the whole tile
/// it joins; the half of a tile a new tile takes), named, sliding from place to place in 70 ms and
/// fading in over 150 ms the first time. A place that can't take it is grey and says why. Outside
/// the window (the Mac), a note at the top says whether it opens in a window of its own.
private struct DropZone: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let drag: TileDrag
    let moving: String
    let shown: Tiles
    let frames: [String: CGRect]
    let room: CGRect
    /// The rectangle drawn: kept while the place is nowhere, so the next place slides from it.
    @State private var rect: CGRect?
    @State private var visible = false

    private var target: Tiles.Drop { drag.target }
    private var refusal: String? { model.tiles.refusal(of: target, moving: moving, room: room) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let rect {
                zone(rect)
                    .opacity(visible && target.shows ? 1 : 0)
            }
            if drag.outside { outsideNote }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .onAppear {
            rect = shown.preview(of: target, frames: frames, stripHeight: drag.stripBand, room: room, moving: moving)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { visible = true }
        }
        .onChange(of: target) { old, new in
            guard let next = shown.preview(of: new, frames: frames, stripHeight: drag.stripBand, room: room, moving: moving) else { return }
            // From nowhere it appears in place; from another place it slides.
            withAnimation(reduceMotion || !old.shows ? nil : .easeOut(duration: 0.07)) { rect = next }
        }
    }

    private func zone(_ r: CGRect) -> some View {
        let refused = refusal != nil
        // A place on a strip is drawn on the band (lane Olive, O4: on a cover the accent is lost).
        let onStrip = r.height <= drag.stripBand + 1
        let tint = refused ? (onStrip ? Theme.bandRefused : Color.secondary) : onStrip ? Theme.bandAccent : Theme.accent
        // The label sits on the page's paper, wherever the place is.
        let words = refused ? Color.secondary : Theme.accent
        let corner: CGFloat = onStrip ? 6 : 10
        return RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(tint.opacity(refused ? 0.10 : 0.14))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                // On a cover a strip's place is outlined at nearly full strength: at 0.6 the plate shows through it.
                .strokeBorder(tint.opacity(Theme.onCover && onStrip ? 0.9 : 0.6), style: StrokeStyle(lineWidth: 2, dash: refused ? [6, 4] : [])))
            .overlay {
                // A place over a tile runs across the cover (the strip, the green round a Bible's
                // page), where its outline is lost: a pale line inside it reads there.
                if Theme.onCover, !onStrip {
                    RoundedRectangle(cornerRadius: corner - 2, style: .continuous)
                        .strokeBorder((refused ? Theme.bandRefused : Theme.bandAccent).opacity(0.6),
                                      style: StrokeStyle(lineWidth: 1, dash: refused ? [6, 4] : []))
                        .padding(2)
                }
            }
            .overlay {
                if let label = refusal ?? Tiles.label(of: target) {
                    Text(label).font(.callout.weight(.semibold)).foregroundStyle(words)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.page.opacity(0.92), in: Capsule())
                        .accessibilityIdentifier("tiles.dropLabel")
                }
            }
            .frame(width: max(0, r.width - 8), height: max(0, r.height - 8))
            .offset(x: r.minX + 4, y: r.minY + 4)
            .accessibilityIdentifier(refused ? "tiles.dropZone.refused" : "tiles.dropZone")
    }

    /// Outside the window: a work opens in a window of its own; anything else stays, and says why.
    private var outsideNote: some View {
        let leaves = target == .newWindow
        return Label(leaves ? "Open in a new window" : "Stays in this window: only books, commentaries and the Library open in a window of their own",
                     systemImage: leaves ? "macwindow.badge.plus" : "macwindow")
            .font(.callout.weight(.semibold))
            .foregroundStyle(leaves ? Theme.accent : Color.secondary)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Theme.page.opacity(0.95), in: Capsule())
            .overlay(Capsule().strokeBorder((leaves ? Theme.accent : Color.secondary).opacity(0.6), lineWidth: 1.5))
            .fixedSize()
            .frame(width: room.width)
            .offset(y: TilesView.stripHeight + 12)
            .accessibilityIdentifier("tiles.dropOutside")
    }
}

/// The lines between tiles, dragged to resize: the two tiles beside a line share their room, each
/// keeping what it needs (Tiles.dragged), so a drag never folds them; on the Mac a double-click
/// shares it evenly (the iPad's double-tap never reached the line in the simulator: cut). Drawn
/// above the pages, with a handle in the page's height that darkens under the pointer and while
/// dragged (lane Write on the Bible: in 0.97 the front pages covered all but the line's middle
/// point, and a drag past the Bible's 440 folded the tiles and lost the line). On the iPad a finger
/// drags a 28-point band below the strips; on the Mac the press is taken in TileClickWatcher, before
/// the pages and the window server (the strips' band moves the window).
private struct TileLines: View {
    @Environment(AppModel.self) private var model
    let lines: [Tiles.Line]
    let drag: TileDrag

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
            let lit = drag.line == i
            let columns = line.axis == .columns
            ZStack {
                // On a cover a dragged line is cased: it crosses the plate and the Background (Theme.lineLit).
                if lit, let casing = Theme.lineCasing {
                    Rectangle().fill(casing)
                        .frame(width: columns ? 4 : line.split.width, height: columns ? line.split.height : 4)
                        .position(x: columns ? line.at : line.split.midX, y: columns ? line.split.midY : line.at)
                }
                Rectangle().fill(lit ? Theme.lineLit : Theme.lineRest)
                    .frame(width: columns ? (lit ? 2 : Tiles.divider) : line.split.width,
                           height: columns ? line.split.height : (lit ? 2 : Tiles.divider))
                    .position(x: columns ? line.at : line.split.midX, y: columns ? line.split.midY : line.at)
                // The handle, in the page's height (under the strips).
                Capsule().fill(lit ? Theme.lineLit : Theme.lineHandle)
                    .overlay { if lit, let casing = Theme.lineCasing { Capsule().strokeBorder(casing, lineWidth: 1) } }
                    .frame(width: columns ? 5 : 40, height: columns ? 40 : 5)
                    .position(x: columns ? line.at : line.split.midX,
                              y: columns ? line.split.minY + TilesView.stripHeight + (line.split.height - TilesView.stripHeight) / 2 : line.at)
                #if os(iOS)
                grip(i, line)
                #endif
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Resize the tiles")
            .accessibilityIdentifier("tiles.line")
        }
    }

    #if os(iOS)
    /// A finger's band along the line, below the strips (their tabs and + stay a tap's).
    private func grip(_ i: Int, _ line: Tiles.Line) -> some View {
        let columns = line.axis == .columns
        let band: CGFloat = 28
        // A line between stacked tiles: the band is above it, never over the lower tile's strip
        // (its + and tabs; Codex's branch review).
        let top = columns ? line.split.minY + TilesView.stripHeight : line.at - band + 1
        let height = columns ? line.split.height - TilesView.stripHeight : band
        return Color.clear
            .frame(width: columns ? band : line.split.width, height: max(0, height))
            .contentShape(Rectangle())
            .position(x: columns ? line.at : line.split.midX, y: top + max(0, height) / 2)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(TileDrag.space)).onChanged { value in
                drag.line = i
                model.dragLine(line, to: value.location)
            }.onEnded { _ in
                drag.line = nil
                model.saveTabs()
            })
    }
    #endif
}

#if os(macOS)
/// Every mouse-down in the window, as a point in the tiles' own space (top-left origin), seen
/// before whatever view takes it: AppKit text views keep their clicks from SwiftUI's gestures.
///
/// A press on a tab is taken here, before the window sees it, and starts a system drag session at
/// once (as a Finder or Safari tab's drag is), whose places move TileDrag as TabFace's gesture does
/// on the iPad; let go where it began, it was a click. The window has no title row (decision 118),
/// so the strips stand in the title bar's height, which the window server keeps for moving the
/// window: in 0.91.1 a tab dragged with the mouse moved the window and never left its place
/// (the author, 2026-10-19: "how do I drag and drop different tabs"). Real drags in a debug copy
/// (native/tools/mac-drag.swift) found what gets the drag to the app: the window unmovable while
/// the pointer is on a tab (TileDrag.hover; the server reads it before the press), and the drag
/// session begun on the press itself, not on the first move. mouseDownCanMoveWindow, a hosting
/// view of the strip's own, or a session begun on the first move all left the drag to the server.
/// Off the tabs the window moves as before. The session's pasteboard holds only the app's own type,
/// so a tab let go over a note never types its name there. A tab's × keeps its own click.
private struct TileClickWatcher: NSViewRepresentable {
    let drag: TileDrag
    /// The tabs of the tiles showing, whose faces a press can be on.
    let tabs: [String]
    /// The tab's picture for the drag session's image off the tiles (TabFaceLook's, lane Tab drag).
    let picture: (String, CGSize) -> NSImage?
    let onClick: (CGPoint) -> Void
    /// A press on a tab: it comes to the front (a drag moves it from there).
    let onTab: (String) -> Void
    /// A line between tiles held and moved to a point (lane Write on the Bible), let go (saved), or
    /// double-clicked (shared evenly).
    var onLine: (Tiles.Line, CGPoint) -> Void = { _, _ in }
    var onLineEnded: () -> Void = {}
    var onEven: (Tiles.Line) -> Void = { _ in }

    static let pasteboardType = NSPasteboard.PasteboardType(AppIdentity.tabPasteboardType)

    final class Watcher: NSView, NSDraggingSource {
        var drag: TileDrag?
        var tabs: [String] = []
        var picture: ((String, CGSize) -> NSImage?)?
        /// The drag session running, its tab's face size, and whether its image is the tab's picture
        /// (off this window's tiles) or clear (over them, where the app draws the face).
        private weak var session: NSDraggingSession?
        private var sessionFace: CGRect = .zero
        private var showsPicture = false
        var onClick: ((CGPoint) -> Void)?
        var onTab: ((String) -> Void)?
        var onLine: ((Tiles.Line, CGPoint) -> Void)?
        var onLineEnded: (() -> Void)?
        var onEven: ((Tiles.Line) -> Void)?
        private var monitor: Any?
        /// The line held (its index in TileDrag.lines), followed until the button lifts.
        private var holding: Tiles.Line?
        private var holdTimer: Timer?
        /// The tab pressed and where, until the press moves far enough to be a drag.
        private var pressed: (tab: String, at: CGPoint)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }  // never takes a click itself

        /// The tab under a point, short of its trailing 22 points (its ×), on the part of it that shows.
        private func tab(at point: CGPoint) -> String? {
            guard let faces = drag?.shownFaces, let whole = drag?.faces else { return nil }
            return tabs.first { id in
                guard let face = faces[id], let full = whole[id] else { return false }
                return face.contains(point) && point.x < full.maxX - 22
            }
        }

        /// The window can be moved from anywhere but a tab: the window server reads this before the
        /// press, so it follows the pointer, which a tracking area of this view's own hears whether
        /// or not the window is key (SwiftUI's hover, TileDrag.hover, only in the key window).
        private func follow(_ point: CGPoint) {
            guard let window else { return }
            let onLine = holding == nil ? line(at: point) : nil
            let movable = tab(at: point) == nil && onLine == nil && holding == nil
            if window.isMovable != movable { window.isMovable = movable }
            if holding == nil, drag?.line != onLine?.index { drag?.line = onLine?.index }
        }

        /// The line between tiles a point is on: 5 points either side in the pages' height, 3 in the
        /// strips' band (where the tabs' and +'s room ends 6 points from it).
        private func line(at point: CGPoint) -> (index: Int, line: Tiles.Line)? {
            guard let lines = drag?.lines else { return nil }
            for (i, l) in lines.enumerated() {
                if l.axis == .columns {
                    guard point.y >= l.split.minY, point.y <= l.split.maxY else { continue }
                    let reach: CGFloat = point.y < l.split.minY + TilesView.stripHeight ? 3 : 5
                    if abs(point.x - l.at) <= reach { return (i, l) }
                } else {
                    guard point.x >= l.split.minX, point.x <= l.split.maxX else { continue }
                    if abs(point.y - l.at) <= 5 { return (i, l) }
                }
            }
            return nil
        }

        /// A press on a line: double-clicked, shared evenly; else held, the pointer read sixty times
        /// a second until the button lifts (the window server keeps a drag begun in the strips' band,
        /// so its events can't be waited for; the tab's drag reads the pointer the same way).
        private func hold(_ found: (index: Int, line: Tiles.Line), with event: NSEvent) {
            if event.clickCount >= 2 {
                onEven?(found.line)
                return
            }
            holding = found.line
            drag?.line = found.index
            (found.line.axis == .columns ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
            holdTimer?.invalidate()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followHold() }
            }
            RunLoop.main.add(timer, forMode: .common)
            holdTimer = timer
        }

        private func followHold() {
            guard let window, let held = holding else { holdTimer?.invalidate(); holdTimer = nil; return }
            var mouse = NSEvent.mouseLocation, down = NSEvent.pressedMouseButtons & 1 != 0
            #if DEBUG
            // A debug step's pointer (DebugScene+TabDrag `macline`): a locked Mac has none to read.
            if let feed = TileDrag.debugPointer { (mouse, down) = feed() }
            #endif
            let point = convert(window.convertPoint(fromScreen: mouse), from: nil)
            onLine?(held, point)
            (held.axis == .columns ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
            if !down {
                holdTimer?.invalidate()
                holdTimer = nil
                holding = nil
                onLineEnded?()
                follow(point)
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseMoved(with event: NSEvent) {
            // Active key-window moves already flow through the local monitor once.
            if NSApp.isActive, window?.isKeyWindow == true { return }
            follow(convert(event.locationInWindow, from: nil))
        }
        override func mouseEntered(with event: NSEvent) { follow(convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { if window?.isMovable == false { window?.isMovable = true } }

        func teardown() {
            holdTimer?.invalidate()
            holdTimer = nil
            following?.invalidate()
            following = nil
            holding = nil
            pressed = nil
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window, window?.isMovable == false { window?.isMovable = true }
            if newWindow == nil { teardown() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            teardown()
            guard let window else { return }
            window.isMovable = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved, .cursorUpdate]) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                // A line held: its drag and lift are the line's, never the text's under it.
                if self.holding != nil, event.type != .mouseMoved { return nil }
                if event.type == .mouseMoved || event.type == .cursorUpdate {
                    self.follow(point)
                    if let found = self.line(at: point) {
                        (found.line.axis == .columns ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
                        return nil  // the pages' own cursors (the text's I-beam) stay out of it
                    }
                    return event
                }
                guard event.type == .leftMouseDown else { return event }
                if !event.modifierFlags.contains(.control), let found = self.line(at: point) {
                    if !NSApp.isActive { NSApp.activate() }
                    if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
                    self.hold(found, with: event)
                    return nil
                }
                if self.bounds.contains(point) { self.onClick?(point) }
                guard !event.modifierFlags.contains(.control), let tab = self.tab(at: point) else { return event }
                #if DEBUG
                TileDrag.debugMovableAtPress = window.isMovable
                TileDrag.debugLog.append("press on \(tab) at window \(window.frame.origin)")
                #endif
                // Taken from the window, which would have made itself key with it.
                if !NSApp.isActive { NSApp.activate() }
                if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
                window.isMovable = false
                self.onTab?(tab)
                self.begin(tab, at: point, with: event)
                return nil
            }
        }

        private func begin(_ tab: String, at point: CGPoint, with event: NSEvent) {
            let face = drag?.faces[tab] ?? CGRect(x: point.x - 80, y: point.y - 15, width: 160, height: 30)
            let item = NSPasteboardItem()
            item.setString(tab, forType: TileClickWatcher.pasteboardType)
            let dragging = NSDraggingItem(pasteboardWriter: item)
            // Begun clear: the press is on a strip, where the app draws the face itself (lane Tab drag).
            dragging.setDraggingFrame(face, contents: NSImage(size: face.size))
            let session = beginDraggingSession(with: [dragging], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = false
            self.session = session
            sessionFace = face
            showsPicture = false
            drag?.grab = CGPoint(x: point.x - face.minX, y: point.y - face.minY)
            pressed = (tab, point)
            // The session tells where it is now and then (in a test drag, only at the end): the
            // pointer is read sixty times a second as well, so the drop zones follow it.
            following?.invalidate()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.moved(to: NSEvent.mouseLocation) }
            }
            RunLoop.main.add(timer, forMode: .common)
            following = timer
        }
        private var following: Timer?

        /// The pointer at a screen point while a tab is held: a drag once it's 4 points from the press.
        private func moved(to screenPoint: NSPoint) {
            guard let window else { return }
            let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            if let press = pressed, hypot(point.x - press.at.x, point.y - press.at.y) >= 4 {
                pressed = nil
                drag?.tab = press.tab
            }
            // Outside every window of the app: a work let go there gets a window of its own. Over
            // another of its windows it's nowhere (no drag between two windows' strips).
            let outside = drag?.tab != nil && !NSApp.windows.contains { $0.isVisible && $0.frame.contains(screenPoint) }
            if drag?.outside != outside { drag?.outside = outside }
            // Off this window's tiles (the sidebar, outside, another window) nothing draws the face:
            // the session's image shows the tab there, and goes clear again over the tiles.
            let offTiles = drag?.tab != nil && (outside || !bounds.contains(point) || window.windowNumber
                != NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0))
            if drag?.offTiles != offTiles { drag?.offTiles = offTiles }
            if let tab = drag?.tab, offTiles != showsPicture { showPicture(offTiles, of: tab) }
            if drag?.tab != nil, drag?.point != point {
                drag?.point = point
                #if DEBUG
                TileDrag.debugFollowed += 1
                #endif
            }
        }

        /// The session's image: the tab's picture (TabFaceLook's) or clear, swapped mid-drag. Its frame
        /// keeps the grab, so the picture sits under the pointer where the face was held.
        private func showPicture(_ shows: Bool, of tab: String) {
            guard let session else { return }
            showsPicture = shows
            let size = sessionFace.size
            let image = shows ? (picture?(tab, size) ?? NSImage(size: size)) : NSImage(size: size)
            session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
                item.setDraggingFrame(item.draggingFrame, contents: image)
            }
            #if DEBUG
            TileDrag.debugLog.append("image \(shows ? "picture" : "clear")")
            #endif
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            moved(to: screenPoint)
        }

        /// Let go: the tab goes where the pointer is (TilesView's onChange of the drag); outside the
        /// app's windows a work opens in a window of its own (TilesView's place); Escape, or a drop
        /// over the sidebar or another window, leaves it where it was; where it began, a click.
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            following?.invalidate()
            following = nil
            moved(to: screenPoint)
            pressed = nil
            self.session = nil
            showsPicture = false
            guard let window else { return }
            #if DEBUG
            TileDrag.debugLog.append("ended at \(screenPoint), window \(window.frame.origin), dragging \(drag?.tab ?? "nothing"), followed \(TileDrag.debugFollowed)")
            #endif
            window.isMovable = tab(at: convert(window.convertPoint(fromScreen: screenPoint), from: nil)) == nil
            guard drag?.tab != nil else { return }
            let escaped = NSApp.currentEvent.map { $0.type == .keyDown && $0.keyCode == 53 } ?? false
            let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            if escaped { drag?.outside = false }
            let outside = drag?.outside == true
            let ended = escaped || (!bounds.contains(point) && !outside) ? TileDrag.nowhere : point
            drag?.point = ended
            drag?.tab = nil
        }
    }

    /// The lines a press can take, and what a press on one does.
    func lines(_ lines: [Tiles.Line], drag: TileDrag, moved: @escaping (Tiles.Line, CGPoint) -> Void,
               ended: @escaping () -> Void, even: @escaping (Tiles.Line) -> Void) -> Self {
        drag.lines = lines
        var copy = self
        copy.onLine = moved
        copy.onLineEnded = ended
        copy.onEven = even
        return copy
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {
        view.drag = drag
        drag.onHover = { [weak view] onTab in
            if let window = view?.window, window.isMovable == onTab { window.isMovable = !onTab }
        }
        view.tabs = tabs
        view.picture = picture
        view.onClick = onClick
        view.onTab = onTab
        view.onLine = onLine
        view.onLineEnded = onLineEnded
        view.onEven = onEven
    }
    static func dismantleNSView(_ view: Watcher, coordinator: ()) {
        view.teardown()
        view.onClick = nil; view.onTab = nil; view.picture = nil
        view.onLine = nil; view.onLineEnded = nil; view.onEven = nil
        view.drag?.onHover = nil
    }
}
#endif

/// A tile's page cut to its frame, under its strip. More than tidiness on the Mac: a page's scroll view
/// reaches up under the title bar (SwiftUI runs a scroll view into the safe area beside it) and has a
/// scroll pocket there, 32 points lying right on the strip, the page in front of the strip; the cut is
/// what keeps the pocket, and what scrolls under it, off the tabs (a toolbar pocket's blur made the task tracker's
/// view tabs unusable, 2026-11-18). `WOL_POCKET_UNCLIPPED=1` (debug, the Mac) leaves the cut out, for
/// the probe that must then fail (DebugScene+ToolbarPocket.swift, native/tools/mac-pocket-probe.sh).
private struct TilePageClip: ViewModifier {
    #if DEBUG && os(macOS)
    static let unclipped = ProcessInfo.processInfo.environment["WOL_POCKET_UNCLIPPED"] == "1"
    #endif

    func body(content: Content) -> some View {
        #if DEBUG && os(macOS)
        if Self.unclipped { content } else { content.clipped() }
        #else
        content.clipped()
        #endif
    }
}

/// One tab's page in its tile.
struct TilePage: View {
    @Environment(AppModel.self) private var model
    let page: String
    let tileID: String?

    var body: some View {
        // A mark of the launch (LaunchPhases.swift): the first tile page built. One ask of its table from then on.
        let _ = LaunchPhases.mark(.page)
        switch page {
        case "bible-page":
            ReaderView()
        case Tiles.Tab.library:
            LibraryTabView()
        case Tiles.Tab.study:
            StudyColumnPage()
        case Tiles.Tab.today:
            TodayView()
        case Tiles.Tab.prayer:
            PrayerTabPage()
        case Tiles.Tab.memory:
            MemoryPage()
        default:
            // A book's tab, or a sermon's own (lane sermon-items).
            if let session = model.session(tab: page) {
                BookReader(session: session)
            } else if let tab = TabPage(id: page) {
                // A page that was a sheet (lane Every tab).
                TabPageView(page: tab)
            } else if Reading.BookID(resource: page) == nil, !SermonItems.isSermon(page) {
                NewerTabPage()
            } else {
                Rectangle().fill(Theme.deskStyle)
            }
        }
    }
}

/// Notes (the study column) as a tab: what the column showed, the Mac's note's page in its place.
struct StudyColumnPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            #if os(macOS)
            NotesPane()
            #else
            NotesPane()
            #endif
        }
        .background(Theme.desk)
    }
}

/// Prayer as a tab: on the Mac its request detail in its own right half, as the column held it.
struct PrayerTabPage: View {
    var body: some View {
        #if os(macOS)
        GeometryReader { g in
            HStack(spacing: 0) {
                PrayerPage()
                if g.size.width >= 720 {
                    Divider()
                    PrayerWorkspaceDetail()
                        .frame(width: min(420, g.size.width * 0.42))
                        .background(Theme.desk)
                }
            }
        }
        #else
        PrayerPage()
        #endif
    }
}

/// A tab a newer Words of Life made (a kind this one doesn't know, synced in a layout): kept as it
/// is, so the newer app finds it again, and closed only by its ×.
struct NewerTabPage: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "questionmark.square.dashed").font(.largeTitle).foregroundStyle(Theme.faint)
            Text("This tab needs a newer Words of Life").font(.headline)
            Text("It was opened on a device with a newer version. Update this one to see it here; its × closes it.")
                .font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
        .accessibilityIdentifier("tab.newer")
    }
}
