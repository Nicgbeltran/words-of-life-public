import CoreGraphics
import Foundation

// Where a dragged tab would land (lane Tab drop zones, docs/lanes/tab-drop-zones.md), worked out
// from the pointer alone, so the view and the tests ask the same question. The places, as VS Code
// and Logos offer them: between two tabs of a strip; a tile's left, right, top or bottom quarter (a
// new tile there, the nearest side in a corner); the rest of its page (its tabs); and, on the Mac,
// outside the window (a window of its own, for what reads). The place chosen holds a little past
// its border, so the zone doesn't flicker while the pointer rests on a line (Logos' users' complaint;
// Chrome's strip holds a mouse 15 points past its edge, a finger 50).

extension Tiles {
    /// A place a dragged tab can be let go.
    enum Drop: Equatable {
        /// Onto a tile's strip, before the tab at the index (nil: after its last tab, or the tile's
        /// page, which adds it to the tile's tabs).
        case strip(String, Int?)
        /// A new tile at one of a tile's edges.
        case edge(String, Edge)
        /// A new tile along a whole side of the window's tiles (lane TABS, W1-66): left, right or
        /// below, beside every tile on that side.
        case window(Edge)
        /// Out of the window: a window of its own (the Mac).
        case newWindow
        /// Nowhere: let go, it stays where it was.
        case none

        /// It's a place drawn in the window (a tile's, or the window's side).
        var shows: Bool { tile != nil || { if case .window = self { true } else { false } }() }

        var tile: String? {
            switch self {
            case .strip(let id, _), .edge(let id, _): id
            case .window, .newWindow, .none: nil
            }
        }
    }

    /// A tile's edge zone: this part of its page on each side (decision 118's quarter).
    static let edgeFraction: CGFloat = 0.25
    /// The band along the tiles' own outer sides that offers a new tile along the whole side.
    #if os(iOS)
    static let windowBand: CGFloat = 32
    #else
    static let windowBand: CGFloat = 20
    #endif
    /// How far past its border the place chosen holds.
    #if os(iOS)
    static let dropSlack: CGFloat = 40
    #else
    static let dropSlack: CGFloat = 14
    #endif

    /// Where a tab let go at `point` would land. `room` is the tiles' rectangle, `frames` each tile's,
    /// `faces` each tab's face in the strips as it stood when the drag began, `stripHeight` the
    /// strips' height; `previous` is the place drawn last. `edges` is false in a compact window,
    /// which shows one tile: a new tile there wouldn't show, so its page adds to its tabs.
    func drop(at point: CGPoint, room: CGRect, frames: [String: CGRect], faces: [String: CGRect],
              stripHeight: CGFloat, moving: String, previous: Drop = .none, edges: Bool = true,
              grab: CGPoint? = nil, slack: CGFloat = Tiles.dropSlack) -> Drop {
        guard room.contains(point) else { return .none }
        // The window's own side first: it beats a place held from before (the iPad's hold is as wide
        // as the band).
        if edges, let side = windowSide(at: point, room: room, frames: frames, stripHeight: stripHeight) { return .window(side) }
        let at = StripAt(moving: moving, grab: grab)
        let here = place(at: point, frames: frames, faces: faces, stripHeight: stripHeight, edges: edges, strip: at)
        // The place before holds while it would still be chosen within `slack` of the pointer (its
        // real shape, the diagonal lines of a tile's corners included: Codex, branch round 1).
        guard previous.tile != nil, !Self.same(here, previous) else { return here }
        let d = slack, r = slack * 0.7
        let near = [CGPoint(x: -d, y: 0), CGPoint(x: d, y: 0), CGPoint(x: 0, y: -d), CGPoint(x: 0, y: d),
                    CGPoint(x: -r, y: -r), CGPoint(x: r, y: -r), CGPoint(x: -r, y: r), CGPoint(x: r, y: r)]
        let holds = near.contains { o in
            let q = CGPoint(x: point.x + o.x, y: point.y + o.y)
            return room.contains(q) && Self.same(place(at: q, frames: frames, faces: faces, stripHeight: stripHeight, edges: edges, strip: at), previous)
        }
        guard holds else { return here }
        // Along a strip the place between two tabs still follows the pointer.
        if case .strip(let id, _?) = previous { return .strip(id, insertion(at: point, tile: id, frames: frames, faces: faces, strip: at)) }
        return previous
    }

