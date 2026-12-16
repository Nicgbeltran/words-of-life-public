import SQLite3
import SwiftData
import XCTest

/// One verse, every commentary (Model/EveryWork.swift, Model/Differences.swift; decision 90), on
/// made-up notes: none of it is any work's text.
@MainActor
final class EveryWorkTests: XCTestCase {
    let place = VersePlace(book: "Romans", chapter: 8, start: 28, end: 28)

    func source(_ id: String, licence: String = "Public domain (1832)") -> OpenLibrary.Source {
        OpenLibrary.Source(id: id, kind: "commentary", name: id.capitalized + "'s Commentary", short: id.capitalized, licence: licence)
    }

    func commentary(_ id: String, _ notes: [(Int, Int, String)], licence: String = "Public domain (1832)", earlier: Bool = false,
                    overview: String? = nil) -> OpenLibrary.Commentary {
        OpenLibrary.Commentary(source: source(id, licence: licence),
                               comments: notes.map { OpenLibrary.Comment(verse: $0.0, last: $0.1, text: $0.2, earlier: earlier) },
                               overview: overview)
    }

    // MARK: Tiers and cards

    func testTiersSortTheVerseAlonePassagesAndChapterNotes() {
        XCTAssertEqual(EveryWork.tier(.init(verse: 28, last: 28, text: ""), place: place), .verse)
        XCTAssertEqual(EveryWork.tier(.init(verse: 28, last: 30, text: ""), place: place), .passage)
        XCTAssertEqual(EveryWork.tier(.init(verse: 26, last: 28, text: ""), place: place), .passage)
        XCTAssertEqual(EveryWork.tier(.init(verse: 1, last: 999, text: ""), place: place), .chapter)
        XCTAssertEqual(EveryWork.tier(.init(verse: 26, last: 999, text: ""), place: place), .chapter)
        XCTAssertEqual(EveryWork.tier(.init(verse: 26, last: 26, text: "", earlier: true), place: place), .earlier)
        // Verses selected together: a note inside them is on them.
        let three = VersePlace(book: "Romans", chapter: 8, start: 28, end: 30)
        XCTAssertEqual(EveryWork.tier(.init(verse: 29, last: 29, text: ""), place: three), .verse)
        XCTAssertEqual(EveryWork.tier(.init(verse: 28, last: 30, text: ""), place: three), .verse)
    }

