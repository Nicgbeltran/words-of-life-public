import XCTest

extension XCTestCase {
    /// An element's frame once it stands still: four readings the same, 0.3 s apart. A frame read while a window or a
    /// menu is still animating is no place to press: in Windowed Apps a window read 0.2 s after `activate()` had its
    /// corner at (506, 1018), and the drag from there was the Home bar's and sent the app to the background
    /// (2026-12-12, four tries of four). Fails the test when it never stands still in `seconds`.
    func settledFrame(of element: XCUIElement, _ name: String, within seconds: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        var frame = element.frame
        var still = 0
        let end = Date().addingTimeInterval(seconds)
        while still < 3, Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let now = element.frame
            still = now == frame && !now.isEmpty ? still + 1 : 0
            frame = now
        }
        XCTAssertEqual(still, 3, "\(name) stands still: \(frame)", file: file, line: line)
        return frame
    }
}
