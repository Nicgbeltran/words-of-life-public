import Foundation
import SwiftData

// Named pen sets and study arrangements, on every device (the newcomer walkthrough's ideas 51 and
// 52). The drawing box's pens and the reader's panels are this device's settings, and should stay
// so: the iPad's pens aren't the Mac's mouse pens, and the Mac's wide layout doesn't fit an iPad.
// What was missing was something made on purpose to use again anywhere: "Sermon pens", or "Romans
// with Moo and Calvin". Those are study records, synced, chosen by name:
//
// - **A pen set** (`PenSet`) keeps the pen's (the ball pen's; the fountain pen's are kept unread), highlighter's colours and
//   thicknesses, and the eraser's sizes. Choosing one on a device puts those presets in its pens;
//   the tool in hand, the paper and pressure stay the device's own.
// - **A study arrangement** (`StudyArrangement`) keeps what's beside the text (the commentaries or
//   books in its columns, whether it's open and follows the reading), the translation under each
//   verse, the Greek and Hebrew under the text, and the books open in the reader's tabs. Choosing
//   one opens those; each device lays them out for its own screen (widths, heights, text size stay
//   its own).
// - Names are unique ignoring case (saving a name again replaces that set's contents), as saved
//   filters are. Removing one only tombstones it (`deletedAt`), restorable, as notebooks are.
//   Claude makes and changes them through ClaudeOps (`penSet`, `arrangement`, `open` with an
//   arrangement); they're in the archive's `study_setups`.

@Model
final class PenSet {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// PenSet.Pens as JSON.
    var pensJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), name: String, pens: Pens) {
        self.uid = uid
        self.name = name
        self.pensJSON = Self.json(pens)
    }

    /// The presets a set holds: each tool's colours and thicknesses (and which is chosen), and the
    /// eraser's sizes.
    struct Pens: Codable, Equatable {
        var pen: DrawingTools.Presets
        var ball: DrawingTools.Presets
        var marker: DrawingTools.Presets
        var eraserSizes: [Double]
        /// The brush pen's and the pencil's (2026-10-08); a set made before them has none, and
        /// choosing it leaves this device's as they are.
        var brush: DrawingTools.Presets? = nil
        var pencil: DrawingTools.Presets? = nil
    }

    var pens: Pens? {
        (try? JSONDecoder().decode(Pens.self, from: Data(pensJSON.utf8))).map(Self.cleaned)
    }

    static func json(_ pens: Pens) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(pens)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Within each tool's limits, as DrawingTools reads its own (a set from elsewhere is trusted no more).
    static func cleaned(_ pens: Pens) -> Pens {
        var tools = DrawingTools()
        tools.use(pens)
        var clean = tools.pens
        // A set from before the brush and pencil leaves this device's as they are.
        if pens.brush == nil { clean.brush = nil }
        if pens.pencil == nil { clean.pencil = nil }
        return clean
    }
}

extension DrawingTools {
    /// This device's pens as a set.
    var pens: PenSet.Pens { PenSet.Pens(pen: pen, ball: ball, marker: marker, eraserSizes: eraser.sizes, brush: brush, pencil: pencil) }

    /// Puts a set's presets in the pens. The tool in hand, the paper and the rest stay as they are.
    mutating func use(_ set: PenSet.Pens) {
        func clean(_ p: Presets, _ fallback: Presets, _ range: ClosedRange<Double>, styled: Bool = true) -> Presets {
            var p = p
            p.colors = Array(p.colors.filter(DrawingFormat.isColor).prefix(Self.maxColors))
            if p.colors.isEmpty { p.colors = fallback.colors }
            p.sizes = (3...5).contains(p.sizes.count) && p.sizes.allSatisfy(\.isFinite)
                ? p.sizes.map { DrawingFormat.round1(min(range.upperBound, max(range.lowerBound, $0))) } : fallback.sizes
            p.color = min(max(0, p.color), p.colors.count - 1)
            p.size = min(max(0, p.size), p.sizes.count - 1)
            if !styled || p.styles.count != p.sizes.count { p.styles = Array(repeating: .solid, count: p.sizes.count) }
            return p
        }
        pen = clean(set.pen, Self.defaultPen, Self.penRange)
        ball = clean(set.ball, Self.defaultBall, Self.ballRange).widened(Self.finerBall)
        marker = clean(set.marker, Self.defaultMarker, Self.markerRange, styled: false)
        if let brush = set.brush { self.brush = clean(brush, Self.defaultBrush, Self.penRange).widened(Self.finerBrush) }
        if let pencil = set.pencil { self.pencil = clean(pencil, Self.defaultPencil, Self.pencilRange, styled: false).widened(Self.finerPencil) }
        if set.eraserSizes.count == 3, set.eraserSizes.allSatisfy(\.isFinite) {
            eraser.sizes = set.eraserSizes.map { min(Self.eraserRange.upperBound, max(Self.eraserRange.lowerBound, $0)) }
        }
    }
}

