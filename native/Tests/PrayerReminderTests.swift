import SwiftData
import UserNotifications
import XCTest

@MainActor final class PrayerReminderTests: XCTestCase {
    private let instant = ISO8601DateFormatter().date(from: "2026-10-13T08:00:00Z")!
    private func input() -> PrayerReminders.Input {
        var value = PrayerReminders.Input()
        value.policy = .init(enabled: true, ownerDeviceID: "synthetic-device", hour: 9, minute: 0, maximum: 3, leadDays: 0)
        value.settings.timeZoneID = "UTC"; value.settings.setupConfirmed = true; value.settings.firstDealConfirmed = true
        value.requests = (0..<8).map { i in
            .init(candidate: .init(uid: "request-\(i)", dealKey: "request-\(i)", rank: Double(i), category: "personal",
                                   priority: 1, lastPrayedOn: nil, pin: .none), title: "Synthetic request \(i)")
        }
        return value
    }
    private func plan(_ input: PrayerReminders.Input, at now: Date? = nil) -> [PrayerReminders.Digest] {
        PrayerReminders.plan(input, deviceID: "synthetic-device", now: now ?? instant)
    }
    func testDefaultSchedulerConstructionNeedsNoApplicationNotificationCenter() {
        // This target is hostless: .current() throws bundleProxyForCurrentProcess is nil.
        // Exercise the real default client, rather than the injected scheduler test client.
        let scheduler = PrayerReminderScheduler()
        XCTAssertTrue(scheduler.client is PrayerReminderNotifications)
        XCTAssertEqual(scheduler.scheduled, 0)
        XCTAssertTrue(scheduler.preview.isEmpty)
        XCTAssertNil(scheduler.problem)
    }
    func testSharedStudyPulseConstructionNeedsNoApplicationNotificationCenter() throws {
        // Every AppModel, including the scratch models in AcrossDevicesTests, creates a
        // pulse before the keepsArchive guard can stop the production reminder watcher.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "wol-reminder-pulse-\(UUID().uuidString)"))
        let pulse = StudyPulse(defaults: defaults)
        XCTAssertEqual(pulse.prayerReminders.scheduled, 0)
        XCTAssertTrue(pulse.prayerReminders.preview.isEmpty)
        XCTAssertNil(pulse.prayerReminders.problem)
    }
    func testDefaultOffOwnerAndSetupGates() {
        var value = input(); value.policy = .init()
        XCTAssertTrue(plan(value).isEmpty)
        value = input(); value.policy.ownerDeviceID = "another-device"
        XCTAssertTrue(plan(value).isEmpty)
        value = input(); value.settings.setupConfirmed = false
        XCTAssertTrue(plan(value).isEmpty)
        value = input(); value.settings.firstDealConfirmed = false
        XCTAssertTrue(plan(value).isEmpty)
        value = input(); value.settings.timeZoneID = "unavailable-zone"
        XCTAssertTrue(plan(value).isEmpty)
        for maximum in [0, 11] { value = input(); value.policy.maximum = maximum; XCTAssertTrue(plan(value).isEmpty) }
    }
    func testOneBoundedDigestPerDayStableIDsAndNoOverdueDebt() {
        let value = input(), digests = plan(value)
        XCTAssertEqual(digests.count, 30)
        XCTAssertEqual(Set(digests.map(\.delivery.id)).count, 30)
        XCTAssertTrue(digests.allSatisfy { $0.entries.count == 3 && $0.delivery.fireDate > instant })
        XCTAssertEqual(plan(value).map(\.delivery), digests.map(\.delivery))
        XCTAssertEqual(plan(value, at: instant.addingTimeInterval(7200)).first?.day, "2026-10-14")
        var changed = value; changed.policy.minute = 15
        XCTAssertEqual(plan(changed).map(\.delivery.id), digests.map(\.delivery.id))
        XCTAssertEqual(plan(changed)[0].delivery.fireDate.timeIntervalSince(digests[0].delivery.fireDate), 900)
        XCTAssertEqual(PrayerReminders.plan(value, deviceID: "synthetic-device", now: instant, days: 1000).count, 30)
    }
    func testSavedEmptyHandAndPrayerEvidenceAreRespected() {
        var value = input(); value.savedHands["2026-10-13"] = []
        XCTAssertEqual(plan(value).first?.day, "2026-10-14")
        value.savedHands["2026-10-13"] = [.init(prayerUID: "request-7", title: "Saved title"), .init(prayerUID: nil, title: "Historical label")]
        XCTAssertEqual(plan(value).first?.entries.map(\.title), ["Saved title"])
        value.prayed["2026-10-13"] = ["request-7"]
        XCTAssertEqual(plan(value).first?.day, "2026-10-14")
        value.requests[7].dailyEnabled = false; value.prayed = [:]
        value.additions["2026-10-13"] = [.init(prayerUID: "request-7", title: "Explicit addition")]
        XCTAssertEqual(plan(value).first?.entries.count, 1, "Saved/manual selections are deduplicated, including unenrolled requests")
    }
    func testAdvanceDatesShareTheDailyDigestAndAreNotCarriedForward() {
        var value = input(); value.policy.maximum = 1; value.policy.leadDays = 3
        value.requests[7].importantDays = ["2026-10-16", "2026-10-16", "2026-10-12"]
        XCTAssertEqual(plan(value).first?.entries, [.init(uid: "request-7", title: "Synthetic request 7", on: "2026-10-16", kind: .advance)])
        XCTAssertEqual(plan(value).filter { $0.day == "2026-10-13" }.count, 1)
        XCTAssertTrue(plan(value, at: instant.addingTimeInterval(86400)).allSatisfy { $0.entries.allSatisfy { $0.kind != .advance } })
    }
    func testAnniversariesRequireExactOneTimeOccurrenceAndNeverRepeatAnnually() throws {
        var value = input()
        let anniversary = PrayerReminders.Anniversary(uid: "answer/episode", title: "Made-up sensitive story", answeredOn: "2024-10-16")
        value.anniversaries = [anniversary]; value.requests = []; value.policy.leadDays = 3
        value.policy.selectedAnniversaryUIDs = [anniversary.uid]
        XCTAssertTrue(plan(value).isEmpty, "A bare legacy UID cannot authorize annual repetition")
        let occurrence = try XCTUnwrap(PrayerReminders.nextOccurrence(anniversary, from: "2026-10-13"))
        XCTAssertEqual(occurrence.on, "2026-10-16")
        XCTAssertEqual(PrayerReminders.Occurrence(uid: occurrence.uid), occurrence)
        value.policy.selectedAnniversaryUIDs = [occurrence.uid, occurrence.uid]
        XCTAssertEqual(plan(value).count, 1); XCTAssertEqual(plan(value).first?.entries.count, 1)
        let nextYear = ISO8601DateFormatter().date(from: "2027-10-13T08:00:00Z")!
        XCTAssertTrue(plan(value, at: nextYear).isEmpty)
        value.anniversaries[0].answeredOn = "2024-11-16"
        XCTAssertTrue(plan(value).isEmpty, "An amended answer date invalidates the old occurrence")
        XCTAssertNil(PrayerReminders.Occurrence(uid: "once/2026-02-30/YQ=="))
    }
    func testAnniversaryAndReopenedRequestShareOneSlotWithoutDroppingAnotherRequest() throws {
        var value = input(); value.policy.maximum = 2
        value.savedHands["2026-10-13"] = [.init(prayerUID: "request-0", title: "Saved A"), .init(prayerUID: "request-1", title: "Saved B")]
        value.requests[0].importantDays = ["2026-10-13"]
        value.anniversaries = [
            .init(uid: "episode-a", title: "Chosen answer A", answeredOn: "2024-10-13", prayerUID: "request-0"),
            .init(uid: "episode-b", title: "Another answer A", answeredOn: "2025-10-13", prayerUID: "request-0")
        ]
        value.policy.selectedAnniversaryUIDs = value.anniversaries.map { PrayerReminders.Occurrence(anniversaryUID: $0.uid, on: "2026-10-13").uid }
        let digest = try XCTUnwrap(plan(value).first)
        XCTAssertEqual(digest.entries.map { $0.prayerUID ?? $0.uid }, ["request-0", "request-1"])
        XCTAssertEqual(digest.entries.map(\.kind), [.anniversary, .prayer], "Chosen anniversary keeps priority over the dated notice and saved request")
        XCTAssertEqual(digest.entries.last?.title, "Saved B")
    }

