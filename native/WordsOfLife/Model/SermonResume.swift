import Foundation
import SwiftData

// A gentle resume card (the newcomer walkthrough's idea 48; frictions F40 and F52; docs/native-plan.md,
// the sermon extras decision). Sunday on the iPad he wrote in "Held by God" beside Romans 8; Monday
// the Mac offered only "On the iPad you were reading Romans 8:28" (lane E's place), which brought
// the chapter back but not the sermon he was in. Built on lane E's records, not on window geometry:
//
// - **A sermon visit** (`SermonVisit`): one per device and sermon, written only by its device (as
//   `PassageVisit`), when the sermon has been the one he's in for `ReadingAcross.dwell` seconds,
//   when a Bible place counts while he's in it (so the visit carries the chapter read beside it),
//   when a page of it is saved (`activity` "writing", and the part), and when the app leaves the
//   foreground. Each device keeps its newest 20; they aren't in the archive (as visits aren't).
// - **One card, not a third banner.** Lane E's banner shows unfinished work first, then a place.
//   The sermon card takes the place card's turn when the newest thing another device did was in a
//   sermon (its sermon visit no older than that device's newest Bible place, give or take 90
//   seconds): "Continue Sunday’s “Held by God” from the iPad", Continue (the sermon's page in the
//   notes column, and the reader at the place read beside it, else its main passage) or Keep this
//   device’s place. Either answer also answers the place card it stood in for, so nothing asks
//   twice. Same rules as places: only for two minutes after the app opens or comes back, never
//   while it's in use, never moving anything by itself, off with the same switch.
// - **Unfinished work in a sermon** keeps lane E's card, named for the sermon ("Continue Sunday’s
//   “Held by God” from the iPad", "Held by God · Sermon capture"), and Continue enters the sermon too.

/// A sermon one device was in (for long enough to count), and the Bible place read beside it.
@Model
final class SermonVisit {
    /// "<device id>|<sermon uid>": one per device and sermon.
    var uid: String = ""
    var deviceID: String = ""
    var device: String = ""
    var sermonUID: String = ""
    /// The Bible chapter on screen with it then ("" for none), and the verse (0: the chapter).
    var book: String = ""
    var chapter: Int = 0
    var verse: Int = 0
    /// "reading" (in the sermon), or "writing" (a page of it saved), and the part last written in.
    var activity: String = "reading"
    var part: String = ""
    var visitedAt: Date = Date.now
    var firstAt: Date = Date.now
    var visits: Int = 1

    init(deviceID: String, device: String, sermonUID: String, at: Date) {
        self.uid = Self.uid(deviceID: deviceID, sermonUID: sermonUID)
        self.deviceID = deviceID
        self.device = device
        self.sermonUID = sermonUID
        self.visitedAt = at
        self.firstAt = at
    }

    static func uid(deviceID: String, sermonUID: String) -> String { "\(deviceID)|\(sermonUID)" }

    var place: PassageRef? { book.isEmpty || chapter < 1 ? nil : PassageRef(book: book, chapter: chapter, verse: verse > 0 ? verse : nil) }
    var placeWords: String? { place.map { verse > 0 ? "\($0.book) \($0.chapter):\(verse)" : "\($0.book) \($0.chapter)" } }
    /// For Keep this device’s place: this visit as it is now.
    var key: String { "\(uid)@\(Int(visitedAt.timeIntervalSince1970))" }
}

enum SermonResume {
    static let kept = 20
    /// A sermon visit still leads when that device's newest Bible place is no more than this after it.
    static let together: TimeInterval = 90

    /// The sermon to offer: the newest visit by another device to a sermon that's here and not in
    /// Trash, newer than anything this device read or was in, not answered here, not the sermon
    /// showing, and not followed by plain reading elsewhere (a newer Bible place on another device
    /// is lane E's place card).
    static func offer(_ visits: [SermonVisit], places: [PassageVisit], me: String, current: String?, answered: Set<String>,
                      live: (String) -> Bool) -> SermonVisit? {
        let mine = (visits.filter { $0.deviceID == me }.map(\.visitedAt) + places.filter { $0.deviceID == me }.map(\.visitedAt)).max() ?? .distantPast
        guard let newest = visits.filter({ $0.deviceID != me && live($0.sermonUID) }).max(by: { $0.visitedAt < $1.visitedAt }),
              newest.visitedAt > mine, !answered.contains(newest.key), newest.sermonUID != current else { return nil }
        if let reading = places.filter({ $0.deviceID != me }).map(\.visitedAt).max(), reading > newest.visitedAt.addingTimeInterval(together) {
            return nil
        }
        return newest
    }

