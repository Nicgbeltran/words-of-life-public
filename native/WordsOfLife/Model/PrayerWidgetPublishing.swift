import Foundation
import WidgetKit

@MainActor enum PrayerWidgetPublishing {
    static func publish(enabled: Bool, presentation: Prayers.Presentation?, at date: Date = .now) {
        guard let root = PublicEdition.groupContainer(PrayerShareInbox.group) else { return }
        let file = root.appending(path: PrayerWidgetSnapshot.fileName)
        if !enabled || presentation == nil {
            if FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.removeItem(at: file)
                WidgetCenter.shared.reloadTimelines(ofKind: "WordsOfLifePrayerEntry")
            }
            return
        }
        guard let presentation else { return }
        let snapshot = makeSnapshot(presentation, at: date)
        if let previous = PrayerWidgetSnapshot.read(in: root), previous.enabled,
           previous.day == snapshot.day, previous.zone == snapshot.zone, previous.rows == snapshot.rows,
           date.timeIntervalSince(previous.generatedAt) >= 0, date.timeIntervalSince(previous.generatedAt) < 60 { return }
        do {
            try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic])
            WidgetCenter.shared.reloadTimelines(ofKind: "WordsOfLifePrayerEntry")
        } catch { /* An absent/stale file leaves the generic entry points available. */ }
    }

    static func makeSnapshot(_ presentation: Prayers.Presentation, at date: Date) -> PrayerWidgetSnapshot {
        let rows = presentation.hand.rows.compactMap { row -> PrayerWidgetSnapshot.Row? in
            guard let item = row.item, !item.isRemoved else { return nil }
            return .init(id: item.id, title: item.title, prayed: row.isPrayed)
        }
        return PrayerWidgetSnapshot(enabled: true, generatedAt: date, day: presentation.day, zone: presentation.settings.timeZoneID, rows: Array(rows.prefix(5)))
    }
}
