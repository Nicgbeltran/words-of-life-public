import XCTest

/// The window's tiles (decision 118, docs/lanes/tiles.md, Model/Tiles.swift): tabs moved onto a
/// strip or to a tile's edge, a tile left empty closing, the Bibles moving together, Arrange's
/// dealing, the room (frames, folding), the most tiles, and the signature layouts compare by.
final class TilesTests: XCTestCase {
    let bible = Tiles.Tab.bible, study = Tiles.Tab.study, library = Tiles.Tab.library
    let henry = "commentary:matthew-henry", calvin = "commentary:calvin", owen = "book:owen"

    /// Bible and a commentary on the left, Notes on the right.
    func twoTiles() -> Tiles {
        let left = Tiles.Tile(tabs: [bible, henry])
        let right = Tiles.Tile(tabs: [study])
        return Tiles(root: .split(.columns, [.leaf(left), .leaf(right)], [0.64, 0.36]), active: left.id)
    }

    func testATabMovedOntoAnotherStripGoesWhereItWasDroppedAndIsInFront() {
        var t = twoTiles()
        let right = t.tiles[1].id
        t.move(henry, to: right, at: 0)
        XCTAssertEqual(t.tiles[0].tabs, [bible])
        XCTAssertEqual(t.tiles[1].tabs, [henry, study])
        XCTAssertEqual(t.tiles[1].front, henry)
        XCTAssertEqual(t.active, right, "the tile it went to is the active one")
    }

    func testATabDroppedOnEachEdgeMakesATileThere() {
        for edge in Tiles.Edge.allCases {
            var t = twoTiles()
            let left = t.tiles[0].id
            XCTAssertNotNil(t.split(henry, beside: left, edge: edge), "\(edge)")
            XCTAssertEqual(t.tiles.count, 3, "\(edge)")
            let made = t.tile(holding: henry)!
            XCTAssertEqual(made.tabs, [henry])
            let frames = t.frames(in: CGSize(width: 1200, height: 800))
            let a = frames[left]!, b = frames[made.id]!
            switch edge {
            case .left: XCTAssertLessThan(b.minX, a.minX)
            case .right: XCTAssertGreaterThan(b.minX, a.minX)
            case .top: XCTAssertLessThan(b.minY, a.minY)
            case .bottom: XCTAssertGreaterThan(b.minY, a.minY)
            }
            XCTAssertEqual(t.allTabs.sorted(), [bible, henry, study].sorted(), "nothing lost or doubled")
        }
    }

    /// A tab let go on a strip goes between the two tabs either side of the pointer (the faces as
    /// laid out, which aren't equal: the front one keeps its name), and after the last past them.
    func testATabDroppedOnAStripGoesBetweenTheTabsEitherSideOfThePointer() {
        let strip = CGRect(x: 0, y: 0, width: 900, height: 32)
        let faces: [CGRect?] = [CGRect(x: 40, y: 2, width: 210, height: 30), CGRect(x: 253, y: 2, width: 260, height: 30),
                                CGRect(x: 516, y: 2, width: 120, height: 30)]
        XCTAssertEqual(Tiles.insertion(at: 20, among: faces, in: strip), 0)
        XCTAssertEqual(Tiles.insertion(at: 150, among: faces, in: strip), 1)  // past the first's middle (145)
        XCTAssertEqual(Tiles.insertion(at: 380, among: faces, in: strip), 1)  // short of the second's (383)
        XCTAssertEqual(Tiles.insertion(at: 400, among: faces, in: strip), 2)
        XCTAssertEqual(Tiles.insertion(at: 800, among: faces, in: strip), 3)
        // Before the strip is laid out: shared equally among its tabs and one more.
        XCTAssertEqual(Tiles.insertion(at: 800, among: [nil, nil], in: strip), 2)
        XCTAssertEqual(Tiles.insertion(at: 100, among: [nil, nil], in: strip), 0)
        // Along its own strip: the index counts the tab itself, as `move` takes it.
        var t = twoTiles()
        let left = t.tiles[0].id
        t.move(bible, to: left, at: Tiles.insertion(at: 800, among: faces.prefix(2).map { $0 }, in: strip))
        XCTAssertEqual(t.tiles[0].tabs, [henry, bible])
    }

