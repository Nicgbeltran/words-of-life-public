import SwiftData
import XCTest

@MainActor final class PrayerReviewFixTests: XCTestCase {
    let robin = "aaaaaaaa-0000-4000-8000-000000000001"
    let aster = "bbbbbbbb-0000-4000-8000-000000000002"
    let instant = Date(timeIntervalSince1970: 1_792_000_000)
    enum Failure: Error { case injected }

    func fresh() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    func assertEmpty(_ context: ModelContext, file: StaticString = #filePath, line: UInt = #line) throws {
        func count<T: PersistentModel>(_ type: T.Type) throws -> Int { try context.fetchCount(FetchDescriptor<T>()) }
        for type in StudySchema.models { XCTAssertEqual(try count(type), 0, "Rejected restore retained \(type)", file: file, line: line) }
        XCTAssertFalse(context.hasChanges, file: file, line: line)
        try context.save()
        for type in StudySchema.models { XCTAssertEqual(try count(type), 0, file: file, line: line) }
    }
    func archiveWithCompoundRows() throws -> [String: Any] {
        let container = try fresh(), context = container.mainContext
        let study = TopicStudy(uid: "synthetic-topic", title: "A made-up topic", query: "synthetic")
        study.itemsJSON = TopicStudies.encode([StudyItem(kind: "topic", locator: ["key": "synthetic-key"], snapshot: ["label": "Retain these words"], addedAt: "2026-10-13T12:00:00Z")])
        context.insert(study)
        context.insert(ReadingPlace(uid: "book:synthetic", key: "section-one", number: 2, paragraph: 3, title: "A made-up reading place"))
        try context.save()
        return try StudyExport.build(context)
    }
    func testVerifiedRestoreIndexesAndRetainsTopicItemsAndReadingPlaces() throws {
        var archive = try archiveWithCompoundRows()
        var items = try XCTUnwrap(archive["topic_study_items"] as? [[String: Any]])
        items[0]["locator"] = "{  \"key\" : \"synthetic-key\" }"
        archive["topic_study_items"] = items
        let data = try JSONSerialization.data(withJSONObject: archive), target = try fresh()
        let preview = try WebImport.preview(data, context: target.mainContext)
        XCTAssertEqual(preview.added.filter { $0.section == "topic_studies" }.map(\.uid), ["synthetic-topic"])
        XCTAssertEqual(preview.added.filter { $0.section == "book_study.places" }.map(\.uid), ["book:synthetic"])
        let item = try XCTUnwrap(preview.added.first { $0.section == "topic_study_items" })
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(item.uid.utf8)) as? [String], ["synthetic-topic", "0"])
        _ = try WebImport.run(data, context: target.mainContext, mode: .verifiedFreshRestore)
        let studies = try target.mainContext.fetch(FetchDescriptor<TopicStudy>())
        XCTAssertEqual(TopicStudies.items(try XCTUnwrap(studies.first)).first?.text("label"), "Retain these words")
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<ReadingPlace>()).first?.paragraph, 3)
    }
    func testVerifiedRestoreRejectsMalformedMissingOrChangedRowsAndRollsBack() throws {
        let original = try archiveWithCompoundRows()
        for defect in ["locator", "empty-locator", "snapshot", "position", "fractional-position", "boolean-position", "missing-position", "missing-id", "missing-book", "bad-place", "bad-list", "bad-object", "duplicate", "duplicate-id", "duplicate-book", "unknown-section", "unknown-version"] {
            var archive = original
            var items = try XCTUnwrap(archive["topic_study_items"] as? [[String: Any]])
            var books = try XCTUnwrap(archive["book_study"] as? [String: Any])
            var places = try XCTUnwrap(books["places"] as? [[String: Any]])
            switch defect {
            case "locator": items[0]["locator"] = "unreadable JSON"
            case "empty-locator": items[0]["locator"] = "{}"
            case "snapshot": items[0]["snapshot"] = "unreadable JSON"
            case "position": items[0]["position"] = 4 // importer compresses positions; identity alone must not pass
            case "fractional-position": items[0]["position"] = 0.5
            case "boolean-position": items[0]["position"] = true
            case "missing-position": items[0].removeValue(forKey: "position")
            case "missing-id":
                var studies = try XCTUnwrap(archive["topic_studies"] as? [[String: Any]])
                studies[0].removeValue(forKey: "id"); archive["topic_studies"] = studies
            case "missing-book": places[0].removeValue(forKey: "book")
            case "bad-place": places[0]["key"] = 42
            case "duplicate": items.append(items[0])
            case "duplicate-id":
                var studies = try XCTUnwrap(archive["topic_studies"] as? [[String: Any]])
                studies.append(studies[0]); archive["topic_studies"] = studies
            case "duplicate-book": places.append(places[0])
            default: break
            }
            archive["topic_study_items"] = items; books["places"] = places; archive["book_study"] = books
            if defect == "bad-list" { archive["tags"] = [42] }
            if defect == "bad-object" { archive["study_setups"] = "unreadable" }
            if defect == "unknown-section" { archive["future_writing"] = [["id": "unknown", "text": "Do not drop this"]] }
            if defect == "unknown-version" { archive["study_setups"] = ["version": 9, "pen_sets": [], "arrangements": []] }
            let target = try fresh(), data = try JSONSerialization.data(withJSONObject: archive)
            XCTAssertThrowsError(try WebImport.run(data, context: target.mainContext, mode: .verifiedFreshRestore), defect)
            try assertEmpty(target.mainContext)
        }
    }
    func testImportPreviewKeepsCompoundFilingsDistinctAndOpaqueIDsVerbatim() throws {
        let target = try fresh(), context = target.mainContext
        let opaqueUID = "[\"synthetic/opaque\"]"
        let archive: [String: Any] = [
            "schema_version": 8,
            "notes": [["id": opaqueUID]],
            "prayer_study": ["details": [["id": opaqueUID]]],
            "notebook_items": [
                ["item_type": "note", "item_id": "synthetic/a", "notebook_id": "b"],
                ["item_type": "note", "item_id": "synthetic", "notebook_id": "a/b"]
            ],
            "tag_items": [
                ["item_type": "note", "item_id": "synthetic/a", "tag_id": "b"],
                ["item_type": "note", "item_id": "synthetic", "tag_id": "a/b"]
            ],
            "review_items": [
                ["item_type": "note", "item_id": "synthetic/a"],
                ["item_type": "highlight", "item_id": "synthetic/a"]
            ]
        ]
        let preview = try WebImport.preview(JSONSerialization.data(withJSONObject: archive), context: context)
        XCTAssertEqual(preview.added.count, 8)
        XCTAssertEqual(Set(preview.added.map(\.id)).count, 8)
        for section in ["notes", "prayer_study.details"] {
            let row = try XCTUnwrap(preview.added.first { $0.section == section })
            XCTAssertEqual(row.uid, opaqueUID)
            XCTAssertEqual(row.id, section + "/" + opaqueUID)
        }
        for section in ["notebook_items", "tag_items", "review_items"] {
            let rows = preview.added.filter { $0.section == section }
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(Set(rows.map(\.uid)).count, 2)
        }
        XCTAssertTrue(preview.skipped.isEmpty); XCTAssertTrue(preview.conflicting.isEmpty)
        XCTAssertTrue(preview.canRestoreFresh)
        try assertEmpty(context)
    }

    func testVerifiedRestoreIncludesRetainedSourceNamesAndPreparationAndRejectsMalformedContext() throws {
        let source = try fresh()
        for (kind, item, detail) in [
            ("prayer-person-name-prior", robin, "Earlier synthetic name"),
            ("sunday-prepared", "sunday-preparation/synthetic", "2026-10-18"),
            ("prayer-kept-separate", "synthetic-request", try PrayerSchema.json(PrayerDetachedSource(noteUID: "synthetic-note", sourceWords: "Prayer: Made-up source")))
        ] {
            source.mainContext.insert(HistoryEvent(kind: kind, itemUID: item, detail: detail, device: "Synthetic device"))
        }
        try source.mainContext.save()
        let bytes = try StudyExport.data(source.mainContext), target = try fresh()
        let preview = try WebImport.preview(bytes, context: target.mainContext)
        XCTAssertEqual(preview.added.filter { $0.section == "retained_study_context.events" }.count, 3)
        XCTAssertTrue(preview.canRestoreFresh)
        let report = try WebImport.run(bytes, context: target.mainContext, mode: .verifiedFreshRestore)
        XCTAssertEqual(report.retainedContext, 3)
        try WebImport.verifyRestored(bytes, context: target.mainContext)
        XCTAssertEqual(try WebImport.preview(bytes, context: target.mainContext).skipped.filter { $0.section == "retained_study_context.events" }.count, 3)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for defect in ["version", "list", "duplicate", "writing"] {
            var archive = original
            var section = try XCTUnwrap(archive["retained_study_context"] as? [String: Any])
            var rows = try XCTUnwrap(section["events"] as? [[String: Any]])
            switch defect {
            case "version": section["version"] = 2
            case "list": section["events"] = "unreadable"
            case "duplicate": rows.append(rows[0]); section["events"] = rows
            default:
                let index = try XCTUnwrap(rows.firstIndex { $0["kind"] as? String == "prayer-kept-separate" })
                rows[index]["detail"] = "unreadable source context"; section["events"] = rows
            }
            archive["retained_study_context"] = section
            let rejected = try fresh()
            XCTAssertThrowsError(try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: rejected.mainContext, mode: .verifiedFreshRestore), defect)
            try assertEmpty(rejected.mainContext)
        }
    }
    func testAtomicEditsCompareAuthoritativeTuplesAndRepairMirrors() throws {
        let container = try fresh(), context = container.mainContext, actions = StudyActions(context: context)
        var input = Prayers.Request(title: "Synthetic association", body: "Made-up words")
        input.subjectKind = "person"; input.personUID = robin; input.personName = "Robin"
        input.requestedByUID = robin; input.requestedByName = "Robin"
        input.prayOnKind = "weekday"; input.prayOnValue = "monday"
        let flag = try actions.addPrayer(input, at: instant.addingTimeInterval(-60))
        let uid = flag.uid
        var row = try XCTUnwrap(actions.fetch(PrayerDetails.self).first)
        let oldAssociation = row.associationJSON, oldSchedule = row.scheduleJSON, oldRequester = row.requesterJSON
        row.personUID = aster; row.personName = "Aster"
        row.requestedByUID = aster; row.requestedByName = "Aster"
        row.prayOnKind = "date"; row.prayOnValue = "2026-10-13"
        try context.save()
        var wanted = Prayers.request(for: try XCTUnwrap(actions.prayer(flag.uid)))
        wanted.personUID = aster; wanted.personName = "Aster"
        wanted.requestedByUID = aster; wanted.requestedByName = "Aster"
        wanted.prayOnKind = "date"; wanted.prayOnValue = "2026-10-13"
        let base = try XCTUnwrap(actions.prayerHeads(flag.uid).first)
        let metadataCount = try actions.prayerVersions(PrayerMetadataVersion.self, targetUID: uid).count
        let historyCount = actions.fetch(HistoryEvent.self).count
        let failing = StudyActions(context: context, prayerSave: { _ in throw Failure.injected })
        XCTAssertThrowsError(try failing.editPrayerDetails(flag, wanted, from: base, at: instant))
        XCTAssertFalse(context.hasChanges)
        // Rollback invalidates registered models. Read again instead of inspecting the
        // held pre-rollback reference, which can still expose its attempted values.
        row = try XCTUnwrap(actions.fetch(PrayerDetails.self, #Predicate { $0.uid == uid }).first)
        XCTAssertEqual(row.associationJSON, oldAssociation); XCTAssertEqual(row.scheduleJSON, oldSchedule); XCTAssertEqual(row.requesterJSON, oldRequester)
        XCTAssertEqual(row.personUID, aster); XCTAssertEqual(row.prayOnKind, "date"); XCTAssertEqual(row.requestedByUID, aster)
        XCTAssertEqual(try actions.prayerVersions(PrayerMetadataVersion.self, targetUID: uid).count, metadataCount)
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, historyCount)
        context.insert(Notebook(name: "Unrelated synthetic save after rollback"))
        try context.save()
        let persistedContext = ModelContext(container)
        let persisted = try XCTUnwrap(persistedContext.fetch(FetchDescriptor<PrayerDetails>(predicate: #Predicate { $0.uid == uid })).first)
        XCTAssertEqual(persisted.associationJSON, oldAssociation); XCTAssertEqual(persisted.scheduleJSON, oldSchedule); XCTAssertEqual(persisted.requesterJSON, oldRequester)
        XCTAssertEqual(try persistedContext.fetchCount(FetchDescriptor<PrayerMetadataVersion>()), metadataCount)
        XCTAssertEqual(try persistedContext.fetchCount(FetchDescriptor<HistoryEvent>()), historyCount)
        try actions.editPrayerDetails(flag, wanted, from: base, at: instant)
        let saved = try XCTUnwrap(actions.prayerDetails(flag.uid))
        XCTAssertEqual(saved.personUID, aster); XCTAssertEqual(saved.personName, "Aster")
        XCTAssertEqual(saved.requestedByUID, aster); XCTAssertEqual(saved.requestedByName, "Aster")
        XCTAssertEqual(saved.prayOnKind, "date"); XCTAssertEqual(saved.prayOnValue, "2026-10-13")
        XCTAssertEqual(try PrayerSchema.decode(Prayers.AssociationValue.self, row.associationJSON).clock, instant.timeIntervalSince1970)
        XCTAssertEqual(try PrayerSchema.decode(Prayers.ScheduleValue.self, row.scheduleJSON).clock, instant.timeIntervalSince1970)
        XCTAssertEqual(try PrayerSchema.decode(Prayers.RequesterValue.self, row.requesterJSON).clock, instant.timeIntervalSince1970)
        XCTAssertFalse(try actions.prayerVersions(PrayerMetadataVersion.self, targetUID: flag.uid).isEmpty)
        let atomic = (row.associationJSON, row.scheduleJSON, row.requesterJSON)
        row.personUID = robin; row.personName = "Robin"; row.prayOnKind = "weekday"; row.prayOnValue = "monday"
        row.requestedByUID = robin; row.requestedByName = "Robin"; try context.save()
        try actions.editPrayerDetails(flag, wanted, from: base, at: instant.addingTimeInterval(30))
        XCTAssertEqual(row.personUID, aster); XCTAssertEqual(row.prayOnKind, "date"); XCTAssertEqual(row.requestedByUID, aster)
        XCTAssertEqual(row.associationJSON, atomic.0); XCTAssertEqual(row.scheduleJSON, atomic.1); XCTAssertEqual(row.requesterJSON, atomic.2)
    }
    func redirectRow(_ uid: String, to destination: String) throws -> [String: Any] {
        ["id": "redirect-" + uid, "target_uid": uid, "base_uid": NSNull(), "merge_uids_json": "[]",
         "payload_json": try PrayerSchema.json(PrayerSchema.Redirect(destinationUID: destination, manifest: ["revisions": []], reason: "Synthetic reviewed merge")),
         "rank": 0, "created_at": StudyExport.iso(instant), "updated_at": StudyExport.iso(instant), "removed_at": NSNull()]
    }
    func testRestoreRejectsIncomingAndCombinedRedirectCyclesWithoutMutation() throws {
        let source = try fresh(), actions = StudyActions(context: source.mainContext)
        for uid in ["a", "b", "c"] { _ = try actions.addPrayer(title: "Synthetic \(uid)", body: "Made-up words", uid: uid) }
        for chain in [[("a", "b"), ("b", "a")], [("a", "b"), ("b", "c"), ("c", "a")]] {
            var archive = try StudyExport.build(source.mainContext)
            var section = try XCTUnwrap(archive["prayer_study"] as? [String: Any])
            var records = try XCTUnwrap(section["records"] as? [String: Any])
            records["PrayerRequestRedirect"] = try chain.map { try redirectRow($0.0, to: $0.1) }
            section["records"] = records; archive["prayer_study"] = section
            let target = try fresh()
            XCTAssertThrowsError(try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: target.mainContext, mode: .verifiedFreshRestore))
            try assertEmpty(target.mainContext)
        }
        var valid = try StudyExport.build(source.mainContext)
        var validSection = try XCTUnwrap(valid["prayer_study"] as? [String: Any])
        var validRecords = try XCTUnwrap(validSection["records"] as? [String: Any])
        validRecords["PrayerRequestRedirect"] = [try redirectRow("a", to: "b"), try redirectRow("b", to: "c")]
        validSection["records"] = validRecords; valid["prayer_study"] = validSection
        let restored = try fresh()
        _ = try WebImport.run(JSONSerialization.data(withJSONObject: valid), context: restored.mainContext, mode: .verifiedFreshRestore)
        XCTAssertEqual(try StudyActions(context: restored.mainContext).canonicalPrayerUID("a"), "c")
        _ = try Prayers.importRows(["records": ["PrayerRequestRedirect": [try redirectRow("a", to: "b")]]], context: source.mainContext)
        let before = try StudyExport.data(source.mainContext)
        XCTAssertThrowsError(try Prayers.importRows(["records": ["PrayerRequestRedirect": [try redirectRow("b", to: "a")]]], context: source.mainContext))
        XCTAssertEqual(try actions.prayerVersions(PrayerRequestRedirect.self).count, 1)
        XCTAssertEqual(try actions.canonicalPrayerUID("a"), "b")
        try source.mainContext.save()
        var after = try StudyExport.build(source.mainContext), expected = try XCTUnwrap(JSONSerialization.jsonObject(with: before) as? [String: Any])
        after.removeValue(forKey: "exported_at"); expected.removeValue(forKey: "exported_at")
        XCTAssertEqual(TopicStudies.json(after), TopicStudies.json(expected))
        var removed = try redirectRow("a", to: "b")
        removed["id"] = "redirect-a-removed"; removed["base_uid"] = "redirect-a"
        removed["payload_json"] = try PrayerSchema.json(PrayerSchema.Redirect(destinationUID: "b", manifest: ["revisions": []], reason: "Reviewed removal", removed: true))
        _ = try Prayers.importRows(["records": ["PrayerRequestRedirect": [removed, try redirectRow("b", to: "a")]]], context: source.mainContext)
        XCTAssertEqual(try actions.canonicalPrayerUID("b"), "a", "A superseded redirect must not form an active cycle")
        XCTAssertEqual(try actions.prayerVersions(PrayerRequestRedirect.self).count, 3, "Original history is retained")
    }
    func testSharingRefusesUnreadableOrMissingAssociationPrerequisites() throws {
        let container = try fresh(), context = container.mainContext, actions = StudyActions(context: context)
        var input = Prayers.Request(title: "Synthetic sharing", body: "Private made-up words")
        input.subjectKind = "person"; input.personUID = robin; input.personName = "Robin"
        let flag = try actions.addPrayer(input)
        _ = try actions.setPrayerSharingPermission(flag.uid, .init(audience: "Chosen audience", wording: "Selected words", on: "2026-10-13"), from: nil)
        XCTAssertTrue(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        var reads = 0
        let failing = StudyActions(context: context, prayerFetchCheck: { reads += 1; if reads == 3 { throw Failure.injected } })
        XCTAssertThrowsError(try failing.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        _ = try actions.setPrayerBoundary(uid: "person-boundary", .init(personUID: robin.uppercased(), statement: "Do not redistribute", on: "2026-10-13", kinds: ["sharing"]), from: nil)
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        let row = try XCTUnwrap(actions.fetch(PrayerDetails.self).first)
        row.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: 100, subjectKind: "person", personUID: "not-a-uuid", personName: "Robin"))
        try context.save()
        XCTAssertThrowsError(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        context.delete(row); try context.save()
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
    }
    func testSharingAllowsMatchingCopiesAndRefusesConflictingAtomicRecipients() throws {
        let container = try fresh(), context = container.mainContext, actions = StudyActions(context: context)
        var input = Prayers.Request(title: "Synthetic recipient copies", body: "Private made-up words")
        input.subjectKind = "person"; input.personUID = robin; input.personName = "Robin"
        let flag = try actions.addPrayer(input, at: instant)
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"), "Requests start private")
        _ = try actions.setPrayerSharingPermission(flag.uid, .init(audience: "Chosen audience", wording: "Selected words", on: "2026-10-13"), from: nil)
        let duplicate = PrayerDetails(uid: flag.uid)
        actions.applyPrayer(input, to: duplicate, at: instant.addingTimeInterval(1))
        context.insert(duplicate); try context.save()
        XCTAssertEqual(try XCTUnwrap(actions.prayerDetails(flag.uid)).associationConflicts.count, 1)
        XCTAssertTrue(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"), "Identical atomic recipients do not conflict")
        // Compatibility mirrors may disagree without changing the atomic recipient.
        duplicate.personUID = aster; duplicate.personName = "Aster"; try context.save()
        XCTAssertTrue(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        duplicate.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: instant.timeIntervalSince1970 + 2, subjectKind: "person", personUID: aster, personName: "Aster"))
        try context.save()
        XCTAssertEqual(try XCTUnwrap(actions.prayerDetails(flag.uid)).associationConflicts.count, 2)
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"), "A newer tuple cannot silently authorize sharing while another recipient survives")
    }
    func testSharingPermissionStillChecksAudienceDatesRevocationAndRemoval() throws {
        let container = try fresh(), context = container.mainContext, actions = StudyActions(context: context)
        let flag = try actions.addPrayer(title: "Synthetic topic sharing", body: "Private made-up words")
        let permission = try actions.setPrayerSharingPermission(flag.uid, .init(audience: "Chosen audience", wording: "Selected words", on: "2026-10-13", expiresOn: "2026-10-15"), from: nil)
        XCTAssertTrue(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        XCTAssertTrue(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-15"))
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Another audience", on: "2026-10-13"))
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-12"))
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-16"))
        permission.removedAt = instant; try context.save()
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
        permission.removedAt = nil; try context.save()
        _ = try actions.setPrayerSharingPermission(flag.uid, .init(audience: "Chosen audience", wording: "Selected words", on: "2026-10-13", revoked: true), from: permission.uid)
        XCTAssertFalse(try actions.maySharePrayer(flag.uid, audience: "Chosen audience", on: "2026-10-13"))
    }
    func testPersonOnlyHandRowOffersCorrectionAndRestorationWithoutARequest() throws {
        let container = try fresh(), actions = StudyActions(context: container.mainContext)
        _ = try actions.setPrayerSettings(timeZoneID: "UTC")
        _ = try actions.setPersonPrayerCard(.init(personUID: robin, name: "Robin", dailyEnabled: true))
        let saved = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.prayed(personUID: robin, on: saved.on)
        let live = try XCTUnwrap(actions.prayerHand(on: saved.on)?.rows.first)
        XCTAssertNil(live.item); XCTAssertTrue(live.canCorrectPrayedDay); XCTAssertFalse(live.canRestorePrayedRecord)
        let event = try XCTUnwrap(live.recordedEvent)
        try actions.correctPrayerEvent(event, to: "2026-10-15")
        let cancelled = try XCTUnwrap(actions.prayerHand(on: saved.on)?.rows.first)
        XCTAssertNil(cancelled.item); XCTAssertFalse(cancelled.canCorrectPrayedDay); XCTAssertTrue(cancelled.canRestorePrayedRecord)
        try actions.removePrayerEvent(try XCTUnwrap(cancelled.recordedEvent), restore: true)
        XCTAssertTrue(try XCTUnwrap(actions.prayerHand(on: saved.on)?.rows.first).canCorrectPrayedDay)
        XCTAssertEqual(Set(try actions.personPrayerHistory(robin).map(\.on)), Set([saved.on, "2026-10-15"]))
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
    }
    func testSavedZoneLabelSurvivesSettingsChangesAndKeepsLegacyUnknownExplicit() throws {
        let container = try fresh(), actions = StudyActions(context: container.mainContext)
        _ = try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles")
        let saved = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.setPrayerSettings(timeZoneID: "Asia/Tokyo")
        XCTAssertEqual(try XCTUnwrap(actions.prayerHand(on: saved.on)).savedTimeZoneLabel, "America/Los_Angeles")
        let old = PrayerHand(on: "2026-10-01")
        container.mainContext.insert(old); try container.mainContext.save()
        XCTAssertEqual(try XCTUnwrap(actions.prayerHand(on: old.on)).savedTimeZoneLabel, "Time zone not recorded")
    }
}
