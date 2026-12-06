import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The chapter's text changed in place, never set again (lane N1, docs/lanes/n1-verse-blocks.md:
/// verse blocks). When the reader's chapter is the same and only what's made from the study changed
/// (a highlight, a note's pen, room opened or grown), the text view is given only the stretch that
/// differs between the text it was last given and the new build, so TextKit lays out again only what
/// that edit reaches, instead of the whole chapter. The new build is a whole fresh `ChapterLayout`,
/// so the text after the splice is exactly the fresh build's and so is everything the layout knows
/// (segments, targets, room breaks); the targets and attachments compare by what they are
/// (`ChapterLayout.TargetRef`, `KeyedAttachment`), so text that didn't change compares equal.
///
/// The difference is worked out against the text the view was last given, not its storage: TextKit
/// fixes a storage's attributes as it takes them (a font for a character the face hasn't, as the
/// notes' ✎), so the storage never compares equal to what it was given. The same fixing then runs
/// on the spliced stretch, so the storage ends as a fresh set of the new text would leave it.
enum ChapterSplice {
    /// Where the new text differs from the old: the range it replaces in the old, and its range in the new.
    struct Change: Equatable {
        var old: NSRange
        var new: NSRange
    }

    /// The one stretch where `new` differs from `old` (the common start and end, by characters and
    /// by attribute runs, taken off); nil when they're equal.
    static func difference(_ old: NSAttributedString, _ new: NSAttributedString) -> Change? {
        let a = old.string as NSString, b = new.string as NSString
        let la = a.length, lb = b.length
        var ca = [unichar](repeating: 0, count: la), cb = [unichar](repeating: 0, count: lb)
        a.getCharacters(&ca, range: NSRange(location: 0, length: la))
        b.getCharacters(&cb, range: NSRange(location: 0, length: lb))
        let shortest = min(la, lb)
        // The characters in common at the start, then the attributes over them, run by run.
        var same = 0
        while same < shortest && ca[same] == cb[same] { same += 1 }
        var prefix = 0
        while prefix < same {
            var ra = NSRange(), rb = NSRange()
            let da = old.attributes(at: prefix, longestEffectiveRange: &ra, in: NSRange(location: prefix, length: same - prefix))
            let db = new.attributes(at: prefix, longestEffectiveRange: &rb, in: NSRange(location: prefix, length: same - prefix))
            guard (da as NSDictionary).isEqual(to: db) else { break }
            prefix = min(NSMaxRange(ra), NSMaxRange(rb), same)
        }
        // The same at the end, never reaching into the start's.
        let room = shortest - prefix
        var tail = 0
        while tail < room && ca[la - 1 - tail] == cb[lb - 1 - tail] { tail += 1 }
        var suffix = 0
        while suffix < tail {
            let ia = la - 1 - suffix, ib = lb - 1 - suffix
            var ra = NSRange(), rb = NSRange()
            let da = old.attributes(at: ia, longestEffectiveRange: &ra, in: NSRange(location: la - tail, length: tail))
            let db = new.attributes(at: ib, longestEffectiveRange: &rb, in: NSRange(location: lb - tail, length: tail))
            guard (da as NSDictionary).isEqual(to: db) else { break }
            suffix = min(tail, suffix + min(ia - ra.location + 1, ib - rb.location + 1))
        }
        let change = Change(old: NSRange(location: prefix, length: la - prefix - suffix),
                            new: NSRange(location: prefix, length: lb - prefix - suffix))
        return change.old.length == 0 && change.new.length == 0 ? nil : change
    }

    /// Puts `new` into `storage`, which holds `shown` (as TextKit fixed it), by replacing only what
    /// differs; returns the change, or nil when there was none.
    @discardableResult
    static func apply(_ new: NSAttributedString, shown: NSAttributedString, to storage: NSTextStorage) -> Change? {
        guard storage.length == shown.length else {
            // Not the text it was given (shouldn't happen): set the whole text.
            storage.setAttributedString(new)
            return Change(old: NSRange(location: 0, length: shown.length), new: NSRange(location: 0, length: new.length))
        }
        guard let change = difference(shown, new) else { return nil }
        storage.beginEditing()
        storage.replaceCharacters(in: change.old, with: new.attributedSubstring(from: change.new))
        storage.endEditing()
        return change
    }

    /// A selection kept across a change: after it, moved by the change's length; touching it, nil
    /// (the caller finds the words again, as `reveal` does).
    static func moved(_ selection: NSRange, by change: Change) -> NSRange? {
        if NSMaxRange(selection) <= change.old.location { return selection }
        if selection.location >= NSMaxRange(change.old) {
            return NSRange(location: selection.location + change.new.length - change.old.length, length: selection.length)
        }
        return nil
    }
}
