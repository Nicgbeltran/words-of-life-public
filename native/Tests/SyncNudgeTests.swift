import CloudKit
import CoreData
import XCTest

/// When a change held by macOS is asked for (SyncNudge, lane sync-now): on 2026-12-13 one waited 50
/// minutes behind a send job macOS counted as running and never ended. A made-up clock throughout.
final class SyncNudgeTests: XCTestCase {
    private typealias Plan = SyncNudge.Plan
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private func due(_ plan: Plan, inFront: Bool = false) -> TimeInterval? { plan.due(inFront: inFront)?.timeIntervalSince(t0) }

    func testAChangeNothingSendsIsAskedForAfterThreeSeconds() {
        var plan = Plan()
        XCTAssertNil(due(plan))
        plan.changed(at: t0)
        XCTAssertEqual(due(plan), 3)
    }

    func testASendThatFinishedWellAfterTheChangeIsNeverAskedFor() {
        var plan = Plan()
        plan.changed(at: t0)
        let id = UUID()
        plan.sendStarted(id, at: t(1))
        XCTAssertEqual(due(plan), 121, "One under way is left to finish")
        plan.sendEnded(id, start: t(1), at: t(2), worked: true)
        XCTAssertNil(due(plan))
        XCTAssertFalse(plan.waiting)
    }

    func testASendThatBeganBeforeTheLastChangeDoesNotHoldIt() {
        var plan = Plan()
        plan.changed(at: t0)
        let id = UUID()
        plan.sendStarted(id, at: t(1))
        plan.changed(at: t(2))
        plan.sendEnded(id, start: t(1), at: t(4), worked: true)
        XCTAssertEqual(due(plan), 5)
    }

    func testASendThatStartedAndFailedIsAskedAgain() {
        var plan = Plan()
        plan.changed(at: t0)
        let id = UUID()
        plan.sendStarted(id, at: t(1))
        plan.sendEnded(id, start: t(1), at: t(5), worked: false)
        XCTAssertEqual(due(plan), 15)
    }

    func testASendWhoseEndNeverCameIsAskedAgainAfterTwoMinutes() {
        var plan = Plan()
        plan.changed(at: t0)
        plan.sendStarted(UUID(), at: t(1))
        XCTAssertEqual(due(plan), 121)
        // The ask made then is given its own two minutes.
        plan.asking(at: t(121))
        XCTAssertEqual(due(plan), 241)
    }

    func testAnAskNeverAnsweredDoesNotStopTheNextChange() {
        var plan = Plan()
        plan.changed(at: t0)
        plan.asking(at: t(3))
        plan.changed(at: t(400))
        XCTAssertEqual(due(plan), 123, "Overdue by then, so it goes at once")
    }

    func testARefusedAskIsAskedAgainAndNeverGivesUp() {
        var plan = Plan()
        plan.changed(at: t0)
        var at: TimeInterval = 3
        for wait in [10.0, 30, 120, 600, 600] {
            plan.asking(at: t(at))
            plan.answered(at: t(at), worked: false)
            XCTAssertEqual(due(plan), at + wait)
            at += wait
        }
    }

    /// Its failure is told twice, by its event and by its answer: one step, not two.
    func testOneFailureToldTwiceIsOneStep() {
        var plan = Plan()
        plan.changed(at: t0)
        plan.asking(at: t(3))
        let id = UUID()
        plan.sendStarted(id, at: t(3))
        plan.sendEnded(id, start: t(3), at: t(4), worked: false)
        plan.answered(at: t(4), worked: false)
        XCTAssertEqual(plan.failures, 1)
        XCTAssertEqual(due(plan), 14)
    }

    func testAnAnswerWithNoEventIsNotAskedWithoutAPause() {
        var plan = Plan()
        plan.changed(at: t0)
        plan.asking(at: t(3))
        plan.answered(at: t(4), worked: true)
        XCTAssertEqual(due(plan), 14)
    }

    func testCloudKitsOwnWaitIsKept() {
        var plan = Plan()
        plan.changed(at: t0)
        let id = UUID()
        plan.sendStarted(id, at: t(3))
        plan.sendEnded(id, start: t(3), at: t(4), worked: false, retryAfter: 45)
        XCTAssertEqual(due(plan), 49)
    }

    func testNothingShortensCloudKitsOwnWait() {
        var plan = Plan()
        plan.changed(at: t0)
        let id = UUID()
        plan.sendStarted(id, at: t(3))
        plan.sendEnded(id, start: t(3), at: t(4), worked: false, retryAfter: 600)
        plan.changed(at: t(10))
        XCTAssertEqual(due(plan), 604)
        plan.again(at: t(20))
        XCTAssertEqual(due(plan), 604)
        let next = UUID()
        plan.sendStarted(next, at: t(604))
        plan.sendEnded(next, start: t(604), at: t(605), worked: true)
        plan.changed(at: t(606))
        XCTAssertEqual(due(plan), 609)
    }

