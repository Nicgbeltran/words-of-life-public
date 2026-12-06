import Foundation
import WidgetKit

/// The Today widget's snapshot from the app (lane system-extensions, decision 176): today's first
/// unread plan reading, else the chapter read last. Written only by the real app (the caller's
/// `keepsArchive && keepsViewSettings`), so a debug run never puts its passage on his widget.
@MainActor enum TodayWidgetPublishing {
    static let kind = "WordsOfLifeToday"

    /// What the widget shows: the first reading not yet read in today's portions (the plans in their
    /// order), else where he left off.
    static func make(readings: [(plan: String, portion: Daily.Portion)], here: AppModel.Location, at date: Date,
                     zone: TimeZone = .current) -> TodayWidgetSnapshot {
        let day = TodayWidgetSnapshot.dayString(date, zone: zone)
        let today = StudyRoute.today.url.absoluteString
        if let next = readings.first(where: { !$0.portion.read }) {
            let ref = PassageRef(book: next.portion.book, chapter: next.portion.chapter)
            return TodayWidgetSnapshot(day: day, zone: zone.identifier, passage: next.portion.label, detail: next.plan,
                                       todayLink: today, listenLink: StudyRoute.listen(ref).url.absoluteString)
        }
        let ref = PassageRef(book: here.book, chapter: here.chapter)
        return TodayWidgetSnapshot(day: day, zone: zone.identifier, passage: "\(here.book) \(here.chapter)", detail: "Where you left off",
                                   todayLink: today, listenLink: StudyRoute.listen(ref).url.absoluteString)
    }

    /// Writes it when it changed, and asks WidgetKit to look again.
    static func publish(_ snapshot: TodayWidgetSnapshot, in root: URL) {
        if TodayWidgetSnapshot.read(in: root) == snapshot { return }
        do {
            try JSONEncoder().encode(snapshot).write(to: root.appending(path: TodayWidgetSnapshot.fileName), options: [.atomic])
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        } catch { /* No snapshot: the widget says "Open Words of Life". */ }
    }
}

extension AppModel {
    /// Today's reading for the widget, from the Today page's own snapshot of the plans (as the card at
    /// a chapter's end reads them). Only the real app writes it.
    func publishTodayWidget(at date: Date = .now) {
        guard keepsArchive && Self.keepsViewSettings,
              let root = PublicEdition.groupContainer(TodayWidgetSnapshot.group) else { return }
        // Fresh: reads from another device may have just arrived (a CloudKit import).
        loadTodaySummary()
        let snapshot = pulse.todaySummary.snapshot
        let chapters = Dictionary(books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
        let readings = snapshot.plans.filter { $0.removedAt == nil }.flatMap { plan -> [(plan: String, portion: Daily.Portion)] in
            let schedule = ReadingSchedule(plan: plan, skipped: snapshot.skips[plan.uid] ?? [])
            let status = Daily.status(plan, today: today, reads: snapshot.reads, chapters: chapters, schedule: schedule)
            return (status.portion + status.catchUp).map { (plan: plan.name, portion: $0) }
        }
        TodayWidgetPublishing.publish(TodayWidgetPublishing.make(readings: readings, here: location, at: date), in: root)
    }
}
