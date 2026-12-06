import SwiftData
import XCTest

/// Claude's ops on a topic study's summary, headings and grouping (lane w1-doctrine,
/// Model/ClaudeOps+TopicStudies.swift, docs/claude-ops.md). In ClaudeOpsTests, with its in-memory study.
extension ClaudeOpsTests {
    func testStudySummaryNeedsExpectedOverWordsAlreadyThere() throws {
        let model = makeModel()
        XCTAssertTrue(run([["op": "study", "title": "Grace", "items": ["Example 1:2", "Example 1:4"]]], model).problems.isEmpty)
        let first = run([["op": "studySummary", "study": "grace", "summary": "Grace is given."]], model)
        XCTAssertTrue(first.problems.isEmpty, "\(first.problems)")
        let study = try XCTUnwrap(model.actions.topicStudies().first)
        XCTAssertEqual(study.summary, "Grace is given.")
        let refused = run([["op": "studySummary", "study": "Grace", "summary": "Claude's words"]], model)
        XCTAssertFalse(refused.problems.isEmpty, "never written over his words unseen")
        XCTAssertEqual(study.summary, "Grace is given.")
        XCTAssertEqual(run([["op": "studySummary", "study": "Grace", "summary": "Grace is given."]], model).outcomes.first?.status, "skip")
        let over = run([["op": "studySummary", "study": "Grace", "summary": "Grace reigns.", "expected": "Grace is given."]], model)
        XCTAssertTrue(over.problems.isEmpty, "\(over.problems)")
        XCTAssertEqual(study.summary, "Grace reigns.")
        XCTAssertFalse(run([["op": "studySummary", "study": "Nothing", "summary": "x"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "studySummary", "study": "Grace", "summary": "x", "colour": "red"]], model).problems.isEmpty)
    }

    func testStudyHeadingAddRenameMoveRemoveRestore() throws {
        let model = makeModel()
        // A heading on a study made earlier in the same file, grouped there too.
        let made = run([["op": "study", "title": "Grace", "items": ["Example 1:1", "Example 1:2", "Example 1:4"]],
                        ["op": "studyHeading", "study": "Grace", "heading": "Given"],
                        ["op": "studyHeading", "study": "Grace", "heading": "Received"],
                        ["op": "studyGroup", "study": "Grace", "heading": "Given", "passages": ["Example 1:2"]]], model)
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        let study = try XCTUnwrap(model.actions.topicStudies().first)
        func titles() -> [String] { TopicStudies.ordered(model.actions.studyHeadings(study.uid).map(TopicStudies.heading)).map(\.title) }
        XCTAssertEqual(titles(), ["Given", "Received"])
        XCTAssertEqual(run([["op": "studyHeading", "study": "Grace", "heading": "given"]], model).outcomes.first?.status, "skip")
        XCTAssertTrue(run([["op": "studyHeading", "study": "Grace", "heading": "Received", "move": "up"]], model).problems.isEmpty)
        XCTAssertEqual(titles(), ["Received", "Given"])
        XCTAssertFalse(run([["op": "studyHeading", "study": "Grace", "heading": "Given", "rename": "Freely given", "expected": "Old"]], model).problems.isEmpty)
        XCTAssertTrue(run([["op": "studyHeading", "study": "Grace", "heading": "Given", "rename": "Freely given"]], model).problems.isEmpty)
        XCTAssertEqual(titles(), ["Received", "Freely given"])
        // Removed: kept with its item, to restore; nothing deleted.
        let removed = run([["op": "studyHeading", "study": "Grace", "heading": "Freely given", "remove": true]], model)
        XCTAssertTrue(removed.problems.isEmpty, "\(removed.problems)")
        XCTAssertEqual(titles(), ["Received"])
        XCTAssertEqual(model.actions.studyHeadings(study.uid).count, 2)
        XCTAssertTrue(run([["op": "studyHeading", "study": "Grace", "heading": "Freely given", "restore": true]], model).problems.isEmpty)
        let given = try XCTUnwrap(model.actions.studyHeadings(study.uid).first { $0.title == "Freely given" })
        XCTAssertEqual(TopicStudies.keys(given.itemKeysJSON), ["passage:Example|1|2|2"], "restored with its item")
        XCTAssertFalse(run([["op": "studyHeading", "study": "Grace", "heading": "Missing", "rename": "x"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "studyHeading", "study": "Grace", "heading": "Received", "move": "sideways"]], model).problems.isEmpty)
    }

    func testStudyGroupUnderAHeadingOutOfOneAndOnlyItsOwnItems() throws {
        let model = makeModel()
        XCTAssertTrue(run([["op": "study", "title": "Grace", "items": ["Example 1:1", "Example 1:2"]],
                           ["op": "studyHeading", "study": "Grace", "heading": "Given"]], model).problems.isEmpty)
        let study = try XCTUnwrap(model.actions.topicStudies().first)
        let given = try XCTUnwrap(model.actions.studyHeadings(study.uid).first)
        let dry = run([["op": "studyGroup", "study": "Grace", "heading": "Given", "passages": ["Example 1:1"]]], model, dryRun: true)
        XCTAssertEqual(dry.outcomes.map(\.status), ["would"])
        XCTAssertEqual(TopicStudies.keys(given.itemKeysJSON), [], "a dry run changes nothing")
        XCTAssertTrue(run([["op": "studyGroup", "study": "Grace", "heading": "Given", "passages": ["Example 1:1", "Example 1:2"]]], model).problems.isEmpty)
        XCTAssertEqual(TopicStudies.keys(given.itemKeysJSON), ["passage:Example|1|1|1", "passage:Example|1|2|2"])
        XCTAssertTrue(run([["op": "studyGroup", "study": "Grace", "heading": NSNull(), "passages": ["Example 1:2"]]], model).problems.isEmpty)
        XCTAssertEqual(TopicStudies.keys(given.itemKeysJSON), ["passage:Example|1|1|1"], "null takes it out of its heading")
        XCTAssertFalse(run([["op": "studyGroup", "study": "Grace", "heading": "Given", "passages": ["Example 1:4"]]], model).problems.isEmpty,
                       "an item not in the study is refused")
        XCTAssertFalse(run([["op": "studyGroup", "study": "Grace", "heading": "Nowhere", "passages": ["Example 1:1"]]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "studyGroup", "study": "Grace", "passages": ["Example 1:1"]]], model).problems.isEmpty, "heading is required (null for none)")
    }
}
