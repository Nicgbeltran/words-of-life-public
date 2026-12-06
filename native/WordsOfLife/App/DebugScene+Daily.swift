import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

#if DEBUG
/// Debug steps for the hymn books, Robertson's Harmony and the daily readings (docs/native-plan.md
/// decision 67), kept apart from DebugScene.swift:
///   hymnquery=TEXT    the Hymns page opens with this in its field ("Little Flock 123"); then library=hymns
///   hymnbook=ID       the hymn book chosen on the Hymns page (little-flock-1881, scottish-psalter…; "" all)
///   harmony[=ID]      open the Harmony of the Gospels, or one section ("harmony=72")
///   daybyday[=N]      start Day by Day, N days ago (0: today), as the Today page's sheet does
///   devotional=ID     the devotional chosen on Today (spurgeon, daily-light, faiths-checkbook)
///   tags=A|B|…        tags with these names on the first note (a scratch study only)
///   today-page        with WOL_SNAPSHOT, the redesign's Today (docs/redesign.md, lane 1) into
///                     today-page.png (wide: two columns) and today-page-narrow.png (one column),
///                     and -dark: on the Mac in an off-screen window, its controls drawn; on iOS by
///                     ImageRenderer (pickers and menus draw blank there)
///   rail              with WOL_SNAPSHOT, on the Mac, the sidebar alone into rail.png and rail-dark.png
///                     (the window render leaves the sidebar out). On the iPad, `WOL_SIDEBAR=1` starts
///                     with the sidebar showing and keeps it (RootView), for a simulator's screenshot.
/// With WOL_SNAPSHOT: hymns-lookup.png (the Hymns page with "Little Flock 123", or the hymnquery),
/// harmony.png (§ 72, or the section open, at the Mac sheet's width) and today-daily.png (the
/// devotional and reading cards, Day by Day's day under its plan), and daily-content.txt.
extension DebugScene {
    static var hymnQuery = ""

