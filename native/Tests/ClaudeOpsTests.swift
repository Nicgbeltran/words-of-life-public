import PDFKit
import SwiftData
import XCTest

/// Changes from Claude (ClaudeOps.swift, docs/claude-ops.md): an ops file is checked whole, then
/// run through StudyActions; problems change nothing; notes Claude writes are accepted drafts.
/// tests/test_native_ops.py checks the sending side.
@MainActor
final class ClaudeOpsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-ops-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel(slot: Int = 0) -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false, slot: slot)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testPieceCorrectionAndReferenceChoiceOps() throws {
        let model = makeModel()
        let piece = try model.actions.addPiece(placeKind: "margin", place: "place", anchor: anchor(2), space: "page-ref18",
            elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[1, 2, 0.5], [10, 20, 0.5]]), kind: "stroke", id: "element")])
        let preview = run([["op": "correctHandwriting", "piece": piece.uid, "text": "Synthetic corrected words"]], model, dryRun: true)
        XCTAssertEqual(preview.outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.fetch(HandwritingCorrection.self).isEmpty)
        let corrected = run([["op": "correctHandwriting", "piece": piece.uid, "text": "Synthetic corrected words"]], model)
        XCTAssertTrue(corrected.problems.isEmpty, "\(corrected.problems)")
        XCTAssertEqual(model.actions.fetch(HandwritingCorrection.self).first?.pieceUID, piece.uid)
        let denied = run([["op": "referenceChoice", "piece": piece.uid, "reference": "Example 1:4", "elements": ["element"]]], model)
        XCTAssertTrue(denied.problems.isEmpty, "\(denied.problems)")
        let choice = try XCTUnwrap(model.actions.fetch(ReferenceChoice.self).first)
        let undone = run([["op": "referenceChoice", "action": "takeBack", "undoes": choice.uid]], model)
        XCTAssertTrue(undone.problems.isEmpty, "\(undone.problems)")
        XCTAssertEqual(model.actions.fetch(ReferenceChoice.self).count, 2)
        XCTAssertTrue(run([["op": "referenceChoice", "piece": piece.uid, "reference": "not a reference", "elements": ["element"]]], model).problems.count > 0)
        XCTAssertTrue(run([["op": "correctHandwriting", "piece": piece.uid, "note": "ambiguous", "text": "x"]], model).problems.count > 0)
    }

    func testSermonScrollOpsPreviewDropsRemoveRestoreAndFillStartOnce() throws {
        let model = makeModel(), sermon = try model.actions.startSermon(title: "N4 ops")
        let started = "2026-10-30T09:00:00Z"
        let ops: [[String: Any]] = [["op": "sermon", "sermon": sermon.uid, "startedAt": started],
            ["op": "sermon", "sermon": sermon.uid, "drop": "Example 1:2"]]
        XCTAssertTrue(run(ops, model, dryRun: true).problems.isEmpty)
        XCTAssertNil(sermon.startedAt); XCTAssertTrue(model.actions.sermonPieces(sermon.uid).isEmpty)
        let made = run(ops, model); XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        let drop = try XCTUnwrap(made.outcomes.last?.made["drop"])
        XCTAssertEqual(sermon.startedAt, WebImport.date(started))
        XCTAssertTrue(run([["op": "sermon", "sermon": sermon.uid, "removeDrop": drop]], model).problems.isEmpty)
        let removal = try XCTUnwrap(model.actions.writingChanges(place: sermon.uid).last?.uid)
        XCTAssertTrue(run([["op": "sermon", "sermon": sermon.uid, "restoreDrop": removal]], model).problems.isEmpty)
        XCTAssertFalse(try XCTUnwrap(model.actions.sermonStretches(sermon).first).removed)
        XCTAssertFalse(run([["op": "sermon", "sermon": sermon.uid, "startedAt": "2026-10-30T10:00:00Z"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "sermon", "sermon": sermon.uid, "startedAt": NSNull()]], model).problems.isEmpty)
        XCTAssertTrue(run([["op": "open", "sermon": sermon.uid, "scroll": true]], model).problems.isEmpty)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, "Claude's open lands in the box"); XCTAssertNil(model.sermonScrollUID)
    }

    func testPlaceMarkDryRunVersionUndoAndLinkedRefusal() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        var anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        anchor.sourceHash = "old"; anchor.quote = "old words"
        let mark = try model.actions.highlight(anchor, color: "blue")
        let count = model.actions.markVersions(of: mark.uid).count
        let op: [[String: Any]] = [["op": "placeMark", "highlight": mark.uid, "passage": "Example 1:2", "words": "Another phrase"]]
        XCTAssertTrue(run(op, model, dryRun: true).problems.isEmpty)
        XCTAssertEqual(mark.anchor, anchor)
        XCTAssertTrue(run(op, model).problems.isEmpty)
        XCTAssertEqual(mark.quote, "Another phrase")
        XCTAssertEqual(model.actions.markVersions(of: mark.uid).count, count + 1)
        XCTAssertEqual(run(op, model).outcomes.first?.status, "skip")
        try model.actions.undo(XCTUnwrap(model.actions.latestHighlightAction()))
        XCTAssertEqual(mark.anchor, anchor)
        let note = try model.actions.newNote(try StudyActions.anchor(in: chapter, start: 2, end: 2), body: "Synthetic note")
        try model.actions.changeMark(mark) { $0.noteUID = note.uid }
        XCTAssertFalse(run(op, model).problems.isEmpty)
        XCTAssertEqual(mark.anchor, anchor)
    }

    func testMeaningOpsDryRunAliasesRepeatSafetyAndHighlightMeaning() throws {
        let model = makeModel()
        let add: [[String: Any]] = [["op": "meaning", "action": "add", "name": "Holy", "color": "gold", "as": "holy"],
                                   ["op": "highlight", "passage": "Example 1:2", "meaning": "@holy"]]
        XCTAssertTrue(run(add, model, dryRun: true).problems.isEmpty)
        XCTAssertTrue(model.actions.meaningVersions().isEmpty)
        XCTAssertTrue(run(add, model).problems.isEmpty)
        XCTAssertEqual(model.actions.liveMarks().first?.meaningUID, model.actions.meanings().first?.meaningUID)
        let count = model.actions.meaningVersions().count
        XCTAssertTrue(run(add, model).outcomes.allSatisfy { $0.status == "skip" })
        XCTAssertEqual(model.actions.meaningVersions().count, count)
        let uid = try XCTUnwrap(model.actions.meanings().first?.meaningUID)
        for change: [String: Any] in [["action": "rename", "name": "Set apart"], ["action": "recolour", "color": "green"],
                                      ["action": "reorder", "order": 8.0], ["action": "remove"], ["action": "restore"]] {
            let op = change.merging(["op": "meaning", "meaning": uid]) { _, b in b }
            XCTAssertTrue(run([op], model).problems.isEmpty)
            XCTAssertEqual(run([op], model).outcomes.first?.status, "skip")
        }
        let readd = run([["op": "meaning", "action": "add", "name": "Holy", "color": "gold"]], model)
        XCTAssertEqual(readd.outcomes.first?.status, "skip", "repeating add under a former name must keep its identity")
        XCTAssertEqual(model.actions.meaningVersions().count, count + 5)
        XCTAssertEqual(model.actions.shownMeaning(try XCTUnwrap(model.actions.liveMarks().first))?.name, "Holy")
    }

    func testPlanReadingDaysAndSkipsThroughOps() throws {
        // Lane Plan reading days: changePlan's readingDays and keep, skipPlanDay and undoSkip; none
        // writes the reading log.
        let model = makeModel()
        let today = model.today
        XCTAssertTrue(run([["op": "startPlan", "kind": "custom", "books": ["Example"], "days": 14, "start": today]], model).problems.isEmpty)
        let plan = try XCTUnwrap(model.actions.fetch(ReadingPlan.self).first)
        let set = run([["op": "changePlan", "plan": plan.uid, "readingDays": "mon,wed,fri", "keep": "end"]], model)
        XCTAssertTrue(set.problems.isEmpty, "\(set.problems)")
        XCTAssertEqual(plan.readingDays, "mon,wed,fri")
        XCTAssertFalse(run([["op": "changePlan", "plan": plan.uid, "readingDays": "someday"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "changePlan", "plan": plan.uid, "readingDays": "mon", "keep": "both"]], model).problems.isEmpty)
        let skipDay = Day.adding(1, to: today)
        let skipped = run([["op": "skipPlanDay", "plan": plan.uid, "day": skipDay]], model)
        XCTAssertTrue(skipped.problems.isEmpty, "\(skipped.problems)")
        XCTAssertTrue(model.actions.skips(of: plan).contains(skipDay))
        XCTAssertEqual(run([["op": "skipPlanDay", "plan": plan.uid, "day": skipDay]], model).outcomes.first?.status, "skip")
        XCTAssertFalse(run([["op": "skipPlanDay", "plan": plan.uid, "day": "2001-01-01"]], model).problems.isEmpty, "not in the plan")
        XCTAssertTrue(run([["op": "undoSkip", "plan": plan.uid, "day": skipDay]], model).problems.isEmpty)
        XCTAssertFalse(model.actions.skips(of: plan).contains(skipDay))
        XCTAssertTrue(model.actions.fetch(ReadingEntry.self).isEmpty, "the reading log untouched")
    }

    func testLabelQuestionProtectsSameWordsAndRereadPreviewDoesNoWork() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        let note = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Synthetic note")
        let drawing = try model.actions.saveDrawing(.init(width: 1000, height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])
        ]))
        try model.actions.edit(note, from: model.actions.current(note), body: DrawingFormat.reference(drawing.uid))
        let flag = try model.actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 10, y: 10, width: 100, height: 60))
        XCTAssertTrue(try model.actions.recordReading(.init(raw: "Synthetic", text: "Synthetic"), for: flag.uid))
        let preview = run([["op": "labelQuestion", "question": flag.uid, "reread": true]], model, dryRun: true)
        XCTAssertEqual(preview.outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.markReadingIDs.isEmpty)
        XCTAssertEqual(run([["op": "labelQuestion", "question": flag.uid, "label": "Synthetic"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(flag.labelOrigin, "user", "confirming unchanged words still protects them")
        XCTAssertEqual(run([["op": "labelQuestion", "question": flag.uid, "reread": true]], model).outcomes.map(\.status), ["skip"])
        let all = run([["op": "labelQuestion", "reread": true, "all": true]], model, dryRun: true)
        XCTAssertEqual(all.outcomes.map(\.status), ["would"])
        XCTAssertEqual(run([["op": "labelQuestion", "question": flag.uid, "reread": true, "label": "Bad"]], model).outcomes.map(\.status), ["problem"])
    }

    func testSermonRecordingOpsValidatePreviewNudgeRemoveAndRestore() throws {
        defer { withExtendedLifetime(container) {} }
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Synthetic recording")
        let set: [String: Any] = ["op": "sermonRecording", "sermon": sermon.uid, "action": "set", "kind": "audio",
                                  "link": "file:///synthetic.mp3", "startsAt": 24]
        XCTAssertEqual(run([set], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertNil(model.actions.recording(of: sermon))
        XCTAssertEqual(run([set], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([set], model).outcomes.map(\.status), ["skip"])
        let ops: [[String: Any]] = [
            ["op": "sermonRecording", "sermon": sermon.uid, "action": "nudge", "seconds": 10],
            ["op": "sermonRecording", "sermon": sermon.uid, "action": "remove"],
            ["op": "sermonRecording", "sermon": sermon.uid, "action": "restore"]]
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), ["did", "did", "did"])
        XCTAssertEqual(model.actions.recording(of: sermon)?.choice?.startsAt, 34)
        XCTAssertEqual(run([["op": "sermonRecording", "sermon": sermon.uid, "action": "nudge", "seconds": -100]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([set.merging(["startsAt": -1]) { _, b in b }], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(model.actions.recording(of: sermon)?.choice?.startsAt, 34)
    }

    /// Every work's read tick (decision 90): on verses within a chapter, by the work's id or name;
    /// unmarking keeps the record.
    func testMarkCommentaryReadTicksAWorkOnVerses() throws {
        let model = makeModel()
        let work = Sermons.expositions.id
        XCTAssertEqual(run([["op": "markCommentaryRead", "passage": "Example 1:2", "work": work]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.commentaryReads(book: "Example", chapter: 1, start: 2, end: 2).isEmpty, "a dry run changes nothing")
        let done = run([["op": "markCommentaryRead", "passage": "Example 1:2", "work": Sermons.expositions.short]], model)
        XCTAssertEqual(done.outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.commentaryReads(book: "Example", chapter: 1, start: 2, end: 2), [work])
        XCTAssertEqual(run([["op": "markCommentaryRead", "passage": "Example 1:2", "work": work]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "unmarkCommentaryRead", "passage": "Example 1:2", "work": work]], model).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.actions.commentaryReads(book: "Example", chapter: 1, start: 2, end: 2).isEmpty)
        XCTAssertEqual(model.actions.fetch(CommentaryRead.self).count, 1, "unmarking keeps the record")
        XCTAssertEqual(run([["op": "markCommentaryRead", "passage": "Example 1", "work": work]], model).outcomes.map(\.status), ["problem"],
                       "a whole chapter isn't verses")
        XCTAssertEqual(run([["op": "markCommentaryRead", "passage": "Example 1:2", "work": "No Such Work"]], model).outcomes.map(\.status), ["problem"])
    }

    /// Your works (lane Commentary order): set by id or name, top first; the same list again is a
    /// skip, [] takes every work out keeping the record, and an unknown work is refused.
    func testSetCommentaryOrderSetsYourWorks() throws {
        let model = makeModel()
        let work = Sermons.expositions.id
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": [work]]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.commentaryOrder().isEmpty, "a dry run changes nothing")
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": [Sermons.expositions.short]]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.commentaryOrder().works, [work])
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": [work]]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": [] as [String]]], model).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.actions.commentaryOrder().isEmpty)
        XCTAssertEqual(model.actions.fetch(CommentaryOrder.self).count, 1, "emptying keeps the record")
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": ["No Such Work"]]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "setCommentaryOrder"]], model).outcomes.map(\.status), ["problem"])
    }

    /// Commentary templates (lane Commentary templates): `template` names one (made when no kept
    /// template has the name), `others` orders the rest and is kept when left out; rename, remove
    /// (Your order stays) and restore; a removed name makes a new template; a dry run makes nothing.
    func testCommentaryTemplateOps() throws {
        let model = makeModel()
        let work = Sermons.expositions.id
        let none = [String]()
        try model.actions.setCommentaryOrder(.init(others: [work]))
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": none]], model).outcomes.map(\.status), ["skip"], "left out, others are kept")
        XCTAssertEqual(model.actions.commentaryOrder().others, [work])
        XCTAssertEqual(run([["op": "setCommentaryOrder", "template": "Gospels", "works": [work]]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertEqual(model.actions.commentaryTemplates().count, 1, "a dry run makes nothing")
        let made = run([["op": "setCommentaryOrder", "template": "Gospels", "works": [work]]], model)
        XCTAssertEqual(made.outcomes.map(\.status), ["did"])
        let uid = try XCTUnwrap(made.outcomes.first?.made["commentaryOrder"])
        XCTAssertEqual(model.actions.commentaryOrder(uid).works, [work])
        XCTAssertEqual(model.actions.commentaryOrder().others, [work], "Your order is left as it was")
        XCTAssertEqual(run([["op": "setCommentaryOrder", "template": "gospels", "works": [work]]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "setCommentaryOrder", "template": "Gospels", "works": none, "others": [work]]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.commentaryOrder(uid), .init(others: [work]))
        XCTAssertEqual(run([["op": "setCommentaryOrder", "works": none, "others": ["No Such Work"]]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "renameCommentaryTemplate", "template": "Gospels", "name": "John"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.commentaryTemplates().map(\.name), ["Your order", "John"])
        XCTAssertEqual(run([["op": "removeCommentaryTemplate", "template": "Your order"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "removeCommentaryTemplate", "template": "John"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.commentaryTemplates().map(\.name), ["Your order"])
        let again = run([["op": "setCommentaryOrder", "template": "John", "works": [work]]], model)
        XCTAssertEqual(again.outcomes.map(\.status), ["did"])
        XCTAssertNotEqual(again.outcomes.first?.made["commentaryOrder"], uid, "a removed name makes a new template")
        XCTAssertEqual(run([["op": "restoreCommentaryTemplate", "template": uid]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "renameCommentaryTemplate", "template": "John", "name": "Luke"]], model).outcomes.map(\.status), ["problem"],
                       "two templates called John: by name is refused")
        XCTAssertEqual(model.actions.fetch(CommentaryOrder.self).count, 3, "nothing is deleted")
    }

    /// The branch review's cases (lane Commentary templates): a name made twice in one file is one
    /// template; a removed template's id is refused, never a template named after it; "Your order"
    /// still names the first template once he has renamed it.
    func testCommentaryTemplateOpsNeverMakeATemplateNamedAfterAnIDOrTwice() throws {
        let model = makeModel()
        let work = Sermons.expositions.id
        let none = [String]()
        let twice = run([["op": "setCommentaryOrder", "template": "Acts", "works": [work]],
                         ["op": "setCommentaryOrder", "template": "Acts", "works": none, "others": [work]]], model)
        XCTAssertEqual(twice.outcomes.map(\.status), ["did", "did"])
        XCTAssertEqual(model.actions.commentaryTemplates().filter { $0.name == "Acts" }.count, 1, "one Acts, not two")
        let acts = try XCTUnwrap(model.actions.commentaryTemplates().first { $0.name == "Acts" }?.uid)
        XCTAssertEqual(model.actions.commentaryOrder(acts), .init(others: [work]), "the second op set the one the first made")
        XCTAssertEqual(run([["op": "removeCommentaryTemplate", "template": "Acts"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "setCommentaryOrder", "template": acts, "works": [work]]], model).outcomes.map(\.status), ["problem"],
                       "a removed template's id is refused")
        XCTAssertFalse(model.actions.commentaryTemplates().contains { $0.name == acts }, "no template named after a uid")
        XCTAssertEqual(run([["op": "renameCommentaryTemplate", "name": "Mine"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "setCommentaryOrder", "template": "Your order", "works": [work]]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.commentaryTemplates().map(\.name), ["Mine"], "Your order is the first template, renamed")
        XCTAssertEqual(model.actions.commentaryOrder().works, [work])
    }

    /// A drag in Every source while another template shows lands in that template, never in Your
    /// order (the branch review); removed on another device, the device falls back to Your order.
    func testADropLandsInTheTemplateShowing() throws {
        let model = makeModel()
        defer { model.commentaryTemplate = CommentaryOrder.mine }
        try model.actions.setCommentaryOrder(.init(works: ["alpha"]))
        model.newCommentaryTemplate(named: "Acts", .init(works: ["alpha"]))
        let acts = try XCTUnwrap(model.actions.commentaryTemplates().first { $0.name == "Acts" }?.uid)
        XCTAssertEqual(model.commentaryTemplateShowing, acts, "a new template shows on this device")
        model.dropCommentary("beta", onto: "alpha", shown: ["alpha", "beta"], crossing: true)
        XCTAssertEqual(model.actions.commentaryOrder(acts).works, ["beta", "alpha"], "dropped above alpha, into Your works")
        XCTAssertEqual(model.actions.commentaryOrder().works, ["alpha"], "Your order is left as it was")
        try model.actions.removeCommentaryTemplate(acts)
        XCTAssertEqual(model.commentaryTemplateShowing, CommentaryOrder.mine)
        model.dropCommentary("beta", onto: "alpha", shown: ["alpha", "beta"], crossing: false)
        XCTAssertEqual(model.actions.fetch(CommentaryOrder.self).filter { $0.uid == acts }.map(\.template.works), [["beta", "alpha"]],
                       "a removed template is never written to")
        XCTAssertEqual(model.actions.commentaryOrder().others.first, "beta", "the drop went to Your order")
    }

    /// The Library's Finished (lane Lib): a work he has opened is marked Finished on every copy of
    /// its place, or taken up again with `"finished": false`; nothing is deleted, and a resource
    /// that isn't a reader work, or a work never opened, is refused.
    func testFinishBookMarksAWorkFinishedAndTakesItUpAgain() throws {
        let model = makeModel()
        let book = "book:made-up"
        container.mainContext.insert(ReadingPlace(uid: book, key: "made-up", number: 2, paragraph: 1, title: "Chapter 1"))
        container.mainContext.insert(ReadingPlace(uid: book, key: "made-up", number: 3, paragraph: 1, title: "Chapter 2"))
        try container.mainContext.save()
        XCTAssertEqual(run([["op": "finishBook", "book": book]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertFalse(model.actions.isFinished(book), "a dry run changes nothing")
        let done = run([["op": "finishBook", "book": book, "finished": true]], model)
        XCTAssertEqual(done.outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.actions.isFinished(book))
        XCTAssertEqual(model.actions.readingPlaces(of: book).compactMap(\.finishedAt).count, 2, "every copy")
        XCTAssertEqual(run([["op": "finishBook", "book": book]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "finishBook", "book": book, "finished": false]], model).outcomes.map(\.status), ["did"])
        XCTAssertFalse(model.actions.isFinished(book))
        XCTAssertEqual(model.actions.readingPlaces(of: book).count, 2, "taking it up again keeps every place")
        XCTAssertEqual(run([["op": "finishBook", "book": book, "finished": false]], model).outcomes.map(\.status), ["skip"])
        // Refused: not a reader work, never opened, a `finished` that isn't true or false.
        XCTAssertEqual(run([["op": "finishBook", "book": "NASB95"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "finishBook", "book": "source:KJV"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "finishBook", "book": "commentary:never-opened"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertTrue(model.actions.readingPlaces(of: "commentary:never-opened").isEmpty, "no place is made")
        XCTAssertEqual(run([["op": "finishBook", "book": book, "finished": "yes"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "finishBook"]], model).outcomes.map(\.status), ["problem"])
    }

    /// Claude's section op names the left margin (lane side-margins); the right when left out.
    func testPageWritingAddsASectionInTheLeftMargin() throws {
        let model = makeModel()
        XCTAssertEqual(run([["op": "pageWriting", "section": "Example 1:2", "title": "Left", "side": "left"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "pageWriting", "section": "Example 1:2", "title": "Right"]], model).outcomes.map(\.status), ["did"])
        let sections = model.actions.pageWritings(book: "Example", chapter: 1)
        XCTAssertEqual(sections.first { $0.title == "Left" }?.margin, .left)
        XCTAssertEqual(sections.first { $0.title == "Right" }?.margin, .right)
        XCTAssertEqual(run([["op": "pageWriting", "section": "Example 1:2", "title": "Up", "side": "top"]], model).outcomes.map(\.status), ["problem"],
                       "only left or right")
    }

    /// Make room through Claude (lane 5): openRoom with `lines` opens kept room that many lines high,
    /// or sets room already there to it; `writing` + `lines` sizes a room, never below its writing;
    /// nothing is deleted.
    func testPageWritingOpensAndSizesRoomInLines() throws {
        let model = makeModel()
        let lineEms = PageWritings.lineEms(ReadingLook.shared.style)
        XCTAssertEqual(run([["op": "pageWriting", "openRoom": "Example 1:2", "lines": 8]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.pageWritings(book: "Example", chapter: 1).isEmpty, "a dry run changes nothing")
        XCTAssertEqual(run([["op": "pageWriting", "openRoom": "Example 1:2", "lines": 8]], model).outcomes.map(\.status), ["did"])
        let room = try XCTUnwrap(model.actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertTrue(room.keep)
        XCTAssertEqual(room.height, 8 * lineEms, accuracy: 0.001)
        // openRoom again with another size sets the same room to it.
        XCTAssertEqual(run([["op": "pageWriting", "openRoom": "Example 1:1-2", "lines": 12]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.pageWritings(book: "Example", chapter: 1).count, 1)
        XCTAssertEqual(room.height, 12 * lineEms, accuracy: 0.001)
        // Sized by its ID; the same size again is a skip; never below its writing (ink on its 5th line).
        let id = String(room.uid.prefix(8))
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "lines": 4]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: lineEms), 4)
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "lines": 4]], model).outcomes.map(\.status), ["skip"])
        let low = DrawingData.Stroke(tool: "pen", color: "ink", size: 2,
                                     points: [[10, 4.5 * lineEms * PageWritings.referenceEm, 0.5], [90, 4.5 * lineEms * PageWritings.referenceEm, 0.5]])
        try model.actions.write(room, strokes: [low], height: room.height)
        let shrunk = run([["op": "pageWriting", "writing": id, "lines": 1]], model)
        XCTAssertEqual(shrunk.outcomes.map(\.status), ["did"])
        XCTAssertTrue(shrunk.outcomes.first?.detail.contains("its writing needs 5 lines") ?? false, "\(shrunk.outcomes)")
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: lineEms), 5)
        XCTAssertFalse(PageWritings.isEmpty(room.drawn), "sizing never touches the writing")
        // Out of range, or on a margin section, or mixed with fold: refused, nothing changed.
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "lines": 61]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "pageWriting", "openRoom": "Example 1:3", "lines": 0]], model).outcomes.map(\.status), ["problem"])
        let section = try model.actions.addSection(book: "Example", chapter: 1, start: 3, end: 3, title: "Q", height: lineEms * 2)
        XCTAssertEqual(run([["op": "pageWriting", "writing": String(section.uid.prefix(8)), "lines": 4]], model).outcomes.map(\.status), ["problem"])
        // Removed room is restored, not sized.
        try model.actions.remove(room)
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "lines": 8]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(model.actions.fetch(PageWriting.self).count, 2, "nothing deleted")
    }

    func testLeafOpsAndShowNotePageUseTheExistingDrawingBox() throws {
        let model = makeModel()
        XCTAssertEqual(run([["op": "leaf", "action": "add", "passage": "Example 1:2", "title": "Thoughts"]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.fetch(WritingLeaf.self).isEmpty)
        let made = run([["op": "leaf", "action": "add", "passage": "Example 1:2", "title": "Thoughts"]], model)
        XCTAssertEqual(made.outcomes.map(\.status), ["did"])
        let id = try XCTUnwrap(made.outcomes.first?.made["leaf"])
        XCTAssertEqual(run([["op": "leaf", "action": "retitle", "leaf": id, "title": "Changed"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "leaf", "action": "move", "leaf": id, "passage": "Example 1:3", "order": 0.5]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.leaf(id)?.afterVerse, 3)
        XCTAssertEqual(run([["op": "leaf", "action": "remove", "leaf": id]], model).outcomes.map(\.status), ["did"])
        XCTAssertNotNil(model.actions.leaf(id)?.removedAt)
        XCTAssertEqual(run([["op": "leaf", "action": "restore", "leaf": id]], model).outcomes.map(\.status), ["did"])
        let note = try model.actions.newNote(anchor(2), body: "Synthetic note")
        XCTAssertEqual(run([["op": "showNotePage", "note": note.uid]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.drawing?.leafUID, WritingLeaves.noteUID(note.uid))
        XCTAssertEqual(run([["op": "showNotePage", "open": false]], model).outcomes.map(\.status), ["did"])
        XCTAssertNil(model.drawing)
    }

    func testCheckpointedLeafInkAfterRefusedSaveSurvivesCloseAndPageSwitch() throws {
        for reopen in [false, true] { for switchPage in [false, true] {
            let first = makeModel()
            let note = try first.actions.newNote(anchor(2), body: "Synthetic leaf recovery")
            let leaf = try first.actions.addLeaf(note.anchor, noteUID: note.uid)
            let original = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
                .init(tool: "pen", color: "ink", size: 4, points: [[100, 10, 0.5], [140, 60, 0.6]])])
            try first.actions.writeLeaf(leaf, page: "page", baseline: [], drawing: original)
            first.openLeaf(leaf, page: "page")
            let controller = DrawingController(), surface = StrokeStore()
            controller.surface = surface; surface.controller = controller; surface.extras.controller = controller
            first.activeDrawing = controller
            controller.pageWidth = original.width; controller.pageHeight = original.height; controller.pagePaper = original.paper
            controller.usesLeafHistory = true
            controller.leafBaseline = try XCTUnwrap(first.drawing).leafBaseline
            controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
            controller.saved(original)
            var ink = original
            ink.strokes.append(.init(tool: "pen", color: "ink", size: 4, points: [[500, 10, 0.5], [540, 60, 0.6]]))
            surface.strokesList = ink.strokes; controller.changes += 1
            // Its note trashed on another device leaves this canvas open. Saving its new stroke is refused.
            // (A removed leaf no longer refuses: its ink is kept with it, 2026-12-07.)
            try first.actions.trash(note)
            XCTAssertFalse(first.keepLeafDrawing(ink, close: false))
            let request = try XCTUnwrap(first.drawing)
            let checkpoint = DrawingCheckpoint(editing: try XCTUnwrap(first.editing), replacing: nil, drawing: ink,
                savedAt: Date(timeIntervalSince1970: 1000), leafUID: leaf.uid, pageUID: "page",
                leafBaseline: WritingElement.encode(request.leafBaseline), leafCanvasSnapshot: controller.leafHistory.recovery)
            try checkpoint.write(in: folder)
            let checkpointBytes = try Data(contentsOf: DrawingCheckpoint.url(in: folder))
            // DrawingSheet.record: a checkpoint is a comparison, not a save in the study.
            controller.saving.recoveryAt = checkpoint.savedAt; controller.saving.inStudy = false
            controller.changesChecked = controller.changes
            XCTAssertFalse(controller.writing)

            let model: AppModel
            let box: DrawingController
            let recoveredSurface: StrokeStore? // keep the reopened canvas alive through the close
            if reopen {
                // The app restarted: the first window is gone (a leaf is never live in two, lane leaf-tabs).
                first.drawing = nil
                model = makeModel(); model.recoverDrawing(folder: folder)
                box = DrawingController(); let loaded = StrokeStore(); recoveredSurface = loaded
                box.surface = loaded; loaded.controller = box; loaded.extras.controller = box
                loaded.strokesList = ink.strokes; model.activeDrawing = box
                box.pageWidth = ink.width; box.pageHeight = ink.height; box.pagePaper = ink.paper
                box.baseline = ink.strokes; box.baselineTexts = []; box.baselineShapes = []; box.baselineTapes = []
                box.usesLeafHistory = true; box.leafBaseline = try XCTUnwrap(model.drawing).leafBaseline
                box.leafHistory.adoptBaseline(box.canvasLeafBaseline)
                if let snapshot = model.drawing?.leafCanvasSnapshot { box.leafHistory.recover(snapshot) }
                box.saving.inStudy = false; box.changesChecked = box.changes
                XCTAssertFalse(box.modified(ink, from: model.drawing?.initial), "a recovered canvas matches its loaded baseline")
                XCTAssertTrue(try XCTUnwrap(model.drawing).hasUnsavedRecovery)
            } else { model = first; box = controller; recoveredSurface = nil }
            defer { withExtendedLifetime(recoveredSurface) {} }
            let opened = try XCTUnwrap(model.drawing), openID = opened.id
            if switchPage {
                model.switchLeafPage(leaf, page: "another")
            } else {
                let result = run([["op": "showNotePage", "open": false]], model)
                XCTAssertEqual(result.outcomes.map(\.status), ["problem"], "a checkpoint must not authorize closing unsaved ink")
            }
            // The disappearance cleanup runs only when the request closes. Model it here so this
            // regression also proves the recovery file survives, rather than just its in-memory ink.
            model.clearClosedDrawingCheckpoint(opened, folder: folder)
            XCTAssertEqual(model.drawing?.id, openID, "a refused save keeps its box open")
            XCTAssertEqual(try? Data(contentsOf: DrawingCheckpoint.url(in: folder)), checkpointBytes)
            XCTAssertFalse(model.finishDrawing(ink), "Done also refuses while the note is trashed")
            XCTAssertEqual(model.drawing?.id, openID)
            XCTAssertEqual(DrawingCheckpoint.read(in: folder)?.drawing, ink)

            // A restart still has every stroke. Restore the note and keep that recovery in it. The window
            // that had the page went with the old process (a leaf is never live in two, lane leaf-tabs).
            model.drawing = nil
            let resumed = makeModel(); resumed.recoverDrawing(folder: folder)
            XCTAssertEqual(resumed.drawing?.initial, ink)
            try resumed.actions.trash(note, restore: true)
            if let recovered = resumed.drawing?.initial { XCTAssertTrue(resumed.keepLeafDrawing(recovered, close: false)) }
            XCTAssertFalse(try XCTUnwrap(resumed.drawing).hasUnsavedRecovery, "a successful leaf save finishes recovery")
            XCTAssertEqual(run([["op": "showNotePage", "open": false]], resumed).outcomes.map(\.status), ["did"],
                           "the successfully saved recovery can now close")
            XCTAssertNil(resumed.drawing)
            let kept = try XCTUnwrap(resumed.actions.leafPages(leaf).first { $0.0 == "page" }?.1)
            XCTAssertEqual(kept, ink); XCTAssertEqual(kept.width, 1300)
            XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 98, y: 8, width: 444, height: 54))
            XCTAssertEqual(kept.strokes.map(\.size), [4, 4])
            DrawingCheckpoint.clear(in: folder)
        } }
    }

    func testTwoRecoveredLeafWindowsKeepTheirOwnCheckpointsWhenClosingOrSwitchingPages() throws {
        for order in [[0, 1], [1, 0]] { for switchPage in [false, true] { for discardA in [false, true] {
            var pages: [(leaf: WritingLeaf, ink: DrawingData)] = []
            var notes: [Note] = []
            let owner = makeModel()
            for slot in 0...1 {
                let note = try owner.actions.newNote(anchor(1 + slot), body: "Synthetic window recovery")
                let leaf = try owner.actions.addLeaf(note.anchor, noteUID: note.uid)
                let x = Double(100 + slot * 200)
                let original = DrawingData(width: 1300 + slot * 400, height: 700, paper: "grid", strokes: [
                    .init(tool: "pen", color: "ink", size: 4, points: [[x, 10, 0.5], [x + 40, 60, 0.6]])])
                try owner.actions.writeLeaf(leaf, page: "page", baseline: [], drawing: original)
                owner.openLeaf(leaf, page: "page")
                var ink = original
                ink.strokes.append(.init(tool: "pen", color: "ink", size: 4, points: [[x + 400, 10, 0.5], [x + 440, 60, 0.6]]))
                let copy = DrawingCheckpoint(editing: try XCTUnwrap(owner.editing), replacing: nil, drawing: ink,
                    savedAt: Date(timeIntervalSince1970: 1000), leafUID: leaf.uid, pageUID: "page",
                    leafBaseline: WritingElement.encode(try XCTUnwrap(owner.drawing).leafBaseline))
                try copy.write(in: folder, slot: slot)
                owner.closeSavedDrawing()
                // Its note trashed elsewhere refuses the save (a removed leaf keeps its ink, 2026-12-07).
                try owner.actions.trash(note)
                pages.append((leaf, ink)); notes.append(note)
            }
            var windows: [(model: AppModel, box: DrawingController, surface: StrokeStore, request: AppModel.DrawingRequest, bytes: Data)] = []
            for slot in order {
                let model = makeModel(slot: slot); model.recoverDrawing(folder: folder)
                let request = try XCTUnwrap(model.drawing), ink = pages[slot].ink
                XCTAssertTrue(request.hasUnsavedRecovery)
                XCTAssertEqual(request.recovery?.slot, slot)
                let box = DrawingController(), surface = StrokeStore()
                box.surface = surface; surface.controller = box; surface.extras.controller = box
                surface.strokesList = ink.strokes; model.activeDrawing = box
                box.pageWidth = ink.width; box.pageHeight = ink.height; box.pagePaper = ink.paper
                box.baseline = ink.strokes; box.baselineTexts = []; box.baselineShapes = []; box.baselineTapes = []
                box.usesLeafHistory = true; box.leafBaseline = request.leafBaseline
                box.leafHistory.adoptBaseline(box.canvasLeafBaseline)
                box.saving.inStudy = false; box.changesChecked = box.changes
                XCTAssertFalse(box.modified(ink, from: request.initial))
                XCTAssertFalse(model.keepLeafDrawing(ink, close: false), "the trashed note refuses this window's recovery")
                windows.append((model, box, surface, request, try Data(contentsOf: DrawingCheckpoint.url(in: folder, slot: slot))))
            }
            windows.sort { $0.model.slot < $1.model.slot }
            // Neither a stale request nor another window can acknowledge this recovery.
            windows[0].model.finishDrawingRecovery(windows[1].request)
            windows[1].model.finishDrawingRecovery(windows[0].request)
            for window in windows {
                window.request.recovery?.finish(request: window.request.id, slot: 1 - window.model.slot)
                XCTAssertTrue(window.request.hasUnsavedRecovery)
            }
            for window in windows {
                let model = window.model, slot = model.slot
                if switchPage { model.switchLeafPage(pages[slot].leaf, page: "another") }
                else {
                    XCTAssertEqual(run([["op": "showNotePage", "open": false]], model).outcomes.map(\.status), ["problem"])
                }
                model.clearClosedDrawingCheckpoint(window.request, folder: folder)
                XCTAssertEqual(model.drawing?.id, window.request.id, "recovering the other slot cannot release this box")
                for other in windows {
                    XCTAssertEqual(try? Data(contentsOf: DrawingCheckpoint.url(in: folder, slot: other.model.slot)), other.bytes,
                                   "each window keeps its own exact recovery bytes")
                }
            }
            let a = windows[0], b = windows[1]
            if discardA { a.model.closeDrawingBox() }
            else {
                try a.model.actions.trash(notes[0], restore: true)
                XCTAssertTrue(a.model.keepLeafDrawing(pages[0].ink, close: false))
                XCTAssertEqual(run([["op": "showNotePage", "open": false]], a.model).outcomes.map(\.status), ["did"])
                XCTAssertEqual(a.model.actions.leafPages(pages[0].leaf).first?.1, pages[0].ink)
            }
            a.model.clearClosedDrawingCheckpoint(a.request, folder: folder)
            XCTAssertNil(a.model.drawing)
            XCTAssertFalse(a.request.hasUnsavedRecovery, "captured view copies see their own save/discard acknowledgement")
            XCTAssertTrue(b.request.hasUnsavedRecovery)
            XCTAssertNil(DrawingCheckpoint.read(in: folder, slot: 0))
            XCTAssertEqual(run([["op": "showNotePage", "open": false]], b.model).outcomes.map(\.status), ["problem"],
                           "saving/discarding A must not release B")
            b.model.switchLeafPage(pages[1].leaf, page: "another")
            XCTAssertEqual(b.model.drawing?.id, b.request.id)
            XCTAssertEqual(try? Data(contentsOf: DrawingCheckpoint.url(in: folder, slot: 1)), b.bytes)
            // A restart: the window that had the page went with the old process (lane leaf-tabs).
            b.model.drawing = nil
            let resumed = makeModel(slot: 1); resumed.recoverDrawing(folder: folder)
            XCTAssertEqual(resumed.drawing?.initial, pages[1].ink)
            try resumed.actions.trash(notes[1], restore: true)
            if let ink = resumed.drawing?.initial { XCTAssertTrue(resumed.keepLeafDrawing(ink, close: false)) }
            let kept = try XCTUnwrap(resumed.actions.leafPages(pages[1].leaf).first?.1)
            XCTAssertEqual(kept, pages[1].ink); XCTAssertEqual(kept.width, 1700)
            XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 298, y: 8, width: 444, height: 54))
            XCTAssertEqual(kept.strokes.map(\.size), [4, 4])
            DrawingCheckpoint.clear(in: folder, slot: 1)
        } } }
    }

    func testSavingLeafAsNewNoteKeepsTheOriginalAndMakesNoDrawing() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(2), body: "Synthetic original")
        let leaf = try model.actions.addLeaf(note.anchor, noteUID: note.uid)
        model.openLeaf(leaf)
        note.deletedAt = .now; try container.mainContext.save()
        let data = DrawingData(width: 1300, height: 300, paper: "grid", strokes: [.init(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.5], [1250, 120, 0.5]])])
        XCTAssertTrue(model.saveDrawingAsNewNote(data))
        XCTAssertEqual(model.actions.fetch(Drawing.self).count, 0)
        XCTAssertEqual(model.actions.fetch(Note.self).count, 2)
        XCTAssertNotNil(note.deletedAt); XCTAssertEqual(model.actions.body(note), "Synthetic original")
        let copied = try XCTUnwrap(model.drawing?.leafUID.flatMap(model.actions.leaf))
        XCTAssertNotEqual(copied.uid, leaf.uid)
        let page = try XCTUnwrap(model.actions.leafPages(copied).first?.1)
        XCTAssertEqual(page.strokes, data.strokes); XCTAssertEqual(page.strokes[0].size, 4)
        XCTAssertEqual(WritingLeaves.bounds(page)?.maxX, 1252)
    }

    func testLeafCanFollowARecordedMissingVerseWithoutInventingItsWords() throws {
        let model = makeModel()
        let made = run([["op": "leaf", "action": "add", "passage": "Example 1:3"]], model)
        XCTAssertEqual(made.outcomes.map(\.status), ["did"], "\(made.problems)")
        let leaf = try XCTUnwrap(made.outcomes.first?.made["leaf"].flatMap(model.actions.leaf))
        XCTAssertEqual(leaf.afterVerse, 3); XCTAssertEqual(leaf.quote, "")
        XCTAssertEqual(leaf.sourceHash, model.chapter?.sha256)
        let absent = run([["op": "leaf", "action": "move", "leaf": leaf.uid, "passage": "Example 1:99"]], model)
        XCTAssertEqual(absent.outcomes.map(\.status), ["problem"]); XCTAssertEqual(leaf.afterVerse, 3)
        XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
    }

    func testNewLeafHandwritingAndTypedSaveShareOneReservedNote() throws {
        let model = makeModel()
        model.selection = .init(start: 2, end: 2); model.handwrite()
        let pending = try XCTUnwrap(model.drawing?.leafNoteUID)
        XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
        model.editorText = "Typed while writing "
        model.save(keepingTyped: true)
        XCTAssertEqual(model.editing?.noteUID, pending)
        let data = DrawingData(height: 300, paper: "plain", strokes: [.init(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.5], [70, 20, 0.5]])])
        XCTAssertTrue(model.keepDrawing(data))
        XCTAssertEqual(model.actions.fetch(Note.self).count, 1)
        XCTAssertEqual(model.drawing?.leafUID, WritingLeaves.noteUID(pending))
        XCTAssertEqual(model.editorText, "Typed while writing ")
        XCTAssertEqual(model.actions.fetch(Drawing.self).count, 0)
    }

    func testRepeatedBoxSavesAndNewNoteCopiesNeverReaddAStandingErase() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(2), body: "Synthetic original")
        let leaf = try model.actions.addLeaf(note.anchor, noteUID: note.uid)
        let a = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.5], [70, 20, 0.5]])
        let b = DrawingData.Stroke(tool: "pen", color: "blue", size: 6, points: [[110, 110, 0.5], [170, 120, 0.5]])
        let data = DrawingData(height: 300, paper: "plain", strokes: [a, b])
        try model.actions.writeLeaf(leaf, page: "page", baseline: [], drawing: data)
        model.openLeaf(leaf)
        let id = try XCTUnwrap(model.actions.leafElements(leaf).first { $0.value(DrawingData.Stroke.self) == a }?.id)
        try model.actions.removeElements([id], place: leaf.uid)
        for _ in 0..<3 { XCTAssertTrue(model.keepDrawing(data)); XCTAssertEqual(model.actions.leafPages(leaf).first?.1.strokes, [b]) }
        XCTAssertTrue(model.saveDrawingAsNewNote(data))
        let copy = try XCTUnwrap(model.drawing?.leafUID.flatMap(model.actions.leaf))
        for _ in 0..<3 { XCTAssertTrue(model.keepDrawing(data)); XCTAssertEqual(model.actions.leafPages(copy).first?.1.strokes, [b]) }
        XCTAssertEqual(model.actions.leafPages(copy).first?.1.strokes.first?.size, 6)
        XCTAssertEqual(WritingLeaves.bounds(try XCTUnwrap(model.actions.leafPages(copy).first?.1))?.maxX, 173)
    }

    func testAmbiguousHistoryStaysHeldAndOpensItsOriginalDrawingBox() throws {
        let model = makeModel()
        let data = DrawingData(width: 1300, height: 300, paper: "grid", strokes: [.init(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.5], [1250, 120, 0.5]])])
        let a = try model.actions.saveDrawing(data), b = try model.actions.saveDrawing(data), c = try model.actions.saveDrawing(data)
        let note = try model.actions.newNote(anchor(2), body: DrawingFormat.reference(a.uid) + "\n\n" + DrawingFormat.reference(b.uid))
        try model.actions.edit(note, from: model.actions.current(note), body: "Synthetic words")
        try model.actions.edit(note, from: model.actions.current(note), body: "Synthetic words\n\n" + DrawingFormat.reference(c.uid))
        XCTAssertFalse(try model.actions.moveNoteHandwriting(note))
        XCTAssertNotNil(LeafMigrationCache.of(model.context).held[note.uid])
        model.openNoteLeaf(note)
        XCTAssertNil(model.drawing?.leafUID); XCTAssertEqual(model.drawing?.replacing, c.uid)
        XCTAssertEqual(model.drawing?.initial?.width, 1300)
        XCTAssertEqual(model.drawing?.initial?.strokes.first?.size, 4)
        XCTAssertEqual(model.drawing?.initial.flatMap(WritingLeaves.bounds)?.maxX, 1252)
    }

    /// startPlan's two calendar kinds from lane content-plans: the Five Day schedule from `start`, its
    /// readings Monday to Friday; Horner's ten lists only with all 66 books in the library.
    func testStartPlanFiveDayAndHorner() throws {
        let openLibrary = try ContentPlansTests.makeLibrary(in: folder)
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false, openLibrary: openLibrary)
        let five = run([["op": "startPlan", "kind": "fiveday", "start": "2026-11-21"]], model)
        XCTAssertTrue(five.problems.isEmpty, "\(five.problems)")
        let plan = try XCTUnwrap(model.actions.fetch(ReadingPlan.self).first)
        XCTAssertEqual([plan.kind, plan.name, plan.startOn, plan.endOn], ["fiveday", Daily.fiveDayName, "2026-11-21", "2027-11-19"])
        XCTAssertEqual(plan.trackBooks.prefix(3).map { $0 }, [[], [], ["Example 1", "Example 2"]])
        // The test library holds one book, so Horner's lists can't be made: refused, nothing started.
        let horner = run([["op": "startPlan", "kind": "horner"]], model)
        XCTAssertFalse(horner.problems.isEmpty)
        XCTAssertEqual(model.actions.fetch(ReadingPlan.self).count, 1)
        XCTAssertFalse(run([["op": "startPlan", "kind": "fiveday", "start": "21 November"]], model).problems.isEmpty)
    }

    /// startPlan kind "days": a plan of his own days as written (Advent 2026), whole chapters or verses of
    /// one chapter each day, kept as a calendar plan; bad readings refused whole; sent again, it skips.
    func testStartPlanFromHisOwnDays() throws {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let ops: [[String: Any]] = [["op": "startPlan", "kind": "days", "name": "Advent 2026", "start": "2026-11-30",
                                     "readings": [["Example 1:1-2"], ["example 1:3–4", "Example 1"]]]]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let plan = try XCTUnwrap(model.actions.fetch(ReadingPlan.self).first)
        XCTAssertEqual([plan.kind, plan.name, plan.startOn, plan.endOn], ["topical", "Advent 2026", "2026-11-30", "2026-12-01"])
        XCTAssertEqual(plan.trackBooks, [["Example 1:1-2"], ["Example 1:3-4", "Example 1"]])
        let first = Daily.status(plan, today: "2026-11-30", reads: [:], chapters: [:])
        XCTAssertEqual(first.portion.map(\.label), ["Example 1:1–2"])
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), ["skip"])
        for bad: [String: Any] in [["readings": [["Example 2"]]], ["readings": [["Example 1:x"]]], ["readings": [["Nowhere 1"]]],
                                   ["readings": []], ["name": ""]] {
            var op = ops[0].merging(bad) { $1 }
            op["name"] = bad["name"] ?? "Another"
            XCTAssertFalse(run([op], model).problems.isEmpty, "\(bad)")
        }
        XCTAssertEqual(model.actions.fetch(ReadingPlan.self).count, 1)
    }

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "file my notes", "dryRun": dryRun, "ops": ops],
                      name: "test", model: model)
    }

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }

    func testOpenMemoryDryRunAndNavigation() {
        let model = makeModel()
        model.showToday()
        let ops: [[String: Any]] = [["op": "open", "view": "memory"]]
        let dry = run(ops, model, dryRun: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertTrue(model.showingToday)
        XCTAssertFalse(model.showingMemory)
        let opened = run(ops, model)
        XCTAssertTrue(opened.problems.isEmpty, "\(opened.problems)")
        XCTAssertEqual(opened.outcomes.first?.detail, "Opened Memory")
        XCTAssertTrue(model.showingMemory)
        XCTAssertFalse(model.showingToday)
        XCTAssertFalse(model.showingPrayer)
        XCTAssertEqual(model.column, .content)
        let reader = run([["op": "open", "passage": "Example 1:2"]], model)
        XCTAssertTrue(reader.problems.isEmpty)
        XCTAssertFalse(model.showingMemory)
        XCTAssertEqual(model.selection?.start, 2)
    }

    func testOpenMemoryOpPreservesAnUnfinishedDrawing() {
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        model.editorText = "Words still being written."
        let request = model.drawing
        let canvas = DrawingController()
        model.activeDrawing = canvas
        model.showToday()
        let opened = run([["op": "open", "view": "memory"]], model)
        XCTAssertTrue(opened.problems.isEmpty, "\(opened.problems)")
        XCTAssertEqual(opened.outcomes.first?.detail, "Opened Memory")
        XCTAssertTrue(model.showingMemory)
        XCTAssertNotNil(request)
        XCTAssertEqual(model.drawing, request)
        XCTAssertTrue(model.activeDrawing === canvas)
        XCTAssertEqual(model.editorText, "Words still being written.")
    }

    func testMakesANotebookAndFilesEverythingWithATag() throws {
        let model = makeModel()
        let a = try model.actions.newNote(anchor(1), body: "First", tags: ["Study methods"])
        let b = try model.actions.newNote(anchor(2), body: "Second", tags: ["study methods"])
        let other = try model.actions.newNote(anchor(4), body: "Other")
        let ops: [[String: Any]] = [
            ["op": "notebook", "name": "Study methods", "introduction": "How the greats studied."],
            ["op": "file", "items": ["tag": "Study methods"], "notebook": "Study methods"],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertTrue(report.ran)
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"])
        let notebook = try XCTUnwrap(model.actions.fetch(Notebook.self).first)
        XCTAssertEqual([notebook.name, notebook.introduction], ["Study methods", "How the greats studied."])
        XCTAssertEqual([a.notebookUID, b.notebookUID, other.notebookUID], [notebook.uid, notebook.uid, nil])
        XCTAssertEqual(report.outcomes[1].detail, "Filed 2 in “Study methods”")
        // The same file again changes nothing.
        let again = run(ops, model)
        XCTAssertEqual(again.outcomes.map(\.status), ["skip", "skip"])
        XCTAssertEqual(model.actions.fetch(Notebook.self).count, 1)
        // Logged as Claude's, as every change is in History.
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).contains { $0.kind == "claude-ops" && $0.detail.contains("file my notes") })
    }

    func testNotesClaudeWritesAreAcceptedDraftsOnExactWords() throws {
        let model = makeModel()
        let report = run([
            ["op": "addNote", "passage": "Example 1:2", "words": "grace", "body": "Grace is a gift.", "tags": ["gift"], "as": "n1",
             "highlight": "gold"],
            ["op": "editNote", "note": "@n1", "append": "Eph 2:8."],
            ["op": "notebook", "name": "Gifts"],
            ["op": "file", "items": ["@n1"], "notebook": "Gifts"],
        ], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let noteUID = try XCTUnwrap(report.outcomes[0].made["note"])
        let note = try XCTUnwrap(model.actions.note(noteUID))
        XCTAssertEqual([note.anchor.quote, note.anchor.reference], ["grace", "Example 1:2"])
        XCTAssertEqual(model.actions.body(note), "Grace is a gift.\n\nEph 2:8.")
        XCTAssertEqual(model.actions.tags(of: note.uid).map(\.name), ["gift"])
        XCTAssertNotNil(note.highlightUID)
        XCTAssertEqual(note.notebookUID, model.actions.fetch(Notebook.self).first?.uid)
        // Both revisions came from drafts Claude wrote, accepted, so the history says so.
        let revisions = model.actions.revisions(of: note.uid)
        XCTAssertEqual(revisions.count, 2)
        for revision in revisions {
            let draft = try XCTUnwrap(revision.draftUID.flatMap { model.actions.draft($0) })
            XCTAssertEqual([draft.status, draft.author, draft.modelName, draft.request], ["accepted", "Claude", "claude-opus-5-5", "file my notes"])
        }
        // Adding the same note again finds it.
        let again = run([["op": "addNote", "passage": "Example 1:2", "words": "grace", "body": "Grace is a gift.\n\nEph 2:8."]], model)
        XCTAssertEqual(again.outcomes.first?.status, "skip")
        XCTAssertEqual(model.actions.fetch(Note.self).count, 1)
    }

    /// `{"passage": …}` means the Bible: a note on a commentary's or a book's page with the same
    /// book and chapter is left alone.
    func testAPassageMeansTheBibleNotABookPageWithTheSameNumbers() throws {
        let model = makeModel()
        let onVerse = try model.actions.newNote(anchor(2), body: "On the verse")
        var commentary = try anchor(2)
        commentary.resource = "commentary:mhc"
        let onCommentary = try model.actions.newNote(commentary, body: "On the commentary's page")
        var book = try anchor(1)
        book.resource = "book:made-up"
        let onBook = try model.actions.newNote(book, body: "On a book's page")
        let report = run([
            ["op": "notebook", "name": "Example"],
            ["op": "file", "items": ["passage": "Example 1"], "notebook": "Example"],
            ["op": "tag", "items": ["passage": "Example 1:2"], "tags": ["grace"]],
        ], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let notebook = try XCTUnwrap(model.actions.fetch(Notebook.self).first)
        XCTAssertEqual([onVerse.notebookUID, onCommentary.notebookUID, onBook.notebookUID], [notebook.uid, nil, nil])
        XCTAssertEqual(report.outcomes[1].detail, "Filed 1 in “Example”")
        let tagged = Set(model.actions.fetch(Filing.self).filter { $0.removedAt == nil }.map(\.itemUID))
        XCTAssertEqual(tagged, [onVerse.uid])
    }

    func testWordsMatchAcrossSpacingQuotesAndCase() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let a = try ClaudeOps.anchor(for: "\"punctuation\"", occurrence: nil, in: chapter, start: 1, end: 1)
        XCTAssertEqual(a.quote, "“punctuation”")  // the source's own curly quotes
        let b = try ClaudeOps.anchor(for: "phrase   of GRACE", occurrence: nil, in: chapter, start: 2, end: 2)
        XCTAssertEqual([b.quote, "\(b.startOffset)-\(b.endOffset)"], ["phrase of grace", "8-23"])
        // Across a verse break; and a range with a missing verse is refused.
        let c = try ClaudeOps.anchor(for: "First phrase", occurrence: nil, in: chapter, start: 1, end: 2)
        XCTAssertEqual([c.start, c.end], [1, 1])
        XCTAssertThrowsError(try ClaudeOps.anchor(for: "Grace", occurrence: nil, in: chapter, start: 2, end: 4))
        // Twice: say which.
        XCTAssertThrowsError(try ClaudeOps.anchor(for: "phrase", occurrence: nil, in: chapter, start: 1, end: 2))
        let second = try ClaudeOps.anchor(for: "phrase", occurrence: 2, in: chapter, start: 1, end: 2)
        XCTAssertEqual(second.start, 2)
        XCTAssertThrowsError(try ClaudeOps.anchor(for: "mercy", occurrence: nil, in: chapter, start: 1, end: 1))
    }

    func testAProblemAnywhereChangesNothing() throws {
        let model = makeModel()
        let report = run([
            ["op": "notebook", "name": "Made first"],
            ["op": "file", "items": ["tag": "x"], "notebook": "Nowhere"],
            ["op": "fly"],
        ], model)
        XCTAssertFalse(report.ran)
        XCTAssertEqual(report.problems.count, 2)
        XCTAssertTrue(report.problems[0].hasPrefix("op 2 (file): No notebook named “Nowhere”"))
        XCTAssertTrue(report.problems[1].hasPrefix("op 3 (fly): Unknown op"))
        XCTAssertTrue(model.actions.fetch(Notebook.self).isEmpty)
        // A file must say which model sent it and why, as a draft does.
        let anonymous = ClaudeOps.run(["ops": [["op": "notebook", "name": "X"]]], name: "a", model: model)
        XCTAssertFalse(anonymous.ran)
        XCTAssertTrue(model.actions.fetch(Notebook.self).isEmpty)
        // Nothing is deleted for good: there is no op for it.
        XCTAssertFalse(run([["op": "emptyTrash"]], model).ran)
    }

    func testADryRunSaysWhatItWouldDo() throws {
        let model = makeModel()
        let report = run([["op": "notebook", "name": "Later"], ["op": "bookmark", "passage": "Example 1"]], model, dryRun: true)
        XCTAssertFalse(report.ran)
        XCTAssertEqual(report.outcomes.map(\.status), ["would", "would"])
        XCTAssertTrue(model.actions.fetch(Notebook.self).isEmpty)
        XCTAssertTrue(model.actions.fetch(Bookmark.self).isEmpty)
    }

    func testReadingMarksBookmarksMemoryLinksAndTrash() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(4), body: "Grace")
        let report = run([
            ["op": "highlight", "passage": "Example 1:4", "words": "gracious words", "color": "green", "style": "underline"],
            ["op": "bookmark", "passage": "Example 1:2", "label": "Grace"],
            ["op": "markRead", "passage": "Example 1", "on": "2026-10-06"],
            ["op": "memorize", "passage": "Example 1:1-2"],
            ["op": "link", "from": "Example 1:2", "to": "Example 1:4", "note": "grace twice"],
            ["op": "trashNote", "note": String(note.uid.prefix(8))],
        ], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let mark = try XCTUnwrap(model.actions.fetch(Mark.self).first)
        XCTAssertEqual([mark.anchor.quote, mark.color, mark.style], ["gracious words", "green", "underline"])
        let bookmark = try XCTUnwrap(model.actions.fetch(Bookmark.self).first)
        XCTAssertEqual([bookmark.start, bookmark.end], [2, 2])
        XCTAssertEqual(bookmark.label, "Grace")
        XCTAssertEqual(model.actions.readDays()["Example|1"], ["2026-10-06"])
        XCTAssertEqual(model.actions.fetch(MemoryVerse.self).first?.reference, "Example 1:1–2")
        XCTAssertEqual(model.actions.fetch(PassageLink.self).first?.note, "grace twice")
        XCTAssertNotNil(note.deletedAt)
        // And back, with removals that keep things to restore.
        let back = run([
            ["op": "restoreNote", "note": note.uid],
            ["op": "removeBookmark", "passage": "Example 1:2"],
            ["op": "unlink", "from": "Example 1:4", "to": "Example 1:2"],
            ["op": "removeHighlight", "highlight": mark.uid],
        ], model)
        XCTAssertTrue(back.problems.isEmpty, "\(back.problems)")
        XCTAssertNil(note.deletedAt)
        XCTAssertTrue(model.actions.fetch(Bookmark.self).isEmpty)
        XCTAssertNotNil(model.actions.fetch(PassageLink.self).first?.deletedAt)
        XCTAssertTrue(model.actions.liveMarks().isEmpty, "the highlight still shows")
        XCTAssertNotNil(model.actions.markRow(mark.uid)?.removedAt, "removed for good (lane N2 keeps it)")
        // The legacy alias now normalizes to bringBack; a repeated receipt skips it.
        let restored = run([["op": "restoreHighlight", "highlight": mark.uid]], model)
        XCTAssertTrue(restored.problems.isEmpty, "\(restored.problems)")
        XCTAssertEqual(model.actions.liveMarks().map(\.uid), [mark.uid])
        XCTAssertEqual(run([["op": "restoreHighlight", "highlight": mark.uid]], model).outcomes.first?.status, "skip", "the retry must not restore twice")
    }

    func testDraftsStudiesFiltersAndPlans() throws {
        let model = makeModel()
        // Dates from today: extending a plan that has ended counts from today (changePlan), so
        // fixed dates went stale once they were past.
        let today = model.today
        let draft = Draft(uid: "waiting", kind: "new-note")
        draft.anchor = try anchor(2)
        draft.body = "From a proposal"
        draft.modelName = "claude-opus-5-5"
        draft.request = "a note"
        container.mainContext.insert(draft)
        try container.mainContext.save()
        let report = run([
            ["op": "acceptDraft", "draft": "all"],
            ["op": "tagEdit", "tag": "Grace", "introduction": "Unmerited favour"],
            ["op": "study", "title": "Grace", "introduction": "Where grace shows.", "items": ["Example 1:2", "Example 1:4"]],
            ["op": "saveFilter", "name": "Grace notes", "tag": "Grace"],
            ["op": "startPlan", "kind": "custom", "books": ["Example"], "days": 3, "start": today],
        ], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(draft.status, "accepted")
        XCTAssertEqual(model.actions.fetch(Note.self).count, 1)
        XCTAssertEqual(model.actions.fetch(Tag.self).first?.introduction, "Unmerited favour")
        let study = try XCTUnwrap(model.actions.topicStudies().first)
        XCTAssertEqual(TopicStudies.items(study).map(\.reference), ["Example 1:2", "Example 1:4"])
        XCTAssertEqual(model.actions.savedFilters().first?.name, "Grace notes")
        let plan = try XCTUnwrap(model.actions.fetch(ReadingPlan.self).first)
        XCTAssertEqual([plan.startOn, plan.endOn], [today, Day.adding(2, to: today)])
        let changed = run([["op": "changePlan", "plan": plan.name, "extend": 2], ["op": "study", "study": "Grace", "remove": true]], model)
        XCTAssertTrue(changed.problems.isEmpty, "\(changed.problems)")
        XCTAssertEqual(plan.endOn, Day.adding(4, to: today), "a plan still running gets its days after its end")
        XCTAssertNotNil(study.deletedAt)
        // A plan that ended a week ago picks up from today: two more days end tomorrow.
        plan.startOn = Day.adding(-10, to: today)
        plan.endOn = Day.adding(-8, to: today)
        let lapsed = run([["op": "changePlan", "plan": plan.name, "extend": 2]], model)
        XCTAssertTrue(lapsed.problems.isEmpty, "\(lapsed.problems)")
        XCTAssertEqual(plan.endOn, Day.adding(1, to: today))
    }

    func testFilesInTheFolderRunAndLeaveAReport() throws {
        let model = makeModel()
        let ops: [String: Any] = ["id": "abc", "model": "claude-opus-5-5", "request": "a notebook", "ops": [["op": "notebook", "name": "N"]]]
        let file = folder.appending(path: "abc.json")
        try JSONSerialization.data(withJSONObject: ops).write(to: file)
        let partial = folder.appending(path: ".def.json.tmp")
        try Data("{".utf8).write(to: partial)  // still being written
        let reports = model.takeOps(from: folder)
        XCTAssertEqual(reports.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path))
        let data = try Data(contentsOf: folder.appending(path: "Reports/abc.json"))
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["ran"] as? Bool, true)
        XCTAssertEqual(report["changed"] as? Int, 1)
        XCTAssertEqual(model.message, "Claude made a change")
        XCTAssertEqual(model.actions.fetch(Notebook.self).first?.name, "N")
    }

    /// Notes and highlights on books (Reading.swift), by the book's title, the page and the exact
    /// words; and a book opened in the reader.
    func testNotesAndHighlightsOnABook() throws {
        let fixture = BooksTests()
        try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let empty = folder.appending(path: "reference")
        let shelf = ReadingShelf(classic: fixture.books, vault: VaultData(folder: empty), library: OpenLibrary(folder: empty))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false, shelf: shelf)
        let report = run([
            ["op": "addNote", "book": "A Made-up Treatise", "page": "Chapter 1", "words": "mortification", "body": "Kill it daily.", "highlight": "green"],
            ["op": "highlight", "book": "book:made-up", "page": "3", "words": "A second", "color": "blue"],
            ["op": "open", "book": "made-up", "page": "Chapter 2"],
        ], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did", "did"])
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        XCTAssertEqual([note.resource, note.book, note.quote], ["book:made-up", "made-up", "mortification"])
        XCTAssertEqual([note.chapter, note.start, note.startOffset, note.endOffset], [2, 1, 12, 25])
        XCTAssertEqual(model.actions.current(note)?.body, "Kill it daily.")
        XCTAssertEqual(Set(model.actions.fetch(Mark.self).map { "\($0.color) \($0.quote)" }), ["green mortification", "blue A second"])
        XCTAssertEqual(model.currentBook?.pageID.number, 3, "the book opened at Chapter 2 (its third section)")
        // Nothing done when a book, a page or the words can't be found.
        for (op, problem) in [(["op": "addNote", "book": "Nowhere", "page": "1", "words": "x", "body": "x"], "No book called “Nowhere”"),
                              (["op": "highlight", "book": "A Made-up Treatise", "page": "Chapter 9", "words": "x"], "No page “Chapter 9”"),
                              (["op": "highlight", "book": "A Made-up Treatise", "page": "Chapter 1", "words": "grace"], "Those words are not in “Chapter 1”")] {
            let refused = run([op], model)
            XCTAssertFalse(refused.ran)
            XCTAssertTrue(refused.problems.contains { $0.contains(problem) }, "\(refused.problems)")
        }
    }

    func testAttachToAnOtherBookChapterAndVerseUsesTheRightParagraph() async throws {
        let fixture = OtherBooksReaderTests()
        try await fixture.setUp()
        defer { try? FileManager.default.removeItem(at: fixture.folder) }
        try fixture.write("""
            UPDATE extra_books SET chapters=5 WHERE id='TOB';
            INSERT INTO extra_verses VALUES('DRA','TOB',3,5,'Made-up fifth verse',NULL,NULL),
                ('DRA','TOB',5,1,'Made-up chapter five',NULL,NULL);
            """)
        let model = try fixture.model(in: container, defaults: defaults)
        let note = try model.actions.newNote(anchor(1), body: "Attach elsewhere")
        let report = run([["op": "attach", "note": note.uid, "book": "other:DRA/TOB", "page": "Tobit 3:5"]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let attached = try XCTUnwrap(model.attachments(of: note.uid).first)
        XCTAssertEqual([attached.resource, attached.book], ["other:DRA/TOB", "TOB"])
        XCTAssertEqual([attached.chapter, attached.start, attached.end], [3, 5, 5])
        XCTAssertEqual(attached.quote, "Made-up fifth verse")
        XCTAssertEqual(attached.label, "Tobit 3:5 · Douay")
        let again = run([["op": "attach", "note": note.uid, "book": "other:DRA/TOB", "page": "Tobit 3:5", "paragraph": 5]], model)
        XCTAssertTrue(again.problems.isEmpty, "\(again.problems)")
        for page in ["Tobit 3:0", "Tobit 3:bad", "Tobit 3:5:1"] {
            let refused = run([["op": "attach", "note": note.uid, "book": "other:DRA/TOB", "page": page]], model)
            XCTAssertFalse(refused.ran)
            XCTAssertTrue(refused.problems.contains { $0.contains("chapter and verse") }, "\(refused.problems)")
        }
        let conflict = run([["op": "attach", "note": note.uid, "book": "other:DRA/TOB", "page": "Tobit 3:5", "paragraph": 1]], model)
        XCTAssertFalse(conflict.ran)
        XCTAssertTrue(conflict.problems.contains { $0.contains("must agree") }, "\(conflict.problems)")
        XCTAssertEqual(model.attachments(of: note.uid).count, 1, "refused or repeated requests add no attachment")
    }

    /// Questions (Questions.swift): flagged on handwriting, labelled, answered (a typed one by its
    /// note and words), reopened, unflagged and restored; the same file again changes nothing.
    func testFlagQuestionOpsUseLiveLeafPagesAndKeepHeldLegacyRouting() throws {
        let model = makeModel()
        for moved in [false, true] {
            let old = try model.actions.saveDrawing(DrawingData(height: 500, paper: "plain", strokes: [
                .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [70, 20, 0.5]])]))
            let note = try model.actions.newNote(anchor(2), body: moved ? DrawingFormat.reference(old.uid) : "New leaf words")
            if moved { XCTAssertTrue(try model.actions.moveNoteHandwriting(note)) }
            let leaf = try model.actions.leaf(WritingLeaves.noteUID(note.uid)) ?? model.actions.addLeaf(note.anchor, noteUID: note.uid)
            let ink = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 100, 0.5], [1250, 120, 0.5]])
            try model.actions.writeLeaf(leaf, page: moved ? old.uid : "new-page", baseline: model.actions.leafElements(leaf),
                drawing: DrawingData(width: 1300, height: 700, paper: "grid", strokes: [ink]))
            let op: [[String: Any]] = [["op": "flagQuestion", "note": note.uid, "drawing": 1, "region": [1190, 90, 80, 60], "label": "Live words"]]
            XCTAssertEqual(run(op, model, dryRun: true).outcomes.map(\.status), ["would"])
            let report = run(op, model)
            XCTAssertEqual(report.outcomes.map(\.status), ["did"], "\(report.problems)")
            let flag = try XCTUnwrap(report.outcomes.first?.made["question"].flatMap(model.actions.questionFlag))
            XCTAssertEqual(flag.leafUID, leaf.uid); XCTAssertEqual(flag.pageUID, moved ? old.uid : "new-page")
            XCTAssertEqual(flag.drawingUID, "")
            XCTAssertEqual(flag.elementIDsJSON, WritingRule.json(model.actions.leafElements(leaf).map(\.id)))
            XCTAssertEqual(flag.wordLabel, "Live words"); XCTAssertEqual(flag.wordOrigin, "user")
            XCTAssertEqual(model.actions.leafFlagRegion(flag), CGRect(x: 1196, y: 96, width: 58, height: 28))
            XCTAssertEqual(model.actions.leafPages(leaf).first?.1.width, 1300)
            XCTAssertEqual(model.actions.leafPages(leaf).first?.1.strokes[0].size, 8)
            XCTAssertEqual(run(op, model).outcomes.map(\.status), ["skip"])
        }
        let old = try model.actions.saveDrawing(DrawingData(height: 500, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [150, 120, 0.5]])]))
        let held = try model.actions.newNote(anchor(2), body: DrawingFormat.reference(old.uid))
        _ = try model.actions.addLeaf(held.anchor, noteUID: held.uid)
        LeafMigrationCache.of(container.mainContext).held[held.uid] = "Waiting for a parent"
        let report = run([["op": "flagQuestion", "note": held.uid, "region": [90, 90, 80, 60]]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        let flag = try XCTUnwrap(report.outcomes.first?.made["question"].flatMap(model.actions.questionFlag))
        XCTAssertEqual(flag.drawingUID, old.uid); XCTAssertNil(flag.leafUID); XCTAssertNil(flag.pageUID)
    }

    func testExportHandwritingOpsAcceptLeafOnlyNotesAndNumberOrNamedLivePages() throws {
        let previous = HandwritingExport.exportsFolder
        HandwritingExport.exportsFolder = folder
        defer { HandwritingExport.exportsFolder = previous }
        let model = makeModel()
        let note = try model.actions.newNote(anchor(2), body: "New leaf words")
        let leaf = try model.actions.addLeaf(note.anchor, noteUID: note.uid)
        let ink = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 100, 0.5], [1250, 120, 0.5]])
        for id in ["first-page", "named-page"] {
            try model.actions.writeLeaf(leaf, page: id, baseline: [], drawing: DrawingData(width: 1300, height: 700, paper: "grid", strokes: [ink]))
        }
        XCTAssertTrue(DrawingFormat.references(in: model.actions.body(note)).isEmpty)
        for (index, selection) in [nil, 2 as Any, "named-page" as Any, "named-" as Any].enumerated() {
            var op: [String: Any] = ["op": "exportHandwriting", "note": note.uid, "format": "onePage", "trim": false, "heading": false, "name": "leaf-\(index)"]
            if let selection { op["drawing"] = selection }
            let report = run([op], model)
            XCTAssertEqual(report.outcomes.map(\.status), ["did"], "\(report.problems)")
            let path = try XCTUnwrap(report.outcomes.first?.made["file"])
            let pdf = try XCTUnwrap(PDFDocument(url: URL(fileURLWithPath: path)))
            XCTAssertEqual(pdf.pageCount, selection == nil ? 2 : 1)
            XCTAssertEqual(pdf.page(at: 0)?.bounds(for: .mediaBox).width, 1300)
            XCTAssertEqual(pdf.page(at: 0)?.bounds(for: .mediaBox).height, 700)
        }
        let shown = WritingLeaves.stack(model.actions.notePages(note).compactMap { id, data in data.map { (id, $0) } }, textWidth: 650, lineHeight: 27)
        XCTAssertEqual(shown[0].drawing.strokes, [ink]); XCTAssertEqual(shown[0].scale * ink.size, 4)
        XCTAssertEqual(WritingLeaves.bounds(shown[0].drawing), CGRect(x: 1196, y: 96, width: 58, height: 28))
        XCTAssertEqual(model.actions.fetch(WritingPiece.self).count, 2, "export changes no study rows")
    }

    func testQuestionsByOps() throws {
        let model = makeModel()
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        let note = try model.actions.newNote(anchor(1), body: "? Why grace?\n\n" + DrawingFormat.reference(drawing.uid))
        let ops: [[String: Any]] = [
            ["op": "flagQuestion", "note": note.uid, "region": [90, 80, 220, 60], "label": "Called how?"],
            ["op": "answerQuestion", "note": note.uid, "text": "why grace?", "answer": "Because God is kind."],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"])
        let flagID = try XCTUnwrap(report.outcomes[0].made["question"])
        XCTAssertEqual(model.actions.questions(of: note).map(\.title), ["Why grace?", "Called how?"])
        XCTAssertEqual(model.actions.questions(of: note).map(\.isAnswered), [true, false])
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), ["skip", "skip"])
        let more: [[String: Any]] = [
            ["op": "labelQuestion", "question": String(flagID.prefix(8)), "label": "Called to what?"],
            ["op": "answerQuestion", "question": flagID],
            ["op": "reopenQuestion", "note": note.uid, "text": "Why grace?"],
            ["op": "unflagQuestion", "question": flagID],
        ]
        let second = run(more, model)
        XCTAssertTrue(second.problems.isEmpty, "\(second.problems)")
        XCTAssertEqual(second.outcomes.map(\.status), ["did", "did", "did", "did"])
        XCTAssertEqual(model.actions.questions(of: note).map(\.title), ["Why grace?"])
        XCTAssertEqual(model.actions.questions(of: note).first?.answer, "Because God is kind.", "reopened, the answer stays")
        XCTAssertEqual(model.actions.questions(of: note).first?.isAnswered, false)
        XCTAssertEqual(run([["op": "restoreQuestion", "question": flagID]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.question(flagID)?.title, "Called to what?")
        XCTAssertEqual(model.actions.question(flagID)?.isAnswered, true)
        // Problems change nothing: no second drawing, a typed question's words, no such question.
        let wrong = run([["op": "flagQuestion", "note": note.uid, "at": [10, 10], "drawing": 2],
                         ["op": "labelQuestion", "note": note.uid, "text": "Why grace?", "label": "x"],
                         ["op": "answerQuestion", "question": "nothing-like-this"]], model)
        XCTAssertEqual(wrong.problems.count, 3, "\(wrong.problems)")
        XCTAssertFalse(wrong.ran)
    }

    /// Prayers by ops (docs/redesign.md "Questions and prayers, on any note"): marked on the
    /// handwriting with `purpose`, a "Prayer:" line answered by its note and words (beside a "?"
    /// line with the same words, left alone), labelled, answered, unflagged and restored; the same
    /// file again changes nothing; an "Answered:" line isn't opened again by an op.
    func testAnswerLookupFindsStandalonePrayerAndSkipsAnUndatedMonument() throws {
        let model = makeModel()
        let flag = try model.actions.addPrayer(title: "For a made-up person", body: "A made-up request", uid: "request-example")
        let op: [[String: Any]] = [["op": "answerQuestion", "question": "request-ex", "answer": "An encouraging answer"]]
        let dry = run(op, model, dryRun: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertEqual(dry.outcomes.map(\.status), ["would"])
        XCTAssertFalse(Prayers.isAnswered(flag))
        let report = run(op, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        XCTAssertEqual(flag.answer, "An encouraging answer")
        XCTAssertTrue(Prayers.isAnswered(flag))
        XCTAssertEqual(run(op, model).outcomes.map(\.status), ["skip"])
        flag.answeredAt = nil
        flag.prayerState = "answered"
        XCTAssertEqual(run([["op": "answerQuestion", "question": flag.uid]], model).outcomes.map(\.status), ["skip"])
        XCTAssertNil(flag.answeredAt, "lookup must not date an undated monument")
        XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
    }

    func testPrayersByOps() throws {
        let model = makeModel()
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        let note = try model.actions.newNote(anchor(1), body: "? Grace\nPrayer: Grace\nAnswered: The visa came\n\n" + DrawingFormat.reference(drawing.uid))
        let ops: [[String: Any]] = [
            ["op": "flagQuestion", "note": note.uid, "region": [90, 80, 220, 60], "label": "For the church", "purpose": "prayer"],
            ["op": "answerQuestion", "note": note.uid, "text": "grace", "purpose": "prayer", "answer": "He gave it."],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"])
        let flagID = try XCTUnwrap(report.outcomes[0].made["question"])
        let prayers = model.actions.questions(of: note, purpose: .prayer)
        XCTAssertEqual(prayers.map(\.title), ["Grace", "The visa came", "For the church"])
        XCTAssertEqual(prayers.map(\.isAnswered), [true, true, false])
        XCTAssertEqual(prayers[0].flag?.purposeKind, .prayer)
        XCTAssertEqual(model.actions.questions(of: note, purpose: .question).map(\.isAnswered), [false], "the \"?\" line is a question of its own")
        XCTAssertEqual(model.actions.question(flagID)?.purpose, .prayer)
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), ["skip", "skip"])
        // The same place marked as a question is a question of its own.
        XCTAssertEqual(run([["op": "flagQuestion", "note": note.uid, "region": [90, 80, 220, 60]]], model).outcomes.map(\.status), ["did"])
        let more: [[String: Any]] = [
            ["op": "labelQuestion", "question": flagID, "label": "For the elders"],
            ["op": "answerQuestion", "question": flagID],
            ["op": "unflagQuestion", "question": flagID],
        ]
        let second = run(more, model)
        XCTAssertTrue(second.problems.isEmpty, "\(second.problems)")
        XCTAssertEqual(second.outcomes.map(\.status), ["did", "did", "did"])
        XCTAssertNil(model.actions.question(flagID), "off the page")
        XCTAssertEqual(run([["op": "restoreQuestion", "question": flagID]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.question(flagID)?.title, "For the elders")
        XCTAssertEqual(model.actions.question(flagID)?.isAnswered, true)
        // Problems change nothing: an "Answered:" line opens only by changing the line; no such purpose.
        let wrong = run([["op": "reopenQuestion", "note": note.uid, "text": "The visa came"],
                         ["op": "flagQuestion", "note": note.uid, "at": [10, 10], "purpose": "thanks"]], model)
        XCTAssertEqual(wrong.problems.count, 2, "\(wrong.problems)")
        XCTAssertFalse(wrong.ran)
    }

    /// `changeQuestionKind` (BACKLOG wol-1009-redesign-mark-kind): a mark on the handwriting
    /// switched to a prayer, then an action, the same flag with its words and answer; the same file
    /// again skips; a typed one is refused (its line says what it is), as is a kind that isn't one,
    /// and nothing runs.
    func testChangeQuestionKindByOps() throws {
        let model = makeModel()
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        let note = try model.actions.newNote(anchor(1), body: "? Why grace?\n\n" + DrawingFormat.reference(drawing.uid))
        let made = run([["op": "flagQuestion", "note": note.uid, "region": [90, 80, 220, 60], "label": "For the church"]], model)
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        let flagID = try XCTUnwrap(made.outcomes[0].made["question"])
        XCTAssertEqual(run([["op": "answerQuestion", "question": flagID, "answer": "Answered in May."]], model).outcomes.map(\.status), ["did"])
        let ops: [[String: Any]] = [["op": "changeQuestionKind", "question": String(flagID.prefix(8)), "to": "prayer"]]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        XCTAssertEqual(report.outcomes[0].made["question"], flagID)
        XCTAssertTrue(report.outcomes[0].detail.contains("is a prayer now"), report.outcomes[0].detail)
        let item = try XCTUnwrap(model.actions.question(flagID))
        XCTAssertEqual([item.purpose.rawValue, item.title, item.answer], ["prayer", "For the church", "Answered in May."])
        XCTAssertTrue(item.isAnswered)
        XCTAssertEqual(model.actions.questions(of: note, purpose: .question).map(\.title), ["Why grace?"])
        XCTAssertEqual(model.actions.fetch(QuestionFlag.self).filter { $0.kind == "ink" }.count, 1, "the same flag, not a new one")
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), ["skip"])
        // By its note and words (and kind), to an action.
        let byWords = run([["op": "changeQuestionKind", "note": note.uid, "text": "for the church", "purpose": "prayer", "to": "action"]], model)
        XCTAssertEqual(byWords.outcomes.map(\.status), ["did"], "\(byWords.problems)")
        XCTAssertEqual(model.actions.question(flagID)?.purpose, .action)
        // A typed one: refused, saying its line is what changes; an unknown kind; nothing runs.
        let wrong = run([["op": "changeQuestionKind", "note": note.uid, "text": "Why grace?", "to": "prayer"],
                         ["op": "changeQuestionKind", "question": flagID, "to": "thanks"],
                         ["op": "changeQuestionKind", "question": flagID]], model)
        XCTAssertEqual(wrong.problems.count, 3, "\(wrong.problems)")
        XCTAssertTrue(wrong.problems[0].contains("A typed question is its line in the note"), wrong.problems[0])
        XCTAssertTrue(wrong.problems[0].contains("“Prayer:”"), wrong.problems[0])
        XCTAssertFalse(wrong.ran)
        XCTAssertEqual(model.actions.question(flagID)?.purpose, .action)
    }

    /// Actions (decision 81) by the same ops: marked with a loop round the writing, an "Action:"
    /// line found by its words and marked done with what was done; the same file again skips.
    func testActionsByOps() throws {
        let model = makeModel()
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        let note = try model.actions.newNote(anchor(1), body: "Action: Call Sam\n\n" + DrawingFormat.reference(drawing.uid))
        let ops: [[String: Any]] = [
            ["op": "flagQuestion", "note": note.uid, "outline": [[80, 80], [320, 80], [330, 140], [90, 145]], "label": "Read Romans", "purpose": "action"],
            ["op": "answerQuestion", "note": note.uid, "text": "call sam", "purpose": "action", "answer": "Called him."],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"])
        let flag = try XCTUnwrap(model.actions.questionFlag(XCTUnwrap(report.outcomes[0].made["question"])))
        XCTAssertEqual(flag.purposeKind, .action)
        XCTAssertEqual(flag.loop, [80, 80, 320, 80, 330, 140, 90, 145])
        XCTAssertEqual(flag.region, CGRect(x: 80, y: 80, width: 250, height: 65))
        let mine = model.actions.questions(of: note, purpose: .action)
        XCTAssertEqual(mine.map(\.title), ["Call Sam", "Read Romans"])
        XCTAssertEqual(mine.map(\.isAnswered), [true, false])
        XCTAssertEqual(mine[0].answer, "Called him.")
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), ["skip", "skip"])
        let wrong = run([["op": "flagQuestion", "note": note.uid, "outline": [[1, 1], [2, 2]], "purpose": "action"]], model)
        XCTAssertEqual(wrong.problems.count, 1, "two points aren't a loop")
    }

    /// Sermons he heard (SermonRecord.swift): started, filled with pages and notes on Scripture,
    /// passages cited and moved, trashed and restored, all by ops; the same file again changes nothing.
    /// `open` with `sermon` opens its page as the sermon he's in (App/SermonModel.swift); `view:
    /// sermons` opens the shelf; one in Trash or not here is refused before anything runs.
    func testOpenASermon() throws {
        let model = makeModel()
        let report = run([["op": "sermon", "title": "Held by God", "date": "2026-10-04", "as": "sun"],
                          ["op": "open", "sermon": "@sun"]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let sermon = try XCTUnwrap(model.actions.sermons().first)
        XCTAssertEqual(report.outcomes.last?.made["sermon"], sermon.uid)
        XCTAssertEqual(model.sermonUID, sermon.uid)
        XCTAssertTrue(model.showingSermon)
        model.closeSermon()
        XCTAssertEqual(run([["op": "open", "sermon": "held by god"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertEqual(run([["op": "open", "view": "sermons"]], model).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.browsingSermons)
        // The pages that were sheets open as tabs (lane Every tab).
        XCTAssertEqual(run([["op": "open", "view": "search"], ["op": "open", "view": "clippings"], ["op": "open", "view": "guide"],
                            ["op": "open", "view": "studies"], ["op": "open", "view": "readiness"], ["op": "open", "view": "trash"]],
                           model).outcomes.map(\.status), Array(repeating: "did", count: 6))
        for page: TabPage in [.search, .clippings, .library(.guide("")), .library(.studies), .readiness, .trash] {
            XCTAssertTrue(model.tiles.contains(page.id), page.id)
        }
        try model.actions.trash(sermon)
        model.closeSermon()
        let refused = run([["op": "open", "sermon": sermon.uid], ["op": "open", "sermon": "nowhere"]], model)
        XCTAssertEqual(refused.problems.count, 2, "\(refused.problems)")
        XCTAssertNil(model.sermonUID)
    }

    /// The `sermon` op's `passages` (lane sermon-passages): the first is the main passage, the rest
    /// are cited, and the main passage it replaces stays cited, as the passage editor does.
    func testASermonsPassagesByOps() throws {
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Held", heldOn: "2026-10-23",
                                                   passage: PassageRef(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: nil))
        let report = run([["op": "sermon", "sermon": sermon.uid, "passages": ["Example 1:2-4", "Example 1:4"]]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did"], "\(report.outcomes.map(\.detail))")
        XCTAssertEqual(sermon.mainPassage?.formatted, "Example 1:2–4")
        XCTAssertEqual(model.actions.passages(of: sermon).map(\.label), ["Example 1:1", "Example 1:4"])
        // As one string, and again: so already.
        XCTAssertEqual(run([["op": "sermon", "sermon": sermon.uid, "passages": "Example 1:2-4; Example 1:4"]], model).outcomes.map(\.status), ["skip"])
        // The plain `passage` keeps the one it replaces too.
        XCTAssertEqual(run([["op": "sermon", "sermon": sermon.uid, "passage": "Example 1:2"]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.passages(of: sermon).map(\.label), ["Example 1:2–4", "Example 1:1", "Example 1:4"])
        // A new sermon on several passages; a bad one, or both keys, is refused with nothing made.
        let made = run([["op": "sermon", "title": "Two", "passages": "Example 1:4; Example 1:1-2"]], model)
        XCTAssertEqual(made.outcomes.map(\.status), ["did"], "\(made.outcomes.map(\.detail))")
        let two = try XCTUnwrap(model.actions.sermons().first { $0.title == "Two" })
        XCTAssertEqual(two.mainPassage?.formatted, "Example 1:4")
        XCTAssertEqual(model.actions.passages(of: two).map(\.label), ["Example 1:1–2"])
        let bad = run([["op": "sermon", "sermon": sermon.uid, "passages": "Example 1:2; Nowhere 9:9"],
                       ["op": "sermon", "sermon": sermon.uid, "passage": "Example 1:1", "passages": ["Example 1:2"]]], model)
        XCTAssertEqual(bad.problems.count, 2, "\(bad.problems)")
        XCTAssertEqual(sermon.mainPassage?.formatted, "Example 1:2")
    }

    func testSermonsByOps() throws {
        let model = makeModel()
        let ops: [[String: Any]] = [
            ["op": "sermon", "title": "Good Shepherd", "speaker": "Pastor Ann", "date": "2026-10-04", "passage": "Example 1:1-3",
             "speakerReads": "ESV", "as": "sun"],
            ["op": "addNote", "sermon": "@sun", "body": "Ink and words"],
            ["op": "addNote", "sermon": "@sun", "passage": "Example 1:2", "body": "On grace", "part": "discussion", "as": "grace"],
            ["op": "cite", "sermon": "@sun", "passages": ["Example 1:4", "Example 1:2"]],
            ["op": "moveCitation", "sermon": "@sun", "passage": "Example 1:2", "to": 1],
            ["op": "addNote", "sermon": "@sun", "body": "1. He knows his sheep", "kind": "point", "at": 1, "as": "point"],
            ["op": "putInSermon", "sermon": "good shepherd", "note": "@point", "part": "study", "kind": "point"],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), Array(repeating: "did", count: 7))
        let sermon = try XCTUnwrap(model.actions.sermons().first)
        XCTAssertEqual([sermon.title, sermon.speaker, sermon.heldOn, sermon.speakerReads, sermon.mainPassage?.formatted],
                       ["Good Shepherd", "Pastor Ann", "2026-10-04", "ESV", "Example 1:1–3"])
        let items = model.actions.items(in: sermon)
        XCTAssertEqual(items.map { model.actions.body($0.note) }, ["Ink and words", "1. He knows his sheep", "On grace"])
        XCTAssertEqual(items.map(\.part), ["capture", "study", "discussion"])
        XCTAssertEqual(items.map(\.isPage), [true, true, false])
        XCTAssertEqual(items[1].kind, "point")
        XCTAssertEqual(items[2].note.anchor.reference, "Example 1:2")
        XCTAssertEqual(model.actions.passages(of: sermon).map(\.label), ["Example 1:2", "Example 1:4"])
        // A page Claude writes is an accepted draft, as any note Claude writes.
        let page = items[0].note
        XCTAssertNotNil(model.actions.current(page)?.draftUID)
        XCTAssertEqual(report.outcomes[0].made["sermon"], sermon.uid)
        let previousCitation = Date(timeIntervalSince1970: 1)
        for p in model.actions.passages(of: sermon) { p.citedAt = previousCitation }
        // The same file again: citing records when it was cited again; all other ops are already so.
        let again = run(ops, model)
        XCTAssertTrue(again.problems.isEmpty, "\(again.problems)")
        XCTAssertEqual(again.outcomes.map(\.status), ["skip", "skip", "skip", "did", "skip", "skip", "skip"])
        XCTAssertTrue(model.actions.passages(of: sermon).allSatisfy { ($0.citedAt ?? .distantPast) > previousCitation })
        XCTAssertEqual(model.actions.fetch(SermonSession.self).count, 1)
        XCTAssertEqual(model.actions.fetch(Note.self).count, 3)
        // Changed, cleared, uncited, taken out; Trash and back; a page can't be taken out.
        let more: [[String: Any]] = [
            ["op": "sermon", "sermon": sermon.uid, "date": NSNull(), "passage": "none", "title": "The Good Shepherd"],
            ["op": "uncite", "sermon": "The Good Shepherd", "passage": "Example 1:4"],
            ["op": "takeOutOfSermon", "sermon": sermon.uid, "note": items[2].note.uid],
            ["op": "trashSermon", "sermon": sermon.uid],
        ]
        let changed = run(more, model)
        XCTAssertTrue(changed.problems.isEmpty, "\(changed.problems)")
        XCTAssertEqual(changed.outcomes.map(\.status), ["did", "did", "did", "did"])
        XCTAssertNil(sermon.heldOn)
        XCTAssertNil(sermon.mainPassage)
        XCTAssertEqual(sermon.title, "The Good Shepherd")
        // The main passage cleared stays cited, first (lane sermon-passages).
        XCTAssertEqual(model.actions.passages(of: sermon).map(\.label), ["Example 1:1–3", "Example 1:2"])
        XCTAssertNotNil(sermon.deletedAt)
        XCTAssertNil(items[2].note.deletedAt)
        let refused = run([["op": "takeOutOfSermon", "sermon": sermon.uid, "note": page.uid]], model)
        XCTAssertTrue(refused.problems.contains { $0.contains("in Trash") }, "\(refused.problems)")
        let restored = run([["op": "restoreSermon", "sermon": sermon.uid]], model)
        XCTAssertEqual(restored.outcomes.map(\.status), ["did"])
        let ownPage = run([["op": "takeOutOfSermon", "sermon": sermon.uid, "note": page.uid]], model)
        XCTAssertTrue(ownPage.problems.contains { $0.contains("written in the sermon") }, "\(ownPage.problems)")
        let bad = run([["op": "sermon", "title": "x", "date": "Sunday"], ["op": "addNote", "sermon": "nowhere", "body": "x"],
                       ["op": "putInSermon", "sermon": sermon.uid, "note": page.uid, "part": "outline"]], model)
        XCTAssertEqual(bad.problems.count, 3, "\(bad.problems)")
        XCTAssertEqual(model.actions.fetch(SermonSession.self).count, 1)
    }

    /// Pen sets and study arrangements (StudySetups.swift): made by name, the same again changes
    /// nothing, renamed, removed (restorable) and restored, and an arrangement opened in the window.
    func testPenSetsAndArrangementsByOps() throws {
        let model = makeModel()
        let ops: [[String: Any]] = [
            ["op": "penSet", "name": "Sermon pens", "pen": ["colors": ["ink", "#1e40af", "red"], "sizes": [2, 3.5, 6]], "marker": ["colors": ["gold"]]],
            ["op": "arrangement", "name": "Henry beside", "beside": ["matthew-henry"], "parallel": ""],
            ["op": "open", "arrangement": "Henry beside"],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did", "did"])
        let set = try XCTUnwrap(model.actions.penSet(named: "sermon pens"))
        XCTAssertEqual(set.pens?.pen.colors, ["ink", "#1e40af", "red"])
        XCTAssertEqual(set.pens?.pen.sizes, [2, 3.5, 6])
        XCTAssertEqual(set.pens?.marker.colors, ["gold"])
        XCTAssertNil(set.pens?.brush, "a set made without the brush leaves each device's own")
        // The brush and pencil, and line styles (decision 79); a style that isn't one is refused.
        let brushed = run([["op": "penSet", "name": "Lettering", "brush": ["colors": ["red"], "styles": ["solid", "dashed", "dotted"]],
                            "pencil": ["sizes": [2, 4, 8]]]], model)
        XCTAssertTrue(brushed.problems.isEmpty, "\(brushed.problems)")
        let wavy = run([["op": "penSet", "name": "Wavy", "pen": ["styles": ["solid", "wavy", "solid"]]]], model)
        XCTAssertEqual(wavy.problems.count, 1, "\(wavy.problems)")
        let lettering = try XCTUnwrap(model.actions.penSet(named: "Lettering")?.pens)
        XCTAssertEqual(lettering.brush?.colors, ["red"])
        XCTAssertEqual(lettering.brush?.styles, [.solid, .solid, .solid, .dashed, .dotted], "three styles and no sizes: the three thickest")
        XCTAssertEqual(lettering.pencil?.sizes, [1.2, 1.6, 2, 4, 8], "three sizes: kept, the finer two below, as any saved pen")
        // Five thicknesses given are kept as given, a style each; five with three styles is refused.
        let five = run([["op": "penSet", "name": "Five", "ball": ["sizes": [1, 1.5, 2, 3, 4], "size": 4, "styles": ["solid", "solid", "solid", "solid", "dashed"]]]], model)
        XCTAssertTrue(five.problems.isEmpty, "\(five.problems)")
        let fivePens = try XCTUnwrap(model.actions.penSet(named: "Five")?.pens)
        XCTAssertEqual(fivePens.ball.sizes, [1, 1.5, 2, 3, 4])
        XCTAssertEqual(fivePens.ball.size, 4)
        XCTAssertEqual(fivePens.ball.styles.last, .dashed)
        let mismatched = run([["op": "penSet", "name": "Mismatch", "ball": ["sizes": [1, 1.5, 2, 3, 4], "styles": ["solid", "dashed", "dotted"]]]], model)
        XCTAssertEqual(mismatched.problems.count, 1, "\(mismatched.problems)")
        XCTAssertNil(model.actions.penSet(named: "Wavy"))
        XCTAssertEqual(model.besideColumns, ["matthew-henry"])
        XCTAssertTrue(model.besideOpen)
        XCTAssertEqual(run(Array(ops.prefix(2)), model).outcomes.map(\.status), ["skip", "skip"])
        // A colour the drawing format doesn't know: refused, nothing changed.
        let bad = run([["op": "penSet", "name": "Odd", "pen": ["colors": ["chartreuse"]]], ["op": "open", "arrangement": "Nowhere"]], model)
        XCTAssertEqual(bad.problems.count, 2, "\(bad.problems)")
        XCTAssertNil(model.actions.penSet(named: "Odd"))
        let more = run([["op": "penSet", "name": "Sermon pens", "rename": "Church pens"], ["op": "arrangement", "name": "Henry beside", "remove": true]], model)
        XCTAssertEqual(more.outcomes.map(\.status), ["did", "did"], "\(more.problems)")
        XCTAssertNotNil(model.actions.penSet(named: "Church pens"))
        XCTAssertTrue(model.actions.arrangements().isEmpty)
        XCTAssertEqual(model.actions.arrangements(inTrash: true).count, 1, "removed, never deleted")
        XCTAssertEqual(run([["op": "arrangement", "name": "Henry beside", "restore": true]], model).outcomes.map(\.status), ["did"])
        XCTAssertNotNil(model.actions.arrangement(named: "Henry beside"))
    }

    /// Lane H: sermon page templates (`sermonTemplate`) and the church's outline kept with a sermon
    /// (`outline`, and `open` with an outline). Nothing deletes for good.
    func testSermonTemplatesAndOutlinesByOps() throws {
        let model = makeModel()
        let file = folder.appending(path: "made-up-handout.pdf")
        try SermonExtrasTests.madeUpPDF().write(to: file)
        let ops: [[String: Any]] = [
            ["op": "sermonTemplate", "name": "Sunday sheet", "paper": "lined", "headings": ["Text", "Big idea", "Pray"]],
            ["op": "sermonTemplate", "name": "Outline", "headings": ["Text", "1.", "2."]],
            ["op": "sermon", "title": "Held by God", "date": "2026-10-04", "as": "held"],
            ["op": "outline", "sermon": "@held", "text": "I. Called\nII. Kept", "name": "Bulletin outline"],
            ["op": "outline", "sermon": "@held", "file": file.path],
        ]
        let report = run(ops, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did", "did", "did", "did"])
        XCTAssertEqual(model.actions.pageTemplate("sunday sheet")?.headings, ["Text", "Big idea", "Pray"])
        let outline = try XCTUnwrap(model.actions.pageTemplate("Outline"))
        XCTAssertTrue(outline.edited, "a built-in's name changes the built-in, kept as his edit")
        XCTAssertEqual(outline.headings, ["Text", "1.", "2."])
        let sermon = try XCTUnwrap(model.actions.sermons().first)
        let kept = model.actions.outlines(of: sermon)
        XCTAssertEqual(kept.map(\.name), ["Bulletin outline", "made-up-handout"])
        XCTAssertEqual(kept.map(\.kind), ["text", "file"])
        // Again: already so.
        XCTAssertEqual(run(Array(ops.prefix(2)) + [ops[4].merging(["sermon": "Held by God"]) { _, b in b }], model).outcomes.map(\.status),
                       ["skip", "skip", "skip"])
        // Shown beside the text, renamed, taken off and put back; a template removed and restored;
        // a built-in itself can't be removed.
        let pasted = kept[0].uid
        let more = run([["op": "open", "outline": pasted],
                        ["op": "outline", "outline": pasted, "rename": "Church outline"],
                        ["op": "outline", "outline": pasted, "remove": true],
                        ["op": "sermonTemplate", "name": "Sunday sheet", "remove": true],
                        ["op": "sermonTemplate", "name": "Outline", "remove": true]], model)
        XCTAssertEqual(more.outcomes.map(\.status), ["did", "did", "did", "did", "did"], "\(more.problems)")
        XCTAssertEqual(model.besideColumns, ["outline:\(pasted)"])
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertEqual(model.actions.outline(pasted)?.name, "Church outline")
        XCTAssertNotNil(model.actions.outline(pasted)?.removedAt, "taken off, kept")
        XCTAssertNil(model.actions.pageTemplate("Sunday sheet"))
        XCTAssertEqual(model.actions.pageTemplate("Outline")?.headings.first, "Big idea", "the original back")
        let back = run([["op": "outline", "outline": pasted, "restore": true], ["op": "sermonTemplate", "name": "Sunday sheet", "restore": true]], model)
        XCTAssertEqual(back.outcomes.map(\.status), ["did", "did"], "\(back.problems)")
        XCTAssertNil(model.actions.outline(pasted)?.removedAt)
        XCTAssertNotNil(model.actions.pageTemplate("Sunday sheet"))
        // Refused, nothing changed: a built-in removed, a paper there isn't, a file that isn't one.
        let bad = run([["op": "sermonTemplate", "name": "Blank", "remove": true],
                       ["op": "sermonTemplate", "name": "Dots", "paper": "dots"],
                       ["op": "outline", "sermon": "Held by God", "file": folder.appending(path: "nothing.pdf").path],
                       ["op": "outline", "sermon": "Held by God"]], model)
        XCTAssertEqual(bad.problems.count, 4, "\(bad.problems)")
        XCTAssertNil(model.actions.pageTemplate("Dots"))
    }
    func testHistoryModesRefuseNotebookIntroductionBeforeAnyWriteOrAudit() throws {
        let model = makeModel()
        let notebook = try model.actions.notebook(named: "History notebook")
        notebook.introduction = "original"; try container.mainContext.save()
        let before = model.actions.fetch(HistoryEvent.self).count
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = mode
            let report = run([["op": "notebook", "name": notebook.name, "introduction": "changed"]], model)
            XCTAssertFalse(report.ran)
            XCTAssertTrue(report.problems.contains { $0.contains("Back to Now") })
            XCTAssertEqual(model.historyMode, mode)
            XCTAssertEqual(notebook.introduction, "original")
            XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, before)
            XCTAssertFalse(container.mainContext.hasChanges)
            let persisted = StudyActions(context: ModelContext(container))
            XCTAssertEqual(persisted.fetch(Notebook.self).first?.introduction, "original")
            XCTAssertEqual(persisted.fetch(HistoryEvent.self).count, before)
        }
    }

    func testHistoryModesRefuseNewTagWithRenameWithoutPartialPersistedTag() throws {
        let model = makeModel()
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = mode
            let report = run([["op": "tagEdit", "name": "new tag", "rename": "renamed tag"]], model)
            XCTAssertFalse(report.ran)
            XCTAssertTrue(report.problems.contains { $0.contains("Back to Now") })
            XCTAssertTrue(model.actions.fetch(Tag.self).isEmpty)
            XCTAssertTrue(model.actions.fetch(HistoryEvent.self).isEmpty)
            XCTAssertFalse(container.mainContext.hasChanges)
            let persisted = StudyActions(context: ModelContext(container))
            XCTAssertTrue(persisted.fetch(Tag.self).isEmpty)
            XCTAssertTrue(persisted.fetch(HistoryEvent.self).isEmpty)
        }
    }

    func testHistoryModesRefuseInstanceOpsAndDryRunsBeforeDrainingOrSaving() throws {
        let model = makeModel()
        let runner = ClaudeOps(model: model, id: "history-instance", author: "tests", modelName: "tests", request: "Synthetic tag", sources: [])
        let ops: [[String: Any]] = [["op": "tagEdit", "name": "new tag", "rename": "renamed tag"]]
        let pending = Tag(name: "unsaved before ops"); container.mainContext.insert(pending)
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = mode
            let report = runner.run(ops, into: .init(id: "history-instance"))
            XCTAssertFalse(report.ran); XCTAssertTrue(report.problems.contains { $0.contains("Back to Now") })
            XCTAssertTrue(container.mainContext.hasChanges, "refusal must not drain or save earlier pending work")
            XCTAssertEqual(model.actions.fetch(Tag.self).map(\.uid), [pending.uid])
            XCTAssertTrue(StudyActions(context: ModelContext(container)).fetch(Tag.self).isEmpty)
            let dry = run(ops, model, dryRun: true)
            XCTAssertFalse(dry.ran); XCTAssertTrue(dry.problems.contains { $0.contains("Back to Now") })
            XCTAssertTrue(model.actions.fetch(HistoryEvent.self).isEmpty)
        }
        container.mainContext.rollback()
    }

    func testAcceptedNotebookAndTagIntroductionOpsPersistTheirAuditEvents() throws {
        let model = makeModel()
        let report = run([["op": "notebook", "name": "Audited notebook", "introduction": "Notebook words"],
                          ["op": "tagEdit", "name": "Audited tag", "rename": "Renamed tag", "introduction": "Tag words"]], model)
        XCTAssertTrue(report.problems.isEmpty); XCTAssertTrue(report.ran)
        let saved = StudyActions(context: ModelContext(container))
        XCTAssertEqual(saved.fetch(Notebook.self).first?.introduction, "Notebook words")
        XCTAssertEqual(saved.fetch(Tag.self).first?.name, "Renamed tag")
        XCTAssertEqual(saved.fetch(Tag.self).first?.introduction, "Tag words")
        let events = saved.fetch(HistoryEvent.self).map(\.kind)
        for kind in ["claude-ops", "notebook-introduced", "tag-created", "tag-introduced"] { XCTAssertTrue(events.contains(kind), kind) }
    }

    /// Lane tall-pages: `addToPage` at the foot of a page written down to 5,900 puts the verse under
    /// the writing and grows the page past the old 6,000 units (it was refused: "There's no room left
    /// at the foot of the page"), and the page reads back as it was kept.
    func testAddToPageGoesOnPastTheOldLimit() throws {
        let model = makeModel()
        let ink = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[40, 5880, 0.5], [500, 5900, 0.5]])
        let page = try model.actions.saveDrawing(DrawingData(height: 5900, paper: "lined", strokes: [ink]))
        let note = try model.actions.newNote(anchor(1), body: "Sunday\n\n" + DrawingFormat.reference(page.uid))
        let did = run([["op": "addToPage", "note": note.uid, "passage": "Example 1:4"]], model)
        XCTAssertTrue(did.problems.isEmpty, "\(did.problems)")
        let made = try XCTUnwrap(did.outcomes.first?.made["drawing"])
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(made))
        let now = try XCTUnwrap(model.actions.drawing(made))
        let box = try XCTUnwrap(now.texts.last)
        XCTAssertTrue(box.text.hasSuffix("Example 1:4 (NASB95)"), box.text)
        XCTAssertGreaterThan(box.y, 5902, "under the writing")
        XCTAssertGreaterThan(Double(DrawingTexts.bounds(box).maxY), 6000, "past the old foot")
        XCTAssertGreaterThan(now.height, 6000, "the page grew to take it")
        XCTAssertGreaterThanOrEqual(Double(now.height), Double(DrawingTexts.bounds(box).maxY))
        XCTAssertLessThanOrEqual(now.height, DrawingFormat.maxHeight)
        XCTAssertEqual(now.strokes, [ink], "the ink as written")
        XCTAssertNoThrow(try DrawingFormat.checked(now))
        // Read back through the archive, as `wol` and a restore read it.
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        let rows = try XCTUnwrap(archive["drawings"] as? [[String: Any]])
        let data = try XCTUnwrap(rows.first { $0["id"] as? String == made }?["data"] as? String)
        let archived = try DrawingFormat.decode(Data(data.utf8))
        XCTAssertEqual(archived.height, now.height)
        XCTAssertEqual(archived.strokes, now.strokes)
        XCTAssertEqual(archived.texts.map(\.y), now.texts.map(\.y))
        XCTAssertEqual(archived.texts.map(\.text), now.texts.map(\.text))
        // At the foot of the tallest page there is no room, and the refusal says how long that is.
        let foot = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[40, 23_980, 0.5], [500, 23_990, 0.5]])
        let full = try model.actions.saveDrawing(DrawingData(height: 24_000, paper: "lined", strokes: [foot]))
        let other = try model.actions.newNote(anchor(2), body: DrawingFormat.reference(full.uid))
        let refused = run([["op": "addToPage", "note": other.uid, "passage": "Example 1:4"]], model)
        XCTAssertTrue(refused.problems.contains { "\($0)".contains("24000") }, "\(refused.problems)")
        XCTAssertEqual(model.actions.body(other), DrawingFormat.reference(full.uid), "nothing changed")
    }
}
