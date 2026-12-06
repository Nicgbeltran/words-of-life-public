import XCTest

/// The iPad's orientation from one test class to the next (2026-10-12). The simulator stays as the
/// last test left it, and most classes touch the screen at points measured in portrait: after
/// DrawingTextUITests left it in landscape, SermonCaptureUITests failed and PenGesturesUITests took
/// 27 minutes. So a class that turns the iPad turns it back to portrait after each test that turned
/// it (a failed one too) and in its class tearDown, as EditingStressUITests does, and every class
/// measured in portrait starts there (its setUp).
extension XCUIDevice {
    /// Portrait, turning only when it isn't: setting portrait when it already was left the menu
    /// bar's shortcuts without a window to go to (ReaderKeysUITests, 2026-10-06).
    func turnToPortrait() {
        if orientation != .portrait { orientation = .portrait }
    }

    /// Turns the iPad and waits until the app's window has turned (twice, 5 seconds each); false if it
    /// never did. On a simulator only ever booted headless XCTest reports the turn and the app stays
    /// upright (2026-10-15: four runs of EveryWorkUITests passed with every landscape step upright),
    /// so a test that needs landscape should fail on false rather than test upright.
    func turn(_ app: XCUIApplication, to orientation: UIDeviceOrientation) -> Bool {
        let wide = orientation.isLandscape
        for _ in 0..<2 {
            self.orientation = orientation
            let end = Date().addingTimeInterval(5)
            while Date() < end {
                let w = app.windows.firstMatch.frame
                if (w.width > w.height) == wide { sleep(1); return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
            self.orientation = wide ? .portrait : .landscapeLeft
            sleep(1)
        }
        return false
    }
}
