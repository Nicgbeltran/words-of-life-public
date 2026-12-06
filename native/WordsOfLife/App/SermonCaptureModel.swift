import Foundation
import SwiftData

// Writing a sermon down as it's preached (docs/native-plan.md decision 57; ideas 9, 10, 19, 20, 63
// and 64 of docs/newcomer-walkthrough.md), on the sermon record (decision 51) and the sermon
// screens' model (App/SermonModel.swift, decision 55). The screens are Views/SermonCapture.swift
// and the drawing box's sermon rows and toolbar (Views/DrawingSheet.swift).
//
// Nothing here may slow ink, take focus or pop up during a sermon: a passage that can't be read is
// said in the box's own row (never `problem`, which is an alert), citing says nothing (the strip's
// new chip is the answer), and going to a passage moves only the reader, never the page.

/// A chip in a sermon's passage strip (idea 20): its main passage first, then those it cited, in
/// their order.
struct SermonStripChip: Identifiable, Equatable {
    /// "main", or the cited passage's record.
    var id: String
    var passage: PassageRef
    var isMain: Bool
    /// The reader is on it now: its chapter, and the selected verses within it when any are.
    var reading: Bool
    var label: String { passage.formatted }
}

/// What a passage typed while writing did (idea 19).
enum CaptureGo: Equatable {
    /// Gone there; `cited` when it was put on the sermon's list now, `already` when it was there
    /// (or is the main passage).
    case went(PassageRef, cited: Bool, already: Bool)
    /// Not a passage: the words to say beside the field.
    case notAPassage(String)
}

/// What the passages typed in a sermon's passage editor did (lane sermon-passages).
enum SermonPassagesEdit: Equatable {
    /// Done: `main` is the main passage, `cited` the others typed (cited unless they were already).
    case set(main: PassageRef, cited: [PassageRef])
    /// Nothing changed: the words to say under the field.
    case problem(String)
}

/// The simple sermon toolbar's switch (idea 10), a view setting of this device's.
@MainActor
enum SermonTools {
    static let key = "drawingSermonTools"

    /// The simple toolbar on a sermon's capture page unless All tools was chosen on this device. A
    /// debug copy on a scratch store starts simple whatever the installed app chose (and
    /// `WOL_SERMON_TOOLS=all` starts it with all), so its screenshots don't depend on his iPad.
    static func simple(_ defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        if !AppModel.keepsViewSettings { return ProcessInfo.processInfo.environment["WOL_SERMON_TOOLS"] != "all" }
        #endif
        return defaults.string(forKey: key) != "all"
    }

    static func keep(simple: Bool, in defaults: UserDefaults = .standard) {
        guard AppModel.keepsViewSettings else { return }
        defaults.set(simple ? "simple" : "all", forKey: key)
    }
}

extension AppModel {
    // MARK: The page being written

    /// The sermon a page being written belongs to (its anchor), while it's here and not in Trash.
    func sermon(writing e: Editing?) -> SermonSession? {
        _ = revision
        guard let e, let uid = SermonRecord.sermonUID(of: e.anchor.resource), let sermon = actions.sermon(uid), sermon.deletedAt == nil
        else { return nil }
        return sermon
    }

    /// The part of its sermon a page is in (capture, study, discussion): its entry's, else where its
    /// first save will put it. Nil for anything but a sermon's page.
    func sermonPart(of e: Editing?) -> String? {
        guard let e, let sermon = sermon(writing: e) else { return nil }
        if let note = e.noteUID, let item = actions.items(in: sermon).first(where: { $0.note.uid == note }) { return item.part }
        return e.sermonPart ?? "capture"
    }

    /// What decides whether a page being written is in a sermon's capture: its sermon (the
    /// anchor's resource), its note once saved, and the part a new page's first save puts it in.
    /// Not its words, which change with each letter typed: the drawing box works the answer out
    /// again only when this changes, or the study does (DrawingSheet's CapturePageWatch).
    struct CapturePageKey: Equatable {
        var resource: String
        var noteUID: String?
        var sermonPart: String?

