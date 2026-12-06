import Foundation
import Observation

/// First-use tips (docs/native-plan.md, "A newcomer's first run"): a line that teaches one thing,
/// shown on this device until it's dismissed or the thing it teaches is done, then never again. Kept in this
/// device's preferences, as view settings are: they're about learning the app, not the study, so
/// they don't sync.
///
/// A study that already has notes isn't a newcomer's: the first time a tip could show, on a device
/// whose study has notes, every tip counts as seen (the author uses the app daily, and nothing should
/// nag him). Help › Show Tips Again brings them back.
///
/// Button names (lane w1-frontdoor, S2 of docs/newcomer-audit-2026-11.md): his stored choice when he
/// made one (Reader options › Button names, View › Show Button Names); else on by themselves while a
/// newcomer's study has fewer than `namesUntil` notes, and off for good once it reaches them. A device
/// settled as an established study's (or settled before this lane) never counts notes and keeps
/// names off unless he chose them.
///
/// A debug copy on a scratch store (`WOL_STORE_DIR`) keeps its tips to itself and never writes the
/// real preferences (it shares them, one bundle ID): they start seen, so other checks' screenshots
/// aren't covered, unless `WOL_HINTS=show`.
@MainActor
@Observable
final class Hints {
    enum Tip: String, CaseIterable {
        /// A verse number selects its verse (idea 2 of docs/newcomer-walkthrough.md).
        case verseNumbers
        /// Since lane w1-frontdoor: the one-time line when button names turned off by themselves
        /// (it offered Show names before; names are on by themselves for a newcomer now).
        case toolbar
        /// A tab drags to another strip or a tile's edge (decision 118's tiles; TilesView). New
        /// after the study was settled, so it shows once even to a study with notes.
        case dragTabs
        /// "What are you here to do?" above the chapter, to a study with no notes yet (lane
        /// w1-frontdoor; it replaced the offer of Try one verse).
        case frontDoor
        /// The front door in full at Today's top, for a newcomer's study, until Not now.
        case frontDoorToday
        /// Copper glosses are a commentary's, green his own (S6), to a newcomer's study.
        case glossColours
        /// Today's plan offer, put away with Not now (no plan running, a newcomer's study).
        case planOffer
    }

    static let seenKey = "tipsSeen"
    static let namesKey = "showButtonNames"
    /// Button names' automatic choice is over for this device: the study reached `namesUntil` notes,
    /// or was settled as an established study's.
    static let namesSettledKey = "buttonNamesSettled"
    /// Names turned off by themselves (the one-time line says so).
    static let namesHiddenKey = "buttonNamesHidden"
    /// Stored with the seen tips once the "established study?" question has been answered.
    static let settled = "settled"
    /// Stored with them when it was answered "a newcomer's" (lane w1-frontdoor). A device settled
    /// before the lane hasn't it, and counts as established.
    static let newcomerMark = "newcomer"
    /// Stored with them once a device settled before lane w1-frontdoor has had the lane's newcomer
    /// tips put away (`newcomerTips`), so it's done once and Show Tips Again can still bring them back.
    static let newcomerTipsChecked = "newcomerTipsChecked"
    /// Stored with them by Help › Show Tips Again: the newcomer tips show once more on any study.
    static let shownAgain = "shownAgain"
    /// The lane's tips that are only a newcomer's: an established study never sees them unless he
    /// asks for every tip again (pitch no-go: "No change to an established study's tips").
    static let newcomerTips: [Tip] = [.frontDoor, .frontDoorToday, .glossColours, .planOffer]
    /// Button names show by themselves until the study has this many notes.
    static let namesUntil = 10

    var suppressed = false
    private(set) var seen: Set<String>
    /// His own choice of button names, nil while he hasn't made one.
    private var storedNames: Bool?
    private(set) var namesSettled: Bool
    private(set) var namesHidden: Bool
    /// The study's notes when last counted (only while names are automatic and unsettled).
    private(set) var countedNotes: Int?

    /// The toolbar's buttons with their names beside their icons (Reader options › Button names,
    /// View › Show Button Names): his choice, else on for a newcomer's study with fewer than 10 notes.
    var buttonNames: Bool {
        get { storedNames ?? automaticNames }
        set {
            storedNames = newValue
            defaults?.set(newValue, forKey: Self.namesKey)
        }
    }

    /// Names as they'd be with no choice of his.
    var automaticNames: Bool { isNewcomer && (countedNotes ?? 0) < Self.namesUntil }

    /// A newcomer's study on this device: settled as one, and not yet at `namesUntil` notes.
    var isNewcomer: Bool { seen.contains(Self.newcomerMark) && !namesSettled }

    /// The newcomer tips (`newcomerTips`) may show: a newcomer's study, or every tip asked for again.
    var offersNewcomerTips: Bool { isNewcomer || seen.contains(Self.shownAgain) }

