import XCTest

final class ObjectMenuPlacementTests: XCTestCase {
    func testNarrowMenuMovesAwayFromBadgeAboveSelection() throws {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 640)
        let selection = CGRect(x: 40, y: 220, width: 180, height: 80)
        let badge = CGRect(x: 210, y: 154, width: 44, height: 44)
        let menu = try XCTUnwrap(ObjectMenuPlacement.frame(selection: selection, size: CGSize(width: 300, height: 48), bounds: bounds, badges: [badge]))
        XCTAssertFalse(menu.intersects(badge), "old overlay's y=156 covered this badge")
        XCTAssertTrue(bounds.contains(menu))
        XCTAssertTrue(menu.maxY <= selection.minY || menu.minY >= selection.maxY)
    }
    func testBelowAndZoomedBadgeFramesAndNoSafeSpace() throws {
        let bounds = CGRect(x: 0, y: 0, width: 280, height: 500)
        let selection = CGRect(x: 10, y: 12, width: 200, height: 50)
        let badge = CGRect(x: 100, y: 85, width: 44, height: 44)
        let menu = try XCTUnwrap(ObjectMenuPlacement.frame(selection: selection, size: CGSize(width: 260, height: 56), bounds: bounds, badges: [badge]))
        XCTAssertFalse(menu.intersects(badge))
        XCTAssertTrue(bounds.contains(menu))
        XCTAssertNil(ObjectMenuPlacement.frame(selection: selection, size: CGSize(width: 260, height: 56), bounds: bounds, badges: [bounds]))
    }
}
