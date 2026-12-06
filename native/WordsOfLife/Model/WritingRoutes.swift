import Foundation
import Observation

// Where manuscripts and sermon preparations open (lane w1-writing): their tabs on the Mac and iPad,
// a sheet on the iPhone, and Add to Manuscript. The merger's sidebar rows (navigation's SidebarPlan),
// Study tools item, front door and studies' StudyRoleHooks call these, never a page view directly.

/// A window's long-writing state: the iPhone's sheet, the manuscript editors on screen (so words
/// added go in at the cursor of the one showing), and a step to scroll a preparation to. View state
/// of one window, never the study's.
@MainActor @Observable final class WritingState {
    struct Sheet: Identifiable, Equatable { let page: TabPage; var id: String { page.id } }
    var sheet: Sheet?
    /// Editors showing each manuscript (two tiles may show one), and the one typed in last.
    var editors: [String: Int] = [:]
    var lastEditor: String?
    /// Words waiting for a showing editor to put in at its cursor, by manuscript.
    var queued: [String: [ManuscriptInsert]] = [:]
    /// A preparation to scroll to a step when it opens.
    var scrollTo: [String: SermonPrepStep] = [:]
    /// Preach asked for from outside the page (a debug step; later a guided study's last step).
    var preach: [String: SermonPrepPreach.Source] = [:]

    /// The open sessions, one per manuscript and per preparation in this window (held by the pages
    /// showing them, so two editors of one manuscript type into one session), saved on quitting
    /// and on going to the background (`flushAll`, from AppModel.flushAllUnsaved).
    private let manuscriptSessions = NSMapTable<NSString, ManuscriptSession>.strongToWeakObjects()
    private let prepSessions = NSMapTable<NSString, SermonPrepSession>.strongToWeakObjects()
    /// Where unsaved words are kept (nil: the store's folder; a test's scratch folder).
    @ObservationIgnored var recoveryFolder: URL?

    func manuscriptSession(_ uid: String) -> ManuscriptSession {
        if let open = manuscriptSessions.object(forKey: uid as NSString) { return open }
        let s = ManuscriptSession(uid: uid)
        s.recoveryURL = WritingRecovery.manuscript(recoveryFolder ?? Store.folder, uid)
        manuscriptSessions.setObject(s, forKey: uid as NSString)
        return s
    }

    func prepSession(_ uid: String) -> SermonPrepSession {
        if let open = prepSessions.object(forKey: uid as NSString) { return open }
        let s = SermonPrepSession(uid: uid)
        s.recoveryURL = WritingRecovery.prep(recoveryFolder ?? Store.folder, uid)
        prepSessions.setObject(s, forKey: uid as NSString)
        return s
    }

    /// Saves every open session's unsaved words (a refused save keeps them in the recovery file).
    func flushAll(_ actions: StudyActions) {
        for case let s as ManuscriptSession in manuscriptSessions.objectEnumerator()?.allObjects ?? [] { _ = s.save(actions) }
        for case let s as SermonPrepSession in prepSessions.objectEnumerator()?.allObjects ?? [] { _ = s.save(actions) }
    }

    func editorAppeared(_ uid: String) { editors[uid, default: 0] += 1; lastEditor = uid }
    func editorGone(_ uid: String) {
        editors[uid] = max(0, (editors[uid] ?? 1) - 1)
        if editors[uid] == 0 { editors[uid] = nil; if lastEditor == uid { lastEditor = editors.keys.sorted().first } }
    }
    func showing(_ uid: String) -> Bool { (editors[uid] ?? 0) > 0 }
}

extension AppModel {
    /// A page of this lane: its tab (brought forward if open), or the iPhone's sheet.
    func openWritingPage(_ page: TabPage) {
        if Device.isPhone { writing.sheet = .init(page: page); return }
        openPage(page)
    }

    func showManuscripts() { openWritingPage(.manuscripts) }
    func showSermonPreparations() { openWritingPage(.sermonPreps) }

    func openManuscript(_ uid: String) {
        // Only a preparation on this device and live opens its page; else the manuscript's own tab
        // (a preparation CloudKit hasn't brought yet would open "isn't on this device yet").
        if let m = actions.manuscript(uid), !m.prepUID.isEmpty, let prep = actions.sermonPrep(m.prepUID), prep.deletedAt == nil {
            openSermonPrep(uid: m.prepUID, step: .manuscript)
            return
        }
        openWritingPage(.manuscript(uid))
    }