        init?(_ e: Editing?) {
            guard let e else { return nil }
            resource = e.anchor.resource
            noteUID = e.noteUID
            sermonPart = e.sermonPart
        }
    }

    /// The box is on a page of a sermon's capture, where the simple toolbar is the default. It
    /// reads the page's one entry, not the sermon's every item: a page whose entry hasn't arrived
    /// by sync yet is in the capture (as the sermon's page shows it).
    func isCapturePage(_ e: Editing?) -> Bool { isCapturePage(CapturePageKey(e)) }

    func isCapturePage(_ page: CapturePageKey?) -> Bool {
        guard let page, let sermon = SermonRecord.sermonUID(of: page.resource) else { return false }
        guard let note = page.noteUID else { return (page.sermonPart ?? "capture") == "capture" }
        return (actions.entryPart(sermonUID: sermon, noteUID: note) ?? "capture") == "capture"
    }

    // MARK: The Sermon button (idea 9)

    /// The sermon the Sermon button's plain tap goes back to: the one you're in, when it's dated
    /// today or its capture was written in during the last four hours (one that ran past midnight;
    /// lane sermon-passages). One closed (its page's ×) or ended is done with, so the button starts
    /// another rather than writing Sunday's notes on Friday's page. The bar's and the menus' Back to
    /// writing reach the sermon you're in whatever its day (`sermonToWriteIn`).
    var todaysSermon: SermonSession? {
        guard let sermon = currentSermon else { return nil }
        if sermon.heldOn == today { return sermon }
        // When the sermon was last written in, read once per change: this sits in the menu bar's
        // validation and the reader's bar, asked at every click, and the read decodes every piece of
        // the sermon (lane speed-audit).
        let key = "\(sermon.uid)|\(revision)|\(writingRevision)|\(scrollRevision)|\(today)"
        let written: Date?
        if let memo = sermonLastWrittenMemo, memo.key == key { written = memo.at } else {
            written = actions.sermonLastWrittenAt(sermon)
            sermonLastWrittenMemo = (key, written)
        }
        return Self.goesBack(heldOn: sermon.heldOn, lastWritten: written, today: today) ? sermon : nil
    }

    /// The four hours the plain Sermon tap goes back over (`todaysSermon`).
    nonisolated static let sermonRunsOn: TimeInterval = 4 * 3600

    /// Whether the plain Sermon tap goes back to a sermon held on `heldOn`, whose writing was last
    /// saved at `lastWritten`: dated `today`, or written in less than four hours before `now`.
    nonisolated static func goesBack(heldOn: String?, lastWritten: Date?, today: String, now: Date = .now) -> Bool {
        if heldOn == today { return true }
        guard let lastWritten else { return false }
        return now.timeIntervalSince(lastWritten) < sermonRunsOn
    }

    /// The sermon Back to writing goes to, on the bar and in the Sermon and Study menus: the one
    /// you're in, whatever its day (issue 7, 2026-10-23: after midnight there was no way back).
    var sermonToWriteIn: SermonSession? { currentSermon }

    /// The sermon holds handwriting to go back to (Back to writing), rather than none yet (Write by
    /// hand starts its first page).
    func canContinueWriting(_ sermon: SermonSession) -> Bool { actions.sermonLastWritten(sermon) != nil }

    /// The Sermon button: back to writing in today's sermon (its last handwritten capture page, or a
    /// new one), else a new sermon dated today with a handwritten page open, before any verse is
    /// chosen. Nothing while the drawing box is open (it's writing already).
    func sermonButton() {
        guard historyReturnToNow() else { return }
        // Its tab, behind or in front: that's where the writing is. A journal day's page open in its tab is
        // no sermon's writing: the button never lands there, and goes on to the sermon (the day's page is
        // asked to finish first, as any box is for another sermon's, `openSermonBox`).
        let journalOpen = JournalDays.isJournal(drawing?.sermonUID)
        if let uid = sermonBoxInTab, !journalOpen { bringSermonTabForward(uid); return }
        // A leaf's page being written in its tab parks, saved, and its tab stays (lane leaf-tabs).
        if drawing?.leafTab != nil { guard parkLeafBox(saying: true) else { return } }
        guard drawing == nil || journalOpen else { return }
        if let sermon = todaysSermon {
            resumeSermonCapture(sermon)
        } else {
            // Over a journal day's open page the new sermon is made and waits for that page to finish; any
            // other start goes through the editor's leave rules first.
            if journalOpen { _ = startNewSermon() } else { startSermonCapture() }
            // The box's title line names the new sermon: no message over the page's corner.
            if drawing != nil { message = nil }
        }
    }