    /// Every kind of page's tab reads back from its id as it was (lane Every tab): names with spaces,
    /// slashes and Greek, a confession with and without its item, every Library page.
    func testEveryPagesTabReadsBackFromItsId() {
        let pages: [TabPage] = [
            .search, .clippings, .drafts, .sermons, .trash, .readiness, .askNotes, .vault,
            .vaultDocument(id: 5, at: nil), .vaultDocument(id: 5, at: 9), .vaultDocument(id: 5, at: nil, block: 3),
            .vaultDocument(id: 5, at: 9, block: 3),
            .reference(.init(kind: .word, id: "G26", name: "ἀγάπη")), .reference(.init(kind: .place, id: "p/12", name: "Mount of Olives")),
            .library(.topic(12)), .library(.article(3)), .library(.creed("westminster", item: nil)), .library(.creed("wcf", item: 3)),
            .library(.introduction(book: "1 John", source: "jfb")), .library(.domain(language: "greek", code: "25.43")),
            .library(.sermon(1200, at: nil)), .library(.guide("forgiving others / peace")), .library(.guide("")), .library(.studies),
            .library(.study("uid-1")), .library(.addTo("uid-1")), .library(.journey(4)), .library(.books),
            .library(.book("pilgrims-progress", section: nil, at: 4)), .library(.book("x", section: 2, at: nil)), .library(.picture(9)),
            .library(.maps), .library(.hymns), .library(.hymn(77)), .library(.otherBooks),
            .library(.pictures), .library(.collection("places")), .library(.placePhoto("q1")), .library(.language(12, anchor: nil)),
            .library(.language(12, anchor: "a b/c")), .library(.grammar("wallace")), .library(.harmony(nil)), .library(.harmony("s12")),
            .about("jfb"), .facsimile("calvin-1559"), .facsimile("gesenius", page: 412),
        ]
        for page in pages {
            XCTAssertEqual(TabPage(id: page.id), page, page.id)
            XCTAssertEqual(ReaderTab(id: page.id), .page(page))
            XCTAssertFalse(page.id.contains(" "), "an id is one word: \(page.id)")
        }
        XCTAssertEqual(Set(pages.map(\.id)).count, pages.count, "no two pages share an id")
        XCTAssertNil(TabPage(id: "page:someday"))
        XCTAssertEqual(ReaderTab(id: "page:someday"), .unknown("page:someday"))
        XCTAssertFalse(Tiles.Tab.reads("page:someday"))
        XCTAssertTrue(Tiles.Tab.reads("book:x") && Tiles.Tab.reads(bible) && Tiles.Tab.reads(library))
    }

    func testATileLeftEmptyClosesAndItsRoomGoesToItsNeighbour() {
        var t = twoTiles()
        t.move(study, to: t.tiles[0].id)
        XCTAssertEqual(t.tiles.count, 1)
        XCTAssertEqual(t.root.tile?.tabs, [bible, henry, study])
        var u = twoTiles()
        u.close(study)
        XCTAssertEqual(u.tiles.count, 1)
        XCTAssertNil(u.root.axis, "a split of one is its child")
    }

    func testItsOnlyTabCantMakeATileAtItsOwnEdge() {
        var t = twoTiles()
        XCTAssertNil(t.split(study, beside: t.tiles[1].id, edge: .bottom))
        XCTAssertEqual(t.tiles.count, 2)
    }

