import SwiftData
import XCTest

/// Lane w1-studies: the role methods (S19), the places a step opens (S20), a study made into a Study
/// document (S21), Prepare for Sunday's date (S22), and the role hooks (CROSS-LANE).
@MainActor final class StudyWorkflowsRolesTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var folder: URL!
    var actions: StudyActions { StudyActions(context: container.mainContext) }
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-workflow-roles-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        StudyRoleHooks.unregister("builtin:group-lesson")
    }
    func anchor() throws -> Anchor { try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 2) }
    func model() -> AppModel {
        let m = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "workflow-roles-\(UUID())")!, keepsArchive: false)
        m.continuity.folder = folder
        m.location = .init(book: "Example", chapter: 1); return m
    }
    func method(_ id: String) throws -> StudyMethodChoice { try XCTUnwrap(StudyWorkflows.builtIns.first { $0.id == id }) }

    // MARK: S19, the methods

    func testBuiltInsAreTheSharedInterfaceInOrder() {
        XCTAssertEqual(actions.workflowMethods().map(\.id), [
            "builtin:read-closely", "builtin:after-sermon", "builtin:one-word",
            "builtin:sermon-prep", "builtin:group-lesson", "builtin:whole-book", "builtin:book-deep-dive",
            "builtin:topical", "builtin:trace-theme", "builtin:doctrine", "builtin:inductive"])
        XCTAssertFalse(actions.workflowMethods().contains { $0.id == "builtin:daily-reading" }, "dropped (CROSS-LANE)")
        XCTAssertEqual(actions.workflowMethods().map(\.title).suffix(8), ["Sermon preparation", "Group lesson", "Whole book", "Book deep dive",
                                                                           "Study a topic", "Trace a theme", "Doctrine", "Inductive marking"])
        XCTAssertTrue(actions.fetch(StudyMethod.self).isEmpty, "built-ins are never stored")
    }

    func testEveryBuiltInIsSoundAndEveryNewToolIsUsed() throws {
        for m in StudyWorkflows.builtIns {
            XCTAssertNoThrow(try StudyWorkflows.checkedSteps(m.steps), m.id)
            XCTAssertEqual(m.builtInID.map { "builtin:" + $0 }, m.id)
            XCTAssertFalse(m.summary.isEmpty)
            for step in m.steps {
                // Plain words, glossary names: no second names the glossary refuses.
                XCTAssertFalse(step.title.contains("Cross-reference"), step.title)
                XCTAssertFalse(step.instruction.contains("ummarise"), step.instruction)
            }
        }
        let used = Set(StudyWorkflows.builtIns.flatMap { $0.steps.compactMap(\.opens) })
        for tool in ["topics", "intro", "subjects", "confessions", "search", "clauses", "compare", "sermonSearch"] {
            XCTAssertTrue(used.contains(tool), "no built-in opens \(tool)")
            XCTAssertNotNil(StudyWorkflows.toolLabel(tool))
        }
        XCTAssertEqual(StudyWorkflows.tools.count, 12)
        XCTAssertEqual(Set(StudyWorkflows.toolOrder), StudyWorkflows.tools)
    }

    func testEachRoleMethodStartsOnAPassage() throws {
        for id in StudyWorkflows.roleMethodIDs {
            let run = try actions.startWorkflow(method(id), anchor: anchor())
            XCTAssertEqual(run.builtInID, String(id.dropFirst("builtin:".count)))
            XCTAssertEqual(run.currentStepID, try method(id).steps[0].id)
            XCTAssertEqual(run.anchor?.resource, "NASB95")
        }
    }

    func testAfterTheSermonKeepsItsFirstStepIDs() throws {
        XCTAssertEqual(try method("builtin:after-sermon").steps.prefix(2).map(\.id), ["main", "passages"])
    }

    func testObservingStepsComeBeforeTheFirstTool() throws {
        let inductive = try method("builtin:inductive")
        XCTAssertEqual(StudyWorkflows.observingSteps(inductive.steps).map(\.id),
                       ["read", "again", "key-words", "lists", "contrasts", "time", "five-w"])
        XCTAssertTrue(StudyWorkflows.isObserving("lists", in: inductive.steps))
        XCTAssertFalse(StudyWorkflows.isObserving("commentaries", in: inductive.steps))
        // Whole book reads before it opens the introduction.
        XCTAssertEqual(StudyWorkflows.observingSteps(try method("builtin:whole-book").steps).count, 4)
    }

    func testStartAStudyGroupsEveryMethodOnce() throws {
        let saved = try actions.saveWorkflowMethod(title: "Mine", summary: "Short", steps: StudyWorkflows.builtIns[2].steps)
        let groups = StudyWorkflows.grouped(actions.workflowMethods())
        XCTAssertEqual(groups.map(\.title), ["Every day", "A book", "Words, topics and doctrine", "Teaching", "After hearing", "Your methods"])
        let listed = groups.flatMap { $0.methods.map(\.id) }
        XCTAssertEqual(listed.count, Set(listed).count)
        XCTAssertEqual(Set(listed), Set(actions.workflowMethods().map(\.id)))
        XCTAssertEqual(groups.last?.methods.map(\.id), [saved.uid])
    }

    func testBeginByBuiltInID() throws {
        let m = model()
        m.beginWorkflow(builtIn: "builtin:doctrine")
        XCTAssertEqual(m.workflowUnderWay?.builtInID, "doctrine")
        m.studyColumn.workflowUID = nil
        m.beginWorkflow(builtIn: "builtin:no-such-method")
        XCTAssertNil(m.studyColumn.workflowUID)
        XCTAssertNotNil(m.problem)
    }

    // MARK: S20, the places a step opens

    func testNewToolsOpenTheirScreens() throws {
        let m = model()
        let run = try actions.startWorkflow(method("builtin:doctrine"), anchor: anchor())
        XCTAssertEqual(m.openWorkflowTool("confessions", run: run), .researching)
        XCTAssertEqual(m.studyColumn.tab, .context)
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "nativeStudyTab"), "confessions")
        XCTAssertEqual(m.selection, .init(start: 1, end: 2, startOffset: run.anchor?.startOffset, endOffset: run.anchor?.endOffset))
        XCTAssertEqual(m.openWorkflowTool("topics", run: run), .researching)
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "nativeStudyTab"), "topics")
        XCTAssertEqual(m.openWorkflowTool("compare", run: run), .researching)
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "translationsMode"), "compare")
        XCTAssertEqual(m.studyColumn.tab, .context)
        XCTAssertEqual(m.openWorkflowTool("search", run: run), .opened)
        XCTAssertTrue(m.searching)
        XCTAssertEqual(m.openWorkflowTool("sermonSearch", run: run), .opened)
        XCTAssertEqual(m.sermonSearch?.query, "Example 1:1–2")
        XCTAssertEqual(m.openWorkflowTool("subjects", run: run), .opened)
        XCTAssertEqual(m.libraryOpening, .guide(""))
    }

    func testToolsThatCannotOpenSayWhyAndOpenNothing() throws {
        let m = model()
        let run = try actions.startWorkflow(method("builtin:sermon-prep"), anchor: anchor())
        let tab = m.studyColumn.tab
        // No introduction to the test book.
        guard case .cannot(let why) = m.openWorkflowTool("intro", run: run) else { return XCTFail("intro opened") }
        XCTAssertTrue(why.contains("introduction to Example"), why)
        // The clause outline: on the run's verses where this device has the clause data, else why not.
        if m.syntax.isAvailable {
            XCTAssertEqual(m.openWorkflowTool("clauses", run: run), .opened)
            XCTAssertTrue(m.outliningClauses)
            XCTAssertEqual(m.selection.map { [$0.start, $0.end] }, [1, 2])
            m.outliningClauses = false
        } else {
            guard case .cannot = m.openWorkflowTool("clauses", run: run) else { return XCTFail("clauses opened") }
            XCTAssertFalse(m.outliningClauses)
        }
        // An unknown tool (a newer device's) opens nothing: the old panel sent it to the commentaries.
        guard case .cannot = m.openWorkflowTool("shell", run: run) else { return XCTFail("unknown tool opened") }
        XCTAssertNil(StudyWorkflows.toolLabel("shell"))
        XCTAssertEqual(m.studyColumn.tab, tab)
    }

    // MARK: Older and newer devices

    func testArchiveKeepsARunWhoseStepNamesAToolThisAppDoesNotKnow() throws {
        let run = try actions.startWorkflow(method("builtin:topical"), anchor: anchor())
        // A newer device's tool, arrived by sync: the frozen steps say "timeline".
        var steps = run.steps; steps[0].opens = "timeline"
        run.stepsJSON = StudyWorkflows.encode(steps); try container.mainContext.save()
        let section = try StudyWorkflows.exportRows(container.mainContext)
        let runs = try XCTUnwrap(section["runs"] as? [[String: Any]])
        XCTAssertEqual((runs.first?["steps"] as? [[String: Any]])?.first?["opens"] as? String, "timeline")
        // Into a fresh study: the same run, its steps as they were.
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try StudyWorkflows.importRows(section, context: other.mainContext, library: library), 1)
        let back = try XCTUnwrap(StudyActions(context: other.mainContext).workflowRun(run.uid))
        XCTAssertEqual(back.steps, steps)
        // Saving a method with it stays strict, and a malformed name is refused even on reading.
        XCTAssertThrowsError(try actions.saveWorkflowMethod(title: "Newer", summary: "", steps: steps))
        steps[0].opens = "rm -rf"
        XCTAssertThrowsError(try StudyWorkflows.checkedSteps(steps, strict: false))
    }

    // MARK: S21, a study's Study document

    func testStudyDocumentFromAStudyKeepsStepOrderAndOnlySavedLiveWords() throws {
        let run = try actions.startWorkflow(method("builtin:group-lesson"), anchor: anchor())
        _ = try actions.answerWorkflow(run, step: "main", body: "The main point", library: library)
        _ = try actions.answerWorkflow(run, step: "yourself", body: "What I noticed", library: library)
        let trashed = try actions.answerWorkflow(run, step: "observation", body: "A trashed answer", library: library)
        trashed.deletedAt = .now; try container.mainContext.save()
        try actions.moveWorkflow(run, to: "first-readers", skip: true)

        let outline = StudyRunDocument.build(run: run, shape: .outline, title: "", actions: actions, library: library)
        XCTAssertEqual(outline.title, run.title)
        // w1-wave review, finding 8: the steps the lesson's page holds are named where they're written.
        XCTAssertEqual(outline.sections.flatMap(\.entries).map(\.reference),
                       ["1. Study it yourself", "3. Main point", "4. Observation questions", "5. Interpretation questions",
                        "6. Application questions", "7. Tell or let them find", "8. Leader's notes", "9. What they take home"])
        XCTAssertEqual(outline.sections.flatMap(\.entries).first { $0.reference == "3. Main point" }?.body, "The main point", "an earlier answer note still shows")
        XCTAssertEqual(outline.notes, 2)
        let markdown = outline.markdown(drawing: { $0 })
        XCTAssertTrue(markdown.contains("What I noticed")); XCTAssertFalse(markdown.contains("A trashed answer"))
        XCTAssertLessThan(try XCTUnwrap(markdown.range(of: "What I noticed")).lowerBound, try XCTUnwrap(markdown.range(of: "The main point")).lowerBound)

        let summary = StudyRunDocument.build(run: run, shape: .summary, title: "Lesson", actions: actions, library: library)
        XCTAssertEqual(summary.sections.map(\.title), ["The passage", "Answers", "Written in Group lesson", "Not answered"])
        let verses = try XCTUnwrap(summary.sections.first?.entries.first?.verses)
        XCTAssertEqual(verses.map(\.number), [1, 2])
        XCTAssertEqual(verses.first?.text, library.chapter("Example", 1)?.verses.first?.text, "the verses come from the library")
        let open = try XCTUnwrap(summary.sections.last?.entries)
        XCTAssertEqual(open.first?.reference, "2. First readers")
        XCTAssertEqual(open.first?.body, "Skipped.")
        XCTAssertEqual(open.map(\.reference), ["2. First readers"], "the page's steps are never \"Not answered\"")
        let written = try XCTUnwrap(summary.sections.first { $0.title == "Written in Group lesson" }?.entries)
        XCTAssertTrue(written.contains { $0.reference == "4. Observation questions" && $0.body == "Written in Group lesson · Observation questions." },
                      "a trashed answer counts as none: the step is the page's")
        XCTAssertFalse(summary.printable(drawing: { $0 }).contains("A trashed answer"))
    }

    /// Review (w1-studies): a passage that runs into the next chapter was cut at the first chapter's end.
    func testSummaryReadsEveryChapterOfAPassageThatRunsIntoTheNext() throws {
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        let across = try StudyActions.anchor(in: library, passage: PassageRef(book: "Example", chapter: 1, verse: 4, endChapter: 2, endVerse: 2))
        XCTAssertEqual(across.reference, "Example 1:4–2:2")
        let run = try actions.startWorkflow(method("builtin:group-lesson"), anchor: across)
        let summary = StudyRunDocument.build(run: run, shape: .summary, title: "", actions: actions, library: library)
        let passage = try XCTUnwrap(summary.sections.first { $0.title == "The passage" }?.entries)
        XCTAssertEqual(passage.map(\.reference), ["Example 1:4", "Example 2:1–2"])
        XCTAssertEqual(passage.map { $0.verses.map(\.number) }, [[4], [1, 2]])
        XCTAssertEqual(passage.last?.verses.last?.text, library.chapter("Example", 2)?.verses[1].text)
        // One chapter keeps the study's own reference.
        let one = try actions.startWorkflow(method("builtin:group-lesson"), anchor: anchor())
        XCTAssertEqual(StudyRunDocument.build(run: one, shape: .summary, title: "", actions: actions, library: library)
            .sections.first?.entries.map(\.reference), ["Example 1:1–2"])
    }

    /// Finding 8: a Sermon preparation study's document names the steps written in the preparation
    /// (Outline) and lists them apart from what's not answered (Summary), so it's never empty.
    func testStudyDocumentNamesTheStepsItsPageHolds() throws {
        let run = try actions.startWorkflow(method("builtin:sermon-prep"), anchor: anchor())
        _ = try actions.answerWorkflow(run, step: "pray", body: "A synthetic prayer", library: library)
        let outline = StudyRunDocument.build(run: run, shape: .outline, title: "", actions: actions, library: library)
        let entries = outline.sections.flatMap(\.entries)
        XCTAssertEqual(entries.count, 14, "every step, not only \"14. Pray\"")
        XCTAssertEqual(entries.first?.reference, "1. The text")
        XCTAssertEqual(entries.first?.body, "Written in Sermon preparation · Text.")
        XCTAssertEqual(entries.first { $0.reference == "7. Main point" }?.body, "Written in Sermon preparation · Main point.")
        XCTAssertEqual(entries.last?.reference, "14. Pray")
        XCTAssertEqual(entries.last?.body, "A synthetic prayer")
        XCTAssertEqual(outline.notes, 1)
        let summary = StudyRunDocument.build(run: run, shape: .summary, title: "", actions: actions, library: library)
        XCTAssertEqual(summary.sections.map(\.title), ["The passage", "Answers", "Written in Sermon preparation"])
        XCTAssertFalse(summary.markdown(drawing: { $0 }).contains("Not answered yet."))
        // On a sermon's page the method has no page (finding 6): its steps are this study's to answer.
        let sermon = try actions.startSermon(title: "Synthetic sermon")
        let onSermon = try actions.startWorkflow(method("builtin:sermon-prep"), anchor: SermonRecord.anchor(sermon.uid), sermonUID: sermon.uid)
        let open = StudyRunDocument.build(run: onSermon, shape: .summary, title: "", actions: actions, library: library)
        XCTAssertEqual(open.sections.last?.title, "Not answered")
        XCTAssertEqual(open.sections.last?.entries.count, 14)
    }

    /// Finding 7: a run's link to its topic study travels in the archive; a run without one stays without.
    func testArchiveKeepsARunsTopicStudyLink() throws {
        let linked = try actions.startWorkflow(method("builtin:topical"), anchor: anchor())
        let plain = try actions.startWorkflow(method("builtin:trace-theme"), anchor: anchor())
        try actions.linkWorkflowTopicStudy(linked, to: "synthetic-topic-study")
        let section = try StudyWorkflows.exportRows(container.mainContext)
        let runs = try XCTUnwrap(section["runs"] as? [[String: Any]])
        XCTAssertEqual(runs.first { $0["id"] as? String == linked.uid }?["topic_study_id"] as? String, "synthetic-topic-study")
        XCTAssertTrue(runs.first { $0["id"] as? String == plain.uid }?["topic_study_id"] is NSNull)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try StudyWorkflows.importRows(section, context: other.mainContext, library: library), 2)
        let back = StudyActions(context: other.mainContext)
        XCTAssertEqual(back.workflowRun(linked.uid)?.topicStudyUID, "synthetic-topic-study")
        XCTAssertEqual(back.workflowRun(plain.uid)?.topicStudyUID, "")
        // An archive from before the link reads as no link.
        var older = section
        older["runs"] = runs.map { row -> [String: Any] in var r = row; r["topic_study_id"] = nil; return r }
        let third = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try StudyWorkflows.importRows(older, context: third.mainContext, library: library), 2)
        XCTAssertEqual(StudyActions(context: third.mainContext).workflowRun(linked.uid)?.topicStudyUID, "")
    }

    /// Review (w1-studies): a study's exported document counts answers, not "notes · 0 highlights".
    func testAStudysDocumentCountsAnswers() throws {
        let run = try actions.startWorkflow(method("builtin:group-lesson"), anchor: anchor())
        _ = try actions.answerWorkflow(run, step: "main", body: "The main point", library: library)
        let doc = StudyRunDocument.build(run: run, shape: .outline, title: "", actions: actions, library: library)
        for text in [doc.markdown(drawing: { $0 }), doc.printable(drawing: { $0 })] {
            XCTAssertTrue(text.contains("NASB95 · 1 answer ·"), text.prefix(300).description)
            XCTAssertFalse(text.contains("highlight"))
        }
    }

    /// Review (w1-studies): a study in Trash or gone makes no document (the sheet says so) rather than
    /// quietly falling back to the notes list's.
    func testStudyDocumentNeedsALiveStudy() throws {
        let run = try actions.startWorkflow(method("builtin:doctrine"), anchor: anchor())
        XCTAssertEqual(StudyRunDocument.liveRun(run.uid, actions: actions)?.uid, run.uid)
        try actions.trashWorkflow(run)
        XCTAssertNil(StudyRunDocument.liveRun(run.uid, actions: actions))
        XCTAssertNil(StudyRunDocument.liveRun("no-such-study", actions: actions))
    }

    /// Review (w1-studies): the app's names, the same words everywhere.
    func testNamesMatchTheGlossary() throws {
        let prep = try method("builtin:sermon-prep")
        XCTAssertEqual(prep.steps.first { $0.id == "main-point" }?.title, "Main point", "CROSS-LANE: Main point everywhere")
        for m in StudyWorkflows.builtIns {
            for text in [m.summary] + m.steps.flatMap({ [$0.title, $0.instruction] }) {
                XCTAssertFalse(text.localizedCaseInsensitiveContains("big idea"), "\(m.id): \(text)")
            }
        }
        XCTAssertEqual(StudyWorkflows.toolLabel("sermonSearch"), "Search Sermons")
        let run = try actions.startWorkflow(prep, anchor: anchor())
        XCTAssertEqual(StudyWorkflows.backLabel(run), "Back to the study · step 1 of 14")
    }

    func testDefaultShapes() {
        XCTAssertEqual(StudyRunDocument.defaultShape("sermon-prep"), .outline)
        XCTAssertEqual(StudyRunDocument.defaultShape("whole-book"), .outline)
        XCTAssertEqual(StudyRunDocument.defaultShape("group-lesson"), .summary)
        XCTAssertEqual(StudyRunDocument.defaultShape(nil), .summary)
    }

    // MARK: Role hooks (CROSS-LANE)

    func testRoleHookIsFoundForItsMethodOnly() throws {
        var opened: String?
        StudyRoleHooks.register("builtin:group-lesson", .init(page: "Group lesson", open: { _, run in opened = run.uid }, finish: nil))
        let lesson = try actions.startWorkflow(method("builtin:group-lesson"), anchor: anchor())
        let other = try actions.startWorkflow(method("builtin:inductive"), anchor: anchor())  // w1-wave: Doctrine has its page now; Inductive marking none
        let hook = try XCTUnwrap(StudyRoleHooks.hook(for: lesson))
        XCTAssertEqual(hook.page, "Group lesson")
        hook.open(model(), lesson)
        XCTAssertEqual(opened, lesson.uid)
        XCTAssertNil(StudyRoleHooks.hook(for: other))
    }

    // MARK: S22, Planned Sunday

    func testPlannedSundayDayAndDateRoundTripAcrossDaylightSaving() throws {
        for id in ["America/Edmonton", "America/Regina", "Pacific/Auckland"] {
            let zone = try XCTUnwrap(TimeZone(identifier: id))
            for day in ["2026-03-08", "2026-11-01", "2026-11-29", "2027-01-03"] {
                let date = try XCTUnwrap(SundayPreparation.date(of: day, zone: zone), "\(day) \(id)")
                XCTAssertEqual(SundayPreparation.day(from: date, zone: zone), day, id)
            }
            let coming = SundayPreparation.comingSunday(from: .now, zone: zone)
            XCTAssertEqual(SundayPreparation.date(of: coming, zone: zone).map { SundayPreparation.day(from: $0, zone: zone) }, coming)
        }
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Edmonton"))
        for typed in ["", "next Sunday", "2026-13-01", "2026-02-30", "26-11-29"] { XCTAssertNil(SundayPreparation.date(of: typed, zone: zone), typed) }
    }
}
