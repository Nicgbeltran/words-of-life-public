import XCTest

/// Start here (lane w1-library, newcomer audit S24 and F17): five free works for a new study, chosen
/// from what is installed, never a copyrighted one; Recently opened with nothing opened lists them
/// first; the shelf shows until five works are opened or it's put away. Made-up works only: no
/// book's text.
@MainActor
final class CatalogStartHereTests: XCTestCase {
    private static let pd = "Public domain (made up)"

    private static func work(_ id: String, _ kind: Catalog.Kind, licence: String = pd, aliases: [String] = []) -> Catalog.Work {
        var w = Catalog.Work(id: id, kind: kind, title: id, author: "", when: "", licence: licence, opens: .about(id))
        w.aliases = aliases
        return w
    }

    /// A small library in the app's order: the Bibles first (the apocrypha's "Books outside the 66"
    /// at their head, as a new study saw it), then the commentaries and study Bibles, reference,
    /// devotionals and confessions, with a copyrighted study Bible ahead of the free ones.
    private static var library: [Catalog.Work] {
        [
            work("source:apocrypha", .bibles), work("source:harmony", .bibles), work("source:kjv", .bibles),
            work("commentary:macarthur", .studyBibles, licence: "Study helps © 1997 (made up)"),
            work("commentary:geneva-notes", .studyBibles), work("commentary:tyndale", .studyBibles, licence: "Tyndale House Publishers, CC BY-SA 4.0"),
            work("commentary:adam-clarke", .commentaries), work("commentary:matthew-henry", .commentaries),
            work("source:tyndale-dictionary", .reference, licence: "CC BY-SA 4.0"), work("source:torrey", .reference), work("source:nave", .reference),
            work("source:daily-light", .devotionals), work("source:spurgeon", .devotionals),
            work("creed:apostles_creed", .confessions, licence: ""), work("creed:westminster_confession_of_faith", .confessions, licence: ""),
        ]
    }

    private static let five = ["commentary:tyndale", "commentary:matthew-henry", "source:spurgeon",
                               "creed:westminster_confession_of_faith", "source:nave"]

    func testANewStudyStartsWithTheFiveInSlotOrder() {
        let works = Self.library
        // Before the lane (no Start here passed, what main did): a new study starts with the Bibles,
        // "Books outside the 66" first. This is F17.
        XCTAssertEqual(Catalog.sorted(works, by: .recent, reading: .init()).first?.id, "source:apocrypha")

        let picks = Catalog.StartHere.picks(works)
        XCTAssertEqual(picks.map(\.work.id), Self.five)
        XCTAssertEqual(picks.map(\.slot.caption), ["Study Bible notes", "A commentary on every book", "A reading for each day",
                                                   "What the church confesses", "Topics through the Bible"])
        let sorted = Catalog.sorted(works, by: .recent, reading: .init(), startHere: picks.map(\.work.id))
        XCTAssertEqual(Array(sorted.prefix(5).map(\.id)), Self.five)
        XCTAssertEqual(sorted.count, works.count, "every work is still listed once")
        XCTAssertEqual(Set(sorted.map(\.id)).count, works.count)
        XCTAssertEqual(sorted[5].id, "source:apocrypha", "then the rest by kind, as before")
        // The other sorts don't change.
        XCTAssertEqual(Catalog.sorted(works, by: .title, reading: .init(), startHere: picks.map(\.work.id)).map(\.id),
                       Catalog.sorted(works, by: .title, reading: .init()).map(\.id))
    }

    func testOpenedWorksStillLead() {
        let works = Self.library
        var reading = Catalog.ReadingState()
        reading.opened["source:kjv"] = Date(timeIntervalSince1970: 100)
        reading.opened["commentary:matthew-henry"] = Date(timeIntervalSince1970: 200)
        let picks = Catalog.StartHere.picks(works).map(\.work.id)
        let sorted = Catalog.sorted(works, by: .recent, reading: reading, startHere: picks).map(\.id)
        XCTAssertEqual(Array(sorted.prefix(6)), ["commentary:matthew-henry", "source:kjv", "commentary:tyndale", "source:spurgeon",
                                                 "creed:westminster_confession_of_faith", "source:nave"],
                       "opened, latest first; then the picks not yet opened, in slot order")
    }

