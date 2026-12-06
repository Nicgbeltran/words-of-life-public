import SwiftData
import XCTest

/// Wave 1's ways in (the merger, .local/w1/CROSS-LANE.md › Entry points, Sidebar rows, Role pages and
/// their guides, Today): the role methods' pages (StudyRoleHooks.pages), the front door's role pages,
/// and the sidebar's three new places. Each page found or made once, never a second.
@MainActor
final class WaveWiringTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    func makeModel() -> AppModel {
        let defaults = UserDefaults(suiteName: "WaveWiringTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let reading = Tiles.Tile(tabs: [Tiles.Tab.bible]), notes = Tiles.Tile(tabs: [Tiles.Tab.study])
        model.tiles = Tiles(root: .split(.columns, [.leaf(reading), .leaf(notes)], [0.7, 0.3]), active: reading.id)
        model.passingPlaces = []
        return model
    }

    var lastVerse: Int { library.chapter("Example", 1)?.verses.last?.number ?? 0 }

    func anchor(_ start: Int, _ end: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: start, end: end)
    }

    func run(_ id: String, _ model: AppModel, start: Int = 1, end: Int? = nil) throws -> StudyRun {
        let method = try XCTUnwrap(StudyWorkflows.builtIns.first { $0.id == id }, id)
        // Example 1:3 is missing from the test source, so a run's default passage is 1–2.
        return try model.actions.startWorkflow(method, anchor: anchor(start, end ?? 2))
    }

    // MARK: StudyRoleHooks

    func testEveryRoleMethodWithAPageHasItsHookAndInductiveHasNone() throws {
        let model = makeModel()
        let expected = ["builtin:sermon-prep": "Sermon preparation", "builtin:group-lesson": "Group lesson",
                        "builtin:whole-book": "Whole Book", "builtin:book-deep-dive": "Book Overview",
                        "builtin:topical": "Topic study", "builtin:trace-theme": "Topic study", "builtin:doctrine": "Doctrine"]
        for (id, page) in expected {
            let hook = try XCTUnwrap(StudyRoleHooks.hook(for: run(id, model)), id)
            XCTAssertEqual(hook.page, page, id)
            XCTAssertNotNil(hook.finish, "\(id) finishes into its page")
        }
        XCTAssertNil(StudyRoleHooks.hook(for: try run("builtin:inductive", model)), "Inductive marking has no page of its own")
        XCTAssertNil(StudyRoleHooks.hook(for: try run("builtin:read-closely", model)))
        // Every hooked method is one of the shipped role methods (no hook for a method that isn't there).
        XCTAssertTrue(Set(StudyRoleHooks.pages.keys).isSubset(of: Set(StudyWorkflows.roleMethodIDs)))
    }

    func testARunsPassageIsWhatPrepareASermonMakes() throws {
        // The whole chapter (built by hand: Example 1:3 is missing, so no anchor spans it).
        var whole = try anchor(1, 2); whole.end = lastVerse
        let some = try anchor(1, 2), one = try anchor(2, 2)
        XCTAssertEqual(StudyRoleHooks.passage(whole, lastVerse: lastVerse), PassageRef(book: "Example", chapter: 1))
        XCTAssertEqual(StudyRoleHooks.passage(some, lastVerse: lastVerse), PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        XCTAssertEqual(StudyRoleHooks.passage(one, lastVerse: lastVerse), PassageRef(book: "Example", chapter: 1, verse: 2))
        var sermon = whole; sermon.resource = "sermon:abc"
        XCTAssertNil(StudyRoleHooks.passage(sermon, lastVerse: lastVerse), "a sermon's page isn't a Bible passage")
        XCTAssertEqual(StudyRoleHooks.lessonPassage(some), LessonPassage(book: "Example", chapter: 1, start: 1, end: 2))
    }

    func testSermonPrepOpensOnePreparationOnTheRunsPassage() throws {
        let model = makeModel()
        let r = try run("builtin:sermon-prep", model)
        let hook = try XCTUnwrap(StudyRoleHooks.hook(for: r))
        hook.open(model, r)
        hook.finish?(model, r)
        hook.open(model, r)
        XCTAssertNil(model.problem)
        let preps = model.actions.sermonPreps()
        XCTAssertEqual(preps.count, 1, "found again, never a second")
        XCTAssertEqual(preps.first?.passage, PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2), "the run's verses, as Prepare a Sermon… makes them")
        XCTAssertTrue(model.tiles.contains(TabPage.sermonPrep(try XCTUnwrap(preps.first?.uid)).id))
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.sermonPrep(preps[0].uid).id }.count, 1, "one tab")
    }

    func testGroupLessonOpensOneLessonOnTheRunsPassage() throws {
        let model = makeModel()
        let r = try run("builtin:group-lesson", model, start: 1, end: 2)
        let hook = try XCTUnwrap(StudyRoleHooks.hook(for: r))
        hook.open(model, r)
        hook.finish?(model, r)
        XCTAssertNil(model.problem)
        let lessons = model.actions.lessons()
        XCTAssertEqual(lessons.count, 1, "never a second lesson")
        XCTAssertEqual(lessons.first?.passage, LessonPassage(book: "Example", chapter: 1, start: 1, end: 2))
        XCTAssertTrue(model.tiles.contains(TabPage.lesson(lessons[0].uid).id))
    }

    func testTopicalAndTraceAThemeFillOneTopicStudyEach() throws {
        let model = makeModel()
        let topical = try run("builtin:topical", model, start: 2, end: 2)
        let hook = try XCTUnwrap(StudyRoleHooks.hook(for: topical))
        hook.open(model, topical)
        hook.finish?(model, topical)
        XCTAssertNil(model.problem)
        var studies = model.actions.topicStudies().filter { $0.deletedAt == nil }
        XCTAssertEqual(studies.count, 1)
        XCTAssertEqual(studies.first?.title, topical.title)
        XCTAssertEqual(TopicStudies.items(studies[0]).map(\.reference), ["Example 1:2"], "its key verse, in the study")
        XCTAssertTrue(model.tiles.contains(TabPage.library(.study(studies[0].uid)).id))
        let theme = try run("builtin:trace-theme", model)
        StudyRoleHooks.hook(for: theme)?.open(model, theme)
        studies = model.actions.topicStudies().filter { $0.deletedAt == nil }
        XCTAssertEqual(studies.count, 2, "a study of its own for the theme")
        // The summary steps point at the topic study (CROSS-LANE: no summary note of their own).
        for (id, step) in [("builtin:topical", "summarize"), ("builtin:trace-theme", "line"), ("builtin:doctrine", "summary")] {
            let s = try XCTUnwrap(StudyWorkflows.roleBuiltIns.first { $0.id == id }?.steps.first { $0.id == step })
            XCTAssertTrue(s.instruction.contains("topic study"), "\(id) \(step)")
            XCTAssertTrue(s.instruction.contains("not as a note here") || s.instruction.contains("summary"), "\(id) \(step)")
        }
    }

    func testBookMethodsOpenTheBookPageAndDoctrineItsPage() throws {
        let model = makeModel()
        let whole = try run("builtin:whole-book", model)
        StudyRoleHooks.hook(for: whole)?.open(model, whole)
        XCTAssertTrue(model.tiles.contains(TabPage.library(.bookOverview(book: "Example", part: .wholeBook)).id))
        let deep = try run("builtin:book-deep-dive", model)
        StudyRoleHooks.hook(for: deep)?.finish?(model, deep)
        XCTAssertTrue(model.tiles.contains(TabPage.library(.bookOverview(book: "Example", part: .overview)).id))
        let doctrine = try run("builtin:doctrine", model)
        StudyRoleHooks.hook(for: doctrine)?.open(model, doctrine)
        XCTAssertTrue(model.tiles.contains(TabPage.library(.doctrine("")).id))
        XCTAssertTrue(model.actions.topicStudies().isEmpty, "Doctrine's hook makes nothing")
    }

    // MARK: w1-wave review: one place to write each thing

    /// A hooked method's steps that write the page's own thing offer "Write in <page> · <part>",
    /// never Type or Write by hand; every step named is a real step of its method.
    func testNoHookedStepOffersTypeWhereItsPageHoldsTheWork() throws {
        for (id, targets) in StudyRoleHooks.stepTargets {
            let method = try XCTUnwrap(StudyWorkflows.roleBuiltIns.first { $0.id == id }, id)
            XCTAssertNotNil(StudyRoleHooks.pages[id], "\(id) has a page")
            let steps = Set(method.steps.map(\.id))
            for (step, target) in targets {
                XCTAssertTrue(steps.contains(step), "\(id) has no step \(step)")
                XCTAssertFalse(StudyRoleHooks.offersTyping(builtInID: method.builtInID, stepID: step), "\(id) \(step) offers Type")
                XCTAssertTrue(target.label.hasPrefix("Write in "), target.label)
            }
        }
        let prep = "sermon-prep"
        for step in ["main-point", "focus", "exegetical", "homiletical", "manuscript", "cut"] {
            XCTAssertFalse(StudyRoleHooks.offersTyping(builtInID: prep, stepID: step), step)
        }
        XCTAssertEqual(StudyRoleHooks.target(builtInID: prep, stepID: "main-point")?.label, "Write in Sermon preparation · Main point")
        for step in ["main", "observation", "interpretation", "application", "leader", "take-home"] {
            XCTAssertFalse(StudyRoleHooks.offersTyping(builtInID: "group-lesson", stepID: step), step)
        }
        for (method, step) in [("topical", "summarize"), ("topical", "group"), ("trace-theme", "line"), ("doctrine", "summary"),
                               ("whole-book", "titles"), ("whole-book", "divisions")] {
            XCTAssertFalse(StudyRoleHooks.offersTyping(builtInID: method, stepID: step), "\(method) \(step)")
        }
        // Steps no page holds are answered as before; a method with no page offers Type throughout.
        XCTAssertTrue(StudyRoleHooks.offersTyping(builtInID: prep, stepID: "pray"))
        XCTAssertTrue(StudyRoleHooks.offersTyping(builtInID: "group-lesson", stepID: "yourself"))
        XCTAssertTrue(StudyRoleHooks.offersTyping(builtInID: "inductive", stepID: "key-words"))
        XCTAssertTrue(StudyRoleHooks.offersTyping(builtInID: nil, stepID: "main-point"), "his own method")
        // The guide and the page share their names (CROSS-LANE › Names: Main point everywhere).
        XCTAssertEqual(SermonPrepStep.bigIdea.title, "Main point")
        XCTAssertEqual(StudyWorkflows.roleBuiltIns.first { $0.id == "builtin:sermon-prep" }?.steps.first { $0.id == "homiletical" }?.title,
                       SermonPrepStep.homiletical.title)
    }

    func testWriteInSermonPreparationOpensTheOnePreparationAtThatStep() throws {
        let model = makeModel()
        let r = try run("builtin:sermon-prep", model)
        let target = try XCTUnwrap(StudyRoleHooks.target(for: r, stepID: "main-point"))
        model.openStepTarget(target, r)
        model.openStepTarget(try XCTUnwrap(StudyRoleHooks.target(for: r, stepID: "cut")), r)
        XCTAssertNil(model.problem)
        let preps = model.actions.sermonPreps()
        XCTAssertEqual(preps.count, 1, "found again, never a second")
        XCTAssertEqual(model.writing.scrollTo[preps[0].uid], .cut, "at the step asked for")
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.sermonPrep(preps[0].uid).id }.count, 1)
        XCTAssertNil(model.actions.workflowAnswer(r.uid, "main-point"), "nothing kept as a note")
    }

    func testDoctrineGuideBringsAnOpenDoctrineTabForward() throws {
        let model = makeModel()
        let open = TabPage.library(.doctrine("some-subject")).id
        model.tiles.open(open, in: model.tiles.tiles.last?.id)
        model.showBible()
        let doctrine = try run("builtin:doctrine", model)
        StudyRoleHooks.hook(for: doctrine)?.open(model, doctrine)
        XCTAssertTrue(model.tiles.fronts.contains(open), "the open one, forward")
        XCTAssertFalse(model.tiles.contains(TabPage.library(.doctrine("")).id), "no second Doctrine tab")
    }

    /// Finding 6: a passage page's method started on a sermon's page (its anchor isn't NASB95) has no
    /// page to write in, so every step offers Type and Write by hand again, and no Open or Finish into.
    func testAPassagePagesStudyOnASermonAnswersItsStepsAsNotes() throws {
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Synthetic sermon")
        func onSermon(_ id: String) throws -> StudyRun {
            try model.actions.startWorkflow(try XCTUnwrap(StudyWorkflows.builtIns.first { $0.id == id }, id),
                                            anchor: SermonRecord.anchor(sermon.uid), sermonUID: sermon.uid)
        }
        for (id, step) in [("builtin:group-lesson", "main"), ("builtin:group-lesson", "observation"), ("builtin:sermon-prep", "main-point"),
                           ("builtin:sermon-prep", "manuscript"), ("builtin:whole-book", "titles"), ("builtin:book-deep-dive", "outline")] {
            let r = try onSermon(id)
            XCTAssertNil(StudyRoleHooks.target(for: r, stepID: step), "\(id) \(step) offers Type on a sermon")
            XCTAssertNil(StudyRoleHooks.hook(for: r), "\(id): no Open or Finish into a page it can't reach")
            XCTAssertTrue(StudyRoleHooks.offersTyping(builtInID: r.builtInID, stepID: "pray"))
        }
        XCTAssertNil(StudyRoleHooks.target(builtInID: "group-lesson", stepID: "main", resource: sermon.resource))
        XCTAssertNotNil(StudyRoleHooks.target(builtInID: "group-lesson", stepID: "main", resource: "NASB95"))
        // Its step is answered as a note on the sermon, as before the pages held it.
        let lesson = try onSermon("builtin:group-lesson")
        let note = try model.actions.answerWorkflow(lesson, step: "main", body: "A synthetic main point", library: library)
        XCTAssertEqual(note.resource, sermon.resource)
        // A book page's opener, reached anyway, names the problem and opens no book.
        let tabs = model.tiles.allTabs
        model.problem = nil
        model.openRolePage(.wholeBook, try onSermon("builtin:whole-book"))
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(model.tiles.allTabs, tabs, "no book page opened for a sermon")
        // The topic study and Doctrine need no Bible passage: their pages stay.
        XCTAssertNotNil(StudyRoleHooks.hook(for: try onSermon("builtin:topical")))
        XCTAssertNotNil(StudyRoleHooks.target(for: try onSermon("builtin:topical"), stepID: "summarize"))
        XCTAssertNotNil(StudyRoleHooks.hook(for: try onSermon("builtin:doctrine")))
    }

    /// Finding 7: a run's topic study is found by the run's link to it, so renaming it in its page
    /// keeps it, and a second run on the same verse (the same title) gets one of its own.
    func testATopicStudyIsFoundByItsRunNotItsTitle() throws {
        let model = makeModel()
        let first = try run("builtin:topical", model, start: 2, end: 2)
        let hook = try XCTUnwrap(StudyRoleHooks.hook(for: first))
        hook.open(model, first)
        XCTAssertNil(model.problem)
        let study = try XCTUnwrap(model.actions.topicStudies().first { $0.deletedAt == nil })
        XCTAssertEqual(first.topicStudyUID, study.uid, "linked when made")
        try model.actions.updateStudy(study, title: "Grace", library: library)
        hook.open(model, first)
        model.openStepTarget(try XCTUnwrap(StudyRoleHooks.target(for: first, stepID: "summarize")), first)
        hook.finish?(model, first)
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.actions.topicStudies().filter { $0.deletedAt == nil }.map(\.uid), [study.uid], "renamed, still found; never a second")

        // A later run on the same key verse: the same title, a study of its own.
        let second = try run("builtin:topical", model, start: 2, end: 2)
        XCTAssertEqual(second.title, first.title)
        // The first study renamed back to the shared title: still the first run's, never taken by title.
        try model.actions.updateStudy(study, title: first.title, library: library)
        hook.open(model, second)
        let live = model.actions.topicStudies().filter { $0.deletedAt == nil }
        XCTAssertEqual(live.count, 2)
        XCTAssertFalse(second.topicStudyUID.isEmpty)
        XCTAssertNotEqual(second.topicStudyUID, study.uid, "never the earlier run's study")
        XCTAssertEqual(first.topicStudyUID, study.uid)
    }

    /// Finding 7: a run from before the link finds its study by title (unclaimed) and is linked then;
    /// a link to a study not yet on this device makes no second one.
    func testATopicStudyFromBeforeTheLinkIsFoundByTitleAndOneStillArrivingIsNotRemade() throws {
        let model = makeModel()
        let older = try run("builtin:trace-theme", model)
        let made = try model.actions.createStudy(title: older.title, query: "", introduction: "", items: [], library: library)
        XCTAssertTrue(older.topicStudyUID.isEmpty)
        StudyRoleHooks.hook(for: older)?.open(model, older)
        XCTAssertNil(model.problem)
        XCTAssertEqual(older.topicStudyUID, made.uid, "found by its title, and linked")
        XCTAssertEqual(model.actions.topicStudies().count, 1)

        let synced = try run("builtin:topical", model)
        try model.actions.linkWorkflowTopicStudy(synced, to: "a-study-still-arriving")
        StudyRoleHooks.hook(for: synced)?.open(model, synced)
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(model.actions.topicStudies().count, 1, "no second study while its own is arriving")
    }

    func testBookPagePartsShareOneTile() throws {
        let model = makeModel()
        model.openBookOverview("Example")
        let tilesAfterFirst = model.tiles.tiles.count
        model.openBookOverview("Example", part: .wholeBook)
        model.openBookOverview("Example", part: .chart)
        XCTAssertEqual(model.tiles.tiles.count, tilesAfterFirst, "the parts join the first part's tile")
        let overview = TabPage.library(.bookOverview(book: "Example", part: .overview)).id
        let chart = TabPage.library(.bookOverview(book: "Example", part: .chart)).id
        XCTAssertEqual(model.tiles.tile(holding: chart)?.id, model.tiles.tile(holding: overview)?.id)
        XCTAssertTrue(model.tiles.fronts.contains(chart))
    }

    // MARK: The front door's routing

    func testEachRoleOffersItsPagesBesideItsStudies() {
        XCTAssertEqual(FrontDoor.Role.prepare.pages, [.sermonPreparations, .groupLessons])
        XCTAssertEqual(FrontDoor.Role.topic.pages, [.topicGuide, .doctrine])
        XCTAssertEqual(FrontDoor.Role.wholeBook.pages, [.bookOverview])
        XCTAssertTrue([FrontDoor.Role.readToday, .sermonNotes, .studyPassage].allSatisfy { $0.pages.isEmpty })
        XCTAssertEqual(FrontDoor.RolePage.bookOverview.title(book: "Romans"), "Romans · Book Overview")
        XCTAssertEqual(FrontDoor.overviewBook(reading: "John", books: ["John", "Romans"]), "John")
        XCTAssertEqual(FrontDoor.overviewBook(reading: "Nowhere", books: ["John"]), "Romans", "Romans if none")
        XCTAssertEqual(FrontDoor.overviewBook(reading: nil, books: ["John"]), "Romans")
    }

    func testUnderstandAWholeBookOpensTheBookBeingReadAndWritesNothing() throws {
        let model = makeModel()
        model.chooseRole(.wholeBook, onPhone: false)
        XCTAssertTrue(model.tiles.contains(TabPage.library(.bookOverview(book: "Example", part: .overview)).id), "Example · Book Overview")
        XCTAssertEqual(model.frontDoor.offer?.studies, [BuiltInStudy.wholeBook], "the Whole book study still offered")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<StudyRun>()), 0)
    }

    func testPrepareAndTopicPagesOpenTheirListsAndWriteNothing() throws {
        let model = makeModel()
        model.chooseRole(.prepare, onPhone: false)
        model.openRolePage(.sermonPreparations)
        XCTAssertTrue(model.tiles.contains(TabPage.sermonPreps.id))
        model.openRolePage(.groupLessons)
        XCTAssertTrue(model.tiles.contains(TabPage.lessons.id))
        model.openRolePage(.groupLessons)
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.lessons.id }.count, 1, "one tab, brought forward")
        model.openRolePage(.doctrine)
        XCTAssertTrue(model.tiles.contains(TabPage.library(.doctrine("")).id))
        XCTAssertTrue(model.actions.sermonPreps().isEmpty && model.actions.lessons().isEmpty)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<StudyRun>()), 0)
    }

    func testTakeSermonNotesStartsASermon() throws {
        let model = makeModel()
        let before = model.actions.sermons().count
        model.chooseRole(.sermonNotes, onPhone: false)
        XCTAssertEqual(model.actions.sermons().count, before + 1, "beginSermonNotes: one new sermon")
        XCTAssertNil(model.frontDoor.offer)
    }

    // MARK: The sidebar's new places

    func testTheWriteGroupHasTheThreeNewPlacesAboveSermonsIHeard() {
        XCTAssertEqual(SidebarPlan.rows(.write, phone: false), [.notes, .journal, .drafts, .manuscripts, .lessons, .sermonPreps])
        XCTAssertEqual(SidebarPlan.rows(.write, phone: true), [.journal, .drafts, .manuscripts, .lessons, .sermonPreps], "on the iPhone's Browse too")
        XCTAssertEqual(SidebarPlan.sections(.write, phone: false).first, .sermons)
        XCTAssertEqual([SidebarPlan.Row.manuscripts, .lessons, .sermonPreps].map(\.place), [.manuscripts, .lessons, .sermonPreps])
        XCTAssertEqual(SidebarPlace.lessons.tabID, TabPage.lessons.id)
        XCTAssertEqual(SidebarPlace(tab: TabPage.sermonPreps.id), .sermonPreps)
        XCTAssertNil(SidebarPlace(tab: TabPage.lesson("x").id), "one lesson is a thing, not the list place")
    }

    func testTheWriterRowsWaitForTheirFirst() throws {
        let model = makeModel()
        XCTAssertEqual(SidebarPlan.Row.allCases.filter(\.waitsForFirst), [.manuscripts, .lessons, .sermonPreps])
        XCTAssertFalse(model.sidebarShows(.manuscripts))
        XCTAssertFalse(model.sidebarShows(.lessons))
        XCTAssertFalse(model.sidebarShows(.sermonPreps))
        XCTAssertTrue(model.sidebarShows(.notes))
        model.openPlace(.lessons)
        XCTAssertTrue(model.sidebarShows(.lessons), "its page open: its row too")
        _ = try model.actions.makeManuscript(title: Manuscripts.untitled)
        model.changed()
        XCTAssertTrue(model.sidebarShows(.manuscripts), "one made: the row stays")
        XCTAssertEqual(Manuscripts.shownTitle(Manuscripts.untitled), "", "a new manuscript's field shows its prompt")
        XCTAssertEqual(Manuscripts.shownTitle("Romans 8"), "Romans 8")
    }

    func testRoleListPagesArePlacesAndOpenBesideTheOffer() throws {
        let model = makeModel()
        model.chooseRole(.prepare, onPhone: false)
        model.showBible()
        model.openRolePage(.sermonPreparations)
        XCTAssertTrue(model.isPassingPlace(TabPage.sermonPreps.id), "a place's tab, passing like the sidebar's")
        if model.frontDoor.offer != nil {
            XCTAssertTrue(model.bibleOnScreen, "beside the Bible: the offer stays in reach")
        }
        model.openRolePage(.groupLessons)
        XCTAssertTrue(model.tiles.contains(TabPage.lessons.id))
        XCTAssertFalse(model.tiles.contains(TabPage.sermonPreps.id), "the passing place tab's spot taken")
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.lessons.id }.count, 1)
    }

    func testTheNewPlacesPassLikeTheOthers() {
        let model = makeModel()
        let before = model.tiles.allTabs.count
        model.openPlace(.manuscripts)
        model.openPlace(.lessons)
        model.openPlace(.sermonPreps)
        XCTAssertEqual(model.tiles.allTabs.count, before + 1, "three places, one place tab")
        XCTAssertTrue(model.tiles.contains(TabPage.sermonPreps.id))
        XCTAssertFalse(model.tiles.contains(TabPage.manuscripts.id))
        XCTAssertFalse(model.tiles.contains(TabPage.lessons.id))
        model.openPlace(.sermonPreps)
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.sermonPreps.id }.count, 1, "open already: brought forward")
    }
}
