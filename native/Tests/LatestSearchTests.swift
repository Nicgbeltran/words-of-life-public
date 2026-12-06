import XCTest

/// Searches run as someone types (LatestSearch.swift): search by meaning and the library's topic
/// and article fields.
@MainActor
final class LatestSearchTests: XCTestCase {
    /// What a search field showed, and a search held until the test lets it finish.
    @MainActor final class Field {
        var shown: [String] = []
        var ran = false
        var finish: CheckedContinuation<Void, Never>?

        func show(_ phase: LatestSearch.Phase<String>) {
            switch phase {
            case .looking: shown.append("looking")
            case .found(let words): shown.append(words)
            case .failed: shown.append("failed")
            }
        }

        /// A search that ignores cancellation (as search by meaning's model does) and finishes when told.
        func held(_ running: XCTestExpectation) async {
            await withCheckedContinuation { finish = $0; running.fulfill() }
        }
    }

    /// The words changed while a search was running, and that search doesn't stop when cancelled
    /// (search by meaning's model): when it finishes after the newer one, it shows nothing, and
    /// the newer words' results stay (wol-1015-meaning-search-stale-result).
    func testAnOlderSearchFinishingLateNeverReplacesANewerOne() async {
        let field = Field()
        let running = expectation(description: "the older search is running")
        let old = Task { @MainActor in
            await LatestSearch.run(after: .zero, { () async -> String in
                await field.held(running)
                return "old words"
            }, show: field.show)
        }
        await fulfillment(of: [running], timeout: 2)
        old.cancel()  // the words changed: SwiftUI cancels the older task
        await LatestSearch.run(after: .zero, { "new words" }, show: field.show)
        XCTAssertEqual(field.shown, ["looking", "looking", "new words"])
        field.finish?.resume()
        await old.value
        XCTAssertEqual(field.shown, ["looking", "looking", "new words"], "the older search's answer replaced the newer one's")
    }

    /// A search cancelled during the pause never runs, and one that fails after it was cancelled
    /// says nothing.
    func testACancelledSearchNeitherRunsNorComplains() async {
        struct Broken: Error {}
        let field = Field()
        let paused = Task { @MainActor in
            await LatestSearch.run(after: .seconds(5), { () async -> String in
                field.ran = true
                return "words"
            }, show: field.show)
        }
        paused.cancel()
        await paused.value
        XCTAssertFalse(field.ran)
        XCTAssertEqual(field.shown, [])
        let running = expectation(description: "the failing search is running")
        let failing = Task { @MainActor in
            await LatestSearch.run(after: .zero, { () async throws -> String in
                await field.held(running)
                throw Broken()
            }, show: field.show)
        }
        await fulfillment(of: [running], timeout: 2)
        failing.cancel()
        field.finish?.resume()
        await failing.value
        XCTAssertEqual(field.shown, ["looking"], "a cancelled search's failure was shown")
    }

    /// A search field's query runs on a worker, never on the main actor, which answers while it
    /// runs (wol-1015-topic-search-in-body: the library's topic search ran in the view's body).
    func testAQueryRunsOnAWorker() async {
        let began = expectation(description: "the query began")
        let gate = DispatchSemaphore(value: 0)
        let query = Task {
            await LatestSearch.onWorker { () -> Int in
                XCTAssertFalse(Thread.isMainThread, "the query held the main actor")
                began.fulfill()
                _ = gate.wait(timeout: .now() + 3)
                return 7
            }
        }
        await fulfillment(of: [began], timeout: 2)
        let answered = await Task { @MainActor in true }.value
        XCTAssertTrue(answered)
        gate.signal()
        let found = await query.value
        XCTAssertEqual(found, 7)
    }
}
