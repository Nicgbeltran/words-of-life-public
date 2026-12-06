import CoreGraphics
import Foundation

// A strip's sizes (decision 115) and room (lane Tidy strips, docs/lanes/tidy-strips.md): pure, so
// the Mac's logic tests check them (StripRoomTests) and TileStrip (Views/BookTabs.swift) draws from
// them.

/// The tabs' sizes (decision 115): 44-point targets on the iPad, a slim row on the Mac.
enum BookTabs {
    #if os(iOS)
    static let height: CGFloat = 44
    #else
    static let height: CGFloat = 30
    #endif
}

extension BookTabs {
    /// A touch device's strips are drawn slimmer while a tile showing is slim (lane tiles-slim): the band a strip
    /// draws (its 2 of padding and the tab's face). A tab keeps its `height` to the touch, hanging over the page's
    /// top; a strip's height for drops and lines (TilesView.stripHeight) doesn't change.
    #if os(iOS)
    static let drawsSlim = true
    #else
    static let drawsSlim = false
    #endif
    static let slimBand: CGFloat = 38
    static let slimFace: CGFloat = 36
}

extension Tiles {
    /// A tile whose page is offered less than this lays out slim (lane tiles-slim): one row of head, one of tools.
    /// A stacked page on a 13-inch iPad in landscape is about 450; a full-height tile on the smallest landscape
    /// iPad (the mini's 744 tall) about 650.
    static let slimPage: CGFloat = 560

    /// The tiles that are slim, by the frames the tiles give them (a tile's height less its strip's). Never from
    /// what a page measures of itself; while the keyboard is up, TilesView passes the frames of the room at rest.
    static func slim(_ frames: [String: CGRect], strip: CGFloat) -> Set<String> {
        Set(frames.filter { $0.value.height - strip > 0 && $0.value.height - strip < slimPage }.keys)
    }
}

/// A strip's room (lane Tidy strips): each tab's width, how wide the tabs' scroll is and whether it
/// scrolls, from the tile's width as the tiles give it (`Tiles.frames(in:)`), never from a size the
/// strip measured (docs/ipad-reliability.md). A tab is never narrower than `tabMin` (its mark and a
/// short name), the one in front never than `frontMin` (its name and ×) unless the room is smaller
/// still; tabs that fit share the room, up to 210 for a Bible and 260 for another, and tabs that
/// don't scroll. The writing-into pill takes what the front tab leaves, down to its icon.
struct StripRoom: Equatable {
    #if os(iOS)
    static let tabMin: CGFloat = 112
    static let frontMin: CGFloat = 168
    /// The least a tab is drawn at (its mark, a few letters and the padding), however narrow the
    /// strip; below `closeMin` a tab has no × (its menu's Close Tab still closes it).
    static let drawnMin: CGFloat = 88
    static let closeMin: CGFloat = 100
    #else
    static let tabMin: CGFloat = 96
    static let frontMin: CGFloat = 128
    static let drawnMin: CGFloat = 64
    static let closeMin: CGFloat = 80
    #endif
    /// Between the tabs, and between the strip's parts.
    static let gap: CGFloat = 3
    /// The strip's own, at each end.
    static let inset: CGFloat = 6
    /// The empty part's least (a tap there makes the tile active; on the Mac a drag moves the window).
    static let emptyMin: CGFloat = 8
    /// The writing-into pill's widest, and the least that still holds its words (else its icon).
    static let pillMax: CGFloat = 200
    static let pillWords: CGFloat = 110
    /// The active tile's sign when its front tab can scroll away: the ribbon at the strip's start.
    static let sign: CGFloat = 8

    /// Each tab's width, in the strip's order.
    let widths: [CGFloat]
    /// The most the tabs' scroll may take.
    let room: CGFloat
    /// The pill's width (0 without one, or when the strip has no room for it).
    let pill: CGFloat
    /// The active tile's ribbon stands at the strip's start (its front tab can scroll away).
    let signs: Bool

