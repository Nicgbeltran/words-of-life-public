import SwiftData
import XCTest

/// Entirely made-up 150-request / 3,000-event / multi-year workload. Run timings on the host
/// and devices; compilation alone is not responsiveness or CloudKit-delivery evidence.
@MainActor final class WXPrayerScaleTests: XCTestCase {
    func testLargeHistoryFrozenHandCacheAndFreshRestore() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        for number in 0..<150 {
            var request = Prayers.Request(title: "Synthetic topic \(number)", body: "Made-up request words \(number)")
            request.category = Prayers.categories[number % 4]
            try actions.addPrayer(request, uid: "synthetic-\(number)")
        }
        // Fixture history is saved before another transactional prayer action begins.
        for number in 0..<150 {
            for year in 2006..<2026 {
                container.mainContext.insert(PrayerEvent(prayerUID: "synthetic-\(number)", on: "\(year)-10-12", evidence: "tapped"))
            }
        }
        try container.mainContext.save()
        let instant = Date(timeIntervalSince1970: 1_791_806_400)
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        let cache = Prayers.PresentationCache()
        let begin = ContinuousClock.now
        _ = try cache.load(actions, revision: 1, at: instant)
        let first = try XCTUnwrap(cache.snapshot)
        XCTAssertEqual(first.items.count, 150)
        XCTAssertEqual(first.hand.rows.count, 5)
        let loadTime = begin.duration(to: .now)
        let hitBegin = ContinuousClock.now
        for _ in 0..<1_000 { XCTAssertFalse(try cache.load(actions, revision: 1, at: instant)) }
        let hitTime = hitBegin.duration(to: .now)
        XCTAssertEqual(cache.snapshot?.id, first.id)
        let uid = try XCTUnwrap(first.hand.rows.first?.entry.prayerUID)
        try actions.prayed(prayerUID: uid, on: "2026-10-12")
        _ = try cache.load(actions, revision: 2, at: instant)
        XCTAssertEqual(cache.snapshot?.hand.rows.map(\.entry), first.hand.rows.map(\.entry))
        XCTAssertTrue(cache.snapshot?.hand.rows.first?.isPrayed == true)
        let export = try StudyExport.data(container.mainContext)
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(export, context: restored.mainContext)
        let back = StudyActions(context: restored.mainContext)
        XCTAssertEqual(back.prayers().count, 150)
        XCTAssertEqual(back.prayerEvents().count, 3_001)
        XCTAssertEqual(back.prayerHand(on: "2026-10-12")?.rows.map(\.entry), first.hand.rows.map(\.entry))
        let result = XCTAttachment(string: "Synthetic prayer workload: 150 requests, 3,000 historical events. Cold presentation \(loadTime); 1,000 cache hits \(hitTime). Host XCTest timings; no physical-device or CloudKit assertion.")
        result.name = "WX synthetic scale measurements"; result.lifetime = .keepAlways; add(result)
    }

    func testFocusFilteringNeverRewritesTheSavedHandOrCreatesPrayerEvidence() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        for category in Prayers.categories {
            var request = Prayers.Request(title: "Synthetic \(category)", body: "Made-up words")
            request.category = category
            try actions.addPrayer(request, uid: category)
        }
        let instant = Date(timeIntervalSince1970: 1_791_806_400)
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        let snapshot = try actions.prayerPresentation(at: instant).presentation
        let frozen = try XCTUnwrap(actions.fetch(PrayerHand.self).first).entriesJSON
        let filtered = snapshot.filtered(category: "church")
        XCTAssertEqual(filtered.items.map(\.id), ["church"])
        XCTAssertEqual(filtered.hand.rows.compactMap { $0.entry.prayerUID }, ["church"])
        XCTAssertEqual(actions.fetch(PrayerHand.self).first?.entriesJSON, frozen)
        XCTAssertEqual(snapshot.items.count, 4)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }
}
