import XCTest

/// The study aids of the newcomer walkthrough (docs/newcomer-walkthrough.md ideas 36–44) by touch
/// and keyboard on the iPad: the study strip, the commentary chooser and Compare, the word study's
/// overview, a quotation into a note, handwriting beside the text, and formatting while typing.
/// Run on a scratch store with a note on Romans 8:28 that has a drawing (DebugScene's
/// `sermonink`); TEST_RUNNER_WOL_REFERENCE_DIR may point at the reference files. Screenshots of each
/// step are attached to the result.
final class StudyAidsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // (Not -handwritingZoom: an argument would hold the zoom fixed for the whole run.)
        app.launchArguments += ["-fontSize", "20", "-noteEditorMarkup", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// Portrait again once the class is done: the next classes touch the screen at points measured
    /// in portrait (Orientation.swift).
    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func button(beginning prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// 36 and 40: the strip's Greek goes to the Greek words, which say which may render the selection.
    func testTheStripGoesToTheGreekWhichSaysWhatMayRenderTheSelectedWords() {
        app.launchEnvironment["WOL_DEMO"] = "words=1:23-38"
        app.launch()
        let greek = app.buttons["strip-words"]
        // With a note open, the strip is under This chapter.
        if !greek.waitForExistence(timeout: 20), app.buttons["This chapter"].exists { app.buttons["This chapter"].tap() }
        XCTAssertTrue(greek.waitForExistence(timeout: 10), "the study strip didn't show")
        XCTAssertTrue(app.buttons["strip-commentary"].exists)
        // A verse's cross references are the commentary tab's band on the iPad (lane Cross refs in the column).
        XCTAssertFalse(app.buttons["strip-crossrefs"].exists)
        shot("the study strip")
        greek.tap()
        let box = app.staticTexts["Your words “no condemnation”"]
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the Greek section didn't come into view")
        sleep(1)
        XCTAssertTrue(box.isHittable)
        XCTAssertTrue(app.staticTexts["“condemnation”"].exists, "κατάκριμα is a possible match")
        shot("the Greek, with the possible matches")
    }

    /// 37 and 38: the column's chooser says what each commentary has; Compare asks which.
    func testTheChooserSaysWhatEachHasAndCompareAsksWhich() {
        app.launchEnvironment["WOL_DEMO"] = "select=28,reveal,beside=matthew-henry"
        app.launch()
        let chooser = app.buttons["source-chooser"]
        XCTAssertTrue(chooser.waitForExistence(timeout: 30), "the column's chooser didn't show")
        chooser.tap()
        // Its rows, by what each has here (titled "Commentary" in a tab, "Commentary beside the text"
        // in the iPhone's column).
        if !button(beginning: "JFB,").waitForExistence(timeout: 5) { chooser.tap() }
        XCTAssertTrue(button(beginning: "JFB,").waitForExistence(timeout: 5))
        shot("the chooser, with what each has on 8:28")
        button(beginning: "Barnes,").tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Commentary: Barnes")).firstMatch.waitForExistence(timeout: 5))
        // + › Compare (at the commentary tab's head on the iPad since lane Every tab, E3).
        app.buttons["beside.add"].tap()
        let compare = app.buttons["Compare with a Second Commentary…"].firstMatch
        if !compare.waitForExistence(timeout: 3) { app.buttons["beside.add"].tap() }
        compare.tap()
        XCTAssertTrue(app.staticTexts["Compare with a second commentary"].waitForExistence(timeout: 5))
        shot("Compare: choosing the second")
        button(beginning: "JFB,").tap()
        // JFB's own tab, in a tile of its own at the first's right (two side by side).
        let jfb = app.descendants(matching: .any)["tab.page:column/jamieson-fausset-brown"].firstMatch
        XCTAssertTrue(jfb.waitForExistence(timeout: 5), "JFB didn't come in as a second tab")
        XCTAssertTrue(app.descendants(matching: .any)["column.jamieson-fausset-brown"].firstMatch.exists, "JFB showing")
        sleep(1)
        shot("two commentaries")
    }

    /// 39: a word study opens on what the word means where it stands in the verse read (lane
    /// word-study-learner); its codes are under Go deeper.
    func testAWordStudyStartsWithWhereTheWordStands() {
        app.launchEnvironment["WOL_DEMO"] = "select=28,reveal,word=G25"
        app.launch()
        XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.otherElements["wordStudyPopup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.verse"].firstMatch.label.hasPrefix("Romans 8:28"))
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.meansHere"].firstMatch.exists)
        shot("the word study's overview")
        let details = app.buttons["wordStudy.goDeeper"]
        // At the foot of the side column (below the meanings in one column): scroll the sheet to it,
        // dragging inside the sheet (a scroll view since the redesign's two columns, a list before).
        let sheet = app.scrollViews.containing(.staticText, identifier: "wordStudy.title").firstMatch.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // Until the button is wholly inside the sheet, a third of the sheet at a time, slowly (no
        // glide): with notes on 8:28 that use the word, the sheet runs longer, and long drags left
        // the button half under the sheet's lower edge, where "hittable" taps missed it.
        func inside() -> Bool {
            guard details.exists else { return false }
            let f = details.frame
            return f.minY >= sheet.minY + 20 && f.maxY <= sheet.maxY - 20
        }
        for _ in 0..<14 where !inside() {
            let up = !details.exists || details.frame.midY > sheet.midY
            let from = origin.withOffset(CGVector(dx: sheet.midX, dy: up ? sheet.maxY - 60 : sheet.minY + 80))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: up ? -sheet.height / 3 : sheet.height / 3)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(inside(), "Go deeper isn't inside the sheet")
        // Once the sheet has stopped scrolling: a tap during the drag's glide only stops it.
        sleep(1)
        details.tap()
        let greek = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "G0025 · Greek")).firstMatch
        if !greek.waitForExistence(timeout: 3) { details.tap() }
        XCTAssertTrue(greek.waitForExistence(timeout: 5))
        shot("go deeper open")
    }

    /// 42: a commentary's words into the open note with their source.
    func testAQuotationGoesIntoTheNoteWithItsSource() {
        // A typed note on 8:28 is made here (`typednote`), then opened as the chapter's newest: in
        // the QA study the newest note was one on 8:1, so the sheet said "Romans 8:1" and the second
        // tap hit the sheet ("Quote in note" not hittable). Typed, not handwritten: a note with a
        // drawing takes a quotation on its page ("Add to the page"), not in its words.
        app.launchEnvironment["WOL_DEMO"] = "typednote,open,select=28,reveal,beside=matthew-henry"
        app.launch()
        let quote = app.buttons["Quote in note"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 30), "no Quote in note in the column")
        quote.tap()
        if !app.staticTexts["Quote in your note on Romans 8:28"].waitForExistence(timeout: 5) { quote.tap() }
        XCTAssertTrue(app.staticTexts["Quote in your note on Romans 8:28"].waitForExistence(timeout: 5))
        shot("the quotation to trim")
        app.buttons["Add to note and save"].tap()
        let text = app.textViews["note-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        let value = text.value as? String ?? ""
        XCTAssertTrue(value.contains("— Matthew Henry's Commentary, on Romans 8:"), value)
        shot("the note with the quotation")
    }

    /// 43: handwriting beside the text, zoomed with the button and a pinch.
    func testHandwritingIsReadBesideTheText() {
        app.launchEnvironment["WOL_DEMO"] = "inkzoom=1,handwriting"
        app.launch()
        XCTAssertTrue(app.staticTexts["Your handwriting"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["100%"].exists)
        shot("handwriting beside the text")
        // The simulator drops the first touch after launch.
        app.buttons["Zoom in"].tap()
        if !app.staticTexts["125%"].waitForExistence(timeout: 3) { app.buttons["Zoom in"].tap() }
        XCTAssertTrue(app.staticTexts["125%"].waitForExistence(timeout: 5))
        let page = app.descendants(matching: .any)["handwriting-page"]
        XCTAssertTrue(page.exists)
        page.pinch(withScale: 2, velocity: 2)
        sleep(1)
        XCTAssertFalse(app.staticTexts["125%"].exists, "the pinch didn't zoom")
        shot("pinched larger")
        app.buttons["Close the handwriting"].tap()
        XCTAssertTrue(app.staticTexts["Your handwriting"].waitForNonExistence(timeout: 5))
    }

    /// 44: bold shows while typing, and the note keeps its ** markers.
    func testFormattingShowsWhileTypingAndTheNoteKeepsItsMarkers() {
        // A note with a drawing in it, made here (`sermonink`) and opened as the chapter's newest:
        // the QA study's newest note on Romans 8 has none, so there was no placeholder to keep.
        app.launchEnvironment["WOL_DEMO"] = "sermonink,open"
        app.launch()
        let text = app.textViews["note-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        // The simulator drops the first key and touch after launch.
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTContext.runActivity(named: "Type a word at the start and select it") { _ in
            text.tap()
            if !((text.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { text.tap() }
            app.typeKey(XCUIKeyboardKey.upArrow.rawValue, modifierFlags: .command)
            app.typeText("Grace ")
            app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
            app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [.shift, .alternate])
        }
        app.buttons["Bold"].tap()
        XCTAssertTrue((text.value as? String ?? "").hasPrefix("**Grace** "), text.value as? String ?? "")
        shot("bold while typing")
        // ⌘B takes it off again (the words stay selected).
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue((text.value as? String ?? "").hasPrefix("Grace "), text.value as? String ?? "")
        XCTAssertTrue((text.value as? String ?? "").contains("[✎ drawing 1]"), "the drawing's placeholder stays whole")
        // Leave nothing unsaved for the next launch to bring back.
        // Nothing unsaved left for the next test's launch to bring back: the app, started again,
        // puts the recovered note back as saved (DebugScene's `discard`). (Its Discard changes is
        // far below a long note's words.)
        app.terminate()
        app.launchEnvironment["WOL_DEMO"] = "discard"
        app.launch()
        XCTAssertTrue(app.textViews["note-text"].waitForExistence(timeout: 30))
        XCTAssertFalse((app.textViews["note-text"].value as? String ?? "").hasPrefix("Grace "), "the typed word should be gone")
        app.terminate()
    }
}