    /// Back to writing in a sermon's capture: the drawing box on the page last written in, where
    /// the writing was (the page as saved, with the zoom and pens as they were left), or a new page.
    /// Not while a draft is open in the editor: opening the page would put it in the draft's place.
    @discardableResult
    func resumeSermonCapture(_ sermon: SermonSession) -> Bool {
        TimingLog.action("back to writing")
        guard historyReturnToNow() else { return false }
        if let e = editing, e.draftUID != nil, e.isUnsaved {
            problem = "Accept or discard the open draft first"
            column = .detail
            return false
        }
        openSermonBox(sermon)
        return drawing?.sermonUID == sermon.uid
    }

    /// End sermon (the redesign's sermon header, docs/redesign.md): the sermon is no longer the one
    /// you're in, so the Sermon button starts the next one rather than going back to it, as its
    /// page's close button did. Everything written stays; a page of it open in the editor closes
    /// too once it's saved (one with unsaved words stays, to be saved or discarded). The drawing
    /// box saves its page before asking for this (DrawingSheet's End sermon); nothing happens while
    /// the box is still open. The speaker's translation leaves the verses with it, when this
    /// sermon's Compare put it under them and it's still the one there (lane old-findings): Under
    /// each verse as he set it before the sermon, or changed it to since, stays.
    func endSermon() {
        TimingLog.action("sermon.end")
        guard drawing == nil, let sermon = currentSermon else { return }
        // A typed title not yet saved keeps it open too (`isUnsaved`, not the words alone).
        if let e = editing, SermonRecord.sermonUID(of: e.anchor.resource) == sermon.uid, !e.isUnsaved { editing = nil }
        closeSermon()
        // Ended for good (W1-81): a page of it opened later doesn't bring it back, and nothing
        // goes on being written into its note (decision 1a).
        markSermonEnded(sermon.uid)
        stopWritingInto()
        // w1-launch-sermon (S12): the end card says it was kept, asks the main point and shows the passage, in place
        // of a passing message.
        let short = takeOffComparedTranslation(of: sermon.uid)
        sermonSession.beside = nil
        sermonSession.endCard = SermonReview.EndCard(sermonUID: sermon.uid, title: sermon.displayTitle,
                                                     compared: short.map { "\($0) is no longer under each verse" })
    }

    /// Takes the translation this sermon's Compare put under each verse off again, when it's still
    /// the one there, and gives its short name when it did. Every way a sermon ends calls it (End
    /// sermon, the sermon scroll's Done).
    @discardableResult
    func takeOffComparedTranslation(of sermonUID: String) -> String? {
        guard let compare = sermonSession.compare, compare.sermon == sermonUID else { return nil }
        sermonSession.compare = nil
        guard readerOptions.parallel == compare.source else { return nil }
        readerOptions.parallel = ""
        return compare.short
    }

    // MARK: Going to a passage while writing (idea 19)

