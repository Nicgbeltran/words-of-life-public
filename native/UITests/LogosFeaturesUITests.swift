import XCTest

/// The three Logos-style features of 2026-10-13 by touch on the iPad, in landscape and portrait:
/// one note on several places (NoteAttachment), saved study workflows, and research clippings.
/// Each test runs on a scratch study of its own beside TEST_RUNNER_WOL_QA_STORE (a fresh folder;
/// the app imports NASB95 from the simulator copy's Documents/Import). The clippings test needs
/// the reference library (Barnes) in the simulator copy's Documents/Reference
/// (docs/verification.md › "Running the iPad UI tests"). After every risky step a real control is
/// queried: a running process doesn't prove the app answers. Screenshots of each step are attached.
/// Defects found on the way are recorded as failures that let the flow go on (`soft`, messages
/// beginning "APP BUG" or "FINDING"), so one run still checks everything after them.
final class LogosFeaturesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let base = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        // A study of its own per test: one test's notes, runs and clippings mustn't meet another's.
        let store = base + "-" + String(name.split(separator: " ").last ?? "test").filter { $0.isLetter || $0.isNumber }
        try? FileManager.default.removeItem(atPath: store)
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // No note recovered from an earlier run; the commentary not beside the text.
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in
            alert.label.contains("Keyboard Detected")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    // MARK: Helpers

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tree(_ name: String) {
        let a = XCTAttachment(string: app.debugDescription)
        a.name = "tree: " + name
        a.lifetime = .keepAlways
        add(a)
    }

    /// By identifier; the first of several (a SwiftUI Menu and its button share one).
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Closes a page's tab from its menu (lane Every tab: the pages that were sheets are tabs, with
    /// no Done; a touch and hold on the tab opens its menu).
    private func closeTab(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.descendants(matching: .any).matching(identifier: "tab." + id).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 8), "no tab \(id)", file: file, line: line)
        for _ in 0..<3 {
            tab.press(forDuration: 1.0)
            let close = app.buttons["Close Tab"].firstMatch
            if close.waitForExistence(timeout: 4) { close.tap(); return }
        }
        XCTFail("no Close Tab in \(id)'s menu", file: file, line: line)
    }


    /// Start a study, in Study tools (the reader head's button since lane w1-studies; the column's own
    /// where it stands alone): the menu opened, then its row (by its identifier, or by its name where the
    /// menu row doesn't carry one). Its methods sit under headings below it.
    private func startAStudy(_ what: String) -> XCUIElement {
        tap(require(any("studyTools"), "Study tools", timeout: 20), opens: startRow, what)
        return startRow
    }

    private var startRow: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", "workflow.start", "Start a study")).firstMatch
    }


    private func any(prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
    }

    private func all(prefix: String) -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
    }

    private func button(beginning prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func text(containing words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// Fails (with the screen and the UI tree attached) unless the element appears in time; the
    /// query itself times out after about 30 s when the app has stopped answering.
    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) -> XCUIElement {
        let began = Date()
        if !element.waitForExistence(timeout: timeout) {
            shot("missing: " + what)
            tree(what)
            XCTFail("\(what) (waited \(Int(Date().timeIntervalSince(began))) s)")
        }
        return element
    }

    /// The simulator drops the first touch after a launch, a rotation or a sheet: tap again when
    /// what the tap opens doesn't come.
    private func tap(_ element: XCUIElement, opens result: XCUIElement, _ what: String, timeout: TimeInterval = 8) {
        element.tap()
        if !result.waitForExistence(timeout: 3), element.exists, element.isHittable { element.tap() }
        require(result, what, timeout: timeout)
    }

    /// The reader's passage button answers (the app is alive and showing the Bible).
    private func readerAnswers(_ what: String, timeout: TimeInterval = 10) {
        require(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch, what, timeout: timeout)
    }

    private func launch(_ steps: String) {
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launch()
        // NASB95 is imported at a fresh study's first launch.
        readerAnswers("the reader after launch", timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func rotate(_ orientation: UIDeviceOrientation, then control: XCUIElement, _ what: String) {
        XCUIDevice.shared.orientation = orientation
        sleep(2)
        require(control, what)
    }

    private func typeInto(_ field: XCUIElement, _ words: String) {
        field.tap()
        if !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { field.tap() }
        sleep(1)
        field.typeText(words)
    }

    /// The simulator has no hardware keyboard: the on-screen one covers the lower half in
    /// landscape. Its own Hide keyboard key puts it away.
    private func hideKeyboard() {
        let hide = app.keyboards.buttons["Hide keyboard"]
        if hide.exists {
            hide.tap()
            _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
        }
    }

    /// Opens Clippings: the Bible toolbar's button, else the toolbar's overflow (More), else the
    /// sidebar's Clippings row. Says (softly) when the toolbar offered none. Returns the route.
    @discardableResult
    private func openClippings(_ when: String) -> String {
        let page = any("clippings.page")
        let shelf = app.buttons["clippings.shelf"]
        if shelf.waitForExistence(timeout: 3) {
            tap(shelf, opens: page, "the Clippings shelf from the toolbar (\(when))")
            return "toolbar"
        }
        // The reader's pinned page-header More (reader.more) holds Clippings on the iPad.
        let more = app.buttons.matching(NSPredicate(format: "identifier == 'reader.more' OR label == 'More reader actions'")).firstMatch
        if more.waitForExistence(timeout: 3) {
            more.tap()
            let item = app.buttons.matching(NSPredicate(format: "label == 'Clippings' OR identifier == 'clippings.shelf'")).firstMatch
            if item.waitForExistence(timeout: 4) {
                shot("the reader's More with Clippings (\(when))")
                item.tap()
                if page.waitForExistence(timeout: 6) { return "reader's More" }
            }
            shot("the reader's More, no Clippings (\(when))")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            sleep(1)
        }
        let overflow = app.buttons["OverflowBarButtonItem"]
        if overflow.exists {
            overflow.tap()
            let item = app.buttons.matching(NSPredicate(format: "label == 'Clippings' OR identifier == 'clippings.shelf'")).firstMatch
            // Legacy/system toolbar layouts may expose a named More submenu row.
            let submenu = app.buttons.matching(NSPredicate(format: "label == 'More' AND identifier != 'OverflowBarButtonItem'")).firstMatch
            if !item.waitForExistence(timeout: 2), submenu.exists { submenu.tap() }
            if item.waitForExistence(timeout: 4) {
                shot("the toolbar's More with Clippings (\(when))")
                item.tap()
                if page.waitForExistence(timeout: 6) { return "toolbar's More" }
            }
            shot("the toolbar's More, no Clippings (\(when))")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            sleep(1)
        }
        tree("toolbar without Clippings (\(when))")
        soft(false, "FINDING: the Bible's toolbar offers no Clippings button, nor in its More (\(when))")
        let sidebar = app.buttons["Show Sidebar"]
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clippings'")).firstMatch
        let housekeeping = app.buttons["rail.fold.Housekeeping"].firstMatch
        if !row.exists, !housekeeping.exists { tap(require(sidebar, "Show Sidebar"), opens: housekeeping, "the sidebar's Housekeeping") }
        // In Housekeeping, folded at the sidebar's foot (lane w1-navigation).
        if !row.exists, housekeeping.exists { housekeeping.tap() }
        tap(row, opens: page, "Clippings from the sidebar (\(when))")
        return "sidebar"
    }

    /// Records a failure without stopping the test, so the rest of the flow is still checked.
    private func soft(_ ok: Bool, _ message: String) {
        continueAfterFailure = true
        XCTAssertTrue(ok, message)
        continueAfterFailure = false
    }

    // MARK: 1. One note on several places

    func testOneNoteOnSeveralPlaces() {
        // A saved note on Romans 8:28 (closed), and verse 1 selected.
        launch("note-on=28,close-note,select=1,reveal")

        // Attach a note here (Your writing, for 8:1): search, pick.
        // + Note › Attach a Note Here… (lane w1-navigation: the column's row went into + Note).
        let add = require(any("yourWriting.newNote"), "+ Note in Your writing", timeout: 20)
        add.tap()
        if !any("noteAttachment.chooseHere").waitForExistence(timeout: 3) { add.tap() }
        let here = require(any("noteAttachment.chooseHere"), "+ Note › Attach a Note Here…")
        shot("1 landscape: 8:1 selected, Attach a note here")
        let search = app.textFields["noteAttachment.search"]
        tap(here, opens: search, "the note chooser")
        require(text(containing: "Recent notes"), "the chooser's recent notes")
        XCTAssertTrue(any(prefix: "noteAttachment.pick.").exists, "the note on 8:28 isn't offered")
        shot("2 landscape: chooser, recent notes")
        typeInto(search, "whole of verse 28")
        require(text(containing: "Matching notes"), "matching notes after searching")
        let pick = require(any(prefix: "noteAttachment.pick."), "the searched note")
        shot("3 landscape: chooser, searched")
        pick.tap()
        if search.waitForExistence(timeout: 3) && pick.exists && pick.isHittable { pick.tap() }
        XCTAssertTrue(search.waitForNonExistence(timeout: 8), "the chooser stayed open after picking")
        // The note now shows at 8:1, marked as attached, its origin named.
        let mark = require(any(prefix: "noteAttachment.mark."), "Attached here on the note's card at 8:1")
        XCTAssertTrue((mark.label).contains("Romans 8:28"), "the mark doesn't name the origin: \(mark.label)")
        readerAnswers("the reader after attaching")
        shot("4 landscape: attached here, from Romans 8:28")

        // Open it: Also on lists 8:1 as a chip.
        tap(mark, opens: any("noteAttachment.panel"), "the note's Also on panel")
        let chip = require(any(prefix: "noteAttachment.open."), "an Also on chip")
        XCTAssertEqual(chip.label, "Romans 8:1")
        shot("5 landscape: the note's Also on chip")

        // Remove it; restore it from Removed attachments.
        let remove = require(any(prefix: "noteAttachment.remove."), "the chip's remove button")
        remove.tap()
        if !chip.waitForNonExistence(timeout: 3), remove.exists { remove.tap() }
        XCTAssertTrue(chip.waitForNonExistence(timeout: 8), "the chip stayed after removing")
        let removed = require(button(beginning: "Removed attachments"), "Removed attachments")
        let restore = any(prefix: "noteAttachment.restore.")
        tap(removed, opens: restore, "the removed attachment's Restore")
        XCTAssertEqual(restore.label, "Restore Romans 8:1")
        shot("6 landscape: removed, Restore offered")
        restore.tap()
        if !any(prefix: "noteAttachment.open.").waitForExistence(timeout: 3), restore.exists { restore.tap() }
        require(any(prefix: "noteAttachment.open."), "the chip back after Restore")
        XCTAssertFalse(any(prefix: "noteAttachment.restore.").exists, "Restore still offered")

        // Portrait: Attach to… a typed passage.
        rotate(.portrait, then: any("noteAttachment.attachTo"), "Attach to… after turning to portrait")
        shot("7 portrait: the open note with its chip")
        let passage = app.textFields["noteAttachment.passage"]
        tap(any("noteAttachment.attachTo"), opens: passage, "the Attach to… sheet")
        typeInto(passage, "Genesis 50:20")
        shot("8 portrait: Attach to a passage")
        let save = require(any("noteAttachment.savePassage"), "Attach to passage")
        save.tap()
        if passage.waitForExistence(timeout: 3), save.exists, save.isHittable { save.tap() }
        XCTAssertTrue(passage.waitForNonExistence(timeout: 8), "the Attach to… sheet stayed open")
        XCTAssertFalse(any("noteAttachment.problem").exists, "Attach to passage said no")
        let genesis = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'noteAttachment.open.' AND label == 'Genesis 50:20'")).firstMatch
        require(genesis, "the Genesis 50:20 chip")
        XCTAssertEqual(all(prefix: "noteAttachment.open.").count, 2, "Also on should list 8:1 and Genesis 50:20")
        shot("9 portrait: two places")

        // Open that place: the reader goes to Genesis 50; the note's card there says where it's from.
        genesis.tap()
        let genesisReader = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Genesis 50.")).firstMatch
        if !genesisReader.waitForExistence(timeout: 4), genesis.exists, genesis.isHittable { genesis.tap() }
        require(genesisReader, "the reader on Genesis 50 after opening the chip")
        let close = app.buttons["Close note"]
        if close.waitForExistence(timeout: 3) { close.tap() }
        let markThere = require(any(prefix: "noteAttachment.mark."), "Attached here on Genesis 50", timeout: 15)
        XCTAssertTrue(markThere.label.contains("Romans 8:28"), markThere.label)
        shot("10 portrait: Genesis 50, attached here from Romans 8:28")

        // Attach a note here on Genesis 50: the previous passage's notes are offered first, and
        // the note says it's already attached here.
        let addAgain = require(any("yourWriting.newNote"), "+ Note on Genesis 50")
        addAgain.tap()
        if !any("noteAttachment.chooseHere").waitForExistence(timeout: 3) { addAgain.tap() }
        let hereAgain = require(any("noteAttachment.chooseHere"), "+ Note › Attach a Note Here… on Genesis 50")
        tap(hereAgain, opens: app.textFields["noteAttachment.search"], "the chooser on Genesis 50")
        require(text(containing: "From Romans 8"), "the previous passage's section")
        require(text(containing: "Already attached here"), "Already attached here on the note")
        shot("11 portrait: chooser with the previous passage's notes")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.textFields["noteAttachment.search"].waitForNonExistence(timeout: 8), "Cancel didn't close the chooser")

        // Landscape again: the app still answers, the card still marked.
        rotate(.landscapeLeft, then: any(prefix: "noteAttachment.mark."), "the mark after turning back to landscape")
        readerAnswers("the reader in landscape at the end")
        shot("12 landscape: Genesis 50 at the end")
    }

    // MARK: 2. Saved study workflows

    func testSavedStudyWorkflowStepsAndResume() {
        launch("select=28,reveal")
        let start = startAStudy("Start a study in Study tools")
        shot("1 landscape: Start a study")

        // A method that needs a sermon says so on a passage.
        tap(start, opens: app.buttons["After the sermon"], "the methods menu")
        XCTAssertTrue(app.buttons["Read closely"].exists)
        XCTAssertTrue(app.buttons["One word"].exists)
        shot("2 landscape: the methods")
        app.buttons["After the sermon"].tap()
        let refusal = text(containing: "Open a sermon you heard")
        require(refusal, "After the sermon refused on a passage")
        shot("3 landscape: After the sermon needs a sermon")
        let ok = app.buttons["OK"].firstMatch
        if ok.exists { ok.tap() }
        XCTAssertTrue(refusal.waitForNonExistence(timeout: 8), "the refusal stayed")

        // Read closely on 8:28: one step at a time.
        tap(startAStudy("Start a study again"), opens: app.buttons["Read closely"], "the methods menu again")
        app.buttons["Read closely"].tap()
        let steps = any("workflow.steps")
        require(steps, "the study's step picker")
        XCTAssertTrue(steps.label.contains("Step 1 of 6"), steps.label)
        require(text(containing: "Read slowly"), "the first step's instruction")
        for id in ["workflow.type", "workflow.handwrite", "workflow.skip", "workflow.next", "workflow.later"] {
            XCTAssertTrue(any(id).exists, "\(id) missing")
        }
        shot("4 landscape: Read closely, step 1")

        // Type: an ordinary note; save it.
        let note = app.textViews["note-text"]
        tap(any("workflow.type"), opens: note, "the answer's note editor")
        typeInto(note, "Called according to His purpose.")
        shot("5a landscape: typing the answer, on-screen keyboard up")
        hideKeyboard()
        let saveNote = require(app.buttons["Save note"], "Save note")
        saveNote.tap()
        let kept = text(containing: "Answer kept as a note")
        // Save note shows only while there's something to save (lane w1-navigation, S8).
        if !kept.waitForExistence(timeout: 4), saveNote.exists, saveNote.isEnabled { saveNote.tap() }
        require(kept, "the step's answer kept as a note")
        shot("5 landscape: step 1 answered")

        // Next step, then Skip: step 3, which opens the commentaries.
        any("workflow.next").tap()
        if !steps.label.contains("Step 2 of 6") { sleep(2) }
        if !steps.label.contains("Step 2 of 6"), any("workflow.next").exists { any("workflow.next").tap(); sleep(1) }
        XCTAssertTrue(steps.label.contains("Step 2 of 6"), steps.label)
        require(text(containing: "Write the questions"), "step 2's instruction")
        any("workflow.skip").tap()
        sleep(1)
        if !steps.label.contains("Step 3 of 6") { sleep(2) }
        XCTAssertTrue(steps.label.contains("Step 3 of 6"), steps.label)
        require(any("workflow.tool.commentary"), "step 3's Open commentaries")
        shot("6 landscape: step 3 after a skip")

        // Portrait: Write by hand, a stroke, saved into the answer.
        rotate(.portrait, then: any("workflow.handwrite"), "Write by hand after turning to portrait")
        shot("7 portrait: step 3")
        let saveAndClose = app.buttons["saveAndClose"]
        tap(any("workflow.handwrite"), opens: saveAndClose, "the drawing box for the answer", timeout: 15)
        sleep(2)
        let pen = app.buttons["Pen (an even line)"]
        if pen.exists { pen.tap() }
        // On the paper: in portrait the box stands beside the chapter, in the right half (a stroke
        // across the divider would move the split instead).
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.55))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.57)))
        let saveEnabled = NSPredicate(format: "isEnabled == true")
        if XCTWaiter.wait(for: [expectation(for: saveEnabled, evaluatedWith: saveAndClose)], timeout: 5) != .completed {
            // The first touch after the box opens can be dropped.
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.57)))
        }
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: saveEnabled, evaluatedWith: saveAndClose)], timeout: 5) == .completed,
                      "Save & close stayed off after a stroke on the paper")
        sleep(1)
        shot("8 portrait: writing the answer by hand")
        saveAndClose.tap()
        XCTAssertTrue(saveAndClose.waitForNonExistence(timeout: 10), "the drawing box didn't close")
        let saveAgain = app.buttons["Save note"]
        if saveAgain.waitForExistence(timeout: 5), saveAgain.isEnabled { saveAgain.tap() }
        require(text(containing: "Answer kept as a note"), "step 3's handwritten answer kept", timeout: 10)
        XCTAssertTrue(steps.label.contains("Step 3 of 6"), steps.label)
        shot("9 portrait: step 3 answered by hand")

        // Continue later: the study waits; Today offers it.
        let later = require(any("workflow.later"), "Continue later")
        later.tap()
        if !later.waitForNonExistence(timeout: 4), later.exists { later.tap() }
        // The study's panel gone; Start a study is in Study tools again (opened above, not here: an
        // open menu takes every touch, and Escape doesn't close it on the iPad).
        XCTAssertTrue(any("workflow.steps").waitForNonExistence(timeout: 8), "Continue later left the study's panel")
        require(any("studyTools"), "Study tools after Continue later")
        app.typeKey("t", modifierFlags: [.command, .shift])
        let resume = any(prefix: "workflow.continue.")
        if !resume.waitForExistence(timeout: 8) { app.typeKey("t", modifierFlags: [.command, .shift]) }
        require(resume, "Today's Continue your studies", timeout: 10)
        XCTAssertTrue(resume.label.contains("Read closely") && resume.label.contains("step 3 of 6"), resume.label)
        require(text(containing: "Continue your studies"), "the resume card's heading")
        shot("10 portrait: Today offers the study")

        // Resume: the study opens at step 3, its answer there.
        resume.tap()
        if !steps.waitForExistence(timeout: 4), resume.exists, resume.isHittable { resume.tap() }
        require(steps, "the step picker after resuming")
        XCTAssertTrue(steps.label.contains("Step 3 of 6"), steps.label)
        require(text(containing: "Answer kept as a note"), "step 3's answer after resuming")
        shot("11 portrait: resumed at step 3")

        // Landscape: the step picker goes back to step 1, whose typed answer is still there.
        rotate(.landscapeLeft, then: steps, "the step picker after turning back to landscape")
        tap(steps, opens: app.buttons["Notice"], "the step picker's menu")
        app.buttons["Notice"].tap()
        sleep(1)
        XCTAssertTrue(steps.label.contains("Step 1 of 6"), steps.label)
        require(text(containing: "Answer kept as a note"), "step 1's answer kept")
        readerAnswers("the reader at the end")
        shot("12 landscape: back at step 1, answered")
    }

    // MARK: 3. Research clippings

    func testReaderMoreOpensClippingsWithNotesColumnInBothOrientations() {
        launch("note-on=28,close-note,select=28,reveal")
        let notes = require(any("yourWriting.newNote"), "the notes column beside the reader", timeout: 20)
        XCTAssertTrue(notes.isHittable, "the landscape fixture must show the notes column")
        let reader = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeLeft] {
            rotate(orientation, then: reader, "the reader after rotation")
            // reader.more is the menu's container identifier; the button itself is labelled.
            let more = require(app.buttons.matching(NSPredicate(format: "identifier == 'reader.more' OR label == 'More reader actions'")).firstMatch,
                               "the reader's persistent More")
            XCTAssertTrue(more.isHittable, "More must be directly reachable without system overflow or sidebar")
            if orientation == .landscapeLeft {
                require(notes, "the notes column remains visible")
                XCTAssertTrue(notes.isHittable)
                XCTAssertGreaterThanOrEqual(notes.frame.minX, more.frame.maxX,
                                            "the regression must use a split reader with notes on the right")
            }
            let item = app.buttons.matching(NSPredicate(format: "label == 'Clippings' OR identifier == 'clippings.shelf'")).firstMatch
            tap(more, opens: item, "Clippings in the reader's More")
            XCTAssertTrue(item.isHittable)
            let page = any("clippings.page")
            tap(item, opens: page, "Clippings opened directly from More")
            require(any("clippings.collections"), "the Clippings tab still responds")
            shot("Reader More and Clippings: \(orientation.rawValue)")
            closeTab("page:clippings")
            XCTAssertTrue(page.waitForNonExistence(timeout: 8), "the Clippings tab closes")
            readerAnswers("the reader after Clippings closes")
            XCTAssertTrue(require(app.buttons.matching(NSPredicate(format: "identifier == 'reader.more' OR label == 'More reader actions'")).firstMatch, "More after closing the shelf").isHittable)
        }
    }

    func testResearchClippingsKeepCommentReorderTrashRestore() {
        launch("select=28,reveal,column=commentary,commentary=barnes")

        // From the Bible's words: More › Keep as clipping, into a new collection.
        let more = require(button(beginning: "More: copy"), "the selection bar's More", timeout: 20)
        let keepSelection = app.buttons["clippings.keepSelection"]
        tap(more, opens: keepSelection, "Keep as clipping in More")
        shot("1 landscape: More with Keep as clipping")
        keepSelection.tap()
        let newTitle = app.textFields["clippings.newTitle"]
        if !newTitle.waitForExistence(timeout: 4), keepSelection.exists { keepSelection.tap() }
        require(newTitle, "a new collection's title (none yet)")
        require(text(containing: "Romans 8:28"), "the excerpt's source in the sheet")
        typeInto(newTitle, "Assurance")
        shot("2 landscape: Keep as clipping, new collection")
        let keep = require(app.buttons["clippings.save"], "Keep")
        XCTAssertTrue(keep.isEnabled, "Keep is off with a title typed")
        keep.tap()
        XCTAssertTrue(newTitle.waitForNonExistence(timeout: 8), "the sheet stayed after Keep")
        readerAnswers("the reader after keeping")

        // From Barnes in the study column: the collection is remembered.
        let keepComment = require(app.buttons["clippings.keep"], "Barnes's Keep as clipping", timeout: 20)
        tap(keepComment, opens: app.buttons["clippings.save"], "the sheet for Barnes's words")
        require(text(containing: "Barnes"), "Barnes named as the source")
        // The collection chooser shows the one kept last.
        let chooser = require(any("clippings.collectionChooser"), "the collection chooser")
        soft(chooser.label.contains("Assurance") || app.buttons["Assurance"].exists || text(containing: "Assurance").exists,
             "the last collection wasn't remembered")
        let excerpt = require(app.textViews["clippings.excerpt"], "the excerpt to trim")
        let first = excerpt.value as? String ?? ""
        shot("3 landscape: keeping Barnes's words, collection remembered")
        soft(!first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
             "APP BUG: Barnes's Keep as clipping opened with an empty excerpt (Keep stays off)")
        if first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Once more, as someone would: Cancel and tap it again.
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.buttons["clippings.save"].waitForNonExistence(timeout: 8), "Cancel didn't close the sheet")
            tap(keepComment, opens: app.buttons["clippings.save"], "the sheet for Barnes's words, second time")
            let second = app.textViews["clippings.excerpt"].value as? String ?? ""
            shot("3b landscape: Barnes's sheet opened a second time")
            soft(!second.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                 "APP BUG: the second time too, Barnes's excerpt was empty")
            if second.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // The way round it: type the words to keep.
                typeInto(app.textViews["clippings.excerpt"], "All things work together for good: Barnes on Romans 8:28.")
                hideKeyboard()
            }
        }
        XCTAssertTrue(app.buttons["clippings.save"].isEnabled, "Keep is off for Barnes's words")
        app.buttons["clippings.save"].tap()
        XCTAssertTrue(app.buttons["clippings.save"].waitForNonExistence(timeout: 8), "the sheet stayed after Keep")

        // The shelf: two cards with their sources.
        let route = openClippings("landscape")
        require(any(prefix: "clippings.card."), "a card on the shelf (opened from the \(route))")
        XCTAssertEqual(all(prefix: "clippings.card.").count, 2, "two clippings expected")
        require(text(containing: "Barnes"), "Barnes's card attribution")
        shot("4 landscape: the shelf with two cards")

        // A comment, saved as it's typed.
        let comment = app.textViews.matching(identifier: "clippings.comment").firstMatch
        require(comment, "the first card's comment")
        // An empty comment should still be a field to tap, about as wide as its card.
        let card = all(prefix: "clippings.card.").sorted { $0.frame.minY < $1.frame.minY }.first
        let cardWidth = card?.frame.width ?? 0
        soft(comment.frame.width >= cardWidth * 0.5,
             "APP BUG: the empty comment field is \(Int(comment.frame.width)) pt wide in a \(Int(cardWidth)) pt card (placeholder hidden)")
        typeInto(comment, "Kept for Sunday.")
        sleep(1)
        XCTAssertTrue((comment.value as? String ?? "").contains("Kept for Sunday."), comment.value as? String ?? "")
        shot("5 landscape: a comment typed")
        hideKeyboard()
        closeTab("page:clippings")
        XCTAssertTrue(any("clippings.page").waitForNonExistence(timeout: 8), "the Clippings tab didn't close")
        let hideSidebar = app.buttons["Hide Sidebar"]
        if hideSidebar.exists { hideSidebar.tap() }
        readerAnswers("the reader after the shelf closed")

        // Portrait: the comment is still there; reorder; trash and restore.
        rotate(.portrait, then: app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch, "the reader in portrait")
        openClippings("portrait")
        let kept = app.textViews.matching(NSPredicate(format: "identifier == 'clippings.comment' AND value CONTAINS 'Kept for Sunday.'")).firstMatch
        require(kept, "the comment after closing and reopening")
        shot("6 portrait: the shelf, comment kept")

        func order() -> [String] {
            all(prefix: "clippings.card.").sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier)
        }
        let before = order()
        XCTAssertEqual(before.count, 2)
        let edit = require(app.buttons["Edit"], "Edit (reorder)")
        edit.tap()
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        if !handles.firstMatch.waitForExistence(timeout: 4), edit.exists { edit.tap() }
        require(handles.firstMatch, "the reorder handles")
        let sorted = handles.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
        shot("7 portrait: reordering")
        sorted[1].press(forDuration: 0.6, thenDragTo: sorted[0], withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(1)
        let doneEditing = app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier != 'clippings.done'")).firstMatch
        if doneEditing.exists { doneEditing.tap() }
        sleep(1)
        let after = order()
        XCTAssertEqual(after, before.reversed(), "the cards' order didn't change")
        shot("8 portrait: reordered")

        // Trash the top card; Show Trash; restore it.
        let menu = all(prefix: "clippings.cardMenu").sorted { $0.frame.minY < $1.frame.minY }.first ?? any("clippings.cardMenu")
        tap(menu, opens: app.buttons["Trash clipping"], "the card's menu")
        app.buttons["Trash clipping"].tap()
        sleep(1)
        XCTAssertEqual(all(prefix: "clippings.card.").count, 1, "one card after trashing")
        shot("9 portrait: one trashed")
        let collectionMenu = require(any("clippings.collectionMenu"), "the collection's menu")
        tap(collectionMenu, opens: app.buttons["Show Trash"].firstMatch, "Show Trash in the menu")
        app.buttons["Show Trash"].firstMatch.tap()
        let restoreMenu = require(any("clippings.cardMenu"), "the trashed card's menu")
        XCTAssertEqual(all(prefix: "clippings.card.").count, 1, "the trash shows the one trashed card")
        shot("10 portrait: the trash")
        tap(restoreMenu, opens: app.buttons["Restore clipping"], "Restore clipping in the card's menu")
        app.buttons["Restore clipping"].tap()
        sleep(1)
        tap(any("clippings.collectionMenu"), opens: app.buttons["Show Trash"].firstMatch, "Show Trash again")
        app.buttons["Show Trash"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(all(prefix: "clippings.card.").count, 2, "both cards after restoring")
        shot("11 portrait: restored")

        // Landscape: still answering, then closed.
        rotate(.landscapeLeft, then: any("clippings.page"), "the shelf after turning to landscape")
        require(any("clippings.collections"), "the Clippings tab at the end")
        shot("12 landscape: the shelf at the end")
        closeTab("page:clippings")
        XCTAssertTrue(any("clippings.page").waitForNonExistence(timeout: 8), "the Clippings tab didn't close")
        if app.buttons["Hide Sidebar"].exists { app.buttons["Hide Sidebar"].tap() }
        readerAnswers("the reader at the end")
    }
}
