import SwiftData
import XCTest

/// Launch and chapter-open baselines for the Mac (docs/verification.md › "The release gate").
///
/// The work the Mac app does on the main actor before its first window shows (open the study and
/// the library on disk, build the app model, load and lay out the first chapter) and when a chapter
/// is opened (load it and lay it out), timed with XCTest's clock metric on a synthetic study: an
/// invented book, sized like the Bible's chapters, and no Scripture. It runs the same calls as
/// `ResponsivenessAuditTests.testMainActorWorkOnCopiedStudy`, without needing a private copy.
///
/// Opt-in, so an ordinary suite run on a busy Mac doesn't fail on timing: `TEST_RUNNER_WOL_BASELINES=1`,
/// or the release gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`. A result fails when it is clearly worse
/// than the recorded baseline: its median over `factor` times the baseline and at least `slack` more.
/// `TEST_RUNNER_WOL_BASELINE_RECORD=1` prints the medians without judging them, for recording new ones.
@MainActor
final class PerformanceBaselineTests: XCTestCase {
    /// Medians in milliseconds (the middle of three runs' medians), Debug test build as the suite
    /// builds it, recorded 2026-10-15 on the M5 Pro (Mac17,8), load average 20–60.
    static let launchBaseline = 229.0
    static let chapterBaseline = 1.0
    static let largeChapterBaseline = 3.2
    static let factor = 2.0
    static let slack = 10.0

    private var folder: URL!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_BASELINES"] == "1" || env["WOL_RELEASE_GATE"] == "1" else {
            throw XCTSkip("Timing baselines are opt-in: set TEST_RUNNER_WOL_BASELINES=1 (the release gate does)")
        }
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-baseline-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The library on disk, as the app finds it at launch: one invented book of 50 chapters of
        // 30 verses, and a 176-verse chapter (Psalm 119's size) as chapter 51.
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        for chapter in 1...51 {
            let parsed = try XCTUnwrap(ScriptureParser.parse(Self.source(chapter: chapter, verses: chapter == 51 ? 176 : 30)))
            _ = try library.add(parsed)
        }
        _ = try study()
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        super.tearDown()
    }

    /// The study on disk, sync off, as `Store.makeContainer` opens it.
    private func study() throws -> ModelContainer {
        let configuration = ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(StudySchema.models), configurations: configuration)
    }

    private func model(_ container: ModelContainer) throws -> AppModel {
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        return AppModel(library: library, context: container.mainContext, defaults: Self.scratchDefaults, keepsArchive: false)
    }

    private static let scratchDefaults = UserDefaults(suiteName: "\(AppIdentity.bundleID).baseline-tests")!

    private static var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 7
        return options
    }

    func testLaunchWork() throws {
        var samples: [Double] = []
        // Kept until the test ends, so tearing one down isn't timed as the next one's launch.
        var opened: [(ModelContainer, AppModel)] = []
        measure(metrics: [XCTClockMetric()], options: Self.options) {
            let began = ProcessInfo.processInfo.systemUptime
            do {
                let container = try study()
                let model = try model(container)
                guard let chapter = model.chapter else { return XCTFail("no first chapter") }
                _ = model.layout(chapter, dark: false)
                samples.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
                opened.append((container, model))
            } catch {
                XCTFail("launch work: \(error)")
            }
        }
        Self.judge("Mac launch work", samples, baseline: Self.launchBaseline)
    }

    func testChapterOpen() throws {
        let container = try study() // kept: a context outlived by its container traps in SwiftData
        let model = try model(container)
        var samples: [Double] = []
        var next = 2
        measure(metrics: [XCTClockMetric()], options: Self.options) {
            // A chapter not opened before, as when reading on: its layout isn't cached yet.
            let began = ProcessInfo.processInfo.systemUptime
            model.location = .init(book: "Example", chapter: next)
            if let chapter = model.chapter { _ = model.layout(chapter, dark: false) } else { XCTFail("no chapter \(next)") }
            samples.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
            next += 1
        }
        Self.judge("Mac chapter open (30 verses)", samples, baseline: Self.chapterBaseline)
        withExtendedLifetime(container) {}
    }

    func testLargeChapterOpen() throws {
        var samples: [Double] = []
        var opened: [(ModelContainer, AppModel)] = []
        measure(metrics: [XCTClockMetric()], options: Self.options) {
            // A new model each time, so the 176-verse chapter's layout is never cached.
            guard let container = try? study(), let model = try? model(container) else { return XCTFail("model") }
            opened.append((container, model))
            let began = ProcessInfo.processInfo.systemUptime
            model.location = .init(book: "Example", chapter: 51)
            if let chapter = model.chapter { _ = model.layout(chapter, dark: false) } else { XCTFail("no chapter 51") }
            samples.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
        }
        Self.judge("Mac chapter open (176 verses)", samples, baseline: Self.largeChapterBaseline)
    }

    /// Fails when the median is clearly worse than the baseline; prints every sample either way.
    static func judge(_ name: String, _ samples: [Double], baseline: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard !samples.isEmpty else { return XCTFail("\(name): no samples", file: file, line: line) }
        let median = samples.sorted()[samples.count / 2]
        let limit = max(baseline * factor, baseline + slack)
        let shown = samples.map { String(format: "%.1f", $0) }.joined(separator: ", ")
        print("BASELINE \(name): median \(String(format: "%.1f", median)) ms; samples \(shown); baseline \(baseline) ms, limit \(String(format: "%.1f", limit)) ms")
        if ProcessInfo.processInfo.environment["WOL_BASELINE_RECORD"] == "1" { return }
        XCTAssertGreaterThan(baseline, 0, "\(name): no baseline recorded yet", file: file, line: line)
        XCTAssertLessThanOrEqual(median, limit, "\(name) is clearly worse than its baseline: median \(String(format: "%.1f", median)) ms against \(baseline) ms (limit \(String(format: "%.1f", limit)) ms)", file: file, line: line)
    }

    /// An invented chapter in the vault's format (front matter, a heading, one line per verse):
    /// made-up words of about the length of a verse, never Scripture.
    static func source(chapter: Int, verses: Int) -> Data {
        let words = ["amber", "river", "stone", "lantern", "meadow", "harvest", "quiet", "window", "garden", "bridge",
                     "morning", "copper", "willow", "candle", "orchard", "valley", "letter", "harbor", "thread", "summer"]
        var lines = ["---", "book: \"Example\"", "chapter: \(chapter)", "testament: OT", "book_order: 1",
                     "verses: \(verses)", "translation: NASB95", "type: scripture", "---", "# Example \(chapter)"]
        for verse in 1...verses {
            let text = (0..<(18 + verse % 11)).map { words[($0 * 7 + verse + chapter) % words.count] }.joined(separator: " ")
            lines.append("Example \(chapter):\(verse) — \(text.prefix(1).uppercased() + text.dropFirst()). ^v\(verse)")
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}
