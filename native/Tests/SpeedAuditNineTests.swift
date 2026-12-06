import SwiftData
import XCTest

/// Lane speed-audit-9 (2026-11-08): Today's question lists prepare the leaves their handwritten questions
/// are on one leaf a step before the scan (`questionsKeptPaced`), the same list as the scan at once.
@MainActor final class SpeedAuditNineTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-9-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }

    func testThePacedQuestionsAreTheScanAndPrepareEachLeafOnce() async throws {
        _ = try actions.newNote(try anchor(), body: "? Why does Paul say this")
        let leaf = WritingLeaf(uid: "speed-9-leaf", anchor: try anchor(4))
        context.insert(leaf)
        let flag = QuestionFlag(); flag.leafUID = leaf.uid; flag.pageUID = "page"; flag.kind = "ink"
        context.insert(flag)
        try context.save()
        let prepared = count("questionLeavesPrepared")
        let pacedRead = await model.questionsKeptPaced()
        let paced = try XCTUnwrap(pacedRead)
        XCTAssertEqual(count("questionLeavesPrepared"), prepared + 1, "the one flagged leaf, prepared")
        XCTAssertEqual(paced.map(\.id), actions.allQuestions().map(\.id), "the same list as the scan at once")
        let againRead = await model.questionsKeptPaced()
        let again = try XCTUnwrap(againRead)
        XCTAssertEqual(again.map(\.id), paced.map(\.id))
        XCTAssertEqual(count("questionLeavesPrepared"), prepared + 1, "kept: nothing prepared again")
        let actionsListRead = await model.questionsKeptPaced(purpose: .action)
        let actionsList = try XCTUnwrap(actionsListRead)
        XCTAssertEqual(actionsList.map(\.id), actions.allActions().map(\.id))
    }

    /// A cancelled run (a newer one, the page gone) never scans in one block: nil, and no scan made.
    func testACancelledRunDoesntScan() async throws {
        let leaf = WritingLeaf(uid: "speed-9-cancel", anchor: try anchor(4))
        context.insert(leaf)
        let flag = QuestionFlag(); flag.leafUID = leaf.uid; flag.pageUID = "page"; flag.kind = "ink"
        context.insert(flag)
        try context.save()
        let scanned = count("questionsScanned")
        let run = Task { @MainActor in await self.model.questionsKeptPaced() }
        run.cancel()
        let result = await run.value
        XCTAssertNil(result)
        XCTAssertEqual(count("questionsScanned"), scanned, "no scan in one block")
    }
}

/// On a private copy of his study (WOL_RESPONSIVENESS_AUDIT=1, WOL_STORE_DIR under .local): each leaf's
/// pages built from a cold cache, timed, for how big a step of a pass over them would be.
@MainActor final class SpeedAuditNineStudyCopy: XCTestCase {
    func testEachLeafsPagesOnCopiedStudy() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_RESPONSIVENESS_AUDIT"] == "1", let path = env["WOL_STORE_DIR"], path.contains("/.local/") else {
            throw XCTSkip("Use WOL_RESPONSIVENESS_AUDIT=1 with a private .local WOL_STORE_DIR fixture")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let container = try ModelContainer(for: Schema(StudySchema.models),
                                           configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let actions = StudyActions(context: container.mainContext)
        LeafMigrationCache.of(container.mainContext).dropForTests()
        let leaves = WritingLeaves.resolved(actions.fetch(WritingLeaf.self)).filter { $0.removedAt == nil }
        var times: [(String, Double, Int)] = []
        let t0 = Date()
        // The first leaf also pays the shared reads (the accepted reading, the index): timed apart.
        let t = Date(); _ = actions.acceptedLeafReading(); let shared = Date().timeIntervalSince(t)
        for leaf in leaves {
            let s = Date()
            let pages = actions.leafPages(leaf)
            times.append((String(leaf.uid.prefix(8)), Date().timeIntervalSince(s), pages.count))
        }
        let total = Date().timeIntervalSince(t0)
        let sorted = times.sorted { $0.1 > $1.1 }
        print(String(format: "LEAVES %d leaves, shared reading %.3f s, all %.3f s", leaves.count, shared, total))
        for (uid, time, pages) in sorted.prefix(8) { print(String(format: "LEAF %@ %.3f s, %d pages", uid, time, pages)) }
        print(String(format: "LEAF median %.4f s", sorted[sorted.count / 2].1))
    }
}
