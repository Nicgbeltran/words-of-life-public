import Foundation

/// What a page kept built behind its tile's front (`tileFront` false, TilesView) read last, given back
/// while it stays hidden for the same `key` (what would make the value something else: the chapter, the
/// width), so a hidden page reads nothing from the study: after every save the hidden Bible worked out
/// its text's inputs and hidden Today its cards, a quarter of Save's freeze on his study (lane
/// speed-audit-12). What's read only through this doesn't invalidate the view at the next change either
/// (other reads in its body still do), and `tileFront` turning true draws it again from fresh reads, in
/// the same pass that shows it: the press that brings the page forward pays for what it needs then.
@MainActor final class KeptWhileHidden<Value> {
    private var kept: (key: String, value: Value)?

    func value(front: Bool, key: String = "", make: () -> Value) -> Value {
        if !front, let kept, kept.key == key {
            ReaderWork.count("hiddenPageReadKept")
            return kept.value
        }
        let made = make()
        kept = (key, made)
        return made
    }
}

/// Whether a page is in front now, for work that outlives a body (a `frontTask`'s run): read at each step, where
/// the body's `tileFront` would be the value from when the run began (lane speed-audit-13).
@MainActor final class PageShowing { var now = true }
