import SwiftUI
import UniformTypeIdentifiers

/// A tile's strip of tabs (decisions 115 and 118): its tabs (the kind's mark, the name, × on hover
/// on the Mac and on the tab in front on the iPad), each tapped to the front, dragged anywhere
/// (along the strip, onto another strip, onto a tile's edge for a new tile) and with its menu; +
/// brings the Library into this tile. The tabs share the strip at a readable width and scroll
/// sideways when they don't fit, the front one kept in view (lane Tidy strips, `StripRoom`). The
/// first strip, with the sidebar closed, holds the sidebar's button (and on the Mac leaves the
/// traffic lights their room: there's no title row above it). Its empty part moves the window.
struct TileStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.stripsSlim) private var stripsSlim
    @Environment(\.columnsCollapsed) private var collapsed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let tile: Tiles.Tile
    let active: Bool
    /// The first strip (the tiles' top-left): it holds the sidebar's button (on the iPad while the
    /// sidebar is closed; on the Mac always, the window having no toolbar row) and, on the Mac with
    /// the sidebar closed, the traffic lights' room.
    let leading: Bool
    var sidebarShown = false
    /// The tile's width, as the tiles give it (TilesView's frames): the strip's room comes from it.
    let width: CGFloat
    let drag: TileDrag
    let frames: [String: CGRect]
    let shown: Tiles
    /// The tiles' room as given, and whether the window shows one tile: a tab's Move to a New Tile
    /// asks with them (a view input, so its menu follows the window as it's widened; lane tabs-fixes).
    var tilesRoom: CGSize = .zero
    var single = false

    /// What stands before the tabs: the window's controls' room and the sidebar's button.
    private var lead: CGFloat {
        guard leading else { return 0 }
        let gap = StripRoom.gap
        #if os(macOS)
        return (sidebarShown ? 0 : 70 + gap) + BookTabs.height + gap
        #else
        return sidebarShown ? 0 : 72 + gap + BookTabs.height + gap
        #endif
    }

    /// Hide Other Tiles shows: on the active strip of two or more tiles (lane Tidy strips), and while
    /// the others are hidden on the shown tile's, as Show N Tiles.
    private var hideShows: Bool {
        guard !collapsed, model.tiles.tiles.count > 1 else { return false }
        return model.tiles.alone == nil ? active : model.tiles.alone == tile.id
    }

    private var room: StripRoom {
        var controls = 1  // +
        var extra: CGFloat = 0
        if hideShows {
            if model.tiles.alone == nil {
                controls += 1
            } else {
                extra += 140 + StripRoom.gap  // "Show N Tiles" (its tile fills the window)
            }
        }
        return StripRoom(width: width, lead: lead, tabs: tile.tabs, front: tile.front, controls: controls, extra: extra,
                         pill: active && TilePill.shows(model), sign: active && model.tiles.tiles.count > 1)
    }

    var body: some View {
        let room = room
        // Kept out of observation; where each tab is follows from it (TileDrag.faces).
        let _ = (drag.rows[tile.id, default: .init()].tabs = tile.tabs)
        let _ = (drag.rows[tile.id, default: .init()].widths = room.widths)
        HStack(alignment: stripsSlim ? .top : .bottom, spacing: StripRoom.gap) {
            if leading {
                #if os(macOS)
                if !sidebarShown { Color.clear.frame(width: 70, height: BookTabs.height) }  // the traffic lights
                sidebarButton
                #else
                if !sidebarShown {
                    // iPadOS 26 draws its window controls at the window's top-left, full screen too.
                    Color.clear.frame(width: 72, height: BookTabs.height)
                    sidebarButton
                }
                #endif
            }
            // The active tile's sign stays in sight when its front tab can scroll away (Codex,
            // binding-b2-r1): the front tab's ribbon at the strip's start, outside the scroll.
            if room.signs, let front = tile.front {
                Swallowtail().fill(TabFace.ribbon(of: ReaderTab(id: front) ?? .bible, model: model))
                    .frame(width: StripRoom.sign, height: BookTabs.height * 0.68)
                    .frame(height: BookTabs.height, alignment: .top)
                    // On a cover the ribbon shows its pale side (Olive's own is the page's ink).
                    .environment(\.colorScheme, Theme.bandScheme(scheme))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            tabs(room)
            // Only where the strip has room left for it: squeezed, its lightbulb poked out beside the
            // front tab (lane Tidy strips).
            if active, !collapsed, !TilePill.shows(model), Hints.shared.shows(.dragTabs), model.tiles.allTabs.count > 1, drag.tab == nil,
               room.room - room.shown >= DragTabsTip.least {
                DragTabsTip()
            }
            emptyRoom
            if active, room.pill > 0 { TilePill(width: room.pill) }
            if hideShows { HideOtherTilesButton(tile: tile.id) }
            Button { model.openLibrary(in: tile.id) } label: {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                    .frame(width: BookTabs.height, height: stripsSlim ? BookTabs.slimFace : BookTabs.height)
                    .frame(height: BookTabs.height, alignment: .top)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.bandAccent)
            .help("New tab: the Library, in this tile (⇧⌘L); right-click for any page")
            .accessibilityLabel("New tab in this tile: the Library")
            .accessibilityIdentifier("tabs.new")
            // Every kind of tab, into this tile (lane Every tab: a click stays the Library).
            .contextMenu { NewTabChoices(tile: tile.id) }
            // The iPad's tab count went in lane Tidy strips: every tab's menu has Show All Tabs.
        }
        .padding(.horizontal, StripRoom.inset)
        .padding(.top, 2)
        .frame(height: TilesView.stripHeight)
        // On the background (lane Binding): the active tile shows by its front tab's ribbon, not a
        // tinted strip (the integrator: one sign for one mode).
        // (Lane Olive, O4: under a binding with a cover the band is its plate, and what is drawn
        // straight on it takes Theme's band colours.)
        .background(alignment: .top) { Rectangle().fill(Theme.band).frame(height: stripsSlim ? BookTabs.slimBand : TilesView.stripHeight) }
        .overlay(alignment: .top) { Rectangle().fill(Theme.bandRule).frame(height: 1).offset(y: (stripsSlim ? BookTabs.slimBand : TilesView.stripHeight) - 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader.tabs")
        .onDisappear { drag.rows[tile.id] = nil }
    }

    private var sidebarButton: some View {
        Button { model.sidebarToggles += 1 } label: {
            Image(systemName: "sidebar.left").font(.system(size: BookTabs.height > 40 ? 17 : 14))
                .frame(width: BookTabs.height, height: stripsSlim ? BookTabs.slimFace : BookTabs.height)
                .frame(height: BookTabs.height, alignment: .top)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.bandAccent)
        // The system's own names (its bar's button was called so; UI tests find it by them).
        .help(sidebarShown ? "Hide Sidebar (⌃⌘S)" : "Show Sidebar (⌃⌘S)")
        .accessibilityLabel(sidebarShown ? "Hide Sidebar" : "Show Sidebar")
        .accessibilityIdentifier("tabs.sidebar")
    }

    /// The tabs, at the widths their room gives, in a scroll exactly as wide as they need up to the
    /// room: it scrolls when they don't fit, and brings the front tab into view whole when the strip
    /// appears, its front changes, a tab comes or goes, or its room changes.
    private func tabs(_ room: StripRoom) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: StripRoom.gap) {
                    ForEach(Array(tile.tabs.enumerated()), id: \.element) { i, id in
                        let width = room.widths.indices.contains(i) ? room.widths[i] : StripRoom.tabMin
                        TabFace(id: id, tile: tile, active: active, drag: drag, scrolls: room.scrolls, closes: width >= StripRoom.closeMin,
                                tilesRoom: tilesRoom, single: single)
                            .frame(width: width)
                            .id(id)
                            .modifier(Gap(x: drag.slides[id] ?? 0))
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Tabs that fit slide over the strip's empty part to open the drop's gap, as before.
            .scrollClipDisabled(!room.scrolls)
            // A tab lifted from it doesn't scroll it along (lane Tab drop zones).
            .scrollDisabled(drag.tab != nil)
            .onAppear { reveal(proxy, animated: false) }
            .onChange(of: tile.front) { reveal(proxy) }
            // After a drag's own move the strip stays where it was (the tab landed where it was let go).
            .onChange(of: tile.tabs) { reveal(proxy, animated: !(drag.movedAt.map { Date().timeIntervalSince($0) < 0.5 } ?? false)) }
            .onChange(of: room) { reveal(proxy) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TileDrag.space)) } action: { drag.rows[tile.id, default: .init()].scroll = $0 }
            .modifier(ScrollOffsetReader { drag.rows[tile.id, default: .init()].offset = $0 })
        }
        // Gives way before the controls if the room was reckoned a little wide.
        .frame(minWidth: min(room.shown, StripRoom.tabMin), idealWidth: room.shown, maxWidth: room.shown)
        .frame(height: BookTabs.height)
    }

    /// The front tab scrolled into view, the least it takes (not while a tab is dragged).
    private func reveal(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let front = tile.front, drag.tab == nil, drag.settling == nil else { return }
        // On the next turn, once the tabs have their places.
        DispatchQueue.main.async {
            if animated, !reduceMotion {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(front) }
            } else {
                proxy.scrollTo(front)
            }
        }
    }

    /// The strip's empty part: a tap makes the tile active; on the Mac a drag moves the window (no
    /// title row above).
    @ViewBuilder private var emptyRoom: some View {
        // Last to get room: after the tabs (and the tip on dragging them, while it shows).
        let room = Color.clear.frame(minWidth: 8, maxWidth: .infinity, minHeight: stripsSlim ? BookTabs.slimFace : BookTabs.height).contentShape(Rectangle())
            .layoutPriority(-1)
            .onTapGesture { model.tiles.activate(tile.id) }
        #if os(macOS)
        if #available(macOS 15, *) {
            room.gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
        } else {
            room
        }
        #else
        room
        #endif
    }
}

