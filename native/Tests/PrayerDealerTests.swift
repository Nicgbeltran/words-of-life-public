import Foundation
import XCTest

/// The dealer receives active candidates only. Answered/resting/removed filtering belongs to
/// the snapshot builder in lane 2, which must test that boundary through the real prayer models.
final class PrayerDealerTests: XCTestCase {
    let day = "2026-10-12", weekday = 2 // Monday.

    func candidate(_ uid: String, category: String = "church", priority: Int = 1,
                   lastPrayedOn: String? = nil, dealKey: String = "same", rank: Double = 0,
                   pin: PrayerDealer.Pin = .none, person: String = "") -> PrayerDealer.Candidate {
        .init(uid: uid, dealKey: dealKey, rank: rank, category: category,
              priority: priority, lastPrayedOn: lastPrayedOn, pin: pin, person: person)
    }

    func deal(_ active: [PrayerDealer.Candidate], quota: Int = 5, perCategory: Int = 1) -> [String] {
        PrayerDealer.deal(active: active, day: day, weekday: weekday, quota: quota, perCategory: perCategory)
    }

    func testEbenezersHashVectorsUseUTF16() {
        XCTAssertEqual(PrayerDealer.hash("2026-10-12sample"), 1_144_127_461)
        XCTAssertEqual(PrayerDealer.hash("2026-10-12😀"), 2_213_951_370)
    }

    func testPinsMatchOnlyTheirWeekdayOrExactDate() {
        XCTAssertTrue(PrayerDealer.Pin.weekday(2).matches(day: day, weekday: weekday))
        XCTAssertTrue(PrayerDealer.Pin.date(day).matches(day: day, weekday: weekday))
        XCTAssertFalse(PrayerDealer.Pin.weekday(1).matches(day: day, weekday: weekday))
        XCTAssertFalse(PrayerDealer.Pin.date("2025-10-12").matches(day: day, weekday: weekday))
        XCTAssertFalse(PrayerDealer.Pin.none.matches(day: day, weekday: weekday))
        let active = [candidate("a-date-miss", pin: .date("2025-10-12")),
                      candidate("b-weekday-miss", pin: .weekday(1)),
                      candidate("pinned", rank: 9, pin: .date(day))]
        XCTAssertEqual(deal(active, quota: 1), ["pinned"])
        XCTAssertEqual(deal(active, quota: 3), ["pinned", "a-date-miss", "b-weekday-miss"],
                       "nonmatching pins remain in the ordinary pool")
    }

    func testEveryPinStaysEvenPastQuotaInRankThenUIDOrder() {
        let pins = [candidate("b", rank: 1, pin: .date(day)),
                    candidate("a", rank: 1, pin: .weekday(weekday)),
                    candidate("z", rank: 0, pin: .date(day)),
                    candidate("c", rank: 2, pin: .weekday(weekday)),
                    candidate("d", rank: 3, pin: .date(day)),
                    candidate("e", rank: 4, pin: .weekday(weekday))]
        XCTAssertEqual(deal(pins + [candidate("ordinary", priority: 0)]), ["z", "a", "b", "c", "d", "e"])
        XCTAssertEqual(deal(pins, quota: 0), ["z", "a", "b", "c", "d", "e"])
    }

    func testPinsUseQuotaButSkipTheCategoryCounter() {
        let active = [candidate("pin", pin: .weekday(weekday)),
                      candidate("a-church"), candidate("b-church"),
                      candidate("c-family", category: "family")]
        XCTAssertEqual(deal(active, quota: 3), ["pin", "a-church", "c-family"])
        XCTAssertEqual(deal(active, quota: 1), ["pin"], "a pin uses one of the quota's slots")
    }

    func testFirstPassTakesOnePerCategoryThenSecondPassFills() {
        let active = [candidate("a-church"), candidate("b-church"),
                      candidate("c-family", category: "family"), candidate("d-family", category: "family"),
                      candidate("e-world", category: "world"), candidate("f-world", category: "world")]
        XCTAssertEqual(deal(active, quota: 3), ["a-church", "c-family", "e-world"])
        XCTAssertEqual(deal(active), ["a-church", "c-family", "e-world", "b-church", "d-family"])
        XCTAssertEqual(deal(active, quota: 9), ["a-church", "c-family", "e-world", "b-church", "d-family", "f-world"])
    }

    func testConfiguredCategoryLimitAndEmptyPool() {
        let active = [candidate("a"), candidate("b"), candidate("c"), candidate("d-family", category: "family")]
        XCTAssertEqual(deal(active, quota: 3, perCategory: 2), ["a", "b", "d-family"])
        XCTAssertEqual(deal(active, quota: 3, perCategory: 0), ["a", "b", "c"])
        XCTAssertEqual(deal(active, quota: 0), [])
        XCTAssertEqual(deal([]), [])
    }