    func testTheBiblesMoveTogether() {
        var t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible, "bible:NIV", henry])), .leaf(Tiles.Tile(tabs: [study]))]))
        XCTAssertEqual(t.moving("bible:NIV"), [bible, "bible:NIV"])
        t.move("bible:NIV", to: t.tiles[1].id)
        XCTAssertEqual(t.tiles[0].tabs, [henry])
        XCTAssertEqual(t.tiles[1].tabs, [study, bible, "bible:NIV"])
        // A Bible tab opened anywhere joins the Bibles.
        t.open("bible:ESV", in: t.tiles[0].id)
        XCTAssertEqual(t.tile(holding: "bible:ESV")?.id, t.tile(holding: bible)?.id)
        // And a tiles value with Bibles apart is put back together.
        let apart = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: ["bible:NIV", study]))]))
        XCTAssertEqual(apart.tiles.filter { $0.tabs.contains(where: Tiles.Tab.isBible) }.count, 1)
    }

    func testTheLibraryTurnsIntoTheWorkInItsPlace() {
        var t = Tiles(tabs: [bible, library, henry], front: library)
        t.replace(library, with: owen)
        XCTAssertEqual(t.root.tile?.tabs, [bible, owen, henry])
        XCTAssertEqual(t.activeFront, owen)
    }

    func testClosingTheFrontTabBringsBackTheOneShownBefore() {
        var t = Tiles(tabs: [bible, henry, owen], front: bible)
        t.select(owen)
        t.select(henry)
        t.close(henry)
        XCTAssertEqual(t.activeFront, owen, "the tab after it")
        var last = Tiles(tabs: [bible, henry, owen], front: owen)
        last.close(owen)
        XCTAssertEqual(last.activeFront, henry, "the one before, when it was last")
    }

    func testWorksOpenInTheTileReadNotAmongTheNotes() {
        var t = twoTiles()
        t.select(study)  // clicked into Notes
        t.open(owen)
        XCTAssertEqual(t.tile(holding: owen)?.id, t.tile(holding: bible)?.id)
        XCTAssertFalse(t.tile(holding: study)!.tabs.contains(owen))
    }

    func testArrangeDealsTheBiblesFirstTheFrontsThenTheRestNotesLast() {
        let t = Tiles(tabs: [henry, bible, owen, calvin, study], front: owen)
        let three = t.arranged(.three)
        XCTAssertEqual(three.tiles.count, 3)
        XCTAssertTrue(three.tiles[0].tabs.contains(bible))
        XCTAssertEqual(three.tiles.last?.tabs.last, study)
        XCTAssertEqual(three.activeFront, owen, "the active tab stays active")
        XCTAssertEqual(Set(three.allTabs), Set(t.allTabs))
        XCTAssertEqual(t.arranged(.one).tiles.count, 1)
        XCTAssertEqual(t.arranged(.four).tiles.count, 4)
    }

    func testFramesShareTheRoomAndFoldWhenATileWouldBeTooNarrow() {
        let t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [henry])), .leaf(Tiles.Tile(tabs: [study]))],
                                   [0.4, 0.3, 0.3]))
        let wide = t.frames(in: CGSize(width: 1500, height: 900))
        XCTAssertEqual(wide.count, 3)
        XCTAssertEqual(wide.values.map(\.width).reduce(0, +) + 2 * Tiles.divider, 1500, accuracy: 1)
        // 900 points: the Bible needs 440 of its 360 share; the last tiles fold into the one before.
        let narrow = t.shown(in: CGSize(width: 900, height: 900))
        XCTAssertLessThan(narrow.tiles.count, 3)
        XCTAssertEqual(Set(narrow.allTabs), Set(t.allTabs), "folded, not lost")
        XCTAssertEqual(t.tiles.count, 3, "never saved folded")
        // A compact window: the active tile alone, every tab in its strip.
        let single = t.shown(in: CGSize(width: 400, height: 800), single: true)
        XCTAssertEqual(single.tiles.count, 1)
        XCTAssertEqual(Set(single.allTabs), Set(t.allTabs))
    }

    // MARK: Lane Write on the Bible

    /// The line between the Bible and Notes dragged far left stops at the Bible's 440 and far right
    /// at Notes' 300: the tiles never fold mid-drag (in 0.97 the line let the Bible go to 280, the
    /// tiles folded, the line went and the narrow share was kept). Double-click shares evenly.
    func testADraggedLineStopsAtEachTilesLeastAndNeverFolds() throws {
        let size = CGSize(width: 1200, height: 800)
        var t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [study]))], [0.5, 0.5]))
        let split = try XCTUnwrap(t.node(at: []))
        let left = try XCTUnwrap(Tiles.dragged(split, line: 0, to: 0.05, length: size.width))
        t.resize(path: [], shares: left)
        XCTAssertEqual(t.shown(in: size).tiles.count, 2, "dragged to the left edge, still two tiles")
        XCTAssertEqual(t.frames(in: size)[t.tiles[0].id]!.width, Tiles.bibleMinWidth, accuracy: 1, "the Bible at its least")
        let right = try XCTUnwrap(Tiles.dragged(t.node(at: [])!, line: 0, to: 0.98, length: size.width))
        t.resize(path: [], shares: right)
        XCTAssertEqual(t.shown(in: size).tiles.count, 2)
        XCTAssertEqual(t.frames(in: size)[t.tiles[1].id]!.width, Tiles.notesMinWidth, accuracy: 1, "Notes at its least")
        let even = try XCTUnwrap(Tiles.evened(t.node(at: [])!, line: 0, length: size.width))
        XCTAssertEqual(even[0], 0.5, accuracy: 0.001)
        // Two that haven't the room for both: the line stays.
        XCTAssertNil(Tiles.dragged(split, line: 0, to: 0.3, length: 700))
        // A stack beside the Bible needs its widest tile.
        let stack = Tiles.Node.split(.rows, [.leaf(Tiles.Tile(tabs: [henry])), .leaf(Tiles.Tile(tabs: [study]))])
        let three = Tiles.Node.split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), stack], [0.5, 0.5])
        let pushed = try XCTUnwrap(Tiles.dragged(three, line: 0, to: 0.99, length: 1000))
        XCTAssertEqual(pushed[1] * 999, Tiles.notesMinWidth, accuracy: 1, "the stack keeps Notes' 300")
    }

    /// The tiles beside the drawing box (the author, 2026-10-31, the iPad): the Bible over a
    /// commentary, Notes to the right, in a room too narrow for the columns. Notes folds into the
    /// commentary's strip, and the line between the Bible and the commentary is still there to
    /// drag (none was drawn while any tile was folded), resizing the stack as it would unfolded.
    func testTheLineBetweenTilesStillShowingStaysWhenAnotherFolds() throws {
        let stack = Tiles.Node.split(.rows, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [henry]))], [0.5, 0.5])
        var t = Tiles(root: .split(.columns, [stack, .leaf(Tiles.Tile(tabs: [study]))], [0.6, 0.4]))
        let wide = CGSize(width: 1400, height: 1000)
        XCTAssertEqual(t.shownLines(in: wide), t.lines(in: wide), "nothing folded: the same lines")
        let beside = CGSize(width: 520, height: 1000)
        let shown = t.shown(in: beside)
        XCTAssertEqual(shown.tiles.count, 2, "Notes folded into the commentary's strip")
        let lines = t.shownLines(in: beside)
        XCTAssertEqual(lines.count, 1)
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(line.axis, .rows)
        XCTAssertEqual(line.path, [0], "the stack's split in the tiles as saved")
        let frames = shown.frames(in: beside)
        let top = try XCTUnwrap(frames[t.tiles[0].id])
        XCTAssertEqual(line.at, top.maxY + Tiles.divider / 2, accuracy: 1, "drawn where the tiles meet")
        XCTAssertEqual(line.split.width, beside.width, accuracy: 1, "across the room the stack fills")
        // Dragged down to 70%, as the model's dragLine does it.
        let node = try XCTUnwrap(t.node(at: line.path))
        let shares = try XCTUnwrap(Tiles.dragged(node, line: line.index, to: 0.7, length: line.split.height))
        t.resize(path: line.path, shares: shares)
        let after = t.shown(in: beside).frames(in: beside)
        XCTAssertEqual(after[t.tiles[0].id]!.height, 0.7 * (beside.height - Tiles.divider), accuracy: 2)
        XCTAssertEqual(t.tiles.count, 3, "Notes still its own tile, to come back with the room")
        // Hide Other Tiles: one tile, no lines.
        t.toggleAlone(t.tiles[0].id)
        XCTAssertTrue(t.shownLines(in: beside).isEmpty)
    }

    /// A stack beside the Bible (two tiles side by side, 30/70, over Notes) stops where its 30% tile
    /// keeps its 280, not at the sum of its tiles' least (Codex's branch review: the smaller tile
    /// folded and the lines went).
    func testADragStopsWhereANestedTileKeepsItsLeast() throws {
        let pair = Tiles.Node.split(.columns, [.leaf(Tiles.Tile(tabs: [henry])), .leaf(Tiles.Tile(tabs: [calvin]))], [0.3, 0.7])
        let stack = Tiles.Node.split(.rows, [pair, .leaf(Tiles.Tile(tabs: [study]))], [0.5, 0.5])
        var t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), stack], [0.5, 0.5]))
        let size = CGSize(width: 2000, height: 900)
        XCTAssertEqual(t.shown(in: size).tiles.count, 4)
        let shares = try XCTUnwrap(Tiles.dragged(try XCTUnwrap(t.node(at: [])), line: 0, to: 0.99, length: size.width))
        t.resize(path: [], shares: shares)
        XCTAssertEqual(t.shown(in: size).tiles.count, 4, "no tile folded")
        let henryTile = try XCTUnwrap(t.tile(holding: henry))
        XCTAssertGreaterThanOrEqual(t.frames(in: size)[henryTile.id]!.width, Tiles.minWidth - 2, "the 30% tile keeps its least")
    }

    /// A commentary's tile made beside the Bible in a room that holds the Bible, it and Notes takes
    /// its room so all three show: halving the Bible's share folded them, and the commentary hid
    /// behind the Bible's tab (the button crawl, CRAWL-READER-7, 2026-10-20). A room too small for
    /// them all is left to fold, as before.
    func testANewTileTakesRoomSoEveryTileKeepsItsLeast() throws {
        let size = CGSize(width: 1046, height: 800)  // the iPad's tiles beside its sidebar
        var t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [study]))], [0.7, 0.3]))
        XCTAssertEqual(t.shown(in: size).tiles.count, 2)
        t.openInNewTile(henry, beside: t.tiles[0].id, edge: .right)
        XCTAssertEqual(t.shown(in: size).tiles.count, 1, "halved, the Bible folds the others into its strip (the old way)")
        t.fit(in: size)
        XCTAssertEqual(t.shown(in: size).tiles.count, 3, "fitted, all three show")
        let frames = t.frames(in: size)
        XCTAssertGreaterThanOrEqual(frames[t.tiles[0].id]!.width, Tiles.bibleMinWidth - 1)
        XCTAssertGreaterThanOrEqual(frames[t.tiles[1].id]!.width, Tiles.minWidth - 1)
        XCTAssertGreaterThanOrEqual(frames[t.tiles[2].id]!.width, Tiles.notesMinWidth - 1)
        // A stack: Library made at Notes' left, over Prayer, beside the Bible: all four show
        // (Codex, tiles-fit round 1: the inner line left Notes a point short and it folded).
        var nested = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])),
                                                   .split(.rows, [.leaf(Tiles.Tile(tabs: [study])), .leaf(Tiles.Tile(tabs: [Tiles.Tab.prayer]))])], [0.7, 0.3]))
        nested.openInNewTile(library, beside: nested.tile(holding: study)!.id, edge: .left)
        nested.fit(in: size)
        XCTAssertEqual(nested.shown(in: size).tiles.count, 4, "all four fit in 1046 points")
        var exact = nested
        exact.resize(path: [], shares: [0.7, 0.3])
        exact.fit(in: CGSize(width: 1117, height: 800))
        XCTAssertEqual(exact.shown(in: CGSize(width: 1117, height: 800)).tiles.count, 4, "rounding at 1117 points (Codex, round 2)")
        // Too small for the three: left as it is.
        var small = t
        small.resize(path: [], shares: [0.34, 0.33, 0.33])
        let before = small.root
        small.fit(in: CGSize(width: 900, height: 800))
        XCTAssertEqual(small.root, before)
        // Tiles already at their least or more: untouched.
        var fine = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [study]))], [0.6, 0.4]))
        let kept = fine.root
        fine.fit(in: CGSize(width: 1400, height: 900))
        XCTAssertEqual(fine.root.shares, kept.shares)
    }

    /// Closing the only tab of a hidden tile brings the tiles back (a tile closed is a change).
    func testClosingAHiddenTileEndsHideOtherTiles() {
        var t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [henry])), .leaf(Tiles.Tile(tabs: [study]))]))
        t.toggleAlone(t.tiles[0].id)
        XCTAssertNotNil(t.alone)
        t.close(henry)
        XCTAssertEqual(t.tiles.count, 2)
        XCTAssertNil(t.alone, "back with the tiles that are left")
    }

    /// Hide Other Tiles: the active tile alone, the others kept as they were (shares too) and back on
    /// the same toggle; a tab of a hidden tile brought forward brings them back; never encoded.
    func testHideOtherTilesShowsOneTileAndBringsTheOthersBackAsTheyWere() throws {
        let size = CGSize(width: 1400, height: 900)
        var t = twoTiles()
        t.resize(path: [], shares: [0.7, 0.3])
        let before = t
        t.toggleAlone()
        XCTAssertEqual(t.alone, t.tiles[0].id)
        let shown = t.shown(in: size)
        XCTAssertEqual(shown.tiles.count, 1)
        XCTAssertEqual(shown.tiles[0].tabs, [bible, henry], "its own tabs only")
        XCTAssertTrue(t.hides(study), "Notes waits hidden (a word tapped shows its card, not a hidden tab)")
        XCTAssertFalse(t.hides(henry))
        XCTAssertEqual(t.tiles.count, 2, "the others kept")
        t.select(henry)
        XCTAssertNotNil(t.alone, "a tab of the tile shown alone keeps it")
        t.select(bible)
        let data = try JSONEncoder().encode(t)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("alone"), "never encoded")
        XCTAssertNil(try JSONDecoder().decode(Tiles.self, from: data).alone)
        t.toggleAlone()
        XCTAssertNil(t.alone)
        XCTAssertEqual(t.signature, before.signature, "back as they were")
        XCTAssertEqual(t.root.shares, before.root.shares, "at the sizes they were")
        XCTAssertEqual(t.shown(in: size).tiles.count, 2)
        // Notes coming forward (a word tapped, a note opened) brings the tiles back.
        t.toggleAlone()
        t.select(study)
        XCTAssertNil(t.alone)
        // A tile made, or the tile shown alone closed, ends it; one tile is alone already.
        t.toggleAlone()
        t.split(henry, beside: t.tiles[0].id, edge: .bottom)
        XCTAssertNil(t.alone)
        var one = Tiles(tabs: [bible])
        one.toggleAlone()
        XCTAssertNil(one.alone)
        var closing = twoTiles()
        closing.toggleAlone(closing.tiles[1].id)
        closing.close(study)
        XCTAssertNil(closing.alone)
    }

    func testAFoldedTabClickedComesToTheFront() {
        // Codex, branch round 1: at 900 points the three fold into the Bible's tile; Notes clicked
        // in that strip must come forward there, not leave the Bible in front.
        var t = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible])), .leaf(Tiles.Tile(tabs: [henry])), .leaf(Tiles.Tile(tabs: [study]))],
                                   [0.4, 0.3, 0.3]))
        t.select(study)
        let narrow = t.shown(in: CGSize(width: 900, height: 900))
        XCTAssertLessThan(narrow.tiles.count, 3)
        XCTAssertEqual(narrow.activeFront, study, "the clicked tab in front of the tile it folded into")
        t.select(henry)
        XCTAssertEqual(t.shown(in: CGSize(width: 900, height: 900)).activeFront, henry)
        XCTAssertEqual(t.tiles.count, 3, "never saved folded")
    }

    func testSavedTilesWithBrokenSharesComeBackWhole() throws {
        // Codex, branch round 1: a split of two with `shares: []` decoded fine and folded to nothing.
        let json = #"{"root":{"axis":"columns","children":[{"tile":{"id":"a","tabs":["bible"],"front":"bible","recent":[]}},{"tile":{"id":"b","tabs":["study"],"front":"elsewhere","recent":[]}}],"shares":[]},"active":"gone"}"#
        let t = try JSONDecoder().decode(Tiles.self, from: Data(json.utf8))
        let size = CGSize(width: 1400, height: 900)
        XCTAssertEqual(t.shown(in: size).tiles.count, 2)
        XCTAssertEqual(t.frames(in: size).count, 2)
        XCTAssertEqual(t.tiles[1].front, study, "a front that isn't one of its tabs")
        XCTAssertEqual(t.active, "a", "an active tile that isn't there")
    }

    func testAWindowHoldsSixTilesAtMost() {
        var t = Tiles(tabs: [bible, "a:1", "a:2", "a:3", "a:4", "a:5", "a:6", "a:7"])
        for id in ["a:1", "a:2", "a:3", "a:4", "a:5"] { t.split(id, beside: t.tiles[0].id, edge: .right) }
        XCTAssertEqual(t.tiles.count, 6)
        XCTAssertNil(t.split("a:6", beside: t.tiles[0].id, edge: .right))
        XCTAssertEqual(t.tiles.count, 6)
    }

    func testTheSignatureIgnoresSizesAndIdsButNotWhatsWhere() {
        let a = twoTiles()
        var b = twoTiles()
        b.resize(path: [], shares: [0.5, 0.5])
        XCTAssertEqual(a.signature, b.signature, "a line dragged is the same study")
        var c = twoTiles()
        c.move(henry, to: c.tiles[1].id)
        XCTAssertNotEqual(a.signature, c.signature)
    }

    func testRoundTripAndAnOlderSetupWithoutTiles() throws {
        var t = twoTiles()
        t.split(henry, beside: t.tiles[0].id, edge: .bottom)
        let data = try JSONEncoder().encode(t)
        let back = try JSONDecoder().decode(Tiles.self, from: data)
        XCTAssertEqual(back, t)
        // A layout from before tiles: no `tiles`, and an older build reading a new one ignores it.
        let old = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(#"{"books":["book:owen"],"bible":""}"#.utf8))
        XCTAssertNil(old.tiles)
        var new = StudyArrangement.Setup(books: [owen])
        new.tiles = t
        let json = String(data: try JSONEncoder().encode(new), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"books\""), "the old fields are still written for an older build")
        let read = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(json.utf8))
        XCTAssertEqual(read.tiles?.signature, t.signature)
        XCTAssertTrue(read.sameStudy(as: new))
        var resized = new
        resized.tiles?.resize(path: [], shares: [0.3, 0.7])
        XCTAssertTrue(resized.sameStudy(as: new), "sizes are each device's")
    }

    /// The tile beside a tile (lane Cross-reference tabs): at its right, or below it, as drawn in the
    /// room given; the nearest, sharing its height (or width); none past the window's edge, or with
    /// Hide Other Tiles on.
    func testTheTileBesideIsAtItsRightOrBelowAndNoneWhenAlone() {
        var t = twoTiles()
        let left = t.tiles[0].id, right = t.tiles[1].id
        let room = CGSize(width: 1400, height: 900)
        XCTAssertEqual(t.tile(beside: left, edge: .right, in: room)?.id, right)
        XCTAssertNil(t.tile(beside: right, edge: .right, in: room), "nothing at the window's right")
        XCTAssertNil(t.tile(beside: left, edge: .bottom, in: room))
        // Stacked: Notes below the Bible (the iPad held upright).
        let top = Tiles.Tile(tabs: [bible]), bottom = Tiles.Tile(tabs: [study])
        let stacked = Tiles(root: .split(.rows, [.leaf(top), .leaf(bottom)], [0.6, 0.4]), active: top.id)
        XCTAssertEqual(stacked.tile(beside: top.id, edge: .bottom, in: room)?.id, bottom.id)
        XCTAssertNil(stacked.tile(beside: top.id, edge: .right, in: room))
        // Three columns: the nearest at the right, not the far one.
        let far = t.openInNewTile(calvin, beside: right, edge: .right)
        XCTAssertNotNil(far)
        XCTAssertEqual(t.tile(beside: left, edge: .right, in: room)?.id, right)
        // Hide Other Tiles: none beside.
        t.toggleAlone(left)
        XCTAssertNil(t.tile(beside: left, edge: .right, in: room))
    }

    // MARK: Lane tabs-fixes

    /// Move to a New Tile is refused, with its reason, wherever `split` would refuse or the new tile
    /// would fold straight back for room, and only there (walk TILES-24, CRAWL-TILES-21: enabled and
    /// inert for a tile's only tab). The Bibles still move together (the rule, `moving`).
    func testMoveToANewTileSaysWhyWhereItWouldDoNothing() {
        var t = twoTiles()
        let left = t.tiles[0].id, right = t.tiles[1].id
        XCTAssertEqual(t.splitRefusal(study, beside: right), "It’s this tile’s only tab")
        XCTAssertEqual(t.newTileRefusal(study, beside: right, edge: .bottom), "It’s this tile’s only tab")
        XCTAssertNil(t.splitRefusal(henry, beside: left))
        // Only Bibles in the tile: they'd all go, leaving it empty.
        let bibles = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [bible, "bible:NIV"])), .leaf(Tiles.Tile(tabs: [study]))]))
        XCTAssertEqual(bibles.splitRefusal("bible:NIV", beside: bibles.tiles[0].id), "All Bibles share one tile")
        // With a work beside them, every Bible tab moves to the new tile.
        var mixed = Tiles(tabs: [bible, "bible:NIV", henry])
        XCTAssertNil(mixed.splitRefusal("bible:NIV", beside: mixed.tiles[0].id))
        mixed.split("bible:NIV", beside: mixed.tiles[0].id, edge: .right)
        XCTAssertEqual(mixed.tiles.map(\.tabs), [[henry], [bible, "bible:NIV"]])
        // Six tiles.
        var six = Tiles(tabs: [bible, "a:1", "a:2", "a:3", "a:4", "a:5", "a:6"])
        for id in ["a:1", "a:2", "a:3", "a:4", "a:5"] { six.split(id, beside: six.tiles[0].id, edge: .right) }
        XCTAssertEqual(six.splitRefusal("a:6", beside: six.tiles[0].id), "A window holds 6 tiles at most")
        // Room: a commentary at the Bible's right needs 440 + 280 + Notes' 300; below, it fits.
        let narrow = CGSize(width: 900, height: 700)
        XCTAssertNotNil(t.newTileRefusal(henry, beside: left, edge: .right, in: narrow))
        XCTAssertNil(t.newTileRefusal(henry, beside: left, edge: .bottom, in: narrow))
        XCTAssertNil(t.newTileRefusal(henry, beside: left, edge: .right, in: CGSize(width: 1400, height: 800)))
        XCTAssertNotNil(t.newTileRefusal(henry, beside: left, edge: .right, in: CGSize(width: 1400, height: 800), single: true),
                        "a compact window shows one tile")
        // Where it's refused, `split` refuses too; nothing changes.
        let before = t
        XCTAssertNil(t.split(study, beside: right, edge: .bottom))
        XCTAssertEqual(t, before)
    }

    // MARK: Lane old-findings

    /// Undo Close Tab gives a tile that closed its width back, and its neighbours theirs: put back
    /// beside its neighbour it took half of that tile's room (a commentary dragged to a third of the
    /// window came back a quarter of Notes'). Only while the tiles stand as it left them: a line
    /// dragged since, or another tile made, and it shares its neighbour's room as before.
    func testUndoCloseTabGivesATileItsWidthBack() throws {
        func three() -> Tiles {
            let a = Tiles.Tile(tabs: [bible]), b = Tiles.Tile(tabs: [henry]), c = Tiles.Tile(tabs: [study])
            return Tiles(root: .split(.columns, [.leaf(a), .leaf(b), .leaf(c)], [0.42, 0.33, 0.25]), active: a.id)
        }
        func assertShares(_ t: Tiles, _ wanted: [Double], _ why: String, line: UInt = #line) {
            let shares = t.root.shares ?? []
            XCTAssertEqual(shares.count, wanted.count, why, line: line)
            for (have, want) in zip(shares, wanted) { XCTAssertEqual(have, want, accuracy: 0.001, why, line: line) }
        }
        // Closed and brought back (open again in the tile read, then put back: `undoCloseTab`).
        var t = three()
        let place = try XCTUnwrap(t.place(of: henry))
        XCTAssertNotNil(place.room, "all its tile held: the sizes are kept")
        t.close(henry)
        assertShares(t, [0.75, 0.25], "its room went to the Bible's tile")
        t.open(henry)
        XCTAssertTrue(t.putBack(henry, at: place))
        XCTAssertEqual(t.tiles.map(\.tabs), [[bible], [henry], [study]])
        assertShares(t, [0.42, 0.33, 0.25], "each tile as wide as it was")
        // The tiles as they stood before it opened again, given (the app model's: Notes opens in a
        // tile of its own first).
        var notes = three()
        let notesPlace = try XCTUnwrap(notes.place(of: study))
        notes.close(study)
        let stood = notes
        notes.openInNewTile(study, beside: notes.tiles[0].id, edge: .right)
        XCTAssertTrue(notes.putBack(study, at: notesPlace, from: stood))
        XCTAssertEqual(notes.tiles.map(\.tabs), [[bible], [henry], [study]])
        assertShares(notes, [0.42, 0.33, 0.25], "Notes as wide as it was")
        // A line dragged while it was closed: those sizes are his, and it shares its neighbour's.
        var dragged = three()
        let draggedPlace = try XCTUnwrap(dragged.place(of: henry))
        dragged.close(henry)
        dragged.resize(path: [], shares: [0.6, 0.4])
        dragged.open(henry)
        XCTAssertFalse(dragged.putBack(henry, at: draggedPlace))
        XCTAssertEqual(dragged.tiles.map(\.tabs), [[bible], [henry], [study]], "still put back where it stood")
        assertShares(dragged, [0.6, 0.2, 0.2], "no sizes restored over a line he dragged")
        // Another tile made meanwhile: not the same tiles, so nothing restored.
        var changed = three()
        let changedPlace = try XCTUnwrap(changed.place(of: henry))
        changed.close(henry)
        changed.openInNewTile(calvin, beside: changed.tiles[0].id, edge: .bottom)
        changed.open(henry, in: changed.tiles[0].id)
        XCTAssertFalse(changed.putBack(henry, at: changedPlace))
        XCTAssertTrue(changed.contains(henry) && changed.tiles.count == 4)
        // A tab with others in its tile has no sizes to keep: it goes back among them.
        let shared = twoTiles()
        XCTAssertNil(shared.place(of: henry)?.room)
        // What's kept is the tiles by id and their shares, a window's own: nothing of it is in the
        // tiles a layout saves.
        let json = String(data: try JSONEncoder().encode(t), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("room") || json.contains("without"), json)
    }
}
