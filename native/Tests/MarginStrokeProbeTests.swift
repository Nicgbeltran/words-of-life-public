import SwiftData
import XCTest

/// A probe, run by hand on a scratch copy of a study (never the real one): what one stroke kept in a margin
/// section costs on the main thread, part by part (the keep, then the chapter's inputs worked out again), and
/// what Add to note's study-side half costs. It measures and prints (`PROBE …` lines, names and numbers only,
/// never a note's words); it asserts nothing about speed.
///
///     TEST_RUNNER_WOL_MARGIN_COPY=<folder with Study.store, Library.sqlite, .Study_SUPPORT>
///     TEST_RUNNER_WOL_MARGIN_PLACE="James 2"
@MainActor final class MarginStrokeProbeTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!
    private var actions: StudyActions { model.actions }
    private var context: ModelContext { container.mainContext }

    private func open() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["WOL_MARGIN_COPY"].map(URL.init(fileURLWithPath:)) else {
            throw XCTSkip("Run by hand on a scratch copy (TEST_RUNNER_WOL_MARGIN_COPY)")
        }
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        XCTAssertFalse(real.contains("/application support/words of life"), "never the real study")
        guard !real.contains("/application support/words of life") else { throw XCTSkip("never the real study") }
        var book = "James", chapter = 2
        if let place = env["WOL_MARGIN_PLACE"], let space = place.lastIndex(of: " "), let number = Int(place[place.index(after: space)...]) {
            book = String(place[..<space]); chapter = number
        }
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-margin-probe-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: book, chapter: chapter)
    }

    private func ms<T>(_ work: () throws -> T) rethrows -> (T, Double) {
        let began = CFAbsoluteTimeGetCurrent()
        let value = try work()
        return (value, (CFAbsoluteTimeGetCurrent() - began) * 1000)
    }
    private func say(_ name: String, _ value: Double) { print(String(format: "PROBE %@ = %.1f ms", name, value)) }
    private static let counters = ["pageWritingBlocksWorkedOut", "leafBlocksWorkedOut", "drawnWritingWorkedOut", "writingRevisions", "studyChanges",
                                   "mentionsWorkedOut", "noteWordsRead", "leafPageBuilds", "leafIndexBuilt", "writingChangesFetched",
                                   "leafRuleSourcesBuilt", "placePieceFetches", "everyNoteRead", "leafCachePatched", "opsCommitted", "opsReworked"]
    private func counts() -> [String: Int] { Dictionary(uniqueKeysWithValues: Self.counters.map { ($0, ReaderWork.count(of: $0)) }) }
    private func moved(_ before: [String: Int]) -> String {
        let now = counts()
        return Self.counters.compactMap { name in (now[name] ?? 0) == (before[name] ?? 0) ? nil : "\(name)+\((now[name] ?? 0) - (before[name] ?? 0))" }.joined(separator: " ")
    }
    private func part(_ name: String, _ work: () -> Void) {
        let before = counts()
        let took = ms(work).1
        say(name + " [\(moved(before))]", took)
    }

    private func margins() -> [PageWriting] {
        actions.pageWritings(book: model.location.book, chapter: model.location.chapter).filter { $0.kind == .margin }
    }

    /// One stroke after another in the chapter's fullest margin section: the keep, then the inputs whole.
    func testAStrokeThenTheInputsWhole() throws {
        try open()
        let chapter = try XCTUnwrap(model.chapter)
        part("cold textInputs") { _ = model.textInputs(chapter, fontSize: 20) }
        part("textInputs again, nothing changed") { _ = model.textInputs(chapter, fontSize: 20) }
        let sections = margins()
        for s in sections { print("PROBE   section \(s.uid.prefix(8)): \(PageWritings.strokes(actions.drawnDrawing(s)).count) strokes, height \(s.height)") }
        let section = try XCTUnwrap(sections.max { PageWritings.strokes(actions.drawnDrawing($0)).count < PageWritings.strokes(actions.drawnDrawing($1)).count })
        for round in 1...4 {
            var stroke = try XCTUnwrap(PageWritings.strokes(actions.drawnDrawing(section)).last)
            stroke.points = stroke.points.map { point in point.enumerated().map { $0.offset == 0 ? $0.element + Double(round) * 0.37 : $0.element } }
            model.strokeOps.add(StrokeOp(target: .writing(uid: section.uid), change: .add([stroke]), lineEms: model.pageLineEms))
            part("round \(round): the keep (drain: worked out and saved here)") { model.strokeOps.drain() }
            part("round \(round): textInputs after it") { _ = model.textInputs(chapter, fontSize: 20) }
            part("round \(round): textInputs again") { _ = model.textInputs(chapter, fontSize: 20) }
        }
    }

    /// The same, with the inputs taken apart in the order `textInputs` asks for them.
    func testAStrokeThenTheInputsPartByPart() throws {
        try open()
        let chapter = try XCTUnwrap(model.chapter)
        part("cold textInputs") { _ = model.textInputs(chapter, fontSize: 20) }
        let section = try XCTUnwrap(margins().max { PageWritings.strokes(actions.drawnDrawing($0)).count < PageWritings.strokes(actions.drawnDrawing($1)).count })
        let shown = Set(actions.pageWritings(book: chapter.book, chapter: chapter.chapter).map(\.uid))
        for round in 1...3 {
            var stroke = try XCTUnwrap(PageWritings.strokes(actions.drawnDrawing(section)).last)
            stroke.points = stroke.points.map { point in point.enumerated().map { $0.offset == 0 ? $0.element + Double(round) * 0.41 : $0.element } }
            // The keep's own parts, by hand, as `StudyActions.apply` runs them.
            part("round \(round): drawnDrawing before (the op's bytes)") { _ = actions.drawnDrawing(section) }
            part("round \(round): historyField + keepHistoryField(baseline)") { actions.keepHistoryField(section.uid, actions.historyField(section), baseline: true) }
            model.strokeOps.add(StrokeOp(target: .writing(uid: section.uid), change: .add([stroke]), lineEms: model.pageLineEms))
            part("round \(round): the keep (drain)") { model.strokeOps.drain() }
            part("round \(round): marksInChapter") { _ = model.marksInChapter() }
            part("round \(round): notesInChapter") { _ = model.notesInChapter() }
            part("round \(round): mentionedVersesInChapter") { _ = model.mentionedVersesInChapter() }
            part("round \(round): pageWritings of the chapter") { _ = actions.pageWritings(book: chapter.book, chapter: chapter.chapter) }
            part("round \(round): historyPlacesWithEarlier") { _ = actions.historyPlacesWithEarlier(shown) }
            part("round \(round): drawnDrawing after") { _ = actions.drawnDrawing(section) }
            part("round \(round): pageWritingBlocks") { _ = model.pageWritingBlocks() }
            part("round \(round): textInputs (what is left)") { _ = model.textInputs(chapter, fontSize: 20) }
        }
    }

    /// Add to note's study-side half on the note written in last: the marks and ink within the chapter's first
    /// verses filed into it, then `changed()` and what the chapter pays.
    func testAddToNotesStudyHalf() throws {
        try open()
        let chapter = try XCTUnwrap(model.chapter)
        part("cold textInputs") { _ = model.textInputs(chapter, fontSize: 20) }
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self)).filter { $0.removedAt == nil && $0.noteUID != nil }
        let pieces = actions.fetch(WritingPiece.self, #Predicate { $0.placeKind == "leaf" }).sorted { $0.createdAt > $1.createdAt }
        let last = try XCTUnwrap(pieces.first.flatMap { p in leaves.first { $0.uid == p.placeUID } })
        let note = try XCTUnwrap(last.noteUID.flatMap(actions.note))
        print("PROBE the note written in last: \(note.uid.prefix(8)), its leaf \(actions.leafPages(last).count) pages")
        let loose = model.marksInChapter().filter { $0.noteUID == nil }
        let inks = actions.inks(book: chapter.book, chapter: chapter.chapter).filter { $0.noteUID == nil }
        print("PROBE the chapter: \(model.marksInChapter().count) marks (\(loose.count) in no note), \(inks.count) ink in no note")
        let verses = chapter.verses.map(\.number)
        let anchor = try StudyActions.anchor(in: chapter, start: verses.first ?? 1, end: verses.last ?? 1)
        var filed = 0
        part("fileMarks(within: the chapter, into: the note)") { filed = (try? actions.fileMarks(within: anchor, into: note.uid, in: chapter)) ?? -1 }
        print("PROBE filed \(filed)")
        part("changed()") { model.changed() }
        part("textInputs after it") { _ = model.textInputs(chapter, fontSize: 20) }
        part("noteMentions") { _ = model.noteMentions() }
        part("allNotes") { _ = model.allNotes() }
        part("leafBlocks of the chapter") { _ = model.leafBlocks(book: chapter.book, chapter: chapter.chapter) }
        part("open(note)") { model.open(note) }
        part("addsToHandwriting") { _ = model.addsToHandwriting }
        part("textInputs again") { _ = model.textInputs(chapter, fontSize: 20) }
    }
}
