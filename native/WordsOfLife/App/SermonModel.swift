import Foundation
import Observation
import SwiftData

// The sermon screens' half of the app model (docs/native-plan.md decision 55; ideas 21, 27–30, 33,
// 35, 53 and 59 of docs/newcomer-walkthrough.md). The record itself is Model/SermonRecord.swift
// (decision 51); every change here goes through its StudyActions, as Claude's ops do.
//
// "The sermon you're in" is one piece of state, `AppModel.sermonUID`: set when a sermon's page
// opens (the shelf, New sermon, a page of it opened from any list, Claude's `open`), cleared only
// by the page's close button. While it's set:
// - the notes column has a Sermon view beside This chapter and All notes (`showingSermon`), and
//   a page of it closing in the editor goes back there;
// - Add reference only (the selection bar, a passage's peek) cites the passage in it;
// - pages written are put in it (`addSermonPage`), and the drawing screen can name it
//   (`writingHeading`, for the second half's writing header).

/// A sermon as the shelf, the sidebar and All notes show it: plain values, made once per change.
struct SermonCard: Identifiable, Equatable {
    var id: String
    var title: String
    var untitled: Bool
    var speaker: String
    /// The day it was preached ("2026-10-05"), and as the card shows it first ("Sun 5 Oct 2026").
    var day: String?
    var dayLabel: String?
    var passage: PassageRef?
    var cited: [PassageRef]
    var speakerReads: String
    /// Its notes' uids, part by part, in order (SermonItem's).
    var notes: [String]
    /// The first drawing on its pages, for the handwriting thumbnail.
    var thumbnail: String?
    /// Its title, speaker, day, translation and passages, folded for search.
    var about: String
    /// The words on its pages (typed, and pasted onto drawings), folded for search.
    var words: String
    var updatedAt: Date

    /// "Romans 8:28–39" and the passages it cited, as one line.
    var passages: String {
        ([passage].compactMap { $0 } + cited.filter { $0.formatted != passage?.formatted }).map(\.formatted).joined(separator: ", ")
    }
}

/// Notes in All notes found under a sermon (idea 53): the sermon, then its notes.
struct SermonFound: Identifiable {
    var card: SermonCard
    var notes: [Note]
    /// Found by the sermon's own title, speaker, day or passages (not only by its notes' words).
    var byItself: Bool
    var id: String { card.id }
}

/// A window's ended-sermon list as read from its defaults (`AppModel.endedSermonUIDs`), kept
/// beside the model as PageWritingSession is, so AppModel holds no new stored value.
@MainActor @Observable
final class SermonSessionState {
    @ObservationIgnored var ended: [String]?
    /// The sermon whose Compare put its speaker's translation under each verse, and which one: End
    /// sermon turns that off again, and leaves an Under each verse he chose himself alone
    /// (`readerOptions.parallel` is Reader options' own setting, and travels in layouts). This
    /// window's, in memory only.
    @ObservationIgnored var compare: (sermon: String, source: String, short: String)?
    // w1-launch-sermon (docs/lanes/w1-launch-sermon.md): what the start line, the passage beside and the end card read.
    /// Whether each sermon's box opened with the start line, decided once per run (SermonStart).
    @ObservationIgnored var startLine: [String: Bool] = [:]
    /// The sermons whose start line was skipped on this device, read from its defaults as the state is made (`of`), so
    /// no getter writes observed state inside a view's update.
    var startSkipped: [String] = []
    /// The passage the Notes tab beside a sermon's box shows: the last one gone to from the box. Set
    /// from a tap or a field's Return (never inside a view update), cleared on End sermon.
    var beside: (sermon: String, passage: PassageRef)?
    /// The end card after End sermon (SermonEndCard), until its Done.
    var endCard: SermonReview.EndCard?
    /// Today's "After Sunday's sermon" put off on this device, read from its defaults as the state is made.
    var reviewDismissed: [String] = []
    /// Each sermon tab's tile front when it first opened: End sermon goes back to it (S12).
    @ObservationIgnored var cameFrom: [String: String] = [:]
    /// A start line field has the keyboard; writing on the page bumps `startFieldsAway` to put it away, as it does
    /// the passage field's (only when one has it, so a stroke writes nothing here otherwise).
    @ObservationIgnored var startFieldFocused = false
    var startFieldsAway = 0
    // end w1-launch-sermon
    private static var states: [ObjectIdentifier: SermonSessionState] = [:]
    static func of(_ model: AppModel) -> SermonSessionState {
        let id = ObjectIdentifier(model)
        if let found = states[id] { return found }
        let made = SermonSessionState()
        // w1-launch-sermon: the two lists read here, once, before anything observes them (never by a debug copy).
        if AppModel.keepsViewSettings {
            made.startSkipped = model.defaults.stringArray(forKey: AppModel.startSkippedKey) ?? []
            made.reviewDismissed = model.defaults.stringArray(forKey: AppModel.reviewDismissedKey) ?? []
        }
        states[id] = made
        return made
    }
}

extension AppModel {
    var sermonSession: SermonSessionState { SermonSessionState.of(self) }

    // MARK: The sermon you're in