    /// - width: the tile's, as the tiles give it.
    /// - lead: what stands before the tabs (the window's controls and the sidebar's button, with gaps).
    /// - controls: the buttons after the tabs, each `BookTabs.height` wide.
    /// - extra: other fixed room after the tabs (Show N Tiles).
    /// - pill: the writing-into pill shows.
    /// - sign: the strip is the active one of several (its ribbon goes to the start when it scrolls).
    init(width: CGFloat, lead: CGFloat = 0, tabs: [String], front: String?, controls: Int, extra: CGFloat = 0,
         pill: Bool = false, sign: Bool = false) {
        // After the tabs: the gap to the empty part, its least, the extra room and the buttons.
        let tail = Self.gap + Self.emptyMin + extra + CGFloat(controls) * (BookTabs.height + Self.gap)
        var room = width - 2 * Self.inset - lead - tail
        // The front tab's least first; the pill has what's left, up to its widest, at least its icon,
        // and goes when even its icon would leave the tabs less than a drawn tab (else the strip's
        // controls spill past its edges: the branch review, round 2).
        var pillWidth = pill ? min(Self.pillMax, max(BookTabs.height, room - Self.frontMin - Self.gap)) : 0
        if pillWidth > 0, room - pillWidth - Self.gap < Self.drawnMin { pillWidth = 0 }
        if pillWidth > 0 { room -= pillWidth + Self.gap }
        room = max(Self.drawnMin, room)
        var widths = Self.widths(tabs: tabs, front: front, room: room)
        var signs = false
        if sign, Self.content(widths) > room + 0.5, room - Self.sign - Self.gap >= Self.drawnMin {
            // It scrolls: the ribbon at the start takes its room from the tabs'.
            signs = true
            room -= Self.sign + Self.gap
            widths = Self.widths(tabs: tabs, front: front, room: room)
        }
        self.room = room
        self.widths = widths
        self.pill = pillWidth
        self.signs = signs
    }

    /// The tabs' whole width, gaps included.
    var content: CGFloat { Self.content(widths) }
    /// They don't all fit: the strip scrolls sideways.
    var scrolls: Bool { content > room + 0.5 }
    /// How wide the scroll is: its tabs, up to the room.
    var shown: CGFloat { min(content, room) }

    static func content(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1))
    }

    /// Each tab's face from its strip: the scroll view's frame, how far it's scrolled, and the widths
    /// it draws them at. Worked out, never measured from inside the scroll: a view in a scroll view
    /// kept a place and width from an earlier layout while the strip drew it elsewhere (a lone tab,
    /// the real-mouse run of lane Tab drag), and drops and the Mac's presses read these.
    static func faces(tabs: [String], widths: [CGFloat], scroll: CGRect, offset: CGFloat) -> [String: CGRect] {
        var faces: [String: CGRect] = [:]
        var x = scroll.minX - offset
        for (tab, width) in zip(tabs, widths) {
            faces[tab] = CGRect(x: x, y: scroll.minY, width: width, height: scroll.height)
            x += width + gap
        }
        return faces
    }

    /// The widest a tab grows.
    static func widest(_ id: String) -> CGFloat { Tiles.Tab.isBible(id) ? 210 : 260 }

    static func widths(tabs: [String], front: String?, room: CGFloat) -> [CGFloat] {
        let n = CGFloat(tabs.count)
        guard n > 0 else { return [] }
        let share = (room - gap * (n - 1)) / n
        let frontIn = front.map(tabs.contains) ?? false
        if !frontIn || share >= frontMin {
            return tabs.map { min(widest($0), max(tabMin, share)) }
        }
        // The front keeps its name, never wider than the room; the others share what's left.
        let frontWidth = min(frontMin, room)
        let rest = n > 1 ? (room - frontWidth - gap * (n - 1)) / (n - 1) : 0
        return tabs.map { $0 == front ? frontWidth : min(widest($0), max(tabMin, rest)) }
    }
}
