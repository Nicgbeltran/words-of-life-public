import Foundation
import SwiftUI

/// Every verse reference shown anywhere is a link that looks and acts one way (Logos's references,
/// docs/lanes/passage-links.md): blue, previewed on hover (Mac and the iPad's pointer) or on a
/// first tap (touch), opened in this window's reader with Back on a click or from the preview,
/// and in a new window with ⌘-click. This is the model half: the links' URLs, prose with its
/// references made links, and the hover's timing. The views are in Views/PassageLinks.swift.
enum PassageLinks {
    /// A link's passage and the version written after it in the text ("ESV"), if any.
    struct Target: Hashable, Identifiable {
        var passage: PassageRef
        var version: String?
        var id: String { url.absoluteString }
        var url: URL { PassageLinks.url(passage, version: version) }
    }

    /// `wol-passage://open?book=…&chapter=…` (VaultText.passageURL's form), with `version` when one
    /// is written after the reference.
    static func url(_ passage: PassageRef, version: String? = nil) -> URL {
        let plain = VaultText.passageURL(passage)
        guard let version, var parts = URLComponents(url: plain, resolvingAgainstBaseURL: false) else { return plain }
        parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "version", value: version)]
        return parts.url ?? plain
    }

    /// A link kept as text (a passage tab's id, Model/TabPages.swift).
    static func target(of link: String) -> Target? { URL(string: link).flatMap { target(of: $0) } }

    static func target(of url: URL) -> Target? {
        guard let passage = VaultText.passage(from: url) else { return nil }
        let version = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "version" }?.value
        return Target(passage: passage, version: version)
    }

    /// The references in prose: `References.scan` (with the classics' old form, "Zech. xiii. 1",
    /// from `Reading.oldStyle`, where nothing else is).
    static func found(in text: String, books: [(name: String, chapters: Int)], context: PassageRef? = nil,
                      options: References.ScanOptions = .prose) -> [References.Found] {
        guard !books.isEmpty, text.contains(where: \.isNumber) else { return [] }
        // Views draw the same prose again and again: each text's references are found once.
        let key = "\(options.rawValue)|\(books.count)|\(context?.formatted ?? "")|\(text)" as NSString
        if let kept = cache.object(forKey: key) { return kept.found }
        var found = References.scan(text, books: books, context: context, options: options)
        for old in Reading.oldStyle(in: text, books: books)
        where !found.contains(where: { NSIntersectionRange($0.range, old.range).length > 0 }) {
            found.append(References.Found(range: old.range, passage: old.passage, kind: .full))
        }
        found.sort { $0.range.location < $1.range.location }
        cache.setObject(Kept(found), forKey: key, cost: text.utf16.count)
        return found
    }

    private final class Kept: @unchecked Sendable {
        let found: [References.Found]
        init(_ found: [References.Found]) { self.found = found }
    }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.totalCostLimit = 4_000_000  // UTF-16 units of text
        return cache
    }()

    /// Prose with each reference a link.
    static func attributed(_ text: String, books: [(name: String, chapters: Int)], context: PassageRef? = nil,
                           options: References.ScanOptions = .prose) -> AttributedString {
        linking(AttributedString(text), books: books, context: context, options: options)
    }

    /// Adds links to the references in words that have none, keeping every other attribute and
    /// every link already there (a commentary's Greek, a wikilink, a reference linked before).
    static func linking(_ text: AttributedString, books: [(name: String, chapters: Int)], context: PassageRef? = nil,
                        options: References.ScanOptions = .prose) -> AttributedString {
        let plain = String(text.characters)
        let found = found(in: plain, books: books, context: context, options: options)
        guard !found.isEmpty else { return text }
        var out = text
        for f in found {
            guard let range = Range(f.range, in: out) else { continue }
            if out[range].runs.contains(where: { $0.link != nil }) { continue }
            out[range].link = url(f.passage, version: f.version)
        }
        return out
    }

    /// The passage's verses in its first chapter, as `Daily.Passage`: a chapter alone, or a passage
    /// running into the next chapter, to that chapter's last verse (`lastVerse`, which the caller knows).
    static func verses(_ passage: PassageRef, lastVerse: (String, Int) -> Int?) -> Daily.Passage {
        let start = passage.verse ?? 1
        let end = passage.endChapter != nil || passage.verse == nil
            ? lastVerse(passage.book, passage.chapter) ?? start
            : passage.endVerse ?? start
        return Daily.Passage(book: passage.book, chapter: passage.chapter, start: start, end: max(start, end))
    }

    /// What a reference's words read as in a preview's heading and its window ("Romans 8:28–30").
    static func label(_ target: Target) -> String {
        target.passage.formatted.replacingOccurrences(of: "Psalms ", with: "Psalm ")
    }

    /// A surface's own passage for relative references: a chapter, or verses in it (a commentary
    /// entry's `verse`…`last`, where 0 is the chapter as a whole and 999 runs to its end).
    static func context(_ book: String, _ chapter: Int, verse: Int? = nil, last: Int? = nil) -> PassageRef? {
        guard chapter > 0 else { return nil }
        guard let verse, verse > 0, verse < 999 else { return PassageRef(book: book, chapter: chapter) }
        let end = last.flatMap { $0 > verse && $0 < 999 ? $0 : nil }
        return PassageRef(book: book, chapter: chapter, verse: verse, endVerse: end)
    }

    /// A note's own passage (its verses in NASB95; nil for a note on a book or a sermon's page).
    static func context(of anchor: Anchor) -> PassageRef? {
        guard anchor.resource == StudyBible.id else { return nil }
        return context(anchor.book, anchor.chapter, verse: anchor.start, last: anchor.end)
    }

    /// `WindowPlace`'s values for a passage (a new window opens there).
    static func windowPlace(_ passage: PassageRef) -> (book: String, chapter: Int, verse: Int?, endVerse: Int?) {
        (passage.book, passage.chapter, passage.verse, passage.endChapter == nil ? passage.endVerse : nil)
    }
}

