import XCTest
import Darwin

final class PrayerFinalPeopleFixUITests: XCTestCase {
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; super.tearDown() }

    func testFailedStudyResponseRecoveryCanCloseWithoutChangingDraft() throws {
        try failedWritingRecovery(kind: "study-response", retry: false)
    }
    func testFailedSharedReadingRecoveryCanCloseWithoutChangingDraft() throws {
        try failedWritingRecovery(kind: "shared-reading", retry: false)
    }
    func testStudyResponseRetryReadsLatestWritingAndRestoresNormalClose() throws {
        try failedWritingRecovery(kind: "study-response", retry: true)
    }
    func testSharedReadingRetryReadsLatestWritingAndRestoresNormalClose() throws {
        try failedWritingRecovery(kind: "shared-reading", retry: true)
    }

    /// A second editor is represented by its actual OS lease, held by the test runner.
    /// Every fixture is synthetic; the same opt-in class runs on iPad and iPhone.
    private func failedWritingRecovery(kind: String, retry: Bool) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixtures: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_UI_TESTS"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_PRAYER_UI_TESTS=1 and TEST_RUNNER_WOL_QA_STORE=<scratch directory>")
        }
        continueAfterFailure = false
        let folder = URL(fileURLWithPath: root).appending(path: "writing-recovery-" + UUID().uuidString)
        let drafts = folder.appending(path: "PrayerDrafts"), id = "synthetic-writing-recovery"
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
        let file = drafts.appending(path: id + ".json")
        try recoveryBytes(kind: kind, id: id, words: "Earlier synthetic writing").write(to: file)
        let before = try Data(contentsOf: file)
        let descriptor = open(drafts.appending(path: id + ".lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        guard descriptor >= 0 else { return }
        XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), 0)
        let app = XCUIApplication()
        defer {
            app.terminate(); flock(descriptor, LOCK_UN); close(descriptor)
            try? FileManager.default.removeItem(at: folder)
        }
        app.launchEnvironment = ["WOL_STORE_DIR": folder.path, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_DEMO": "prayer-resume"]
        app.launchArguments = ["-prayerIntroductionDismissed", "YES", "-besideOpen", "NO"]
        app.launch()
        // Unfinished drafts is in the Prayer page's ⋯ menu since lane prayer-plain.
        let more = app.buttons["prayer-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30)); more.tap()
        let unfinished = app.buttons["Unfinished drafts"]
        if !unfinished.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(unfinished.waitForExistence(timeout: 8)); unfinished.tap()
        let resume = app.buttons["Resume"].firstMatch
        if !resume.waitForExistence(timeout: 2), more.exists { more.tap(); if unfinished.waitForExistence(timeout: 3) { unfinished.tap() } }
        XCTAssertTrue(resume.waitForExistence(timeout: 8)); resume.tap()
        let retryButton = app.buttons["prayer-editor-retry-recovery"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 8), "A failed lease must leave a responding Retry control")
        let writing = app.textViews[kind == "study-response" ? "study-response-writing" : "shared-reading-writing"]
        if kind == "shared-reading" {
            XCTAssertFalse(app.textFields["shared-reading-agreement"].isEnabled)
            XCTAssertFalse(app.textFields["shared-reading-passage"].isEnabled)
        }
        XCTAssertTrue(writing.waitForExistence(timeout: 8)); XCTAssertFalse(writing.isEnabled)
        let save = app.buttons["prayer-editor-save"], closeButton = app.buttons["prayer-editor-close"]
        XCTAssertFalse(save.isEnabled)
        XCTAssertEqual(closeButton.label, "Close without changing recovery")
        retryButton.tap() // Another failed attempt must neither overwrite nor dismiss.
        XCTAssertTrue(retryButton.waitForExistence(timeout: 8)); XCTAssertEqual(try Data(contentsOf: file), before)
        if retry {
            let latest = "Latest synthetic writing from the other window"
            try recoveryBytes(kind: kind, id: id, words: latest).write(to: file, options: .atomic)
            XCTAssertEqual(flock(descriptor, LOCK_UN), 0)
            retryButton.tap()
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: writing)
            XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 8), .completed)
            XCTAssertEqual(writing.value as? String, latest)
            XCTAssertEqual(closeButton.label, "Close")
            closeButton.tap()
            let keep = app.buttons["Keep draft and close"]
            XCTAssertTrue(keep.waitForExistence(timeout: 8), "Successful Retry must restore protection for recovered writing")
            keep.tap()
            XCTAssertTrue(resume.waitForExistence(timeout: 8))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let fields = try XCTUnwrap(json["fields"] as? [String: String])
            XCTAssertEqual(fields["words"], latest)
        } else {
            closeButton.tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: retryButton)
            XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 8), .completed)
            XCTAssertTrue(resume.waitForExistence(timeout: 8), "Failed recovery must return to unfinished writing")
            XCTAssertFalse(app.buttons["Keep draft and close"].exists)
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
        #endif
    }

    private func recoveryBytes(kind: String, id: String, words: String) throws -> Data {
        let review: [String: Any]
        var draft: [String: Any] = ["id": id, "kind": kind, "at": Date.now.timeIntervalSinceReferenceDate]
        if kind == "study-response" {
            review = ["anchor": ["resource": "NASB95", "book": "Example", "chapter": 1, "start": 1, "end": 1,
                                  "sourceHash": "synthetic-source", "quote": "Synthetic source words", "startOffset": 0, "endOffset": 22,
                                  "contextBefore": "", "contextAfter": ""], "purpose": "prayer", "words": words]
        } else {
            let input: [String: Any] = ["agreement": "synthetic-agreement", "participants": "00000000-0000-4000-8000-000000000001",
                                       "reference": "Example 1:1", "writing": words, "meeting": "", "removed": false]
            review = ["input": input, "original": input, "observed": [], "versions": []]
            draft["prayerUID"] = "synthetic-agreement"
        }
        draft["fields"] = ["title": "Synthetic recovery", "words": words,
                           "review": String(decoding: try JSONSerialization.data(withJSONObject: review), as: UTF8.self)]
        return try JSONSerialization.data(withJSONObject: draft, options: [.sortedKeys])
    }

    func testPassagelessPeopleAgreementPresentsFromBookOnlySurface() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixtures: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_UI_TESTS"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_PRAYER_UI_TESTS=1 and TEST_RUNNER_WOL_QA_STORE=<scratch directory>")
        }
        let folder = URL(fileURLWithPath: root).appending(path: "people-route-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        defer { app.terminate(); try? FileManager.default.removeItem(at: folder) }
        app.launchEnvironment = ["WOL_STORE_DIR": folder.path, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0",
                                 "WOL_DEMO": "prayer-shared-reading-route"]
        app.launch()
        let add = app.buttons["shared-reading-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 30), "A valid passageless agreement must present its panel while a book has no Bible beside it")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(add.waitForExistence(timeout: 8), "Query a real control after rotation")
        }
        add.tap()
        let agreement = app.textFields["shared-reading-agreement"]
        if !agreement.waitForExistence(timeout: 2), add.exists { add.tap() }
        XCTAssertTrue(agreement.waitForExistence(timeout: 8))
        XCTAssertEqual(agreement.value as? String, "people-fix-synthetic-agreement")
        let writing = app.textViews["shared-reading-writing"]
        XCTAssertTrue(writing.waitForExistence(timeout: 8))
        writing.tap(); writing.typeText("Synthetic writing survives process termination")
        let recovery = NSPredicate { _, _ in
            let files = (try? FileManager.default.contentsOfDirectory(at: folder.appending(path: "PrayerDrafts"), includingPropertiesForKeys: nil)) ?? []
            return files.contains { file in
                guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let fields = json["fields"] as? [String: String] else { return false }
                return json["kind"] as? String == "shared-reading" && fields["words"] == "Synthetic writing survives process termination"
            }
        }
        let kept = XCTNSPredicateExpectation(predicate: recovery, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [kept], timeout: 8), .completed, "Typing must create recovery without Save or closing the editor")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
        app.terminate()
        app.launchEnvironment["WOL_DEMO"] = "prayer-resume"
        app.launch()
        // Unfinished drafts is in the Prayer page's ⋯ menu since lane prayer-plain.
        let more = app.buttons["prayer-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30)); more.tap()
        let drafts = app.buttons["Unfinished drafts"]
        if !drafts.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(drafts.waitForExistence(timeout: 8)); drafts.tap()
        let resume = app.buttons["Resume"].firstMatch
        if !resume.waitForExistence(timeout: 2), more.exists { more.tap(); if drafts.waitForExistence(timeout: 3) { drafts.tap() } }
        XCTAssertTrue(resume.waitForExistence(timeout: 8)); resume.tap()
        XCTAssertTrue(writing.waitForExistence(timeout: 8))
        XCTAssertEqual(writing.value as? String, "Synthetic writing survives process termination")
        XCTAssertEqual(agreement.value as? String, "people-fix-synthetic-agreement")
        #endif
    }
}
