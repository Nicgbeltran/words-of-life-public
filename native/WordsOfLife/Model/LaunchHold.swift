import CryptoKit
import Foundation
import os
import Photos
import SwiftData
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#else
import AppKit
#endif

// The launch's first frame comes first (the author, 2026-11-03: "it also takes SO LONG to open, all on
// a black screen. Fix that."; docs/lanes/fast-launch.md, docs/reliability/slow-launch-on-black-2026-11-03.md).
// Everything the first window doesn't need to draw waits until it has: the prayer lists, the widget and
// the shared notes (`lifecycleMaintenance`, `refreshSystemSurfaces`), the margin's glosses, the Mac's
// archive, the move of handwriting. What the chapter needs of the handwriting (the verses pasted
// words name) comes from what the last launch read (`MentionWords`) and is checked afterwards.

/// Whether the first frame has been handed over. A timer fires only once its run loop has gone back
/// to waiting, and Core Animation commits just before it waits; a main-queue task or a `.task` runs
/// before the commit, so one that does heavy work holds the frame. Three ticks: the first commit, and
/// any pass the first one set off (the page's real width).
@MainActor
enum FirstFrame {
    static func handedOver(ticks: Int = 3) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var left = ticks
            let timer = Timer(timeInterval: 0.03, repeats: true) { timer in
                left -= 1
                guard left <= 0 else { return }
                timer.invalidate()
                done.resume()
            }
            RunLoop.main.add(timer, forMode: .common)
        }
    }
}

extension AppModel {
    /// How long a launch that opens no window (in the background, or restoring none) holds on.
    static let launchHoldLimit: TimeInterval = 5
    /// How long after the first frame the handwriting is read, to check the kept words.
    static let mentionWordsDelay: Duration = .seconds(1.5)

