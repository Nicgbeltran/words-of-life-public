import SwiftData
import XCTest

/// The task tracker's roster in, open-request counts out (PeopleLink). Everyone here is made up.
@MainActor
final class PeopleLinkTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    let robin = "00000000-0000-4000-8000-000000000001"
    let aster = "00000000-0000-4000-8000-000000000002"
    let wren = "00000000-0000-4000-8000-000000000003"
    let passage = PassageRef(book: "Example", chapter: 1, verse: 1)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
        PeopleLink.Current.shared.set(nil)
    }

    override func tearDown() async throws { PeopleLink.Current.shared.set(nil) }

    func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "people-link-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func roster() -> PeopleLink.Roster {
        PeopleLink.Roster(people: [.init(uid: robin.uppercased(), name: "Robin Ash", aliases: ["Rob"]),
                                   .init(uid: aster.uppercased(), name: "Aster Vale"),
                                   .init(uid: wren.uppercased(), name: "Wren", archived: true)],
                          merged: [wren.uppercased(): robin.uppercased()])
    }

    func testCountsOnlyOpenRequestsAboutLinkedPeople() throws {
        let open = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Courage", body: "Made-up words", passage: passage)
        let resting = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Rest", body: "Made-up words", passage: passage)
        let answered = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Answered", body: "Made-up words", passage: passage)
        let removed = try actions.prayForPerson(.init(uid: aster, name: "Aster"), title: "Removed", body: "Made-up words", passage: passage)
        _ = try actions.prayForPerson(.init(uid: nil, name: "Someone unlinked"), title: "Name only", body: "Made-up words", passage: passage)
        try actions.restPrayer(try XCTUnwrap(actions.prayer(resting.uid)))
        _ = try actions.answer(try XCTUnwrap(actions.prayer(answered.uid)))
        try actions.removePrayer(try XCTUnwrap(actions.prayer(removed.uid)))
        _ = try actions.addPrayer(title: "A topic", body: "Made-up words")

        let counts = PeopleLink.counts(actions.prayers(), roster: nil)
        XCTAssertEqual(counts.open, [robin.uppercased(): 2], "open and resting count; answered, removed, topics and name-only don't")
        XCTAssertNotNil(actions.prayer(open.uid))
    }

    func testCountsFollowMergesAndCarryNoWords() throws {
        _ = try actions.prayForPerson(.init(uid: wren, name: "Wren"), title: "Private sentinel", body: "Private sentinel", passage: passage)
        let counts = PeopleLink.counts(actions.prayers(), roster: roster())
        XCTAssertEqual(counts.open, [robin.uppercased(): 1], "a merged person counts under whom they became")
        let dir = folder()
        XCTAssertTrue(PeopleLink.write(counts, PeopleLink.countsFile, in: dir))
        XCTAssertFalse(PeopleLink.write(counts, PeopleLink.countsFile, in: dir), "unchanged bytes aren't written again")
        let text = try String(contentsOf: dir.appending(path: PeopleLink.countsFile), encoding: .utf8)
        XCTAssertFalse(text.contains("Private sentinel"))
        XCTAssertFalse(text.contains("Wren"))
    }

    func testReadsTheRosterTaskTrackerWrites() throws {
        let dir = folder()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The exact shape the task tracker's PrayerLink writes (sorted keys, upper-case uids).
        try Data("""
        {"format":1,"merged":{"\(wren.uppercased())":"\(robin.uppercased())"},
         "people":[{"aliases":["Rob"],"archived":false,"name":"Robin Ash","uid":"\(robin.uppercased())"}]}
        """.utf8).write(to: dir.appending(path: PeopleLink.rosterFile))
        let read = try XCTUnwrap(PeopleLink.readRoster(in: dir))
        XCTAssertEqual(read.name(for: robin), "Robin Ash")
        XCTAssertEqual(read.name(for: wren), "Robin Ash", "a merged uid reads as the person they became")
        XCTAssertEqual(read.current(wren.uppercased()), robin)
        try Data(#"{"format":2,"people":[]}"#.utf8).write(to: dir.appending(path: PeopleLink.rosterFile))
        XCTAssertNil(PeopleLink.readRoster(in: dir), "a later format is left unread")
    }

    func testRosterNamesLinkedRequestsAndJoinsTheSuggestions() throws {
        let request = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Courage", body: "Made-up words", passage: passage)
        PeopleLink.Current.shared.set(roster())
        let item = try XCTUnwrap(actions.prayer(request.uid))
        XCTAssertEqual(Prayers.subject(item), "Robin Ash", "The task tracker's rename shows")
        XCTAssertEqual(actions.prayerDetails(request.uid)?.personName, "Robin", "the saved name is unchanged")

        let people = actions.prayerPeople()
        XCTAssertEqual(people.map(\.name), ["Aster Vale", "Robin Ash"], "roster people can be chosen; archived ones aren't offered")
        let robinChoice = try XCTUnwrap(people.first { $0.uid == robin })
        XCTAssertTrue(robinChoice.aliases.contains("Robin"))
        XCTAssertTrue(robinChoice.aliases.contains("Rob"))
        XCTAssertEqual(Prayers.personChoices(people, query: "aster").map(\.uid), [aster])
    }

    func testWithoutARosterNothingChanges() throws {
        let request = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Courage", body: "Made-up words", passage: passage)
        XCTAssertEqual(Prayers.subject(try XCTUnwrap(actions.prayer(request.uid))), "Robin")
        XCTAssertEqual(actions.prayerPeople().map(\.name), ["Robin"])
    }

    func testALinkFromTaskTrackerOpensAKnownPersonWithoutAskingAndCanOpenTheForm() throws {
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")), keepsArchive: false)
        PeopleLink.Current.shared.set(roster())
        XCTAssertTrue(model.openPrayerURL(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(aster.uppercased())&add=1"))))
        let route = try XCTUnwrap(model.prayerRoute)
        XCTAssertFalse(route.needsName)
        XCTAssertEqual(route.confirmedPerson, Prayers.Person(uid: aster, name: "Aster Vale"))
        XCTAssertTrue(route.opensAdd)

        XCTAssertTrue(model.openPrayerURL(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(wren)"))))
        XCTAssertEqual(model.prayerRoute?.personUID, robin, "a merged person's link opens whom they became")
        XCTAssertEqual(model.prayerRoute?.opensAdd, false)
    }

    func testAddRouteParsing() throws {
        XCTAssertEqual(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(robin)&add=1")))?.opensAdd, true)
        XCTAssertEqual(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(robin)")))?.opensAdd, false)
        XCTAssertNil(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(robin)&add=yes"))))
        XCTAssertNil(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(robin)&add=1&add=1"))))
        let unknown = try XCTUnwrap(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=\(robin)&add=1"))))
        XCTAssertNil(unknown.confirmedPerson, "an unknown person is named first; the form waits")
        XCTAssertTrue(unknown.resolving(names: [robin: "Robin"]).opensAdd)
    }

    func testTellThemIsOfferedOnlyOnceAnswered() {
        XCTAssertEqual(PrayerTaskHandoff.Action.choices(answered: false), [.askForUpdate, .call, .checkIn])
        XCTAssertEqual(PrayerTaskHandoff.Action.choices(answered: true).first, .tellAnswer)
        let draft = PrayerTaskHandoff(action: .tellAnswer, personUID: robin.uppercased(), prayerUID: "request/made-up")
        XCTAssertEqual(draft.captureText, "Tell them about the answer about:" + robin)
        XCTAssertEqual(draft.url?.host, "add")
    }
}

extension PeopleLinkTests {
    func testAMergedPersonsRequestsShowOnWhomTheyBecame() throws {
        _ = try actions.prayForPerson(.init(uid: wren, name: "Wren"), title: "Courage", body: "Made-up words", passage: passage)
        XCTAssertFalse(PrayerRoute(personUID: robin, needsName: false).matches(personUID: wren))
        PeopleLink.Current.shared.set(roster())
        XCTAssertTrue(PrayerRoute(personUID: robin, needsName: false).matches(personUID: wren))
        XCTAssertTrue(PrayerRoute(personUID: robin, needsName: false).matches(personUID: robin.uppercased()))
        XCTAssertEqual(PeopleLink.Current.shared.name(for: wren.uppercased()), "Robin Ash")
    }

    func testRosterOnlyPeopleStayOutOfTheFilterAndSpotlight() throws {
        _ = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Courage", body: "Made-up words", passage: passage)
        PeopleLink.Current.shared.set(roster())
        let people = actions.prayerPeople()
        XCTAssertEqual(people.filter(\.fromRequests).map(\.uid), [robin])
        XCTAssertEqual(people.filter { !$0.fromRequests }.map(\.uid), [aster])
    }
}