    /// "Sunday’s “Held by God”", "yesterday’s …", "today’s …"; an older one as "“Held by God” (28 Sep)";
    /// an untitled one as "Sunday’s sermon".
    static func naming(_ sermon: SermonSession?, now: Date = .now) -> String {
        guard let sermon else { return "the sermon" }
        // A journal day is no sermon: never "Sunday’s sermon".
        if sermon.isJournalDay { return "your journal" }
        let titled = sermon.title.isEmpty ? nil : "“\(sermon.title)”"
        guard let day = sermon.heldOn, let date = Day.date(day) else { return titled ?? "the sermon" }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99
        let whose: String?
        switch days {
        case 0: whose = "today’s"
        case 1: whose = "yesterday’s"
        case 2...6:
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = "EEEE"
            whose = f.string(from: date) + "’s"
        default: whose = nil
        }
        if let whose { return whose + " " + (titled ?? "sermon") }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM"
        return (titled ?? "the sermon") + " (\(f.string(from: date)))"
    }

    /// The same with its first letter a capital, to start a line.
    static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}

extension StudyActions {
    func sermonVisits() -> [SermonVisit] { fetch(SermonVisit.self) }

    /// Records that this device was in a sermon (with the Bible place on screen, if any): its own
    /// record for the sermon is updated, or made; its visits beyond the newest 20 go. Never another device's.
    @discardableResult
    func sermonVisit(_ sermonUID: String, book: String = "", chapter: Int = 0, verse: Int = 0, writing part: String? = nil,
                     deviceID: String, at now: Date = .now) throws -> SermonVisit {
        try requireHistoryNow()

        let uid = SermonVisit.uid(deviceID: deviceID, sermonUID: sermonUID)
        let visit: SermonVisit
        if let existing = fetch(SermonVisit.self, #Predicate { $0.uid == uid }).max(by: { $0.visitedAt < $1.visitedAt }) {
            visit = existing
            visit.visitedAt = now
            visit.visits += 1
            visit.device = device
        } else {
            visit = SermonVisit(deviceID: deviceID, device: device, sermonUID: sermonUID, at: now)
            context.insert(visit)
        }
        if !book.isEmpty {
            visit.book = book
            visit.chapter = chapter
            visit.verse = verse
        }
        visit.activity = part == nil ? "reading" : "writing"
        if let part { visit.part = part }
        let mine = fetch(SermonVisit.self, #Predicate { $0.deviceID == deviceID }).sorted { $0.visitedAt > $1.visitedAt }
        var seen = Set<String>()
        for (i, old) in mine.enumerated() where i >= SermonResume.kept || !seen.insert(old.uid).inserted {
            if old !== visit { context.delete(old) }
        }
        try context.save()
        return visit
    }

    /// What unfinished work in a sermon's page is called: "Held by God · Sermon capture"; nil for any other note.
    /// A journal day's page is called by its day alone, "Journal, 2 December 2026": it has no parts, and
    /// is no sermon's capture.
    func sermonWorkReference(_ e: AppModel.Editing) -> String? {
        guard let uid = SermonRecord.sermonUID(of: e.anchor.resource) else { return nil }
        if let day = JournalDays.day(of: uid) { return JournalDays.title(day) }
        guard let sermon = sermon(uid) else { return nil }
        let part = e.noteUID.flatMap { note in items(in: sermon).first { $0.note.uid == note }?.part } ?? e.sermonPart ?? "capture"
        return sermon.displayTitle + " · " + (SermonRecord.partNames[part] ?? part)
    }
}

extension AppModel {
    static let answeredSermonsKey = "answeredSermonVisits"

    // MARK: Keeping this device's sermon visits

