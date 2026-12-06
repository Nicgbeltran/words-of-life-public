import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the Bible reader's text has done since launch, in debug builds: chapter layouts built, text
/// set in a text view, overlays placed, and the time each took (main thread). Lane N1's checks read
/// it (docs/lanes/n1-verse-blocks.md: a save must build and set no chapter text), and so does the
/// writing layer's UI-test dump, so the run before a change and the run after it report the same
/// numbers. A shipping build counts nothing.
enum ReaderWork {
    #if DEBUG
    // Under a lock: a page's strokes are converted on a worker (PencilConversion.LoadedStrokes) and
    // counted there, while the main actor counts its own (lane speed-audit).
    private static let lock = NSLock()
    nonisolated(unsafe) private static var countsHeld: [String: Int] = [:]
    nonisolated(unsafe) private static var secondsHeld: [String: Double] = [:]
    static var counts: [String: Int] { lock.lock(); defer { lock.unlock() }; return countsHeld }
    static var seconds: [String: Double] { lock.lock(); defer { lock.unlock() }; return secondsHeld }
    #endif

    /// Runs `work`, counted and timed under `name`.
    @discardableResult
    static func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        #if DEBUG
        let began = CFAbsoluteTimeGetCurrent()
        defer { add(name, since: began) }
        #endif
        return try work()
    }

    /// One more of `name`, timed from `began` (CFAbsoluteTimeGetCurrent) to now.
    static func add(_ name: String, since began: CFAbsoluteTime) {
        #if DEBUG
        let took = CFAbsoluteTimeGetCurrent() - began
        lock.lock()
        countsHeld[name, default: 0] += 1
        secondsHeld[name, default: 0] += took
        lock.unlock()
        #endif
    }

    /// One more of `name`, untimed.
    static func count(_ name: String) {
        #if DEBUG
        lock.lock()
        countsHeld[name, default: 0] += 1
        lock.unlock()
        #endif
    }

    #if DEBUG
    /// The last few things worth saying (a refused save), for the dump.
    nonisolated(unsafe) private(set) static var notes: [String] = []
    #endif
    /// Its words are only worked out in a debug build.
    static func note(_ words: @autoclosure () -> String) {
        #if DEBUG
        notes = Array((notes + [words()]).suffix(8))
        #endif
    }

    /// How many of `name` so far (0 in a shipping build).
    static func count(of name: String) -> Int {
        #if DEBUG
        lock.lock(); defer { lock.unlock() }
        return countsHeld[name] ?? 0
        #else
        return 0
        #endif
    }

    /// Every count and its milliseconds, for a dump: `{"layoutBuilds": [3, 41.2], …}`.
    static var report: [String: [Double]] {
        #if DEBUG
        var out: [String: [Double]] = [:]
        let (counts, seconds) = (counts, seconds)
        for (name, n) in counts { out[name] = [Double(n), ((seconds[name] ?? 0) * 10_000).rounded() / 10] }
        return out
        #else
        return [:]
        #endif
    }
}


/// Counts the lines TextKit lays out in the Bible's text views (`ReaderWork` "linesLaidOut"), as
/// their layout manager's delegate in debug builds; English order's delegate (InterlinearBreaks)
/// takes its place while it shows and counts the same way. A shipping build never sets it.
final class ReaderLineCounter: NSObject, NSLayoutManagerDelegate {
    nonisolated(unsafe) static let shared = ReaderLineCounter()

    /// The delegate a chapter's layout manager starts with: the counter in debug builds, else none.
    static var standing: NSLayoutManagerDelegate? {
        #if DEBUG
        return shared
        #else
        return nil
        #endif
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<CGRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        ReaderWork.count("linesLaidOut")
        return false
    }
}
