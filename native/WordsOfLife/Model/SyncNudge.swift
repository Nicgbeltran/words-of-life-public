#if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))
import CloudKit
import CoreData
import Foundation
import Network
import ObjectiveC
#if canImport(AppKit)
import AppKit
#endif

/// Asks Core Data to send the study's changes when macOS hasn't let it (lane sync-now).
///
/// Core Data sends through a system job, one at a time for a store. On 2026-12-13 macOS cancelled
/// one as it started it and went on counting it as running, so every later send and download was
/// refused for over an hour, until the app came to the front (there Core Data does the work itself).
/// This gives Core Data's own send the first seconds, then runs the same requests it runs when the app
/// comes to the front, on the study's own coordinator: the same queue, the same place in the history,
/// so nothing is sent twice. What "sent" means stays `SyncLedger`'s, fed by Core Data's events only.
///
/// **Always the download, then the send** (found in the trial, 2026-12-13). A send carries the whole
/// record: from a Mac that hadn't downloaded, a notebook's new name put back the empty introduction
/// another device had just filled in. While macOS holds the send it holds the downloads too, so a held
/// Mac is always behind. Downloading first, Core Data merges the two, field by field. (What another
/// device sends in the second between the two is still open to it, as it is to Core Data's own send.)
@MainActor
final class SyncNudge {
    static let shared = SyncNudge()

    // MARK: When to ask

    /// When the next ask is due, with no clock of its own so the tests can give it one.
    struct Plan: Equatable {
        static let quiet: TimeInterval = 3
        static let ceiling: TimeInterval = 15, ceilingInFront: TimeInterval = 60
        static let steps: [TimeInterval] = [10, 30, 120], steady: TimeInterval = 600
        static let stuck: TimeInterval = 120
        /// After a launch, Core Data's own setup and first download come first (about 5 s).
        static let launch: TimeInterval = 20

        /// The first and the last change not yet in iCloud.
        private(set) var firstUnsent: Date?
        private(set) var lastChange: Date?
        /// Sends under way, Core Data's and ours (by event), and an ask with no answer yet.
        private(set) var sending: [UUID: Date] = [:]
        private(set) var asked: Date?
        private(set) var failures = 0
        private(set) var notBefore: Date?
        /// CloudKit's own "not before": a new change, the network or a wake never shortens it.
        private(set) var heldUntil: Date?

        var waiting: Bool { firstUnsent != nil }

        mutating func changed(at date: Date) {
            if firstUnsent == nil { firstUnsent = date }
            lastChange = max(lastChange ?? date, date)
            // A new change doesn't wait out the long step of an old failure.
            if let wait = notBefore { notBefore = min(wait, date.addingTimeInterval(Self.steps[1])) }
        }

        mutating func sendStarted(_ id: UUID, at date: Date) { sending[id] = date }

        mutating func sendEnded(_ id: UUID, start: Date, at date: Date, worked: Bool, retryAfter: TimeInterval? = nil) {
            sending[id] = nil
            guard waiting, let lastChange else { return }
            if worked {
                failures = 0
                notBefore = nil
                heldUntil = nil
                // The ledger's rule: only a send that began after the last change holds it.
                firstUnsent = lastChange > start ? lastChange : nil
            } else { failed(at: date, retryAfter: retryAfter) }
        }

        mutating func asking(at date: Date) { asked = date }

        /// The ask was answered. A send that ran has told its own end; a refused one is asked again.
        mutating func answered(at date: Date, worked: Bool, retryAfter: TimeInterval? = nil) {
            // Kept even from an answer that comes after another ask's: only a download's answer carries its wait.
            hold(from: date, retryAfter)
            guard asked != nil else { return }
            asked = nil
            // A failure its event has told is counted already. One that worked is told by its event, on its way;
            // should none come, the steps still apply, so nothing is asked over and over.
            guard waiting, (notBefore ?? .distantPast) <= date else { return }
            failed(at: date, retryAfter: retryAfter)
        }

        /// A change the last launch left unsent.
        mutating func leftOver(at date: Date) {
            changed(at: date)
            notBefore = date.addingTimeInterval(Self.launch)
        }

        /// The network, the account or the Mac is back: the steps start again.
        mutating func again(at date: Date) {
            failures = 0
            notBefore = waiting ? date.addingTimeInterval(Self.quiet) : nil
            sending = sending.filter { date.timeIntervalSince($0.value) < Self.stuck }
        }

        private mutating func failed(at date: Date, retryAfter: TimeInterval?) {
            let step = failures < Self.steps.count ? Self.steps[failures] : Self.steady
            failures += 1
            notBefore = date.addingTimeInterval(step)
            hold(from: date, retryAfter)
        }

        private mutating func hold(from date: Date, _ retryAfter: TimeInterval?) {
            guard waiting, let retryAfter else { return }
            heldUntil = max(heldUntil ?? .distantPast, date.addingTimeInterval(retryAfter))
        }

