import Foundation
import SwiftData

// The front door (lane w1-frontdoor; docs/newcomer-audit-2026-11.md S1, S2, S5, S6 and § 5.1):
// "What are you here to do?", six roles that each set a starting point and *offer* a guided study
// by its built-in ID (nothing is written until Start), Today's one full-size offer, the iPhone's
// Today's reading and its chapter's end, and every empty page's one sentence and one button. The
// rules are here, out of the views (Views/FrontDoorViews.swift), so FrontDoorTests read them.

/// The built-in guided studies by ID: one constant for every lane (the shared interface of wave 1).
/// Lane studies adds the eight new ones to `StudyWorkflows.builtIns`; until then they aren't in this
/// version, and the front door says so (`FrontDoor.availability`).
enum BuiltInStudy {
    static let readClosely = "builtin:read-closely"
    static let afterSermon = "builtin:after-sermon"
    static let oneWord = "builtin:one-word"
    static let sermonPrep = "builtin:sermon-prep"
    static let groupLesson = "builtin:group-lesson"
    static let wholeBook = "builtin:whole-book"
    static let bookDeepDive = "builtin:book-deep-dive"
    static let topical = "builtin:topical"
    static let traceTheme = "builtin:trace-theme"
    static let doctrine = "builtin:doctrine"
    static let inductive = "builtin:inductive"

    /// A study's name, to say it isn't in this version (a newer device's method): the built-in's own
    /// title where this version has it (w1-wave review: one name, the guide's), else its ID's words.
    static func name(_ id: String) -> String {
        StudyWorkflows.builtIns.first { $0.id == id }?.title ?? id.replacingOccurrences(of: "builtin:", with: "")
    }
}

enum FrontDoor {
    // MARK: The six roles (CROSS-LANE: the cards are "roles")

    enum Role: String, CaseIterable, Identifiable {
        case readToday, sermonNotes, studyPassage, prepare, topic, wholeBook
        var id: String { rawValue }

        var title: String {
            switch self {
            case .readToday: "Read today"
            case .sermonNotes: "Take sermon notes"
            case .studyPassage: "Study a passage"
            case .prepare: "Prepare a sermon or lesson"
            case .topic: "Study a topic or doctrine"
            case .wholeBook: "Understand a whole book"
            }
        }

        /// One line under the title: what it sets up.
        var detail: String {
            switch self {
            case .readToday: "Today's readings, a plan if you'd like one, prayer and memory."
            case .sermonNotes: "A page for this Sunday's sermon, dated today."
            case .studyPassage: "The Bible, a commentary and your notes, with Read closely."
            case .prepare: "The Bible, a commentary and your notes, for a sermon or a group lesson."
            case .topic: "The Bible and your notes, following a subject through Scripture."
            case .wholeBook: "The Bible and your notes, a whole book at once."
            }
        }

        var symbol: String {
            switch self {
            case .readToday: "sun.max"
            case .sermonNotes: "music.mic"
            case .studyPassage: "text.magnifyingglass"
            case .prepare: "list.bullet.rectangle"
            case .topic: "point.3.connected.trianglepath.dotted"
            case .wholeBook: "book"
            }
        }

        /// The starting point it sets on the Mac and the iPad (nil: none; the iPhone has no layouts).
        var layout: StartingPoint? {
            switch self {
            case .readToday, .sermonNotes: nil
            case .studyPassage, .prepare: .bibleCommentaryNotes
            case .topic, .wholeBook: .bibleAndNotes
            }
        }

        /// The guided studies it offers, by built-in ID; two make a choice.
        var studies: [String] {
            switch self {
            case .readToday, .sermonNotes: []
            case .studyPassage: [BuiltInStudy.readClosely]
            case .prepare: [BuiltInStudy.sermonPrep, BuiltInStudy.groupLesson]
            case .topic: [BuiltInStudy.topical, BuiltInStudy.doctrine]
            case .wholeBook: [BuiltInStudy.wholeBook]
            }
        }

