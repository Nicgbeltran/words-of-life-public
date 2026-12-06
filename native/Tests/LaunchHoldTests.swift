import Observation
import SwiftData
import XCTest

/// The launch's first frame comes first (lane fast-launch, 2026-11-03): what waits for it, that it
/// still happens, and that nothing silently loses handwriting on the way.
@MainActor final class LaunchHoldTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        model = try makeModel()
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-launch-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let made = AppModel(library: library, context: container.mainContext,
                            defaults: UserDefaults(suiteName: "wol-launch-" + UUID().uuidString)!, keepsArchive: false)
        made.location = .init(book: "Example", chapter: 1)
        return made
    }

    /// A note on verse 1 with nothing typed that names a verse, and a text box on its handwritten
    /// page that names `verse`, moved to a leaf as his are.
    private func handwrittenNote(naming verse: Int) throws -> Note {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        var page = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])
        page.texts = [.init(x: 100, y: 100, width: 500, size: 20, color: "ink", text: "See Example 1:\(verse)")]
        let saved = try model.actions.saveDrawing(page)
        let note = try model.actions.newNote(anchor, body: DrawingFormat.reference(saved.uid))
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note))
        model.changed()
        return note
    }

    /// Writes new words on the note's page, as the drawing box would.
    private func rewrite(_ note: Note, naming verse: Int) throws {
        let leaf = try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(note.uid)))
        let base = model.actions.leafElements(leaf), page = try XCTUnwrap(model.actions.leafPages(leaf).first?.0)
        var data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])
        data.texts = [.init(x: 100, y: 100, width: 500, size: 20, color: "ink", text: "See Example 1:\(verse)")]
        _ = try model.actions.writeLeaf(leaf, page: page, baseline: base, drawing: data)
        model.pageChanged(ink: false)
    }

    private func settled(_ model: AppModel) async {
        await model.settleMentionWords(folder: folder, breath: .milliseconds(1))
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: MentionWords.file(in: folder).path) {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Mentions

    /// The first launch with no words kept: the page draws with typed words alone, the handwritten
    /// mention arrives afterwards, and what shows it hears.
    func testAHandwrittenMentionStillAppearsAfterTheFirstFrame() async throws {
        let note = try handwrittenNote(naming: 2)
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1], "as it always has, nothing held")

        let launched = try makeModel()
        launched.mentionWords = MentionWords.read(in: folder)
        XCTAssertEqual(launched.mentionedVersesInChapter(), [:], "nothing kept yet: typed words alone for the first frame")
        XCTAssertEqual(launched.drawingWords(in: launched.actions.body(note), note: note).contains("Example 1:2"), true,
                       "every other reader of a note's words still reads the handwriting")
        var heard = false
        withObservationTracking { _ = launched.noteMentions() } onChange: { heard = true }
        let stamp = launched.textInputs(try XCTUnwrap(launched.chapter), fontSize: 18).key

        await settled(launched)
        XCTAssertNil(launched.mentionWords)
        XCTAssertEqual(launched.mentionedVersesInChapter(), [2: 1])
        XCTAssertEqual(launched.notesMentioning(verse: 2).map(\.uid), [note.uid])
        XCTAssertEqual(launched.mentionLinks().map(\.there.label), ["Example 1:2"])
        XCTAssertTrue(heard, "what drew the mentions draws again")
        XCTAssertNotEqual(launched.textInputs(try XCTUnwrap(launched.chapter), fontSize: 18).key, stamp, "the chapter's text takes the mention in")
    }

    /// The next launch: the mention is there for the first frame, and nothing moves afterwards.
    func testKeptWordsGiveTheMentionFromTheFirstFrameWithNoRedraw() async throws {
        _ = try handwrittenNote(naming: 2)
        let first = try makeModel()
        first.mentionWords = MentionWords()
        await settled(first)

        let next = try makeModel()
        next.mentionWords = MentionWords.read(in: folder)
        XCTAssertEqual(next.mentionedVersesInChapter(), [2: 1], "from the first layout")
        var heard = false
        withObservationTracking { _ = next.noteMentions() } onChange: { heard = true }
        let key = next.textInputs(try XCTUnwrap(next.chapter), fontSize: 18).key
        await next.settleMentionWords(folder: folder, breath: .milliseconds(1))
        XCTAssertFalse(heard, "the same words: nothing redraws")
        XCTAssertEqual(next.mentionWordsSettled, 0)
        XCTAssertEqual(next.mentionedVersesInChapter(), [2: 1])
        XCTAssertEqual(next.textInputs(try XCTUnwrap(next.chapter), fontSize: 18).key, key, "the page never built again")
    }

    /// Writing added since the words were kept: they stand only until the handwriting has been read.
    func testKeptWordsAreCorrectedWhenTheWritingChanged() async throws {
        let note = try handwrittenNote(naming: 2)
        let first = try makeModel()
        first.mentionWords = MentionWords()
        await settled(first)
        try rewrite(note, naming: 3)

        let next = try makeModel()
        next.mentionWords = MentionWords.read(in: folder)
        XCTAssertFalse(next.mentionWords?.fits(signature: next.actions.writingSignature()) ?? true, "writing was added since")
        XCTAssertEqual(next.mentionedVersesInChapter(), [2: 1], "last launch's words for the first frame")
        await next.settleMentionWords(folder: folder, breath: .milliseconds(1))
        XCTAssertEqual(next.mentionedVersesInChapter(), [3: 1])
        XCTAssertEqual(next.mentionWordsSettled, 1)
    }

    /// A note's body changed since (it's in the file by a hash of its body): its handwriting is read.
    /// And words read another way (another `readingVersion`) are never trusted past the first frame. Until lane
    /// w1-launch-sermon this was "another build", which threw the words away on every release.
    func testKeptWordsForAnEditedNoteOrAnotherReadingAreReadAgain() async throws {
        let note = try handwrittenNote(naming: 2)
        let first = try makeModel()
        first.mentionWords = MentionWords()
        await settled(first)
        var kept = MentionWords.read(in: folder)
        XCTAssertTrue(kept.fits(signature: first.actions.writingSignature()))

        kept.notes[note.uid]?.body = "another body"
        kept.notes[note.uid]?.text = "See Example 1:4"
        let edited = try makeModel()
        edited.mentionWords = kept
        XCTAssertEqual(edited.mentionedVersesInChapter(), [4: 1])
        await edited.settleMentionWords(folder: folder, breath: .milliseconds(1))
        XCTAssertEqual(edited.mentionedVersesInChapter(), [2: 1])

        kept = MentionWords.read(in: folder)
        kept.reading = MentionWords.readingVersion - 1
        kept.notes[note.uid]?.text = "See Example 1:4"
        let upgraded = try makeModel()
        upgraded.mentionWords = kept
        await upgraded.settleMentionWords(folder: folder, breath: .milliseconds(1))
        XCTAssertEqual(upgraded.mentionedVersesInChapter(), [2: 1])
    }

    /// Lane w1-launch-sermon (S16): last launch's words, written by an earlier build that read handwriting the same way,
    /// are used: a release that doesn't change how words are read starts warm, with no `cold words` and no note read again.
    func testKeptWordsFromAnotherBuildOfTheSameReadingAreUsed() async throws {
        let note = try handwrittenNote(naming: 2)
        let first = try makeModel()
        first.mentionWords = MentionWords()
        await settled(first)
        // The file as an earlier build of this reading wrote it: another build in its "build" key.
        let file = MentionWords.file(in: folder)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["build"] = "0.160.0-220"
        var notes = try XCTUnwrap(json["notes"] as? [String: [String: Any]])
        notes[note.uid]?["text"] = "See Example 1:4"  // what it read then, so a read again would show
        json["notes"] = notes
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        let next = try makeModel()
        next.holdLaunch(folder: folder)
        XCTAssertEqual(next.mentionWords?.fits(signature: next.actions.writingSignature()), true, "kept across builds")
        await next.settleMentionWords(folder: folder, breath: .milliseconds(1))
        XCTAssertEqual(next.mentionedVersesInChapter(), [4: 1], "taken as kept, not read again on the main thread")
        await next.finishLaunchHold()
        await next.launchFollowUp?.value
    }

    /// The bench for S16 (lane w1-launch-sermon): a launch of a new build with last launch's words, against one that
    /// reads every note's handwriting again (what each release paid before). Prints a MEASURE line.
    func testMeasureColdAndKeptWordsAtALaunch() async throws {
        for verse in 1...12 { _ = try handwrittenNote(naming: (verse % 3) + 2) }
        let first = try makeModel()
        first.mentionWords = MentionWords()
        await settled(first)
        var kept = MentionWords.read(in: folder)
        func timed(_ words: MentionWords) async throws -> (seconds: Double, Void) {
            let next = try makeModel()
            next.mentionWords = words
            let start = ContinuousClock.now
            await next.settleMentionWords(folder: folder, breath: .milliseconds(1))
            let took = ContinuousClock.now - start
            return (Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18, ())
        }
        let warm = try await timed(kept)
        kept.reading = MentionWords.readingVersion - 1
        let cold = try await timed(kept)
        print(String(format: "MEASURE mention words, 12 notes: kept %.4f s, read again %.4f s", warm.seconds, cold.seconds))
        XCTAssertLessThan(warm.seconds, cold.seconds, "kept words skip the read")
    }

    // MARK: The hold

    func testNothingLoadsUntilTheHoldEndsAndThenItAllDoes() async throws {
        model.holdLaunch(folder: folder)
        XCTAssertTrue(model.launchHeld)
        model.lifecycleMaintenance(force: true)
        model.loadTodaySummary()
        model.refreshSystemSurfaces()
        let day = model.today
        XCTAssertTrue(model.pulse.todaySummary.needsLoad(revision: model.revision, day: day, more: 0), "held: nothing read")

        var waited = false
        let waiter = Task { await model.afterLaunchHold(); waited = true }
        await Task.yield()
        XCTAssertFalse(waited)
        // The first window's task, cancelled when its window goes away, still ends it.
        let window = Task { await model.finishLaunchHold() }
        window.cancel()
        await window.value
        XCTAssertFalse(model.launchHeld)
        await waiter.value
        XCTAssertTrue(waited, "what waited goes")
        await model.launchFollowUp?.value
        XCTAssertFalse(model.pulse.todaySummary.needsLoad(revision: model.revision, day: day, more: 0), "the launch's maintenance ran")
        XCTAssertNil(model.mentionWords, "and the check of the handwriting")
    }

    /// A model that never held (every test, every other window) goes straight through.
    func testAModelThatNeverHeldWaitsForNothing() async {
        XCTAssertFalse(model.launchHeld)
        await model.afterLaunchHold()
        await model.finishLaunchHold()
        model.loadTodaySummary()
        XCTAssertFalse(model.pulse.todaySummary.needsLoad(revision: model.revision, day: model.today, more: 0))
    }

    // MARK: The daily backup

    func testADueBackupWaitsForAQuietMomentAndNeverForLong() {
        typealias B = LifecycleBackups
        XCTAssertFalse(B.mayStart(idle: 1, waited: 0, writing: false), "not straight after launch, with him at the app")
        XCTAssertFalse(B.mayStart(idle: B.quiet - 1, waited: 600, writing: false))
        XCTAssertTrue(B.mayStart(idle: B.quiet, waited: 0, writing: false), "a pause in touching it")
        XCTAssertFalse(B.mayStart(idle: B.quiet, waited: 600, writing: true), "nor in the middle of a sermon's notes")
        XCTAssertTrue(B.mayStart(idle: B.quiet, waited: B.writingPatience, writing: true), "but not for ever")
        XCTAssertFalse(B.mayStart(idle: 1, waited: B.writingPatience, writing: true), "and still at a pause")
        XCTAssertTrue(B.mayStart(idle: 0, waited: B.patience, writing: true), "past its patience it goes, whatever he's doing")
    }

    func testAHeldBackupIsStillDueAndTheWaitIsCounted() async throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        try model.actions.newNote(anchor, body: "Kept")
        let status = LifecycleBackups()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        // Yesterday's copy is there, so today's isn't overdue.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let yesterday = folder.appending(path: "study-yesterday.json")
        try Data("{}".utf8).write(to: yesterday)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-86_400)], ofItemAtPath: yesterday.path)
        var waits: [TimeInterval] = []
        status.check(container.mainContext, now: now, folder: folder, takes: { waits.append($0); return false })
        XCTAssertTrue(status.checked)
        XCTAssertFalse(status.running)
        XCTAssertNil(status.problem, "waiting is no failure")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["study-yesterday.json"], "nothing written yet")
        status.check(container.mainContext, now: now.addingTimeInterval(600), folder: folder, force: true, takes: { waits.append($0); return false })
        XCTAssertEqual(waits, [0, 600])

        // Leaving the app (`takeDueBackup`): no question asked, and the whole study is in it.
        status.check(container.mainContext, now: now.addingTimeInterval(700), folder: folder, force: true)
        XCTAssertTrue(status.running)
        while status.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(status.problem)
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") && $0 != "study-yesterday.json" }
        XCTAssertEqual(copies.count, 1)
        let copy = try Data(contentsOf: folder.appending(path: copies[0]))
        XCTAssertEqual(copy, try StudyExportAgain.same(copy, container.mainContext), "a backup holds what it always did")
    }

    /// A copy that's already old takes no notice of how busy he is: `dueSince` doesn't survive a
    /// relaunch, so a build that dies within seconds on every launch would otherwise never take one.
    func testAnOverdueBackupDoesNotWait() async throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        try model.actions.newNote(anchor, body: "Kept")
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        func written() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != "study-old.json" } }

        // None at all.
        let never = LifecycleBackups()
        never.check(container.mainContext, now: now, folder: folder, takes: { _ in false })
        XCTAssertTrue(never.running, "a study with no copy doesn't wait")
        while never.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try written().count, 1)
        try FileManager.default.removeItem(at: folder)

        // The newest is two days old.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "study-old.json")
        try Data("{}".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-2 * 86_400)], ofItemAtPath: old.path)
        let stale = LifecycleBackups()
        stale.check(container.mainContext, now: now, folder: folder, takes: { _ in false })
        XCTAssertTrue(stale.running)
        while stale.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try written().count, 1)
    }

    /// A leaf or a drawing that has arrived changes what a note's words may be, though no piece did.
    func testALeafOrDrawingArrivingChangesTheWordsSignature() throws {
        let before = model.actions.writingSignature()
        container.mainContext.insert(Drawing(uid: "arrived", data: Data()))
        try container.mainContext.save()
        XCTAssertNotEqual(model.actions.writingSignature(), before)
    }

    // MARK: Proofs of the moved pieces

    /// Proved once, kept: the next launch's index decodes no stroke to prove them again, and comes
    /// to the same answer. A piece whose bytes aren't the ones proved is proved again.
    func testProvedPiecesAreKeptBetweenLaunches() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = folder.appending(path: "Study.store"), schema = Schema(StudySchema.models)
        func open() throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: store, cloudKitDatabase: .none))
        }
        let proofs = folder.appending(path: "LaunchCache/proved-pieces.json")
        var note = ""
        var first: LeafMigrationCache.Coverage?
        do {
            let opened = try open()
            let actions = StudyActions(context: opened.mainContext)
            let library = try Library.inMemory()
            try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
            let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
            var page = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[40, 300, 0.5], [400, 300, 0.5]])])
            page.texts = []
            let saved = try actions.saveDrawing(page)
            let made = try actions.newNote(anchor, body: DrawingFormat.reference(saved.uid))
            XCTAssertTrue(try actions.moveNoteHandwriting(made))
            note = made.uid
            first = LeafMigrationCache.of(opened.mainContext).index(actions)
            for _ in 0..<400 where !FileManager.default.fileExists(atPath: proofs.path) { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: proofs.path), "kept beside the store")
            first = LeafMigrationCache.of(opened.mainContext).index(actions)
        }
        let kept = try JSONDecoder().decode(LeafMigrationCache.KeptProofs.self, from: Data(contentsOf: proofs)).proofs
        XCTAssertFalse(kept.isEmpty)
        XCTAssertEqual(first?.proved, Set(kept))

        let reopened = try open()
        let actions = StudyActions(context: reopened.mainContext)
        let again = LeafMigrationCache.of(reopened.mainContext).index(actions)
        XCTAssertEqual(again.completed, first?.completed)
        XCTAssertEqual(again.raw[note], [], "complete, as proved")
        XCTAssertEqual(again.proved, Set(kept))
        // A proof for other bytes proves nothing: with it alone the piece is proved afresh, and passes on its own.
        let wrong = kept.map { key -> String in var parts = key.components(separatedBy: "|"); parts[1] = "1"; return parts.joined(separator: "|") }
        try JSONEncoder().encode(LeafMigrationCache.KeptProofs(format: LeafMigrationCache.proofsFormat, proofs: wrong)).write(to: proofs, options: .atomic)
        let third = try open()
        let thirdActions = StudyActions(context: third.mainContext)
        let afresh = LeafMigrationCache.of(third.mainContext).index(thirdActions)
        XCTAssertEqual(afresh.raw[note], [])
        XCTAssertTrue(Set(kept).isSubset(of: afresh.proved), "proved for the bytes it has")
        // Another format's file means nothing.
        try JSONEncoder().encode(LeafMigrationCache.KeptProofs(format: LeafMigrationCache.proofsFormat + 1, proofs: kept)).write(to: proofs, options: .atomic)
        let fourth = try open()
        let other = LeafMigrationCache.of(fourth.mainContext).index(StudyActions(context: fourth.mainContext))
        XCTAssertEqual(other.raw[note], [])
        for _ in 0..<400 {
            if (try? JSONDecoder().decode(LeafMigrationCache.KeptProofs.self, from: Data(contentsOf: proofs)))?.format == LeafMigrationCache.proofsFormat { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(try JSONDecoder().decode(LeafMigrationCache.KeptProofs.self, from: Data(contentsOf: proofs)).format, LeafMigrationCache.proofsFormat, "written again in this format")
    }
}

/// A backup is `StudyExport`'s whole archive, through the worker: read back, it's the same as the
/// export's data for everything but when it was made.
@MainActor private enum StudyExportAgain {
    static func same(_ copy: Data, _ context: ModelContext) throws -> Data {
        var read = try XCTUnwrap(JSONSerialization.jsonObject(with: copy) as? [String: Any])
        var fresh = try XCTUnwrap(JSONSerialization.jsonObject(with: try StudyExport.data(context)) as? [String: Any])
        for stamp in ["exported_at", "generated_at", "created_at"] { read[stamp] = nil; fresh[stamp] = nil }
        XCTAssertEqual(Set(read.keys), Set(fresh.keys))
        XCTAssertTrue(NSDictionary(dictionary: read).isEqual(to: fresh), "the backup differs from a full export")
        return copy
    }
}
