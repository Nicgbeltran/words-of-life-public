import XCTest

/// Where a dragged tab lands (lane Tab drop zones, Model/TileDrop.swift): a tile's quarters with the
/// nearest side in a corner, its middle adding to its tabs, a strip's place between two tabs, the
/// place held a little past its border, a compact window's one tile, refusals shown first, what the
/// zone shows and says, and which tabs may leave for a window of their own.
final class TileDropTests: XCTestCase {
    let bible = Tiles.Tab.bible, study = Tiles.Tab.study
    let henry = "commentary:matthew-henry", owen = "book:owen"
    let room = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let strip: CGFloat = 34

    /// The Bible and a commentary on the left (800 wide), Notes on the right (400).
    func tiles() -> (Tiles, [String: CGRect], left: String, right: String) {
        let left = Tiles.Tile(tabs: [bible, henry])
        let right = Tiles.Tile(tabs: [study])
        let t = Tiles(root: .split(.columns, [.leaf(left), .leaf(right)], [2.0 / 3, 1.0 / 3]), active: left.id)
        let frames = [left.id: CGRect(x: 0, y: 0, width: 800, height: 800), right.id: CGRect(x: 801, y: 0, width: 399, height: 800)]
        return (t, frames, left.id, right.id)
    }

    func faces(_ left: String) -> [String: CGRect] {
        [bible: CGRect(x: 10, y: 2, width: 180, height: 30), henry: CGRect(x: 193, y: 2, width: 180, height: 30),
         study: CGRect(x: 811, y: 2, width: 120, height: 30)]
    }

    func drop(_ t: Tiles, _ frames: [String: CGRect], _ p: CGPoint, previous: Tiles.Drop = .none, edges: Bool = true,
              moving: String? = nil) -> Tiles.Drop {
        t.drop(at: p, room: room, frames: frames, faces: faces(""), stripHeight: strip, moving: moving ?? henry,
               previous: previous, edges: edges, slack: 14)
    }

    func testEachQuarterOfATileMakesATileOnThatSideAndTheMiddleAddsToItsTabs() {
        let (t, frames, left, _) = tiles()
        // The left tile's page: x 0…800, y 34…800.
        XCTAssertEqual(drop(t, frames, CGPoint(x: 100, y: 400)), .edge(left, .left))
        XCTAssertEqual(drop(t, frames, CGPoint(x: 700, y: 400)), .edge(left, .right))
        XCTAssertEqual(drop(t, frames, CGPoint(x: 400, y: 100)), .edge(left, .top))
        XCTAssertEqual(drop(t, frames, CGPoint(x: 400, y: 750)), .edge(left, .bottom))
        XCTAssertEqual(drop(t, frames, CGPoint(x: 400, y: 400)), .strip(left, nil), "the middle: its tabs")
    }

    func testInACornerTheNearestSideWins() {
        let (t, frames, left, _) = tiles()
        // 20 points from the left, 100 from the top of the page: nearer the left.
        XCTAssertEqual(drop(t, frames, CGPoint(x: 20, y: 134)), .edge(left, .left))
        // 150 from the left, 30 below the strip: nearer the top (150/800 > 30/766).
        XCTAssertEqual(drop(t, frames, CGPoint(x: 150, y: 64)), .edge(left, .top))
    }

    func testOverAStripItGoesBetweenTheTabsEitherSideOfThePointer() {
        let (t, frames, left, right) = tiles()
        XCTAssertEqual(drop(t, frames, CGPoint(x: 50, y: 15)), .strip(left, 0))
        XCTAssertEqual(drop(t, frames, CGPoint(x: 200, y: 15)), .strip(left, 1))
        XCTAssertEqual(drop(t, frames, CGPoint(x: 600, y: 15)), .strip(left, 2), "after the last")
        XCTAssertEqual(drop(t, frames, CGPoint(x: 1100, y: 15)), .strip(right, 1))
    }

    func testThePlaceHoldsALittlePastItsBorderThenGivesWay() {
        let (t, frames, left, _) = tiles()
        // The left quarter ends at x = 200. Just past it, the left edge holds; well past it, the middle.
        let held = drop(t, frames, CGPoint(x: 210, y: 400), previous: .edge(left, .left))
        XCTAssertEqual(held, .edge(left, .left), "held 10 points past its border")
        XCTAssertEqual(drop(t, frames, CGPoint(x: 210, y: 400)), .strip(left, nil), "without it, the middle")
        XCTAssertEqual(drop(t, frames, CGPoint(x: 230, y: 400), previous: .edge(left, .left)), .strip(left, nil),
                       "30 points past, it gives way")
        // Along a strip the place between two tabs still follows the pointer while it holds.
        XCTAssertEqual(drop(t, frames, CGPoint(x: 600, y: 40), previous: .strip(left, 0)), .strip(left, 2))
    }