@Model
final class StudyArrangement {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// StudyArrangement.Setup as JSON.
    var setupJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), name: String, setup: Setup) {
        self.uid = uid
        self.name = name
        self.setupJSON = Self.json(setup)
    }

    /// What's open for study: the columns beside the text (commentary IDs, or books as "book:…"
    /// resources), open or not and following the reading, the translation under each verse ("" for
    /// NASB95 only), the Greek and Hebrew under the text, and the books in the reader's tabs, and the
    /// Bible on the page ("" for NASB95; BibleSwitcher.swift).
    ///
    /// Since the tabs beside the text (2026-10-16, docs/lanes/beside-tabs.md) it keeps the layout
    /// too, so a saved one comes back as it was: every tab beside the text, which are linked, how
    /// wide (as shares of the room each device offers, so a window or another screen of any size
    /// takes it without measuring anything), and whether it sits below the text. Every new field is
    /// optional and left out when nil: a setup from before reads as it did (`beside` the columns
    /// showing, `follow` their one link), and an older build reads a new one's `beside` and `follow`.
    struct Setup: Codable, Equatable {
        var beside: [String] = []
        var besideOpen = false
        var follow = true
        var parallel = ""
        /// The Greek and Hebrew: off, in their order under each verse, or under each English word
        /// (Interlinear.swift).
        var interlinearMode = InterlinearMode.off
        var books: [String] = []
        var bible = ""
        /// Every tab beside the text, in the strip's order (`beside` are those showing); nil in a
        /// setup from before tabs.
        var tabs: [String]? = nil
        /// The tabs that stay where they are (unlinked).
        var unlinked: [String]? = nil
        /// The column's share of the reader's width beside the text, the first of two's share of the
        /// column, and its share of the reader's height below the text (nil: the usual).
        var share: Double? = nil
        var split: Double? = nil
        var heightShare: Double? = nil
        /// One tab below the text whatever the room.
        var below: Bool? = nil
        /// Kept by itself when the app last closed on a device (`StudyActions.keepClosedLayout`):
        /// not one he named, and not in the named list.
        var closed: Closed? = nil
        /// The window's tiles (decision 118): which tile holds which tab, side by side or stacked.
        /// Left out when nil, so an older build reads the rest as before (and drops it on saving).
        var tiles: Tiles? = nil

        /// Which device closed on this layout, and when.
        struct Closed: Codable, Equatable {
            var device: String
            var deviceID: String
            var at: Date

            /// "The iPad, 16 Oct 2026 at 21:41", "The author's MacBook Pro, …".
            var label: String {
                let who = Device.phrase(device)
                return who.prefix(1).uppercased() + who.dropFirst() + ", " + at.formatted(date: .abbreviated, time: .shortened)
            }
        }

        /// The Greek and Hebrew shown at all (on: original order, unless English order is chosen).
        var interlinear: Bool {
            get { interlinearMode != .off }
            set { interlinearMode = newValue ? (interlinearMode == .off ? .original : interlinearMode) : .off }
        }

        private enum CodingKeys: String, CodingKey {
            case beside, besideOpen, follow, parallel, interlinear, interlinearMode, books, bible
            case tabs, unlinked, share, split, heightShare, below, closed, tiles
        }

        init(beside: [String] = [], besideOpen: Bool = false, follow: Bool = true, parallel: String = "", interlinear: Bool = false,
             interlinearMode: InterlinearMode? = nil, books: [String] = [], bible: String = "", tabs: [String]? = nil,
             unlinked: [String]? = nil, share: Double? = nil, split: Double? = nil, heightShare: Double? = nil, below: Bool? = nil,
             closed: Closed? = nil, tiles: Tiles? = nil) {
            self.beside = beside
            self.besideOpen = besideOpen
            self.follow = follow
            self.parallel = parallel
            self.interlinearMode = interlinearMode ?? (interlinear ? .original : .off)
            self.books = books
            self.bible = bible
            self.tabs = tabs
            self.unlinked = unlinked
            self.share = share
            self.split = split
            self.heightShare = heightShare
            self.below = below
            self.closed = closed
            self.tiles = tiles
        }

        /// Reads what it can (a setup from a newer or older build still opens). Before English
        /// order, `interlinear` was a switch: on is original order.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            beside = Array(((try? c.decode([String].self, forKey: .beside)) ?? []).filter { !$0.isEmpty }.prefix(2))
            besideOpen = (try? c.decode(Bool.self, forKey: .besideOpen)) ?? false
            follow = (try? c.decode(Bool.self, forKey: .follow)) ?? true
            parallel = (try? c.decode(String.self, forKey: .parallel)) ?? ""
            let on = (try? c.decode(Bool.self, forKey: .interlinear)) ?? false
            interlinearMode = (try? c.decode(InterlinearMode.self, forKey: .interlinearMode)) ?? (on ? .original : .off)
            books = Array(((try? c.decode([String].self, forKey: .books)) ?? []).filter { $0.contains(":") }.prefix(12))
            bible = (try? c.decode(String.self, forKey: .bible)) ?? ""
            tabs = (try? c.decode([String].self, forKey: .tabs)).map { list in
                var seen = Set<String>()
                return Array(list.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(BesideTabs.most))
            }
            unlinked = (try? c.decode([String].self, forKey: .unlinked)).map { $0.filter { !$0.isEmpty } }
            share = (try? c.decode(Double.self, forKey: .share)).flatMap(ReaderLayout.cleanShare)
            split = (try? c.decode(Double.self, forKey: .split)).flatMap(ReaderLayout.cleanShare)
            heightShare = (try? c.decode(Double.self, forKey: .heightShare)).flatMap(ReaderLayout.cleanShare)
            below = try? c.decode(Bool.self, forKey: .below)
            closed = try? c.decode(Closed.self, forKey: .closed)
            tiles = (try? c.decode(Tiles.self, forKey: .tiles)).flatMap { $0.allTabs.isEmpty ? nil : $0 }
        }

        /// `interlinear` as before (an older build on another device reads English order as the
        /// Greek on), and `interlinearMode` only for English order, so other setups' JSON is as it was.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(beside, forKey: .beside)
            try c.encode(besideOpen, forKey: .besideOpen)
            try c.encode(follow, forKey: .follow)
            try c.encode(parallel, forKey: .parallel)
            try c.encode(interlinear, forKey: .interlinear)
            if interlinearMode == .english { try c.encode(interlinearMode, forKey: .interlinearMode) }
            try c.encode(books, forKey: .books)
            try c.encode(bible, forKey: .bible)
            // The layout beside the text (tabs, links, sizes), left out when nil like the rest of
            // a setup from before tabs, so its JSON is as it was.
            try c.encodeIfPresent(tabs, forKey: .tabs)
            try c.encodeIfPresent(unlinked, forKey: .unlinked)
            try c.encodeIfPresent(share, forKey: .share)
            try c.encodeIfPresent(split, forKey: .split)
            try c.encodeIfPresent(heightShare, forKey: .heightShare)
            try c.encodeIfPresent(below, forKey: .below)
            try c.encodeIfPresent(closed, forKey: .closed)
            try c.encodeIfPresent(tiles, forKey: .tiles)
        }


        /// The tabs as the window shows them: the tabs kept, else (a setup from before tabs) the
        /// columns showing, every one following the reading as its one switch said.
        var besideTabs: BesideTabs {
            // A book named by its resource ("book:institutes") is its column beside the text.
            let column = BesideTabs.column(for:)
            return BesideTabs.restored(tabs: tabs?.map(column), shown: beside.map(column),
                                       unlinked: tabs == nil ? nil : (unlinked ?? []).map(column), active: 0, follow: follow)
        }

        /// The same study opened the same way, whatever the sizes or when it was kept (the layouts
        /// menu's check mark: a divider dragged since doesn't make it another layout).
        func sameStudy(as other: Setup) -> Bool {
            var a = self, b = other
            for s in [\Setup.share, \Setup.split, \Setup.heightShare] { a[keyPath: s] = nil; b[keyPath: s] = nil }
            a.closed = nil
            b.closed = nil
            // The tiles by what they hold and how they're arranged, not their sizes (each device's).
            guard a.tiles?.signature == b.tiles?.signature else { return false }
            a.tiles = nil
            b.tiles = nil
            if a.tabs == nil || b.tabs == nil { a.tabs = nil; b.tabs = nil; a.unlinked = nil; b.unlinked = nil }
            if a.below != true { a.below = nil }
            if b.below != true { b.below = nil }
            return a == b
        }

        /// "Matthew Henry and Calvin beside the text · 2 more tabs · ESV under each verse · 2 books".
        func summary(name: (String) -> String) -> String {
            var parts: [String] = []
            // Its tiles first (lane tabs-fixes, walk TILES-13: two tiles of nine tabs read "The text
            // alone").
            if let tiles, tiles.tiles.count > 1 || tiles.allTabs.count > 1 {
                let count = tiles.tiles.count, tabs = tiles.allTabs.count
                parts.append((count == 1 ? "1 tile" : "\(count) tiles") + ", " + (tabs == 1 ? "1 tab" : "\(tabs) tabs"))
            }
            if !bible.isEmpty { parts.append("\(bible) on the page") }
            if besideOpen, !beside.isEmpty {
                parts.append(beside.map(name).joined(separator: " and ") + (below == true ? " below the text" : " beside the text"))
            }
            let waiting = (tabs ?? []).filter { !beside.contains($0) }.count
            if waiting > 0 { parts.append(waiting == 1 ? "1 more tab" : "\(waiting) more tabs") }
            if !parallel.isEmpty { parts.append("\(parallel) under each verse") }
            if interlinearMode == .english { parts.append("Greek and Hebrew under each English word") }
            else if interlinear { parts.append("Greek and Hebrew under the text") }
            if !books.isEmpty { parts.append(books.count == 1 ? "1 book open" : "\(books.count) books open") }
            return parts.isEmpty ? "The text alone" : parts.joined(separator: " · ")
        }
    }

    private static let setupCacheLock = NSLock()
    nonisolated(unsafe) private static var setupCache: [String: Setup] = [:]

    var setup: Setup {
        Self.setupCacheLock.lock()
        if let hit = Self.setupCache[setupJSON] {
            Self.setupCacheLock.unlock()
            return hit
        }
        Self.setupCacheLock.unlock()
        let decoded = (try? JSONDecoder().decode(Setup.self, from: Data(setupJSON.utf8))) ?? Setup()
        Self.setupCacheLock.lock()
        if Self.setupCache.count > 256 { Self.setupCache.removeAll() }
        Self.setupCache[setupJSON] = decoded
        Self.setupCacheLock.unlock()
        return decoded
    }

    static func json(_ setup: Setup) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(setup)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