    static func dailyContentStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case let q where q.hasPrefix("hymnquery="): hymnQuery = String(q.dropFirst(10))
        case let b where b.hasPrefix("hymnbook="): AppModel.viewDefaults.set(String(b.dropFirst(9)), forKey: "nativeHymnBook")
        case "harmony": model.libraryOpening = .harmony(nil)
        case let h where h.hasPrefix("harmony="): model.libraryOpening = .harmony(String(h.dropFirst(8)))
        case let d where d == "daybyday" || d.hasPrefix("daybyday="):
            guard Store.isScratch else { model.problem = "daybyday needs a scratch WOL_STORE_DIR with sync off"; return true }
            let ago = Int(d.dropFirst(9)) ?? 0
            model.save {
                try model.actions.startDayByDay(books: model.books, calendar: model.openLibrary.calendar(Daily.koechlin),
                                                start: Day.adding(-ago, to: model.today))
            }
        case let d where d.hasPrefix("devotional="): AppModel.viewDefaults.set(String(d.dropFirst(11)), forKey: "nativeDevotional")
        // A books plan ("booksplan=Romans,10": Romans over 10 days), as Books of your choosing… starts one
        // (lane daily-plain's Add 30 days preview).
        case let b where b.hasPrefix("booksplan="):
            guard Store.isScratch else { model.problem = "booksplan needs a scratch WOL_STORE_DIR with sync off"; return true }
            let parts = b.dropFirst(10).split(separator: ",").map(String.init)
            model.save {
                try model.actions.startPlan(kind: "custom", books: model.books, custom: [parts.first ?? "Romans"],
                                            days: Int(parts.dropFirst().first ?? "") ?? 10, today: model.today)
            }
        // A made-up kept word with review on (lane my-words' UI tests): ἀγαπάω from Romans 8:28.
        case "mywords-seed":
            guard Store.isScratch else { model.problem = "mywords-seed needs a scratch WOL_STORE_DIR with sync off"; return true }
            model.save {
                try model.actions.keepWord(strong: "G25", lemma: "ἀγαπάω", at: WordAt(book: "Romans", chapter: 8, verse: 28))
                try model.actions.reviewWord("G25", on: true, today: model.today)
            }
        // Tags with these names on the study's first note ("tags=grace|the sovereignty of God…"), for
        // Browse's Tags row on the iPhone (W1-89).
        case let t where t.hasPrefix("tags="):
            guard Store.isScratch else { model.problem = "tags needs a scratch WOL_STORE_DIR with sync off"; return true }
            guard let note = model.actions.fetch(Note.self).first(where: { $0.deletedAt == nil }) else { return true }
            model.save {
                for name in t.dropFirst(5).split(separator: "|") { try model.actions.addTag(String(name), to: "note", note.uid) }
            }
        case "today-page": await renderToday(model)
        case "rail": await renderRail(model)
        default: return false
        }
        return true
    }

    /// The redesign's Today page (TodayPage.swift) at a wide, a tile's (decision 191) and a narrow width.
    static func renderToday(_ model: AppModel) async {
        guard let path = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] else { return }
        let dir = URL(fileURLWithPath: path)
        let widths: [(name: String, width: CGFloat)] = [("today-page", 1180), ("today-page-tile", 830), ("today-page-narrow", 560)]
        for (name, width) in widths {
            // Without its scroll view (which draws blank off-screen), cut off at the bottom.
            let page = VStack(spacing: 0) {
                TodayPage(width: width).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .background(Theme.deskStyle)
            #if os(macOS)
            await render(page.environment(model).defaultAppStorage(AppModel.viewDefaults), size: CGSize(width: width, height: 1700),
                         name: name, into: dir)
            #else
            render(name, page, model, dir, width: width, height: 1700)
            #endif
        }
    }

    /// The sidebar alone, as the window's sidebar column draws it (DebugAway's off-screen window).
    static func renderRail(_ model: AppModel) async {
        #if os(macOS)
        guard let path = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] else { return }
        let rail = LibrarySidebar(searching: .constant(false))
            .listStyle(.sidebar)
            .environment(model)
            .defaultAppStorage(AppModel.viewDefaults)
        await render(rail, size: CGSize(width: 250, height: 1500), name: "rail", into: URL(fileURLWithPath: path))
        #endif
    }

    /// What the lane's pages show, drawn off-screen, and summary lines.
    static func dailyContentHosted(_ model: AppModel, into dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lib = model.openLibrary
        var lines: [String] = []
        let query = hymnQuery.isEmpty ? "Little Flock 123" : hymnQuery
        lines.append("hymn books: " + lib.hymnCollections().map { "\($0.short) \($0.rows)" }.joined(separator: ", "))
        lines.append("hymns “\(query)”: " + lib.hymns(matching: query).map { "\($0.collection) \($0.number) \($0.title) (\($0.metre))" }.joined(separator: " | "))
        let here = lib.hymns(book: model.location.book, chapter: model.location.chapter, start: 1, end: 999)
        lines.append("hymns on \(model.location.book) \(model.location.chapter): " + here.map { "\($0.collection) \($0.number) \($0.title)" }.joined(separator: " | "))
        var section = "72"
        if case .harmony(let id?)? = model.libraryOpening { section = id }
        if let detail = lib.harmonySection(section) {
            let columns = detail.section.refs.map { r -> String in
                let verses = OpenLibrary.verses(of: r) { model.library.verses($0, $1, $2, $3, $4) }
                return "\(r.label) (\(verses.count) verses)"
            }
            lines.append("harmony § \(detail.section.label) \(detail.section.title): " + columns.joined(separator: ", "))
        }
        lines.append("harmony for John 6:5: " + lib.harmonySections(book: "John", chapter: 6, start: 5, end: 5).map { "§ \($0.label)" }.joined(separator: ", "))
        for plan in model.actions.fetch(ReadingPlan.self) where plan.kind == Daily.koechlin {
            let index = Day.between(plan.startOn, model.today)
            let key = Daily.koechlinKey(index) ?? "-"
            lines.append("day by day: day \(index + 1), \(key) \(Daily.koechlinLabel(key)): " + (lib.dayByDay(key).map { "\($0.printed); \($0.comment.first?.prefix(60) ?? "")" } ?? "none"))
        }
        if let today = lib.devotional(day: String(model.today.suffix(5))) {
            lines.append("devotionals today: " + today.sources.map(\.short).joined(separator: ", ")
                         + "; Faith’s Checkbook: " + (today.readings.first { $0.source == "faiths-checkbook" }?.title ?? "none"))
        }
        render("hymns-lookup", VStack(alignment: .leading) { HymnsPage(query: query); Spacer(minLength: 0) }.padding(18), model, dir, width: 640, height: 1200)
        render("harmony", VStack(alignment: .leading) { HarmonySectionPage(id: section, close: {}); Spacer(minLength: 0) }.padding(18),
               model, dir, width: 1100, height: 1500)
        render("today-daily", VStack(alignment: .leading, spacing: 16) { DevotionalCard(); ReadingCard(); Spacer(minLength: 0) }.padding(18),
               model, dir, width: 420, height: 1500)
        try? lines.joined(separator: "\n").write(to: dir.appending(path: "daily-content.txt"), atomically: true, encoding: .utf8)
    }

    private static func render<V: View>(_ name: String, _ view: V, _ model: AppModel, _ dir: URL, width: CGFloat, height: CGFloat) {
        for dark in [false, true] {
            let framed = view.environment(model).frame(width: width, height: height, alignment: .top).clipped()
                .background(dark ? Color.black : Color.white)
                .environment(\.colorScheme, dark ? .dark : .light)
                .defaultAppStorage(AppModel.viewDefaults)
            let renderer = ImageRenderer(content: framed)
            renderer.scale = 2
            #if os(macOS)
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            #else
            guard let png = renderer.uiImage?.pngData() else { continue }
            #endif
            try? png.write(to: dir.appending(path: "\(name)\(dark ? "-dark" : "").png"))
        }
    }
}
#endif
