import XCTest

/// Decision 191: Today's cards keep their order and break into columns that end close together.
final class TodayColumnBreaksTests: XCTestCase {
    func starts(_ heights: [Double], _ columns: Int) -> [Int] {
        TodayColumnBreaks.starts(heights: heights, columns: columns, gap: 10)
    }

    func testOneColumnHoldsEverything() {
        XCTAssertEqual(starts([100, 200, 300], 1), [0])
    }

    func testTwoColumnsBreakWhereTheyEndClosest() {
        // A tall reading card, then many short practice cards: the old fixed split put the first
        // three on the left and left most of that column empty.
        let heights: [Double] = [600, 200, 100, 150, 150, 300, 400, 900, 120, 120, 120, 200]
        let s = starts(heights, 2)
        XCTAssertEqual(s.count, 2)
        func run(_ a: Int, _ b: Int) -> Double { heights[a..<b].reduce(0, +) + 10 * Double(b - a - 1) }
        let left = run(0, s[1]), right = run(s[1], heights.count)
        XCTAssertLessThan(abs(left - right), 900, "the break lands at the best contiguous split")
        for b in 1..<heights.count {
            XCTAssertLessThanOrEqual(max(left, right), max(run(0, b), run(b, heights.count)) + 0.5)
        }
    }

    func testThreeColumnsAreEachUsed() {
        let s = starts(Array(repeating: 100, count: 9), 3)
        XCTAssertEqual(s, [0, 3, 6])
    }

    func testNeverMoreColumnsThanCards() {
        XCTAssertEqual(starts([100, 100], 3), [0, 1])
        XCTAssertEqual(starts([], 3), [])
    }

    func testOneHugeCardStandsAloneAndTheRestShare() {
        // The tallest card decides the height; the others still fill the columns in order.
        XCTAssertEqual(starts([2000, 100, 100, 100], 2), [0, 1])
    }
}