    /// The sermon you're in, while it's here and not in Trash. Never a journal day (JournalDays.swift):
    /// the Sermon button, Back to Writing, the reader's sermon chip and After the sermon all read this.
    var currentSermon: SermonSession? {
        _ = revision
        guard let uid = sermonUID, !JournalDays.isJournal(uid), let sermon = actions.sermon(uid), sermon.deletedAt == nil else { return nil }
        return sermon
    }

    private var sermonKey: String { "openSermon" + (slot == 0 ? "" : "#\(slot)") }

    /// The sermon you're in is kept as this device's view setting (never by a debug copy on a
    /// scratch store, which shares the installed app's preferences).
    func keepSermon() {
        guard Self.keepsViewSettings else { return }
        if let sermonUID { defaults.set(sermonUID, forKey: sermonKey) } else { defaults.removeObject(forKey: sermonKey) }
    }

    /// At launch: back in the sermon this window was in, if it's still here and wasn't ended.
    func restoreSermon() {
        guard Self.keepsViewSettings, let uid = defaults.string(forKey: sermonKey) else { return }
        // A journal day is never the sermon you're in, whatever a setting says.
        guard !JournalDays.isJournal(uid), let sermon = actions.sermon(uid), sermon.deletedAt == nil, !sermonEnded(uid) else {
            defaults.removeObject(forKey: sermonKey)
            return
        }
        sermonUID = uid
        showingSermon = true
    }

    /// Makes a sermon the one you're in, without moving anything else (a page of it being opened).
    /// Entering it on purpose (its page, the Sermon button, a study on it) takes back an End sermon.
    /// A journal day is no sermon: nothing happens for one, so journalling in the morning leaves
    /// Sunday's sermon the one you're in.
    func enterSermon(_ uid: String) {
        guard !JournalDays.isJournal(uid) else { return }
        if sermonUID != uid { sermonUID = uid }
        showingSermon = true
        forgetSermonEnded(uid)
    }

    // MARK: Ended sermons (W1-81, lane ni-editor)

    /// The sermons ended on this device (End sermon), newest last: a page of one opened from a
    /// search, a list or an Ask citation shows the page without making it the sermon you're in
    /// again, and launch doesn't bring its banner back. A view setting of this device, never the
    /// study; kept in memory for a debug copy on a scratch store, which writes no settings.
    private static let endedKey = "endedSermons"
    private static let endedKept = 200

    func sermonEnded(_ uid: String) -> Bool {
        endedSermonUIDs.contains(uid)
    }

    func markSermonEnded(_ uid: String) {
        var ended = endedSermonUIDs.filter { $0 != uid }
        ended.append(uid)
        endedSermonUIDs = Array(ended.suffix(Self.endedKept))
    }

    func forgetSermonEnded(_ uid: String) {
        guard endedSermonUIDs.contains(uid) else { return }
        endedSermonUIDs.removeAll { $0 == uid }
    }

    /// The device's list, read once into the window and written back when it changes.
    var endedSermonUIDs: [String] {
        get {
            if let kept = sermonSession.ended { return kept }
            let read = Self.keepsViewSettings ? defaults.stringArray(forKey: Self.endedKey) ?? [] : []
            sermonSession.ended = read
            return read
        }
        set {
            sermonSession.ended = newValue
            if Self.keepsViewSettings { defaults.set(newValue, forKey: Self.endedKey) }
        }
    }

    /// Whether opening a page of this sermon makes it the one you're in: not once it was ended
    /// here, and for a dated sermon only while it's running (dated today, or written in the last
    /// four hours: the Sermon button's own test), so an old sermon's page found by a search never
    /// brings it back.
    func opensIntoSermon(_ uid: String) -> Bool {
        // Never a journal day: its `heldOn` is always nil (the day is read from its uid), which below
        // would make every page of it bring it in.
        guard !JournalDays.isJournal(uid) else { return false }
        guard !sermonEnded(uid), let sermon = actions.sermon(uid), sermon.deletedAt == nil else { return false }
        if sermonUID == uid || sermon.heldOn == nil { return true }
        let written = sermon.heldOn == today ? nil : actions.sermonLastWrittenAt(sermon)
        return Self.goesBack(heldOn: sermon.heldOn, lastWritten: written, today: today)
    }

    /// Opens a sermon's page in the notes column, as the sermon you're in. A saved note open in
    /// the editor closes for it; one with unsaved words, or a drawing in progress, stays (and says so).
    func openSermon(_ uid: String) {
        // A journal day has no sermon's page: every way in for a sermon's uid (a search, a card, Claude's
        // `open`, a handwriting find) lands on the day's own page.
        if JournalDays.isJournal(uid) {
            if let day = JournalDays.day(of: uid) { openJournalDay(day) } else { problem = "That isn't a journal day" }
            return
        }
        guard let sermon = actions.sermon(uid) else {
            problem = "That sermon isn't on this device yet"
            return
        }
        guard sermon.deletedAt == nil else {
            problem = "“\(sermon.displayTitle)” is in Trash. Restore it from Sermons I heard first."
            return
        }
        enterSermon(uid)
        // A typed title not yet saved keeps it open too (`isUnsaved`, not the words alone).
        if drawing == nil, let e = editing, !e.isUnsaved { editing = nil }
        if editing != nil { message = "The open note stays until it's saved or closed; the sermon is beside it under Sermon" }
        column = .detail
    }