        /// w1-wave (the merger): the pages it opens straight away beside its studies, now they've
        /// landed: list pages and look-ups only, so nothing is written until a Start or a New.
        var pages: [RolePage] {
            switch self {
            case .readToday, .sermonNotes, .studyPassage: []
            case .prepare: [.sermonPreparations, .groupLessons]
            case .topic: [.topicGuide, .doctrine]
            case .wholeBook: [.bookOverview]
            }
        }
    }

    /// A role's own page (w1-wave), offered beside its guided studies.
    enum RolePage: String, CaseIterable, Identifiable {
        case sermonPreparations, groupLessons, topicGuide, doctrine, bookOverview
        var id: String { rawValue }

        /// Its button's words; the book page's carries the book ("Romans · Book Overview").
        func title(book: String) -> String {
            switch self {
            case .sermonPreparations: "Sermon preparations"
            case .groupLessons: "Group lessons"
            case .topicGuide: "Topic Guide"
            case .doctrine: "Doctrine"
            case .bookOverview: "\(book) · \(BookOverviewPart.overview.name)"
            }
        }
    }

    /// The book Understand a whole book opens: the one being read, Romans when there's none (a
    /// place outside the library's books).
    static func overviewBook(reading: String?, books: [String]) -> String {
        if let reading, books.contains(reading) { return reading }
        return "Romans"
    }

    /// The studies offered above the chapter after a role was chosen: transient window state, never saved.
    struct Offer: Equatable {
        var role: Role
        var studies: [String]
    }

    /// A study offered: ready to start, or not in this version yet (another lane adds it).
    enum Availability: Equatable {
        case ready(StudyMethodChoice)
        case missing(String)
    }

    static func availability(_ id: String, find: (String) -> StudyMethodChoice?) -> Availability {
        find(id).map(Availability.ready) ?? .missing(BuiltInStudy.name(id))
    }

    /// What the offer above the chapter says: how to choose the passage, then what Start does.
    static func offerWords(_ offer: Offer, available: [Availability], mac: Bool) -> String {
        let choose = mac ? "Select the verses to study (or keep the whole chapter)" : "Choose the verses to study (or keep the whole chapter)"
        let ready = available.compactMap { if case .ready(let m) = $0 { m } else { nil } }
        let missing = available.compactMap { if case .missing(let n) = $0 { n } else { nil } }
        if ready.isEmpty {
            let names = missing.joined(separator: " and ")
            return "\(names) \(missing.count == 1 ? "isn't" : "aren't") in this version yet; Study tools has Read closely, After the sermon and One word."
        }
        if ready.count == 1 {
            let m = ready[0]
            return "\(choose), then start \(m.title): \(m.steps.count) short steps."
                + (missing.isEmpty ? "" : " \(missing.joined(separator: " and ")) \(missing.count == 1 ? "isn't" : "aren't") in this version yet.")
        }
        return "\(choose), then choose a study: " + ready.map { "\($0.title) (\($0.steps.count) steps)" }.joined(separator: " or ") + "."
            + (missing.isEmpty ? "" : " \(missing.joined(separator: " and ")) \(missing.count == 1 ? "isn't" : "aren't") in this version yet.")
    }

    // MARK: The tips above the chapter (ReaderTips)

    enum ReaderTip: Equatable {
        /// A role's studies, offered (it comes before every tip: he asked for it).
        case offer
        case frontDoor, verseNumbers, glossColours, namesHidden
    }

    /// One at a time: a pending offer, the front door (only to a study with no notes, or asked for
    /// by a scratch run), how a verse number selects, the glosses' colours (a newcomer's study only,
    /// while Glosses is on and no observing step hides commentary), then the one-time line
    /// that names went off by themselves. The retired Try one verse offer is never among them.
    @MainActor static func readerTip(hints: Hints, offerPending: Bool, studyEmpty: () -> Bool, selecting: Bool,
                                     glossesShowing: Bool, observing: Bool = false) -> ReaderTip? {
        if offerPending { return .offer }
        if hints.shows(.frontDoor), hints.asked.contains(.frontDoor) || studyEmpty() { return .frontDoor }
        if hints.shows(.verseNumbers) { return selecting ? nil : .verseNumbers }
        // A newcomer's tip: an established study's device never sees it unless every tip was asked for again.
        if hints.shows(.glossColours), hints.offersNewcomerTips, glossesShowing, !observing { return .glossColours }
        if hints.showsNamesHiddenLine { return .namesHidden }
        return nil
    }

