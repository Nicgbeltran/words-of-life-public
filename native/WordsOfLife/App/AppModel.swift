import CloudKit
import CoreData
import Foundation
import Observation
import SwiftData
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the windows share: the library, where the reader is, the words selected, and the note
/// being written. Changes to the study go through StudyActions.
/// What every window's model shares (WordsOfLifeApp's windows each have their own AppModel: a
/// passage, a selection, a note, a drawing box and panels of their own). A change to the study in
/// any window, or from iCloud, bumps `revision` here, so every window redraws.
@MainActor
@Observable
final class StudyPulse {
    /// Holds the background move of handwriting into leaves until the first window has appeared
    /// (`finishLeafStartup`). Not observed: no view reads it, and its flip rebuilt the reader.
    @ObservationIgnored var defersLeafStartup = false
    /// When the launch began holding the move back (`AppModel.endLeafDeferralIfDue`).
    @ObservationIgnored var leafDeferredSince: Date?
    var revision = 0
    /// Ink on the words and writing on the page changed (lane N1): what shows them reads these as
    /// well as `revision`, and a stroke kept on the Bible bumps only these, so the rest of the app
    /// (and the chapter's text, which neither is part of) isn't worked out again for every stroke.
    var inkRevision = 0
    var writingRevision = 0
    var prayerRevision = 0
    var localDay = LifecycleBackups.key(.now)
    var dayRevision = 0
    var watchesLocalSaves = false
    let backupStatus = LifecycleBackups()
    let surfaces: PrayerSystemState
    init(defaults: UserDefaults) { surfaces = PrayerSystemState(defaults: defaults) }
    let todaySummary = TodaySummaryCache()
    let prayerPresentation = Prayers.PresentationCache()
    let prayerSurfacePresentation = Prayers.PresentationCache()
    let prayerAvailability = PrayerAvailabilityCache()
    let prayerReminders = PrayerReminderScheduler()
    var prayerAvailabilityRevision = 0
    @ObservationIgnored var ledgerRestored = false
    var books: [Library.Book] = []
    var syncProblem: String?
    var syncStatus: String?
    /// What iCloud sync's events have shown (SyncLedger.swift), for words that claim no more.
    var ledger = SyncLedger()
    /// Confirmed link names while this study is open; saved request names survive relaunch/sync.
    var prayerPersonNames: [String: String] = [:]
}

@MainActor
@Observable
final class AppModel {
    /// The app holds the background move of handwriting into leaves (`moveLeavesInBackground`)
    /// until its first reader has appeared; never study or archive metadata. The reader shows
    /// leaves and their words' mention badges from its first layout: held back, they built the
    /// chapter a second time just after launch, which cost the iPad gate's launch 0.6-1 s
    /// of main thread under load (lane N3's gate, 2026-10-31).
    var defersLeafStartup: Bool {
        get { pulse.defersLeafStartup }
        set {
            if newValue && !pulse.defersLeafStartup { pulse.leafDeferredSince = .now }
            if !newValue { pulse.leafDeferredSince = nil }
            pulse.defersLeafStartup = newValue
        }
    }
    var historyMode: BibleHistoryMode = .now
    var historyTarget: HistoryTarget?
    /// The page's places with an earlier version, as Earlier Versions… last listed them (PageVersions.swift).
    var historyPlaces: HistoryPagePlaces?
    var historyStory: History.Reference?
    var historyDatePicker = false
    var historyUndo: [HistoryUndo] = []
    @ObservationIgnored var pendingWordInk: [PendingWordInk] = []
    /// Synthetic persistence failure injection before a page action's rollback boundary.
    @ObservationIgnored var pageSaveWaiting: (() throws -> Void)?

    struct Location: Codable, Hashable {
        var book: String
        var chapter: Int
    }
    /// Words selected in the reader: whole verses, or exact words within them.
    struct Selection: Equatable {
        var start: Int
        var end: Int
        var startOffset: Int?
        var endOffset: Int?
    }
    /// The note in the editor: a new one on an anchor, or an existing one from a revision.
    struct Editing: Codable, Equatable, Identifiable {
        var id: String {
            if let noteUID { return noteUID }
            if anchor.isNoPassage { return "new:\(anchor.resource)" }
            if let run = workflowRunUID, let step = workflowStepID { return "workflow:\(run)/\(step)" }
            return "new:\(anchor.reference):\(anchor.startOffset)"
        }
        var noteUID: String?
        var anchor: Anchor
        var baseUID: String?
        var otherHeads: [String] = []
        var highlightUID: String?
        var body: String
        var original: String
        /// Filing chosen for a new note before its first save.
        var notebookUID: String?
        var tags: [String] = []
        /// The draft from Claude being edited before it's accepted: saving accepts it.
        var draftUID: String?
        /// A new page of a sermon (its anchor is the sermon, SermonRecord.anchor): where its first
        /// save puts it, part (capture, study, discussion), kind (note, point) and place in the part
        /// (nil: last). Optional, so a note kept unsaved by an older version still reads back.
        var sermonPart: String?
        var sermonKind: String?
        var sermonAt: Int?
        /// The note's title as typed, and as saved (idea 6). Optional only so a note kept unsaved
        /// by an earlier version (`keepUnsaved`) still reads back: nil is "".
        var title: String?
        var savedTitle: String?
        /// Retained in local recovery and synced unfinished work, so a recovered answer keeps its link.
        var workflowRunUID: String?
        var workflowStepID: String?
        /// This piece of work, the same on every device it's continued on (UnfinishedWork.swift):
        /// a new note saved from it on two devices is one note in two versions, not two notes.
        /// New with each editor; nil in one kept by an older version.
        var workLineage: String? = UUID().uuidString.lowercased()

        var titleText: String {
            get { title ?? "" }
            set { title = newValue }
        }
        /// The title typed differs from the saved one (spaces aside, as saving tidies them).
        var titleChanged: Bool {
            (title ?? "").split(whereSeparator: \.isWhitespace) != (savedTitle ?? "").split(whereSeparator: \.isWhitespace)
        }
        /// Words or title not saved yet.
        var isUnsaved: Bool { body != original || titleChanged }
    }
    /// Owned by this window, including its queue's study context. Object addresses can be
    /// reused after a window closes; a global table keyed by that address cannot own this state.
    let pageWritingSession = PageWritingSession()

    /// Ink on the chapter's words (Model/ScriptureInk.swift): this window's ink mode.
    var scriptureInk: ScriptureInkState = {
        var state = ScriptureInkState()
        state.loadChoice(AppModel.viewDefaults)
        return state
    }()

    struct DrawingRequest: Identifiable, Equatable {
        let id = UUID()
        var replacing: String?
        var initial: DrawingData?
        /// The page's questions as a recovery copy kept them (nil: the study's, on `replacing`).
        var questions: [QuestionMark]?
        var questionsBaseline: [QuestionMark]? = nil
        var questionsNeedingComparison: [String]? = nil
        /// Where on the page to open (a question opened at its place), in the format's units.
        var focus: CGRect?
        /// A new page's height when there's no `initial` page (a Blank sermon page, SermonTemplates.blankHeight).
        var height: Int? = nil
        /// Words to add at the end of the page once it has loaded (Add to note on a handwritten note
        /// whose box was closed: `addToHandwrittenPage`).
        var adding: AddedWords?
        var leafUID: String? = nil
        var pageUID: String? = nil
        var leafBaseline: [WritingElement] = []
        var leafReplacements: [String: [String]] = [:]
        var leafNoteUID: String? = nil
        var leafEditingContext: Editing? = nil
        var leafCanvasSnapshot: LeafCanvasSnapshot? = nil
        var legacyOnly = false
        /// The sermon this box writes in (Model/SermonBox.swift): its tab hosts it on the Mac and iPad. Not kept in a recovery copy: worked out again from the leaf.
        var sermonUID: String? = nil
        /// The study board this box writes on (lane study-board-zones): the board's page hosts it, its bars
        /// along the board's top and its canvas over the zone (Views/StudyBoardWriting.swift). Worked out
        /// again from the leaf, like `sermonUID`.
        var boardUID: String? = nil
        /// The leaf's tab that hosts this box on the Mac and iPad (lane leaf-tabs, Model/BoxTabs.swift), by the
        /// tab's id. Decided once, when the request is set, and kept: a page saved as a new note stays in the
        /// tab it was written in until it parks or closes. Nil in a sermon's tab, on a board, in the sheet or
        /// the pane (a page with no leaf yet), and on the iPhone.
        var leafTab: String? = nil
        /// Transient acknowledgement of this request's recovered, not-yet-saved canvas.
        var recovery: DrawingRecoveryState? = nil
        var hasUnsavedRecovery: Bool { recovery?.pending == true }

        struct AddedWords: Equatable {
            var words: String
            var style: TextStyle
            /// A passage's verses, each its own box (PagePassage), in place of `words`.
            var passage: PagePassage? = nil
        }
    }

    let library: Library
    let context: ModelContext
    let studyAccess: StudyContextAccess
    var actions: StudyActions { studyActions(in: context) }
    var maintenanceActions: StudyActions { StudyActions(context: context) }
    func studyActions(in context: ModelContext) -> StudyActions {
        StudyActions(context: context, historyMutation: { [weak self] in
            guard let self else { return false }
            guard self.historyIsNow else {
                let message = "Back to Now before changing your study."
                if self.problem != message { self.problem = message }
                return false
            }
            return true
        })
    }

    /// Shared by every window's model (StudyPulse).
    @ObservationIgnored let pulse: StudyPulse
    /// What this device read in each drawing's handwriting (HandwritingIndex.swift): the app's,
    /// for the store it opened; nil in tests unless one is given.
    var handwritingReference: HandwritingReference?
    var handwritingDecorations: [HandwritingDecoration] = []
    @ObservationIgnored var handwritingOffers: [String: HandwritingReference] = [:]
    var handwritingNavigation = UUID()
    var handwritingReveal: HandwritingReveal? {
        didSet {
            if let oldValue { HandwritingReveals.live.remove(oldValue.id) }
            if let handwritingReveal { HandwritingReveals.live.insert(handwritingReveal.id) }
        }
    }
    @ObservationIgnored var handwritingIndex: HandwritingIndex? = HandwritingIndex.current
    @ObservationIgnored var markReadingIDs: Set<String> = []
    /// Reads new drawings after each change to the study (the app's first window only).
    @ObservationIgnored var readsHandwriting = false
    /// Which unsaved-note slot this window keeps its note in: 0 for the first window, then 1, 2…
    @ObservationIgnored var slot = 0
    /// Moving between devices (UnfinishedWork.swift, ReadingAcrossDevices.swift): this window's
    /// unfinished work kept in the synced study, and its reading places.
    @ObservationIgnored let continuity = Continuity()
    /// The study column's view state in this window: its tab, lock and word studies (Model/StudyColumn.swift).
    @ObservationIgnored let studyColumn = StudyColumnState()
    /// A name asked for (a study arrangement; a pen set, from inside the drawing box: StudySetups.swift).
    var naming: NamingRequest?
    var namingPens: NamingRequest?
    /// This window's Prayer filter; routing itself never writes the study.
    var prayerRoute: PrayerRoute?
    var sharedReadingRoute: SharedReadingRoute?
    var sharedReadingPassage: PassageRef?
    var showingSharedReading = false
    /// Selection bar › More › Prayer from these verses…: presented by RootView with its passage.
    var prayerFromPassage: PrayerPassageTarget?
    var prayerRecording: PrayerRecordingRoute?
    var prayerCapture: PrayerCaptureDraft?
    var pendingPrayerCaptures: [PrayerCaptureDraft] = []
    var deferredPrayerCaptureIDs: Set<UUID> = []
    /// Shared notes' files already reported this launch (NoteShareInbox): said once, not at every activation.
    @ObservationIgnored var reportedShareProblems: Set<String> = []
    var showingPrivacyDestinations = false
    var todayAnchor: TodayAnchor = .read
    var todayScrollRequest = 0
    var prayerSessionStarted: Date?
    var prayerLiveActivityProblem: String?
    var prayerReminderDigest: PrayerReminderDigestRoute?
    /// The readiness page (Readiness.swift), and Ask my notes (Views/AskMyNotesViews.swift): tabs
    /// (`showingReadiness`, `askingNotes`, App/TabPagesModel.swift), sheets on the iPhone.
    var readinessSheet = false
    /// My words on the iPhone (lane my-words); a tab elsewhere.
    var myWordsSheet = false
    var askingNotesSheet = false
    /// Settings › Labs on the iPad (LabsSettings.swift).
    var showingLabs = false
    var books: [Library.Book] {
        get { pulse.books }
        set { pulse.books = newValue }
    }
    var location: Location {
        didSet {
            invalidateHandwritingReveal()
            // Writing on the page waiting to be kept is kept now (it carries its own record).
            drainPageWriting()
            if writesViewKeys, let data = try? JSONEncoder().encode(location) { defaults.set(data, forKey: "location") }
            // The line the chapter left was at, for its Recent chip (W1-09), before the next is shown.
            if location != oldValue { keepRecentSpot(of: oldValue) }
            selection = nil
            // The verse being read is the new chapter's, never the old one's carried over (W1-09: a
            // reading place on another device opened Romans 9 at 9:28 from Romans 8's). Cleared here,
            // at once, so what sets it right after moving (a book leading the Bible) keeps its own.
            if location != oldValue {
                readingVerse = nil
                focusedLensLemma = nil
            }
            loadChapter()
            remember(location)
            // Leaving the passage ends the note written into (decision 1a, WritingInto.swift).

        }
    }
    /// Recently read chapters on this device, newest first (as the web app's recent passages,
    /// which are a reading convenience and never exported).
    var recent: [Location] = []
    /// The chapter last read in each book on this device, which the passage picker marks.
    var lastChapters: [String: Int] = [:]
    /// The passage picker (Views/PassagePicker.swift) is open over the reader's title, and whether
    /// it came from the keyboard (⌘K), which puts the cursor in its field on iPad too.
    var pickingPassage = false
    var pickingFromKeyboard = false
    /// What the picker's field starts with when it opens (DebugScene's `pick=`).
    var pickingText = ""
    var chapter: Library.Chapter?
    var selection: Selection? {
        // The commentary beside the text turns to newly selected verses.
        didSet {
            if let start = selection?.start, start != readingVerse { readingVerse = start }
            if selection != oldValue { placeShown() }  // the verse that makes this a place (ReadingAcrossDevices.swift)
            // Choosing verses makes the Bible's tile the active one (decision 118).
            if selection != nil, selection != oldValue,
               let bibles = tiles.tiles.first(where: { $0.front.map(Tiles.Tab.isBible) == true }), bibles.id != tiles.active {
                tiles.activate(bibles.id)
            }
        }
    }
    var editing: Editing? {
        didSet {
            keepUnsaved()
            if editing?.id != oldValue?.id { noteSaveProblem = nil }  // another note's, not this one's
        }
    }
    /// The note this window writes into, and its marks made with none open (App/WritingInto.swift).
    /// Retired per-window target. Old callbacks can clear it but can never select a destination.
    var writingInto: String? { get { nil } set {} }
    /// Whether the app's tiles are currently covered by the drawing box in THIS window (per-window for Stage Manager).
    var writingRoomAppHidden = false
    /// Subtle HUD label shown briefly when Apple Pencil double-tap/squeeze toggles tools while the ink bar is hidden.
    var scriptureInkHud: (id: UUID, label: String)?
    var looseMarkUIDs: Set<String> = []
    /// Fold is view state on this device; leaf writing and settings live in SwiftData.
    var foldedLeaves: Set<String> = []
    var leafRemoval: String?
    /// The notes pane shows this chapter's notes, or all of them with filters.
    var showingAll = false {
        didSet { if showingAll { showingSermon = false } }
    }
    /// The sermon you're in (App/SermonModel.swift, docs/native-plan.md decision 55): its page is
    /// what the notes column shows while `showingSermon`, Add reference only cites in it, and its
    /// pages are written into it. Set when a sermon's page opens (the shelf, New sermon, one of
    /// its pages opened anywhere, Claude's `open`), cleared by the page's close button. Kept per
    /// device (a view setting, not the study), so the iPad reopens on Sunday's sermon.
    var sermonUID: String? {
        didSet {
            keepSermon()
            if sermonUID != oldValue { sermonShown() }  // this device's visit to it (SermonResume.swift)
        }
    }
    var showingSermon = false
    @ObservationIgnored let sermonScrollInput = SermonScrollInput()
    var sermonScrollUID: String?
    var sermonScrollJump: String?
    var sermonScrollQueued: (String, String?)?
    /// A sermon's box waiting for the open one to finish, where each sermon's box stands while its tab is behind (Model/SermonBox.swift).
    @ObservationIgnored var sermonBoxQueued: QueuedSermonBox?
    @ObservationIgnored var sermonBoxParked: [String: ParkedSermonBox] = [:]
    @ObservationIgnored var sermonBoxKeepsTab = false
    /// Sermons whose tab took the Notes tab's place (`writeInSermonHere`).
    @ObservationIgnored var sermonTabsTookNotes: [String: TookNotes] = [:]
    @ObservationIgnored var sermonTabTakesNotes = false
    /// The leaves' tabs (lane leaf-tabs, Model/BoxTabs.swift): where each parked page stands and what its tab gives back.
    @ObservationIgnored let boxTabs = BoxTabState()
    @ObservationIgnored var flushSermonScroll: (() -> Bool)?
    /// The sermons shelf (every sermon, searchable): a tab (`browsingSermons`), the iPhone's sheet.
    var sermonsSheet = false
    /// The shelf's cards, worked out again only after the study changes.
    @ObservationIgnored var sermonCardsCache: (revision: Int, cards: [SermonCard])?
    /// "Try one verse", while it's being walked through (Walkthrough.swift, idea 5).
    var walkthrough: Walkthrough?
    // w1-frontdoor: the front door's window state (Model/FrontDoor.swift): the studies a role
    // offered above the chapter, Today's panel, the chapter Today's reading opened. Never saved.
    var frontDoor = FrontDoorState()
    /// On iPhone the columns stack: the one showing (sidebar, reader or notes). The notes column is
    /// a tab now (decision 118): asking for it (`.detail`) brings Notes to the front wherever it is.
    var column = NavigationSplitViewColumn.content {
        didSet {
            // w1-wave × iphone-tabs-dock: the iPhone's Tabs screen wins `phoneTab` over the column, so a
            // note, a study run (StudyWorkflows' start and resume), All notes or Browse asked for while
            // it shows (the banner above it, Claude's ops) left the phone on Tabs. Asking for the
            // notes column or the sidebar leaves it, as a passage, Today and the Library already do.
            if column != .content { showingPhoneTabs = false }
            if column == .detail { revealStudyColumn() }
        }
    }
    var filter = NoteFilter()
    /// The Bible search (a tab, `searching`; the iPhone's sheet), and what it searches for.
    var searchSheet = false
    var searchQuery = ""
    /// The last search in this window, so the iPhone's dismissed sheet can run it again (W1-11).
    struct SearchState: Equatable {
        var query = ""
        var place = ""
        var original: OriginalSearch.Filter?
    }
    var keptSearch = SearchState()
    /// Search the Greek and Hebrew, open on these words (Views/OriginalSearchViews.swift): the Search
    /// tab's other scope (`originalSearch`), the iPhone's sheet.
    var originalSearchSheet: OriginalSearch.Opening?
    /// What the Search tab searches: the Bible and the notes, or the Greek and Hebrew from this opening.
    var originalScope: OriginalSearch.Opening?
    /// Counts each ask, so the same words asked again open afresh (the page's field may have been cleared since).
    var originalAsks = 0
    /// The Search tab's Sermons scope, open on these words (Views/SermonSearchViews.swift); the iPhone's sheet.
    var sermonScope: SermonSearch.Opening?
    var sermonSearchSheet: SermonSearch.Opening?
    /// The words last searched there, so going back to the scope or the sheet finds them still.
    @ObservationIgnored var keptSermonWords = ""
    /// The tab the last sermon found opened in, which the next one turns into, as a look-up does.
    @ObservationIgnored var sermonHitTab: String?
    /// Bumped to make the reader select and scroll to `selection` (after go-to or a search result).
    var revealToken = 0
    /// Takes the selection off the chapter's text view too (Make room, PageWritingSession.swift).
    var deselectToken = 0
    /// The drawing box open in this window. A save as he pauses replaces only what the box was opened with and has
    /// kept since (`keepSavedPage`), which nothing but the box shows: that tells nobody else, where it used to draw
    /// the whole window again, sidebar, menus, tabs and Bible page, at every pause in the writing (lane ipad-2x).
    var drawing: DrawingRequest? {
        get { access(keyPath: \.drawing); return drawingHeld }
        set { withMutation(keyPath: \.drawing) { drawingIs(newValue) } }
    }
    @ObservationIgnored private var drawingHeld: DrawingRequest?
    /// The box's own saves, for the box alone (`DrawingSheet.request`).
    private(set) var drawingSaves = 0

    /// The open box goes on with the page just saved. Told to the box alone when the saved page is all that differs;
    /// anything else (another box, a note's page that became its own leaf) goes to everyone, as ever.
    func keepSavedPage(_ request: DrawingRequest) {
        guard var same = drawingHeld, same.id == request.id else { drawing = request; return }
        same.initial = request.initial
        same.leafBaseline = request.leafBaseline; same.leafReplacements = request.leafReplacements
        same.questions = request.questions; same.questionsBaseline = request.questionsBaseline
        same.questionsNeedingComparison = request.questionsNeedingComparison
        guard same == request else { drawing = request; return }
        ReaderWork.count("boxSavedQuietly")
        drawingIs(request)
        drawingSaves += 1
    }

    private func drawingIs(_ request: DrawingRequest?) {
        let oldValue = drawingHeld
        drawingHeld = request
        // w1-launch-sermon: a page recovered at launch and still waiting is set aside before another box can write over it (LaunchBox.swift).
        if oldValue == nil, drawing != nil { setWaitingRecoveryAsideIfAnotherBoxOpens(drawing) }
        if (drawing != nil) != (oldValue != nil) {
            // w1-launch-sermon: the launch's own box, opened after the frame, isn't his doing and doesn't end its measure.
            if drawing != nil, launchBox.opening { TimingLog.ownWork(.box) }
            else { TimingLog.action(drawing != nil ? "drawing box.open" : "drawing box.close") }
        }
        if drawing != nil { LaunchPhases.mark(.box) }
        if drawing != nil { handwritingIndex?.writing(self, true) }
        else { handwritingIndex?.writing(self, false) }
        boxRequestChanged(from: oldValue)  // lane leaf-tabs (Model/BoxTabs.swift)
        if drawing == nil, let oldValue { sermonBoxEnded(oldValue); leafBoxEnded(oldValue); boardBoxEnded(oldValue); settleScrollWriting() }
        journalBoxIs(drawing)  // lane journal: which journal day's page is open, for citing (App/JournalModel.swift)
    }
    var noPassageQueued = false
    /// The study board on screen in this window (lane study-board-zones), which hosts its own box.
    var boardOnScreen: String?
    /// Where the next card goes on the board on screen (lane board-add-verses): his last tap on open board that
    /// meant nothing else, with that board's uid. View state only: never stored or synced, and never handed to
    /// Claude's ops (they keep `place: "chapter"`).
    var boardLanding: StudyBoards.Landing?
    /// The middle of what the board on screen shows, in board units, with its uid: where a card goes on a board of
    /// no book while it is on screen (the count grid otherwise). Set by the board's view; read only by its pins.
    @ObservationIgnored var boardViewCentre: (board: String, centre: CGPoint)?
    /// The board's Pin field has the keyboard: the drawing box's own keys (⌘V, ⌘Z, Delete…) stand aside.
    var boardFieldFocused = false
    /// Bumped when he goes back to writing (a stroke in the box) while the Pin field has focus: the board lets go of
    /// the field, so the keyboard leaves and the box's keys work on the ink again (branch review, as
    /// `SermonSession.startFieldsAway`).
    var boardFieldAway = 0
    /// A first stroke in another zone its page couldn't take (lane study-board-zones), waiting for that zone's box
    /// to load, to go on its canvas as unsaved ink: never dropped without a word.
    /// More than one can wait (a finger's and the Pencil's on one full zone).
    @ObservationIgnored var boardStrokesWaiting: [(leaf: String, stroke: DrawingData.Stroke)] = []
    /// The last one set waiting.
    var boardStrokeWaiting: (leaf: String, stroke: DrawingData.Stroke)? { boardStrokesWaiting.last }
    /// Fingers' strokes set aside while the Pencil writes (lane board-finger-cards), until it lifts.
    @ObservationIgnored var boardStrokesAside: [BoardStrokeAside] = []
    /// Handwriting being saved or shared as a PDF or picture (HandwritingExport.swift): the export sheet is open on it.
    var exportingHandwriting: HandwritingExport.Source?
    /// The open drawing box, for the debug scene.
    @ObservationIgnored weak var activeDrawing: DrawingController?
    var unanchoredSheet: History.Reference?
    struct MessageAction {
        var title: String
        var perform: () -> Void
    }
    var messageAction: MessageAction?
    var messageToken = UUID()
    var messageSeconds: Double { messageAction == nil ? 3 : 6 }
    var message: String? { didSet { messageAction = nil; messageToken = UUID() } }
    func showMessage(_ text: String, action: MessageAction? = nil) {
        message = text
        messageAction = action
    }
    var problem: String?
    /// Why the open note's last save by itself didn't work (lane S2 step 2), for the editor's status;
    /// nil once a save works.
    var noteSaveProblem: String?
    var syncProblem: String? {
        get { pulse.syncProblem }
        set { pulse.syncProblem = newValue }
    }
    /// iCloud sync's latest word, for the sidebar: syncing, the time of the last sync, or why it failed.
    var syncStatus: String? {
        get { pulse.syncStatus }
        set { pulse.syncStatus = newValue }
    }
    /// Bumped after every change (in any window), so views that read the study redraw.
    /// Ink on the words, and writing on the page, changed (StudyPulse; lane N1).
    /// The sermon scroll's own writing changed (`scrollWritten`).
    var scrollRevision = 0
    @ObservationIgnored var scrollWritingWaiting = false
    /// How much of `writingRevision` was strokes alone (`pageChanged(strokesOnly:)`), which change no words.
    @ObservationIgnored private var strokeWrites = 0
    private var wordsRevision: Int { writingRevision - strokeWrites }
    /// How much of `writingRevision` touched only margin sections and rooms (`pageChanged(pageOnly:)`). The leaves and sermon marks on a page read the whole study's writing, and none of
    /// that moved: worked out again for each stroke, they froze the app 0.4 s a stroke, even for a stroke
    /// on a book with the Bible kept behind its tab ("letter shows up like 3 seconds" later, 2026-11-05).
    @ObservationIgnored var pageOnlyWrites = 0
    var leavesRevision: Int { writingRevision - pageOnlyWrites }
    var inkRevision: Int {
        get { pulse.inkRevision }
        set { pulse.inkRevision = newValue }
    }
    var writingRevision: Int {
        get { pulse.writingRevision }
        set { pulse.writingRevision = newValue }
    }

    var revision: Int {
        get { pulse.revision }
        set { pulse.revision = newValue }
    }
    /// System text size is transient, supplied by RootView; A A remains the device's base size.
    var scriptureTypeMetrics = ScriptureType.Metrics.standard
    var scriptureFontSize: Double { ScriptureType.size(fontSize, metrics: scriptureTypeMetrics) }

    var fontSize: Double = UserDefaults.standard.object(forKey: "fontSize") as? Double ?? 20 {
        didSet { if Self.keepsViewSettings { UserDefaults.standard.set(fontSize, forKey: "fontSize") } }
    }

    /// What the reader shows besides the verses, as the web app's toolbar buttons do: the Greek or
    /// Hebrew under each verse (off at first) and its rows, NASB's translators' notes and italics,
    /// and its section headings (both on at first). Kept in `defaults`.
    struct ReaderOptions: Codable, Equatable {
        /// Greek and Hebrew: off, under each verse in their order, or under each English word
        /// (Interlinear.swift).
        var interlinearMode = InterlinearMode.off
        /// What original order's chips show under each word.
        var rows = InterlinearRows()
        /// What English order shows under each English word.
        var reverseRows = ReverseRows()
        var notes = true
        var headings = true
        /// Another translation (or "LXX") read under each verse; empty for none. "NASB95" when the page
        /// is another Bible (BibleSwitcher.swift).
        var parallel = ""
        /// The Bible on the page: a translation's ID (BibleSwitcher.swift), empty for NASB95.
        var bible = ""
        var key: String {
            "\(interlinearMode.rawValue.prefix(1))\(rows.key)\(interlinearMode == .english ? reverseRows.key : "")\(notes ? "n" : "-")\(headings ? "h" : "-")\(parallel)|\(bible)"
        }

        /// The Greek and Hebrew shown at all: turning it on gives original order (as before English
        /// order), or keeps the order chosen.
        var interlinear: Bool {
            get { interlinearMode != .off }
            set { interlinearMode = newValue ? (interlinearMode == .off ? .original : interlinearMode) : .off }
        }

        private enum CodingKeys: String, CodingKey {
            case interlinear, interlinearMode, rows, reverseRows, notes, headings, parallel, bible
        }

        init() {}
        /// Options saved by an older version lack the newer fields; they keep their defaults. Before
        /// English order, `interlinear` was a switch: on is original order.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let on = try c.decodeIfPresent(Bool.self, forKey: .interlinear) ?? false
            interlinearMode = (try? c.decodeIfPresent(InterlinearMode.self, forKey: .interlinearMode)) ?? (on ? .original : .off)
            rows = try c.decodeIfPresent(InterlinearRows.self, forKey: .rows) ?? InterlinearRows()
            reverseRows = (try? c.decodeIfPresent(ReverseRows.self, forKey: .reverseRows)) ?? ReverseRows()
            notes = try c.decodeIfPresent(Bool.self, forKey: .notes) ?? true
            headings = try c.decodeIfPresent(Bool.self, forKey: .headings) ?? true
            parallel = try c.decodeIfPresent(String.self, forKey: .parallel) ?? ""
            bible = try c.decodeIfPresent(String.self, forKey: .bible) ?? ""
        }

