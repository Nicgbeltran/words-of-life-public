import SwiftData
import XCTest

/// No drawing box before the first frame (lane w1-launch-sermon, S15; Model/LaunchBox.swift). On his iPad the box at
/// launch cost 1.0–5.5 s and held the first frame. A page recovered from a crash is decided at launch and shown at the
/// hold's end; a sermon's tab restored in front opens after the reading's steps, or at once on a tap; and a recovered
/// page another box would have written over is set aside in a file, byte for byte.
@MainActor final class LaunchBoxTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!
    let ink = DrawingData(width: 1000, height: 700, paper: "lined",
                          strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [200, 40, 0.6]]),
                                    .init(tool: "pen", color: "red", size: 6, points: [[300, 320, 0.5], [420, 360, 0.7]])])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "wol-launch-box-" + UUID().uuidString)
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-launch-box-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    /// A saved note with a page begun in it and never finished: the checkpoint the next launch finds.
    private func unfinishedPage() throws -> AppModel.Editing {
        let first = makeModel()
        XCTAssertTrue(first.newNote(on: try StudyActions.anchor(in: XCTUnwrap(first.chapter), start: 1, end: 1)))
        first.editorText = "Words first"
        first.save()
        let editor = try XCTUnwrap(first.editing)
        try DrawingCheckpoint(editing: editor, replacing: nil, drawing: ink, savedAt: .now).write(in: folder)
        return editor
    }

    private func bounds(_ data: DrawingData?) -> [[Double]] {
        (data?.strokes ?? []).map { stroke in
            let xs = stroke.points.map { $0[0] }, ys = stroke.points.map { $0[1] }
            return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0, stroke.size]
        }
    }

    // MARK: A recovered page

    func testARecoveredPageShowsNoBoxWhileTheLaunchIsHeld() async throws {
        let editor = try unfinishedPage()
        let launch = makeModel()
        launch.holdLaunch(folder: folder)
        launch.recoverUnsavedNote()
        launch.recoverDrawing(folder: folder)
        XCTAssertNil(launch.drawing, "no box before the first frame")
        XCTAssertEqual(launch.editing?.noteUID, editor.noteUID, "its note is opened at launch, as before")
        XCTAssertEqual(launch.message, AppModel.reopenedPageMessage)
        XCTAssertNotNil(DrawingCheckpoint.read(in: folder), "the checkpoint is untouched while it waits")

        await launch.finishLaunchHold()
        let request = try XCTUnwrap(launch.drawing, "the hold's end shows it")
        XCTAssertEqual(request.initial, ink)
        XCTAssertTrue(request.hasUnsavedRecovery, "Cancel still asks before letting it go")
        XCTAssertEqual(request.recovery?.slot, launch.slot)
        await launch.launchFollowUp?.value
    }

    func testTheRecoveredBoxOpensOnItsPageWithItsStrokes() async throws {
        _ = try unfinishedPage()
        let launch = makeModel()
        launch.holdLaunch(folder: folder)
        launch.recoverUnsavedNote()
        launch.recoverDrawing(folder: folder)
        await launch.finishLaunchHold()
        let request = try XCTUnwrap(launch.drawing)
        XCTAssertEqual(bounds(request.initial), bounds(ink), "each stroke where it was drawn, its width as drawn")
        XCTAssertEqual(request.initial?.width, ink.width)
        XCTAssertEqual(request.initial?.height, ink.height)
        XCTAssertTrue(launch.finishDrawing(ink), launch.problem ?? "")
        XCTAssertTrue(launch.editing?.body.contains("drawing:") ?? false, "Done keeps it in its note")
        await launch.launchFollowUp?.value
    }

    /// While it waits, the recovered page is the box (review, 2026-11-28): every way another box or note could take its
    /// place in that moment (a Claude op during the hold, a tap between the first frame and the handover) is refused,
    /// as it is while a box is open, and the hold's end shows the page with its strokes. Nothing goes to a file.
    func testWhileARecoveredPageWaitsNoOtherBoxOrNoteTakesItsPlace() async throws {
        let editor = try unfinishedPage()
        let launch = makeModel()
        let sermon = try launch.actions.startSermon(title: "Held by God", heldOn: launch.today)
        launch.holdLaunch(folder: folder)
        launch.recoverUnsavedNote()
        launch.recoverDrawing(folder: folder)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(launch.chapter), start: 2, end: 2)
        XCTAssertTrue(launch.recoveredPageWaits(saying: false))
        XCTAssertFalse(launch.canReplaceEditor(), "the editor stays the page's note")
        XCTAssertFalse(launch.newNote(on: anchor))
        launch.drawInNote()
        launch.handwrite()
        launch.editDrawing(UUID().uuidString.lowercased())
        launch.openSermonBox(sermon)
        XCTAssertNil(launch.startNewSermon(), "no sermon made whose box couldn't open")
        launch.editorText = "Words first, and more"
        XCTAssertFalse(launch.autosaveNote(), "not autosaved, as while the box is open")
        XCTAssertNil(launch.drawing, "no other box opened")
        XCTAssertEqual(launch.editing?.noteUID, editor.noteUID)
        XCTAssertEqual(launch.problem, AppModel.recoveredPageWaitsProblem, "and it says why")
        XCTAssertNotNil(DrawingCheckpoint.read(in: folder), "the checkpoint untouched")
        await launch.finishLaunchHold()
        let request = try XCTUnwrap(launch.drawing, "the hold's end shows the recovered page")
        XCTAssertTrue(request.hasUnsavedRecovery)
        XCTAssertEqual(bounds(request.initial), bounds(ink), "each stroke where it was drawn")
        let loose = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("DrawingInProgress-") }
        XCTAssertTrue(loose.isEmpty, "nothing set aside in a loose file")
        XCTAssertFalse(launch.recoveredPageWaits(saying: false))
        await launch.launchFollowUp?.value
    }

    /// The last resort only: a box set past every opener's guard (no path in the app does) still never writes over the
    /// waiting page's checkpoint.
    func testABoxSetPastEveryOpenerStillSetsTheWaitingPageAsideByteForByte() async throws {
        _ = try unfinishedPage()
        let bytes = try Data(contentsOf: DrawingCheckpoint.url(in: folder))
        let launch = makeModel()
        launch.holdLaunch(folder: folder)
        launch.recoverUnsavedNote()
        launch.recoverDrawing(folder: folder)
        launch.drawing = AppModel.DrawingRequest()
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("DrawingInProgress-") }
        XCTAssertEqual(kept.count, 1, "kept in a file of its own")
        XCTAssertEqual(try Data(contentsOf: folder.appending(path: kept[0])), bytes, "byte for byte")
        XCTAssertNil(DrawingCheckpoint.read(in: folder), "the new box's checkpoint can't write over it")
        XCTAssertEqual(launch.message, AppModel.keptPageMessage(folder.appending(path: kept[0])))
        XCTAssertFalse(launch.message?.contains("inserted") ?? true)
        // The hold's end shows nothing over the box he opened.
        let mine = try XCTUnwrap(launch.drawing?.id)
        await launch.finishLaunchHold()
        XCTAssertEqual(launch.drawing?.id, mine)
        await launch.launchFollowUp?.value
    }

    func testOutsideALaunchARecoveredPageOpensAtOnceAsBefore() throws {
        _ = try unfinishedPage()
        let model = makeModel()
        model.recoverUnsavedNote()
        model.recoverDrawing(folder: folder)
        XCTAssertEqual(model.drawing?.initial, ink)
    }

    // MARK: A sermon's tab restored in front

    #if os(macOS)
    /// A sermon written in and its tab restored, its box closed: the launch's state.
    private func restoredSermonTab(_ model: AppModel) throws -> SermonSession {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(DrawingData(height: 3000, paper: "plain", strokes: ink.strokes), close: true), model.problem ?? "")
        XCTAssertNil(model.drawing)
        model.openPage(.sermonScroll(sermon.uid))
        XCTAssertTrue(model.tiles.fronts.contains(TabPage.sermonScroll(sermon.uid).id))
        return sermon
    }

    func testARestoredSermonTabOpensAfterTheStepsOnThePageLastWritten() async throws {
        let launch = makeModel()
        let sermon = try restoredSermonTab(launch)
        launch.holdLaunch(folder: folder)
        launch.openSermonTabWhenFree(sermon.uid)  // the tab's own ask, in the window's first build
        XCTAssertNil(launch.drawing, "no box in the first build")
        XCTAssertTrue(launch.sermonTabWaitsForLaunch(sermon.uid), "Opening the page…")
        await launch.finishLaunchHold()
        XCTAssertNil(launch.drawing, "not at the hold's end either: after the reading's steps")
        await launch.launchFollowUp?.value
        XCTAssertEqual(launch.drawing?.sermonUID, sermon.uid)
        XCTAssertEqual(launch.drawing?.pageUID, launch.actions.sermonLastWritten(sermon)?.page, "on the page last written")
        XCTAssertEqual(launch.drawing?.initial?.strokes.count, ink.strokes.count)
        XCTAssertFalse(launch.sermonTabWaitsForLaunch(sermon.uid))
    }

    func testATapOnTheWaitingPageOpensAtOnce() async throws {
        let launch = makeModel()
        let sermon = try restoredSermonTab(launch)
        launch.holdLaunch(folder: folder)
        launch.openSermonTabWhenFree(sermon.uid)
        XCTAssertNil(launch.drawing)
        launch.openSermonTabWhenFree(sermon.uid, now: true)
        XCTAssertEqual(launch.drawing?.sermonUID, sermon.uid, "his tap never waits")
        await launch.finishLaunchHold()
        await launch.launchFollowUp?.value
        XCTAssertEqual(launch.drawing?.sermonUID, sermon.uid, "and nothing opens twice")
    }

    func testOutsideALaunchTheTabOpensItsBoxAsBefore() throws {
        let model = makeModel()
        let sermon = try restoredSermonTab(model)
        model.openSermonTabWhenFree(sermon.uid)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid)
    }
    #endif
}