    static let glossColoursTip = "Lines in copper beside the verses are from a commentary; green ones are your own notes."
    static let namesHiddenTip = "Button names are hidden now that you know your way; Reader options › Button names brings them back."

    // MARK: Today's top (CROSS-LANE TodayOfferSlot): at most one full-size offer

    enum TopOffer: Equatable { case sermonReview, frontDoor, planOffer }

    /// The first that applies: Review Sunday's sermon (lane launch-sermon's card, plugged in at
    /// merge), the front door in full (a newcomer's study, until Not now), the reading plan offer (no
    /// plan running, until Not now).
    static func topOffer(sermonReview: Bool, frontDoorFull: Bool, planRunning: Bool, planOfferHidden: Bool) -> TopOffer? {
        if sermonReview { return .sermonReview }
        if frontDoorFull { return .frontDoor }
        if !planRunning, !planOfferHidden { return .planOffer }
        return nil
    }

    /// Today's top on this device: the front door in full and the plan offer are newcomer tips
    /// (`Hints.newcomerTips`), so an established study's Today keeps its look unless every tip was
    /// asked for again.
    @MainActor static func topOffer(hints: Hints, sermonReview: Bool, planRunning: Bool) -> TopOffer? {
        topOffer(sermonReview: sermonReview, frontDoorFull: hints.offersNewcomerTips && hints.shows(.frontDoorToday),
                 planRunning: planRunning, planOfferHidden: !(hints.offersNewcomerTips && hints.shows(.planOffer)))
    }

    /// The three plain plans the offer names (the rest are under More plans…, the reading card's menu).
    static let offeredPlans = ["gospels-30", "nt-90", "bible-year"]

    // MARK: Days read, never a streak

    /// "Read on 12 days this month": nil before a chapter's been read this month.
    static func daysReadLine(_ days: Int) -> String? {
        days > 0 ? "Read on \(days.formatted()) \(days == 1 ? "day" : "days") this month" : nil
    }

    /// The reading card's footer: "12 days read this month · 340 in all".
    static func daysReadFooter(month: Int, all: Int) -> String {
        "\(month.formatted()) \(month == 1 ? "day" : "days") read this month · \(all.formatted()) in all"
    }

    // MARK: Today's reading (the iPhone)

    /// Today's reading: the first plan reading not read yet (today's, then those still to catch up,
    /// in Today's order), else where he left off.
    static func todaysReading(readings: [(plan: String, portion: Daily.Portion)], leftOff: AppModel.Location) -> AppModel.Location {
        readings.first { !$0.portion.read }.map { .init(book: $0.portion.book, chapter: $0.portion.chapter) } ?? leftOff
    }

    /// The button's words: "Today's reading · Romans 9".
    static func todaysReadingTitle(_ place: AppModel.Location) -> String {
        "Today’s reading · " + ReaderNavigation.chapterTitle(place.book, place.chapter)
    }

    /// The pills at the end of today's reading on the iPhone: Mark Read (once marked, the next
    /// reading or chapter takes its place), a note on the chapter, Respond in prayer… Three, never four.
    enum PhonePill: Equatable {
        case markRead
        case next(label: String, place: AppModel.Location)
        case note(String)
        case pray
    }

