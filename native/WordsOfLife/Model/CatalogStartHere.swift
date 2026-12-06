import Foundation
import Observation

extension Catalog {
    /// Start here (lane w1-library, newcomer audit S24 and F17): the Library's shelf for a new study.
    /// Five works to begin with, one for each slot: a study Bible's notes, a commentary on every book,
    /// a reading for each day, a confession and a topical index. Chosen from what is installed, free
    /// works only: for each slot the first preferred work present (by its id or an edition's), else
    /// the first open work of the slot's kind in the library's order, else the slot is left out. A
    /// copyrighted work is never chosen (his MacArthur, IVP, RHB and NIV notes never appear in it).
    ///
    /// It sits above All works while fewer than `threshold` works have been opened (the reading
    /// places Recently opened already counts) and it hasn't been put away with No thanks (`Tip`,
    /// kept on this device like the first-use tips, and brought back by Help › Show Tips Again); Recently opened, in that time, lists its works right after what has been opened.
    /// Not "Where you left off" (his places); the front door's "What are you here to do?" cards, where
    /// they point to a work, open these same picks.
    enum StartHere {
        struct Slot: Identifiable, Hashable {
            var id: String
            /// The slot caption over its cover.
            var caption: String
            /// Preferred works, in order (ids of works or of their editions).
            var preferred: [String]
            /// The kind an open work is taken from when none of the preferred is installed; nil keeps
            /// the slot to its list (Topics through the Bible: a dictionary isn't a topical index).
            var fallback: Kind?
        }

        struct Pick: Identifiable, Hashable {
            var slot: Slot
            var work: Work
            var id: String { work.id }
        }

        /// Opened works under this many: still a new study.
        static let threshold = 5

        static let slots: [Slot] = [
            Slot(id: "studyBible", caption: "Study Bible notes",
                 preferred: ["commentary:tyndale", "commentary:geneva-notes"], fallback: .studyBibles),
            Slot(id: "commentary", caption: "A commentary on every book",
                 preferred: ["commentary:matthew-henry", "commentary:jamieson-fausset-brown", "commentary:john-gill"], fallback: .commentaries),
            Slot(id: "daily", caption: "A reading for each day",
                 preferred: ["source:spurgeon", "source:daily-light", "source:faiths-checkbook"], fallback: .devotionals),
            Slot(id: "confession", caption: "What the church confesses",
                 preferred: ["creed:westminster_confession_of_faith", "creed:london_baptist_1689", "creed:heidelberg_catechism",
                             "creed:apostles_creed"], fallback: .confessions),
            Slot(id: "topics", caption: "Topics through the Bible",
                 preferred: ["source:nave", "source:torrey", "source:openbible", "source:thompson"], fallback: nil),
        ]

        /// Each preferred id → its slot and its rank there (made once).
        private static let preferredIndex: [String: (slot: Int, rank: Int)] = {
            var out: [String: (slot: Int, rank: Int)] = [:]
            for (s, slot) in slots.enumerated() { for (r, id) in slot.preferred.enumerated() { out[id] = (s, r) } }
            return out
        }()

        /// Free to share: public domain, a Creative Commons licence, or a creed or confession (the
        /// historic texts). Anything marked © is not, whatever else its licence says.
        static func isOpen(_ work: Work) -> Bool {
            if work.id.hasPrefix("creed:") { return true }
            let licence = work.licence.lowercased()
            if licence.isEmpty || licence.contains("©") || licence.contains("copyright") || licence.contains("all rights reserved") { return false }
            return licence.contains("public domain") || licence.contains("cc by") || licence.contains("cc0")
        }

        /// The shelf, in slot order: one pass over the works for the preferred ids (a dictionary look-up
        /// each), and a second only for slots none of whose preferred works is installed.
        static func picks(_ works: [Work]) -> [Pick] {
            var best: [Int: (rank: Int, work: Work)] = [:]
            func consider(_ key: String, _ work: Work) {
                guard let hit = preferredIndex[key], best[hit.slot].map({ hit.rank < $0.rank }) ?? true, isOpen(work) else { return }
                best[hit.slot] = (hit.rank, work)
            }
            for work in works {
                consider(work.id, work)
                for alias in work.aliases { consider(alias, work) }
            }
            var wanted: [Kind: Int] = [:]
            for (i, slot) in slots.enumerated() where best[i] == nil { if let kind = slot.fallback { wanted[kind] = i } }
            var fallback: [Int: Work] = [:]
            if !wanted.isEmpty {
                for work in works {
                    guard let s = wanted[work.kind], fallback[s] == nil, isOpen(work) else { continue }
                    fallback[s] = work
                    if fallback.count == wanted.count { break }
                }
            }
            var out: [Pick] = []
            var taken = Set<String>()
            for (i, slot) in slots.enumerated() {
                guard let work = best[i]?.work ?? fallback[i], taken.insert(work.id).inserted else { continue }
                out.append(Pick(slot: slot, work: work))
            }
            return out
        }

