import XCTest

/// A strip's room (Model/StripRoom.swift, lane Tidy strips): tabs never squeezed below a readable
/// width, the front one whole in its strip, scrolling exactly when they don't fit, the pill after
/// the front tab. Until the lane, up to eight tabs shared a strip at any width (on the iPad of
/// 2026-10-23 four tabs had about 75 points in a 335-point tile) and only more than eight scrolled.
final class StripRoomTests: XCTestCase {
    private let four = ["bible", "today", "prayer", "memory"]

    /// Worked out from what the strip draws, so a tile moved or a window resized moves its tabs.
    func testATabsFaceFollowsItsScrollAndTheWidthsTheStripDraws() {
        let scroll = CGRect(x: 962, y: 2, width: 260, height: 44)
        XCTAssertEqual(StripRoom.faces(tabs: ["study"], widths: [260], scroll: scroll, offset: 0),
                       ["study": CGRect(x: 962, y: 2, width: 260, height: 44)])
        let faces = StripRoom.faces(tabs: ["a", "b", "c"], widths: [210, 100, 120], scroll: scroll, offset: 30)
        XCTAssertEqual(faces["a"], CGRect(x: 932, y: 2, width: 210, height: 44))
        XCTAssertEqual(faces["b"], CGRect(x: 932 + 210 + StripRoom.gap, y: 2, width: 100, height: 44))
        XCTAssertEqual(faces["c"], CGRect(x: 932 + 210 + 100 + 2 * StripRoom.gap, y: 2, width: 120, height: 44))
    }

    func testTabsThatFitShareTheRoomUpToTheirWidest() {
        let room = StripRoom(width: 1400, tabs: ["bible", "study", "today"], front: "bible", controls: 2)
        XCTAssertEqual(room.widths, [210, 260, 260])
        XCTAssertFalse(room.scrolls)
        XCTAssertEqual(room.shown, room.content, "the scroll as wide as its tabs: the rest is the strip's empty part")
        XCTAssertLessThan(room.shown, room.room)
    }

    func testNoTabIsSqueezedBelowItsReadableWidthAndTheFrontStaysWhole() {
        for width in stride(from: CGFloat(280), through: 900, by: 20) {
            for count in 1...12 {
                let tabs = ["bible"] + (0..<(count - 1)).map { "page:t\($0)" }
                for front in [tabs.first!, tabs.last!] {
                    for lead in [CGFloat(0), 122] {
                        let room = StripRoom(width: width, lead: lead, tabs: tabs, front: front, controls: 2, pill: true, sign: true)
                        let place = "\(count) tabs in \(width) (lead \(lead), front \(front))"
                        XCTAssertEqual(room.widths.count, tabs.count, place)
                        for (id, w) in zip(tabs, room.widths) where id != front {
                            XCTAssertGreaterThanOrEqual(w, StripRoom.tabMin, place)
                            XCTAssertLessThanOrEqual(w, StripRoom.widest(id), place)
                        }
                        let frontWidth = room.widths[tabs.firstIndex(of: front)!]
                        XCTAssertLessThanOrEqual(frontWidth, room.room + 0.01, "the front tab never wider than its strip: " + place)
                        XCTAssertGreaterThanOrEqual(frontWidth, min(StripRoom.frontMin, room.room) - 0.01, place)
                        XCTAssertEqual(room.scrolls, room.content > room.room + 0.5, place)
                        XCTAssertLessThanOrEqual(room.shown, room.room + 0.01, place)
                        XCTAssertGreaterThan(room.shown, 0, place)
                        XCTAssertGreaterThanOrEqual(room.room, StripRoom.drawnMin, "a tab is never drawn narrower than its mark and a few letters: " + place)
                        // Everything in the strip fits its width whenever the width allows a drawn tab.
                        let gap = StripRoom.gap
                        let fixed = 2 * StripRoom.inset + lead + gap + StripRoom.emptyMin + 2 * (BookTabs.height + gap)
                            + (room.pill > 0 ? room.pill + gap : 0) + (room.signs ? StripRoom.sign + gap : 0)
                        if width - fixed + (room.pill > 0 ? room.pill + gap : 0) + (room.signs ? StripRoom.sign + gap : 0) >= StripRoom.drawnMin {
                            XCTAssertLessThanOrEqual(fixed + room.shown, width + 0.5, "the strip's parts spill past its edges: " + place)
                        }
                    }
                }
            }
        }
    }