    /// Nil where the plain card stays: not the iPhone, or a chapter that's neither one of today's
    /// plan readings nor the one Today's reading opened.
    static func phonePills(onPhone: Bool, card: ReaderNavigation.EndCard, here: AppModel.Location, opened: AppModel.Location?,
                           readToday: Bool) -> [PhonePill]? {
        guard onPhone, card.plan != nil || opened == here else { return nil }
        var pills: [PhonePill] = []
        if !readToday {
            pills.append(.markRead)
        } else if let plan = card.plan, let reading = plan.nextReading {
            pills.append(.next(label: ReaderNavigation.readingLabel(plan), place: reading))
        } else if let next = card.next {
            pills.append(.next(label: ReaderNavigation.nextLabel(next), place: next))
        }
        pills.append(.note("+ Note"))  // the app's one name for a new note (glossary: + Note)
        pills.append(.pray)
        return pills
    }

    // MARK: Empty pages (S5): one sentence of why, one button

    enum EmptyPage: CaseIterable {
        case clippings, sermons, topicStudies, myWords, memory, prayer, openQuestions

        var why: String {
            switch self {
            case .clippings: "Select words in any book and choose Keep as clipping; each is kept here with where it came from."
            case .sermons: "Each sermon you take notes on is kept here, dated."
            case .topicStudies: "Choose verses from a Topic Guide entry and they become your own study, kept here."
            case .myWords: "Keep a Greek or Hebrew word from its word study and it stays here with its verse."
            case .memory: "Add a reference above, or select verses in the reader and choose Memorize."
            case .prayer: "Add a request for someone, for yourself, or for a topic."
            case .openQuestions: "Start a line in a note with “?”, or mark handwriting with Question in the drawing box; answer it here."
            }
        }

        /// Its one button. Prayer's and Sermons I heard's are the page head's own (Add a request, New
        /// sermon), beside the empty list, so the page shows only the sentence (a second would be two
        /// buttons for one action on one screen); Topic studies' is its page's existing "A new one
        /// from the Topic Guide" link.
        var action: String {
            switch self {
            case .clippings: "Open the Library"
            case .sermons: "New sermon"
            case .topicStudies: "A new one from the Topic Guide"
            case .myWords: "Open the Bible"
            case .memory: "Choose verses in the Bible"
            case .prayer: "Add a request"
            case .openQuestions: "Open the Bible"
            }
        }
    }
}

/// The front door's window state (lane w1-frontdoor): the studies offered above the chapter, whether
/// Today's panel is open, and the chapter Today's reading opened. Transient; never saved.
struct FrontDoorState: Equatable {
    var offer: FrontDoor.Offer?
    var panelOpen = false
    var todaysReading: AppModel.Location?
    /// Whether lane launch-sermon's "After Sunday's sermon" holds Today's top, as last read
    /// (`noteTodaySermonReview`): the one answer `todayTopOffer()` gives every view that asks.
    var sermonReview = false
}

@MainActor
extension AppModel {
    /// A role chosen: its starting point (Mac and iPad) or the phone's tab, then its studies offered
    /// above the chapter. Read today opens Today (on the iPhone, with a plan running, Today's
    /// reading); Take sermon notes starts the sermon as the toolbar's Sermon does. Nothing is
    /// written here but what those existing starts write.
    func chooseRole(_ role: FrontDoor.Role, onPhone: Bool = Device.isPhone) {
        frontDoor.panelOpen = false
        Hints.shared.done(.frontDoor)
        switch role {
        case .readToday:
            frontDoor.offer = nil
            // w1-wave review: at Today's reading card, even when Today was showing already.
            if onPhone, todayPlanReadings().isEmpty == false { openTodaysReading() } else { showToday(anchor: .read) }
        case .sermonNotes:
            frontDoor.offer = nil
            // w1-wave: lane launch-sermon's one way into sermon notes (CROSS-LANE › SermonBoxTab).
            beginSermonNotes()
        case .studyPassage, .prepare, .topic, .wholeBook:
            if onPhone {
                phoneTab = .bible
            } else if let layout = role.layout {
                start(layout)
            }
            frontDoor.offer = FrontDoor.Offer(role: role, studies: role.studies)
            // w1-wave: Understand a whole book opens its book's page at once (beside the Bible; the
            // iPhone's sheet), the Whole book study still offered above the chapter.
            if role == .wholeBook { openRolePage(.bookOverview) }
        }
    }

