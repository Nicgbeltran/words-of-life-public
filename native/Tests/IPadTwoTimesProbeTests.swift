import CryptoKit
import SwiftData
import XCTest

/// A probe of lane ipad-2x, run by hand with `bench-probe.sh` on a clone of a frozen study (never the real one): the
/// waits behind the freezes of 2026-12-12, each from the state a save leaves the caches in, and the answers they
/// give, as hashes, so the old build's and the new one's can be compared. It asserts nothing about speed.
///
///     bash native/tools/bench-probe.sh --test IPadTwoTimesProbeTests/testTheFreezes --study <frozen> \
///          --study-env WOL_IPAD_2X_COPY --probe-file native/Tests/IPadTwoTimesProbeTests.swift
@MainActor final class IPadTwoTimesProbeTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!
    private var actions: StudyActions { model.actions }
    private var context: ModelContext { container.mainContext }

    private func open() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOL_IPAD_2X_COPY"].map(URL.init(fileURLWithPath:)) else {
            throw XCTSkip("Run by hand on a scratch copy (TEST_RUNNER_WOL_IPAD_2X_COPY)")
        }
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        XCTAssertFalse(real.contains("/application support/words of life"), "never the real study")
        guard !real.contains("/application support/words of life") else { throw XCTSkip("never the real study") }
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        model = AppModel(library: try Library(path: folder.appending(path: "Library.sqlite").path), context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-ipad-2x-probe-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Romans", chapter: 8)
    }
    override func tearDown() async throws { model = nil; container = nil }

    private func cpuMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }
    @discardableResult private func timed<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let began = CFAbsoluteTimeGetCurrent(), cpu = cpuMs()
        let value = try work()
        print(String(format: "PROBE %@ = %.1f ms (cpu %.1f ms)", name, (CFAbsoluteTimeGetCurrent() - began) * 1000, cpuMs() - cpu))
        return value
    }
    private func answer(_ name: String, _ lines: [String]) {
        let hash = SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        print("ANSWER \(name) = \(lines.count) \(hash)")
    }
    private func dropped() { LeafMigrationCache.of(context).dropForTests(); HistoryCache.of(context).clear() }

    func testTheFreezes() throws {
        try open()
        // As in a session: the writing decoded once already, the caches built.
        _ = actions.acceptedLeafRuleSources(); _ = actions.sermonShownPieces(); _ = model.pageWritingBlocks()

        // A. Words selected on Romans 8 after a change.
        for round in 1...2 {
            HistoryCache.of(context).clear()
            timed("A menu on selected words \(round)") { _ = model.historyVerseMenu(for: .init(start: 15, end: 15, startOffset: 0, endOffset: 4)) }
        }
        HistoryCache.of(context).clear()
        let story = timed("A first tap on This Verse's History") { model.historyData }
        answer("story", story.story.map { "\($0.id)|\($0.title)|\($0.detail)|\($0.at.timeIntervalSince1970)" }.sorted())
        answer("places", story.places.map { $0.id + $0.kind })

        // C. After a drop, who could mark the chapter.
        let chapters = Set(story.places.map { $0.anchor.book + "|" + String($0.anchor.chapter) }).sorted() + ["Romans|8", "Genesis|1"]
        for round in 1...2 {
            timed("C could a sermon mark Romans 8 \(round)") { _ = actions.sermonMarkCandidates(book: "Romans", chapter: 8) }
        }
        timed("C the same, every chapter written on (\(chapters.count))") {
            for place in chapters { let part = place.split(separator: "|"); if let n = Int(part.last ?? "") { _ = actions.sermonMarkCandidates(book: String(part[0]), chapter: n) } }
        }
        answer("candidates", chapters.map { place in
            let part = place.split(separator: "|"); return place + "\(actions.sermonMarkCandidates(book: String(part[0]), chapter: Int(part.last ?? "") ?? 0))"
        })

        // B. New Leaf After on Romans 8:20, and the box opening on it.
        for round in 1...2 {
            model.selection = .init(start: 20, end: 20, startOffset: 0, endOffset: 3)
            timed("B New Leaf After, its box open \(round)") { model.newLeafAfterSelection() }
            XCTAssertNotNil(model.drawing)
            timed("B the page read again beside it \(round)") { _ = model.pageWritingBlocks() }
            let leaf = try XCTUnwrap(model.drawing?.leafUID.flatMap(actions.leaf)), page = try XCTUnwrap(model.drawing?.pageUID)

            // E. Three pauses in that box, the Bible beside it.
            for pause in 1...3 {
                let strokes = (1...pause).map { DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[40, Double($0) * 50, 0.5], [300, Double($0) * 50, 0.5]]) }
                _ = try timed("E a pause's save \(round).\(pause)") {
                    try actions.writeLeaf(leaf, page: page, baseline: actions.leafElements(leaf, page: page), drawing: DrawingData(height: 1000, paper: "plain", strokes: strokes))
                }
                model.scrollWritten(ink: false, leaf: true)
                timed("E the page's blocks after it \(round).\(pause)") { _ = model.pageWritingBlocks() }
            }
            model.drawing = nil; model.settleScrollWriting()
        }

        // The answers the page and the leaves give over the whole study, from nothing kept.
        dropped()
        timed("L the study-wide reading from nothing") { _ = actions.acceptedLeafRuleSources() }
        timed("L Today's prayers after it") { model.loadPrayerPresentation(at: .now) }
        answer("reading", actions.acceptedLeafReading().pieces.map(\.uid).sorted())
        var leaves: [String] = []
        for place in chapters {
            let part = place.split(separator: "|")
            guard let n = Int(part.last ?? "") else { continue }
            leaves += model.leafBlocks(book: String(part[0]), chapter: n).map { "\($0.uid)|\($0.drawing.count)|\($0.height)" }.filter { !$0.contains("|\(0)|") }
        }
        // The probe's own leaves have uids of this run.
        answer("leaf pages", leaves.filter { line in !line.isEmpty }.map { $0.split(separator: "|").dropFirst().joined(separator: "|") }.sorted())
    }
}
