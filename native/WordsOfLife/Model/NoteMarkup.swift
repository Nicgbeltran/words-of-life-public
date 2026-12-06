import Foundation

/// Where a note's formatting and drawings sit in its typed text, for the editor that shows bold,
/// italic and highlight while typing (docs/newcomer-walkthrough.md idea 44). The note keeps its
/// portable `**bold**`, `*italic*` and `==highlight==` (and `[✎ drawing N]` stands in for each
/// drawing while it's typed, DrawingFormat.placeholders): the editor only styles those characters
/// (the markers faint and small, the words formatted), never changes them, so what's saved is the
/// same text the web app, `wol` and the archive read.
enum NoteMarkup {
    enum Kind: Equatable { case bold, italic, highlight }

    /// A formatted run: its opening marker, its words and its closing marker (UTF-16 ranges).
    struct Span: Equatable {
        var kind: Kind
        var open: NSRange
        var content: NSRange
        var close: NSRange
    }

    /// NoteBody's own pattern, so the editor formats exactly what the note will show formatted.
    private static let pattern = try! NSRegularExpression(pattern: #"(==[^=]+==|\*\*[^*]+\*\*|\*[^*]+\*)"#)
    private static let drawing = try! NSRegularExpression(pattern: #"\[✎ drawing \d+\]"#)

    static func spans(in text: String) -> [Span] {
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            let token = ns.substring(with: m.range)
            let (kind, width): (Kind, Int) = token.hasPrefix("==") ? (.highlight, 2) : token.hasPrefix("**") ? (.bold, 2) : (.italic, 1)
            let r = m.range
            return Span(kind: kind, open: NSRange(location: r.location, length: width),
                        content: NSRange(location: r.location + width, length: r.length - 2 * width),
                        close: NSRange(location: r.location + r.length - width, length: width))
        }
    }

    /// The `[✎ drawing N]` placeholders, which stand for drawings and are kept whole.
    static func placeholders(in text: String) -> [NSRange] {
        drawing.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    /// An edit that would cut into a drawing's placeholder (type inside it, or delete part of it)
    /// isn't made: the placeholder is selected instead (the range returned), so a second delete
    /// takes it whole, as deleting the drawing. Nil: the edit can go ahead.
    static func protectedEdit(_ range: NSRange, in text: String) -> NSRange? {
        var cover: NSRange?
        for p in placeholders(in: text) {
            if range.length == 0 {
                if range.location > p.location && range.location < NSMaxRange(p) { return p }
            } else if NSIntersectionRange(range, p).length > 0, !(range.location <= p.location && NSMaxRange(range) >= NSMaxRange(p)) {
                cover = NSUnionRange(cover ?? range, p)
            }
        }
        return cover
    }

    /// The range grown to take in whole any placeholder it cuts into.
    static func widened(_ range: NSRange, in text: String) -> NSRange {
        var r = range
        for p in placeholders(in: text) where NSIntersectionRange(r, p).length > 0 || (r.length == 0 && r.location > p.location && r.location < NSMaxRange(p)) {
            r = NSUnionRange(r, p)
        }
        return r
    }

    /// Bold, italic or highlight on the selected words, or off them when they have it
    /// (NoteFormatting.toggled), in UTF-16 ranges; a drawing's placeholder is never split.
    static func toggled(_ text: String, _ range: NSRange, _ marker: String) -> (text: String, selection: NSRange)? {
        let whole = widened(range, in: text)
        guard whole.length > 0, let r = Range(whole, in: text) else { return nil }
        let (updated, words) = NoteFormatting.toggled(text, r, marker)
        return (updated, NSRange(words, in: updated))
    }

    /// The part of `old` that `new` replaced (common start and end left out), in `old`'s UTF-16
    /// units, and what replaced it: for an editor to make one undoable change rather than retype all.
    static func difference(_ old: String, _ new: String) -> (range: NSRange, replacement: String) {
        let a = Array(old.utf16), b = Array(new.utf16)
        var start = 0
        while start < a.count && start < b.count && a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start && endB > start && a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }
        // Not between the two halves of a surrogate pair.
        if start > 0, start < a.count, UTF16.isTrailSurrogate(a[start]) { start -= 1 }
        if endA < a.count, endA > 0, UTF16.isTrailSurrogate(a[endA]) { endA += 1; endB += 1 }
        let replacement = String(utf16CodeUnits: Array(b[start..<endB]), count: endB - start)
        return (NSRange(location: start, length: endA - start), replacement)
    }
}
