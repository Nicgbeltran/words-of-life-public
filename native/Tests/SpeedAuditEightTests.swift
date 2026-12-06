import XCTest

/// Lane speed-audit-8 (2026-11-08): a page a tile keeps built behind its front waits with its reads
/// (`frontTask`), and runs them once when it comes forward if anything changed meanwhile.
final class SpeedAuditEightTests: XCTestCase {
    func testAHiddenPagesTaskWaitsAndRunsOnceWhenItComesForward() {
        // First built in front: its id.
        XCTAssertEqual(FrontTaskKey.key(front: true, id: "r1", ran: nil), "r1")
        // First built hidden: runs once with its id (its first look).
        XCTAssertEqual(FrontTaskKey.key(front: false, id: "r1", ran: nil), "r1")
        // Hidden after running with r1: changes (r2, r3) keep the key, so the task doesn't run.
        XCTAssertEqual(FrontTaskKey.key(front: false, id: "r2", ran: "r1"), "r1")
        XCTAssertEqual(FrontTaskKey.key(front: false, id: "r3", ran: "r1"), "r1")
        // Forward again: the key is the id now, which differs from the one it ran with, so it runs once.
        XCTAssertEqual(FrontTaskKey.key(front: true, id: "r3", ran: "r1"), "r3")
        // Forward with nothing changed: the same key, no run.
        XCTAssertEqual(FrontTaskKey.key(front: true, id: "r1", ran: "r1"), "r1")
    }
}
