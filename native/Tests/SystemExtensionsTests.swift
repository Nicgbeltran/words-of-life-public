import SwiftData
import XCTest

/// Lane system-extensions (decision 176): text shared as a Note becomes one note with No Passage Yet
/// through StudyActions, its file going only after the save; the share extension refuses what the app
/// never could; the Today widget's snapshot holds passage and plan names only, and only for its day.
@MainActor
final class SystemExtensionsTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext, device: "Test")
        folder = FileManager.default.temporaryDirectory.appending(path: "note-share-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func handOff(_ text: String, link: String? = nil, id: UUID = UUID()) throws -> NoteShareInbox.Handoff {
        let handoff = NoteShareInbox.Handoff(id: id, text: text, sourceURL: link.flatMap(URL.init(string:)))
        try JSONEncoder().encode(handoff).write(to: folder.appending(path: id.uuidString + ".json"))
        return handoff
    }

    private var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
    }

    func testASharedNoteBecomesOneNoteWithNoPassageAndItsFileGoes() throws {
        let h = try handOff("Grace is the gift.", link: "https://example.com/grace")
        let result = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertEqual(result.saved.count, 1)
        let note = try XCTUnwrap(actions.note(h.id.uuidString.lowercased()), "the note's uid is the hand-off's id, lowercased")
        XCTAssertTrue(note.anchor.isNoPassage)
        XCTAssertEqual(note.resource, "thought:" + h.id.uuidString.lowercased())
        XCTAssertEqual(actions.revisions(of: note.uid).first?.body, "Grace is the gift.\n\nhttps://example.com/grace")
        XCTAssertTrue(files.isEmpty, "the file goes once the note is saved")
        XCTAssertTrue(result.problems.isEmpty)
    }

    func testAHandoffReadAgainAfterItsSaveMakesNoSecondNote() throws {
        let h = try handOff("Saved, then the app stopped before the file went.")
        let data = try Data(contentsOf: folder.appending(path: h.id.uuidString + ".json"))
        XCTAssertEqual(NoteShareInbox.take(in: folder, actions: actions).saved.count, 1)
        try data.write(to: folder.appending(path: h.id.uuidString + ".json"))  // as if the delete never happened
        let again = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertTrue(again.saved.isEmpty)
        XCTAssertTrue(again.problems.isEmpty, "the same note is done, with no message")
        XCTAssertTrue(files.isEmpty)
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
    }

    func testANoteInTrashIsNeitherRecreatedNorBroughtBack() throws {
        let h = try handOff("Put in Trash afterwards.")
        let data = try Data(contentsOf: folder.appending(path: h.id.uuidString + ".json"))
        let note = try XCTUnwrap(NoteShareInbox.take(in: folder, actions: actions).saved.first)
        try actions.trash(note)
        try data.write(to: folder.appending(path: h.id.uuidString + ".json"))
        let again = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertTrue(again.saved.isEmpty)
        XCTAssertNotNil(actions.note(note.uid)?.deletedAt, "still in Trash")
        XCTAssertTrue(files.isEmpty)
    }

    func testAnotherNoteUnderTheIdKeepsTheFile() throws {
        let id = UUID()
        try actions.newNote(.noPassage(id.uuidString.lowercased()), body: "A different note")
        try handOff("Shared words", id: id)
        let result = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertEqual(result.problems.count, 1)
        XCTAssertEqual(files, [id.uuidString + ".json"], "kept, never dropped")
    }

    func testOneBadFileIsSetAsideAndTheOthersAreSaved() throws {
        try Data("not a shared note".utf8).write(to: folder.appending(path: "0000-bad.json"))
        try handOff("A good one")
        let result = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertEqual(result.saved.count, 1)
        XCTAssertEqual(result.problems.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "Refused/0000-bad.json").path), "never deleted")
    }

    func testAHandoffTheAppMustRefuseMovesToRefused() throws {
        let h = try handOff(String(repeating: "a", count: 100_001))
        let result = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "Refused/" + h.id.uuidString + ".json").path))
        XCTAssertTrue(actions.fetch(Note.self).isEmpty)
    }

    func testAMismatchedFileNameIsRefused() throws {
        let h = NoteShareInbox.Handoff(id: UUID(), text: "Words", sourceURL: nil)
        try JSONEncoder().encode(h).write(to: folder.appending(path: UUID().uuidString + ".json"))
        let result = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertEqual(result.problems.count, 1)
    }

    func testAFailedSaveKeepsTheFileToTryAgain() throws {
        actions.historyMutation = { false }  // viewing History: every study write refused
        let h = try handOff("Shared while History was open")
        let result = NoteShareInbox.take(in: folder, actions: actions)
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertEqual(result.problems.count, 1)
        XCTAssertEqual(files, [h.id.uuidString + ".json"], "kept to try again, not refused")
        actions.historyMutation = nil
        XCTAssertEqual(NoteShareInbox.take(in: folder, actions: actions).saved.count, 1, "saved on the next try")
    }

    func testWhatTheExtensionWritesTheAppCanRead() throws {
        XCTAssertEqual(SharedNoteIntake.maxFileBytes, NoteShareInbox.maxFileBytes)
        // 70,000 pointed Hebrew letters: under 100,000 characters, several bytes each in the file.
        let hebrew = String(repeating: "שָׁ֣", count: 70_000)
        let intake = try SharedNoteIntake(SharedPrayerIntake(text: hebrew, sourceURL: nil))
        try intake.write(in: folder)
        XCTAssertEqual(NoteShareInbox.take(in: folder, actions: actions).saved.count, 1, "the app saves what the extension wrote")
    }

    func testARefusedFileNeverReplacesOneAlreadySetAside() throws {
        let name = "0000-bad.json"
        try FileManager.default.createDirectory(at: folder.appending(path: "Refused"), withIntermediateDirectories: true)
        try Data("first".utf8).write(to: folder.appending(path: "Refused/" + name))
        try Data("second".utf8).write(to: folder.appending(path: name))
        _ = NoteShareInbox.take(in: folder, actions: actions)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Refused").path)
        XCTAssertEqual(kept.count, 2, "both kept")
        XCTAssertEqual(try String(contentsOf: folder.appending(path: "Refused/" + name), encoding: .utf8), "first")
    }

    func testTheExtensionRefusesWhatTheAppNeverCould() throws {
        XCTAssertThrowsError(try SharedNoteIntake(SharedPrayerIntake(text: String(repeating: "a", count: 99_990),
                                                                       sourceURL: URL(string: "https://example.com/" + String(repeating: "b", count: 40)))))
        XCTAssertThrowsError(try SharedNoteIntake(SharedPrayerIntake(text: "See ![page](drawing:1234)", sourceURL: nil)))
        let ok = try SharedNoteIntake(SharedPrayerIntake(text: "Plain words", sourceURL: URL(string: "https://example.com/x")))
        XCTAssertEqual(ok.body, NoteShareInbox.body(.init(id: ok.id, text: ok.text, sourceURL: ok.sourceURL)), "the app saves what the extension checked")
        try ok.write(in: folder)
        XCTAssertEqual(NoteShareInbox.take(in: folder, actions: actions).saved.count, 1, "wire-compatible with the app's reader")
    }

    func testTheWidgetShowsTodaysFirstUnreadReadingElseWhereHeLeftOff() throws {
        let zone = TimeZone(identifier: "America/Edmonton")!
        let date = ISO8601DateFormatter().date(from: "2026-11-01T15:00:00Z")!
        let readings: [(plan: String, portion: Daily.Portion)] = [
            ("M‘Cheyne’s calendar", Daily.Portion(book: "Genesis", chapter: 1, read: true)),
            ("M‘Cheyne’s calendar", Daily.Portion(book: "Romans", chapter: 8, read: false)),
        ]
        let fromPlan = TodayWidgetPublishing.make(readings: readings, here: .init(book: "John", chapter: 3), at: date, zone: zone)
        XCTAssertEqual(fromPlan.passage, "Romans 8")
        XCTAssertEqual(fromPlan.detail, "M‘Cheyne’s calendar")
        XCTAssertEqual(fromPlan.day, "2026-11-01")
        XCTAssertEqual(fromPlan.todayLink, "wordsoflife://today")
        XCTAssertEqual(fromPlan.listenLink, StudyRoute.listen(PassageRef(book: "Romans", chapter: 8)).url.absoluteString)
        let left = TodayWidgetPublishing.make(readings: [], here: .init(book: "John", chapter: 3), at: date, zone: zone)
        XCTAssertEqual(left.passage, "John 3")
        XCTAssertEqual(left.detail, "Where you left off")
        XCTAssertTrue(left.isFor(date))
        XCTAssertFalse(left.isFor(date.addingTimeInterval(86_400)), "yesterday's snapshot is no snapshot")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        XCTAssertEqual(left.nextMidnight(after: date), calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)),
                       "the next midnight in the snapshot's own zone, whatever its rules")
    }
}
