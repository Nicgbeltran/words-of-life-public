import CoreGraphics
import Foundation

// The sermon page as a notebook (docs/redesign.md › "The iPad in church"; decision 80): the logic
// under its tabs and its clock, kept here so the logic tests reach it. The views are
// Views/SermonNotebook.swift, the sermon's page (Views/SermonPage.swift) and the drawing box's
// header on a sermon's page (Views/DrawingSheet.swift).

/// The sermon's tabs, as the redesign names them: its typed words, its main points, its questions,
/// its prayers and its actions (decision 81). A view of what the sermon holds, never a place of its
/// own: each is the same notes, points, flags and prayer and action lines the rest of the study shows.
enum SermonTab: String, CaseIterable, Identifiable, Sendable {
    case text, points, questions, prayer, actions

    var id: String { rawValue }

    var name: String {
        switch self {
        case .text: "Text"
        case .points: "Points"
        case .questions: "Questions"
        case .prayer: "Prayer"
        case .actions: "Actions"
        }
    }

    /// What the tab shows, for its help and VoiceOver.
    var about: String { about(journal: false) }

    /// The same on a journal day's page (lane journal), which is no sermon: without "the sermon's".
    func about(journal: Bool) -> String {
        switch (self, journal) {
        case (.text, false): "The sermon's typed words"
        case (.points, false): "The sermon's main points, with the time each was written"
        case (.questions, false): "The sermon's questions, typed and marked on the handwriting"
        case (.prayer, false): "The sermon's prayers"
        case (.actions, false): "What you'll do about the sermon: its actions, typed and marked on the handwriting"
        case (.text, true): "The day's typed words"
        case (.points, true): "The day's main points, with the time each was written"
        case (.questions, true): "The day's questions, typed and marked on the handwriting"
        case (.prayer, true): "The day's prayers"
        case (.actions, true): "What you'll do: the day's actions, typed and marked on the handwriting"
        }
    }

    // MARK: w1-launch-sermon (S13): the drawer's one-line hints

    /// What the drawer says while the tab holds nothing yet: one line, never two (the panels' hints ran to two
    /// lines over a page being written on).
    var drawerHint: String { drawerHint(journal: false) }

    /// The same on a journal day's page (lane journal): nothing is preached there, and it is no sermon.
    func drawerHint(journal: Bool) -> String {
        switch (self, journal) {
        case (.text, false): "The sermon's typed words show here."
        case (.points, false): "Add each main point as it's preached with + Main point."
        case (.text, true): "The day's typed words show here."
        case (.points, true): "Add a main point with + Main point."
        case (.questions, _): "Loop writing with Question, or start a line with “?”."
        case (.prayer, _): "Loop writing with Prayer, or start a line with “Prayer:”."
        case (.actions, _): "Loop writing with Action, or start a line with “Action:”."
        }
    }
}

// MARK: A journal day in the sermon's box (lane journal, docs/lanes/journal.md)

/// The drawing box on a journal day. A journal day is a sermon record whose uid names a day
/// (`JournalDays`), written in the sermon's box with every tool of it; this is the one place that says
/// what the box's sermon-worded parts show then. Nil for a sermon's box, a note's or a board's, so
/// `if let journal = JournalBox(sermonUID: …)` is the one question "is this box a journal day's?".
///
/// On a journal day: the head's title is the day with "Journal" under it; no speaker, title or passage
/// fields and no Skip; no microphone tile; Done with no End sermon and no end card; the passage strip
/// keeps Go to & cite and its cited chips, with no main passage; no details popover.
struct JournalBox: Equatable, Sendable {
    /// The day, "2026-12-02".
    let day: String

    init?(sermonUID: String?) {
        guard let uid = sermonUID, let day = JournalDays.day(of: uid) else { return nil }
        self.day = day
    }

    /// The head's title: "Wednesday, 2 December" (the year when it isn't this one).
    func title(today: String = JournalDays.today()) -> String { JournalDays.heading(day, today: today) }

    /// Under the title, where a sermon's head has its speaker, day and part.
    static let kind = "Journal"

    /// A handwriting export from the box: "Journal 2026-12-02".
    var exportName: String { JournalDays.exportName(day) }