    /// The side of the window's tiles a point is in the band of (never the top, where the strips
    /// are), where a tile along it means something a tile's own edge doesn't: more than one tile
    /// touches that side.
    func windowSide(at point: CGPoint, room: CGRect, frames: [String: CGRect], stripHeight: CGFloat) -> Edge? {
        guard tiles.count > 1 else { return nil }
        let band = Self.windowBand
        var side: Edge?
        if point.x < room.minX + band { side = .left }
        else if point.x > room.maxX - band { side = .right }
        else if point.y > room.maxY - band { side = .bottom }
        guard let side else { return nil }
        // Not in a strip's band along the top, where a tab goes into the strip.
        if side != .bottom, frames.values.contains(where: { $0.contains(point) && point.y < $0.minY + stripHeight }) { return nil }
        let touching = frames.values.filter { f in
            switch side {
            case .left: abs(f.minX - room.minX) < 1
            case .right: abs(f.maxX - room.maxX) < 1
            case .bottom: abs(f.maxY - room.maxY) < 1
            case .top: false
            }
        }
        return touching.count > 1 ? side : nil
    }

    /// The share of the room a tile along a whole side takes: a third, never less than its least.
    static func windowShare(_ edge: Edge, room: CGRect, front: String) -> CGFloat {
        let length = edge.axis == .columns ? room.width : room.height
        let least = edge.axis == .columns ? minWidth(front: front) : minHeight
        return min(0.5, max(1.0 / 3.0, least / max(1, length)))
    }

    /// The same place, a strip's place between two tabs counted as its strip.
    private static func same(_ a: Drop, _ b: Drop) -> Bool {
        switch (a, b) {
        case (.strip(let x, let i), .strip(let y, let j)): x == y && (i == nil) == (j == nil)
        default: a == b
        }
    }

    /// The place at a point, by itself.
    private func place(at point: CGPoint, frames: [String: CGRect], faces: [String: CGRect], stripHeight: CGFloat, edges: Bool,
                       strip at: StripAt) -> Drop {
        guard let (id, f) = frames.first(where: { $0.value.contains(point) }) else { return .none }
        if point.y < f.minY + stripHeight {
            return .strip(id, insertion(at: point, tile: id, frames: frames, faces: faces, strip: at))
        }
        guard edges else { return .strip(id, nil) }
        let content = Self.page(of: f, stripHeight: stripHeight)
        let dx = (point.x - content.minX) / max(1, content.width), dy = (point.y - content.minY) / max(1, content.height)
        let e = Self.edgeFraction
        var sides: [(Edge, CGFloat)] = []
        if dx < e { sides.append((.left, dx)) }
        if dx > 1 - e { sides.append((.right, 1 - dx)) }
        if dy < e { sides.append((.top, dy)) }
        if dy > 1 - e { sides.append((.bottom, 1 - dy)) }
        if let nearest = sides.min(by: { $0.1 < $1.1 }) { return .edge(id, nearest.0) }
        return .strip(id, nil)
    }

