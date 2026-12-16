import Foundation
import SwiftData

// Where you were reading the Bible, on every device (the newcomer walkthrough's ideas 46 and 47,
// docs/native-plan.md "Moving between the Mac and the iPad"). Until now the Bible's place, the
// recent chapters and the last chapter of each book were this device's preferences, so Monday's
// Mac opened at its own last chapter, not at Sunday's Romans 8 from the iPad. Now:
//
// - **Only meaningful places sync.** A chapter counts once it has stayed on screen for 15 seconds
//   (flicking through chapters writes nothing), with the verse selected then, or the verse being
//   read (the one the commentary follows). Leaving the foreground writes the place at once if it
//   has counted. One record per device and chapter (`PassageVisit`), so going back to a chapter
//   updates it rather than adding another; each device keeps its newest 60.
// - **Each device writes only its own** (`deviceID` in its uid), so two devices never change the
//   same record and nothing is lost to CloudKit's last-write-wins.
// - **Offered, never forced.** For two minutes after the app opens or comes back to the front, if
//   another device read somewhere more recently than this one, a banner offers "Continue at
//   Romans 8:28 from the iPad". Stay here keeps this device's place (and that offer isn't made
//   again); the app never jumps by itself, and while it's in use nothing new is offered. Offering
//   can be turned off for this device.
// - **What stays this device's own:** the place the app opens at, the chapter last read in each
//   book (the picker's mark), this device's recent list, and every view setting (columns, sizes).
//   Recent shows this device's list first, then "On your other devices".

/// A chapter of the Bible one device read (for long enough to count), and where in it.
@Model
final class PassageVisit {
    /// "<device id>|<resource>|<book>|<chapter>": one per device and chapter.
    var uid: String = ""
    var deviceID: String = ""
    var device: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    /// The verse selected or being read then; 0 for the chapter as a whole.
    var verse: Int = 0
    var visitedAt: Date = Date.now
    var firstAt: Date = Date.now
    var visits: Int = 1

    init(deviceID: String, device: String, book: String, chapter: Int, verse: Int, at: Date) {
        self.uid = Self.uid(deviceID: deviceID, book: book, chapter: chapter)
        self.deviceID = deviceID
        self.device = device
        self.book = book
        self.chapter = chapter
        self.verse = verse
        self.visitedAt = at
        self.firstAt = at
    }

    static func uid(deviceID: String, resource: String = StudyBible.id, book: String, chapter: Int) -> String {
        "\(deviceID)|\(resource)|\(book)|\(chapter)"
    }

    var ref: PassageRef { PassageRef(book: book, chapter: chapter, verse: verse > 0 ? verse : nil) }
    var reference: String { verse > 0 ? "\(book) \(chapter):\(verse)" : "\(book) \(chapter)" }
    /// For "Stay here": this visit as it is now.
    var key: String { "\(uid)@\(Int(visitedAt.timeIntervalSince1970))" }
}

enum ReadingAcross {
    /// How long a chapter stays on screen before it counts.
    static let dwell: TimeInterval = 15
    /// Each device's newest visits kept.
    static let kept = 60

    /// The place to offer: the newest visit by another device, newer than anything this device
    /// read, not already answered here (`answered`: its key), and not the chapter showing.
    static func offer(_ visits: [PassageVisit], me: String, showing: AppModel.Location?, answered: Set<String>) -> PassageVisit? {
        let mineNewest = visits.filter { $0.deviceID == me }.map(\.visitedAt).max() ?? .distantPast
        guard let newest = visits.filter({ $0.deviceID != me }).max(by: { $0.visitedAt < $1.visitedAt }),
              newest.visitedAt > mineNewest, !answered.contains(newest.key) else { return nil }
        if let showing, showing.book == newest.book, showing.chapter == newest.chapter { return nil }
        return newest
    }

    /// Recent chapters on the other devices, newest first, each chapter once (its newest visit).
    static func elsewhere(_ visits: [PassageVisit], me: String, most: Int) -> [PassageVisit] {
        var seen = Set<String>()
        return visits.filter { $0.deviceID != me }.sorted { $0.visitedAt > $1.visitedAt }
            .filter { seen.insert("\($0.book)|\($0.chapter)").inserted }
            .prefix(most).map { $0 }
    }

