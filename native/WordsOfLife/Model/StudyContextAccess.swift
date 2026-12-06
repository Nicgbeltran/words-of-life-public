import Foundation
import SwiftData

/// A callback may outlive a window or its study. Resolve its original context only for a
/// synchronous operation, keeping the container alive for that operation, never for a wait.
@MainActor
final class StudyContextAccess {
    private weak var container: ModelContainer?
    private weak var context: ModelContext?
    private var retired = false

    init(_ context: ModelContext) {
        self.container = context.container
        self.context = context
    }

    var isAvailable: Bool { withActions { _ in true } == true }

    /// Call BEFORE erasing/replacing a study. Erasing removes its stores even while the
    /// container object is still alive; neither it nor its old context can then be reused.
    func invalidate() { retired = true; context = nil; container = nil }

    func withActions<Value>(_ operation: (StudyActions) throws -> Value) rethrows -> Value? {
        guard !retired, let container, let context, context.container === container else { return nil }
        defer { withExtendedLifetime(container) {} }
        // SwiftData's synchronous fetch/save can leave autoreleased framework objects owning
        // its context. Drain them before this weak lease returns, rather than at the next
        // run-loop/actor turn (which may be after a delayed callback's wait).
        return try autoreleasepool { try operation(StudyActions(context: context)) }
    }
}
