import Foundation

/// Actual object versions in a canvas undo step, including this box's removal leases.
/// Equal-looking strokes have distinct IDs. No ancestry is inferred from connected values.
struct LeafCanvasSnapshot: Codable, Equatable, Sendable {
    var scope: String
    var kinds: [String]
    var elements: [WritingElement]
    var removals: [String]
    var replacements: [String: [String]]
    init(scope: String, kinds: [String], elements: [WritingElement], removals: [String], replacements: [String: [String]] = [:]) {
        self.scope = scope; self.kinds = kinds; self.elements = elements; self.removals = removals; self.replacements = replacements
    }
    private enum CodingKeys: String, CodingKey { case scope, kinds, elements, removals, replacements }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scope = try c.decode(String.self, forKey: .scope); kinds = try c.decode([String].self, forKey: .kinds)
        elements = WritingElement.decode(try c.decode(Data.self, forKey: .elements))
        removals = try c.decode([String].self, forKey: .removals)
        replacements = try c.decodeIfPresent([String: [String]].self, forKey: .replacements) ?? [:]
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(scope, forKey: .scope); try c.encode(kinds, forKey: .kinds)
        try c.encode(WritingElement.encode(elements), forKey: .elements); try c.encode(removals, forKey: .removals)
        try c.encode(replacements, forKey: .replacements)
    }
}

@MainActor final class LeafWritingHistory {
    nonisolated static let kinds = ["stroke", "text", "shape", "tape"]
    var scope = UUID().uuidString.lowercased()
    var current: [WritingElement] = [] { didSet { currentVersion &+= 1 } }
    /// Bumped whenever `current` is set, so a capture can tell it's unchanged without comparing every element.
    private var currentVersion = 0
    var replacements: [String: [String]] = [:]
    var ownedRemovals = Set<String>()
    var pendingRemovals = Set<String>()
    private var initialized = Set<String>()
    private var before: LeafCanvasSnapshot?
    private var aliases: [String: String] = [:]
    private var rebased: [String: (edges: [String: [String]], roots: [String: String], aliases: [String: String])] = [:]
    var recovery: LeafCanvasSnapshot { LeafCanvasSnapshot(scope: scope, kinds: Self.kinds, elements: current, removals: ownedRemovals.sorted(), replacements: replacements) }
    var pageSnapshot: LeafCanvasSnapshot { before ?? recovery }

    static func normalized(_ drawing: DrawingData) -> [WritingElement] {
        // Canvas identity follows its actual loaded value. Save validation handles only new
        // objects; rounding here would turn an untouched imported stroke into a replacement.
        WritingLeaves.elements(drawing)
    }
    private func key(_ e: WritingElement) -> String { e.kind + "|" + e.body }
    func resolvedID(_ id: String) -> String {
        var value = id, seen = Set<String>()
        while let next = aliases[value], seen.insert(value).inserted { value = next }
        return value
    }
    /// The sheet may appear after its native child loaded. Adopt the authoritative saved IDs
    /// without dropping ink already added to a legacy box while it was being moved.
    func adoptBaseline(_ baseline: [WritingElement]) {
        guard !current.isEmpty else { replace(baseline, kinds: Self.kinds); return }
        current = zip(current, WritingLeaves.matchingCanvas(current, among: baseline)).map { old, saved in
            if old.id != saved.id { aliases[old.id] = saved.id }
            return saved
        }
        var graph: [String: [String]] = [:]
        for (id, parents) in replacements { graph[resolvedID(id), default: []] += parents.map(resolvedID) }
        replacements = graph.mapValues { Array(Set($0)).sorted() }
    }
    func isPreparedBefore(_ snapshot: LeafCanvasSnapshot) -> Bool {
        guard let before else { return false }
        return before.elements.filter { snapshot.kinds.contains($0.kind) }.map(WritingLeaves.canvasKey) == snapshot.elements.map(WritingLeaves.canvasKey)
    }
    private func replace(_ elements: [WritingElement], kinds: [String]) {
        current = Self.kinds.flatMap { kind in kinds.contains(kind) ? elements.filter { $0.kind == kind } : current.filter { $0.kind == kind } }
        initialized.formUnion(kinds)
    }
    /// The page and its elements as last captured (lane study-board-zones): a capture of that page with only new
    /// strokes after it matches just the new ones, not the whole near-full page again.
    private var lastCapture: (drawing: DrawingData, version: Int)?
    /// Only a study board's box keeps the page it captured last (DrawingSheet sets it for a board's leaf): every other
    /// box's captures stay as they were, with no page kept or compared (the speed gate's page move and End sermon
    /// slowed when every leaf's history compared whole pages).
    var quickAppends = false
    /// Whether a page is kept for the next capture (for tests).
    var holdsQuickCapture: Bool { lastCapture != nil }

