import Foundation
#if os(macOS)
import AppKit
#endif

/// Where else a passage can be read, free, by linking to it (nothing copied): Blue Letter Bible in
/// NASB95, David Guzik's Enduring Word commentary, BibleProject's video on the book, and (since
/// decision 110) the same verses in the author's own Logos library. Each site's addresses were checked
/// for all 66 books (2026-10-05).
enum LinksOut {
    struct Link: Hashable, Identifiable {
        var title: String
        var detail: String
        var url: URL
        var id: String { url.absoluteString }
    }

    static let books = ["Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua", "Judges", "Ruth", "1 Samuel", "2 Samuel",
                        "1 Kings", "2 Kings", "1 Chronicles", "2 Chronicles", "Ezra", "Nehemiah", "Esther", "Job", "Psalms", "Proverbs",
                        "Ecclesiastes", "Song of Solomon", "Isaiah", "Jeremiah", "Lamentations", "Ezekiel", "Daniel", "Hosea", "Joel", "Amos",
                        "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk", "Zephaniah", "Haggai", "Zechariah", "Malachi", "Matthew", "Mark",
                        "Luke", "John", "Acts", "Romans", "1 Corinthians", "2 Corinthians", "Galatians", "Ephesians", "Philippians",
                        "Colossians", "1 Thessalonians", "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon", "Hebrews", "James",
                        "1 Peter", "2 Peter", "1 John", "2 John", "3 John", "Jude", "Revelation"]
    /// Blue Letter Bible's book codes, in the same order.
    static let blb = ("gen exo lev num deu jos jdg rth 1sa 2sa 1ki 2ki 1ch 2ch ezr neh est job psa pro ecc sng isa jer lam eze dan hos joe "
                      + "amo oba jon mic nah hab zep hag zec mal mat mar luk jhn act rom 1co 2co gal eph phl col 1th 2th 1ti 2ti tit phm "
                      + "heb jas 1pe 2pe 1jo 2jo 3jo jde rev").split(separator: " ").map(String.init)
    /// BibleProject's videos for books it covers in pairs or parts.
    static let bibleProjectNames = ["1 Kings": "kings", "2 Kings": "kings", "1 Chronicles": "chronicles", "2 Chronicles": "chronicles",
                                    "Ezra": "ezra-nehemiah", "Nehemiah": "ezra-nehemiah", "Song of Solomon": "song-of-songs",
                                    "1 John": "1-3-john", "2 John": "1-3-john", "3 John": "1-3-john"]

    /// Logos's own book abbreviations, in the same order (its reference datatype: "Ro8.28", "1Co13.4").
    static let logosBooks = ("Ge Ex Le Nu Dt Jos Jdg Ru 1Sa 2Sa 1Ki 2Ki 1Ch 2Ch Ezr Ne Es Job Ps Pr Ec So Is Je La Eze Da Ho Joe Am "
                             + "Ob Jon Mic Na Hab Zep Hag Zec Mal Mt Mk Lk Jn Ac Ro 1Co 2Co Ga Eph Php Col 1Th 2Th 1Ti 2Ti Tt Phm Heb Jas "
                             + "1Pe 2Pe 1Jn 2Jn 3Jn Jud Re").split(separator: " ").map(String.init)

    /// The verses in Logos (the Logos wiki's Hyperlinks page): `logosref:Bible.Ro8.28` opens the
    /// Mac app at them in his preferred Bible where Logos is installed (it claims the scheme); elsewhere
    /// `https://ref.ly/logosref/Bible.Ro8.28`, which the iPad's Logos app opens (or Logos on the web).
    static func logos(_ book: String, _ chapter: Int, _ verse: Int, _ end: Int? = nil) -> URL? {
        guard let i = books.firstIndex(of: book) else { return nil }
        let ref = "Bible.\(logosBooks[i])\(chapter).\(verse)" + ((end ?? verse) > verse ? "-\(end!)" : "")
        #if os(macOS)
        if logosInstalled, let direct = URL(string: "logosref:" + ref) { return direct }
        #endif
        return URL(string: "https://ref.ly/logosref/" + ref)
    }

    #if os(macOS)
    /// Whether an app on this Mac (Logos) opens `logosref:` links.
    static let logosInstalled = URL(string: "logosref:Bible.Ge1.1").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
    #endif

    static func slug(_ book: String) -> String { book.lowercased().replacingOccurrences(of: " ", with: "-") }

    static func blueLetterBible(_ book: String, _ chapter: Int, _ verse: Int) -> URL? {
        guard let i = books.firstIndex(of: book) else { return nil }
        return URL(string: "https://www.blueletterbible.org/nasb95/\(blb[i])/\(chapter)/\(verse)/")
    }

    static func enduringWord(_ book: String, _ chapter: Int) -> URL? {
        guard books.contains(book) else { return nil }
        return URL(string: "https://enduringword.com/bible-commentary/\(book == "Psalms" ? "psalm" : slug(book))-\(chapter)/")
    }

    static func bibleProject(_ book: String, _ chapter: Int) -> URL? {
        guard books.contains(book) else { return nil }
        let name: String
        switch book {
        case "Genesis": name = chapter <= 11 ? "genesis-1-11" : "genesis-12-50"
        case "Exodus": name = chapter <= 18 ? "exodus-1-18" : "exodus-19-40"
        default: name = bibleProjectNames[book] ?? slug(book)
        }
        return URL(string: "https://bibleproject.com/videos/\(name)/")
    }

    /// The links for a passage, in the order shown.
    static func links(book: String, chapter: Int, verse: Int, end: Int? = nil) -> [Link] {
        [logos(book, chapter, verse, end).map { Link(title: "Logos", detail: "these verses in your Logos library", url: $0) },
         blueLetterBible(book, chapter, verse).map { Link(title: "Blue Letter Bible", detail: "NASB95 with its tools", url: $0) },
         enduringWord(book, chapter).map { Link(title: "Enduring Word", detail: "David Guzik on \(book) \(chapter)", url: $0) },
         bibleProject(book, chapter).map { Link(title: "BibleProject", detail: "the video on \(book)", url: $0) }].compactMap { $0 }
    }
}