        /// `interlinear` is written too, so an older build reading these options keeps the Greek on.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(interlinear, forKey: .interlinear)
            try c.encode(interlinearMode, forKey: .interlinearMode)
            try c.encode(rows, forKey: .rows)
            try c.encode(reverseRows, forKey: .reverseRows)
            try c.encode(notes, forKey: .notes)
            try c.encode(headings, forKey: .headings)
            try c.encode(parallel, forKey: .parallel)
            try c.encode(bible, forKey: .bible)
        }
    }
    var readerOptions = ReaderOptions() {
        didSet {
            // Saved with the first Bible tab's Bible, never another tab's (which its tab keeps, BookSession's
            // saveTabs): a launch that doesn't restore tabs opens on the first tab's own Bible.
            var saved = readerOptions
            if frontBibleTab != nil { saved.bible = firstBible == Self.studyBible ? "" : firstBible }
            if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: "readerOptions") }
            // However the page's Bible changed (the Bible menu, Next Bible, an arrangement, Claude),
            // the Bible tab in front holds it now (decision 116).
            if oldValue.bible != readerOptions.bible {
                // Words chosen in one Bible's wording mean nothing in another's: the same verses, whole
                // (Codex's branch review, 2026-10-18: a Highlight after a tab change hit other words).
                if let s = selection, s.startOffset != nil || s.endOffset != nil { selection = Selection(start: s.start, end: s.end) }
                bibleChangedInFront(to: readerOptions.bible.isEmpty ? Self.studyBible : readerOptions.bible)
            }
        }
    }
    /// Verses showing their Greek or Hebrew underneath while the interlinear is off, by chapter
    /// ("Romans 7"): a two-finger click on selected verses, Greek Under (Interlinear.swift). This
    /// device's view only, for this run.
    var greekUnder: [String: Set<Int>] = [:]
    /// Reader options (the toolbar's Aa) open: a panel from the page's running head, which is on
    /// screen even when the button has gone into the toolbar's overflow menu (iPad, narrow windows).
    var readerOptionsOpen = false
    /// Non-destructive inductive study lenses active on the current device (Model/InductiveLenses.swift).
    /// Stored only in `defaults`, never written as `Mark` rows in the study.
    var activeLenses: InductiveLens = [] {
        didSet {
            defaults.set(activeLenses.rawValue, forKey: InductiveLenses.storageKey)
            if !activeLenses.contains(.repeatedWords) { focusedLensLemma = nil }
            resolvedLensOverlay = nil
            pendingLensKey = nil
            lensWorkTask?.cancel()
            lensWorkTask = nil
        }
    }
    /// Optional Strong's stem solo-highlighted when the Repeated Words lens is active (cleared when chapter changes).
    var focusedLensLemma: String? = nil {
        didSet {
            resolvedLensOverlay = nil
            pendingLensKey = nil
            lensWorkTask?.cancel()
            lensWorkTask = nil
        }
    }
    /// Latest worker-computed lens overlay (observed so SwiftUI redraws once background SQLite lookup completes).
    var resolvedLensOverlay: (key: String, overlay: ChapterLensOverlay)? = nil
    @ObservationIgnored private var lensWorkTask: Task<Void, Never>? = nil
    @ObservationIgnored private var pendingLensKey: String? = nil

    func toggleLens(_ kind: InductiveLens.Kind) {
        if activeLenses.contains(kind.option) {
            activeLenses.remove(kind.option)
        } else {
            activeLenses.insert(kind.option)
        }
    }

    func focusLensLemma(_ key: String?) {
        focusedLensLemma = (focusedLensLemma == key) ? nil : key
    }

    func clearLenses() {
        activeLenses = []
        focusedLensLemma = nil
    }

    func lensOverlay(for chapter: Library.Chapter, isStudyBible: Bool = true) -> ChapterLensOverlay? {
        guard !activeLenses.isEmpty else { return nil }
        let cacheKey = "\(chapter.book)|\(chapter.chapter)|\(chapter.sha256.prefix(12))|\(isStudyBible ? 1 : 0)|\(activeLenses.rawValue)|\(focusedLensLemma ?? "")"
        if let resolved = resolvedLensOverlay, resolved.key == cacheKey {
            return resolved.overlay
        }
        // Pure-text lenses (`conjunctions`, `otQuotes`) compute in <0.2ms with zero SQLite access.
        if !InductiveLenses.needsDatabase(activeLenses) {
            let overlay = InductiveLenses.compute(
                chapter: chapter,
                lenses: activeLenses,
                focusedLemma: focusedLensLemma,
                isStudyBible: isStudyBible,
                reference: reference,
                syntax: syntax
            )
            return overlay
        }
        // SQLite-backed lenses (`repeatedWords`, `speakers`) run strictly off the main actor.
        if pendingLensKey != cacheKey {
            pendingLensKey = cacheKey
            lensWorkTask?.cancel()
            let lenses = activeLenses
            let focus = focusedLensLemma
            let ref = reference
            let syn = syntax
            lensWorkTask = Task.detached(priority: .userInitiated) { [weak self] in
                let computed = InductiveLenses.compute(
                    chapter: chapter,
                    lenses: lenses,
                    focusedLemma: focus,
                    isStudyBible: isStudyBible,
                    reference: ref,
                    syntax: syn
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.pendingLensKey == cacheKey else { return }
                    self.pendingLensKey = nil
                    self.resolvedLensOverlay = (cacheKey, computed)
                }
            }
        }
        // While the worker computes DB lenses, immediately render any pure-text lenses already active.
        let instantLenses = activeLenses.subtracting([.repeatedWords, .speakers])
        guard !instantLenses.isEmpty else { return nil }
        return InductiveLenses.compute(
            chapter: chapter,
            lenses: instantLenses,
            focusedLemma: nil,
            isStudyBible: isStudyBible,
            reference: reference,
            syntax: syntax
        )
    }
    /// The translators' note open beside the text.
    struct OpenNote: Identifiable, Equatable {
        var note: NasbNote
        var reference: String
        var id: String { reference + note.letter }
    }
    var openNote: OpenNote?
    /// The launch's first frame comes first: until it's handed over, what the first window doesn't
    /// need waits (LaunchHold.swift). Only the app's own model ever holds.
    @ObservationIgnored var launchHeld = false
    @ObservationIgnored var launchFolder: URL?
    @ObservationIgnored var launchWaiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var launchFollowUp: Task<Void, Never>?
    // MARK: w1-launch-sermon
    /// No drawing box before the first frame: what waits for its turn (LaunchBox.swift).
    @ObservationIgnored let launchBox = LaunchBoxState()
    /// What the last launch read in notes' handwriting, standing in for it in `noteMentions` until
    /// `settleMentionWords` has checked it; nil from then on, and always in other windows.
    @ObservationIgnored var mentionWords: MentionWords?
    /// Bumped if the check found notes naming other verses than the kept words said.
    var mentionWordsSettled = 0
    @ObservationIgnored private var mentionWordsWritten: (signature: [Int], count: Int)?
    /// The prayer revision this device's open-request counts were last written for (`syncPeopleLink`).
    @ObservationIgnored var peopleCountsRevision: Int?
    /// The chapter as laid out last, so selecting words doesn't draw every word block again.
    @ObservationIgnored private var laidOut: (key: String, layout: ChapterLayout)?
    /// What the chapter's text was last made of, and when (TextInputs).
    @ObservationIgnored private var textInputsCache: (stamp: String, inputs: TextInputs)?
    /// The chosen Bible's chapter last read for the page (BibleSwitcher.swift).
    @ObservationIgnored var otherBibleKept: (key: String, chapter: OpenLibrary.BibleChapter?)?
    /// The chapter's Greek or Hebrew words and NASB95's links to them, read last (Interlinear.swift).
    @ObservationIgnored var originalsKept: (key: String, value: ChapterOriginals?)?
    /// What the word card says of words looked at lately (WordCardFacts; lane content-wordcard).
    @ObservationIgnored var wordFactsKept: [String: WordCardFacts] = [:]

    /// Where an unsaved note is kept while it's typed, and whether changes refresh the archive
    /// Claude reads (tests turn both away from the real ones).
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let keepsArchive: Bool
    /// Cross-references, Hebrew and Greek, people and places (ReferenceData.swift), read only.
    @ObservationIgnored let reference: ReferenceData
    /// The word, person, place or event studied: a tab (`studying`), the iPhone's sheet. The last one
    /// opened as a tab keeps what its tab's id can't (the clipping it came from).
    /// A word study belongs to this window; the host chooses panel or compact sheet.
    var wordStudyPopup: WordStudyPopupState?
    /// The visible app's room beside the drawing box (DrawingBeside sets it; nil: the whole root), where
    /// the word study popup goes. A model value, not a preference read at the root: the root's
    /// `overlayPreferenceValue` made SwiftUI gather it through the whole window at every update, a
    /// fifth of Today's open in its samples (lane speed-audit-9).
    var wordStudyAppRoom: CGRect?
    var studySheet: ReferenceData.Item?
    var studiedLast: ReferenceData.Item?
    /// Page tabs' names read from the reference files, by tab id (TabPagesModel.swift).
    @ObservationIgnored var pageTitles: [String: String] = [:]
    /// Each page tab's own stack (a page opened from a page, with Back), by tab id (TabPageViews.swift).
    var pagePaths: [String: NavigationPath] = [:]
    /// Ordered steps mirroring `pagePaths` for macOS `PageTabStack` (avoids nested NavigationStack inside TilesView).
    var pageStacks: [String: [AnyHashable]] = [:]
    /// A reused look-up tab's look-ups before it, by its id, for its Back (lane TABS, W1-25); this run's.
    var lookUpBack: [String: [String]] = [:]
    /// Look-up tabs he kept as their own (Keep This Tab), never turned into another; kept with the tabs.
    var keptLookUps: Set<String> = []
    // MARK: Lane w1-navigation: one tab per place (App/PlaceTabs.swift)
    /// Place tabs the sidebar opened and nobody kept: the next sidebar place in that tile takes the
    /// spot of one (Undo Close Tab brings it back). Kept with the tabs; empty until the sidebar opens one.
    var passingPlaces: Set<String> = []
    /// When each passing tab opened, this run: a study change in its first moments doesn't keep it.
    @ObservationIgnored var passingSince: [String: Date] = [:]
    /// The kept search when a passing Search tab opened: a search run since keeps the tab.
    @ObservationIgnored var passingSearch: SearchState?
    /// Above 0 while the study changes for him rather than by him (Claude's ops, notes shared in, a
    /// sermon's live listening): those changes keep no passing tab (`notByHim`).
    @ObservationIgnored var changesNotHis = 0
    // MARK: end lane w1-navigation
    /// The verse a word study was opened from, and the word's place in it, so the study can say
    /// how it's rendered and used there (WordStudyViews.swift). Nil: the selected verses, if it's in them.
    var studyingAt: WordAt?
    /// The selected verses' Greek or Hebrew words, open to choose one from (SelectionBar's popover).
    var pickingOriginal = false
    /// The selected verses' clause outline, open beside the selection bar (Syntax.swift, SyntaxViews.swift).
    var outliningClauses = false
    // w1-studies: a study step's clause outline on the iPhone, opened by the Bible tab's selection bar
    // once it shows (for these verses only), instead of after a guessed delay.
    var pendingClauseOutline: Selection?
    // end w1-studies
    /// Clauses, roles and referents of the Greek and Hebrew (Syntax.swift), read only.
    @ObservationIgnored let syntax: SyntaxData
    /// A section of the notes pane to scroll to (VerseStudyStrip's ids, "study-variants"…), as the
    /// study strip's chips do from inside it; NotesPane clears it once there. Asking for one brings
    /// Notes to the front wherever its tab is (decision 118; Codex: Cross references from the
    /// selection bar never showed the notes on a wide screen once they were a tab).
    var notesJump: String? {
        didSet { if notesJump != nil, !tiles.fronts.contains(Tiles.Tab.study) { revealStudyColumn() } }
    }
    /// Your Obsidian vault's sermons, study notes and books (VaultData.swift), read only.
    @ObservationIgnored let vault: VaultData
    /// The open library's commentaries and translations (OpenLibrary.swift), read only.
    @ObservationIgnored let openLibrary: OpenLibrary
    /// Spurgeon's sermons and expositions (Sermons.swift), read only.
    @ObservationIgnored let sermons: Sermons
    /// The classic books (Books.swift): Calvin, Hodge, Owen, Edersheim, the Fathers…, read only.
    @ObservationIgnored let classicBooks: Books
    /// What the library is about (Subjects.swift, subjects.sqlite3): areas, subjects, and the
    /// books, sermons and documents on each, read only.
    @ObservationIgnored let subjects: Subjects
    /// The Library's cover images (CoverImages.swift, coverimages.sqlite3), read only.
    @ObservationIgnored let coverImages = CoverImages()
    /// Every book to read in the reader (Reading.swift): classic books, your vault's, commentaries.
    @ObservationIgnored let shelf: ReadingShelf

    // MARK: Books open (BookSession.swift)

    /// Books open in the reader's tabs (their sessions); where each tab is, and which are in front,
    /// is `tiles` (`tab`, the book in the active tile's front: App/TilesModel.swift).
    var openBooks: [BookSession] = []
    /// The window's tiles (Model/Tiles.swift, decision 118): which tile holds which tab, each one's
    /// front, the active tile. A view setting per window slot (`saveTabs`).
    @ObservationIgnored var prayerSurfaceAfterSave: Task<Void, Never>?
    /// The tiles before the iPad's turn upright moved the column's, and which way up they were
    /// (columnFollowsTurn); kept with the tabs, so the turn back finds them after a relaunch.
    @ObservationIgnored var tilesBeforeTurn: (tiles: Tiles, upright: Bool)?
    /// A tile added before the window had its size (a note recovered at launch): fit it when it does.
    @ObservationIgnored var tilesAwaitRoom = false
    var tiles = AppModel.startingTiles() {
        // A tile made (a commentary turned on, Notes opened, a tab moved to an edge) takes room so
        // every tile keeps its least where the window has room for them all: halving the tile it
        // was put beside folded the tiles together, and the new one hid behind the Bible's tab
        // (the button crawl's CRAWL-READER-7 and the walk's TILES-7, 2026-10-20).
        // Only a tile added beside the ones there (their ids all kept): a layout applied, Arrange or
        // a window restored replaces them and keeps its own proportions (Codex, tiles-fit round 1).
        didSet {
            if oldValue.contains(TabPage.search.id), !tiles.contains(TabPage.search.id) { forgetSearchReturns() }
            keepLiveBoxTab(from: oldValue)  // lane leaf-tabs: a page being written always has its tab
            guard !placingTiles, tiles.tiles.count > oldValue.tiles.count,
                  Set(oldValue.tiles.map(\.id)).isSubset(of: Set(tiles.tiles.map(\.id))) else { return }
            guard tilesRoom.width > 0, tilesRoom.height > 0 else { tilesAwaitRoom = true; return }
            tiles.fit(in: tilesRoom)
        }
    }
    /// The room the tiles were last given (TilesView), for a new tile's share.
    @ObservationIgnored var tilesRoom: CGSize = .zero
    /// A layout or a saved window being put back: its tiles keep their own proportions, never fitted
    /// (Codex, tiles-fit round 2: reapplying a layout after closing a tile changed its shares).
    @ObservationIgnored var placingTiles = false
    /// Tabs closed in this window, newest last (Undo Close Tab), at most ten, each with where it
    /// stood (lane tabs-fixes: put back in its tile at its place, `Tiles.putBack`).
    var closedTabs: [ClosedTab] = []
    /// Works that came to this window from another (a drag out, Open in New Window): each one's
    /// window token, kept as closed when the work is closed here so a relaunch doesn't bring it back
    /// (lane tabs-fixes; `openArrived`, `keepClosedArrival`).
    @ObservationIgnored var arrivedTokens: [String: String] = [:]
    /// Bible tabs after the first (LibraryTab.swift, decision 116): each one Bible by itself ("NIV",
    /// "NASB95"), in the strip's order. They read the same passage as the first; the page's Bible
    /// (`readerOptions.bible`) is the one whose tab is in front.
    var bibleTabs: [String] = []
    /// Which of `bibleTabs` is the Bible tab in front (nil: the first Bible tab). Kept while a book
    /// or the Library is in front, so the Bible beside a book and the way back are that tab's.
    var frontBibleTab: String?
    /// The first Bible tab's own Bible while another Bible tab is in front (AppModel.studyBible for NASB95).
    var firstBible = AppModel.studyBible
    /// Where a work picked in the Library opens: in the reader (the Library tab turns into it), or
    /// beside the Bible (from the column's A Book…, Every work's ⋯ and ⌥⌘O).
    var libraryPlacement: BookPlacement = .reader
    /// The pages pushed inside the Library tab (a confession, the hymns, a dictionary…): the
    /// library's own pages (OpenLibrary.Page, ReferenceData.Item) and LibraryRoute's.
    var libraryPath = NavigationPath()
    /// The Mac's Library tab keeps its pushed pages itself (lane speed-audit-4): SwiftUI's navigation
    /// stack cost half of the tab's open (its toolbar's preference walk through the whole page). The
    /// iPad and the iPhone keep `libraryPath` and the stack. Each entry is one of the pages the tab's
    /// destinations knew: OpenLibrary.Page, ReferenceData.Item, WordPlace, OutlinePlace, LibraryRoute.
    var libraryStack: [AnyHashable] = []
    /// What's chosen on the Library page, kept while the window is open.
    var libraryFilter = Catalog.Filter()
    /// Search's "Search the Library for …" (lane search): the Library page turns Inside the books on
    /// for `libraryFilter`'s words, then clears this.
    var libraryInsideAsked = false
    /// Every work, made when the Library first shows (Catalog.swift).
    @ObservationIgnored var catalogCache: [Catalog.Work]?
    @ObservationIgnored var catalogFacetsMemo: (revision: Int, authors: [(name: String, count: Int)], areas: [String: Int], subjects: [String: Int], sermons: [Catalog.SermonSource])?
    /// A book's copies that stand for another (Catalog.aliasMap), made when first asked.
    @ObservationIgnored var aliasCache: [String: String]?
    /// The same map worked out once by the launch's worker or by the first to ask (`warmAliases`).
    @ObservationIgnored let aliasWarm = WarmedOnce<[String: String]>()
    /// Two commentaries the iPhone was asked to compare (CommentaryCompareSheet, lane BOOK).
    var phoneCompare: CommentaryPair?
    /// The iPad's (and the Mac's ⇧⌘\) overview of the open tabs.
    var showingTabOverview = false
    /// The iPhone's holistic Tabs bottom-bar destination (lane iphone-tabs-dock): kept separate from
    /// `showingTabOverview` so Mac/iPad tab overview sheets and tile state are untouched.
    var showingPhoneTabs = false
    /// The iPhone's custom drag-and-drop reading tab order (`[ReaderTab.id]`), stored per device
    /// in `defaults` so the author can arrange Bibles, commentaries, books, and sermons in any order
    /// without mutating Mac/iPad tile layouts (lane iphone-tabs-reorder).
    var phoneTabOrder: [String] = []
    /// Bumped by the tab row's sidebar button on the iPad, where the bar that held the system's
    /// button is hidden while a book or the Library is in front (RootView turns the sidebar).
    var sidebarToggles = 0
    /// A sidebar row went somewhere (RailRow): on the iPad, where the sidebar lies over the tiles, it goes.
    var sidebarAway = 0
    /// Books in the column beside the Bible (`besideColumns`' "book:…" entries), by resource.
    var besideBooks: [String: BookSession] = [:]
    /// Whose selection the selection bar, H and the Edit menu act on: a book's, or the Bible's (nil).
    var surface: BookSession?
    /// The iPhone's Bible below the book showing in the reader, following it when it's linked. A book
    /// has the whole page unless The Bible Below the Book was chosen: the key is written only by that
    /// choice, so a kept value is his (lane BOOK, W1-06).
    var bibleBeside: Bool = UserDefaults.standard.object(forKey: "bibleBeside") as? Bool ?? false {
        didSet { if Self.keepsViewSettings { UserDefaults.standard.set(bibleBeside, forKey: "bibleBeside") } }
    }
    /// A debug copy on a scratch store (`WOL_STORE_DIR`) shares the installed app's preferences, so
    /// it keeps no tabs or book settings there: on 2026-10-06 a test run's tabs, left in them,
    /// opened in the author's app at its next launch, which kept its place in a book he never read.
    static var keepsViewSettings: Bool { Store.startup.keepsViewSettings }
    /// Where settings that are written as they change go: the app's preferences, or for a debug
    /// copy on a scratch store (`keepsViewSettings` false) a suite of debug copies' own, so a test
    /// run's text size, columns or tabs never reach the author's app (2026-10-06: `fontSize` and the
    /// column beside the text still wrote his). The windows' `@AppStorage` settings use it too
    /// (WordsOfLifeApp's `defaultAppStorage`), and so does the app model's `defaults`.
    static let viewDefaults: UserDefaults = keepsViewSettings ? .standard
        : UserDefaults(suiteName: AppIdentity.debugScratchDefaults) ?? .standard
    /// A verse for the Bible to bring near the top without selecting it (following a book).
    var bibleScrollVerse: Int?
    var bibleScrollToken = 0
    /// Read aloud's following (lane read-aloud): the verses of this window's Bible page on screen, and
    /// its front book page's paragraphs, as the readers last measured them; nil after following's own scroll.
    @ObservationIgnored var spokenBibleScreen: (book: String, chapter: Int, verses: ClosedRange<Int>)?
    @ObservationIgnored var spokenPageScreen: (page: Reading.PageID, paragraphs: ClosedRange<Int>)?
    /// While one text moves another, the other doesn't move it back: who moved last, and until when.
    @ObservationIgnored var followLock: (from: String, until: Date)?
    /// Books' own text size (prose reads smaller than verses).
    var bookFontSize: Double = UserDefaults.standard.object(forKey: "bookFontSize") as? Double ?? 18 {
        didSet { if Self.keepsViewSettings { UserDefaults.standard.set(bookFontSize, forKey: "bookFontSize") } }
    }
    @ObservationIgnored var placeTask: Task<Void, Never>?
    /// The work `placeTask` will save the place of.
    @ObservationIgnored var placeTaskBook: Reading.BookID?
    /// When this window's model was made: the texts settling on screen at launch move nothing
    /// linked (the Bible and a book reopened each keep their place until you read on).
    @ObservationIgnored var launchedAt = Date()
    /// Each open book's laid-out page, made again when the key changes.
    @ObservationIgnored var bookLayouts: [UUID: (key: String, layout: ChapterLayout)] = [:]
    /// Search by meaning over the notes and the Bible (Meaning.swift).
    @ObservationIgnored let meaning: Meaning
    /// The vault document and the vault browser: tabs (`vaultOpening`, `browsingVault`), the iPhone's sheets.
    var vaultSheet: VaultData.Opening?
    var vaultBrowserSheet = false
    /// A Library page opened as a look-up (a topic, an article, a confession, the Topic Guide…): a
    /// tab (`libraryOpening`), the iPhone's sheet.
    var librarySheet: OpenLibrary.Page?
    /// A scanned book open at a page, or their list (FacsimileViews.swift; decision 69): a tab on the
    /// Mac and the iPad (`facsimileOpening`), this cover for their list and on the iPhone.
    var facsimileSheet: FacsimileTarget?
    /// The World English Bible's player under the chapter (AudioViews.swift; decision 69). Turning
    /// it off (its ✕, Listen, Close the Player) pauses the chapter: Close stops the audio (lane
    /// System doorways, W1-21).
    var listening = false {
        didSet { if oldValue, !listening { ListeningHooks.closed() } }
    }
    /// Unsaved Voice-to-Verse dictation draft (Wave 5, Decision 213), kept on the window model so
    /// switching tabs in TilesView never discards an unconfirmed capture.
    let voiceCapture = VoiceCaptureRecorder()
    /// The column beside the text, open or put away, remembered like the web app's: the iPhone's
    /// (below the text). On the Mac and the iPad its things are tabs in the tiles (lane Every tab,
    /// E3; `besideOpen`, App/ColumnTabs.swift), and this is what the column was before them, read
    /// once to bring it over.
    var columnOpen: Bool = UserDefaults.standard.bool(forKey: "besideOpen") {
        didSet {
            if Self.keepsViewSettings, slot == 0 { UserDefaults.standard.set(columnOpen, forKey: "besideOpen") }
            if !columnOpen, !Self.columnsAreTabs, let word = wordBeside { wordBeside = nil; word.controls.close() }
        }
    }
    /// The column's things open as tabs that don't follow the Bible (their ids), this window's.
    var unlinkedColumns: Set<String> = []
    /// The tiles' room is upright (TilesView): on the iPad a commentary's tab opens below the Bible.
    @ObservationIgnored var tilesUpright = false
    /// The window shows one tile at a time (compact), as TilesView last drew it.
    @ObservationIgnored var tilesSingle = false
    /// A word tapped while the column beside the text shows: it and its Greek sentence at the
    /// column's top (WordBesidePanel, decision 108) instead of a card over the text.
    var wordBeside: WordBeside?
    /// Tapped words go to the column beside the text while it shows (else a card, as with it put
    /// away). This device's choice.
    var wordsBeside: Bool = UserDefaults.standard.object(forKey: "wordsBeside") as? Bool ?? true {
        didSet { if Self.keepsViewSettings { UserDefaults.standard.set(wordsBeside, forKey: "wordsBeside") } }
    }
    /// The commentary template Every source orders by (lane Commentary templates; CommentaryOrder):
    /// this device's choice, as the Order is; `commentaryTemplateShowing` falls back when it's gone.
    var commentaryTemplate: String = AppModel.viewDefaults.string(forKey: "everyWorkTemplate") ?? CommentaryOrder.mine {
        didSet { AppModel.viewDefaults.set(commentaryTemplate, forKey: "everyWorkTemplate") }
    }
    /// The tabs beside the text (Model/BesideTabs.swift): everything open there, the one or two
    /// showing, each one's link to the Bible. The iPhone's column; on the Mac and the iPad what was
    /// there when it was last put away (⌥⌘C brings it back as tabs), `besideTabs` being the tiles'.
    var columnTabs: BesideTabs = AppModel.restoredBesideTabs() {
        didSet { if columnTabs != oldValue { saveBesideTabs() } }
    }
    /// The commentary's tile's size while ⌥⌘C has it put away (ColumnTabs' `besideOpen`; lane
    /// old-findings): this window's own, kept beside its saved tiles (`saveTabs`), never in them.
    @ObservationIgnored var columnRoom: Tiles.KeptRoom?
    /// The tabs showing (one, or two side by side), as the column's callers have always set them:
    /// setting it shows exactly those, opening any not open yet, and keeps the other tabs open.
    var besideColumns: [String] {
        get { besideTabs.shown }
        set { besideTabs.show(newValue, linked: defaultLink) }
    }
    /// One tab below the text whatever the room (the stock arrangement "The Bible and One Below").
    var besideBelow: Bool = UserDefaults.standard.bool(forKey: AppModel.BesideKeys.below) {
        didSet { if Self.keepsViewSettings, slot == 0 { UserDefaults.standard.set(besideBelow, forKey: AppModel.BesideKeys.below) } }
    }
    /// The verse being read, for the column to follow: the selection while it's on screen, else the
    /// first verse at the top of the text (the reader sets it while the column is open).
    var readingVerse: Int?

    /// Opens the column with this commentary first (from the Commentary section): its tab, shown
    /// where the column's first was, the other tabs kept.
    func showBeside(_ source: String) {
        closeWordStudyPopup()
        besideColumns = Array(([source] + besideColumns.filter { $0 != source }).prefix(besideColumns.count > 1 ? 2 : 1))
        besideOpen = true
        if let start = selection?.start { readingVerse = start }
    }

    /// The verses a note in the column starts on (not notes on the chapter as a whole), for marks
    /// on their numbers in the reader. Worked out once per columns and chapter: the reader asked at
    /// every redraw (lane speed-audit).
    @ObservationIgnored private var besideCoveredMemo: (key: String, verses: Set<Int>)?
    func besideCovered() -> Set<Int> {
        guard besideOpen else { return [] }
        let book = location.book, number = location.chapter
        let key = "\(besideColumns.joined(separator: ","))|\(book)|\(number)"
        if let memo = besideCoveredMemo, memo.key == key { return memo.verses }
        var verses = Set<Int>()
        for id in besideColumns where !OutlineColumn.isPersonal(id) {
            let column = columnCommentary(id, book: book, chapter: number)
            for e in column?.entries ?? [] where !e.whole && !(e.verse <= 1 && e.last >= 999) { verses.insert(e.verse) }
        }
        besideCoveredMemo = (key, verses)
        return verses
    }
    /// Bumped when the Library's catalog is built on its worker, so the views reading `catalog`
    /// redraw with it (LibraryTab.swift, lane speed-audit); `catalogWarming` while that worker runs.
    var catalogRevision = 0
    @ObservationIgnored var catalogWarming = false
    /// Add a Book…'s reading and check (lane own-books, App/OwnBooksModel.swift); nil when none.
    var ownBookAdding: OwnBookAdding?
    /// Files whose reading stopped (the app quit or was suspended mid-read): Reading stopped, Try Again.
    var ownBooksStopped: [URL] = []
    /// The Study menu's Add a Book…: the Library opens and shows the file picker.
    var addBookAsked = false
    /// Rename… on a book the person added: its uid while the sheet shows.
    var renamingOwnBook: String?
    @ObservationIgnored var ownBooksStamp: [String] = []
    /// When this run began: a waiting file older than this is a read an earlier run's quitting stopped.
    @ObservationIgnored let ownBooksSince = Date.now
    @ObservationIgnored var ownBooksIndexerStore: OwnBooksIndexer?

    /// A source for the column on a chapter: a vault collection ("vault-…"), Spurgeon's expositions
    /// or sermons, or one of the library's commentaries.
    func columnCommentary(_ id: String, book: String, chapter: Int) -> OpenLibrary.ChapterCommentary? {
        if id.hasPrefix("vault-") { return vault.chapterColumn(book: book, chapter: chapter, source: id) }
        if id.hasPrefix("spurgeon-") { return sermons.chapterColumn(book: book, chapter: chapter, source: id) }
        return openLibrary.chapterCommentary(book: book, chapter: chapter, source: id)
    }

    /// Every source the column can show on a chapter, in the menu's order.
    func allColumnSources(book: String, chapter: Int) -> [OpenLibrary.ColumnSource] {
        openLibrary.columnSources(book: book, chapter: chapter) + sermons.columnSources(book: book, chapter: chapter)
            + vault.columnSources(book: book, chapter: chapter)
    }

    /// What each commentary says on the verses, Spurgeon's expositions last (as the web app adds them).
    func commentaries(_ book: String, _ chapter: Int, _ start: Int, _ end: Int) -> [OpenLibrary.Commentary] {
        openLibrary.commentaries(book: book, chapter: chapter, start: start, end: end)
            + [sermons.commentary(book: book, chapter: chapter, start: start, end: end)].compactMap { $0 }
    }

    /// A passage the open library points to, in your NASB95.
    func passage(_ ref: OpenLibrary.Ref, most: Int) -> OpenLibrary.Passage {
        OpenLibrary.passage(ref, most: most) { library.verses($0, $1, $2, $3, $4) }
    }

    /// The selected verses' words, for ranking the topics and articles they name.
    func selectionWords(_ book: String, _ chapter: Int, _ start: Int, _ end: Int) -> Set<String> {
        OpenLibrary.words(in: library.verses(book, chapter, start, end, 60).map(\.text))
    }

    /// The words of the two verses each side of a selection (Everything's few lines pass over a
    /// comment's opening quote of its passage).
    func aroundWords(_ book: String, _ chapter: Int, _ start: Int, _ end: Int) -> Set<String> {
        selectionWords(book, chapter, max(1, start - 2), end + 2)
    }

    init(library: Library, context: ModelContext, syncProblem: String? = nil,
         defaults: UserDefaults = AppModel.viewDefaults, keepsArchive: Bool = true, reference: ReferenceData = ReferenceData(),
         vault: VaultData = VaultData(), openLibrary: OpenLibrary = OpenLibrary(), sermons: Sermons = Sermons(),
         classicBooks: Books = Books(), subjects: Subjects = Subjects(), syntax: SyntaxData = SyntaxData(),
         meaning: Meaning = Meaning(), pulse: StudyPulse? = nil, shelf: ReadingShelf? = nil, slot: Int = 0) {
        // The window's slot before its tabs are restored, so another window gets its own (Codex, 2026-10-18).
        self.slot = slot
        self.library = library
        self.context = context
        self.studyAccess = StudyContextAccess(context)
        let shared = pulse ?? StudyPulse(defaults: defaults)
        // Another window's model leaves the shared sync problem as it is.
        if pulse == nil { shared.syncProblem = syncProblem }
        self.pulse = shared
        self.defaults = defaults
        self.foldedLeaves = Set(defaults.stringArray(forKey: "foldedLeaves") ?? [])
        self.keepsArchive = keepsArchive
        self.reference = reference
        self.vault = vault
        self.openLibrary = openLibrary
        self.sermons = sermons
        self.classicBooks = classicBooks
        self.subjects = subjects
        self.syntax = syntax
        self.meaning = meaning
        self.shelf = shelf ?? ReadingShelf(classic: classicBooks, vault: vault, library: openLibrary, sermons: sermons)
        if Reading.Names.shared.shelf == nil || pulse == nil { Reading.Names.shared.shelf = self.shelf }
        readerOptions = defaults.data(forKey: "readerOptions").flatMap { try? JSONDecoder().decode(ReaderOptions.self, from: $0) } ?? ReaderOptions()
        activeLenses = InductiveLens(rawValue: defaults.integer(forKey: InductiveLenses.storageKey))
        phoneTabOrder = defaults.stringArray(forKey: PhoneTabsLayout.orderKey) ?? []
        // This device's place and reading (`location`, `recent`, `lastChapters`, Recent's spots):
        // through the defaults this model was given, `.standard` in the app (viewDefaults), a test's
        // own suite in a test, so another process's writes never move a test's answer (lane
        // gate-evidence; a source guard holds the four keys to it).
        recent = defaults.data(forKey: "recent").flatMap { try? JSONDecoder().decode([Location].self, from: $0) } ?? []
        lastChapters = (defaults.dictionary(forKey: "lastChapters") as? [String: Int]) ?? [:]
        recentSpots = Self.restoredRecentSpots(defaults)
        let saved = defaults.data(forKey: "location").flatMap { try? JSONDecoder().decode(Location.self, from: $0) }
        location = saved ?? Location(book: "Romans", chapter: 8)
        // Each timed for a launch's row (LaunchPhases.swift), in the order they always ran.
        LaunchPhases.span(.books) { refreshLibrary() }
        LaunchPhases.span(.tabs) { restoreTabs() }
        // The first window reopens on the sermon it was in (another window starts without one).
        if pulse == nil { restoreSermon() }

        if pulse == nil { watchPrayerReminders() }
        Self.liveModels.add(self)
    }

    private static let liveModels = NSHashTable<AppModel>.weakObjects()

    /// Flushes any throttled unsaved note drafts across every live window model (called on quit/background).
    static func flushAllUnsaved() {
        for model in liveModels.allObjects {
            model.flushUnsaved()
            model.writing.flushAll(model.actions)  // w1-writing: open manuscripts and sermon preparations
        }
        // w1-lesson: a group lesson's words typed and not saved yet (LessonPendingSaves).
        LessonPendingSaves.flushAllLive()
        // end w1-lesson
        BoardCardTyping.flushAllLive()  // lane board-text-boxes: a Study Board card being typed in
    }

    /// Another window's model: the same study, library and reference data and the same pulse,
    /// with a passage of its own (`place`, else where this one is) and its own unsaved-note slot.
    /// The app-wide work (sync events, drafts, backups, the archive Claude reads) stays with the
    /// first window's model.
    func anotherWindow(at place: Location? = nil, slot: Int) -> AppModel {
        let other = AppModel(library: library, context: context, defaults: defaults, keepsArchive: keepsArchive,
                             reference: reference, vault: vault, openLibrary: openLibrary, sermons: sermons,
                             classicBooks: classicBooks, subjects: subjects, syntax: syntax, meaning: meaning, pulse: pulse, shelf: shelf,
                             slot: slot)

        // Its own place, without saving it as the place the app opens at.
        other.openAt(place ?? location)
        other.recoverUnsavedNote()
        other.recoverEndCard()  // w1-launch-sermon: its slot's end card words not yet kept (SermonNotes.swift)
        other.recoverDrawing()  // its slot's unfinished ink (DrawingRecovery.swift)
        if continuity.keepsWork { other.startKeepingWork() }  // and in the synced study (UnfinishedWork.swift)
        if continuity.keepsPlaces { other.startKeepingPlaces() }
        return other
    }

    /// Opens a window's model at a place without it becoming the passage the app reopens at.
    private func openAt(_ place: Location) {
        guard place != location else { return }
        let saved = defaults.data(forKey: "location")
        location = place
        if let saved { defaults.set(saved, forKey: "location") }
    }

    func refreshLibrary() {
        books = library.books()
        shelf.bible = books.map { (name: $0.name, chapters: $0.chapters) }
        shelf.lastVerse = { [weak self] book, chapter in self?.library.lastVerse(book, chapter) }
        if !books.isEmpty, !books.contains(where: { $0.name == location.book }) {
            location = Location(book: books[0].name, chapter: 1)
        }
        loadChapter()
    }

    func loadChapter() { chapter = library.chapter(location.book, location.chapter) }

    private func remember(_ place: Location) {
        placeShown()  // counted once it stays (ReadingAcrossDevices.swift)
        recent = [place] + recent.filter { $0 != place }.prefix(9)
        guard writesViewKeys else { return }
        if let data = try? JSONEncoder().encode(recent) { defaults.set(data, forKey: "recent") }
        if lastChapters[place.book] != place.chapter {
            lastChapters[place.book] = place.chapter
            defaults.set(lastChapters, forKey: "lastChapters")
        }
    }

    /// Whether this model writes the device's view keys: the app's model when view settings are kept
    /// (never a scratch copy's, since 0.58.1), and always a model given a suite of its own (a test's).
    var writesViewKeys: Bool { defaults !== AppModel.viewDefaults || Self.keepsViewSettings }

    /// Opens the passage picker over the reader (from the Today page too).
    func pickPassage(fromKeyboard: Bool = false) {
        pickingFromKeyboard = fromKeyboard
        // Today, Prayer and Memory are tabs now: with the Bible on screen beside them, it opens there.
        guard bibleShown(), column == .content else {
            // The Bible's title, which the picker opens from, has to be on screen first: its tab
            // forward (opened when closed; a window of books alone after a relaunch never built it).
            if !bibleShown() { showBible() }
            column = .content
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.pickingPassage = true }
            return
        }
        pickingPassage = true
    }

    /// A passage chosen in the picker, in the reader.
    func open(_ ref: PassageRef) {
        showingToday = false
        pickingPassage = false
        show(ref)
    }

    /// The next or previous book, from its first chapter.
    func goBook(_ offset: Int) {
        guard let book, let index = books.firstIndex(of: book), books.indices.contains(index + offset) else { return }
        showingToday = false
        location = Location(book: books[index + offset].name, chapter: 1)
    }

    func bookmarks() -> [Bookmark] {
        _ = revision
        let stamp = self.stamp(of: ["Bookmark"]), clean = !actions.context.hasChanges
        if clean, let memo = bookmarksMemo, memo.stamp == stamp { return memo.items }
        let order = Dictionary(books.map { ($0.name, $0.order) }, uniquingKeysWith: { a, _ in a })
        let items = actions.fetch(Bookmark.self).sorted {
            (order[$0.book] ?? 99, $0.chapter, $0.start ?? 0) < (order[$1.book] ?? 99, $1.chapter, $1.start ?? 0)
        }
        if clean { bookmarksMemo = (stamp, items) }
        return items
    }
    @ObservationIgnored private var bookmarksMemo: (stamp: String, items: [Bookmark])?

    /// The bookmark button: the selected verses if any, else the chapter.
    func toggleBookmark() {
        guard historyReturnToNow() else { return }
        let kept = bookmarkPlace
        do {
            let added = try actions.toggleBookmark(book: location.book, chapter: location.chapter, start: selection?.start, end: selection?.end)
            // What it keeps, said (lane reader-phone, W1-64): the verses or the chapter.
            message = added == nil ? "Bookmark removed" : "Bookmarked \(kept)"
            changed()
        } catch { report(error) }
    }

    /// What Bookmark keeps now: the selected verses ("Romans 8:28–30") or the chapter ("Romans 8").
    var bookmarkPlace: String {
        let chapter = "\(location.book) \(location.chapter)"
        guard let s = selection else { return chapter }
        let first = min(s.start, s.end), last = max(s.start, s.end)
        return chapter + ":\(first)" + (last != first ? "–\(last)" : "")
    }

    /// A bookmark taken off (a setting, decision 111), by its uid: never by its place in a list that
    /// re-sorts as sync changes it. Says so only when there was one to take off.
    func removeBookmark(_ uid: String) {
        guard historyReturnToNow() else { return }
        guard let bookmark = actions.fetch(Bookmark.self, #Predicate { $0.uid == uid }).first else { return }
        do {
            try actions.remove(bookmark)
            message = "Bookmark removed"
            changed()
        } catch { report(error) }
    }

    var isBookmarked: Bool {
        bookmarks().contains { $0.book == location.book && $0.chapter == location.chapter && $0.start == selection?.start }
    }

    /// Read once per change of the study: the sidebar's foot asks for the count at every redraw (lane speed-audit).
    func trashed() -> [Note] {
        let stamp = self.stamp(of: ["Note"]), clean = !actions.context.hasChanges
        if clean, let memo = trashedMemo, memo.stamp == stamp { return memo.notes }
        ReaderWork.count("trashedRead")
        let found = actions.fetch(Note.self, #Predicate { $0.deletedAt != nil }).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        if clean { trashedMemo = (stamp, found) }
        return found
    }
    @ObservationIgnored private var trashedMemo: (stamp: String, notes: [Note])?
    /// Kept reads for Today, the prayer buttons and the drawing box (KeptReads.swift, lane speed-audit-3).
    @ObservationIgnored var questionsMemo: [String: (stamp: String, hard: String, items: [QuestionItem])] = [:]
    @ObservationIgnored var markVocabularyMemo: (stamp: String, words: [String])?
    @ObservationIgnored var prayerReadsCheckedStamp: String?
    @ObservationIgnored var prayerSuggestionMemo: (stamp: String, allowed: [String: Bool]) = ("", [:])
    @ObservationIgnored var prayerUIMemo: (stamp: String, data: PrayerUI.Data)?
    @ObservationIgnored var catalogReadingMemo: (stamp: String, state: Catalog.ReadingState)?
    @ObservationIgnored var readingPlacesMemo: (stamp: String, places: [ReadingPlace])?
    @ObservationIgnored var sidebarShowsMemo: (stamp: String, has: [SidebarPlan.Row: Bool])?
    @ObservationIgnored var recentElsewhereMemo: (stamp: String, most: Int, visits: [PassageVisit])?
    @ObservationIgnored var warmTask: Task<Void, Never>?

    func trash(_ uid: String, restore: Bool = false) {
        guard historyReturnToNow() else { return }
        let note: Note
        do {
            guard let resolved = try actions.resolvedNote(uid) else { problem = "That note isn't on this device"; return }
            note = resolved
        } catch { report(error); return }
        // The note the open drawing box writes into (the iPad's lists stand beside it, lane S1).
        if !restore, drawing != nil, editing?.noteUID == uid {
            problem = "Close the drawing box first (Done): it writes into this note"
            return
        }
        // Its unsaved words are saved first (W1-37's card menu): closing the editor below would drop
        // them and their recovery copy, and Restore would bring back only the last saved words.
        if !restore, editing?.noteUID == uid, editing?.isUnsaved == true, !autosaveNote(quietly: false, keepingTyped: false) { return }
        do {
            try actions.trash(note, restore: restore)
            if !restore, editing?.noteUID == uid { editing = nil }
            if !restore, writingInto == uid { writingInto = nil }
            if restore { message = "Note restored" }
            else { showMessage("Moved to Trash", action: MessageAction(title: "Undo", perform: { [weak self] in self?.trash(uid, restore: true) })) }
            changed()
        } catch { report(error) }
    }

    var book: Library.Book? { books.first { $0.name == location.book } }

    /// Bible order of the books, for sorting verse lists.
    var bookOrder: [String: Int] { Dictionary(books.map { ($0.name, $0.order) }, uniquingKeysWith: { a, _ in a }) }

    /// Live notes on any of these verses (a word's occurrences, the verses naming a person…).
    func notes(on places: [ReferenceData.Place]) -> [Note] {
        _ = revision
        let wanted = Set(places.map { "\($0.book)|\($0.chapter)|\($0.verse)" })
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        return actions.fetch(Note.self, #Predicate { $0.deletedAt == nil && $0.resource == studyBibleID }).filter { note in
            (note.start...max(note.start, note.end)).contains { wanted.contains("\(note.book)|\(note.chapter)|\($0)") }
        }.sorted { (bookOrder[$0.book] ?? 99, $0.chapter, $0.start) < (bookOrder[$1.book] ?? 99, $1.chapter, $1.start) }
    }

    /// The next or previous chapter, on into the next book (`neighbour`, Model/ChapterNote.swift).
    func go(_ offset: Int) {
        TimingLog.action("chapter.turn")
        if let place = neighbour(offset) { location = place }
    }

    func changed() {
        HistoryCache.of(context).clear()
        meaningAllCache = nil
        ReaderWork.count("studyChanges")
        revision += 1
        // Lane w1-navigation: a passing place tab he did something in is kept (App/PlaceTabs.swift).
        keepPassingPlaceActedIn()
        Task { @MainActor [weak self] in self?.refreshPrayerReminders() }
        todayRefreshTask?.cancel()
        todayRefreshTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            self?.loadTodaySummary()
        }
        // App saves are classified by their model identifiers. Tests/callers without the
        // lifecycle observer retain the conservative, explicit changed() contract.
        if !pulse.watchesLocalSaves { pulse.prayerRevision += 1; pulse.prayerAvailabilityRevision += 1 }
        if readsHandwriting { handwritingIndex?.catchUp(self) }
        moveLeavesInBackground()
        keepArchiveSoon()
        warmSoon()
    }

    /// Keeps the archive Claude reads current, a moment after the last change (the Mac's), and not
    /// while he's working: its snapshot holds the main actor (1.4–2 s on his study before lane
    /// speed-audit, since then a fraction of that), so it waits for a pause in his input, a minute
    /// at most, and never while a page is open for writing. Claude's own ops write it at once.
    func keepArchiveSoon() {
        #if os(macOS)
        guard keepsArchive else { return }
        // A write under way finishes (its reads start over at a save, and it may be the minute's cap's
        // write); another follows it for what came since (lane speed-audit-7: the reads are paced).
        if archiveWriting {
            archiveAgain = true
            if archiveWaitingSince == nil { archiveWaitingSince = ProcessInfo.processInfo.systemUptime }  // the cap counts from this change
            return
        }
        archiveTask?.cancel()
        // The wait is counted from the first change still unwritten, not from the last: a minute at
        // most whatever he keeps doing (the data-safety review).
        if archiveWaitingSince == nil { archiveWaitingSince = ProcessInfo.processInfo.systemUptime }
        archiveTask = Task { [weak self, context] in
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled, let self, !self.archiveMayWrite(waited: ProcessInfo.processInfo.systemUptime - (self.archiveWaitingSince ?? 0)) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, let self else { return }
            self.archiveWaitingSince = nil
            self.archiveWriting = true
            // Today's daily copy, when it isn't made yet, from this same snapshot (one pass of the study, not two).
            await NativeArchive.writeAsynchronously(context, alsoBackup: Backups.todaysCopy(), paced: true)
            self.archiveWriting = false
            if self.archiveAgain { self.archiveAgain = false; self.keepArchiveSoon() }
        }
        #endif
    }
    @ObservationIgnored private var archiveWaitingSince: TimeInterval?
    @ObservationIgnored private var archiveWriting = false
    @ObservationIgnored private var archiveAgain = false

    /// Whether the archive's snapshot may hold the main actor now: not with the drawing box or the
    /// sermon's page open, else after `archiveIdle` seconds without input, or a minute of waiting.
    func archiveMayWrite(waited: TimeInterval) -> Bool {
        guard !sermonScrollInFront else { return false }
        // A leaf's page can stay live in its tab all day (lane leaf-tabs), where the sheet closed in minutes:
        // the archive is written once he has left pen and keys alone a minute, never on the minute's cap, so
        // never under a stroke; `wol` and the MCP tools don't read a study an afternoon behind.
        if drawing?.leafTab != nil { return UserActivity.idle >= Self.archiveIdleBesideALeafTab }
        guard drawing == nil else { return false }
        return UserActivity.idle >= Self.archiveIdle || waited >= 60
    }
    static let archiveIdleBesideALeafTab: TimeInterval = 60
    /// A pause in his reading, after the quiet moment's warm-up (five seconds): at two seconds the
    /// snapshot (0.8–0.9 s on his study) landed on whatever he did next (lane speed-audit-5's tour).
    static let archiveIdle: TimeInterval = 8

    /// Quitting with a change still unwritten to the archive: written here and now (the Mac's
    /// `willTerminate`), so `wol` and the MCP tools never read a study a session behind.
    func writeArchiveOnQuitting() {
        #if os(macOS)
        guard keepsArchive, archiveTask != nil else { return }
        archiveTask?.cancel()
        archiveTask = nil
        archiveWaitingSince = nil
        NativeArchive.write(context)
        #endif
    }

    /// Ink on the words, or writing on the page, changed from the Bible's page (lane N1): what shows
    /// them is told (`inkRevision`, `writingRevision`, shared by every window), and the handwriting
    /// index and the Mac's archive for Claude catch up; the rest of the app, which neither is part
    /// of, isn't worked out again for every stroke (the global `changed()` was 86–133 ms a stroke in
    /// the simulator, 2026-10-17).
    /// `strokesOnly`: nothing but strokes changed, so no words did: what notes name stands (a stroke
    /// freezing the app while every note's handwriting was read again was 1.2–1.5 s on the simulator,
    /// 2026-11-03). `pageOnly`: only a margin section or a room changed, so a page's leaves stand.
    func pageChanged(ink: Bool, strokesOnly: Bool = false, pageOnly: Bool = false) {
        HistoryCache.of(context).clear()
        ReaderWork.count(ink ? "inkRevisions" : "writingRevisions")
        if pageOnly { pageOnlyWrites += 1 }
        if ink { inkRevision += 1 } else { writingRevision += 1; if strokesOnly { strokeWrites += 1 } }
        if readsHandwriting { handwritingIndex?.catchUp(self) }
        keepArchiveSoon()
        // A stroke on a printed page warms nothing a card or a list shows, and a pause between words is
        // when the warm-up ran: it read the study's writing again (lane bible-ink-speed).
        if !ink, !pageOnly { warmSoon() }
    }

    /// Writing kept from the sermon scroll. Only the scroll is told at once (`scrollRevision`): the
    /// reader behind it, or beside it, works its leaves out again when the scroll stops being in
    /// front (`settleScrollWriting`), not for every stroke. Ink on printed words tells the Bible at once.
    func scrollWritten(ink: Bool, leaf: Bool) {
        HistoryCache.of(context).clear()
        if ink { inkRevision += 1 } else { scrollRevision += 1 }
        if leaf { scrollWritingWaiting = true }
        // w1-ink: named in the timing log (TimingWork.followUps).
        TimingWork.span(.followUps) {
            if readsHandwriting { handwritingIndex?.catchUp(self) }
            keepArchiveSoon()
            warmSoon()
        }
        // end w1-ink
        if !sermonScrollInFront, drawing == nil { settleScrollWriting() }
    }
    func settleScrollWriting() {
        guard scrollWritingWaiting else { return }
        scrollWritingWaiting = false
        pageChanged(ink: false, strokesOnly: true)
    }

    /// Ink or writing kept from the Bible's page: saved now, `pageChanged` instead of `changed`.
    @discardableResult
    func savePage(ink: Bool, _ change: () throws -> Void) -> Bool {
        guard historyReturnToNow() else { return false }
        // Keep work already pending before this attempt's rollback boundary. If that save
        // fails, leave it pending; an invalid new stroke must not roll back an older edit.
        do {
            if let pageSaveWaiting { try pageSaveWaiting() } else { try actions.saveWaiting() }
        } catch { report(error); return false }
        do {
            try change()
            if context.hasChanges { try context.save() }
            pageChanged(ink: ink)
            return true
        } catch {
            context.rollback()
            ReaderWork.count("pageSavesRefused")
            ReaderWork.note("page save refused: \(error.localizedDescription)")
            pulse.ledger.localSaveFailure = error.localizedDescription
            if keepsArchive { pulse.ledger.write(in: Store.folder) }
            report(error)
            return false
        }
    }
    @ObservationIgnored private var todayRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var archiveTask: Task<Void, Never>?

    func loadPrayerPresentation(at date: Date) {
        do {
            let actions = maintenanceActions
            let settings = actions.prayerSettings()
            // First setup is deliberate. Until then, or while another editor has a
            // pending draft, Today and Prayer still show their read-only content.
            let preparesDay = settings.setupConfirmed && settings.firstDealConfirmed && !context.hasChanges
            if try pulse.prayerPresentation.load(actions, revision: pulse.prayerRevision, at: date, preparesDay: preparesDay) {
                changed()
                pulse.prayerPresentation.recordRevision(pulse.prayerRevision)
            }
            // The surface (the widget, Spotlight, the task tracker's counts) takes the screens' snapshot
            // at this revision rather than reading the whole prayer graph a second time.
            pulse.prayerSurfacePresentation.adopt(pulse.prayerPresentation, revision: pulse.prayerRevision)
            loadPrayerSurfacePresentation(at: date)
        } catch { report(error) }
    }

    /// Synthetic UI relaunches use one instant even if the test crosses midnight.
    func prayerClockDate(_ date: Date) -> Date {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["WOL_STORE_DIR"]?.isEmpty == false, !Store.syncEnabled,
           let seconds = env["WOL_PRAYER_INSTANT"].flatMap(TimeInterval.init) {
            return Date(timeIntervalSince1970: seconds)
        }
        #endif
        return date
    }

    func report(_ error: Error) { problem = error.localizedDescription }

    // MARK: The study for this chapter

    /// What the reader shows besides this chapter's verses (ChapterExtras), as the options say.
    /// `ribbon`: English order shows a verse at a time under the text (a narrow page), so the text
    /// has no rows of its own.
    func chapterExtras(_ chapter: Library.Chapter, pageChapter: Library.Chapter? = nil, ribbon: Bool = false) -> ChapterExtras {
        var extras = ChapterExtras()
        // Another Bible on the page brings its own headings and footnotes (BibleSwitcher.swift).
        if let other = otherBible(chapter.book, chapter.chapter) {
            extras.nasb = Self.extras(of: other, book: chapter.book)
        } else {
            extras.nasb = reference.nasb(book: chapter.book, chapter: chapter.chapter, hash: chapter.sha256)
        }
        extras.showNotes = readerOptions.notes
        extras.showHeadings = readerOptions.headings
        extras.beside = besideText(chapter.book, chapter.chapter)
        // The Greek and Hebrew under the verses or under each word, and what lights a word's
        // partners (Interlinear.swift).
        addOriginals(to: &extras, chapter, ribbon: ribbon)
        let displayed = pageChapter ?? chapter
        extras.lensOverlay = lensOverlay(for: displayed, isStudyBible: displayed == chapter)
        return extras
    }

    /// The translation read under each verse, for this chapter (nil when none is chosen, or it
    /// doesn't have the chapter: the Septuagint has no New Testament).
    func besideText(_ book: String, _ chapter: Int) -> OpenLibrary.BesideText? {
        let id = readerOptions.parallel
        // NASB95 under another Bible's verses (BibleSwitcher.swift); nothing under the same Bible.
        if id == Self.studyBible {
            guard otherBible(book, chapter) != nil, let nasb = self.chapter, nasb.book == book, nasb.chapter == chapter else { return nil }
            return OpenLibrary.BesideText(id: id, name: "New American Standard Bible (1995)", short: id,
                                          verses: Dictionary(uniqueKeysWithValues: nasb.verses.filter { !$0.missing }.map { ($0.number, $0.text) }))
        }
        if id.isEmpty || (id == readerOptions.bible && otherBible(book, chapter) != nil) { return nil }
        return openLibrary.chapterText(book: book, chapter: chapter, source: id)
    }

    /// The chapter laid out for the reader, with the key the text view redraws on.
    /// `covered`: verses the commentary beside the text has a note on (their numbers are marked).
    /// `ribbon`: a narrow page shows English order a verse at a time under the text (Interlinear.swift).
    /// `plan`: the page's plan, whose Study lane sets the text smaller (PageRoom.textSize).
    func layout(_ chapter: Library.Chapter, dark: Bool, covered: Set<Int> = [], ribbon: Bool = false,
                plan: PageRoom.Plan? = nil) -> (key: String, layout: ChapterLayout) {
        let look = ReadingLook.shared.style
        // The verses the sermon you're in cites, marked by their numbers (SermonCitations.swift).
        let cited = historyIsNow ? citedInSermon(chapter) : nil
        let fontSize = plan.map { PageRoom.textSize(self.scriptureFontSize, plan: $0) } ?? self.scriptureFontSize
        let measureEms = plan.flatMap { ($0.writingWidth ?? $0.measure).map { Double($0 / fontSize) } }
        // The key is the page (what the text is laid out for: "Book N#…", the text view's selection
        // keeps within it) and what the text is made of from the study (TextInputs). Since lane N1
        // the study's revision is no part of it: a change that leaves the text as it was (ink, writing
        // on the page, a note's words elsewhere) builds nothing, and one that changes it is spliced
        // into the text view, not set (ChapterSplice).
        LaunchPhases.mark(.layout)
        let lensResolved = resolvedLensOverlay?.overlay.key ?? ""
        let lensKey = activeLenses.isEmpty ? "" : "L\(activeLenses.rawValue):\(focusedLensLemma ?? ""):\(lensResolved)"
        let page = "\(chapter.book) \(chapter.chapter)#\(fontSize)-\(dark)-\(look.key)-\(readerOptions.key)-\(interlinearKey(ribbon: ribbon))-\(greekUnderKey(chapter))-\(lensKey)-\(chapter.sha256.prefix(12))-"
            + covered.sorted().map(String.init).joined(separator: ",") + "-" + (cited?.key ?? "")
        let inputs = textInputs(chapter, fontSize: fontSize, measureEms: measureEms)
        let key = page + "|" + inputs.key
        if let laidOut, laidOut.key == key { return laidOut }
        // Another Bible on the page: its words, your NASB95 marks and notes on its verses (BibleSwitcher.swift).
        let pageChapter = pageChapter(chapter)
        // Counted (debug builds): lane N1's checks hold a save to building none (ReaderWork).
        let phase = LaunchPhases.begin(.text)
        let layout = ReaderWork.time("layoutBuilds") {
            ChapterLayout(chapter: pageChapter, marks: inputs.marks, notes: inputs.notes, fontSize: fontSize, dark: dark,
                          covered: covered, mentioned: inputs.mentioned, extras: chapterExtras(chapter, pageChapter: pageChapter, ribbon: ribbon), look: look,
                          byVerse: pageChapter != chapter, studyChapter: chapter, cited: cited, room: inputs.room)
        }
        LaunchPhases.end(phase)
        LaunchPhases.mark(.laidOut)
        laidOut = (key, layout)
        return (key, layout)
    }

    /// What the chapter's text is made of from the study (its marks, the notes on it, the verses
    /// notes name, the room opened after verses), and a key that changes only when one of them does.
    struct TextInputs {
        var marks: [Mark]
        var notes: [Note]
        var mentioned: [Int: Int]
        var room: [Int: CGFloat]
        var key: String
    }

    /// The chapter's text inputs, worked out again only after the study (`revision`), the page's
    /// writing (`writingRevision`, whose room is spacing in the text) or what the room is measured
    /// by changed: the text's size, its line spacing and measure, and whether another Bible shows
    /// (it has no room). Codex's review of the N1 branch: a change of line spacing alone kept the
    /// room worked out for the old one.
    func textInputs(_ chapter: Library.Chapter, fontSize: CGFloat, measureEms: Double? = nil) -> TextInputs {
        let measure = measureEms ?? ReadingLook.shared.style.measure.ems.map(Double.init) ?? -1
        let stamp = "\(chapter.book) \(chapter.chapter)#\(revision)#\(writingRevision)#\(mentionWordsSettled)#\(fontSize)#\(measure)#\(pageLineEms)"
            + "#\(shownBible?.source.id ?? StudyBible.id)#\(historyMode.key)"
        if let cached = textInputsCache, cached.stamp == stamp { return cached.inputs }
        let phase = LaunchPhases.begin(.inputs)
        // Named in a stall it runs in too (lane margin-writing): begin and end alone feed only a launch's row,
        // so a margin stroke's stalls on the iPad said nothing of the inputs worked out again after it.
        let began = TimingWork.started()
        defer { LaunchPhases.end(phase); TimingWork.add(.inputs, since: began) }
        // Mention badges include words pasted into leaf pages, from the first layout as the leaf
        // blocks are (the launch holds back only the background move: finishLeafStartup).
        let marks = marksInChapter(), notes = notesInChapter()
        let mentioned: [Int: Int] = historyIsNow ? LaunchPhases.span(.mentions, { mentionedVersesInChapter() }) : [:]
        let room = pageRoomSpacing(chapter, fontSize: fontSize, measureEms: measureEms)
        var h = Hasher()
        // In the order the layout takes them (a later mark's look is drawn over an earlier one's).
        for m in marks {
            h.combine(m.uid); h.combine(m.resource); h.combine(m.start); h.combine(m.end)
            h.combine(m.startOffset); h.combine(m.endOffset); h.combine(m.color); h.combine(m.style)
        }
        h.combine(-1)
        for n in notes {
            h.combine(n.uid); h.combine(n.resource); h.combine(n.book); h.combine(n.chapter); h.combine(n.start); h.combine(n.end)
            h.combine(n.startOffset); h.combine(n.endOffset)
        }
        h.combine(-2)
        for (verse, count) in mentioned.sorted(by: { $0.key < $1.key }) { h.combine(verse); h.combine(count) }
        h.combine(-3)
        for (verse, points) in room.sorted(by: { $0.key < $1.key }) { h.combine(verse); h.combine(Int((points * 100).rounded())) }
        let inputs = TextInputs(marks: marks, notes: notes, mentioned: mentioned, room: room, key: String(h.finalize(), radix: 36))
        textInputsCache = (stamp, inputs)
        return inputs
    }

    /// A click on a footnote letter opens its note; on an original word, its word study.
    func open(_ target: ChapterLayout.Target) {
        switch target {
        case .note(let note, let reference): openNote = OpenNote(note: note, reference: reference)
        case .word(let strong, let original, let verse, let position):
            study(strong, original: original, at: WordAt(book: location.book, chapter: location.chapter, verse: verse, position: position))
        case .verse(let n): selectVerse(n, extend: false)
        case .notes(let n): showVerseStory(.init(book: location.book, chapter: location.chapter, verse: n))
        case .passage(let ref): show(ref)
        // A cited verse's mark says so (its tip on the Mac; a tap or a long press on the iPad).
        case .cited(let n):
            if let sermon = citingSermon { message = "\(location.book) \(location.chapter):\(n) is cited in “\(sermon.displayTitle)”" }
        // A book's link out (lane listen-links); the Bible's page has none, but any that comes opens in the browser.
        case .web(let url):
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
        }
    }

    func notesInChapter() -> [Note] {
        _ = revision
        if historyIsFresh { return [] }
        if let page = historyPage { return page.notes.map { value, _ in
            let note = Note(uid: value.id, anchor: value.anchor, createdAt: value.at)
            note.title = value.title; note.notebookUID = value.notebook; note.highlightUID = value.highlight
            return note
        } }
        let book = location.book, number = location.chapter
        // Kept until a note is saved (in any context), for this chapter: the selection bar asks for it in
        // each of its rows, and every ask fetched, filtered and sorted the book's notes (lane speed-audit-6).
        let key = "\(book)|\(number)|" + stamp(of: ["Note"]), clean = !context.hasChanges
        if clean, let memo = chapterNotesMemo, memo.key == key { return memo.notes }
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        let notes = actions.fetch(Note.self, #Predicate { $0.resource == studyBibleID && $0.book == book && $0.deletedAt == nil })
            .filter { $0.anchor.overlaps(resource: StudyBible.id, book: book, chapter: number) }
            .sorted {
                let first = $0.chapter == number ? $0.start : 1, second = $1.chapter == number ? $1.start : 1
                let offset = $0.chapter == number ? $0.startOffset : 0, otherOffset = $1.chapter == number ? $1.startOffset : 0
                return (first, offset, $1.createdAt) < (second, otherOffset, $0.createdAt)
            }
        ReaderWork.count("chapterNotesRead")
        if clean { chapterNotesMemo = (key, notes) }
        return notes
    }
    @ObservationIgnored private var chapterNotesMemo: (key: String, notes: [Note])?
    /// The sermons this window's Sermon button began (`startNewSermon`), the only ones it restarts on reuse.
    @ObservationIgnored var sermonsBegunHere: Set<String> = []

    // MARK: Verses a note names

    /// What each live note names in its current words, besides its own verses (NoteMentions),
    /// worked out again only after the study changes. The words pasted into its drawings count as
    /// its words: a verse pasted onto a handwritten page links the note as one typed would.
    /// Until the launch's check of the handwriting (`settleMentionWords`), its words are the last
    /// launch's: reading them decodes every stroke, and the first chapter asks.
    ///
    /// Lane ipad-freezes (2026-12-05): so too after any change that drops the words kept from the last read (writing
    /// added or taken off, an arrival). Read again here, inside the chapter's layout, that was the iPad's 3 s and
    /// 8 s freezes while he wrote: 21 stalls and 109 s on 2026-12-04. The words as last read stand in
    /// (`holdDroppedWords`) and the same check reads them again a note a step, off the layout's pass.
    func noteMentions() -> [String: [Daily.Passage]] {
        _ = mentionWordsSettled
        var early = mentionWords != nil
        if let cached = mentionsCache, cached.revision == revision, cached.writing == wordsRevision, cached.early == early { return cached.byNote }
        if !early, holdDroppedWords() { early = true }
        let bookList = books.map { (name: $0.name, chapters: $0.chapters) }
        var byNote: [String: [Daily.Passage]] = [:]
        let words = lookup().words
        for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }) {
            guard !note.anchor.isNoPassage, let body = words[note.uid]?.body else { continue }
            // A note on a book has no verses of its own (its numbers are paragraphs): all it names counts.
            let own = note.resource.contains(":") ? nil : Daily.Passage(book: note.book, chapter: note.chapter, start: note.start, end: note.end)
            // A note's words read once until they change: a save of one note reads only that one.
            let text = body + (mentionWords.map { $0.notes[note.uid]?.text ?? "" } ?? drawingWords(in: body, note: note))
            let found: [Daily.Passage]
            if let known = mentionsByText[note.uid], known.text == text, known.own == own { found = known.found } else {
                found = NoteMentions.passages(in: text, books: bookList, own: own, lastVerse: { self.library.lastVerse($0, $1) })
                mentionsByText[note.uid] = (text, own, found)
            }
            if !found.isEmpty { byNote[note.uid] = found }
        }
        if let lookup = attachmentLookup() {
            for row in lookup.rows where row.deletedAt == nil && row.resource == StudyBible.id && lookup.notes[row.noteUID] != nil {
                for number in row.chapter...max(row.chapter, row.endChapter ?? row.chapter) {
                    guard let source = library.chapter(row.book, number), let a = row.anchor.projected(in: source) else { continue }
                    let passage = Daily.Passage(book: a.book, chapter: a.chapter, start: a.start, end: a.end)
                    if !(byNote[row.noteUID] ?? []).contains(passage) { byNote[row.noteUID, default: []].append(passage) }
                }
            }
        }
        mentionsCache = (revision, wordsRevision, early, byNote)
        return byNote
    }

    /// Reads what the launch's first chapter took on trust, note by note with a breath between, and
    /// tells what shows the mentions only if they came out different. Nothing written or taken off
    /// since the kept words were read: they're current, and nothing is read at all.
    ///
    /// `folder` nil: nothing is kept for the next launch (a window of its own, which holds no launch). Writing
    /// added in every one of its three passes, the study isn't read a fourth time in one go: the stand-in stays
    /// and the check is made again after the next pause (lane ipad-freezes).
    func settleMentionWords(folder: URL? = Store.folder, breath: Duration = .milliseconds(6)) async {
        guard let known = mentionWords else { return }
        if known.fits(signature: actions.writingSignature()) {
            _ = drawingWords(in: "")  // the cache for this generation of the study
            let words = lookup().words
            for (uid, entry) in known.notes {
                if let body = words[uid]?.body, MentionWords.hash(body) == entry.body { noteDrawingCache?.words[uid] = (body, entry.text) }
            }
        } else {
            var quiet = false
            for _ in 0..<3 {
                // Writing added or taken off in the pass means reading again; a save that left the writing alone
                // (a typed note's, a highlight's) keeps what was read, so it no longer holds the check up.
                let writing = wordsRevision, written = actions.writingSignature()
                // Notes with a leaf of their own, as `drawingWords` finds them. A typed note has no handwriting to
                // read, so it takes no step and no breath: at one of each for all 127 of his notes the check ran
                // 4 s on a copy of his study, for 43 that are handwritten (lane ipad-freezes). Never a journal day's
                // leaf, which has no note (lane journal).
                let onLeaves = Set(WritingLeaves.resolved(actions.studyLeafRows()).compactMap { leaf in
                    leaf.noteUID.flatMap { leaf.uid == WritingLeaves.noteUID($0) ? $0 : nil }
                })
                for uid in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).map(\.uid) {
                    guard onLeaves.contains(uid) || (lookup().words[uid]?.body).map(Self.namesADrawing) == true else { continue }
                    await actions.prepareLeafShown(noteUID: uid)  // what shows, on a worker (lane speed-audit-16)
                    // A note may have gone in the breath: read it by its uid each time.
                    guard let note = actions.note(uid), note.deletedAt == nil, !note.anchor.isNoPassage,
                          let body = lookup().words[uid]?.body else { continue }
                    await MainSteps.step {
                        TimingLog.ownWork(.mentions)  // w1-launch-sermon: named in the stall it may cause
                        _ = drawingWords(in: body, note: note)
                    }
                    try? await Task.sleep(for: breath)
                }
                if writing == wordsRevision, written == actions.writingSignature() { quiet = true; break }
            }
            guard quiet else { settleDroppedWordsSoon(); return }
            // With no note to read, nothing above made the kept words this generation's: the closing ask would
            // find them about to drop and stand them in again, every pause, for good.
            _ = drawingWords(in: "")
        }
        // What the page shows now, worked out from the stand-in: the last layout's, if the study changed meanwhile.
        let shown = mentionsCache?.byNote
        mentionWords = nil
        wordsDropped = [:]
        let truth = noteMentions()
        if let folder { keepMentionWords(in: folder) }
        if let shown, shown != truth { mentionWordsSettled += 1 }
    }

    /// Whether a note's words hold a drawing's or a leaf's link, as `drawingWords` reads them.
    private static func namesADrawing(_ body: String) -> Bool {
        DrawingFormat.parts(of: body).contains { if case .drawing = $0 { true } else { false } }
    }

    /// The handwriting's words as last read, put in the place of the read when a change is about to drop them, and
    /// the check asked for (lane ipad-freezes). False when they stand as they are (nothing written or taken off
    /// since, so `drawingWords` keeps them) or none were ever read (the first read after a launch with nothing kept).
    private func holdDroppedWords() -> Bool {
        guard historyIsNow else { return false }
        // Dropped already by another reader of the words (the search, a list, the quoted places), which reads only
        // the notes it asks about: the rest would be read here.
        var last = wordsDropped
        if let cache = noteDrawingCache {
            let dropping = (cache.revision != revision || cache.writing != wordsRevision)
                && (cache.writing != wordsRevision || cache.signature != actions.writingSignature())
            if !dropping, last.isEmpty { return false }
            for (uid, words) in cache.words { last[uid] = words.text }  // read after the drop, or about to be dropped
        }
        guard !last.isEmpty else { return false }
        ReaderWork.count("mentionWordsHeld")
        wordsDropped = [:]
        // No signature: these never count as current (`fits`), so every note is read again.
        mentionWords = MentionWords(reading: MentionWords.readingVersion, signature: [],
                                    notes: last.mapValues { .init(body: "", text: $0) })
        settleDroppedWordsSoon()
        return true
    }
    /// Notes' words a rebuild of `noteDrawingCache` dropped, until the mentions take them as their stand-in.
    @ObservationIgnored private var wordsDropped: [String: String] = [:]

    /// The check of the words that stand in, after a pause as at launch; one at a time.
    private func settleDroppedWordsSoon() {
        guard mentionWordsResettle == nil else { return }
        mentionWordsResettle = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.mentionWordsDelay)
            guard let self else { return }
            self.mentionWordsResettle = nil
            await self.settleMentionWords(folder: self.launchFolder)
        }
    }
    @ObservationIgnored private var mentionWordsResettle: Task<Void, Never>?

    /// Old drawings' words from the last launch, if this build read them.
    func adoptDrawingWords(_ kept: MentionWords) {
        if kept.readsAsNow { drawingWordsCache = kept.drawings }  // by reading version, not build (w1-launch-sermon)
    }

    /// Keeps what the handwriting says for the next launch, if it's what the study says now: every
    /// note read since the last change, and no writing added or taken off since.
    func keepMentionWords(in folder: URL = Store.folder) {
        // Never from a study shown as of a past day: nothing is kept there, so the file would be empty and still fit.
        guard mentionWords == nil, historyIsNow, let cache = noteDrawingCache, cache.revision == revision, cache.writing == wordsRevision,
              let mentions = mentionsCache, mentions.revision == revision, mentions.writing == wordsRevision, !mentions.early,
              cache.signature == actions.writingSignature(),
              mentionWordsWritten?.signature != cache.signature || mentionWordsWritten?.count != cache.words.count else { return }
        mentionWordsWritten = (cache.signature, cache.words.count)
        let file = MentionWords(reading: MentionWords.readingVersion, signature: cache.signature,
                                notes: cache.words.mapValues { .init(body: MentionWords.hash($0.body), text: $0.text) },
                                drawings: drawingWordsCache)
        Task.detached(priority: .utility) { file.write(in: folder) }
    }
    @ObservationIgnored private var mentionsByText: [String: (text: String, own: Daily.Passage?, found: [Daily.Passage])] = [:]
    @ObservationIgnored var noteAttachmentCache: (revision: Int, value: NoteAttachmentLookup)?
    @ObservationIgnored private var mentionsCache: (revision: Int, writing: Int, early: Bool, byNote: [String: [Daily.Passage]])?

    /// A list's drawing words and moved/held decisions share one study/writing generation.
    /// Typed notes use the leaf index alone; they never fetch a note or replay legacy history.
    private struct LeafTextInfo {
        var noteUID: String?
        var removed: Bool
    }
    private struct NoteDrawingCache {
        var revision: Int
        var writing: Int
        var leaves: [String: LeafTextInfo]
        var noteLeaves: [String: String]
        var moved: [String: Bool] = [:]
        var words: [String: (body: String, text: String)] = [:]
        /// What the words depend on besides a note's body (`StudyActions.writingSignature`).
        var signature: [Int] = []
    }
    @ObservationIgnored private var noteDrawingCache: NoteDrawingCache?

    /// Current leaf text replaces frozen legacy Drawing text for a moved note. Only immutable
    /// legacy Drawings are cached by ID; live leaf text expires on study or writing changes.
    func drawingWords(in body: String, note: Note? = nil) -> String {
        if !historyIsNow, let note {
            return notePages(note).compactMap(\.1).map(DrawingTexts.words).joined(separator: "\n\n")
        }
        if noteDrawingCache?.revision != revision || noteDrawingCache?.writing != wordsRevision {
            // A save that added no writing (a typed note's) keeps every other note's words.
            let signature = actions.writingSignature()
            let kept = noteDrawingCache.flatMap { $0.writing == wordsRevision && $0.signature == signature ? $0.words : nil } ?? [:]
            // Dropped: kept for the mentions' stand-in, which must not read them all again in a layout (lane ipad-freezes).
            if kept.isEmpty, let old = noteDrawingCache { for (uid, words) in old.words { wordsDropped[uid] = words.text } }
            // A note's leaves: never a journal day's (lane journal), which are left out of the read.
            let leaves = WritingLeaves.resolved(actions.studyLeafRows())
            let owners = leaves.compactMap { leaf -> (String, String)? in
                guard let noteUID = leaf.noteUID, leaf.uid == WritingLeaves.noteUID(noteUID) else { return nil }
                return (noteUID, leaf.uid)
            }
            noteDrawingCache = NoteDrawingCache(revision: revision, writing: wordsRevision,
                leaves: Dictionary(leaves.map { ($0.uid, LeafTextInfo(noteUID: $0.noteUID, removed: $0.removedAt != nil)) }, uniquingKeysWith: { a, _ in a }),
                noteLeaves: Dictionary(owners, uniquingKeysWith: { a, _ in a }), words: kept, signature: signature)
        }
        // Includes presentation-only leaf links; legacy migration's references() deliberately
        // excludes those. The same helper also serves pasted-page suggestions without a Note.
        let references = DrawingFormat.parts(of: body).compactMap { part -> String? in
            if case .drawing(let uid) = part { return uid }; return nil
        }
        let ownLeaf = note.flatMap { noteDrawingCache?.noteLeaves[$0.uid] }
        guard !references.isEmpty || ownLeaf != nil else { return "" }
        if let note, let cached = noteDrawingCache?.words[note.uid], cached.body == body { return cached.text }
        // Named in the stall it runs in, whoever asks (lane ipad-freezes): the search, the lists and the links ask
        // outside the layout's `mentions`.
        let began = TimingWork.started()
        defer { TimingWork.add(.handwritingWords, since: began) }
        ReaderWork.count("handwritingWordsRead")
        var moved = false
        if let note, ownLeaf != nil {
            moved = noteDrawingCache?.moved[note.uid] ?? actions.noteHandwritingMoved(note)
            noteDrawingCache?.moved[note.uid] = moved
        }
        let result: String
        if moved, let uid = ownLeaf, let note {
            if note.deletedAt == nil, let leaf = actions.leaf(uid), leaf.removedAt == nil {
                var parts: [String] = []
                let words = actions.leafTypedWords(leaf)
                if !words.isEmpty { parts.append(words) }
                for id in actions.legacyNoteDrawings(note, body: body) {
                    let legacy: String
                    if let known = drawingWordsCache[id] { legacy = known }
                    else if let w = actions.drawingWords(id) { drawingWordsCache[id] = w; legacy = w }
                    else { legacy = "" }
                    if !legacy.isEmpty { parts.append(legacy) }
                }
                result = parts.map { "\n\n" + $0 }.joined()
            } else { result = "" }
        } else {
            result = references.compactMap { id -> String? in
                if let info = noteDrawingCache?.leaves[id] {
                    guard !info.removed, let leaf = actions.leaf(id) else { return "" }
                    if let owner = info.noteUID {
                        let ownerNote = note?.uid == owner ? note : actions.note(owner)
                        guard ownerNote?.deletedAt == nil else { return "" }
                    }
                    return actions.leafTypedWords(leaf)
                }
                if let known = drawingWordsCache[id] { return known }
                guard let words = actions.drawingWords(id) else { return "" }
                drawingWordsCache[id] = words
                return words
            }.filter { !$0.isEmpty }.map { "\n\n" + $0 }.joined()
        }
        if let note { noteDrawingCache?.words[note.uid] = (body, result) }
        return result
    }
    @ObservationIgnored private var drawingWordsCache: [String: String] = [:]

    /// Live notes that name passages `wanted` takes, with those passages, in reading order.
    private func notesNaming(_ wanted: (Daily.Passage) -> Bool) -> [(note: Note, passages: [Daily.Passage])] {
        let mentions = noteMentions()
        guard !mentions.isEmpty else { return [] }
        return actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).compactMap { note -> (note: Note, passages: [Daily.Passage])? in
            let named = (mentions[note.uid] ?? []).filter(wanted)
            return named.isEmpty ? nil : (note, named)
        }
        .sorted { ($0.passages[0].start, $1.note.createdAt) < ($1.passages[0].start, $0.note.createdAt) }
    }

    /// Notes on other chapters that name verses in this one (those on this chapter are listed already).
    func notesMentioningChapter() -> [(note: Note, passages: [Daily.Passage])] {
        let book = location.book, number = location.chapter
        return notesNaming { $0.book == book && $0.chapter == number }.filter { !$0.note.anchor.overlaps(resource: StudyBible.id, book: book, chapter: number) }
    }

    /// Notes anywhere that name this verse of the chapter.
    func notesMentioning(verse n: Int) -> [Note] {
        let book = location.book, number = location.chapter
        return notesNaming { $0.book == book && $0.chapter == number && $0.start <= n && $0.end >= n }.map(\.note)
    }

    /// The verses a note names that All notes' passage search asked for, when the note is listed
    /// for them rather than for its own words.
    func namedBySearch(_ note: Note) -> [Daily.Passage] {
        guard let passage = passageQuery(filter.query), !passage.overlaps(note.anchor) else { return [] }
        return (noteMentions()[note.uid] ?? []).filter { passage.overlaps($0.book, $0.chapter, $0.start, $0.end) }
    }

    /// Verses in this chapter that notes name, with how many: the reader gives them the pen as well.
    func mentionedVersesInChapter() -> [Int: Int] {
        let book = location.book, number = location.chapter
        var counts: [Int: Int] = [:]
        let notes = attachmentLookup()?.notes ?? [:]
        // The chapter read once, not per note (lane speed-audit: two SQLite reads per note, per layout).
        let source = library.chapter(book, number)
        for (uid, passages) in noteMentions() {
            var verses = Set<Int>()
            for p in passages where p.book == book && p.chapter == number && p.start <= p.end { verses.formUnion(p.start...p.end) }
            if let own = notes[uid], own.resource == StudyBible.id, let source,
               let part = own.anchor.projected(in: source), part.start <= part.end { verses.subtract(part.start...part.end) }
            for v in verses { counts[v, default: 0] += 1 }
        }
        return counts
    }

    /// The links notes' words make that touch this chapter, each seen from here (here → there):
    /// from a note's verses to each passage it names, and back.
    func mentionLinks() -> [(note: Note, here: Daily.Passage, there: Daily.Passage)] {
        let book = location.book, number = location.chapter
        func inChapter(_ p: Daily.Passage) -> Bool { p.book == book && p.chapter == number }
        var out: [(note: Note, here: Daily.Passage, there: Daily.Passage)] = []
        // Passage to passage only: a note on a book is listed under Your notes that mention this chapter.
        for (note, passages) in notesNaming({ _ in true }) where !note.resource.contains(":") {
            let own = Daily.Passage(book: note.book, chapter: note.chapter, start: note.start, end: note.end)
            for p in passages where !NoteMentions.overlaps(own, p) {
                if inChapter(own) { out.append((note, own, p)) }
                if inChapter(p), !inChapter(own) { out.append((note, p, own)) }
            }
        }
        return out.sorted { ($0.here.start, $0.there.book, $0.there.chapter, $0.there.start) < ($1.here.start, $1.there.book, $1.there.chapter, $1.there.start) }
    }

    /// A passage's words, then its reference, as Add to note puts a selection's in a note
    /// (NoteMentions.quoted; Copy gives more, `passageCopy`). Nil when a verse in it is missing in the source.
    func passageQuote(_ p: Daily.Passage) -> String? {
        let words = (p.start...max(p.start, p.end)).map { library.verseText(p.book, p.chapter, $0) }
        guard !words.isEmpty, !words.contains(nil) else { return nil }
        return words.compactMap { $0 }.joined(separator: " ") + "\n" + p.label + " (\(StudyBible.id))"
    }

    /// A passage's verses as a handwritten page takes them (PagePassage: each verse its own box, its
    /// number beside it). Nil when a verse in it is missing in the source.
    func pagePassage(_ p: Daily.Passage) -> PagePassage? {
        let verses = (p.start...max(p.start, p.end)).map { v in library.verseText(p.book, p.chapter, v).map { PagePassage.Verse(number: v, words: $0) } }
        guard !verses.isEmpty, !verses.contains(nil) else { return nil }
        return PagePassage(book: p.book, chapter: p.chapter, verses: verses.compactMap { $0 })
    }

    /// A passage's verses as Copy gives them, with everything in them (ScriptureCopy). Nil when a
    /// verse in it is missing in the source.
    func passageCopy(_ p: Daily.Passage) -> CopiedText? {
        guard let chapter = library.chapter(p.book, p.chapter),
              let anchor = try? StudyActions.anchor(in: chapter, start: p.start, end: max(p.start, p.end)) else { return nil }
        return scriptureCopy(anchor, in: chapter)
    }

    func copyPassage(_ p: Daily.Passage) {
        guard let copied = passageCopy(p) else { return }
        copied.write()
        message = "Copied \(p.label), with its verse numbers, notes and reference"
    }

    /// Verses with their numbers, NASB's footnote letters and notes, italics and headings, as
    /// Reader options show them, and their reference (ScriptureCopy). Nil for a book's words.
    func scriptureCopy(_ anchor: Anchor, in chapter: Library.Chapter) -> CopiedText? {
        var parts: [ScriptureCopy.Passage] = []
        for number in anchor.chapter...max(anchor.chapter, anchor.endChapter ?? anchor.chapter) {
            guard let source = number == chapter.chapter ? chapter : library.chapter(anchor.book, number),
                  let part = anchor.projected(in: source) else { return nil }
            let nasb = reference.nasb(book: source.book, chapter: source.chapter, hash: source.sha256)
            guard let passage = ScriptureCopy.passage(part, in: source, nasb: nasb, notes: readerOptions.notes, headings: readerOptions.headings) else { return nil }
            parts.append(passage)
        }
        return ScriptureCopy.copied(.init(lines: parts.flatMap(\.lines), footnotes: parts.flatMap(\.footnotes), reference: anchor.reference + " (\(StudyBible.id))"))
    }

    /// Like Add to note for the selection: the passage's words and reference at the end of the open
    /// note, saved (so the note shows at those verses from then on), unless saving would decide
    /// more (a draft from Claude, versions to choose between).
    func addPassageToNote(_ p: Daily.Passage) {
        guard historyReturnToNow() else { return }
        openNoteWrittenIntoForAddToNote()
        guard var e = editing, let text = passageQuote(p) else { return }
        if var passage = pagePassage(p) {
            passage.oneBox = passage.verses.count > 1  // one box on a handwritten page (PagePassage.oneBox)
            if addToHandwrittenPage(passage) { return }
        }
        let trimmed = e.body.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        e.body = trimmed.isEmpty ? text : trimmed + "\n\n" + text
        editing = e
        if e.draftUID == nil, e.otherHeads.isEmpty { save() }
        let kept = editing.map { $0.body == $0.original } ?? false
        let filed = kept ? passageAnchor(p).map { fileMarksForAddToNote($0) } ?? 0 : 0
        message = kept ? "Added \(p.label)\(Self.filedPhrase(filed)) to the note, which shows there now" : "Added \(p.label). Save the note to keep it."
    }

    /// Puts the selected verses' words, with their reference, at the end of the open note and saves
    /// it, so from then on the note shows at those verses (NoteMentions). It waits for Save, as a
    /// drawing does, when saving would decide more: a draft from Claude, versions to choose between.
    /// On a handwritten page the verses go in one box, or a box each when `perVerse` (the selection
    /// bar's Box per verse; the author, 2026-10-28).
    func addSelectionToNote(perVerse: Bool = false) {
        // Named in the timing log (task wol-1205-add-to-note-slow): the stalls after it are laid
        // against it, and its own main-thread time is the `add to note` span.
        TimingLog.action("note.add")
        let began = TimingWork.started()
        defer { TimingWork.add(.addToNote, since: began) }
        guard historyReturnToNow() else { return }
        openNoteWrittenIntoForAddToNote()
        guard var e = editing, let anchor = selectedAnchor() else { return }
        // From another Bible's page, its words and their reference (BibleSwitcher.swift).
        let other = selection.flatMap { s in surface == nil ? otherQuoted(s) : nil }
        // On a handwritten page, the verses each in a box with its number (pagePassage); a book's words as quoted.
        if var passage = pagePassage(anchor) {
            passage.oneBox = !perVerse && passage.verses.count > 1
            if addToHandwrittenPage(passage) { fileMarksForAddToNote(anchor); return }
        } else if addToHandwrittenPage(other ?? NoteMentions.quoted(anchor)) {
            if other == nil { fileMarksForAddToNote(anchor) }
            return
        }
        if let words = other {
            let trimmed = e.body.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            e.body = trimmed.isEmpty ? words : trimmed + "\n\n" + words
        } else {
            e.body = NoteMentions.appending(anchor, to: e.body)
        }
        editing = e
        if e.draftUID == nil, e.otherHeads.isEmpty { save() }
        let kept = editing.map { $0.body == $0.original } ?? false
        let filed = kept && other == nil ? fileMarksForAddToNote(anchor) : 0
        message = kept ? "Added \(anchor.reference)\(Self.filedPhrase(filed)) to the note, which shows there now" : "Added \(anchor.reference). Save the note to keep it."
    }

    /// A handwritten note takes what Add to note adds on its page, not in its typed words (the author,
    /// 2026-10-11): a text box at the end of the page, black at 14 points (TextStyle.verse), chosen
    /// so a drag moves it into place, the reference under the words so the note links to the verse
    /// once the page is saved (noteMentions reads a page's words). With the drawing box open (beside
    /// the chapter on the iPad) it goes on the page being written; with the box closed and the open
    /// note holding handwriting, the box opens on the note's last page with the words on it. False
    /// when the note has no handwriting: the words go in its typed words, as before.
    @discardableResult
    func addToHandwrittenPage(_ words: String) -> Bool {
        addToHandwrittenPage(.init(words: words, style: TextStyle.verse()))
    }

    /// Verses go on the page as a passage (the author, 2026-10-17): each verse its own box with its
    /// number beside it, the passage's reference under the last (PagePassage), all chosen so a drag
    /// moves them together.
    @discardableResult
    func addToHandwrittenPage(_ passage: PagePassage) -> Bool {
        addToHandwrittenPage(.init(words: "", style: TextStyle.verse(), passage: passage))
    }

    /// The open box's page, by the menu that carries on from it when it's full (the box's header:
    /// a sermon's Pages, a leaf's Leaf pages, or neither). A journal day's page has the sermon's Pages
    /// menu and is never called a sermon's (lane journal).
    var drawingPageKind: PagePassage.PageKind {
        guard drawing?.leafUID != nil else { return .plain }
        if drawing?.journal != nil { return .journal }
        return SermonRecord.sermonUID(of: editing?.anchor.resource ?? "") != nil ? .sermon : .leaf
    }

    private func addToHandwrittenPage(_ adding: DrawingRequest.AddedWords) -> Bool {
        if drawing != nil {
            guard let box = activeDrawing, box.loaded else { return false }
            if let passage = adding.passage {
                let took = box.addPassage(passage, style: adding.style)
                if took == 0 {
                    // Full of boxes, or as long as a page gets: each says its own reason (lane tall-pages).
                    problem = PagePassage.refusal(texts: box.surface?.texts().count ?? 0, on: drawingPageKind)
                } else if passage.leftOff(took: took) {
                    message = "The page took the first \(took) of the \(passage.verses.count) verses: it holds no more."
                }
            } else if !box.addVerse(adding.words, style: adding.style) {
                problem = PagePassage.fullOfBoxes
            }
            return true
        }
        if let note = editing?.noteUID.flatMap(actions.note), actions.noteHandwritingMoved(note),
           let leaf = actions.leaf(WritingLeaves.noteUID(note.uid)) {
            openLeaf(leaf, page: actions.leafPages(leaf).last?.0, adding: adding)
            return true
        }
        guard let e = editing, let last = DrawingFormat.references(in: e.body).last else { return false }
        editDrawing(last, adding: adding)
        return true
    }

    /// The open note is handwritten: Add to note puts words on its page (`addToHandwrittenPage`).
    var addsToHandwriting: Bool {
        _ = revision
        _ = writingRevision
        guard drawing == nil else { return true }
        guard let editor = editing else { return false }
        if let uid = editor.noteUID, let note = actions.note(uid), actions.noteHandwritingMoved(note),
           let leaf = actions.leaf(WritingLeaves.noteUID(uid)) {
            return leaf.removedAt == nil && note.deletedAt == nil
        }
        return editor.body.contains("(leaf:") || !DrawingFormat.references(in: editor.body).isEmpty
    }

    func marksInChapter() -> [Mark] {
        _ = revision
        if historyIsFresh { return [] }
        if let page = historyPage { return page.marks.map { $0.snapshot.make() } }
        let book = location.book, number = location.chapter
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        return actions.liveMarks(#Predicate { $0.book == book && $0.chapter == number && $0.resource == studyBibleID })
            .filter { mark in unanchoredChapter.map { !UnanchoredMarks.isUnanchored(mark.anchor, in: $0) } ?? true }
    }

    func selectedAnchor() -> Anchor? {
        if let book = surface { return book.selectedAnchor() }
        guard let chapter, let s = selection else { return nil }
        // Words on another Bible's page are marked on NASB95's whole verses (BibleSwitcher.swift).
        if showsOtherBible { return wholeVerseAnchor(s) }
        return try? StudyActions.anchor(in: chapter, start: s.start, end: s.end, startOffset: s.startOffset, endOffset: s.endOffset)
    }

    /// What selected words dragged out of the chapter carry (to GoodNotes beside it, a note, Mail),
    /// and the Mac's ⌘C: everything Copy gives (ScriptureCopy). Nil for words that can't be quoted.
    /// On another Bible's page, its words and their reference (BibleSwitcher.swift).
    func quote(for s: Selection) -> CopiedText? {
        if showsOtherBible { return otherQuoted(s).map { CopiedText(plain: $0) } }
        guard let chapter, let anchor = try? StudyActions.anchor(in: chapter, start: s.start, end: s.end, startOffset: s.startOffset, endOffset: s.endOffset)
        else { return nil }
        return scriptureCopy(anchor, in: chapter) ?? CopiedText(plain: NoteMentions.quoted(anchor))
    }

    // MARK: Going to a passage

    /// "Rom 8:1–4" opens and selects the passage; anything that isn't a reference searches the Bible.
    func goTo(_ text: String) {
        let list = books.map { (name: $0.name, chapters: $0.chapters) }
        switch References.parse(text, books: list) {
        case .passage(let ref)?:
            show(ref)
        case .problem(let message)?:
            problem = message
        case nil:
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            searchQuery = text
            searching = true
        }
    }

    /// Today, in the reader's place.
    func showToday() {
        FeatureUse.count(.pageToday)
        showingPhoneTabs = false
        showingToday = true
        column = .content
    }

    func showPrayer(route: PrayerRoute? = nil) {
        FeatureUse.count(.pagePrayer)
        showingPhoneTabs = false
        showingToday = false
        prayerRoute = route
        showingPrayer = true
        column = .content
    }

    func clearPrayerFilter() { prayerRoute = nil }

    /// What the reader holds behind Today, by name: "Romans 8", or the book showing in its tab
    /// (idea 67: the notes beside Today are its).
    var readerPlaceName: String {
        if let book = currentBook { return Reading.short(book.info?.title ?? "your book", 26) }
        return "\(location.book) \(location.chapter)"
    }

    /// Today closed: the reader again, where it was.
    /// Back to reading from Today, Prayer or Memory (whichever the active tile has in front; their
    /// tabs stay open, decision 118).
    func leaveToday() {
        showingPhoneTabs = false
        if let front = tiles.activeFront, [Tiles.Tab.today, Tiles.Tab.prayer, Tiles.Tab.memory].contains(front) { showReading() }
        forgetPrayerRouteIfHidden()
        column = .content
    }

    /// The next or previous chapter, in the reader (from Today too).
    func goChapter(_ offset: Int) {
        showingToday = false
        go(offset)
        column = .content
    }

    /// The notes column: beside the chapter, or its own screen where the columns are one stack.
    func showNotes() {
        column = .detail
    }

    /// A new note on the selected words (on the highlight under them, if any), as Add note does.
    func noteOnSelection() {
        guard let anchor = selectedAnchor() else { return }
        let marks = marksOnSelection()
        let words = surface == nil ? selection.flatMap(otherQuoted) : nil
        guard newNote(on: anchor, highlightUID: (marks.first { $0.uid == targetMarkUID } ?? marks.first)?.uid) else { return }
        // From another Bible's page, the note on NASB95's verses begins with its words (BibleSwitcher.swift).
        if let words, var e = editing, e.noteUID == nil, e.body.isEmpty {
            e.body = words + "\n\n"
            editing = e
        }
    }

    /// Where you were before a jump to another chapter (a cross-reference, a search, the passage
    /// picker, a link, a note), for Back. Reading on chapter by chapter isn't a jump.
    struct Place: Equatable {
        var location: Location
        var selection: Selection?
        /// Where the reading was: the line at the top of the text (idea 65), so Back returns to it
        /// rather than to the chapter's top or the selection brought near the top. Nil at the top.
        var spot: ReadingSpot? = nil
        var search: SearchReturn? = nil
        /// "Romans 8:28" by the selection; without one, by the verse at the top it returns to.
        var label: String {
            if search != nil { return "Search" }
            return "\(location.book) \(location.chapter)" + (selection.map { ":\($0.start)" + ($0.end != $0.start ? "–\($0.end)" : "") }
                ?? spot.flatMap { $0.verse > 1 ? ":\($0.verse)" : nil } ?? "")
        }
        var historyLabel: String { search.map { "Search: “\($0.state.query)”" } ?? ReaderNavigation.face(label) }
    }
    var backStack: [Place] = []

    /// The line at the top of the reader: the verse there and how far into its text (UTF-16), kept
    /// with each Back entry. The text is laid out afresh on the way back (another width, size or
    /// option), so a place in the verse is kept rather than a scroll offset. View state for this
    /// window only, never synced (the walkthrough's "can stay local").
    struct ReadingSpot: Equatable {
        var verse: Int
        var offset: Int
        /// How much of that line was scrolled above the top edge (0–1 of its height), so the same
        /// layout comes back to the point, not a line off.
        var lineFraction: Double = 0
    }
    /// The chapter's top line as the text view last measured it (`ChapterTextView`'s `onSpot`, a
    /// moment after scrolling settles), with the chapter it was measured in. Not observed: it
    /// changes as the reader scrolls and nothing redraws for it.
    @ObservationIgnored private var measuredSpot: (location: Location, spot: ReadingSpot?)?
    /// Where Back asks the reader to scroll to, each time the token changes.
    var bibleSpot: ReadingSpot?
    var bibleSpotToken = 0

    /// From the reader: its top line now (nil at the chapter's top). It is the verse being read too
    /// (W1-09), whether or not a column follows it, never past the chapter's last verse.
    func readerScrolled(to spot: ReadingSpot?) {
        measuredSpot = (location, spot)
        var verse = spot?.verse ?? 1
        if let last = chapter?.verses.last?.number { verse = min(verse, last) }
        if readingVerse != verse { readingVerse = verse }
    }

    // MARK: Recent's places and Forward (lane reader-nav, W1-09 and W1-26)

    /// The line each recently read chapter was left at ("Book|chapter" → its spot), so its Recent
    /// chip reopens there. This device's view state, as `recent` is: written only when view settings
    /// are kept (never by a scratch copy), and only for the chapters `recent` holds.
    var recentSpots: [String: ReadingSpot] = [:]

    static func recentKey(_ place: Location) -> String { "\(place.book)|\(place.chapter)" }

    static func restoredRecentSpots(_ defaults: UserDefaults) -> [String: ReadingSpot] {
        guard let saved = defaults.dictionary(forKey: "recentVerses") as? [String: [Double]] else { return [:] }
        return saved.compactMapValues { v in
            v.count == 3 ? ReadingSpot(verse: Int(v[0]), offset: Int(v[1]), lineFraction: v[2]) : nil
        }
    }

    private func keepRecentSpot(of place: Location) {
        let key = Self.recentKey(place)
        let spot = measuredSpot.flatMap { $0.location == place ? $0.spot : nil }
        if let spot { recentSpots[key] = spot } else { recentSpots[key] = nil }
        let kept = Set((recent + [place]).map(Self.recentKey))
        recentSpots = recentSpots.filter { kept.contains($0.key) }
        guard writesViewKeys else { return }
        defaults.set(recentSpots.mapValues { [Double($0.verse), Double($0.offset), $0.lineFraction] }, forKey: "recentVerses")
    }

    /// Where Back has gone from, newest last, for Forward. Cleared by a new jump, as a browser's is;
    /// reading on chapter by chapter keeps it. This window's, in memory only, as Back is.
    var forwardStack: [Place] = []

    private var placeNow: Place? {
        guard chapter != nil else { return nil }
        return Place(location: location, selection: selection, spot: measuredSpot.flatMap { $0.location == location ? $0.spot : nil })
    }

    /// Forward to where Back left (`steps` at once from the history list).
    func goForward(steps: Int = 1) {
        guard steps >= 1, forwardStack.count >= steps else { return }
        if let now = placeNow { backStack.append(now) }
        // Every place passed over goes onto Back, so Back walks home through them.
        let passed = Array(forwardStack.suffix(steps))  // the nearest is last
        forwardStack.removeLast(steps)
        for place in passed.reversed().dropLast() { backStack.append(place) }
        go(to: passed[0])
    }

    /// Opens a place from Back's or Forward's list: its chapter, the words that were selected, then
    /// the line that was at the top.
    private func go(to place: Place) {
        showingToday = false
        if location != place.location { location = place.location }
        selection = place.selection
        revealToken += 1
        if let spot = place.spot {
            bibleSpot = spot
            bibleSpotToken += 1
        }
        column = .content
    }

    /// The card at this chapter's end (W1-75): the next chapter, and on one of today's plan readings
    /// Mark Read and the next reading, from the Today page's own snapshot of the plans.
    func endCard() -> ReaderNavigation.EndCard {
        let snapshot = pulse.todaySummary.snapshot
        let chapters = Dictionary(books.map { ($0.name, $0.chapters) }, uniquingKeysWith: { a, _ in a })
        let readings = snapshot.plans.filter { $0.removedAt == nil }.flatMap { plan -> [(plan: String, portion: Daily.Portion)] in
            // Its reading days and skipped days, as Today counts them (lane Plan reading days).
            let schedule = ReadingSchedule(plan: plan, skipped: snapshot.skips[plan.uid] ?? [])
            let status = Daily.status(plan, today: today, reads: snapshot.reads, chapters: chapters, schedule: schedule)
            return (status.portion + status.catchUp).map { (plan: plan.name, portion: $0) }
        }
        let read = isReadToday
        return ReaderNavigation.endCard(here: location, next: neighbour(1), readings: readings, readToday: { [location] in $0 == location && read })
    }

    /// Mark Read from the card at a chapter's end: marks, never takes back (a second tap, or a card
    /// behind a read made on another device, leaves today's reading as it is).
    func markReadToday() {
        guard historyReturnToNow() else { return }
        guard !isReadToday else { return }
        do {
            try actions.markRead(book: location.book, chapter: location.chapter, today: today, read: true)
            message = "\(location.book) \(location.chapter) read today"
            changed()
        } catch { report(error) }
    }

    /// The reader's top line in this chapter as last measured (stepping through Bibles keeps its verse).
    var readerTopSpot: ReadingSpot? { measuredSpot.flatMap { $0.location == location ? $0.spot : nil } }

    private func rememberPlace() {
        guard chapter != nil else { return }
        let spot = measuredSpot.flatMap { $0.location == location ? $0.spot : nil }
        let here = Place(location: location, selection: selection, spot: spot)
        if backStack.last != here { backStack.append(here) }
        if backStack.count > 30 { backStack.removeFirst(backStack.count - 30) }
        // A new jump: Forward's places are behind it now (W1-26).
        forwardStack.removeAll()
    }

    func rememberSearch(_ search: SearchReturn) {
        guard let now = placeNow else { return }
        var entry = backStack.last?.search != nil ? backStack.removeLast() : now
        if entry.search == nil, backStack.last != now { backStack.append(now) }
        entry.search = search
        backStack.append(entry)
        if backStack.count > 30 { backStack.removeFirst(backStack.count - 30) }
        forwardStack.removeAll()
    }

    /// Closed Search tabs become their chapters; a later Search starts a new return chain.
    private func forgetSearchReturns() {
        var places: [Place] = []
        for var place in backStack {
            if place.search?.tab != nil { place.search = nil }
            if places.last != place { places.append(place) }
        }
        backStack = places
    }

    /// A chapter chosen from a list (the sidebar's books and Recent, a note's way back to its words):
    /// a jump, so Back returns from it as from the picker or a link. `toReader` brings the reader
    /// forward (on iPhone, from the sidebar); the open note's own button leaves the note showing.
    /// `resuming` (a Recent chip): at the line the chapter was left at, if it wasn't its top (W1-09).
    func jump(to place: Location, toReader: Bool = true, resuming: Bool = false) {
        // The Bible's page forward wherever it is, opened when closed (decision 118).
        if !bibleOnScreen { showBible() }
        if location != place {
            rememberPlace()
            location = place
            if resuming, let spot = recentSpots[Self.recentKey(place)] {
                bibleSpot = spot
                bibleSpotToken += 1
            }
        }
        guard toReader else { return }
        showingToday = false
        column = .content
    }

    /// Back to where you were before the last jump, with the words you had selected.
    /// `steps` at once from Back's list; where it leaves goes onto Forward (W1-26).
    func goBack(steps: Int = 1) {
        guard steps >= 1, backStack.count >= steps else { return }
        let passed = Array(backStack.suffix(steps))  // the nearest is last
        backStack.removeLast(steps)
        var target = passed[0]
        if let search = target.search {
            if returnToSearch(search) { return }
            // A closed Search falls back to its chapter, using that entry too.
            target.search = nil
            if backStack.last == target { backStack.removeLast() }
        }
        if let now = placeNow { forwardStack.append(now) }
        for place in passed.dropFirst().reversed() where place.search == nil { forwardStack.append(place) }
        // The selection, then the line that was at the top (after the selection, so it wins).
        go(to: target)
    }

    enum PassageOrigin { case search }

    func show(_ ref: PassageRef, from origin: PassageOrigin? = nil) {
        showingPhoneTabs = false
        invalidateHandwritingReveal()
        closeWordStudyPopup()
        let search = origin == .search ? searchReturn() : nil
        if let search { rememberSearch(search) }
        // A passage opened from a book, the Library or a page, with the Bible behind or closed: its
        // tab comes forward (decision 118; Codex, branch round 1).
        if search != nil || !bibleOnScreen { showBible() }
        if location != Location(book: ref.book, chapter: ref.chapter) {
            if search == nil { rememberPlace() }
            location = Location(book: ref.book, chapter: ref.chapter)
        }
        if let verse = ref.verse, let chapter {
            let last = chapter.verses.last?.number ?? verse
            let end = ref.endChapter != nil ? last : min(ref.endVerse ?? verse, last)
            selection = Selection(start: min(verse, last), end: end)
            if ref.endChapter != nil { message = "\(ref.formatted) continues in the next chapter" }
        }
        revealToken += 1
        // Into the reader: a passage opened from search, a link or a reference never leaves Today
        // showing in its place.
        showingToday = false
        column = .content
    }

    // MARK: Writing

    /// Replacing the note in the editor would lose its unsaved words: say so instead (as the close
    /// button does). Opening the same note again is fine.
    func canReplaceEditor(with id: String? = nil, then: (@MainActor () -> Void)? = nil) -> Bool {
        if recoveredPageWaits() { return false }  // w1-launch-sermon: a page recovered at launch is the box until it shows (LaunchBox.swift)
        // The drawing box goes into the open note. On iPad the chapter stays usable beside it
        // (DrawingBeside), so another note can't take the editor until the drawing is done.
        // A study board's box writes into no note: its page is saved and the box closed, and the note opens.
        if drawing?.boardUID != nil, id == nil || editing?.id != id {
            guard saveAndCloseOpenBox(said: nil) else { return false }
        }
        if drawing != nil, id == nil || editing?.id != id {
            problem = "Close the drawing box first (Done): it writes into the open note"
            return false
        }
        guard let e = editing, e.isUnsaved, e.id != id else { return true }
        // Lane S2 step 2: the open note saves itself rather than asking; a draft, versions to choose
        // between or a save that fails still stop it, its words kept open, and ask what to do
        // (EditorReplace.swift; W1-36: no more OK-only alert). `then` runs after Save or Discard.
        if autosaveNote(quietly: true, keepingTyped: false) { return true }
        askToReplaceEditor(e, then: then)
        column = .detail
        return false
    }

    /// The iPad's drawing box, open beside the tiles (DrawingBeside); the Mac's is a sheet over them.
    static func boxBesideWrites(_ drawing: DrawingRequest?) -> Bool {
        #if os(iOS)
        // A study board's box is in the board (StudyBoardWriting.swift): the Notes column keeps its own pages.
        return drawing != nil && drawing?.boardUID == nil
        #else
        // The Mac's box is a sheet over the window, except a sermon's or a leaf's, in its tab with the app beside it.
        return drawing?.sermonUID != nil || drawing?.leafTab != nil
        #endif
    }

    /// Lane S2 step 2 (the author, 2026-10-23: "auto-save sermons/all notes"): the open note's typed
    /// words saved by themselves, 30 seconds after typing pauses (NoteEditorView), when the app goes
    /// to the background, and before the editor closes or takes another note. Never a draft from
    /// Claude or a note with versions to choose between (another version arriving meanwhile stops
    /// it: noticeOtherVersions), never an empty note, never while the drawing box is open on it (the
    /// box saves the note with its page). `quietly`: no message either way, a failure kept in
    /// `noteSaveProblem` for the editor's status. True when nothing is left unsaved.
    @discardableResult
    func autosaveNote(id: String? = nil, quietly: Bool = true, keepingTyped: Bool = true) -> Bool {
        guard let e = editing, id == nil || e.id == id else { return false }
        guard e.isUnsaved else { return true }
        noticeOtherVersions()
        guard drawing == nil, !recoveredPageWaits(saying: false),  // w1-launch-sermon: as while the box is open (LaunchBox.swift)
              e.draftUID == nil, editing?.otherHeads.isEmpty == true,
              !e.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if !quietly {
                problem = e.draftUID != nil ? "Accept or discard the draft first"
                    : editing?.otherHeads.isEmpty == false ? "Choose between the note's versions first"
                    : "Save or discard your changes to the open note first"
            }
            return false
        }
        let (said, wrong) = (message, problem)
        save(keepingTyped: keepingTyped)
        let kept = editing.map { !$0.isUnsaved } ?? false
        noteSaveProblem = kept ? nil : problem
        if quietly {
            message = said
            problem = wrong
        }
        return kept
    }

    @discardableResult
    func newNote(on anchor: Anchor, highlightUID: String? = nil) -> Bool {
        guard historyReturnToNow() else { return false }
        guard canReplaceEditor(then: { [weak self] in _ = self?.newNote(on: anchor, highlightUID: highlightUID) }) else { return false }
        // A note on a highlight starts in the highlight's notebook, as on the web.
        let mark = highlightUID.flatMap { actions.mark($0) }
        editing = Editing(anchor: anchor, highlightUID: highlightUID, body: "", original: "",
                          notebookUID: mark?.notebookUID ?? filingNotebookUID, tags: mark.map { actions.tags(of: $0.uid).map(\.name) } ?? [])
        column = .detail
        return true
    }

    @discardableResult
    func newNoteWithoutPassage() -> Bool {
        // A leaf's page live in its tab finishes too (Done's rules, its tab closing), as a page in the sheet does:
        // parked, its tab in front would open its box again at once and the new note's editor would stay one line.
        if drawing != nil {
            noPassageQueued = true
            activeDrawing?.finishForNoPassage += 1
            return true
        }
        FeatureUse.count(.noPassage)
        return newNote(on: .noPassage())
    }

    func openQueuedNoPassage() {
        guard noPassageQueued, drawing == nil else { return }
        noPassageQueued = false
        _ = newNoteWithoutPassage()
    }

    /// Opens a note from the list: its chapter in the reader, and the note in the editor.
    func reveal(_ note: Note) {
        invalidateHandwritingReveal()
        // A sermon's page: the sermon becomes the one you're in, and the page opens (open(_:)).
        if note.anchor.isSermonPage {
            open(note)
            return
        }
        if note.anchor.isNoPassage { open(note); return }
        if !note.anchor.isScripture {
            revealInBook(note.anchor)
            open(note)
            return
        }
        if location != Location(book: note.book, chapter: note.chapter) {
            rememberPlace()
            location = Location(book: note.book, chapter: note.chapter)
        }
        selection = Selection(start: note.start, end: note.end, startOffset: note.startOffset, endOffset: note.endOffset)
        revealToken += 1
        showingToday = false
        open(note)
    }

    /// A typed passage ("Rom 8", "Romans", "Rom 8:1-4") searches for what overlaps it rather than for words.
    struct PassageQuery {
        var book: String
        var chapters: ClosedRange<Int>?
        var verses: ClosedRange<Int>?
        var firstVerse: Int? = nil
        var lastVerse: Int? = nil
        func overlaps(_ anchor: Anchor) -> Bool {
            guard anchor.resource == StudyBible.id, anchor.book == book else { return false }
            for number in anchor.chapter...max(anchor.chapter, anchor.endChapter ?? anchor.chapter) {
                let start = number == anchor.chapter ? anchor.start : 1
                let end = number == anchor.chapter ? anchor.end : (number == anchor.endChapter ? anchor.endVerse ?? 1 : Int.max)
                if overlaps(anchor.book, number, start, end) { return true }
            }
            return false
        }
        func overlaps(_ book: String, _ chapter: Int, _ start: Int, _ end: Int) -> Bool {
            guard book == self.book else { return false }
            guard let chapters else { return true }
            guard chapters.contains(chapter) else { return false }
            if chapter == chapters.lowerBound, let firstVerse, end < firstVerse { return false }
            if chapter == chapters.upperBound, let lastVerse, start > lastVerse { return false }
            guard let verses else { return true }
            return start <= verses.upperBound && end >= verses.lowerBound
        }
    }

    func passageQuery(_ text: String) -> PassageQuery? {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, !q.contains("\""), !q.hasPrefix("#"), q.split(separator: " ").count <= 4,
              case .passage(let ref)? = References.parse(q, books: books.map { (name: $0.name, chapters: $0.chapters) }) else { return nil }
        // A book's name alone ("Romans") means the whole book.
        if !q.contains(where: \.isNumber) { return PassageQuery(book: ref.book, chapters: nil, verses: nil) }
        if let endChapter = ref.endChapter { return PassageQuery(book: ref.book, chapters: ref.chapter...max(ref.chapter, endChapter), verses: nil, firstVerse: ref.verse, lastVerse: ref.endVerse) }
        return PassageQuery(book: ref.book, chapters: ref.chapter...ref.chapter, verses: ref.verse.map { $0...max($0, ref.endVerse ?? $0) })
    }

    /// The notebooks and tags still in use (a removed one leaves its items unfiled or untagged).
    private var liveNotebookNames: [String: String] {
        Dictionary(actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    /// What the lists need of every note and highlight, fetched once after each change to the
    /// study (a sync's included: it calls `changed()`), never note by note. Plain values, so
    /// nothing here outlives a record.
    struct Lookup {
        /// Each note's current words, when they were written, and how many heads it has (two or
        /// more: edited on two devices).
        var words: [String: (body: String, written: Date, heads: Int)] = [:]
        var tags: [String: [(uid: String, name: String)]] = [:]
        /// Live notebooks' names by uid.
        var notebooks: [String: String] = [:]
        /// His words for each corrected drawing's handwriting (idea 56, HandwritingIndex.swift).
        var corrections: [String: String] = [:]
        /// Labels of live loop marks by immutable drawing UID, including the user's corrections.
        var markWords: [String: String] = [:]
        /// Each note's head revision's uid (search by meaning keys a note's vector by it).
        var heads: [String: String] = [:]
        /// Every live tag's name (the editor's tag menu), fetched once with the rest.
        var tagNames: [String] = []
    }
    @ObservationIgnored private var lookupCache: (revision: Int, lookup: Lookup)?
    // Kept until what they're made from changes, so no redraw reads the study for them (lane
    // speed-audit, 2026-11-05). The open note's pages (HandwritingExport.swift), the writing
    // inventory (HandwritingSearch.swift), the lists' notes and highlights per filter, and what a
    // search finds in each note's handwriting (HandwritingIndex.swift).
    @ObservationIgnored var editorPagesCache: (key: String, pages: [(String, DrawingData?)])?
    @ObservationIgnored var handwritingInventoryCache: (key: String, inventory: HandwritingInventory)?
    /// The stamp of the search's own answers (corrections, reference choices) when the kept inventory
    /// was read: a change of them reads it fresh even for a shown search (`handwritingInventoryKept`).
    @ObservationIgnored var handwritingInventoryAnswers: String?
    /// Moved when the quiet moment read the handwriting inventory fresh (`refreshHandwritingInventory`):
    /// a search shown while the writing changes follows it (lane speed-audit-4).
    var handwritingInventoryEpoch = 0
    /// Moved when the quiet moment read the questions or the related index again (`refreshQuestions`,
    /// `refreshRelatedIndex`): Today's lists and the editor's related list follow it (lane speed-audit-4).
    var keptReadsEpoch = 0
    /// Moved when the sidebar's count of missing drawings, read a moment after a change, came out different.
    var missingDrawingsEpoch = 0
    @ObservationIgnored var missingDrawingsReadComing = false
    /// Moved when the sidebar's counts, read a moment after a change, came out different (`railCount`).
    var railCountsEpoch = 0
    @ObservationIgnored var railCountsReadComing = false
    @ObservationIgnored var sermonRailMemo: (stamp: String, cards: [SermonCard])?
    nonisolated static let missingDrawingsPause: Duration = .milliseconds(600)
    @ObservationIgnored private var listCache: (key: String, notes: [(filter: NoteFilter, notes: [Note])], marks: [(filter: NoteFilter, marks: [Mark])]) = ("", [], [])
    @ObservationIgnored var handwritingMatchCache: (key: String, found: [String: (drawingUID: String, line: HandwritingReading.Line?, text: String, corrected: Bool)?]) = ("", [:])
    /// Everything a kept read of the study depends on: this window's revisions, and every save in
    /// any context and every arrival of writing (LeafMigrationCache.saves), so a save made without
    /// `changed()` or `pageChanged` (an op, a test, a background context) drops what was kept.
    var studyStamp: String { "\(revision)|\(writingRevision)|\(inkRevision)|\(LeafMigrationCache.saves(for: context))" }
    /// What a kept read of these entities follows: their saves in any context, the saves the
    /// notification didn't name, every arrival of writing (LeafMigrationCache.stamp), and the history
    /// mode (a read as of a time). A save of anything else keeps the read (lane speed-audit-3: every
    /// save, a reading place's or a highlight's, dropped Today's questions and the cards' previews).
    func stamp(of entities: [String], prefixed: String? = nil) -> String {
        LeafMigrationCache.stamp(of: entities, prefixed: prefixed, for: context) + "|\(syncImports)|" + historyMode.key
    }
    /// The stamp of the study's writing (what the leaf caches read): the inventory, the cards' previews.
    var writingStamp: String { "\(writingRevision)|\(inkRevision)|" + stamp(of: Self.writingEntities) }
    static let writingEntities = Array(LeafMigrationCache.reads).sorted()
    /// `writingStamp` for a note's card: a stroke on a printed page (ink on its words, a room, a margin
    /// section) moves neither, so what shows of a note's handwriting isn't read again for each one.
    var notePictureStamp: String {
        "\(leavesRevision)|" + LeafMigrationCache.stamp(of: Self.writingEntities, for: context, leavingOutPageStrokes: true) + "|" + historyMode.key
    }
    /// What the lists are made from: the study, the handwriting read so far, the mentions settled.
    var listKey: String { "\(studyStamp)|\(handwritingIndex?.version ?? -1)|\(mentionWordsSettled)" }

    func lookup() -> Lookup {
        if let cached = lookupCache, cached.revision == revision { return cached.lookup }
        let flags = Questions.resolvedFlags(actions.fetch(QuestionFlag.self)).filter { $0.kind == "ink" && $0.removedAt == nil }
        let markWords = Dictionary(grouping: flags, by: \.drawingUID).mapValues { $0.map(\.wordLabel).joined(separator: "\n") }
        let heads = actions.currentHeads()
        let fresh = Lookup(words: heads.mapValues { ($0.body, $0.written, $0.heads) }, tags: actions.tagsByItem(), notebooks: liveNotebookNames,
                           corrections: actions.handwritingCorrections().mapValues(\.text), markWords: markWords,
                           heads: heads.mapValues(\.uid), tagNames: actions.fetch(Tag.self).filter { $0.deletedAt == nil }.map(\.name))
        lookupCache = (revision, fresh)
        return fresh
    }

    func handwritingCorrectionsLookup() -> [String: String] { lookup().corrections }

    /// The notes a filter shows, in its order, kept per filter until the study changes (`listKey`):
    /// All notes' body asked for them, for the views' counts and for the sermon groups, three to
    /// five passes over the study at every keystroke in its search (lane speed-audit). The view
    /// ("Notes", "All") doesn't change which notes match, so one entry serves both.
    func allNotes(_ given: NoteFilter? = nil) -> [Note] {
        let filter = given ?? self.filter
        var key = filter; key.view = filter.view == "Highlights" ? "Highlights" : "Notes"
        // Unsaved rows in the context aren't in the stamp's reach: read fresh, keep nothing.
        let keeps = !context.hasChanges
        if listCache.key != listKey { listCache = (listKey, [], []) }
        if keeps, let kept = listCache.notes.first(where: { $0.filter == key }) { return kept.notes }
        let order = bookOrder
        let notes = notesMatching([filter])[0]
            .sorted { a, b in
                filter.sort == "canon"
                    ? (order[a.note.book] ?? 99, a.note.chapter, a.note.start, a.note.startOffset)
                        < (order[b.note.book] ?? 99, b.note.chapter, b.note.start, b.note.startOffset)
                    : a.edited > b.edited
            }
            .map(\.note)
        if keeps {
            if listCache.notes.count >= 8 { listCache.notes.removeFirst() }
            listCache.notes.append((key, notes))
        }
        return notes
    }

    /// How many passes over the notes or the highlights the lists' search has made. Ask my notes
    /// gave it a question one word at a time, a pass over each for every word, on the main actor
    /// (wol-1015-ask-search-scans); tests count them.
    @ObservationIgnored private(set) var studyScans = 0

    /// The notes each filter shows (unsorted), with when each was last edited, from one pass over
    /// the study: a note's words to search (typed, on its pages, its handwriting as read or
    /// corrected, its marks' labels, title, notebook, tags and highlight style) are put together
    /// once however many filters look in them, and each filter's words are read once.
    func notesMatching(_ filters: [NoteFilter]) -> [[(note: Note, edited: Date)]] {
        _ = revision
        var out = Array(repeating: [(note: Note, edited: Date)](), count: filters.count)
        guard filters.contains(where: { $0.view != "Highlights" }) else { return out }
        studyScans += 1
        let lookup = lookup()
        // A drawing read in the background may now match the words searched for.
        if filters.contains(where: { !$0.query.isEmpty }) { _ = handwritingIndex?.version }
        let testament = Dictionary(books.map { ($0.name, $0.testament) }, uniquingKeysWith: { a, _ in a })
        let notebooks = liveNotebookNames
        let plans = filters.map { (filter: $0, since: $0.since(), until: $0.until(), passage: passageQuery($0.wordsQuery), terms: $0.terms) }
        // A passage finds the notes on it and those whose words name it, as the chapter's list shows them.
        let mentions = plans.contains { $0.passage != nil } ? noteMentions() : [:]
        let marks = Dictionary(actions.liveMarks().map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }) {
            let filed = note.notebookUID.flatMap { notebooks[$0] != nil ? $0 : nil }
            let tags = lookup.tags[note.uid] ?? []
            let current = lookup.words[note.uid]
            let edited = current?.written ?? note.createdAt
            var searchable: String?  // the note's words, folded, put together when a filter first needs them
            for (i, plan) in plans.enumerated() {
                let filter = plan.filter
                if filter.view == "Highlights" || !filter.highlightNames.isEmpty || !filter.meaning.isEmpty { continue }
                if filter.book == "unplaced" {
                    guard note.anchor.isNoPassage, attachments(of: note.uid).isEmpty else { continue }
                } else {
                    guard filter.bookMatches(note.book, testament: testament[note.book], resource: note.resource)
                        || attachments(of: note.uid).contains(where: { filter.bookMatches($0.book, testament: testament[$0.book], resource: $0.resource) }) else { continue }
                }
                if filter.notebookUID == "unfiled" ? filed != nil : !filter.notebookUID.isEmpty && filed != filter.notebookUID { continue }
                if !filter.tagUID.isEmpty, !tags.contains(where: { $0.uid == filter.tagUID }) { continue }
                // Typed, handwritten or both (idea 58), from its saved words.
                guard filter.contentMatches(current?.body ?? "") else { continue }
                let when = filter.dateField == "created" ? note.createdAt : edited
                if let since = plan.since, when < since { continue }
                if let until = plan.until, when >= until { continue }
                if let passage = plan.passage {
                    // A passage means the Bible's verses (AGENTS.md): a commentary's John 3 page has book
                    // "John" and chapter 3 too. A note naming the passage in its words still counts.
                    guard passage.overlaps(note.anchor)
                            || (mentions[note.uid] ?? []).contains(where: { passage.overlaps($0.book, $0.chapter, $0.start, $0.end) }) else { continue }
                } else if !plan.terms.isEmpty {
                    let words = searchable ?? noteSearchable(note, body: current?.body ?? "", filed: filed, tags: tags,
                                                             mark: note.highlightUID.flatMap { marks[$0] }, notebooks: notebooks, lookup: lookup)
                    searchable = words
                    guard plan.terms.allSatisfy({ words.contains($0) }) else { continue }
                }
                out[i].append((note, edited))
            }
        }
        return out
    }

    /// Highlights narrowed by the same filter as the notes, and by colour or palette.
    func allHighlights(_ given: NoteFilter? = nil) -> [Mark] {
        let filter = given ?? self.filter
        // Kept as `allNotes` keeps its lists: "Highlights" and "All" show the same highlights.
        var key = filter; key.view = filter.view == "Notes" ? "Notes" : "All"
        let keeps = !context.hasChanges
        if listCache.key != listKey { listCache = (listKey, [], []) }
        if keeps, let kept = listCache.marks.first(where: { $0.filter == key }) { return kept.marks }
        let order = bookOrder
        let marks = highlightsMatching([filter])[0].sorted { a, b in
            filter.sort == "canon"
                ? (order[a.book] ?? 99, a.chapter, a.start, a.startOffset) < (order[b.book] ?? 99, b.chapter, b.start, b.startOffset)
                : a.updatedAt > b.updatedAt
        }
        if keeps {
            if listCache.marks.count >= 8 { listCache.marks.removeFirst() }
            listCache.marks.append((key, marks))
        }
        return marks
    }

    /// The highlights each filter shows (unsorted), from one pass over them, as `notesMatching`.
    func highlightsMatching(_ filters: [NoteFilter]) -> [[Mark]] {
        _ = revision
        var out = Array(repeating: [Mark](), count: filters.count)
        guard filters.contains(where: { $0.view != "Notes" || !$0.highlightNames.isEmpty || !$0.meaning.isEmpty }) else { return out }
        studyScans += 1
        let lookup = lookup()
        let testament = Dictionary(books.map { ($0.name, $0.testament) }, uniquingKeysWith: { a, _ in a })
        let notebooks = liveNotebookNames
        let meaningNames = Dictionary(grouping: actions.meaningVersions(), by: \.meaningUID).mapValues { $0.map { NoteFilter.fold($0.name) } }
        let plans = filters.map { (filter: $0, since: $0.since(), until: $0.until(), passage: passageQuery($0.wordsQuery), terms: $0.terms) }
        for mark in actions.liveMarks() {
            let filed = mark.notebookUID.flatMap { notebooks[$0] != nil ? $0 : nil }
            let tags = lookup.tags[mark.uid] ?? []
            var searchable: String?
            for (i, plan) in plans.enumerated() {
                let filter = plan.filter
                if filter.view == "Notes" && filter.highlightNames.isEmpty && filter.meaning.isEmpty { continue }
                guard filter.bookMatches(mark.book, testament: testament[mark.book], resource: mark.resource) else { continue }
                if filter.notebookUID == "unfiled" ? filed != nil : !filter.notebookUID.isEmpty && filed != filter.notebookUID { continue }
                if !filter.color.isEmpty, mark.color != filter.color { continue }
                if !filter.palette.isEmpty, !actions.paletteMatches(filter.palette, mark: mark) { continue }
                if !filter.meaning.isEmpty, filter.meaning == "none" ? mark.meaningUID != nil : mark.meaningUID != filter.meaning { continue }
                if !filter.highlightNames.isEmpty {
                    let names = mark.meaningUID.flatMap { meaningNames[$0] } ?? []
                    guard filter.highlightNames.allSatisfy({ wanted in names.contains { $0 == wanted } }) else { continue }
                }
                if !filter.tagUID.isEmpty, !tags.contains(where: { $0.uid == filter.tagUID }) { continue }
                let when = filter.dateField == "created" ? mark.createdAt : mark.updatedAt
                if let since = plan.since, when < since { continue }
                if let until = plan.until, when >= until { continue }
                if let passage = plan.passage {
                    guard mark.resource == StudyBible.id && passage.overlaps(mark.book, mark.chapter, mark.start, mark.end) else { continue }
                } else if !plan.terms.isEmpty {
                    let words = searchable ?? highlightSearchable(mark, filed: filed, tags: tags, notebooks: notebooks)
                    searchable = words
                    guard plan.terms.allSatisfy({ words.contains($0) }) else { continue }
                }
                out[i].append(mark)
            }
        }
        return out
    }

    /// A note's words to search, folded: the note, its words (the words on its drawings' pages too,
    /// and the handwriting on them as read on this device or as he corrected it, idea 56; typed
    /// words without the drawings' link markup), its marks' labels, notebook, tags, title and the
    /// name of its highlight's style. The notes list's search and Ask's snapshot both use it.
    private func noteSearchable(_ note: Note, body: String, filed: String?, tags: [(uid: String, name: String)], mark: Mark?,
                                notebooks: [String: String], lookup: Lookup) -> String {
        let extras = [filed.flatMap { notebooks[$0] } ?? "", mark?.presetName ?? "", mark.flatMap { HighlightStyle.named($0.style)?.label } ?? ""]
            + tags.map { "#" + $0.name } + [note.title]
        return NoteFilter.searchable(reference: note.anchor.reference, quote: note.anchor.fullQuote,
                                     body: DrawingFormat.typedWords(of: body) + drawingWords(in: body, note: note) + "\n" + searchedHandwriting(note, body: body).map(\.words.text).joined(separator: "\n")
                                        + "\n" + DrawingFormat.references(in: body).compactMap { lookup.markWords[$0] }.joined(separator: "\n"),
                                     extras: extras)
    }

    /// All live marks' meaning labels, computed in a single pass per Mark/MarkVersion/MeaningVersion change.
    @ObservationIgnored private var meaningAllCache: (stamp: String, names: [String: String])?
    func meaningName(_ mark: Mark) -> String? {
        if let page = historyPage { return page.marks.first { $0.snapshot.uid == mark.uid }?.meaning }
        _ = revision
        let stamp = LeafMigrationCache.stamp(of: ["Mark", "MarkVersion", "MeaningVersion"], for: context) + "|\(LeafMigrationCache.remoteChanges)"
        if let cached = meaningAllCache, cached.stamp == stamp, !context.hasChanges {
            return cached.names[mark.uid]
        }
        let meanings = actions.meaningVersions(), versions = actions.fetch(MarkVersion.self)
        let versionsByMark = Dictionary(grouping: versions, by: \.markUID)
        var names: [String: String] = [:]
        for row in actions.liveMarks() {
            if let name = actions.shownMeaning(row, meanings: meanings, versions: versionsByMark[row.uid] ?? [])?.name {
                names[row.uid] = name
            }
        }
        if !context.hasChanges { meaningAllCache = (stamp, names) }
        return names[mark.uid]
    }
    func highlightDescription(_ mark: Mark) -> String {
        meaningName(mark) ?? (mark.presetName.isEmpty
            ? "\(HighlightStyle.named(mark.style)?.label ?? mark.style), \(mark.color)"
            : mark.presetName)
    }

    /// A highlight's words to search, folded: its words, notebook, style and tags.
    private func highlightSearchable(_ mark: Mark, filed: String?, tags: [(uid: String, name: String)], notebooks: [String: String]) -> String {
        NoteFilter.searchable(reference: mark.anchor.reference, quote: mark.quote, body: "",
                              extras: [filed.flatMap { notebooks[$0] } ?? "", mark.presetName, HighlightStyle.named(mark.style)?.label ?? ""]
                                + tags.map { "#" + $0.name })
    }

    /// What Ask my notes' search reads of the study, as plain values (no records): each live note's
    /// and highlight's words folded as the notes list's search folds them, where it is and when it
    /// was last written, and each prayer's words. Read once after each change to the study (or to
    /// the handwriting read in the background), then matched on a worker for every question
    /// (wol-1016-ask-search-worker, `AskRetrieval.match`).
    struct SearchSnapshot: Sendable {
        struct Item: Sendable {
            var uid: String
            var resource: String
            var book: String
            var chapter: Int
            var start: Int
            var end: Int
            var when: Date
            var words: String
            /// The passages a note's words name: a passage finds them too, as the chapter's list shows them.
            var mentions: [Daily.Passage] = []
        }
        struct Prayer: Sendable {
            var id: String
            var noteUID: String?
            var when: Date
            var words: String
        }
        var notes: [Item] = []
        var highlights: [Item] = []
        var prayers: [Prayer] = []
    }
    @ObservationIgnored private var searchSnapshotCache: (key: String, snapshot: SearchSnapshot)?

    /// The snapshot, read again only after the study or the handwriting read has changed: one pass
    /// over the notes and one over the highlights (`studyScans`), with the prayers.
    func searchSnapshot() -> SearchSnapshot {
        let key = "\(revision)|\(handwritingIndex?.version ?? -1)|\(mentionWordsSettled)"
        if let cached = searchSnapshotCache, cached.key == key { return cached.snapshot }
        studyScans += 2
        let lookup = lookup()
        let notebooks = liveNotebookNames
        let mentions = noteMentions()
        let marks = actions.liveMarks()
        let byUID = Dictionary(marks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var snapshot = SearchSnapshot()
        for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }) {
            let filed = note.notebookUID.flatMap { notebooks[$0] != nil ? $0 : nil }
            let current = lookup.words[note.uid]
            let words = noteSearchable(note, body: current?.body ?? "", filed: filed, tags: lookup.tags[note.uid] ?? [],
                                       mark: note.highlightUID.flatMap { byUID[$0] }, notebooks: notebooks, lookup: lookup)
            snapshot.notes.append(.init(uid: note.uid, resource: note.resource, book: note.book, chapter: note.chapter, start: note.start,
                                        end: note.end, when: current?.written ?? note.createdAt, words: words, mentions: mentions[note.uid] ?? []))
        }
        for mark in marks {
            let filed = mark.notebookUID.flatMap { notebooks[$0] != nil ? $0 : nil }
            let words = highlightSearchable(mark, filed: filed, tags: lookup.tags[mark.uid] ?? [], notebooks: notebooks)
            snapshot.highlights.append(.init(uid: mark.uid, resource: mark.resource, book: mark.book, chapter: mark.chapter, start: mark.start,
                                             end: mark.end, when: mark.updatedAt, words: words))
        }
        for prayer in actions.allPrayers() {
            snapshot.prayers.append(.init(id: prayer.id, noteUID: prayer.note?.uid, when: prayer.answeredOn ?? prayer.since,
                                          words: NoteFilter.searchable(reference: "", quote: "", body: StudyNotesSearch.words(of: prayer), extras: [])))
        }
        searchSnapshotCache = (key, snapshot)
        return snapshot
    }

    /// How many items a filter shows (a saved filter's live count in the sidebar).
    func count(_ filter: NoteFilter) -> Int { keptCount(filter, notesOnly: false) }
    func noteCount(_ filter: NoteFilter) -> Int { keptCount(filter, notesOnly: true) }

    /// The counts the sidebar shows (Notes, each notebook, tag and saved filter), kept until the
    /// study changes (`revision`, which saves and synced changes move on): each was every note and
    /// highlight fetched and filtered again at every redraw of the sidebar, 50–100 ms on the author's
    /// study (0.88.0's profile).
    @ObservationIgnored private var keptCounts: (revision: String, entries: [(filter: NoteFilter, notesOnly: Bool, count: Int)]) = ("", [])

    private func keptCount(_ filter: NoteFilter, notesOnly: Bool) -> Int {
        let kept = "\(revision)|\(mentionWordsSettled)"
        if keptCounts.revision != kept { keptCounts = (kept, []) }
        if let kept = keptCounts.entries.first(where: { $0.filter == filter && $0.notesOnly == notesOnly }) { return kept.count }
        // Every count the sidebar asks for (Notes, each notebook, tag and saved filter) from one pass
        // over the notes and one over the highlights, the first time any is asked after a change:
        // each was its own pass, one per row per save (lane speed-audit).
        var filters = [NoteFilter()] + actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.map { NoteFilter(notebookUID: $0.uid, view: "All") }
            + actions.fetch(Tag.self).filter { $0.deletedAt == nil }.map { NoteFilter(tagUID: $0.uid, view: "All") } + actions.savedFilters().map(\.filter)
        if !filters.contains(filter) { filters.append(filter) }
        let notes = notesMatching(filters), marks = highlightsMatching(filters)
        for (i, f) in filters.enumerated() {
            for only in [true, false] where !keptCounts.entries.contains(where: { $0.filter == f && $0.notesOnly == only }) {
                keptCounts.entries.append((f, only, notes[i].count + (only ? 0 : marks[i].count)))
            }
        }
        return keptCounts.entries.first { $0.filter == filter && $0.notesOnly == notesOnly }?.count ?? 0
    }

    /// The rail's rows: the last count known at once, and the counts read again a moment after a change, so
    /// the press that made the change doesn't wait for every note and highlight to be filtered for the
    /// sidebar (lane speed-audit-12). Moved only when a count came out different.
    func railCount(_ filter: NoteFilter, notesOnly: Bool = false) -> Int {
        _ = railCountsEpoch
        if keptCounts.revision != "\(revision)|\(mentionWordsSettled)",
           let known = keptCounts.entries.first(where: { $0.filter == filter && $0.notesOnly == notesOnly }) {
            readRailCountsSoon()
            return known.count
        }
        return keptCount(filter, notesOnly: notesOnly)
    }

    private func readRailCountsSoon() {
        guard !railCountsReadComing else { return }
        railCountsReadComing = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: AppModel.missingDrawingsPause)
            guard let self else { return }
            self.railCountsReadComing = false
            let before = self.keptCounts.entries
            let moved = before.contains { self.keptCount($0.filter, notesOnly: $0.notesOnly) != $0.count }
            if moved { self.railCountsEpoch &+= 1 }
        }
    }

    // MARK: Organizing (Organizing.swift)

    /// The saved filter last applied, for Update and its name in the menu.
    var activeSavedFilterUID: String?

    func apply(_ saved: SavedFilter) {
        showAllNotes(saved.filter, savedFilterUID: saved.uid)
    }

    /// The notes column's All notes with `filter` (the sidebar's Notes, a notebook, a tag, a saved
    /// filter). The column shows an open note before All notes, and on the Mac Prayer's own column
    /// in its place, so a click there changed nothing on screen (the author, 2026-10-15: "I just click,
    /// nothing happens"). A saved note closes, as its × closes it, and Prayer gives way; a note with
    /// unsaved words stays open and says so, as × does. Returns whether All notes now shows.
    @discardableResult
    func showAllNotes(_ filter: NoteFilter = NoteFilter(), savedFilterUID: String? = nil) -> Bool {
        // The iPad's drawing box beside the tiles writes into the open note: it stays open, and the
        // Notes tab shows All notes under its line (NotesPane, lane S1).
        if let e = editing, !Self.boxBesideWrites(drawing), StudyBoards.placeName(e.anchor) == nil {
            guard !e.isUnsaved, drawing == nil else {
                problem = "Save or discard your note first: it has changes that aren't saved yet."
                column = .detail
                return false
            }
            editing = nil
        }
        #if os(macOS)
        showingPrayer = false
        #endif
        self.filter = filter
        activeSavedFilterUID = savedFilterUID
        showingAll = true
        column = .detail
        return true
    }

    func updateSavedFilter(_ saved: SavedFilter) {
        if save({ try actions.saveFilter(filter, named: saved.name) }) { message = "Updated “\(saved.name)”" }
    }

    func renameSavedFilter(_ saved: SavedFilter, to name: String) {
        save {
            let clash = actions.savedFilters().first { $0.uid != saved.uid && $0.name.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespaces)) == .orderedSame }
            if let clash { throw StudyActions.Problem.message("A saved filter named “\(clash.name)” already exists") }
            saved.name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            saved.updatedAt = .now
            try context.save()
        }
    }

    /// Select: the notes list as a checklist, and what a bulk change did (for Undo).
    var selecting = false
    var selectedItems: Set<StudyActions.Item> = []
    enum BulkChange {
        case filed([StudyActions.Item: String?])
        case tagged(Tag, [StudyActions.Item])
        case untagged(Tag, [StudyActions.Item])
    }
    var lastBulk: BulkChange?

    /// The card last clicked in Select, where a Shift-click's range starts.
    @ObservationIgnored private(set) var lastToggled: StudyActions.Item?

    /// A click on a card in Select chooses it (or takes it back); a Shift-click takes every card
    /// from the one clicked before to this one, in the list's order.
    func toggle(_ item: StudyActions.Item, extend: Bool = false, in order: [StudyActions.Item] = []) {
        if extend, let anchor = lastToggled, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: item) {
            selectedItems.formUnion(order[min(a, b)...max(a, b)])
        } else if selectedItems.contains(item) {
            selectedItems.remove(item)
        } else {
            selectedItems.insert(item)
        }
        lastToggled = item
    }

    func fileSelected(in notebook: Notebook?) {
        let items = Array(selectedItems)
        if save({ lastBulk = .filed(try actions.file(items, in: notebook)) }) { message = "Filed \(items.count) in \(notebook?.name ?? "Unfiled")" }
    }

    func tagSelected(_ name: String) {
        let items = Array(selectedItems)
        if save({ let r = try actions.tag(items, with: name); lastBulk = .tagged(r.tag, r.added) }) { message = "Tagged \(items.count) #\(name)" }
    }

    func untagSelected(_ tag: Tag) {
        let items = Array(selectedItems)
        if save({ lastBulk = .untagged(tag, try actions.untag(items, tag: tag)) }) { message = "Took #\(tag.name) off \(items.count)" }
    }

    /// Reverses the last bulk change: items back in the notebooks they came from; a tag added in
    /// bulk off only the items that didn't already have it.
    func undoBulk() {
        guard let change = lastBulk else { return }
        let done = save {
            switch change {
            case .filed(let before): try actions.refile(before)
            case .tagged(let tag, let added): _ = try actions.untag(added, tag: tag)
            case .untagged(let tag, let had): try actions.retag(had, tag: tag)
            }
        }
        if done {
            lastBulk = nil
            message = "Undone"
        }
    }

    /// The study document for what the notes list shows (or the cards selected).
    func studyDocument(title: String, fullVerses: Bool, includeMarks: Bool) -> StudyDocument {
        let picked = selecting && !selectedItems.isEmpty
        let notes = picked ? selectedItems.filter { $0.type == "note" }.compactMap { actions.note($0.uid) } : allNotes()
        let marks = picked ? selectedItems.filter { $0.type == "highlight" }.compactMap { actions.mark($0.uid) } : allHighlights()
        let notebook = filter.notebookUID.isEmpty ? nil : actions.fetch(Notebook.self).first { $0.uid == filter.notebookUID }
        let tag = filter.tagUID.isEmpty ? nil : actions.fetch(Tag.self).first { $0.uid == filter.tagUID }
        return StudyDocument.build(notes: notes, marks: marks, title: title, introduction: notebook?.introduction ?? tag?.introduction ?? "",
                                   fullVerses: fullVerses, includeMarks: includeMarks, actions: actions, library: library, bookOrder: bookOrder)
    }

    /// The document's usual title: the saved filter's name, the notebook, #tag, or Notes & highlights.
    var studyDocumentTitle: String {
        if let uid = activeSavedFilterUID, let saved = savedFilters().first(where: { $0.uid == uid }), saved.filter == filter { return saved.name }
        if let notebook = actions.fetch(Notebook.self).first(where: { $0.uid == filter.notebookUID }) { return notebook.name }
        if let tag = actions.fetch(Tag.self).first(where: { $0.uid == filter.tagUID }) { return "#" + tag.name }
        if filter.notebookUID == "unfiled" { return "Unfiled" }
        if let p = passageQuery(filter.query) { return p.chapters == nil ? p.book : filter.query }
        return "Notes & highlights"
    }

    /// A highlight's words selected in the reader.
    func revealMark(_ mark: Mark) {
        invalidateHandwritingReveal()
        if location != Location(book: mark.book, chapter: mark.chapter) { location = Location(book: mark.book, chapter: mark.chapter) }
        selection = Selection(start: mark.start, end: mark.end, startOffset: mark.startOffset, endOffset: mark.endOffset)
        targetMarkUID = mark.uid
        revealToken += 1
        showingToday = false
        column = .content
    }

    func setNotebook(_ uid: String?) {
        guard var e = editing else { return }
        if let noteUID = e.noteUID {
            do {
                try actions.file("note", noteUID, in: uid.flatMap { id in actions.fetch(Notebook.self).first { $0.uid == id } })
                changed()
            } catch { report(error) }
        } else {
            e.notebookUID = uid
            editing = e
        }
    }

    func addTag(_ name: String) {
        guard var e = editing, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let noteUID = e.noteUID {
            do {
                try actions.addTag(name, to: "note", noteUID)
                try context.save()
                changed()
            } catch { report(error) }
        } else if !e.tags.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            e.tags.append(name.trimmingCharacters(in: .whitespaces))
            editing = e
        }
    }

    func removeTag(_ tag: String) {
        guard historyReturnToNow() else { return }
        guard var e = editing else { return }
        if let noteUID = e.noteUID {
            for link in actions.fetch(Filing.self, #Predicate { $0.itemUID == noteUID && $0.removedAt == nil })
            where actions.fetch(Tag.self).first(where: { $0.uid == link.tagUID })?.name == tag {
                link.removedAt = .now
            }
            try? context.save()
            changed()
        } else {
            e.tags.removeAll { $0 == tag }
            editing = e
        }
    }

    func createNotebook(_ name: String) {
        do {
            let book = try actions.notebook(named: name)
            setNotebook(book.uid)
            changed()
        } catch { report(error) }
    }

    func open(_ note: Note) {
        // Live entry points may receive an obsolete physical copy from a list or editor.
        // Date-mode cards already carry projected values and must keep those values.
        var note = note
        if historyIsNow {
            do {
                guard let resolved = try actions.resolvedNote(note.uid) else { problem = "That note isn't on this device"; return }
                note = resolved
            } catch { report(error); return }
        }
        // The note the drawing box writes into, tapped in a list beside it (the iPad's tiles, lane S1):
        // read afresh it would drop a draft's edits and the box's typed words.
        if drawing != nil, editing?.noteUID == note.uid {
            message = "That note is open in the drawing box"
            return
        }
        // Already open with words not yet saved: keep them. Reading the note afresh from its saved
        // revisions would drop them without a word, a draft of it being accepted too (lane
        // sermon-passages' review: Back to writing replaced his edits to Claude's draft).
        if let e = editing, e.noteUID == note.uid, e.isUnsaved {
            column = .detail
            return
        }
        guard canReplaceEditor(with: note.uid, then: { [weak self] in self?.open(note) }) else { return }
        let heads = actions.heads(of: note.uid)
        let base = heads.first
        editing = Editing(noteUID: note.uid, anchor: note.anchor, baseUID: base?.uid, otherHeads: heads.dropFirst().map(\.uid),
                          body: base?.body ?? "", original: base?.body ?? "", title: note.title, savedTitle: note.title)
        // A page of a sermon still running: that's the sermon you're in, and its page shows when the
        // note closes. Not one ended here, or an old one found by a search (W1-81, SermonModel.swift).
        if let sermon = SermonRecord.sermonUID(of: note.resource), opensIntoSermon(sermon) { enterSermon(sermon) }
        column = .detail
    }

    /// Handwriting starts a note of its own on the selected words and opens the drawing box, its
    /// page starting with those verses on it (`DrawingTexts.versePage`, the author 2026-10-15 and
    /// 2026-10-17): each verse its own box, black at 14 points, its number beside it, a little room
    /// between them, and the passage's reference under the last. Untouched, the page is still blank
    /// to the box (`pageBlank`), as a sermon template's is: closing it saves nothing.
    func handwrite() {
        // A page being written in its leaf's tab parks for the new one (lane leaf-tabs, `beginLeafHandwriting`);
        // any other open box finishes first, as before.
        guard let anchor = selectedAnchor(), drawing == nil || drawing?.leafTab != nil else { return }
        if anchor.resource == StudyBible.id || Reading.BookID(resource: anchor.resource) != nil {
            beginLeafHandwriting(on: anchor)
            return
        }
        guard drawing == nil, newNote(on: anchor, highlightUID: actions.marks(on: anchor, in: unanchoredChapter).first?.uid) else { return }
        drawing = DrawingRequest()
    }

    /// The selected words a handwritten page takes, verse by verse (PagePassage): whole verses when
    /// whole verses are selected, the first and last cut where the selection is, and the passage's
    /// reference. On another Bible's page, that Bible's words and name. Nil for a book's words (a
    /// page as before, and Add to note quotes them).
    func pagePassage(_ anchor: Anchor) -> PagePassage? {
        guard surface == nil, anchor.isScripture, let chapter, chapter.book == anchor.book, chapter.chapter == anchor.chapter else { return nil }
        var passage = PagePassage(book: chapter.book, chapter: chapter.chapter, verses: [])
        if showsOtherBible, let s = selection, let other = shownBible {
            passage.bible = other.source.short
            passage.verses = (s.start...max(s.start, s.end)).compactMap { v in
                otherWords(Selection(start: v, end: v, startOffset: v == s.start ? s.startOffset : nil, endOffset: v == s.end ? s.endOffset : nil))
                    .map { PagePassage.Verse(number: v, words: $0.words) }
            }
        } else {
            passage.verses = (anchor.start...anchor.end).compactMap { v in
                (try? StudyActions.anchor(in: chapter, start: v, end: v, startOffset: v == anchor.start ? anchor.startOffset : nil,
                                          endOffset: v == anchor.end ? anchor.endOffset : nil)).map { PagePassage.Verse(number: v, words: $0.quote) }
            }
        }
        return passage.verses.isEmpty ? nil : passage
    }

    /// Saves the note in the editor. `keepingTyped`: a save made while the words are still being
    /// typed (the drawing box's typed words, saved when the keyboard hides or the Pencil touches
    /// the page) leaves them as typed. The revision is kept without the spaces and blank lines
    /// at its ends, as always (StudyActions.checkBody), but the editor keeps them: trimmed under
    /// the cursor, a space or Return just typed was lost and the next word joined on ("God
    /// isgood", 2026-10-12). Save itself still tidies the words to what's kept.
    func save(keepingTyped: Bool = false) {
        guard historyReturnToNow() else { return }
        guard var e = editing else { return }
        let unsaved = e.id, work = continuity.workUID
        // A title typed here stays as typed in a save made while typing; one not typed here takes
        // the saved title (another device's change shows, and isn't put back by the next save).
        let keepsTitle = keepingTyped && e.titleChanged
        do {
            if let uid = e.draftUID, let draft = actions.draft(uid), draft.status == "pending" {
                // The title is checked before the draft is accepted: a title that can't be kept
                // stopped the save only after the note was made, and the next save made another.
                let title = try StudyActions.cleanTitle(e.titleText)
                // Edit, then accept: the draft is accepted with these words, and remembers they changed.
                let base = e.noteUID.flatMap { id in e.baseUID.flatMap { b in actions.revisions(of: id).first { $0.uid == b } } }
                let revision = try actions.accept(draft, body: e.body, from: base, resolving: e.otherHeads)
                e.noteUID = revision.noteUID
                e.baseUID = revision.uid
                e.otherHeads = []
                e.draftUID = nil
                if !keepingTyped { e.body = e.body.trimmingCharacters(in: .whitespacesAndNewlines) }
                e.original = e.body
                if e.titleChanged, let note = actions.note(revision.noteUID) { try actions.retitle(note, to: title) }
                // Saved while typing (the box's typed words, its saves by itself): the title stays as
                // typed, a space at its end included; what's kept is the saved one.
                e.savedTitle = actions.note(revision.noteUID)?.title ?? ""
                if !keepsTitle { e.title = e.savedTitle }
                workSaved(e, was: unsaved, work: work)
                editing = e
                noteSavedForDrawing(e, was: unsaved)
                message = "Draft accepted"
                changed()
                return
            }
            e.draftUID = nil  // a draft decided elsewhere meanwhile: save the words as an ordinary note
            let joined = joinSavedWork(&e)  // saved as a note already on another device: a second version of it
            var titleNotUsed: String?  // typed here for a new note that kept the first device's title
            if let uid = e.noteUID, let note = try actions.resolvedNote(uid) {
                // The title is checked first, so a title that can't be kept stops the save before a revision is made.
                let title = try StudyActions.cleanTitle(e.titleText)
                // So are the tags chosen for it as a new note, when it joins the note saved first.
                let choices = try joined ? actions.checkJoin(title: title, notebookUID: e.notebookUID, highlightUID: e.highlightUID, tags: e.tags) : nil
                let base = e.baseUID.flatMap { id in actions.revisions(of: uid).first { $0.uid == id } }
                let revision = try actions.edit(note, from: base, body: e.body, resolving: e.otherHeads)
                e.baseUID = revision.uid
                e.otherHeads = []
                if let choices {
                    // Its notebook, tags and title go with the note too, the first device's choices standing.
                    titleNotUsed = try actions.join(note, choices)
                } else if e.titleChanged {
                    // Only when changed here: a title changed on another device meanwhile isn't put back.
                    try actions.retitle(note, to: title)
                }
                e.savedTitle = note.title
            } else if e.workflowRunUID != nil {
                try saveNewWorkflowAnswer(&e)
                e.savedTitle = e.title
            } else if let sermonUID = SermonRecord.sermonUID(of: e.anchor.resource) {
                // A new page of a sermon goes into it, where it was started (App/SermonModel.swift).
                guard let sermon = actions.sermon(sermonUID) else { throw StudyActions.Problem.message("That sermon isn't on this device yet") }
                // A title typed on a new sermon page (idea 6), checked before the page is made and
                // made with it. Checked after, a title over the limit failed once the page was
                // saved, so the editor never learned of the page, and every later save (the typed
                // words' saves, Save, Save and close) added another page (2026-10-12).
                let title = try StudyActions.cleanTitle(e.titleText)
                let note = try actions.addPage(to: sermon, body: e.body, part: e.sermonPart ?? "capture", kind: e.sermonKind ?? "note",
                                               at: e.sermonAt, notebookUID: e.notebookUID, tags: e.tags, title: title)
                e.noteUID = note.uid
                e.baseUID = actions.current(note)?.uid
                e.savedTitle = note.title
            } else {
                let note = try actions.newNote(e.anchor, body: e.body, highlightUID: e.highlightUID,
                                               notebookUID: e.notebookUID, tags: e.tags, title: e.titleText, uid: drawing?.leafNoteUID)
                e.noteUID = note.uid
                e.baseUID = actions.current(note)?.uid
                e.savedTitle = note.title
            }
            if !keepsTitle { e.title = e.savedTitle }
            if !keepingTyped { e.body = e.body.trimmingCharacters(in: .whitespacesAndNewlines) }
            e.original = e.body
            workSaved(e, was: unsaved, work: work)  // its unfinished work's record names the note
            editing = e
            noteSavedForDrawing(e, was: unsaved)
            message = "Note saved"
            if let titleNotUsed {
                message = "Note saved as a second version of the note saved on another device. " + (e.titleText.isEmpty
                    ? "Its title was taken off there, so “\(titleNotUsed)” wasn't added."
                    : "It keeps its title, “\(e.titleText)”.")
            }
            // Saved beside a drawing still on its way (StudyActions.checkBody): say so, as its picture does.
            if let waiting = actions.drawingsNotHere(in: e.body).first {
                let arrival = DrawingArrival.of(syncEnabled: Store.syncShown, writtenOn: actions.deviceWriting(drawing: waiting))
                message = "Note saved. " + arrival.title + ": the note keeps it and shows it once it's here."
            }
            try workflowAnswerSaved(e)
            changed()
            sermonPageSaved(e)  // writing in a sermon is a visit to it (SermonResume.swift)
        } catch { report(error) }
    }

    /// A new note saved for the first time while the drawing box is open on it (its typed words,
    /// Save, or a sermon's new page): the box's recovery copy names the note from now on, not only
    /// from its next copy. A crash in between reopened the ink on a new note, and saving it made a
    /// second note, or a second page of the sermon, beside the first (2026-10-11).
    func noteSavedForDrawing(_ e: Editing, was unsaved: String) {
        guard drawing != nil, e.id != unsaved else { return }
        DrawingCheckpoint.noteSaved(e, was: unsaved, in: continuity.folder, slot: slot)
        // And the synced record of the unfinished work (UnfinishedWork.swift), which is offered
        // back by the note it names: at once, not on its minute's clock.
        if continuity.workUID != nil { writeWork(atOnce: true) }
    }

    /// The editor's text, with each drawing link shown as `[✎ drawing N]`.
    ///
    /// The setter builds the new body from a copy and then assigns it. Writing
    /// `editing?.body = f(editing)` reads `editing` while Swift is still changing it, which the
    /// runtime stops with a crash: the native app quit that way while a note was typed
    /// (2026-10-04). `tests/test_native_source.py` refuses that pattern.
    ///
    /// While the drawing box is open on a drawing, the words keep that drawing's link, and no
    /// drawing is linked twice (DrawingFormat.editedBody, 2026-10-12).
    var editorText: String {
        get {
            _ = editorRedraw
            return DrawingFormat.placeholders(in: editing?.body ?? "")
        }
        set {
            guard editing != nil, newValue != DrawingFormat.placeholders(in: editing?.body ?? ""), historyReturnToNow() else { return }
            guard var e = editing else { return }
            e.body = DrawingFormat.editedBody(e.body, typed: newValue, keeping: drawing?.replacing)
            let differs = DrawingFormat.placeholders(in: e.body) != newValue
            editing = e
            if differs { editorRedraw += 1 }
        }
    }
    /// Bumped when the words kept aren't what was typed (a placeholder mended, a second one for a
    /// drawing dropped), so the editor shows them as kept. The words are often the same as before
    /// the keystroke then, and setting `editing` to an equal value tells no view of it.
    private var editorRedraw = 0

    /// The open note's title as typed (idea 6). Built from a copy, then assigned, as `editorText` is.
    var editingTitle: String {
        get { editing?.titleText ?? "" }
        set {
            guard editing != nil, newValue != (editing?.titleText ?? ""), historyReturnToNow() else { return }
            guard var e = editing else { return }
            e.titleText = newValue
            editing = e
        }
    }

    func removeDrawing(_ uid: String) {
        guard historyReturnToNow() else { return }
        if let leaf = actions.leaf(uid) { leafEvent(.remove(leaf.uid)); return }
        if let note = editing?.noteUID.flatMap(actions.note), actions.noteHandwritingMoved(note), let leaf = actions.leaf(WritingLeaves.noteUID(note.uid)) { leafEvent(.remove(leaf.uid)); return }
        guard var e = editing else { return }
        e.body = DrawingFormat.removing(uid, from: e.body)
        editing = e
    }

    /// Puts the open note back as it was saved; a new note that was never saved closes.
    func discardChanges() {
        guard var e = editing else { return }
        if e.noteUID == nil {
            editing = nil
        } else {
            e.body = e.original
            e.title = e.savedTitle
            editing = e
        }
    }

    /// Starts a study line (observe, interpret, apply, a question, a prayer…) at the end of the note.
    func insertPrompt(_ text: String) {
        guard historyReturnToNow() else { return }
        guard var e = editing else { return }
        e.body += (e.body.isEmpty || e.body.hasSuffix("\n") ? "" : "\n") + text
        editing = e
    }

    /// Notes elsewhere that share the open note's themes (Related.swift), however long ago written.
    func relatedNotes() -> [(note: Note, shared: [String])] {
        guard let e = editing else { return [] }
        _ = revision
        // The index of every note's words is made once after each change to the study, not at
        // every keystroke in the editor (which redraws this).
        // Built once, then as last built until the quiet moment rebuilds it (`refreshRelatedIndex`, lane
        // speed-audit-4): rebuilt at every change, a note's save held the editor 0.4 s.
        if relatedCache == nil { buildRelatedIndex() }
        guard let index = relatedCache?.index else { return [] }
        return Related.related(index, uid: e.noteUID, body: e.body, quote: e.anchor.quote, resource: e.anchor.resource, book: e.anchor.book,
                               chapter: e.anchor.chapter, start: e.anchor.start, end: e.anchor.end)
            .compactMap { r in attachmentLookup()?.notes[r.uid].map { (note: $0, shared: r.shared) } }
            .filter { !noteIsAt($0.note, resource: e.anchor.resource, book: e.anchor.book, chapter: e.anchor.chapter, start: e.anchor.start, end: e.anchor.end) }
    }
    @ObservationIgnored private var relatedCache: (revision: Int, index: Related.Index)?

    private func relatedItems() -> [Related.Item] {
        ReaderWork.count("relatedIndexReads")  // the fetch of every note (Related.index keeps the build itself)
        let words = lookup().words
        let notes = actions.fetch(Note.self, #Predicate { $0.deletedAt == nil })
        return notes.map { ($0.uid, $0.resource, $0.book, $0.chapter, $0.start, $0.end, words[$0.uid]?.body ?? "", $0.quote) }
    }

    private func buildRelatedIndex() {
        relatedCache = (revision, Related.index(relatedItems()))
    }

    /// `relatedNotes` for the editor: the first index tokenized on a worker, not on the main thread in the
    /// moment the note opens (every note's words, a third of Open note on his study, lane speed-audit-13).
    func relatedNotesBuilt() async -> [(note: Note, shared: [String])] {
        if relatedCache == nil, editing != nil {
            let items = relatedItems(), made = revision
            let index = await Task.detached(priority: .userInitiated) { Related.index(items) }.value
            if relatedCache == nil { relatedCache = (made, index) }
        }
        return relatedNotes()
    }

    /// The related notes' index rebuilt when the study changed since (the quiet moment's step).
    func refreshRelatedIndex() {
        guard let kept = relatedCache, kept.revision != revision else { return }
        buildRelatedIndex()
        keptReadsEpoch += 1
    }

    // MARK: Unsaved notes survive a crash or a quit

    /// Preferences key for the note with unsaved changes, per store (a debug copy on a scratch
    /// folder never picks up the real app's note) and per window (`slot`). The store's folder is
    /// named from the app's home: on iPhone and iPad its full path holds the app container's
    /// UUID, which changes when the app is updated, and a note left unsaved was then never found
    /// (found by the iPad parity chat, 2026-10-06).
    var unsavedKey: String { "unsavedNote:" + Self.storeName(Store.folder.path) + (slot == 0 ? "" : "#\(slot)") }

    /// A store folder's path from the app's home ("~/Library/…"), or in full outside it.
    nonisolated static func storeName(_ path: String, home: String = NSHomeDirectory()) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// The key an older version (or the same app before an update moved its container) kept this
    /// note under, if one is waiting: the full path ending as this store's does.
    private func earlierUnsavedKey() -> String? {
        let name = Self.storeName(Store.folder.path)
        guard name.hasPrefix("~/") else { return nil }
        let tail = String(name.dropFirst()) + (slot == 0 ? "" : "#\(slot)")
        return defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("unsavedNote:/") && $0.hasSuffix(tail) && $0 != unsavedKey }
    }

    @ObservationIgnored private var unsavedFlushTask: Task<Void, Never>?
    @ObservationIgnored private var lastUnsavedWrite: ContinuousClock.Instant?
    @ObservationIgnored private var lastUnsavedID: String?
    @ObservationIgnored private var lastUnsavedWasStored = false

    /// A note with unsaved changes is kept in preferences as it's typed, so a crash or a quit
    /// doesn't lose it (the web app keeps unsaved drafts in browser storage). Uses a leading-edge
    /// throttle so the first edit and any clear/switch persist immediately while rapid typing
    /// coalesces CFPreferences writes to at most once every 250 ms.
    private func keepUnsaved() {
        let now = ContinuousClock.now
        let immediate = editing == nil || editing?.isUnsaved == false || !lastUnsavedWasStored
            || editing?.id != lastUnsavedID
            || lastUnsavedWrite.map({ now - $0 >= .milliseconds(250) }) ?? true
        if immediate {
            flushUnsaved()
        } else {
            unsavedFlushTask?.cancel()
            unsavedFlushTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.flushUnsaved()
            }
        }
        // And in the synced study, on its own slower clock (UnfinishedWork.swift).
        workChanged()
    }

    func flushUnsaved() {
        unsavedFlushTask?.cancel()
        unsavedFlushTask = nil
        lastUnsavedWrite = ContinuousClock.now
        lastUnsavedID = editing?.id
        if let e = editing, e.isUnsaved, let data = try? JSONEncoder().encode(e) {
            defaults.set(data, forKey: unsavedKey)
            lastUnsavedWasStored = true
        } else {
            defaults.removeObject(forKey: unsavedKey)
            lastUnsavedWasStored = false
        }
    }

    /// At launch: reopens the note that had unsaved changes when the app last stopped.
    func recoverUnsavedNote() {
        if defaults.data(forKey: unsavedKey) == nil, let old = earlierUnsavedKey(), let data = defaults.data(forKey: old) {
            defaults.set(data, forKey: unsavedKey)
            defaults.removeObject(forKey: old)
        }
        guard editing == nil, let data = defaults.data(forKey: unsavedKey),
              var e = try? JSONDecoder().decode(Editing.self, from: data) else { return }
        if let uid = e.noteUID, actions.note(uid) == nil {
            // The note isn't in this store: keep the words as a new note on the same words.
            e.noteUID = nil
            e.baseUID = nil
            e.otherHeads = []
            e.original = ""
            e.savedTitle = nil
        }
        editing = e
        column = .detail
        message = "Reopened a note you hadn't saved"
    }

    /// Puts the drawing into the note in the editor and saves the note, so Save and close (Insert
    /// drawing and Update drawing before 2026-10-06) keeps it at once. Not when saving would decide
    /// something more: a draft from Claude being edited (saving accepts it) or a note with versions
    /// still to choose between (saving resolves them). Those wait for Save, as before, and the box's
    /// button says "Put in note" for them.
    func finishDrawing(_ data: DrawingData) -> Bool {
        guard redirectMovedDrawing() else { return false }
        if drawing?.leafUID != nil { return keepLeafDrawing(data, close: true) }
        guard var request = drawing else { return false }
        do {
            let questions = (activeDrawing?.questions, activeDrawing?.questionsBaseline)
            try actions.checkQuestionSave(questions.0, baseline: questions.1, requiringComparison: activeDrawing?.questionsNeedingComparison ?? [])
            if let e = editing { try checkDrawingSave(e, replacing: request.replacing) }
            let saved = try actions.saveDrawing(data)
            let done = request.replacing == nil ? "Drawing added" : "Drawing updated"
            guard var e = editing else { finishDrawingRecovery(request); drawing = nil; return true }
            let beforeBody = e.body
            e.body = DrawingFormat.putting(saved.uid, replacing: request.replacing, in: e.body)
            editing = e
            if e.draftUID == nil, e.otherHeads.isEmpty {
                save()
                guard editing.map({ $0.body == $0.original }) == true else {
                    // A rejected note save must leave its body and replacement request aligned.
                    if var failed = editing { failed.body = beforeBody; editing = failed }
                    return false
                }
            }
            let replaced = request.replacing
            request.replacing = saved.uid; request.initial = data; request.adding = nil
            drawing = request  // Keep the body/request aligned even if mark persistence fails.
            try questionsSaved(saved.uid, replacing: replaced, marks: questions.0, baseline: questions.1)
            activeDrawing?.adoptSavedMarks(actions.questionLeases(onDrawing: saved.uid), drawing: data)
            let kept = editing.map { $0.body == $0.original } ?? false
            finishDrawingRecovery(request)
            drawing = nil
            message = kept ? "\(done) and the note saved" : "\(done). Save the note to keep it."
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// What would stop the note's save, checked before the drawing itself is saved (lane S2 step 2's
    /// review): a note save refused after `saveDrawing` left a drawing no note names, and the box's
    /// saves by itself would leave one at every try. The title must be one that can be kept; the
    /// note must be here and out of Trash, or a sermon's new page have its sermon; the words with
    /// the drawing's link must fit.
    func checkDrawingSave(_ e: Editing, replacing: String?) throws {
        // A page whose link was taken out of the words (Remove, while the box is open) still goes in:
        // the ink is never lost (DrawingFormat.putting adds it back). A save that no longer belongs
        // to the box never gets here (the box checks its request first).
        _ = try StudyActions.cleanTitle(e.titleText)
        if let uid = e.noteUID {
            guard let note = try actions.resolvedNote(uid) else { throw StudyActions.Problem.message("That note isn't on this device") }
            guard note.deletedAt == nil else { throw StudyActions.Problem.message("Note is in Trash. Restore it first.") }
        } else if let sermonUID = SermonRecord.sermonUID(of: e.anchor.resource), actions.sermon(sermonUID) == nil {
            throw StudyActions.Problem.message("That sermon isn't on this device yet")
        }
        guard e.body.count + 80 <= 100_000 else { throw StudyActions.Problem.message("Write a note between 1 and 100,000 characters") }
    }

    /// The page as a new note on the same words, when its own note couldn't take it (lane S2 step 2's
    /// way out of a failed save: the note went to Trash elsewhere, or no longer holds the page it
    /// replaced). The note's typed words come with it, its old drawing's link left out; the old note
    /// isn't touched. The box goes on with the new note. False (and the recovery copy kept) if that
    /// fails too.
    func saveDrawingAsNewNote(_ data: DrawingData) -> Bool {
        // A sermon's page stays its sermon's: a copy in a note would be on the leaf as well once it's back.
        guard drawing?.sermonUID == nil else { return false }
        if let anchor = editing?.anchor, anchor.resource == StudyBible.id || Reading.BookID(resource: anchor.resource) != nil { return saveLeafAsNewNote(data) }
        guard var request = drawing, let old = editing else { return false }
        do {
            // Everything that could stop it, before anything is made: the page's marks, the title,
            // the words' length (a refusal after the note was made left a second note, and the page
            // twice in it at the next Done: the data-safety branch review).
            let marks = (activeDrawing?.questions, activeDrawing?.questionsBaseline)
            try actions.checkQuestionSave(marks.0, baseline: marks.1, requiringComparison: activeDrawing?.questionsNeedingComparison ?? [])
            let title = try StudyActions.cleanTitle(old.titleText)
            var words = old.body
            if let replacing = request.replacing { words = DrawingFormat.removing(replacing, from: words) }
            var e = Editing(noteUID: nil, anchor: old.anchor, highlightUID: nil, body: words, original: "",
                            notebookUID: old.notebookUID, tags: old.tags, sermonPart: old.sermonPart, sermonKind: old.sermonKind,
                            title: title, savedTitle: nil)
            try checkDrawingSave(e, replacing: nil)  // the title, a sermon's page's sermon here, the length
            let saved = try actions.saveDrawing(data)
            e.body = DrawingFormat.putting(saved.uid, replacing: nil, in: words)
            e.workLineage = UUID().uuidString.lowercased()
            editing = e
            save(keepingTyped: true)
            guard let now = editing, let newNote = now.noteUID, now.body == now.original else {
                editing = old  // no note was made: the old one stays open, as it was
                return false
            }
            // The box goes on with the new note at once, as Done's save leaves it, so nothing after
            // this can make the page go in twice.
            let replaced = request.replacing
            request.replacing = saved.uid
            request.initial = data
            request.adding = nil
            drawing = request
            // The page's questions, prayers and actions go with it: onto the new drawing, and named
            // by the new note, so they're listed with it (they kept the old note's name before).
            try questionsSaved(saved.uid, replacing: replaced, marks: marks.0, baseline: marks.1)
            try actions.moveInkFlags(onDrawing: saved.uid, toNote: newNote)
            activeDrawing?.adoptSavedMarks(actions.questionLeases(onDrawing: saved.uid), drawing: data)
            // The box's baseline is the page just saved, as Save leaves it: otherwise a mark taken off
            // afterwards read as made elsewhere and came back, and every Done saved the page again
            // (the data-safety re-review).
            activeDrawing?.saved(data)
            finishDrawingRecovery(request)
            message = "The page is saved as a new note"
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Another version of the open note arrived since it was opened or last saved (another device,
    /// the same note typed in another window, Claude's edit): its heads are filled in, so the box's
    /// saves by itself stop and saving waits for the choice between the versions, rather than making a
    /// second version at every pause (lane S2 step 2's review). True when one arrived.
    @discardableResult
    func noticeOtherVersions() -> Bool {
        guard var e = editing, let uid = e.noteUID, let base = e.baseUID, e.otherHeads.isEmpty else { return false }
        let others = actions.heads(of: uid).map(\.uid).filter { $0 != base }
        guard !others.isEmpty else { return false }
        e.otherHeads = others
        editing = e
        return true
    }

    /// Save and close with nothing new since the last Save (or since an existing drawing opened):
    /// the box closes, and no drawing or revision is made for nothing.
    func closeSavedDrawing(_ said: String = "Drawing saved", discardingRecovery: Bool = false) {
        guard let request = drawing else { return }
        if discardingRecovery { finishDrawingRecovery(request) }
        drawing = nil
        message = said
    }

    /// Why Save can't put the drawing into the study by itself while the box is open: the note
    /// waits for a decision of its own (a draft from Claude, or two versions to choose between).
    var drawingWaits: DrawingSaveState.Wait? {
        guard let e = editing else { return nil }
        if e.draftUID != nil { return .draft }
        return e.otherHeads.isEmpty ? nil : .versions
    }

    /// Save, with the box left open (the newcomer walkthrough's idea 13, for a sermon): the drawing
    /// goes into the note and the note is saved, as Save and close does, and the box goes on as an
    /// edit of the drawing just saved (the same request, so the canvas, its zoom and undo stay).
    /// Each Save with something new is a new drawing record and a new note revision, as closing
    /// and reopening the drawing always was: revisions stay immutable. The box offers Save only
    /// when the page differs from what was last saved, and nothing saves on a timer (the recovery
    /// copy does that, outside the study), so revisions come only as often as Save is pressed.
    /// Not for a draft or a note with versions to choose between (`drawingWaits`).
    ///
    /// `keepingTyped`: a save during the box's typed editing session leaves its words as typed,
    /// including when writing on the page hides the keyboard before an automatic save runs.
    /// Otherwise Save and Save and close tidy the words, as the notes column's Save does.
    @discardableResult
    func keepDrawing(_ data: DrawingData, keepingTyped: Bool = false) -> Bool {
        guard redirectMovedDrawing() else { return false }
        if drawing?.leafUID != nil { return keepLeafDrawing(data, close: false) }
        guard var request = drawing, var e = editing else { return false }
        guard drawingWaits == nil else {
            problem = "Save and close puts the drawing into this note; the note then waits for its own Save."
            return false
        }
        do {
            try actions.checkQuestionSave(activeDrawing?.questions, baseline: activeDrawing?.questionsBaseline,
                                          requiringComparison: activeDrawing?.questionsNeedingComparison ?? [])
            try checkDrawingSave(e, replacing: request.replacing)
            let saved = try actions.saveDrawing(data)
            let replaced = request.replacing, beforeBody = e.body
            e.body = DrawingFormat.putting(saved.uid, replacing: request.replacing, in: e.body)
            editing = e
            save(keepingTyped: keepingTyped)
            guard let now = editing, now.body == now.original else {
                if var failed = editing { failed.body = beforeBody; editing = failed }
                return false
            }
            request.replacing = saved.uid
            request.initial = data
            request.adding = nil  // added already: it's in `data`
            drawing = request
            try questionsSaved(saved.uid, replacing: replaced, marks: activeDrawing?.questions, baseline: activeDrawing?.questionsBaseline)
            activeDrawing?.adoptSavedMarks(actions.questionLeases(onDrawing: saved.uid), drawing: data)
            finishDrawingRecovery(request)
            message = "Drawing saved in the note. Keep writing."
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Draw on a new page of the open note, after keeping the history canvas.
    func beginDrawing() {
        guard historyReturnToNow(), editing != nil, drawing == nil else { return }
        drawInNote()
    }

    /// Opens the drawing box on a saved drawing, with words to add at its end once it loads.
    func editDrawing(_ uid: String, adding: DrawingRequest.AddedWords? = nil) {
        guard historyReturnToNow() else { return }
        if recoveredPageWaits() { return }  // w1-launch-sermon (LaunchBox.swift)
        if let leaf = actions.leaf(uid) { openLeaf(leaf, adding: adding); return }
        // One box at a time: another request in its place would build the box again (its
        // `.id(request.id)`) and lose what's written since its last save. On the iPad the tiles beside
        // it reach Your handwriting's Edit (lane S1's data-safety review).
        if drawing != nil {
            if drawing?.replacing == uid { message = "That page is open in the drawing box" }
            else { problem = "Close the drawing box first (Done): it writes into the open note" }
            return
        }
        if let note = editing?.noteUID.flatMap(actions.note), actions.noteHandwritingMoved(note),
           let leaf = actions.leaf(WritingLeaves.noteUID(note.uid)) {
            let page = WritingLeaves.pageUID(uid, leaf: leaf.uid)
            if page != uid { openLeaf(leaf, page: page, adding: adding); return }
            if !actions.legacyNoteDrawings(note).contains(uid) || leaf.removedAt != nil {
                let page = actions.leafDrawingRoot(note.uid, drawing: uid) ?? actions.leafPages(leaf).first { $0.0 == uid }?.0
                openLeaf(leaf, page: page, adding: adding)
                return
            }
            // An unreplayable legacy page stays independently editable beside the moved leaf.
        }
        // Not one still arriving from iCloud: the box would open on a blank page and Save would put
        // that in the drawing's place (SyncLedger.swift, DrawingArrival).
        guard let page = actions.drawing(uid) else {
            let arrival = DrawingArrival.of(syncEnabled: Store.syncShown, writtenOn: actions.deviceWriting(drawing: uid))
            problem = arrival.title + ". " + arrival.detail
            return
        }
        drawing = DrawingRequest(replacing: uid, initial: page, adding: adding)
        drawing?.legacyOnly = editing?.noteUID.flatMap(actions.note).map { actions.noteHandwritingMoved($0) && actions.legacyNoteDrawings($0).contains(uid) } ?? false
    }

    /// Selects the open note's words if nothing in its chapter is selected, and scrolls the reader
    /// to the selection: for the reader laid out afresh beside the drawing box (iPad) and after it.
    func revealNoteWords() {
        if selection == nil, let a = editing?.anchor, a.book == location.book, a.chapter == location.chapter {
            selection = Selection(start: a.start, end: a.end, startOffset: a.startOffset, endOffset: a.endOffset)
        }
        revealToken += 1
    }

    /// The colour last used, for styles chosen from the menu.
    var lastColor = UserDefaults.standard.string(forKey: "lastColor") ?? "gold" {
        didSet { if Self.keepsViewSettings { UserDefaults.standard.set(lastColor, forKey: "lastColor") } }
    }

    /// A style used recently (the web app shows them beside the selection): a colour and style, or one
    /// of your own styles.
    struct StyleChoice: Codable, Hashable {
        var color: String
        var style: String
        var preset: String?
        var meaning: String? = nil
    }
    var recentStyles: [StyleChoice] = (UserDefaults.standard.data(forKey: "recentStyles").flatMap { try? JSONDecoder().decode([StyleChoice].self, from: $0) }) ?? [] {
        didSet { if Self.keepsViewSettings, let data = try? JSONEncoder().encode(recentStyles) { UserDefaults.standard.set(data, forKey: "recentStyles") } }
    }
    /// The next style chosen stacks another mark on the same words rather than restyling theirs.
    var stackNextStyle = false
    /// Of several marks stacked on the selected words, the one a style change or removal applies to.
    var targetMarkUID: String?
    /// New notes and highlights go in this notebook until it's changed (the web app's "File new notes
    /// & highlights in"); empty for unfiled.
    var fileNewIn: String = UserDefaults.standard.string(forKey: "fileNewIn") ?? "" {
        didSet { if Self.keepsViewSettings { UserDefaults.standard.set(fileNewIn, forKey: "fileNewIn") } }
    }
    /// The filing notebook, if it's still there.
    var filingNotebookUID: String? {
        guard !fileNewIn.isEmpty else { return nil }
        let uid = fileNewIn
        return actions.fetch(Notebook.self, #Predicate { $0.uid == uid }).first.flatMap { $0.deletedAt == nil ? $0.uid : nil }
    }

    /// The marks on exactly the selected words, newest first.
    func marksOnSelection() -> [Mark] {
        _ = revision
        guard let anchor = selectedAnchor() else { return [] }
        if !historyIsNow { return marksInChapter().filter { $0.anchor.sameWords(anchor) } }
        return actions.marks(on: anchor, in: unanchoredChapter)
    }

    /// Returns the highlight change it made (its HighlightAction's uid), for the ink bar's Undo.
    @discardableResult
    func highlight(_ color: String, style: String? = nil, preset: StylePreset? = nil, meaning: MeaningVersion? = nil) -> String? {
        guard historyReturnToNow() else { return nil }
        guard let anchor = selectedAnchor() else { return nil }
        let meaning = meaning ?? preset.flatMap { actions.foldedMeaning(for: $0.uid) }
        do {
            let marks = actions.marks(on: anchor, in: unanchoredChapter)
            let target = stackNextStyle ? nil : (marks.first { $0.uid == targetMarkUID } ?? marks.first)
            // A colour dot keeps the style the words already have; a style from the menu sets both.
            let shape = style ?? target?.style ?? "fill"
            // A book's words go into no note: nothing on a book's page shows the note being written
            // into, as with the Pen's marks there (decision 131; the author, 2026-10-22).
            let noteUID = Reading.BookID(resource: anchor.resource) == nil ? noteForNewMarks : nil
            let (made, action) = try actions.highlighting(anchor, color: color, style: shape, preset: preset, additive: stackNextStyle,
                                                          target: target, notebookUID: filingNotebookUID, noteUID: noteUID, meaning: meaning, in: unanchoredChapter)
            highlightMade(made, new: !marks.contains { $0.uid == made.uid })  // into the open note (WritingInto.swift)
            if style == nil && preset == nil { lastColor = color }
            remember(StyleChoice(color: meaning?.color ?? preset?.color ?? color, style: meaning?.style ?? preset?.style ?? shape, preset: preset?.uid, meaning: meaning?.meaningUID))
            stackNextStyle = false
            // No room opens by itself: Make room does that, on purpose (PageWritingSession.swift).
            changed()
            return action
        } catch { report(error) }
        return nil
    }

    /// H: the last style used, again, on the selected words.
    func repeatLastStyle() {
        guard historyReturnToNow() else { return }
        guard let last = recentStyles.first else {
            highlight(lastColor)
            return
        }
        highlight(last.color, style: last.style, preset: last.preset.flatMap { id in actions.presets().first { $0.uid == id } },
                  meaning: last.meaning.flatMap { id in actions.meanings(includingRemoved: true).first { $0.meaningUID == id } })
    }

    private func remember(_ choice: StyleChoice) {
        recentStyles = Array(([choice] + recentStyles.filter { $0 != choice }).prefix(6))
    }

    func removeHighlight(_ mark: Mark) {
        guard historyReturnToNow(), let current = actions.markRow(mark.uid) else { return }
        do {
            try actions.remove(current)
            changed()
        } catch { report(error) }
    }

    /// Erases the selected words from the highlights under them; their notes stay.
    func eraseSelection() {
        guard historyReturnToNow() else { return }
        guard let anchor = selectedAnchor(), let chapter = surface?.page?.asChapter ?? chapter else { return }
        do {
            // A book's marks as its page shows them (lane Pen on books: never by stale numbers).
            let page = surface?.page
            let changed = try actions.erase(anchor, in: chapter, shown: { mark in
                guard let page else { return mark }
                return Reading.locate(mark, in: page)
            }, checkUnanchored: !showsOtherBible)
            message = changed == 0 ? "No highlight on these words" : changed == 1 ? "Erased from 1 highlight" : "Erased from \(changed) highlights"
            self.changed()
        } catch { report(error) }
    }

    var canUndoHighlight: Bool {
        _ = revision
        let stamp = self.stamp(of: ["HighlightAction"]), clean = !actions.context.hasChanges
        if clean, let memo = canUndoHighlightMemo, memo.stamp == stamp { return memo.value }
        // A count, not every action fetched to find the newest (lane speed-audit-6): only whether one is left.
        let value = ((try? context.fetchCount(FetchDescriptor<HighlightAction>(predicate: #Predicate { $0.undoneAt == nil }))) ?? 0) > 0
        if clean { canUndoHighlightMemo = (stamp, value) }
        return value
    }
    @ObservationIgnored private var canUndoHighlightMemo: (stamp: String, value: Bool)?

    /// Undoes the last highlight change (creating, restyling, removing or erasing).
    func undoHighlight() {
        guard historyReturnToNow() else { return }
        guard let action = actions.latestHighlightAction() else { return }
        do {
            try actions.undo(action)
            message = "Highlight change undone"
            changed()
        } catch { report(error) }
    }

    func savePreset(name: String, palette: String, color: String, style: String, editing: StylePreset? = nil) -> Bool {
        save { try actions.savePreset(name: name, palette: palette, color: color, style: style, editing: editing) }
    }

    /// The selected words and their reference, for pasting elsewhere: verses with their numbers,
    /// NASB's footnote letters and notes, italics and headings too (ScriptureCopy). The reader's
    /// own Copy (the iPad's edit menu, ⌘C) comes here too, so verses pasted into a note name
    /// their reference and link the note to them (NoteMentions). False when nothing that can be
    /// quoted is selected; the text view then copies as usual.
    @discardableResult
    func copySelection() -> Bool {
        guard let anchor = selectedAnchor(), let copied = selectionCopy() else { return false }
        copied.write()
        message = anchor.isScripture ? "Copied \(anchor.reference), with its verse numbers, notes and reference"
            : "Copied \(anchor.reference), with its reference"
        return true
    }

    /// Everything Copy puts on the pasteboard for the selection; a book's words go with their place.
    func selectionCopy() -> CopiedText? {
        // Another Bible's page: its words, with their Bible (BibleSwitcher.swift).
        if surface == nil, showsOtherBible, let s = selection { return otherQuoted(s).map { CopiedText(plain: $0) } }
        guard let anchor = selectedAnchor() else { return nil }
        if surface == nil, let chapter, let copied = scriptureCopy(anchor, in: chapter) { return copied }
        return CopiedText(plain: NoteMentions.quoted(anchor))
    }

    /// What Share quote… sends (lane plain-quote): the words selected, then their reference and
    /// edition, as Add to note puts them in a note (NoteMentions.quoted); no verse numbers,
    /// footnotes or headings, which Copy keeps. Another Bible's page gives its own words with its
    /// name; a book's words, their place.
    func plainQuote() -> String? {
        if surface == nil, showsOtherBible, let s = selection { return otherQuoted(s) }
        return selectedAnchor().map(NoteMentions.quoted)
    }

    /// A click on a verse number selects the whole verse; Shift-click takes the range to it.
    func selectVerse(_ n: Int, extend: Bool) {
        TimingLog.action("verse.select")
        if extend, let s = selection {
            selection = Selection(start: min(s.start, n), end: max(s.end, n))
        } else {
            selection = Selection(start: n, end: n)
        }
        revealToken += 1
    }

    /// The My styles sheet.
    var editingStyles = false

    /// Live notes on any part of a verse, in reading order, newest first on the same words.
    func notes(onVerse n: Int) -> [Note] {
        notesAt(book: location.book, chapter: location.chapter, start: n, end: n)
    }

    /// Live notes on exactly these words, newest first.
    func notes(on anchor: Anchor) -> [Note] {
        guard !anchor.isScripture else { return notesInChapter().filter { $0.anchor.sameWords(anchor) }.sorted { $0.createdAt > $1.createdAt } }
        _ = revision
        let resource = anchor.resource, key = anchor.book, number = anchor.chapter
        return actions.fetch(Note.self, #Predicate { $0.resource == resource && $0.book == key && $0.chapter == number && $0.deletedAt == nil })
            .filter { $0.anchor.sameWords(anchor) }.sorted { $0.createdAt > $1.createdAt }
    }

    /// For the open note: your other notes on any of its verses, newest first (Also on this verse).
    /// For a sermon's page, the rest of that sermon in its order instead (Also in this sermon): its
    /// pages all share one anchor (the sermon's page 1) and aren't on verses.
    func alsoOnVerse() -> [Note] {
        guard let e = editing else { return [] }
        _ = revision
        if let sermonUID = SermonRecord.sermonUID(of: e.anchor.resource) {
            guard let sermon = actions.sermon(sermonUID) else { return [] }
            return actions.items(in: sermon).map(\.note).filter { $0.uid != e.noteUID }
        }
        let book = e.anchor.book, number = e.anchor.chapter
        let written = lookup().words
        let resource = e.anchor.resource
        return notesAt(resource: resource, book: book, chapter: number, start: e.anchor.start, end: e.anchor.end)
            .filter { $0.uid != e.noteUID }
            .sorted { (written[$0.uid]?.written ?? $0.createdAt) > (written[$1.uid]?.written ?? $1.createdAt) }
    }

    // MARK: Daily study (Daily.swift; the web app's Today page)

    // Today, Prayer and Memory are tabs (`showingToday`, `showingPrayer`, `showingMemory`: the
    // active tile's front, App/TilesModel.swift).
    /// A new navigation request also reveals Memory if its drawing panel was folded away.
    var memoryOpenRequest = 0
    /// Coming back to the app: the unfinished-work banner looks again (UnfinishedWork.swift), on its
    /// own count rather than `revision`, which rebuilds the page's writing and the sidebar.
    var continuityRevision = 0
    /// The verses the open sermon cites in a chapter, kept per sermon, chapter and change (SermonCitations.swift).
    @ObservationIgnored var citedInSermonMemo: (key: String, cited: CitedVerses?)?
    /// When the open sermon was last written in, kept per change (SermonCaptureModel.swift's `todaysSermon`).
    @ObservationIgnored var sermonLastWrittenMemo: (key: String, at: Date?)?
    /// The link sheet for the selected verses.
    var linking = false
    var today: String { _ = pulse.dayRevision; return Day.string() }

    var memoryVerses: [MemoryVerse] {
        _ = revision
        // Once per change and day: Memory's page, Today's card and the sidebar's badge each asked
        // several times per redraw (lane speed-audit).
        let day = today
        if let memo = memoryVersesMemo, memo.revision == revision, memo.today == day { return memo.verses }
        let verses = MemoryPractice.ordered(actions.fetch(MemoryVerse.self), today: day)
        memoryVersesMemo = (revision, day, verses)
        return verses
    }
    @ObservationIgnored private var memoryVersesMemo: (revision: Int, today: String, verses: [MemoryVerse])?
    var memoryDue: [MemoryVerse] { memoryVerses.filter { MemoryPractice.isDue($0, today: today) } }
    /// My words (lane my-words): every word kept, removed ones too, and those due in Memory's review.
    var studiedWords: [MyWords.Word] {
        _ = revision
        if let memo = studiedWordsMemo, memo.revision == revision { return memo.words }
        let words = actions.studiedWords()
        studiedWordsMemo = (revision, words)
        return words
    }
    /// Read once per change of the study (the word study's head and the word card ask at every redraw).
    @ObservationIgnored private var studiedWordsMemo: (revision: Int, words: [MyWords.Word])?
    /// Whether a word is in My words (not removed): the word study's Keep and the word card's ★.
    func keeps(_ strong: String) -> Bool {
        guard let strong = ReferenceData.normalized(strong) else { return false }
        return studiedWords.contains { $0.strong == strong && !$0.removed }
    }
    var wordsDue: [MyWords.Word] { studiedWords.filter { MyWords.isDue($0, today: today) } }
    /// Due verses and due words: Memory's badge and Today's waiting number.
    var memoryDueCount: Int { memoryDue.count + wordsDue.count }

    /// Cards and memory verses waiting today (the sidebar's count).
    var waitingToday: Int {
        return pulse.todaySummary.snapshot.waiting
    }

    /// Every reading entry, read once per change of the study (the reader's bar and the menu bar ask
    /// whether the chapter was read today at every redraw; lane speed-audit).
    var readDaysKept: [String: Set<String>] {
        _ = revision
        return actions.readDays()
    }

    var isReadToday: Bool {
        readDaysKept["\(location.book)|\(location.chapter)"]?.contains(today) ?? false
    }

    func toggleRead(book: String? = nil, chapter: Int? = nil) {
        guard historyReturnToNow() else { return }
        let book = book ?? location.book, chapter = chapter ?? location.chapter
        let read = actions.readDays()["\(book)|\(chapter)"]?.contains(today) ?? false
        do {
            try actions.markRead(book: book, chapter: chapter, today: today, read: !read)
            message = read ? "\(book) \(chapter) unmarked" : "\(book) \(chapter) read today"
            changed()
        } catch { report(error) }
    }

    var selectedPassage: Daily.Passage? {
        guard let s = selection else { return nil }
        return Daily.Passage(book: location.book, chapter: location.chapter, start: s.start, end: s.end)
    }

    func memorizeSelection() {
        guard historyReturnToNow() else { return }
        guard let passage = selectedPassage, let chapter else { return }
        guard !chapter.verses.contains(where: { (passage.start...passage.end).contains($0.number) && $0.missing }) else {
            problem = "A verse in this range is missing in the source"
            return
        }
        do {
            try actions.memorize(passage, sourceHash: chapter.sha256, today: today)
            message = "\(passage.label) added to your memory verses"
            changed()
        } catch { report(error) }
    }

    /// Why the link sheet can't save: no verses are selected to link from. The sheet says it, with
    /// Save link off, before anything is typed (the selection can go while the sheet opens).
    var linkRefusal: String? { selectedPassage == nil ? "Select the verses to link first." : nil }

    /// Links the selected verses to a typed passage ("Eph 1:11"). False (with the reason) if it can't.
    func link(to text: String, note: String) -> Bool {
        guard historyReturnToNow() else { return false }
        guard let from = selectedPassage else { problem = linkRefusal; return false }
        switch References.parse(text, books: books.map { (name: $0.name, chapters: $0.chapters) }) {
        case .passage(let ref)?:
            guard let verse = ref.verse else {
                problem = "Give a verse, such as Rom 8:28"
                return false
            }
            let to = Daily.Passage(book: ref.book, chapter: ref.chapter, start: verse, end: ref.endChapter == nil ? (ref.endVerse ?? verse) : verse)
            guard save({ try actions.link(from, to: to, note: note) }) else { return false }
            message = "Linked \(from.label) and \(to.label)"
            return true
        case .problem(let text)?:
            problem = text
        case nil:
            problem = "“\(text)” isn’t a passage. Try Rom 8:28 or Jn 3:16–18."
        }
        return false
    }

    /// Runs a change, reports a problem, and marks the study changed; true when it worked.
    /// Isolated actions save their own context; never flush an unrelated editor in this one.
    /// Only a checked save during this attempt may update its local-save receipt and caches.
    @discardableResult
    func save(savingContext: Bool = true, _ change: () throws -> Void) -> Bool {
        guard historyReturnToNow() else { return false }
        @MainActor final class Receipt { var saved = false }
        let receipt = Receipt()
        let observer = savingContext ? nil : NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let saved = note.object as? ModelContext,
                      saved !== self.context, saved.container === self.context.container else { return }
                receipt.saved = true
            }
        }
        defer { if let observer { NotificationCenter.default.removeObserver(observer) } }
        do {
            try change()
            if savingContext, context.hasChanges { try context.save() }
            if !savingContext, receipt.saved {
                if pulse.watchesLocalSaves { pulse.prayerRevision += 1; pulse.prayerAvailabilityRevision += 1 }
                pulse.ledger.localSaveFailure = nil
                changedForSync()
                if keepsArchive { pulse.ledger.write(in: Store.folder) }
            }
            changed()
            return true
        } catch {
            pulse.ledger.localSaveFailure = error.localizedDescription
            if keepsArchive { pulse.ledger.write(in: Store.folder) }
            report(error)
            return false
        }
    }

    // MARK: Search by meaning (Meaning.swift)

    /// Notes (and verses + classic book sections, once indexed) close in meaning to what was typed.
    func meaningSearch(_ query: String, verses: Bool, limit: Int) async throws -> Meaning.Found {
        try await meaning.search(query, notes: meaningNotes(), limit: limit, verses: verses, sections: verses)
    }

    /// The study's live notes as Meaning.swift takes them, from the lookup's one fetch of the
    /// revisions: each search fetched every note's head on the main actor (lane speed-audit).
    func meaningNotes() -> [(uid: String, revision: String, text: String)] {
        let lookup = lookup()
        return actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).compactMap { n in
            guard let uid = lookup.heads[n.uid], let words = lookup.words[n.uid] else { return nil }
            return (n.uid, uid, Meaning.noteText(body: words.body, reference: "\(n.book) \(n.chapter):\(n.start)", quote: n.quote))
        }
    }

    /// For the Topic Guide: the closest notes, verses and library items by meaning.
    func meaningRank(_ query: String, kinds: Set<String>, limit: Int) async throws -> [String: [(score: Float, ident: String)]] {
        try await meaning.rank(query, notes: meaningNotes(), kinds: kinds, limit: limit)
    }

    /// Spurgeon's sermons closest in meaning to the query: passage-level (`sermon`) when indexed,
    /// falling back to whole-sermon (`sermondoc`, 3,541 indexed sermons) otherwise.
    func sermonsByMeaning(_ query: String, most: Int = 20) async throws -> [Sermons.Card] {
        if meaning.indexed("sermon") > 0 {
            let ranked = try await meaning.rank(query, notes: [], kinds: ["sermon"], limit: 600)
            return sermons.byMeaning(ranked["sermon"] ?? [], most: most)
        }
        let ranked = try await meaning.rank(query, notes: [], kinds: ["sermondoc"], limit: max(most * 2, 40))
        return sermons.byDocumentMeaning(ranked["sermondoc"] ?? [], most: most)
    }

    // MARK: Saved filters

    func savedFilters() -> [SavedFilter] {
        _ = revision
        let stamp = self.stamp(of: ["SavedFilter"]), clean = !actions.context.hasChanges
        if clean, let memo = savedFiltersMemo, memo.stamp == stamp { return memo.filters }
        let filters = actions.savedFilters()
        if clean { savedFiltersMemo = (stamp, filters) }
        return filters
    }
    @ObservationIgnored private var savedFiltersMemo: (stamp: String, filters: [SavedFilter])?

    /// The saved filter the notes list shows now, if it's exactly one of them.
    var currentSavedFilter: SavedFilter? {
        savedFilters().first { $0.filter == filter }
    }

    func saveFilter(named name: String) {
        if save({ try actions.saveFilter(filter, named: name) }) { message = "Filter saved" }
    }

    func removeFilter(_ saved: SavedFilter) {
        if save({ try actions.remove(saved) }) { message = "Removed “\(saved.name)”" }
    }

    // MARK: Topic studies (TopicStudies.swift)

    func topicStudies() -> [TopicStudy] {
        _ = revision
        if let memo = topicStudiesMemo, memo.revision == revision { return memo.studies }
        let studies = actions.topicStudies()
        topicStudiesMemo = (revision, studies)
        return studies
    }
    @ObservationIgnored private var topicStudiesMemo: (revision: Int, studies: [TopicStudy])?

    func topicStudy(_ uid: String) -> TopicStudy? {
        _ = revision
        return actions.topicStudy(uid)
    }

    // MARK: Your Obsidian writing (VaultImport.swift)

    /// The sheet that brings your own vault writing into the study.
    var importingVault = false

    /// {vault path: note uid} for what's already in the study.
    func vaultBroughtIn() -> [String: String] {
        _ = revision
        return VaultImport.broughtIn(actions)
    }

    /// How many of your own vault documents could still come in (for Today's empty Daily Review).
    var vaultWaiting: Int {
        _ = revision
        if let memo = vaultWaitingMemo, memo.revision == revision { return memo.count }
        let have = vaultBroughtIn()
        let count = vault.importItems().filter { have[$0.path] == nil && $0.passage != nil }.count
        vaultWaitingMemo = (revision, count)
        return count
    }
    @ObservationIgnored private var vaultWaitingMemo: (revision: Int, count: Int)?

    @ObservationIgnored private var maintenanceTask: Task<Void, Never>?

    /// Starts a single app-wide 60s lifecycle maintenance loop (instead of one per window).
    func startLifecycleMaintenance() {
        guard maintenanceTask == nil else { return }
        maintenanceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.lifecycleMaintenance()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Drops rebuildable in-memory caches on memory pressure or backgrounding.
    func releaseMemoryCaches() {
        WritingBodies.forget()
        PagePhotos.clearCache()
        meaning.clearCache()
        vault.clearCache()
        #if canImport(llama)
        Task { await LlamaEmbedder.shared.unload() }
        #endif
    }

    func bringInVault(_ chosen: [(item: VaultImport.Item, passage: String?)]) -> VaultImport.Report {
        let report = VaultImport.bringIn(chosen, library: library, actions: actions)
        if report.added > 0 {
            message = report.added == 1 ? "1 note brought in from Obsidian" : "\(report.added) notes brought in from Obsidian"
            changed()
        }
        return report
    }

    // MARK: Drafts from Claude (Drafts.swift)

    /// Drafts from Claude: a tab (`reviewingDrafts`), the iPhone's sheet.
    var draftsSheet = false

    // w1-writing: the window's long-writing state (the iPhone's sheet, editors on screen; WritingRoutes.swift).
    let writing = WritingState()

    /// Read once per change of the study: the sidebar and the menu bar ask at every redraw (lane speed-audit).
    func drafts() -> [Draft] {
        _ = revision
        if let memo = draftsMemo, memo.revision == revision { return memo.drafts }
        let found = actions.drafts()
        draftsMemo = (revision, found)
        return found
    }
    @ObservationIgnored private var draftsMemo: (revision: Int, drafts: [Draft])?

    var pendingDrafts: Int { drafts().filter { $0.status == "pending" }.count }

    /// Takes in what `wol` left in Native/Inbox (on the Mac; iPhone and iPad get drafts by sync).
    func takeDrafts(from folder: URL = DraftInbox.folder) {
        let report = DraftInbox.take(from: folder, context: context, library: library) { [keepsArchive, context] in
            #if os(macOS)
            // Before the files go, so `wol` never finds a draft in neither place.
            if keepsArchive { NativeArchive.write(context) }
            #endif
        }
        if report.taken > 0 {
            message = report.taken == 1 ? "A draft from Claude is waiting under Drafts" : "\(report.taken) drafts from Claude are waiting under Drafts"
            changed()
        }
        if let first = report.refused.first {
            problem = "A draft from Claude couldn't be taken in (\(first)). It was moved to \(folder.path)/Refused."
        }
    }

    /// Watches the inbox, so a draft shows up as soon as it's proposed.
    func watchDrafts(_ folder: URL = DraftInbox.folder) {
        #if os(macOS)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            // A moment later: wol writes a temporary file, then renames it. Coalesce rapid directory writes.
            guard let self else { return }
            self.draftWatchTask?.cancel()
            self.draftWatchTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                self?.takeDrafts(from: folder)
            }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        draftWatch?.cancel()
        draftWatch = source
        #endif
    }
    @ObservationIgnored private var draftWatch: DispatchSourceFileSystemObject?
    @ObservationIgnored private var draftWatchTask: Task<Void, Never>?

    /// Runs what Claude left in Native/Ops (ClaudeOps; on the Mac, where `wol` and the MCP tools
    /// run; iPhone and iPad get the changes by sync), and says what changed.
    @discardableResult
    func takeOps(from folder: URL = ClaudeOps.folder) -> [ClaudeOps.Report] {
        let reports = ClaudeOps.take(from: folder, model: self) { [keepsArchive, context] in
            #if os(macOS)
            // Before the report, so `wol` reads the changes as soon as it has it.
            if keepsArchive { NativeArchive.write(context) }
            #endif
        }
        let changed = reports.reduce(0) { $0 + $1.outcomes.filter { $0.status == "did" }.count }
        if changed > 0 { message = changed == 1 ? "Claude made a change" : "Claude made \(changed) changes" }
        if let failed = reports.first(where: { !$0.problems.isEmpty && !$0.dryRun }), let first = failed.problems.first {
            problem = "Claude's changes stopped: \(first)"
        }
        return reports
    }

    /// Watches Native/Ops, so Claude's changes happen as soon as they're sent.
    func watchOps(_ folder: URL = ClaudeOps.folder) {
        #if os(macOS)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.opsWatchTask?.cancel()
            self.opsWatchTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                self?.takeOps(from: folder)
            }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        opsWatch?.cancel()
        opsWatch = source
        #endif
    }
    @ObservationIgnored private var opsWatch: DispatchSourceFileSystemObject?
    @ObservationIgnored private var opsWatchTask: Task<Void, Never>?

    func acceptDraft(_ draft: Draft, reviewed: String?) {
        do {
            let revision = try actions.accept(draft, reviewed: reviewed)
            message = draft.isNewNote ? "Note added from the draft" : "Your note now reads as the draft"
            changed()
            if draft.isNewNote, let note = actions.note(revision.noteUID), location == Location(book: note.book, chapter: note.chapter) {
                loadChapter()
            }
        } catch { report(error) }
    }

    /// Edit, then accept: the draft's words open in the editor, on its words or its note.
    func editDraft(_ draft: Draft) {
        guard historyReturnToNow() else { return }
        guard canReplaceEditor() else { return }
        if draft.isNewNote {
            if location != Location(book: draft.book, chapter: draft.chapter) { location = Location(book: draft.book, chapter: draft.chapter) }
            selection = Selection(start: draft.start, end: draft.end, startOffset: draft.startOffset, endOffset: draft.endOffset)
            editing = Editing(anchor: draft.anchor, highlightUID: draft.highlightUID, body: draft.body, original: "",
                              notebookUID: draft.notebookUID, tags: draft.tags, draftUID: draft.uid)
        } else {
            guard let uid = draft.noteUID, let note = actions.note(uid) else { return }
            let heads = actions.heads(of: uid)
            if location != Location(book: note.book, chapter: note.chapter) { location = Location(book: note.book, chapter: note.chapter) }
            selection = Selection(start: note.start, end: note.end, startOffset: note.startOffset, endOffset: note.endOffset)
            editing = Editing(noteUID: uid, anchor: note.anchor, baseUID: heads.first?.uid, otherHeads: heads.dropFirst().map(\.uid),
                              body: draft.body, original: heads.first?.body ?? "", draftUID: draft.uid, title: note.title, savedTitle: note.title)
        }
        revealToken += 1
        reviewingDrafts = false
        column = .detail
    }

    func dismissDraft(_ draft: Draft, restore: Bool = false) {
        do {
            try actions.dismiss(draft, restore: restore)
            changed()
        } catch { report(error) }
    }

    /// The draft's words (a new note's, or the note an edit changes), selected in the reader.
    func revealDraft(_ draft: Draft) {
        invalidateHandwritingReveal()
        let anchor = draft.isNewNote ? draft.anchor : draft.noteUID.flatMap { actions.note($0) }?.anchor
        guard let anchor else { return }
        if location != Location(book: anchor.book, chapter: anchor.chapter) { location = Location(book: anchor.book, chapter: anchor.chapter) }
        selection = Selection(start: anchor.start, end: anchor.end, startOffset: anchor.startOffset, endOffset: anchor.endOffset)
        revealToken += 1
        showingToday = false
        reviewingDrafts = false
        // The Bible to the front (Drafts is a tab now, beside it).
        showBible()
        column = .content
    }

    // MARK: Bringing things in

    func importVault() {
        guard !StudyBible.isPublicEdition else { return }
        let stamp = ScriptureImport.stamp(ScriptureImport.vault)
        let report = ScriptureImport.fromFolder(ScriptureImport.vault, context: context, library: library)
        refreshLibrary()
        message = Self.summary(report) + (report.problems.isEmpty ? "" : ", \(report.problems.count) problems")
        if let first = report.problems.first { problem = first }
        try? stamp.write(to: Self.vaultStampFile, atomically: true, encoding: .utf8)
        UserDefaults.standard.removeObject(forKey: "wol.vaultStamp")  // where 0.43.0 and before kept it
    }

    /// True when the vault's chapter files changed since this store last read them (a repair).
    /// The stamp lives in the store's own folder, not the app's preferences, which a test copy
    /// (`WOL_STORE_DIR`) shares: a test copy reading the vault once hid the 2026-10-04 repair
    /// from the real store. With no stamp yet the vault is read again, which only takes in what changed.
    var vaultChanged: Bool {
        (try? String(contentsOf: Self.vaultStampFile, encoding: .utf8)) != ScriptureImport.stamp(ScriptureImport.vault)
    }
    static var vaultStampFile: URL { Store.folder.appending(path: "VaultStamp.txt") }

    static func summary(_ report: ScriptureImport.Report) -> String {
        "Scripture: \(report.added) chapters added" + (report.refreshed > 0 ? ", \(report.refreshed) repaired chapters taken in" : "")
    }

    func importFolder(_ folder: URL) {
        let report = ScriptureImport.fromFolder(folder, context: context, library: library)
        refreshLibrary()
        message = Self.summary(report)
        if let first = report.problems.first { problem = first }
    }

    /// The public edition's study Bible, bundled in the app (PublicEdition): read when the library
    /// has none yet or an update brought different chapters. Chapters with notes keep their words.
    func importPublicBible() {
        guard let folder = PublicEdition.bibleFolder,
              PublicEdition.bibleNeedsReading(storeFolder: Store.folder, hasBooks: !books.isEmpty) else { return }
        let report = ScriptureImport.fromFolder(folder, context: context, library: library, keepRecords: false)
        refreshLibrary()
        if report.problems.isEmpty { PublicEdition.markBibleRead(storeFolder: Store.folder) }
        if let first = report.problems.first { Store.log.error("Public Bible: \(first, privacy: .public)") }
    }

    func buildLibraryFromSync() {
        let report = ScriptureImport.fromRecords(context: context, library: library)
        if report.added > 0 || report.refreshed > 0 { refreshLibrary() }
        #if os(macOS)
        // Chapters another device imported on its own before sync sent them up a second time.
        do {
            let removed = try ScriptureImport.removeDuplicateRecords(context: context)
            if removed > 0 { Store.log.info("Removed \(removed) duplicate chapter records") }
        } catch {
            Store.log.error("Duplicate chapter records not removed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    /// Follows iCloud sync through the events SwiftData's CloudKit mirroring posts. A sync tells no
    /// view, so after an import brings in another device's changes this builds any chapters that
    /// arrived and redraws, as the task tracker does.
    func watchSync(ledgerFolder: URL? = nil, syncEnabled: Bool = Store.syncEnabled) {
        // Local-save failures survive relaunch even when CloudKit is off. A scratch
        // model reads only an explicitly supplied test folder, never the real ledger.
        if !pulse.ledgerRestored, let folder = ledgerFolder ?? (keepsArchive ? Store.folder : nil) {
            pulse.ledger = SyncLedger.read(in: folder)
            pulse.ledger.updateCopyFailed = Store.schemaCopyFailed
            pulse.ledgerRestored = true
        }
        watchLocalSaves()
        moveLeavesInBackground()
        if keepsArchive { moveWritingInBackground() }
        // Books the person added: this device's index, after the first frame (OwnBooksModel.swift).
        startOwnBooks()
        guard syncEnabled, syncObserver == nil else { return }
        checkAccount()
        syncObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }
            MainActor.assumeIsolated { self?.syncEvent(event) }
        }
        #if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))
        // Only a study that opened with iCloud (WordsOfLifeApp): one on this device alone has nothing to send.
        SyncNudge.shared.start(unsentSince: pulse.ledger.waitingToSend ? pulse.ledger.lastChange : nil)
        #endif
    }

    /// A save of the study: the ledger's "not sent yet", and the send asked for if macOS holds it (SyncNudge).
    func changedForSync(at date: Date = .now) {
        pulse.ledger.changed(at: date)
        #if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))
        SyncNudge.shared.changed(at: date)
        #endif
    }
    @ObservationIgnored private var syncObserver: NSObjectProtocol?
    @ObservationIgnored var localSaveObserver: NSObjectProtocol?
    @ObservationIgnored var localWillSaveObserver: NSObjectProtocol?
    @ObservationIgnored var localPendingEntities: Set<String>?
    /// The notes a save touches, taken before it (PrayerInvalidation.PendingNotes); nil when no
    /// `willSave` ran, which counts as a prayer change.
    @ObservationIgnored var localPendingNotes: PrayerInvalidation.PendingNotes?
    @ObservationIgnored var localPendingAvailabilityChange: Bool?
    @ObservationIgnored private var syncRunning: Set<UUID> = []

    /// Whether this device is signed in to iCloud (CloudKit's own answer), now and when it changes.
    func checkAccount() {
        Task { [weak self] in
            let status = try? await CKContainer(identifier: Store.containerID).accountStatus()
            guard let self else { return }
            switch status {
            case .available?: self.pulse.ledger.account = .available
            case .noAccount?: self.pulse.ledger.account = .noAccount
            case .restricted?: self.pulse.ledger.account = .restricted
            case .temporarilyUnavailable?: self.pulse.ledger.account = .temporarilyUnavailable
            default: self.pulse.ledger.account = .unknown
            }
            #if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))
            SyncNudge.shared.account(available: self.pulse.ledger.account != .noAccount)
            #endif
        }
        if accountObserver == nil {
            accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkAccount() }
            }
        }
    }
    @ObservationIgnored private var accountObserver: NSObjectProtocol?

    /// Moves writing into pieces a few records at a time, yielding between them (lane N2,
    /// WritingMigration.swift): each record's first move, and what an older build changed since.
    /// Only once the copy from before N2 is kept (`Store.n2Backup`); a record is looked at again only
    /// when its `updatedAt` changes. Moving only adds rows, so a pass cut short is simply resumed.
    func moveWritingInBackground() {
        guard Store.n2Backup else {
            pulse.ledger.olderWritingWaits = true  // a quiet line in the sync details, never the iCloud problem
            return
        }
        guard !movingWriting else { return }
        movingWriting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.movingWriting = false }
            // After the first frame: a task waiting at launch runs before Core Animation's first commit, and
            // reading every ink and page writing held it (a tenth of the launch's main thread; lane speed-audit-17).
            await self.afterLaunchHold()
            // Every highlight a first version, so one an older build deletes can still come back.
            let actions = maintenanceActions
            await MainSteps.step { _ = try? actions.ensureFirstVersions() }
            // Each read its own step: together they were the longest hold just after the first frame.
            var records: [(uid: String, at: Date, legacy: () -> LegacyWriting)] = []
            await MainSteps.step { records += actions.fetch(ScriptureInk.self).map { ink in (ink.uid, ink.updatedAt, { actions.legacy(ink) }) } }
            await MainSteps.step { records += actions.fetch(PageWriting.self).map { w in (w.uid, w.updatedAt, { actions.legacy(w) }) } }
            var made = 0
            // Every place's rows read once per batch (lane speed-audit): each record's check was two
            // fetches over every change row, about 200 of them at each launch on his study.
            var rows: StudyActions.WritingRows? = nil, rowsStamp = ""
            for (i, r) in records.enumerated() where movedWriting[r.uid] != r.at {
                if rows == nil {
                    rows = actions.writingRows(withoutJournal: true)
                    rowsStamp = movingWritingStamp
                    ReaderWork.count("writingMoveReads")
                }
                do { made += try actions.syncLegacy(r.legacy(), save: false, rows: rows) } catch { continue }
                movedWriting[r.uid] = r.at
                if i % 20 == 19 {
                    if made > 0 { try? context.save() }
                    await MainSteps.step {}  // a real turn for the window (lane speed-audit-17)
                    // Read again after the pause only when the writing changed meanwhile (a stroke kept, this pass's
                    // own save, writing arrived, anything not saved yet). Lane journal-speed: each read is every
                    // piece and change in the study, and the pauses at each launch read them about 14 times over
                    // with nothing changed: 2.7 s in one freeze on five years of journal, 2.3 s on a study without.
                    if context.hasChanges || movingWritingStamp != rowsStamp { rows = nil }
                }
            }
            if context.hasChanges { try? context.save() }
        }
    }
    @ObservationIgnored private var movingWriting = false
    /// What the move's rows follow: every save of a piece or a change in any context, saves that name nothing,
    /// arrivals from elsewhere and the history mode (`stamp(of:)`).
    private var movingWritingStamp: String { stamp(of: ["WritingPiece", "WritingChange"]) }
    @ObservationIgnored private var movedWriting: [String: Date] = [:]
    /// What the last import left: the counts that say whether a highlight or a chapter record arrived.
    @ObservationIgnored private var importedMarkCounts: [Int]?
    @ObservationIgnored private var importedChapterStamp: [Int]?
    /// Each import from another device (`applySyncImport`). A record trashed or restored there moves no save count here,
    /// so what is kept by saves (the journal's lists) follows this too (lane journal-speed's re-check).
    @ObservationIgnored var syncImports = 0
    @ObservationIgnored private var importSurfacesTask: Task<Void, Never>?
    @ObservationIgnored private var pendingBackgroundSyncImport = false
    @ObservationIgnored private var backgroundSyncFlushTask: Task<Void, Never>?
    /// Whether this app is frontmost for CloudKit `.import` handling (injectable in tests).
    /// On macOS, `.import` bursts arriving while the author works in another app are coalesced
    /// until the app becomes active (or a 30 s ceiling passes), avoiding hidden main-thread stalls.
    @ObservationIgnored var isAppActiveForSync: () -> Bool = {
        #if os(macOS)
        NSApp?.isActive ?? true
        #else
        true
        #endif
    }

    private func syncEvent(_ event: NSPersistentCloudKitContainer.Event) {
        let error = event.error as NSError?
        let kind: SyncLedger.Kind = event.type == .import ? .import : event.type == .export ? .export : .setup
        let told = SyncLedger.Event(id: event.identifier, kind: kind, start: event.startDate, end: event.endDate, succeeded: event.succeeded,
                                     errorDomain: error?.domain, errorCode: error?.code,
                                     errorWords: event.error.map { Self.syncProblemWords($0, otherwise: $0.localizedDescription) })
        pulse.ledger.apply(told)
        #if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))
        SyncNudge.shared.event(told, retryAfter: error.flatMap { SyncRequest.retryAfter($0) })
        #endif
        if event.endDate != nil { pulse.ledger.write(in: Store.folder) }
        guard let end = event.endDate else {
            syncRunning.insert(event.identifier)
            syncStatus = "Syncing with iCloud…"
            return
        }
        syncRunning.remove(event.identifier)
        if event.succeeded {
            if syncRunning.isEmpty { syncStatus = pulse.ledger.headline(enabled: Store.syncShown, problem: syncProblem, device: Device.kind).words }
            if event.type == .import {
                handleSuccessfulSyncImport()
            }
        } else {
            let why = event.error?.localizedDescription ?? "unknown error"
            let kind = event.type == .import ? "import" : event.type == .export ? "export" : "setup"
            Store.log.error("iCloud \(kind, privacy: .public) failed: \(why, privacy: .public)")
            syncStatus = "iCloud: " + Self.syncProblemWords(event.error, otherwise: why)
        }
    }

    /// Processes a completed CloudKit `.import` immediately when frontmost, or coalesces a
    /// non-front macOS burst until the app becomes active (with a 30 s background ceiling).
    func handleSuccessfulSyncImport() {
        guard isAppActiveForSync() else {
            pendingBackgroundSyncImport = true
            if backgroundSyncFlushTask == nil {
                backgroundSyncFlushTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled, let self else { return }
                    self.flushPendingSyncImportIfNeeded()
                }
            }
            return
        }
        pendingBackgroundSyncImport = false
        backgroundSyncFlushTask?.cancel()
        backgroundSyncFlushTask = nil
        applySyncImport()
    }

    /// Flushes any coalesced background CloudKit `.import` work immediately (called on macOS
    /// `didBecomeActiveNotification`, on quit before exporting, or when the 30 s timer fires).
    func flushPendingSyncImportIfNeeded() {
        backgroundSyncFlushTask?.cancel()
        backgroundSyncFlushTask = nil
        guard pendingBackgroundSyncImport else { return }
        pendingBackgroundSyncImport = false
        applySyncImport()
    }

    private func applySyncImport() {
        // Only what the import could have brought (lane speed-audit: every import walked all the
        // highlights' versions and hashed every chapter record): the highlights' versions when a
        // mark or a version arrived, the library when a chapter record did.
        // Highlights are read through liveMarks (lane N2's guard); a change to one always adds a version.
        let markCounts = [maintenanceActions.liveMarks().count, (try? context.fetchCount(FetchDescriptor<MarkVersion>())) ?? -1]
        if markCounts != importedMarkCounts {
            importedMarkCounts = markCounts
            // Highlights kept in step with their versions: an older build's changes adopted,
            // then each row set from its newest head (MarkVersions.swift, lane N2).
            do { try reconcileImportedMarks() } catch { Store.log.error("couldn't reconcile highlights: \(error.localizedDescription, privacy: .public)") }
        }
        // Books added on another device, or renamed, trashed or restored there (lane own-books).
        refreshOwnBooksIfChanged()
        // An older device's writing changes, adopted as pieces (WritingMigration.swift).
        moveLeavesInBackground()
        if keepsArchive { moveWritingInBackground() }
        var newest = FetchDescriptor<SourceChapter>(sortBy: [SortDescriptor(\.importedAt, order: .reverse)])
        newest.fetchLimit = 1
        let chapterStamp = [(try? context.fetchCount(FetchDescriptor<SourceChapter>())) ?? -1,
                            Int(((try? context.fetch(newest))?.first?.importedAt.timeIntervalSince1970 ?? -1).rounded())]
        if chapterStamp != importedChapterStamp {
            importedChapterStamp = chapterStamp
            buildLibraryFromSync()
        }
        // CloudKit imports do not report SwiftData model identifiers. Invalidate
        // conservatively once, after a successful import, never on export/setup. The page's
        // writing is keyed on its own revisions now, so another device's strokes show.
        syncImports += 1
        writingRevision += 1
        inkRevision += 1
        changed()
        // The prayer reads once per burst of imports, a second after its last event (a sync
        // delivers many; each read is the whole prayer graph on the main actor).
        importSurfacesTask?.cancel()
        importSurfacesTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.pulse.prayerRevision += 1
            self.pulse.prayerAvailabilityRevision += 1
            self.refreshSystemSurfaces()
            await self.loadPrayerAvailability()
        }
        // Work this window had open, taken up on another device meanwhile (UnfinishedWork.swift).
        reconcileWork()
    }

    /// CloudKit import maintenance uses the same independent reconciliation as Undo.
    func reconcileImportedMarks() throws {
        try maintenanceActions.reconcileMarks()
    }

    /// What a failed sync says in the sidebar (and on an iPad still waiting for Scripture): Core
    /// Data's own words, except for no iCloud account, which it gives only as "Cocoa error 134400".
    static func syncProblemWords(_ error: Error?, otherwise: String) -> String {
        guard (error as NSError?)?.code == 134400 else { return otherwise }
        #if os(macOS)
        return "this Mac isn’t signed in to iCloud (System Settings › your name)"
        #else
        return "this \(Device.name) isn’t signed in to iCloud (Settings › your name)"
        #endif
    }

    func importWeb(from url: URL = WebImport.archive) {
        do {
            let report = try WebImport.run(try Data(contentsOf: url), context: context, library: library, filesBeside: url.deletingLastPathComponent())
            var added = report
            added.problems = []
            message = added == WebImport.Report() ? "Nothing new to bring over" : "Brought over " + report.description
            // What the checks left out (words not in this NASB95, links to what isn't there), said once.
            if let first = report.problems.first {
                problem = report.problems.count == 1 ? first : "\(first). \(report.problems.count - 1) more left out the same way."
            }
            changed()
        } catch { report(error) }
    }
}
