import Foundation

/// The two small files Words of Life and the task tracker share on one device
/// (docs/prayer/people-link.md; the same contract is the task tracker's docs/people/prayer-link.md).
/// The task tracker writes who its people are (`people-roster.json`: uid, name, other names,
/// archived, merges); Words of Life writes how many open requests each person has
/// (`prayer-counts.json`). The author chose the count as the one prayer fact that crosses
/// (2026-10-18): no request words, updates, answers, prayed days or hands ever leave.
/// Each device writes its own from its own synced store, so nothing here syncs and no
/// study data changes: the roster only names and redirects what the study already links.
enum PeopleLink {
    static let rosterFile = "people-roster.json"
    static let countsFile = "prayer-counts.json"
    static let format = 1
    /// the task tracker's App Group on iPhone and iPad; Words of Life reads and writes it once
    /// its iOS profile carries the group (the author's Cmd-R). Until then the folder is nil.
    static let appGroup = AppIdentity.slotsAppGroup

    struct Roster: Codable, Equatable, Sendable {
        struct Person: Codable, Equatable, Sendable {
            var uid: String
            var name: String
            var aliases: [String] = []
            var archived = false
        }
        var format = PeopleLink.format
        var people: [Person] = []
        /// A merged person's old uid → the uid of the person they became (chains resolved).
        var merged: [String: String] = [:]

        /// Canonical lower-case uid → the roster's person, for lookups.
        var byUID: [String: Person] {
            Dictionary(people.compactMap { person in PrayerRoute.personUID(person.uid).map { ($0, person) } }, uniquingKeysWith: { a, _ in a })
        }
        /// The uid a request's person goes by now: itself, or whom they were merged into.
        func current(_ uid: String) -> String {
            guard let key = PrayerRoute.personUID(uid) else { return uid }
            let redirects = Dictionary(merged.compactMap { old, new in
                PrayerRoute.personUID(old).flatMap { o in PrayerRoute.personUID(new).map { (o, $0) } }
            }, uniquingKeysWith: { a, _ in a })
            return redirects[key] ?? key
        }
        /// The name the task tracker has for a linked person, if it knows them.
        func name(for uid: String?) -> String? {
            guard let uid else { return nil }
            return byUID[current(uid)].flatMap { PrayerRoute.name($0.name) }
        }
    }

    struct Counts: Codable, Equatable, Sendable {
        var format = PeopleLink.format
        /// Person uid → open requests about them; a person with none is left out.
        var open: [String: Int] = [:]
    }

    /// Mac: `Application Support/TaskTracker/Shared` (neither app is sandboxed; no other app's
    /// container is opened, which would ask for permission). iPhone and iPad: the App Group.
    static var sharedFolder: URL? {
        #if os(macOS)
        return URL.applicationSupportDirectory.appending(path: "TaskTracker/Shared", directoryHint: .isDirectory)
        #else
        return PublicEdition.groupContainer(appGroup)?
            .appending(path: "Shared", directoryHint: .isDirectory)
        #endif
    }

    /// An open request: current, about a linked person, and neither answered nor ended.
    /// Resting requests are still open.
    static func counts(_ items: [PrayerItem], roster: Roster?) -> Counts {
        var open: [String: Int] = [:]
        for item in items where item.details?.subjectKind == "person" {
            guard let uid = item.details?.personUID.flatMap(PrayerRoute.personUID),
                  !["removed", "answered", "situation-changed", "no-longer-current"].contains(PrayerWU2.state(item)) else { continue }
            open[(roster?.current(uid) ?? uid).uppercased(), default: 0] += 1
        }
        return Counts(open: open)
    }

    static func read<Value: Decodable>(_ type: Value.Type, _ name: String, in folder: URL?) -> Value? {
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func readRoster(in folder: URL?) -> Roster? {
        read(Roster.self, rosterFile, in: folder).flatMap { $0.format == format ? $0 : nil }
    }

    /// Writes the file when its bytes changed; true when it did.
    @discardableResult
    static func write<Value: Encodable>(_ value: Value, _ name: String, in folder: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? encoder.encode(value) else { return false }
        let url = folder.appending(path: name)
        if (try? Data(contentsOf: url)) == data { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    /// The roster last read on this device, for names drawn off the main actor (snapshots
    /// build on workers). Empty in tests and until the first read.
    final class Current: @unchecked Sendable {
        static let shared = Current()
        private let lock = NSLock()
        private var value: Roster?
        /// Built once per roster: headings ask for a name per request.
        private var names: [String: String] = [:]
        private var redirects: [String: String] = [:]
        var roster: Roster? { lock.lock(); defer { lock.unlock() }; return value }
        /// True when the roster changed.
        @discardableResult
        func set(_ roster: Roster?) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard roster != value else { return false }
            value = roster
            redirects = Dictionary((roster?.merged ?? [:]).compactMap { old, new in
                PrayerRoute.personUID(old).flatMap { o in PrayerRoute.personUID(new).map { (o, $0) } }
            }, uniquingKeysWith: { a, _ in a })
            names = (roster?.byUID ?? [:]).compactMapValues { PrayerRoute.name($0.name) }
            return true
        }
        /// The canonical uid a person goes by now (whom a merged person became).
        func current(_ uid: String) -> String {
            lock.lock(); defer { lock.unlock() }
            return redirects[uid] ?? uid
        }
        /// the task tracker's name for a linked person, if it knows them.
        func name(for uid: String?) -> String? {
            guard let key = uid.flatMap(PrayerRoute.personUID) else { return nil }
            lock.lock(); defer { lock.unlock() }
            return names[redirects[key] ?? key]
        }
    }
}

extension AppModel {
    /// The real shared folder for the installed app; a scratch copy's own folder beside its
    /// store, so test people never reach the task tracker; nothing for unit tests.
    var peopleLinkFolder: URL? {
        guard keepsArchive, !StudyBible.isPublicEdition else { return nil }
        return Self.keepsViewSettings ? PeopleLink.sharedFolder : Store.folder.appending(path: "Shared", directoryHint: .isDirectory)
    }

    /// Reads the task tracker's roster and writes this device's open-request counts. A new
    /// roster moves the prayer revision on, so names and suggestions redraw.
    func syncPeopleLink() {
        guard let folder = peopleLinkFolder else { return }
        let roster = PeopleLink.readRoster(in: folder)
        if PeopleLink.Current.shared.set(roster) { pulse.prayerRevision += 1 }
        // The counts follow the requests and the roster, and a new roster moves the revision: asked
        // again with neither changed (five times in a launch, then every minute) they read every
        // request for nothing, about 100 ms of the main actor each.
        guard peopleCountsRevision != pulse.prayerRevision else { return }
        peopleCountsRevision = pulse.prayerRevision
        PeopleLink.write(PeopleLink.counts(actions.prayers(), roster: roster), PeopleLink.countsFile, in: folder)
    }
}
