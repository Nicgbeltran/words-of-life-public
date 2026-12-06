import Foundation
import os

/// Where a launch's time goes (lane launch-phases, docs/lanes/launch-phases.md): the timing log's two launch times
/// said how long, never what was being done. On 2026-11-22 iPadOS ended the app at launch after ten seconds, a
/// launch the day before took 12.6 s to its first frame, and a measurement on a copy of his study could account for
/// under half of either.
///
/// A fixed table of clock readings, filled as the launch reaches each point: marks (the first time a point is
/// reached), spans (how long, in all and how many times, a named piece of work ran) and a few counts and facts. A
/// mark is a clock read and a store under a lock, and the table itself is made once as the launch begins. What a
/// mark may allocate is the block that asks for the file's write, at most one while a write is on its way.
/// Nothing is logged until one of the launch's rows is written (`TimingLog`), which carry them as added fields.
/// Until the launch is over, what has been reached is also kept in a small file beside the log, written off the
/// asking thread, so a launch the system ends leaves what it had reached for the next launch to log
/// (`launch-cut-short`).
///
/// Names only: every mark, span, count and fact is a case here with its name written in this file, so nothing of
/// his can be passed in (`test_native_source` holds it). Safe from any thread.
enum LaunchPhases {
    /// The first time the launch reached a point.
    enum Mark: Int, CaseIterable, Sendable {
        /// The app's first line (`WordsOfLifeApp.init`): everything before it is the system's and the linker's.
        case appInit
        /// New versions of the library put in place (iPhone and iPad).
        case staged
        /// The study's container opened (`Store.makeContainer`, its copies before a change of schema included).
        case store
        /// The Bible's own library opened (`Store.openLibrary`).
        case library
        /// `AppModel.init` done.
        case model
        /// The launch's hold set up and every piece of writing fetched for the worker (`holdLaunch`, `warmWriting`).
        case warm
        /// `WordsOfLifeApp.init` done.
        case ready
        /// The first window's first body.
        case window
        /// The reader's first layout of a chapter asked for, and its text built.
        case layout, laidOut
        /// The drawing box or a sermon's box opened (restored by the launch, when it's before the frame).
        case box
        /// The box's canvas has its page.
        case canvas
        /// The Bible's text is on its way to the screen (`TimingLog.firstContent`).
        case content
        /// The first window appeared.
        case appeared
        /// The worker has decoded every piece of writing (`warmWriting`).
        case warmed
        /// The launch's hold ended, and what waited for the first frame began (`endLaunchHold`).
        case held
        /// The first frame handed over (`FirstFrame.handedOver`).
        case frame
        /// Inside the window's first build (lane launch-speed): the sidebar's first body, the tiles', the first
        /// tile page's, the reader's.
        case sidebar, tiles, page, reader
        /// The worker has found which drawings' and pieces' files are missing (`DrawingFiles.begin`), and has
        /// worked out the books that are one book (`AppModel.warmAliases`).
        case checked, aliased
        /// The study-wide reading of the writing is built, in steps after the first frame (`readWritingInSteps`).
        case stepped

        var name: String {
            switch self {
            case .appInit: "init"
            case .staged: "staged"
            case .store: "store"
            case .library: "library"
            case .model: "model"
            case .warm: "warm"
            case .ready: "ready"
            case .window: "window"
            case .layout: "layout"
            case .laidOut: "laid out"
            case .box: "box"
            case .canvas: "canvas"
            case .content: "content"
            case .appeared: "appeared"
            case .warmed: "warmed"
            case .held: "held"
            case .frame: "frame"
            case .sidebar: "sidebar"
            case .tiles: "tiles"
            case .page: "page"
            case .reader: "reader"
            case .checked: "files checked"
            case .aliased: "aliased"
            case .stepped: "reading ready"
            }
        }
    }

