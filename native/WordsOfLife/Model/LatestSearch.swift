import Foundation

/// A search run as someone types (search by meaning, the library's topic and article fields): it
/// waits for a pause in the typing, runs, and shows its answer. SwiftUI's `.task(id:)` cancels it
/// when the words change, and only a search still wanted shows anything, so an older one that
/// finishes late (search by meaning's model doesn't stop when cancelled) never replaces a newer
/// one's results or ends its "looking" (wol-1015-meaning-search-stale-result).
enum LatestSearch {
    enum Phase<Value> {
        case looking
        case found(Value)
        case failed(String)
    }

    /// Waits `pause`, then runs `search`, telling `show` it's looking and then what it found, unless
    /// this task was cancelled meanwhile.
    @MainActor static func run<Value>(after pause: Duration, _ search: () async throws -> Value, show: (Phase<Value>) -> Void) async {
        try? await Task.sleep(for: pause)
        guard !Task.isCancelled else { return }
        show(.looking)
        do {
            let value = try await search()
            guard !Task.isCancelled else { return }
            show(.found(value))
        } catch {
            if !Task.isCancelled { show(.failed(error.localizedDescription)) }
        }
    }

    /// Runs `work` (a search's query) on a worker, so the main actor answers taps while it runs
    /// (wol-1015-topic-search-in-body). The caller cancelled cancels the worker: a detached task
    /// doesn't hear of it by itself, and each `.task(id:)` change left another whole read running.
    static func onWorker<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let worker = Task.detached(priority: .userInitiated, operation: work)
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }
}
