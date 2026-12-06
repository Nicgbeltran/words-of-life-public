import Foundation

/// The Bible a study is written on (lane public-edition, docs/lanes/public-edition.md). Every note,
/// mark, ink, bookmark and reading place carries it as its `resource`, and every query meaning "the
/// Bible" filters on it. The author's build studies the NASB95, read from his Obsidian vault; the public
/// edition (`PUBLIC_EDITION`, the WordsOfLifePublic targets) studies the Berean Standard Bible,
/// public domain since 2023, bundled in the app. One constant, so nothing is written under one name
/// and looked for under another.
enum StudyBible {
    #if PUBLIC_EDITION
    static let id = "BSB"
    static let name = "Berean Standard Bible"
    static let copyright = "Scripture from the Berean Standard Bible (BSB), public domain."
    static let isPublicEdition = true
    #else
    static let id = "NASB95"
    static let name = "New American Standard Bible (1995)"
    static let copyright = "NASB 1995 © The Lockman Foundation."
    static let isPublicEdition = false
    #endif
}
