import Foundation
import SwiftData
import XCTest

@MainActor final class PrayerImportPreviewIntegrationTests: XCTestCase {
    private let robin = "10000000-0000-4000-8000-000000000001"
    private let aster = "10000000-0000-4000-8000-000000000002"
    private let day = "2026-10-13"

    private func fresh() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// Exercise the persisted sections used by WU's editors/views, WI's import receipts,
    /// WJ's joins/retained context, WX's reminder policy, and every WS version collection.
    /// Device-local UI recovery and system snapshots are deliberately outside StudyExport.
    private func populated() throws -> ModelContainer {
        let container = try fresh(), context = container.mainContext
        let actions = StudyActions(context: context)
        _ = try actions.setPrayerSettings(timeZoneID: "UTC")
        var input = Prayers.Request(title: "Synthetic integrated request", body: "Original made-up writing")
        input.subjectKind = "person"; input.personUID = robin; input.personName = "Robin"
        input.requestedByUID = aster; input.requestedByName = "Aster"; input.topicName = "Courage"
        try actions.importPrayer(input, uid: "integrated-request", status: "active", answeredOn: nil, answer: "",
            source: .init(sourcePath: "Prayer/Requests/Synthetic.md", fragmentKey: "request", contentHash: String(repeating: "a", count: 64)),
            author: "Synthetic importer")
        let item = try XCTUnwrap(actions.prayer("integrated-request"))
        let update = try actions.updatePrayer(item, on: day, text: "Original development")
        _ = try actions.amendPrayerUpdate(update.uid, .init(on: day, text: "Reviewed development"), from: nil)
        _ = try actions.prayed(prayerUID: item.id, on: day)
        try actions.removePrayerEvent(XCTUnwrap(actions.prayerEvents(on: day).first))
        _ = try actions.answer(item, text: "Original answer", on: .some(day))
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(item.id).first)
        _ = try actions.editPrayerAnswer(episodeUID: episode.uid, on: day, text: "Reviewed answer", from: episode.uid)

