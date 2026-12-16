import Foundation

/// Which main-thread work ran inside a stall (lane w1-ink, 2026-11-27): the timing log said only what he did
/// last ("drawing box.stroke"), never what the app was busy with, so 1,246 felt stalls in the drawing box named
/// nothing to fix. Each piece of work is a case here, its name written in this file, so no word of his can be
/// passed in (`test_native_source` holds it): the row's `w` holds a stall's spans as a launch row's `sp` holds a
/// launch's (glossary: "span").
///
/// One list of names: every `LaunchPhases.Span` is one of these cases, by the same name (`init(_:)`, a switch the
/// compiler holds complete, and `TimingLogTests` that the names agree). Only LaunchPhases' `span` that takes
/// the work as a closure feeds the span here, after the launch as well as during it; its direct `begin` and
/// `end` calls don't (LaunchPhases.swift is lane launch-sermon's).
///
/// The same names say which of the app's own work began last (`TimingLog.ownWork(_:)`, lane w1-launch-sermon): the
/// stalls after it are laid against `app.<name>`, as against an action of his, without ending a launch's measure. So
/// there is one list of names for both, never a second scheme of strings.
///
/// Main thread only. A span costs a clock read and an add into a fixed array; off the main thread it does nothing.
/// Spans nest (`inputs` holds `mentions`, `rooms`, `leaves`, `marks`): each counts all the time inside it.
enum TimingWork: Int, CaseIterable, Sendable {
    // The drawing box's own (lane w1-ink).
    /// A page's PencilKit strokes converted to the format on the main thread (`PencilConversion.LoadedStrokes`).
    case pageRead
    /// The page compared with what the study holds (`DrawingController.modified`), on the main thread.
    case inkCompare
    /// A leaf's page kept in the study (`AppModel.keepLeafDrawing`).
    case leafSave
    /// The recovery copy's file and the status it gives (`DrawingCheckpoint`), on the main thread.
    case recoveryCopy
    /// The marks' saved readings asked for after a save (`questionLeases`, `adoptLeafMarkReading`).
    case leases
    /// The Zoom Window's strip given the page's change.
    case zoomWindow
    /// Scribble to Erase and Circle to Lasso reading the stroke just written (`PadPenGestures.read`).
    case penGestures
    /// Whether the page needs room below for what was just written.
    case room
    /// A tool given to the canvas (`DrawingCanvas.updateUIView`).
    case toolApply
    /// The pens kept in the preferences.
    case toolsKept
    /// A save's follow-ups (the handwriting index, the archive, the warm-up asked for again).
    case followUps
    /// The drawing box's own SwiftUI body worked out (`DrawingSheet.body`; SwiftUI's diffing after it isn't in it).
    case boxBody
    // The launch's spans (LaunchPhases.Span), by the same names.
    case inputs, mentions, rooms, leaves, marks, text, box, canvas, upkeep, surfaces, stores, books, tabs,
         missing, aliases, cards, index, reading, walk
    // The app's own work that isn't a launch span (lane w1-launch-sermon, named through `TimingLog.ownWork`).
    /// The quiet moment's reads (`KeptReads.warmReads`).
    case warm
    /// The handwriting index's inventory (`refreshHandwritingInventory`).
    case handwritingIndex
    // Study-wide reads that ran in stalls with no name (lane ipad-freezes, 2026-12-05).
    /// Every piece of writing in the study fetched (`StudyActions.readableWritingPieces`).
    case writingPieces
    /// A note's handwriting read for its words (`AppModel.drawingWords`), whoever asks.
    case handwritingWords
    /// Every question, prayer and action in the study scanned (`AppModel.allQuestionsKept`).
    case questions
    // Writing on the page and Add to note (lane margin-writing, 2026-12-05).
    /// A page stroke kept in the study and the page told (`StrokeOpQueue.commit`).
    case strokeKeep
    /// Add to note from a selection, start to end (`AppModel.addSelectionToNote`).
    case addToNote
    /// A stroke the page's canvas handed over, routed to the words or a margin (`PageCanvas.drawingChanged`).
    case pageInk
    // The iPad's longest freezes, which no row named (lane ipad-2x, 2026-12-12).
    /// The words' menu asking what History holds of a verse (`AppModel.historyVerseMenu`).
    case historyMenu
    /// History's snapshot of the study (`StudyActions.historySnapshot`).
    case history
    /// The page's writing laid out again over the text (`PageWritingLayer.relayout`).
    case pagePlaced