    /// "10:45", "yesterday", "Mon", "3 Oct": when, briefly.
    static func when(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        if now.timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

extension StudyActions {
    func visits() -> [PassageVisit] { fetch(PassageVisit.self) }

    /// Records that this device read a chapter (at a verse, or 0): its own record for the chapter
    /// is updated, or made; its visits beyond the newest `kept` go. Never another device's.
    @discardableResult
    func visit(book: String, chapter: Int, verse: Int, deviceID: String, at now: Date = .now) throws -> PassageVisit {
        try requireHistoryNow()

        let uid = PassageVisit.uid(deviceID: deviceID, book: book, chapter: chapter)
        let visit: PassageVisit
        if let existing = fetch(PassageVisit.self, #Predicate { $0.uid == uid }).max(by: { $0.visitedAt < $1.visitedAt }) {
            visit = existing
            visit.verse = verse
            visit.visitedAt = now
            visit.visits += 1
            visit.device = device
        } else {
            visit = PassageVisit(deviceID: deviceID, device: device, book: book, chapter: chapter, verse: verse, at: now)
            context.insert(visit)
        }
        let mine = fetch(PassageVisit.self, #Predicate { $0.deviceID == deviceID }).sorted { $0.visitedAt > $1.visitedAt }
        var seen = Set<String>()
        for (i, old) in mine.enumerated() where i >= ReadingAcross.kept || !seen.insert(old.uid).inserted {
            if old !== visit { context.delete(old) }
        }
        try context.save()
        return visit
    }
}

extension AppModel {
    /// Offering other devices' places here (this device's preference).
    static let offersPlacesKey = "offerPlacesFromOtherDevices"
    static let answeredPlacesKey = "answeredPlaces"

    var offersPlaces: Bool {
        get { _ = revision; return defaults.object(forKey: Self.offersPlacesKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.offersPlacesKey); revision += 1 }
    }

    /// From launch, for the app's own window (not a test's model): chapters read are recorded.
    func startKeepingPlaces() {
        continuity.keepsPlaces = true
        continuity.activeSince = .now
        placeShown()
    }

    /// The chapter or the verse on screen changed: once it has stayed for `dwell`, it's recorded.
    func placeShown(now: Date = .now) {
        guard continuity.keepsPlaces, chapter != nil else { return }
        continuity.shownSince = (location, now)
        guard continuity.placeTask == nil else { return }
        continuity.placeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let since = self.continuity.shownSince else { break }
                let wait = since.at.addingTimeInterval(ReadingAcross.dwell).timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    continue
                }
                // Not under his hands: the visit is a save (lane speed-audit-3). Half a minute at most.
                if UserActivity.idle < 1, Date.now.timeIntervalSince(since.at) < ReadingAcross.dwell + 30 {
                    try? await Task.sleep(for: .milliseconds(500))
                    continue
                }
                self.continuity.placeTask = nil
                self.writePlace()
                return
            }
            self?.continuity.placeTask = nil
        }
    }

    /// The verse that makes the place: the words selected, else the verse being read.
    var placeVerse: Int { selection?.start ?? readingVerse ?? 0 }

    private func writePlace() {
        guard let since = continuity.shownSince, since.place == location, chapter != nil else { return }
        continuity.shownSince = nil
        do {
            try maintenanceActions.visit(book: location.book, chapter: location.chapter, verse: placeVerse, deviceID: Device.id)
        } catch {
            Store.log.error("Reading place not kept: \(error.localizedDescription, privacy: .public)")
        }
        placeKeptInSermon()  // in a sermon, its visit carries the place too (SermonResume.swift)
    }

    /// Leaving the foreground: a place that has counted is written now, not after the app wakes.
    func flushPlace() {
        flushSermonVisit()  // SermonResume.swift
        continuity.placeTask?.cancel()
        continuity.placeTask = nil
        guard let since = continuity.shownSince, Date.now.timeIntervalSince(since.at) >= ReadingAcross.dwell else { return }
        writePlace()
    }

    var answeredPlaces: Set<String> { Set(defaults.stringArray(forKey: Self.answeredPlacesKey) ?? []) }

    /// Another device's place to offer here, only in the first minutes after the app opens or
    /// comes back to the front (never while it's in use), and only when offering is on.
    /// `ignoringWindow`: still true now, for an offer already showing.
    func placeOffer(now: Date = .now, ignoringWindow: Bool = false) -> PassageVisit? {
        _ = revision
        guard continuity.keepsPlaces, offersPlaces,
              ignoringWindow || now.timeIntervalSince(continuity.activeSince) < Continuity.offerWindow else { return nil }
        return ReadingAcross.offer(actions.visits(), me: Device.id, showing: location, answered: answeredPlaces)
    }

    /// Go there, or stay here: either way that offer isn't made again.
    func answer(_ visit: PassageVisit, go: Bool) {
        let kept = [visit.key] + (defaults.stringArray(forKey: Self.answeredPlacesKey) ?? [])
        defaults.set(Array(kept.prefix(30)), forKey: Self.answeredPlacesKey)
        if go {
            show(visit.ref)
            message = "Where you were \(visit.deviceID == Device.id ? "here" : "on \(Device.phrase(visit.device))"): \(visit.reference)"
        }
        revision += 1
    }

    /// Chapters read on the other devices, newest first (Recent's second part).
    func recentElsewhere(most: Int = 8) -> [PassageVisit] {
        _ = revision
        let stamp = self.stamp(of: ["PassageVisit"]), clean = !actions.context.hasChanges
        if clean, let memo = recentElsewhereMemo, memo.stamp == stamp, memo.most >= most {
            return Array(memo.visits.prefix(most))
        }
        let built = ReadingAcross.elsewhere(actions.visits(), me: Device.id, most: max(most, 12))
        if clean { recentElsewhereMemo = (stamp, max(most, 12), built) }
        return Array(built.prefix(most))
    }
}
