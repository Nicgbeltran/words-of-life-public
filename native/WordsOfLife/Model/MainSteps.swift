import Foundation

/// Work on the main actor taken a step at a time, one caller after another, with the window answering between
/// steps. Tasks that sleep a moment and wake together all run in one drain of the main queue, however many there
/// are, so Today's cards and question lists, each pausing 2 ms, were a single 2.7 s block (lane speed-audit-13).
/// Each step waits until `gap` after the last one ended; waiters that wake together find the time moved and wait on.
@MainActor enum MainSteps {
    private static var free = ContinuousClock.now
    static let gap: Duration = .milliseconds(16)

    /// For a page's task whose work is async (`frontTask`): waits for its turn, and `ended()` after the work moves the
    /// next turn on. A task with no suspension in it is one step; one that suspends lets the next begin meanwhile.
    static func begin() async {
        while ContinuousClock.now < free, !Task.isCancelled {
            try? await Task.sleep(until: free, clock: .continuous)
        }
    }

    static func ended() { free = ContinuousClock.now + gap }

    /// Runs `work` at its turn. Not run if the task is cancelled while waiting.
    static func step(_ work: () -> Void) async {
        await begin()
        guard !Task.isCancelled else { return }
        work()
        ended()
    }
}