    var name: String {
        switch self {
        case .pageRead: "page read"
        case .inkCompare: "ink compare"
        case .leafSave: "leaf save"
        case .recoveryCopy: "recovery copy"
        case .leases: "leases"
        case .zoomWindow: "zoom window"
        case .penGestures: "pen gestures"
        case .room: "room"
        case .toolApply: "tool apply"
        case .toolsKept: "tools kept"
        case .followUps: "follow-ups"
        case .boxBody: "box body"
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
        case .warm: "warm"
        case .handwritingIndex: "handwriting index"
        case .writingPieces: "writing pieces"
        case .handwritingWords: "handwriting words"
        case .questions: "questions"
        case .strokeKeep: "stroke keep"
        case .addToNote: "add to note"
        case .pageInk: "page ink"
        case .historyMenu: "history menu"
        case .history: "history"
        case .pagePlaced: "page placed"
        }
    }

    /// A launch's span as one of these: the one place the two lists meet.
    init(_ span: LaunchPhases.Span) {
        switch span {
        case .inputs: self = .inputs
        case .mentions: self = .mentions
        case .rooms: self = .rooms
        case .leaves: self = .leaves
        case .marks: self = .marks
        case .text: self = .text
        case .box: self = .box
        case .canvas: self = .canvas
        case .upkeep: self = .upkeep
        case .surfaces: self = .surfaces
        case .stores: self = .stores
        case .books: self = .books
        case .tabs: self = .tabs
        case .missing: self = .missing
        case .aliases: self = .aliases
        case .cards: self = .cards
        case .index: self = .index
        case .reading: self = .reading
        case .walk: self = .walk
        }
    }

    // MARK: This pass's spans

    /// Seconds spent in each, since the run loop's pass began (`TimingLog`'s observers end each pass). Only the main
    /// thread reads or writes these.
    nonisolated(unsafe) private static var spent = [Double](repeating: 0, count: TimingWork.allCases.count)
    nonisolated(unsafe) private static var touched = false

    /// Runs `body`, its main-thread time counted as this work's.
    @discardableResult
    static func span<T>(_ work: TimingWork, _ body: () throws -> T) rethrows -> T {
        let began = started()
        defer { add(work, since: began) }
        return try body()
    }

    /// The clock now when on the main thread (0 elsewhere: nothing is counted).
    static func started() -> UInt64 { Thread.isMainThread ? DispatchTime.now().uptimeNanoseconds : 0 }

    /// The time since `began` (from `started()`) counted as `work`'s.
    static func add(_ work: TimingWork, since began: UInt64) {
        guard began != 0, Thread.isMainThread else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        let seconds = now > began ? Double(now - began) / 1_000_000_000 : 0
        spent[work.rawValue] += seconds
        touched = true
        #if DEBUG
        MainActor.assumeIsolated { SpeedMeter.work(work, seconds) }
        #endif
    }

    /// The pass is over: its largest spans, at most `most`, the largest first, and the slate is cleared. Nothing is
    /// made when no span ran.
    static func endPass(most: Int = 3) -> [(work: TimingWork, seconds: Double)] {
        guard Thread.isMainThread, touched else { return [] }
        touched = false
        var top: [(work: TimingWork, seconds: Double)] = []
        for i in spent.indices where spent[i] > 0 {
            if let work = TimingWork(rawValue: i) { top.append((work, spent[i])) }
            spent[i] = 0
        }
        top.sort { $0.seconds > $1.seconds || ($0.seconds == $1.seconds && $0.work.rawValue < $1.work.rawValue) }
        return Array(top.prefix(most))
    }
}
