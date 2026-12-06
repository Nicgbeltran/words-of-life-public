import Foundation
import SwiftData

// Sermon notes that start in one line, show the passage beside, end with a card and come back the next morning
// (lane w1-launch-sermon, S10–S12; docs/lanes/w1-launch-sermon.md). The model's half; the views are SermonStartLine
// (Views/SermonCapture.swift), SermonCaptureBeside, SermonEndCard and SermonReviewCard. Every write goes through an
// existing StudyActions call a Claude op already makes (`sermon`, `studyRun`): no new op, model or attribute.

extension AppModel {
    // The way in is `beginSermonNotes()` (App/TilesModel.swift, already there: the Sermon button's start). The start
    // line comes with every sermon box that opens on a new sermon, however it was started.

    // MARK: S10, the start line

    static let startSkippedKey = "sermonStartSkipped"

    /// Decided once per run as the sermon's box first opens (`openSermonBox`): a sermon with nothing written and no
    /// main passage opens with the start line; a sermon reopened later with writing, or restored at launch, doesn't.
    func noteStartLine(_ sermon: SermonSession) {
        // A journal day has no speaker, title or main passage to ask for (lane journal): never the start line.
        guard JournalBox(sermonUID: sermon.uid) == nil else { return }
        guard sermonSession.startLine[sermon.uid] == nil else { return }
        let writing = !actions.sermonPieces(sermon.uid).isEmpty || !actions.items(in: sermon).isEmpty
        sermonSession.startLine[sermon.uid] = SermonStart.opensWithStartLine(hasWriting: writing, hasMainPassage: sermon.mainPassage != nil)
    }

    /// The sermons whose start line was skipped on this device: read once as the session's state is made
    /// (`SermonSessionState.of`), written back when it changes (never by a debug copy, which shares the installed app's
    /// preferences). The getter only reads: it runs inside the box head's update.
    var startSkipped: [String] {
        get { sermonSession.startSkipped }
        set {
            let kept = Array(newValue.suffix(SermonStart.skippedKept))
            sermonSession.startSkipped = kept
            if Self.keepsViewSettings { defaults.set(kept, forKey: Self.startSkippedKey) }
        }
    }

    /// Whether the box's passage row holds the start line for this sermon now.
    func showsStartLine(_ sermon: SermonSession) -> Bool {
        guard JournalBox(sermonUID: sermon.uid) == nil else { return false }  // a journal day: the row is Go to & cite at once
        return SermonStart.showsStartLine(openedWithIt: sermonSession.startLine[sermon.uid] ?? false,
                                   hasMainPassage: sermon.mainPassage != nil, skipped: startSkipped.contains(sermon.uid))
    }

    /// Skip: the line goes for this sermon at once, and nothing is written in the study.
    func skipStartLine(_ uid: String) {
        guard !startSkipped.contains(uid) else { return }
        startSkipped = startSkipped + [uid]
    }

    /// The start line's speaker suggestion: the latest other sermon's speaker. Only a suggestion: written when taken.
    func rememberedSpeaker(excluding uid: String) -> String? {
        let heard = actions.sermons().filter { $0.deletedAt == nil }.map {
            SermonStart.Heard(uid: $0.uid, speaker: $0.speaker, heldOn: $0.heldOn, createdAt: $0.createdAt)
        }
        return SermonStart.rememberedSpeaker(heard, excluding: uid)
    }

    /// The book name the passage field offers for what's typed.
    func passageCompletion(_ typed: String) -> String? {
        SermonStart.bookCompletion(typed, books: books.map { (name: $0.name, chapters: $0.chapters) })
    }

    /// The start line's speaker or title, on the sermon it was typed for (by its uid: a field committed after the
    /// sermon ended still lands on its own sermon).
    func keepStartField(_ uid: String, title: String? = nil, speaker: String? = nil) {
        guard let sermon = actions.sermon(uid) else { return }
        renameSermon(sermon, title: title, speaker: speaker)
    }

    enum StartField: Sendable { case title, speaker }