/// The strip's + right-clicked (touched and held on the iPad): every kind of tab, into this tile.
private struct NewTabChoices: View {
    @Environment(AppModel.self) private var model
    let tile: String

    var body: some View {
        Button { model.openLibrary(in: tile) } label: { Label("Library", systemImage: "books.vertical") }
        Button { model.tiles.open(Tiles.Tab.bible, in: tile); model.showBible() } label: { Label("Bible", systemImage: "book") }
        Divider()
        Button { model.tiles.open(Tiles.Tab.study, in: tile); model.saveTabs() } label: { Label("Notes", systemImage: ContentKind.note.symbol) }
        Button { model.tiles.open(Tiles.Tab.today, in: tile); model.saveTabs() } label: { Label("Today", systemImage: ContentKind.today.symbol) }
        Button { model.tiles.open(Tiles.Tab.prayer, in: tile); model.saveTabs() } label: { Label("Prayer", systemImage: ContentKind.prayer.symbol) }
        Button { model.tiles.open(Tiles.Tab.memory, in: tile); model.saveTabs() } label: { Label("Memory", systemImage: ContentKind.memory.symbol) }
        // The column's things (lane Every tab, E3): linked to the Bible, into this tile (at the Bible's
        // right when this is the Bible's).
        if model.openLibrary.kinds.contains("commentary") {
            Button { model.openColumnTab(AppModel.usualCommentary, in: tile) } label: { Label("Commentary", systemImage: "text.book.closed") }
            Button { model.openColumnTab(EveryWork.columnID, in: tile) } label: { Label("Every Source on This Verse", systemImage: "square.stack.3d.up") }
        }
        Divider()
        // The public edition has no Claude and no vault.
        ForEach([TabPage.search, .library(.guide("")), .library(.studies), .clippings, .sermons, .drafts, .readiness, .vault, .trash]
                    .filter { !StudyBible.isPublicEdition || ($0 != .drafts && $0 != .vault) }, id: \.self) { page in
            Button { model.openPage(page, in: tile) } label: { Label(model.title(of: page), systemImage: page.symbol) }
        }
        // The layouts (Bible and Notes the first starting point), from the tiles as from the sidebar
        // (lane TABS, W1-84: six taps back to Bible + Notes). The menu itself is the sidebar's.
        Divider()
        Menu("Layouts") { LayoutsMenuItems(model: model) }
    }
}

/// Once, in the active strip (Hints' dragTabs): tabs move by dragging. In the strip, where the tabs
/// are, so it never covers a page; it gives way to the tabs first, and goes after the first drop.
#if os(iOS)
/// A tab's lift on the iPad: a finger still on a tab a moment (`hold`) raises it at once, with no move
/// (the author, 2026-11-09: "hold a tab and simply drag and drop it"), and any move after that carries it,
/// in every strip, however long it was held first. It runs beside the scroll view's own pan, so a quick
/// swipe still scrolls the strip; a finger brushing the strips moves before the hold and lifts nothing
/// (lane ipad-repair). Still for half a second the tab's menu shows, and a move closes it and carries
/// the tab (lane tab-hold-drag). The hold is timed by the recognizer while it waits (SwiftUI never
/// passed on a UILongPressGestureRecognizer's beginning, which comes from a timer, and a pan can't
/// begin without a move). Places are in the tiles' space.
private struct TabLift: UIGestureRecognizerRepresentable {
    enum Event {
        /// Held a moment: the tab rises where it is.
        case lifted
        /// It's being carried; `start`, where the finger came down.
        case moved(CGPoint, start: CGPoint)
        /// Still until `menuAt`.
        case menu
        /// The finger left; `moved`: it had been carried.
        case ended(moved: Bool, at: CGPoint = .zero)
        case cancelled
    }
    let onEvent: (Event) -> Void

    /// How long the finger is still before the tab rises (a brush across the strips moves sooner).
    static let hold: TimeInterval = 0.15
    /// Still this long from the touch, the tab's menu shows.
    static let menuAt: TimeInterval = 0.5
    /// A resting finger drifts a little: that's still still.
    static let still: CGFloat = 10

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    /// A pan that begins only once the finger has been still for `hold`.
    final class Held: UIPanGestureRecognizer {
        var onEvent: (Event) -> Void = { _ in }
        private(set) var isHeld = false
        /// The first finger down: a second one on the same face doesn't end its hold.
        private var finger: UITouch?
        private var downPoint: CGPoint = .zero
        private var timers: [DispatchWorkItem] = []
        /// The finger's end was told (a menu it left open mustn't be closed by the reset after it).
        private var letGo = false
        /// It began: the pan's own end tells the rest.
        private var carrying = false