    func testNeverPrayedThenOldestDayBeforePriorityOrRank() {
        let active = [candidate("recent", priority: 0, lastPrayedOn: "2026-10-11", rank: -10),
                      candidate("old", priority: 2, lastPrayedOn: "2026-01-01", rank: 10),
                      candidate("never", priority: 2, rank: 100)]
        XCTAssertEqual(deal(active), ["never", "old", "recent"])
    }

    func testPriorityBreaksEqualLastPrayedDaysBeforeHashOrUID() {
        for last in [nil, "2026-10-01"] as [String?] {
            let active = [candidate("a-low", priority: 2, lastPrayedOn: last, dealKey: "sample"),
                          candidate("b-normal", lastPrayedOn: last, dealKey: "sample"),
                          candidate("z-high", priority: 0, lastPrayedOn: last, dealKey: "😀")]
            XCTAssertEqual(deal(active), ["z-high", "b-normal", "a-low"])
        }
    }

    func testUnsignedHashBreaksEqualDayAndPriorityBeforeUID() {
        let active = [candidate("a-emoji", dealKey: "😀"), candidate("z-sample", dealKey: "sample")]
        XCTAssertEqual(deal(active), ["z-sample", "a-emoji"])
        XCTAssertEqual(deal(active, quota: 1), ["z-sample"])
    }

    func testUIDBreaksEqualHashAndRankDoesNotOrderThePool() {
        let active = [candidate("z", rank: -100), candidate("a", rank: 100), candidate("m", rank: 0)]
        XCTAssertEqual(deal(active), ["a", "m", "z"])
        XCTAssertEqual(deal(active, quota: 1), ["a"])
    }

    func testEveryInputPermutationProducesTheSameHand() {
        let active = [candidate("pin-b", rank: 1, pin: .date(day)),
                      candidate("pin-a", rank: 1, pin: .weekday(weekday)),
                      candidate("never", dealKey: "sample"), candidate("also-never", dealKey: "😀"),
                      candidate("family", category: "family", priority: 0, lastPrayedOn: "2026-10-01"),
                      candidate("later", category: "family", lastPrayedOn: "2026-10-11")]
        let expected = ["pin-a", "pin-b", "never", "family", "also-never"]
        for order in permutations(active) { XCTAssertEqual(deal(order), expected) }
    }

    func testPinsAndFirstPassSelectionsAreNotRepeatedDuringFilling() {
        let active = [candidate("pin", pin: .date(day)), candidate("a"), candidate("b")]
        XCTAssertEqual(deal(active, quota: 10), ["pin", "a", "b"])
    }