    func testAHeldSideGivesWayInACornerToTheNearerSide() {
        // Codex, branch round 1: the held left edge spanned the page's whole height, so moving down
        // the left side into the bottom-left corner still split left.
        let (t, frames, left, _) = tiles()
        // (Above the window's own bottom band, which offers a tile the whole width: lane TABS.)
        XCTAssertEqual(drop(t, frames, CGPoint(x: 100, y: 776), previous: .edge(left, .left)), .edge(left, .bottom))
        // Near the corner's diagonal it still holds.
        XCTAssertEqual(drop(t, frames, CGPoint(x: 30, y: 778), previous: .edge(left, .left)), .edge(left, .left))
    }

    func testACompactWindowsOneTileTakesItAnywhereOnItsPage() {
        let (t, frames, left, _) = tiles()
        XCTAssertEqual(drop(t, frames, CGPoint(x: 20, y: 400), edges: false), .strip(left, nil))
    }

    func testOutsideTheTilesIsNowhere() {
        let (t, frames, _, _) = tiles()
        XCTAssertEqual(drop(t, frames, CGPoint(x: -30, y: 400)), .none)
        XCTAssertEqual(drop(t, frames, CGPoint(x: 600, y: 900)), .none)
    }

    func testAPlaceThatCantTakeItSaysSoBeforeTheDrop() {
        let (t, _, left, right) = tiles()
        XCTAssertNil(t.refusal(of: .edge(left, .right), moving: henry))
        XCTAssertEqual(t.refusal(of: .edge(right, .left), moving: study), "It’s this tile’s only tab")
        XCTAssertNil(t.refusal(of: .strip(right, nil), moving: study))
        var six = t
        for i in 0..<4 { six.openInNewTile("book:b\(i)", beside: six.tiles[0].id, edge: .right) }
        XCTAssertEqual(six.tiles.count, Tiles.most)
        XCTAssertEqual(six.refusal(of: .edge(left, .bottom), moving: henry), "A window holds 6 tiles at most")
        XCTAssertNil(six.refusal(of: .strip(right, nil), moving: henry), "its tabs still take it")
    }

    func testTheZoneShowsWhatTheDropWillLookLikeAndNamesIt() {
        let (t, frames, left, _) = tiles()
        XCTAssertEqual(t.preview(of: .edge(left, .right), frames: frames, stripHeight: strip),
                       CGRect(x: 400, y: 34, width: 400, height: 766), "the half a new tile takes")
        XCTAssertEqual(t.preview(of: .edge(left, .top), frames: frames, stripHeight: strip),
                       CGRect(x: 0, y: 34, width: 800, height: 383))
        XCTAssertEqual(t.preview(of: .strip(left, nil), frames: frames, stripHeight: strip), frames[left], "the tile it joins")
        XCTAssertEqual(t.preview(of: .strip(left, 1), frames: frames, stripHeight: strip), CGRect(x: 0, y: 0, width: 800, height: 34))
        XCTAssertNil(t.preview(of: .newWindow, frames: frames, stripHeight: strip))
        XCTAssertEqual(Tiles.label(of: .edge(left, .right)), "New tile on the right")
        XCTAssertEqual(Tiles.label(of: .strip(left, nil)), "Add to this tile’s tabs")
        XCTAssertEqual(Tiles.label(of: .newWindow), "Open in a new window")
        XCTAssertNil(Tiles.label(of: .strip(left, 0)), "between two tabs, the gap says it")
    }