extension StudyActions {
    // MARK: Pen sets

    func penSets(inTrash: Bool = false) -> [PenSet] {
        fetch(PenSet.self).filter { ($0.deletedAt != nil) == inTrash }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func penSet(named name: String) -> PenSet? {
        let wanted = Self.nameKey(name)
        return fetch(PenSet.self).filter { $0.deletedAt == nil && Self.nameKey($0.name) == wanted }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Saves the pens under a name; the same name (ignoring case) replaces that set's pens.
    @discardableResult
    func savePenSet(_ pens: PenSet.Pens, named value: String) throws -> PenSet {
        try requireHistoryNow()

        let name = try Self.setupName(value, label: "Pen set")
        let clean = PenSet.cleaned(pens)
        if let same = penSet(named: name) {
            // Its own name stays (saving as "sermon pens" changes the pens of "Sermon pens").
            same.pensJSON = PenSet.json(clean)
            same.updatedAt = .now
            log("pens-saved", same.uid, name)
            try context.save()
            return same
        }
        let set = PenSet(name: name, pens: clean)
        context.insert(set)
        log("pens-saved", set.uid, name)
        try context.save()
        return set
    }

    func rename(_ set: PenSet, to value: String) throws {
        try requireHistoryNow()

        let name = try Self.setupName(value, label: "Pen set")
        if let other = penSet(named: name), other !== set { throw Problem.message("There’s already a pen set called “\(other.name)”") }
        set.name = name
        set.updatedAt = .now
        log("pens-renamed", set.uid, name)
        try context.save()
    }

    /// Removing only tombstones it; restoring brings it back (unless its name is taken meanwhile).
    func trash(_ set: PenSet, restore: Bool = false) throws {
        try requireHistoryNow()

        if restore, let other = penSet(named: set.name), other !== set { throw Problem.message("There’s already a pen set called “\(other.name)”") }
        set.deletedAt = restore ? nil : .now
        set.updatedAt = .now
        log(restore ? "pens-restored" : "pens-removed", set.uid, set.name)
        try context.save()
    }

    // MARK: Study arrangements

    /// The arrangements he named (the layouts each device keeps as it closes aren't among them).
    func arrangements(inTrash: Bool = false) -> [StudyArrangement] {
        fetch(StudyArrangement.self).filter { ($0.deletedAt != nil) == inTrash && $0.setup.closed == nil }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func arrangement(named name: String) -> StudyArrangement? {
        let wanted = Self.nameKey(name)
        return fetch(StudyArrangement.self).filter { $0.deletedAt == nil && $0.setup.closed == nil && Self.nameKey($0.name) == wanted }
            .max { $0.updatedAt < $1.updatedAt }
    }

    // MARK: The layout each device closed on (Logos's "Application Closed" layouts)

    /// How many each device keeps: its newest five.
    static let closedLayoutsKept = 5

    /// The layouts the devices closed on, the newest first (this device's, or every device's).
    func closedLayouts(device: String? = nil) -> [StudyArrangement] {
        fetch(StudyArrangement.self)
            .compactMap { a in a.setup.closed.map { (a, $0) } }
            .filter { a, closed in a.deletedAt == nil && (device == nil || closed.deviceID == device) }
            .sorted { $0.1.at > $1.1.at }
            .map(\.0)
    }

    /// Keeps the layout this device is closing on, as one of its newest five: the same records
    /// written over in turn (`closed-<device>-<n>`), so a device never has more than five and
    /// nothing is deleted. The same layout as the newest kept writes nothing (going to the
    /// background again and again sends nothing to iCloud). Nil when nothing was written.
    @discardableResult
    func keepClosedLayout(_ setup: StudyArrangement.Setup, device: String, deviceID: String, at: Date = .now) throws -> StudyArrangement? {
        try requireHistoryNow()

        var kept = setup
        kept.closed = nil
        let mine = closedLayouts(device: deviceID)
        if let newest = mine.first {
            var was = newest.setup
            was.closed = nil
            // The same study, whatever its sizes (each device's, as the tiles' shares are): no new
            // record (decision 118; Codex, plan round 1).
            if was.sameStudy(as: kept) { return nil }
        }
        kept.closed = .init(device: device, deviceID: deviceID, at: at)
        let name = String("\(device), \(at.formatted(date: .abbreviated, time: .shortened))".prefix(60))
        let all = fetch(StudyArrangement.self).filter { $0.uid.hasPrefix("closed-\(deviceID)-") }
        let free = (0..<Self.closedLayoutsKept).map { "closed-\(deviceID)-\($0)" }.first { uid in !all.contains { $0.uid == uid } }
        let record: StudyArrangement
        if let free {
            record = StudyArrangement(uid: free, name: name, setup: kept)
            context.insert(record)
        } else {
            // The oldest of the five, written over.
            guard let oldest = all.min(by: { ($0.setup.closed?.at ?? .distantPast) < ($1.setup.closed?.at ?? .distantPast) }) else { return nil }
            record = oldest
            record.name = name
            record.setupJSON = StudyArrangement.json(kept)
            record.deletedAt = nil
        }
        record.updatedAt = at
        try context.save()
        return record
    }

    @discardableResult
    func saveArrangement(_ setup: StudyArrangement.Setup, named value: String) throws -> StudyArrangement {
        try requireHistoryNow()

        let name = try Self.setupName(value, label: "Layout")
        if let same = arrangement(named: name) {
            same.setupJSON = StudyArrangement.json(setup)
            same.updatedAt = .now
            log("arrangement-saved", same.uid, name)
            try context.save()
            return same
        }
        let arrangement = StudyArrangement(name: name, setup: setup)
        context.insert(arrangement)
        log("arrangement-saved", arrangement.uid, name)
        try context.save()
        return arrangement
    }

    func rename(_ arrangement: StudyArrangement, to value: String) throws {
        try requireHistoryNow()

        let name = try Self.setupName(value, label: "Layout")
        if let other = self.arrangement(named: name), other !== arrangement { throw Problem.message("There’s already a layout called “\(other.name)”") }
        arrangement.name = name
        arrangement.updatedAt = .now
        log("arrangement-renamed", arrangement.uid, name)
        try context.save()
    }

    func trash(_ arrangement: StudyArrangement, restore: Bool = false) throws {
        try requireHistoryNow()

        if restore, let other = self.arrangement(named: arrangement.name), other !== arrangement {
            throw Problem.message("There’s already a layout called “\(other.name)”")
        }
        arrangement.deletedAt = restore ? nil : .now
        arrangement.updatedAt = .now
        log(restore ? "arrangement-restored" : "arrangement-removed", arrangement.uid, arrangement.name)
        try context.save()
    }

    static func nameKey(_ name: String) -> String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }

    static func setupName(_ value: String, label: String) throws -> String {
        let name = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...60).contains(name.count) else { throw Problem.message("\(label) names must be between 1 and 60 characters") }
        return name
    }
}

/// The archive's `study_setups` (StudyExport, WebImport): pen sets and arrangements, removed ones
/// too (with `deleted_at`), each with its contents as JSON.
@MainActor
enum StudySetups {
    static func exportRows(pens: [PenSet], arrangements: [StudyArrangement]) -> [String: Any] {
        [
            "version": 1,
            "pen_sets": pens.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
                ["id": $0.uid, "name": $0.name, "pens": $0.pensJSON, "created_at": StudyExport.iso($0.createdAt),
                 "updated_at": StudyExport.iso($0.updatedAt), "deleted_at": StudyExport.iso($0.deletedAt)] as [String: Any]
            },
            "arrangements": arrangements.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map {
                ["id": $0.uid, "name": $0.name, "setup": $0.setupJSON, "created_at": StudyExport.iso($0.createdAt),
                 "updated_at": StudyExport.iso($0.updatedAt), "deleted_at": StudyExport.iso($0.deletedAt)] as [String: Any]
            },
        ]
    }