        private func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
            let timer = DispatchWorkItem(block: work)
            timers.append(timer)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: timer)
        }

        func stopTimers() {
            timers.forEach { $0.cancel() }
            timers = []
        }

        /// SwiftUI's own recognizer, which runs the tab's tap and its ×.
        private func isSwiftUIs(_ recognizer: UIGestureRecognizer) -> Bool {
            let name = NSStringFromClass(type(of: recognizer))
            return name.contains("SwiftUI") || name.contains("UIKitResponder")
        }

        /// Raised: the system menu's press gives way, so a hold is never that menu. The tab's tap and
        /// its × stay theirs, for a slow tap. Should a later iPadOS name SwiftUI's recognizer so that
        /// it isn't found, nothing is cancelled: a slow tap matters more than that menu.
        private func rise() {
            guard state == .possible else { return }
            isHeld = true
            let others = (finger?.gestureRecognizers ?? []).filter { $0 !== self && !($0.view is UIWindow) && !($0.view is UIScrollView) }
            if others.contains(where: isSwiftUIs) {
                for other in others where !isSwiftUIs(other) {
                    other.isEnabled = false
                    other.isEnabled = true
                }
            }
            onEvent(.lifted)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if finger == nil, let touch = touches.first {
                finger = touch
                downPoint = touch.location(in: nil)
                after(TabLift.hold) { [weak self] in self?.rise() }
                after(TabLift.menuAt) { [weak self] in
                    if self?.state == .possible { self?.onEvent(.menu) }
                }
            }
            super.touchesBegan(touches, with: event)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = finger, touches.contains(touch) {
                let p = touch.location(in: nil)
                if hypot(p.x - downPoint.x, p.y - downPoint.y) > TabLift.still { stopTimers() }
            }
            super.touchesMoved(touches, with: event)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = finger, touches.contains(touch) {
                stopTimers()
                if state == .possible, isHeld {
                    letGo = true
                    onEvent(.ended(moved: false))
                }
            }
            super.touchesEnded(touches, with: event)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = finger, touches.contains(touch) {
                stopTimers()
                if state == .possible, isHeld {
                    letGo = true
                    onEvent(.cancelled)
                }
            }
            super.touchesCancelled(touches, with: event)
        }

        override func reset() {
            stopTimers()
            // It failed while held (a second finger on the face): nothing else tells the tab.
            if isHeld, !letGo, !carrying { onEvent(.cancelled) }
            finger = nil
            isHeld = false
            letGo = false
            carrying = false
            super.reset()
        }

        /// All else this finger was feeding gives way (the strip's scroll, the tab's tap, its ×), so
        /// a carry never also selects or closes. Never the window's, which are the system's.
        func carry() {
            carrying = true
            stopTimers()
            for other in finger?.gestureRecognizers ?? [] where other !== self && !(other.view is UIWindow) {
                other.isEnabled = false
                other.isEnabled = true
            }
        }
    }

    func makeUIGestureRecognizer(context: Context) -> Held {
        let held = Held()
        held.maximumNumberOfTouches = 1
        held.delegate = context.coordinator
        held.onEvent = onEvent
        return held
    }

    func updateUIGestureRecognizer(_ recognizer: Held, context: Context) {
        recognizer.onEvent = onEvent
    }

    func handleUIGestureRecognizerAction(_ recognizer: Held, context: Context) {
        let point = context.converter.location(in: .named(TileDrag.space))
        let moved = recognizer.translation(in: recognizer.view)
        switch recognizer.state {
        case .began:
            recognizer.carry()
            onEvent(.moved(point, start: CGPoint(x: point.x - moved.x, y: point.y - moved.y)))
        case .changed:
            onEvent(.moved(point, start: CGPoint(x: point.x - moved.x, y: point.y - moved.y)))
        case .ended:
            onEvent(.ended(moved: true, at: point))
        case .cancelled, .failed:
            onEvent(.cancelled)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Only a tab held a moment lifts, in every strip: a finger brushing across the strips, or
        /// pulling down from the top of the screen, moved tabs into other tiles and made new ones.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let held = recognizer as? Held else { return true }
            if !held.isHeld { held.stopTimers() }
            return held.isHeld
        }

        /// Beside the strip's scroll and the tab's tap and press: it begins only after a hold, and
        /// as it begins it cancels them. Other pans stay apart.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView || !(other is UIPanGestureRecognizer)
        }
    }
}
#endif

/// A tab's slide while another is dragged (TileDrag.slides, lane Tab drag): its strip closing up over
/// the dragged tab's place, or opening the room where it would land. An offset, never layout, so the
/// places read from the faces don't move.
private struct Gap: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let x: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: x).animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: x)
    }
}

private struct DragTabsTip: View {
    /// The least room it shows in.
    static let least: CGFloat = 220
    #if os(macOS)
    static let text = "Drag a tab: let go on another tile’s tabs, at a tile’s edge for a new tile, between two tabs, or outside the window for a window of its own. Right-click a tab for Move to a New Tile and Move to Tile."
    #else
    static let text = "Drag a tab: let go on another tile’s tabs, at a tile’s edge for a new tile, or between two tabs. Hold a tab, then move it, for as long as you like; hold it and let go for Move to a New Tile and Move to Tile."
    #endif

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lightbulb").foregroundStyle(Theme.bandAccent)
            Text("Drag a tab to move it, or to a tile’s edge for a new tile").lineLimit(1).truncationMode(.tail)
                .foregroundStyle(Theme.bandMuted)
            Button { Hints.shared.done(.dragTabs) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: BookTabs.height > 40 ? 36 : 16, height: BookTabs.height > 40 ? 36 : 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.bandFaint)
            .help("Put this tip away")
            .accessibilityLabel("Put the tip away")
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .frame(minWidth: 0, minHeight: BookTabs.height)
        .background(Theme.bandWash.opacity(0.6), in: Capsule())
        .clipShape(Capsule())
        // After the tabs and the pill, before the strip's empty room (-1).
        .layoutPriority(-0.5)
        .help(Self.text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.text)
        .accessibilityIdentifier("tiles.dragTip")
    }
}

/// While the Bible's page is behind or closed: the sermon in progress, or Writing into, one tap
/// back to the Bible; with no Bible tab open, Sermon itself (decision 118). As wide as the strip
/// leaves it (StripRoom: after the front tab's least), its words, or its icon alone when narrower.
private struct TilePill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.stripsSlim) private var stripsSlim
    /// What the strip gives it (StripRoom.pill).
    var width: CGFloat = StripRoom.pillMax

    /// It shows (the one sign of Writing into while the Bible is behind): the tip on dragging tabs
    /// waits.
    static func shows(_ model: AppModel) -> Bool {
        // A sermon in its tab has its tab: this pill is for going back to the Bible's bar and writing from there.
        !model.bibleOnScreen && model.sermonBoxInTab == nil && (model.sermonInProgress || !model.bibleOpen)
    }

    var body: some View {
        if Self.shows(model) {
            if model.sermonInProgress {
                pill("Sermon", icon: "mic.fill") { model.showBible() }
            } else if !model.bibleOpen {
                pill("Sermon", icon: "mic") { model.showBible(); model.beginSermonNotes() }
            }
        }
    }

    private func pill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        let words = width >= StripRoom.pillWords
        return Button(action: action) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).lineLimit(1)
                .labelStyle(PillLabel(words: words))
                .padding(.horizontal, words ? 10 : 8).padding(.vertical, 5)
                .background(Theme.bandWash, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.bandAccent)
        // The strip keeps this much for it (StripRoom), whatever the note's name.
        .frame(maxWidth: max(BookTabs.height, width))
        .frame(minHeight: stripsSlim ? BookTabs.slimFace : BookTabs.height)
        .frame(height: BookTabs.height, alignment: .top)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier("tiles.pill")
    }

    /// Its words and icon, or the icon alone.
    private struct PillLabel: LabelStyle {
        let words: Bool
        @ViewBuilder func makeBody(configuration: Configuration) -> some View {
            if words {
                Label(configuration)
            } else {
                configuration.icon
            }
        }
    }
}

/// The iPhone's reading tab strip (lanes iphone-tabs-dock + iphone-tabs-reorder): one horizontally
/// scrollable row of pills matching the author's free drag-and-drop swipe order. Tapping any neighbor
/// pill switches straight to it; tapping the active pill opens the full tab menu (`phone.tabs.switch`);
/// × closes non-primary tabs. The holistic Tabs screen lives in the bottom bar's Tabs tab.
struct PhoneReaderTabs: View {
    @Environment(AppModel.self) private var model

    /// The reading tabs in the author's exact left-to-right swipe order.
    static func tabs(_ model: AppModel) -> [ReaderTab] {
        model.phoneReadingTabs
    }

