import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Lane trial-counters (docs/lanes/trial-counters.md): the uses on trial that had no action of their own
// to be counted in. Each is one deliberate act of his, counted once where it completes: a fixed id and a
// number, nothing of the study. The other four are counted in their own actions (`addOwnBook`,
// `addBoardZone`, `startReadingAloud`, `openJournalDay`).

/// All days' sheet for one plan's row on Today (decision 238). Opening it is the use: the sheet drawn,
/// closed, or the row drawn again (a relaunch) counts nothing.
struct AllDaysDoor {
    var showing = false

    @MainActor mutating func open() {
        guard !showing else { return }
        showing = true
        FeatureUse.count(.planAllDays)
    }
}

/// A side margin opened by hand (decision 241): the page moved sideways under a finger or the trackpad
/// and came to rest in a margin it wasn't in. One count per move, where it ends; never per scroll event,
/// and never for a move that ends back at the text or goes further into the same margin.
enum SideMarginUse {
    /// How far from the text centred the page must rest for a margin to be the one opened (a stray
    /// sideways wobble while scrolling down is less; a margin is 300 points).
    static let reach: CGFloat = 40

    static func opened(from start: CGFloat, to end: CGFloat, home: CGFloat) -> Bool {
        let was = start - home, now = end - home
        guard abs(now) >= reach else { return false }
        return abs(was) < reach || (was < 0) != (now < 0)
    }

    @MainActor static func moved(from start: CGFloat, to end: CGFloat, home: CGFloat) {
        guard opened(from: start, to: end, home: home) else { return }
        FeatureUse.count(.sideMarginOpen)
    }
}

#if os(iOS)
/// The iPad's sideways scroller tells where a drag began and where it will come to rest (once per drag:
/// UIKit's own two calls for a drag, never the one it makes for every frame the page moves).
@MainActor final class SideMarginWatch: NSObject, UIScrollViewDelegate {
    private let home: () -> CGFloat
    private var start: CGFloat?

    init(home: @escaping () -> CGFloat) { self.home = home }

    func scrollViewWillBeginDragging(_ scroll: UIScrollView) { start = scroll.contentOffset.x }

    func scrollViewWillEndDragging(_ scroll: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
        guard let from = start else { return }
        start = nil
        SideMarginUse.moved(from: from, to: target.pointee.x, home: home())
    }
}
#else
/// The Mac's chapter scroll view tells where a scroll by hand began and where it came to rest (AppKit's
/// live scroll: two fingers on the trackpad with its momentum, or the scroller dragged), once per scroll.
final class SideMarginWatch: NSObject {
    private weak var scroll: NSScrollView?
    private let home: () -> CGFloat
    private var start: CGFloat?

    init(_ scroll: NSScrollView, home: @escaping () -> CGFloat) {
        self.scroll = scroll
        self.home = home
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(began), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        center.addObserver(self, selector: #selector(ended), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    }

    @MainActor @objc private func began() { start = scroll?.contentView.bounds.origin.x }

    @MainActor @objc private func ended() {
        guard let from = start, let scroll else { return }
        start = nil
        SideMarginUse.moved(from: from, to: scroll.contentView.bounds.origin.x, home: home())
    }
}
#endif

extension AppModel {
    /// A web link in a book's words, opened by the book reader's `.web` target. BibleProject's Listen
    /// links (decision 239) are the use counted: one per link opened, never for the page that shows it.
    func openWebLink(_ url: URL, with open: (URL) -> Void) {
        open(url)
        if Self.isBibleProject(url) { FeatureUse.count(.bibleProjectListen) }
    }

    nonisolated static func isBibleProject(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "bibleproject.com" || host.hasSuffix(".bibleproject.com")
    }
}