    func testAWindowPlaceCarryingATabRoundTripsAndAnOlderOneStillReads() throws {
        var place = WindowPlace(book: "John", chapter: 3)
        place.tab = owen
        place.token = "a"
        let back = try JSONDecoder().decode(WindowPlace.self, from: JSONEncoder().encode(place))
        XCTAssertEqual(back, place)
        var again = place
        again.token = "b"
        XCTAssertNotEqual(again, place, "a second move of the same work is a new window")
        let old = try JSONDecoder().decode(WindowPlace.self, from: Data(#"{"book":"John","chapter":3}"#.utf8))
        XCTAssertNil(old.tab)
    }

    // MARK: Lane Tab drag: the tab rides in the strip (Tiles.travel)

    /// One tile of four 100-wide tabs, 3 apart, from x 10 (a, b, c, d), and a second tile of two.
    func row() -> (Tiles, [String: CGRect], [String: CGRect], one: String, two: String) {
        let one = Tiles.Tile(tabs: ["book:a", "book:b", "book:c", "book:d"])
        let two = Tiles.Tile(tabs: ["book:e", "book:f"])
        let t = Tiles(root: .split(.columns, [.leaf(one), .leaf(two)], [0.6, 0.4]), active: one.id)
        let frames = [one.id: CGRect(x: 0, y: 0, width: 720, height: 800), two.id: CGRect(x: 721, y: 0, width: 479, height: 800)]
        var faces: [String: CGRect] = [:]
        for (i, id) in one.tabs.enumerated() { faces[id] = CGRect(x: 10 + CGFloat(i) * 103, y: 2, width: 100, height: 30) }
        for (i, id) in two.tabs.enumerated() { faces[id] = CGRect(x: 731 + CGFloat(i) * 103, y: 2, width: 100, height: 30) }
        return (t, frames, faces, one.id, two.id)
    }

    /// Held by its middle (50, 15 inside its face).
    let grab = CGPoint(x: 50, y: 15)

    func testItsOwnPlaceClosesUpAndTheFaceRidesInTheRowAtThePointer() throws {
        let (t, frames, faces, one, _) = row()
        // b (laid out at 113) held by its middle and not moved yet: its place, the face where it was.
        let still = try XCTUnwrap(t.travel(at: CGPoint(x: 163, y: 17), grab: grab, moving: "book:b", in: one, frames: frames, faces: faces))
        XCTAssertEqual(still.face, CGRect(x: 113, y: 2, width: 100, height: 30))
        XCTAssertEqual(still.index, 2, "before c: where it was (the index Tiles.move takes)")
        XCTAssertEqual(still.slides["book:c"], 0, "c stays: the gap is where b was")
        // 30 points right, below the row: the face moves along the row only, its top on the row.
        let moved = try XCTUnwrap(t.travel(at: CGPoint(x: 193, y: 40), grab: grab, moving: "book:b", in: one, frames: frames, faces: faces))
        XCTAssertEqual(moved.face, CGRect(x: 143, y: 2, width: 100, height: 30))
        XCTAssertNil(moved.slides["book:b"], "the tab moved has no place of its own in the row")
    }

    func testANeighbourGivesWayAfterHalfATabEitherWay() throws {
        let (t, frames, faces, one, _) = row()
        func index(_ x: CGFloat, _ tab: String) throws -> Int {
            try XCTUnwrap(t.travel(at: CGPoint(x: x, y: 17), grab: grab, moving: tab, in: one, frames: frames, faces: faces)).index
        }
        // a (middle at 60) right by 40: stays first (before b); by 60 (past half of b): after b.
        XCTAssertEqual(try index(100, "book:a"), 1)
        XCTAssertEqual(try index(120, "book:a"), 2, "before c: after b (index in the strip as Tiles.move takes it)")
        // d (middle at 369) left by 60: before c.
        XCTAssertEqual(try index(309, "book:d"), 2)
        XCTAssertEqual(try index(330, "book:d"), 4, "left by 39 it stays last")
        // The order Tiles.move makes is the order seen.
        var moved = t
        moved.move("book:a", to: one, at: try index(120, "book:a"))
        XCTAssertEqual(moved.tiles.first { $0.id == one }?.tabs, ["book:b", "book:a", "book:c", "book:d"])
        moved = t
        moved.move("book:d", to: one, at: try index(309, "book:d"))
        XCTAssertEqual(moved.tiles.first { $0.id == one }?.tabs, ["book:a", "book:b", "book:d", "book:c"])
    }

    func testTheTabsSlideToCloseItsPlaceAndOpenItsRoom() throws {
        let (t, frames, faces, one, _) = row()
        // a dragged to the third place (its face's leading edge at 216, c's closed-up place).
        let travel = try XCTUnwrap(t.travel(at: CGPoint(x: 266, y: 17), grab: grab, moving: "book:a", in: one, frames: frames, faces: faces))
        XCTAssertEqual(travel.index, 3, "before d")
        XCTAssertEqual(travel.slides["book:b"], -103, "b closes up into a's place")
        XCTAssertEqual(travel.slides["book:c"], -103)
        XCTAssertEqual(travel.slides["book:d"], 0, "d makes room: closed up, then pushed back by a's width")
        XCTAssertEqual(travel.settle.minX, 216, "it settles where c stood closed up")
    }

    func testItStaysInsideTheStripAtBothEnds() throws {
        let (t, frames, faces, one, _) = row()
        let left = try XCTUnwrap(t.travel(at: CGPoint(x: -200, y: 17), grab: grab, moving: "book:c", in: one, frames: frames, faces: faces))
        XCTAssertEqual(left.face.minX, 10)
        XCTAssertEqual(left.index, 0)
        let right = try XCTUnwrap(t.travel(at: CGPoint(x: 700, y: 17), grab: grab, moving: "book:a", in: one, frames: frames, faces: faces))
        XCTAssertEqual(right.face.minX, 319, "no further than the last place")
        XCTAssertEqual(right.index, 4)
    }

    func testOverAnotherStripItOpensItsRoomThereAndNothingClosesThere() throws {
        let (t, frames, faces, one, two) = row()
        // b over the second strip, its face's leading edge at 790: between e (731) and f (834).
        let travel = try XCTUnwrap(t.travel(at: CGPoint(x: 840, y: 17), grab: grab, moving: "book:b", in: two, frames: frames, faces: faces))
        XCTAssertEqual(travel.index, 1, "before f")
        XCTAssertEqual(travel.slides["book:e"], 0)
        XCTAssertEqual(travel.slides["book:f"], 103, "f slides right by b's width")
        XCTAssertEqual(travel.face.minY, 2)
        var moved = t
        moved.move("book:b", to: two, at: travel.index)
        XCTAssertEqual(moved.tiles.first { $0.id == two }?.tabs, ["book:e", "book:b", "book:f"])
        XCTAssertEqual(moved.tiles.first { $0.id == one }?.tabs, ["book:a", "book:c", "book:d"])
    }

    func testBiblesCloseUpTogetherAndTheFaceCountsTheOthers() throws {
        let one = Tiles.Tile(tabs: [Tiles.Tab.bible, "book:a", "bible:ESV", "book:b"])
        let t = Tiles(root: .leaf(one), active: one.id)
        let frames = [one.id: CGRect(x: 0, y: 0, width: 800, height: 800)]
        var faces: [String: CGRect] = [:]
        for (i, id) in one.tabs.enumerated() { faces[id] = CGRect(x: 10 + CGFloat(i) * 103, y: 2, width: 100, height: 30) }
        XCTAssertEqual(t.moving(Tiles.Tab.bible), [Tiles.Tab.bible, "bible:ESV"], "the test's premise: Bibles move together")
        // The Bible held by its middle, dragged to the end.
        let travel = try XCTUnwrap(t.travel(at: CGPoint(x: 500, y: 17), grab: grab, moving: Tiles.Tab.bible, in: one.id, frames: frames, faces: faces))
        XCTAssertEqual(travel.others, 1, "one more Bible comes with it")
        XCTAssertNil(travel.slides["bible:ESV"], "it leaves the row too")
        XCTAssertEqual(travel.slides["book:a"], -103)
        XCTAssertEqual(travel.slides["book:b"], -206, "b closes up past both Bibles")
        XCTAssertEqual(travel.index, 4)
    }

    func testDropOverAStripTakesTheTravellingPlaceWhenItKnowsTheGrab() {
        let (t, frames, faces, one, _) = row()
        // a, held by its middle, 60 right: the strip's place is after b (it was before b by the pointer
        // alone, its own place counted).
        let p = CGPoint(x: 120, y: 17)
        XCTAssertEqual(t.drop(at: p, room: room, frames: frames, faces: faces, stripHeight: strip, moving: "book:a", grab: grab), .strip(one, 2))
        // Held a little below the row, it still rides in it.
        let below = t.drop(at: CGPoint(x: 120, y: 44), room: room, frames: frames, faces: faces, stripHeight: strip,
                           moving: "book:a", previous: .strip(one, 2), grab: grab, slack: 14)
        XCTAssertEqual(below, .strip(one, 2))
    }

    func testAStripThatScrollsKeepsTheFaceInWhatItShows() throws {
        // Ten tabs in a 500-wide tile: the strip shows x 0…500; tabs past it are scrolled away.
        let ids = (0..<10).map { "book:t\($0)" }
        let one = Tiles.Tile(tabs: ids)
        let t = Tiles(root: .leaf(one), active: one.id)
        let frames = [one.id: CGRect(x: 0, y: 0, width: 500, height: 800)]
        var faces: [String: CGRect] = [:]
        for (i, id) in ids.enumerated() { faces[id] = CGRect(x: 10 + CGFloat(i) * 103, y: 2, width: 100, height: 30) }
        let travel = try XCTUnwrap(t.travel(at: CGPoint(x: 900, y: 17), grab: grab, moving: "book:t0", in: one.id, frames: frames, faces: faces))
        XCTAssertLessThanOrEqual(travel.face.maxX, 500, "the face stays where the strip shows")
    }

    func testLiftedOffTheStripsItsOwnStripClosesUpBehindIt() {
        let (t, _, faces, _, _) = row()
        let slides = t.closedUp(moving: "book:b", faces: faces)
        XCTAssertEqual(slides["book:a"], 0)
        XCTAssertEqual(slides["book:c"], -103)
        XCTAssertEqual(slides["book:d"], -103)
        XCTAssertNil(slides["book:b"])
        XCTAssertNil(slides["book:e"], "another strip doesn't move")
    }
}
