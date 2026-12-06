import XCTest

/// The sidebar by purpose (lane w1-navigation, SidebarPlan): Read, Write, Practice, Find, and
/// Housekeeping folded at the foot. On a study with notebooks, topic studies, sermons and tags the
/// list is taller than the window, so Memory, Search, Clippings and Layouts sit under its bottom edge
/// until the list is scrolled, and the list keeps where it was scrolled to the next time it shows
/// (the w1-wave release gate, 2026-11-28: six classes asked for a row that was in the sidebar, just
/// not on screen). These helpers scroll the sidebar's own list, the way a person would, until the
/// row is on screen; what each test then checks of the row is unchanged.
extension XCUIApplication {
    /// The sidebar's list: SwiftUI's sidebar list ("Sidebar"), else the collection holding the plan's
    /// rows (`<place>.sidebar`, `rail.…`), whichever of them is on screen.
    var sidebarList: XCUIElement {
        let named = collectionViews.matching(NSPredicate(format: "label == 'Sidebar'")).firstMatch
        if named.exists { return named }
        return collectionViews.containing(NSPredicate(format:
            "identifier BEGINSWITH 'rail.' OR (identifier ENDSWITH '.sidebar' AND identifier != 'tabs.sidebar')")).firstMatch
    }

    /// The sidebar is showing (its list on screen), wherever it's scrolled to.
    var sidebarShows: Bool {
        let list = sidebarList
        return list.exists && list.isHittable
    }

    /// Scrolls the showing sidebar until `row` is on screen and can be tapped: down first (the rows
    /// below the fold), then back up (a list left scrolled down by an earlier step). Slow swipes on
    /// the list itself, so no row is skipped past and none is tapped by the drag. True once it's there.
    @discardableResult
    func scrollSidebar(to row: XCUIElement) -> Bool {
        func there() -> Bool { row.exists && row.isHittable }
        if there() { return true }
        let list = sidebarList
        guard list.waitForExistence(timeout: 4) else { return there() }
        for _ in 0..<8 where !there() {
            list.swipeUp(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        for _ in 0..<12 where !there() {
            list.swipeDown(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        return there()
    }

    /// Housekeeping open (it starts folded at the sidebar's foot), scrolled to first.
    func openSidebarHousekeeping() {
        let fold = buttons["rail.fold.Housekeeping"].firstMatch
        guard scrollSidebar(to: fold) else { return }
        if fold.value as? String == "Folded" { fold.tap() }
    }
}