    /// A piece of work that may run more than once before the row is written: its seconds in all, and how often.
    enum Span: Int, CaseIterable, Sendable {
        /// What the chapter's text is made of from the study, worked out (`AppModel.textInputs`); the four below are inside it.
        case inputs
        /// The verses notes name (`mentionedVersesInChapter`).
        case mentions
        /// The chapter's rooms and margin sections (`pageWritingBlocks`).
        case rooms
        /// The chapter's leaves (`leafBlocks`).
        case leaves
        /// The sermon marks on the chapter (`sermonMarkBlocks`).
        case marks
        /// The Bible text's own layout (`ChapterLayout`).
        case text
        /// A sermon opened in the box (`openSermonBox`), and the canvas given its page.
        case box, canvas
        /// The scene turned active: the day's upkeep and the system's surfaces (`lifecycleMaintenance`, `refreshSystemSurfaces`).
        case upkeep, surfaces
        /// Inside `App.init` (lane launch-speed): the eight reference stores opened, the Bible's books and the
        /// chapter read (`refreshLibrary`), the tabs restored (`restoreTabs`).
        case stores, books, tabs
        /// What the main thread spent asking which files are missing (`DrawingFiles`: the worker's answer waited
        /// for, or the scan itself), and asking for the books that are one book (`bookAliases`, the same).
        case missing, aliases
        /// The sidebar's sermon cards worked out (`sermonCards`).
        case cards
        /// The coverage index built (`LeafMigrationCache.index`), and the study-wide reading with its rule
        /// sources (`acceptedLeafReading`, `acceptedLeafRuleSources`; the index is inside it when it builds it):
        /// in the first layout of a chapter with a leaf or a sermon, in steps after the first frame otherwise.
        case index, reading
        /// The rule's walk over every sermon piece and the pieces with a stroke shown (`sermonShownPieces`):
        /// what a chapter a sermon could mark asks for, built with the reading after the first frame.
        case walk

        var name: String {
            switch self {
            case .inputs: "inputs"
            case .mentions: "mentions"
            case .rooms: "rooms"
            case .leaves: "leaves"
            case .marks: "marks"
            case .text: "text"
            case .box: "box"
            case .canvas: "canvas"
            case .upkeep: "upkeep"
            case .surfaces: "surfaces"
            case .stores: "stores"
            case .books: "books"
            case .tabs: "tabs"
            case .missing: "missing files"
            case .aliases: "aliases"
            case .cards: "sermon cards"
            case .index: "index"
            case .reading: "reading"
            case .walk: "walk"
            }
        }
    }

    enum Count: Int, CaseIterable, Sendable {
        /// Pieces of writing, and their elements, decoded on the main thread, and pieces decoded off it.
        case mainPieces, mainElements, workerPieces

        var name: String {
            switch self {
            case .mainPieces: "main pieces"
            case .mainElements: "main elements"
            case .workerPieces: "worker pieces"
            }
        }
    }

    enum Fact: Int, CaseIterable, Sendable {
        /// The store's models changed since it was last opened: it was copied first, then migrated as it opened.
        case schemaChanged
        /// The words kept from the last launch were another build's (`MentionWords`): what is kept by build is cold.
        case coldWords
        /// The hold ended by its timer, not by the first window's frame; the leaf move started by its timer.
        case holdTimer, leafTimer
        /// The app was not in front: in the background when its first window was built (iPhone and iPad), or
        /// not the app in front at its first frame's moment. A launch nobody was watching, and often throttled.
        case background

        var name: String {
            switch self {
            case .schemaChanged: "schema changed"
            case .coldWords: "cold words"
            case .holdTimer: "hold timer"
            case .leafTimer: "leaf timer"
            case .background: "background"
            }
        }
    }

    /// How a launch came to be over (`TimingLog.endLaunch`): its last felt stall was a while ago, he did something,
    /// the app left the foreground, or it had gone on as long as a launch is given.
    enum End: Int, CaseIterable, Sendable {
        case quiet, action, background, limit

        var name: String {
            switch self {
            case .quiet: "quiet"
            case .action: "action"
            case .background: "background"
            case .limit: "limit"
            }
        }
    }