    var body: some View {
        let tabs = Self.tabs(model)
        let front = tabs.contains(model.readingFrontTab) ? model.readingFrontTab : (tabs.first ?? .bible)
        HStack(spacing: 2) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tabs) { tab in
                            if tab == front {
                                Menu {
                                    ForEach(tabs) { item in
                                        Button { model.select(item) } label: {
                                            if item == front {
                                                Label(model.title(of: item), systemImage: "checkmark")
                                            } else {
                                                Text(model.title(of: item))
                                            }
                                        }
                                    }
                                    Divider()
                                    Button { model.openLibrary() } label: {
                                        Label("Open from the Library", systemImage: "books.vertical")
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(TabFace.ribbon(of: tab, model: model))
                                            .frame(width: 6, height: 6)
                                        Text(model.title(of: tab))
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(Theme.ink)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 32)
                                    .background(Theme.accent.opacity(0.14), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 0.75))
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .menuStyle(.button).buttonStyle(.plain)
                                .accessibilityLabel("Tab in front: \(model.title(of: front)). Switch tabs")
                                .accessibilityIdentifier("phone.tabs.switch")
                                .id(tab.id)
                            } else {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) { model.select(tab) }
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(TabFace.ribbon(of: tab, model: model).opacity(0.75))
                                            .frame(width: 5, height: 5)
                                        Text(model.title(of: tab))
                                            .font(.footnote)
                                            .foregroundStyle(Theme.muted)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 32)
                                    .background(Theme.page.opacity(0.8), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.5))
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Switch to \(model.title(of: tab))")
                                .accessibilityIdentifier("phone.tab.pill.\(tab.id)")
                                .id(tab.id)
                            }
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, front != .bible ? 4 : 10)
                }
                .onChange(of: front.id, initial: true) { _, id in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
            if front != .bible {
                Button { model.close(front) } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 40, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.muted)
                .accessibilityLabel("Close \(model.title(of: front))")
            }
        }
        .background(Theme.deskStyle)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader.tabs")
    }
}

#if os(iOS)
/// Live drag-and-drop delegate for reordering open tab cards in any order on iPhone.
///
/// Nothing here marks the dragged card (it was faded as first built). SwiftUI tells nobody when a
/// drag ends without a drop: a card held and let go without moving, or dragged onto the bottom bar,
/// calls neither `performDrop` nor `dropExited`, and the dragged item isn't let go of then either
/// (all three seen in an iPhone simulator, 2026-12-05), so the card stayed faded until the next
/// drop. The card under the finger is the system's own lifted copy; the cards move as it passes.
private struct PhoneTabDropDelegate: DropDelegate {
    /// The card under the finger; nil for the room around the cards, where a card let go still
    /// ends its drag (the cards have already moved by then).
    let targetID: String?
    @Binding var draggingID: String?
    /// The drag is over the cards: called before any card moves, so the order it began on is kept.
    let onBegin: () -> Void
    let onMove: (String, String) -> Void
    let onEnd: () -> Void

    func dropEntered(info: DropInfo) {
        onBegin()
        guard let targetID, let source = draggingID, source != targetID else { return }
        onMove(source, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onEnd()
        return true
    }
}

/// The iPhone's holistic Tabs screen (lanes iphone-tabs-dock + iphone-tabs-reorder): reached from
/// any screen via the bottom bar's Tabs tab, keeping the bottom bar visible. Shows every open
/// reading tab in one unified drag-and-drop grid matching the exact left-to-right swipe order in Reader.
struct PhoneTabsView: View {
    @Environment(AppModel.self) private var model
    @State private var draggingID: String?
    /// The order the drag in hand began on, so its end counts one reorder only when it changed.
    /// Taken when the drag first comes over a card or the room around them, not where the card
    /// hands over its dragged item: that closure runs again whenever the card is drawn again in a
    /// drag (with the start taken and a count made there, one drag counted 14 times in an iPhone
    /// simulator, 2026-12-05).
    @State private var orderBeforeDrag: [String]?

    private func beginDrag() {
        if orderBeforeDrag == nil { orderBeforeDrag = model.phoneReadingTabs.map(\.id) }
    }

    /// A drag let go on a card or beside one: one count if it left a new order
    /// (`FeatureCatalog.phoneTabsReorder`). A drag let go on the head or the bottom bar is heard of
    /// by nobody: the order it made stays and is not counted.
    private func endDrag() {
        if let before = orderBeforeDrag { model.finishPhoneTabReorder(from: before) }
        orderBeforeDrag = nil
        draggingID = nil
    }

    var body: some View {
        let tabs = PhoneReaderTabs.tabs(model)
        let front = model.readingFrontTab
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tabs.count == 1 ? "1 open tab" : "\(tabs.count) open tabs")
                        .font(Theme.display(22))
                        .foregroundStyle(Theme.ink)
                    Text(tabs.count > 1 ? "Drag cards to reorder · swipe left or right in Reader" : "Open another Bible, book, or commentary to swipe between tabs")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if tabs.count > 1 {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            model.sortPhoneTabsByKind()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(Theme.page, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.rule, lineWidth: 0.75))
                            .foregroundStyle(Theme.muted)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sort Tabs by Kind")
                    .accessibilityIdentifier("phone.tabs.sort")
                }
                Button {
                    model.phoneTab = .library
                } label: {
                    Label("Library", systemImage: "plus")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(Theme.accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(Theme.accent)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open from the Library")
                .accessibilityIdentifier("phone.tabs.new")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(tabs) { tab in
                            tabCard(tab, selected: tab == front)
                                .onDrag {
                                    // Another card than the last one dragged: nothing is kept of a
                                    // drag that was let go where no drop was heard.
                                    if draggingID != tab.id { orderBeforeDrag = nil }
                                    draggingID = tab.id
                                    return NSItemProvider(object: tab.id as NSString)
                                }
                                .onDrop(of: [UTType.text], delegate: PhoneTabDropDelegate(
                                    targetID: tab.id,
                                    draggingID: $draggingID,
                                    onBegin: { beginDrag() },
                                    onMove: { from, to in
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                            model.reorderPhoneTab(from, to: to)
                                        }
                                    },
                                    onEnd: { endDrag() }
                                ))
                        }
                    }
                    Button {
                        model.phoneTab = .library
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Open from the Library")
                                    .font(.subheadline.weight(.semibold))
                                if tabs.count <= 1 {
                                    Text("Open a commentary, book, sermon, or second Bible to swipe between tabs")
                                        .font(.caption)
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.page, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                .foregroundStyle(Theme.faint)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                }
                .padding(16)
            }
            // A card let go between or below the cards: the drag ends here too.
            .onDrop(of: [UTType.text], delegate: PhoneTabDropDelegate(targetID: nil, draggingID: $draggingID, onBegin: { beginDrag() }, onMove: { _, _ in }, onEnd: { endDrag() }))
        }
        .background(Theme.deskStyle)
        .accessibilityIdentifier("phone.tabs.screen")
    }

    private func tabCard(_ tab: ReaderTab, selected: Bool) -> some View {
        let ribbon = TabFace.ribbon(of: tab, model: model)
        let canMoveUp = model.phoneTabNeighbour(of: tab, step: -1) != nil
        let canMoveDown = model.phoneTabNeighbour(of: tab, step: 1) != nil
        return VStack(alignment: .leading, spacing: 6) {
            Rectangle()
                .fill(ribbon)
                .frame(height: 3)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 4) {
                    Text(PhoneTabsLayout.kindLabel(of: tab))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ribbon)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ribbon.opacity(0.12), in: Capsule())
                    Spacer(minLength: 0)
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.faint)
                        .accessibilityHidden(true)
                    if tab != .bible {
                        Button { model.close(tab) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                        .accessibilityLabel("Close \(model.title(of: tab))")
                    }
                }
                Text(model.title(of: tab))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    // The way to reorder without a drag (VoiceOver, Switch Control, Voice Control):
                    // on the title, the element VoiceOver stops on, since the card itself is only a
                    // container. Each is offered only when there is a neighbour that way.
                    .accessibilityActions {
                        if canMoveUp {
                            Button("Move Up") {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { _ = model.movePhoneTab(tab, by: -1) }
                            }
                        }
                        if canMoveDown {
                            Button("Move Down") {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { _ = model.movePhoneTab(tab, by: 1) }
                            }
                        }
                    }
                Text(TabOverview.detail(tab, model: model))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if selected {
                    Text("Active")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 8)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(Theme.page, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(selected ? Theme.accent : Theme.pageEdge, lineWidth: selected ? 2.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.select(tab)
            model.phoneTab = .bible
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview." + tab.id)
    }
}
#endif

extension Reading.Kind {
    /// Its mark beside the Bible (BesideTabsViews) and in a book's head.
    var icon: String {
        switch self {
        case .classic: "book.closed"
        case .vault: "books.vertical"
        case .commentary: "text.book.closed"
        case .sermons: "text.quote"
        case .otherBook: "scroll"
        }
    }
}