    /// Brings in by ID what isn't here; a set whose pens can't be read is left out.
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        var added = 0
        var have = Set(try context.fetch(FetchDescriptor<PenSet>()).map(\.uid))
        for row in section["pen_sets"] as? [[String: Any]] ?? [] {
            guard let uid = row["id"] as? String, !have.contains(uid), let name = row["name"] as? String, !name.isEmpty,
                  let json = row["pens"] as? String, let pens = try? JSONDecoder().decode(PenSet.Pens.self, from: Data(json.utf8)) else { continue }
            let set = PenSet(uid: uid, name: name, pens: PenSet.cleaned(pens))
            set.createdAt = WebImport.date(row["created_at"]) ?? .now
            set.updatedAt = WebImport.date(row["updated_at"]) ?? set.createdAt
            set.deletedAt = WebImport.date(row["deleted_at"])
            context.insert(set)
            have.insert(uid)
            added += 1
        }
        have = Set(try context.fetch(FetchDescriptor<StudyArrangement>()).map(\.uid))
        for row in section["arrangements"] as? [[String: Any]] ?? [] {
            guard let uid = row["id"] as? String, !have.contains(uid), let name = row["name"] as? String, !name.isEmpty,
                  let json = row["setup"] as? String, let setup = try? JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(json.utf8)) else { continue }
            let arrangement = StudyArrangement(uid: uid, name: name, setup: setup)
            arrangement.createdAt = WebImport.date(row["created_at"]) ?? .now
            arrangement.updatedAt = WebImport.date(row["updated_at"]) ?? arrangement.createdAt
            arrangement.deletedAt = WebImport.date(row["deleted_at"])
            context.insert(arrangement)
            have.insert(uid)
            added += 1
        }
        return added
    }
}

/// Claude's ops for pen sets and study arrangements (docs/claude-ops.md): `penSet` and
/// `arrangement` make one by name, or change it (the same name again), `rename` it, or `remove`
/// (tombstone) and `restore` it. Nothing is deleted for good.
extension ClaudeOps {
    typealias StepMaker = (String, @escaping () throws -> Outcome) -> Step

