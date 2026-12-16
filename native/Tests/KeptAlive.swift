import Foundation

/// A study's container (and what else a test names) held until the suite's process ends. Reading handwriting goes on in
/// a task of its own after the test that began it has returned, and a fetch through a context whose container is gone
/// stops the whole suite (a trap in SwiftData, not a failure). Memory only, so nothing to clear.
@MainActor
enum KeptAlive {
    private static var kept: [AnyObject] = []
    static func keep(_ objects: AnyObject...) { kept += objects }
}