    /// Nil for a debug copy on a scratch store: nothing is written.
    private let defaults: UserDefaults?

    /// `showing`: for a scratch run, the tips that start unseen (none unless asked for). `names`: a
    /// scratch run's button names (nil: automatic, as a newcomer's).
    init(defaults: UserDefaults?, showing: Set<Tip> = [], names: Bool? = false) {
        self.defaults = defaults
        if let defaults {
            var stored = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
            // w1-frontdoor: a device settled before the lane (settled, no newcomer mark) is an
            // established study's, so the lane's newcomer tips count as seen there, once.
            if stored.contains(Self.settled), !stored.contains(Self.newcomerMark), !stored.contains(Self.newcomerTipsChecked) {
                stored.formUnion(Self.newcomerTips.map(\.rawValue) + [Self.newcomerTipsChecked])
                defaults.set(stored.sorted(), forKey: Self.seenKey)
            }
            seen = stored
            storedNames = defaults.object(forKey: Self.namesKey) as? Bool
            namesSettled = defaults.bool(forKey: Self.namesSettledKey)
            namesHidden = defaults.bool(forKey: Self.namesHiddenKey)
        } else {
            let newcomer = !showing.isEmpty || names == nil
            seen = Set(Tip.allCases.filter { !showing.contains($0) }.map(\.rawValue) + [Self.settled] + (newcomer ? [Self.newcomerMark] : []))
            storedNames = names
            namesSettled = false
            namesHidden = false
        }
        asked = defaults == nil ? showing : []
    }

    /// Tips a scratch run asked for by name, shown whatever its study holds (the front door
    /// otherwise waits for a study with no notes).
    let asked: Set<Tip>

    /// This device's tips: the real preferences, or a scratch run's own (see above):
    /// `WOL_HINTS=show` shows them all, `WOL_HINTS=toolbar` (tips by name, commas between) those,
    /// and `WOL_BUTTON_NAMES=1` starts with the toolbar's names showing (`auto`: as a newcomer's).
    static let shared: Hints = {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["WOL_STORE_DIR"] != nil {
            let asked = (env["WOL_HINTS"] ?? "").split(separator: ",").map(String.init)
            let showing = asked == ["show"] ? Set(Tip.allCases) : Set(asked.compactMap(Tip.init(rawValue:)))
            let names: Bool? = env["WOL_BUTTON_NAMES"] == "auto" ? nil : env["WOL_BUTTON_NAMES"] == "1"
            return Hints(defaults: nil, showing: showing, names: names)
        }
        #endif
        return Hints(defaults: .standard)
    }()

    func shows(_ tip: Tip) -> Bool { !suppressed && !seen.contains(tip.rawValue) }

    /// Called when a tip could first show: a study that already has notes isn't a newcomer's, so
    /// its tips count as seen and its button names stay as they are. Asked once per device.
    func settle(established: Bool) {
        guard !seen.contains(Self.settled) else { return }
        seen.formUnion([Self.settled, Self.newcomerTipsChecked])
        if established {
            seen.formUnion(Tip.allCases.map(\.rawValue))
            settleNames(hidden: false)
        } else {
            seen.insert(Self.newcomerMark)
        }
        save()
    }

    /// Counts the study's notes for automatic names, only while they're a newcomer's: a device
    /// settled as established (or whose names are settled) never calls `count`. At `namesUntil`
    /// notes names turn off for good; with no choice of his, the one-time line says so.
    func countNotes(_ count: () -> Int) {
        guard isNewcomer else { return }
        let notes = count()
        if countedNotes != notes { countedNotes = notes }
        if notes >= Self.namesUntil { settleNames(hidden: storedNames == nil) }
    }

    private func settleNames(hidden: Bool) {
        guard !namesSettled else { return }
        namesSettled = true
        defaults?.set(true, forKey: Self.namesSettledKey)
        if hidden {
            namesHidden = true
            defaults?.set(true, forKey: Self.namesHiddenKey)
        }
    }

    /// The one-time line that names went off by themselves (the `.toolbar` tip's place): only while
    /// they're off (a scratch run that asks for the tip sees it whenever names are off).
    var showsNamesHiddenLine: Bool { shows(.toolbar) && !buttonNames && (namesHidden || asked.contains(.toolbar)) }

    /// Dismissed, or the thing it teaches was done: it doesn't show again on this device.
    func done(_ tip: Tip) {
        guard shows(tip) else { return }
        seen.insert(tip.rawValue)
        save()
    }

    /// Help › Show Tips Again: every tip once more, whatever the study holds (a newcomer's study
    /// stays one; an established one is marked as asked, so the newcomer tips show to it too).
    func showAgain() {
        seen = Set([Self.settled, Self.newcomerTipsChecked, Self.shownAgain] + (seen.contains(Self.newcomerMark) ? [Self.newcomerMark] : []))
        save()
    }

    private func save() {
        defaults?.set(seen.sorted(), forKey: Self.seenKey)
    }
}