    /// A Library page a role or a role method opens (the Doctrine page, a topic study): its own tab,
    /// an open one brought forward, never pushed into the page in front (as a link inside a page
    /// is); the iPhone's page sheet.
    func openRolePage(library page: OpenLibrary.Page) {
        if Device.isPhone { libraryOpening = page } else { openPage(.library(page)) }
    }

    /// The book Understand a whole book and its Book Overview button open.
    var frontDoorBook: String { FrontDoor.overviewBook(reading: location.book, books: books.map(\.name)) }

    /// A role's page opened (w1-wave): each through its page's own opener, which brings an open tab
    /// of it forward; the list pages and look-ups write nothing.
    func openRolePage(_ page: FrontDoor.RolePage) {
        switch page {
        // w1-wave review: the list pages are places (CROSS-LANE › One tab per place).
        case .sermonPreparations: openRolePlace(.sermonPreps)
        case .groupLessons: openRolePlace(.lessons)
        case .topicGuide: openRolePlace(.topicGuide)
        case .doctrine: openRolePage(library: .doctrine(""))
        case .bookOverview: openBookOverview(frontDoorBook)
        }
    }

    /// A role's list page, as its sidebar row opens it (`openPlace`: one tab per place, passing to the
    /// next place). While the role's offer waits above the chapter, beside the Bible rather than in
    /// front of it, so the offer's Start and its other page stay in reach (the walk, finding 6): in
    /// the spot of a passing place tab beside, else a tile of its own beside the Bible where there's room.
    func openRolePlace(_ place: SidebarPlace) {
        guard !Device.isPhone, frontDoor.offer != nil, bibleOnScreen, !tiles.allTabs.contains(where: place.holds) else {
            openPlace(place); return
        }
        let bibleTiles = Set(tiles.tiles.filter { $0.front.map(Tiles.Tab.isBible) ?? false }.map(\.id))
        let id = place.tabID
        if let old = tiles.allTabs.first(where: { isPassingPlace($0) && !bibleTiles.contains(tiles.tile(holding: $0)?.id ?? "") }),
           let holder = tiles.tile(holding: old)?.id {
            tiles.open(id, in: holder, front: false, before: old)
            openPlaceAsBefore(place)
            if let tab = ReaderTab(id: old) { close(tab) }
            if tiles.contains(old) { tiles.close(old) }
        } else if let placed = tilesShowing(id) {
            tiles = placed
            openPlaceAsBefore(place)
        } else {
            openPlace(place); return
        }
        guard tiles.contains(id) else { return }
        tiles.select(id)
        keepPlace(id, false)
    }

    /// The offered studies, ready or not in this version.
    func offeredStudies() -> [FrontDoor.Availability] {
        (frontDoor.offer?.studies ?? []).map { FrontDoor.availability($0, find: actions.workflowMethod) }
    }

    /// Start pressed on the offer: the study begins on the selected verses (or the chapter) through
    /// `beginWorkflow` and its `canReplaceEditor` guard. A study not in this version starts nothing.
    func startOfferedStudy(_ id: String) {
        guard let method = actions.workflowMethod(id) else { return }
        frontDoor.offer = nil
        beginWorkflow(method)
    }