    func testEachWorkIsOneCardShowingItsClosestNotes() {
        let items = EveryWork.items([
            commentary("alpha", [(26, 28, "A passage note."), (28, 28, "On the verse alone.")]),
            commentary("beta", [(28, 30, "Beta on three verses.")]),
            commentary("gamma", [(1, 999, "Gamma on the chapter.")]),
            commentary("delta", [(26, 26, "Delta earlier.")], earlier: true),
            commentary("epsilon", [], overview: "Only an overview of the chapter."),
            commentary("zeta", [(28, 28, "One sermon's note."), (28, 28, "Another sermon's note.")]),
        ], place: place, groups: ["alpha": ("Whole Bible", 1), "beta": ("Study notes", 0)])
        XCTAssertEqual(items.map(\.id), ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"])
        XCTAssertEqual(items.map(\.tier), [.verse, .passage, .chapter, .earlier, .chapter, .verse])
        XCTAssertEqual(items[0].comments.map(\.text), ["On the verse alone."], "the note on the verse alone, not the passage's")
        XCTAssertEqual(items[5].comments.count, 2, "every note as close stays on the card")
        XCTAssertEqual(items[4].overview, "Only an overview of the chapter.")
        XCTAssertEqual(items[0].group, "Whole Bible")
        XCTAssertEqual(items[2].group, "Other")
        XCTAssertEqual(items[0].words, 4)
    }

    func testSectionsByGroupPutRecentPicksFirstAndHideWhatIsOff() {
        let items = EveryWork.items([
            commentary("alpha", [(28, 28, "a")]), commentary("beta", [(28, 30, "b")]),
            commentary("gamma", [(1, 999, "g")]), commentary("delta", [(28, 28, "d")]),
        ], place: place, groups: ["alpha": ("Whole Bible", 1), "beta": ("Study notes", 0), "gamma": ("Study notes", 0), "delta": ("Whole Bible", 1)])
        let sections = EveryWork.sections(items, order: .group, showing: .init(), recent: ["delta", "missing"])
        XCTAssertEqual(sections.map(\.title), ["Your recent picks", "Study notes", "Whole Bible"])
        XCTAssertEqual(sections.map { $0.items.map(\.id) }, [["delta"], ["beta"], ["alpha"]], "chapter notes are off by default")
        let all = EveryWork.sections(items, order: .group, showing: .init(verse: true, passage: true, chapter: true), recent: [])
        XCTAssertEqual(all.flatMap { $0.items.map(\.id) }, ["beta", "gamma", "alpha", "delta"])
        XCTAssertEqual(EveryWork.sections(items, order: .group, showing: .init(verse: false, passage: false, chapter: false), recent: []), [])
    }

    // MARK: Your works (lane Commentary order)

    func orderItems() -> [EveryWork.Item] {
        EveryWork.items([
            commentary("alpha", [(28, 28, "a")]), commentary("beta", [(28, 30, "b")]),
            commentary("gamma", [(28, 28, "g")]), commentary("delta", [(28, 28, "d")]),
        ], place: place, groups: ["alpha": ("Whole Bible", 1), "beta": ("Study notes", 0), "gamma": ("Study notes", 0), "delta": ("Whole Bible", 1)])
    }

    func testYourOrderPutsYourWorksFirstThenTheLibrarysOrder() {
        let items = orderItems()
        let template = CommentaryOrder.Template(works: ["delta", "gone", "beta"])
        let mine = EveryWork.sections(items, order: .mine, showing: .init(), recent: ["gamma"], template: template)
        XCTAssertEqual(mine.map(\.title), ["Your works", "Others"])
        XCTAssertEqual(mine.map { $0.items.map(\.id) }, [["delta", "beta"], ["alpha", "gamma"]], "a work the library lacks is passed over")
        // With none picked, Your order is the library's.
        XCTAssertEqual(EveryWork.sections(items, order: .mine, showing: .init(), recent: []).map { $0.items.map(\.id) }, [["alpha", "beta", "gamma", "delta"]])
    }

    func testYourWorksAloneShowOnlyThemInYourOrder() {
        let items = orderItems()
        let template = CommentaryOrder.Template(works: ["gamma", "alpha"])
        XCTAssertEqual(EveryWork.sections(items, order: .mine, showing: .init(), recent: [], template: template, onlyChosen: true)
            .map { $0.items.map(\.id) }, [["gamma", "alpha"]])
        XCTAssertEqual(EveryWork.sections(items, order: .oldest, showing: .init(), recent: [], template: template, onlyChosen: true)
            .flatMap { $0.items.map(\.id) }.sorted(), ["alpha", "gamma"], "any order keeps to his works")
        // None picked: Your works can't hide everything.
        XCTAssertEqual(EveryWork.sections(items, order: .mine, showing: .init(), recent: [], onlyChosen: true).flatMap(\.items).count, 4)
    }

    func testYourWorksLeadByGroupInPlaceOfRecentPicks() {
        let items = orderItems()
        let sections = EveryWork.sections(items, order: .group, showing: .init(), recent: ["alpha"], template: .init(works: ["delta", "gamma"]))
        XCTAssertEqual(sections.first?.title, "Your works")
        XCTAssertEqual(sections.first?.items.map(\.id), ["delta", "gamma"])
        XCTAssertFalse(sections.contains { $0.title == "Your recent picks" })
        XCTAssertEqual(CommentaryOrder.Template(works: ["delta"]).leading(["alpha", "delta"]), ["delta", "alpha"])
        XCTAssertEqual(CommentaryOrder.Template().leading(["alpha"]), ["alpha"])
    }

    func testTheTemplateMovesAndChoosesWorks() {
        let t = CommentaryOrder.Template(works: ["a", "b", "c"])
        XCTAssertEqual(t.movingToTop("c").works, ["c", "a", "b"])
        XCTAssertEqual(t.movingToTop("z").works, ["z", "a", "b", "c"], "moving a work up adds it")
        XCTAssertEqual(t.choosing("b", false).works, ["a", "c"])
        XCTAssertEqual(t.choosing("d", true).works, ["a", "b", "c", "d"])
        XCTAssertEqual(t.choosing("a", true).works, ["b", "c", "a"])
    }

    // MARK: Templates (lane Commentary templates)

    func testYourOrderPutsTheOtherWorksInHisOrderToo() {
        let items = orderItems()
        let template = CommentaryOrder.Template(works: ["delta"], others: ["gamma", "gone", "alpha"])
        let mine = EveryWork.sections(items, order: .mine, showing: .init(), recent: [], template: template)
        XCTAssertEqual(mine.map(\.title), ["Your works", "Others"])
        XCTAssertEqual(mine.map { $0.items.map(\.id) }, [["delta"], ["gamma", "alpha", "beta"]], "a work he hasn't placed comes after, in the library's order")
        // None ticked: one list, all in his order.
        XCTAssertEqual(EveryWork.sections(items, order: .mine, showing: .init(), recent: [], template: .init(others: ["delta", "beta"]))
            .map { $0.items.map(\.id) }, [["delta", "beta", "alpha", "gamma"]])
    }

    func testADropKeepsWhatHeSeesWithTheOneMove() {
        let library = ["a", "b", "c", "d", "e"]
        let none = CommentaryOrder.Template()
        // Up: the works on the verse showed d, b, a (By group); a dropped on d lands before it, and
        // every work gets its place.
        let up = none.dropping("a", onto: "d", shown: ["d", "b", "a"], library: library, crossing: false)
        XCTAssertEqual(up, .init(works: [], others: ["a", "d", "b", "c", "e"]))
        // Down: d dropped on a lands after it.
        let down = none.dropping("d", onto: "a", shown: ["d", "b", "a"], library: library, crossing: false)
        XCTAssertEqual(down.others, ["b", "c", "a", "d", "e"])
        // Across the headings (Your order with works ticked): the dragged work joins the target's list.
        let joined = CommentaryOrder.Template(works: ["b"]).dropping("a", onto: "b", shown: ["b", "a", "d"], library: library, crossing: true)
        XCTAssertEqual(joined, .init(works: ["a", "b"], others: ["c", "d", "e"]))
        let left = CommentaryOrder.Template(works: ["a", "b"]).dropping("b", onto: "d", shown: ["a", "b", "d"], library: library, crossing: true)
        XCTAssertEqual(left, .init(works: ["a"], others: ["c", "d", "b", "e"]))
        // No headings (Oldest first): the dragged work keeps its tick, and only the one move changes
        // an order he has (d dragged down onto b lands after it).
        let kept = CommentaryOrder.Template(works: ["a"]).dropping("d", onto: "b", shown: ["d", "a", "b"], library: library, crossing: false)
        XCTAssertEqual(kept, .init(works: ["a"], others: ["b", "d", "c", "e"]))
        // His order under Oldest first (d, c, b, a showing): a dragged up onto c moves a alone, and
        // dragging it back once his order shows puts every work back.
        let placed = CommentaryOrder.Template(others: ["a", "b", "c", "d"])
        let moved = placed.dropping("a", onto: "c", shown: ["d", "c", "b", "a"], library: library, crossing: false)
        XCTAssertEqual(moved.others, ["b", "a", "c", "d", "e"])
        XCTAssertEqual(moved.dropping("a", onto: "b", shown: ["b", "a", "c", "d"], library: library, crossing: false).others, ["a", "b", "c", "d", "e"])
        // A work the library no longer has keeps its place.
        let gone = CommentaryOrder.Template(works: ["x", "a"]).dropping("c", onto: "b", shown: ["b", "c"], library: library, crossing: false)
        XCTAssertEqual(gone.works, ["x", "a"])
        XCTAssertEqual(gone.others, ["c", "b", "d", "e"])
        XCTAssertEqual(none.dropping("a", onto: "a", shown: ["a"], library: library, crossing: false), none, "dropped on itself, nothing changes")
    }

    /// The branch review: By group shows Your works too, so a drop onto one of them ticks the work
    /// there as under Your order; with no works ticked (recent picks, or one list) nothing crosses.
    func testADropUnderByGroupCrossesYourWorksToo() {
        let items = orderItems()
        let ticked = CommentaryOrder.Template(works: ["beta"])
        XCTAssertTrue(EveryWork.dropCrosses(EveryWork.sections(items, order: .group, showing: .init(), recent: [], template: ticked)))
        XCTAssertTrue(EveryWork.dropCrosses(EveryWork.sections(items, order: .mine, showing: .init(), recent: [], template: ticked)))
        XCTAssertFalse(EveryWork.dropCrosses(EveryWork.sections(items, order: .group, showing: .init(), recent: ["gamma"], template: .init())))
        XCTAssertFalse(EveryWork.dropCrosses(EveryWork.sections(items, order: .mine, showing: .init(), recent: [], template: .init())))
        XCTAssertFalse(EveryWork.dropCrosses(EveryWork.sections(items, order: .oldest, showing: .init(), recent: [], template: ticked)))
    }

    func testTicksMoveWorksBetweenTheTwoLists() {
        let t = CommentaryOrder.Template(works: ["a", "b"], others: ["c", "d"])
        XCTAssertEqual(t.choosing("b", false), .init(works: ["a"], others: ["b", "c", "d"]), "taken out, it stays where it was: just below his works")
        XCTAssertEqual(t.choosing("d", true), .init(works: ["a", "b", "d"], others: ["c"]))
        XCTAssertEqual(t.movingToTop("c"), .init(works: ["c", "a", "b"], others: ["d"]))
        XCTAssertEqual(t.resettingOthers, .init(works: ["a", "b"]))
        XCTAssertEqual(t.full(["e", "a", "c"]), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(CommentaryOrder.Template(works: ["a"], others: ["a", "b"]).others, ["b"], "a work is in one list only")
    }

    func testATemplateWrittenBeforeOthersReadsTheSame() throws {
        let old = try JSONDecoder().decode(CommentaryOrder.Template.self, from: Data(#"{"works":["a","b"]}"#.utf8))
        XCTAssertEqual(old, .init(works: ["a", "b"]))
        XCTAssertEqual(CommentaryOrder.json(old), #"{"works":["a","b"]}"#, "an untouched template is written as it was")
        XCTAssertEqual(CommentaryOrder.json(.init(works: ["a"], others: ["c"])), #"{"others":["c"],"works":["a"]}"#)
        XCTAssertEqual(try JSONDecoder().decode(CommentaryOrder.Template.self, from: Data("{}".utf8)), .init())
    }

    func testSeveralTemplatesEachKeepTheirOwnOrder() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        XCTAssertEqual(actions.commentaryTemplates().map(\.name), ["Your order"], "Your order stands in before there's any")
        try actions.setCommentaryOrder(.init(works: ["john-calvin"], others: ["hodge"]))
        let gospels = try actions.newCommentaryTemplate(named: "  Gospels ", .init(others: ["ryle", "john-calvin"]))
        XCTAssertEqual(gospels.name, "Gospels")
        XCTAssertEqual(actions.commentaryTemplates().map(\.name), ["Your order", "Gospels"])
        XCTAssertEqual(actions.commentaryOrder(gospels.uid).others, ["ryle", "john-calvin"])
        XCTAssertEqual(actions.commentaryOrder().works, ["john-calvin"], "each its own")
        try actions.setCommentaryOrder(.init(others: ["john-calvin", "ryle"]), uid: gospels.uid)
        XCTAssertEqual(actions.commentaryOrder(gospels.uid).others, ["john-calvin", "ryle"])
        try actions.renameCommentaryTemplate(gospels.uid, to: "John")
        XCTAssertEqual(actions.commentaryTemplates().map(\.name), ["Your order", "John"])
        XCTAssertThrowsError(try actions.renameCommentaryTemplate(gospels.uid, to: "  "))

        // Removed: off the list and shown as Your order, but the record stays.
        try actions.removeCommentaryTemplate(gospels.uid)
        XCTAssertEqual(actions.commentaryTemplates().map(\.name), ["Your order"])
        XCTAssertEqual(actions.liveCommentaryTemplate(gospels.uid), CommentaryOrder.mine)
        XCTAssertTrue(actions.commentaryOrder(gospels.uid).isEmpty && actions.commentaryOrder(gospels.uid).others.isEmpty)
        XCTAssertEqual(actions.fetch(CommentaryOrder.self).count, 2, "nothing is deleted")
        XCTAssertThrowsError(try actions.removeCommentaryTemplate(CommentaryOrder.mine), "Your order stays")
        XCTAssertThrowsError(try actions.setCommentaryOrder(.init(others: ["gill"]), uid: gospels.uid), "a write never brings a removed template back")
        XCTAssertThrowsError(try actions.setCommentaryOrder(.init(others: ["gill"]), uid: "never-made"), "nor makes one under an unknown uid")

        // A copy from another device, older or edited later (CloudKit merging a removal and an
        // edit), doesn't bring a removed template back.
        let copy = CommentaryOrder(uid: gospels.uid, name: "Gospels", template: .init(others: ["ryle"]), at: .now.addingTimeInterval(-3600))
        container.mainContext.insert(copy)
        try container.mainContext.save()
        XCTAssertEqual(actions.commentaryTemplates().map(\.name), ["Your order"])
        copy.updatedAt = .now.addingTimeInterval(3600)
        try container.mainContext.save()
        XCTAssertEqual(actions.commentaryTemplates().map(\.name), ["Your order"])
        XCTAssertEqual(actions.removedCommentaryTemplates().map(\.uid), [gospels.uid])
        // A template removed elsewhere while this device still shows it: Your order shows.
        XCTAssertEqual(actions.liveCommentaryTemplate("no-such-template"), CommentaryOrder.mine)
        // Restore is the one way back.
        try actions.restoreCommentaryTemplate(gospels.uid)
        XCTAssertEqual(actions.commentaryTemplates().map(\.uid), [CommentaryOrder.mine, gospels.uid])
        XCTAssertTrue(actions.removedCommentaryTemplates().isEmpty)
        XCTAssertEqual(actions.fetch(CommentaryOrder.self).count, 3, "nothing is deleted")
    }

    func testTemplatesGoInTheArchiveAndComeBackRemovedOnesStayingRemoved() throws {
        let from = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: from.mainContext)
        try actions.setCommentaryOrder(.init(works: ["hodge"], others: ["meyer", "john-calvin"]))
        let gospels = try actions.newCommentaryTemplate(named: "Gospels", .init(others: ["ryle"]))
        let old = try actions.newCommentaryTemplate(named: "Old", .init(others: ["gill"]))
        try actions.removeCommentaryTemplate(old.uid)
        let section = try XCTUnwrap(StudyExport.build(from.mainContext)["commentary_order"] as? [String: Any])
        let rows = try XCTUnwrap(section["orders"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 3, "removed ones go too, so a restore doesn't bring them back")
        XCTAssertEqual(rows.first { $0["id"] as? String == CommentaryOrder.mine }?["others"] as? [String], ["meyer", "john-calvin"])

        let to = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try CommentaryOrders.importRows(section, context: to.mainContext), 3)
        try to.mainContext.save()
        let back = StudyActions(context: to.mainContext)
        XCTAssertEqual(back.commentaryTemplates().map(\.name), ["Your order", "Gospels"])
        XCTAssertEqual(back.commentaryOrder(), .init(works: ["hodge"], others: ["meyer", "john-calvin"]))
        XCTAssertEqual(back.commentaryOrder(gospels.uid).others, ["ryle"])
        XCTAssertEqual(try CommentaryOrders.importRows(section, context: to.mainContext), 0, "the same archive again changes nothing")
        // An archive written before templates (no `others`) leaves the others in the library's order.
        var older = section
        older["orders"] = rows.map { row in row.filter { $0.key != "others" } }
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try CommentaryOrders.importRows(older, context: fresh.mainContext)
        XCTAssertEqual(StudyActions(context: fresh.mainContext).commentaryOrder(), .init(works: ["hodge"]))
    }

    func testYourWorksSyncAsOneRecordTheNewestWinning() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        XCTAssertTrue(actions.commentaryOrder().isEmpty)
        try actions.setCommentaryOrder(.init(works: ["john-calvin"]))
        // A copy another device made before syncing, older: this device's stays the one used.
        container.mainContext.insert(CommentaryOrder(template: .init(works: ["hodge"]), at: .now.addingTimeInterval(-3600)))
        try container.mainContext.save()
        XCTAssertEqual(actions.commentaryOrder().works, ["john-calvin"])
        try actions.setCommentaryOrder(.init(works: []))
        XCTAssertTrue(actions.commentaryOrder().isEmpty)
        XCTAssertEqual(actions.fetch(CommentaryOrder.self).count, 2, "nothing is removed")
    }

    func testYourWorksGoInTheArchiveAndComeBack() throws {
        let from = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try StudyActions(context: from.mainContext).setCommentaryOrder(.init(works: ["hodge", "john-calvin"]))
        from.mainContext.insert(CommentaryOrder(template: .init(works: ["old"]), at: .now.addingTimeInterval(-3600)))
        try from.mainContext.save()
        XCTAssertTrue(Backups.hasStudy(from.mainContext), "a study of your works alone is backed up")
        let section = try XCTUnwrap(StudyExport.build(from.mainContext)["commentary_order"] as? [String: Any])
        let rows = try XCTUnwrap(section["orders"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1, "one row per uid, the newest")
        XCTAssertEqual(rows.first?["works"] as? [String], ["hodge", "john-calvin"])

        let to = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try CommentaryOrders.importRows(section, context: to.mainContext), 1)
        try to.mainContext.save()
        XCTAssertEqual(StudyActions(context: to.mainContext).commentaryOrder().works, ["hodge", "john-calvin"])
        XCTAssertEqual(try CommentaryOrders.importRows(section, context: to.mainContext), 0, "the same archive again changes nothing")
        // A newer change here isn't overwritten by an older archive.
        try StudyActions(context: to.mainContext).setCommentaryOrder(.init(works: ["meyer"]))
        XCTAssertEqual(try CommentaryOrders.importRows(section, context: to.mainContext), 0)
        XCTAssertEqual(StudyActions(context: to.mainContext).commentaryOrder().works, ["meyer"])
        // The verified restore accepts the section.
        XCTAssertNoThrow(try WebImport.preview(try StudyExport.data(from.mainContext), context: to.mainContext))
    }

    func testOldestFirstUsesEachWorksDateAndShortestFirstItsWords() {
        let items = EveryWork.items([
            commentary("late", [(28, 28, "one two three")], licence: "Public domain (1891); a module"),
            commentary("chrysostom", [(28, 28, "one two three four five")], licence: "Public domain (translations, 1888–1889)"),
            commentary("darby", [(28, 28, "one")], licence: "Public domain (Darby died in 1882; the Synopsis 1857–1867)"),
            commentary("undated", [(28, 28, "one two")], licence: "CC BY-SA 4.0"),
        ], place: place, groups: [:])
        XCTAssertEqual(items.map(\.date), ["1891", "c. 390", "d. 1882", nil])
        let oldest = EveryWork.sections(items, order: .oldest, showing: .init(), recent: [])
        XCTAssertEqual(oldest.first?.items.map(\.id), ["chrysostom", "darby", "late", "undated"])
        XCTAssertEqual(oldest.first?.title, "")
        let shortest = EveryWork.sections(items, order: .shortest, showing: .init(), recent: [])
        XCTAssertEqual(shortest.first?.items.map(\.id), ["darby", "undated", "late", "chrysostom"])
        XCTAssertEqual(EveryWork.date(licence: "Public domain (1832–1885). New Testament from…")?.label, "1832–1885")
        XCTAssertEqual(EveryWork.date(licence: "Public domain (Luther, 1520s–1540s)")?.label, "1520s")
    }

    func testCountsAndWorksWithNothingOnTheVerse() {
        let items = EveryWork.items([
            commentary("alpha", [(28, 28, "a")]), commentary("beta", [(28, 30, "b")]),
            commentary("gamma", [(1, 999, "g")]),
            commentary("tyndale", [(26, 26, "t")], earlier: true), commentary("luther", [(21, 22, "l")], earlier: true),
        ], place: place, groups: [:])
        XCTAssertEqual(EveryWork.counts(items).verse, 1)
        XCTAssertEqual(EveryWork.counts(items).passage, 1)
        XCTAssertEqual(EveryWork.counts(items).chapter, 1)
        XCTAssertEqual(EveryWork.nothingHere(items, chapter: 8), "Tyndale (nearest note 8:26), Luther (8:21–22)")
    }

    // MARK: The take

    func testTheTakeIsTheFirstSentencesAboutSoLong() {
        let text = "First short sentence here. Second sentence follows it closely. Third sentence is longer than the others by a little. Fourth."
        // Whole sentences, enough to pass `about` and no more.
        XCTAssertEqual(EveryWork.take(text, verse: 28, chapter: 8, from: 28, about: 40), "First short sentence here. Second sentence follows it closely.")
        XCTAssertEqual(EveryWork.take(text, verse: 28, chapter: 8, from: 28, about: 400), text)
        XCTAssertEqual(EveryWork.take("A note\n\non  two   lines.", verse: 28, chapter: 8, from: 28), "A note on two lines.")
        let long = String(repeating: "word ", count: 200)
        let cut = EveryWork.take(long, verse: 28, chapter: 8, from: 28, about: 50)
        XCTAssertLessThanOrEqual(cut.count, 101)
        XCTAssertTrue(cut.hasSuffix("…"))
    }

    func testHeadingsAndLoneHeadWordsArePassedOver() {
        XCTAssertTrue(EveryWork.lead("ROMANS CHAPTER 8. Introduction. There is now a first real sentence here.").hasPrefix("There is now"))
        XCTAssertTrue(EveryWork.lead("therefore. In his providence, a made-up sentence follows.").hasPrefix("In his providence"))
        XCTAssertTrue(EveryWork.lead("VIII. A section's opening sentence in the work.").hasPrefix("A section's"))
        XCTAssertEqual(EveryWork.lead("VIII. Short."), "VIII. Short.", "nothing left worth showing: as it was")
        XCTAssertEqual(EveryWork.lead("A plain sentence of the note. Another."), "A plain sentence of the note. Another.")
        // A section of a passage's note found by its "v. 28".
        let henry = "Two privileges. I. The help of the Spirit, v. 26. More on that. II. Providence for good, v. 28. It might be objected that much."
        XCTAssertTrue(EveryWork.take(henry, verse: 28, chapter: 8, from: 26, about: 20).hasPrefix("It might be objected"))
    }

    func testAPassagesNoteOpensAtTheVersesOwnHead() {
        let passage = "26. The first verse's words. 27. The second's. 28. And we know, etc. The part on the verse. 29. The next."
        XCTAssertTrue(EveryWork.take(passage, verse: 28, chapter: 8, from: 26, about: 30).hasPrefix("And we know"), "from the head, without the bare number")
        XCTAssertFalse(EveryWork.take(passage, verse: 28, chapter: 8, from: 26, about: 30).contains("first verse"))
        let verseWord = "Opening on the section. Verse 28 is the turn: what follows. More."
        XCTAssertTrue(EveryWork.take(verseWord, verse: 28, chapter: 8, from: 26, about: 20).hasPrefix("Verse 28 is the turn"))
        let reference = "Comfort in trials. Romans 8:28 says it plainly. Then more."
        XCTAssertTrue(EveryWork.take(reference, verse: 28, chapter: 8, from: 18, about: 20).hasPrefix("Romans 8:28 says"))
        // A note starting on the verse keeps its opening; "8:280" and "28.5" are not the verse.
        XCTAssertTrue(EveryWork.take("Before. 28. Opening. More.", verse: 28, chapter: 8, from: 28, about: 5).hasPrefix("Before."))
        XCTAssertNil(EveryWork.partOn(28, chapter: 8, in: "Nothing here but 8:280 and 128. Things."))
    }

    // MARK: Read ticks

    func testReadTicksChangeOneRecordAndTheNewestWins() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        XCTAssertEqual(actions.commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), [])
        try actions.setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "john-calvin", read: true)
        try actions.setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "hodge", read: true)
        XCTAssertEqual(actions.commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), ["john-calvin", "hodge"])
        try actions.setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "hodge", read: false)
        XCTAssertEqual(actions.commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), ["john-calvin"])
        XCTAssertEqual(actions.fetch(CommentaryRead.self).count, 2, "unmarking changes the record, never removes it")
        XCTAssertEqual(actions.commentaryReads(book: "Romans", chapter: 8, start: 28, end: 30), [], "other verses keep their own")
        // Two devices made the same record before syncing: the newest change wins.
        let older = CommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "hodge", read: true, at: .now.addingTimeInterval(-600))
        container.mainContext.insert(older)
        try container.mainContext.save()
        XCTAssertEqual(actions.commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), ["john-calvin"])
        let newer = CommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "hodge", read: true, at: .now.addingTimeInterval(600))
        container.mainContext.insert(newer)
        try container.mainContext.save()
        XCTAssertEqual(actions.commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), ["john-calvin", "hodge"])
    }

    // MARK: Where they differ

    let questions = [
        Differences.Question(question: "What does all things take in?", answers: [
            .init(answer: "Troubles only", works: [.init(source: "alpha", quote: "speaks only of TROUBLES here"),
                                                     .init(source: "beta", quote: "a quote beta never wrote")]),
            .init(answer: "Even sin", works: [.init(source: "gamma", quote: "even sin, Satan, all")]),
        ]),
        Differences.Question(question: "One answer left?", answers: [
            .init(answer: "Yes", works: [.init(source: "alpha", quote: "speaks only of troubles")]),
            .init(answer: "No", works: [.init(source: "missing", quote: "a work with nothing here")]),
        ]),
    ]

    func note(_ id: String, _ text: String) -> Differences.Note { Differences.Note(id: id, text: text) }

    func testOnlyQuotesInTheWorksNotesAreShown() {
        let found = Differences.Found(questions: questions, madeBy: "claude-opus-5-5", madeOn: "2026-10-15")
        let notes = ["alpha": [note("a1", "Another note entirely."), note("a2", "Paul  speaks only of “troubles” here? No: speaks only of troubles here.")],
                     "beta": [note("b1", "Beta's own words.")], "gamma": [note("g1", "Not affliction only, but even sin,\nSatan, all.")]]
        let checked = Differences.checked(found, notes: notes)
        XCTAssertEqual(checked?.questions.map(\.question), ["What does all things take in?"], "a question needs two answers left")
        XCTAssertEqual(checked?.questions.first?.answers.map { $0.works.map(\.source) }, [["alpha"], ["gamma"]],
                       "a quote not in the work's words drops that work")
        XCTAssertEqual(checked?.questions.first?.answers.first?.works.first?.comment, "a2", "the note the quote is in, for its card")
        XCTAssertNil(Differences.checked(found, notes: ["beta": [note("b1", "Beta's own words.")]]))
        XCTAssertNil(Differences.checked(Differences.Found(questions: [.init(question: "Short", answers: [
            .init(answer: "a", works: [.init(source: "alpha", quote: "only")]),
            .init(answer: "b", works: [.init(source: "gamma", quote: "sin")])])], madeBy: "", madeOn: ""), notes: notes),
                     "quotes under eight characters prove nothing")
        XCTAssertEqual(Differences.normalized("“Quoted”  — and ‘so’\n on"), "\"quoted\" - and 'so' on")
    }

    /// Two notes are never run together: a quote across where one ends and the next begins isn't in
    /// either (Codex review, 2026-10-15).
    func testAQuoteAcrossTwoNotesIsRefused() {
        let found = Differences.Found(questions: [.init(question: "Q?", answers: [
            .init(answer: "Across", works: [.init(source: "alpha", quote: "human nature alone")]),
            .init(answer: "Inside", works: [.init(source: "gamma", quote: "even sin, Satan")]),
        ])], madeBy: "", madeOn: "")
        let notes = ["alpha": [note("a1", "It begins with the human"), note("a2", "nature alone is not enough")],
                     "gamma": [note("g1", "even sin, Satan, all")]]
        XCTAssertNil(Differences.checked(found, notes: notes), "the across quote drops alpha, leaving one answer")
    }

    /// The stack checks a work's quotes against the notes its card shows: not a nearest earlier
    /// note, nor a passage the card left for a note on the verse alone (Codex review, 2026-10-15).
    func testQuotesAreCheckedOnlyAgainstWhatTheCardsShow() {
        let items = EveryWork.items([
            commentary("alpha", [(26, 28, "The passage words about adoption here."), (28, 28, "The verse alone words here.")]),
            commentary("delta", [(26, 26, "Earlier words about the Spirit here.")], earlier: true),
            commentary("zeta", [(28, 28, "First sermon note."), (28, 28, "Second sermon note with the quote inside.")]),
        ], place: place, groups: [:])
        let notes = EveryWork.notes(items)
        XCTAssertEqual(notes["alpha"]?.map { $0.text }, ["The verse alone words here."])
        XCTAssertNil(notes["delta"], "no earlier note stands for the verse")
        XCTAssertEqual(notes["zeta"]?.count, 2)
        let found = Differences.Found(questions: [.init(question: "Q?", answers: [
            .init(answer: "A", works: [.init(source: "alpha", quote: "passage words about adoption")]),
            .init(answer: "B", works: [.init(source: "delta", quote: "Earlier words about the Spirit")]),
            .init(answer: "C", works: [.init(source: "zeta", quote: "with the quote inside")]),
            .init(answer: "D", works: [.init(source: "alpha", quote: "verse alone words")]),
        ])], madeBy: "", madeOn: "")
        let checked = Differences.checked(found, notes: notes)
        XCTAssertEqual(checked?.questions.first?.answers.map { $0.answer }, ["C", "D"])
        XCTAssertEqual(checked?.questions.first?.answers.first?.works.first?.comment, items[2].comments[1].id, "Spurgeon's second note")
    }

    func testDifferencesAreReadForExactlyTheVerses() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-differ-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(Differences.on(place, folder: folder), "no file, nothing")
        let json = String(decoding: try JSONEncoder().encode(questions), as: UTF8.self).replacingOccurrences(of: "'", with: "''")
        try sqlite(folder.appending(path: Differences.fileName), """
            CREATE TABLE differences(book TEXT, chapter INTEGER, start INTEGER, end INTEGER, questions TEXT, made_by TEXT, made_on TEXT);
            INSERT INTO differences VALUES('Romans', 8, 28, 28, '\(json)', 'claude-opus-5-5', '2026-10-15');
            INSERT INTO differences VALUES('Romans', 8, 29, 29, 'not json', 'x', 'y');
            """)
        XCTAssertEqual(Differences.on(place, folder: folder)?.questions.count, 2)
        XCTAssertEqual(Differences.on(place, folder: folder)?.madeBy, "claude-opus-5-5")
        XCTAssertNil(Differences.on(VersePlace(book: "Romans", chapter: 8, start: 28, end: 30), folder: folder))
        XCTAssertNil(Differences.on(VersePlace(book: "Romans", chapter: 8, start: 29, end: 29), folder: folder), "unreadable questions are none")
        XCTAssertTrue(ReferenceSync.files.contains(Differences.fileName), "they reach the iPad and iPhone")
    }

    func testAQuoteIsFoundToMarkItInTheText() {
        let text = "He said: Paul speaks here only of adversities, as though he had said."
        let range = Differences.range(of: "paul speaks here only of adversities", in: text)
        XCTAssertEqual(range.map { String(text[$0]) }, "Paul speaks here only of adversities")
        let spaced = Differences.range(of: "Paul speaks here only", in: "Paul  speaks here\nonly of them")
        XCTAssertEqual(spaced.map { String("Paul  speaks here\nonly of them"[$0]) }, "Paul  speaks here\nonly")
        XCTAssertNil(Differences.range(of: "not there", in: text))
        // The whole quote, not its first and last words (Codex review, 2026-10-15).
        let two = "Paul speaks only briefly. Paul  explains this here only."
        XCTAssertEqual(Differences.range(of: "Paul explains this here only", in: two).map { String(two[$0]) }, "Paul  explains this here only")
        let curly = "He wrote “All things” plainly."
        XCTAssertEqual(Differences.range(of: "\"all things\" plainly", in: curly).map { String(curly[$0]) }, "“All things” plainly")
    }

    // MARK: Read ticks in the archive

    /// A backup carries every read record (unmarked ones too), and a restore brings them back, the
    /// newest change winning (Codex review, 2026-10-15).
    func testReadTicksGoInTheArchiveAndComeBack() throws {
        let from = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: from.mainContext)
        XCTAssertFalse(Backups.hasStudy(from.mainContext))
        try actions.setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "john-calvin", read: true)
        try actions.setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "hodge", read: true)
        try actions.setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "hodge", read: false)
        // A copy two devices made before syncing: one row in the archive, the newest.
        from.mainContext.insert(CommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "john-calvin", read: false,
                                               at: .now.addingTimeInterval(-3600)))
        try from.mainContext.save()
        XCTAssertTrue(Backups.hasStudy(from.mainContext), "a study of read ticks alone is backed up")
        let section = try XCTUnwrap(StudyExport.build(from.mainContext)["commentary_reads"] as? [String: Any])
        let rows = try XCTUnwrap(section["reads"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.compactMap { $0["read"] as? Bool }), Set([true, false]))

        let to = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try CommentaryReads.importRows(section, context: to.mainContext), 2)
        try to.mainContext.save()
        XCTAssertEqual(StudyActions(context: to.mainContext).commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), ["john-calvin"])
        XCTAssertEqual(try CommentaryReads.importRows(section, context: to.mainContext), 0, "the same archive again changes nothing")
        // A newer change here isn't overwritten by an older archive.
        try StudyActions(context: to.mainContext).setCommentaryRead(book: "Romans", chapter: 8, start: 28, end: 28, source: "john-calvin", read: false)
        XCTAssertEqual(try CommentaryReads.importRows(section, context: to.mainContext), 0)
        XCTAssertEqual(StudyActions(context: to.mainContext).commentaryReads(book: "Romans", chapter: 8, start: 28, end: 28), [])
        // The verified restore accepts the section.
        let data = try StudyExport.data(from.mainContext)
        XCTAssertNoThrow(try WebImport.preview(data, context: to.mainContext))
    }

    // MARK: At a glance

    func word(_ strong: String, _ original: String, gloss: String = "x", position: Int) -> ReferenceData.Word {
        ReferenceData.Word(verse: 28, position: position, language: "G", original: original, translit: "", gloss: gloss,
                           strong: strong, grammar: "", lemma: "", lexicalGloss: "")
    }

    func testTheWordsThatCarryAVerse() {
        let words = [word("G1492", "Οἴδαμεν", position: 1), word("G1161", "δὲ", position: 2), word("G3754", "ὅτι", position: 3),
                     word("G3588", "τοῖς", gloss: "<the>", position: 4), word("G0025", "ἀγαπῶσιν", position: 5),
                     word("G3588", "τὸν", gloss: "<the>", position: 6), word("G3956", "πάντα", position: 7),
                     word("G3588", "τοῖς", position: 8), word("G0025", "ἀγαπῶσιν", position: 9)]
        XCTAssertEqual(VerseGlance.carrying(words).map(\.original), ["Οἴδαμεν", "δὲ", "ἀγαπῶσιν", "πάντα"],
                       "articles and the like left out, each word once")
    }

    func testGatheredGroupsBecomeSectionsWithCounts() {
        let page = Citations.Open.page(.hymns)
        let groups = [
            // Lane reshelving: his own writing is Mine, first; his vault's books and sermons join the
            // Books and Sermons groups.
            Citations.Group(id: "mine", name: "Mine", icon: "", entries: [
                .init(id: "v2", name: "Research", byline: "Mine", count: 1, items: [.init(id: "i2", title: "Step11", open: page)]),
            ]),
            Citations.Group(id: "sermons", name: "Sermons", icon: "", entries: [
                .init(id: "v1", name: "Example Bible Chapel", byline: "Sermons", count: 19, items: [.init(id: "i1", title: "The Empty Tomb", detail: "2026-04-05", open: page)]),
                .init(id: "s1", name: "Preached on these verses", count: 1, items: [.init(id: "i4", title: "The True Christian's Blessedness", detail: "No. 159", open: page)]),
            ]),
            Citations.Group(id: "books", name: "Books", icon: "", entries: [
                .init(id: "v3", name: "Prayer", byline: "Timothy Keller", count: 3, items: [.init(id: "i3", title: "Rules for Prayer", open: page)]),
                .init(id: "b1", name: "Institutes", count: 2, open: page)]),
            Citations.Group(id: "fathers", name: "Fathers", icon: "", entries: [
                .init(id: "f1", name: "Augustine of Hippo", count: 26, items: [.init(id: "i5", title: "Letter CII", open: page)], year: 430)]),
            Citations.Group(id: "confessions", name: "Confessions", icon: "", entries: [
                .init(id: "c1", name: "Westminster Confession of Faith", count: 3, items: [.init(id: "i6", title: "5.7 Of Providence", open: page)])]),
        ]
        let lines = VerseGlance.lines(groups)
        XCTAssertEqual(lines[.sermons]?.count, 20, "the vault's sermons and Spurgeon's together")
        XCTAssertEqual(lines[.sermons]?.lines.map(\.title), ["The Empty Tomb", "The True Christian's Blessedness"])
        XCTAssertEqual(lines[.sermons]?.lines.first?.detail, "Example Bible Chapel · 2026-04-05 · 19 here")
        XCTAssertEqual(lines[.books]?.count, 2, "the vault's books and the classic books together, by work")
        XCTAssertEqual(lines[.fathers]?.lines.first?.detail, "AD 430 · 26")
        XCTAssertEqual(lines[.fathers]?.lines.first?.open, page, "a writer opens at the place in his works")
        XCTAssertEqual(lines[.confessions]?.count, 1)
        XCTAssertNil(lines[.dictionaries])
        XCTAssertEqual(VerseGlance.vaultNotes(groups).map(\.title), ["Step11"], "his own study notes join his notes")
        let tiles = VerseGlance.tiles(words: 7, works: 37, notes: 1, lines: lines)
        XCTAssertEqual(tiles.map(\.section), VerseGlance.Section.allCases, "every kind")
        XCTAssertFalse(tiles.contains { $0.section.rawValue == "crossrefs" }, "the cross references are the band's, above At a glance")
        XCTAssertEqual(tiles.map(\.count), [7, 37, 1, 20, 1, 1, 2, 0])
    }

    func testEachQuoteJumpIsItsOwn() {
        let a = EveryWorkMark(quote: "with the quote inside", comment: "28-28-0-Second")
        let b = EveryWorkMark(quote: "with the quote inside", comment: "28-28-0-Second")
        XCTAssertNotEqual(a, b, "the same quote clicked twice is two jumps, so the card turns to its note again")
    }

    func testTheNotesTileCountsEveryVaultNote() {
        let page = Citations.Open.page(.hymns)
        let groups = [Citations.Group(id: "mine", name: "Mine", icon: "", entries: [
            .init(id: "v1", name: "Research", byline: "Mine", count: 4,
                  items: (1...4).map { .init(id: "i\($0)", title: "Note \($0)", open: page) }),
        ])]
        XCTAssertEqual(VerseGlance.vaultNotes(groups).count, 3, "three shown")
        XCTAssertEqual(VerseGlance.vaultNotes(groups, most: .max).count, 4, "all four counted")
    }

    func testTheCommentariesLinesPutHisPicksFirst() {
        let items = EveryWork.items([
            commentary("alpha", [(28, 28, "a")]), commentary("beta", [(28, 28, "b")]),
            commentary("delta", [(26, 26, "d")], earlier: true), commentary("gamma", [(28, 30, "g")]),
        ], place: place, groups: [:])
        XCTAssertEqual(VerseGlance.firstWorks(items, recent: ["gamma", "delta"], most: 3).map(\.id), ["gamma", "alpha", "beta"])
    }

    /// SIL's translator's notes (thick with Greek and Hebrew) never fill At a glance's rows unless
    /// he picked them; the author asked for cross references over Greek (lane content-wiring).
    func testTranslatorsNotesStayOutOfAtAGlanceUnlessPicked() {
        let items = EveryWork.items([
            commentary("sil-translators-notes", [(28, 28, "s")]), commentary("alpha", [(28, 28, "a")]),
            commentary("beta", [(28, 30, "b")]),
        ], place: place, groups: [:])
        XCTAssertEqual(VerseGlance.firstWorks(items, recent: []).map(\.id), ["alpha", "beta"])
        XCTAssertEqual(VerseGlance.firstWorks(items, recent: ["beta"]).map(\.id), ["beta", "alpha"])
        // Picked (his works or a recent pick), it shows like any other.
        XCTAssertEqual(VerseGlance.firstWorks(items, recent: ["sil-translators-notes"]).map(\.id),
                       ["sil-translators-notes", "alpha", "beta"])
        // Every work still has its card.
        XCTAssertEqual(EveryWork.sections(items, order: .mine, showing: .init(), recent: []).flatMap(\.items).count, 3)
    }

    /// The works added on 2026-11-21 have their dates whatever their licence says.
    func testTheNewWorksHaveTheirDates() {
        let expected: [String: (String, Int)] = [
            "biblica": ("2023", 2023), "sil-translators-notes": ("2024", 2024), "tgc": ("2019–2023", 2019),
            "garland": ("2004–2026", 2004), "macdonald-ot-digest": ("1981", 1981),
            "rossier": ("1880s–1920s", 1880), "dennett": ("1883–1919", 1883),
        ]
        for (id, date) in expected {
            let found = EveryWork.written(source(id, licence: ""))
            XCTAssertEqual(found?.label, date.0, id)
            XCTAssertEqual(found?.year, date.1, id)
        }
        // Rossier and Dennett by when they wrote, not when they died.
        XCTAssertEqual(EveryWork.written(source("dennett", licence: "Public domain (Dennett died in 1914)"))?.year, 1883)
    }

    private func sqlite(_ url: URL, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    // MARK: Everything beside the text (lane Everything beside)

    func testEverythingIsAModeOnlyBesideTheText() {
        XCTAssertEqual(EveryWork.Mode.read("everything", beside: true), .everything)
        XCTAssertEqual(EveryWork.Mode.read("everything", beside: false), .every,
                       "the study column has Notes › Context's Everything one tab over: no second copy")
        XCTAssertEqual(EveryWork.Mode.offered(beside: true), [.glance, .every, .everything])
        XCTAssertEqual(EveryWork.Mode.offered(beside: false), [.glance, .every])
        XCTAssertEqual(EveryWork.Mode.read("glance", beside: false), .glance)
        XCTAssertEqual(EveryWork.Mode.read("every", beside: true), .every)
    }

    func testANarrowHeadsShortNamesAreTheOnesItHadBefore() {
        // The screen walk: "Glance · Every · One" stayed one tap each in a narrow head before the lane.
        XCTAssertEqual(EveryWork.Mode.offered(beside: false).map(\.shortTitle), ["Glance", "Every"])
        XCTAssertEqual(EveryWork.Mode.offered(beside: true).map(\.shortTitle), ["Glance", "Every", "Everything"])
    }

    func testAnUnknownSavedModeReadsAsThePlacesStart() {
        XCTAssertEqual(EveryWork.Mode.read("", beside: true), .glance)
        XCTAssertEqual(EveryWork.Mode.read("a later version's", beside: true), .glance)
        XCTAssertEqual(EveryWork.Mode.read("a later version's", beside: false), .every)
    }

    func testOnlyEverySourceShowsTheCardsControlsAndTheOthersGather() {
        XCTAssertEqual(EveryWork.Mode.allCases.filter(\.showsCardControls), [.every])
        XCTAssertEqual(EveryWork.Mode.allCases.filter(\.gathers), [.glance, .everything])
    }

    func testTheCountLineTellsTheThreeModesApart() {
        XCTAssertEqual(EveryWork.Mode.glance.countLine(shown: 41, read: 3, library: 75), "the first of each kind")
        XCTAssertEqual(EveryWork.Mode.every.countLine(shown: 41, read: 3, library: 75), "41 commentaries · 3 read")
        XCTAssertEqual(EveryWork.Mode.every.countLine(shown: 1, read: 0, library: nil), "1 commentary · 0 read")
        XCTAssertEqual(EveryWork.Mode.everything.countLine(shown: 41, read: 3, library: 75), "the whole library · 75 works")
        XCTAssertEqual(EveryWork.Mode.everything.countLine(shown: 41, read: 3, library: 1), "the whole library · 1 work")
        XCTAssertEqual(EveryWork.Mode.everything.countLine(shown: 41, read: 3, library: nil), "the whole library", "while it gathers")
        let lines = Set(EveryWork.Mode.allCases.map { $0.countLine(shown: 41, read: 3, library: 75) })
        XCTAssertEqual(lines.count, 3, "no two modes say the same")
        let page = Citations.Open.page(.hymns)
        let groups = [
            Citations.Group(id: "books", name: "Books", icon: "", entries: [.init(id: "b1", name: "Institutes", count: 2, open: page),
                                                                         .init(id: "b2", name: "Prayer", count: 3, open: page)]),
            Citations.Group(id: "sermons", name: "Sermons", icon: "", entries: [.init(id: "s1", name: "Preached on these verses", count: 19, open: page)]),
        ]
        XCTAssertEqual(EveryWork.libraryWorks(groups), 3, "works, not places")
        XCTAssertEqual(EveryWork.libraryWorks([]), 0)
    }

    func testAllNShowsOnlyWhenACardHasMoreThanItsLines() {
        XCTAssertEqual(VerseGlance.allCount(count: 23, shown: 4), 23, "Books · 23 with four lines was a dead end")
        XCTAssertNil(VerseGlance.allCount(count: 4, shown: 4))
        XCTAssertNil(VerseGlance.allCount(count: 2, shown: 2))
        XCTAssertEqual(VerseGlance.allCount(count: 20, shown: 2), 20, "two collections holding twenty sermons")
    }

    func testEachCardsAllNOpensItsOwnEverythingGroups() {
        XCTAssertEqual(VerseGlance.everythingGroups(.books), ["books"])
        XCTAssertEqual(VerseGlance.everythingGroups(.sermons), ["sermons"])
        XCTAssertEqual(VerseGlance.everythingGroups(.fathers), ["fathers"])
        XCTAssertEqual(VerseGlance.everythingGroups(.confessions), ["confessions"])
        XCTAssertEqual(VerseGlance.everythingGroups(.dictionaries), ["dictionary", "topics"], "one card, two groups: lands on Dictionaries with Topics open too")
        for section in [VerseGlance.Section.words, .works, .notes] {
            XCTAssertEqual(VerseGlance.everythingGroups(section), [], "\(section.rawValue) isn't the gathering's")
        }
        // Every section the gathering fills has somewhere to land.
        let page = Citations.Open.page(.hymns)
        let filled = VerseGlance.lines(["sermons", "books", "fathers", "confessions", "dictionary", "topics"].map {
            Citations.Group(id: $0, name: $0, icon: "", entries: [.init(id: $0, name: $0, count: 1, open: page)])
        })
        for section in filled.keys {
            XCTAssertFalse(VerseGlance.everythingGroups(section).isEmpty, "\(section.rawValue) has an All N that lands")
        }
    }
}