    /// A span under way: what `begin` hands back for `end`.
    struct Running: Sendable {
        fileprivate let span: Int
        fileprivate let began: UInt64
        fileprivate let outer: Int
    }

    /// What a launch reached, in seconds from where its row counts from.
    struct Report: Sendable, Equatable {
        struct Spent: Sendable, Equatable {
            var seconds: Double
            var count: Int
        }
        var marks: [Mark: Double] = [:]
        var spans: [Span: Spent] = [:]
        var counts: [Count: Int] = [:]
        var facts: Set<Fact> = []
        /// The window was made long after the process began (a launch in the background, opened later): the marks
        /// count from the window's first body, and `up` is how long the process had run before it.
        var late = false
        var up: Double?
        /// The last thing reached, and when; a span that hadn't ended.
        var at = 0.0
        var last: Mark?
        var running: Span?
        /// The first launch of this build on this device (the writer's to say).
        var first = false
        /// How the launch came to be over, on its closing row.
        var end: End?

        /// Seconds to the millisecond, written so (a Double of 2.079 goes to JSON as 2.0790000000000002). Nil for
        /// what isn't a time: JSON has no word for it, and `JSONSerialization` raises rather than throws.
        static func seconds(_ value: Double) -> NSNumber? {
            guard value.isFinite, value >= 0, value < 1_000_000_000 else { return nil }
            return NSDecimalNumber(string: String(format: "%.3f", value), locale: Locale(identifier: "en_US_POSIX"))
        }

        /// The row's added fields. Every name is a case's own; every number a count or seconds to the millisecond.
        var fields: [String: Any] {
            /// Names are one to a case (a test holds it); two alike must still never stop the app.
            func named<Value>(_ pairs: [(String, Value?)]) -> [String: Value] {
                Dictionary(pairs.compactMap { pair in pair.1.map { (pair.0, $0) } }, uniquingKeysWith: { first, _ in first })
            }
            var row: [String: Any] = [:]
            let reached = named(marks.map { ($0.key.name, Self.seconds($0.value)) })
            if !reached.isEmpty { row["ph"] = reached }
            let spent = named(spans.map { ($0.key.name, Self.seconds($0.value.seconds)) })
            if !spent.isEmpty {
                row["sp"] = spent
                row["n"] = named(spans.filter { spent[$0.key.name] != nil }.map { ($0.key.name, Optional($0.value.count)) })
            }
            let counted = named(counts.filter { $0.value > 0 }.map { ($0.key.name, Optional($0.value)) })
            if !counted.isEmpty { row["c"] = counted }
            if !facts.isEmpty { row["f"] = facts.map(\.name).sorted() }
            if late { row["late"] = true }
            if let up, let seconds = Self.seconds(up) { row["up"] = seconds }
            if first { row["first"] = true }
            if let end { row["end"] = end.name }
            return row
        }

        /// What a launch cut short adds: where it had got to.
        var reached: [String: Any] {
            var row = fields
            if let seconds = Self.seconds(at) { row["at"] = seconds }
            if let last { row["last"] = last.name }
            if let running { row["in"] = running.name }
            return row
        }

        init() {}

        /// From what was kept in the file: only names that are cases here and numbers that are counts or seconds.
        init(kept: [String: Any]) {
            func number(_ value: Any?) -> Double? {
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
                let value = number.doubleValue
                return value.isFinite && value >= 0 && value < 1_000_000_000 ? value : nil
            }
            let ph = kept["ph"] as? [String: Any] ?? [:], sp = kept["sp"] as? [String: Any] ?? [:]
            let n = kept["n"] as? [String: Any] ?? [:], c = kept["c"] as? [String: Any] ?? [:]
            for mark in Mark.allCases { if let at = number(ph[mark.name]) { marks[mark] = at } }
            for span in Span.allCases {
                if let seconds = number(sp[span.name]) { spans[span] = Spent(seconds: seconds, count: Int(number(n[span.name]) ?? 0)) }
            }
            for count in Count.allCases { if let value = number(c[count.name]) { counts[count] = Int(value) } }
            let named = Set(kept["f"] as? [String] ?? [])
            facts = Set(Fact.allCases.filter { named.contains($0.name) })
            late = kept["late"] as? Bool ?? false
            up = number(kept["up"])
            at = number(kept["at"]) ?? marks.values.max() ?? 0
            last = (kept["last"] as? String).flatMap { name in Mark.allCases.first { $0.name == name } }
            running = (kept["in"] as? String).flatMap { name in Span.allCases.first { $0.name == name } }
            first = kept["first"] as? Bool ?? false
        }
    }