/// One tab in a tile's strip.
/// A ribbon's end: a strip with a V cut into its foot (lane Binding).
private struct Swallowtail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.width * 0.7))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// A tab's face as the strip draws it (its kind's mark, its name, its × when given, the page's paper
/// and its ribbon when in front): TabFace in the strip, and the tab riding under the pointer while
/// it's dragged (lane Tab drag), so what moves is the tab itself.
struct TabFaceLook: View {
    @Environment(AppModel.self) private var model
    @Environment(\.stripsSlim) private var stripsSlim
    let id: String
    let selected: Bool
    /// In front in the active tile, with other tiles showing: it hangs a swallowtail (lane Binding).
    let ribboned: Bool
    let active: Bool
    /// Its ×, where it shows one.
    var close: (() -> Void)?

    private var tab: ReaderTab { ReaderTab(id: id) ?? .bible }
    /// Its ribbon: the Bible's in the binding, every other in its kind's colour (Theme.swift's
    /// ContentKind), so a tab's colour means the same thing everywhere.
    private var ribbon: Color { TabFace.ribbon(of: tab, model: model) }
    /// Index tabs (lane Olive, O2): read from the look, so the strip redraws when the binding changes.
    private var indexed: Bool { LookChoice.shared.bookBinding.indexTabs }
    /// Behind a tab that isn't in front: its kind's tint as an index tab, else the strip's soft rule.
    private var behind: Color {
        indexed ? Theme.indexTint(Theme.indexColour(of: TabFace.source(of: tab, model: model), binding: LookChoice.shared.bookBinding))
            : Theme.rule.opacity(0.55)
    }

    var body: some View {
        HStack(spacing: 6) {
            mark
            Text(model.title(of: tab))
                .font(.system(size: BookTabs.height > 40 ? 14 : 12.5, weight: selected ? .semibold : .regular))
                .lineLimit(1).truncationMode(.tail)
                .foregroundStyle(selected || indexed ? Theme.ink : Theme.muted)
            Spacer(minLength: 0)
            if let close {
                #if os(iOS)
                // A touch that stays put, not a Button or a tap gesture: both also fire for a finger that
                // slid across it, and only a held tab lifts now, so nothing else takes that slide (lane
                // ipad-repair; the UI test's slide from the × closed the tab).
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: BookTabs.height > 40 ? 36 : 16, height: BookTabs.height > 40 ? 36 : 16)
                    .contentShape(Rectangle())
                    .foregroundStyle(indexed ? Theme.muted : Theme.faint)
                    .gesture(DragGesture(minimumDistance: 0).onEnded { touch in
                        if hypot(touch.translation.width, touch.translation.height) < 6 { close() }
                    })
                    .accessibilityElement()
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("Close \(model.title(of: tab))")
                    .accessibilityAction { close() }
                #else
                Button { close() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .frame(width: BookTabs.height > 40 ? 36 : 16, height: BookTabs.height > 40 ? 36 : 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(indexed ? Theme.muted : Theme.faint)
                .help(closeHelp)
                .accessibilityLabel("Close \(model.title(of: tab))")
                #endif
            }
        }
        .padding(.leading, ribboned ? 20 : 10).padding(.trailing, 4)
        .frame(height: stripsSlim ? BookTabs.slimFace : BookTabs.height)
        .background(selected ? Theme.page : behind,
                    in: UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8, style: .continuous))
        .overlay(alignment: .top) {
            if selected || indexed {
                ribbon.frame(height: selected && active ? 3 : 2)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            if ribboned {
                Swallowtail().fill(ribbon)
                    .frame(width: 8, height: BookTabs.height * 0.68)
                    .padding(.leading, 7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        // Drawn slim, it keeps a finger's height to the touch (lane tiles-slim).
        .frame(height: BookTabs.height, alignment: .top)
    }

    private var closeHelp: String {
        switch tab {
        case .library: "Close the Library"
        case .bible: "Close the Bible (the sidebar's Bible brings it back)"
        case .bibleTab: "Close this Bible’s tab"
        case .study, .today, .prayer, .memory: "Close this tab (what you’ve written stays)"
        case .book, .sermon: "Close this tab (your place in it is kept)"
        case .page(let page): page.holdsWriting ? "Close this tab (what you’ve written stays)" : "Close this tab"
        case .unknown: "Close this tab (a newer Words of Life made it)"
        }
    }

    @ViewBuilder private var mark: some View {
        switch tab {
        case .bible, .bibleTab:
            Image(systemName: "book").font(.system(size: 11)).foregroundStyle(ribbon)
        case .library:
            Image(systemName: "books.vertical").font(.system(size: 11)).foregroundStyle(ribbon)
        case .study:
            Image(systemName: ContentKind.note.symbol).font(.system(size: 11)).foregroundStyle(ribbon)
        case .today:
            Image(systemName: ContentKind.today.symbol).font(.system(size: 11)).foregroundStyle(ribbon)
        case .prayer:
            Image(systemName: ContentKind.prayer.symbol).font(.system(size: 11)).foregroundStyle(ribbon)
        case .memory:
            Image(systemName: ContentKind.memory.symbol).font(.system(size: 11)).foregroundStyle(ribbon)
        case .book(let id):
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 2).fill(id.kind == .sermons || model.shelf.info(id)?.group == "Sermons in your vault"
                                                       ? ContentKind.sermon.color : ContentKind.commentary.color)
                    .frame(width: 8, height: 8)
                // Linked to the Bible: the same sign as a commentary's tab (the integrator's review).
                if model.session(tab: id.resource)?.linked == true {
                    Image(systemName: "link").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.accent)
                        .accessibilityLabel("Linked to the Bible")
                }
            }
        case .sermon:
            RoundedRectangle(cornerRadius: 2).fill(ContentKind.sermon.color).frame(width: 8, height: 8)
        case .page(.column(let column)) where AppModel.besideHasLink(column) && model.isBesideLinked(column):
            // Linked to the Bible: its mark with the link's (the mode "a book linked to the Bible").
            HStack(spacing: 2) {
                Image(systemName: TabPage.column(column).symbol).font(.system(size: 11)).foregroundStyle(ribbon)
                Image(systemName: "link").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            .accessibilityLabel("Linked to the Bible")
        case .page(let page):
            Image(systemName: page.symbol).font(.system(size: 11)).foregroundStyle(ribbon)
        case .unknown:
            Image(systemName: "questionmark.square.dashed").font(.system(size: 11)).foregroundStyle(Theme.faint)
        }
    }

}

/// How far a strip's scroll has moved, where the system tells (macOS 15, iOS 18); on macOS 14 a
/// scrolled strip's faces read as unscrolled.
private struct ScrollOffsetReader: ViewModifier {
    let changed: (CGFloat) -> Void
    func body(content: Content) -> some View {
        if #available(macOS 15.0, iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, new in changed(new) }
        } else {
            content
        }
    }
}

private struct TabFace: View {
    @Environment(AppModel.self) private var model
    let id: String
    let tile: Tiles.Tile
    /// Its tile is the active one: its front tab hangs a ribbon (lane Binding).
    let active: Bool
    let drag: TileDrag
    /// Its strip scrolls (its tabs don't fit): a lift starts downward (TabLift).
    var scrolls = false
    /// Wide enough for its × (StripRoom.closeMin); narrower, its menu's Close Tab closes it.
    var closes = true
    /// The tiles' room and a one-tile window (TileStrip's), for Move to a New Tile.
    var tilesRoom: CGSize = .zero
    var single = false
    @State private var hovering = false
    /// When it came in front. Its × shows then, under the finger: a second tap just after the one
    /// that chose it (a double tap, or taps that waited out a stall) isn't a wish to close it.
    @State private var frontSince = Date.distantPast
    /// A finger is still on it past the hold (the iPad): it stands up in its place.
    @State private var raised = false

    private var tab: ReaderTab { ReaderTab(id: id) ?? .bible }