    /// Leaves the sermon (its page's close button).
    func closeSermon() {
        sermonUID = nil
        showingSermon = false
    }

    /// A new sermon dated today, untitled until named, open on its page (the shelf's New sermon).
    @discardableResult
    func startNewSermon(title: String = "", passage: PassageRef? = nil, template: String? = nil) -> SermonSession? {
        guard historyReturnToNow() else { return nil }
        if recoveredPageWaits() { return nil }  // w1-launch-sermon: no sermon made whose box couldn't open (LaunchBox.swift)
        do {
            // A sermon started and never written in is this one: another tap makes no second row.
            if title.isEmpty, passage == nil, let untouched = untouchedSermonToday() {
                // Begun by this Mac's earlier tap whose box never opened (an unsaved note kept it): it starts
                // now, so its listening moments count from this one (lane speed-audit-6; lane 5's review).
                // Only one begun here: another device's sermon may have writing not arrived yet, and its
                // start is the real one (lane 6's review). A failed restart still opens the box.
                if sermonsBegunHere.contains(untouched.uid), (try? actions.restartUntouchedSermon(untouched)) == true { changed() }
                openSermonBox(untouched, template: template)
                return untouched
            }
            // Begun on the scroll in its own save: the box opens on it at once (`openSermonBox`'s
            // `startSermonScroll` then has nothing to save, and the leaf cache is kept; lane speed-audit-5).
            let sermon = try actions.startSermon(title: title, heldOn: today, passage: passage, startedAt: .now)
            sermonsBegunHere.insert(sermon.uid)
            changed()
            openSermonBox(sermon, template: template)
            message = "Started “\(sermon.displayTitle)”"
            return sermon
        } catch {
            report(error)
            return nil
        }
    }

    /// The Sermon button's whole start (idea 9, for the second half of the sermon work): a sermon
    /// dated today and its first handwritten page, the drawing box open on it. The page is set up
    /// by `template` (an id or a name, Model/SermonTemplates.swift), else by the template this
    /// device starts sermons with (`defaultSermonTemplateID`; Blank until one is chosen).
    func startSermonCapture(template: String? = nil) {
        guard canReplaceEditor(then: { [weak self] in self?.startSermonCapture(template: template) }) else { return }
        _ = startNewSermon(template: template)
    }

    /// A new page in the sermon you're in (idea 35): in `part` (capture, study or discussion), as a
    /// note or a main point, at `index` in its part (nil: last). The note editor opens on it, and
    /// the drawing box too when `handwritten`; its first Save (or the drawing's Insert) puts it in
    /// the sermon (save()). Nothing already written is touched: Sunday's ink stays as it was.
    /// `template` (an id or name, Model/SermonTemplates.swift) sets the page up: the handwritten
    /// page's paper and printed headings, or a typed page's first lines.
    @discardableResult
    func addSermonPage(part: String = "capture", kind: String = "note", at index: Int? = nil, handwritten: Bool = false,
                       template: String? = nil) -> Bool {
        guard historyReturnToNow() else { return false }
        guard let sermon = currentSermon else {
            problem = "Open a sermon first"
            return false
        }
        guard canReplaceEditor(then: { [weak self] in
            _ = self?.addSermonPage(part: part, kind: kind, at: index, handwritten: handwritten, template: template)
        }) else { return false }
        // The capture's pages are its sermon's leaf's. A study or discussion page keeps its part as
        // a note's page, in the box beside the app, until it's moved into the leaf.
        if handwritten, part == "capture" {
            openSermonBox(sermon, newPage: true, template: template)
            return drawing?.sermonUID == sermon.uid
        }
        let shape = template.flatMap { actions.pageTemplate($0) }
        editing = Editing(anchor: SermonRecord.anchor(sermon.uid), body: handwritten ? "" : shape?.typed ?? "", original: "",
                          notebookUID: filingNotebookUID, sermonPart: part, sermonKind: kind, sermonAt: index)
        column = .detail
        if handwritten {
            let blank = DrawingData(width: SermonTemplates.blankWidth, height: SermonTemplates.blankHeight, paper: DrawingTools.load().paper, strokes: [])
            drawing = DrawingRequest(initial: shape?.page ?? blank, height: SermonTemplates.blankHeight)
        }
        return true
    }

    /// A main point of the outline (idea 28), typed: saved at once as a page of its own.
    func addMainPoint(_ text: String, part: String = "capture", at index: Int? = nil) {
        guard let sermon = currentSermon else { return }
        if save({ try actions.addPage(to: sermon, body: text, part: part, kind: "point", at: index, notebookUID: filingNotebookUID) }) {
            message = "Main point added"
        }
    }