    /// Today's plan readings with their plan's name, in Today's order, from Today's snapshot (as
    /// the chapter's end card reads them).
    func todayPlanReadings() -> [(plan: String, portion: Daily.Portion)] {
        let snapshot = pulse.todaySummary.snapshot
        let chapters = Dictionary(books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
        return snapshot.plans.filter { $0.removedAt == nil && $0.finishedAt == nil }.flatMap { plan -> [(plan: String, portion: Daily.Portion)] in
            let schedule = ReadingSchedule(plan: plan, skipped: snapshot.skips[plan.uid] ?? [])
            let status = Daily.status(plan, today: today, reads: snapshot.reads, chapters: chapters, schedule: schedule)
            return (status.portion + status.catchUp).map { (plan: plan.name, portion: $0) }
        }
    }

    /// Where Today's reading goes now.
    var todaysReadingPlace: AppModel.Location { FrontDoor.todaysReading(readings: todayPlanReadings(), leftOff: location) }

    /// Today's reading opened: its chapter in the reader (the Reader tab on the iPhone), remembered
    /// so its end offers Mark Read, a note and a prayer.
    func openTodaysReading() {
        let place = todaysReadingPlace
        frontDoor.todaysReading = place
        if Device.isPhone { phoneTab = .bible }
        show(PassageRef(book: place.book, chapter: place.chapter))
        if !Device.isPhone { showBible() }
    }

    /// Today's one full-size offer at its top. `sermonReview`: lane launch-sermon's card applies; left
    /// out, the answer last read (`frontDoor.sermonReview`), so the reading card hides its Start a plan
    /// only while the plan offer really shows above it (w1-wave review, findings 4 and 5). `hints`: a
    /// test's own; this device's otherwise.
    func todayTopOffer(sermonReview: Bool? = nil, hints: Hints? = nil) -> FrontDoor.TopOffer? {
        let running = pulse.todaySummary.snapshot.plans.contains { $0.removedAt == nil && $0.finishedAt == nil }
        return FrontDoor.topOffer(hints: hints ?? Hints.shared, sermonReview: sermonReview ?? frontDoor.sermonReview, planRunning: running)
    }

    /// Reads whether "After Sunday's sermon" applies (`sermonReviewOffer`, the card's own check) into
    /// `frontDoor.sermonReview`. A fetch of six days' sermons: run at a view's turn after a change
    /// (a `frontTask`), never in a body. Set only when it changes, so it redraws nothing otherwise.
    func noteTodaySermonReview() {
        let applies = sermonReviewOffer() != nil
        if frontDoor.sermonReview != applies { frontDoor.sermonReview = applies }
    }

    /// An empty page's Open the Bible: the Bible's tab in front (the iPhone's Reader tab). The Bible
    /// is a thing, not a place (`SidebarPlace`): its own call.
    func frontDoorShowBible() {
        if Device.isPhone { phoneTab = .bible } else { showBible() }
    }

    /// Whether a sidebar row that waits for its first (`SidebarPlan.Row.waitsForFirst`) shows: one
    /// of its kind is in the study (Trash aside), or its list page has a tab. A count, never a fetch of every row.
    func sidebarShows(_ row: SidebarPlan.Row) -> Bool {
        guard row.waitsForFirst else { return true }
        _ = revision
        let tabID: String
        switch row {
        case .manuscripts: tabID = TabPage.manuscripts.id
        case .lessons: tabID = TabPage.lessons.id
        case .sermonPreps: tabID = TabPage.sermonPreps.id
        default: return true
        }
        if tiles.contains(tabID) { return true }
        let stamp = self.stamp(of: ["Manuscript", "Lesson", "SermonPrep"]), clean = !actions.context.hasChanges
        if clean, let memo = sidebarShowsMemo, memo.stamp == stamp, let known = memo.has[row] { return known }
        let context = actions.context
        let has: Bool
        switch row {
        case .manuscripts:
            has = ((try? context.fetchCount(FetchDescriptor<Manuscript>(predicate: #Predicate { $0.deletedAt == nil }))) ?? 0) > 0
        case .lessons:
            has = ((try? context.fetchCount(FetchDescriptor<Lesson>(predicate: #Predicate { $0.deletedAt == nil }))) ?? 0) > 0
        case .sermonPreps:
            has = ((try? context.fetchCount(FetchDescriptor<SermonPrep>(predicate: #Predicate { $0.deletedAt == nil }))) ?? 0) > 0
        default:
            has = true
        }
        if clean {
            var map = sidebarShowsMemo?.stamp == stamp ? sidebarShowsMemo!.has : [:]
            map[row] = has
            sidebarShowsMemo = (stamp, map)
        }
        return has
    }

    /// An empty page's Open the Library (w1-wave): lane navigation's one-tab-per-place call, so the
    /// Library takes the passing place tab's spot as its sidebar row does.
    func frontDoorOpenLibrary() {
        openPlace(.library)
    }
}