    private struct Table: Sendable {
        /// The clock when the launch (or, late, its window) began, and the seconds that had gone before it.
        var base: UInt64 = 0
        var before = 0.0
        var marks = [UInt64](repeating: 0, count: Mark.allCases.count)
        var spent = [UInt64](repeating: 0, count: Span.allCases.count)
        var times = [Int](repeating: 0, count: Span.allCases.count)
        var counts = [Int](repeating: 0, count: Count.allCases.count)
        var facts = [Bool](repeating: false, count: Fact.allCases.count)
        var late = false
        var up: Double?
        var touched: UInt64 = 0
        var last = -1
        var running = -1
        /// A launch is being timed. Read under the lock with everything else: a worker asks too (`warmWriting`'s,
        /// a decode off the main thread), and an unlocked flag read from two threads is a race.
        var open = false
        /// Asks for what's reached to be written to its file, off the asking thread (`TimingLog.Writer.keepLaunch`);
        /// nil when nothing is kept. And whether a write is already on its way.
        var keeper: (@Sendable () -> Void)?
        var scheduled = false

        /// The asking to do once the lock is let go, when a write isn't already on its way.
        mutating func keeping() -> (@Sendable () -> Void)? {
            guard let keeper, !scheduled else { return nil }
            scheduled = true
            return keeper
        }

        /// A clock reading before the launch's own (a late window's base moved on under it) is the base.
        func seconds(_ clock: UInt64) -> Double { before + (clock >= base ? Double(clock - base) / 1_000_000_000 : 0) }

        func report() -> Report {
            var report = Report()
            for mark in Mark.allCases where marks[mark.rawValue] != 0 { report.marks[mark] = seconds(marks[mark.rawValue]) }
            for span in Span.allCases where times[span.rawValue] != 0 {
                report.spans[span] = .init(seconds: Double(spent[span.rawValue]) / 1_000_000_000, count: times[span.rawValue])
            }
            for count in Count.allCases where counts[count.rawValue] != 0 { report.counts[count] = counts[count.rawValue] }
            report.facts = Set(Fact.allCases.filter { facts[$0.rawValue] })
            report.late = late
            report.up = up
            report.at = touched == 0 ? before : seconds(touched)
            report.last = Mark(rawValue: last)
            report.running = Span(rawValue: running)
            return report
        }
    }

    private static let table = OSAllocatedUnfairLock(initialState: Table())

    /// Whether a launch is being timed.
    static var open: Bool { table.withLock { $0.open } }

    private static var clock: UInt64 { DispatchTime.now().uptimeNanoseconds }

    /// A launch begins: `before` seconds of it have gone already (the process's start to the app's first line).
    /// `keeping` is asked, at most once per write, to put what's reached in its file; nil keeps nothing.
    static func begin(before: Double, keeping: (@Sendable () -> Void)?) {
        let now = clock
        table.withLock { table in
            table = Table()
            table.base = now
            table.before = before.isFinite ? max(0, before) : 0
            table.marks[Mark.appInit.rawValue] = now
            table.last = Mark.appInit.rawValue
            table.touched = now
            table.keeper = keeping
            table.open = true
        }
    }

    // The asking for the file's write is always done with the lock let go (`keep?()` after `withLock`): it
    // dispatches to the log's queue, and nothing of another's runs inside this lock.