    private func text(_ op: [String: Any], _ key: String) -> String? {
        guard let value = op[key], !(value is NSNull) else { return nil }
        let t = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// One tool's presets from `{"colors": […], "sizes": [three numbers], "color": n, "size": n}`.
    private func presets(_ value: Any?, tool: String, fallback: DrawingTools.Presets) throws -> DrawingTools.Presets {
        guard let value, !(value is NSNull) else { return fallback }
        guard let row = value as? [String: Any] else { throw Problem.message("“\(tool)” is {\"colors\": […], \"sizes\": [three numbers]}") }
        var p = fallback
        if let colors = row["colors"] {
            guard let list = colors as? [String], !list.isEmpty, list.count <= DrawingTools.maxColors, list.allSatisfy(DrawingFormat.isColor) else {
                throw Problem.message("“\(tool).colors”: 1 to \(DrawingTools.maxColors) colours, each a name (ink, blue, red, green, gold, purple) or #rrggbb")
            }
            p.colors = list
            p.color = min(p.color, list.count - 1)
        }
        if let sizes = row["sizes"] {
            guard let list = (sizes as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), (3...5).contains(list.count) else {
                throw Problem.message("“\(tool).sizes”: three to five thicknesses")
            }
            p.sizes = list
        }
        if let n = row["color"] as? Int { p.color = min(max(0, n), p.colors.count - 1) }
        if let n = row["size"] as? Int { p.size = min(max(0, n), p.sizes.count - 1) }
        // Each thickness preset's line style (the pens and the brush).
        if let styles = row["styles"] {
            let parsed = (styles as? [String])?.compactMap(DrawingTools.LineStyle.init(rawValue:)) ?? []
            // Three and no `sizes`: a pen's three thickest presets, the ones it had before the finer two.
            let thickest = row["sizes"] == nil && parsed.count == 3 && p.sizes.count > 3
            guard parsed.count == p.sizes.count || thickest, (styles as? [String])?.count == parsed.count else {
                throw Problem.message("“\(tool).styles”: one each of solid, dashed or dotted")
            }
            p.styles = thickest ? Array(repeating: .solid, count: p.sizes.count - 3) + parsed : parsed
        }
        return p
    }

    func penSetStep(_ op: [String: Any], plan: Plan, step: StepMaker, skip: (String) -> Step,
                    did: @escaping (String, [String: String]) -> Outcome) throws -> Step {
        guard let name = text(op, "name") else { throw Problem.message("Give the pen set’s name (“name”)") }
        let existing = actions.penSet(named: name) ?? (op["restore"] as? Bool == true ? actions.penSets(inTrash: true).first { StudyActions.nameKey($0.name) == StudyActions.nameKey(name) } : nil)
        if op["remove"] as? Bool == true {
            guard let set = actions.penSet(named: name) else { return skip("No pen set “\(name)” (or it’s removed already)") }
            return step("Remove the pen set “\(set.name)”") { try actions.trash(set); return did("Removed the pen set “\(set.name)” (restorable)", ["penSet": set.uid]) }
        }
        if op["restore"] as? Bool == true {
            guard let set = existing else { throw Problem.message("No pen set “\(name)”") }
            if set.deletedAt == nil { return skip("The pen set “\(set.name)” isn’t removed") }
            return step("Restore the pen set “\(set.name)”") { try actions.trash(set, restore: true); return did("Restored the pen set “\(set.name)”", ["penSet": set.uid]) }
        }
        if let rename = text(op, "rename") {
            guard let set = existing else { throw Problem.message("No pen set “\(name)” to rename") }
            if set.name == rename { return skip("The pen set is called “\(rename)” already") }
            if let other = actions.penSet(named: rename), other !== set { throw Problem.message("There’s already a pen set called “\(other.name)”") }
            _ = try StudyActions.setupName(rename, label: "Pen set")
            return step("Rename the pen set “\(set.name)” to “\(rename)”") { try actions.rename(set, to: rename); return did("Renamed the pen set to “\(rename)”", ["penSet": set.uid]) }
        }
        _ = try StudyActions.setupName(name, label: "Pen set")
        // A new set has the default pens, and the brush and pencil only when given.
        let base = existing?.pens ?? { var p = DrawingTools().pens; p.brush = nil; p.pencil = nil; return p }()
        let eraser: [Double]
        if let value = op["eraser"], !(value is NSNull) {
            guard let list = (value as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), list.count == 3 else {
                throw Problem.message("“eraser”: three sizes")
            }
            eraser = list
        } else {
            eraser = base.eraserSizes
        }
        // The brush and pencil (2026-10-08): given, or the set's own (none in a set from before them).
        func optional(_ key: String, _ own: DrawingTools.Presets?, _ fallback: DrawingTools.Presets) throws -> DrawingTools.Presets? {
            guard let value = op[key], !(value is NSNull) else { return own }
            return try presets(value, tool: key, fallback: own ?? fallback)
        }
        let pens = PenSet.cleaned(PenSet.Pens(pen: try presets(op["pen"], tool: "pen", fallback: base.pen),
                                              ball: try presets(op["ball"], tool: "ball", fallback: base.ball),
                                              marker: try presets(op["marker"], tool: "marker", fallback: base.marker), eraserSizes: eraser,
                                              brush: try optional("brush", base.brush, DrawingTools.defaultBrush),
                                              pencil: try optional("pencil", base.pencil, DrawingTools.defaultPencil)))
        if let existing, existing.pens == pens { return skip("The pen set “\(existing.name)” has these pens already") }
        return step((existing == nil ? "Make" : "Change") + " the pen set “\(name)”") {
            let saved = try actions.savePenSet(pens, named: name)
            return did((existing == nil ? "Made" : "Changed") + " the pen set “\(saved.name)”", ["penSet": saved.uid])
        }
    }

    func arrangementStep(_ op: [String: Any], plan: Plan, step: StepMaker, skip: (String) -> Step,
                         did: @escaping (String, [String: String]) -> Outcome) throws -> Step {
        guard let name = text(op, "name") else { throw Problem.message("Give the arrangement’s name (“name”)") }
        let wanted = StudyActions.nameKey(name)
        let removed = actions.arrangements(inTrash: true).first { StudyActions.nameKey($0.name) == wanted }
        let existing = actions.arrangement(named: name)
        if op["remove"] as? Bool == true {
            guard let a = existing else { return skip("No arrangement “\(name)” (or it’s removed already)") }
            return step("Remove the arrangement “\(a.name)”") { try actions.trash(a); return did("Removed the arrangement “\(a.name)” (restorable)", ["arrangement": a.uid]) }
        }
        if op["restore"] as? Bool == true {
            guard existing == nil else { return skip("The arrangement “\(name)” isn’t removed") }
            guard let a = removed else { throw Problem.message("No arrangement “\(name)”") }
            plan.arrangements.insert(wanted)
            return step("Restore the arrangement “\(a.name)”") { try actions.trash(a, restore: true); return did("Restored the arrangement “\(a.name)”", ["arrangement": a.uid]) }
        }
        if let rename = text(op, "rename") {
            guard let a = existing else { throw Problem.message("No arrangement “\(name)” to rename") }
            if a.name == rename { return skip("The arrangement is called “\(rename)” already") }
            if let other = actions.arrangement(named: rename), other !== a { throw Problem.message("There’s already a layout called “\(other.name)”") }
            _ = try StudyActions.setupName(rename, label: "Arrangement")
            plan.arrangements.insert(StudyActions.nameKey(rename))
            return step("Rename the arrangement “\(a.name)” to “\(rename)”") { try actions.rename(a, to: rename); return did("Renamed the arrangement to “\(rename)”", ["arrangement": a.uid]) }
        }
        _ = try StudyActions.setupName(name, label: "Arrangement")
        var setup = existing?.setup ?? StudyArrangement.Setup()
        let known = Set(model.allColumnSources(book: model.location.book, chapter: model.location.chapter).map(\.id))
        func checked(_ id: String) throws -> String {
            if let book = Reading.BookID(resource: id) {
                guard model.shelf.info(book) != nil else { throw Problem.message("“\(id)” isn’t a book here") }
                return id
            }
            guard known.isEmpty || known.contains(id) || id == EveryWork.columnID || id == VerseByVerse.columnID else {
                throw Problem.message("“\(id)” isn’t a commentary here (an ID, as matthew-henry, every-work, verse-by-verse, or a book as book:…)")
            }
            return id
        }
        // Beside the text a book is its column, "book:<resource>" (BesideTabs.column(for:)).
        func column(_ id: String) throws -> String {
            if let book = BesideTabs.book(id) { return BesideTabs.column(for: try checked(book.resource)) }
            return BesideTabs.column(for: try checked(id))
        }
        func list(_ key: String) -> [String]? {
            guard let value = op[key], !(value is NSNull) else { return nil }
            return ((value as? [Any]) ?? [value]).map { "\($0)".trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if let list = list("beside") {
            guard list.count <= 2 else { throw Problem.message("“beside”: one or two columns (“tabs” for more open)") }
            setup.beside = try list.map(column)
            if op["open"] == nil { setup.besideOpen = !list.isEmpty }
            // The tabs beside the text keep the ones showing (BesideTabs.swift).
            if let tabs = setup.tabs { setup.tabs = tabs + setup.beside.filter { !tabs.contains($0) } }
        }
        if let list = list("tabs") {
            // Every tab beside the text (those in `beside` show; else the first does).
            guard list.count <= BesideTabs.most else { throw Problem.message("“tabs”: up to \(BesideTabs.most)") }
            let tabs = try list.map(column)
            setup.tabs = tabs
            setup.beside = setup.beside.filter(tabs.contains)
            if setup.beside.isEmpty { setup.beside = Array(tabs.prefix(1)) }
            setup.unlinked = (setup.unlinked ?? []).filter(tabs.contains)
            if op["open"] == nil, op["beside"] == nil { setup.besideOpen = !tabs.isEmpty }
        }
        if let list = list("unlinked") {
            // The tabs that stay where they are; the others follow the reading.
            let ids = try list.map(column)
            let tabs = setup.tabs ?? setup.beside
            if let stray = ids.first(where: { !tabs.contains($0) }) { throw Problem.message("“unlinked”: “\(stray)” isn’t one of the tabs") }
            if setup.tabs == nil { setup.tabs = tabs }
            setup.unlinked = ids
            setup.follow = !setup.beside.contains(where: ids.contains)
        }
        if let below = op["below"] as? Bool { setup.below = below }
        if let open = op["open"] as? Bool { setup.besideOpen = open }
        if let follow = op["follow"] as? Bool {
            setup.follow = follow
            // Kept with tabs, the one switch is every showing column's link.
            if let tabs = setup.tabs {
                let showing = setup.beside.filter(AppModel.besideHasLink)
                setup.unlinked = follow ? (setup.unlinked ?? []).filter { !showing.contains($0) }
                    : Array(Set((setup.unlinked ?? []) + showing)).sorted { (tabs.firstIndex(of: $0) ?? 0) < (tabs.firstIndex(of: $1) ?? 0) }
            }
        }
        if let parallel = op["parallel"] as? String {
            let choices = Set(model.openLibrary.besideChoices().map(\.id))
            guard parallel.isEmpty || parallel == AppModel.studyBible || choices.isEmpty || choices.contains(parallel) else {
                throw Problem.message("“parallel”: a translation here (\(choices.sorted().joined(separator: ", "))), \"\(StudyBible.id)\" (under another Bible), or \"\" for none")
            }
            setup.parallel = parallel
        }
        if let interlinear = op["interlinear"] as? Bool {
            setup.interlinear = interlinear
        } else if let interlinear = op["interlinear"] as? String {
            // "off", "original" (under each verse) or "english" (under each English word).
            guard let mode = InterlinearMode(rawValue: interlinear.lowercased()) else {
                throw Problem.message("“interlinear”: true, false, \"off\", \"original\" or \"english\"")
            }
            setup.interlinearMode = mode
        }
        if let bible = op["bible"] as? String {
            // The Bible on the page: a translation here, or "" (or "NASB95") for NASB95.
            let choices = Set(model.openLibrary.readingChoices().map(\.id))
            let wanted = bible == AppModel.studyBible ? "" : bible
            guard wanted.isEmpty || choices.contains(wanted) else {
                throw Problem.message("“bible”: a translation here (\(choices.sorted().joined(separator: ", "))), or \"\(StudyBible.id)\"")
            }
            setup.bible = wanted
        }
        if let books = op["books"], !(books is NSNull) {
            let list = ((books as? [Any]) ?? [books]).map { "\($0)".trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            setup.books = try list.map { id in
                guard Reading.BookID(resource: id) != nil else { throw Problem.message("“books”: resources such as book:institutes") }
                return try checked(id)
            }
        }
        plan.arrangements.insert(wanted)
        if let existing, existing.setup == setup { return skip("The arrangement “\(existing.name)” holds this already") }
        let final = setup
        return step((existing == nil ? "Make" : "Change") + " the arrangement “\(name)”") {
            let saved = try actions.saveArrangement(final, named: name)
            return did((existing == nil ? "Made" : "Changed") + " the arrangement “\(saved.name)”", ["arrangement": saved.uid])
        }
    }
}

/// A name asked for before something is saved (a pen set, an arrangement): the views show it with
/// TextPrompt.
struct NamingRequest: Identifiable {
    let id = UUID()
    var title: String
    var detail = ""
    var initial = ""
    var done: (String) -> Void
}

extension AppModel {
    /// What this window has open for study, as an arrangement: the tabs beside the text, which are
    /// linked, and this device's sizes as shares of the room (BesideTabs.swift, ReaderLayout).
    var currentSetup: StudyArrangement.Setup {
        // On the Mac and the iPad the column's things are tabs: put away, a layout keeps what ⌥⌘C
        // would bring back (its stash) and any handwriting or outline open (Codex, E3 round 1).
        let column = Self.columnsAreTabs ? columnPayload : besideTabs
        let unlinked = Self.columnsAreTabs ? column.unlinked : besideUnlinked
        let shown = Self.columnsAreTabs ? column.shown : besideColumns
        let sizes = AppModel.viewDefaults
        func share(_ key: String) -> Double? { ReaderLayout.cleanShare(sizes.double(forKey: key)) }
        return StudyArrangement.Setup(beside: shown, besideOpen: besideOpen,
                                      // For an older build, which has one switch: every column following.
                                      follow: !shown.contains { unlinked.contains($0) },
                                      parallel: readerOptions.parallel, interlinearMode: readerOptions.interlinearMode,
                                      // The first Bible tab's Bible, never another tab's in front (which the
                                      // tiles carry as its tab; Codex, branch round 1).
                                      books: openBooks.map(\.tabID),
                                      bible: frontBibleTab == nil ? readerOptions.bible : firstBible == Self.studyBible ? "" : firstBible,
                                      tabs: column.ids, unlinked: unlinked,
                                      share: share(BesideKeys.share), split: share(BesideKeys.split),
                                      heightShare: share(BesideKeys.heightShare), below: besideBelow,
                                      tiles: Self.columnsAreTabs ? Self.withColumnPlaces(tiles) : tiles)
    }

    /// The column's things as a layout keeps them (Mac and iPad): those open as tabs, in the tiles'
    /// order (the order the layout's places take them back in), and while the commentaries are put
    /// away, what ⌥⌘C would bring back after them.
    var columnPayload: BesideTabs {
        let open = besideTabs
        guard !besideOpen else { return open }
        var stash = columnTabs
        stash.close(where: { open.contains($0) || BesideTabs.book($0) != nil })
        return BesideTabs(tabs: open.tabs + stash.tabs, shown: open.shown.isEmpty ? stash.shown : open.shown)
    }

    /// A layout's tiles with the column's tabs taken out (lane Every tab, E3, data safety 4): they
    /// stay in the layout's own fields (beside, tabs, unlinked), which every version reads and
    /// writes, and each leaves a place where it stood, `linked:<n>`, the n-th of the layout's tabs
    /// (in the tiles' order, as `tabs` lists them). So every tab comes back to its tile, its place in
    /// the strip and whether it was in front, beside his own tabs (Codex, E3 rounds 1 and 2). No second
    /// copy of a layout's commentaries. The tiles' active and reading tile are kept as they were.
    static func withColumnPlaces(_ tiles: Tiles) -> Tiles {
        var kept = tiles
        var place = 0
        for tab in tiles.allTabs where columnID(tab) != nil {
            place += 1
            kept.replace(tab, with: columnPlace(place))
        }
        kept.active = tiles.active
        kept.lastReading = tiles.lastReading
        return kept
    }

    static func columnPlace(_ n: Int) -> String { "linked:\(n)" }

    /// A place's order among the layout's tabs (1 first).
    static func columnPlaceNumber(_ tab: String) -> Int { Int(tab.dropFirst("linked:".count).prefix { $0.isNumber }) ?? 0 }

    static func isColumnPlace(_ tab: String) -> Bool { tab.hasPrefix("linked:") }

    /// Opens what an arrangement holds in this window. A layout kept with its tabs comes back as it
    /// was (its tabs, links and sizes, the tabs open here before closed); one from before tabs shows
    /// its columns and leaves the other tabs open.
    func use(_ arrangement: StudyArrangement) {
        let before = tiles.allTabs
        use(arrangement.setup)
        // A layout from before tiles sets no tiles, so keeps nothing to speak of.
        let kept = arrangement.setup.tiles.map { keptTabs(before: before, layout: $0) } ?? []
        // Where the tabs it doesn't hold went, as a starting point says it (lane tabs-fixes).
        message = (arrangement.setup.closed.map { "Arranged as when \(Device.phrase($0.device)) closed" } ?? "Arranged as “\(arrangement.name)”")
            + (Self.keptWords(kept.count, behind: keptHolder(kept)) ?? "")
    }

    /// The front tab's name of the tile the kept tabs went to.
    func keptHolder(_ kept: [String]) -> String? {
        kept.first.flatMap { tiles.tile(holding: $0)?.front }.flatMap(ReaderTab.init(id:)).map(title(of:))
    }

    func use(_ setup: StudyArrangement.Setup) {
        // The Mac and the iPad: the column's things are tabs, put where the layout's places are.
        if Self.columnsAreTabs { useWithColumnTabs(setup); return }
        if setup.tabs != nil {
            var tabs = setup.besideTabs
            // A book's link is its session's while it's open.
            for tab in tabs.tabs where tab.id.hasPrefix("book:") && setup.unlinked == nil { tabs.setLinked(tab.id, defaultLink(tab.id)) }
            for id in besideTabs.ids where !tabs.contains(id) { besideBooks[id] = nil }
            if tabs.isEmpty { tabs.show([Self.usualCommentary]) }
            besideTabs = tabs
            for tab in tabs.tabs { if let session = besideBooks[tab.id] { session.linked = tab.linked } }
            let sizes = AppModel.viewDefaults
            for (key, value) in [(BesideKeys.share, setup.share), (BesideKeys.split, setup.split), (BesideKeys.heightShare, setup.heightShare)] {
                sizes.set(value ?? 0, forKey: key)  // read by BesideViews' @AppStorage
            }
            besideBelow = setup.below ?? false
        } else {
            if !setup.beside.isEmpty { besideColumns = setup.beside.map(BesideTabs.column(for:)) }
            // One switch then: every column showing follows, or none does.
            for id in besideColumns where Self.besideHasLink(id) { setBesideLink(id, setup.follow) }
        }
        besideOpen = setup.besideOpen
        // The setup's Bible is its first Bible tab's: the first tab's page, so changing the Bible
        // doesn't rename another tab in front; the tiles bring the front one back (followBibleFront).
        if frontBibleTab != nil { frontBibleTab = nil }
        var options = readerOptions
        options.parallel = setup.parallel
        // English order needs NASB95's links too; without them, the words in their own order.
        options.interlinearMode = !reference.hasWords ? .off
            : setup.interlinearMode == .english && !reference.hasNasbLinks ? .original : setup.interlinearMode
        options.bible = setup.bible.isEmpty || openLibrary.readingChoices().contains(where: { $0.id == setup.bible }) ? setup.bible : ""
        readerOptions = options
        for resource in setup.books {
            if let page = SermonItems.page(resource) {
                // A sermon's own tab (lane sermon-items).
                if session(tab: resource) == nil, shelf.page(page) != nil { openSermonTab(page) }
            } else if let id = Reading.BookID(resource: resource), !openBooks.contains(where: { $0.tabID == id.resource }), shelf.info(id) != nil {
                openBook(id, placement: .reader)
            }
        }
        moveBesideBooksIntoTiles()
        if let saved = setup.tiles {
            applyTiles(saved)
        } else {
            if !setup.books.isEmpty { showBible() }
            followBibleFront()
        }
    }

    /// A layout on the Mac and the iPad (lane Every tab, E3): its tiles as kept, the column's things
    /// (its beside, tabs and unlinked fields) as tabs where its places stand (`linked:1` takes them
    /// all but the second showing, `linked:2` that one), or at the Bible's right when it has no
    /// places (a layout from before); a layout with the column put away opens none of them.
    private func useWithColumnTabs(_ setup: StudyArrangement.Setup) {
        var column: BesideTabs
        if setup.tabs != nil {
            column = setup.besideTabs
        } else {
            // From before tabs: its columns show, the tabs open here stay, its one switch their link.
            column = besideTabs
            let ids = setup.beside.map(BesideTabs.column(for:))
            column.show(ids, linked: { _ in setup.follow })
            for id in ids where Self.besideHasLink(id) { column.setLinked(id, setup.follow) }
        }
        // A book in the layout's column: a tile of its own (decision 118), at its place, with its link.
        for id in column.ids where BesideTabs.book(id) != nil {
            if let book = BesideTabs.book(id), shelf.info(book) != nil {
                openColumnBook(book, linked: column.tab(id)?.linked ?? defaultLink(id))
            }
            column.close(id)
        }
        // The column put away: its commentaries are what ⌥⌘C brings back; only his handwriting and
        // outlines show (Codex, E3 round 1).
        if !setup.besideOpen {
            var stash = column
            stash.close(where: { !Self.besideHasLink($0) })
            if !stash.isEmpty { columnTabs = stash }
            column.close(where: Self.besideHasLink)
        }
        // The iPhone's column sizes and its place below the text, kept as the layout has them.
        if setup.tabs != nil {
            let sizes = AppModel.viewDefaults
            for (key, value) in [(BesideKeys.share, setup.share), (BesideKeys.split, setup.split), (BesideKeys.heightShare, setup.heightShare)] {
                sizes.set(value ?? 0, forKey: key)
            }
            besideBelow = setup.below ?? false
        }
        if frontBibleTab != nil { frontBibleTab = nil }
        var options = readerOptions
        options.parallel = setup.parallel
        options.interlinearMode = !reference.hasWords ? .off
            : setup.interlinearMode == .english && !reference.hasNasbLinks ? .original : setup.interlinearMode
        options.bible = setup.bible.isEmpty || openLibrary.readingChoices().contains(where: { $0.id == setup.bible }) ? setup.bible : ""
        readerOptions = options
        for resource in setup.books {
            if let page = SermonItems.page(resource) {
                if session(tab: resource) == nil, shelf.page(page) != nil { openSermonTab(page) }
            } else if let id = Reading.BookID(resource: resource), !openBooks.contains(where: { $0.tabID == id.resource }), shelf.info(id) != nil {
                openBook(id, placement: .reader)
            }
        }
        if let saved = setup.tiles {
            applyTiles(saved)
        } else {
            // Before tiles: the column's tabs (and any of this window's) give way to the layout's.
            for id in columnTabIDs { tiles.close(TabPage.column(id).id) }
            if !setup.books.isEmpty { showBible() }
            followBibleFront()
        }
        let places = tiles.allTabs.filter(Self.isColumnPlace).sorted { Self.columnPlaceNumber($0) < Self.columnPlaceNumber($1) }
        if column.isEmpty {
            for place in places { tiles.close(place) }
        } else if places.isEmpty {
            placeColumns(column)
        } else {
            // Each place takes the layout's tab of its number, where it stood (in front only if it
            // was); any the layout holds past its places (an older app's) join the last one's tile.
            let active = tiles.active
            let ids = column.ids
            var lastTile: String?
            for place in places {
                let n = Self.columnPlaceNumber(place) - 1
                guard ids.indices.contains(n), !tiles.contains(TabPage.column(ids[n]).id) else { tiles.close(place); continue }
                lastTile = tiles.tile(holding: place)?.id
                tiles.replace(place, with: TabPage.column(ids[n]).id)
            }
            for id in ids where !tiles.contains(TabPage.column(id).id) {
                // In order, at the end of its strip, its front kept (Codex, E3 round 3).
                if let lastTile { tiles.append(TabPage.column(id).id, in: lastTile) } else { placeColumns(column); break }
            }
            if tiles.tiles.contains(where: { $0.id == active }) { tiles.activate(active) }
            unlinkedColumns = Set(column.tabs.filter { !$0.linked }.map(\.id))
        }
        saveTabs()
    }

    /// Books beside the text (a layout or a window from before tiles): each a tile to the Bible's
    /// right now (decision 118: books leave the column, which keeps commentaries).
    func moveBesideBooksIntoTiles() {
        // The Mac and the iPad: the books in this device's stored column (the first window's, never
        // synced), each a tile with its place and link, and out of the column (Codex, E3 round 2).
        if Self.columnsAreTabs {
            guard slot == 0 else { return }
            for tab in columnTabs.tabs where tab.id.hasPrefix("book:") {
                if let book = BesideTabs.book(tab.id), shelf.info(book) != nil { openColumnBook(book, linked: tab.linked) }
                columnTabs.close(tab.id)
                besideBooks[tab.id] = nil
            }
            return
        }
        for column in besideTabs.ids where column.hasPrefix("book:") {
            guard let id = BesideTabs.book(column), shelf.info(id) != nil else {
                closeBesideTab(column)
                continue
            }
            // Its link and its place go with it, opened at that page, never turned to the Bible's
            // passage on the way (Codex, tiles round 2).
            let linked = besideTabs.tab(column)?.linked ?? defaultLink(column)
            let old = besideBooks[column]
            let place = readingPlace(id)
            let page = old?.pageID ?? place.map { Reading.PageID(book: id, key: $0.key, number: $0.number) } ?? shelf.firstPage(id)
            let paragraph = old?.topParagraph ?? place?.paragraph
            closeBesideTab(column)
            openBook(id, page: page, paragraph: paragraph, placement: .beside)
            session(tab: id.resource)?.linked = linked
        }
    }

    /// A layout's tiles in this window: the works it holds opened (those on this device), its
    /// Bibles as tabs, its tiles as kept; the tabs open here that it doesn't hold stay open, behind,
    /// in its first reading tile: works, the Library, a page's tabs (Search, a word, Clippings…),
    /// Today, Prayer and Memory (lane tabs-fixes: a starting point closed them without a word). Only
    /// what the layout itself decides closes: Notes, and the column's tabs (`keptThroughLayout`).
    /// Returns the tabs kept that way.
    @discardableResult
    func applyTiles(_ saved: Tiles) -> [String] {
        var next = saved
        let bibles = Set(openLibrary.readingChoices().map(\.id)).union([Self.studyBible])
        for id in saved.allTabs {
            if let book = Reading.BookID(resource: id) {
                if shelf.info(book) == nil || session(for: book) == nil { next.close(id) }
            } else if id.hasPrefix("bible:") {
                let bible = String(id.dropFirst(6))
                if bibles.contains(bible) { if !bibleTabs.contains(bible) { bibleTabs.append(bible) } } else { next.close(id) }
            }
        }
        let reading = next.tiles.first { $0.tabs.contains(where: Tiles.Tab.reads) }?.id
        var kept: [String] = []
        for id in tiles.allTabs where !next.contains(id) && Self.keptThroughLayout(id) {
            next.open(id, in: reading, front: false)
            if !Tiles.Tab.isBible(id) { kept.append(id) }
        }
        placingTiles = true
        tiles = next
        placingTiles = false
        tilesBeforeTurn = nil  // a layout chosen upright is his: the turn back doesn't undo it
        reconcileTiles()
        followBibleFront()
        saveTabs()
        return kept.filter(tiles.contains)
    }

    /// The tabs a layout kept, one rule for a starting point's words and a saved layout's (the branch
    /// review's round 2): open before, not in the layout's tiles, not a Bible tab (the Bibles are one
    /// page), one a layout keeps (`keptThroughLayout`: not Notes, not the column's), and open now.
    func keptTabs(before: [String], layout: Tiles) -> [String] {
        tiles.allTabs.filter { before.contains($0) && !layout.contains($0) && !Tiles.Tab.isBible($0) && Self.keptThroughLayout($0) }
    }

    /// A tab open here that a layout without it keeps (behind, `applyTiles`): all but Notes and the
    /// column's tabs (a commentary or Every work linked to the Bible, a layout's places), which the
    /// layout itself sets.
    static func keptThroughLayout(_ id: String) -> Bool {
        if id == Tiles.Tab.study || isColumnPlace(id) { return false }
        if case .page(.column)? = ReaderTab(id: id) { return false }
        return true
    }

    /// A book's session in this window, opened (behind, its place kept) if it isn't yet.
    @discardableResult
    func session(for id: Reading.BookID) -> BookSession? {
        if let open = session(tab: id.resource) { return open }
        let place = readingPlace(id)
        guard let start = place.map({ Reading.PageID(book: id, key: $0.key, number: $0.number) }) ?? shelf.firstPage(id) else { return nil }
        let made = BookSession(book: id, page: start, shelf: shelf, linked: shelf.follows(id))
        if let place { made.go(to: start, paragraph: place.paragraph) }
        openBooks.append(made)
        return made
    }

    /// Keeps the layout this window is in as the one this device last closed on (the first window's
    /// only: the app's own; on leaving the foreground and on quitting, never on a timer). Nothing is
    /// written when it's the same as the last one kept.
    func keepClosedLayout(at date: Date = .now) {
        guard slot == 0 else { return }
        do {
            if try maintenanceActions.keepClosedLayout(currentSetup, device: Device.name, deviceID: Device.id, at: date) != nil { changed() }
        } catch {
            Store.log.error("couldn't keep the layout closed on: \(error.localizedDescription, privacy: .public)")
        }
    }

    func saveArrangement() {
        let setup = currentSetup
        naming = NamingRequest(title: "Save Layout", detail: "On every device: \(setup.summary(name: besideName)). Each device lays it out for its own screen.") { [weak self] name in
            guard let self else { return }
            do {
                let saved = try self.actions.saveArrangement(setup, named: name)
                self.message = "Saved the layout “\(saved.name)”"
                self.changed()
            } catch { self.report(error) }
        }
    }

    /// A column's source by name ("Matthew Henry", a book's title).
    func besideName(_ id: String) -> String {
        if let book = BesideTabs.book(id), let info = shelf.info(book) { return info.title }
        if id == EveryWork.columnID { return "Every source on this verse" }
        if id == VerseByVerse.columnID { return "Verse by verse" }
        return allColumnSources(book: location.book, chapter: location.chapter).first { $0.id == id }?.source.name ?? id
    }

    func savePenSet(_ pens: PenSet.Pens) {
        namingPens = NamingRequest(title: "Save these pens as a set", detail: "Choose the set by name on any device: its pens get these colours and thicknesses.") { [weak self] name in
            guard let self else { return }
            do {
                let saved = try self.actions.savePenSet(pens, named: name)
                self.message = "Saved the pen set “\(saved.name)”"
                self.changed()
            } catch { self.report(error) }
        }
    }
}
