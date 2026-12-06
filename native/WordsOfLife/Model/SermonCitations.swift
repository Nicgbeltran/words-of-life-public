import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Cited verses marked in the reader's text (docs/redesign.md › Follow-ups built; decision 80).
// While a sermon is open, the verses of the chapter showing that it cites get a quiet mark before
// their numbers: a small dot in the sermons' brown, not a highlight, so it never meets a highlight
// (on the words), a note's pen (after the number) or the commentary's dotted line (under it).
// Hovering on the Mac, or a tap or long press on the iPad, says "Cited in “Held by God”", and
// VoiceOver reads the same words. With no sermon open there are none.

/// The verses of the chapter showing that the sermon you're in cites, and its title.
struct CitedVerses: Equatable, Sendable {
    var verses: Set<Int>
    /// The sermon's title as its strip shows it ("Held by God").
    var sermon: String

    /// What the mark says on hover, a tap and to VoiceOver.
    var words: String { "Cited in “\(sermon)”" }
    /// For the chapter layout's key: the page is set again when these change.
    var key: String { sermon + ":" + verses.sorted().map(String.init).joined(separator: ",") }
}

enum SermonCitations {
    /// The verses of `book` `chapter` (1 to `last`) these passages take in: a passage's verses in
    /// it ("Romans 8:31", "8:35–37"), the rest of the chapter for a passage running on into the
    /// next ("Romans 8:38–9:5"), from its start for one running in from the last ("Romans
    /// 7:24–8:2"), and every verse of a chapter cited whole ("Romans 8", "Romans 7–8").
    static func verses(_ passages: [PassageRef], book: String, chapter: Int, last: Int) -> Set<Int> {
        guard last >= 1 else { return [] }
        var found = Set<Int>()
        for p in passages where p.book == book {
            let end = max(p.chapter, p.endChapter ?? p.chapter)
            guard p.chapter <= chapter, chapter <= end else { continue }
            let from = chapter == p.chapter ? (p.verse ?? 1) : 1
            let to: Int
            if end == p.chapter {
                // Within one chapter: its verses, or the whole chapter.
                to = p.verse.map { p.endVerse ?? $0 } ?? last
            } else {
                to = chapter == end ? (p.endVerse ?? last) : last
            }
            let lower = max(1, from), upper = min(last, to)
            if lower <= upper { found.formUnion(lower...upper) }
        }
        return found
    }
}

extension AppModel {
    /// The verses of this chapter the sermon you're in cites, for the reader's marks: its cited
    /// passages, as its strip and "cited here" list them, not its own passage (the sermon's text,
    /// its "Sermon passage" chip). Nil with no sermon open, or none cited in the chapter. With a
    /// journal day's page open they are that day's (`citingSermon`, App/JournalModel.swift), as Add
    /// reference only cites into it then.
    func citedInSermon(_ chapter: Library.Chapter) -> CitedVerses? {
        guard let sermon = citingSermon else { return nil }
        // Once per sermon, chapter and change of the study: the layout asks before its own cache,
        // so this was a fetch of the sermon's passages on every redraw (lane speed-audit).
        let key = "\(sermon.uid)|\(chapter.book) \(chapter.chapter)|\(revision)"
        if let memo = citedInSermonMemo, memo.key == key { return memo.cited }
        let main = sermon.mainPassage?.formatted
        let cited = actions.passages(of: sermon).map(\.passage).filter { $0.formatted != main }
        let verses = SermonCitations.verses(cited, book: chapter.book, chapter: chapter.chapter, last: chapter.verses.last?.number ?? 0)
        let result = verses.isEmpty ? nil : CitedVerses(verses: verses, sermon: sermon.displayTitle)
        citedInSermonMemo = (key, result)
        return result
    }
}

extension ChapterLayout {
    /// The mark before a cited verse's number: a dot in the sermons' brown (ContentKind.sermon), at
    /// the height of the raised numbers, drawn as a small picture in the text (an attachment), so
    /// VoiceOver reads its words where a dot character would be read as "bullet". The Mac shows
    /// the words on hover (its tool tip); a click or a tap is its target. A word joiner keeps it on
    /// its number's line.
    static func citedMark(_ cited: CitedVerses, fontSize: CGFloat, font: PlatformFont, dark: Bool, paragraph: NSParagraphStyle,
                          target: TargetRef) -> NSAttributedString {
        let words = cited.words
        // A little wider than the dot, the dot at its right: room to hit it, close to its number.
        let box = CGSize(width: (fontSize * 0.55).rounded(), height: (fontSize * 0.5).rounded())
        let dot = max(4, (fontSize * 0.26).rounded())
        let spot = CGRect(x: box.width - dot - 1.5, y: (box.height - dot) / 2, width: dot, height: dot)
        let brown = sermonBrown(dark: dark)
        #if os(macOS)
        let image = NSImage(size: box, flipped: false) { _ in
            brown.setFill()
            NSBezierPath(ovalIn: spot).fill()
            return true
        }
        image.accessibilityDescription = words
        #else
        let image = UIGraphicsImageRenderer(size: box).image { _ in
            brown.setFill()
            UIBezierPath(ovalIn: spot).fill()
        }.withRenderingMode(.alwaysOriginal)
        image.accessibilityLabel = words
        #endif
        // Keyed by what it shows, so the mark compares equal from one build to the next (lane N1).
        let attachment = KeyedAttachment(key: "cited|\(cited.key)|\(fontSize)|\(font.pointSize)|\(dark)")
        attachment.image = image
        // The raised numbers' middle: their lift (ChapterLayout's 0.36 of the size) and half their x-height.
        let middle = fontSize * 0.36 + font.pointSize * 0.36
        attachment.bounds = CGRect(x: 0, y: (middle - box.height / 2).rounded(), width: box.width, height: box.height)
        let mark = NSMutableAttributedString(attachment: attachment)
        mark.append(NSAttributedString(string: "\u{2060}"))
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph, targetKey: target]
        #if os(macOS)
        attributes[.toolTip] = words
        attributes[.cursor] = NSCursor.pointingHand
        #endif
        mark.addAttributes(attributes, range: NSRange(location: 0, length: mark.length))
        return mark
    }

    /// Each cited verse's mark with its number and words, in the page's text: where VoiceOver's
    /// rotor goes (CitedRotor).
    var citedRanges: [(verse: Int, range: NSRange)] {
        var found: [(verse: Int, range: NSRange)] = []
        text.enumerateAttribute(Self.targetKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard case .cited(let verse)? = Self.target(value) else { return }
            let end = verseRanges[verse].map(NSMaxRange) ?? NSMaxRange(range)
            found.append((verse, NSRange(location: range.location, length: max(range.length, end - range.location))))
        }
        return found
    }

    /// The sermons' brown for the page's light or dark (the layout is made for one of them).
    static func sermonBrown(dark: Bool) -> PlatformColor {
        let color = PlatformColor(ContentKind.sermon.color)
        #if os(macOS)
        var resolved = color
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        return resolved
        #else
        return color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        #endif
    }
}