    /// Under the export's name on its page: the day with its year, whatever this year is ("Wednesday, 2 December 2026").
    var exportSubtitle: String { JournalDays.heading(day, today: "") }

    /// VoiceOver's name for the head: "Writing in the journal, Wednesday, 2 December".
    func writingIn(today: String = JournalDays.today()) -> String { "Writing in the journal, " + title(today: today) }

    // The passage strip: cited passages only (a main passage is what puts a sermon's page on a
    // chapter of the Bible, and a day's page is never there).
    static let passagesLabel = "This journal day's passages"
    static let changePassages = "Change the Passages…"
    static let passagesFieldLabel = "Passages to cite, with a semicolon between one and the next"
    static let passagesHint = "Each passage typed is cited, as Go to & cite cites one. × takes one off the list; citing it again brings it back."

    // The tab's waiting page (SermonBoxTab).
    static let inTrash = "This journal day is in Trash. Restore it from In Trash on the Journal page."
    static let opensHere = "Another page is open. Finish it with Done, and this journal day opens here."

    /// Whether the box's Done holds End sermon: on a sermon that is today's, never on a journal day.
    static func doneEndsSermon(sermonUID: String?, todaysSermon: String?) -> Bool {
        guard let sermonUID, JournalBox(sermonUID: sermonUID) == nil else { return false }
        return todaysSermon == sermonUID
    }

    // MARK: Coming back opens at the latest writing

    /// A printed line (a SWORD heading, a line of the FASTER Scale check-in), wherever the lasso has carried it
    /// since: not writing of his.
    static func isPrintedHeading(_ t: DrawingData.Text) -> Bool { JournalDays.isPrinted(t) }

    /// The latest thing written on a journal day's page, in the format's units: the stroke written
    /// last (`ink`, what the page overview's Latest goes to), else the text box added last that isn't
    /// a printed heading. Nil for a page with only its printed headings.
    static func latestWriting(ink: CGRect?, texts: [DrawingData.Text]) -> CGRect? {
        if let ink, !ink.isNull { return ink }
        return texts.last { !isPrintedHeading($0) }.map(DrawingTexts.bounds)
    }

    /// Where a journal day's page opens when no view of it is remembered (the view is kept in memory
    /// only, so after a relaunch): the corner that shows its latest writing as Latest does, at the
    /// zoom the page opens with. Nil: the top, for a page with only its printed headings.
    static func opening(ink: CGRect?, texts: [DrawingData.Text], view: CGSize) -> CGPoint? {
        guard view.width > 0, view.height > 0, let latest = latestWriting(ink: ink, texts: texts) else { return nil }
        return DrawingController.corner(showingLatest: latest, view: view)
    }
}

extension AppModel.DrawingRequest {
    /// The journal day this box writes on, when it is one's (lane journal); nil for a sermon's box.
    var journal: JournalBox? { JournalBox(sermonUID: sermonUID) }
}

/// The counts beside the tabs: main points, open questions, open prayers, actions not done.
struct SermonTabCounts: Equatable, Sendable {
    var points = 0
    var questions = 0
    var prayers = 0
    var actions = 0

    func count(_ tab: SermonTab) -> Int? {
        switch tab {
        case .text: return nil
        case .points: return points
        case .questions: return questions
        case .prayer: return prayers
        case .actions: return actions
        }
    }
}

extension StudyActions {
    /// The counts beside a sermon's tabs: its main points (every part), its open questions (typed
    /// and flagged on handwriting, as SermonQuestions lists them), its open prayers ("Prayer:"
    /// lines, Daily.prayers, and marked by hand) and its actions not done yet.
    func sermonTabCounts(_ sermon: SermonSession) -> SermonTabCounts {
        let all = self.items(in: sermon)
        var counts = SermonTabCounts()
        counts.points = all.filter { $0.kind == "point" }.count
        // Every note's at once (one look at the flags), not note by note as the list's order needs.
        counts.questions = self.questions(in: all.map(\.note), answered: false, purpose: .question).count
        counts.prayers = self.questions(in: all.map(\.note), answered: false, purpose: .prayer).count
        counts.actions = self.questions(in: all.map(\.note), answered: false, purpose: .action).count
        return counts
    }
}