    var body: some View {
        let selected = tile.front == id
        let canClose = {
            #if os(iOS)
            drag.menu?.tab != id && Date.now.timeIntervalSince(frontSince) > 0.4
            #else
            drag.menu?.tab != id
            #endif
        }
        TabFaceLook(id: id, selected: selected, ribboned: selected && active && model.tiles.tiles.count > 1, active: active,
                    close: closes && (selected || hovering) ? { if canClose() { model.close(tab) } } : nil)
        .onChange(of: selected, initial: true) { _, now in if now { frontSince = .now } }
        .modifier(RaisedFace(raised: raised))
        // While it's dragged (or settling) it has no place in the row: TilesView draws its face at
        // the pointer and the others close up (lane Tab drag). The Bibles moving with it, likewise.
        .opacity(drag.leftRow.contains(id) ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if drag.menu?.tab != id { model.selectTab(id) } }
        #if os(iOS)
        // Held a moment, it lifts where it is and goes anywhere: along the strip, onto another strip,
        // onto a tile's edge (TilesView); held and let go, its menu. A quick swipe is the strip's own
        // scroll when its tabs don't fit (StripRoom). On the Mac the window takes a drag here first, so
        // TilesView's TileClickWatcher runs it. A UIKit recognizer decides as it begins, beside the
        // scroll view's own pan (a SwiftUI drag inside the scroll view kept it from scrolling: the
        // release gate, 2026-10-19).
        .gesture(TabLift { held($0) })
        #endif
        #if os(macOS)
        .onHover { inside in
            hovering = inside
            drag.hover(id, inside)
        }
        #endif
        // On the iPad a finger gets `TabMenuCard` (`held`); this is a pointer's secondary click and VoiceOver's.
        .contextMenu { TabMenuItems(id: id, tile: tile, tilesRoom: tilesRoom, single: single) }
        .help(model.title(of: tab))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("tab." + id)
    }


    /// Where a tab's colour comes from (Theme.TabColour).
    static func source(of tab: ReaderTab, model: AppModel) -> Theme.TabColour {
        switch tab {
        case .bible, .bibleTab: .binding
        case .library: .kind(.book)
        case .study: .kind(.note)
        case .today: .kind(.today)
        case .prayer: .kind(.prayer)
        case .memory: .kind(.memory)
        case .book(let id):
            .kind(id.kind == .sermons || model.shelf.info(id)?.group == "Sermons in your vault" ? .sermon : .commentary)
        case .sermon: .kind(.sermon)
        case .page(let page): kind(of: page).map(Theme.TabColour.kind) ?? .accent
        case .unknown: .unknown
        }
    }

    /// A tab's ribbon, for its face and for its strip's sign when the face is scrolled away.
    static func ribbon(of tab: ReaderTab, model: AppModel) -> Color {
        switch source(of: tab, model: model) {
        case .binding: Theme.ribbon
        case .kind(let kind): kind.color
        case .accent: Theme.accent
        case .unknown: Theme.faint
        }
    }

    /// A page tab's kind, where it has one.
    private static func kind(of page: TabPage) -> ContentKind? {
        switch page {
        case .word: .original
        case .sermons: .sermon
        case .drafts, .askNotes: .claude
        case .clippings: .note
        case .reference(let item): item.kind == .word ? .original : .context
        case .column(let id):
            if HandwritingColumn.parse(id) != nil { .handwriting } else { .commentary }
        default: nil
        }
    }

    #if os(iOS)
    /// A finger on this tab (TabLift).
    private func held(_ event: TabLift.Event) {
        switch event {
        case .lifted:
            // Only a hold that begins with no other drag live takes it (a second finger's never), and
            // none while the last one is still settling into its place. It only rises here: the
            // strip closes up and the drop zones show from the first move, so a slow tap jolts nothing.
            guard drag.tab == nil, drag.settling == nil else { return }
            // One tab at a time; a place held by a tab no longer drawn doesn't count.
            if let other = drag.raised, other != id, drag.faces[other] != nil { return }
            drag.menu = nil
            drag.raised = id
            raised = true
        case .moved(let point, let start):
            if drag.tab == nil {
                guard raised else { return }
                lower()
                // Held where the finger came down on its face: the face rides from there (lane Tab drag).
                if let face = drag.faces[id] { drag.grab = CGPoint(x: start.x - face.minX, y: start.y - face.minY) }
                drag.menu = nil
                drag.point = point
                drag.tab = id
            } else if drag.tab == id {
                drag.point = point
            }
        case .menu:
            guard raised, drag.tab == nil, let face = drag.faces[id] else { return }
            drag.menu = TileDrag.TabMenu(tab: id, face: face)
        case .ended(let moved, let point):
            // Let go where it rose, its menu stays if that had come; before that it was a slow tap, on
            // the × or the tab, which have the touch still.
            lower()
            guard moved, drag.tab == id else { return }
            drag.point = point
            drag.tab = nil
        case .cancelled:
            lower()
            if drag.menu?.tab == id { drag.menu = nil }
            guard drag.tab == id else { return }
            drag.point = TileDrag.nowhere
            drag.tab = nil
        }
    }

    private func lower() {
        raised = false
        if drag.raised == id { drag.raised = nil }
    }
    #endif
}

/// What a tab's menu holds: in the system's menu (a right-click, the Mac, VoiceOver) and, for a finger
/// on the iPad, in `TabMenuCard` (`card`), where a row's own look replaces the system's.
private struct TabMenuItems: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    let id: String
    let tile: Tiles.Tile
    var tilesRoom: CGSize = .zero
    var single = false
    var card = false
    /// A row was chosen (the card closes).
    var done: () -> Void = {}

    private var tab: ReaderTab { ReaderTab(id: id) ?? .bible }

    private func item(_ name: String, action: @escaping () -> Void) -> some View {
        Button(name) {
            done()
            action()
        }
    }

