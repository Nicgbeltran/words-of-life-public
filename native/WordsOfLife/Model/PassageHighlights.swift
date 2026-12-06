import Foundation
import SwiftUI

// Highlighting a passage that isn't the reader's selection: a cross reference's preview offers the
// usual colours for the verses it shows (decision 106; the author, 2026-10-17: "all the
// cross-reference verses I can highlight"). The highlight is the reader's own: on NASB95's whole
// verses, filed as the reader files, into the note being written into, and undone the same way.

extension AppModel {
    /// A passage's whole verses in one chapter, as a highlight's anchor on NASB95; nil for a
    /// chapter the library hasn't or a verse missing in the source.
    func passageAnchor(_ p: Daily.Passage) -> Anchor? {
        guard p.start >= 1, p.end >= p.start, let chapter = library.chapter(p.book, p.chapter) else { return nil }
        return try? StudyActions.anchor(in: chapter, start: p.start, end: p.end)
    }

    /// The colour those whole verses are highlighted in now, if they are.
    func passageHighlight(_ p: Daily.Passage) -> String? {
        _ = revision
        guard let anchor = passageAnchor(p) else { return nil }
        return actions.marks(on: anchor, in: historyIsNow && !showsOtherBible ? library.chapter(p.book, p.chapter) : nil).first?.color
    }

    /// Highlights the passage's whole verses in `color`, or recolours its highlight there.
    func highlightPassage(_ p: Daily.Passage, color: String) {
        guard let anchor = passageAnchor(p) else { return }
        do {
            let marks = actions.marks(on: anchor, in: historyIsNow && !showsOtherBible ? library.chapter(p.book, p.chapter) : nil)
            let made = try actions.highlight(anchor, color: color, style: marks.first?.style ?? "fill", target: marks.first,
                                             notebookUID: filingNotebookUID, noteUID: noteForNewMarks,
                                             in: historyIsNow && !showsOtherBible ? library.chapter(p.book, p.chapter) : nil)
            highlightMade(made, new: marks.isEmpty)
            lastColor = color
            message = "Highlighted \(anchor.reference)"
            changed()
        } catch { report(error) }
    }

    /// Takes the passage's highlight off (Undo highlight change brings it back).
    func removePassageHighlight(_ p: Daily.Passage) {
        guard let anchor = passageAnchor(p), let mark = actions.marks(on: anchor, in: historyIsNow && !showsOtherBible ? library.chapter(p.book, p.chapter) : nil).first else { return }
        removeHighlight(mark)
        message = "Highlight taken off \(anchor.reference)"
    }
}

// MARK: A cross reference's preview and its margin labels

enum CrossReferencePreview {
    /// The section verses `passage` sit in: from the last section (or stanza) heading at or before
    /// its first verse to the verse before the next heading after its last (that verse too where
    /// NASB begins the section mid-verse), and that heading's words. A section of more than `most`
    /// verses (or a chapter with no headings) shows `around` verses either side of the passage.
    static func section(of passage: ClosedRange<Int>, headings: [NasbHeading], last: Int, most: Int = 30,
                        around: Int = 4) -> (from: Int, to: Int, heading: String?) {
        let marks = headings.filter { $0.kind == .section || $0.kind == .stanza }
        let before = marks.filter { $0.verse <= passage.lowerBound }.max { ($0.verse, $0.at) < ($1.verse, $1.at) }
        let after = marks.filter { $0.verse > passage.upperBound }.min { ($0.verse, $0.at) < ($1.verse, $1.at) }
        let end = max(last, passage.upperBound)
        var from = min(before?.verse ?? 1, passage.lowerBound)
        var to = max(after.map { $0.at > 0 ? $0.verse : $0.verse - 1 } ?? end, passage.upperBound)
        if before == nil && after == nil || to - from + 1 > most {
            from = max(from, passage.lowerBound - around)
            to = min(to, passage.upperBound + around)
        }
        return (max(1, from), min(max(to, passage.upperBound), end), before?.text)
    }

    /// Where section mode's verses split into two paragraphs (the context before the passage, less
    /// the verse just before it; then the rest), so scrolling to the second keeps a verse of context
    /// above the passage. `inside`: whether each line is the passage's.
    static func split(_ inside: [Bool]) -> Int {
        guard let first = inside.firstIndex(of: true) else { return 0 }
        return max(0, first - 1)
    }

    /// "+20 more" as a link that lists them all (the commentary tab's band, folded).
    static let moreURL = URL(string: "wol-gloss:more")!

    /// A row of short labels ("Rom 6:14 · 2Cor 3:17 · +20 more"; the folded band in the commentary
    /// tab, ColumnCrossRefs.swift, as the margin's gloss had them): each label a link to its passage,
    /// the count a link to the whole list, the dots between them plain (in `dots`).
    static func linked(_ line: String, links: [String: String], dots: Color? = nil) -> AttributedString {
        var out = AttributedString()
        for (i, token) in line.components(separatedBy: " · ").enumerated() {
            if i > 0 {
                var dot = AttributedString(" · ")
                if let dots { dot.foregroundColor = dots }
                out += dot
            }
            var piece = AttributedString(token)
            if let link = links[token], let url = URL(string: link) {
                piece.link = url
            } else if token.hasPrefix("+") {
                piece.link = moreURL
            }
            out += piece
        }
        return out
    }

}

