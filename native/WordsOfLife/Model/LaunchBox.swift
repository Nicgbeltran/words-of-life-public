import Foundation
import Observation

// No drawing box before the first frame (lane w1-launch-sermon, S15; docs/lanes/w1-launch-sermon.md). On his iPad the box at launch
// cost 1.0 to 5.5 s and held the first frame (a first launch of 0.160.0 was ended at 13.9 s with no frame at all): a
// sermon's tab restored in front opened its box inside the window's first build (`SermonBoxTab`'s `initial: true`),
// and a page recovered from a crash set `drawing` before the first window (`recoverDrawing`). One rule now: the box
// comes after the first frame.
//
// - A sermon's tab restored in front shows its waiting page, the sermon's title and "Opening the page…", and asks
//   `openSermonTabWhenFree`, the one way a sermon's tab opens its box. During the launch that waits until the
//   study's reading is built (`readWritingInSteps`'s steps, so the box finds it kept and doesn't build it inside its
//   own open: the 3.49 s `reading` of 2026-11-27), or a tap on "Opening the page…" opens it at once.
// - A recovered page is read and decided at launch as before (its note opened, the request built, the message), and
//   only shown at the hold's end: `endLaunchHold` shows it first, before anything that waited resumes.
// - While it waits it is the box (`recoveredPageWaits`): no other box opens, the editor isn't replaced and the note
//   isn't autosaved, as when the box is open. A Claude op or a tap in that moment is refused and says so; nothing goes
//   to a file. Only a box set past every opener (the `drawing` didSet's last resort) sets the waiting page's checkpoint
//   aside in a file of its own (`DrawingCheckpoint.setAside`) before the new box can write its own, never overwritten.
//
// The iPhone has no sermon tab: its sermon writing is the box over the whole screen, opened by him. At launch it shows
// the Bible, and a recovered page's box comes over it at the hold's end, as on the iPad and the Mac.

/// The launch's box, waiting for its turn. One per window model; only the app's own model ever waits.
@Observable @MainActor
final class LaunchBoxState {
    /// From the hold until the reading's steps are done: a sermon's tab restored in front shows "Opening the page…".
    var waits = false
    /// Tabs (a sermon's or a leaf's, by tab id) that asked for their box while it waited, in the order they asked.
    @ObservationIgnored var asked: [String] = []
    /// What else waits for the reading's steps, resumed once they're done (`loadPrayersWhenReady`).
    @ObservationIgnored var loads: [CheckedContinuation<Void, Never>] = []
    /// A page recovered from a crash, decided at launch and shown at the hold's end.
    @ObservationIgnored var recovered: AppModel.DrawingRequest?
    /// The note the recovered page belongs to, as it was opened for it.
    @ObservationIgnored var recoveredEditing: String?
    @ObservationIgnored var recoveredFolder: URL?
    /// The launch itself is opening the box (after the frame and the reading): named as the app's own work in the
    /// timing log, not as something he did, so the launch's measure goes on.
    @ObservationIgnored var opening = false
}

extension AppModel {
    /// Whether a sermon's tab shows "Opening the page…": the launch's box is waiting, and this tab could open.
    func sermonTabWaitsForLaunch(_ uid: String) -> Bool {
        (launchBox.waits || launchBox.recovered?.sermonUID == uid) && drawing == nil
    }

    /// The one way a sermon's tab opens its box (`SermonBoxTab`). `now`: his tap on the waiting page, which never
    /// waits. During a launch, before the reading's steps are done, it waits for them (`launchStepsDone`). A page
    /// recovered at launch and still waiting comes first: its tap shows it.
    func openSermonTabWhenFree(_ uid: String, now: Bool = false) {
        if launchBox.recovered != nil {
            if now { openWaitingBox() }
            return
        }
        let tab = TabPage.sermonScroll(uid).id
        guard drawing == nil, !sermonOpenWaiting, let sermon = actions.sermon(uid), sermon.deletedAt == nil,
              tiles.contains(tab) else { return }
        // With a leaf's tab in front of another tile too (lane leaf-tabs), the model picks which opens.
        guard now || boxTabPick == tab || !tiles.fronts.contains(tab) else { return }
        if launchBox.waits, !now {
            if !launchBox.asked.contains(tab) { launchBox.asked.append(tab) }
            return
        }
        launchBox.asked.removeAll { $0 == tab }
        openSermonBox(sermon)
    }