    static func mark(_ mark: Mark) {
        let keep = table.withLock { table -> (@Sendable () -> Void)? in
            guard table.open, table.marks[mark.rawValue] == 0 else { return nil }
            let now = clock
            table.marks[mark.rawValue] = now
            table.last = mark.rawValue
            table.touched = now
            return table.keeping()
        }
        keep?()
    }

    static func begin(_ span: Span) -> Running {
        let (running, keep) = table.withLock { table -> (Running, (@Sendable () -> Void)?) in
            guard table.open else { return (Running(span: span.rawValue, began: 0, outer: -1), nil) }
            let now = clock
            let running = Running(span: span.rawValue, began: now, outer: table.running)
            table.running = span.rawValue
            table.touched = now
            return (running, table.keeping())
        }
        keep?()
        return running
    }

    static func end(_ running: Running) {
        guard running.began != 0 else { return }
        let keep = table.withLock { table -> (@Sendable () -> Void)? in
            // Begun before the window a late launch counts from: not this launch's.
            guard table.open, running.began >= table.base else { return nil }
            let now = clock
            table.spent[running.span] &+= now >= running.began ? now - running.began : 0
            table.times[running.span] += 1
            table.running = running.outer
            table.touched = now
            return table.keeping()
        }
        keep?()
    }

    static func span<T>(_ span: Span, _ work: () throws -> T) rethrows -> T {
        let running = begin(span)
        defer { end(running) }
        return try TimingWork.span(TimingWork(span), work)  // w1-ink: the same span named in the stall it ran in (TimingWork.swift)
    }

    static func count(_ count: Count, _ more: Int = 1) {
        table.withLock { table in
            guard table.open else { return }
            table.counts[count.rawValue] += more
        }
    }

    /// A piece of writing decoded, on this thread: one ask of the table for both its counts.
    static func decoded(elements: Int) {
        let main = Thread.isMainThread
        table.withLock { table in
            guard table.open else { return }
            if main {
                table.counts[Count.mainPieces.rawValue] += 1
                table.counts[Count.mainElements.rawValue] += elements
            } else {
                table.counts[Count.workerPieces.rawValue] += 1
            }
        }
    }

    static func fact(_ fact: Fact) {
        table.withLock { table in
            guard table.open else { return }
            table.facts[fact.rawValue] = true
        }
    }

    /// What's reached so far.
    static func report() -> Report { table.withLock { $0.report() } }

    /// For the file: what's reached, and the write that was on its way is no longer. Nil once nothing is kept.
    static func kept() -> Report? {
        table.withLock { table in
            table.scheduled = false
            return table.keeper != nil ? table.report() : nil
        }
    }

    /// Nothing more is kept in the file (a launch with no window to wait for). The table goes on filling until `close`.
    static func stopKeeping() { table.withLock { $0.keeper = nil } }

    /// Kept in the file again, with what's reached written now: a launch whose window came after its first frame's
    /// moment (`TimingLog.windowBody`).
    static func keepAgain(_ keeping: (@Sendable () -> Void)?) {
        let keep = table.withLock { table -> (@Sendable () -> Void)? in
            guard table.open else { return nil }
            table.keeper = keeping
            table.scheduled = false
            return table.keeping()
        }
        keep?()
    }

    /// A window made long after the process began: this launch counts from here. What was reached before it goes;
    /// `up` is how long the process had run.
    static func windowLater(keeping: (@Sendable () -> Void)?) {
        let keep = table.withLock { table -> (@Sendable () -> Void)? in
            let now = clock
            let up = table.seconds(now)
            table = Table()
            table.base = now
            table.late = true
            table.up = up
            table.marks[Mark.window.rawValue] = now
            table.last = Mark.window.rawValue
            table.touched = now
            table.keeper = keeping
            table.open = true
            return table.keeping()
        }
        keep?()
    }

    /// The launch is over: marks and spans cost one ask of the table from here on, and nothing is kept.
    static func close() {
        table.withLock { table in
            table.open = false
            table.keeper = nil
        }
    }
}