        /// When to ask next; nil when everything is in iCloud.
        func due(inFront: Bool) -> Date? {
            guard let firstUnsent, let lastChange else { return nil }
            var at = min(lastChange.addingTimeInterval(Self.quiet),
                         firstUnsent.addingTimeInterval(inFront ? Self.ceilingInFront : Self.ceiling))
            at = max(at, notBefore ?? at, heldUntil ?? at)
            // One under way is left to finish, unless its end never came.
            if let newest = (Array(sending.values) + [asked].compactMap { $0 }).max() {
                at = max(at, newest.addingTimeInterval(Self.stuck))
            }
            return at
        }
    }

    // MARK: Following the study

    private(set) var plan = Plan()
    /// The store's coordinator, seen as it opened; nil when the study isn't syncing.
    private nonisolated(unsafe) weak var coordinator: NSPersistentStoreCoordinator?
    private nonisolated(unsafe) var opening: NSObjectProtocol?
    private nonisolated(unsafe) var opensSyncing = false
    private var enabled = false
    private var hasAccount = true
    private var timer: Task<Void, Never>?
    private var awake: NSObjectProtocol?, awakeUntil: Task<Void, Never>?
    private var network: NWPathMonitor?, online = true
    private var wake: NSObjectProtocol?

    /// Before the store opens: keeps hold of its coordinator, which SwiftData doesn't give.
    nonisolated func watchOpening(of store: URL) {
        let path = store.standardizedFileURL.resolvingSymlinksInPath().path
        opening = NotificationCenter.default.addObserver(forName: .NSPersistentStoreCoordinatorStoresDidChange, object: nil, queue: nil) { [weak self] note in
            guard let self, let coordinator = note.object as? NSPersistentStoreCoordinator else { return }
            if coordinator.persistentStores.contains(where: {
                $0.url?.standardizedFileURL.resolvingSymlinksInPath().path == path && Self.mirrors($0)
            }) { self.coordinator = coordinator }
        }
    }

    /// Core Data keeps what mirrors a store in the store's options; one opened without iCloud has none.
    nonisolated static func mirrors(_ store: NSPersistentStore) -> Bool {
        guard let mirroring = store.options?["NSPersistentStoreMirroringOptionsKey"] as? [AnyHashable: Any] else { return false }
        return !mirroring.isEmpty
    }

    /// The store is open. Anything but a study syncing through iCloud is let go: asking such a store to send can trap.
    nonisolated func opened(syncing: Bool) {
        if let opening { NotificationCenter.default.removeObserver(opening) }
        opening = nil
        if !syncing { coordinator = nil }
        opensSyncing = syncing
    }

    /// Once the model follows sync. `unsentSince`: a change the last launch left unsent.
    func start(unsentSince: Date?) {
        guard opensSyncing, !enabled else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["WOL_SYNC_NUDGE"] == "0" { return }
        #endif
        guard coordinator != nil, SyncRequest.isKnown else {
            Store.log.error("changes wait for macOS to send them: \(self.coordinator == nil ? "the study's coordinator" : "Core Data's send request", privacy: .public) wasn't found")
            return
        }
        enabled = true
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.network(online) }
        }
        monitor.start(queue: .global(qos: .utility))
        network = monitor
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.again() }
        }
        if unsentSince != nil {
            plan.leftOver(at: .now)
            schedule()
        }
    }

    func changed(at date: Date = .now) {
        guard enabled else { return }
        plan.changed(at: date)
        stayAwake()
        schedule()
    }

    /// Core Data's events, ours and its own.
    func event(_ event: SyncLedger.Event, retryAfter: TimeInterval? = nil) {
        guard enabled, event.kind == .export else { return }
        if let end = event.end {
            plan.sendEnded(event.id, start: event.start, at: end, worked: event.succeeded, retryAfter: retryAfter)
        } else { plan.sendStarted(event.id, at: event.start) }
        schedule()
    }

    func account(available: Bool) {
        let back = available && !hasAccount
        hasAccount = available
        if back { again() } else { schedule() }
    }

    private func network(_ now: Bool) {
        defer { online = now }
        if now, !online { again() } else if !now { schedule() }
    }

    private func again() {
        guard enabled else { return }
        plan.again(at: .now)
        if plan.waiting { stayAwake() }
        schedule()
    }

    private func schedule() {
        timer?.cancel()
        timer = nil
        if !plan.waiting { letSleep() }
        guard enabled, hasAccount, let due = plan.due(inFront: NSApp?.isActive ?? false) else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow)), tolerance: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.ask()
        }
    }

    private func ask() {
        guard enabled, hasAccount, let coordinator, let due = plan.due(inFront: NSApp?.isActive ?? false) else { return }
        guard due.timeIntervalSinceNow <= 0.05 else { return schedule() }
        // Offline, nothing is asked: the network's return asks.
        if network?.currentPath.status == .unsatisfied { online = false; return }
        plan.asking(at: .now)
        Store.log.notice("asking Core Data to download, then send the study's changes")
        SyncRequest.downloadThenSend(on: coordinator) { [weak self] worked, why, retryAfter in
            Task { @MainActor in
                guard let self else { return }
                if !worked { Store.log.notice("the send was refused or failed: \(why ?? "no reason given", privacy: .public)") }
                self.plan.answered(at: .now, worked: worked, retryAfter: retryAfter)
                self.schedule()
            }
        }
        schedule()
    }

    // MARK: App Nap

    /// A napping app's 3 s can be half a minute: held off from a change until it is sent, a minute at most.
    private func stayAwake() {
        if awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Sending a change to iCloud")
        }
        awakeUntil?.cancel()
        awakeUntil = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.letSleep()
        }
    }

    private func letSleep() {
        awakeUntil?.cancel()
        awakeUntil = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
    }
}

