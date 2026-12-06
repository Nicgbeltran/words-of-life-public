import SwiftData
import XCTest

/// A made-up second chapter, so a lesson can span chapters. No real Bible text.
let lessonSecondChapter = """
---
book: "Example"
chapter: 2
testament: OT
book_order: 1
verses: 3
translation: NASB95
type: scripture
---
# Example 2
Example 2:1 — Made-up words one. ^v1
Example 2:2 — Made-up words two. ^v2
Example 2:3 — Made-up words three. ^v3

"""

/// A study in memory with the made-up Example book (chapters 1 and 2).
@MainActor func lessonFixture(_ name: String) throws -> (container: ModelContainer, library: Library, model: AppModel) {
    let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let library = try Library.inMemory()
    try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    try library.add(try XCTUnwrap(ScriptureParser.parse(Data(lessonSecondChapter.utf8))))
    let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-\(name)-\(UUID().uuidString)")!,
                         keepsArchive: false)
    model.location = .init(book: "Example", chapter: 1)
    return (container, library, model)
}

/// Group lessons (lane w1-lesson, Model/Lessons.swift): words are immutable versions, questions keep
/// their kind and order, nothing is deleted for good, a stale base is refused for Claude, and a
/// delayed save lands in the lesson it was typed in.
@MainActor final class LessonTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let passage = LessonPassage(book: "Example", chapter: 1, start: 1, end: 4)

    override func setUp() async throws { (container, library, model) = try lessonFixture("lesson") }

    func texts(_ lesson: Lesson) -> [String] { actions.lessonQuestionStates(lesson.uid).map(\.text) }

    func testMakeAndEditKeepEveryVersion() throws {
        let lesson = try actions.makeLesson(passage: passage, title: "Night visit", point: "First words", library: library)
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "First words")
        XCTAssertEqual(actions.lessonText(lesson.uid, .title), "Night visit")
        let head = try XCTUnwrap(actions.lessonHeads(lesson.uid, .point).first)
        let edited = try XCTUnwrap(try actions.writeLesson(lesson.uid, .point, text: "Second words", base: head.uid))
        XCTAssertEqual(edited.parentUID, head.uid)
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "Second words")
        XCTAssertEqual(actions.lessonHeads(lesson.uid, .point).count, 1)
        XCTAssertEqual(actions.lessonWritings(lesson.uid, .point).map(\.text), ["First words", "Second words"])
        // The same words again change nothing.
        XCTAssertNil(try actions.writeLesson(lesson.uid, .point, text: "Second words", base: edited.uid))
        XCTAssertEqual(lesson.passage.label, "Example 1:1–4")
        // A made lesson asked for again by its uid is the same one, not a second.
        XCTAssertEqual(try actions.makeLesson(passage: passage, library: library, uid: lesson.uid).uid, lesson.uid)
        XCTAssertEqual(actions.lessons().count, 1)
    }

    func testKindsOrderMovesAndChangeOfKind() throws {
        let lesson = try actions.makeLesson(passage: passage, library: library)
        let a = try actions.addLessonQuestion(to: lesson, kind: .application, text: "A1")
        let o1 = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "O1", verse: (1, 1))
        let o2 = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "O2")
        let o3 = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "O3", tell: true)
        _ = try actions.addLessonQuestion(to: lesson, kind: .interpretation, text: "I1", leader: "Note one")
        XCTAssertEqual(texts(lesson), ["O1", "O2", "O3", "I1", "A1"])
        try actions.moveLessonQuestion(o3, by: -1)
        XCTAssertEqual(texts(lesson), ["O1", "O3", "O2", "I1", "A1"])
        try actions.moveLessonQuestion(o1, by: -1)  // already first: stays
        XCTAssertEqual(texts(lesson), ["O1", "O3", "O2", "I1", "A1"])
        try actions.moveLessonQuestion(o1, by: 1)
        XCTAssertEqual(texts(lesson), ["O3", "O1", "O2", "I1", "A1"])
        try actions.setLessonQuestionKind(o2, .interpretation)
        XCTAssertEqual(texts(lesson), ["O3", "O1", "I1", "O2", "A1"])
        XCTAssertEqual(actions.lessonQuestion(o3.uid)?.tell, true)
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid).first { $0.text == "I1" }?.leader, "Note one")
        try actions.setLessonQuestionVerse(a, chapter: 1, verse: 4)
        XCTAssertEqual(actions.lessonQuestion(a.uid)?.verse, 4)
        XCTAssertThrowsError(try actions.setLessonQuestionVerse(a, chapter: 1, verse: 9))
        XCTAssertThrowsError(try actions.addLessonQuestion(to: lesson, kind: .observation, verse: (2, 1)))
    }

    func testRemoveAndTrashOnlyTombstoneAndRestoreBringsEverythingBack() throws {
        let lesson = try actions.makeLesson(passage: passage, point: "Point", library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "Kept words", leader: "Kept note")
        try actions.writeLesson(q.uid, .question, text: "Kept words, edited", base: actions.lessonHeads(q.uid, .question).first?.uid)
        let writings = actions.fetch(LessonWriting.self).count
        try actions.removeLessonQuestion(q)
        XCTAssertTrue(actions.lessonQuestionStates(lesson.uid).isEmpty)
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid, removed: true).map(\.text), ["Kept words, edited"])
        XCTAssertThrowsError(try actions.writeLesson(q.uid, .question, text: "Refused", base: nil))
        try actions.removeLessonQuestion(q, restore: true)
        XCTAssertEqual(texts(lesson), ["Kept words, edited"])
        try actions.trashLesson(lesson)
        XCTAssertTrue(actions.lessons().isEmpty)
        XCTAssertEqual(actions.lessons(includeRemoved: true).count, 1)
        XCTAssertThrowsError(try actions.addLessonQuestion(to: lesson, kind: .observation))
        XCTAssertThrowsError(try actions.writeLesson(lesson.uid, .point, text: "Refused", base: nil))
        try actions.trashLesson(lesson, restore: true)
        XCTAssertEqual(actions.lessons().map(\.uid), [lesson.uid])
        XCTAssertEqual(texts(lesson), ["Kept words, edited"])
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid).first?.leader, "Kept note")
        XCTAssertEqual(actions.fetch(LessonWriting.self).count, writings, "nothing was deleted")
        XCTAssertEqual(actions.lessonWritings(q.uid, .question).count, 2)
    }

    func testBalanceHintAtAboutTwoObservationsPerApplication() throws {
        func balance(_ o: Int, _ i: Int, _ a: Int) throws -> LessonBalance {
            let lesson = try actions.makeLesson(passage: passage, library: library)
            for _ in 0..<o { try actions.addLessonQuestion(to: lesson, kind: .observation) }
            for _ in 0..<i { try actions.addLessonQuestion(to: lesson, kind: .interpretation) }
            for _ in 0..<a { try actions.addLessonQuestion(to: lesson, kind: .application) }
            return actions.lessonBalance(lesson.uid)
        }
        let short = try balance(4, 1, 3)
        XCTAssertTrue(short.wantsMoreObservation)
        XCTAssertEqual(short.line, "Observation 4 · Interpretation 1 · Application 3")
        XCTAssertFalse(try balance(4, 3, 2).wantsMoreObservation)
        XCTAssertFalse(try balance(0, 0, 0).wantsMoreObservation)
        XCTAssertEqual(LessonBalance.hint, "About two observation questions for each application one")
    }

    func testTwoVersionsAfterASyncBothReadAndKeepingOneSettlesThem() throws {
        let lesson = try actions.makeLesson(passage: passage, point: "Start", library: library)
        let start = try XCTUnwrap(actions.lessonHeads(lesson.uid, .point).first)
        let mine = try XCTUnwrap(try actions.writeLesson(lesson.uid, .point, text: "Mac words", base: start.uid))
        // Another device wrote from the same start before they synced.
        let theirs = LessonWriting(ownerUID: lesson.uid, field: .point, parentUID: start.uid, text: "iPad words", madeBy: "", device: "iPad")
        theirs.createdAt = mine.createdAt.addingTimeInterval(-5)
        container.mainContext.insert(theirs); try container.mainContext.save()
        XCTAssertEqual(Set(actions.lessonHeads(lesson.uid, .point).map(\.text)), ["Mac words", "iPad words"])
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "Mac words", "the newest head reads first")
        try actions.keepLessonVersion(lesson.uid, .point, keep: theirs.uid)
        let heads = actions.lessonHeads(lesson.uid, .point)
        XCTAssertEqual(heads.map(\.text), ["iPad words"])
        XCTAssertEqual(heads.first?.parentUID, theirs.uid)
        XCTAssertEqual(actions.lessonWritings(lesson.uid, .point).count, 4, "both versions stay in history")
    }

    func testAStaleBaseIsRefusedForClaudeAndTheDeviceKeepsBoth() throws {
        let lesson = try actions.makeLesson(passage: passage, library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "One")
        let old = try XCTUnwrap(actions.lessonHeads(q.uid, .question).first)
        try actions.writeLesson(q.uid, .question, text: "Two", base: old.uid)
        XCTAssertThrowsError(try actions.writeLesson(q.uid, .question, text: "Three", base: old.uid, madeBy: "claude:m", strictBase: true)) {
            XCTAssertTrue($0.localizedDescription.contains("The question changed"))
        }
        XCTAssertThrowsError(try actions.writeLesson(q.uid, .question, text: "Three", base: nil, madeBy: "claude:m", strictBase: true))
        XCTAssertThrowsError(try actions.writeLesson(q.uid, .question, text: "Three", base: "not-a-version"))
        // The page writes from the head it showed: a device that missed an edit keeps both.
        try actions.writeLesson(q.uid, .question, text: "Three", base: old.uid)
        XCTAssertEqual(actions.lessonHeads(q.uid, .question).count, 2)
    }

    func testAPassageAcrossChaptersKeepsChapterAndVerse() throws {
        let across = LessonPassage(book: "Example", chapter: 1, start: 2, endChapter: 2, end: 2)
        XCTAssertEqual(across.label, "Example 1:2–2:2")
        XCTAssertEqual(across.verses(in: library).map(\.id), ["1:2", "1:4", "2:1", "2:2"], "a missing verse is left out")
        let lesson = try actions.makeLesson(passage: across, library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .observation, verse: (2, 1))
        XCTAssertEqual(q.verseChapter, 2)
        XCTAssertEqual(across.verseLabel(chapter: 2, verse: 1), "2:1")
        XCTAssertEqual(passage.verseLabel(chapter: 1, verse: 3), "v. 3")
        XCTAssertThrowsError(try actions.addLessonQuestion(to: lesson, kind: .observation, verse: (1, 1)))
        XCTAssertThrowsError(try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 3, end: 3), library: library),
                             "a passage with no verses here")
        XCTAssertEqual(LessonPassage(PassageRef(book: "Example", chapter: 1, verse: 2, endChapter: nil, endVerse: 4)), LessonPassage(book: "Example", chapter: 1, start: 2, end: 4))
    }

    func testADelayedSaveLandsInTheLessonItWasTypedIn() throws {
        let a = try actions.makeLesson(passage: passage, title: "A", library: library)
        let b = try actions.makeLesson(passage: passage, title: "B", library: library)
        let qa = try actions.addLessonQuestion(to: a, kind: .observation)
        let qb = try actions.addLessonQuestion(to: b, kind: .observation)
        let saves = LessonPendingSaves()
        saves.pause = .seconds(600)
        saves.save = { [actions] p in
            do { return (true, try actions.writeLesson(p.ownerUID, p.field, text: p.text, base: p.baseUID)?.uid) } catch { return (false, nil) }
        }
        saves.type("Typed in", owner: qa.uid, field: .question, base: nil)
        saves.type("Typed in A", owner: qa.uid, field: .question, base: nil)
        // The page turns to lesson B before the pause, and its words are kept first.
        saves.flushAll()
        XCTAssertEqual(actions.lessonText(qa.uid, .question), "Typed in A")
        XCTAssertTrue(actions.lessonWritings(qb.uid, .question).isEmpty)
        XCTAssertEqual(actions.lessonText(b.uid, .title), "B")
        // Typing on before the page shows the new head writes from it, never beside it.
        saves.type("Typed in A, more", owner: qa.uid, field: .question, base: nil)
        saves.flush(qa.uid, .question)
        XCTAssertEqual(actions.lessonHeads(qa.uid, .question).count, 1)
        XCTAssertEqual(actions.lessonText(qa.uid, .question), "Typed in A, more")
        XCTAssertNil(saves.text(qa.uid, .question))
    }

    // MARK: Review fixes (docs/lanes/w1-lesson.md › Review)

    func pendingSaves(pause: Duration = .seconds(600), fail: Bool = false) -> LessonPendingSaves {
        let saves = LessonPendingSaves()
        saves.pause = pause
        saves.save = { [actions] p in
            if fail { return (false, nil) }
            do { return (true, try actions.writeLesson(p.ownerUID, p.field, text: p.text, base: p.baseUID)?.uid) } catch { return (false, nil) }
        }
        return saves
    }

    /// P1: quitting (or going to the background) before the pause saves what was typed.
    func testQuittingBeforeThePauseSavesWhatWasTyped() throws {
        let lesson = try actions.makeLesson(passage: passage, library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .observation)
        let saves = pendingSaves()
        saves.type("Typed just before quitting", owner: q.uid, field: .question, base: nil)
        saves.type("The main point, typed last", owner: lesson.uid, field: .point, base: actions.lessonHeads(lesson.uid, .point).first?.uid)
        XCTAssertEqual(actions.lessonText(q.uid, .question), "")
        AppModel.flushAllUnsaved()  // what WordsOfLifeApp calls on willTerminate and on going to the background
        XCTAssertEqual(actions.lessonText(q.uid, .question), "Typed just before quitting")
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "The main point, typed last")
        XCTAssertNil(saves.text(q.uid, .question))
    }

    /// P2: a refused save is kept in a recovery file, so closing the page doesn't drop it, and it
    /// comes back (and is saved) when the field shows again.
    func testARefusedSaveIsKeptInAFileAndComesBack() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lesson-recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let lesson = try actions.makeLesson(passage: passage, library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .interpretation)
        do {
            let refusing = pendingSaves(fail: true)
            refusing.recovery = folder
            refusing.type("Words a save refused", owner: q.uid, field: .leader, base: nil)
            refusing.flushAll()  // the page going
            XCTAssertEqual(refusing.text(q.uid, .leader), "Words a save refused")
            let file = try XCTUnwrap(refusing.recoveryFile(LessonPendingSaves.key(q.uid, .leader)))
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
        // The page (and its saves) are gone; the words aren't.
        XCTAssertEqual(actions.lessonText(q.uid, .leader), "")
        let again = pendingSaves()
        again.recovery = folder
        XCTAssertEqual(again.recovered(q.uid, .leader), "Words a save refused")
        XCTAssertNil(again.recovered(q.uid, .question))
        again.flushAll()
        XCTAssertEqual(actions.lessonText(q.uid, .leader), "Words a save refused")
        let file = try XCTUnwrap(again.recoveryFile(LessonPendingSaves.key(q.uid, .leader)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a saved field keeps no file")
    }

    /// P2: a field stops at its limit, so a save is never refused for length.
    func testFieldsStopAtTheirLimitSoASaveIsNeverRefusedForLength() throws {
        let lesson = try actions.makeLesson(passage: passage, library: library)
        let long = String(repeating: "a", count: 4100), longTitle = String(repeating: "t", count: 201)
        XCTAssertThrowsError(try actions.writeLesson(lesson.uid, .point, text: long, base: nil))
        XCTAssertEqual(Lessons.capped(long, .point).count, 4000)
        XCTAssertEqual(Lessons.capped(longTitle, .title).count, 200)
        XCTAssertEqual(Lessons.capped("short", .leader), "short")
        XCTAssertNotNil(try actions.writeLesson(lesson.uid, .point, text: Lessons.capped(long, .point), base: nil))
        XCTAssertNotNil(try actions.writeLesson(lesson.uid, .title, text: Lessons.capped(longTitle, .title), base: nil))
    }

    /// The page reads only this lesson's writing, live and removed questions in one call.
    func testQuestionStateListsReadOnlyThisLesson() throws {
        let lesson = try actions.makeLesson(passage: passage, library: library)
        let other = try actions.makeLesson(passage: passage, library: library)
        let kept = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "Kept", leader: "Note")
        let gone = try actions.addLessonQuestion(to: lesson, kind: .application, text: "Gone")
        try actions.addLessonQuestion(to: other, kind: .observation, text: "Elsewhere")
        try actions.removeLessonQuestion(gone)
        let lists = actions.lessonQuestionStateLists(lesson.uid)
        XCTAssertEqual(lists.live.map(\.text), ["Kept"])
        XCTAssertEqual(lists.live.first?.leader, "Note")
        XCTAssertEqual(lists.live.first?.id, kept.uid)
        XCTAssertEqual(lists.removed.map(\.text), ["Gone"])
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid, removed: true).map(\.text), ["Gone"])
        XCTAssertTrue(actions.lessonQuestionStateLists("none").live.isEmpty)
    }

    /// Nit: questions count within their kind, as the handout does, and the line names the kind.
    func testQuestionNumbersCountWithinTheirKind() throws {
        let lesson = try actions.makeLesson(passage: passage, library: library)
        try actions.addLessonQuestion(to: lesson, kind: .observation, text: "O1")
        try actions.addLessonQuestion(to: lesson, kind: .observation, text: "O2")
        try actions.addLessonQuestion(to: lesson, kind: .interpretation, text: "I1")
        let i2 = try actions.addLessonQuestion(to: lesson, kind: .interpretation, text: "I2")
        let states = actions.lessonQuestionStates(lesson.uid)
        let numbers = Lessons.kindNumbers(states)
        XCTAssertEqual(states.map { numbers[$0.id] }, [1, 2, 1, 2])
        XCTAssertEqual(Lessons.targetLine(states.first { $0.id == i2.uid }, numbers: numbers), "Tap a verse for interpretation question 2")
        XCTAssertEqual(Lessons.targetLine(nil, numbers: numbers), "Tap a verse to start an observation question")
    }

    /// Nit: with nothing selected, New lesson names the chapter shown.
    func testNewLessonNamesTheChapterWhenNothingIsSelected() throws {
        model.chapter = library.chapter("Example", 1)
        model.selection = nil
        XCTAssertEqual(model.lessonPassageHereLabel, "Example 1")
        XCTAssertGreaterThan(model.lessonPassageHere?.end ?? 0, 0, "the lesson keeps the chapter's verse count")
        model.selection = AppModel.Selection(start: 2, end: 3)
        XCTAssertEqual(model.lessonPassageHereLabel, "Example 1:2–3")
    }

    func testOnePerWindowPageAndOneTabPerLesson() throws {
        XCTAssertEqual(TabPage(id: TabPage.lessons.id), .lessons)
        XCTAssertEqual(TabPage(id: TabPage.lesson("abc").id), .lesson("abc"))
        XCTAssertTrue(TabPage.lessons.onePerWindow)
        XCTAssertFalse(TabPage.lesson("abc").onePerWindow)
        XCTAssertTrue(TabPage.lesson("abc").holdsWriting)
        let lesson = try actions.makeLesson(passage: passage, library: library)
        model.openLesson(lesson.uid)
        model.openLesson(lesson.uid)
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.lesson(lesson.uid).id }.count, 1, "opening it again brings its tab forward")
        XCTAssertEqual(model.title(of: .lesson(lesson.uid)), "Example 1:1–4 · Group lesson")
    }

    func testSentencesAndFirstLine() {
        XCTAssertEqual(Lessons.sentences(""), 0)
        XCTAssertEqual(Lessons.sentences("God so loved the world."), 1)
        XCTAssertEqual(Lessons.sentences("One. Two."), 2)
        XCTAssertEqual(Lessons.firstLine("![](drawing:x)\n## - A point here\nmore"), "A point here")
    }
}
