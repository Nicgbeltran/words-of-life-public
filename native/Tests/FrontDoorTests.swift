import SwiftData
import XCTest

/// The front door (lane w1-frontdoor; docs/newcomer-audit-2026-11.md S1, S5 and § 5.1; the rules in
/// Model/FrontDoor.swift): six roles, each a starting point and an offered guided study by its
/// built-in ID, nothing written until Start; a study not in this version says so and writes
/// nothing; Today's one full-size offer; the iPhone's Today's reading and its chapter's end; every
/// empty page's sentence and button.
@MainActor
final class FrontDoorTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
    }

    func makeModel() -> AppModel {
        let defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    private func runs() throws -> Int { try container.mainContext.fetchCount(FetchDescriptor<StudyRun>()) }

    func testSixRolesInOrderWithTheirLayoutsAndStudies() {
        XCTAssertEqual(FrontDoor.Role.allCases.map(\.title), ["Read today", "Take sermon notes", "Study a passage",
                                                             "Prepare a sermon or lesson", "Study a topic or doctrine", "Understand a whole book"])
        XCTAssertEqual(FrontDoor.Role.allCases.map(\.layout), [nil, nil, .bibleCommentaryNotes, .bibleCommentaryNotes, .bibleAndNotes, .bibleAndNotes])
        XCTAssertEqual(FrontDoor.Role.studyPassage.studies, ["builtin:read-closely"])
        XCTAssertEqual(FrontDoor.Role.prepare.studies, ["builtin:sermon-prep", "builtin:group-lesson"])
        XCTAssertEqual(FrontDoor.Role.topic.studies, ["builtin:topical", "builtin:doctrine"])
        XCTAssertEqual(FrontDoor.Role.wholeBook.studies, ["builtin:whole-book"])
        XCTAssertTrue(FrontDoor.Role.readToday.studies.isEmpty && FrontDoor.Role.sermonNotes.studies.isEmpty)
        // The shared constant matches the study engine's own IDs for those it has.
        let built = Set(StudyWorkflows.builtIns.map(\.id))
        XCTAssertTrue(built.isSuperset(of: [BuiltInStudy.readClosely, BuiltInStudy.afterSermon, BuiltInStudy.oneWord]))
    }

    /// A role chosen on the Mac or the iPad sets its starting point and offers its study above the
    /// chapter; nothing is written until Start, and Not now writes nothing either.
    func testChoosingARoleSetsItsLayoutAndOnlyOffersTheStudy() throws {
        let model = makeModel()
        model.chooseRole(.studyPassage, onPhone: false)
        XCTAssertEqual(model.frontDoor.offer, FrontDoor.Offer(role: .studyPassage, studies: ["builtin:read-closely"]))
        XCTAssertTrue(model.tiles.allTabs.contains(Tiles.Tab.study), "Notes beside the Bible")
        XCTAssertTrue(model.tiles.allTabs.contains(where: Tiles.Tab.isBible))
        XCTAssertEqual(try runs(), 0, "choosing a role writes nothing")
        guard case .ready(let method) = try XCTUnwrap(model.offeredStudies().first) else { return XCTFail("Read closely is in this version") }
        XCTAssertEqual(method.id, BuiltInStudy.readClosely)
        XCTAssertEqual(FrontDoor.offerWords(model.frontDoor.offer!, available: model.offeredStudies(), mac: true),
                       "Select the verses to study (or keep the whole chapter), then start Read closely: \(method.steps.count) short steps.")
        model.frontDoor.offer = nil  // Not now
        XCTAssertEqual(try runs(), 0)
    }

    func testStartReadCloselyMakesOneRunOnTheChosenVerses() throws {
        let model = makeModel()
        model.chooseRole(.studyPassage, onPhone: false)
        model.selection = .init(start: 2, end: 2)
        model.startOfferedStudy(BuiltInStudy.readClosely)
        XCTAssertNil(model.problem)
        XCTAssertNil(model.frontDoor.offer, "the offer goes once started")
        XCTAssertEqual(try runs(), 1)
        let run = try XCTUnwrap(model.actions.workflowRuns().first)
        XCTAssertEqual(run.builtInID, "read-closely")
        XCTAssertEqual([run.anchor?.start, run.anchor?.end], [2, 2])
    }

    /// Another lane adds the new built-ins: until then the offer says so, has no Start, and a
    /// start asked for anyway writes no run.
    func testAStudyNotBuiltYetSaysSoAndWritesNoRun() throws {
        let model = makeModel()
        model.chooseRole(.wholeBook, onPhone: false)
        let available = model.offeredStudies()
        if StudyWorkflows.builtIns.contains(where: { $0.id == BuiltInStudy.wholeBook }) {
            throw XCTSkip("Whole book is in this version (lane studies landed)")
        }
        XCTAssertEqual(available, [.missing("Whole book")])
        XCTAssertEqual(FrontDoor.offerWords(model.frontDoor.offer!, available: available, mac: false),
                       "Whole book isn't in this version yet; Study tools has Read closely, After the sermon and One word.")
        model.startOfferedStudy(BuiltInStudy.wholeBook)
        XCTAssertEqual(try runs(), 0)
        XCTAssertNotNil(model.frontDoor.offer, "nothing started: the offer stays until Not now")
        // A choice where both are missing says both.
        let two = FrontDoor.offerWords(.init(role: .topic, studies: FrontDoor.Role.topic.studies),
                                       available: [.missing("Topical study"), .missing("Doctrine")], mac: true)
        XCTAssertTrue(two.hasPrefix("Topical study and Doctrine aren't in this version yet"))
        // Two ready and one missing: the missing one is still named.
        let ready = [BuiltInStudy.readClosely, BuiltInStudy.afterSermon].compactMap { model.actions.workflowMethod($0) }.map(FrontDoor.Availability.ready)
        XCTAssertEqual(ready.count, 2)
        let mixed = FrontDoor.offerWords(.init(role: .prepare, studies: []), available: ready + [.missing("Group lesson")], mac: true)
        XCTAssertTrue(mixed.hasSuffix(" Group lesson isn't in this version yet."), mixed)
    }

    /// The iPhone has no layouts: a role switches its tab to the Bible and offers the study there.
    func testOnThePhoneARoleShowsTheBibleTab() {
        let model = makeModel()
        model.showToday()
        model.chooseRole(.topic, onPhone: true)
        XCTAssertEqual(model.phoneTab, .bible)
        XCTAssertEqual(model.frontDoor.offer?.role, .topic)
    }

    func testTodaysReadingIsTheFirstUnreadPlanReadingElseWhereHeLeftOff() {
        typealias P = Daily.Portion
        let here = AppModel.Location(book: "Romans", chapter: 8)
        XCTAssertEqual(FrontDoor.todaysReading(readings: [], leftOff: here), here)
        let readings: [(plan: String, portion: Daily.Portion)] = [
            ("NT", P(book: "Romans", chapter: 9, read: true)), ("NT", P(book: "Romans", chapter: 10, read: false)),
            ("OT", P(book: "Isaiah", chapter: 1, read: false)),
        ]
        XCTAssertEqual(FrontDoor.todaysReading(readings: readings, leftOff: here), .init(book: "Romans", chapter: 10))
        XCTAssertEqual(FrontDoor.todaysReading(readings: readings.map { ($0.plan, P(book: $0.portion.book, chapter: $0.portion.chapter, read: true)) },
                                               leftOff: here), here, "all read: where he left off")
        XCTAssertEqual(FrontDoor.todaysReadingTitle(.init(book: "Psalms", chapter: 23)), "Today’s reading · Psalm 23")
    }

    /// At the end of today's reading on the iPhone: Mark Read · + Note · Respond in
    /// prayer…, the app's own names; once marked, the next reading takes Mark Read's place. Three,
    /// never four. Not on the Mac or the iPad, and not on a chapter that isn't today's reading.
    func testThePhoneEndCardOffersMarkReadANoteAndAPrayer() {
        let here = AppModel.Location(book: "Romans", chapter: 9), next = AppModel.Location(book: "Romans", chapter: 10)
        let plain = ReaderNavigation.EndCard(next: next, plan: nil)
        XCTAssertNil(FrontDoor.phonePills(onPhone: false, card: plain, here: here, opened: here, readToday: false), "the Mac and iPad keep the card")
        XCTAssertNil(FrontDoor.phonePills(onPhone: true, card: plain, here: here, opened: nil, readToday: false), "not today's reading")
        let opened = FrontDoor.phonePills(onPhone: true, card: plain, here: here, opened: here, readToday: false)
        XCTAssertEqual(opened, [.markRead, .note("+ Note"), .pray])
        XCTAssertEqual(FrontDoor.phonePills(onPhone: true, card: plain, here: here, opened: here, readToday: true),
                       [.next(label: "Next: Romans 10", place: next), .note("+ Note"), .pray])
        let isaiah = AppModel.Location(book: "Isaiah", chapter: 1)
        let plan = ReaderNavigation.EndCard(next: next, plan: .init(read: true, nextReading: isaiah, nextPlan: "OT"))
        let marked = FrontDoor.phonePills(onPhone: true, card: plan, here: here, opened: nil, readToday: true)
        XCTAssertEqual(marked, [.next(label: "Next in OT: Isaiah 1", place: isaiah), .note("+ Note"), .pray])
        for pills in [opened, marked] { XCTAssertLessThanOrEqual(pills?.count ?? 0, 3) }
        // The note's name says the chapter as the head and Today's reading do: "Psalm 23".
        let psalm = AppModel.Location(book: "Psalms", chapter: 23)
        XCTAssertEqual(FrontDoor.phonePills(onPhone: true, card: plain, here: psalm, opened: psalm, readToday: false)?[1], .note("+ Note"))
    }

    /// One full-size offer at a time at Today's top: Review Sunday's sermon, then the front door in
    /// full, then the plan offer (only while no plan runs, until Not now).
    func testTodayShowsAtMostOneOfferInOrder() {
        XCTAssertEqual(FrontDoor.topOffer(sermonReview: true, frontDoorFull: true, planRunning: false, planOfferHidden: false), .sermonReview)
        XCTAssertEqual(FrontDoor.topOffer(sermonReview: false, frontDoorFull: true, planRunning: false, planOfferHidden: false), .frontDoor)
        XCTAssertEqual(FrontDoor.topOffer(sermonReview: false, frontDoorFull: false, planRunning: false, planOfferHidden: false), .planOffer)
        XCTAssertNil(FrontDoor.topOffer(sermonReview: false, frontDoorFull: false, planRunning: true, planOfferHidden: false))
        XCTAssertNil(FrontDoor.topOffer(sermonReview: false, frontDoorFull: false, planRunning: false, planOfferHidden: true))
        XCTAssertEqual(FrontDoor.offeredPlans.compactMap { kind in Daily.planKinds.first { $0.kind == kind }?.label },
                       ["The four Gospels in 30 days", "The New Testament in 90 days", "The whole Bible in a year"])
    }

    /// The reading card asks Today's top the same question TodayOfferSlot draws: while "After Sunday's sermon" holds
    /// the top, the plan offer isn't showing, so the card keeps its Start a plan (w1-wave review, findings 4 and 5: it
    /// asked without the sermon review, got the plan offer, and hid its menu with nothing above to stand in).
    func testTheReadingCardKeepsStartAPlanWhileTheSermonReviewHoldsTodaysTop() throws {
        let model = makeModel()
        let newcomer = Hints(defaults: nil, showing: [.planOffer])
        model.noteTodaySermonReview()
        XCTAssertEqual(model.todayTopOffer(hints: newcomer), .planOffer, "no sermon to review: the plan offer")
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: Day.adding(-2, to: model.today))
        _ = try model.actions.addPage(to: sermon, body: "Grace first", kind: "point")
        model.changed()
        let slot = model.todayTopOffer(sermonReview: model.sermonReviewOffer() != nil, hints: newcomer)
        XCTAssertEqual(slot, .sermonReview, "what TodayOfferSlot shows")
        model.noteTodaySermonReview()
        XCTAssertEqual(model.todayTopOffer(hints: newcomer), slot, "the reading card's answer is the slot's")
        model.dismissSermonReview(sermon.uid)
        model.noteTodaySermonReview()
        XCTAssertEqual(model.todayTopOffer(hints: newcomer), .planOffer, "Not now: the plan offer is back, and the card defers to it")
    }

    func testEveryEmptyPageHasAReasonAndOneAction() {
        for page in FrontDoor.EmptyPage.allCases {
            XCTAssertFalse(page.why.isEmpty)
            XCTAssertTrue(page.why.hasSuffix("."), "one sentence: \(page.why)")
            XCTAssertEqual(page.why.filter { $0 == "." }.count, 1, "one sentence: \(page.why)")
            XCTAssertFalse(page.action.isEmpty)
        }
        XCTAssertEqual(FrontDoor.EmptyPage.clippings.action, "Open the Library")
        // Sermons I heard's button is its head's New sermon, beside the empty shelf: one name, one button.
        XCTAssertEqual(FrontDoor.EmptyPage.sermons.action, "New sermon")
        XCTAssertEqual(FrontDoor.EmptyPage.prayer.action, "Add a request")
        // The old describe-only lines are gone.
        XCTAssertFalse(FrontDoor.EmptyPage.allCases.map(\.why).contains("Your excerpts, with where they came from."))
    }
}
