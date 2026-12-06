import Foundation

/// The places a study step can open (`opens:`), each the existing screen for the run's passage (S20,
/// lane w1-studies). Out of the panel's view so the tests reach them.
extension StudyWorkflows {
    /// Every tool, in the order Make a method's picker lists them (docs/claude-ops.md and server/mcp.py
    /// name the same twelve; tests/test_study_workflows.py holds them to it).
    static let toolOrder = ["crossrefs", "words", "commentary", "citations", "topics", "intro", "subjects",
                            "confessions", "search", "clauses", "compare", "sermonSearch"]

    /// A tool name a newer device could have written: letters only, up to 40.
    static func isWellFormedTool(_ name: String) -> Bool {
        (1...40).contains(name.count) && name.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }
    }

    /// The step's button, or nil for a tool this app doesn't know (no button: lane w1-studies retired
    /// the fall-through to the commentaries).
    static func toolLabel(_ tool: String) -> String? {
        switch tool {
        case "crossrefs": "Open cross references"
        case "words": "Open word study"
        case "commentary": "Open commentaries"
        case "citations": "Open sermon's citations"
        case "topics": "Open topics on these verses"
        case "intro": "Open the book's introduction"
        case "subjects": "Open the Topic Guide"
        case "confessions": "Open confessions on these verses"
        case "search": "Open Search"
        case "clauses": "Open the clause outline"
        case "compare": "Compare translations"
        case "sermonSearch": "Search Sermons"
        default: nil
        }
    }

    /// Study tools' way back to the study under way, the same words in the menu and the Mac's row.
    static func backLabel(_ run: StudyRun) -> String {
        "Back to the study · step \(run.stepNumber) of \(run.steps.count)"
    }

    /// The tool's name in Make a method's "Open beside" picker.
    static func toolName(_ tool: String) -> String {
        switch tool {
        case "crossrefs": "Cross references"
        case "words": "Word study"
        case "commentary": "Commentaries"
        case "citations": "Sermon's citations"
        case "topics": "Topics on the verses"
        case "intro": "The book's introduction"
        case "subjects": "Topic Guide"
        case "confessions": "Confessions on the verses"
        case "search": "Search"
        case "clauses": "Clause outline"
        case "compare": "Compare translations"
        case "sermonSearch": "Search Sermons"
        default: tool
        }
    }
}

/// What a step's tool did: opened a screen, opened one of the study column's research tabs (the
/// column shows them, not his writing), or couldn't, with the line that says why.
enum WorkflowToolOutcome: Equatable {
    case opened
    case researching
    case cannot(String)
}

extension AppModel {
    /// A run's passage in the Bible: its NASB95 verses, or a sermon's main passage (else the first it
    /// cited). Never a commentary's or a book's page (decision: NASB95 only).
    func workflowToolPassage(_ run: StudyRun) -> PassageRef? {
        if let a = run.anchor, a.resource == StudyBible.id {
            return PassageRef(book: a.book, chapter: a.chapter, verse: a.start, endVerse: a.end)
        }
        if let uid = run.sermonUID, let sermon = actions.sermon(uid) {
            return sermon.mainPassage ?? actions.passages(of: sermon).first?.passage
        }
        return nil
    }

    /// Opens a study step's tool on the run's passage (S20). The reader goes to the passage and selects
    /// it first, so each screen opens on the run's verses; the study stays under way in the study
    /// column (its panel, and "Back to the study" in Study tools, are the way back).
    @discardableResult
    func openWorkflowTool(_ tool: String, run: StudyRun) -> WorkflowToolOutcome {
        guard StudyWorkflows.tools.contains(tool) else { return .cannot("This step's tool needs a newer Words of Life") }
        if tool == "citations" {
            guard canReplaceEditor(), let uid = run.sermonUID else { return .cannot("Open a study on a sermon to see its citations") }
            editing = nil; enterSermon(uid); return .opened
        }
        // Tabs that don't need the passage.
        switch tool {
        case "search": searching = true; return .opened
        case "subjects": libraryOpening = .guide(""); return .opened
        default: break
        }
        guard let passage = workflowToolPassage(run) else {
            return .cannot(run.sermonUID == nil ? "The study's passage can't be read" : "Give the sermon a passage to use this step's tool")
        }
        if tool == "intro" {
            guard let intro = openLibrary.introduction(book: passage.book) else {
                return .cannot("No introduction to \(passage.book) on this device yet")
            }
            libraryOpening = .introduction(book: passage.book, source: intro.source.id)
            return .opened
        }
        if tool == "sermonSearch" {
            sermonSearch = SermonSearch.Opening(query: passage.formatted)
            return .opened
        }
        if tool == "clauses", !syntax.isAvailable { return .cannot("The clause outline isn't on this device yet") }
        // The rest work on the reader's verses: go there and select them (as the panel always did).
        studyColumn.pinned = nil
        show(passage)
        if let a = run.anchor, a.resource == StudyBible.id {
            selection = Selection(start: a.start, end: a.end, startOffset: a.startOffset, endOffset: a.endOffset)
        } else if let verse = passage.verse {
            selection = Selection(start: verse, end: passage.endChapter == nil ? (passage.endVerse ?? verse) : verse)
        }
        showingSermon = false; showingAll = false
        switch tool {
        case "clauses":
            #if os(iOS)
            if Device.isPhone {
                // The outline is the Bible tab's popover: go there, and its selection bar opens it once it
                // shows (SelectionBar, `pendingClauseOutline`), for these verses only.
                column = .content
                pendingClauseOutline = selection
                return .opened
            }
            #endif
            outliningClauses = true
            return .opened
        case "compare":
            column = .detail
            compareSelection()
            return .researching
        case "topics", "confessions":
            column = .detail
            openContextGroup(tool)
            return .researching
        default:
            // A verse's cross references are in the commentary tab's band on the Mac and the iPad (lane
            // Cross refs in the column); the stored step keeps saying "crossrefs".
            if tool == "crossrefs", AppModel.crossRefsInColumn { showCrossReferences(); return .opened }
            column = .detail
            studyColumn.tab = tool == "words" ? .words : tool == "crossrefs" ? .crossrefs : .commentary
            return .researching
        }
    }

    /// One of the Context tab's groups on the selected verses (Topics, Confessions), opened and scrolled
    /// to as Compare translations opens its own (CompareEntrance.swift).
    func openContextGroup(_ group: String) {
        AppModel.viewDefaults.set(group, forKey: "nativeStudyTab")
        studyColumn.tab = .context
        notesJump = "study-context"
        DispatchQueue.main.async { [weak self] in self?.studyColumn.scrollTarget = "library-" + group }
    }

    /// Starts a built-in method by its ID (`builtin:sermon-prep`…), for the front door and Today to call.
    /// Nothing happens for an ID that isn't a method here.
    func beginWorkflow(builtIn id: String) {
        guard let method = StudyWorkflows.builtIns.first(where: { $0.id == id }) else {
            problem = "That study method isn't in this version of Words of Life"; return
        }
        beginWorkflow(method)
    }

    /// The study under way in the study column, if any.
    var workflowUnderWay: StudyRun? {
        guard let uid = studyColumn.workflowUID, let run = actions.workflowRun(uid), run.deletedAt == nil else { return nil }
        return run
    }
}
