import SwiftUI

extension View {
    /// `.task(id:)` for a view on a page a tile keeps built behind its front (TilesView keeps the last
    /// pages a tile showed, hidden, `tileFront` false): while hidden the task waits, holding the id it
    /// last ran with, and runs once when the page comes forward if its id moved meanwhile. Outside the
    /// tiles (`tileFront` true by default) it's `.task(id:)` (lane speed-audit-8: after every change the
    /// hidden Today page read its questions, summary and prayer checks again).
    func frontTask(id: String, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(FrontTask(id: id, action: action))
    }
}

private struct FrontTask: ViewModifier {
    @Environment(\.tileFront) private var front
    let id: String
    let action: @MainActor @Sendable () async -> Void
    /// The id the task last ran with: the key while the page is hidden.
    @State private var ran: String?

    func body(content: Content) -> some View {
        let key = FrontTaskKey.key(front: front, id: id, ran: ran)
        content.task(id: key) {
            ran = key
            ReaderWork.count(front ? "frontTaskRan" : "frontTaskRanHidden")
            // A turn each: a page's tasks start together and ran in one drain of the main queue, Today's
            // reads a single block of 2.5 s in half its first opens (lane speed-audit-14).
            await MainSteps.begin()
            guard !Task.isCancelled else { return }
            await action()
            MainSteps.ended()
        }
    }
}