    /// What the drawing box and the editor call a note's place: a sermon's page by its sermon's
    /// title and part ("Held by God · Sermon capture"), anything else by its reference.
    func writingHeading(_ e: Editing) -> String {
        if let board = StudyBoards.placeName(e.anchor, title: e.titleText) { return board }  // a study board's zone or Book notes
        guard let uid = SermonRecord.sermonUID(of: e.anchor.resource) else { return e.anchor.reference }
        // A journal day's page by its day alone ("Journal, 2 December 2026"): it has no parts.
        if let day = JournalDays.day(of: uid) { return JournalDays.title(day) }
        let sermon = actions.sermon(uid)
        let part = e.noteUID.flatMap { note in sermon.flatMap { s in actions.items(in: s).first { $0.note.uid == note }?.part } }
            ?? e.sermonPart ?? "capture"
        let title = sermon?.displayTitle ?? "Sermon notes"
        return title + " · " + (SermonRecord.partNames[part] ?? part)
    }

    /// What a note is on, as cards name it: a sermon's page by its sermon's title.
    func heading(_ anchor: Anchor) -> String {
        if let board = StudyBoards.placeName(anchor) { return board }  // a study board's zone or Book notes
        guard let uid = SermonRecord.sermonUID(of: anchor.resource) else { return anchor.reference }
        return actions.sermon(uid)?.displayTitle ?? "Sermon notes"
    }

    /// A note's place and the words it's on, in one line, as lists of other notes give it:
    /// "Romans 8:28 “And we know…”"; a sermon's page, on no words, by its sermon's title alone.
    func placeLine(_ note: Note) -> String {
        heading(note.anchor) + (note.quote.isEmpty ? "" : " " + Quotation.marked(note.quote))
    }

    /// A sermon's page's sermon, for its card (the day first, idea 59).
    func sermon(of note: Note) -> SermonSession? {
        SermonRecord.sermonUID(of: note.resource).flatMap { actions.sermon($0) }
    }

    // MARK: Changing the sermon (each through StudyActions, as Claude's ops)

    func renameSermon(_ sermon: SermonSession, title: String? = nil, speaker: String? = nil, heldOn: String?? = nil, speakerReads: String? = nil) {
        // As StudyActions keeps them: spaces run together, so "Held  by God " is no change.
        func line(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let same = (title.map { line($0) == sermon.title } ?? true) && (speaker.map { line($0) == sermon.speaker } ?? true)
            && (heldOn.map { $0 == sermon.heldOn } ?? true) && (speakerReads.map { line($0) == sermon.speakerReads } ?? true)
        // A field left as its sermon goes to Trash saves nothing (and says nothing).
        guard !same, sermon.deletedAt == nil else { return }
        save { try actions.editSermon(sermon, title: title, speaker: speaker, heldOn: heldOn, speakerReads: speakerReads) }
    }

    /// The main passage from what's typed ("Rom 8:28-39"); empty clears it.
    @discardableResult
    func setMainPassage(_ sermon: SermonSession, _ text: String) -> Bool {
        let typed = text.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            return sermon.mainPassage == nil || save { try actions.setMainPassage(sermon, nil) }
        }
        guard let ref = parsedPassage(typed) else { return false }
        guard ref.formatted != sermon.mainPassage?.formatted else { return true }
        return save { try actions.setMainPassage(sermon, ref) }
    }

    /// A typed reference as a passage of the reader's books, or a problem said.
    func parsedPassage(_ text: String) -> PassageRef? {
        switch References.parse(text, books: books.map { (name: $0.name, chapters: $0.chapters) }) {
        case .passage(let ref)?: return ref
        case .problem(let message)?: problem = message; return nil
        case nil: problem = "“\(text)” isn't a passage. Try Romans 8:28."; return nil
        }
    }

    /// Cites a typed passage in a sermon (its Passages cited box).
    @discardableResult
    func cite(_ text: String, in sermon: SermonSession) -> Bool {
        guard let ref = parsedPassage(text) else { return false }
        let already = actions.passages(of: sermon).contains { $0.label == ref.formatted }
        guard save({ try actions.cite(ref, in: sermon) }) else { return false }
        message = already ? "\(ref.formatted) is cited already" : "Cited \(ref.formatted)"
        return true
    }

    /// Moves a cited passage `offset` places (−1 up, 1 down) in the list as it shows.
    func moveCitation(_ passage: SermonPassage, by offset: Int) {
        guard let sermon = actions.sermon(passage.sermonUID) else { return }
        let shown = actions.passages(of: sermon).filter { $0.label != sermon.mainPassage?.formatted }
        guard let at = shown.firstIndex(where: { $0.uid == passage.uid }), shown.indices.contains(at + offset) else { return }
        moveCitation(passage, toShown: at + offset)
    }

    /// Moves a cited passage to `index` among the others the list shows. The main passage's own
    /// citation (kept when a cited one is made the main passage) isn't shown: a move steps over it.
    func moveCitation(_ passage: SermonPassage, toShown index: Int) {
        guard let sermon = actions.sermon(passage.sermonUID) else { return }
        let main = sermon.mainPassage?.formatted
        let others = actions.passages(of: sermon).filter { $0.uid != passage.uid }
        let shown = others.filter { $0.label != main }
        let target = index < shown.count ? (others.firstIndex { $0.uid == shown[index].uid } ?? others.count) : others.count
        save { try actions.move(passage, to: target) }
    }

