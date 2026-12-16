import Foundation
import SwiftData

// Lane speed-audit-3 (2026-11-06): the reads the Mac still made on the main thread when a button was
// pressed, each kept until the study changes and made in a quiet moment before the button is pressed.
// On a copy of his study, opening Today scanned every note for its questions and its actions
// (1.1 s), asked twice per prayer whether an update may be suggested (0.3 s, each asking reading
// every prayer row and every note), and the sermon box built the mark reader's vocabulary from a
// hundred notes (0.2 s) each time it opened.

extension AppModel {
    /// Every question (or prayer, or action) in the study, as `StudyActions.allQuestions` gives
    /// them, read once per change of the study: Today's lists asked at every open.
    func allQuestionsKept(purpose: QuestionPurpose = .question) -> [QuestionItem] {
        let stamp = self.stamp(of: Self.questionEntities), hard = self.stamp(of: Self.questionHardEntities)
        let clean = !actions.context.hasChanges, key = purpose.rawValue
        if clean, let memo = questionsMemo[key], memo.stamp == stamp { return memo.items }
        // Only the writing changed (a stroke, a page saved, a sermon's leaf made): the kept list stands,
        // a flag's region or page index at most a moment behind, and the quiet moment reads it again
        // (`refreshQuestions`). Scanned at once, a sermon's open held the Mac 2.8 s (lane speed-audit-4).
        if clean, let memo = questionsMemo[key], memo.hard == hard { return memo.items }
        ReaderWork.count("questionsScanned")
        let items = TimingWork.span(.questions) { actions.allQuestions(purpose: purpose) }  // named in its stall (lane ipad-freezes)
        if clean { questionsMemo[key] = (stamp, hard, items) }
        return items
    }

    /// Today's lists when the kept one won't do (the first after a launch, or after a change of the
    /// writing): the leaves the handwritten questions are on get their pages and the questions their
    /// regions one leaf a step, the main actor let go between, so the scan after finds them built
    /// (lane speed-audit-9: built inside the scan they held the Mac 1–5 s at Today's first open).
    /// Nil when cancelled (a newer run, or the page gone): no scan then, the list keeps what it shows.
    /// `showing`: whether the list's page is in front. Between leaves the run waits while it isn't, and for a
    /// press just made to be drawn: running on behind the page he'd left, the steps took the main thread from
    /// whatever he opened next (All notes froze 2 s with Today's lists preparing, lane speed-audit-13).
    func questionsKeptPaced(purpose: QuestionPurpose = .question, showing: () -> Bool = { true }) async -> [QuestionItem]? {
        let key = purpose.rawValue
        // A launch on Today: a marked leaf's page needs the study-wide reading, so this built it in front of the
        // window's first frame. After the launch's steps, as the prayers wait (`loadPrayersWhenReady`, lane ipad-2x).
        await launchReadingBuilt()
        if Task.isCancelled { return nil }
        if !actions.context.hasChanges, let memo = questionsMemo[key],
           memo.stamp == stamp(of: Self.questionEntities) || memo.hard == stamp(of: Self.questionHardEntities) { return memo.items }
        // Unsaved edits: the leaf cache is off, so a step would build what the scan builds again.
        if actions.context.hasChanges { return allQuestionsKept(purpose: purpose) }
        let flags = actions.fetch(QuestionFlag.self).filter { $0.kind == "ink" && $0.removedAt == nil && $0.leafUID != nil }
        var patience = 1.0  // the run's whole wait for presses to be drawn (a moving pointer counts as input)
        for (uid, onLeaf) in Dictionary(grouping: flags, by: { $0.leafUID ?? "" }).sorted(by: { $0.key < $1.key }) {
            await roomToPrepare(showing: showing, patience: &patience)
            if Task.isCancelled { return nil }
            if let leaf = actions.leaf(uid), leaf.removedAt == nil { await actions.prepareLeafShown(leaf) }  // on a worker
            if Task.isCancelled { return nil }
            await MainSteps.step {
                if let leaf = actions.leaf(uid), leaf.removedAt == nil {
                    _ = actions.leafPages(leaf)
                    let pieces = actions.writingPieces(place: uid)
                    for flag in onLeaf { _ = actions.leafFlagRegion(flag, leaf: leaf, pieces: pieces) }
                    ReaderWork.count("questionLeavesPrepared")
                }
            }
        }
        await roomToPrepare(showing: showing, patience: &patience)
        guard !Task.isCancelled else { return nil }  // a cancelled run never scans in one block
        return allQuestionsKept(purpose: purpose)
    }