        let hand = PrayerHand(on: day, entriesJSON: try PrayerSchema.json([Prayers.HandEntry(prayerUID: nil, title: "Original historical label")]), source: "imported")
        context.insert(hand); try context.save()
        _ = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 0, originalTitle: "Original historical label", prayerUID: item.id), from: nil)
        _ = try actions.setPersonPrayerCard(.init(personUID: aster, name: "Aster"))
        _ = try actions.addToPrayerSession(.init(on: day, personUID: aster, title: "Aster"))
        _ = try actions.setPrayerSchedule(item.id, .init(weekdays: [2, 4]), from: nil)
        _ = try actions.savePrayerView(uid: "integrated-view", .init(name: "Made-up Sunday view", definition: ["category": "personal"]), from: nil)
        _ = try actions.setPrayerSharingPermission(item.id, .init(audience: "Chosen audience", wording: "Selected words", on: day), from: nil)
        let draft = try actions.savePrayerDraft(uid: "integrated-draft", .init(kind: "request", writing: "Original unfinished words"), from: nil)
        _ = try actions.savePrayerDraft(uid: draft.targetUID, .init(kind: "request", writing: "Mac unfinished words"), from: draft.uid)
        _ = try actions.savePrayerDraft(uid: draft.targetUID, .init(kind: "request", writing: "iPad unfinished words"), from: draft.uid)
        _ = try actions.setPrayerBoundary(uid: item.id, .init(personUID: robin, statement: "Do not redistribute", on: day, kinds: ["sharing"]), from: nil)
        _ = try actions.setPrayerReminderPolicy(.init(enabled: false, hour: 10, maximum: 2), from: nil)

        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let passage = PrayerSchema.Passage(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: chapter.sha256)
        _ = try actions.attachPrayerPassage(item.id, passage, library: library)
        _ = try actions.saveSharedReading(.init(agreementUID: "integrated-agreement", personUIDs: [robin, aster], passage: passage,
            writing: "Private made-up reading questions", nextMeetingURL: "tasktracker://person/" + robin), library: library, from: nil)
        let other = try actions.addPrayer(title: "Separate made-up request", body: "Other words", uid: "integrated-redirect")
        _ = try actions.mergePrayers(sourceUID: other.uid, destinationUID: item.id,
            reviewedManifest: actions.prayerMergeManifest(other.uid), reason: "Reviewed synthetic merge")

        for (kind, uid, detail) in [
            ("prayer-person-name-prior", robin, "Earlier made-up name"),
            ("sunday-prepared", "sunday-preparation/integrated", "2026-10-18"),
            ("prayer-kept-separate", item.id, try PrayerSchema.json(PrayerDetachedSource(noteUID: "synthetic-note", sourceWords: "Prayer: Synthetic source words")))
        ] {
            context.insert(HistoryEvent(kind: kind, itemUID: uid, detail: detail, device: "Synthetic device"))
        }
        try context.save()
        return container
    }

    private func recordRows(_ object: [String: Any], path: String = "") -> [String: [[String: Any]]] {
        var result: [String: [[String: Any]]] = [:]
        for (key, value) in object {
            let section = path.isEmpty ? key : path + "." + key
            if section == "resources" { continue }
            if let rows = value as? [[String: Any]], !rows.isEmpty { result[section] = rows }
            else if let nested = value as? [String: Any] { result.merge(recordRows(nested, path: section)) { a, _ in a } }
        }
        return result
    }

    private func identities(_ rows: [String: [[String: Any]]]) throws -> Set<String> {
        var ids = Set<String>()
        for (section, records) in rows {
            for record in records { ids.insert(section + "/" + (try XCTUnwrap(record["id"] as? String))) }
        }
        return ids
    }

    func testFullIntegratedExportAddsEveryLaneSectionToFreshStoreWithoutMutation() throws {
        let source = try populated(), bytes = try StudyExport.data(source.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let rows = recordRows(archive)
        let versionSections: Set<String> = [
            "PrayerMetadataVersion", "PrayerAnswerEpisode", "PrayerAnswerRevision", "PrayerStateChange", "PrayerEventChange",
            "PrayerUpdateAmendment", "PrayerPersonCard", "PrayerSessionAddition", "PrayerSchedule", "PrayerNamedView",
            "PrayerSharingPermission", "PrayerHandAlias", "PrayerPassageAttachment", "PrayerRequestRedirect",
            "PrayerWritingDraft", "PrayerDisclosureBoundary", "PrayerSharedReading", "PrayerReminderPolicy"
        ]
        let required = Set(versionSections.map { "prayer_study.records." + $0 }).union([
            "prayer_study.details", "prayer_study.updates", "prayer_study.events", "prayer_study.hands",
            "prayer_study.revisions", "prayer_study.import_items", "prayer_study.settings",
            "question_study.questions", "retained_study_context.events"
        ])
        XCTAssertEqual(Set(rows.keys), required, "The fixture must populate every integrated section")
        XCTAssertEqual(rows["retained_study_context.events"]?.count, 3)
        let expected = try identities(rows), target = try fresh()
        let preview = try WebImport.preview(bytes, context: target.mainContext)
        XCTAssertEqual(Set(preview.added.map(\.id)), expected)
        XCTAssertEqual(preview.added.count, expected.count)
        XCTAssertTrue(preview.skipped.isEmpty, "Unexpected skips: \(preview.skipped.map(\.id))")
        XCTAssertTrue(preview.conflicting.isEmpty, "Unexpected conflicts: \(preview.conflicting.map(\.id))")
        XCTAssertTrue(preview.canRestoreFresh)
        XCTAssertFalse(target.mainContext.hasChanges)
        func count<T: PersistentModel>(_ type: T.Type) throws -> Int {
            try target.mainContext.fetchCount(FetchDescriptor<T>())
        }
        for type in StudySchema.models {
            XCTAssertEqual(try count(type), 0, "Preview inserted a \(type) record")
        }
        let identical = try WebImport.preview(bytes, context: source.mainContext)
        XCTAssertEqual(Set(identical.skipped.map(\.id)), expected)
        XCTAssertTrue(identical.added.isEmpty); XCTAssertTrue(identical.conflicting.isEmpty)
        XCTAssertFalse(identical.canRestoreFresh)
        XCTAssertFalse(source.mainContext.hasChanges)
    }

    func testEveryIntegratedSectionDistinguishesChangedRecordsFromIdenticalRecords() throws {
        let source = try populated(), original = try StudyExport.build(source.mainContext)
        let originalRows = recordRows(original), expected = try identities(originalRows)
        var changedIDs = Set<String>()
        func changing(_ object: [String: Any], path: String = "") throws -> [String: Any] {
            var result = object
            for (key, value) in object {
                let section = path.isEmpty ? key : path + "." + key
                if var rows = originalRows[section] {
                    XCTAssertNotNil(WebImport.date(rows[0]["created_at"]), section)
                    rows[0]["created_at"] = "2001-01-01T00:00:00.000Z"
                    changedIDs.insert(section + "/" + (try XCTUnwrap(rows[0]["id"] as? String)))
                    result[key] = rows
                } else if let nested = value as? [String: Any] { result[key] = try changing(nested, path: section) }
            }
            return result
        }
        let bytes = try JSONSerialization.data(withJSONObject: changing(original))
        let preview = try WebImport.preview(bytes, context: source.mainContext)
        XCTAssertEqual(changedIDs.count, originalRows.count)
        XCTAssertEqual(Set(preview.conflicting.map(\.id)), changedIDs)
        XCTAssertEqual(Set(preview.skipped.map(\.id)), expected.subtracting(changedIDs))
        XCTAssertTrue(preview.added.isEmpty)
        XCTAssertFalse(preview.canRestoreFresh)
        XCTAssertFalse(source.mainContext.hasChanges)
        let after = try StudyExport.build(source.mainContext)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: recordRows(after), options: [.sortedKeys]),
                       try JSONSerialization.data(withJSONObject: originalRows, options: [.sortedKeys]))
    }

    func testResourceManifestIsNotASeedButSavedSingletonSettingsStillCount() throws {
        let source = try fresh(), target = try fresh()
        let empty = try WebImport.preview(StudyExport.data(source.mainContext), context: target.mainContext)
        XCTAssertTrue(empty.added.isEmpty); XCTAssertTrue(empty.skipped.isEmpty); XCTAssertTrue(empty.conflicting.isEmpty)
        XCTAssertTrue(empty.canRestoreFresh)
        XCTAssertFalse(source.mainContext.hasChanges); XCTAssertFalse(target.mainContext.hasChanges)

        let actions = StudyActions(context: target.mainContext)
        _ = try actions.setPrayerSettings(timeZoneID: "UTC")
        let bytes = try StudyExport.data(target.mainContext)
        let same = try WebImport.preview(bytes, context: target.mainContext)
        XCTAssertEqual(same.skipped.map(\.section), ["prayer_study.settings"])
        XCTAssertTrue(same.added.isEmpty); XCTAssertTrue(same.conflicting.isEmpty)
        XCTAssertFalse(same.canRestoreFresh)
        let absent = try WebImport.preview(bytes, context: source.mainContext)
        XCTAssertEqual(absent.added.map(\.section), ["prayer_study.settings"])
        XCTAssertTrue(absent.skipped.isEmpty); XCTAssertTrue(absent.conflicting.isEmpty)
        XCTAssertTrue(absent.canRestoreFresh)
        _ = try actions.setPrayerSettings(timeZoneID: "UTC", quota: 3)
        let different = try WebImport.preview(bytes, context: target.mainContext)
        XCTAssertEqual(different.conflicting.map(\.section), ["prayer_study.settings"])
        XCTAssertTrue(different.added.isEmpty); XCTAssertTrue(different.skipped.isEmpty)
        XCTAssertFalse(different.canRestoreFresh)
        XCTAssertFalse(source.mainContext.hasChanges); XCTAssertFalse(target.mainContext.hasChanges)
    }
}