    /// A page recovered at launch is waiting for the hold's end (`keepRecoveredForLaunch`): until then it is the box.
    /// Every box opener, the editor's replacement (`canReplaceEditor`) and the note's autosave ask this first and stop,
    /// as they do while a box is open, so the page shows where it was left and never goes to a loose file. True (and
    /// the problem said) when it waits.
    func recoveredPageWaits(saying: Bool = true) -> Bool {
        guard launchBox.recovered != nil else { return false }
        if saying { problem = Self.recoveredPageWaitsProblem }
        return true
    }

    static let recoveredPageWaitsProblem = "A handwritten page you hadn’t finished is opening first. Try again once it’s open."

    /// A page recovered at launch, kept until the hold ends (`recoverDrawing`).
    func keepRecoveredForLaunch(_ request: DrawingRequest, folder: URL) {
        launchBox.recovered = request
        launchBox.recoveredEditing = editing?.id
        launchBox.recoveredFolder = folder
    }

    /// Shows the page recovered at launch: the hold's first act, or his tap on its tab's waiting page. Its note must
    /// still be the one it was opened in; if it isn't, the page is set aside in a file, never opened in another.
    func openWaitingBox() {
        guard let request = launchBox.recovered else { return }
        let folder = launchBox.recoveredFolder ?? Store.folder
        let wanted = launchBox.recoveredEditing
        launchBox.recovered = nil
        launchBox.recoveredEditing = nil
        launchBox.recoveredFolder = nil
        guard drawing == nil, editing?.id == wanted else {
            setRecoveredPageAside(folder: folder)
            return
        }
        launchBox.opening = true
        defer { launchBox.opening = false }
        drawing = request
        bringBoxTabForward(request)  // its sermon's tab, or its leaf's (lane leaf-tabs)
    }

    /// The last resort: a box set past every opener's `recoveredPageWaits` while a recovered page waits (`drawing`'s
    /// didSet). The page's checkpoint goes to a dated file of its own first, so the new box's first checkpoint can't
    /// overwrite it. No opener in the app reaches here (LaunchBoxTests).
    func setWaitingRecoveryAsideIfAnotherBoxOpens(_ opening: DrawingRequest?) {
        guard let opening, let waiting = launchBox.recovered, opening.id != waiting.id else { return }
        let folder = launchBox.recoveredFolder ?? Store.folder
        launchBox.recovered = nil
        launchBox.recoveredEditing = nil
        launchBox.recoveredFolder = nil
        setRecoveredPageAside(folder: folder)
    }

    private func setRecoveredPageAside(folder: URL) {
        let kept = DrawingCheckpoint.setAside(in: folder, slot: slot)
        message = Self.keptPageMessage(kept)
    }

    /// The reading's steps are done (or the launch held nothing): the tabs that asked open, the first still in front
    /// of its tile first. Nothing opens over a box already open.
    func launchStepsDone() {
        guard launchBox.waits else { return }
        launchBox.waits = false
        let loads = launchBox.loads
        launchBox.loads = []
        defer { for go in loads { go.resume() } }  // after the box, which is in front
        let asked = launchBox.asked
        launchBox.asked = []
        launchBox.opening = true
        defer { launchBox.opening = false }
        for tab in asked where drawing == nil && tiles.fronts.contains(tab) {
            switch TabPage(id: tab) {
            case .sermonScroll(let uid)?: openSermonTabWhenFree(uid)
            case .leaf(let uid)?: openLeafTabWhenFree(uid)
            default: break
            }
        }
    }
}