    /// The iPad of 2026-10-23: three tiles across a 13-inch iPad in landscape, the first with the
    /// sidebar closed (the window's controls and the sidebar's button before its tabs).
    func testThreeTilesOfFourTabsEachScrollRatherThanSqueeze() {
        let lead = 72 + 3 + BookTabs.height + 3
        let first = StripRoom(width: 335, lead: lead, tabs: four, front: "bible", controls: 2, pill: true, sign: true)
        XCTAssertTrue(first.scrolls)
        XCTAssertTrue(first.widths.allSatisfy { $0 >= min(StripRoom.tabMin, first.room) })
        let second = StripRoom(width: 338, tabs: ["study", "page:search", "page:clippings", "page:sermons"], front: "page:sermons", controls: 1)
        XCTAssertTrue(second.scrolls)
        XCTAssertEqual(second.widths.last, min(StripRoom.frontMin, second.room))
        XCTAssertTrue(second.widths.dropLast().allSatisfy { $0 >= StripRoom.tabMin })
    }

    func testEightTabsScrollToo() {
        // Until the lane only a ninth tab made a strip scroll.
        let eight = ["bible"] + (0..<7).map { "page:t\($0)" }
        let room = StripRoom(width: 600, tabs: eight, front: "bible", controls: 2)
        XCTAssertTrue(room.scrolls)
        XCTAssertTrue(room.widths.allSatisfy { $0 >= StripRoom.tabMin })
    }

    func testThePillTakesWhatTheFrontTabLeavesDownToItsIcon() {
        let wide = StripRoom(width: 1200, tabs: four, front: "bible", controls: 2, pill: true)
        XCTAssertEqual(wide.pill, StripRoom.pillMax)
        let narrow = StripRoom(width: 335, tabs: four, front: "bible", controls: 2, pill: true)
        XCTAssertGreaterThanOrEqual(narrow.room, StripRoom.frontMin, "the front tab's least comes before the pill")
        XCTAssertGreaterThanOrEqual(narrow.pill, BookTabs.height)
        XCTAssertLessThan(narrow.pill, StripRoom.pillMax)
        // 140 points for the tabs and the pill: the pill is its icon alone.
        let tail = StripRoom.gap + StripRoom.emptyMin + 2 * (BookTabs.height + StripRoom.gap)
        let icon = StripRoom(width: 140 + 2 * StripRoom.inset + tail, tabs: four, front: "bible", controls: 2, pill: true)
        XCTAssertEqual(icon.pill, BookTabs.height, "its icon alone")
        XCTAssertGreaterThanOrEqual(icon.room, StripRoom.drawnMin)
        // No room even for its icon beside a drawn tab: the pill gives way, the controls stay inside.
        let tiny = StripRoom(width: 280, lead: 122, tabs: four, front: "bible", controls: 2, pill: true)
        XCTAssertEqual(tiny.pill, 0, "the pill gives way")
        XCTAssertEqual(StripRoom(width: 1200, tabs: four, front: "bible", controls: 2).pill, 0)
    }

    func testTheActiveTilesSignTakesItsRoomOnlyWhenTheStripScrolls() {
        let fits = StripRoom(width: 1400, tabs: four, front: "bible", controls: 2, sign: true)
        XCTAssertFalse(fits.signs)
        let scrolls = StripRoom(width: 400, tabs: four, front: "memory", controls: 2, sign: true)
        XCTAssertTrue(scrolls.signs)
        let unsigned = StripRoom(width: 400, tabs: four, front: "memory", controls: 2)
        XCTAssertEqual(scrolls.room, unsigned.room - StripRoom.sign - StripRoom.gap, accuracy: 0.01)
    }

    /// Lane tiles-slim: a tile is slim by the room it's given, a stacked one on the 13-inch iPad and not one at full height.
    func testATileIsSlimByItsGivenFrame() {
        let strip: CGFloat = 46
        let stacked = ["a": CGRect(x: 0, y: 0, width: 1366, height: 490), "b": CGRect(x: 0, y: 496, width: 1366, height: 490)]
        XCTAssertEqual(Tiles.slim(stacked, strip: strip), ["a", "b"])
        let beside = ["a": CGRect(x: 0, y: 0, width: 680, height: 980), "b": CGRect(x: 686, y: 0, width: 680, height: 980)]
        XCTAssertEqual(Tiles.slim(beside, strip: strip), [])
        let mixed = ["a": CGRect(x: 0, y: 0, width: 680, height: 980), "b": CGRect(x: 686, y: 0, width: 680, height: 490)]
        XCTAssertEqual(Tiles.slim(mixed, strip: strip), ["b"])
        // Exactly the line, and no room yet.
        XCTAssertEqual(Tiles.slim(["a": CGRect(x: 0, y: 0, width: 800, height: Tiles.slimPage + strip)], strip: strip), [])
        XCTAssertEqual(Tiles.slim(["a": CGRect(x: 0, y: 0, width: 800, height: 0)], strip: strip), [])
    }
}
