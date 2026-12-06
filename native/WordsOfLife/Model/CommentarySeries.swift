import Foundation

/// Commentaries that are one series split across works in the library (lane BOOK, W1-61): the
/// Expositor's Greek Testament goes on in the Old Testament as the Expositor's Bible, the Cambridge
/// Greek Testament as the Cambridge Bible, and so on. Derived from the library's sources by hand, no
/// data of its own: a linked commentary that has nothing on the book the Bible turned to offers its
/// partner that has (BookReader's line), never swapping the tab's work by itself.
enum CommentarySeries {
    /// Each series' works, by commentary source id.
    static let all: [[String]] = [
        ["expositors-greek", "expositors-bible"],
        ["cambridge-greek", "cambridge"],
        ["ryle-notes", "ryle"],
        ["utley-revelation-1996", "utley"],
    ]

    /// The other works of a source's series, in order.
    static func members(with source: String) -> [String] {
        all.first { $0.contains(source) }?.filter { $0 != source } ?? []
    }

    /// The work of a source's series that has something on `book` (`has` asks the library), if any.
    static func partner(of source: String, book: String, has: (String) -> Bool) -> String? {
        members(with: source).first(where: has)
    }
}

/// Two commentaries on the same verses, asked for on the iPhone (lane BOOK, W1-91; CommentaryCompareSheet).
struct CommentaryPair: Identifiable, Hashable {
    var first: String
    var second: String
    var place: VersePlace
    var id: String { first + "|" + second + "|" + place.label }
}
