import Foundation

// The sidebar by purpose (lane w1-navigation; the newcomer audit's S4, F6, F24): Read, Write,
// Practice, Find, and Housekeeping folded at the foot. This is the one list of the sidebar's rows
// (and of the iPhone's Browse, the same LibrarySidebar): a lane that adds a row adds a `Row` here, in
// a group, says whether it is a place (`SidebarPlace`, whose tab the next sidebar place may take) or a
// thing (it opens as it always has), and draws it in `LibrarySidebar.row(_:)`. A source guard
// (tests/test_native_source.py) fails a row identifier in LibrarySidebar that isn't the plan's.

/// A place the sidebar opens as a tab (lane w1-navigation, S3): its tab passes, so the next place the
/// sidebar opens in that tile takes its spot, unless he kept it (Open in New Tab, ⌘-click on the Mac,
/// Keep This Tab) or did something in it. Topic studies, sermons, books, notebooks and bookmarks are
/// things, not places: their rows open as before.
enum SidebarPlace: String, CaseIterable, Sendable {
    case today, prayer, memory, library, clippings, myWords, search, topicGuide, drafts, sermons, readiness, trash
    // w1-wave (the merger): the writer's and teacher's list pages (lanes w1-writing, w1-lesson).
    case manuscripts, lessons, sermonPreps
    /// The Journal page (lane journal, docs/lanes/journal.md): the list of journal days. One day's
    /// page is a thing (`TabPage.sermonScroll` of a journal uid), not this place.
    case journal

    /// The tab it opens as, in the tiles.
    var tabID: String {
        switch self {
        case .today: Tiles.Tab.today
        case .prayer: Tiles.Tab.prayer
        case .memory: Tiles.Tab.memory
        case .library: Tiles.Tab.library
        case .clippings: TabPage.clippings.id
        case .myWords: TabPage.myWords.id
        case .search: TabPage.search.id
        case .topicGuide: TabPage.library(.guide("")).id
        case .drafts: TabPage.drafts.id
        case .sermons: TabPage.sermons.id
        case .readiness: TabPage.readiness.id
        case .trash: TabPage.trash.id
        case .manuscripts: TabPage.manuscripts.id
        case .lessons: TabPage.lessons.id
        case .sermonPreps: TabPage.sermonPreps.id
        case .journal: TabPage.journal.id
        }
    }

    /// Whether `tab` is this place's tab: by its id, or for a page a window holds one of by its kind
    /// (the Topic Guide on any theme is the one guide).
    func holds(_ tab: String) -> Bool {
        if tab == tabID { return true }
        guard let page = TabPage(id: tab), let mine = TabPage(id: tabID), mine.onePerWindow else { return false }
        return page.kind == mine.kind
    }

    /// The place whose tab this is, if it's a place's.
    init?(tab: String) {
        guard let place = Self.allCases.first(where: { $0.holds(tab) }) else { return nil }
        self = place
    }
}

enum SidebarPlan {
    /// The sidebar's groups, in order.
    enum Group: String, CaseIterable, Identifiable, Sendable {
        case read, write, practice, find, housekeeping

        var id: String { rawValue }

        /// Plain words, American spelling (glossary: Memorize, not Memorise).
        var title: String {
            switch self {
            case .read: "Read"
            case .write: "Write"
            case .practice: "Practice"
            case .find: "Find"
            case .housekeeping: "Housekeeping"
            }
        }
    }

    /// Every row and section of the sidebar, once, in its order.
    enum Row: String, CaseIterable, Sendable {
        // Read
        case today, bible, library, readingBooks, recent, bookmarks, bibleBooks
        // Write (lane journal: Journal, a plain row right after Notes; w1-wave: Manuscripts, Group
        // lessons and Sermon preparation, the last right above Sermons I heard, the first of the
        // group's folding sections)
        case notes, journal, drafts, manuscripts, lessons, sermonPreps
        case sermons, topicStudies
        /// Study boards (lane sidebar-boards, 2026-12-02): each board one tap away, and + New Board, so
        /// a book's zones aren't reached only through the Notes column's Context tab.
        case studyBoards
        /// Saved filters, Notebooks and Tags (OrganizeSidebarSections draws the three).
        case notebooks
        // Practice
        case memory, prayer, myWords
        // Find
        case search, topicGuide
        // Housekeeping
        case clippings, layouts, readiness, studySync, librarySync, trash, exportStudy, importStudy

