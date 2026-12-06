import Foundation

/// Saved words holding U+FFFD still find their words once a source is read in its own encoding
/// (lane Data honest): before it, Smith's, the ATS's, Lightfoot's and some of Barnes's text was read
/// as UTF-8 and each wrong byte became U+FFFD, so a key, quote or context saved from it holds one
/// where the text now has ’ or a no-break space. Where an exact match fails, U+FFFD in the saved
/// words matches any one UTF-16 unit of the text, and only at equal lengths: the rebuild keeps each
/// corrected entry's length (server/library.py `redecoded`), so nothing else can move.
enum ReplacementMatch {
    static let mark: unichar = 0xFFFD

    static func holds(_ saved: String) -> Bool { saved.utf16.contains(mark) }

    /// The saved words and the text are the same, U+FFFD in the saved words standing for any one unit.
    static func equal(_ saved: String, _ text: String) -> Bool {
        let a = Array(saved.utf16), b = Array(text.utf16)
        return a.count == b.count && zip(a, b).allSatisfy { $0 == $1 || $0 == mark }
    }

    static func hasPrefix(_ text: String, _ saved: String) -> Bool {
        let a = Array(saved.utf16), b = Array(text.utf16)
        return a.count <= b.count && zip(a, b).allSatisfy { $0 == $1 || $0 == mark }
    }

    static func hasSuffix(_ text: String, _ saved: String) -> Bool {
        let a = Array(saved.utf16), b = Array(text.utf16)
        return a.count <= b.count && zip(a, b.suffix(a.count)).allSatisfy { $0 == $1 || $0 == mark }
    }

    /// The first place at or after `from` where the saved words stand in `text`; NSNotFound when none.
    static func range(of saved: String, in text: NSString, from: Int = 0) -> NSRange {
        let needle = Array(saved.utf16), count = needle.count
        guard count > 0, from >= 0, text.length - from >= count else { return NSRange(location: NSNotFound, length: 0) }
        var units = [unichar](repeating: 0, count: text.length)
        text.getCharacters(&units, range: NSRange(location: 0, length: text.length))
        for start in from...(text.length - count) where (0..<count).allSatisfy({ needle[$0] == mark || needle[$0] == units[start + $0] }) {
            return NSRange(location: start, length: count)
        }
        return NSRange(location: NSNotFound, length: 0)
    }
}
