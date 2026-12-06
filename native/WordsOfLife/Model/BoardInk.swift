import CoreGraphics
import Foundation

// Lane study-board-zones: the board's ink composed from its pages (each zone's page and the open
// area's, each in its own units) into one drawing in board units, and split back into the pages a save
// writes. The touch-down rule: an element new on the board belongs to the page under the point where
// it began (topmost zone first; outside every zone, the open area), and is turned into that page's
// units there. An element that was on a page stays on it, exactly as it was (its own body, never a
// shifted copy), so a board opened and saved with no edit writes nothing. Ink past a zone's edge is
// kept where it went: nothing here clamps, reroutes or reshapes a point.

enum BoardInk {
    /// A page on the board: a zone's page (its leaf and page uids) or the open area's.
    struct PageKey: Hashable, Sendable {
        var leaf: String
        var page: String
    }

    /// A page as it is placed: its drawing in its own units and where its top left is on the board.
    struct Page: Sendable {
        var key: PageKey
        var origin: CGPoint
        var drawing: DrawingData
    }

    /// The board's ink in board units, and, for each element in it, the page it came from with its
    /// original (page-unit) value, matched by its body as the board shows it.
    struct Composed: Sendable {
        var drawing: DrawingData
        fileprivate var owners: [BodyKey: [Owner]] = [:]
        var count: Int { owners.values.reduce(0) { $0 + $1.count } }
    }

    fileprivate struct Owner: Sendable {
        var key: PageKey
        var element: Element
    }

    /// One element of any kind, in some units.
    enum Element: Equatable, Sendable {
        case stroke(DrawingData.Stroke)
        case text(DrawingData.Text)
        case shape(DrawingData.Shape)
        case tape(DrawingData.Tape)

        var kind: String {
            switch self { case .stroke: "stroke"; case .text: "text"; case .shape: "shape"; case .tape: "tape" }
        }
        var body: String {
            switch self {
            case .stroke(let s): WritingBodies.stroke(s)
            case .text(let t): WritingElement.make(t, kind: "text", id: "").body
            case .shape(let s): WritingElement.make(s, kind: "shape", id: "").body
            case .tape(let t): WritingElement.make(t, kind: "tape", id: "").body
            }
        }
        /// Where it began: a stroke's, shape's or tape's first point, a text box's top left.
        var start: CGPoint? {
            switch self {
            case .stroke(let s): s.points.first.flatMap { $0.count > 1 ? CGPoint(x: $0[0], y: $0[1]) : nil }
            case .text(let t): CGPoint(x: t.x, y: t.y)
            case .shape(let s): s.points.first.flatMap { $0.count > 1 ? CGPoint(x: $0[0], y: $0[1]) : nil }
            case .tape(let t): t.points.first.flatMap { $0.count > 1 ? CGPoint(x: $0[0], y: $0[1]) : nil }
            }
        }
        func shifted(_ dx: Double, _ dy: Double) -> Element {
            guard dx != 0 || dy != 0 else { return self }
            switch self {
            case .stroke(let s): return .stroke(DrawingFormat.shifted([s], dx: dx, dy: dy)[0])
            case .text(let t): return .text(DrawingFormat.shifted([t], dx: dx, dy: dy)[0])
            case .shape(let s): return .shape(DrawingShapes.shifted([s], dx: dx, dy: dy)[0])
            case .tape(let t): return .tape(DrawingTape.shifted([t], dx: dx, dy: dy)[0])
            }
        }
    }

    static func elements(_ d: DrawingData) -> [Element] {
        d.strokes.map(Element.stroke) + d.texts.map(Element.text) + d.shapes.map(Element.shape) + d.tapes.map(Element.tape)
    }

    static func drawing(_ elements: [Element], like page: DrawingData) -> DrawingData {
        var d = page
        d.strokes = []; d.texts = []; d.shapes = []; d.tapes = []
        for e in elements {
            switch e {
            case .stroke(let s): d.strokes.append(s)
            case .text(let t): d.texts.append(t)
            case .shape(let s): d.shapes.append(s)
            case .tape(let t): d.tapes.append(t)
            }
        }
        return d
    }

    /// The pages composed into one drawing in board units (the sheet's size, zone paper, never clamped).
    static func compose(_ pages: [Page], sheet: CGSize = StudyBoards.sheet) -> Composed {
        var all: [Element] = []
        var owners: [BodyKey: [Owner]] = [:]
        for page in pages {
            for e in elements(page.drawing) {
                let shown = e.shifted(Double(page.origin.x), Double(page.origin.y))
                all.append(shown)
                owners[BodyKey(shown.kind, shown.body), default: []].append(Owner(key: page.key, element: e))
            }
        }
        let board = DrawingData(width: Int(sheet.width), height: Int(sheet.height), paper: DrawingFormat.zonePaper, strokes: [])
        return Composed(drawing: drawing(all, like: board), owners: owners)
    }

    /// The board's drawing split back into its pages' drawings, in each page's units. An element that
    /// was on a page (the same body as composed) goes back to that page unchanged; any other is new, and
    /// goes to the page `route` gives for where it began, shifted into that page's units. Every page of
    /// `pages` is in the result, empty when everything on it went (an erase).
    static func split(_ board: DrawingData, composed: Composed, pages: [Page], route: (CGPoint) -> PageKey) -> [PageKey: DrawingData] {
        var owners = composed.owners
        let origins = Dictionary(pages.map { ($0.key, $0.origin) }, uniquingKeysWith: { a, _ in a })
        let likes = Dictionary(pages.map { ($0.key, $0.drawing) }, uniquingKeysWith: { a, _ in a })
        var out: [PageKey: [Element]] = Dictionary(uniqueKeysWithValues: pages.map { ($0.key, []) })
        for e in elements(board) {
            let key = BodyKey(e.kind, e.body)
            if var queue = owners[key], !queue.isEmpty {
                let owner = queue.removeFirst()
                owners[key] = queue
                out[owner.key, default: []].append(owner.element)
                continue
            }
            let target = route(e.start ?? .zero)
            let origin = origins[target] ?? .zero
            out[target, default: []].append(e.shifted(-Double(origin.x), -Double(origin.y)))
        }
        let blank = DrawingData(height: 100, paper: DrawingFormat.zonePaper, strokes: [])
        var result: [PageKey: DrawingData] = [:]
        for (key, elements) in out { result[key] = drawing(elements, like: likes[key] ?? blank) }
        return result
    }

    /// The pages a split changed: those whose drawing differs from what was composed. A save writes
    /// only these (a board opened and saved with no edit writes none).
    static func changed(_ split: [PageKey: DrawingData], pages: [Page]) -> Set<PageKey> {
        let before = Dictionary(pages.map { ($0.key, $0.drawing) }, uniquingKeysWith: { a, _ in a })
        return Set(split.compactMap { key, d in
            guard let was = before[key] else { return elements(d).isEmpty ? nil : key }
            return elements(was) == elements(d) ? nil : key
        })
    }

    /// The touch-down rule as a route: the page of the topmost live zone under the point, else the open
    /// area's. `pageOf` names the page a zone's ink goes in (its first page in slice 1).
    static func router(zones: [StudyBoardZone], live: Set<String>, openArea: PageKey, pageOf: @escaping (String) -> PageKey) -> (CGPoint) -> PageKey {
        { point in StudyBoards.zone(at: point, among: zones, live: live).map { pageOf($0.id) } ?? openArea }
    }
}