    /// A passage typed in the box's field (or written there with the Pencil): the reader goes there,
    /// and on a sermon's page it's cited in the sermon too (the strip's new chip says so), unless
    /// it's the main passage. The page, its zoom and where the writing was aren't touched.
    func goWhileWriting(_ text: String) -> CaptureGo {
        let ref: PassageRef
        switch checkedPassage(text) {
        case .success(let found): ref = found
        case .failure(let problem): return .notAPassage(problem.words)
        }
        // Cited before the reader moves, so the sermon's page still shows where it goes and stays
        // the note written into there (decision 1a: leaving the passage ends it).
        // In a sermon's tab the Bible moves where it shows, and never comes forward over the page.
        let moves = sermonBoxInTab == nil || bibleOnScreen
        guard let sermon = sermon(writing: editing) else {
            if moves { show(ref) }
            return .went(ref, cited: false, already: false)
        }
        // A journal day has no main passage to be on: every passage gone to from its page is cited in the day.
        if !sermon.isJournalDay, sermon.mainPassage?.formatted == ref.formatted {
            sermonBesideBackToMain()  // w1-launch-sermon
            if moves { show(ref) }
            return .went(ref, cited: false, already: true)
        }
        let already = actions.passages(of: sermon).contains { $0.label == ref.formatted }
        let cited = already ? false : citeQuietly(ref, in: sermon)
        sermonBesideGoes(sermon.uid, to: ref)  // w1-launch-sermon: the passage beside turns to it (S11)
        if moves { show(ref) }
        return .went(ref, cited: cited, already: already)
    }

    /// What couldn't be read as a passage, said beside the field (never an alert).
    struct PassageProblem: Error, Equatable { var words: String }

