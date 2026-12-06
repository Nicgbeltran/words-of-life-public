import Foundation

/// A passage whose clause outline is shown (ClauseOutlinePage): a page of the Library tab's stack
/// and of a passage tab's.
struct OutlinePlace: Hashable {
    var book: String
    var chapter: Int
    var start: Int
    var end: Int
    var label: String { (book == "Psalms" ? "Psalm" : book) + " \(chapter):\(start)" + (end != start ? "–\(end)" : "") }
}