    /// Returns when the page is in front and the last press has had its moment, or the run is cancelled.
    /// `patience`: what's left of the run's wait for presses, a second over the whole run (the pointer moving
    /// counts as input, and a list shouldn't wait on it; its review, per leaf it could have been 51 s).
    private func roomToPrepare(showing: () -> Bool, patience: inout Double) async {
        while !Task.isCancelled {
            guard showing() else { try? await Task.sleep(for: .milliseconds(400)); continue }
            if UserActivity.idle >= Self.pressSettles || patience <= 0 { return }
            try? await Task.sleep(for: .milliseconds(60))
            patience -= 0.06
        }
    }
    nonisolated static let pressSettles: TimeInterval = 0.3

    /// The questions and actions read again when their writing changed since (the quiet moment's step).
    func refreshQuestions() {
        let stamp = self.stamp(of: Self.questionEntities)
        var read = false
        for purpose in [QuestionPurpose.question, .action] {
            guard let memo = questionsMemo[purpose.rawValue], memo.stamp != stamp else { continue }
            questionsMemo[purpose.rawValue] = nil
            _ = allQuestionsKept(purpose: purpose)
            read = true
        }
        if read { keptReadsEpoch += 1 }
    }

    /// The mark reader's vocabulary (his notes' words, the notebooks' names), read once per change
    /// of the study: the drawing box asked for it at every open.
    /// `settled`: the opening of the box, which takes the last list when there's one (a note's words at most
    /// a save behind, for reading a handwritten label; the quiet moment reads it again, lane speed-audit-12).
    func markVocabularyKept(settled: Bool = false) -> [String] {
        let stamp = self.stamp(of: Self.vocabularyEntities), clean = !actions.context.hasChanges
        if clean, let memo = markVocabularyMemo, settled || memo.stamp == stamp { return memo.words }
        ReaderWork.count("markVocabularyBuilt")
        let words = actions.markVocabulary()
        if clean { markVocabularyMemo = (stamp, words) }
        return words
    }

    /// Whether an update to a prayer may be suggested today (no active contact or text-discussion
    /// boundary): the prayer rows checked once per change for every button on the page, not twice
    /// for each (`checkPrayerReads` reads every prayer row, note and revision).
    func prayerUpdateSuggestionAllowed(_ item: PrayerItem) -> Bool {
        let day = (try? actions.prayerDay(at: prayerClockDate(.now)).key) ?? ""
        let stamp = self.stamp(of: Self.prayerEntities, prefixed: "Prayer") + "|" + day, clean = !actions.context.hasChanges
        if clean, prayerSuggestionMemo.stamp == stamp, let known = prayerSuggestionMemo.allowed[item.id] { return known }
        if prayerSuggestionMemo.stamp != stamp { prayerSuggestionMemo = (stamp, [:]) }
        do {
            if !clean || prayerReadsCheckedStamp != stamp {
                ReaderWork.count("prayerReadsChecked")
                try actions.checkPrayerReads()
                if clean { prayerReadsCheckedStamp = stamp }
            }
            let allowed = try actions.activePrayerBoundaries(prayerUID: item.id, kind: "contact", on: day, readsChecked: true).isEmpty
                && actions.activePrayerBoundaries(prayerUID: item.id, kind: "text-discussion", on: day, readsChecked: true).isEmpty
            if clean { prayerSuggestionMemo.allowed[item.id] = allowed }
            return allowed
        } catch { return false }
    }

    /// Prayer's data for Today's hand card (`PrayerUI.load`: every prayer row, note and revision, 0.2 s
    /// on his study), read once per change of the prayer rows, the notes and the day.
    func prayerUIKept() throws -> PrayerUI.Data {
        let stamp = self.stamp(of: Self.prayerEntities, prefixed: "Prayer") + "|\(pulse.prayerRevision)|\(pulse.dayRevision)"
        let clean = !actions.context.hasChanges
        if clean, let memo = prayerUIMemo, memo.stamp == stamp { return memo.data }
        ReaderWork.count("prayerUILoaded")
        let data = try PrayerUI.load(actions)
        if clean { prayerUIMemo = (stamp, data) }
        return data
    }

    // MARK: A quiet moment's reads

