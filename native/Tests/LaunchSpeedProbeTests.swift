import SwiftData
import XCTest

/// A probe, run by hand on a private copy of a study (never the real one): where a cold launch spends its
/// main-thread time, in the order `WordsOfLifeApp.init` and the first window reach it (lane launch-speed,
/// docs/lanes/launch-speed.md). It measures and prints (`PROBE …` lines: names, counts and milliseconds,
/// never a word of the study); it asserts nothing about speed and changes nothing in the app.
///
///     TEST_RUNNER_WOL_LAUNCH_SPEED_COPY=<folder with Study.store, Library.sqlite, Study.schema, .Study_SUPPORT,
///                                        the Study.n?-backup markers and LaunchCache>
///     TEST_RUNNER_WOL_LAUNCH_SPEED_REFERENCE=<folder of the reference *.sqlite3 files, copies>   (optional)
///     TEST_RUNNER_WOL_LAUNCH_SPEED_PLACE="James 1"                (the chapter the Bible tab restores to)
///     TEST_RUNNER_WOL_LAUNCH_SPEED_PREFS=<an exported preferences .plist>   (optional: the tabs to restore)
///     TEST_RUNNER_WOL_LAUNCH_SPEED_HEAD=<seconds>   (the warm worker's head start before the first layout;
///                                                   without it the layout waits until every piece is decoded)
///     TEST_RUNNER_WOL_LAUNCH_SPEED_OLD=1            (as before lane launch-speed: no worker for the missing-file
///                                                   check or the alias map; for a before on the same build)
///
/// Each test wants a process of its own (`-only-testing:` one method): what a launch reads is kept for the
/// life of the process (`PieceElements`, `DrawingFiles`, SQLite's and the system's caches).
///
/// What a test process can't do as the app does, said where it matters: the store opens without CloudKit;
/// `restoreTabs` and `restoreSermon` do nothing here (`AppModel.keepsViewSettings` is false outside the
/// installed app), so the tabs' work is replayed from the exported preferences; no view is built.
@MainActor final class LaunchSpeedProbeTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!
    private var folder: URL!
    private var suite = ""
    private var actions: StudyActions { model.actions }
    private var context: ModelContext { container.mainContext }
    private var book = "Romans", chapter = 8
    private var total = 0.0

    override func tearDown() async throws {
        if !suite.isEmpty { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    // MARK: Opening as the app does

    private func privateCopy() throws -> URL {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["WOL_LAUNCH_SPEED_COPY"].map(URL.init(fileURLWithPath:)) else {
            throw XCTSkip("Run by hand on a private copy (TEST_RUNNER_WOL_LAUNCH_SPEED_COPY)")
        }
        // Never the real study, however the path is spelled: through a symlink, or in another case.
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        XCTAssertFalse(real.contains("/application support/words of life"), "never the real study")
        guard !real.contains("/application support/words of life") else { throw XCTSkip("never the real study") }
        if let place = env["WOL_LAUNCH_SPEED_PLACE"], let space = place.lastIndex(of: " "), let number = Int(place[place.index(after: space)...]) {
            book = String(place[..<space]); chapter = number
        }
        self.folder = folder
        return folder
    }

    private var reference: URL? {
        guard let path = ProcessInfo.processInfo.environment["WOL_LAUNCH_SPEED_REFERENCE"] else { return nil }
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        return real.contains("/application support/words of life") ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    /// As the app's launch was before the lane: nothing begun on a worker by `open`.
    private var asBefore: Bool { ProcessInfo.processInfo.environment["WOL_LAUNCH_SPEED_OLD"] == "1" }

    private var prefs: [String: Any] {
        guard let path = ProcessInfo.processInfo.environment["WOL_LAUNCH_SPEED_PREFS"], let data = FileManager.default.contents(atPath: path),
              let read = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [:] }
        return read
    }

    private func ms<T>(_ work: () throws -> T) rethrows -> (T, Double) {
        let began = DispatchTime.now().uptimeNanoseconds
        let value = try work()
        return (value, Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
    }
    private func say(_ name: String, _ value: Double) { print(String(format: "PROBE %@ = %.1f ms", name, value)) }
    @discardableResult private func part<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let before = counts()
        let (value, took) = try ms(work)
        total += took
        let moved = moved(before)
        say(name + (moved.isEmpty ? "" : " [\(moved)]"), took)
        return value
    }
    private static let counters = ["sermonVisibleComputed", "sermonShownPiecesComputed", "leafRuleSourcesBuilt", "leafIndexBuilt", "writingChangesFetched",
                                   "placePieceFetches", "flagRegionsWorkedOut", "leafPageBuilds", "leafBlocksWorkedOut",
                                   "pageWritingBlocksWorkedOut", "layoutBuilds", "everyNoteRead"]
    private func counts() -> [String: Int] { Dictionary(Self.counters.map { ($0, ReaderWork.count(of: $0)) }, uniquingKeysWith: { a, _ in a }) }
    private func moved(_ before: [String: Int]) -> String {
        let now = counts()
        return Self.counters.compactMap { name in (now[name] ?? 0) == (before[name] ?? 0) ? nil : "\(name)+\((now[name] ?? 0) - (before[name] ?? 0))" }.joined(separator: " ")
    }

    /// The store, the library, the reference stores and the model, as `App.init` makes them, each timed when
    /// `timed`. Local only, whatever the build: a copy never syncs.
    private func open(timed: Bool = false) throws {
        let folder = try privateCopy()
        func step<T>(_ name: String, _ work: () throws -> T) rethrows -> T { try timed ? part(name, work) : work() }
        let schema = (try? String(contentsOf: Store.schemaFile(folder.appending(path: "Study.store")), encoding: .utf8)) == Store.fingerprint(Schema(StudySchema.models))
        let (opened, _, problem) = step("store: Store.makeContainer (local: no CloudKit; schema \(schema ? "as kept" : "CHANGED, so copied and migrated"))") {
            Store.makeContainer(folder: folder)
        }
        XCTAssertNil(problem)
        container = opened
        // As App.init: which files are missing, begun on a worker now that the store is open.
        if !asBefore { DrawingFiles.begin(opened) }
        _ = step("store: HandwritingIndex") { HandwritingIndex(folder: folder) }
        let library = try step("library: Library(path:)") { try Library(path: folder.appending(path: "Library.sqlite").path) }
        let home = reference
        if timed { print("PROBE reference files: \(home == nil ? "NONE (empty reference stores)" : "copies")") }
        let at = home ?? folder.appending(path: "no-reference", directoryHint: .isDirectory)
        let data = step("model: ReferenceData (seven files, variants)") { ReferenceData(folder: at) }
        let vault = step("model: VaultData") { VaultData(folder: at) }
        let open = step("model: OpenLibrary") { OpenLibrary(folder: at) }
        let sermons = step("model: Sermons") { Sermons(folder: at) }
        let books = step("model: Books") { Books(folder: at) }
        let subjects = step("model: Subjects") { Subjects(folder: at) }
        let syntax = step("model: SyntaxData") { SyntaxData(folder: at) }
        let meaning = step("model: Meaning") { Meaning(folder: at, store: folder) }
        suite = "wol-launch-speed-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        if let place = try? JSONEncoder().encode(AppModel.Location(book: book, chapter: chapter)) { defaults.set(place, forKey: "location") }
        if timed {
            // What `refreshLibrary` reads, cold, before the init that would read it: the init's own time is the rest.
            part("model: refreshLibrary's library.books()") { _ = library.books() }
            part("model: refreshLibrary's library.chapter (loadChapter)") { _ = library.chapter(book, chapter) }
        }
        model = step("model: AppModel.init, the rest (the pulse, the shelf, reader options, refreshLibrary warm)") {
            AppModel(library: library, context: opened.mainContext, defaults: defaults, keepsArchive: false, reference: data, vault: vault,
                     openLibrary: open, sermons: sermons, classicBooks: books, subjects: subjects, syntax: syntax, meaning: meaning)
        }
        XCTAssertEqual(model.location.book, book)
        XCTAssertEqual(model.location.chapter, chapter)
        // As App.init: the books that are one book, on a worker beside what follows.
        if !asBefore { model.warmAliases() }
    }

    /// What `restoreTabs` does with the tabs the exported preferences name (BookSession.swift): each book's
    /// place read, its session made and turned to its page; the Bibles this device has; the tiles decoded.
    @discardableResult private func replayTabs() -> [BookSession] {
        let prefs = prefs
        var sessions: [BookSession] = []
        for resource in prefs["readingTabs"] as? [String] ?? [] {
            if let page = SermonItems.page(resource) {
                if model.shelf.page(page) != nil { sessions.append(model.sermonTabSession(page)) }
                continue
            }
            guard let id = Reading.BookID(resource: resource) else { continue }
            let place = model.readingPlace(id)
            guard let start = place.map({ Reading.PageID(book: id, key: $0.key, number: $0.number) }) ?? model.shelf.firstPage(id) else { continue }
            let session = BookSession(book: id, page: start, shelf: model.shelf, follow: model.followDefault(id))
            if let place { session.go(to: start, paragraph: place.paragraph) }
            sessions.append(session)
        }
        _ = model.openLibrary.readingChoices()
        let tiles = (prefs["readingTabs.tiles"] as? Data).flatMap { try? JSONDecoder().decode(Tiles.self, from: $0) }
        print("PROBE tabs in the preferences: \(sessions.count) book tabs restored, \(tiles?.allTabs.count ?? 0) tabs in \(tiles?.tiles.count ?? 0) tiles")
        return sessions
    }

    /// `holdLaunch`'s reads without its timer (which would end the hold and run the upkeep in this process).
    private func keptWords(timed: Bool = false) {
        let read = { let kept = MentionWords.read(in: self.folder!); self.model.mentionWords = kept; self.model.adoptDrawingWords(kept); return kept }
        let kept = timed ? part("warm: holdLaunch's kept words (MentionWords.read, adoptDrawingWords)", read) : read()
        if timed { print("PROBE kept words for \(kept.notes.count) notes, \(kept.drawings.count) drawings") }
    }

    /// `warmWriting`, then the worker's head start with the main thread held as the launch holds it (no
    /// main-actor task runs meanwhile). Returns how long the worker took to decode every piece, if it did.
    private func warm() -> Double? {
        let began = DispatchTime.now().uptimeNanoseconds
        model.warmWriting()
        let asked = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
        say("warm: warmWriting on the main thread (missing files, the fetch, every piece's bytes)", asked)
        if let head = ProcessInfo.processInfo.environment["WOL_LAUNCH_SPEED_HEAD"].flatMap(Double.init) {
            Thread.sleep(forTimeInterval: head)
            let done = LaunchPhases.report().marks[.warmed]
            print(String(format: "PROBE the worker's head start: %.2f s; every piece decoded by then: %@", head, done == nil ? "no" : "yes"))
            return done.map { $0 * 1000 }
        }
        var waited = 0.0
        while LaunchPhases.report().marks[.warmed] == nil, waited < 60 { Thread.sleep(forTimeInterval: 0.01); waited += 0.01 }
        let done = LaunchPhases.report().marks[.warmed]
        if let done { say("the worker decoded every piece (from the launch's begin; the layout waited for it)", done * 1000) }
        return done.map { $0 * 1000 }
    }

    private func spans(_ label: String) {
        let report = LaunchPhases.report()
        for span in LaunchPhases.Span.allCases {
            guard let spent = report.spans[span] else { continue }
            print(String(format: "PROBE %@ span %@ = %.1f ms (%d)", label, span.name, spent.seconds * 1000, spent.count))
        }
        let c = report.counts
        print("PROBE \(label) counts: main pieces \(c[.mainPieces] ?? 0), main elements \(c[.mainElements] ?? 0), worker pieces \(c[.workerPieces] ?? 0)")
    }

    // MARK: 1. App.init, part by part

    /// `WordsOfLifeApp.init` in its order, each part cold: the store, the library, the eight reference stores,
    /// the model, the tabs, the kept words, and the warm step split into the missing-file check, the fetch of
    /// every piece and every piece's bytes.
    func testAppInitPartByPart() throws {
        try open(timed: true)
        part("model: restoreTabs, replayed from the preferences") { _ = replayTabs() }
        let model = total
        say("App.init to `model` (store, library, reference stores, the model, the tabs)", total)
        keptWords(timed: true)
        let lost = part("warm: DrawingFiles.missingPieces (the scan of the store's piece table, or the wait for the worker's)") { DrawingFiles.missingPieces(in: context) }
        let rows = part("warm: the fetch of every WritingPiece") { actions.readableWritingPieces() }
        let bytes = part("warm: every piece's bytes read (`elements`, kept outside the row for the big ones)") { rows.map { (uid: $0.uid, bytes: $0.elements) } }
        print("PROBE pieces: \(rows.count) readable, \(lost.count) with a missing file, \(bytes.reduce(0) { $0 + $1.bytes.count } / 1024) KB of elements, \(rows.filter { $0.sessionUID != nil }.count) of a sermon")
        let drawings = part("ready: DrawingFiles.missing (drawings)") { DrawingFiles.missing(in: context) }
        XCTAssertTrue(drawings.isEmpty, "the copy is whole")
        say("App.init, what was timed, in all", total)
        say("of it after `model`", total - model)
        // Not timed here: FeatureUse.start, watchSync, the recoveries, startKeepingWork/Places, catchUp and
        // ReferenceSync.start (observers, timers and the real iCloud folder).
        // What decoding costs when the main thread has to do it (the worker not there yet).
        let (elements, decode) = ms { bytes.reduce(0) { $0 + PieceElements.read($1.uid, $1.bytes).count } }
        say("for scale: every piece's elements decoded on one thread (\(elements) elements)", decode)
    }

    // MARK: 2. The first layout, whole

    /// The first layout of the restored chapter as a launch makes it (`ReaderView.chapterText` →
    /// `AppModel.layout`), with the launch's own spans read back (`LaunchPhases`): the kept words in place,
    /// the warm worker given its head start. Then a second layout, and the marks alone.
    func testTheFirstLayoutAsALaunchMakesIt() throws {
        try open()
        replayTabs()
        keptWords()
        LaunchPhases.begin(before: 0, keeping: nil)
        _ = warm()
        let chapter = try XCTUnwrap(model.chapter)
        let before = counts()
        let (_, cold) = ms { model.layout(chapter, dark: false) }
        say("the first layout of the restored chapter [\(moved(before))]", cold)
        spans("first layout")
        let blocks = model.pageWritingBlocks()
        print("PROBE the chapter: \(chapter.verses.count) verses, \(blocks.count) blocks of writing, \(blocks.filter { $0.sermonUID != nil }.count) sermon marks, \(model.marksInChapter().count) marks, \(model.notesInChapter().count) notes")
        say("layout again, nothing changed", ms { model.layout(chapter, dark: false) }.1)
        LaunchPhases.close()
        print("PROBE context.hasChanges after the first layout: \(context.hasChanges)")
    }

    // MARK: 3. The sermon marks, stage by stage

    /// The first layout's parts in the order `textInputs` reaches them, and `sermonMarkBlocks` taken apart in
    /// the order it works: each part pays for what the ones before it left unread.
    func testTheSermonMarksInsideTheFirstLayout() throws {
        try open()
        keptWords()
        LaunchPhases.begin(before: 0, keeping: nil)
        _ = warm()
        total = 0
        part("layout 1: marksInChapter, notesInChapter") { _ = model.marksInChapter(); _ = model.notesInChapter() }
        let words = part("layout 2a: mentions, every note's words (lookup)") { model.lookup().words.count }
        part("layout 2b: mentions, the attachments' lookup") { _ = model.attachmentLookup() }
        let named = part("layout 2c: mentions, the references scanned in each note's words (noteMentions, the kept handwriting words)") { model.noteMentions().count }
        part("layout 2d: mentions, the chapter's verses counted (mentionedVersesInChapter)") { _ = model.mentionedVersesInChapter() }
        print("PROBE mentions: \(words) notes' words, \(named) notes naming a passage")
        let leaves = part("layout 3: leafBlocks (span leaves)") { model.leafBlocks(book: book, chapter: chapter) }
        let afterLeaves = total
        let cache = LeafMigrationCache.of(context)
        print("PROBE after leafBlocks (\(leaves.count) leaf blocks): the reading kept \(cache.reading != nil), its rule sources kept \(cache.ruleSources != nil), the visible set kept \(cache.sermonVisible != nil)")

        // sermonMarkBlocks, in its own order.
        let rows = part("marks a: the fetch of every piece again (readableWritingPieces; not part of the call when the reading is kept)") { actions.readableWritingPieces() }
        total = afterLeaves
        let index = part("marks b: the leaf index (coverage: which pieces are accepted)") { cache.index(actions) }
        _ = index
        let reading = part("marks c: acceptedLeafReading (every piece and change as the rule reads them)") { actions.acceptedLeafReading() }
        let sources = part("marks d: acceptedLeafRuleSources (every piece converted, whose each element is)") { actions.acceptedLeafRuleSources() }
        let sermonRows = rows.filter { $0.sessionUID != nil }
        let noted = Set(sermonRows.compactMap(\.noteUID))
        let given = part("marks e: the pieces the rule is given (drawable, sermonPieceVisible: a note fetched per piece that names one)") {
            sources.pieces { WritingRule.drawable($0) && actions.sermonPieceVisible($0) }
        }
        print("PROBE the rule is given \(given.count) pieces of \(sources.pieces.count) (\(given.reduce(0) { $0 + $1.elements.count }) elements of \(sources.pieces.reduce(0) { $0 + $1.elements.count })); \(sermonRows.count) sermon pieces, \(sermonRows.filter { $0.noteUID != nil }.count) naming one of \(noted.count) notes; \(sources.changes.count) changes naming \(sources.changes.reduce(0) { $0 + $1.elementIDs.count }) ids; \(given.reduce(0) { $0 + $1.replaces.count }) replacing elements")
        let shown = part("marks f: WritingRule.shown over them (the walk; the study's erased bodies once per note among the copied)") {
            WritingRule.shown(pieces: given, sources: sources)
        }
        let visible = Set(shown.map(\.id))
        let shownPieces = part("marks g: the pieces with a stroke shown (each sermon piece's elements against the set)") {
            Set(reading.pieces.filter { $0.sessionUID != nil && $0.placeKind != "scroll" && $0.elementList.contains(where: { visible.contains($0.id) }) }.map(\.uid))
        }
        cache.sermonVisible = visible; cache.sermonVisiblePieces = shownPieces
        let blocks = part("marks h: the rest of sermonMarkBlocks, the set handed over (each piece's sermon, leaf and place; the listening moments)") {
            actions.sermonMarkBlocksOfTheStudy(book: book, chapter: chapter, length: { [weak model] in model?.listeningLength($0) })
        }
        print("PROBE \(shown.count) elements shown, \(shownPieces.count) pieces with one, \(blocks.count) sermon marks on the chapter, \(Set(blocks.compactMap(\.sermonUID)).count) sermons")
        say("sermonMarkBlocks, its stages b to h in all", total - afterLeaves)

        // The rule's own parts, everything it reads now warm (each a median of five).
        func median(_ work: () -> Void) -> Double { (0..<5).map { _ in ms(work).1 }.sorted()[2] }
        let copied = WritingRule.copiedIDs(pieces: given, owners: sources.owners)
        let notes = Set(given.filter { $0.elements.contains(where: { copied.contains($0.id) }) }.map { $0.noteUID ?? "" })
        print("PROBE the rule: \(copied.count) copied ids, in pieces of \(notes.count) notes (one erased-bodies pass over the study for each)")
        say("rule, warm: sermonPieceVisible over the sermon pieces", median { _ = sources.pieces { WritingRule.drawable($0) && self.actions.sermonPieceVisible($0) } })
        say("rule, warm: copiedIDs", median { _ = WritingRule.copiedIDs(pieces: given, owners: sources.owners) })
        say("rule, warm: one erased-bodies pass over the study (not kept)", median { _ = WritingRule.erasedBodies(pieces: sources.pieces, changes: sources.changes, excludingNote: notes.first ?? nil) })
        say("rule, warm: shown again (the erased bodies kept by the sources: the walk and its tables)", median { _ = WritingRule.shown(pieces: given, sources: sources) })
        say("rule, warm: the pieces-with-a-stroke filter", median {
            _ = Set(reading.pieces.filter { $0.sessionUID != nil && $0.placeKind != "scroll" && $0.elementList.contains(where: { visible.contains($0.id) }) }.map(\.uid))
        })
        say("the study's marks warm (the set kept)", median { _ = self.actions.sermonMarkBlocksOfTheStudy(book: self.book, chapter: self.chapter) })
        cache.sermonVisible = nil; cache.sermonVisiblePieces = nil
        say("the study's marks with the set dropped, everything else kept (after a patched save)", ms { _ = actions.sermonMarkBlocksOfTheStudy(book: book, chapter: chapter) }.1)
        say("sermonMarkBlocks as the page asks (who could mark the chapter first)", median { _ = self.actions.sermonMarkBlocks(book: self.book, chapter: self.chapter) })

        // The rest of the first layout.
        let chapter = try XCTUnwrap(model.chapter)
        total = 0
        part("layout 5: the rest (the rooms, the chapter's text)") { _ = model.layout(chapter, dark: false) }
        spans("rest of layout")
        LaunchPhases.close()
    }

    /// The study-wide reading the marks (or the first leaf) build, part by part and cold, the warm worker done:
    /// what is a fetch, what is decoding of rows that never change (a worker could have done it from their
    /// bytes), and what is the coverage index.
    func testTheStudyWideReadingPartByPart() throws {
        try open()
        keptWords()
        LaunchPhases.begin(before: 0, keeping: nil)
        _ = warm()
        total = 0
        let cache = LeafMigrationCache.of(context)
        let rows = part("reading 1: the fetch of every piece (its second: warmWriting made the first)") { actions.readableWritingPieces() }
        _ = part("reading 2: the fetch of every piece once more (the index makes a third)") { actions.readableWritingPieces() }
        let revisions = part("reading 3: the fetch of every note revision (the index's)") { actions.fetch(NoteRevision.self) }
        part("reading 4: the leaf index, its fetches paid [leaf moves proved from the kept proofs]") { _ = cache.index(actions) }
        let changes = part("reading 5: the fetch of every writing change") { actions.studyWritingChanges() }
        let converted = part("reading 6: every change as the rule reads it (its ids decoded from JSON)") { changes.map(WritingRule.change) }
        let pieces = part("reading 7: the accepted pieces (the index asked of each)") { actions.acceptedLeafPieces(rows) }
        part("reading 8: the accepted changes") { _ = actions.acceptedLeafChanges(changes) }
        part("reading 9: acceptedLeafReading itself, its parts paid (the trashed notes)") { _ = actions.acceptedLeafReading() }
        let replaced = part("reading 10: every piece's replacements decoded from JSON") { pieces.reduce(0) { $0 + $1.replaces.count } }
        let rule = part("reading 11: every piece as the rule reads it (its elements already decoded)") { pieces.map(WritingRule.piece) }
        part("reading 12: whose each element is (owners)") { _ = WritingRule.owners(of: rule) }
        part("reading 13: acceptedLeafRuleSources itself (11 and 12 again: it keeps its own)") { _ = actions.acceptedLeafRuleSources() }
        print("PROBE \(rows.count) pieces (\(pieces.count) accepted), \(revisions.count) note revisions, \(changes.count) changes naming \(converted.reduce(0) { $0 + $1.elementIDs.count }) ids, \(replaced) replacing elements")
        say("the study-wide reading, in all", total)
        LaunchPhases.close()
    }

    /// What could put a sermon mark on the chapter, asked of the rows alone (the pitch's first change, tried
    /// here without changing the app): the sermons whose main passage is the chapter, the sermon leaves anchored
    /// in it, the sermon pieces off a leaf anchored in it. None: `sermonMarkBlocks` has nothing to make, and
    /// the study-wide reading isn't its to build.
    func testWhoCouldMarkTheChapter() throws {
        try open()
        keptWords()
        LaunchPhases.begin(before: 0, keeping: nil)
        _ = warm()
        total = 0
        let before = counts()
        let could = part("candidates: who could mark the chapter (`sermonMarkCandidates`, cold)") { actions.sermonMarkCandidates(book: book, chapter: chapter) }
        print("PROBE the chapter could be marked: \(could) [\(moved(before))]")
        say("candidates again, warm", ms { _ = actions.sermonMarkCandidates(book: book, chapter: chapter) }.1)
        let asked = part("sermonMarkBlocks as the page asks") { actions.sermonMarkBlocks(book: book, chapter: chapter) }
        print("PROBE sermon marks on the chapter: \(asked.count)")

        // The lane's rule over every chapter of the Bible, on his own study: nothing could mark a chapter only
        // when the study's writing marks nothing there, and the page's answer is the study's.
        var marked = 0, withCandidates = 0, missed = 0, differing = 0, chapters = 0
        let (_, all) = ms {
            for b in model.books {
                for c in 1...max(1, b.chapters) {
                    chapters += 1
                    let whole = actions.sermonMarkBlocksOfTheStudy(book: b.name, chapter: c)
                    let any = actions.sermonMarkCandidates(book: b.name, chapter: c)
                    if !whole.isEmpty { marked += 1 }
                    if any { withCandidates += 1 }
                    if !whole.isEmpty && !any { missed += 1 }
                    if actions.sermonMarkBlocks(book: b.name, chapter: c).map(\.uid) != whole.map(\.uid) { differing += 1 }
                }
            }
        }
        print("PROBE every chapter: \(chapters) chapters, \(marked) with a sermon mark, \(withCandidates) that could be marked, \(missed) marked that could not, \(differing) where the page's answer isn't the study's")
        say("every chapter asked both ways", all)
        XCTAssertEqual(missed, 0, "a chapter with a sermon mark that nothing could make")
        XCTAssertEqual(differing, 0, "the page's marks are the study's")
        LaunchPhases.close()
    }

    // MARK: After the first frame

    /// Every pass of the main run loop from the first layout until the launch has settled, as the app runs
    /// them once the first frame is handed over: the hold ended (`endLaunchHold`: the upkeep, the system
    /// surfaces, the kept words checked), the leaf move begun (`finishLeafStartup`), the warm reads in the
    /// first quiet moment (`warmSoon`). What he would feel as a page that doesn't answer is the longest pass.
    /// `TEST_RUNNER_WOL_LAUNCH_SPEED_SETTLE=<seconds>` is how long it watches (12: the warm reads start at 8).
    func testEveryPassAfterTheFirstFrame() async throws {
        try open()
        replayTabs()
        AppModel.warmsInTests = true
        defer { AppModel.warmsInTests = false }
        LaunchPhases.begin(before: 0, keeping: nil)
        model.holdLaunch(folder: folder)
        _ = warm()
        model.defersLeafStartup = true
        let chapter = try XCTUnwrap(model.chapter)
        var before = counts()
        let (_, first) = ms { model.layout(chapter, dark: false) }
        say("the first layout [\(moved(before))]", first)
        let cache = LeafMigrationCache.of(context)
        print("PROBE at the first frame: the index built \(cache.coverage != nil), the reading kept \(cache.reading != nil), its rule sources kept \(cache.ruleSources != nil)")

        // The frame handed over.
        let meter = PassMeter(counts: { [unowned self] in self.counts() })
        meter.start()
        model.endLaunchHold()
        let leaves = Task { await model.finishLeafStartup() }
        let settle = ProcessInfo.processInfo.environment["WOL_LAUNCH_SPEED_SETTLE"].flatMap(Double.init) ?? 12
        try await Task.sleep(for: .seconds(settle))
        await leaves.value
        meter.stop()
        let passes = meter.passes.filter { $0.ms >= 10 }
        for pass in passes {
            let names = Self.counters.compactMap { name in (pass.after[name] ?? 0) == (pass.before[name] ?? 0) ? nil : "\(name)+\((pass.after[name] ?? 0) - (pass.before[name] ?? 0))" }.joined(separator: " ")
            print(String(format: "PROBE pass at %.2f s: %.0f ms%@", pass.at, pass.ms, names.isEmpty ? "" : " [" + names + "]"))
        }
        say("after the frame: the longest pass", meter.passes.map(\.ms).max() ?? 0)
        say("after the frame: every pass of 10 ms or more, in all (\(passes.count) passes)", passes.reduce(0) { $0 + $1.ms })
        say("after the frame: every pass, in all", meter.passes.reduce(0) { $0 + $1.ms })
        say("to settled: the first layout and every pass after it", first + meter.passes.reduce(0) { $0 + $1.ms })
        spans("to settled")
        print("PROBE settled: the index built \(cache.coverage != nil), the reading kept \(cache.reading != nil), its rule sources kept \(cache.ruleSources != nil)")
        // Whoever asks first once it has settled (his first note, Today's questions, a sermon).
        before = counts()
        say("then the first ask of the reading's rule sources [\(moved(before))]", ms { _ = actions.acceptedLeafRuleSources() }.1)
        LaunchPhases.close()
    }

    // MARK: 4. What the first window asks of the model

    /// The reads the first window's build makes of the model before the first layout, where they can be made
    /// without a window: the sidebar's rows, the sermon cards, each restored book tab's first page laid out.
    /// What building the views themselves costs (SwiftUI's own work, UIKit's text views, PencilKit) is not here.
    func testWhatTheFirstWindowAsksOfTheModel() throws {
        try open()
        let sessions = replayTabs()
        keptWords()
        LaunchPhases.begin(before: 0, keeping: nil)
        let began = DispatchTime.now().uptimeNanoseconds
        model.warmWriting()
        say("warm: warmWriting on the main thread", Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
        total = 0
        part("sidebar: the notes' count (railCount)") { _ = model.railCount(NoteFilter(), notesOnly: true) }
        part("sidebar: drafts, topic studies, bookmarks, the Trash's count") {
            _ = model.drafts(); _ = model.topicStudies(); _ = model.bookmarks(); _ = model.trashed().count
        }
        let aliases = part("sidebar: the books that are one book (bookAliases: Catalog.aliasMap over the whole shelf)") { model.bookAliases.count }
        let places = part("sidebar: the reading places, the aliases paid") { Array(model.readingPlaces().prefix(6)) }
        part("sidebar: the places' titles (the shelf asked of each)") {
            for place in places {
                if let page = model.placeSermon(place) { _ = model.sermonTitle(page) }
                _ = model.placeTitles(place)
            }
        }
        print("PROBE \(aliases) aliases, \(places.count) reading places shown")
        part("sidebar: recent places elsewhere") { _ = model.recentElsewhere(most: 3) }
        part("sidebar: the sermon cards' reads (every note; the notes' words)") { _ = actions.fetch(Note.self).count; _ = actions.sermons().count }
        let cards = part("sidebar: the sermon cards, those paid") { model.sermonCards() }
        print("PROBE \(cards.count) sermon cards")
        for (n, session) in sessions.enumerated() {
            part("tab \(n + 1): a restored book tab's first page laid out") { _ = model.layout(session, dark: false) }
        }
        part("reader: besideCovered, chapterExtras") {
            _ = model.besideCovered()
            if let chapter = model.chapter { _ = model.chapterExtras(chapter) }
        }
        say("the window's reads of the model, in all", total)
        let waited = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
        print(String(format: "PROBE the worker had %.0f ms by here; every piece decoded: %@", waited, LaunchPhases.report().marks[.warmed] == nil ? "no" : "yes"))
        LaunchPhases.close()
    }
}

/// Each pass of the main run loop, from its wake to its going back to wait, with what the counters read at
/// each end (the probe's own; `TimingLog` watches the same two moments in the app).
@MainActor private final class PassMeter {
    struct Pass { var at: Double; var ms: Double; var before: [String: Int]; var after: [String: Int] }
    private(set) var passes: [Pass] = []
    private var observers: [CFRunLoopObserver] = []
    private var began: UInt64 = 0, woke: UInt64 = 0
    private var before: [String: Int] = [:]
    private let counts: () -> [String: Int]
    init(counts: @escaping () -> [String: Int]) { self.counts = counts }

    func start() {
        began = DispatchTime.now().uptimeNanoseconds
        woke = began
        before = counts()
        let wakes = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.woke = DispatchTime.now().uptimeNanoseconds
                self.before = self.counts()
            }
        }
        let sleeps = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.close() }
        }
        for observer in [wakes, sleeps].compactMap({ $0 }) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }
    }

    private func close() {
        guard woke != 0 else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        passes.append(Pass(at: Double(woke - began) / 1_000_000_000, ms: Double(now - woke) / 1_000_000, before: before, after: counts()))
        woke = 0
    }

    func stop() {
        close()
        for observer in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observers = []
    }
}
