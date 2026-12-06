import SwiftData
import XCTest

@MainActor final class WXPrayerSystemTests: XCTestCase {
    func testRepeatedCaptureRoutesKeepActiveIdentityAndQueueUntilExplicitCompletion() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let name = "WX-capture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: defaults, keepsArchive: false)
        let first = PrayerCaptureDraft(text: "Synthetic selected words")
        let second = PrayerCaptureDraft(text: "Other selection", updating: true)
        model.beginPrayerCapture(first)
        model.beginPrayerCapture(second)
        model.beginPrayerCapture(second) // Inbox/foreground re-delivery is idempotent.
        XCTAssertTrue(model.openSystemURL(PrayerSystemRoute.add.url))
        XCTAssertEqual(model.prayerCapture, first)
        XCTAssertEqual(model.pendingPrayerCaptures.count, 2)
        model.finishPrayerCapture(second.id)
        XCTAssertEqual(model.prayerCapture, first, "An old completion must not dismiss the current sheet")
        model.resumePrayerCaptureQueue()
        XCTAssertEqual(model.prayerCapture, first, "Only Save/confirmed Discard permits advancement")
        model.finishPrayerCapture(first.id)
        XCTAssertNil(model.prayerCapture)
        model.resumePrayerCaptureQueue()
        XCTAssertEqual(model.prayerCapture, second)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PrayerDetails>()), 0)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PrayerEvent>()), 0)
    }

    func testShareContentTextAndDualRepresentationsAreCollectedIndependentlyWithoutDuplicates() throws {
        var selection = SharedPrayerSelection()
        // NSExtensionItem.attributedContentText is collected even with no attachments.
        selection.addText(NSAttributedString(string: "Selected synthetic words").string)
        XCTAssertEqual(try selection.intake().text, "Selected synthetic words")
        selection.addTextItem("Selected synthetic words" as NSString)
        selection.addURLItem(try XCTUnwrap(NSURL(string: "https://example.org/selected")))
        selection.addTextItem(Data("Other selected words".utf8) as NSData)
        selection.addURLItem(try XCTUnwrap(NSURL(string: "https://example.org/selected")))
        selection.addURLItem(try XCTUnwrap(NSURL(string: "https://example.org/other")))
        selection.addURLItem(try XCTUnwrap(NSURL(string: "file:///private/not-selected")))
        XCTAssertEqual(selection.words, ["Selected synthetic words", "Other selected words"])
        XCTAssertEqual(selection.sources.count, 2)
        let intake = try selection.intake()
        XCTAssertEqual(intake.sourceURL?.absoluteString, "https://example.org/selected")
        XCTAssertTrue(intake.text.contains("Other selected words"))
        XCTAssertTrue(intake.text.contains("https://example.org/other"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "wx-payload-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try intake.write(in: folder)
        let received = try XCTUnwrap(PrayerShareInbox.pending(in: folder).first)
        XCTAssertEqual(received.text, intake.text); XCTAssertEqual(received.sourceURL, intake.sourceURL)
    }

    func testInvalidURLRepresentationDoesNotEraseSelectedTextAndEmptyPayloadIsRejected() throws {
        var selection = SharedPrayerSelection()
        XCTAssertThrowsError(try selection.intake())
        selection.addText("Made-up selected text")
        selection.addURLItem(try XCTUnwrap(NSURL(string: "https://user:password@example.org/")))
        XCTAssertNil(try selection.intake().sourceURL)
        XCTAssertEqual(try selection.intake().text, "Made-up selected text")
    }

    func testColdLiveActivityReturnRestoresSessionAndOptOutDoesNotRestoreOrphans() {
        let started = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(PrayerSessionRecovery.started(current: nil, activities: [started], enabled: true), started)
        XCTAssertNil(PrayerSessionRecovery.started(current: nil, activities: [started], enabled: false))
        XCTAssertNil(PrayerSessionRecovery.started(current: nil, activities: [], enabled: true))
        XCTAssertEqual(PrayerSessionRecovery.started(current: started, activities: [], enabled: false), started, "The in-app session also works without ActivityKit")
    }

    func testUniversalLinksTrustOnlyConfiguredHostAndGenericRoutes() throws {
        let host = "links.example.org"
        for route in [PrayerSystemRoute.open, .add, .update] {
            let url = try XCTUnwrap(PrayerUniversalLink.url(for: route, host: host))
            XCTAssertEqual(PrayerUniversalLink.parse(url, host: host), route)
            XCTAssertNil(PrayerUniversalLink.parse(url, host: nil))
        }
        for text in ["http://links.example.org/prayer/add", "https://other.example.org/prayer/add",
                     "https://links.example.org/prayer/add?save=true", "https://links.example.org/prayer/add#words",
                     "https://user@links.example.org/prayer/add", "https://links.example.org:443/prayer/add",
                     "https://links.example.org/prayer/review-prayed", "https://links.example.org/prayer/%61dd"] {
            XCTAssertNil(PrayerUniversalLink.parse(try XCTUnwrap(URL(string: text)), host: host), text)
        }
        XCTAssertNil(PrayerUniversalLink.url(for: .session, host: host))
        for value in ["", "https://example.org", "example..org", "*.example.org", "-links.example.org", "links.example.org/"] {
            XCTAssertNil(PrayerUniversalLink.host(value))
        }
    }
    func testEveryGenericExternalRouteContainsNoPrivatePayloadAndRecordsNothing() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let defaults = UserDefaults(suiteName: "WX-route-" + UUID().uuidString)!
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: defaults, keepsArchive: false)
        for route in PrayerSystemRoute.allCases {
            XCTAssertEqual(PrayerSystemRoute.parse(route.url), route)
            XCTAssertNil(URLComponents(url: route.url, resolvingAgainstBaseURL: false)?.query)
            XCTAssertTrue(model.openSystemURL(route.url))
        }
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PrayerEvent>()), 0)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PrayerDetails>()), 0)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PrayerHand>()), 0)
        for url in ["wordsoflife://prayer/add?save=true", "wordsoflife://prayer/add#words", "wordsoflife://user@prayer/add", "wordsoflife://prayer:443/open", "wordsoflife://prayer/prayed", "https://prayer/open"] {
            XCTAssertNil(PrayerSystemRoute.parse(try XCTUnwrap(URL(string: url))))
        }
    }

    func testShareIntakeKeepsSelectedWordsAndSourceForReviewRejectsUnsafeInputAndDeletesOnlyNamedDraft() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wx-share-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let draft = try PrayerCaptureDraft.reviewedInput(text: "Synthetic selected words", source: URL(string: "https://example.org/source"))
        let second = try PrayerCaptureDraft.reviewedInput(text: "Another draft", source: nil)
        try PrayerShareInbox.receive(draft, in: folder); try PrayerShareInbox.receive(second, in: folder)
        XCTAssertEqual(Set(try PrayerShareInbox.pending(in: folder).map(\.id)), [draft.id, second.id])
        XCTAssertEqual(try PrayerShareInbox.pending(in: folder).first { $0.id == draft.id }, draft)
        try PrayerShareInbox.remove(draft.id, in: folder)
        XCTAssertEqual(try PrayerShareInbox.pending(in: folder), [second])
        for url in ["file:///tmp/source", "javascript:alert(1)", "https://user:password@example.org/"] {
            XCTAssertThrowsError(try PrayerCaptureDraft.reviewedInput(text: "Words", source: URL(string: url)))
        }
        XCTAssertThrowsError(try PrayerCaptureDraft.reviewedInput(text: String(repeating: "x", count: 100_001), source: nil))
        let invalid = folder.appending(path: UUID().uuidString + ".json")
        try Data("broken JSON".utf8).write(to: invalid)
        XCTAssertThrowsError(try PrayerShareInbox.pending(in: folder))
        XCTAssertTrue(FileManager.default.fileExists(atPath: invalid.path), "Unreadable drafts must survive")
    }

    func testSpotlightIndexesOnlyChosenNamesAndGenericNavigationWithRemovalPlan() throws {
        let uid = "00000000-0000-4000-8000-000000000001"
        let other = "00000000-0000-4000-8000-000000000002"
        let people = [Prayers.Person(uid: uid, name: "Robin", requestTitle: "PRIVATE REQUEST"), Prayers.Person(uid: other, name: "Aster")]
        XCTAssertTrue(PrayerSpotlightEntry.entries(generic: false, selected: [], people: people).isEmpty)
        let entries = PrayerSpotlightEntry.entries(generic: true, selected: [uid], people: people)
        XCTAssertEqual(entries.count, 2)
        XCTAssertFalse(entries.map(\.title).joined().contains("PRIVATE"))
        XCTAssertEqual(PrayerSpotlightEntry.route(identifier: entries[1].id), entries[1].url)
        XCTAssertEqual(PrayerSpotlightEntry.entries(generic: false, selected: [uid], people: [people[1]]), [], "Removed/unavailable names are removed during reconciliation")
        XCTAssertNil(PrayerSpotlightEntry.route(identifier: "prayer-person/not-an-id"))
    }

    func testExposureDefaultsOffAndFocusIsPresentationOnly() throws {
        let name = "WX-privacy-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        let settings = PrayerSystemState(defaults: defaults)
        XCTAssertFalse(settings.widgetPreview); XCTAssertFalse(settings.spotlightGeneric); XCTAssertFalse(settings.liveActivity); XCTAssertTrue(settings.spotlightPeople.isEmpty)
        settings.focusCategory = "church"; settings.focusActive = true; settings.suppressPrompts = true
        XCTAssertTrue(defaults.dictionaryRepresentation()["focusCategory"] == nil)
        let hints = Hints(defaults: nil, showing: [.toolbar])
        hints.suppressed = true; XCTAssertFalse(hints.shows(.toolbar))
        hints.suppressed = false; XCTAssertTrue(hints.shows(.toolbar), "A Focus must not mark tips permanently seen")
    }
    /// The filter's defaults are what the system reports with no Focus on: they must leave the
    /// offers to continue another device's work and the tips showing (2026-10-14: `quiet` defaulted
    /// to true, and no device showed them).
    func testAFocusFilterAtItsDefaultsChangesNothing() throws {
        let name = "WX-focus-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        let settings = PrayerSystemState(defaults: defaults)
        let filter = PrayerFocusFilter()
        settings.applyFocus(category: filter.category, quiet: filter.quiet)
        XCTAssertFalse(settings.suppressPrompts, "with no Focus on, prompts and tips show")
        XCTAssertFalse(settings.focusActive)
        XCTAssertNil(settings.focusCategory)
        settings.applyFocus(category: nil, quiet: nil)
        XCTAssertFalse(settings.suppressPrompts); XCTAssertFalse(settings.focusActive)
        let category = try XCTUnwrap(Prayers.categories.first)
        settings.applyFocus(category: category, quiet: false)
        XCTAssertTrue(settings.focusActive); XCTAssertEqual(settings.focusCategory, category); XCTAssertFalse(settings.suppressPrompts)
        settings.applyFocus(category: "all", quiet: true)
        XCTAssertTrue(settings.focusActive); XCTAssertNil(settings.focusCategory); XCTAssertTrue(settings.suppressPrompts)
        settings.applyFocus(category: "not-a-category", quiet: false)
        XCTAssertFalse(settings.focusActive, "an unknown category shows all prayers")
    }

    func testPrivateWidgetPreviewExpiresAtPrayerMidnightAndRecordingRoutesRequireReview() throws {
        let formatter = ISO8601DateFormatter()
        let instant = try XCTUnwrap(formatter.date(from: "2026-10-12T23:58:00Z"))
        let snapshot = PrayerWidgetSnapshot(enabled: true, generatedAt: instant, day: "2026-10-12", zone: "UTC",
                                            rows: [.init(id: "synthetic", title: "Made-up title", prayed: false)])
        XCTAssertTrue(snapshot.isFresh(at: instant))
        XCTAssertFalse(snapshot.isFresh(at: instant.addingTimeInterval(120)))
        XCTAssertFalse(snapshot.isFresh(at: instant.addingTimeInterval(-1)))
        XCTAssertEqual(snapshot.expiresAt, instant.addingTimeInterval(120))
        var off = snapshot; off.enabled = false; XCTAssertFalse(off.isFresh(at: instant))
        let route = PrayerRecordingRoute(requestUID: "synthetic", on: "2026-10-12")
        XCTAssertEqual(PrayerRecordingRoute.parse(route.url), route)
        XCTAssertNil(PrayerRecordingRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer/review-prayed?request=x&on=2026-02-29"))))
        XCTAssertNil(PrayerRecordingRoute.parse(try XCTUnwrap(URL(string: route.url.absoluteString + "&save=true"))))
    }

}
