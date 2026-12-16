import SwiftData
import XCTest

/// A probe, run by hand on a scratch copy of a study (never the real one): what the sermon marks on a
/// chapter cost (`sermonMarkBlocks`, the study-wide shown rule), what a first layout of a chapter with a
/// sermon on it costs, and what one autosave of a sermon page costs with and without marks on the page.
/// It measures and prints (`PROBE …` lines); it asserts nothing about speed and changes nothing in the app.
///
///     TEST_RUNNER_WOL_SERMON_SPEED_COPY=<folder with Study.store, Library.sqlite, .Study_SUPPORT>
///     TEST_RUNNER_WOL_SERMON_SPEED_PLACE="Philippians 3"        (the chapter the sermon stands on)
///     TEST_RUNNER_WOL_SERMON_SPEED_LEAF=<leaf uid> TEST_RUNNER_WOL_SERMON_SPEED_PAGE=<page uid>
///
/// Each test wants a process of its own for its cold numbers (`-only-testing:` one method): the decoded
/// elements of every piece are kept for the life of the process (`PieceElements`).
@MainActor final class SermonMarksSpeedProbeTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!
    private var actions: StudyActions { model.actions }
    private var context: ModelContext { container.mainContext }
    private var book = "Philippians", chapter = 3

    private func open() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["WOL_SERMON_SPEED_COPY"].map(URL.init(fileURLWithPath:)) else {
            throw XCTSkip("Run by hand on a scratch copy (TEST_RUNNER_WOL_SERMON_SPEED_COPY)")
        }
        // Never the real study, however the path is spelled: through a symlink, or in another case
        // (the disk ignores case). The autosave test writes strokes into the copy.
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        XCTAssertFalse(real.contains("/application support/words of life"), "never the real study")
        guard !real.contains("/application support/words of life") else { throw XCTSkip("never the real study") }
        if let place = env["WOL_SERMON_SPEED_PLACE"], let space = place.lastIndex(of: " "), let number = Int(place[place.index(after: space)...]) {
            book = String(place[..<space]); chapter = number
        }
        // Local only, whatever the build: a copy never syncs.
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-sermon-speed-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: book, chapter: chapter)
    }

    private func ms<T>(_ work: () throws -> T) rethrows -> (T, Double) {
        let began = CFAbsoluteTimeGetCurrent()
        let value = try work()
        return (value, (CFAbsoluteTimeGetCurrent() - began) * 1000)
    }
    private func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
    /// The main thread's CPU time, which a busy Mac moves far less than wall time (bench-probe.sh judges by it).
    private func cpuMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }
    private func timed<T>(_ work: () throws -> T) rethrows -> (T, wall: Double, cpu: Double) {
        let began = CFAbsoluteTimeGetCurrent(), cpu = cpuMs()
        let value = try work()
        return (value, (CFAbsoluteTimeGetCurrent() - began) * 1000, cpuMs() - cpu)
    }
    private func say(_ name: String, wall: [Double], cpu: [Double]) {
        print(String(format: "PROBE %@ = median %.1f ms of %@ (cpu median %.1f ms)", name, median(wall),
                     wall.map { String(format: "%.0f", $0) }.joined(separator: " "), median(cpu)))
    }
    private func say(_ name: String, _ value: Double) { print(String(format: "PROBE %@ = %.1f ms", name, value)) }
    private func say(_ name: String, _ values: [Double]) {
        print(String(format: "PROBE %@ = median %.1f ms of %@", name, median(values), values.map { String(format: "%.0f", $0) }.joined(separator: " ")))
    }
    private static let counters = ["sermonVisibleComputed", "sermonShownPiecesComputed", "leafRuleSourcesBuilt", "leafIndexBuilt", "writingChangesFetched",
                                   "leafCachePatched", "placePieceFetches", "flagRegionsWorkedOut", "leafPageBuilds", "leafBlocksWorkedOut",
                                   "pageWritingBlocksWorkedOut", "layoutBuilds", "leafPagesEncoded", "everyNoteRead"]
    private func counts() -> [String: Int] { Dictionary(uniqueKeysWithValues: Self.counters.map { ($0, ReaderWork.count(of: $0)) }) }
    private func moved(_ before: [String: Int]) -> String {
        let now = counts()
        return Self.counters.compactMap { name in (now[name] ?? 0) == (before[name] ?? 0) ? nil : "\(name)+\((now[name] ?? 0) - (before[name] ?? 0))" }.joined(separator: " ")
    }

    /// The stages of the sermon marks, each cold, in the order `sermonMarkBlocks` reaches them; then the whole
    /// call warm, after everything is dropped (a save that isn't patched, an arrival), and after a patch's drop
    /// of the visible set alone (every announced save of writing).
    func testTheSermonMarksStageByStage() throws {
        try open()
        let cache = LeafMigrationCache.of(context)
        let (rows, fetch) = ms { actions.readableWritingPieces() }
        say("cold 1 fetch every piece (\(rows.count) rows)", fetch)
        let (elements, decode) = ms { rows.reduce(0) { $0 + $1.elementList.count } }
        say("cold 2 decode every piece's elements (\(elements) elements)", decode)
        let (_, replaces) = ms { rows.reduce(0) { $0 + $1.replaces.count } }
        say("cold 3 decode every piece's replacements", replaces)
        let (_, index) = ms { cache.index(actions) }
        say("cold 4 the leaf index (coverage)", index)
        let (reading, read) = ms { actions.acceptedLeafReading() }
        say("cold 5 acceptedLeafReading (\(reading.pieces.count) pieces, \(reading.changes.count) changes, \(reading.changes.reduce(0) { $0 + $1.elementIDs.count }) ids in them)", read)
        let (sources, built) = ms { actions.acceptedLeafRuleSources() }
        say("cold 6 acceptedLeafRuleSources (owners of \(sources.owners.count) elements)", built)
        let (pieces, kept) = ms { sources.pieces { WritingRule.drawable($0) && actions.sermonPieceVisible($0) } }
        say("cold 7 the pieces the rule is given (\(pieces.count) pieces, \(pieces.reduce(0) { $0 + $1.elements.count }) elements, \(rows.filter { $0.sessionUID != nil }.count) of a sermon)", kept)
        let (shown, rule) = ms { WritingRule.shown(pieces: pieces, sources: sources) }
        say("cold 8 WritingRule.shown over them (\(shown.count) shown)", rule)
        let visible = Set(shown.map(\.id))
        let (shownPieces, filter) = ms { Set(reading.pieces.filter { $0.sessionUID != nil && $0.placeKind != "scroll" && $0.elementList.contains(where: { visible.contains($0.id) }) }.map(\.uid)) }
        say("cold 9 the shownPieces filter (\(shownPieces.count) pieces)", filter)
        say("cold sum of the stages", fetch + decode + replaces + index + read + built + kept + rule + filter)

        // The rule's parts, with everything it reads warm.
        var copied: [Double] = [], erased: [Double] = [], whole: [Double] = [], given: [Double] = []
        for _ in 0..<7 {
            given.append(ms { sources.pieces { WritingRule.drawable($0) && actions.sermonPieceVisible($0) } }.1)
            copied.append(ms { WritingRule.copiedIDs(pieces: pieces, owners: sources.owners) }.1)
            erased.append(ms { WritingRule.erasedBodies(pieces: sources.pieces, changes: sources.changes, excludingNote: nil) }.1)
            whole.append(ms { WritingRule.shown(pieces: pieces, sources: sources) }.1)
        }
        say("warm the pieces the rule is given (drawable, sermonPieceVisible)", given)
        say("warm copiedIDs over the sermon pieces", copied)
        say("warm erasedBodies over the study (once per note among the copied)", erased)
        say("warm WritingRule.shown over the sermon pieces", whole)

        // The whole call.
        let before = counts()
        let (blocks, first) = ms { actions.sermonMarkBlocks(book: book, chapter: chapter) }
        say("sermonMarkBlocks, the reading and its sources kept, no visible set (\(blocks.count) marks) [\(moved(before))]", first)
        var warm: [Double] = [], dropped: [Double] = [], patched: [Double] = []
        for _ in 0..<7 { warm.append(ms { actions.sermonMarkBlocks(book: book, chapter: chapter) }.1) }
        say("sermonMarkBlocks warm", warm)
        for _ in 0..<7 {
            cache.dropForTests()
            dropped.append(ms { actions.sermonMarkBlocks(book: book, chapter: chapter) }.1)
        }
        say("sermonMarkBlocks after the cache is dropped whole (elements still decoded)", dropped)
        for _ in 0..<7 {
            cache.sermonVisible = nil; cache.sermonVisiblePieces = nil
            patched.append(ms { actions.sermonMarkBlocks(book: book, chapter: chapter) }.1)
        }
        say("sermonMarkBlocks after a patch's drop of the visible set alone", patched)
    }

    /// The reader's first layout of the chapter in a fresh process, as a launch on it makes it
    /// (`ReaderView.chapterText` → `AppModel.layout`), then a second, then one after a change to the study.
    func testTheFirstLayoutOfTheChapter() throws {
        try open()
        let chapter = try XCTUnwrap(model.chapter)
        var before = counts()
        let (_, cold) = ms { model.layout(chapter, dark: false) }
        say("first layout of \(book) \(self.chapter) in a fresh process [\(moved(before))]", cold)
        before = counts()
        let (blocks, marks) = ms { actions.sermonMarkBlocks(book: book, chapter: self.chapter) }
        say("sermonMarkBlocks straight after it (\(blocks.count) marks) [\(moved(before))]", marks)
        say("layout again, nothing changed", ms { model.layout(chapter, dark: false) }.1)
        var changed: [Double] = [], dropped: [Double] = []
        for _ in 0..<5 {
            model.changed()
            changed.append(ms { model.layout(chapter, dark: false) }.1)
        }
        say("layout after changed() (the leaf cache kept)", changed)
        for _ in 0..<5 {
            LeafMigrationCache.of(context).dropForTests()
            model.changed()
            before = counts()
            dropped.append(ms { model.layout(chapter, dark: false) }.1)
        }
        say("layout after changed() with the leaf cache dropped whole [\(moved(before))]", dropped)
    }

    /// The first layout's parts in a fresh process, in the order `textInputs` reaches them: each pays for what
    /// the ones before it left unread (the first to read the writing pays for decoding every piece).
    func testTheFirstLayoutPartByPart() throws {
        try open()
        let chapter = try XCTUnwrap(model.chapter)
        func part(_ name: String, _ work: () -> Void) {
            let before = counts()
            let took = ms(work).1
            say(name + " [\(moved(before))]", took)
        }
        part("1 marksInChapter") { _ = model.marksInChapter() }
        part("2 notesInChapter") { _ = model.notesInChapter() }
        part("3 mentionedVersesInChapter (every note's words, its leaf pages' too)") { _ = model.mentionedVersesInChapter() }
        var leaves = 0
        part("4 leafBlocks of the chapter") { leaves = model.leafBlocks(book: book, chapter: self.chapter).count }
        part("5 sermonMarkBlocks") { _ = actions.sermonMarkBlocks(book: book, chapter: self.chapter) }
        part("6 the rest of layout (the rooms, the chapter's text; \(leaves) leaf blocks)") { _ = model.layout(chapter, dark: false) }
    }

    /// The same parts as a launch reaches them: the words notes' handwriting names taken from what the last
    /// launch kept (`holdLaunch`'s `MentionWords`, so no leaf is read for them), and, with
    /// `TEST_RUNNER_WOL_SERMON_SPEED_WARM=<seconds>`, every piece's elements being decoded on a worker for
    /// that long before the layout starts (`warmWriting`, which App.init starts before the first window).
    func testTheFirstLayoutAsALaunchMakesIt() async throws {
        try open()
        let env = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try XCTUnwrap(env["WOL_SERMON_SPEED_COPY"]))
        let kept = MentionWords.read(in: folder)
        model.mentionWords = kept
        print("PROBE kept words for \(kept.notes.count) notes (reading \(kept.reading.map(String.init) ?? "none"))")
        if let head = env["WOL_SERMON_SPEED_WARM"].flatMap(Double.init) {
            model.warmWriting()
            try await Task.sleep(for: .seconds(head))
        }
        let chapter = try XCTUnwrap(model.chapter)
        var total = 0.0
        func part(_ name: String, _ work: () -> Void) {
            let before = counts()
            let took = ms(work).1
            total += took
            say(name + " [\(moved(before))]", took)
        }
        part("launch 1 marks and notes in the chapter") { _ = model.marksInChapter(); _ = model.notesInChapter() }
        part("launch 2 mentionedVersesInChapter, from the kept words") { _ = model.mentionedVersesInChapter() }
        part("launch 3 leafBlocks of the chapter") { _ = model.leafBlocks(book: book, chapter: self.chapter) }
        part("launch 4 sermonMarkBlocks") { _ = actions.sermonMarkBlocks(book: book, chapter: self.chapter) }
        part("launch 5 the rest of layout") { _ = model.layout(chapter, dark: false) }
        say("launch: the first layout in all", total)
        print("PROBE context.hasChanges after the first layout: \(context.hasChanges)")
    }

    /// One autosave of the sermon page as `keepLeafDrawing` makes it (the same calls in the same order, the
    /// box's own canvas aside), a stroke added each time: with the page's marks, as the box hands them over
    /// once a page has a question, a prayer or an action circled; then with none.
    func testOneAutosaveOfASermonPageWithAndWithoutMarks() throws {
        try open()
        let env = ProcessInfo.processInfo.environment
        let leafUID = try XCTUnwrap(env["WOL_SERMON_SPEED_LEAF"]), page = try XCTUnwrap(env["WOL_SERMON_SPEED_PAGE"])
        let leaf = try XCTUnwrap(actions.leaf(leafUID))
        // With the thread's CPU time too: a first read of the store in a fresh process waits on the disk, which a
        // busy Mac stretches from 3 s to 19 s of wall time (bench of 2026-12-07).
        let (pages, opening, openingCPU) = timed { actions.leafPages(leaf) }
        say("opening: the leaf's pages (\(pages.count) pages)", wall: [opening], cpu: [openingCPU])
        var drawing = try XCTUnwrap(pages.first { $0.0 == page }?.1)
        var baseline = actions.leafElements(leaf, page: page)
        let marks = actions.leafQuestionMarks(leaf, page: page)
        print("PROBE the page: \(drawing.strokes.count) strokes, \(drawing.texts.count) texts, \(baseline.count) elements, \(marks.count) marks")
        _ = actions.sermonMarkBlocks(book: book, chapter: chapter)

        func save(_ marks: [QuestionMark], _ label: String) throws -> [String: (wall: Double, cpu: Double)] {
            var took: [String: (wall: Double, cpu: Double)] = [:]
            func step<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
                let (value, wall, cpu) = try timed(work)
                took[name] = (wall, cpu)
                return value
            }
            var stroke = try XCTUnwrap(drawing.strokes.last)
            stroke.points = stroke.points.map { point in point.enumerated().map { $0.offset < 2 ? $0.element + 3 : $0.element } }
            drawing.strokes.append(stroke)
            let before = counts(), bodies = WritingBodies.workedOut
            try step("1 checkQuestionSave") { try actions.checkQuestionSave(marks, baseline: marks) }
            try step("2 saveWaiting") { try actions.saveWaiting() }
            let kept = try step("3 writeLeaf, staged") { try actions.writeLeaf(leaf, page: page, baseline: baseline, drawing: drawing, saving: false) }
            try step("4 recordLeafQuestions and the save") { try actions.recordLeafQuestions(marks, baseline: marks, leaf: leaf, page: page) }
            baseline = kept
            let leasing = counts()
            step("5 questionLeases (adoptLeafMarkReading)") { _ = actions.questionLeases(onLeaf: leaf, page: page) }
            print("PROBE \(label): questionLeases [\(moved(leasing))]")
            // Its parts, each again straight after (warm: what the first call left kept is reused).
            step("5a after: every flag fetched and resolved") { _ = Questions.resolvedFlags(actions.fetch(QuestionFlag.self)) }
            step("5b after: the page's elements") { _ = actions.leafElements(leaf, page: page) }
            step("5c after: questionLeases again") { _ = actions.questionLeases(onLeaf: leaf, page: page) }
            let parts = ["1 checkQuestionSave", "2 saveWaiting", "3 writeLeaf, staged", "4 recordLeafQuestions and the save", "5 questionLeases (adoptLeafMarkReading)"]
            took["the save in all"] = (parts.reduce(0) { $0 + (took[$1]?.wall ?? 0) }, parts.reduce(0) { $0 + (took[$1]?.cpu ?? 0) })
            print("PROBE \(label): [\(moved(before))] bodies worked out \(WritingBodies.workedOut - bodies)")
            // What the reader behind pays when it next lays the chapter out (the box closed, or the study changed).
            step("then sermonMarkBlocks at the next layout") { _ = actions.sermonMarkBlocks(book: book, chapter: chapter) }
            return took
        }
        for (label, given) in [("a save with the page's marks", marks), ("a save with no marks", [])] {
            var wall: [String: [Double]] = [:], cpu: [String: [Double]] = [:]
            for _ in 0..<5 { for (name, value) in try save(given, label) { wall[name, default: []].append(value.wall); cpu[name, default: []].append(value.cpu) } }
            for name in wall.keys.sorted() { say(label + ": " + name, wall: wall[name] ?? [], cpu: cpu[name] ?? []) }
        }
    }
}