    /// A tile's page: its frame below the strip.
    static func page(of frame: CGRect, stripHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY + stripHeight, width: frame.width, height: max(0, frame.height - stripHeight))
    }

    /// The tab dragged and where it was held: with the grab, a strip's place is where its face rides
    /// (`travel`); without, before the first tab whose middle is right of the point.
    private struct StripAt { var moving: String; var grab: CGPoint? }

    /// Where on a strip.
    private func insertion(at point: CGPoint, tile id: String, frames: [String: CGRect], faces: [String: CGRect], strip at: StripAt) -> Int {
        if let grab = at.grab, let travel = travel(at: point, grab: grab, moving: at.moving, in: id, frames: frames, faces: faces) {
            return travel.index
        }
        let tabs = tiles.first { $0.id == id }?.tabs ?? []
        return Self.insertion(at: point.x, among: tabs.map { faces[$0] }, in: frames[id] ?? .zero)
    }

    // MARK: The tab riding in a strip (lane Tab drag, docs/lanes/tab-drag.md)

    /// A dragged tab riding in a strip's row: its face at the pointer, the other tabs slid aside to
    /// close its own place and open its room, and where it would go.
    struct Travel: Equatable {
        /// The face drawn under the pointer, in the tiles' space: on the row, inside the strip.
        var face: CGRect
        /// Where it settles when let go (the room the others opened).
        var settle: CGRect
        /// Its place as `Tiles.move` takes it: before `tabs[index]`, or `tabs.count` after the last.
        var index: Int
        /// How far each other tab of the strip slides from where it was laid out (the moved tab and
        /// the Bibles that move with it have no place in the row while it's dragged).
        var slides: [String: CGFloat]
        /// How many more tabs come with it (Bibles move together, `moving`).
        var others: Int
    }

    /// The tab `moving`, held `grab` from its face's corner, with the pointer at `point`, riding in
    /// tile `id`'s strip. `faces` are the tabs as they stood when the drag began (the slides are
    /// offsets, never layout, so they never move what this reads). Its place is the slot nearest its
    /// face's leading edge: a neighbour gives way after half a tab (Safari, Chrome).
    func travel(at point: CGPoint, grab: CGPoint, moving: String, in id: String,
                frames: [String: CGRect], faces: [String: CGRect]) -> Travel? {
        guard let tile = tiles.first(where: { $0.id == id }), let frame = frames[id],
              let size = faces[moving]?.size else { return nil }
        let group = Set(self.moving(moving))
        let laid = tile.tabs.compactMap { tab in faces[tab].map { (tab, $0) } }
        guard laid.count == tile.tabs.count, let first = laid.first?.1 else { return nil }
        // The room between two faces, as the strip lays them out.
        let spacing = laid.count > 1 ? max(0, laid[1].1.minX - laid[0].1.maxX) : 3
        // The other tabs closed up over the places of those that left the row.
        var closed: [(String, CGRect)] = []
        var x = first.minX
        for (tab, f) in laid where !group.contains(tab) {
            closed.append((tab, CGRect(x: x, y: f.minY, width: f.width, height: f.height)))
            x += f.width + spacing
        }
        let slots = [first.minX] + closed.map { $0.1.maxX + spacing }
        // Along the row, inside its last place and what the strip shows.
        let wanted = point.x - grab.x
        let most = min(slots.last ?? first.minX, frame.maxX - size.width)
        let faceX = max(min(wanted, most), max(first.minX, frame.minX))
        let k = slots.indices.min { abs(slots[$0] - faceX) < abs(slots[$1] - faceX) } ?? 0
        var slides: [String: CGFloat] = [:]
        for (i, (tab, c)) in closed.enumerated() {
            slides[tab] = c.minX - (faces[tab]?.minX ?? c.minX) + (i >= k ? size.width + spacing : 0)
        }
        let index = k < closed.count ? (tile.tabs.firstIndex(of: closed[k].0) ?? tile.tabs.count) : tile.tabs.count
        return Travel(face: CGRect(x: faceX, y: first.minY, width: size.width, height: size.height),
                      settle: CGRect(x: slots[k], y: first.minY, width: size.width, height: size.height),
                      index: index, slides: slides, others: group.count - 1)
    }

    /// Why a place can't take the tab (shown on its zone before the drop), or nil when it can.
    func refusal(of drop: Drop, moving tab: String, room: CGRect = .zero) -> String? {
        if case .window(let edge) = drop {
            // Its tile's only tabs move as a tile: the count doesn't grow.
            let leaves = tile(holding: tab).map { $0.tabs.allSatisfy(moving(tab).contains) } ?? false
            if tiles.count >= Self.most, !leaves { return "A window holds \(Self.most) tiles at most" }
            guard room.width > 0, room.height > 0 else { return nil }
            // Its tiles keep their least widths (or heights) beside the new one, as `fit` would.
            var after = self
            after.splitWindow(tab, edge: edge, room: room)
            let axis = edge.axis
            let needs = Self.needs(after.root, along: axis)
            if needs > (axis == .columns ? room.width : room.height) + 0.5 {
                return axis == .columns ? "Not enough room for a tile along the whole side: widen the window"
                                        : "Not enough room for a tile along the whole bottom: make the window taller"
            }
            return nil
        }
        guard case .edge(let id, _) = drop else { return nil }
        let group = moving(tab)
        if let from = tile(holding: tab), from.id == id, from.tabs.allSatisfy(group.contains) {
            return "It’s this tile’s only tab"
        }
        if tiles.count >= Self.most { return "A window holds \(Self.most) tiles at most" }
        return nil
    }

    /// What the drop will look like, drawn under the pointer: the half of a tile a new tile takes,
    /// the whole tile it joins, or the strip it goes into.
    func preview(of drop: Drop, frames: [String: CGRect], stripHeight: CGFloat, room: CGRect = .zero, moving: String = "") -> CGRect? {
        if case .window(let edge) = drop {
            let share = Self.windowShare(edge, room: room, front: moving)
            switch edge {
            case .left: return CGRect(x: room.minX, y: room.minY, width: room.width * share, height: room.height)
            case .right: return CGRect(x: room.maxX - room.width * share, y: room.minY, width: room.width * share, height: room.height)
            case .bottom: return CGRect(x: room.minX, y: room.maxY - room.height * share, width: room.width, height: room.height * share)
            case .top: return nil
            }
        }
        guard let id = drop.tile, let f = frames[id] else { return nil }
        let c = Self.page(of: f, stripHeight: stripHeight)
        switch drop {
        case .strip(_, _?): return CGRect(x: f.minX, y: f.minY, width: f.width, height: stripHeight)
        case .strip(_, nil): return f
        case .edge(_, .left): return CGRect(x: c.minX, y: c.minY, width: c.width / 2, height: c.height)
        case .edge(_, .right): return CGRect(x: c.midX, y: c.minY, width: c.width / 2, height: c.height)
        case .edge(_, .top): return CGRect(x: c.minX, y: c.minY, width: c.width, height: c.height / 2)
        case .edge(_, .bottom): return CGRect(x: c.minX, y: c.midY, width: c.width, height: c.height / 2)
        case .window, .newWindow, .none: return nil
        }
    }

    /// The tabs of `moving`'s own strip closed up over its place (and the Bibles moving with it) while
    /// it's lifted off the strips: how far each slides from where it was laid out.
    func closedUp(moving: String, faces: [String: CGRect]) -> [String: CGFloat] {
        guard let tile = tile(holding: moving) else { return [:] }
        let group = Set(self.moving(moving))
        let laid = tile.tabs.compactMap { tab in faces[tab].map { (tab, $0) } }
        guard laid.count == tile.tabs.count, let first = laid.first?.1 else { return [:] }
        let spacing = laid.count > 1 ? max(0, laid[1].1.minX - laid[0].1.maxX) : 3
        var slides: [String: CGFloat] = [:]
        var x = first.minX
        for (tab, f) in laid where !group.contains(tab) {
            slides[tab] = x - f.minX
            x += f.width + spacing
        }
        return slides
    }

    /// What the zone says.
    static func label(of drop: Drop) -> String? {
        switch drop {
        case .strip(_, _?): nil
        case .strip(_, nil): "Add to this tile’s tabs"
        case .edge(_, .left): "New tile on the left"
        case .edge(_, .right): "New tile on the right"
        case .edge(_, .top): "New tile above"
        case .edge(_, .bottom): "New tile below"
        case .window(.left): "New tile on the left, full height"
        case .window(.right): "New tile on the right, full height"
        case .window(.bottom): "New tile below, full width"
        case .window(.top): nil
        case .newWindow: "Open in a new window"
        case .none: nil
        }
    }
}