    /// After a change (and after the launch), what Today, All notes and the sermon box will read is
    /// read in a pause of his input, so the button finds it kept. Never with the drawing box or the
    /// sermon's page open, never with an unsaved edit in the context, and each step short, with the
    /// run loop between them.
    /// `after`: how long after the change (or the launch) the first look comes. Five seconds, and five
    /// seconds without input: at two the reads landed in the pause right after his last stroke (the
    /// gate's book-page checks measure that pause), and a step is a hitch if he starts again just then.
    func warmSoon(after: Duration = .seconds(5)) {
        warmTask?.cancel()
        // Not under XCTest unless a test asks (`warmsInTests`): a model's warm-up fired seconds later
        // in another test and moved its counts (the gate, 2026-11-06).
        guard Self.warmsInTests || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        warmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: after)
            var waited = 0.0
            while let self, !Task.isCancelled, !self.mayWarm, waited < 120 {
                try? await Task.sleep(for: .milliseconds(500))
                waited += 0.5
            }
            guard let self, !Task.isCancelled, self.mayWarm else { return }
            await self.warmReads()
        }
    }

    /// Whether a quiet moment's read may hold the main thread now: no drawing box or sermon page open,
    /// no page being written on (the index's writers), no unsaved edit, five seconds without input.
    var mayWarm: Bool {
        drawing == nil && !sermonScrollInFront && !(handwritingIndex?.paused ?? false)
            && !actions.context.hasChanges && UserActivity.idle >= Self.warmIdle
    }
    static let warmIdle: TimeInterval = 5
    /// The pause the handwriting inventory waits for once a launch's first reading is done: its build is the
    /// longest hold of the quiet moment's work. The first reading keeps the ordinary pause (`warmIdle`), since
    /// search and the page's references wait on it.
    static let inventoryIdle: TimeInterval = 15
    /// Tests that want the quiet moment's reads set this; every other test runs without them.
    nonisolated(unsafe) static var warmsInTests = false

    /// The reads, one by one, each skipped when its kept copy is current; stopped as soon as he's
    /// back (the next change schedules them again).
    func warmReads() async {
        // The leaves' pages first, one leaf a step (the scan of the questions and the cards' previews
        // read them; built all at once they held the main thread a second on his study).
        // Not a journal day's (lane journal): a day's page is read when he opens it, never all of them
        // after each launch.
        for leaf in WritingLeaves.resolved(actions.studyLeafRows()) where leaf.removedAt == nil {
            guard !Task.isCancelled, mayWarm else { return }
            await actions.prepareLeafShown(leaf)  // on a worker
            guard !Task.isCancelled, mayWarm else { return }
            await MainSteps.step {  // a real turn for the window between steps (lane speed-audit-14)
                TimingLog.ownWork(.warm)  // w1-launch-sermon: named in the stall it may cause
                _ = actions.leafPages(leaf)
                ReaderWork.count("warmSteps")
            }
        }
        let steps: [() -> Void] = [
            // The Journal page's lists first, one read of the days' records and one of their passages (no pieces, no
            // ink): read on the tap, five years of days held the page 60 ms as it came forward (lane journal-speed).
            { _ = self.journalRows() },
            { self.refreshQuestions() },
            { _ = self.allQuestionsKept() },
            { _ = self.allQuestionsKept(purpose: .action) },
            { self.refreshRelatedIndex() },
            { if UserActivity.idle >= Self.inventoryIdle { TimingLog.ownWork(.handwritingIndex); self.refreshHandwritingInventory() } },  // w1-launch-sermon  // its long pause, as the index's (lane speed-audit-13)
            { _ = self.markVocabularyKept() },
            { _ = try? self.prayerUIKept() },
            { _ = self.trashed() },
        ]
        for step in steps {
            guard !Task.isCancelled, mayWarm else { return }
            await MainSteps.step {
                TimingLog.ownWork(.warm)  // w1-launch-sermon: named in the stall it may cause
                step()
                ReaderWork.count("warmSteps")
            }
        }
        // All notes' first cards: the top of each page as the card shows it, its picture painted on
        // a worker (PreviewPictures), for the newest notes with a drawing.
        let live = actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).sorted { $0.createdAt > $1.createdAt }
        var warmed = 0
        for note in live where warmed < Self.cardsWarmed {
            guard !Task.isCancelled, mayWarm else { return }
            guard let uid = DrawingFormat.references(in: actions.body(note)).first else { continue }
            warmed += 1
            let key = note.uid + "/" + uid + "/" + historyMode.key
            var read: DrawingPreview?
            await MainSteps.step { read = DrawingPreview.of(key, stamp: notePictureStamp, load: { noteDrawing(uid, noteUID: note.uid) }) }
            if let read {
                _ = await PreviewPictures.picture(.init(id: key, version: read.version, dark: PreviewPictures.darkPaper), of: read)
            }
            ReaderWork.count("warmSteps")
        }
    }
    static let cardsWarmed = 12
    /// What each kept read follows (AppModel.stamp): the models it reads.
    static let questionEntities = ["Note", "NoteRevision", "QuestionFlag", "Drawing", "WritingLeaf", "WritingPiece", "WritingChange",
                                   "SermonSession", "SermonEntry", "HandwritingCorrection"]
    static let vocabularyEntities = ["Note", "NoteRevision", "Notebook"]
    /// Without which a question can't appear, go, or change its words: a change of the rest waits for the quiet moment.
    static let questionHardEntities = ["Note", "NoteRevision", "QuestionFlag"]
    static let prayerEntities = ["Note", "NoteRevision", "QuestionFlag"]
}