    func testALateAnswersWaitIsKeptToo() {
        var plan = Plan()
        plan.changed(at: t0)
        plan.asking(at: t(3))
        plan.asking(at: t(123))
        plan.answered(at: t(123), worked: false)
        plan.answered(at: t(130), worked: false, retryAfter: 600)
        XCTAssertEqual(due(plan), 730)
    }

    func testAnswersWithNoEventClimbTheStepsToo() {
        var plan = Plan()
        plan.changed(at: t0)
        var at: TimeInterval = 3
        for wait in [10.0, 30, 120, 600] {
            plan.asking(at: t(at))
            plan.answered(at: t(at), worked: true)
            XCTAssertEqual(due(plan), at + wait)
            at += wait
        }
    }

    func testCloudKitsWaitIsFoundInsideAnError() {
        let wait = NSError(domain: CKErrorDomain, code: 7, userInfo: [CKErrorRetryAfterKey: 42.0])
        XCTAssertEqual(SyncRequest.retryAfter(wait), 42)
        XCTAssertEqual(SyncRequest.retryAfter(NSError(domain: "x", code: 1, userInfo: [NSUnderlyingErrorKey: wait])), 42)
        XCTAssertEqual(SyncRequest.retryAfter(NSError(domain: CKErrorDomain, code: 2, userInfo: [CKPartialErrorsByItemIDKey: ["a": wait]])), 42)
        XCTAssertNil(SyncRequest.retryAfter(NSError(domain: "x", code: 1)))
    }

    /// A macOS that renames them: "not worked", never a stop.
    func testAnAnswerItDoesNotKnowIsNotRead() {
        XCTAssertFalse(SyncRequest.read(NSObject()).worked)
        XCTAssertFalse(SyncRequest.read(nil).worked)
    }

    func testSavesEverySecondWaitNoLongerThanTheCeiling() {
        var plan = Plan()
        for second in 0...30 { plan.changed(at: t(Double(second))) }
        XCTAssertEqual(due(plan), 15)
        XCTAssertEqual(due(plan, inFront: true), 33, "In front, where he may be writing, a pause or a minute")
        for second in 31...90 { plan.changed(at: t(Double(second))) }
        XCTAssertEqual(due(plan, inFront: true), 60)
    }

    func testTheNetworkBackStartsTheStepsAgain() {
        var plan = Plan()
        plan.changed(at: t0)
        for at in [3.0, 13, 43, 163] { plan.asking(at: t(at)); plan.answered(at: t(at), worked: false) }
        XCTAssertEqual(due(plan), 763)
        plan.again(at: t(300))
        XCTAssertEqual(due(plan), 303)
        plan.asking(at: t(303))
        plan.answered(at: t(303), worked: false)
        XCTAssertEqual(due(plan), 313)
    }

    func testANewChangeDoesNotWaitOutALongStep() {
        var plan = Plan()
        plan.changed(at: t0)
        for at in [3.0, 13, 43, 163] { plan.asking(at: t(at)); plan.answered(at: t(at), worked: false) }
        plan.changed(at: t(200))
        XCTAssertEqual(due(plan), 230)
    }

    func testAChangeLeftFromTheLastLaunchIsAskedForOnceSyncHasSetUp() {
        var plan = Plan()
        plan.leftOver(at: t0)
        XCTAssertEqual(due(plan), 20)
        // Core Data's own first send does it, and nothing is asked.
        let id = UUID()
        plan.sendStarted(id, at: t(5))
        plan.sendEnded(id, start: t(5), at: t(6), worked: true)
        XCTAssertNil(due(plan))
    }

    func testAWakeWithNothingWaitingAsksNothing() {
        var plan = Plan()
        plan.again(at: t0)
        XCTAssertNil(due(plan))
    }

    // MARK: Core Data's request

    /// Fails when a macOS update renames it, so the Mac's sync doesn't go back to waiting unnoticed.
    func testThisMacOSStillHasCoreDatasRequests() throws {
        XCTAssertTrue(SyncRequest.isKnown)
        for kind in SyncRequest.Kind.allCases {
            let request = try XCTUnwrap(SyncRequest.make(kind) { _, _, _ in })
            XCTAssertEqual(request.className, kind.rawValue)
            XCTAssertNotNil(request.value(forKey: "requestIdentifier"))
            XCTAssertNotNil(request.value(forKey: "options"), "Core Data's own defaults")
        }
    }

    /// Asking a store with no iCloud behind it to send could trap, so it is never taken for the study.
    func testAStoreOnThisDeviceAloneIsNotTheStudysCoordinator() throws {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: NSManagedObjectModel())
        let url = FileManager.default.temporaryDirectory.appending(path: "nudge-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try coordinator.addPersistentStore(type: .sqlite, at: url)
        XCTAssertFalse(SyncNudge.mirrors(store))
    }
}
