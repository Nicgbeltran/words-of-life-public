import XCTest

extension XCTestCase {
    /// A new or erased simulator's first hardware key brings SpringBoard's "French (Canada) Keyboard Detected"
    /// notice, which goes by itself; XCUITest's own handler then fails looking for its Cancel button
    /// (ReaderTypeUITests, 2026-12-08). Every class the gate runs that presses a key calls this in its set-up
    /// (held by `GateCausesSourceTests`).
    ///
    /// It answers for that one notice and nothing else, and it taps nothing: any other alert goes on to
    /// XCUITest's own handler. It doesn't bring back words typed into a field under the notice, so a test that
    /// clears a field does it with delete keys and checks the field's value (MemoryWritingUITests).
    func letKeyboardPromptPass() {
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in
            alert.label.contains("Keyboard Detected")
        }
    }
}