    func testHistoryIndexRetainsStrictlyEarlierEvidenceAndIgnoresFutureDays() throws {
        var value = input(); value.requests = Array(value.requests.prefix(2)); value.settings.quota = 1
        // Deliberately unordered input. Today's evidence suppresses today's row, while future
        // evidence must not change the order of an earlier forecast.
        value.prayed = ["2026-10-20": ["request-1"], "2026-10-14": ["request-0"], "2026-10-12": ["request-1"]]
        let prepared = PrayerReminders.Prepared(value)
        XCTAssertNil(prepared.lastPrayed("request-0", before: "2026-10-14"))
        XCTAssertEqual(prepared.lastPrayed("request-1", before: "2026-10-13"), "2026-10-12")
        let digests = plan(value)
        XCTAssertEqual(digests.first?.entries.first?.uid, "request-0")
        XCTAssertNil(digests.first { $0.day == "2026-10-14" })
        XCTAssertEqual(digests.first { $0.day == "2026-10-15" }?.entries.first?.uid, "request-1")
    }

    func testPreviewCacheReusesRevisionPolicyAndDayButExpiresElapsedNotifications() throws {
        let cache = PrayerReminderPlanCache(), value = input()
        var reads = 0
        try cache.load(revision: "1") { reads += 1; return value }
        let first = cache.plan(deviceID: "synthetic-device", now: instant)
        for _ in 0..<10 {
            try cache.load(revision: "1") { XCTFail("Unrelated redraw must not read the study"); return value }
            XCTAssertEqual(cache.plan(deviceID: "synthetic-device", now: instant.addingTimeInterval(60)), first)
        }
        XCTAssertEqual(reads, 1); XCTAssertEqual(cache.loads, 1); XCTAssertEqual(cache.plans, 1)
        XCTAssertEqual(cache.plan(deviceID: "synthetic-device", now: instant.addingTimeInterval(3600)).first?.day, "2026-10-14")
        XCTAssertEqual(cache.plans, 1, "Passing today's delivery time filters the cached result")
        var draft = value.policy; draft.maximum = 2
        XCTAssertEqual(cache.plan(policy: draft, deviceID: "synthetic-device", now: instant).first?.entries.count, 2)
        XCTAssertEqual(cache.plans, 2)
        XCTAssertEqual(cache.plan(policy: value.policy, deviceID: "synthetic-device", now: instant), first)
        XCTAssertEqual(cache.plans, 2, "Returning to a previewed policy reuses its forecast")
        XCTAssertTrue(cache.plan(deviceID: "other-device", now: instant).isEmpty)
        let tomorrow = cache.plan(deviceID: "synthetic-device", now: instant.addingTimeInterval(86400))
        XCTAssertEqual(tomorrow.first?.day, "2026-10-14"); XCTAssertEqual(tomorrow.count, 30)
        var changed = value; changed.settings.timeZoneID = "Asia/Tokyo"; changed.requests = []
        try cache.load(revision: "2") { reads += 1; return changed }
        XCTAssertTrue(cache.plan(deviceID: "synthetic-device", now: instant).isEmpty)
        XCTAssertEqual(reads, 2)
    }