    /// Moves a note in its part `offset` places (−1 up, 1 down); a main point takes the notes under
    /// it along (idea 28: the outline reorders without any note's words changing).
    func moveSermonItem(_ item: SermonItem, by offset: Int, in sermon: SermonSession) {
        let part = actions.items(in: sermon).filter { $0.part == item.part }
        if item.kind == "point" {
            guard let order = SermonRecord.movingSection(of: item.note.uid, by: offset, in: part) else { return }
            // Each note to its new place in turn, leaving those already there alone.
            save {
                for (i, moved) in order.enumerated() {
                    let now = actions.items(in: sermon).filter { $0.part == item.part }
                    if now.indices.contains(i), now[i].note.uid == moved.note.uid, now[i].entry != nil { continue }
                    try actions.put(moved.note, in: sermon, part: moved.part, kind: moved.kind, at: i)
                }
            }
            return
        }
        guard let at = part.firstIndex(where: { $0.note.uid == item.note.uid }), part.indices.contains(at + offset) else { return }
        save { try actions.put(item.note, in: sermon, part: item.part, kind: item.kind, at: at + offset) }
    }

    /// Another part (capture, study, discussion) or kind (note, point) for a note in the sermon,
    /// keeping its place when only the kind changes.
    func placeSermonItem(_ item: SermonItem, part: String? = nil, kind: String? = nil, in sermon: SermonSession) {
        save { try actions.put(item.note, in: sermon, part: part ?? item.part, kind: kind ?? item.kind) }
    }

    /// Puts a note (on Scripture or a book) in the sermon you're in, under My study unless said.
    func putInCurrentSermon(_ note: Note, part: String = "study") {
        guard let sermon = currentSermon else { return }
        if save({ try actions.put(note, in: sermon, part: part) }) {
            message = "Put in “\(sermon.displayTitle)” · \(SermonRecord.partNames[part] ?? part)"
        }
    }

    // MARK: Add reference only (idea 21)

    /// What Add reference only does now: cite in the sermon you're in (or the journal day whose page
    /// is open, `citingSermon`), or else put the reference alone (no quotation) at the end of the open
    /// note. Nil when neither is open.
    var referenceOnlyTarget: String? {
        if let sermon = citingSermon { return "“\(sermon.displayTitle)”" }
        if let e = editing, e.draftUID == nil { return "the open note on \(heading(e.anchor))" }
        return nil
    }

    /// The selected verses' reference, saved without their words: cited in the sermon you're in
    /// (a chip in its Passages cited; the handwritten page isn't touched), or the reference alone
    /// at the end of the open note, which then shows at those verses too (NoteMentions).
    func addSelectionReferenceOnly() {
        guard surface == nil, let anchor = selectedAnchor(), anchor.isScripture else {
            problem = "Add reference only is for verses of the Bible"
            return
        }
        addReferenceOnly(Daily.Passage(book: anchor.book, chapter: anchor.chapter, start: anchor.start, end: anchor.end))
    }

    func addReferenceOnly(_ p: Daily.Passage) {
        guard historyReturnToNow() else { return }
        let ref = PassageRef(book: p.book, chapter: p.chapter, verse: p.start, endChapter: nil, endVerse: p.end != p.start ? p.end : nil)
        // With a journal day's page open the passage is cited in that day, not in Sunday's sermon.
        if let sermon = citingSermon {
            // From the open note, when it's in this sermon.
            let from = editing?.noteUID.flatMap { uid in actions.note(uid) }.flatMap { note in
                actions.sermons(holding: note).contains { $0.uid == sermon.uid } ? note.uid : nil
            }
            let already = actions.passages(of: sermon).contains { $0.label == ref.formatted }
            if save({ try actions.cite(ref, in: sermon, from: from) }) {
                message = already ? "\(ref.formatted) is cited in “\(sermon.displayTitle)” already" : "Cited \(ref.formatted) in “\(sermon.displayTitle)”"
            }
            return
        }
        guard var e = editing else { return }
        let trimmed = e.body.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        e.body = trimmed.isEmpty ? ref.formatted : trimmed + "\n\n" + ref.formatted
        editing = e
        if e.draftUID == nil, e.otherHeads.isEmpty { save() }
        let kept = editing.map { $0.body == $0.original } ?? false
        message = kept ? "Added the reference \(ref.formatted) to the note" : "Added the reference \(ref.formatted). Save the note to keep it."
    }

    // MARK: The speaker's translation (idea 33)

    /// The translation in the library the speaker reads from, when it's there: a label only, so
    /// NASB95 stays the study text and nothing is filled from it.
    func speakerTranslation(_ sermon: SermonSession) -> OpenLibrary.Source? {
        let wanted = NoteFilter.fold(sermon.speakerReads.trimmingCharacters(in: .whitespaces))
        guard !wanted.isEmpty else { return nil }
        return openLibrary.besideChoices().first { s in
            [s.short, s.name, s.id].contains { NoteFilter.fold($0) == wanted }
        }
    }

