import Foundation

#if DEBUG
/// Made-up data shared by the scratch DebugScene and hostless logic regressions.
/// The scene caller requires a scratch study with sync off before using this fixture.
@MainActor enum PrayerDemoFixture {
    @discardableResult
    static func seed(_ actions: StudyActions, timeZoneID zone: String, at date: Date) throws -> PrayerHand {
        let samples: [(String, String, String, String)] = [
            ("robin", "person", "Robin Vale", "Courage for a new job and kindness toward new colleagues."),
            ("aster", "person", "Aster Lane", "Rest through recovery and patience for the family."),
            ("me", "self", "For me", "Listen carefully and make time for quiet study:\n1. **Mornings** before work, Psalm 5:3\n- an *unhurried* hour"),
            ("church", "topic", "Our church", "Wisdom and gentleness as the church welcomes new neighbours."),
            ("peace", "topic", "Peace", "Protection for families displaced by conflict."),
            ("school", "person", "Fern Brook", "A good friend and courage for a new school."),
            ("resting", "topic", "A season of rest", "A made-up request resting for now."),
            ("answered", "person", "River Moss", "A safe return home."),
            ("monument", "topic", "A place to gather", "Thankful for an answer whose day was not recorded."),
        ]
        for (key, kind, name, body) in samples {
            var request = Prayers.Request(title: name, body: body)
            request.subjectKind = kind
            request.personName = kind == "person" ? name : ""
            request.category = key == "peace" ? "world" : kind == "person" ? "family" : kind == "self" ? "personal" : "church"
            request.isMonument = key == "monument"
            try actions.addPrayer(request, uid: "demo-prayer-" + key)
        }
        if let resting = actions.prayer("demo-prayer-resting"), !resting.isResting { try actions.restPrayer(resting) }
        guard let day = PrayerDealer.day(for: date, timeZoneID: zone)?.key else { throw StudyActions.Problem.message("Choose a valid synthetic prayer time zone") }
        let year = Int(day.prefix(4)) ?? 2026
        let anniversary = String(year - (day.suffix(5) == "02-29" ? 4 : 1)) + "-" + day.suffix(5)
        if let answered = actions.prayer("demo-prayer-answered"), !answered.isAnswered {
            try actions.answer(answered, text: "**Home safe** — River arrived safely and was welcomed home.", on: .some(anniversary), at: nil)
        }
        if actions.fetch(Note.self).allSatisfy({ $0.title != "Made-up prayer notes" }) {
            let note = try actions.newNote(SermonRecord.anchor("demo-prayer-notebook"),
                                                body: "Prayer: Patience in listening to a friend.\nPrayer: Kindness toward a new neighbour.",
                                                title: "Made-up prayer notes")
            if let promoted = actions.prayers(of: note).first {
                try actions.addToDailyPrayers(promoted, subjectKind: "self")
            }
        }
        // Use the settings sheet's reviewed action, including its stale-preview and
        // shared-readiness checks. A fixture must not bypass setup by setting flags.
        let settings = actions.prayerSettings()
        let entries = try actions.previewPrayerSelection(timeZoneID: zone, quota: settings.quota, perCategory: settings.perCategory, at: date)
        return try actions.configurePrayerAndDeal(timeZoneID: zone, quota: settings.quota, perCategory: settings.perCategory, reviewedEntries: entries, at: date)
    }
}
#endif
