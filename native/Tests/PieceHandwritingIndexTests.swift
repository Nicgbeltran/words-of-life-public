import Foundation
import Darwin
import SwiftData
import XCTest

/// Every N6-only API is absent on the baseline (compile-red); the source guards were also run red.
@MainActor
final class PieceHandwritingIndexTests: XCTestCase {
    func source(_ kind: String = "margin", uid: String = "p", place: String = "place", page: String? = nil,
                resource: String = "NASB95", date: Double = 1, strokes: [DrawingData.Stroke]? = nil, session: String? = nil) -> HandwritingSourceSnapshot {
        let elements = (strokes ?? [.init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [200, 70, 0.5]])]).enumerated().map {
            WritingElement.make($0.element, kind: "stroke", id: uid + "-" + String($0.offset))
        }
        return .init(uid: uid, place: place, kind: kind, resource: resource, book: "Romans", chapter: 8, verse: 28, offset: 0,
            space: "page-ref18", page: page, note: nil, session: session ?? (kind == "sermon" ? "session" : nil), title: "Synthetic",
            created: Date(timeIntervalSince1970: date), elements: WritingElement.encode(elements), replaces: "{}", geometry: nil, migrated: false)
    }
    func prepared(_ sources: [HandwritingSourceSnapshot], changes: [WritingRule.Change] = []) async throws -> [HandwritingPlace] {
        let inventory = HandwritingInventory(sources: sources, changes: changes)
        return try await Task.detached { try PieceHandwritingStore.places(inventory) }.value
    }
    nonisolated static func line(_ text: String = "Lev 11:44") -> [HandwritingReading.Line] {
        [.init(text: text, x: 8, y: 18, width: 200, height: 60)]
    }
    func testFindsEveryPlaceOnceWithWhereFacetsAndNewestOrder() async throws {
        var sources = zip(["words", "margin", "room", "leaf", "sermon"], 1...5).map { kind, n in source(kind, uid: kind, place: kind, page: kind == "leaf" || kind == "sermon" ? "page" : nil, date: Double(n)) }
        // A journal day's page (lane journal): a sermon's kind of piece on a day's record, a facet of its own.
        sources.append(source("sermon", uid: "journal", place: "journal", page: "page", date: 6, session: "journal-2026-12-02"))
        let inventory = HandwritingInventory(sources: sources, changes: [])
        let places = try await prepared(sources), store = PieceHandwritingStore(folder: nil)
        var indexed: [HandwritingPlace] = []
        for place in places { indexed.append(try await store.read(place, recognize: { _ in Self.line() })) }
        let hits = await LatestSearch.onWorker { PieceHandwritingStore.search(indexed, inventory: inventory, query: "11:44") }
        XCTAssertEqual(hits.count, 6)
        let prefix = await LatestSearch.onWorker { PieceHandwritingStore.search(indexed, inventory: inventory, query: Library.query("Lev*").notesQuery) }
        XCTAssertEqual(prefix.count, 6, "Search uses the same normalized prefix words as Your notes")
        XCTAssertEqual(hits.map { $0.place.source.uid }, ["journal", "sermon", "leaf", "room", "margin", "words"])
        for facet in PieceHandwritingStore.facets {
            let found = await LatestSearch.onWorker { PieceHandwritingStore.search(indexed, inventory: inventory, query: "Lev", whereBook: "Romans", facet: facet) }
            XCTAssertEqual(found.count, 1, facet)
        }
        let absent = await LatestSearch.onWorker { PieceHandwritingStore.search(indexed, inventory: inventory, query: "Lev", whereBook: "John") }
        XCTAssertTrue(absent.isEmpty)
    }
    func testLineDateComesFromItsSupportingPieces() async throws {
        let older = source(uid: "older", date: 1)
        let newer = source(uid: "newer", date: 10, strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 300, 0.5], [200, 340, 0.5]])])
        let inventory = HandwritingInventory(sources: [older, newer], changes: [])
        let places = try await prepared([older, newer])
        let indexed = try await PieceHandwritingStore(folder: nil).read(XCTUnwrap(places.first), recognize: { _ in
            Self.line("Older lantern") + [.init(text: "Newer telescope", x: 8, y: 290, width: 200, height: 60)]
        })
        let found = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: inventory, query: "") }
        XCTAssertEqual(found.map(\.text), ["Newer telescope", "Older lantern"])
        XCTAssertEqual(found.map { $0.writtenAt.timeIntervalSince1970 }, [10, 1], "a new line must not redate every old line on that page")
    }

    func testCorrectionDraftKeepsAllLinesFromItsPieceAndItsLatestWords() async throws {
        let p = source(strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [200, 70, 0.5]]),
                                 .init(tool: "pen", color: "ink", size: 3, points: [[10, 300, 0.5], [200, 340, 0.5]])])
        var inventory = HandwritingInventory(sources: [p], changes: [])
        let places = try await prepared([p])
        let indexed = try await PieceHandwritingStore(folder: nil).read(XCTUnwrap(places.first), recognize: { _ in
            Self.line("First lantern") + [.init(text: "Second telescope", x: 8, y: 290, width: 200, height: 60)]
        })
        let originalInventory = inventory
        let hits = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: originalInventory, query: "lantern") }
        let hit = try XCTUnwrap(hits.first)
        let draft = await LatestSearch.onWorker { PieceHandwritingStore.correctionDraft(hit, inventory: originalInventory) }
        XCTAssertEqual(draft.text, "First lantern\nSecond telescope", "the correction targets the piece, not just its first result line")
        inventory.corrections = [.init(uid: "fix", piece: p.uid, drawing: "", text: "Corrected lantern\nSecond telescope", at: .now)]
        let correctedInventory = inventory
        let second = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: correctedInventory, query: "telescope") }
        XCTAssertEqual(second.count, 1)
        let kept = await LatestSearch.onWorker { PieceHandwritingStore.correctionDraft(hit, inventory: correctedInventory) }
        XCTAssertEqual(kept.text, "Corrected lantern\nSecond telescope")
        XCTAssertEqual(kept.recognized, draft.recognized)
    }

    func testRecognitionAcrossPencilLiftsAndNegativeCoordinates() async throws {
        let strokes = SyntheticHandwriting.written("Lev 11:44", x: -80, y: -30)
        let sources = strokes.enumerated().map { source(uid: "lift-\($0.offset)", strokes: [$0.element]) }
        let places = try await prepared(sources)
        XCTAssertEqual(places.count, 1, "a place, not a lift, is the recognition unit")
        let place = try XCTUnwrap(places.first)
        let result = try await PieceHandwritingStore(folder: nil).read(place)
        XCTAssertTrue(result.lines.map { $0.reading.text }.joined().contains("11:44"), "Vision must read a word assembled across lifts")
        XCTAssertGreaterThan(result.lines.first?.pieceUIDs.count ?? 0, 2)
        XCTAssertLessThan(result.lines.first?.reading.x ?? 0, 0, "negative local space is kept")
    }
    func testEraseDropsOldSearchAndReferenceSupportAndRestoreReturnsIt() async throws {
        let p = source(), store = PieceHandwritingStore(folder: nil)
        let places = try await prepared([p]), original = try XCTUnwrap(places.first)
        let indexed = try await store.read(original, recognize: { _ in Self.line() })
        XCTAssertFalse(indexed.lines.isEmpty)
        let erased = try await prepared([p], changes: [.init(uid: "erase", remove: true, elementIDs: ["p-0"], undoes: nil, byPiece: nil)])
        XCTAssertTrue(erased.first?.shownIDs.isEmpty == true)
        XCTAssertNotEqual(erased.first?.inputHash, original.inputHash)
        let inventory = HandwritingInventory(sources: [p], changes: [])
        var stale = indexed; stale.elements = []
        let hits = await LatestSearch.onWorker { PieceHandwritingStore.search([stale], inventory: inventory, query: "Lev") }
        XCTAssertTrue(hits.isEmpty)
        let restored = try await prepared([p], changes: [.init(uid: "erase", remove: true, elementIDs: ["p-0"], undoes: nil, byPiece: nil), .init(uid: "undo", remove: false, elementIDs: [], undoes: "erase", byPiece: nil)])
        XCTAssertEqual(restored.first?.inputHash, original.inputHash)
    }
    func testHiddenArrivalsDoNotInvalidateTheShownElementRead() async throws {
        let visible = source(uid: "visible", date: 1)
        let before = try await prepared([visible])
        let hidden = source(uid: "hidden", date: 10)
        let after = try await prepared([visible, hidden], changes: [.init(uid: "erase", remove: true, elementIDs: ["hidden-0"], undoes: nil, byPiece: nil)])
        XCTAssertEqual(before.first?.inputHash, after.first?.inputHash, "only the shown element set/configuration/placement keys a read")
        XCTAssertEqual(after.first?.source.uid, "visible", "hidden writing cannot rename or redate the visible source")
    }

    func testReadFailureRetryZeroResultResumeAndRecognizerBump() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "n6-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let places = try await prepared([source()]), place = try XCTUnwrap(places.first)
        let store = PieceHandwritingStore(folder: folder)
        do { _ = try await store.read(place, recognize: { _ in throw CancellationError() }); XCTFail("must throw") } catch { }
        let result = try await store.read(place, recognize: { _ in Self.line("Resumed") })
        XCTAssertEqual(result.lines.first?.reading.text, "Resumed")
        let resumed = try await PieceHandwritingStore(folder: folder).read(place, recognize: { _ in XCTFail("must reuse committed read"); return [] })
        XCTAssertEqual(resumed.lines, result.lines)
        let bumped = try await store.read(place, version: 77, recognize: { _ in [] })
        XCTAssertTrue(bumped.lines.isEmpty)
        let empty = try await store.read(place, version: 77, recognize: { _ in XCTFail("successful empty results are cached"); return Self.line() })
        XCTAssertTrue(empty.lines.isEmpty)
    }
    func testCancelledReadKeepsNoCompletionMarker() async throws {
        let started = expectation(description: "recognition underway"), release = DispatchSemaphore(value: 0)
        let places = try await prepared([source()]), place = try XCTUnwrap(places.first)
        let store = PieceHandwritingStore(folder: nil)
        let task = Task { try await store.read(place, recognize: { _ in
            started.fulfill(); _ = release.wait(timeout: .now() + 5); return Self.line("Cancelled")
        }) }
        await fulfillment(of: [started], timeout: 5)
        task.cancel(); release.signal()
        do { _ = try await task.value; XCTFail("cancelled recognition must not commit") } catch is CancellationError { }
        let retry = try await store.read(place, recognize: { _ in Self.line("Retry") })
        XCTAssertEqual(retry.lines.first?.reading.text, "Retry")
    }

    func testWorkerLeavesMainActorResponsive() async throws {
        let started = expectation(description: "worker started"), release = DispatchSemaphore(value: 0)
        let places = try await prepared([source()]), place = try XCTUnwrap(places.first)
        let store = PieceHandwritingStore(folder: nil)
        let task = Task { try await store.read(place, recognize: { _ in
            XCTAssertFalse(Thread.isMainThread); started.fulfill(); _ = release.wait(timeout: .now() + 5); return Self.line()
        }) }
        await fulfillment(of: [started], timeout: 5)
        XCTAssertTrue(Thread.isMainThread, "the UI actor still answers while recognition waits")
        release.signal(); _ = try await task.value
    }
    func testWritingAndBackgroundPauseAcrossWindows() throws {
        let index = HandwritingIndex(folder: nil), first = NSObject(), second = NSObject()
        XCTAssertFalse(index.paused)
        index.writing(first, true); index.writing(second, true); XCTAssertTrue(index.paused)
        index.writing(first, false); XCTAssertTrue(index.paused)
        index.foreground(false); index.writing(second, false); XCTAssertTrue(index.paused)
        index.foreground(true); XCTAssertFalse(index.paused)
        do { let closed = NSObject(); index.writing(closed, true); XCTAssertTrue(index.paused) }
        XCTAssertFalse(index.paused, "a closed window cannot leave a permanent writing lease")
    }
    func testLegacyJSONIsDurableBeforeRetirement() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "n6-legacy-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Handwriting/read.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let entry = HandwritingIndex.Entry(version: HandwritingReading.version, lines: Self.line())
        try JSONEncoder().encode(["drawings": ["old": entry]]).write(to: file)
        let imported = try await PieceHandwritingStore(folder: folder).legacy()
        XCTAssertEqual(imported["old"]?.lines, entry.lines)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appending(path: "read-migrated.json").path))
        let resumed = try await PieceHandwritingStore(folder: folder).legacy()
        XCTAssertEqual(resumed["old"]?.lines, entry.lines)
    }
    /// Measures attribution + transactional SQLite separately when this host cannot run Vision.
    func testSyntheticIndexStorageCost() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "n6-storage-cost-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let strokes = SyntheticHandwriting.written("Lev 11:44", x: 20, y: 30)
        let sources = (0..<50).map { source(uid: "p\($0)", place: "surface\($0)", strokes: strokes) }
        let memory = N6IndexMemoryProbe()
        defer { memory.stop() }
        let started = Date(), places = try await prepared(sources), store = PieceHandwritingStore(folder: folder)
        var found = 0
        for place in places {
            found += try await store.read(place, recognize: { _ in [.init(text: "Lev 11:44", x: 15, y: 25, width: 500, height: 90)] }).lines.count
        }
        let elapsed = Date().timeIntervalSince(started)
        let size = try FileManager.default.contentsOfDirectory(at: folder.appending(path: "Handwriting"), includingPropertiesForKeys: [.fileSizeKey])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        print("N6_INDEX_STORAGE_ONLY surfaces=50 strokes=\(strokes.count * 50) lines=\(found) elapsed_seconds=\(elapsed) sqlite_bytes_including_wal=\(size) whole_process_lifetime_peak_rss_bytes=\(usage.ru_maxrss) \(memory.report()) recognition=injected")
        XCTAssertEqual(found, 50)
    }

    /// Driver records this output with the test run: real Vision, actual index, synthetic ink.
    func testSyntheticFirstBuildCost() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "n6-cost-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let strokes = SyntheticHandwriting.written("Lev 11:44", x: 20, y: 30)
        let sources = (0..<50).map { source(uid: "p\($0)", place: "surface\($0)", strokes: strokes) }
        let memory = N6IndexMemoryProbe()
        defer { memory.stop() }
        let started = Date(), places = try await prepared(sources), store = PieceHandwritingStore(folder: folder)
        var found = 0
        for place in places { found += try await store.read(place).lines.count }
        let elapsed = Date().timeIntervalSince(started)
        let size = try FileManager.default.contentsOfDirectory(at: folder.appending(path: "Handwriting"), includingPropertiesForKeys: [.fileSizeKey])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        print("N6_FIRST_INDEX whole_process_lifetime_peak_rss_bytes=\(usage.ru_maxrss) \(memory.report()) surfaces=50 strokes=\(strokes.count * 50) lines=\(found) elapsed_seconds=\(elapsed) sqlite_bytes_including_wal=\(size)")
        XCTAssertGreaterThanOrEqual(found, 50)
    }
}

/// Sample only while this benchmark runs. ru_maxrss cannot be reset between XCTest methods.
private final class N6IndexMemoryProbe: @unchecked Sendable {
    private let lock = NSLock()
    private let timer: DispatchSourceTimer
    private let baseline: UInt64
    private var peak: UInt64
    private var samples = 0
    init() {
        baseline = Self.resident(); peak = baseline
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "N6 index memory", qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
    }
    func stop() { timer.cancel() }
    private static func resident() -> UInt64 {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }
    private func sample() {
        let value = Self.resident()
        lock.lock(); peak = max(peak, value); samples += 1; lock.unlock()
    }
    func report() -> String {
        sample(); lock.lock(); defer { lock.unlock() }
        return "baseline_rss_bytes=\(baseline) window_peak_rss_bytes=\(peak) index_peak_increment_bytes=\(peak - baseline) sample_interval_ms=5 samples=\(samples)"
    }
}