    /// Compare: the speaker's translation under each verse (or no longer), at the main passage.
    func compareSpeakerTranslation(_ sermon: SermonSession) {
        guard let source = speakerTranslation(sermon) else { return }
        if readerOptions.parallel == source.id {
            readerOptions.parallel = ""
            sermonSession.compare = nil
            message = "\(StudyBible.id) only"
            return
        }
        readerOptions.parallel = source.id
        // Remembered, so End sermon takes off what this put on and nothing else.
        sermonSession.compare = (sermon.uid, source.id, source.short)
        if let main = sermon.mainPassage { show(main) }
        message = "\(source.short) under each verse, to compare; \(StudyBible.id) stays your study text"
    }

    // MARK: The shelf (ideas 30, 53)

    /// Every live sermon as a card, the latest day first.
    func sermonCards() -> [SermonCard] {
        _ = revision
        if let cached = sermonCardsCache, cached.revision == revision { return cached.cards }
        // Timed for a launch's row (LaunchPhases.swift): the sidebar asks in the window's first build.
        let phase = LaunchPhases.begin(.cards)
        defer { LaunchPhases.end(phase) }
        let words = lookup().words
        let everyNote = actions.fetch(Note.self)
        let notesByUID = Dictionary(everyNote.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let notesByResource = Dictionary(grouping: everyNote, by: \.resource)
        let entriesBySermon = Dictionary(grouping: actions.fetch(SermonEntry.self), by: \.sermonUID)
        let passagesBySermon = Dictionary(grouping: actions.fetch(SermonPassage.self), by: \.sermonUID)
        let cards = actions.sermons().map { s -> SermonCard in
            let items = actions.items(in: s, among: everyNote, entries: entriesBySermon[s.uid] ?? [],
                                      notesByUID: notesByUID, notesByResource: notesByResource)
            let cited = actions.passages(of: s, among: passagesBySermon[s.uid] ?? []).map(\.passage)
            let bodies = items.map { words[$0.note.uid]?.body ?? "" }
            let thumbnail = bodies.lazy.compactMap { DrawingFormat.references(in: $0).first }.first
            let about = [s.displayTitle, s.speaker, SermonRecord.dayWords(s.heldOn), s.speakerReads, s.mainPassage?.formatted ?? ""]
                + cited.map(\.formatted)
            // With the note, so its pages' words come from the per-note cache (lane speed-audit: without
            // it every sermon page's handwriting was decoded again on every change to the study).
            let pageWords = items.map { item in
                let body = words[item.note.uid]?.body ?? ""
                return DrawingFormat.typedWords(of: body) + drawingWords(in: body, note: item.note)
            }
            return SermonCard(id: s.uid, title: s.displayTitle, untitled: s.title.isEmpty, speaker: s.speaker, day: s.heldOn,
                              dayLabel: SermonRecord.dayLabel(s.heldOn), passage: s.mainPassage, cited: cited,
                              speakerReads: s.speakerReads, notes: items.map(\.note.uid), thumbnail: thumbnail,
                              about: NoteFilter.fold(about.joined(separator: "\n")),
                              words: NoteFilter.fold(pageWords.joined(separator: "\n")), updatedAt: s.updatedAt)
        }
        sermonCardsCache = (revision, cards)
        return cards
    }

    /// The sidebar's sermons: what its rows show (the title, day, speaker and passages) is the sermons' own
    /// rows, so a note's save keeps them, not every card's words worked out again (lane speed-audit-12).
    func sermonRailCards() -> [SermonCard] {
        _ = revision
        let stamp = self.stamp(of: ["SermonSession", "SermonPassage"]), clean = !actions.context.hasChanges
        if clean, let memo = sermonRailMemo, memo.stamp == stamp { return memo.cards }
        // Only what the rows show: each sermon's pages and their words aren't read for the rail (lane speed-audit-13).
        let passagesBySermon = Dictionary(grouping: actions.fetch(SermonPassage.self), by: \.sermonUID)
        let cards = actions.sermons().map { s in
            SermonCard(id: s.uid, title: s.displayTitle, untitled: s.title.isEmpty, speaker: s.speaker, day: s.heldOn,
                       dayLabel: SermonRecord.dayLabel(s.heldOn), passage: s.mainPassage,
                       cited: actions.passages(of: s, among: passagesBySermon[s.uid] ?? []).map(\.passage),
                       speakerReads: s.speakerReads, notes: [], thumbnail: nil, about: "", words: "", updatedAt: s.updatedAt)
        }
        if clean { sermonRailMemo = (stamp, cards) }
        return cards
    }

    /// Sermons found by what's typed (idea 53): a passage ("Rom 8", "Romans 8:28") finds those
    /// whose main or cited passages overlap it; words find those whose title, speaker, day
    /// ("October", "2026-10-05"), translation or passages have every word, or, with `pageWords`,
    /// whose pages have them.
    func findSermons(_ query: String, pageWords: Bool = true) -> [SermonCard] {
        let cards = sermonCards()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return cards }
        if let passage = passageQuery(q) {
            return cards.filter { card in ([card.passage].compactMap { $0 } + card.cited).contains { Self.overlaps(passage, $0) } }
        }
        let words = NoteFilter.fold(q).split(whereSeparator: \.isWhitespace).map(String.init)
        return cards.filter { card in words.allSatisfy { card.about.contains($0) || (pageWords && card.words.contains($0)) } }
    }

