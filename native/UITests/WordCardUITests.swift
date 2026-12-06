import XCTest

/// One tap on a NASB95 word opens its card (decision 94): the Hebrew behind "lovingkindness" in
/// Psalm 136:1, a tap in the gap after a word taking a word beside it, the arrows stepping to the
/// next word, the study a tap away, and a double-tap still selecting (no card).
/// Run on a scratch store with Scripture (TEST_RUNNER_WOL_QA_STORE) and the reference files with
/// nasb_align.sqlite3 (TEST_RUNNER_WOL_REFERENCE_DIR). Screenshots of each step are attached.
final class WordCardUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("reader-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_READER_TARGETS"] = targets.path
        app.launchEnvironment["WOL_READER_WORDS"] = "1:lovingkindness,1:everlasting,1:good"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Psalms 136"
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Where a named word is on screen now, measured from the real layout (ChapterText's debug targets).
    private func target(_ name: String) throws -> XCUICoordinate {
        for _ in 0..<60 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2 { return point(xy[0], xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("No reader touch target \(name)")
        throw NSError(domain: "WordCardUITests", code: 1)
    }

    private var cardWord: XCUIElement { app.staticTexts["wordCard.word"] }

    /// Taps until the card shows (the simulator can drop the first touch after launch).
    private func tapForCard(_ name: String) throws {
        let at = try target(name)
        for _ in 0..<3 {
            at.tap()
            if cardWord.waitForExistence(timeout: 4) { return }
        }
    }

    func testATapOnLovingkindnessShowsTheHebrewBehindIt() throws {
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        try tapForCard("word-1-lovingkindness")
        XCTAssertTrue(cardWord.exists, "no card after a tap on lovingkindness")
        XCTAssertEqual(cardWord.label, "lovingkindness")
        let original = app.staticTexts["wordCard.original"]
        XCTAssertTrue(original.exists)
        // Its letters, without the vowel points and accents (they compare as their own marks).
        let letters = String(String.UnicodeScalarView(original.label.unicodeScalars.filter { !(0x0591...0x05C7).contains($0.value) }))
        XCTAssertEqual(letters, "חסדו", original.label)
        // The link's strength says how it was made when tapped (W1-13: no hover on a touch screen).
        let how = app.buttons["wordCard.how"]
        XCTAssertTrue(how.exists)
        how.tap()
        XCTAssertTrue(app.staticTexts["wordCard.howWhy"].waitForExistence(timeout: 5), "the link's reason didn't show")
        shot("lovingkindness: its card")
        // The study, a tap away; the card closes first.
        app.buttons["wordCard.study"].tap()
        XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 10), "the word study didn't open from the card")
        XCTAssertTrue(app.otherElements["wordStudyPopup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textViews.firstMatch.exists, "the Bible was replaced behind the popup")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.page:ref/word/")).firstMatch.exists)

        // Opened on NASB95's page, the ring counts NASB95's renderings (decision 122), its Here
        // NASB95's own word; the pill in its heading shows the ESV's for the same word.
        XCTAssertTrue(app.staticTexts["NASB95 renderings"].waitForExistence(timeout: 10), "the ring isn't NASB95's")
        XCTAssertFalse(cardWord.exists, "the card stayed open over the study")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "lovingkindness, ", "the rendering here"))
                        .firstMatch.exists, "lovingkindness isn't the rendering here")
        shot("the word study from the card")
        let pill = app.buttons["renderings-bible"]
        XCTAssertTrue(pill.exists, "no Bible pill in the ring's heading")
        pill.tap()
        let esv = app.buttons["ESV"]
        if !esv.waitForExistence(timeout: 3) { pill.tap() }
        XCTAssertTrue(esv.waitForExistence(timeout: 5), "the pill's menu has no ESV")
        esv.tap()
        XCTAssertTrue(app.staticTexts["ESV renderings"].waitForExistence(timeout: 10), "the ring didn't switch to the ESV")
        shot("the ESV's renderings of the same word")
    }

    /// Side by side (lane renderings-side-by-side): from the line under the ring, up to three Bibles'
    /// renderings in columns, the study's own Bible always on, a fourth refused, the verses below
    /// showing each Bible's words, and Only where the English differs.
    func testSideBySideComparesUpToThreeBibles() throws {
        // Closed, with no Bibles chosen yet: the gate installs the app fresh for each class. (A launch
        // argument would pin the setting for the run, so a tap couldn't open it.)
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        try tapForCard("word-1-lovingkindness")
        XCTAssertTrue(cardWord.exists, "no card after a tap on lovingkindness")
        app.buttons["wordCard.study"].tap()
        XCTAssertTrue(app.staticTexts["NASB95 renderings"].waitForExistence(timeout: 10), "the word study didn't open")
        let way = app.buttons["wordStudy.otherBibles"]
        for _ in 0..<6 where !(way.exists && way.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(way.isHittable, "no way into Side by side under the ring")
        way.tap()
        let columns = app.descendants(matching: .any)["sideBySide.columns"]
        XCTAssertTrue(columns.waitForExistence(timeout: 5), "Side by side didn't open")
        let nasb = app.buttons["sideBySide.NASB95"], esv = app.buttons["sideBySide.ESV"]
        let niv = app.buttons["sideBySide.NIV"], bsb = app.buttons["sideBySide.BSB"]
        XCTAssertEqual(nasb.value as? String, "on")
        XCTAssertFalse(nasb.isEnabled, "the study's own Bible can't be turned off")
        XCTAssertEqual(esv.value as? String, "on")
        XCTAssertEqual(niv.value as? String, "on")
        XCTAssertFalse(bsb.isEnabled, "a fourth Bible while three are on")
        shot("side by side: NASB95, ESV, NIV")
        niv.tap()
        XCTAssertTrue(bsb.waitForEnabled(timeout: 3), "BSB not offered with two on")
        bsb.tap()
        XCTAssertEqual(bsb.value as? String, "on")
        XCTAssertEqual(niv.value as? String, "off")
        let words = app.descendants(matching: .any).matching(identifier: "sideBySide.words").firstMatch
        for _ in 0..<8 where !words.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(words.exists, "the verses below don't show the Bibles' words")
        shot("side by side: the verses below")
        let only = app.switches["sideBySide.onlyDiffering"]
        for _ in 0..<8 where !(only.exists && only.isHittable) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(only.isHittable, "no Only where the English differs")
        // The switch itself, at the row's trailing end (a tap on its label doesn't flip it on iOS).
        only.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        if only.value as? String != "1" { only.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        XCTAssertEqual(only.value as? String, "1", "Only where the English differs didn't turn on")
        for _ in 0..<8 where !words.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(words.exists, "no verse left where the English differs")
        shot("side by side: only where the English differs")
    }

    func testATapBesideAWordTakesItAndTheArrowsStepOn() throws {
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        // The space after "good": a word beside it (good, or For after it).
        try tapForCard("after-1-good")
        XCTAssertTrue(cardWord.exists, "a tap in the gap opened no card")
        XCTAssertTrue(["good", "For"].contains(cardWord.label), cardWord.label)
        let first = cardWord.label
        shot("a tap beside good: \(first)")
        app.buttons["wordCard.next"].tap()
        let expected = first == "good" ? "For" : "His"
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'wordCard.word' AND label == %@", expected)).firstMatch
            .waitForExistence(timeout: 5), "the next word isn't \(expected)")
        shot("the next word: \(expected)")
        // The card answers after stepping: still a control to query.
        XCTAssertTrue(app.buttons["wordCard.previous"].waitForExistence(timeout: 3))
    }

    /// Built from (lane word-parts): "sincere" in 1 Peter 1:22 shows ἀ- "not" and ὑποκρίνομαι, checked
    /// "Parts fit"; a tap on the tag says why (no hover on a touch screen); "fervently" shows its two
    /// steps; a part opens its own study with the card closed first, and the study's page shows its
    /// parts and the caution about parts. Needs the word-study file built since lane word-parts.
    func testSincereShowsWhatItIsBuiltFrom() throws {
        app.launchEnvironment["WOL_READER_WORDS"] = "22:sincere,22:fervently"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "1 Peter 1"
        // Verse 22 is below the first screen: read on to it, as by hand.
        app.launchEnvironment["WOL_DEMO"] = "biblescroll=21,wait"
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        try waitOnScreen("word-22-sincere")
        try tapForCard("word-22-sincere")
        XCTAssertEqual(cardWord.label, "sincere")
        let parts = app.descendants(matching: .any)["wordCard.parts"]
        XCTAssertTrue(parts.waitForExistence(timeout: 5), "no Built from on sincere's card")
        XCTAssertTrue(app.descendants(matching: .any)["wordCard.part.ἀ-"].exists, "no ἀ- part")
        let pretend = app.buttons["wordCard.part.G5271"]
        XCTAssertTrue(pretend.exists, "ὑποκρίνομαι isn't a part to tap")
        let tag = app.buttons["wordCard.partsTag"]
        XCTAssertTrue(tag.exists, "no tag on a checked word")
        XCTAssertEqual(tag.label, "Parts fit")
        tag.tap()
        XCTAssertTrue(app.staticTexts["wordCard.partsWhy"].waitForExistence(timeout: 5), "the tag's reason didn't show on a tap")
        shot("sincere: built from, and why the parts fit")

        // A part opens its own study, the card's popover gone first.
        pretend.tap()
        XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 10), "the part's study didn't open")
        // The popup on the iPad; the iPhone's study is a sheet (decision 139).
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.otherElements["wordStudyPopup"].exists, "the part's study isn't in the popup")
        }
        XCTAssertFalse(cardWord.exists, "the card stayed open over the study")
        // Its page shows its own parts, and, unchecked, the caution about parts.
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.parts"].waitForExistence(timeout: 10), "the study shows no Built from")
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.careful.parts"].exists, "no caution for unchecked parts")
        shot("ὑποκρίνομαι's study: its parts and the caution")
    }

    /// Fervently, from ἐκτενής, which is from ἐκτείνω, "to stretch out": two steps, its tag on its own line.
    func testFerventlyShowsTwoStepsBackToStretchOut() throws {
        app.launchEnvironment["WOL_READER_WORDS"] = "22:fervently"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "1 Peter 1"
        app.launchEnvironment["WOL_DEMO"] = "biblescroll=21,wait"
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        try waitOnScreen("word-22-fervently")
        try tapForCard("word-22-fervently")
        XCTAssertEqual(cardWord.label, "fervently")
        XCTAssertTrue(app.buttons["wordCard.part.G1618"].waitForExistence(timeout: 5), "fervently's first step isn't shown")
        XCTAssertTrue(app.buttons["wordCard.part.G1614"].exists, "fervently's second step (stretch out) isn't shown")
        XCTAssertEqual(app.buttons["wordCard.partsTag"].label, "Parts fit")
        shot("fervently: two steps back to stretch out")
    }

    /// Waits until a named word's target (rewritten with each layout, so after a scroll) is on screen.
    private func waitOnScreen(_ name: String) throws {
        let height = app.frame.height
        for _ in 0..<60 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2, xy[1] > 80, xy[1] < Double(height) - 80 { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("\(name) never came on screen")
    }

    func testADoubleTapStillSelectsAndOpensNoCard() throws {
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        let word = try target("word-1-everlasting")
        let menu = app.menuItems.matching(NSPredicate(format: "label BEGINSWITH %@", "Hebrew")).firstMatch
        for _ in 0..<2 where !menu.exists {
            word.doubleTap()
            _ = menu.waitForExistence(timeout: 3)
        }
        shot("everlasting double-tapped")
        XCTAssertTrue(menu.exists, "a double-tap didn't select the word and show its menu")
        sleep(1)
        XCTAssertFalse(cardWord.exists, "a double-tap opened the card too")
    }
}

private extension XCUIElement {
    /// Waits until the element is enabled (a chip freed when another is turned off).
    func waitForEnabled(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isEnabled { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return isEnabled
    }
}
