import SwiftData
import XCTest

/// Comprehensive baseline and A/B benchmark for button clicks and loading pages across Words of Life,
/// run on a frozen private copy of a real study + reference DB copies (never the real study).
///
///     TEST_RUNNER_WOL_APP_SPEED_COPY=<cloned frozen study folder>
///     TEST_RUNNER_WOL_APP_SPEED_REF=<folder of reference *.sqlite3 copies>
///
/// Prints `PROBE <name> = <wall> ms (cpu <cpu> ms)` for `native/tools/bench-probe.sh`.
@MainActor final class AppSpeedBenchTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!
    private var library: Library!
    private var folder: URL!
    private var refFolder: URL!
    private var suite = ""

    override func tearDown() async throws {
        if !suite.isEmpty { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    private func cpuMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    @discardableResult
    private func timed<T>(_ work: () throws -> T) rethrows -> (T, wall: Double, cpu: Double) {
        let began = CFAbsoluteTimeGetCurrent(), cpu = cpuMs()
        let value = try work()
        return (value, (CFAbsoluteTimeGetCurrent() - began) * 1000, cpuMs() - cpu)
    }

    private func say(_ name: String, wall: Double, cpu: Double) {
        print(String(format: "PROBE %@ = %.2f ms (cpu %.2f ms)", name, wall, cpu))
    }

    private func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        return s[s.count / 2]
    }

    private func bench(_ name: String, rounds: Int = 5, _ work: () throws -> Void) rethrows {
        var walls: [Double] = [], cpus: [Double] = []
        for _ in 0..<rounds {
            let (_, w, c) = try timed(work)
            walls.append(w); cpus.append(c)
        }
        say(name, wall: median(walls), cpu: median(cpus))
    }

    private func setupCopy() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["WOL_APP_SPEED_COPY"] else {
            throw XCTSkip("Run by hand on a scratch copy (TEST_RUNNER_WOL_APP_SPEED_COPY)")
        }
        let copyURL = URL(fileURLWithPath: path, isDirectory: true)
        let real = copyURL.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        XCTAssertFalse(real.contains("/application support/words of life"), "never the real study")
        guard !real.contains("/application support/words of life") else { throw XCTSkip("never the real study") }
        folder = copyURL

        if let refPath = env["WOL_APP_SPEED_REF"] {
            let refURL = URL(fileURLWithPath: refPath, isDirectory: true)
            let realRef = refURL.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
            XCTAssertFalse(realRef.contains("/application support/words of life"), "never real ref folder")
            refFolder = refURL
        } else {
            refFolder = copyURL.appending(path: "no-reference", directoryHint: .isDirectory)
        }

        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        library = try Library(path: folder.appending(path: "Library.sqlite").path)

        let (_, refWall, refCpu) = timed {
            _ = ReferenceData(folder: refFolder)
            _ = VaultData(folder: refFolder)
            _ = OpenLibrary(folder: refFolder)
            _ = Sermons(folder: refFolder)
            _ = Books(folder: refFolder)
            _ = Subjects(folder: refFolder)
            _ = SyntaxData(folder: refFolder)
            _ = Meaning(folder: refFolder, store: folder)
        }
        say("01.launch.referenceStoresInit", wall: refWall, cpu: refCpu)

        let ref = ReferenceData(folder: refFolder)
        let vault = VaultData(folder: refFolder)
        let open = OpenLibrary(folder: refFolder)
        let sermons = Sermons(folder: refFolder)
        let books = Books(folder: refFolder)
        let subjects = Subjects(folder: refFolder)
        let syntax = SyntaxData(folder: refFolder)
        let meaning = Meaning(folder: refFolder, store: folder)

        suite = "wol-app-speed-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        if let place = try? JSONEncoder().encode(AppModel.Location(book: "Romans", chapter: 8)) {
            defaults.set(place, forKey: "location")
        }

        let (m, initWall, initCpu) = timed {
            AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                     reference: ref, vault: vault, openLibrary: open, sermons: sermons,
                     classicBooks: books, subjects: subjects, syntax: syntax, meaning: meaning)
        }
        model = m
        say("02.launch.appModelInit", wall: initWall, cpu: initCpu)
    }

    func testAllButtonsAndPages() async throws {
        try setupCopy()
        let actions = model.actions
        let chapter8 = try XCTUnwrap(model.chapter)

        // 03. First layout of Romans 8
        let (_, layWall, layCpu) = timed { _ = model.layout(chapter8, dark: false) }
        say("03.page.readerFirstLayout", wall: layWall, cpu: layCpu)

        // 04. Next & Prev chapter click (location + layout)
        bench("04.click.chapterTurn", rounds: 5) {
            model.location = .init(book: "Romans", chapter: 9)
            if let ch = model.chapter { _ = model.layout(ch, dark: false) }
            model.location = .init(book: "Romans", chapter: 8)
            if let ch = model.chapter { _ = model.layout(ch, dark: false) }
        }

        // 05. Verse click + SelectionBar state (simulates SelectionBar 7-branch ViewThatFits cost)
        model.location = .init(book: "Romans", chapter: 8)
        bench("05.click.selectVerseAndBar", rounds: 5) {
            model.selection = .init(start: 1, end: 1)
            for _ in 0..<7 {
                _ = model.marksOnSelection()
                _ = actions.studyBoards()
            }
            _ = actions.presets()
            _ = model.selectedAnchor()
            _ = model.plainQuote()
        }

        // 06. Highlight & Unhighlight click (incl. record(before:after:))
        model.selection = .init(start: 4, end: 4)
        bench("06.click.highlightAndUndo", rounds: 5) {
            _ = model.highlight("gold")
            if let last = actions.latestHighlightAction() {
                _ = try? actions.undo(last)
            }
        }
        model.selection = nil

        // 07. Word tap -> Word Card + senses + parts
        let layout8 = model.layout(chapter8, dark: false).layout
        if let spot = layout8.word(verse: 1, number: 5) ?? layout8.word(verse: 1, number: 1) {
            bench("07.click.wordTapCard", rounds: 5) {
                if let card = model.wordCard(spot), let firstWord = card.linked.first?.word ?? card.verseWords.first {
                    _ = model.openLibrary.senses(firstWord.strong, at: ReferenceData.Place(book: "Romans", chapter: 8, verse: 1))
                    _ = model.reference.parts(firstWord.strong)
                }
            }
        }

        // 08. Word Study open (common Greek word G2316 theos: 1300+ uses)
        bench("08.page.wordStudyOpen", rounds: 3) {
            let strong = "G2316"
            for bible in Renderings.Bible.allCases {
                if bible == .bsb {
                    _ = model.openLibrary.bsbRenderingBreakdown(strong, order: model.bookOrder)
                } else {
                    _ = model.reference.renderingBreakdown(strong, bible: bible, order: model.bookOrder)
                }
            }
            let uses = model.reference.uses(strong)
            _ = model.reference.usage(strong)
            _ = model.openLibrary.senses(strong)
            _ = model.reference.parts(strong)
            _ = model.openLibrary.articles(strong: strong)
            _ = model.notes(on: uses.map { ReferenceData.Place(book: $0.book, chapter: $0.chapter, verse: $0.verse) })
        }

        // 09. Syntax word lookup (hits linguistics.sqlite3)
        bench("09.click.syntaxWord", rounds: 3) {
            _ = model.syntax.word(book: "Romans", chapter: 8, verse: 1, position: 1)
        }

        // 10. Every Work / Commentaries on Romans 8:1
        bench("10.page.everyWorkCommentaries", rounds: 3) {
            let comms = model.openLibrary.commentaries(book: "Romans", chapter: 8, start: 1, end: 1)
            for c in comms {
                for comment in c.comments {
                    _ = EveryWork.partOn(1, chapter: 8, in: comment.text)
                }
                _ = EveryWork.date(licence: c.source.licence)
            }
        }

        // 11. Cross refs + NT uses + Translations on Romans 8:28
        bench("11.page.crossRefsAndTranslations", rounds: 5) {
            _ = model.reference.crossReferences(book: "Romans", chapter: 8, start: 28, end: 28)
            _ = model.openLibrary.ntUses(book: "Isaiah", chapter: 53, start: 5, end: 5)
            _ = model.openLibrary.translations(book: "Romans", chapter: 8, start: 28, end: 28)
        }

        // 12. OpenLibrary.articles on Romans 8:1 (60x snippet)
        bench("12.page.openLibraryArticles", rounds: 3) {
            _ = model.openLibrary.articles(book: "Romans", chapter: 8, start: 1, end: 1)
        }

        // 13. Library Catalog build + filter/sort (simulates opening Library & typing/sorting)
        let (builtCatalog, catWall, catCpu) = timed {
            Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles.shared)
        }
        say("13.page.libraryCatalogBuild", wall: catWall, cpu: catCpu)

        let readingState = Catalog.ReadingState()
        bench("14.click.libraryFilterAndSort", rounds: 5) {
            var filter = Catalog.Filter()
            filter.text = "romans"
            let matched = builtCatalog.filter { Catalog.matches($0, filter, reading: readingState) }
            _ = Catalog.sorted(matched, by: .written, reading: readingState)
            _ = Catalog.sorted(builtCatalog, by: .author, reading: readingState)
            _ = Catalog.foldingSermons(builtCatalog)
        }

        // 15. ReadingShelf.info across 20 classic books (N+1 SQLite)
        let classicBooks = model.classicBooks.books().prefix(20)
        if !classicBooks.isEmpty {
            let freshShelf = ReadingShelf(classic: model.classicBooks, vault: model.vault, library: model.openLibrary)
            let (_, infoWall, infoCpu) = timed {
                for b in classicBooks {
                    _ = freshShelf.info(Reading.BookID(kind: .classic, id: b.id))
                }
            }
            say("15.page.libraryBookInfoNPlus1", wall: infoWall, cpu: infoCpu)
        }

        // 16. Open a commentary book page (Matthew Henry Romans 8)
        let mhBook = Reading.BookID(kind: .commentary, id: "matthew-henry")
        let mhPageID = Reading.PageID(book: mhBook, key: "Romans", number: 8)
        if model.shelf.page(mhPageID) != nil {
            bench("16.page.openCommentaryBookPage", rounds: 3) {
                if let p = model.shelf.page(mhPageID) {
                    _ = ChapterLayout(page: p, marks: [], notes: [], fontSize: 16, dark: false)
                }
            }
        }

        // 17. Today summary load + Calendar Reading Plan status (365-day calendar plan)
        let summaryCache = TodaySummaryCache()
        bench("17.page.todaySummaryLoad", rounds: 5) {
            summaryCache.load(actions, revision: model.revision + Int.random(in: 1...100000), day: model.today, memoryDue: 0)
        }

        let tracks365: [[String]] = (1...365).map { d in ["Gen.\(((d - 1) % 50) + 1)", "Ps.\(((d - 1) % 150) + 1)", "Matt.\(((d - 1) % 28) + 1)", "Rom.\(((d - 1) % 16) + 1)"] }
        let samplePlan = ReadingPlan(kind: "mcheyne", name: "M'Cheyne", tracks: tracks365, startOn: "2026-01-01", endOn: "2026-12-31")
        var fakeReads: [String: Set<String>] = [:]
        for ch in 1...50 { fakeReads["Genesis|\(ch)"] = ["2026-01-15", "2026-02-10"] }
        let chCounts = Dictionary(uniqueKeysWithValues: model.books.map { ($0.name, $0.chapters) })
        bench("18.page.todayReadingPlanStatus", rounds: 5) {
            _ = Daily.status(samplePlan, today: "2026-06-15", reads: fakeReads, chapters: chCounts)
        }

        // 19. Today Devotional redraw
        bench("19.page.todayDevotional", rounds: 5) {
            _ = model.openLibrary.devotional(day: "06-15")
        }

        // 20. Reading plan checkbox click (toggleRead + changed)
        bench("20.click.toggleRead", rounds: 5) {
            model.toggleRead(book: "Romans", chapter: 8)
            model.toggleRead(book: "Romans", chapter: 8)
        }

        // 21. Sidebar data queries (executed on every tab/chapter switch)
        bench("21.click.sidebarRefresh", rounds: 5) {
            let boards = actions.studyBoards()
            for b in boards.prefix(8) { _ = actions.boardBook(b) }
            _ = model.readingPlaces()
            _ = model.recentElsewhere(most: 3)
            _ = actions.fetch(Notebook.self)
            _ = actions.fetch(Tag.self)
            _ = model.sidebarShows(.manuscripts)
            _ = model.sidebarShows(.lessons)
            _ = model.sidebarShows(.sermonPreps)
        }

        // 22. StudyCommands menu bar queries (executed on every click/selection)
        bench("22.click.menuBarCommands", rounds: 5) {
            let arr = actions.arrangements()
            _ = actions.closedLayouts()
            for a in arr { _ = a.setup }
            for _ in 0..<8 { _ = model.selectedAnchor() }
            _ = model.todaysSermon
            _ = model.sermonToWriteIn
        }

        // 23. All Notes open + Search Notes + Sermon Groups
        bench("23.page.allNotesOpenAndSearch", rounds: 5) {
            let notes = model.allNotes(NoteFilter(view: "Notes"))
            _ = model.sermonGroups(notes)
            _ = model.allHighlights(NoteFilter(view: "Highlights"))
            _ = model.searchNotes(NoteFilter(query: "grace"), limit: 10)
        }

        // 24. Bible Search FTS5 ("love" and "lord")
        bench("24.page.searchBibleFTS5", rounds: 5) {
            _ = library.search("love")
            _ = library.bookCounts("love")
            _ = library.search("lord")
            _ = library.bookCounts("lord")
        }

        // 25. Sermon cards load
        bench("25.page.sermonCardsLoad", rounds: 5) {
            model.changed()
            _ = model.sermonCards()
        }

        // 26. Drawing Box open / Question leases on a real leaf with marks
        let flags = actions.fetch(QuestionFlag.self)
        if let sampleFlag = flags.first(where: { !($0.leafUID ?? "").isEmpty && !($0.pageUID ?? "").isEmpty }),
           let leafUID = sampleFlag.leafUID, let pageUID = sampleFlag.pageUID,
           let leaf = actions.leaf(leafUID) {
            bench("26.click.leafOpenAndLeases", rounds: 5) {
                _ = actions.leafPages(leaf)
                _ = actions.leafQuestionMarks(leaf, page: pageUID)
                _ = actions.questionLeases(onLeaf: leaf, page: pageUID)
            }
        }

        // 27. Study Boards load (all boards + single board lookup + cards/arrows/zones)
        let boards = actions.studyBoards()
        if let firstBoard = boards.first {
            bench("27.page.studyBoardLoad", rounds: 5) {
                _ = actions.studyBoards()
                _ = actions.studyBoard(firstBoard.uid)
                _ = actions.boardCards(firstBoard)
                _ = actions.boardArrows(firstBoard)
                _ = actions.boardZones(firstBoard)
                _ = actions.boardBook(firstBoard)
            }
        }

        // 28. Prayer page load + presentation + filter/selection
        bench("28.page.prayerLoadAndFilter", rounds: 5) {
            let prayerItems = actions.prayers()
            if let data = try? PrayerUI.load(actions) {
                _ = data.selected(prayerItems, filter: PrayerUI.Filter())
                for item in prayerItems.prefix(20) {
                    _ = data.hasPrayerEvidence(item.id, on: model.today)
                }
            }
            model.loadPrayerPresentation(at: .now)
        }

        // 29. Harmony parts + section load
        bench("29.page.harmonyLoad", rounds: 5) {
            let parts = model.openLibrary.harmonyParts()
            if let firstID = parts.first?.sections.first?.id {
                _ = model.openLibrary.harmonySection(firstID)
            }
        }

        // 30. Biblical Timeline O(N^2) filter simulation
        let allEvents = BiblicalTimeline.loadAll(reference: model.reference).events
        bench("30.page.timelineFilter", rounds: 5) {
            let shown = BiblicalTimeline.filter(allEvents, era: nil, query: "")
            for ev in shown {
                let sel = BiblicalTimeline.filter(allEvents, era: nil, query: "").first
                _ = ev.id == sel?.id
            }
        }

        // 31. MainSteps foreground pacing (12 sequential steps like Today/Prayer page open)
        let (_, msWall, msCpu) = await { () async -> (Void, Double, Double) in
            let began = CFAbsoluteTimeGetCurrent(), cpu = cpuMs()
            for _ in 0..<12 {
                await MainSteps.begin()
                MainSteps.ended()
            }
            return ((), (CFAbsoluteTimeGetCurrent() - began) * 1000, cpuMs() - cpu)
        }()
        say("31.page.mainSteps12FrontTasks", wall: msWall, cpu: msCpu)

        // 32. PassagePicker book inspection (noteVerses + readChapters + findWorks)
        bench("32.click.passagePicker", rounds: 5) {
            _ = actions.readDays()
            _ = model.findWorks("romans")
            let bookNotes = actions.fetch(Note.self, #Predicate { $0.book == "Romans" && $0.deletedAt == nil })
            for n in bookNotes.prefix(10) {
                _ = library.chapter("Romans", n.chapter)
            }
        }

        // 33. Archive snapshot on MainActor
        let (_, snapWall, snapCpu) = timed {
            _ = try? StudyExport.snapshot(container.mainContext)
        }
        say("33.bg.archiveSnapshotMainActor", wall: snapWall, cpu: snapCpu)

        // 34. Minor button: Clippings Keep Sheet collection picker (from ... menu -> Keep as clipping)
        bench("34.click.clippingCollections", rounds: 5) {
            _ = try? actions.clippingCollections()
        }

        // 35. Minor button: Preset review check + Style menu
        let allPresets = actions.presets()
        bench("35.click.presetReviewCheck", rounds: 5) {
            for p in allPresets { _ = actions.presetWasReviewed(p.uid) }
        }

        // 36. Minor button: Meaning name lookup across all live marks (SelectionBar / Notes list)
        let liveMarks = actions.liveMarks()
        bench("36.click.meaningNameAllMarks", rounds: 5) {
            for m in liveMarks.prefix(40) { _ = model.meaningName(m) }
        }

        // 37. Minor button: MeaningChips onAppear (useMeaningKey idempotency)
        bench("37.click.meaningChipsAppear", rounds: 5) {
            _ = try? actions.useMeaningKey()
        }

        // 38. Minor button: Layouts / Arrangements menu
        bench("38.click.layoutsMenu", rounds: 5) {
            let arr = actions.arrangements()
            for a in arr { _ = a.setup }
            _ = actions.closedLayouts()
        }

        // 39. Minor button: YourWriting filing notebook menu
        bench("39.click.filingNotebookMenu", rounds: 5) {
            let notebooks = actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
            let target = model.filingNotebookUID
            _ = notebooks.first { $0.uid == target }
        }

        // 40. Minor button: StudyHeatmap snapshot ink check
        let allInks = actions.fetch(ScriptureInk.self)
        bench("40.page.heatmapInkCheck", rounds: 5) {
            let brace = UInt8(ascii: "{")
            var count = 0
            for i in allInks where i.removedAt == nil && i.resource == StudyBible.id && !i.book.isEmpty && i.strokes.contains(brace) {
                count += 1
            }
            _ = count
        }
    }
}
