import Foundation
import SwiftUI

#if DEBUG
/// Synthetic prayer scenes only, refusing a syncing or non-scratch study.
/// WOL_STORE_DIR=<scratch>, WOL_DEMO=prayer-today|prayer-page[,prayer-prayed,prayer-views]
/// prayer-resume opens the page without seeding or ticking anything (cold-relaunch UI test).
/// WOL_PRAYER_ZONE=<IANA zone> defaults to UTC; WOL_SNAPSHOT writes the artboards below.
/// WOL_PRAYER_INTRODUCTION=show|hide seeds the scratch copy's dismissible introduction.
/// Mac: WOL_MAC_WINDOW=1440x1000; iPad/iPhone: the normal scene or WOL_WINDOW.
extension DebugScene {
    static func prayerStep(_ step: String, _ model: AppModel) async -> Bool {
        guard ["prayer-fixture", "prayer-today", "prayer-page", "prayer-resume", "prayer-prayed", "prayer-views", "prayer-shared-reading-route"].contains(step) else { return false }
        guard Store.isScratch else {
            model.problem = "Prayer debug scenes require a scratch WOL_STORE_DIR with sync off"
            return true
        }
        do {
            switch step {
            case "prayer-fixture", "prayer-today", "prayer-page":
                try seedPrayers(model)
                if step == "prayer-today" { model.showToday() }
                if step == "prayer-page" { model.showPrayer() }
            case "prayer-resume": model.showPrayer()
            case "prayer-shared-reading-route":
                // A synthetic book-only surface deliberately has no ReaderView presenter.
                let book = Reading.BookID(kind: .classic, id: "people-fix-synthetic-book")
                model.openBooks.append(BookSession(book: book, page: .init(book: book, key: book.id, number: 1), shelf: model.shelf, linked: false))
                model.tab = book; model.bibleBeside = false; model.column = .detail
                let route = SharedReadingRoute(agreementUID: "people-fix-synthetic-agreement",
                                               personUIDs: ["00000000-0000-4000-8000-000000000001"], passage: nil)
                guard let url = route.url, model.openSharedReadingURL(url) else { throw StudyActions.Problem.message("Synthetic shared-reading route did not open") }
            case "prayer-prayed":
                try seedPrayers(model)
                let hand = try model.actions.ensurePrayerHand(at: model.prayerClockDate(.now))
                if let uid = model.actions.prayerHand(on: hand.on)?.rows.first?.entry.prayerUID {
                    try model.actions.prayed(prayerUID: uid, on: hand.on)
                }
                model.showPrayer()
            case "prayer-views": await renderPrayerViews(model)
            default: break
            }
            model.changed()
        } catch { model.report(error) }
        return true
    }

    private static func seedPrayers(_ model: AppModel) throws {
        // Launch arguments override writes to AppStorage for the whole process. Seed
        // this device-only fixture in the scratch suite instead, so Dismiss works.
        // prayerStep has already refused a real or syncing store; resume never resets it.
        if let introduction = ProcessInfo.processInfo.environment["WOL_PRAYER_INTRODUCTION"],
           ["show", "hide"].contains(introduction) {
            model.defaults.set(introduction == "hide", forKey: "prayerIntroductionDismissed")
        }
        let zone = ProcessInfo.processInfo.environment["WOL_PRAYER_ZONE"] ?? "UTC"
        try PrayerDemoFixture.seed(model.actions, timeZoneID: zone, at: model.prayerClockDate(.now))
    }

    static func renderPrayerViews(_ model: AppModel) async {
        guard let path = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] else { return }
        let dir = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        model.loadPrayerPresentation(at: model.prayerClockDate(.now))
        let snapshot = model.pulse.prayerPresentation.snapshot
        let items = snapshot?.items ?? []
        for (name, width) in [("prayer-mac", CGFloat(1100)), ("prayer-ipad", CGFloat(744)), ("prayer-iphone", CGFloat(390))] {
            let page = VStack(alignment: .leading, spacing: 0) {
                PrayerPageContent(width: width, snapshot: snapshot, restingOpen: .constant(false), present: { _ in })
                Spacer(minLength: 0)
            }.background(Theme.deskStyle)
            #if os(macOS)
            await render(page.environment(model).defaultAppStorage(AppModel.viewDefaults),
                         size: CGSize(width: width, height: 2300), name: name, into: dir)
            #else
            render(name, page, model: model, width: width, height: 2300, into: dir)
            #endif
        }
        await renderToday(model)
        let day = snapshot?.day
        let hand = snapshot?.hand
        let titles = hand?.rows.map { $0.entry.title } ?? []
        let ticked = hand?.rows.filter { $0.isPrayed }.map { $0.entry.title } ?? []
        let anniversaries = Prayers.onThisDay(items, day: day ?? "").map { $0.title }
        var lines: [String] = []
        lines.append("prayer day: " + (day ?? "unavailable"))
        lines.append("candidate: " + (hand?.candidateUID ?? "none"))
        lines.append("hand: " + titles.joined(separator: " | "))
        lines.append("prayed: " + ticked.joined(separator: " | "))
        lines.append("on this day: " + anniversaries.joined(separator: " | "))
        try? lines.joined(separator: "\n").write(to: dir.appending(path: "prayer-content.txt"), atomically: true, encoding: .utf8)
    }
}
#endif