    /// The page as saved, when nothing has been captured since the box opened (lane study-board-zones): its
    /// elements are `current` (the baseline, in the page's order), so the next capture with only new strokes
    /// after it matches just those. Nothing when `current` doesn't hold exactly that page's elements.
    func noteSaved(_ drawing: DrawingData) {
        guard quickAppends, lastCapture == nil, before == nil, initialized.isSuperset(of: Self.kinds) else { return }
        let counts = [drawing.strokes.count, drawing.texts.count, drawing.shapes.count, drawing.tapes.count]
        // In the page's order too: its strokes, then its text boxes, shapes and tape.
        guard counts == Self.kindCounts(current), current.prefix(drawing.strokes.count).allSatisfy({ $0.kind == "stroke" }) else { return }
        lastCapture = (drawing, currentVersion)
    }

    /// How many of each kind (`kinds`' order), in one pass.
    private static func kindCounts(_ list: [WritingElement]) -> [Int] {
        var counts = [0, 0, 0, 0]
        for e in list { if let i = kinds.firstIndex(of: e.kind) { counts[i] += 1 } }
        return counts
    }

    func capture(_ drawing: DrawingData, baseline: [WritingElement], kinds: [String] = LeafWritingHistory.kinds) -> LeafCanvasSnapshot {
        if kinds == Self.kinds, before == nil, initialized.isSuperset(of: Self.kinds), let last = lastCapture, last.version == currentVersion {
            // The page last captured, again (the save captures what the box's snapshot just did): its elements as they are.
            if drawing == last.drawing {
                return LeafCanvasSnapshot(scope: scope, kinds: kinds, elements: current, removals: ownedRemovals.sorted(), replacements: replacements)
            }
            // Only new strokes after it: `current` holds exactly its elements (strokes first), so only the new ones are matched.
            if let tail = WritingLeaves.appendedStrokes(drawing, after: last.drawing) {
                let strokes = last.drawing.strokes.count
                let fresh = WritingLeaves.matchingCanvas(Self.normalized(DrawingData(width: drawing.width, height: drawing.height, paper: drawing.paper,
                                                                                     strokes: Array(tail))), among: [])
                current = Array(current.prefix(strokes)) + fresh + Array(current.dropFirst(strokes))
                lastCapture = (drawing, currentVersion)
                return LeafCanvasSnapshot(scope: scope, kinds: kinds, elements: current, removals: ownedRemovals.sorted(), replacements: replacements)
            }
        }
        let desired = Self.normalized(drawing).filter { kinds.contains($0.kind) }
        if let before, before.elements.filter({ kinds.contains($0.kind) }).map(WritingLeaves.canvasKey) == desired.map(WritingLeaves.canvasKey) {
            return LeafCanvasSnapshot(scope: before.scope, kinds: kinds, elements: before.elements.filter { kinds.contains($0.kind) }, removals: ownedRemovals.sorted(), replacements: replacements)
        }
        let available = Self.kinds.flatMap { kind in
            initialized.contains(kind) ? current.filter { $0.kind == kind } : baseline.filter { $0.kind == kind }
        }
        let elements = WritingLeaves.matchingCanvas(desired, among: available)
        replace(elements, kinds: kinds)
        lastCapture = quickAppends && kinds == Self.kinds ? (drawing, currentVersion) : nil
        return LeafCanvasSnapshot(scope: scope, kinds: kinds, elements: elements, removals: ownedRemovals.sorted(), replacements: replacements)
    }
    func edited(_ old: LeafCanvasSnapshot, to drawing: DrawingData) {
        let desired = Self.normalized(drawing)
        var elements = current
        var changed = false
        for kind in old.kinds {
            let a = old.elements.filter { $0.kind == kind }, b = desired.filter { $0.kind == kind }
            guard a.count == b.count else { continue }
            let present = current.filter { $0.kind == kind }
            let next = b.enumerated().map { i, value -> WritingElement in
                if a[i].body == value.body || WritingLeaves.canvasKey(a[i]) == WritingLeaves.canvasKey(value) { return a[i] }
                changed = true
                let e = present.indices.contains(i) && present[i].body == value.body && present[i].id != a[i].id ? present[i] : value
                replacements[e.id] = [a[i].id]
                return e
            }
            elements.removeAll { $0.kind == kind }; elements += next
        }
        replace(elements, kinds: old.kinds)
        if changed { before = old }
    }
    func converted(_ old: LeafCanvasSnapshot, drawing: DrawingData, strokes: [Int], text: DrawingData.Text) {
        let ink = old.elements.filter { $0.kind == "stroke" }
        var after = drawing
        let gone = Set(strokes)
        after.strokes = drawing.strokes.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        after.texts.append(text)
        let new = Self.normalized(after)
        var next = new
        var pools = Dictionary(grouping: old.elements.enumerated().filter { !($0.element.kind == "stroke" && gone.contains($0.offset)) }.map(\.element), by: key)
        next = next.map { e in
            if var list = pools[key(e)], !list.isEmpty { let old = list.removeFirst(); pools[key(e)] = list; return old }
            return e
        }
        if let index = next.lastIndex(where: { $0.kind == "text" }) {
            replacements[next[index].id] = strokes.compactMap { ink.indices.contains($0) ? ink[$0].id : nil }
        }
        replace(next, kinds: Self.kinds); before = old
    }
    func restore(_ snapshot: LeafCanvasSnapshot) {
        let sameScope = snapshot.scope == scope
        func resolved(_ id: String) -> String {
            var value = id, seen = Set<String>()
            while let next = aliases[value], seen.insert(value).inserted { value = next }
            return value
        }
        func mapped(_ id: String) -> String {
            let value = resolved(id)
            if value != id { return value }
            if sameScope { return id }
            let made = UUID().uuidString.lowercased(); aliases[id] = made; return made
        }
        let elements = snapshot.elements.map { e -> WritingElement in
            var copy = e; copy.id = mapped(e.id)
            if let history = rebased[snapshot.scope] {
                var ancestor = e.id, visited = Set<String>()
                while let next = history.aliases[ancestor], visited.insert(ancestor).inserted { ancestor = next }
                func descended(_ id: String, from ancestor: String, seen: Set<String> = []) -> Bool {
                    guard !seen.contains(id) else { return false }
                    return (history.edges[id] ?? []).contains { $0 == ancestor || descended($0, from: ancestor, seen: seen.union([id])) }
                }
                let roots = history.roots.filter { $0.key != ancestor && descended($0.key, from: ancestor) }.values.map { resolved($0) }
                if !roots.isEmpty { replacements[copy.id] = Array(Set(roots)).sorted() }
            }
            return copy
        }
        replace(elements, kinds: snapshot.kinds)
        if sameScope {
            ownedRemovals.formUnion(snapshot.removals)
            replacements.merge(snapshot.replacements) { Array(Set($0 + $1)).sorted() }
        }
        before = nil
    }
    func recover(_ snapshot: LeafCanvasSnapshot) { scope = snapshot.scope; restore(snapshot) }
    /// PencilKit reconciles ink before a grouped conversion's text callback arrives. Updating
    /// those native IDs must keep the prepared before-state for the remaining object kinds.
    func reconcileNative(_ snapshot: LeafCanvasSnapshot) {
        // The same page with PencilKit's identities put back: still the page last captured.
        let same = lastCapture.map { $0.version == currentVersion } ?? false
        replace(snapshot.elements, kinds: snapshot.kinds)
        if same, let drawing = lastCapture?.drawing { lastCapture = (drawing, currentVersion) }
    }
    func endTransition() { before = nil }
    /// `drawing`: the page these elements were saved from, when known.
    func saved(_ elements: [WritingElement], drawing: DrawingData? = nil) {
        for (old, new) in zip(current, elements) where old.id != new.id && old.kind == new.kind && old.body == new.body { aliases[old.id] = new.id }
        // The page as saved is the page last captured, its elements as kept (lane study-board-zones): the next
        // capture with only new strokes after it still matches just those.
        let same = drawing != nil && lastCapture.map { $0.version == currentVersion && $0.drawing == drawing } ?? false
            && Self.kindCounts(elements) == Self.kindCounts(current)
        if same { current = elements } else { replace(elements, kinds: Self.kinds) }
        before = nil
        if same, let drawing = lastCapture?.drawing { lastCapture = (drawing, currentVersion) }
        ownedRemovals.formUnion(pendingRemovals); pendingRemovals = []
    }
    func rebase(_ elements: [WritingElement]) {
        let old = current
        let priorAliases = aliases
        var roots: [String: String] = [:]
        for (a, b) in zip(old, elements) where a.kind == b.kind && a.body == b.body { aliases[a.id] = b.id }
        for (a, b) in zip(old, elements) where a.kind == b.kind && a.body == b.body { roots[a.id] = b.id }
        rebased[scope] = (replacements, roots, priorAliases)
        scope = UUID().uuidString.lowercased(); ownedRemovals = []; pendingRemovals = []
        replacements = [:]; replace(elements, kinds: Self.kinds); before = nil
    }
}
