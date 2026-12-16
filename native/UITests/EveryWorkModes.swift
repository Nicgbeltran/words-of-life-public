import XCTest

/// Every Source on This Verse's modes (At a glance, Every source, Everything): a row of named
/// buttons where the head has room, else one menu named for the mode showing (lane Everything
/// beside). Tests ask for a mode by its saved name and take whichever the width gives.
extension XCUIApplication {
    /// Whether the head shows its modes at all, as the row or as the menu.
    func everyWorkModesShow(timeout: TimeInterval = 10) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if buttons["every-work-glance"].exists || descendants(matching: .any)["every-work-mode"].exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        return false
    }

    /// Turns the tab to "glance", "every" or "everything". False when the head offers neither way.
    @discardableResult
    func showEveryWorkMode(_ mode: String) -> Bool {
        guard everyWorkModesShow() else { return false }
        let named = buttons["every-work-\(mode)"]
        if named.exists { named.tap(); return true }
        let menu = descendants(matching: .any)["every-work-mode"].firstMatch
        guard menu.exists else { return false }
        menu.tap()
        let item = buttons["every-work-menu-\(mode)"]
        if !item.waitForExistence(timeout: 3) { menu.tap() }  // the first touch after launch can be dropped
        guard item.waitForExistence(timeout: 3) else { return false }
        item.tap()
        return true
    }

    /// The commentary tab's Every source, Verse by verse or Everything ("every-work",
    /// "verse-by-verse", "everything"): its chip, or the same line of the head's Show menu.
    @discardableResult
    func showFromCommentaryTab(_ what: String, timeout: TimeInterval = 10) -> Bool {
        let chip = buttons["column-\(what)"]
        let menu = descendants(matching: .any)["column-show"].firstMatch
        let end = Date().addingTimeInterval(timeout)
        while !chip.exists && !menu.exists && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        if chip.exists { chip.tap(); return true }
        guard menu.exists else { return false }
        menu.tap()
        let item = buttons["column-show-\(what)"]
        if !item.waitForExistence(timeout: 3) { menu.tap() }
        guard item.waitForExistence(timeout: 3) else { return false }
        item.tap()
        return true
    }
}