    func testAnEditionCountsAsThePreferredWork() {
        // Morning and Evening installed as an edition of another work still fills its slot first.
        var works = Self.library.filter { $0.id != "source:spurgeon" }
        works.append(Self.work("book:morning-evening", .devotionals, aliases: ["source:spurgeon"]))
        XCTAssertEqual(Catalog.StartHere.picks(works).first { $0.slot.id == "daily" }?.work.id, "book:morning-evening")
    }

    func testASlotFallsBackToAnOpenWorkOfItsKind() {
        // No Tyndale, Geneva, Henry, JFB or Gill: the next open work of the kind, in library order.
        let gone: Set<String> = ["commentary:tyndale", "commentary:geneva-notes", "commentary:matthew-henry"]
        var works = Self.library.filter { !gone.contains($0.id) }
        works.insert(Self.work("commentary:scofield", .studyBibles), at: 4)
        let picks = Catalog.StartHere.picks(works)
        XCTAssertEqual(picks.first { $0.slot.id == "studyBible" }?.work.id, "commentary:scofield")
        XCTAssertEqual(picks.first { $0.slot.id == "commentary" }?.work.id, "commentary:adam-clarke")
        // The next preferred before any fallback: Torrey when Nave's is missing, Daily Light for Spurgeon.
        let fewer = Self.library.filter { $0.id != "source:nave" && $0.id != "source:spurgeon" }
        let next = Catalog.StartHere.picks(fewer)
        XCTAssertEqual(next.first { $0.slot.id == "topics" }?.work.id, "source:torrey")
        XCTAssertEqual(next.first { $0.slot.id == "daily" }?.work.id, "source:daily-light")
        // Topics keep to their list: a dictionary is never a topical index.
        let noTopics = Self.library.filter { !["source:nave", "source:torrey"].contains($0.id) }
        XCTAssertNil(Catalog.StartHere.picks(noTopics).first { $0.slot.id == "topics" })
    }

    func testNeverACopyrightedWork() {
        // The only study Bible marked © leaves the slot empty; a commentary marked © is passed over.
        let works = Self.library.filter { $0.id != "commentary:tyndale" && $0.id != "commentary:geneva-notes" }
        let picks = Catalog.StartHere.picks(works)
        XCTAssertNil(picks.first { $0.slot.id == "studyBible" }, "the copyrighted study Bible isn't chosen")
        XCTAssertFalse(picks.contains { $0.work.id == "commentary:macarthur" })
        // Even a preferred id carrying a © licence.
        let marked = Self.library.map { w -> Catalog.Work in
            var w = w
            if w.id == "commentary:tyndale" { w.licence = "© someone (made up)" }
            return w
        }
        XCTAssertEqual(Catalog.StartHere.picks(marked).first { $0.slot.id == "studyBible" }?.work.id, "commentary:geneva-notes")
        XCTAssertFalse(Catalog.StartHere.isOpen(Self.work("x", .books, licence: "")), "no licence said: not open")
        XCTAssertFalse(Catalog.StartHere.isOpen(Self.work("x", .books, licence: "Public domain notes; text copyright 2020")))
        XCTAssertTrue(Catalog.StartHere.isOpen(Self.work("creed:x", .confessions, licence: "")), "the creeds are free")
    }