    /// A row that can't be used, saying why.
    @ViewBuilder private func refused(_ name: String, _ why: String) -> some View {
        Button {} label: {
            if card {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(why).font(.caption)
                }
            } else {
                Text(name)
                Text(why)
            }
        }
        .disabled(true).help(why)
    }

    @ViewBuilder private func submenu<Content: View>(_ name: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        if card {
            Menu(content: content) {
                HStack {
                    Text(name)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Theme.ink)
                .modifier(TabMenuRow.Padding())
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
        } else {
            Menu(name, content: content)
        }
        #else
        Menu(name, content: content)
        #endif
    }

    /// Right or Below in Move to a New Tile: disabled with its reason where no tile would show.
    @ViewBuilder private func newTileChoice(_ name: String, edge: Tiles.Edge, refused why: String?) -> some View {
        if let why {
            Button {} label: { Text(name); Text(why) }.disabled(true).help(why)
        } else {
            item(name) { model.splitTab(id, beside: tile.id, edge: edge) }
        }
    }

    /// The Picker in a card's row, its name beside it (a menu's shows its own name).
    @ViewBuilder private func linkRow(_ picker: some View) -> some View {
        #if os(iOS)
        if card {
            HStack {
                Text("Link to the Bible").foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                picker.labelsHidden().pickerStyle(.menu)
            }
            .modifier(TabMenuRow.Padding())
        } else {
            picker
        }
        #else
        picker
        #endif
    }

    var body: some View {
        item("New Tab") { model.openLibrary(in: tile.id) }
        item("Close Tab") { model.close(tab) }
        let others = tile.tabs.filter { $0 != id && !model.tiles.moving(id).contains($0) }
        if !others.isEmpty {
            item("Close Other Tabs") { for o in others { if let t = ReaderTab(id: o) { model.close(t) } } }
        }
        item("Close All Tabs") { for o in tile.tabs { if let t = ReaderTab(id: o) { model.close(t) } } }
        if !model.closedTabs.isEmpty {
            item("Undo Close Tab") { model.undoCloseTab() }
        }
        Divider()
        // Only where it would make a tile that shows (the tiles' own answer: `split`, then `shown`
        // in the room given); else disabled, saying why (lane tabs-fixes; walk TILES-24,
        // CRAWL-TILES-21: enabled and inert for a tile's only tab). The Bibles move together.
        let right = model.tiles.newTileRefusal(id, beside: tile.id, edge: .right, in: tilesRoom, single: single)
        let below = model.tiles.newTileRefusal(id, beside: tile.id, edge: .bottom, in: tilesRoom, single: single)
        if let right, let below {
            refused("Move to a New Tile", right == below ? right : right + "; " + below)
        } else {
            submenu("Move to a New Tile") {
                newTileChoice("Right", edge: .right, refused: right)
                newTileChoice("Below", edge: .bottom, refused: below)
            }
        }
        // The chapter being read as a passage tab in a tile of its own, to read on beside the Bible
        // (lane TABS, W1-71): not a Bible tab, so the Bibles still share one tile.
        if tab.isBible {
            if let why = model.chapterTileRefusal(in: tilesRoom, single: single) {
                refused("Open Chapter in a New Tile", why)
            } else {
                item("Open Chapter in a New Tile") { model.openChapterInNewTile() }
            }
        }
        let elsewhere = model.tiles.tiles.filter { $0.id != tile.id }
        if !elsewhere.isEmpty {
            submenu("Move to Tile") {
                ForEach(Array(elsewhere.enumerated()), id: \.element.id) { i, t in
                    item("Tile \(model.tiles.tiles.firstIndex { $0.id == t.id }.map { $0 + 1 } ?? i + 1): \(t.front.flatMap(ReaderTab.init(id:)).map(model.title(of:)) ?? "")") {
                        model.moveTab(id, to: t.id)
                    }
                }
            }
        }
        // A work or the Library in a window of its own (on the Mac, a drag out of the window too).
        if multipleWindows, model.leavesWindow(id) {
            item("Open in New Window") {
                openWindow(value: model.windowPlace(taking: id))
                model.leftForNewWindow(id)
            }
        }
        if tab.isBible {
            submenu("Open in New Tab") { NewBibleTabChoices(chosen: done) }
        }
        if case .book(let book) = tab {
            item("Finished") {
                model.closeBook(book)
                model.finishReading(book)
            }
            // How it follows the Bible, as its tools' link menu says it (lane BOOK, W1-72).
            if book.kind != .otherBook, let session = model.session(tab: book.resource) {
                linkRow(Picker("Link to the Bible", selection: Binding(get: { session.follow }, set: {
                    model.setFollow(session, $0)
                    done()
                })) {
                    ForEach(BookFollow.allCases) { Text($0.name).tag($0) }
                })
            }
        }
        if case .sermon(let page) = tab {
            item("Finished") {
                model.close(tab)
                model.finishSermon(page)
            }
        }
        // A look-up kept as its own tab, so the next look-up opens a new one (lane TABS, W1-25).
        if case .page(let page) = tab, page.isLookUp || tab.id == model.sermonHitTab {
            let kept = model.keptLookUps.contains(tab.id)
            item(kept ? "Let the Next Look-up Use This Tab" : "Keep This Tab") { model.keepLookUp(tab.id, !kept) }
        }
        // Lane w1-navigation: a place's tab the sidebar opened passes to the next place unless kept
        // (App/PlaceTabs.swift); never the look-up's wording on a place.
        if !Device.isPhone, SidebarPlace(tab: tab.id) != nil {
            let passing = model.isPassingPlace(tab.id)
            item(passing ? "Keep This Tab" : "Let the Next Place Use This Tab") { model.keepPlace(tab.id, passing) }
        }
        // A commentary or Every work from the column: following the Bible, or staying where it is
        // (BookReader's names, lane Every tab E3).
        if case .page(.column(let column)) = tab, AppModel.besideHasLink(column) {
            let linked = model.isBesideLinked(column)
            item(linked ? "Unlink from the Bible" : "Link to the Bible") { model.setBesideLink(column, !linked) }
        }
        Divider()
        item("Show All Tabs") { model.showingTabOverview = true }
    }
}

/// A tab under a finger that's still (lane tab-hold-drag): it rises where it stands.
struct RaisedFace: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stripsSlim) private var stripsSlim
    let raised: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if raised {
                    // Round what's drawn: a slim strip's face is shorter than the tab's touch.
                    UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .frame(height: stripsSlim ? BookTabs.slimFace : nil)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(raised ? 1.06 : 1, anchor: stripsSlim ? .top : .center)
            .shadow(color: .black.opacity(raised ? 0.3 : 0), radius: raised ? 10 : 0, y: raised ? 3 : 0)
            .zIndex(raised ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: raised)
    }
}

#if os(iOS)
/// A row of `TabMenuCard`.
private struct TabMenuRow: ButtonStyle {
    struct Padding: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.system(size: 16)).padding(.horizontal, 16).padding(.vertical, 10)
                .frame(minHeight: 44).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        @Environment(\.isEnabled) private var enabled
        let configuration: Configuration

        var body: some View {
            configuration.label
                .foregroundStyle(enabled ? Theme.ink : Theme.muted)
                .modifier(Padding())
                .background(configuration.isPressed ? Theme.accentWash : .clear)
                .contentShape(Rectangle())
        }
    }
}

/// A tab's menu for a finger (lane tab-hold-drag): the system's context menu can't open on a lift or
/// close when the finger moves on, so this is drawn in the tiles' own layer, and nothing is presented
/// under a finger still down. A touch anywhere else puts it away.
struct TabMenuCard: View {
    @Environment(AppModel.self) private var model
    let menu: TileDrag.TabMenu
    let drag: TileDrag
    let room: CGSize
    let single: Bool

    private static let width: CGFloat = 268

    var body: some View {
        // Decided from the room offered, never from what the card measures: below the tab, or above
        // it where there's more room there and not enough below.
        let top = menu.face.maxY + 6
        let below = room.height - top - 8
        let above = menu.face.minY - 14
        let up = below < 340 && above > below
        let height = max(0, up ? above : below)
        let x = min(max(8, menu.face.minX), max(8, room.width - Self.width - 8))
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in close() })
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                AnyView(rows)
                AnyView(ScrollView { rows })
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.pageEdge, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
            .frame(width: Self.width, height: height, alignment: up ? .bottom : .top)
            .offset(x: x, y: up ? 8 : top)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { close() }
            .accessibilityIdentifier("tabs.menu")
            Button("Close the Tab's Menu") { close() }
                .keyboardShortcut(.cancelAction)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .onChange(of: room) { _, _ in close() }
        // Anything that changes the tiles under it (⌘W, a tab from the sidebar, a row of its own).
        .onChange(of: model.tiles) { _, _ in close() }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let tile = model.tiles.tile(holding: menu.tab) {
                TabMenuItems(id: menu.tab, tile: tile, tilesRoom: room, single: single, card: true) { close() }
            }
        }
        .buttonStyle(TabMenuRow())
        .padding(.vertical, 6)
        .frame(width: Self.width)
    }

    private func close() { drag.menu = nil }
}
#endif

/// A commentary's name in its tab's head: the menu of every commentary with something on the
/// verse it's at, his usual ones first, the rest by when and who; picking one turns the tab to it
/// at the same verse (Go › Previous/Next Commentary step through them; decisions 100 and 115).
/// A deliberate second commentary chooser beside the column's Commentary… (decisions 54, 99): that
/// one chooses what goes beside the text; this changes the tab in place.
struct CommentaryMenu: View {
    @Environment(AppModel.self) private var model
    let session: BookSession

