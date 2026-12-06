import CoreGraphics
import Foundation
import SwiftUI

/// Where Today's columns break (decision 191): the cards keep their order, down the first column
/// and on into the next, and the breaks fall where the tallest column is shortest, so the columns
/// end close together instead of one running on beside empty page.
enum TodayColumnBreaks {
    /// The first card of each column, for cards of these heights with `gap` between cards in a
    /// column. Never more columns than cards; no cards gives no columns.
    static func starts(heights: [Double], columns: Int, gap: Double) -> [Int] {
        let count = heights.count, k = min(max(columns, 1), count)
        guard k > 0 else { return [] }
        // prefix[i] is the first i cards' heights; a run i..<j is their sum plus the gaps between.
        var prefix = [0.0]
        for h in heights { prefix.append(prefix.last! + h) }
        func run(_ i: Int, _ j: Int) -> Double { prefix[j] - prefix[i] + gap * Double(j - i - 1) }
        // best[c][j]: the lowest tallest column for the first j cards in c columns; from[c][j] where
        // its last column starts. A dozen or so cards make this a few hundred steps.
        var best = Array(repeating: Array(repeating: Double.infinity, count: count + 1), count: k + 1)
        var from = Array(repeating: Array(repeating: 0, count: count + 1), count: k + 1)
        best[0][0] = 0
        for c in 1...k {
            for j in c...count {
                for i in (c - 1)..<j where best[c - 1][i] < .infinity {
                    let tallest = max(best[c - 1][i], run(i, j))
                    // Ties keep the earlier break, so a column fills before the next begins.
                    if tallest < best[c][j] - 0.5 { best[c][j] = tallest; from[c][j] = i }
                }
            }
        }
        var result: [Int] = [], j = count
        for c in stride(from: k, through: 1, by: -1) { j = from[c][j]; result.append(j) }
        return result.reversed()
    }
}

extension TodayColumnBreaks {
    /// Where each card goes, from the cards' heights at a column's width: down a column and on into
    /// the next (`starts`), every card its column's width, a card without height (hidden) left out
    /// (TodayColumns, lane speed-audit-3: the layout keeps these per width).
    static func frames(heights: [CGFloat], column: CGFloat, columns n: Int, spacing: CGFloat, gap: CGFloat) -> [CGRect] {
        let shown = heights.indices.filter { heights[$0] > 0.5 }
        let starts = starts(heights: shown.map { Double(heights[$0]) }, columns: n, gap: Double(gap))
        var frames = Array(repeating: CGRect(x: 0, y: 0, width: column, height: 0), count: heights.count)
        for (c, start) in starts.enumerated() {
            let end = c + 1 < starts.count ? starts[c + 1] : shown.count
            let x = CGFloat(c) * (column + spacing)
            var y: CGFloat = 0
            for index in shown[start..<end] {
                frames[index] = CGRect(x: x, y: y, width: column, height: heights[index])
                y += heights[index] + gap
            }
        }
        return frames
    }
}

/// Today's cards in balanced columns (decision 191): each column `TodayColumnBreaks` gives, the
/// cards stacked in it at the column's width. A card with nothing to show (no height) takes no gap.
struct TodayColumns: Layout {
    var columns: Int
    /// False on the page kept hidden behind its tile's front: the frames it has stand, not measured again
    /// for a page nobody sees (every card, on each change; lane speed-audit-12).
    var front = true
    var spacing: CGFloat = 26
    var gap: CGFloat = 14

    /// The cards' heights at a width, kept between the layout's passes: each pass measured every
    /// card again (a card is a whole list), twice per pass, 0.4 s of Today's open on his study (lane
    /// speed-audit-3). SwiftUI makes the cache again when the cards change.
    struct Cache {
        var width: CGFloat = -1
        var frames: [CGRect] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { if front { cache = Cache() } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: frames(width: width, subviews: subviews, cache: &cache).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        // Each card proposed as it was measured, its column's width and no height: a fixed height was
        // a second sizing of every card that changed (a whole list), and a card proposed exactly its
        // own height could come out a line short of its slot (lane today-columns).
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews, cache: &cache)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [CGRect] {
        if cache.width == width, cache.frames.count == subviews.count { return cache.frames }
        let n = max(1, columns)
        let column = max(0, (width - spacing * CGFloat(n - 1)) / CGFloat(n))
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
        let frames = TodayColumnBreaks.frames(heights: heights, column: column, columns: n, spacing: spacing, gap: gap)
        cache = Cache(width: width, frames: frames)
        return frames
    }
}
