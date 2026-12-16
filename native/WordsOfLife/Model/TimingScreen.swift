import Foundation

/// What was in front when a stall happened, for the timing log (TimingLog.swift): a closed list of names with nothing
/// inside them. A tab's id and its payload hold his words (a Topic Guide's search, a passage, a sermon's id, a book), so
/// the switches here name each case and read none of it; a new kind of tab has to be named here to compile.
enum TimingScreen: String, Sendable, CaseIterable {
    case launch, other
    case bible, book, notes, library, today, prayer, memory, browse
    case sermonWriting = "sermon writing"
    case librarySermon = "library sermon"
    case drawingBox = "drawing box"
    case search
    case verseStory = "verse story"
    case unanchored, clippings, drafts, sermons, trash, readiness
    case myWords = "my words"
    case askNotes = "ask notes"
    case manuscript, sermonPrep = "sermon prep"  // w1-writing
    case vault
    case vaultDocument = "vault document"
    case reference
    case libraryPage = "library page"
    case about, facsimile, column, word, passage
    case lessons, lesson  // Lane w1-lesson

    init(_ tab: ReaderTab) {
        switch tab {
        case .bible, .bibleTab: self = .bible
        case .library: self = .library
        case .book: self = .book
        case .study: self = .notes
        case .today: self = .today
        case .prayer: self = .prayer
        case .memory: self = .memory
        case .sermon: self = .librarySermon
        case .page(let page): self = TimingScreen(page)
        case .unknown: self = .other
        }
    }

    init(_ page: TabPage) {
        switch page {
        case .search: self = .search
        case .verseStory: self = .verseStory
        case .unanchored: self = .unanchored
        case .clippings: self = .clippings
        case .drafts: self = .drafts
        case .sermons: self = .sermons
        case .sermonScroll: self = .sermonWriting
        case .leaf: self = .drawingBox
        case .journal: self = .other  // lane journal: a list of days; its writing is the box's, timed as sermon writing
        case .fasterStats: self = .other  // lane faster-stats: figures from the journal days
        case .trash: self = .trash
        case .readiness: self = .readiness
        case .myWords: self = .myWords
        case .askNotes: self = .askNotes
        case .manuscripts, .manuscript: self = .manuscript  // w1-writing
        case .sermonPreps, .sermonPrep: self = .sermonPrep
        case .vault: self = .vault
        case .vaultDocument: self = .vaultDocument
        case .reference: self = .reference
        case .library: self = .libraryPage
        case .about: self = .about
        case .facsimile: self = .facsimile
        case .column: self = .column
        case .word: self = .word
        case .passage: self = .passage
        case .lessons: self = .lessons  // Lane w1-lesson
        case .lesson: self = .lesson
        }
    }
}

extension AppModel {
    /// Read only when a stall has ended.
    var timingScreen: TimingScreen {
        if drawing != nil { return .drawingBox }
        let front = tiles.activeFront.flatMap(ReaderTab.init(id:))
        if Device.isPhone {
            // On the iPhone a page is a sheet over the tab bar's tab; anything else shows as its tab.
            if case .page(let page)? = front { return TimingScreen(page) }
            switch phoneTab {
            case .today: return .today
            case .bible: return .bible
            case .tabs: return .other
            case .notes: return .notes
            case .library: return .library
            case .browse: return .browse
            }
        }
        return front.map(TimingScreen.init) ?? .other
    }
}
