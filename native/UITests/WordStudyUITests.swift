import XCTest

/// The Greek or Hebrew of selected words, a tap away on the iPad (2026-10-07): the selection bar's
/// button opens the word study, and the words' own edit menu offers it first. Then the study's
/// ring of how the word is translated ("NASB95 renderings", or the Bible it was opened from: decision
/// 122), with the rendering here marked; and the study as a learning tool (lane word-study-learner):
/// what it means here first, its form in plain words, the grammar terms only when asked, Every use and
/// Go deeper a tap away.
/// Run on a scratch store with Scripture (TEST_RUNNER_WOL_QA_STORE) and the reference files
/// (TEST_RUNNER_WOL_REFERENCE_DIR). Screenshots of each step are attached to the result.
final class WordStudyUITests: XCTestCase {
    private var app: XCUIApplication!
    private var escapeTrace: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        letKeyboardPromptPass()
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        // Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_WORD_POPUP_ESCAPE_TRACE"] = "1"
        escapeTrace = URL(fileURLWithPath: store).appendingPathComponent("word-popup-escape.txt")
        if let escapeTrace { try? FileManager.default.removeItem(at: escapeTrace) }
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "John 2"
        app.launchArguments += ["-fontSize", "20"]
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// "Jesus" selected in John 2:2: the bar's More › Greek: Ἰησοῦς opens its study (the Greek is
    /// under More in the plain study flow, decision 105), whose ring of renderings marks "Jesus" as
    /// the rendering here.
    func testTheSelectionBarOpensTheWordStudyWithTheRenderingHereMarked() {
        app.launchEnvironment["WOL_DEMO"] = "words=2:9-14,wait,reveal"
        app.launch()
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30), "the selection bar has no More")
        let greek = app.buttons["selection-original"]
        more.tap()
        if !greek.waitForExistence(timeout: 3) { more.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(greek.waitForExistence(timeout: 5), "More has no Greek")
        XCTAssertTrue(greek.label.contains("Ἰησοῦς"), greek.label)
        shot("the selection bar's More, Greek: Ἰησοῦς")
        greek.tap()
        if !app.staticTexts["wordStudy.title"].waitForExistence(timeout: 5) { greek.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 10), "the word study didn't open")
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.verse"].firstMatch.label.hasPrefix("John 2:2"))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Jesus, ")).firstMatch.exists, "no Jesus row in the legend")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "the rendering here")).firstMatch.exists,
                      "the rendering here isn't marked")
        shot("the word study: how it's translated")
        app.swipeUp()
        app.swipeUp()
        shot("the word study: meanings and where it's used")
    }

    /// Double-tapping a word selects it and brings up its edit menu, whose first item is the
    /// word's Greek (or the verse's Greek words to choose from, for a word like "the").
    func testTheEditMenuOffersTheGreekFirst() {
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launch()
        let text = app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        sleep(2)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])  // the simulator drops the first key
        let word = text.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 160, dy: 110))
        // An edit menu's items are menu items, not buttons.
        // The word study's item ("Greek: …", or "Greek Words…"), not Greek Under (decision 121).
        // Matched in any element: paged forward, the menu shows as a list whose rows aren't menu items.
        let greek = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR label == %@", "Greek:", "Greek Words…")).firstMatch
        for _ in 0..<2 where !greek.exists {
            word.doubleTap()
            _ = greek.waitForExistence(timeout: 3)
        }
        // The menu pages (decision 121 put Greek Under first): page forward with the chevron just
        // right of the last item shown until the word study's item is on the page.
        for _ in 0..<3 where !greek.exists || !greek.isHittable {
            let shown = app.menuItems.allElementsBoundByIndex.filter(\.isHittable)
            guard let last = shown.max(by: { $0.frame.maxX < $1.frame.maxX }) else { break }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: last.frame.maxX + 16, dy: last.frame.midY)).tap()
            _ = greek.waitForExistence(timeout: 2)
        }
        shot("a word's edit menu")
        XCTAssertTrue(greek.exists, "the edit menu doesn't offer the Greek")
        // Greek Under comes first (decision 121), then Make Room and Cross References (the plain
        // study flow, decision 105), then the Greek, all before iOS's own Copy and Look Up.
        XCTAssertTrue(app.descendants(matching: .any)["Space to Write"].firstMatch.exists, "no Space to Write in the menu")
        let label = greek.label
        greek.tap()
        if label.hasPrefix("Greek:") {
            XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 10), "the word study didn't open from \(label)")
        } else {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "The Greek of John 2:")).firstMatch
                .waitForExistence(timeout: 10), "the verse's Greek words didn't open")
        }
        shot("opened from the edit menu: \(label)")
    }

    /// A whole verse selected: the bar's Greek opens the verse's words, and a word there opens its
    /// study once the popover has closed.
    func testAWholeVersesGreekWordsEachOpenTheirStudy() {
        app.launchEnvironment["WOL_DEMO"] = "select=3,wait,reveal"
        app.launch()
        // The Greek is under the bar's More (the plain study flow, decision 105).
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30), "the selection bar has no More")
        let greek = app.buttons["selection-original"]
        more.tap()
        if !greek.waitForExistence(timeout: 3) { more.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(greek.waitForExistence(timeout: 5), "More has no Greek")
        XCTAssertEqual(greek.label, "Greek words…")
        let title = app.staticTexts["The Greek of John 2:3"]
        greek.tap()
        if !title.waitForExistence(timeout: 5) { greek.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the verse's Greek words didn't open")
        shot("the Greek of John 2:3")
        let wine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "οἶνον")).firstMatch
        XCTAssertTrue(wine.exists, "no οἶνον among the words")
        wine.tap()
        XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 10), "the word study didn't open from the popover")
        XCTAssertTrue(popup.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.verse"].firstMatch.label.hasPrefix("John 2:3"))
        XCTAssertFalse(title.exists, "the popover stayed open")
        shot("οἶνος, from the popover")
    }

    /// "Repent" in Matthew 3:2 (lane word-study-learner): the study opens on the English word and
    /// what it means here, its form in plain words with no grammar term until Grammar terms is
    /// opened, and the lexicons and codes folded under Go deeper.
    func testTheWordStudyOpensOnWhatItMeansHere() {
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Matthew 3"
        app.launchEnvironment["WOL_DEMO"] = "select=2,reveal,word=G3340"
        app.launch()
        let title = app.staticTexts["wordStudy.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the word study didn't open")
        XCTAssertTrue(title.label.lowercased().contains("repent"), title.label)
        let means = app.descendants(matching: .any)["wordStudy.meansHere"].firstMatch
        XCTAssertTrue(means.exists, "no Means here")
        XCTAssertTrue(means.label.contains("Means here") || means.label.contains("MEANS HERE"), means.label)
        let plain = app.staticTexts["wordStudy.plainGrammar"]
        XCTAssertTrue(plain.exists, "no plain grammar")
        XCTAssertTrue(plain.label.hasPrefix("A command."), plain.label)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "imperative")).firstMatch.exists,
                       "a grammar term shows before Grammar terms is opened")
        shot("the word study: what it means here")
        let terms = app.buttons["wordStudy.grammarTerms"]
        terms.tap()
        let imperative = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "imperative")).firstMatch
        if !imperative.waitForExistence(timeout: 3) { terms.tap() }
        XCTAssertTrue(imperative.waitForExistence(timeout: 5), "Grammar terms didn't open")
        shot("grammar terms open")
        let deeper = app.buttons["wordStudy.goDeeper"]
        for _ in 0..<8 where !deeper.isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["wordStudy.everyUse"].exists, "no Every use")
        deeper.tap()
        let codes = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "G3340 · Greek")).firstMatch
        if !codes.waitForExistence(timeout: 3) { deeper.tap() }
        XCTAssertTrue(codes.waitForExistence(timeout: 5), "Go deeper didn't open its codes")
        XCTAssertTrue(title.exists || app.buttons["wordStudy.goDeeper"].exists, "the app stopped answering")
        shot("go deeper open")
    }
    override func tearDownWithError() throws {
        app?.terminate()
        if let escapeTrace, let trace = try? String(contentsOf: escapeTrace, encoding: .utf8) {
            let attachment = XCTAttachment(string: trace)
            attachment.name = "word study popup Escape responder trace"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCUIDevice.shared.turnToPortrait()
    }

    private var popup: XCUIElement { app.otherElements["wordStudyPopup"] }

    private func launchPopup(requiresReader: Bool = true) {
        app.launchEnvironment["WOL_WORD_POPUP"] = "G26"
        app.launch()
        XCTAssertTrue(popup.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["wordStudyPopup.close"].isHittable)
        if requiresReader { XCTAssertTrue(app.textViews.firstMatch.exists, "the Bible must remain behind the popup") }
    }

    func testTheCloseButtonDismissesTheWordStudyPopup() {
        launchPopup()
        app.buttons["wordStudyPopup.close"].tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textViews.firstMatch.isHittable, "the Bible didn't take input again")
    }

    func testTappingTheDimmedAreaDismissesTheWordStudyPopup() {
        launchPopup()
        let dim = app.buttons["wordStudyPopup.dim"]
        XCTAssertTrue(dim.exists)
        // The dim's centre is covered by the panel. Touch the exposed margin, inside its frame.
        dim.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textViews.firstMatch.isHittable)
    }

    func testOpenInNewTabKeepsTheStudyAsAReferenceTab() {
        launchPopup()
        app.buttons["wordStudyPopup.openInNewTab"].tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        let tab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.page:ref/word/G26")).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Open in New Tab didn't retain the study")
        XCTAssertTrue(app.staticTexts["wordStudy.title"].exists)
    }

    func testSearchEveryUseLeavesThePopupForAHittableSearchTab() {
        launchPopup()
        let everyUse = popup.buttons["wordStudy.everyUse"]
        let scroll = popup.scrollViews.firstMatch
        for _ in 0..<16 where !everyUse.isHittable { scroll.swipeUp() }
        XCTAssertTrue(everyUse.isHittable, "the popup has no Every use disclosure")
        everyUse.tap()
        let search = popup.buttons["wordStudy.searchEveryUse"]
        for _ in 0..<8 where !search.isHittable { scroll.swipeUp() }
        XCTAssertTrue(search.isHittable)
        search.tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 10), "Search opened behind the word study popup")
        let tab = app.buttons["tab.page:search"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertTrue(tab.isHittable)
        let field = app.textFields["original.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(field.isHittable, "the Search page is blocked")
        XCTAssertTrue(["G26", "G0026"].contains(field.value as? String ?? ""), "Search every use searched \(field.value ?? "nothing")")
        shot("Search every use, outside the dismissed popup")
    }

    func testRelatedWordsStayInThePopupWithBackAndPromoteTheVisibleWord() {
        launchPopup()
        let title = app.staticTexts["wordStudy.title"]
        let original = title.label
        let related = popup.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wordStudy.related.")).firstMatch
        let scroll = popup.scrollViews.firstMatch
        for _ in 0..<16 where !related.isHittable { scroll.swipeUp() }
        XCTAssertTrue(related.isHittable, "G26's Words like it didn't offer another word")
        let strong = String(related.identifier.dropFirst("wordStudy.related.".count))
        related.tap()
        let back = app.buttons["wordStudyPopup.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["wordStudyPopup.close"].isHittable)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.page:ref/")).firstMatch.exists)
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.label, original)
        for _ in 0..<16 where !related.isHittable { scroll.swipeUp() }
        related.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        app.buttons["wordStudyPopup.openInNewTab"].tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        let tab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.page:ref/word/" + strong)).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Open in New Tab promoted the root instead of the visible word")
        XCTAssertTrue(title.exists)
    }

    func testTheRegularPopupHasOnlyItsHeadTitleAtTheRootAndAfterFollowingAWord() {
        app.launchEnvironment["WOL_WINDOW"] = "1024x768"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        launchPopup()
        XCTAssertTrue(app.buttons["wordStudyPopup.dim"].exists, "this regression needs the regular-width popup")
        func assertOnlyHeadTitle(file: StaticString = #filePath, line: UInt = #line) {
            let titles = popup.staticTexts.matching(NSPredicate(format: "label == %@", "Word study"))
            XCTAssertEqual(titles.count, 1, "a page's navigation title leaked into the popup", file: file, line: line)
            XCTAssertEqual(titles.firstMatch.identifier, "wordStudyPopup.title", file: file, line: line)
            // UIKit can expose a navigation bar beside the SwiftUI accessibility container.
            // Count its titles in the popup's actual rectangle too, where the stray label was seen.
            let titlesInFrame = app.staticTexts.matching(NSPredicate(format: "label == %@", "Word study"))
                .allElementsBoundByIndex.filter { !$0.frame.isEmpty && popup.frame.contains($0.frame) }
            XCTAssertEqual(titlesInFrame.count, 1, "a native title overlaps the popup outside its accessibility container", file: file, line: line)
            XCTAssertTrue(app.buttons["wordStudyPopup.close"].isHittable, file: file, line: line)
        }
        assertOnlyHeadTitle()
        let related = popup.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wordStudy.related.")).firstMatch
        let scroll = popup.scrollViews.firstMatch
        for _ in 0..<16 where !related.isHittable { scroll.swipeUp() }
        XCTAssertTrue(related.isHittable)
        related.tap()
        let back = app.buttons["wordStudyPopup.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        assertOnlyHeadTitle()
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        assertOnlyHeadTitle()
        shot("the popup head is its only Word study title")
    }

    func testAPassageChosenInsideThePopupClosesItAndReturnsToTheReader() {
        launchPopup()
        let use = popup.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wordStudy.use.")).firstMatch
        let scroll = popup.scrollViews.firstMatch
        for _ in 0..<16 where !use.isHittable { scroll.swipeUp() }
        XCTAssertTrue(use.isHittable, "no passage under Where else it's used")
        use.tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textViews.firstMatch.isHittable, "the passage didn't open in the reader")
    }

    func testAWordInTheWordsTabOpensThePopupAndLeavesTheListInPlace() {
        app.launchEnvironment["WOL_DEMO"] = "select=2,reveal,jump=study-words"
        app.launch()
        let chip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "originalWords.word.")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 30), "the Words tab has no word chips")
        chip.tap()
        XCTAssertTrue(popup.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["wordStudyPopup.openInNewTab"].isHittable)
        XCTAssertTrue(app.descendants(matching: .any)["wordStudy.verse"].firstMatch.label.hasPrefix("John 2:2"))
        app.buttons["wordStudyPopup.close"].tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        XCTAssertTrue(chip.isHittable, "the Words list was replaced by another study pane")
    }

    // MARK: A person's or place's page, and Search the Greek and Hebrew (lane old-findings)

    /// The system's Back over a page pushed in a tab's stack.
    private var pageBack: XCUIElement {
        let named = app.navigationBars.buttons["BackButton"]
        return named.exists ? named : app.navigationBars.buttons.firstMatch
    }

    /// Jerusalem's page in its tab (DebugScene's `atlas-place`), scrolled until `wanted` shows: the
    /// page is a lazy list, with Where it was above its chips. Returns the scroll, a step at a time.
    /// A skip (a failure under the release gate) says which reference file isn't in the simulator.
    private func openJerusalem(until wanted: XCUIElement, missing: String) throws -> () -> Void {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("A page's tab is the iPad's; the iPhone has the sheet") }
        app.launchEnvironment["WOL_DEMO"] = "wait,atlas-place=Jerusalem"
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app didn't open on the Bible")
        let tab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.page:ref/place/")).firstMatch
        guard tab.waitForExistence(timeout: 15) else {
            throw ReleaseGate.skip("No place named Jerusalem: people.sqlite3 isn't among the reference files (TEST_RUNNER_WOL_REFERENCE_DIR)")
        }
        let named = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Named in ")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 10), "Jerusalem's page didn't open in its tab")
        // Dragged where the page's first lines were: they scroll out of the list, so their place is kept.
        let top = named.frame, window = app.windows.firstMatch.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = min(top.midY + 340, window.maxY - 80)
        let scroll = {
            origin.withOffset(CGVector(dx: top.midX, dy: from))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: top.midX, dy: from - 300)))
        }
        for _ in 0..<10 where !(wanted.exists && wanted.isHittable) { scroll() }
        guard wanted.exists else { throw ReleaseGate.skip(missing) }
        return scroll
    }

    /// W1: a dictionary's chip on a person's or place's page opens that dictionary's article, and one
    /// Back returns to the page. The chips were links in one row of the page's list, and a tap on the
    /// iPad followed every one: the last dictionary's article showed, with a Back for each beneath it.
    func testADictionaryChipOnAPlacesPageOpensThatDictionaryOnce() throws {
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reference.dictionary."))
        let scroll = try openJerusalem(until: chips.firstMatch,
                                       missing: "No dictionary has an article named Jerusalem: library.sqlite3 isn't among the reference files")
        // A dictionary whose article says its name, and never the row's last (what the old fault left on top).
        let known = [("smith", "Smith"), ("easton", "Easton"), ("isbe", "International Standard"), ("ats", "American Tract")]
        guard chips.count > 1, let pick = known.first(where: { app.buttons["reference.dictionary." + $0.0].exists }) else {
            throw ReleaseGate.skip("Jerusalem needs two dictionaries’ chips, one of them Smith, Easton, ISBE or ATS")
        }
        let chip = app.buttons["reference.dictionary." + pick.0]
        for _ in 0..<3 where !chip.isHittable { scroll() }
        shot("Jerusalem: In the Bible dictionaries")
        chip.tap()
        // Only an article's page has the Topic Guide's chip.
        let article = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Topic Guide on")).firstMatch
        if !article.waitForExistence(timeout: 5), chip.exists, chip.isHittable { chip.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(article.waitForExistence(timeout: 10), "the chip opened no article")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", pick.1)).firstMatch.exists,
                      "the article isn't \(pick.1)’s: the tap followed more than its own chip")
        shot("the article the chip opened")
        pageBack.tap()
        XCTAssertTrue(article.waitForNonExistence(timeout: 5), "one Back left another article showing: more than one page was pushed")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "one Back didn't return to Jerusalem's page")
        XCTAssertTrue(chip.isHittable, "Jerusalem's page doesn't answer")
    }

    /// W1: a related chip (a place's Events, a person's family) opens its one page too, with one Back.
    func testARelatedChipOnAPlacesPageOpensOnePage() throws {
        let related = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reference.related."))
        let dictionary = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reference.dictionary.")).firstMatch
        let scroll = try openJerusalem(until: related.firstMatch, missing: "Jerusalem has no events in people.sqlite3")
        guard related.count > 1 else { throw ReleaseGate.skip("Jerusalem’s Events needs two chips in its row") }
        let chip = app.buttons[related.firstMatch.identifier]
        let name = chip.label
        for _ in 0..<3 where !chip.isHittable { scroll() }
        shot("Jerusalem: Events")
        chip.tap()
        // The page pushed is the chip's own: its name in the bar.
        let title = app.navigationBars[name]
        if !title.waitForExistence(timeout: 5), chip.exists, chip.isHittable { chip.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the chip didn't open \(name): the tap followed more than its own chip")
        XCTAssertFalse(dictionary.exists, "Jerusalem's page is still in front")
        shot("the event the chip opened")
        pageBack.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "one Back didn't return to Jerusalem's page: more than one page was pushed")
        XCTAssertTrue(chip.isHittable, "Jerusalem's page doesn't answer")
    }

    /// W3: clearing the field of Search the Greek and Hebrew brings the Try examples back (the last
    /// results stayed under an empty field), and the empty field shows the first of them, a search
    /// that finds something.
    func testClearingTheGreekSearchFieldBringsTheTryExamplesBack() throws {
        app.launchEnvironment["WOL_DEMO"] = "wait,original="
        app.launch()
        let field = app.textFields["original.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "Search the Greek and Hebrew didn't open")
        let first = "G25 aorist in John"
        XCTAssertEqual(field.placeholderValue ?? field.value as? String, first, "the empty field doesn't show the first Try example")
        let example = app.buttons["original.example." + first]
        XCTAssertTrue(example.waitForExistence(timeout: 10), "no Try examples under the empty field")
        example.tap()
        let total = app.descendants(matching: .any)["original.total"].firstMatch
        if !total.waitForExistence(timeout: 8), example.exists, example.isHittable { example.tap() }  // the first touch after launch can be lost
        guard total.waitForExistence(timeout: 20) else {
            if app.descendants(matching: .any)["original.problem"].firstMatch.exists {
                throw ReleaseGate.skip("The word data isn't here: wordstudy.sqlite3 isn't among the reference files")
            }
            return XCTFail("the Try example found nothing to show")
        }
        XCTAssertTrue(example.waitForNonExistence(timeout: 5), "the Try examples stayed with the results")
        XCTAssertEqual(field.value as? String, first)
        shot("a Try example's results")
        // The cursor at the field's end, then a delete for each character.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: first.count))
        XCTAssertTrue(example.waitForExistence(timeout: 10), "clearing the field didn't bring the Try examples back")
        XCTAssertFalse(total.exists, "the last search's results stayed under an empty field")
        XCTAssertTrue(field.isHittable, "the search doesn't answer")
        shot("the field cleared: the Try examples again")
    }

    func testTheCompactIPadWindowUsesTheReferenceSheet() {
        // DebugScene.Window offers this room and compact size class to RootView, outside the host.
        app.launchEnvironment["WOL_WINDOW"] = "390x700"
        launchPopup(requiresReader: false)
        XCTAssertFalse(app.buttons["wordStudyPopup.dim"].exists, "compact width must use the sheet")
        app.buttons["wordStudyPopup.close"].tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textViews.firstMatch.exists)
    }

}