        var group: Group {
            switch self {
            case .today, .bible, .library, .readingBooks, .recent, .bookmarks, .bibleBooks: .read
            case .notes, .journal, .drafts, .manuscripts, .lessons, .sermonPreps, .sermons, .topicStudies, .studyBoards, .notebooks: .write
            case .memory, .prayer, .myWords: .practice
            case .search, .topicGuide: .find
            case .clippings, .layouts, .readiness, .studySync, .librarySync, .trash, .exportStudy, .importStudy: .housekeeping
            }
        }

        /// Its accessibility identifier (the UI tests' handle). The ones the sidebar had keep theirs.
        var id: String {
            switch self {
            case .myWords: "mywords.sidebar"
            case .topicGuide: "topicguide.sidebar"
            case .readingBooks: "reading.sidebar"
            case .bibleBooks: "biblebooks.sidebar"
            case .topicStudies: "topicstudies.sidebar"
            case .studyBoards: "studyboards.sidebar"
            case .studySync: "studysync.sidebar"
            case .librarySync: "librarysync.sidebar"
            case .exportStudy: "export.sidebar"
            case .importStudy: "import.sidebar"
            // Its menu's own identifier, set in LayoutsMenu.swift.
            case .layouts: "layouts.menu"
            default: rawValue + ".sidebar"
            }
        }

        /// A folding section of its own (a List can't nest sections): drawn right after its group's rows.
        var isSection: Bool {
            switch self {
            case .recent, .bookmarks, .bibleBooks, .sermons, .topicStudies, .studyBoards, .notebooks: true
            default: false
            }
        }

        /// The place it opens, when it's a place (its tab passes).
        var place: SidebarPlace? {
            switch self {
            case .today: .today
            case .prayer: .prayer
            case .memory: .memory
            case .library: .library
            case .clippings: .clippings
            case .myWords: .myWords
            case .search: .search
            case .topicGuide: .topicGuide
            case .drafts: .drafts
            case .readiness: .readiness
            case .trash: .trash
            case .manuscripts: .manuscripts
            case .lessons: .lessons
            case .sermonPreps: .sermonPreps
            case .journal: .journal
            // Sermons I heard's Find a sermon… row, inside its section (SermonsSidebarSection).
            case .sermons: .sermons
            default: nil
            }
        }

        /// Left out of the iPhone's Browse: Today, the Bible, Notes and the Library are its tabs, and it
        /// shows one page at a time, so it has no tiles to lay out.
        var onPhoneTabs: Bool {
            switch self {
            case .today, .bible, .notes, .library, .layouts: true
            default: false
            }
        }

        /// w1-wave review: a writer's or teacher's page that shows only once one of its kind exists
        /// (or its page is open), so a study that never preaches or teaches doesn't carry three
        /// empty rows; until then Study tools has each (as Drafts from Claude hides while empty).
        var waitsForFirst: Bool { self == .manuscripts || self == .lessons || self == .sermonPreps }

        /// A sync line: shown above the fold while it's in trouble.
        var isSyncLine: Bool { self == .studySync || self == .librarySync }
    }

    /// A group's plain rows, in order: on the iPhone without its tabs; Housekeeping without the sync
    /// lines in trouble (they show above the fold instead).
    static func rows(_ group: Group, phone: Bool, trouble: Set<Row> = []) -> [Row] {
        Row.allCases.filter { $0.group == group && !$0.isSection && !(phone && $0.onPhoneTabs) && !trouble.contains($0) }
    }

    /// A group's folding sections, in the order they follow its rows.
    static func sections(_ group: Group, phone: Bool) -> [Row] {
        Row.allCases.filter { $0.group == group && $0.isSection && !(phone && $0.onPhoneTabs) }
    }

    /// What shows between Find and the Housekeeping fold: the sync lines in trouble, so a problem is
    /// never hidden in a fold.
    static func aboveFold(trouble: Set<Row>) -> [Row] {
        Row.allCases.filter { $0.isSyncLine && trouble.contains($0) }
    }

    /// Every row and section, in the order the sidebar draws them.
    static func order(phone: Bool, trouble: Set<Row> = []) -> [Row] {
        Group.allCases.flatMap { group -> [Row] in
            (group == .housekeeping ? aboveFold(trouble: trouble) : [])
                + rows(group, phone: phone, trouble: group == .housekeeping ? trouble : [])
                + sections(group, phone: phone)
        }
    }
}