extension AppModel {
    /// The Bible's books as the reference readers take them.
    var referenceBooks: [(name: String, chapters: Int)] { books.map { (name: $0.name, chapters: $0.chapters) } }

    /// Words with their references made links (PassageLinks.linking), for a `PassageText`.
    func linked(_ text: AttributedString, context: PassageRef? = nil, options: References.ScanOptions = .prose) -> AttributedString {
        PassageLinks.linking(text, books: referenceBooks, context: context, options: options)
    }

    func linked(_ text: String, context: PassageRef? = nil, options: References.ScanOptions = .prose) -> AttributedString {
        PassageLinks.attributed(text, books: referenceBooks, context: context, options: options)
    }

    /// A reference followed from anywhere: the sheet it's in closes (a word study, a library or
    /// vault page), then the reader goes there and selects it, Back returning.
    func goToPassage(_ passage: PassageRef) {
        studying = nil
        libraryOpening = nil
        vaultOpening = nil
        show(passage)
    }
}

/// The hover's timing (RefTagger's): a preview shows 250 ms after the pointer comes onto a
/// reference, and goes 300 ms after it leaves, unless it went into the preview. A value with
/// explicit times, so it's tested without waiting; `PassageHover` (Views) runs it on a clock.
struct PassageHoverMachine<Link: Hashable>: Equatable {
    static var showAfter: TimeInterval { 0.25 }
    static var hideAfter: TimeInterval { 0.3 }

    /// The reference under the pointer now.
    private(set) var pointer: Link?
    /// The pointer is in the preview.
    private(set) var inPreview = false
    /// The preview showing.
    private(set) var shown: Link?
    /// The reference waiting to show, and since when.
    private(set) var pending: (link: Link, since: TimeInterval)?
    /// When the pointer left the shown reference (and isn't in the preview).
    private(set) var leftAt: TimeInterval?

    init() {}

    static func == (a: Self, b: Self) -> Bool {
        a.pointer == b.pointer && a.inPreview == b.inPreview && a.shown == b.shown
            && a.pending?.link == b.pending?.link && a.pending?.since == b.pending?.since && a.leftAt == b.leftAt
    }

    /// The pointer moved: onto `link`, or off every reference (nil).
    mutating func pointer(over link: Link?, at time: TimeInterval) {
        guard link != pointer else { return }
        pointer = link
        if let link {
            if link == shown {
                pending = nil
                leftAt = nil
            } else {
                pending = (link, time)
                if shown != nil, !inPreview, leftAt == nil { leftAt = time }
            }
        } else {
            pending = nil
            if shown != nil, !inPreview { leftAt = time }
        }
    }

    /// The pointer went into the preview (true) or out of it.
    mutating func pointer(inPreview inside: Bool, at time: TimeInterval) {
        guard inside != inPreview else { return }
        inPreview = inside
        if inside {
            leftAt = nil
        } else if shown != nil, pointer != shown {
            leftAt = time
        }
    }

    /// Shown at once (a tap: touch has no hover), or nil to close.
    mutating func show(_ link: Link?) {
        shown = link
        pending = nil
        leftAt = nil
        if link == nil { inPreview = false }
    }

    /// The clock moved on: what's shown now.
    mutating func tick(at time: TimeInterval) {
        if let pending, time - pending.since >= Self.showAfter - 0.0001, pointer == pending.link {
            shown = pending.link
            self.pending = nil
            leftAt = nil
        }
        if let leftAt, time - leftAt >= Self.hideAfter - 0.0001, !inPreview, pointer != shown {
            shown = nil
            self.leftAt = nil
        }
    }

    /// When something will next change by itself (for the clock to wake then).
    var nextChange: TimeInterval? {
        let times = [pending.map { $0.since + Self.showAfter }, leftAt.map { $0 + Self.hideAfter }].compactMap { $0 }
        return times.min()
    }
}

/// The Bible a preview shows (a per-device view setting, like the reader's options): NASB95, or
/// any translation the library holds. A version written after the reference comes first when the
/// library has it; a verse that Bible hasn't is said to be missing, never filled from another.
enum PreviewBible {
    static let key = "previewBible"
    static let study = StudyBible.id

    /// The Bible to show: the link's version when held, else the chosen one when held, else NASB95.
    /// `held` names the library's translations (their ids and short names, upper case, to ids).
    static func choose(version: String?, chosen: String, held: [String: String]) -> String {
        if let version {
            let v = version.uppercased()
            if v == "NASB95" || v == "NASB" || v == "NASB1995" { return study }
            if let id = held[v] { return id }
        }
        if chosen != study, let id = held[chosen.uppercased()] { return id }
        return study
    }
}