    var body: some View {
        Menu {
            if let choices = model.commentaryChoices(session) {
                let works = Dictionary(model.catalog.compactMap { w in w.commentarySource.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
                let usedCount = choices.sources.prefix { model.readingPlace(Reading.BookID(kind: .commentary, id: $0)) != nil }.count
                Section("On \(choices.passage.formatted): \(choices.sources.count)") {
                    ForEach(Array(choices.sources.prefix(usedCount)), id: \.self) { item($0, works) }
                }
                let rest = Array(choices.sources.dropFirst(usedCount))
                let traditions = Catalog.Traditions.bundled.list
                ForEach(traditions) { t in
                    let here = rest.filter { works[$0]?.tradition == t.id }
                    if !here.isEmpty {
                        Menu(t.name) { ForEach(here, id: \.self) { item($0, works) } }
                    }
                }
                let other = rest.filter { s in !traditions.contains { $0.id == works[s]?.tradition } }
                if !other.isEmpty {
                    Menu("Others") { ForEach(other, id: \.self) { item($0, works) } }
                }
                Divider()
                Button("Previous Commentary") { model.stepCommentary(-1) }
                Button("Next Commentary") { model.stepCommentary(1) }
            } else {
                Text("Scroll to a verse to see the other commentaries on it")
            }
        } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(ContentKind.commentary.color).frame(width: 8, height: 8)
                Text(session.info?.title ?? session.book.id).font(.study(13).weight(.semibold)).lineLimit(1)
            }
        }
        .menuStyle(.button)
        // Its name gives way first in a narrow column (beside the Bible), never the row's ends.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 340, alignment: .leading)
        .help("Other commentaries on this verse (Go › Next Commentary)")
        .accessibilityLabel("Commentary: \(session.info?.title ?? ""). Other commentaries on this verse")
        .accessibilityIdentifier("book.commentaryMenu")
    }

    private func item(_ source: String, _ works: [String: Catalog.Work]) -> some View {
        Button {
            model.switchCommentary(session, to: source)
        } label: {
            if source == session.book.id {
                Label(works[source]?.title ?? source, systemImage: "checkmark")
            } else {
                Text(works[source]?.title ?? source)
            }
        }
    }
}

/// Every open tab as a card (the iPad's tab count, the Mac's View › Show All Tabs): tap one to go
/// to it, × to close it, + for the Library.
struct TabOverview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let tabs = model.readerTabs
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(tabs.count == 1 ? "1 tab" : "\(tabs.count) tabs").font(Theme.display(22))
                Text("drag a tab in the strip to move it · × to close").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
                    ForEach(tabs) { tab in card(tab) }
                    Button {
                        dismiss()
                        model.openLibrary()
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.title)
                            Text("New tab: the Library").font(.callout.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 180)
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6])).foregroundStyle(Theme.faint))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                }
                .padding(16)
            }
        }
        .background(Theme.deskStyle)
        .sheetSize(minWidth: 640, minHeight: 480)
    }

    private func card(_ tab: ReaderTab) -> some View {
        let selected = model.currentReaderTab == tab
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(model.title(of: tab)).font(.callout.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 0)
                if tab != .bible {
                    Button { model.close(tab) } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.muted)
                    .accessibilityLabel("Close \(model.title(of: tab))")
                }
            }
            Text(detail(tab)).font(.caption).foregroundStyle(Theme.muted).lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
        .background(Theme.page, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent : Theme.pageEdge, lineWidth: selected ? 3 : 1))
        .contentShape(Rectangle())
        .onTapGesture {
            model.select(tab)
            dismiss()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview." + tab.id)
    }

    private func detail(_ tab: ReaderTab) -> String { Self.detail(tab, model: model) }

    @MainActor
    static func detail(_ tab: ReaderTab, model: AppModel) -> String {
        switch tab {
        case .bible, .bibleTab:
            return "\(model.shortName(ofBible: model.bible(of: tab) ?? AppModel.studyBible)) by itself, where you’re reading"
        case .library: return "Every Bible, commentary, book, sermon and reference work"
        case .book(let id):
            guard let session = model.session(tab: id.resource) else { return "" }
            return [session.info?.author ?? "", session.page?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case .sermon(let page):
            // Where it comes from: "Gospel in Life", "Spurgeon’s sermons".
            return page.book.kind == .sermons ? Sermons.sourceName(page.book) : ReadingShelf.splitAuthor(page.book.id, fallback: "").0
        case .study: return model.notesTabTitle == "Notes" ? "This chapter’s notes, all your notes, and the study tools" : "This sermon’s page: its notes, points and passages"
        case .today: return "Today’s readings, cards and prayers"
        case .prayer: return "Your prayer requests and today’s prayers"
        case .memory: return "The verses you’re memorizing"
        case .page(let page): return Self.detail(page)
        case .unknown: return "A tab from a newer Words of Life: update this device to see it"
        }
    }

    static func detail(_ page: TabPage) -> String {
        switch page {
        case .verseStory: return "The kept history of this verse, newest first"
        case .search: return "The Bible and your notes, the Greek and Hebrew, or sermons"
        case .clippings: return "What you’ve kept from the library, with your comments"
        case .drafts: return "Notes Claude has drafted for you to accept or dismiss"
        case .sermons: return "Every sermon you heard, and your notes on it"
        case .sermonScroll(let uid):
            return JournalDays.isJournal(uid) ? "A day’s journal page, in the drawing box" : "A sermon’s handwriting, in the drawing box"
        case .leaf: return "A handwritten page, in the drawing box"
        case .journal: return "A page for every day, the newest first"
        case .fasterStats: return "What the behaviours on your journal days show"
        case .trash: return "What you’ve removed, ready to restore"
        case .readiness: return "What’s ready for Sunday on each device"
        case .myWords: return "The Greek and Hebrew words you kept"
        case .askNotes: return "Questions answered from your notes"
        case .manuscripts: return "Your long writing, with footnotes"  // w1-writing
        case .manuscript: return "Your writing, its outline and footnotes"
        case .sermonPreps: return "Sermons you're preparing"
        case .sermonPrep: return "A sermon from its text to the cut"
        case .lessons: return "Your group lessons, and new ones"  // Lane w1-lesson
        case .lesson: return "A group lesson: main point, questions and the handout"
        case .vault, .vaultDocument: return "Your Obsidian vault’s study"
        case .reference: return "A word, person, place or event"
        case .library: return "A page of the Library"
        case .about: return "A work in the Library: where it’s read"
        case .facsimile: return "A scanned book, page by page"
        case .column(let id):
            if id == EveryWork.columnID { return "Every source on the verse you’re reading" }
            if id == VerseByVerse.columnID { return "Your works through the chapter, verse by verse" }
            if HandwritingColumn.parse(id) != nil { return "Your handwriting, read large" }
            if OutlineColumn.parse(id) != nil { return "A sermon’s outline" }
            return "A commentary on the verse you’re reading"
        case .word: return "The word you tapped, with its Greek or Hebrew"
        case .passage: return "A cross reference, in its chapter"
        case .unanchored: return "Highlights and ink whose words aren't in this chapter now: place or remove them"
        }
    }
}

/// Hide Other Tiles (lane Write on the Bible), at a strip's end beside +: this tile alone in the
/// window, the others kept as they are. While they're hidden it's a named pill, "Show N Tiles",
/// that brings them back (as do View › Hide Other Tiles, ⇧⌘↩, and a tab of theirs brought
/// forward). Shown while the window has two or more tiles; while hidden, on the shown tile only.
struct HideOtherTilesButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.stripsSlim) private var stripsSlim
    @Environment(\.columnsCollapsed) private var collapsed
    let tile: String

    var body: some View {
        let alone = model.tiles.alone
        let hidden = model.tiles.tiles.count - 1
        let name = hidden == 1 ? "Show 1 Tile" : "Show \(hidden) Tiles"
        if !collapsed, hidden > 0, alone == nil || alone == tile {
            Button { model.toggleHideOtherTiles(tile) } label: {
                if alone == nil {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: BookTabs.height > 40 ? 15 : 12, weight: .semibold))
                        .frame(width: BookTabs.height, height: stripsSlim ? BookTabs.slimFace : BookTabs.height)
                        .frame(height: BookTabs.height, alignment: .top)
                        .contentShape(Rectangle())
                } else {
                    Label(name, systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.bandAccent.opacity(0.14), in: Capsule())
                        .frame(minHeight: stripsSlim ? BookTabs.slimFace : BookTabs.height)
                        .frame(height: BookTabs.height, alignment: .top)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.bandAccent)
            .help(alone == nil ? "Hide the other tiles: this one fills the window, the others wait as they are (⇧⌘↩)"
                               : "Show the other tiles again, as they were (⇧⌘↩)")
            .accessibilityLabel(alone == nil ? "Hide Other Tiles" : name)
            .accessibilityIdentifier("tiles.hideOthers")
        }
    }
}
