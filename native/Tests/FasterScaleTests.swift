import XCTest

/// The dropdowns beside a journal day's FASTER stages (lane journal, `FasterScale`): what the file gives, and
/// which printed stages on the page get a dropdown and where. The behaviours here are made up: the real lists
/// are a published work's and stay out of Git.
final class FasterScaleTests: XCTestCase {
    private func folder(_ json: String?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "faster-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        if let json { try Data(json.utf8).write(to: folder.appending(path: FasterScale.fileName)) }
        return folder
    }

    private let stages = [FasterScale.Stage(name: "Restoration", behaviours: ["one", "two", "three"]),
                          FasterScale.Stage(name: "anxiety (a) ", behaviours: ["four", "five"])]

    func testTheFilesStagesAreReadAndAStageWithNoBehavioursIsLeftOut() throws {
        let here = try folder(#"{"stages":[{"name":"Restoration","behaviours":["one","two"]},{"name":"Anxiety (A)","behaviours":[]}]}"#)
        XCTAssertEqual(FasterScale.read(here), [FasterScale.Stage(name: "Restoration", behaviours: ["one", "two"])])
    }

    func testNoFileOrOneThatCantBeReadGivesNoStages() throws {
        XCTAssertEqual(FasterScale.read(try folder(nil)), [])
        XCTAssertEqual(FasterScale.read(try folder("not json")), [])
        XCTAssertEqual(FasterScale.read(try folder(#"{"stages":"none"}"#)), [])
    }

    func testAPrintedStageWithBehavioursGetsADropdownAfterItsWords() {
        let printed = JournalDays.fasterBoxes()
        let placed = FasterScale.placed(printed, stages: stages)
        XCTAssertEqual(placed.map(\.name), ["Restoration", "Anxiety (A)"], "only the stages the file names, in the page's order")
        XCTAssertEqual(placed.map(\.id), [0, 2])
        XCTAssertEqual(placed.map(\.behaviours), [["one", "two", "three"], ["four", "five"]])
        let box = printed.first { $0.text == "Restoration" }!
        let frame = DrawingTexts.bounds(box)
        XCTAssertEqual(placed[0].middle, frame.midY, accuracy: 0.01)
        XCTAssertGreaterThan(placed[0].wordsEnd, frame.minX + 60, "after the words")
        XCTAssertLessThan(placed[0].wordsEnd, frame.maxX, "the box is wider than its words: the dropdown stands beside the words")
    }

    func testADropdownFollowsAStageTheLassoMoved() {
        var printed = JournalDays.fasterBoxes()
        let at = printed.firstIndex { $0.text == "Restoration" }!
        let before = FasterScale.placed(printed, stages: stages)[0]
        printed[at].x += 300
        printed[at].y += 1_200
        let after = FasterScale.placed(printed, stages: stages)[0]
        XCTAssertEqual(after.wordsEnd, before.wordsEnd + 300, accuracy: 0.01)
        XCTAssertEqual(after.middle, before.middle + 1_200, accuracy: 0.01)
    }

    /// The iPad's button lets touches through for Apple Pencil; the canvas asks whose button a finger's tap is on.
    func testAFingersTapIsOnAStagesButtonWithAFingersRoomRoundIt() {
        let placed = FasterScale.placed(JournalDays.fasterBoxes(), stages: stages)
        // Half a point a unit: the button, 46 by 22 points, is 92 by 44 units.
        let frame = FasterScale.button(placed[0], perUnit: 0.5)
        XCTAssertEqual(frame.minX, placed[0].wordsEnd + FasterScale.gap, accuracy: 0.01)
        XCTAssertEqual(frame.midY, placed[0].middle, accuracy: 0.01)
        XCTAssertEqual(frame.width, 92, accuracy: 0.01)
        XCTAssertEqual(frame.height, 44, accuracy: 0.01)
        func hit(_ x: Double, _ y: Double) -> Int? { FasterScale.hit(placed, at: CGPoint(x: x, y: y), perUnit: 0.5) }
        XCTAssertEqual(hit(frame.midX, frame.midY), 0)
        XCTAssertEqual(hit(frame.minX - 20, frame.midY), 0, "10 points to its left: within a finger's room")
        XCTAssertEqual(hit(frame.midX, frame.maxY + 20), 0, "10 points under it")
        XCTAssertNil(hit(frame.minX - 30, frame.midY), "15 points to its left is the stage's words")
        XCTAssertNil(hit(frame.maxX + 30, frame.midY), "where he writes beside the stage")
        XCTAssertNil(hit(frame.midX, frame.maxY + 30))
        let second = FasterScale.button(placed[1], perUnit: 0.5)
        XCTAssertEqual(hit(second.midX, second.midY), 2, "the stage's place among the seven")
        // Zoomed in, the button is no bigger on screen, so smaller on the page.
        XCTAssertEqual(FasterScale.button(placed[0], perUnit: 2).width, 23, accuracy: 0.01)
        XCTAssertNil(FasterScale.hit([], at: CGPoint(x: frame.midX, y: frame.midY), perUnit: 0.5))
    }

    func testOnlyAPrintedStageGetsOne() {
        var printed = JournalDays.fasterBoxes()
        let at = printed.firstIndex { $0.text == "Restoration" }!
        // His own word in his own style is not the printed line.
        var own = printed[at]
        own.bold = false
        XCTAssertEqual(FasterScale.placed([own], stages: stages), [])
        // A stage he typed over, or took off the page, has none.
        printed[at].text = "Restoration, mostly"
        XCTAssertEqual(FasterScale.placed(printed, stages: stages).map(\.name), ["Anxiety (A)"])
        printed.removeAll { $0.text == "Anxiety (A)" }
        XCTAssertEqual(FasterScale.placed(printed, stages: stages), [])
        // Of two that read the same (one copied), the first.
        let stage = JournalDays.fasterBoxes()[1]
        var copy = stage
        copy.y += 500
        XCTAssertEqual(FasterScale.placed([stage, copy], stages: stages).map(\.middle), [DrawingTexts.bounds(stage).midY])
    }

    func testNoStagesNoDropdownsAndTheSwordHeadingsNeverHaveOne() {
        XCTAssertEqual(FasterScale.placed(JournalDays.fasterBoxes(), stages: []), [])
        let named = JournalDays.headings.map { FasterScale.Stage(name: $0, behaviours: ["x"]) }
        XCTAssertEqual(FasterScale.placed(JournalDays.swordBoxes() + JournalDays.fasterBoxes(), stages: named), [])
    }

    /// The Mac's dropdowns wait for the box to say its page is a journal day's, which it does after the
    /// page's first drawing: unobserved, they never showed (seen in the Mac's picture, 2026-12-05).
    @MainActor func testTheBoxSayingItsPageIsAJournalDaysIsObserved() {
        let controller = DrawingController()
        var told = 0
        withObservationTracking { _ = controller.journalPage } onChange: { told += 1 }
        controller.journalPage = true
        XCTAssertEqual(told, 1)
        // And the open stage, which the iPad's canvas sets from a finger's tap.
        withObservationTracking { _ = controller.fasterOpen } onChange: { told += 1 }
        controller.fasterOpen = 2
        XCTAssertEqual(told, 2)
    }

    /// A device without the file is as ready as one with it, and the Mac sends it with the reference files.
    func testTheFileIsSentAndItsAbsenceIsNotAMissingLibrary() {
        XCTAssertTrue(ReferenceSync.files.contains(FasterScale.fileName))
        XCTAssertTrue(LibraryFiles.optional.contains(FasterScale.fileName))
    }
}