/// VoiceOver and the cited verses: a rotor on the chapter's text view named for the sermon
/// ("Cited in “Held by God”") that steps from one cited verse to the next, reading each. An
/// NSTextView doesn't hand VoiceOver an attachment's description (checked 2026-10-12), so the
/// mark's own words reach it this way on the Mac; on the iPad the mark's picture carries them too.
@MainActor
enum CitedRotor {
    /// The verse's line for VoiceOver ("Verse 28, cited in “Held by God”").
    nonisolated static func label(_ verse: Int, _ cited: CitedVerses) -> String { "Verse \(verse), cited in “\(cited.sermon)”" }

    /// The next or previous cited verse from a place in the text (nil: from the start or the end).
    nonisolated static func step(_ items: [(verse: Int, range: NSRange)], from at: Int?, next: Bool) -> (verse: Int, range: NSRange)? {
        guard let at else { return next ? items.first : items.last }
        return next ? items.first { $0.range.location > at } : items.last { $0.range.location < at }
    }

    #if os(macOS)
    private static var searchKey: UInt8 = 0

    /// The text view's rotor for this layout (none when nothing is cited).
    static func attach(to view: NSTextView, layout: ChapterLayout) {
        let items = layout.citedRanges
        guard let cited = layout.cited, !items.isEmpty else {
            if !view.accessibilityCustomRotors().isEmpty { view.setAccessibilityCustomRotors([]) }
            objc_setAssociatedObject(view, &searchKey, nil, .OBJC_ASSOCIATION_RETAIN)
            return
        }
        let search = Search(view: view, items: items, cited: cited)
        // The rotor holds its search weakly: the text view keeps it.
        objc_setAssociatedObject(view, &searchKey, search, .OBJC_ASSOCIATION_RETAIN)
        view.setAccessibilityCustomRotors([NSAccessibilityCustomRotor(label: cited.words, itemSearchDelegate: search)])
    }

    final class Search: NSObject, NSAccessibilityCustomRotorItemSearchDelegate {
        weak var view: NSView?
        let items: [(verse: Int, range: NSRange)]
        let cited: CitedVerses

        init(view: NSView, items: [(verse: Int, range: NSRange)], cited: CitedVerses) {
            self.view = view
            self.items = items
            self.cited = cited
        }

        func rotor(_ rotor: NSAccessibilityCustomRotor,
                   resultFor search: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
            guard let view, let item = CitedRotor.step(items, from: search.currentItem?.targetRange.location,
                                                       next: search.searchDirection != .previous) else { return nil }
            let result = NSAccessibilityCustomRotor.ItemResult(targetElement: view)
            result.targetRange = item.range
            result.customLabel = CitedRotor.label(item.verse, cited)
            return result
        }
    }
    #else
    /// The text view's rotor for this layout (none when nothing is cited).
    static func attach(to view: UITextView, layout: ChapterLayout) {
        let items = layout.citedRanges
        guard let cited = layout.cited, !items.isEmpty else {
            if view.accessibilityCustomRotors?.isEmpty == false { view.accessibilityCustomRotors = nil }
            return
        }
        view.accessibilityCustomRotors = [UIAccessibilityCustomRotor(name: cited.words) { [weak view] predicate in
            guard let view else { return nil }
            let at = predicate.currentItem.targetRange.map { view.offset(from: view.beginningOfDocument, to: $0.start) }
            guard let item = CitedRotor.step(items, from: at, next: predicate.searchDirection != .previous),
                  let start = view.position(from: view.beginningOfDocument, offset: item.range.location),
                  let end = view.position(from: start, offset: item.range.length),
                  let range = view.textRange(from: start, to: end) else { return nil }
            return UIAccessibilityCustomRotorItemResult(targetElement: view, targetRange: range)
        }]
    }
    #endif
}
