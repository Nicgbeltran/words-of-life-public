import Foundation

// Lane w1-launch-sermon (S12, docs/lanes/w1-launch-sermon.md): ending a sermon shows the end card (main point,
// passage), and the next mornings Today offers "After Sunday's sermon", which starts the After the
// sermon study (builtin:after-sermon) on it. The views are Views/SermonEndCard.swift and
// Views/SermonReviewCard.swift; the logic is here, in the tests target whole.
//
// The After the sermon step ids `main` and `passages`, and their order, are frozen with lane
// w1-studies: the end card answers `main` and moves the run on to `passages`.

enum SermonReview {
    static let methodID = "builtin:after-sermon"
    static let builtInID = "after-sermon"
    static let mainStep = "main"
    static let nextStep = "passages"
    /// Today offers it from the day after the sermon for this many days.
    static let days = 6

    /// A sermon as Today's card weighs it.
    struct Candidate: Equatable, Sendable {
        var uid: String
        var title: String
        var heldOn: String?
        var inTrash: Bool
        /// Writing or items in it: an empty sermon isn't worth coming back to.
        var hasWriting: Bool
        /// Any After the sermon run on it (active, finished or in Trash): the Continue row has it then.
        var hasRun: Bool
        /// Not now on this device.
        var dismissed: Bool
    }

    struct Offer: Equatable, Sendable {
        var uid: String
        var title: String
        var heldOn: String
        /// "Sunday".
        var day: String
        /// "After Sunday's sermon".
        var heading: String { "After \(day)’s sermon" }
    }

    /// The latest sermon held 1–6 days before `today` with something in it, not in Trash, not put off,
    /// and no After the sermon run yet. Never on the sermon's own day.
    static func offer(_ candidates: [Candidate], today: String) -> Offer? {
        let fits = candidates.filter { c in
            guard let held = c.heldOn, !c.inTrash, c.hasWriting, !c.hasRun, !c.dismissed else { return false }
            let ago = Day.between(held, today)
            return ago >= 1 && ago <= days
        }
        guard let best = fits.max(by: { ($0.heldOn ?? "") < ($1.heldOn ?? "") }), let held = best.heldOn, let day = weekday(held)
        else { return nil }
        return Offer(uid: best.uid, title: best.title, heldOn: held, day: day)
    }

    /// The candidate days, oldest first: what Today needs to look at, and nothing more.
    static func window(today: String) -> ClosedRange<String> {
        Day.adding(-days, to: today)...Day.adding(-1, to: today)
    }

    /// The weekday a sermon was held on, in English as the app speaks ("Sunday").
    static func weekday(_ day: String) -> String? {
        guard let date = Day.date(day) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEEE"
        return f.string(from: date)
    }

    /// What the end card shows once End sermon has run: the sermon it ended (its uid, so a main point
    /// typed later never lands on a newer sermon), its name then, and the compared translation taken
    /// off the verses.
    struct EndCard: Equatable, Identifiable, Sendable {
        var sermonUID: String
        var title: String
        var compared: String?
        var id: String { sermonUID }
    }

    /// The Today card's Not now, kept on this device, newest last.
    static let dismissedKept = 60
}