    /// Whether a sermon's passage meets a typed passage search.
    nonisolated static func overlaps(_ q: PassageQuery, _ ref: PassageRef) -> Bool {
        let last = ref.endChapter ?? ref.chapter
        return (ref.chapter...max(ref.chapter, last)).contains { chapter in
            let start = chapter == ref.chapter ? (ref.verse ?? 1) : 1
            let end = ref.endChapter == nil ? (ref.endVerse ?? ref.verse ?? 999) : (chapter == last ? (ref.endVerse ?? 999) : 999)
            return q.overlaps(ref.book, chapter, start, max(start, end))
        }
    }

    /// All notes' search, grouped by sermon (idea 53): sermons the words or passage find by
    /// themselves come first, each with its notes that the rest of the filter keeps; then the
    /// sermons that hold notes found by their own words; then every other note found. With
    /// nothing typed, nothing is grouped.
    func sermonGroups(_ notes: [Note], filter given: NoteFilter? = nil) -> (groups: [SermonFound], rest: [Note]) {
        let filter = given ?? self.filter
        let q = filter.query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, filter.view != "Highlights" else { return ([], notes) }
        let cards = sermonCards()
        guard !cards.isEmpty else { return ([], notes) }
        let byID = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Which sermon each note is in: its own (a page), or the latest that it was put in.
        var home: [String: String] = [:]
        for card in cards { for uid in card.notes where home[uid] == nil { home[uid] = card.id } }
        let found = findSermons(q, pageWords: false)
        var grouped = Set<String>()
        var groups: [SermonFound] = []
        if !found.isEmpty {
            // Their notes, under the rest of the filter (book, notebook, tag, dates).
            var rest = filter
            rest.query = ""
            let kept = Dictionary(allNotes(rest).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            let listed = Dictionary(notes.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            for card in found {
                let mine = card.notes.compactMap { uid in grouped.contains(uid) ? nil : (kept[uid] ?? listed[uid]) }
                grouped.formUnion(mine.map(\.uid))
                groups.append(SermonFound(card: card, notes: mine, byItself: true))
            }
        }
        var others: [String: Int] = [:]
        for note in notes where !grouped.contains(note.uid) {
            guard let id = home[note.uid], let card = byID[id] else { continue }
            if let at = others[id] ?? groups.firstIndex(where: { $0.id == id }) {
                groups[at].notes.append(note)
            } else {
                others[id] = groups.count
                groups.append(SermonFound(card: card, notes: [note], byItself: false))
            }
            grouped.insert(note.uid)
        }
        return (groups, notes.filter { !grouped.contains($0.uid) })
    }

    // MARK: Dates (idea 59)

    /// A note's dates as its card shows them: "Written 5 Oct 2026, 10:42", and "· Edited …" once
    /// it was changed later (the same day: the time alone).
    nonisolated static func noteDates(written: Date, edited: Date, calendar: Calendar = .current) -> String {
        let first = "Written " + written.formatted(date: .abbreviated, time: .shortened)
        guard edited.timeIntervalSince(written) >= 60 else { return first }
        let later = calendar.isDate(written, inSameDayAs: edited)
            ? edited.formatted(date: .omitted, time: .shortened)
            : edited.formatted(date: .abbreviated, time: .shortened)
        return first + " · Edited " + later
    }
}

#if DEBUG
// DebugScene's `sermon…` steps, for checking the screens by screenshot on a scratch store.
extension AppModel {
    /// sermon-demo (two sermons with pages, points and cited passages; a scratch store only),
    /// sermon=WORDS|first (open one), sermon-new, sermon-shelf, sermon-hand (a handwritten page),
    /// sermon-type=PART (a typed page, saved), sermon-refonly (Add reference only on the
    /// selection), sermon-search=WORDS (All notes searched).
    func debugSermonStep(_ step: String) {
        let value = step.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        switch step {
        case "sermon-demo":
            guard Store.isScratch else { problem = "sermon-demo runs on a scratch store (sync off) only"; return }
            do { try seedDemoSermons() } catch { report(error) }
            changed()
        case "sermon-new": startNewSermon()
        case "sermon-shelf": browsingSermons = true
        case "sermon-hand": addSermonPage(handwritten: true)
        case "sermon-refonly": addSelectionReferenceOnly()
        case let s where s.hasPrefix("sermon-type="):
            if addSermonPage(part: value) {
                editorText = "Typed in \(SermonRecord.partNames[value] ?? value) on \(Date.now.formatted(date: .abbreviated, time: .omitted))."
                save()
            }
        // A passage cited in the sermon you're in, as typed in its field ("sermon-cite=Romans 8:31").
        case let s where s.hasPrefix("sermon-cite="):
            if let sermon = currentSermon { _ = cite(value, in: sermon) } else { problem = "sermon-cite: no sermon open" }
        case let s where s.hasPrefix("sermon-search="):
            showingAll = true
            filter.query = value
            column = .detail
        case let s where s.hasPrefix("sermon="):
            let card = value == "first" ? sermonCards().first : findSermons(value).first
            if let card { openSermon(card.id) } else { problem = "No sermon “\(value)”" }
        default: break
        }
    }

    /// Two sermons: Sunday's with a handwritten capture page, main points, cited passages and
    /// later study and discussion; one from the week before.
    func seedDemoSermons() throws {
        let held = try actions.startSermon(title: "Held by God", speaker: "Pastor Ann Lee", heldOn: Day.string(.now.addingTimeInterval(-86_400)),
                                           passage: PassageRef(book: "Romans", chapter: 8, verse: 28, endChapter: nil, endVerse: 39),
                                           speakerReads: "ESV")
        var page = DrawingData(height: 900, paper: "lined", strokes: Self.demoInk(lines: 9, top: 118))
        page.texts = [DrawingData.Text(x: 60, y: 24, width: 600, size: 34, color: "blue", text: "Held by God — Romans 8:28–39")]
        let ink = try actions.saveDrawing(page)
        try actions.addPage(to: held, body: DrawingFormat.reference(ink.uid))
        try actions.addPage(to: held, body: "God works all things together for good — not all things are good.", kind: "point")
        try actions.addPage(to: held, body: "*Called according to His purpose*: the promise is for those He called.")
        try actions.addPage(to: held, body: "Nothing can separate us from His love", kind: "point")
        let second = try actions.saveDrawing(DrawingData(height: 500, paper: "lined", strokes: Self.demoInk(lines: 4, top: 78, color: "blue")))
        try actions.addPage(to: held, body: DrawingFormat.reference(second.uid))
        for ref in [PassageRef(book: "Romans", chapter: 8, verse: 28, endChapter: nil, endVerse: nil),
                    PassageRef(book: "Galatians", chapter: 4, verse: 6, endChapter: nil, endVerse: nil),
                    PassageRef(book: "John", chapter: 10, verse: 28, endChapter: nil, endVerse: 29),
                    PassageRef(book: "Ephesians", chapter: 1, verse: 11, endChapter: nil, endVerse: nil)] {
            try actions.cite(ref, in: held)
        }
        try actions.addPage(to: held, body: "Monday: “foreknew” (v. 29) is about persons, not facts — see the word study for G4267.", part: "study")
        try actions.addPage(to: held, body: "Small group asked: does v. 28 promise comfort now, or only in the end?", part: "discussion")
        let grace = try actions.startSermon(title: "Grace upon grace", speaker: "Pastor Ben Ortiz", heldOn: Day.string(.now.addingTimeInterval(-8 * 86_400)),
                                            passage: PassageRef(book: "John", chapter: 1, verse: 14, endChapter: nil, endVerse: 18))
        let third = try actions.saveDrawing(DrawingData(height: 600, paper: "lined", strokes: Self.demoInk(lines: 6, top: 78)))
        try actions.addPage(to: grace, body: DrawingFormat.reference(third.uid))
        try actions.cite(PassageRef(book: "Exodus", chapter: 34, verse: 6, endChapter: nil, endVerse: nil), in: grace)
    }

    /// Lines of pretend handwriting: loops along each ruled line, word by word.
    static func demoInk(lines: Int, top: Double, color: String = "ink") -> [DrawingData.Stroke] {
        var seed = 11
        func next() -> Double {
            seed = (seed &* 1_103_515_245 &+ 12_345) & 0x7fff_ffff
            return Double(seed % 1000) / 1000
        }
        var strokes: [DrawingData.Stroke] = []
        for line in 0..<lines {
            let base = top + Double(line) * Double(DrawingFormat.lineGap * 2) - 6
            var x = 60.0
            let end = 700 + next() * 240
            while x < end {
                let width = 40 + next() * 120, height = 12 + next() * 10
                guard x + width < 950 else { break }  // the page is 1000 wide
                let loops = max(2, Int(width / 15)), steps = loops * 12
                let points = (0...steps).map { i -> [Double] in
                    let t = Double(i) / Double(steps), turn = t * Double(loops) * 2 * .pi
                    return [x + t * width + sin(turn) * 5, base - (1 - cos(turn)) / 2 * height, 0.35 + 0.45 * sin(t * .pi)]
                }
                strokes.append(.init(tool: "pen", color: color, size: 3.5, points: points))
                x += width + 20 + next() * 14
            }
        }
        return strokes
    }

    /// What the sermon screens show, for summary.txt.
    func debugSermonSummary() -> [String] {
        var lines = ["sermon you're in: " + (currentSermon.map { "\($0.displayTitle) (showing \(showingSermon))" } ?? "none")]
        for card in sermonCards() {
            lines.append("sermon \(card.dayLabel ?? "-") “\(card.title)” \(card.speaker) · \(card.passages) · \(card.notes.count) notes, thumbnail \(card.thumbnail != nil)")
        }
        if let s = currentSermon {
            let items = actions.items(in: s), numbers = SermonRecord.pointNumbers(items)
            for item in items {
                lines.append("  \(item.part) \(numbers[item.note.uid].map { "\($0). " } ?? "")\(actions.body(item.note).prefix(60))")
            }
        }
        if !filter.query.isEmpty {
            let found = sermonGroups(allNotes())
            lines.append("all notes “\(filter.query)”: " + found.groups.map { "\($0.card.title) [\($0.notes.count)]" }.joined(separator: ", ")
                         + " + \(found.rest.count) more")
        }
        return lines
    }
}
#endif