    /// Called once by App.init, for the app's own model. Windows of their own never hold.
    func holdLaunch(folder: URL = Store.folder) {
        launchHeld = true
        launchFolder = folder
        // No drawing box before the first frame: a sermon's tab restored in front waits for the reading's steps (LaunchBox.swift, w1-launch-sermon).
        launchBox.waits = true
        let kept = MentionWords.read(in: folder)
        mentionWords = kept
        adoptDrawingWords(kept)
        // Cold only when how words are read changed (`readingVersion`), not on every new build (lane w1-launch-sermon, S16).
        if !kept.readsAsNow { LaunchPhases.fact(.coldWords) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.launchHoldLimit))
            if launchHeld { LaunchPhases.fact(.holdTimer) }
            endLaunchHold()
        }
    }

    /// The first window's task: the first frame, then what waited for it. Not cancellable, so a
    /// window that goes away can't strand the hold (the leaf wait's lesson, 2026-11-01).
    func finishLaunchHold() async {
        guard launchHeld else { return }
        await FirstFrame.handedOver()
        endLaunchHold()
    }

    func endLaunchHold() {
        guard launchHeld, let folder = launchFolder else { return }
        launchHeld = false
        LaunchPhases.mark(.held)
        // A page recovered from a crash, decided at launch: shown first, before anything that waited (LaunchBox.swift, w1-launch-sermon).
        openWaitingBox()
        let waiting = launchWaiting
        launchWaiting = []
        for go in waiting { go.resume() }
        launchFollowUp = Task { @MainActor in
            // A breath between these, so a touch on the page goes through.
            try? await Task.sleep(for: .milliseconds(30))
            // The study-wide reading first, a step at a time: the upkeep below reads it, and on a chapter no
            // sermon or leaf stands on the first layout no longer builds it (lane launch-speed).
            await readWritingInSteps()
            // The reading kept: a sermon's tab restored in front opens its box now (LaunchBox.swift, w1-launch-sermon).
            launchStepsDone()
            await MainSteps.begin()
            TimingLog.ownWork(.upkeep)  // w1-launch-sermon: named in the stalls they cause
            lifecycleMaintenance(force: true)
            MainSteps.ended()
            try? await Task.sleep(for: .milliseconds(30))
            TimingLog.ownWork(.surfaces)
            refreshSystemSurfaces()
            // The photo picker's library, made once on a worker: the drawing box's first open made it in its
            // body (lane speed-audit-12: 47 of the sampled open's 1,134 main-thread samples).
            Task.detached(priority: .utility) { _ = PHPhotoLibrary.shared() }
            UserActivity.start()
            warmSoon(after: .seconds(8))  // Today's and the box's reads in the first quiet moment (lane speed-audit-3)
            try? await Task.sleep(for: Self.mentionWordsDelay)
            await settleMentionWords(folder: folder)
        }
    }

    /// The study-wide reading of the writing, built after the first frame in five passes of the main thread
    /// with the window given a turn between them (`MainSteps`): the coverage index, every writing change, the
    /// accepted reading, the rule's sources, the rule's walk for the sermon marks. Until lane launch-speed every chapter's first layout built all of
    /// it before the first frame, for its sermon marks; now only a chapter with a leaf or a sermon does, and
    /// for the others this is where it is built, so that what reads it next (the upkeep's prayer and question
    /// lists, the leaf move, his first note) finds it kept and no single pass after the frame carries it whole.
    /// Each step asks the study's own kept read, so a save between two steps is followed as any other is; a
    /// step whose read is already kept does nothing.
    func readWritingInSteps() async {
        let study = studyAccess
        // With edits not yet saved nothing of it is kept, so nothing is read: the save's own readers build it.
        func step(_ read: @escaping (StudyActions) -> Void) async {
            await MainSteps.step {
                TimingLog.ownWork(.reading)  // w1-launch-sermon: named in the stall it may cause
                _ = study.withActions { actions in if !actions.context.hasChanges { read(actions) } }
            }
        }
        await step { _ = LeafMigrationCache.of($0.context).index($0) }
        await step { _ = $0.studyWritingChanges() }
        await step { _ = $0.acceptedLeafReading() }
        await step { _ = $0.acceptedLeafRuleSources() }
        // The rule's walk and the sermon pieces with a stroke shown: his first turn to a chapter a sermon
        // could mark (Sunday's passage) asks for them, and every launch's first layout used to leave them kept.
        await step { _ = $0.sermonShownPieces() }
        LaunchPhases.mark(.stepped)
    }

    /// The books that are one book (`bookAliases`), worked out on a worker while the launch gets on: the
    /// sidebar's reading list asks in the window's first build, and listing every classic book and every vault
    /// document from a cold disk held it 465 ms on the Mac. Reference data only, read as the Library's catalog
    /// already is on its worker (`warmCatalog`), through a shelf of its own over the same readers. Nothing is
    /// kept between launches, and whoever asks first gets the same map: `WarmedOnce`.
    func warmAliases() {
        let (classic, vault, library, sermons, warm) = (classicBooks, self.vault, openLibrary, self.sermons, aliasWarm)
        Task.detached(priority: .userInitiated) {
            _ = warm.value { Catalog.aliasMap(shelf: ReadingShelf(classic: classic, vault: vault, library: library, sermons: sermons)) }
            LaunchPhases.mark(.aliased)
        }
    }

    /// Decodes every piece of writing on a worker while the launch gets on: the first chapter with
    /// writing on it needs them all (an erase can reach writing anywhere, `WritingRule.shown`), which
    /// took about 620 ms of the main thread on a copy of his study. `PieceElements` holds the result
    /// behind its lock; the main thread decodes what isn't there yet, as it always has. Only bytes
    /// cross to the worker: SwiftData stays on this actor (native/AGENTS.md), and
    /// `readableWritingPieces` never touches a piece whose file is missing.
    /// Shared among the cores (lane ipad-2x): one worker got through it in about 2.5 s, and the first layout of a
    /// chapter with a leaf on it, which needs every piece half-way through that, decoded the rest itself.
    func warmWriting() {
        let rows = actions.readableWritingPieces().map { (uid: $0.uid, bytes: $0.elements) }
        let workers = Self.warmers(cores: ProcessInfo.processInfo.activeProcessorCount, rows: rows.count)
        Task.detached(priority: .userInitiated) {
            await withTaskGroup(of: Void.self) { group in
                for first in 0..<workers {
                    group.addTask {
                        for row in stride(from: first, to: rows.count, by: workers) {
                            autoreleasepool { _ = PieceElements.read(rows[row].uid, rows[row].bytes) }
                        }
                    }
                }
            }
            LaunchPhases.mark(.warmed)
            // The strokes' values after them, in the background: a page built later finds them decoded.
            await Task.detached(priority: .utility) {
                for row in rows { for element in PieceElements.read(row.uid, row.bytes) { ElementValues.warm(element) } }
            }.value
        }
    }
    /// How many workers share the launch's decoding: half the cores, four at most, so the screen's thread keeps its own.
    nonisolated static func warmers(cores: Int, rows: Int) -> Int { rows < 64 ? 1 : max(1, min(4, cores / 2)) }

    /// Waits for the hold's end; returns at once when nothing is held.
    func afterLaunchHold() async {
        guard launchHeld else { return }
        await withCheckedContinuation { launchWaiting.append($0) }
    }

    /// The prayers Today, the sidebar and the prayer pages show (`PrayerPresentationLoader`). A launch that came up on
    /// Today asked for them before the window's first frame, and the prayers marked in his handwriting need the
    /// study-wide reading: the whole of it was built in front of the frame, the writing decoded on the main thread
    /// beside the worker decoding the same (2.1 s of a 3.5 s block on his iPad, lane ipad-2x). They wait until the
    /// launch's steps have built it, as the rest of Today has waited for the frame since lane fast-launch. At any
    /// other time they load at once, in the same turn, as they did.
    func loadPrayersWhenReady(at date: Date) async {
        await launchReadingBuilt()
        guard !Task.isCancelled else { return }  // the card is gone, or asks again for another day
        loadPrayerPresentation(at: date)
    }
    /// Waits, while a launch is held, for the steps that build the study-wide reading; no wait at all at any other time.
    func launchReadingBuilt() async {
        guard launchBox.waits else { return }
        await withCheckedContinuation { launchBox.loads.append($0) }
    }

    // MARK: The daily backup

    /// The daily copy, as the app goes out of sight (its snapshot holds the main actor for 1.4–2 s:
    /// `StudyExport`, `StudyActions` and the models it reads belong to it, so it can't go elsewhere).
    /// Today's file, then, comes at the first of these: leaving the app, a quiet moment, or how long
    /// it may wait (`LifecycleBackups.mayStart`). Atomic, so being stopped costs only a retry.
    func takeDueBackup() {
        guard keepsArchive, !launchHeld else { return }
        let status = pulse.backupStatus
        #if os(iOS)
        let grant = BackgroundGrant()
        grant.id = UIApplication.shared.beginBackgroundTask(withName: "Daily backup") { grant.end() }
        #endif
        status.check(context, force: true)
        Task { @MainActor in
            while status.running { try? await Task.sleep(for: .milliseconds(100)) }
            #if os(iOS)
            grant.end()
            #endif
        }
    }

    /// Quitting before the quiet moment came: written here and now, since nothing runs after this.
    func takeDueBackupOnQuitting() {
        if keepsArchive { Backups.runIfDue(context) }
    }

    /// Whether the due backup may start now, while the app is in use.
    func backupMayStart(waited: TimeInterval) -> Bool {
        LifecycleBackups.mayStart(idle: UserActivity.idle, waited: waited, writing: drawing != nil || sermonScrollInFront)
    }
}

