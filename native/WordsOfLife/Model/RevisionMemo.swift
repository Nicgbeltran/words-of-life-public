import Foundation

/// A value a view works out from the study, kept until its key changes (lane speed-audit): the
/// reader asked the study for the chapter's end card and its unanchored marks on every redraw, and
/// the selection bar for the selected words' Greek. The key names what the value depends on (the
/// study's revision, the place, the selection); a redraw with the same key costs a comparison.
/// Held in a view as `@State` (a class, so working it out in the body changes no state SwiftUI
/// watches), one per view.
final class RevisionMemo<Value> {
    private var key: String?
    private var kept: Value?
    /// How many times the value was built (the tests: once per key).
    private(set) var builds = 0

    func value(for key: String, _ build: () -> Value) -> Value {
        if let kept, key == self.key { return kept }
        let made = build()
        self.key = key
        kept = made
        builds += 1
        return made
    }
}