    enum StartFieldKept: Equatable, Sendable {
        /// Written, or already the sermon's.
        case kept
        /// Nothing new typed since the line last kept or loaded the field: nothing written.
        case unchanged
        /// The sermon's value changed elsewhere (its Details, Claude's `sermon` op, another device) since the line kept
        /// or loaded it: a stale edit, refused. `overriding` (his Return after being told) writes his words.
        case changedElsewhere(String)
    }

    /// The start line's field kept on the value it last kept or loaded (`base`), so a field never writes old words over
    /// newer ones: what's unchanged since is never written again (Skip, the line going away), and a value changed
    /// elsewhere meanwhile is refused unless he presses Return after being told (`overriding`).
    func keepStartField(_ uid: String, _ field: StartField, _ words: String, base: String, overriding: Bool = false) -> StartFieldKept {
        func line(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        guard let sermon = actions.sermon(uid), sermon.deletedAt == nil else { return .unchanged }
        let typed = line(words), now = field == .title ? sermon.title : sermon.speaker
        guard !typed.isEmpty, typed != line(base) else { return .unchanged }
        if typed == now { return .kept }
        if now != line(base), !overriding { return .changedElsewhere(now) }
        renameSermon(sermon, title: field == .title ? typed : nil, speaker: field == .speaker ? typed : nil)
        return (field == .title ? sermon.title : sermon.speaker) == typed ? .kept : .unchanged
    }

    /// The start line's passage, which is the row's Go to & cite field while there's no main passage: it becomes the
    /// main passage (the passage editor's parsing: the first, then any others after ;, cited), the Bible goes there
    /// where it shows, and the passage beside turns to it. A problem comes back to say in the row.
    func keepStartPassage(_ uid: String, typed: String) -> String? {
        guard let sermon = actions.sermon(uid) else { return "This sermon isn't here any more" }
        switch setSermonPassages(sermon, typed: typed) {
        case .problem(let words): return words
        case .set(let main, _):
            sermonSession.beside = nil  // the main passage now, not one gone to
            if sermonBoxInTab == nil || bibleOnScreen { show(main) }
            return nil
        }
    }

    // MARK: S11, the passage beside

    /// What the Notes tab beside a sermon's box shows: the last passage gone to from the box, else the main passage.
    func sermonBesidePassage(_ uid: String) -> (passage: PassageRef, fromBox: Bool)? {
        if let beside = sermonSession.beside, beside.sermon == uid { return (beside.passage, true) }
        return actions.sermon(uid)?.mainPassage.map { ($0, false) }
    }

    /// A passage gone to from the box (the field's Return, a strip chip): the passage beside turns to it. Called from
    /// a tap or a Return, never inside a view update (lane S1's cycle).
    func sermonBesideGoes(_ uid: String, to passage: PassageRef) {
        if actions.sermon(uid)?.mainPassage?.formatted == passage.formatted { sermonSession.beside = nil; return }
        sermonSession.beside = (uid, passage)
    }

    /// The passage beside's chip back to the main passage.
    func sermonBesideBackToMain() { sermonSession.beside = nil }

    // MARK: S12, the tab it came from

    /// The sermon's tab first opened in a tile: the tab in front there before it (never a sermon's tab, whose front
    /// would open another box) is where End sermon goes back to.
    func noteSermonCameFrom(_ uid: String, before fronts: [(tile: String, front: String?)]) {
        let tab = TabPage.sermonScroll(uid).id
        guard sermonSession.cameFrom[uid] == nil, let tile = tiles.tile(holding: tab),
              let previous = fronts.first(where: { $0.tile == tile.id })?.front, previous != tab,
              !previous.hasPrefix("sermon-scroll") else { return }
        sermonSession.cameFrom[uid] = previous
    }

    /// After the sermon's tab closed in `tile`: the tab it came from comes forward again, if it's still there.
    func returnToSermonCameFrom(_ uid: String, tile: String?) {
        guard let back = sermonSession.cameFrom.removeValue(forKey: uid), let tile,
              tiles.tile(holding: back)?.id == tile else { return }
        tiles.select(back)
    }

    // MARK: S12, the end card's main point

    /// The After the sermon run on a sermon still under way, if any.
    func afterSermonRun(_ uid: String) -> StudyRun? {
        actions.workflowRuns().first { $0.sermonUID == uid && $0.builtInID == SermonReview.builtInID && $0.status == "active" }
    }

    /// Any After the sermon run on a sermon, under way, finished or in Trash: Today's offer has gone then.
    func hasAfterSermonRun(_ uid: String) -> Bool {
        actions.workflowRuns(includeRemoved: true).contains { $0.sermonUID == uid && $0.builtInID == SermonReview.builtInID }
    }

    /// The main point a card loaded: its words and the revision they are (nil: there was none yet).
    struct LoadedMainPoint: Equatable {
        var body: String
        var revision: String?
    }

    /// The After the sermon run the end card reads its main point from and keeps it in: the one under way, else the
    /// latest finished (never one in Trash). Reading and keeping go to the same run, so a main point changed after the
    /// study was finished amends that study rather than starting a second one (w1-wave review, finding 1).
    func mainPointRun(_ uid: String) -> StudyRun? {
        afterSermonRun(uid) ?? actions.workflowRuns().first { $0.sermonUID == uid && $0.builtInID == SermonReview.builtInID }
    }

    /// The end card's main point: the answer to After the sermon's first step on that sermon, in the run it was loaded
    /// from (`mainPointRun`). Under way, the run then moves on to its passages: the same writes as the ops
    /// `studyRun start` (with `sermon`), `answer` and `go`. Finished, the answer changes in it and nothing else does (its
    /// step, status and finished date stay). A new run starts only when the sermon has none at all
    /// (`hasAfterSermonRun`); with only one in Trash, his words are kept beside as a main point page. Kept again, it's a
    /// new revision on the same answer note.
    ///
    /// `loaded`: the revision the card loaded (`loadedSermonMainPoint`), its base. A newer main point kept since (by
    /// Claude's `studyRun answer`, or After the sermon on another device) is a stale edit: refused, with a problem that
    /// says so, as stale edits are everywhere else. `nil` takes the current revision as the base (a caller that loaded
    /// nothing to compare).
    @discardableResult
    func keepSermonMainPoint(_ uid: String, _ words: String, loaded: LoadedMainPoint? = nil) -> Bool {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        guard let sermon = actions.sermon(uid), sermon.deletedAt == nil,
              let method = actions.workflowMethod(SermonReview.methodID) else { return false }
        if let loaded, let now = loadedSermonMainPoint(uid), now.revision != loaded.revision {
            problem = Self.newerMainPointProblem(now.body)
            return false
        }
        guard let run = mainPointRun(uid) else {
            if hasAfterSermonRun(uid) {
                // Its only After the sermon study is in Trash: never a second one, never written into one in Trash.
                guard keepMainPointBeside(uid, text) else { return false }
                message = Self.mainPointBesideTrashMessage
                return true
            }
            return save {
                let run = try actions.startWorkflow(method, anchor: SermonRecord.anchor(uid), sermonUID: uid)
                _ = try actions.answerWorkflow(run, step: SermonReview.mainStep, body: text, baseUID: nil, library: library)
                if run.currentStepID == SermonReview.mainStep { try actions.moveWorkflow(run, to: SermonReview.nextStep) }
            }
        }
        let base = actions.workflowAnswer(run.uid, SermonReview.mainStep)?.noteUID.flatMap { actions.note($0) }
            .flatMap { actions.current($0)?.uid }
        if run.status == "active" {
            return save {
                _ = try actions.answerWorkflow(run, step: SermonReview.mainStep, body: text, baseUID: base, library: library)
                if run.currentStepID == SermonReview.mainStep { try actions.moveWorkflow(run, to: SermonReview.nextStep) }
            }
        }
        return save { try amendFinishedMainPoint(run, text, base: base) }
    }

    /// A finished After the sermon study's main point changed from the end card: the answer written in that study, in
    /// one commit, never reopened. `answerWorkflow` answers only a study under way, so the run is open only inside this
    /// commit, and its status, finished date and step are as they were before anything is saved; a failure rolls the
    /// whole change back.
    private func amendFinishedMainPoint(_ run: StudyRun, _ text: String, base: String?) throws {
        let context = actions.context
        guard !context.hasChanges else { throw StudyActions.Problem.message("Save the pending study change first") }
        let status = run.status, completed = run.completedAt, step = run.currentStepID
        do {
            run.status = "active"
            _ = try actions.answerWorkflow(run, step: SermonReview.mainStep, body: text, baseUID: base, library: library, saving: false)
            run.status = status
            run.completedAt = completed
            run.currentStepID = step
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    static let mainPointBesideTrashMessage = "This sermon’s After the sermon study is in Trash, so the main point is kept beside it, a main point page of this sermon."

    static func newerMainPointProblem(_ newer: String) -> String {
        "A newer main point was kept meanwhile: “\(newer)”."
    }

    // MARK: S12, the end card's words before they're kept

    /// The end card's words not yet kept, with their sermon and the revision they were typed on: kept in this device's
    /// preferences as they're typed (beside the open note's, `unsavedKey`, for the same store and window), one entry per
    /// sermon, so a crash, a quit or another sermon's card doesn't lose them. The next launch, or the card closing, opens
    /// the card on the latest waiting (`recoverEndCard`). Like the open note's, a copy until it's kept: the main point
    /// itself is a note revision in the study.
    struct UnkeptMainPoint: Codable, Equatable, Sendable {
        var sermonUID: String
        var title: String
        var words: String
        var base: String?
        var typedAt: Date?
    }

    var unkeptMainPointKey: String { "unsavedMainPoint:" + Self.storeName(Store.folder.path) + (slot == 0 ? "" : "#\(slot)") }

    private var unkeptMainPoints: [String: UnkeptMainPoint] {
        get {
            defaults.data(forKey: unkeptMainPointKey).flatMap { try? JSONDecoder().decode([String: UnkeptMainPoint].self, from: $0) } ?? [:]
        }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: unkeptMainPointKey) }
            else if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: unkeptMainPointKey) }
        }
    }

    /// What one sermon's card holds now: kept while it differs from what's kept in the study, cleared when it doesn't.
    /// Only that sermon's entry changes.
    func noteEndCardWords(for uid: String, _ unkept: UnkeptMainPoint?) {
        var all = unkeptMainPoints
        if var unkept, !unkept.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            unkept.sermonUID = uid
            unkept.typedAt = unkept.typedAt ?? .now
            all[uid] = unkept
        } else {
            all[uid] = nil
        }
        unkeptMainPoints = all
    }

    /// The card's words not yet kept, for this sermon (the card's first look).
    func unkeptMainPoint(_ uid: String) -> UnkeptMainPoint? { unkeptMainPoints[uid] }

    /// At launch, beside the open note's recovery, and when a card closes: an end card closed by a crash, a quit or
    /// another sermon's card with words not yet kept opens again on them, on their sermon, with the revision they were
    /// typed on (so a newer one is still refused). The latest first; the rest wait their turn, never dropped.
    func recoverEndCard() {
        guard sermonSession.endCard == nil else { return }
        let waiting = unkeptMainPoints.values.sorted { ($0.typedAt ?? .distantPast) > ($1.typedAt ?? .distantPast) }
        // A sermon not here (not arrived, or in Trash): its words wait. Never a journal day: it has no End sermon
        // and no end card ("Kept under Sermons I heard" isn't where a day is kept; lane journal).
        guard let sermon = waiting.lazy.filter({ JournalBox(sermonUID: $0.sermonUID) == nil })
            .compactMap({ self.actions.sermon($0.sermonUID) }).first(where: { $0.deletedAt == nil }) else { return }
        sermonSession.endCard = SermonReview.EndCard(sermonUID: sermon.uid, title: sermon.displayTitle, compared: nil)
    }

    /// The end card's main point as kept, with its revision: what the card loads, and its base when it keeps.
    func loadedSermonMainPoint(_ uid: String) -> LoadedMainPoint? {
        guard let run = mainPointRun(uid),
              let note = actions.workflowAnswer(run.uid, SermonReview.mainStep)?.noteUID.flatMap({ actions.note($0) }),
              let current = actions.current(note) else { return nil }
        return LoadedMainPoint(body: current.body, revision: current.uid)
    }

    /// The end card's main point as kept, to show again.
    func sermonMainPoint(_ uid: String) -> String? { loadedSermonMainPoint(uid)?.body }

    /// A main point refused because a newer one was kept meanwhile: his words kept beside it at once, as a main point
    /// page of the sermon (After the sermon's part), a note in the study like any other, so they sync, export and come
    /// back from Trash, and nothing is written over. True when they're kept.
    @discardableResult
    func keepMainPointBeside(_ uid: String, _ words: String) -> Bool {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let sermon = actions.sermon(uid), sermon.deletedAt == nil else { return false }
        return save { _ = try actions.addPage(to: sermon, body: text, part: "study", kind: "point", title: Self.mainPointBesideTitle) }
    }

    static let mainPointBesideTitle = "Main point from the end card"

    static func keptBesideProblem(_ newer: String) -> String {
        newerMainPointProblem(newer) + " Yours is kept beside it, a main point page of this sermon."
    }

    // MARK: S10, start line fields refused as it goes

    /// The start line went (Skip can't while one is refused; End sermon can) with fields refused because the sermon's
    /// values changed elsewhere: his words are said in the window, all of them in one problem, never dropped without a
    /// word.
    func startFieldsNotKept(title: (words: String, now: String)?, speaker: (words: String, now: String)?) {
        guard let said = Self.startFieldsNotKeptProblem(title: title, speaker: speaker) else { return }
        problem = said
    }

    static func startFieldsNotKeptProblem(title: (words: String, now: String)?, speaker: (words: String, now: String)?) -> String? {
        func one(_ name: String, _ field: (words: String, now: String)) -> String {
            "your \(name) “\(field.words.trimmingCharacters(in: .whitespacesAndNewlines))” (it was changed to “\(field.now)”)"
        }
        let parts = [title.map { one("title", $0) }, speaker.map { one("speaker", $0) }].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        let words = parts.joined(separator: " and ")
        return "Not kept, changed elsewhere meanwhile: " + words + ". Change it in the sermon's Details to use yours."
    }

    /// The end card closed: the next card with words waiting, if any, opens (`recoverEndCard`).
    func closeSermonEndCard() {
        sermonSession.endCard = nil
        recoverEndCard()
    }

    // MARK: S12, the next morning: "After Sunday's sermon"

    static let reviewDismissedKey = "sermonReviewNotNow"

    var reviewDismissed: [String] {
        get { sermonSession.reviewDismissed }
        set {
            let kept = Array(newValue.suffix(SermonReview.dismissedKept))
            sermonSession.reviewDismissed = kept
            if Self.keepsViewSettings { defaults.set(kept, forKey: Self.reviewDismissedKey) }
        }
    }

    /// Today's offer: the latest sermon held 1–6 days ago with something in it and no After the sermon run. One look
    /// at the sermons of those six days.
    func sermonReviewOffer() -> SermonReview.Offer? {
        let window = SermonReview.window(today: today)
        let dismissed = Set(reviewDismissed)
        let candidates = actions.sermons().compactMap { s -> SermonReview.Candidate? in
            guard let held = s.heldOn, window.contains(held) else { return nil }
            return SermonReview.Candidate(uid: s.uid, title: s.displayTitle, heldOn: held, inTrash: s.deletedAt != nil,
                                          hasWriting: !actions.sermonPieces(s.uid).isEmpty || !actions.items(in: s).isEmpty,
                                          hasRun: hasAfterSermonRun(s.uid), dismissed: dismissed.contains(s.uid))
        }
        return SermonReview.offer(candidates, today: today)
    }

    /// Start: After the sermon on that sermon, open at its first step.
    func startSermonReview(_ uid: String) {
        guard let sermon = actions.sermon(uid), sermon.deletedAt == nil,
              let method = actions.workflowMethod(SermonReview.methodID) else { return }
        guard canReplaceEditor(then: { [weak self] in self?.startSermonReview(uid) }) else { return }
        var started: StudyRun?
        if save({ started = try afterSermonRun(uid) ?? actions.startWorkflow(method, anchor: SermonRecord.anchor(uid), sermonUID: uid) }),
           let run = started {
            resumeWorkflow(run)
        }
    }

    /// Not now: the offer goes for that sermon on this device.
    func dismissSermonReview(_ uid: String) {
        guard !reviewDismissed.contains(uid) else { return }
        reviewDismissed = reviewDismissed + [uid]
    }
}
