import SwiftUI
import XCTest

/// Lane prayer-plain: the Prayer list's key gate (W1-08) and the day Add to today’s session writes (W1-19).
@MainActor final class PrayerPlainTests: XCTestCase {
    func testListKeysActOnlyWhileTheListHasFocus() {
        for key: Character in ["e", "p", "/", KeyEquivalent.downArrow.character, KeyEquivalent.return.character] {
            XCTAssertNil(PrayerUI.listKey(key, listFocused: false, hasSelection: true, canEdit: true),
                         "\(key) typed outside the list belongs to whatever has focus")
        }
    }

    func testEditPrayedAndDetailNeedASelectedRequest() {
        XCTAssertNil(PrayerUI.listKey("e", listFocused: true, hasSelection: false, canEdit: true))
        XCTAssertNil(PrayerUI.listKey("p", listFocused: true, hasSelection: false, canEdit: true))
        XCTAssertNil(PrayerUI.listKey(KeyEquivalent.return.character, listFocused: true, hasSelection: false, canEdit: true))
        XCTAssertNil(PrayerUI.listKey("e", listFocused: true, hasSelection: true, canEdit: false), "A note's prayer has no request to edit")
    }

    func testTheListKeysKeepTheirActionsWhenTheListHasFocus() {
        XCTAssertEqual(PrayerUI.listKey(KeyEquivalent.downArrow.character, listFocused: true, hasSelection: false, canEdit: false), .next)
        XCTAssertEqual(PrayerUI.listKey(KeyEquivalent.upArrow.character, listFocused: true, hasSelection: false, canEdit: false), .previous)
        XCTAssertEqual(PrayerUI.listKey(KeyEquivalent.return.character, listFocused: true, hasSelection: true, canEdit: true), .detail)
        XCTAssertEqual(PrayerUI.listKey("e", listFocused: true, hasSelection: true, canEdit: true), .edit)
        XCTAssertEqual(PrayerUI.listKey("p", listFocused: true, hasSelection: true, canEdit: true), .prayed)
        XCTAssertEqual(PrayerUI.listKey("/", listFocused: true, hasSelection: false, canEdit: false), .search)
        XCTAssertNil(PrayerUI.listKey("x", listFocused: true, hasSelection: true, canEdit: true))
    }

    func testAddToTodayWritesOnlyToTheDayTheCardShows() {
        XCTAssertEqual(PrayerUI.addToTodayDay(current: "2026-10-12", shown: "2026-10-12"), "2026-10-12")
        XCTAssertNil(PrayerUI.addToTodayDay(current: "2026-10-13", shown: "2026-10-12"), "Midnight passed: reload, don't add")
        XCTAssertNil(PrayerUI.addToTodayDay(current: "", shown: ""))
    }
}