    /// The sermon you're in changed (`sermonUID`): once it has stayed `ReadingAcross.dwell`
    /// seconds, this device's visit to it is kept. Only for the app's windows (as places).
    func sermonShown(now: Date = .now) {
        guard continuity.keepsPlaces else { return }
        continuity.sermonTask?.cancel()
        continuity.sermonTask = nil
        guard let uid = sermonUID else {
            continuity.sermonSince = nil
            return
        }
        continuity.sermonSince = (uid, now)
        continuity.sermonTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ReadingAcross.dwell))
            // Not under his hands: the visit is a save (lane speed-audit-3). Half a minute at most.
            var waited = 0.0
            while UserActivity.idle < 1, waited < 30, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)); waited += 0.5 }
            guard !Task.isCancelled, let self, self.continuity.sermonSince?.uid == uid, self.sermonUID == uid else { return }
            self.continuity.sermonTask = nil
            self.keepSermonVisit(uid)
        }
    }

    /// Writes this device's visit to a sermon now, with the Bible chapter on screen (and `writing`,
    /// the part a page was just saved in).
    func keepSermonVisit(_ uid: String, writing part: String? = nil, at now: Date = .now) {
        // A journal day is never a sermon another device is offered to continue.
        guard continuity.keepsPlaces, !JournalDays.isJournal(uid), actions.sermon(uid) != nil else { return }
        let reading = chapter != nil && library.chapter(location.book, location.chapter) != nil
        do {
            try maintenanceActions.sermonVisit(uid, book: reading ? location.book : "", chapter: reading ? location.chapter : 0,
                                    verse: reading ? placeVerse : 0, writing: part, deviceID: Device.id, at: now)
        } catch {
            Store.log.error("Sermon visit not kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A Bible place counted (lane E's writePlace) while in a sermon: the sermon's visit takes it too.
    func placeKeptInSermon() {
        if let uid = currentSermon?.uid { keepSermonVisit(uid) }
    }

    /// A page of a sermon was saved here: writing in it is a visit at once.
    func sermonPageSaved(_ e: Editing) {
        guard let uid = SermonRecord.sermonUID(of: e.anchor.resource) else { return }
        let part = e.noteUID.flatMap { note in actions.sermon(uid).flatMap { s in actions.items(in: s).first { $0.note.uid == note }?.part } }
        keepSermonVisit(uid, writing: part ?? e.sermonPart ?? "capture")
    }

    /// Leaving the foreground: a sermon that has stayed long enough is written now.
    func flushSermonVisit(now: Date = .now) {
        guard let since = continuity.sermonSince, continuity.sermonTask != nil else { return }
        continuity.sermonTask?.cancel()
        continuity.sermonTask = nil
        if now.timeIntervalSince(since.at) >= ReadingAcross.dwell, sermonUID == since.uid { keepSermonVisit(since.uid, at: now) }
    }

    // MARK: Offering it on another device

    var answeredSermons: Set<String> { Set(defaults.stringArray(forKey: Self.answeredSermonsKey) ?? []) }

    /// A sermon another device was in to offer here, under the same rules as places (lane E):
    /// only for a while after the app opens or comes back, and only while offering is on.
    func sermonResumeOffer(now: Date = .now, ignoringWindow: Bool = false) -> SermonVisit? {
        _ = revision
        guard continuity.keepsPlaces, offersPlaces,
              ignoringWindow || now.timeIntervalSince(continuity.activeSince) < Continuity.offerWindow else { return nil }
        return SermonResume.offer(actions.sermonVisits(), places: actions.visits(), me: Device.id, current: sermonUID,
                                  answered: answeredSermons) { uid in
            !JournalDays.isJournal(uid) && (actions.sermon(uid).map { $0.deletedAt == nil } ?? false)
        }
    }

    /// "Continue Sunday’s “Held by God” from the iPad".
    func resumeTitle(_ visit: SermonVisit, now: Date = .now) -> String {
        "Continue \(SermonResume.naming(actions.sermon(visit.sermonUID), now: now)) from \(Device.phrase(visit.device))"
    }

    /// "Writing in Sermon capture · beside Romans 8:28 · 10:47".
    func resumeDetail(_ visit: SermonVisit) -> String {
        var parts: [String] = []
        if visit.activity == "writing", let part = SermonRecord.partNames[visit.part] { parts.append("Writing in \(part)") }
        if let place = visit.placeWords { parts.append((parts.isEmpty ? "Beside " : "beside ") + place) }
        parts.append(ReadingAcross.when(visit.visitedAt))
        return parts.joined(separator: " · ")
    }

    /// Continue (the sermon's page, and the reader at the place read beside it, else its main
    /// passage) or keep this device's place. Either way that visit isn't offered again, nor the
    /// place card from that device it stood in for.
    func answerResume(_ visit: SermonVisit, go: Bool) {
        let kept = [visit.key] + (defaults.stringArray(forKey: Self.answeredSermonsKey) ?? [])
        defaults.set(Array(kept.prefix(30)), forKey: Self.answeredSermonsKey)
        if let place = placeOffer(ignoringWindow: true), place.deviceID == visit.deviceID {
            defaults.set(Array(([place.key] + (defaults.stringArray(forKey: Self.answeredPlacesKey) ?? [])).prefix(30)), forKey: Self.answeredPlacesKey)
        }
        if go, let sermon = actions.sermon(visit.sermonUID), sermon.deletedAt == nil {
            if let place = visit.place, library.chapter(place.book, place.chapter) != nil {
                show(place)
            } else if let main = sermon.mainPassage, library.chapter(main.book, main.chapter) != nil {
                show(main)
            }
            openSermonBox(sermon)
            message = "Back in “\(sermon.displayTitle)” where \(Device.phrase(visit.device)) left off"
        }
        revision += 1
    }

    /// Lane E's card for unfinished work, named for the sermon when it's a sermon's page:
    /// "Continue Sunday’s “Held by God” from the iPad" (else lane E's own words).
    func workOfferTitle(_ record: WorkInProgress, now: Date = .now) -> String {
        guard let e = record.editing, let uid = SermonRecord.sermonUID(of: e.anchor.resource) else {
            return "Continue the note you started \(Self.whose(record))"
        }
        // A journal day's page: by the journal, never as a sermon ("Continue Sunday’s sermon").
        if JournalDays.isJournal(uid) {
            return record.deviceID == Device.id ? "Continue your journal page, left unsaved on this \(Device.kind)"
                : "Continue your journal page from \(Device.phrase(record.device))"
        }
        guard let sermon = actions.sermon(uid) else { return "Continue the note you started \(Self.whose(record))" }
        let name = SermonResume.naming(sermon, now: now)
        return record.deviceID == Device.id ? "Continue \(name), left unsaved on this \(Device.kind)" : "Continue \(name) from \(Device.phrase(record.device))"
    }
}
