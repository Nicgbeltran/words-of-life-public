import SwiftUI
import XCTest

/// Lane today-columns (2026-11-09): Today's columns size a card only at its column's width, and place it
/// at the height that sizing gave, so no card runs into the next. They placed each card at a fixed height,
/// which SwiftUI answers as a second sizing of every card that changed (a whole list), and a card proposed
/// exactly its own height could come out shorter than its slot (seen in renders of his study, not here).
@MainActor final class TodayColumnsTests: XCTestCase {
    /// Every proposal each card was sized at, and the bounds it was placed in.
    final class Sizings {
        var proposals: [Int: [ProposedViewSize]] = [:]
        var sizes: [Int: [CGSize]] = [:]
        var placed: [Int: CGRect] = [:]
        /// Kept across passes: a card that didn't change isn't placed again.
        var everPlaced: [Int: CGRect] = [:]
        func reset() { proposals = [:]; sizes = [:]; placed = [:] }
    }

    /// A card that writes down each sizing SwiftUI asks of it (one per change and proposal: SwiftUI
    /// keeps the answer otherwise) and passes everything else to its content.
    struct Counted: Layout {
        let index: Int
        let sizings: Sizings
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let size = subviews.first?.sizeThatFits(proposal) ?? .zero
            sizings.proposals[index, default: []].append(proposal)
            sizings.sizes[index, default: []].append(size)
            return size
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            sizings.placed[index] = bounds
            sizings.everPlaced[index] = bounds
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }

    struct Page: View {
        let sizings: Sizings
        let lines: [Int]
        var body: some View {
            TodayColumns(columns: 2) {
                ForEach(lines.indices, id: \.self) { index in
                    Counted(index: index, sizings: sizings) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(0..<lines[index], id: \.self) { line in
                                Text("Card \(index), line \(line): words enough to wrap at a column's width")
                            }
                        }
                    }
                }
            }
            .frame(width: 600)
        }
    }

    private func pump(_ view: NSView) {
        for _ in 0..<6 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// One card's list grows: that card alone is sized again, once, at its column's width with no
    /// height, and is placed at the height it asked for; the cards that didn't change aren't sized.
    func testACardThatChangesIsSizedOnlyAtItsWidth() {
        let sizings = Sizings()
        let host = NSHostingView(rootView: Page(sizings: sizings, lines: [2, 3, 1, 4]))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 900)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        pump(host)
        XCTAssertEqual(sizings.placed.count, 4, "every card placed")

        sizings.reset()
        host.rootView = Page(sizings: sizings, lines: [2, 7, 1, 4])
        pump(host)
        let changed = sizings.proposals[1] ?? []
        XCTAssertFalse(changed.isEmpty, "the card that changed is sized again")
        XCTAssertTrue(changed.allSatisfy { $0.height == nil },
                      "sized only at its column's width, never again at a height to be placed: \(changed)")
        XCTAssertEqual(Set(changed.compactMap(\.width)).count, 1, "one width, its column's")
        // SwiftUI's own per-proposal cache answers the cards that didn't change, though the columns'
        // cache is reset on every change: why they never measured every card again (the lane's finding).
        for index in [0, 2, 3] {
            XCTAssertNil(sizings.proposals[index], "card \(index) didn't change and isn't sized again")
        }
        // Placed at exactly the height its sizing at the column's width gave.
        let asked = zip(changed, sizings.sizes[1] ?? []).first { $0.0.height == nil }?.1.height ?? -1
        XCTAssertEqual(sizings.placed[1]?.height ?? 0, asked, accuracy: 0.5, "placed at the height it asked for")
        // And nothing runs into the card under it: down each column, a gap between cards.
        let byColumn = Dictionary(grouping: sizings.everPlaced.values, by: { $0.minX.rounded() })
        XCTAssertEqual(byColumn.count, 2, "two columns")
        for (_, cards) in byColumn {
            let down = cards.sorted { $0.minY < $1.minY }
            for (above, below) in zip(down, down.dropFirst()) {
                XCTAssertLessThanOrEqual(above.maxY + 14, below.minY + 0.5, "a card ran into the one under it: \(above) over \(below)")
            }
        }
    }
}
