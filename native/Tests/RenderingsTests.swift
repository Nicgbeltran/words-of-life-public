import XCTest

/// The word study's chart of how the BSB renders a word (Model/Renderings.swift): what the grammar
/// adds around a rendering is gathered with it, a different word stays apart.
final class RenderingsTests: XCTestCase {
    func testWhatARenderingComesDownTo() {
        XCTAssertEqual(Renderings.core("of Jesus"), "Jesus")
        XCTAssertEqual(Renderings.core("[when] Jesus"), "Jesus")
        XCTAssertEqual(Renderings.core("Jesus’"), "Jesus")
        XCTAssertEqual(Renderings.core("of [the] Lord"), "Lord")
        XCTAssertEqual(Renderings.core("your God"), "God")
        XCTAssertEqual(Renderings.core("Lord’s"), "Lord")
        XCTAssertEqual(Renderings.core("[Him]"), "Him")  // supplied words alone are the rendering
        XCTAssertEqual(Renderings.core("in the"), "in the")  // ἐν: nothing with more to it follows
        XCTAssertEqual(Renderings.core("in"), "in")
        XCTAssertEqual(Renderings.core("and he said"), "he said")
        XCTAssertEqual(Renderings.core("about Jesus"), "Jesus")
        XCTAssertEqual(Renderings.core("Jesus {to life}"), "Jesus")
        XCTAssertEqual(Renderings.core("{do} not"), "not")
        XCTAssertEqual(Renderings.core("about"), "about")
        XCTAssertEqual(Renderings.core("May God"), "God")
        XCTAssertEqual(Renderings.core("will be"), "will be")  // nothing with more to it follows
        XCTAssertNil(Renderings.core("-"))
        XCTAssertNil(Renderings.core("vvv"))
        XCTAssertNil(Renderings.core(". . ."))
    }

    private func rows(_ items: [(String, Int)]) -> [(english: String, place: ReferenceData.Place)] {
        var verse = 0
        return items.flatMap { english, n in
            (0..<n).map { _ -> (english: String, place: ReferenceData.Place) in
                verse += 1
                return (english, ReferenceData.Place(book: "John", chapter: 1, verse: verse))
            }
        }
    }

    func testRenderingsGatheredMostUsedFirst() throws {
        let b = try XCTUnwrap(Renderings.breakdown(rows([("Jesus", 5), ("of Jesus", 3), ("He", 2), ("-", 1), ("JESUS", 1), ("[when] Jesus", 1)]),
                                                   order: ["John": 43]))
        XCTAssertEqual(b.total, 13)
        XCTAssertEqual(b.renderings.map(\.label), ["Jesus", "He", ""])  // the inscription's capitals join Jesus; untranslated last
        XCTAssertEqual(b.renderings[0].count, 10)
        XCTAssertEqual(b.renderings[0].spellings.map(\.english), ["Jesus", "of Jesus", "JESUS", "[when] Jesus"])
        XCTAssertEqual(b.renderings[0].places.count, 10)
        XCTAssertTrue(b.renderings[2].unrendered)
        // The rendering a verse's English belongs to.
        XCTAssertEqual(b.rendering(of: "of Jesus")?.label, "Jesus")
        XCTAssertEqual(b.rendering(of: "to Jesus")?.label, "Jesus")  // a spelling not met, by its core
        XCTAssertEqual(b.rendering(of: "-")?.label, "")
    }

    func testCapitalsKeepWhatTheyMean() throws {
        // κύριος: "Lord" (God) and "lord" (a master) stay apart; "For" opening a sentence is "for".
        let lord = try XCTUnwrap(Renderings.breakdown(rows([("Lord", 6), ("[the] Lord", 2), ("lord", 3), ("Master", 1), ("master", 2)]), order: [:]))
        XCTAssertEqual(lord.renderings.map(\.label), ["Lord", "lord", "master"])
        XCTAssertEqual(lord.renderings.map(\.count), [8, 3, 3])
        // יהוה: "LORD" is the usual rendering, so it isn't folded into a rarer "Lord".
        let yahweh = try XCTUnwrap(Renderings.breakdown(rows([("LORD", 9), ("the LORD", 3), ("Lord", 1), ("GOD", 2)]), order: [:]))
        XCTAssertEqual(yahweh.renderings.map(\.label), ["LORD", "GOD", "Lord"])
        let gar = try XCTUnwrap(Renderings.breakdown(rows([("for", 5), ("For", 3), ("because", 1)]), order: [:]))
        XCTAssertEqual(gar.renderings.map(\.label), ["for", "because"])
    }

    func testTheChartsSlices() throws {
        let b = try XCTUnwrap(Renderings.breakdown(rows([("a", 9), ("b", 8), ("c", 7), ("d", 6), ("e", 5), ("f", 4), ("g", 3), ("h", 2), ("-", 1)]),
                                                   order: [:]))
        // Six slices, the rest as one, the untranslated times their own.
        var (shown, other) = Renderings.slices(b, here: nil)
        XCTAssertEqual(shown.map(\.label), ["a", "b", "c", "d", "e", "f", ""])
        XCTAssertEqual(other.map(\.label), ["g", "h"])
        // The rendering here gets a slice even when it's less used.
        (shown, other) = Renderings.slices(b, here: "h")
        XCTAssertEqual(shown.map(\.label), ["a", "b", "c", "d", "e", "h", ""])
        XCTAssertEqual(other.map(\.label), ["f", "g"])
        // One left over is shown by name rather than as "other".
        let seven = try XCTUnwrap(Renderings.breakdown(rows([("a", 9), ("b", 8), ("c", 7), ("d", 6), ("e", 5), ("f", 4), ("g", 3)]), order: [:]))
        XCTAssertEqual(Renderings.slices(seven, here: nil).other.count, 0)
        XCTAssertEqual(Renderings.slices(seven, here: nil).shown.count, 7)
    }
}