/// A value worked out once, by whoever gets to it first, under an unfair lock held through the work: a worker
/// that began it is waited for by anyone who asks meanwhile (the lock gives the waiter's priority to the thread
/// that holds it), and nobody is handed a default. The launch's worker and the main thread share one of these
/// for what the first window asks for (`warmAliases`).
final class WarmedOnce<Value: Sendable>: @unchecked Sendable {
    private let made = OSAllocatedUnfairLock(initialState: Value?.none)
    func value(_ work: () -> Value) -> Value {
        made.withLockUnchecked { kept in
            if let kept { return kept }
            let value = work()
            kept = value
            return value
        }
    }
    /// Whether it has been worked out (tests).
    var isMade: Bool { made.withLock { $0 != nil } }
}

#if os(iOS)
/// One background-task grant, ended once.
@MainActor
private final class BackgroundGrant {
    var id = UIBackgroundTaskIdentifier.invalid
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

// MARK: Is he using it?

/// How long since the last touch or key: when a pause of main for a backup won't be felt.
@MainActor
enum UserActivity {
    #if os(iOS)
    private static var lastTouch = Date.now
    private static var watching: NSObjectProtocol?

    static var idle: TimeInterval { Date.now.timeIntervalSince(lastTouch) }

    /// Listens on every window, without taking part: the recognizer hears a touch begin and fails at
    /// once, so it never delays or cancels one, the Pencil's included (native/AGENTS.md › Ink).
    static func start() {
        guard watching == nil else { return }
        lastTouch = .now
        func listen(on window: UIWindow) {
            guard !(window.gestureRecognizers ?? []).contains(where: { $0 is Listener }) else { return }
            window.addGestureRecognizer(Listener())
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach(listen)
        }
        watching = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { if let window = note.object as? UIWindow { listen(on: window) } }
        }
    }