    /// New Manuscript: one titled "Untitled manuscript" (renamed in its head), opened.
    @discardableResult
    func newManuscript(title: String = Manuscripts.untitled) -> String? {
        var made: String?
        guard save({ made = try actions.makeManuscript(title: title).uid }), let made else { return nil }
        openWritingPage(.manuscript(made))
        return made
    }

    /// Prepare a Sermon…: on the NASB95 verses selected, else the chapter being read (the rule Start
    /// a study uses); the preparation on that passage when there is one.
    func prepareSermon() {
        guard let anchor = bibleAnchorForStudy(), anchor.resource == AppModel.studyBible else {
            problem = "Open a chapter of the Bible first, or select the verses to preach"
            return
        }
        let wholeChapter = anchor.start == 1 && anchor.endChapter == nil && anchor.end == (chapter?.verses.last?.number ?? -1)
        let passage = PassageRef(book: anchor.book, chapter: anchor.chapter, verse: wholeChapter ? nil : anchor.start,
                                 endChapter: anchor.endChapter, endVerse: anchor.endChapter != nil ? anchor.endVerse : (wholeChapter || anchor.end == anchor.start ? nil : anchor.end))
        openSermonPrep(on: passage)
    }

    /// The preparation on this passage, found or made (lane studies' guided study opens this).
    func openSermonPrep(on passage: PassageRef, step: SermonPrepStep? = nil) {
        if let found = actions.sermonPrep(on: passage) { openSermonPrep(uid: found.uid, step: step); return }
        var made: String?
        guard save({ made = try actions.makeSermonPrep(passage: passage).uid }), let made else { return }
        openSermonPrep(uid: made, step: step)
    }

    func openSermonPrep(uid: String, step: SermonPrepStep? = nil) {
        if let step { writing.scrollTo[uid] = step }
        openWritingPage(.sermonPrep(uid))
    }

    /// Write by Hand on a sermon preparation's step: an ordinary handwritten note on its whole passage,
    /// titled for the step and the preparation, linked to the step. Only when the drawing box isn't
    /// open already (it's never borrowed from another note), and only the note this call began is
    /// titled and linked. Returns that note's uid.
    @discardableResult
    func writeSermonPrepByHand(_ prepUID: String, step: SermonPrepStep) -> String? {
        guard let prep = actions.sermonPrep(prepUID), prep.deletedAt == nil, let passage = prep.passage else { return nil }
        guard drawing == nil else { message = "Close the drawing box first (Done)"; return nil }
        do {
            let anchor = try StudyActions.anchor(in: library, passage: passage)
            beginLeafHandwriting(on: anchor, verses: false)
            guard let request = drawing, let noteUID = request.leafNoteUID,
                  editing?.noteUID == nil, editing?.anchor == anchor else { return nil }
            editing?.title = String((step.title + " · " + prep.displayTitle).prefix(120))
            save { try actions.linkSermonPrepNote(prepUID, note: noteUID, step: step) }
            return noteUID
        } catch { report(error); return nil }
    }

    /// The manuscripts Add to Manuscript offers: every live one by title, the one showing first.
    func manuscriptTargets() -> [Manuscript] {
        let all = actions.manuscripts().sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }
        guard let open = writing.lastEditor, writing.showing(open), let i = all.firstIndex(where: { $0.uid == open }) else { return all }
        var list = all; let first = list.remove(at: i); list.insert(first, at: 0)
        return list
    }

    /// Add to Manuscript: at the cursor of the editor showing it, else at its end, saved. Says where
    /// the words went, with Show.
    func addToManuscript(_ uid: String, _ insert: ManuscriptInsert) {
        guard let m = actions.manuscript(uid), m.deletedAt == nil else { problem = "That manuscript is in Trash or not on this device"; return }
        let title = m.title
        let show = MessageAction(title: "Show") { [weak self] in self?.openManuscript(uid) }
        if writing.showing(uid) {
            writing.queued[uid, default: []].append(insert)
            showMessage("Added to \(title)", action: show)
            return
        }
        let head = actions.currentManuscript(uid)
        let put = ManuscriptFootnotes.insert(insert, into: head?.body ?? "", footnotes: head?.footnotes ?? [])
        if save({ _ = try actions.writeManuscript(uid, body: put.body, footnotes: put.footnotes, base: head?.uid) }) {
            showMessage("Added to the end of \(title)", action: show)
        }
    }
}