    func testSnapshotCacheFailureClearsPrivatePreviewAndCanRetryTheSameRevision() throws {
        enum Failure: Error { case synthetic }
        let cache = PrayerReminderPlanCache(), value = input()
        try cache.load(revision: "1") { value }
        XCTAssertFalse(cache.plan(deviceID: "synthetic-device", now: instant).isEmpty)
        XCTAssertThrowsError(try cache.load(revision: "2") { throw Failure.synthetic })
        XCTAssertTrue(cache.plan(deviceID: "synthetic-device", now: instant).isEmpty)
        try cache.load(revision: "2") { value }
        XCTAssertFalse(cache.plan(deviceID: "synthetic-device", now: instant).isEmpty)
    }

    @MainActor private final class Window {
        var opened: [String] = []
        var activations = 0
    }
    func testReminderTapRoutesToRemainingWindowAfterOriginalWindowCloses() async {
        let original = Window(), remaining = Window()
        let first = UUID(), second = UUID()
        var creations = 0
        let router = PrayerReminderWindowRouter<Window> { $0.opened.append($1) }
        router.register(id: first, target: original, activate: { original.activations += 1 }, create: { creations += 1 })
        router.register(id: second, target: remaining, activate: { remaining.activations += 1 }, create: { creations += 1 })
        router.active(first)
        router.unregister(first) // App still retains the original model, exactly as the app does.
        router.open(on: "2026-10-13")
        XCTAssertTrue(original.opened.isEmpty)
        XCTAssertEqual(remaining.opened, ["2026-10-13"]); XCTAssertEqual(remaining.activations, 1)
        XCTAssertEqual(creations, 0)
        router.unregister(second)
        router.open(on: "2026-10-14"); router.open(on: "2026-10-15")
        XCTAssertEqual(creations, 1, "Only one new scene is requested while a tap awaits registration")
        let replacement = Window()
        router.register(id: UUID(), target: replacement, activate: { replacement.activations += 1 }, create: { creations += 1 })
        let replacementDeadline = ContinuousClock.now + .seconds(2)
        while replacement.opened.isEmpty && ContinuousClock.now < replacementDeadline { try? await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(replacement.opened, ["2026-10-15"])
        XCTAssertEqual(replacement.activations, 1)
        XCTAssertTrue(original.opened.isEmpty); XCTAssertEqual(remaining.opened, ["2026-10-13"])
    }
    func testColdLaunchTapWaitsForSceneAndReleasedWindowsAreNotRetained() async {
        let router = PrayerReminderWindowRouter<Window> { $0.opened.append($1) }
        router.open(on: "2026-10-13")
        var target: Window? = Window(), creations = 0
        weak var weakTarget = target
        router.register(id: UUID(), target: target!, activate: {}, create: { creations += 1 })
        XCTAssertTrue(target!.opened.isEmpty, "Scene attachment must not mutate presentation during SwiftUI's update")
        let coldDeadline = ContinuousClock.now + .seconds(2)
        while target?.opened.isEmpty == true && ContinuousClock.now < coldDeadline { try? await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(target?.opened, ["2026-10-13"])
        target = nil
        XCTAssertNil(weakTarget)
        router.open(on: "2026-10-14")
        XCTAssertEqual(creations, 1)
        router.open(on: "not-a-day")
        XCTAssertEqual(creations, 1)
    }

    func testFebruary29DoesNotMoveToAnotherDay() {
        let a = PrayerReminders.Anniversary(uid: "leap", title: "Made-up", answeredOn: "2024-02-29")
        XCTAssertEqual(PrayerReminders.nextOccurrence(a, from: "2026-02-01")?.on, "2028-02-29")
        XCTAssertEqual(PrayerReminders.nextOccurrence(a, from: "2028-03-01")?.on, "2032-02-29")
    }
    func testSharedZoneAcrossDSTGapFoldAndTravel() throws {
        var value = input(); value.settings.timeZoneID = "America/Los_Angeles"
        value.policy.hour = 1; value.policy.minute = 30
        let beforeFold = ISO8601DateFormatter().date(from: "2026-11-01T07:00:00Z")!
        let fold = try XCTUnwrap(plan(value, at: beforeFold).first)
        XCTAssertEqual(fold.day, "2026-11-01")
        XCTAssertEqual(fold.delivery.fireDate, ISO8601DateFormatter().date(from: "2026-11-01T08:30:00Z"))
        XCTAssertEqual(plan(value, at: beforeFold.addingTimeInterval(86400)).first?.delivery.fireDate, ISO8601DateFormatter().date(from: "2026-11-02T09:30:00Z"))
        value.policy.hour = 2
        let beforeGap = ISO8601DateFormatter().date(from: "2026-03-08T08:00:00Z")!
        XCTAssertEqual(plan(value, at: beforeGap).first?.delivery.fireDate, ISO8601DateFormatter().date(from: "2026-03-08T10:00:00Z"))
        value.settings.timeZoneID = "Asia/Tokyo"
        let travelling = try XCTUnwrap(plan(value).first)
        XCTAssertEqual(travelling.delivery.timeZoneID, "Asia/Tokyo")
        XCTAssertEqual(travelling.day, "2026-10-14")
    }
    func testNotificationContainsOnlyGenericWordsAndNoSoundBadgeOrIdentity() throws {
        let digest = try XCTUnwrap(plan(input()).first)
        let request = try PrayerReminderNotifications.request(digest.delivery)
        XCTAssertEqual(request.content.title, PrayerReminders.notificationTitle)
        XCTAssertEqual(request.content.body, PrayerReminders.notificationBody)
        XCTAssertNil(request.content.sound); XCTAssertNil(request.content.badge)
        XCTAssertEqual(request.content.interruptionLevel, .passive)
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertEqual(request.content.categoryIdentifier, "")
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats); XCTAssertEqual(trigger.dateComponents.timeZone, TimeZone(identifier: "UTC"))
        XCTAssertEqual(request.identifier, PrayerReminders.prefix + "2026-10-13")
    }

    func testPolicyReadAndSaveAreOffInitiallyAndNeverDealOrRecordPrayer() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        XCTAssertFalse(try actions.prayerReminderInput().policy.enabled)
        XCTAssertTrue(try actions.prayerReminderChoices().isEmpty)
        try actions.saveReviewedPrayerReminder(.init(), observed: [])
        XCTAssertEqual(try actions.prayerReminderChoices().count, 1)
        XCTAssertTrue(actions.fetch(PrayerSettings.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
    }
    func testReviewedSaveRejectsStalePolicyAndExplicitlyResolvesConflicts() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let original = try actions.setPrayerReminderPolicy(.init(), from: nil)
        let observed = try actions.prayerReminderChoices()
        var a = PrayerSchema.Reminder(); a.hour = 10
        _ = try actions.setPrayerReminderPolicy(a, from: original.uid)
        var b = a; b.minute = 30
        _ = try actions.setPrayerReminderPolicy(b, from: original.uid)
        XCTAssertThrowsError(try actions.saveReviewedPrayerReminder(a, observed: observed))
        XCTAssertThrowsError(try actions.prayerReminderInput())
        let choices = try actions.prayerReminderChoices()
        XCTAssertEqual(choices.count, 2)
        XCTAssertThrowsError(try actions.saveReviewedPrayerReminder(a, observed: choices))
        try actions.saveReviewedPrayerReminder(a, observed: choices, resolving: true)
        XCTAssertEqual(try actions.prayerReminderChoices().count, 1)
        XCTAssertEqual(try actions.prayerReminderChoices().first?.value, a)
    }
    func testReadFailureAndSaveFailureDoNotHideErrorsOrLeaveMutations() throws {
        enum Failure: Error { case synthetic }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let failingRead = StudyActions(context: container.mainContext, prayerFetchCheck: { throw Failure.synthetic })
        XCTAssertThrowsError(try failingRead.prayerReminderInput())
        let failingSave = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.synthetic })
        XCTAssertThrowsError(try failingSave.saveReviewedPrayerReminder(.init(), observed: []))
        XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertTrue(StudyActions(context: container.mainContext).fetch(PrayerReminderPolicy.self).isEmpty)
    }
    func testPrivateSnapshotExcludesEndedRequestsAndIncludesDatesWithoutWriting() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        var request = Prayers.Request(title: "Synthetic dated request", body: "Private invented words")
        request.prayOnKind = "date"; request.prayOnValue = "2026-10-16"
        let flag = try actions.addPrayer(request, uid: "synthetic")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.setPrayerReminderPolicy(input().policy, from: nil)
        let before = actions.fetch(PrayerHand.self).count
        let snapshot = try actions.prayerReminderInput()
        XCTAssertEqual(snapshot.requests.first?.importantDays, ["2026-10-16"])
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, before)
        XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
        try actions.endPrayer(try XCTUnwrap(actions.prayer(flag.uid)), disposition: "situation-changed", on: "2026-10-13")
        XCTAssertTrue(try actions.prayerReminderInput().requests.isEmpty)
    }

    func testEnableRequiresCurrentSetupAndNeverSavesAnUnrelatedDraft() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext), value = input().policy
        XCTAssertThrowsError(try actions.saveReviewedPrayerReminder(value, observed: []))
        XCTAssertTrue(actions.fetch(PrayerReminderPolicy.self).isEmpty)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        container.mainContext.autosaveEnabled = false
        let notebook = Notebook(name: "Synthetic unsaved draft")
        container.mainContext.insert(notebook)
        XCTAssertThrowsError(try actions.saveReviewedPrayerReminder(value, observed: []))
        XCTAssertTrue(container.mainContext.hasChanges)
        XCTAssertEqual(notebook.name, "Synthetic unsaved draft")
        try container.mainContext.save()
        try actions.saveReviewedPrayerReminder(value, observed: [])
        XCTAssertEqual(try actions.prayerReminderChoices().first?.value, value)
    }

    func testSavedHandAliasesAndRedirectsResolveWithoutChangingOriginalLabels() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        _ = try actions.addPrayer(.init(title: "Synthetic A", body: "Made-up"), uid: "a")
        _ = try actions.addPrayer(.init(title: "Synthetic B", body: "Made-up"), uid: "b")
        _ = try actions.answer(try XCTUnwrap(actions.prayer("a")), text: "Synthetic answer", on: .some("2024-10-13"))
        try actions.reopen(try XCTUnwrap(actions.prayer("a")))
        let original = [Prayers.HandEntry(prayerUID: "a", title: "Original A"), .init(prayerUID: nil, title: "Old unresolved label")]
        let json = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        let hand = PrayerHand(uid: "synthetic-hand", on: "2026-10-13", candidateUID: "0/synthetic", entriesJSON: json)
        container.mainContext.insert(hand); try container.mainContext.save()
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 1, originalTitle: "Old unresolved label", prayerUID: "b"), from: nil)
        _ = try actions.mergePrayers(sourceUID: "a", destinationUID: "b", reviewedManifest: actions.prayerMergeManifest("a"), reason: "Synthetic reviewed merge")
        _ = try actions.setPrayerReminderPolicy(input().policy, from: nil)
        let snapshot = try actions.prayerReminderInput()
        XCTAssertEqual(snapshot.savedHands["2026-10-13"]?.compactMap(\.prayerUID), ["b", "b"])
        XCTAssertEqual(snapshot.anniversaries.first?.prayerUID, "b", "A merged answer episode shares its destination request's digest slot")
        XCTAssertEqual(snapshot.savedHands["2026-10-13"]?.map(\.title), original.map(\.title))
        XCTAssertEqual(plan(snapshot).first?.entries.count, 1)
        XCTAssertEqual(hand.entriesJSON, json)
        XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
    }

    func testUnreadableHandCannotPreventTurningPolicyOff() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.setPrayerReminderPolicy(input().policy, from: nil)
        let hand = try XCTUnwrap(actions.fetch(PrayerHand.self).first)
        hand.entriesJSON = "unreadable"; try container.mainContext.save()
        XCTAssertThrowsError(try actions.prayerReminderInput())
        var off = input().policy; off.enabled = false
        try actions.saveReviewedPrayerReminder(off, observed: actions.prayerReminderChoices())
        XCTAssertFalse(try actions.prayerReminderInput().policy.enabled)
    }

    @MainActor final class Client: PrayerReminderNotificationClient {
        var allowed = true
        var permissionRequests = 0
        var requests: [PrayerReminders.Delivery] = []
        var adds = 0
        var failAdds = false
        var pauseAdd = false
        var continuation: CheckedContinuation<Void, Never>?
        var clearedDelivered = 0
        func authorized() async -> Bool { allowed }
        func requestPermission() async throws -> Bool { permissionRequests += 1; return allowed }
        func pending() async -> [PrayerReminders.Delivery] { requests }
        func remove(_ ids: [String]) { requests.removeAll { ids.contains($0.id) && $0.id.hasPrefix(PrayerReminders.prefix) } }
        func removeDelivered() async { clearedDelivered += 1 }
        func add(_ delivery: PrayerReminders.Delivery) async throws {
            if pauseAdd { await withCheckedContinuation { continuation = $0 } }
            if failAdds { throw StudyActions.Problem.message("Synthetic scheduling failure") }
            requests.removeAll { $0.id == delivery.id }; requests.append(delivery); adds += 1
        }
    }
    func testSchedulerIdempotencyOwnerTransferAndPermissionRevocation() async {
        let client = Client() // All system access is injected; no actual permission requests.
        let service = PrayerReminderScheduler(client: client)
        let foreign = PrayerReminders.Delivery(id: "another-feature", fireDate: instant, timeZoneID: "UTC")
        client.requests = [foreign]
        service.refresh(input: input(), deviceID: "synthetic-device", now: instant)
        await service.waitForReconciliation()
        XCTAssertEqual(service.scheduled, 30); XCTAssertEqual(client.adds, 30)
        service.refresh(input: input(), deviceID: "synthetic-device", now: instant)
        await service.waitForReconciliation()
        XCTAssertEqual(client.adds, 30)
        var other = input(); other.policy.ownerDeviceID = "other"
        service.refresh(input: other, deviceID: "synthetic-device", now: instant)
        await service.waitForReconciliation()
        XCTAssertEqual(client.requests, [foreign]); XCTAssertEqual(service.scheduled, 0)
        client.allowed = false
        service.refresh(input: input(), deviceID: "synthetic-device", now: instant)
        await service.waitForReconciliation()
        XCTAssertNotNil(service.problem); XCTAssertEqual(client.permissionRequests, 0)
        service.refresh(input: nil, deviceID: "synthetic-device", now: instant, failure: "Synthetic unreadable policy")
        await service.waitForReconciliation()
        XCTAssertEqual(service.problem, "Synthetic unreadable policy"); XCTAssertEqual(client.requests, [foreign])
    }
    func testLifecycleRefreshesCoalesceAndUnrelatedSavesReuseTheSnapshot() async {
        let client = Client()
        let scheduler = PrayerReminderScheduler(client: client)
        let value = input()
        var reads = 0
        for _ in 0..<10 {
            scheduler.requestRefresh(revision: 1, deviceID: "synthetic-device", now: instant) { reads += 1; return value }
        }
        await scheduler.waitForReconciliation()
        XCTAssertEqual(reads, 1); XCTAssertEqual(scheduler.plans.plans, 1); XCTAssertEqual(client.adds, 30)
        XCTAssertFalse(scheduler.saved(entities: ["History", "Bookmark"]))
        scheduler.requestRefresh(revision: 1, deviceID: "synthetic-device", now: instant.addingTimeInterval(60)) { reads += 1; return value }
        await scheduler.waitForReconciliation()
        XCTAssertEqual(reads, 1); XCTAssertEqual(scheduler.plans.plans, 1)
        XCTAssertTrue(scheduler.saved(entities: ["WordsOfLife.PrayerEventChange"]))
        var changed = value; changed.policy.enabled = false
        scheduler.requestRefresh(revision: 1, deviceID: "synthetic-device", now: instant) { reads += 1; return changed }
        await scheduler.waitForReconciliation()
        XCTAssertEqual(reads, 2); XCTAssertTrue(client.requests.isEmpty)
        XCTAssertTrue(scheduler.saved(entities: nil), "Unknown save metadata must invalidate conservatively")
    }
    func testLatestCoalescedRefreshWinsAndReadFailureCancelsTheQueue() async {
        enum Failure: Error { case synthetic }
        let client = Client()
        let service = PrayerReminderScheduler(client: client), value = input()
        var reads = 0, off = value; off.policy.enabled = false
        service.requestRefresh(revision: 1, deviceID: "synthetic-device", now: instant) { XCTFail("Superseded input must not be read"); return value }
        service.requestRefresh(revision: 2, deviceID: "synthetic-device", now: instant) { reads += 1; return off }
        await service.waitForReconciliation()
        XCTAssertEqual(reads, 1); XCTAssertTrue(client.requests.isEmpty)
        service.requestRefresh(revision: 3, deviceID: "synthetic-device", now: instant) { value }
        await service.waitForReconciliation()
        XCTAssertEqual(client.requests.count, 30)
        service.requestRefresh(revision: 4, deviceID: "synthetic-device", now: instant) { throw Failure.synthetic }
        await service.waitForReconciliation()
        XCTAssertTrue(client.requests.isEmpty); XCTAssertNotNil(service.problem)
        service.requestRefresh(revision: 4, deviceID: "synthetic-device", now: instant) { value }
        await service.waitForReconciliation()
        XCTAssertEqual(client.requests.count, 30); XCTAssertNil(service.problem)
    }

    func testDisableWinsOverInFlightAddAndFailureClearsPartialQueue() async {
        let client = Client()
        let scheduler = PrayerReminderScheduler(client: client)
        client.pauseAdd = true
        scheduler.refresh(input: input(), deviceID: "synthetic-device", now: instant)
        let clock = ContinuousClock(), deadline = ContinuousClock.now + .seconds(5)
        while client.continuation == nil && clock.now < deadline { try? await Task.sleep(for: .milliseconds(1)) }
        guard client.continuation != nil else { XCTFail("The synthetic add did not start"); return }
        var off = input(); off.policy.enabled = false
        scheduler.refresh(input: off, deviceID: "synthetic-device", now: instant)
        client.pauseAdd = false; client.continuation?.resume(); client.continuation = nil
        await scheduler.waitForReconciliation()
        XCTAssertTrue(client.requests.isEmpty); XCTAssertEqual(scheduler.scheduled, 0)
        client.failAdds = true
        scheduler.refresh(input: input(), deviceID: "synthetic-device", now: instant)
        await scheduler.waitForReconciliation()
        XCTAssertTrue(client.requests.isEmpty); XCTAssertNotNil(scheduler.problem)
    }
}