    /// A typed passage checked against the Bible on this device, as the box's field and the passage
    /// editor check it: the book and chapter there, the verse within the chapter ("Jude 30" isn't).
    func checkedPassage(_ text: String) -> Result<PassageRef, PassageProblem> {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return .failure(.init(words: "Type a passage: John 3:16")) }
        let ref: PassageRef
        switch References.parse(typed, books: books.map { (name: $0.name, chapters: $0.chapters) }) {
        case .passage(let found)?: ref = found
        case .problem(let words)?: return .failure(.init(words: words))
        case nil: return .failure(.init(words: "“\(typed)” isn't a passage: try John 3:16"))
        }
        guard let chapter = library.chapter(ref.book, ref.chapter) else { return .failure(.init(words: "\(ref.book) \(ref.chapter) isn't on this device yet")) }
        let last = chapter.verses.last?.number ?? 0
        if let verse = ref.verse, ref.endChapter == nil ? verse > last : verse > last || library.chapter(ref.book, ref.endChapter ?? ref.chapter) == nil {
            return .failure(.init(words: "\(ref.book) \(ref.chapter) has \(last) verses"))
        }
        return .success(ref)
    }

    // MARK: The passage editor (lane sermon-passages)

    /// The passages typed in a sermon's passage editor ("1 Pet 1:13-21; Ex 12:3-8", or a line
    /// each): each checked; the first is the main passage, the rest are cited; the main passage it
    /// replaces stays cited, first. All or nothing, and never an alert: a problem is returned, to
    /// say under the field.
    func setSermonPassages(_ sermon: SermonSession, typed: String) -> SermonPassagesEdit {
        let pieces = typed.split(whereSeparator: { $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !pieces.isEmpty else {
            // A journal day has no main passage (lane journal): its editor asks for passages, nothing more.
            return .problem(sermon.isJournalDay ? "Type a passage: 1 Peter 1:17-22, then ; and any others"
                            : "Type the main passage: 1 Peter 1:17-22, then ; and any others")
        }
        var refs: [PassageRef] = []
        for piece in pieces {
            switch checkedPassage(piece) {
            case .success(let ref): if !refs.contains(where: { $0.formatted == ref.formatted }) { refs.append(ref) }
            case .failure(let problem): return .problem(problem.words)
            }
        }
        let main = refs[0], cited = Array(refs.dropFirst())
        do {
            // A journal day has no main passage: everything typed is cited, the first as the rest are.
            if sermon.isJournalDay { try actions.setPassages(sermon, main: nil, cited: refs) }
            else { try actions.setPassages(sermon, main: main, cited: cited) }
            changed()
        } catch {
            return .problem(error.localizedDescription)
        }
        return .set(main: main, cited: cited)
    }

    /// The main passage chip's × in the editor: it's no longer the main passage, and stays cited
    /// (taken off the list from there, restorable).
    func clearMainPassage(_ sermon: SermonSession) {
        guard sermon.mainPassage != nil else { return }
        save { try actions.setMainPassage(sermon, nil) }
    }

    /// Cites a passage in a sermon, from the page being written when it's one of the sermon's, and
    /// says nothing: the strip shows it.
    @discardableResult
    func citeQuietly(_ ref: PassageRef, in sermon: SermonSession) -> Bool {
        let from = editing?.noteUID.flatMap { uid in actions.note(uid) }.flatMap { note in
            actions.sermons(holding: note).contains { $0.uid == sermon.uid } ? note.uid : nil
        }
        return save { _ = try actions.cite(ref, in: sermon, from: from) }
    }

    // MARK: The passage strip (ideas 20, 63, 64)

    /// The main passage (idea 64's return chip), then the passages cited, in their order. The main
    /// passage isn't repeated when it was cited too.
    func sermonStrip(_ sermon: SermonSession, reading: Bool = true) -> [SermonStripChip] {
        _ = revision
        let main = sermon.mainPassage
        var chips = main.map { [SermonStripChip(id: "main", passage: $0, isMain: true, reading: reading && isReading($0))] } ?? []
        for p in actions.passages(of: sermon) where p.label != main?.formatted {
            chips.append(SermonStripChip(id: p.uid, passage: p.passage, isMain: false, reading: reading && isReading(p.passage)))
        }
        return chips
    }

    /// The reader is on this passage: in one of its chapters, and on its verses when verses are
    /// selected in the passage's own chapter.
    func isReading(_ ref: PassageRef) -> Bool {
        guard surface == nil, ref.book == location.book else { return false }
        let last = ref.endChapter ?? ref.chapter
        guard (ref.chapter...max(ref.chapter, last)).contains(location.chapter) else { return false }
        guard let s = selection, ref.endChapter == nil, let verse = ref.verse else { return true }
        return s.start <= (ref.endVerse ?? verse) && s.end >= verse
    }

    /// What the reader shows, as the box's line names it (idea 63): "John 3:16", or "John 3".
    var readingLabel: String? {
        guard chapter != nil else { return nil }
        return Place(location: location, selection: selection).label
    }

    /// A cited passage made the sermon's main passage (its chip moves to the front).
    func makeMainPassage(_ ref: PassageRef, of sermon: SermonSession) {
        guard ref.formatted != sermon.mainPassage?.formatted else { return }
        save { try actions.setMainPassage(sermon, ref) }
    }

    /// A cited passage taken off the strip (and the list; Put back on the sermon's page brings it).
    func takeOffStrip(_ chip: SermonStripChip, of sermon: SermonSession) {
        guard !chip.isMain, let passage = actions.passages(of: sermon).first(where: { $0.uid == chip.id }) else { return }
        save { try actions.remove(passage) }
    }

    /// The verses a chip stands for, as a passage's peek shows them: a whole chapter, or the first
    /// chapter of a passage running on.
    func peekPassage(_ ref: PassageRef) -> Daily.Passage {
        let lastVerse = library.chapter(ref.book, ref.chapter)?.verses.last?.number ?? (ref.verse ?? 1)
        let start = ref.verse ?? 1
        let end = ref.endChapter != nil ? lastVerse : ref.verse == nil ? lastVerse : (ref.endVerse ?? start)
        return Daily.Passage(book: ref.book, chapter: ref.chapter, start: start, end: max(start, min(end, lastVerse)))
    }
}

#if DEBUG
extension AppModel {
    /// DebugScene's lane C2 steps, on a scratch store: c2-sermon (the Sermon button), c2-go=REF
    /// (a passage typed in the box's field), c2-main=REF (the main passage).
    func debugCaptureStep(_ step: String) {
        let value = step.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        switch step {
        case "c2-sermon": sermonButton()
        case let s where s.hasPrefix("c2-go="): _ = goWhileWriting(value)
        case let s where s.hasPrefix("c2-main="):
            if let sermon = sermon(writing: editing) ?? currentSermon { _ = setMainPassage(sermon, value) }
        default: break
        }
    }
}
#endif