    func testTheShelfShowsUntilFiveWorksAreOpenedOrItsHidden() throws {
        let name = "CatalogStartHereTests.tip"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let tip = Catalog.StartHere.Tip(defaults: defaults)
        tip.settle(established: false)
        XCTAssertTrue(tip.shows, "a new study's device shows it")

        var reading = Catalog.ReadingState()
        func shows(filterEmpty: Bool = true) -> Bool {
            Catalog.StartHere.shows(reading: reading, filterEmpty: filterEmpty, tipShowing: tip.shows)
        }
        XCTAssertTrue(shows())
        XCTAssertFalse(shows(filterEmpty: false), "not while something filters")
        for i in 0..<4 { reading.opened["w\(i)"] = Date() }
        XCTAssertTrue(shows(), "four works opened: still new")
        reading.opened["w4"] = Date()
        XCTAssertFalse(shows(), "five works opened: gone by itself")
        XCTAssertTrue(Catalog.StartHere.shows(reading: reading, filterEmpty: true, tipShowing: true, asked: true),
                      "a scratch run that asked for it by name shows it whatever its study holds")

        reading.opened = [:]
        tip.dismiss()
        XCTAssertFalse(shows(), "No thanks puts it away")
        XCTAssertFalse(Catalog.StartHere.Tip(defaults: defaults).shows, "kept on this device")
        tip.showAgain()
        XCTAssertTrue(shows(), "Help › Show Tips Again brings it back")
        XCTAssertTrue(Catalog.StartHere.Tip(defaults: defaults).shows)
        // Asked once: a study that gets notes later doesn't put it away again.
        tip.settle(established: true)
        XCTAssertTrue(tip.shows)

        // A study that already has notes isn't a newcomer's.
        defaults.removePersistentDomain(forName: name)
        let his = Catalog.StartHere.Tip(defaults: defaults)
        his.settle(established: true)
        XCTAssertFalse(his.shows)
        XCTAssertFalse(Catalog.StartHere.Tip(defaults: defaults).shows, "kept")
        // A scratch run writes nothing and starts with it put away unless asked for.
        XCTAssertFalse(Catalog.StartHere.Tip(defaults: nil).shows)
        let asked = Catalog.StartHere.Tip(defaults: nil, asked: true)
        XCTAssertTrue(asked.shows)
        asked.settle(established: true)
        XCTAssertTrue(asked.shows, "a scratch run that asked for it isn't settled away")
        // It isn't one of Hints' tips (the front door's lane owns Hints.swift).
        XCTAssertFalse(Hints.Tip.allCases.map(\.rawValue).contains("startHere"))
    }

    func testPicksOnSevenThousandWorksStayCheap() {
        // About eleven times his library (609 works, plus single sermons), every slot found late.
        var works: [Catalog.Work] = []
        for i in 0..<7_000 {
            works.append(Self.work("book:\(i)", Catalog.Kind.allCases[i % Catalog.Kind.allCases.count], licence: "© (made up)",
                                   aliases: ["vault:\(i)"]))
        }
        let found = works + Self.library
        // The worst case: no preferred work installed for two slots, so their kinds are searched
        // through every copyrighted work before the free one at the end.
        let missing = works + Self.library.filter { !["commentary:tyndale", "commentary:geneva-notes", "commentary:matthew-henry"].contains($0.id) }
        for (name, list, count) in [("found", found, 5), ("fallbacks", missing, 4)] {
            _ = Catalog.StartHere.picks(list)
            var best = Double.infinity
            for _ in 0..<7 {
                let start = DispatchTime.now().uptimeNanoseconds
                let picks = Catalog.StartHere.picks(list)
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                XCTAssertEqual(picks.count, count, name)
            }
            print("StartHere.picks (\(name)) on \(list.count) works: best of 7 \(String(format: "%.3f", best)) ms")
            // A debug build, often while other lanes compile (3–4 ms seen then) and the Mac 3–4x slower
            // after a gate: a loose ceiling that only a pass gone quadratic would break. The page pays
            // it once per catalog (below).
            XCTAssertLessThan(best, 25, "picks (\(name)) took \(best) ms")
        }
        // The page's call keeps the shelf while the catalog is the same: a redraw costs nothing.
        XCTAssertEqual(Catalog.StartHere.shelf(found).map(\.work.id), Catalog.StartHere.picks(found).map(\.work.id))
        var cached = Double.infinity
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            _ = Catalog.StartHere.shelf(found)
            cached = min(cached, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        }
        print("StartHere.shelf (kept) on \(found.count) works: best of 7 \(String(format: "%.4f", cached)) ms")
        XCTAssertLessThan(cached, 1, "the kept shelf took \(cached) ms")
        // A different catalog is picked again.
        XCTAssertEqual(Catalog.StartHere.shelf(missing).count, 4)
        XCTAssertEqual(Catalog.StartHere.shelf(Self.library).map(\.work.id), Self.five)
        measure { _ = Catalog.StartHere.picks(found) }
    }
}
