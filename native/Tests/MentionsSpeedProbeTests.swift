import SwiftData
import XCTest

/// A probe, run by hand on a scratch copy of a study (never the real one): what the verses notes name cost
/// (`mentionedVersesInChapter` → `noteMentions`, the timing log's `mentions` span) cold, and after each thing
/// that makes the app work them out again. It measures and prints (`PROBE …` lines, names and numbers only,
/// never a note's words); it asserts nothing about speed.
///
///     TEST_RUNNER_WOL_MENTIONS_SPEED_COPY=<folder with Study.store, Library.sqlite, .Study_SUPPORT>
///     TEST_RUNNER_WOL_MENTIONS_SPEED_PLACE="Philippians 3"
///
/// Each test wants a process of its own for its cold numbers (`-only-testing:` one method).
@MainActor final class MentionsSpeedProbeTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!
    private var actions: StudyActions { model.actions }
    private var context: ModelContext { container.mainContext }

    private func open() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["WOL_MENTIONS_SPEED_COPY"].map(URL.init(fileURLWithPath:)) else {
            throw XCTSkip("Run by hand on a scratch copy (TEST_RUNNER_WOL_MENTIONS_SPEED_COPY)")
        }
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        XCTAssertFalse(real.contains("/application support/words of life"), "never the real study")
        guard !real.contains("/application support/words of life") else { throw XCTSkip("never the real study") }
        var book = "Philippians", chapter = 3
        if let place = env["WOL_MENTIONS_SPEED_PLACE"], let space = place.lastIndex(of: " "), let number = Int(place[place.index(after: space)...]) {
            book = String(place[..<space]); chapter = number
        }
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-mentions-speed-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: book, chapter: chapter)
    }

    private func ms<T>(_ work: () throws -> T) rethrows -> (T, Double) {
        let began = CFAbsoluteTimeGetCurrent()
        let value = try work()
        return (value, (CFAbsoluteTimeGetCurrent() - began) * 1000)
    }
    private func say(_ name: String, _ value: Double) { print(String(format: "PROBE %@ = %.1f ms", name, value)) }
    private static let counters = ["leafPageBuilds", "leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt", "placePieceFetches",
                                   "everyNoteRead", "sermonVisibleComputed", "sermonShownPiecesComputed", "leafCachePatched", "studyChanges",
                                   "writingRevisions", "mentionsWorkedOut", "noteWordsRead"]
    private func counts() -> [String: Int] { Dictionary(uniqueKeysWithValues: Self.counters.map { ($0, ReaderWork.count(of: $0)) }) }
    private func moved(_ before: [String: Int]) -> String {
        let now = counts()
        return Self.counters.compactMap { name in (now[name] ?? 0) == (before[name] ?? 0) ? nil : "\(name)+\((now[name] ?? 0) - (before[name] ?? 0))" }.joined(separator: " ")
    }
    private func mentions(_ label: String) {
        let before = counts()
        let took = ms { model.mentionedVersesInChapter() }.1
        say(label + " [\(moved(before))]", took)
    }

    /// Cold, part by part, then warm.
    func testColdPartByPart() throws {
        try open()
        say("cold lookup()", ms { model.lookup() }.1)
        let notes = actions.fetch(Note.self, #Predicate { $0.deletedAt == nil })
        let words = model.lookup().words
        var per: [(String, Double, Int)] = []
        var total = 0.0
        let before = counts()
        for note in notes {
            guard !note.anchor.isNoPassage, let body = words[note.uid]?.body else { continue }
            let (text, took) = ms { model.drawingWords(in: body, note: note) }
            per.append((String(note.uid.prefix(8)), took, text.count)); total += took
        }
        say("cold drawingWords over \(per.count) of \(notes.count) notes [\(moved(before))]", total)
        for (uid, took, count) in per.sorted(by: { $0.1 > $1.1 }).prefix(8) { print(String(format: "PROBE   note %@ %.1f ms, %d characters of pasted words", uid, took, count)) }
        mentions("then mentionedVersesInChapter (the words read; finding the passages)")
        mentions("again, nothing changed")
    }

    /// Whole, cold, then after each thing that works it out again.
    func testAfterEachChange() throws {
        try open()
        mentions("cold")
        mentions("again, nothing changed")
        model.changed()
        mentions("after changed() (revision alone)")
        model.pageChanged(ink: false, strokesOnly: true)
        mentions("after pageChanged(strokesOnly) (a stroke settled from the box)")
        model.pageChanged(ink: false)
        mentions("after pageChanged() (the writing revision, no words changed)")
        model.pageChanged(ink: false)
        mentions("after pageChanged() a second time")
        model.writingRevision += 1; model.changed()
        mentions("after writingRevision += 1 and changed() (an arrival from another device)")
        LeafMigrationCache.of(context).dropForTests()
        model.writingRevision += 1; model.changed()
        mentions("the same with the leaf cache dropped whole")
    }

    /// The handwriting inventory (`prepareHandwritingDecorations` reads it a second and a half after a change):
    /// cold, kept, and after a stroke is saved on a leaf.
    func testTheHandwritingInventory() async throws {
        try open()
        mentions("cold mentions first (the shared reads paid)")
        say("inventory, first build", ms { model.handwritingInventory() }.1)
        say("inventory, kept", ms { model.handwritingInventory() }.1)
        model.changed()
        say("inventory after changed() alone", ms { model.handwritingInventory() }.1)
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self)).filter { $0.removedAt == nil && $0.noteUID != nil }
        var chosen: (WritingLeaf, String, DrawingData)?
        for leaf in leaves {
            if let page = actions.leafPages(leaf).first(where: { !$0.1.strokes.isEmpty }) { chosen = (leaf, page.0, page.1); break }
        }
        let (leaf, page, first) = try XCTUnwrap(chosen)
        var drawing = first
        var baseline = actions.leafElements(leaf, page: page)
        for round in 1...3 {
            var stroke = try XCTUnwrap(drawing.strokes.last)
            stroke.points = stroke.points.map { point in point.enumerated().map { $0.offset < 2 ? $0.element + 3 : $0.element } }
            drawing.strokes.append(stroke)
            baseline = try actions.writeLeaf(leaf, page: page, baseline: baseline, drawing: drawing)
            model.scrollWritten(ink: false, leaf: true)
            let before = ReaderWork.count(of: "handwritingInventoryBuilds")
            say("round \(round): inventory after a stroke saved on a leaf (builds +\(ReaderWork.count(of: "handwritingInventoryBuilds") - before))", ms { model.handwritingInventory() }.1)
            let began = CFAbsoluteTimeGetCurrent()
            let hits = await model.findHandwriting("", in: model.handwritingInventory())
            say("round \(round): findHandwriting over it, off the main thread (\(hits.count) hits)", (CFAbsoluteTimeGetCurrent() - began) * 1000)
        }
    }

    /// The app's other study-wide reads, each after the shared reads are paid, then again after a stroke is
    /// saved on a leaf: which of them is a freeze of a fixed size with no span of its own.
    func testTheOtherStudyWideReads() throws {
        try open()
        mentions("cold mentions first (the shared reads paid)")
        func part(_ name: String, _ work: () -> Void) {
            let before = counts()
            let took = ms(work).1
            say(name + " [\(moved(before))]", took)
        }
        func all(_ round: String) {
            part("\(round): allQuestions(.question)") { _ = actions.allQuestions(purpose: .question) }
            part("\(round): allQuestions(.prayer)") { _ = actions.allQuestions(purpose: .prayer) }
            part("\(round): allQuestions(.action)") { _ = actions.allQuestions(purpose: .action) }
            part("\(round): refreshQuestions") { model.refreshQuestions() }
            part("\(round): allQuestionsKept") { _ = model.allQuestionsKept() }
            part("\(round): refreshRelatedIndex") { model.refreshRelatedIndex() }
            part("\(round): markVocabularyKept") { _ = model.markVocabularyKept() }
            part("\(round): prayerUIKept") { _ = try? model.prayerUIKept() }
            part("\(round): trashed") { _ = model.trashed() }
            part("\(round): leafBlocks of the chapter") { _ = model.leafBlocks(book: model.location.book, chapter: model.location.chapter) }
            part("\(round): sermonMarkBlocks") { _ = actions.sermonMarkBlocks(book: model.location.book, chapter: model.location.chapter) }
            part("\(round): every leaf's pages") { for leaf in WritingLeaves.resolved(actions.fetch(WritingLeaf.self)) where leaf.removedAt == nil { _ = actions.leafPages(leaf) } }
            part("\(round): handwritingInventory") { _ = model.handwritingInventory() }
            part("\(round): All notes (allNotes)") { _ = model.allNotes() }
            part("\(round): mentionLinks") { _ = model.mentionLinks() }
            part("\(round): loadTodaySummary") { model.loadTodaySummary() }
        }
        all("first")
        all("again")
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self)).filter { $0.removedAt == nil && $0.noteUID != nil }
        var chosen: (WritingLeaf, String, DrawingData)?
        for leaf in leaves {
            if let page = actions.leafPages(leaf).first(where: { !$0.1.strokes.isEmpty }) { chosen = (leaf, page.0, page.1); break }
        }
        let (leaf, page, first) = try XCTUnwrap(chosen)
        var drawing = first
        var stroke = try XCTUnwrap(drawing.strokes.last)
        stroke.points = stroke.points.map { point in point.enumerated().map { $0.offset < 2 ? $0.element + 3 : $0.element } }
        drawing.strokes.append(stroke)
        _ = try actions.writeLeaf(leaf, page: page, baseline: actions.leafElements(leaf, page: page), drawing: drawing)
        model.scrollWritten(ink: false, leaf: true)
        all("after a stroke saved on a leaf")
        model.changed()
        all("after changed()")
        LeafMigrationCache.of(context).dropForTests()
        model.writingRevision += 1; model.changed()
        mentions("an arrival: mentions first")
        all("after an arrival")
    }

    /// A stroke kept on a note's leaf (the writing's count moves), then what the reader pays.
    func testAfterAStrokeOnALeaf() throws {
        try open()
        mentions("cold")
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self)).filter { $0.removedAt == nil && $0.noteUID != nil }
        var chosen: (WritingLeaf, String, DrawingData)?
        for leaf in leaves {
            if let page = actions.leafPages(leaf).first(where: { !$0.1.strokes.isEmpty }) { chosen = (leaf, page.0, page.1); break }
        }
        let (leaf, page, first) = try XCTUnwrap(chosen)
        var drawing = first
        var baseline = actions.leafElements(leaf, page: page)
        print("PROBE the page: \(drawing.strokes.count) strokes, \(baseline.count) elements")
        mentions("warm before the stroke")
        for round in 1...3 {
            var stroke = try XCTUnwrap(drawing.strokes.last)
            stroke.points = stroke.points.map { point in point.enumerated().map { $0.offset < 2 ? $0.element + 3 : $0.element } }
            drawing.strokes.append(stroke)
            let (kept, wrote) = try ms { try actions.writeLeaf(leaf, page: page, baseline: baseline, drawing: drawing) }
            baseline = kept
            say("round \(round): writeLeaf", wrote)
            model.scrollWritten(ink: false, leaf: true)
            mentions("round \(round): after the save while the box is open (scrollWritten)")
            model.settleScrollWriting()
            mentions("round \(round): after the box closes (settleScrollWriting)")
            model.pageChanged(ink: false)
            mentions("round \(round): after pageChanged() (a note's page closed)")
        }
    }

    /// Lane ipad-freezes: after a change that drops the words, what the layout's ask costs with the words as last
    /// read standing in, how long the check then takes (after its 1.5 s pause, which isn't in the number), and
    /// the longest the main thread was held during it (a 1 ms sleep in a loop, the longest gap).
    func testTheCheckAfterADrop() async throws {
        try open()
        mentions("cold")
        for (label, whole) in [("an arrival, the leaf caches kept", false), ("an arrival, the leaf caches dropped whole", true)] {
            if whole { LeafMigrationCache.of(context).dropForTests() }
            model.writingRevision += 1; model.changed()
            mentions(label + ": the layout's ask")
            print("PROBE   standing in: \(model.mentionWords != nil)")
            var longest = 0.0, watching = true
            let watcher = Task { @MainActor in
                var last = CFAbsoluteTimeGetCurrent()
                while watching {
                    try? await Task.sleep(for: .milliseconds(1))
                    let now = CFAbsoluteTimeGetCurrent()
                    longest = max(longest, (now - last) * 1000); last = now
                }
            }
            let began = CFAbsoluteTimeGetCurrent()
            await model.settleMentionWords(folder: nil)
            say(label + ": the check, start to end", (CFAbsoluteTimeGetCurrent() - began) * 1000)
            watching = false
            await watcher.value
            say(label + ": the longest the main thread was held during it", longest)
            mentions(label + ": the ask after the check")
        }
    }
}