    func testSavedHandsChooseSmallestCandidateUIDWithoutTrustingClocks() {
        struct Hand: Equatable {
            let candidateUID: String
            let entries: [String]
            let at: Date
        }
        let smaller = Hand(candidateUID: "0001", entries: ["first"], at: Date(timeIntervalSince1970: 2_000))
        let larger = Hand(candidateUID: "0002", entries: ["other"], at: Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(PrayerDealer.winningHand([larger, smaller], candidateUID: \.candidateUID), smaller)
        XCTAssertEqual(PrayerDealer.winningHand([smaller, larger], candidateUID: \.candidateUID), smaller)
        XCTAssertEqual(PrayerDealer.winningHand([larger], candidateUID: \.candidateUID), larger)
        XCTAssertNil(PrayerDealer.winningHand([Hand](), candidateUID: \.candidateUID))
    }

    func testDayKeysFollowSpringAndFallDSTBoundaries() throws {
        let zone = "America/Los_Angeles"
        let cases = [("2026-03-08T07:59:59Z", "2026-03-07", 7),
                     ("2026-03-08T08:00:00Z", "2026-03-08", 1),
                     ("2026-03-08T09:59:59Z", "2026-03-08", 1),
                     ("2026-03-08T10:00:00Z", "2026-03-08", 1),
                     ("2026-03-09T06:59:59Z", "2026-03-08", 1),
                     ("2026-03-09T07:00:00Z", "2026-03-09", 2),
                     ("2026-11-01T06:59:59Z", "2026-10-31", 7),
                     ("2026-11-01T07:00:00Z", "2026-11-01", 1),
                     ("2026-11-01T08:59:59Z", "2026-11-01", 1),
                     ("2026-11-01T09:00:00Z", "2026-11-01", 1),
                     ("2026-11-02T07:59:59Z", "2026-11-01", 1),
                     ("2026-11-02T08:00:00Z", "2026-11-02", 2)]
        for (instant, key, weekday) in cases {
            XCTAssertEqual(try prayerDay(instant, zone: zone), .init(key: key, weekday: weekday), instant)
        }
    }

    func testSharedTimeZoneMidnightIsIndependentOfTheMacsDay() throws {
        XCTAssertEqual(try prayerDay("2026-10-12T14:59:59Z", zone: "Asia/Tokyo"), .init(key: "2026-10-12", weekday: 2))
        XCTAssertEqual(try prayerDay("2026-10-12T15:00:00Z", zone: "Asia/Tokyo"), .init(key: "2026-10-13", weekday: 3))
        XCTAssertEqual(try prayerDay("2026-10-12T15:00:00Z", zone: "America/Los_Angeles"), .init(key: "2026-10-12", weekday: 2))
        // Gregorian year, including the new year; never a localized or week-based year.
        XCTAssertEqual(try prayerDay("2026-12-31T15:00:00Z", zone: "Asia/Tokyo"), .init(key: "2027-01-01", weekday: 6))
        XCTAssertNil(PrayerDealer.day(for: Date(timeIntervalSince1970: 0), timeZoneID: "Invalid/PrayerZone"))
    }

    func prayerDay(_ instant: String, zone: String) throws -> PrayerDealer.Day {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: instant))
        return try XCTUnwrap(PrayerDealer.day(for: date, timeZoneID: zone))
    }

    func permutations<T>(_ items: [T]) -> [[T]] {
        guard !items.isEmpty else { return [[]] }
        return items.indices.flatMap { index in
            var remaining = items
            let first = remaining.remove(at: index)
            return permutations(remaining).map { [first] + $0 }
        }
    }

    // Decision 187: Pray for holds one request per person, then a few of his own.

    func testOneRequestPerPersonEvenWhenTheHandComesUpShort() {
        let active = [candidate("a-corin", person: "person/corin"), candidate("b-corin", person: "person/corin"),
                      candidate("c-misha", category: "family", person: "person/misha"),
                      candidate("d-topic"), candidate("e-topic")]
        XCTAssertEqual(deal(active, quota: 10), ["a-corin", "c-misha", "d-topic", "e-topic"],
                       "a second request for Corin never joins, while topics with no person all can")
    }

    func testAPinnedPersonKeepsTheirOtherRequestsOut() {
        let active = [candidate("pin-corin", pin: .weekday(weekday), person: "person/corin"),
                      candidate("a-corin", priority: 0, person: "person/corin"), candidate("b-zac", person: "person/zac")]
        XCTAssertEqual(deal(active), ["pin-corin", "b-zac"])
    }

    func testThePersonsSlotGoesToTheirLeastRecentlyPrayedRequest() {
        let active = [candidate("a-corin", lastPrayedOn: "2026-10-11", person: "person/corin"),
                      candidate("b-corin", lastPrayedOn: "2026-10-01", person: "person/corin")]
        XCTAssertEqual(deal(active), ["b-corin"])
    }

    func testDailyHandIsOthersThenFourOfHisOwn() {
        let others = (0..<12).map { candidate(String(format: "o%02d", $0), dealKey: "o\($0)", person: "person/p\($0)") }
        let mine = (0..<6).map { candidate("me\($0)", dealKey: "me\($0)", person: "self") }
        let hand = PrayerDealer.dealDaily(active: mine + others, day: day, weekday: weekday, quota: 10, perCategory: 1)
        XCTAssertEqual(hand.count, 14)
        XCTAssertTrue(hand.prefix(10).allSatisfy { $0.hasPrefix("o") }, "the first ten are for other people")
        XCTAssertTrue(hand.suffix(4).allSatisfy { $0.hasPrefix("me") }, "then four of his own, several at once")
    }

    func testDailyHandTurnsOverFromDayToDay() {
        let others = (0..<17).map { candidate("o\($0)", dealKey: "o\($0)", person: "person/p\($0)") }
        let monday = PrayerDealer.dealDaily(active: others, day: "2026-10-12", weekday: 2, quota: 10)
        let tuesday = PrayerDealer.dealDaily(active: others, day: "2026-10-13", weekday: 3, quota: 10)
        XCTAssertEqual(monday.count, 10); XCTAssertEqual(tuesday.count, 10)
        XCTAssertNotEqual(monday, tuesday, "never prayed, each day shuffles them afresh")
        let prayedMonday = others.map { c in candidate(c.uid, lastPrayedOn: monday.contains(c.uid) ? "2026-10-12" : nil, dealKey: c.dealKey, person: c.person) }
        let after = PrayerDealer.dealDaily(active: prayedMonday, day: "2026-10-13", weekday: 3, quota: 10)
        XCTAssertEqual(Set(after.prefix(7)), Set(others.map(\.uid)).subtracting(monday), "those not prayed yesterday come first")
    }

    func testPersonKeys() {
        XCTAssertEqual(PrayerDealer.personKey(subjectKind: "person", personUID: "x"), "person/x")
        XCTAssertEqual(PrayerDealer.personKey(subjectKind: "self", personUID: nil), "self")
        XCTAssertEqual(PrayerDealer.personKey(subjectKind: "topic", personUID: nil), "")
        XCTAssertEqual(PrayerDealer.personKey(subjectKind: "person", personUID: nil), "")
    }
}
