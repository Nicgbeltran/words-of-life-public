import SwiftData
import XCTest

@MainActor
final class PrayerPageRouteTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var model: AppModel!
    var defaults: UserDefaults!
    let suite = "PrayerPageRouteTests-" + UUID().uuidString
    let robin = "00000000-0000-4000-8000-00000000000a"
    let aster = "00000000-0000-4000-8000-00000000000b"
    let instant = Date(timeIntervalSince1970: 1_791_806_400)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        for row in actions.fetch(PrayerSettings.self) { row.firstDealConfirmed = true; row.setupManifestJSON = "{\"requestUIDs\":[],\"personUIDs\":[]}" }
        try container.mainContext.save()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: defaults, keepsArchive: false)
        // Not the tabs another test (or an earlier run) saved: a window's tiles are kept in UserDefaults.standard
        // whatever the model's own defaults are, and a saved tab in front changes what these tests read.
        model.tiles = AppModel.startingTiles()
    }

    override func tearDown() async throws {
        model = nil
        defaults.removePersistentDomain(forName: suite)
    }

    @discardableResult
    private func request(_ uid: String, person: String?, name: String = "Robin") throws -> PrayerItem {
        var value = Prayers.Request(title: "Made-up \(uid)", body: "Made-up words for \(uid)")
        value.subjectKind = "person"; value.personUID = person; value.personName = name
        try actions.addPrayer(value, uid: uid)
        return try XCTUnwrap(actions.prayer(uid))
    }

    func testURLFromTodaySelectsPrayerAndClearOrSidebarRestoresAllRequests() throws {
        try request("robin", person: robin)
        try request("aster", person: aster, name: "Aster")
        model.loadPrayerPresentation(at: instant)
        let snapshot = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        let defaultsBefore = defaults.dictionaryRepresentation()
        let location = model.location
        model.showToday()
        let url = try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin.uppercased()))
        XCTAssertTrue(model.openPrayerURL(url))
        XCTAssertTrue(model.showingPrayer)
        XCTAssertFalse(model.showingToday)
        XCTAssertEqual(model.prayerRoute?.personName, "Robin")
        XCTAssertFalse(try XCTUnwrap(model.prayerRoute).needsName)
        XCTAssertEqual(snapshot.filtered(for: model.prayerRoute).items.map(\.id), ["robin"])
        XCTAssertEqual(model.location, location)
        XCTAssertEqual(model.pulse.prayerPresentation.snapshot?.id, snapshot.id)
        XCTAssertTrue(NSDictionary(dictionary: defaultsBefore).isEqual(to: defaults.dictionaryRepresentation()))

        model.clearPrayerFilter()
        XCTAssertTrue(model.showingPrayer)
        XCTAssertNil(model.prayerRoute)
        XCTAssertEqual(snapshot.filtered(for: model.prayerRoute).items.count, 2)
        XCTAssertTrue(model.openPrayerURL(url))
        model.showPrayer() // the sidebar's unfiltered destination
        XCTAssertTrue(model.showingPrayer)
        XCTAssertNil(model.prayerRoute)
        XCTAssertEqual(snapshot.filtered(for: model.prayerRoute).hand.savedValue, snapshot.hand.savedValue)
    }

    func testPersonFilterCoversActiveRestingWallHandAndLosingTicksWithoutChangingSavedHand() throws {
        let active = try request("active", person: robin.uppercased())
        let resting = try request("resting", person: robin)
        try actions.restPrayer(resting)
        let answered = try request("answered", person: robin)
        try actions.answer(answered, on: .some("2025-10-12"), at: nil)
        let other = try request("other", person: aster) // the same name is a different person
        try actions.answer(other, on: .some("2025-10-12"), at: nil)
        try request("unlinked", person: nil)
        try actions.addPrayer(.init(title: "Topic", body: "Made-up topic"), uid: "topic")
        let day = "2026-10-12"
        let entries = [Prayers.HandEntry(prayerUID: active.id, title: active.title),
                       .init(prayerUID: other.id, title: other.title),
                       .init(prayerUID: answered.id, title: answered.title),
                       .init(prayerUID: nil, title: "Unknown imported request")]
        let json = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)
        actions.context.insert(PrayerHand(on: day, candidateUID: "a", entriesJSON: json))
        actions.context.insert(PrayerHand(on: day, candidateUID: "z", entriesJSON: "[{\"prayerUID\":\"resting\",\"title\":\"Resting\"}]"))
        try actions.context.save()
        try actions.prayed(prayerUID: resting.id, on: day)
        model.loadPrayerPresentation(at: instant)
        let saved = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        let filtered = saved.filtered(for: PrayerRoute(personUID: robin, personName: "Robin", needsName: false))
        XCTAssertEqual(Set(filtered.items.map(\.id)), Set(["active", "resting", "answered"]))
        XCTAssertEqual(filtered.items.filter(\.isResting).map(\.id), ["resting"])
        XCTAssertEqual(filtered.items.filter(\.isAnswered).map(\.id), ["answered"])
        XCTAssertEqual(filtered.anniversaries.map(\.id), ["answered"])
        XCTAssertEqual(filtered.hand.rows.compactMap { $0.entry.prayerUID }, ["active", "answered"])
        XCTAssertEqual(filtered.hand.rows.map(\.id), [saved.hand.rows[0].id, saved.hand.rows[2].id])
        XCTAssertEqual(filtered.hand.alsoPrayed.compactMap { $0.entry.prayerUID }, ["resting"])
        XCTAssertTrue(filtered.hand.alsoPrayed[0].isPrayed)
        XCTAssertEqual(filtered.id, saved.id)
        XCTAssertEqual(filtered.hand.candidateUID, saved.hand.candidateUID)
        XCTAssertEqual(model.pulse.prayerPresentation.snapshot?.hand.rows.map(\.entry), entries)
        XCTAssertEqual(actions.prayerHands(on: day).first?.entriesJSON, json)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 2)
    }

    func testUnknownPersonAsksOnceAndConfirmedRoutePrefillsTheSyncedRequest() throws {
        let url = try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin + "&name=Hint"))
        XCTAssertTrue(model.openPrayerURL(url))
        XCTAssertTrue(model.showingPrayer)
        let unknown = try XCTUnwrap(model.prayerRoute)
        let draft = Prayers.Request(title: "Courage", body: "Made-up words")
        XCTAssertEqual(unknown.prefilling(draft), draft, "A hint is not a confirmed identity")
        model.loadPrayerPresentation(at: instant)
        XCTAssertTrue(try XCTUnwrap(model.pulse.prayerPresentation.snapshot).filtered(for: unknown).items.isEmpty)
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        XCTAssertTrue(model.confirmPrayerPerson(unknown, name: "Robin", linkUnlinked: false))
        let confirmed = try XCTUnwrap(model.prayerRoute)
        let value = confirmed.prefilling(draft)
        XCTAssertEqual(value.subjectKind, "person")
        XCTAssertEqual(value.personUID, robin)
        XCTAssertEqual(value.personName, "Robin")
        try actions.addPrayer(value, uid: "confirmed-request")
        XCTAssertEqual(actions.prayerDetails("confirmed-request")?.personUID, robin)
        model.pulse.prayerPersonNames = [:] // a fresh session must resolve the saved name
        model.showPrayer()
        XCTAssertTrue(model.openPrayerURL(url))
        XCTAssertFalse(try XCTUnwrap(model.prayerRoute).needsName)
        XCTAssertEqual(model.prayerRoute?.personName, "Robin")
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 1)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testLeavingPrayerClearsThePendingNameAndFilter() throws {
        let url = try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin))
        for leave in [model.showToday, model.leaveToday] {
            XCTAssertTrue(model.openPrayerURL(url))
            XCTAssertTrue(model.showingPrayer)
            XCTAssertTrue(try XCTUnwrap(model.prayerRoute).needsName)
            leave()
            XCTAssertFalse(model.showingPrayer)
            XCTAssertNil(model.prayerRoute)
        }
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
    }

    func testJoinsPeopleAndListsReuseTheSharedCacheUntilStudyRevisionChanges() throws {
        let note = try actions.newNote(SermonRecord.anchor("synthetic-cache"), body: "Prayer: Made-up courage\nPrayer: Made-up patience")
        let source = try XCTUnwrap(actions.prayers(of: note).first)
        try actions.addToDailyPrayers(source, subjectKind: "person", personUID: robin, personName: "Robin", at: instant)
        model.loadPrayerPresentation(at: instant)
        let first = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertEqual(first.itemsByUID[source.id]?.details?.personUID, robin)
        XCTAssertEqual(first.people, [Prayers.Person(uid: robin, name: "Robin", requestTitle: source.title, lastUsedAt: instant)])
        XCTAssertFalse(first.notePrayers.contains { $0.id == source.id })
        let otherWindow = AppModel(library: model.library, context: container.mainContext, defaults: defaults,
                                   keepsArchive: false, pulse: model.pulse)
        try request("later", person: aster, name: "Aster")
        let renamedAt = instant.addingTimeInterval(60)
        try actions.namePrayerPerson(robin, name: "Robin Example", at: renamedAt)
        otherWindow.loadPrayerPresentation(at: instant)
        XCTAssertEqual(otherWindow.pulse.prayerPresentation.snapshot?.id, first.id)
        XCTAssertEqual(otherWindow.pulse.prayerPresentation.snapshot?.people, first.people,
                       "Names, aliases and recents must reuse the shared snapshot until its revision changes")
        XCTAssertNil(model.pulse.prayerPresentation.snapshot?.itemsByUID["later"])
        model.changed()
        otherWindow.loadPrayerPresentation(at: instant)
        let refreshed = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertNotEqual(refreshed.id, first.id)
        XCTAssertEqual(refreshed.itemsByUID["later"]?.details?.personUID, aster)
        XCTAssertEqual(Set(refreshed.people.compactMap(\.uid)), Set([robin, aster]))
        XCTAssertEqual(refreshed.people.first { $0.uid == robin },
                       Prayers.Person(uid: robin, name: "Robin Example", requestTitle: source.title,
                                      aliases: ["Robin"], lastUsedAt: renamedAt))
        XCTAssertEqual(refreshed.hand.savedValue, first.hand.savedValue)
    }
}