        /// The shelf for the Library's page: `picks`, kept while the catalog is the same (its count
        /// and a few sampled ids; the catalog changes only when the library loads), so a redraw of a
        /// new study's Library costs a few comparisons, not a pass over every work.
        @MainActor static func shelf(_ works: [Work]) -> [Pick] {
            let key = Fingerprint(works)
            if let hit = cache, hit.key == key { return hit.picks }
            let picks = picks(works)
            cache = (key, picks)
            return picks
        }

        struct Fingerprint: Equatable {
            var count: Int
            var ids: [String]
            init(_ works: [Work]) {
                count = works.count
                ids = works.isEmpty ? [] : [0, works.count / 3, works.count / 2, 2 * works.count / 3, works.count - 1].map { works[$0].id }
            }
        }

        @MainActor private static var cache: (key: Fingerprint, picks: [Pick])?

        /// Still a new study: fewer than `threshold` works opened.
        static func isNew(_ reading: ReadingState) -> Bool { reading.opened.count < threshold }

        /// Whether the shelf shows: a new study (or a scratch run that asked for it by name), nothing
        /// filtering or searched, and not put away.
        static func shows(reading: ReadingState, filterEmpty: Bool, tipShowing: Bool, asked: Bool = false) -> Bool {
            filterEmpty && tipShowing && (asked || isNew(reading))
        }

        /// Start here's No thanks, on this device (the cross-lane decision keeps it out of Hints.swift,
        /// which the front door's lane owns, but it behaves as a first-use tip does): kept in this
        /// device's preferences, since it's about learning the app, not the study; a study that already
        /// has notes counts it put away the first time the Library could show it (on a brand-new device
        /// whose notes haven't synced yet it can show until his reading places arrive, which hide it
        /// once five works are opened); Help › Show Tips Again brings it back while the study is new.
        /// A debug copy on a scratch store (`WOL_STORE_DIR`) writes nothing and starts with it put away,
        /// unless `WOL_HINTS` names `startHere` (or is `show`).
        @MainActor
        @Observable
        final class Tip {
            static let seenKey = "libraryStartHereSeen"
            static let settledKey = "libraryStartHereSettled"

            private(set) var seen: Bool
            private(set) var settled: Bool
            /// A scratch run that asked for it by name: shown whatever its study holds.
            let asked: Bool
            /// Nil for a debug copy on a scratch store: nothing is written.
            private let defaults: UserDefaults?

            init(defaults: UserDefaults?, asked: Bool = false) {
                self.defaults = defaults
                if let defaults {
                    seen = defaults.bool(forKey: Self.seenKey)
                    settled = defaults.bool(forKey: Self.settledKey)
                    self.asked = false
                } else {
                    seen = !asked
                    settled = true
                    self.asked = asked
                }
            }

            static let shared: Tip = {
                #if DEBUG
                let env = ProcessInfo.processInfo.environment
                if env["WOL_STORE_DIR"] != nil {
                    let names = (env["WOL_HINTS"] ?? "").split(separator: ",").map(String.init)
                    return Tip(defaults: nil, asked: names.contains("startHere") || names == ["show"])
                }
                #endif
                return Tip(defaults: .standard)
            }()

            var shows: Bool { !seen }

            /// Called when the Library first appears: a study that already has notes isn't a
            /// newcomer's, so Start here counts as put away. Asked once per device.
            func settle(established: Bool) {
                guard !settled else { return }
                settled = true
                if established { seen = true }
                save()
            }

            /// No thanks: it doesn't show again on this device.
            func dismiss() {
                guard !seen else { return }
                seen = true
                save()
            }

            /// Help › Show Tips Again.
            func showAgain() {
                seen = false
                settled = true
                save()
            }

            private func save() {
                defaults?.set(seen, forKey: Self.seenKey)
                defaults?.set(settled, forKey: Self.settledKey)
            }
        }
    }
}
