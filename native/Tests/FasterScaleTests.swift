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
        let here = try folder(#"{"stages":[{"name":"Restoration","behaviours":["one",""," ","two"]},{"name":"Anxiety (A)","behaviours":[]},{"name":"Ticked Off (T)","behaviours":[" "]}]}"#)
        XCTAssertEqual(FasterScale.read(here), [FasterScale.Stage(name: "Restoration", behaviours: ["one", "two"])], "a behaviour with no words is none")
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

    // MARK: Tap to add (the author, 2026-12-05: "build it as drawn, tap to add")

    private var restoration: FasterScale.Placed { FasterScale.placed(JournalDays.fasterBoxes(), stages: stages)[0] }
    private let pageWidth = Double(JournalDays.width)

    private func added(_ words: String, under stage: FasterScale.Placed? = nil, texts: [DrawingData.Text], ink: [CGRect] = []) -> DrawingData.Text? {
        FasterScale.added(words, under: stage ?? restoration, texts: texts, ink: ink, pageWidth: pageWidth)
    }

    func testATappedBehaviourGoesUnderItsStageAsAPlainBoxOfHis() throws {
        let printed = JournalDays.fasterBoxes()
        let stage = printed.first { $0.text == "Restoration" }!, next = printed.first { $0.text == "Forgetting Priorities (F)" }!
        let box = try XCTUnwrap(added("made-up one", texts: printed))
        XCTAssertEqual(box.text, "made-up one")
        XCTAssertFalse(box.bold, "a printed line is bold; this is his")
        XCTAssertEqual(box.size, FasterScale.addedSize)
        XCTAssertLessThan(box.size, stage.size)
        XCTAssertFalse(JournalDays.isPrinted(box))
        XCTAssertEqual(box.x, stage.x, accuracy: 0.11, "its words begin where the stage's do")
        let frame = DrawingTexts.bounds(box)
        XCTAssertGreaterThanOrEqual(frame.minY, DrawingTexts.bounds(stage).maxY, "under the stage's line")
        XCTAssertLessThan(frame.maxY, DrawingTexts.bounds(next).minY, "in the stage's own room")
        XCTAssertEqual(DrawingTexts.lines(box).count, 1, "as wide as its words: one line")
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: [], texts: printed + [box])),
                         "a page the format takes")
        // The page's stages and their dropdowns are as they were.
        XCTAssertEqual(FasterScale.placed(printed + [box], stages: stages), FasterScale.placed(printed, stages: stages))
    }

    /// The list ticks what is under its own stage: his template has a behaviour in two stages.
    func testAListTicksOnlyWhatIsUnderItsOwnStage() throws {
        let printed = JournalDays.fasterBoxes()
        let placed = FasterScale.placed(printed, stages: stages)
        let (restoration, anxiety) = (placed[0], placed[1])
        XCTAssertEqual(FasterScale.ticked(printed, under: restoration), [], "the printed lines are not his words")
        let box = try XCTUnwrap(added("made-up one", texts: printed))
        XCTAssertEqual(FasterScale.ticked(printed + [box], under: restoration), ["made-up one"])
        XCTAssertTrue(FasterScale.ticked(printed + [box], under: restoration).contains(FasterScale.key(" Made-Up One ")))
        XCTAssertEqual(FasterScale.ticked(printed + [box], under: anxiety), [], "the same words under another stage are that stage's")
        // The same behaviour under the other stage too: each list ticks its own.
        let other = try XCTUnwrap(added("made-up one", under: anxiety, texts: printed + [box]))
        XCTAssertEqual(FasterScale.ticked(printed + [box, other], under: anxiety), ["made-up one"])
        // The stage's own line beyond its dropdown is its room too; a box the lasso carried off is not ticked.
        var beside = box
        beside.y = printed.first { $0.text == "Restoration" }!.y + 4
        XCTAssertEqual(FasterScale.ticked(printed + [beside], under: restoration), ["made-up one"])
        var carried = box
        carried.y += 1_900
        XCTAssertEqual(FasterScale.ticked(printed + [carried], under: restoration), [])
    }

    func testRowsFillWhatUsuallyShowsThenThePagesWidthAndNeverLieOverAnything() {
        let printed = JournalDays.fasterBoxes()
        let next = printed.first { $0.text == "Forgetting Priorities (F)" }!
        var page = printed, refused = 0
        // Far more than a stage's longest list (28), each a few words long: more than the stage's room holds.
        for i in 0..<90 {
            if let box = added("a made-up behaviour \(i)", texts: page) { page.append(box) } else { refused += 1 }
        }
        let boxes = Array(page.dropFirst(printed.count)), frames = boxes.map { DrawingTexts.bounds($0) }
        XCTAssertGreaterThanOrEqual(boxes.count, 28, "a stage's longest list fits in its own room")
        XCTAssertGreaterThan(refused, 0, "a full room takes no more: nothing lands on another or in another stage's room")
        XCTAssertEqual(boxes[0].y, boxes[1].y, "the second is on the first's row")
        XCTAssertGreaterThanOrEqual(frames[1].minX, frames[0].maxX + FasterScale.addedGap - 0.2, "after it, a gap between")
        // What shows without scrolling is filled first: every row under the stage, then its own line, before any runs on.
        let near = DrawingFormat.width - FasterScale.rowMargin
        let firstFar = frames.firstIndex { $0.maxX > near + 0.2 } ?? frames.count
        XCTAssertGreaterThan(firstFar, 8, "the rows ran on to the right before the ones in view were full")
        XCTAssertLessThan(firstFar, frames.count, "the page's width past what shows was never used")
        XCTAssertEqual(Set(boxes.prefix(firstFar).map(\.y)).count, FasterScale.rows + 1, "four rows under the stage and its own line")
        for (i, a) in frames.enumerated() {
            XCTAssertLessThanOrEqual(a.maxX, pageWidth - FasterScale.rowMargin + 0.2, "\(i) runs past the page's margin")
            XCTAssertLessThan(a.maxY, DrawingTexts.bounds(next).minY, "\(i) is in the next stage's room")
            for (j, b) in frames.enumerated() where j > i {
                XCTAssertFalse(a.insetBy(dx: 0.5, dy: 0.5).intersects(b), "\(i) and \(j) lie over each other")
            }
            for line in printed { XCTAssertFalse(a.insetBy(dx: 0.5, dy: 0.5).intersects(DrawingTexts.bounds(line)), "\(i) lies over “\(line.text)”") }
        }
        // Beside the stage's words, it leaves the dropdown's button its room.
        let beside = frames.filter { $0.midY < restoration.bottom }
        XCTAssertFalse(beside.isEmpty)
        for a in beside { XCTAssertGreaterThanOrEqual(a.minX, restoration.wordsEnd + 100) }
    }

    func testItKeepsClearOfWhatHeWroteThereAndNeverLandsOnIt() throws {
        let printed = JournalDays.fasterBoxes()
        let free = try XCTUnwrap(added("made-up one", texts: printed))
        // His handwriting under the stage's first words: the box goes after it, on the same row.
        let hand = CGRect(x: free.x - 10, y: free.y - 6, width: 320, height: 30)
        let beside = try XCTUnwrap(added("made-up one", texts: printed, ink: [hand]))
        XCTAssertEqual(beside.y, free.y)
        XCTAssertGreaterThanOrEqual(DrawingTexts.bounds(beside).minX, hand.maxX + FasterScale.addedGap - 0.2)
        // Ink across the whole first row: the second row.
        let line = CGRect(x: 0, y: free.y, width: pageWidth, height: 10)
        let under = try XCTUnwrap(added("made-up one", texts: printed, ink: [line]))
        XCTAssertEqual(under.x, free.x)
        XCTAssertGreaterThan(under.y, free.y)
        // Ink over what shows of the room: on, to its right, on the first row.
        let shown = CGRect(x: 0, y: restoration.bottom - 40, width: DrawingFormat.width, height: JournalDays.stageRoom)
        let right = try XCTUnwrap(added("made-up one", texts: printed, ink: [shown]))
        XCTAssertEqual(right.y, free.y)
        XCTAssertGreaterThan(DrawingTexts.bounds(right).minX, shown.maxX)
        // The stage's whole room written over: nothing is added, on his writing or in another stage's room.
        let all = CGRect(x: 0, y: restoration.bottom - 40, width: pageWidth, height: JournalDays.stageRoom)
        XCTAssertNil(added("made-up one", texts: printed, ink: [all]))
        // Ink elsewhere on the page is not in its way.
        let far = CGRect(x: 0, y: restoration.bottom + 2_000, width: pageWidth, height: 400)
        XCTAssertEqual(added("made-up one", texts: printed, ink: [far]), free)
    }

    /// The data-safety review's finding: whatever the file holds and wherever the lasso left the stage, the
    /// page with the box on it is one the format takes (a refused box stops every later save of the page).
    func testWhatIsAddedIsAlwaysOnThePageAndThePageOneTheFormatTakes() throws {
        var printed = JournalDays.fasterBoxes()
        func check(_ box: DrawingData.Text, _ what: String, height: Int = JournalDays.height) {
            let frame = DrawingTexts.bounds(box)
            XCTAssertGreaterThanOrEqual(frame.minX, 0, what)
            XCTAssertLessThanOrEqual(frame.maxX, pageWidth, what)
            XCTAssertEqual(DrawingTexts.lines(box).count, 1, what)
            XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(width: JournalDays.width, height: height, paper: "plain", strokes: [], texts: printed + [box])), what)
        }
        // A behaviour far longer than any of his (the longest is 80 characters).
        let long = String(repeating: "made-up words ", count: 10).trimmingCharacters(in: .whitespaces)
        check(try XCTUnwrap(added(long, texts: printed)), "139 characters")
        // One no row holds, empty words, and blank ones: nothing.
        XCTAssertNil(added(String(repeating: "made-up words ", count: 40), texts: printed))
        XCTAssertNil(added("", texts: printed))
        XCTAssertNil(added(" \n ", texts: printed))
        // The stage carried to the page's right edge: what fits in the room left is on the page, the rest refused.
        let at = printed.firstIndex { $0.text == "Restoration" }!
        printed[at].x = pageWidth - 260
        let edge = FasterScale.placed(printed, stages: stages)[0]
        check(try XCTUnwrap(added("made-up one", under: edge, texts: printed)), "at the right edge")
        XCTAssertNil(added(long, under: edge, texts: printed))
        // And to the foot of the tallest page there is: nothing past what a page can be.
        printed[at].x = JournalDays.headingLeft
        printed[at].y = Double(DrawingFormat.maxHeight) - 60
        let foot = FasterScale.placed(printed, stages: stages)[0]
        if let box = added("made-up one", under: foot, texts: printed) {
            XCTAssertLessThanOrEqual(DrawingTexts.bounds(box).maxY, Double(DrawingFormat.maxHeight))
            check(box, "at the foot", height: DrawingFormat.maxHeight)
        }
        for _ in 0..<12 {
            guard let box = added("made-up one", under: foot, texts: printed) else { break }
            XCTAssertLessThanOrEqual(DrawingTexts.bounds(box).maxY, Double(DrawingFormat.maxHeight))
            printed.append(box)
        }
    }

    func testItFollowsAStageTheLassoMoved() throws {
        var printed = JournalDays.fasterBoxes()
        let before = try XCTUnwrap(added("made-up one", texts: printed))
        let at = printed.firstIndex { $0.text == "Restoration" }!
        printed[at].x += 300
        printed[at].y += 1_700  // into the open whiteboard, clear of the other lines
        let moved = FasterScale.placed(printed, stages: stages)[0]
        let after = try XCTUnwrap(added("made-up one", under: moved, texts: printed))
        XCTAssertEqual(after.x, before.x + 300, accuracy: 0.11)
        XCTAssertEqual(after.y, before.y + 1_700, accuracy: 0.11)
        XCTAssertEqual(FasterScale.ticked(printed + [after], under: moved), ["made-up one"], "its tick follows the stage")
    }

    /// The Mac's canvas: a tap's behaviour is one step on the page, which Undo takes off and Redo puts back;
    /// nothing is chosen, nothing else on the page changes, and only a journal day's page takes one.
    @MainActor func testTheMacsPageTakesATappedBehaviourAsOneStepToUndo() {
        let controller = DrawingController()
        let store = StrokeStore()
        store.controller = controller
        store.extras.controller = controller
        controller.surface = store
        store.pageWidth = JournalDays.width
        store.pageHeight = JournalDays.height
        let printed = JournalDays.fasterBoxes()
        store.textList = printed
        let ink = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 5_500, 0.5], [400, 5_520, 0.5]])
        store.strokesList = [ink]

        XCTAssertFalse(store.addBehaviour("made-up one", stage: 0, stages: stages))
        XCTAssertEqual(store.textList, printed, "a page that isn't a journal day's took a behaviour")
        controller.journalPage = true
        let changes = controller.changes
        XCTAssertTrue(store.addBehaviour("made-up one", stage: 0, stages: stages))
        XCTAssertEqual(store.textList.count, printed.count + 1)
        XCTAssertEqual(Array(store.textList.prefix(printed.count)), printed, "the printed lines changed")
        XCTAssertEqual(store.textList.last, added("made-up one", texts: printed))
        XCTAssertEqual(store.strokesList, [ink])
        XCTAssertNil(store.selectionBounds(), "it was chosen: the list is still open for the next")
        XCTAssertGreaterThan(controller.changes, changes, "the page didn't say it changed: nothing would save it or tick the list")
        store.addBehaviour("made-up two", stage: 0, stages: stages)
        XCTAssertEqual(store.textList.count, printed.count + 2)
        XCTAssertEqual(store.textList.last?.y, store.textList[printed.count].y, "the second isn't on the first's row")
        // A stage the file doesn't name, or one not on the page: nothing.
        XCTAssertFalse(store.addBehaviour("made-up nine", stage: 1, stages: stages))
        XCTAssertEqual(store.textList.count, printed.count + 2)
        // The stage's room written over (ink the store holds): nothing is added, and nothing is a step to undo.
        let room = restoration
        store.strokesList.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 4,
                                                    points: [[0, room.bottom - 30, 0.5], [pageWidth, room.bottom + 110, 0.5]]))
        let inked = store.strokesList
        XCTAssertFalse(store.addBehaviour("made-up three", stage: 0, stages: stages))
        XCTAssertEqual(store.textList.count, printed.count + 2)
        XCTAssertEqual(store.strokesList, inked)
        store.strokesList = [ink]

        store.undo()
        XCTAssertEqual(store.textList.map(\.text).last, "made-up one", "Undo took more than the last one")
        store.undo()
        XCTAssertEqual(store.textList, printed)
        XCTAssertEqual(store.strokesList, [ink])
        store.redo()
        XCTAssertEqual(store.textList.map(\.text).last, "made-up one")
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