/// Core Data's own requests to download and to send a mirrored store's changes, made by name (it has no public ones).
enum SyncRequest {
    enum Kind: String, CaseIterable {
        case download = "NSCloudKitMirroringImportRequest", send = "NSCloudKitMirroringExportRequest"
    }
    typealias Answer = @Sendable (_ worked: Bool, _ why: String?, _ retryAfter: TimeInterval?) -> Void

    private static let selector = NSSelectorFromString("initWithOptions:completionBlock:")
    private static let resultName = "NSCloudKitMirroringResult"
    private static let worked = NSSelectorFromString("success"), error = NSSelectorFromString("error")

    /// Whether this macOS still has them, with the initializer and the answer as they are known.
    static var isKnown: Bool {
        guard let result = NSClassFromString(resultName) else { return false }
        return Kind.allCases.allSatisfy { initializer($0) != nil } && result.instancesRespond(to: worked) && result.instancesRespond(to: error)
    }

    /// What Core Data answered. An answer it doesn't know is never read: a missing key would stop the app.
    static func read(_ result: AnyObject?) -> (worked: Bool, why: String?, retryAfter: TimeInterval?) {
        guard let result = result as? NSObject, result.responds(to: worked), result.responds(to: error) else {
            return (false, "an answer this version can't read", nil)
        }
        let problem = result.value(forKey: "error") as? NSError
        return ((result.value(forKey: "success") as? NSNumber)?.boolValue ?? false,
                problem.map { "\($0.domain) \($0.code)" }, problem.flatMap { retryAfter($0) })
    }

    /// CloudKit's wait, wherever the error carries it: on itself, under it, or on a record of a partial failure.
    static func retryAfter(_ error: NSError, depth: Int = 0) -> TimeInterval? {
        if let wait = error.userInfo[CKErrorRetryAfterKey] as? TimeInterval { return wait }
        guard depth < 4 else { return nil }
        var within = (error.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error]).map { $0.values.map { $0 as NSError } } ?? []
        if let under = error.userInfo[NSUnderlyingErrorKey] as? NSError { within.append(under) }
        return within.compactMap { retryAfter($0, depth: depth + 1) }.max()
    }

    private typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, AnyObject?, AnyObject?) -> Unmanaged<AnyObject>?

    private static func initializer(_ kind: Kind) -> (AnyClass, Make)? {
        guard let cls = NSClassFromString(kind.rawValue), cls is NSPersistentStoreRequest.Type,
              let method = class_getInstanceMethod(cls, selector),
              let types = method_getTypeEncoding(method), String(cString: types) == "@32@0:8@16@?24",
              let imp = class_getMethodImplementation(cls, selector) else { return nil }
        return (cls, unsafeBitCast(imp, to: Make.self))
    }

    /// A request, as Core Data makes one of its own (its default options).
    static func make(_ kind: Kind, _ done: @escaping Answer) -> NSPersistentStoreRequest? {
        guard let (cls, make) = initializer(kind),
              let blank = (cls as AnyObject).perform(NSSelectorFromString("alloc")) else { return nil }
        let block: @convention(block) (AnyObject?) -> Void = { result in
            let answer = read(result)
            done(answer.worked, answer.why, answer.retryAfter)
        }
        // `alloc` gives one count, the initializer takes it and gives one back: that one is taken here.
        return make(blank, selector, nil, unsafeBitCast(block, to: AnyObject.self))?.takeRetainedValue() as? NSPersistentStoreRequest
    }

    /// A send only once the download has worked: a failed or refused download sends nothing, and is asked again.
    static func downloadThenSend(on coordinator: NSPersistentStoreCoordinator, _ done: @escaping Answer) {
        run(.download, on: coordinator) { worked, why, retryAfter in
            guard worked else { return done(false, "the download: " + (why ?? "no reason given"), retryAfter) }
            run(.send, on: coordinator, done)
        }
    }

    /// Runs one off the main thread. `done` is told when Core Data answers, or at once when it can't be run.
    static func run(_ kind: Kind, on coordinator: NSPersistentStoreCoordinator, _ done: @escaping Answer) {
        guard let request = make(kind, done) else { return done(false, "no request", nil) }
        nonisolated(unsafe) let ask = request
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.perform {
            do { _ = try context.execute(ask) } catch {
                let error = error as NSError
                done(false, "\(error.domain) \(error.code)", nil)
            }
        }
    }
}
#endif