    private final class Listener: UIGestureRecognizer {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            MainActor.assumeIsolated { UserActivity.lastTouch = .now }
            state = .failed
        }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    }
    #else
    #if DEBUG
    /// The tour's last step (DebugScene, `WOL_DEMO`): each step stands for a click, so the idle time a
    /// deferred read waits for runs from it, as from his input. Without it the tour's app, not in front,
    /// counted as idle for ever, and the warm-up and the archive ran a second after each change, on the
    /// next step (lane speed-audit-8). Nil outside a tour.
    nonisolated(unsafe) static var demoInput: Date?
    #endif
    /// In another app, nobody feels it; otherwise the system's time since the last input.
    static var idle: TimeInterval {
        #if DEBUG
        if let demoInput { return Date.now.timeIntervalSince(demoInput) }
        #endif
        guard NSApp?.isActive == true else { return .infinity }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
    static func start() {}
    #endif
}

// MARK: What notes' handwriting says, kept between launches

/// The words pasted into each note's handwriting (`AppModel.drawingWords`), as the last launch read
/// them. Reading them again decodes every stroke on the main actor (about a second, a Mac simulator's,
/// before the first chapter could draw). Derived data, this device's, beside the store: delete it and
/// the next launch reads again. Until the check after the first frame only `noteMentions` takes them.
/// After it, when no writing has been added or taken off (`fits`), they stand in for the read for
/// every reader of a note's words, as the app's own memo of them does through a session.
struct MentionWords: Codable, Sendable {
    struct Entry: Codable, Sendable {
        /// A hash of the note's body when it was read.
        var body: String
        var text: String
    }
    /// How they were read: `readingVersion` when they were (nil in a file from before lane w1-launch-sermon, read as cold).
    /// Until w1-launch-sermon they were kept by build, so every release threw them away and its first launch read every
    /// note's handwriting again on the main thread.
    var reading: Int?
    /// `StudyActions.writingSignature()` when they were read: writing added or taken off since means
    /// they may be out of date.
    var signature: [Int] = []
    var notes: [String: Entry] = [:]
    /// The words in each old drawing, by its uid. A saved drawing never changes, so these hold for
    /// as long as they're read the same way; the sermons in the sidebar ask for them in the first frame.
    var drawings: [String: String] = [:]

    /// How the words in handwriting are read (`DrawingTexts.words`, `StudyActions.drawingWords`,
    /// `AppModel.drawingWords`). Bump it when any of them changes what it gives: `test_native_source` keeps a hash of
    /// the three and fails until it is bumped (`MentionWordsReadingVersionTests` there).
    nonisolated static let readingVersion = 1
    /// Kept by the reading this build does: last launch's words hold (for old drawings, and until the check for notes).
    var readsAsNow: Bool { reading == Self.readingVersion }
    nonisolated static func file(in folder: URL) -> URL { folder.appending(path: "LaunchCache/mention-words.json") }
    nonisolated static func hash(_ body: String) -> String {
        SHA256.hash(data: Data(body.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    /// What the last launch kept; none on a first launch (notes' typed words alone until the read).
    nonisolated static func read(in folder: URL) -> MentionWords {
        guard let data = try? Data(contentsOf: file(in: folder)), let kept = try? JSONDecoder().decode(MentionWords.self, from: data) else { return MentionWords() }
        return kept
    }
    nonisolated func write(in folder: URL) {
        let target = Self.file(in: folder)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: target, options: .atomic)
    }
    func fits(signature: [Int]) -> Bool { readsAsNow && self.signature == signature }
}
