import CoreFoundation
import Foundation
import os
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// What he felt, in real use, on every device (the author, 2026-11-09: "from now on, if the data from real
/// usage time could all be collected so it is easier for problems to always be found"; docs/lanes/real-use-timing.md).
/// Two observers on the main run loop time each pass through it; a pass of `felt` or longer is a stall the
/// screen couldn't answer through, however it was caused. No timer, so nothing runs while the app is idle, and
/// nothing here is in the path of a touch or the Pencil.
///
/// Timing and names only: an action is a `StaticString`, a `FeatureCatalog` case or a `TimingScreen`, and a screen a
/// `TimingScreen`, a closed list with nothing inside (TimingScreen.swift), so no word of his can be passed in. No `String`
/// goes in by any door here (`test_native_source` holds it). Read with `wol timing`.
@MainActor
enum TimingLog {
    /// A pass shorter than this is a busy frame or two, not something felt.
    nonisolated static let felt: TimeInterval = 0.05
    nonisolated static let fileName = "timing.jsonl"
    /// What the launch under way has reached, and the build that last launched here (LaunchPhases.swift).
    nonisolated static let launchFileName = "timing-launch.json"
    nonisolated static let buildFileName = "timing-build"

    /// The screen in front, asked for only when a stall has ended.
    static var screen: (@MainActor () -> TimingScreen)?

    private static var pass = Pass()
    private static var writer: Writer?
    private static var observers: [CFRunLoopObserver] = []
    private static var last: Action = .named("launch")
    private static var lastAt = uptime
    private static var awaitingContent = false
    private static var wroteContent = false
    private static var began = Date()
    /// He has done something since launching: a first page shown now isn't the launch's.
    private static var acted = false
    /// What the launch's times count from: the process's start, or the app's first line when iOS prewarmed it.
    private static var from = Date()
    /// A launch with no window when its first frame's moment came (a push woke the app, or its scene hadn't
    /// connected yet): the window made later is the launch's own when the process is young, and is timed from its
    /// own first body when it's old (`windowBody`), on the run loop's clock.
    private static var awaitingWindow = false
    private static var sawWindow = false
    private static var windowAt: Double?
    /// A launch (or a window made late) is being timed: its phases are filling and kept in their file
    /// (LaunchPhases.swift), until it is over (`endLaunch`). The one flag the run loop's observer reads for it.
    private static var launching = false
    /// Its first frame's row is written.
    private static var frameLogged = false
    /// When it was last busy, on the run loop's clock: the end of its last felt stall, its frame, its text.
    private static var busyUntil = 0.0
    /// How long a launch may go on being timed, the scene turning active is still part of it, and its text still
    /// its own: iOS can freeze the process.
    static var launchWithin: TimeInterval = 60
    /// A launch is over once its frame is out and it has felt no stall for this long: what waited for the first
    /// frame runs in the passes after it, with short quiet ones between (`endLaunchHold`), and is the launch's too.
    static var launchQuiet: TimeInterval = 2
    /// A window made within this of the process's start is the launch's own, its scene connecting after the first
    /// frame's moment; later, the process was woken with no window and he opened it afterwards. The launch hold's
    /// own limit (`AppModel.launchHoldLimit`): at 30 s a process a push woke and he opened soon after was logged
    /// as a launch with its idle seconds in the first frame's time (the review's second round).
    static var youngWithin: TimeInterval = 5
    // (Variables so a test can shorten them; nothing else sets them.)
    /// The run loop's clock when this launch began.
    private static var launchedAt = uptime

    /// The run loop's clock, the one place the log reads it. In a debug build a test can set it by hand
    /// (`clockForTest`): a pass's length then doesn't depend on how busy the Mac is.
    private static var uptime: TimeInterval {
        #if DEBUG
        if let clockForTest { return clockForTest }
        #endif
        return ProcessInfo.processInfo.systemUptime
    }

    enum Action: Sendable {
        case named(StaticString)
        case feature(FeatureCatalog)
        case opened(TimingScreen)
        /// The app's own work (w1-launch-sermon), by its TimingWork name: `app.reading`, `app.upkeep`…
        case own(TimingWork)

        var name: String {
            switch self {
            case .named(let name): name.description
            case .feature(let feature): feature.rawValue
            case .opened(let screen): "open " + screen.rawValue
            case .own(let work): "app." + work.name
            }
        }
    }

    /// Whether this launch logs, and where.
    enum Mode: Equatable {
        case off, real
        case folder(URL)
    }

    /// Only a Release build on a real device, opening the real study, writes the real log. A folder for a test is for
    /// Debug or simulator builds, and never the real one or inside it.
    nonisolated static func mode(startup: StoreStartup, environment: [String: String], isDebug: Bool, isSimulator: Bool, realFolder: URL) -> Mode {
        if environment["WOL_TIMING"] == "0" { return .off }
        if let path = environment["WOL_TIMING_DIR"], !path.isEmpty {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            return (isDebug || isSimulator) && StoreStartup.apart(folder, from: realFolder) ? .folder(folder) : .off
        }
        return startup.opensTheStudy && !isDebug && !isSimulator ? .real : .off
    }

    /// An empty file of this name beside the log turns it off at the next launch: the off switch on a real iPad.
    nonisolated static let offFileName = "timing-off"

    // MARK: Starting

    /// Only the app on the real study logs: debug copies, test runs and stray copies write nothing.
    static func start() {
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        switch mode(startup: Store.startup, environment: ProcessInfo.processInfo.environment, isDebug: isDebug,
                    isSimulator: StoreStartup.builtForSimulator, realFolder: localFolder) {
        case .off: break
        case .folder(let folder): start(writer: Writer(folder: folder, remote: nil))
        case .real:
            if !FileManager.default.fileExists(atPath: localFolder.appending(path: offFileName).path) {
                start(writer: Writer(folder: localFolder, remote: remoteFile))
            }
        }
    }

    static func start(writer: Writer, mode: CFRunLoopMode = .commonModes) {
        guard self.writer == nil else { return }
        self.writer = writer
        began = Date()
        lastAt = uptime
        launchedAt = lastAt
        observe(mode: mode)
        from = prewarmed ? began : processStart()
        // Where the launch's time goes (LaunchPhases.swift): filled from here and kept in a file beside the log
        // until the launch is over, and what a launch before this one had reached when it was cut short, logged now.
        LaunchPhases.begin(before: began.timeIntervalSince(from), keeping: { [writer] in writer.keepLaunch() })
        launching = true
        frameLogged = false
        busyUntil = launchedAt
        writer.beginLaunch()
        Task { @MainActor in
            await FirstFrame.handedOver()
            guard self.writer === writer else { return }
            // A launch he didn't ask for (a CloudKit push starts the app with no window) times nothing he waited for.
            if inFront {
                LaunchPhases.mark(.frame)
                launch("first-frame", Date().timeIntervalSince(from), phases: launching ? LaunchPhases.report() : nil)
                // The launch goes on: its text, and what waited for this frame, are still to come (`endLaunch`).
                frameLogged = true
                busyUntil = max(busyUntil, uptime)
            } else if sawWindow {
                // A window made and not in front (the Mac opened behind another app, an iPad woken by a push):
                // nobody waited for this launch, so it has no launch time. But it builds the whole window, and
                // the system ends it like any other when it takes too long: one row of its own says where its
                // time went up to here (lane launch-speed; an event of its own, so nothing counts it as a launch).
                wroteContent = true
                LaunchPhases.fact(.background)
                launch("launch-background", Date().timeIntervalSince(from), phases: LaunchPhases.report())
                endLaunch(nil)
            } else {
                // No window yet. Nothing is kept while there is none: the system may end a process nobody is
                // looking at whenever it likes. The table stays as it is for a window that comes soon (`windowBody`).
                wroteContent = true
                awaitingWindow = true
                launching = false
                LaunchPhases.stopKeeping()
                writer.launchReached()
            }
            last = .named("launch")
            lastAt = uptime
        }
    }

    /// A window's body ran (StudyWindows.swift; every time, so it costs one ask of the phases' table once the
    /// launch is over). The first is a mark of the launch. After a launch that had no window at its first frame's
    /// moment: in a young process this is that launch, its scene connecting late, and it goes on with everything it
    /// had reached; in an old one (a push woke the app, he opened it later) a late launch begins here, counted from
    /// this body as `window-frame`. Either way its file is kept again until it is over.
    static func windowBody() {
        guard LaunchPhases.open else { return }
        // Built out of sight: said with the launch's first window, so a launch the system ends before its first
        // frame's moment says so in what it leaves (`launch-cut-short`). Before the mark, whose write carries it.
        if !sawWindow, outOfSight { LaunchPhases.fact(.background) }
        sawWindow = true
        guard awaitingWindow, let writer else { return LaunchPhases.mark(.window) }
        awaitingWindow = false
        let now = uptime
        let young = now - launchedAt < youngWithin
        wroteContent = false
        awaitingContent = false
        acted = false
        frameLogged = false
        launching = true
        busyUntil = now
        if young {
            windowAt = nil
            LaunchPhases.mark(.window)
            LaunchPhases.keepAgain { [writer] in writer.keepLaunch() }
        } else {
            windowAt = now
            LaunchPhases.windowLater(keeping: { [writer] in writer.keepLaunch() })
        }
        Task { @MainActor in
            await FirstFrame.handedOver()
            guard self.writer === writer else { return }
            if inFront {
                LaunchPhases.mark(.frame)
                let phases = launching ? LaunchPhases.report() : nil
                if young { launch("first-frame", Date().timeIntervalSince(from), phases: phases) }
                else { launch("window-frame", uptime - now, phases: phases) }
                frameLogged = true
                busyUntil = max(busyUntil, uptime)
            } else {
                // A window made out of sight (the system's picture of the app): nobody waited for it.
                wroteContent = true
                endLaunch(nil)
            }
        }
    }

    /// The launch being timed is over: one closing row with everything it reached (`launch-settled`, or
    /// `window-settled` after a window made late), its seconds those of its last busy moment, and its file goes.
    /// With no `end`, nobody waited for it and it has no row.
    private static func endLaunch(_ end: LaunchPhases.End?) {
        guard launching else { return }
        launching = false
        if let end {
            var phases = LaunchPhases.report()
            phases.end = end
            if let windowAt { launch("window-settled", max(0, busyUntil - windowAt), phases: phases) }
            else { launch("launch-settled", began.timeIntervalSince(from) + max(0, busyUntil - launchedAt), phases: phases) }
        }
        LaunchPhases.close()
        writer?.launchReached()
    }

    /// iOS may start the process long before he opens the app; such a launch is timed from the app's first line.
    /// Read once: the environment is copied whole at each ask.
    nonisolated static let prewarmed: Bool = ProcessInfo.processInfo.environment["ActivePrewarm"] == "1"

    /// When the kernel started this process: the launch before the app's first line counts too.
    nonisolated static func processStart() -> Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return Date() }
        let began = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(began.tv_sec) + TimeInterval(began.tv_usec) / 1_000_000)
    }

    /// On iPhone and iPad, beside MetricKit's reports, where Finder and devicectl can read it.
    private static var localFolder: URL {
        #if os(iOS)
        Diagnostics.folder
        #else
        ReferenceData.folder.appending(path: "Timing", directoryHint: .isDirectory)
        #endif
    }

    /// This device's copy in the app's iCloud Drive container, which the Mac reads (`server/timing.py`).
    /// Only this device writes this file. Asked for off the main thread: iCloud can take a while to answer.
    private static var remoteFile: @Sendable () -> URL? {
        let name = "\(kind)-\(Device.id.prefix(8)).jsonl"
        return {
            FileManager.default.url(forUbiquityContainerIdentifier: ReferenceSync.containerID)?
                .appending(path: "Timing", directoryHint: .isDirectory).appending(path: name)
        }
    }

    private static var kind: String { Device.isPhone ? "iphone" : (Device.kind == "Mac" ? "mac" : "ipad") }

    // MARK: What he did last

    /// The button or action he just used, by a name written in the source.
    static func action(_ name: StaticString) { did(.named(name)) }
    /// One of the things already counted (FeatureUse.count feeds this; never call it beside a count).
    static func action(_ feature: FeatureCatalog) { did(.feature(feature)) }
    /// A page opened, where its count is too coarse to say which (`toolbar.page`).
    static func action(opened screen: TimingScreen) { did(.opened(screen)) }

    private static func did(_ action: Action) {
        acted = true
        last = action
        lastAt = uptime
        // What he does from here on isn't the launch's. Before its first frame nothing is his to do: an action
        // then is the launch's own (a sermon's box restored logs its opening), and the launch goes on.
        if launching, frameLogged { endLaunch(.action) }
    }

    /// The scene turned active: the action the stalls that follow it are laid against, as before. It never ends a
    /// launch: what it runs (the day's upkeep, the system's surfaces) is the launch's. And while a launch (or a
    /// window made late) is still on its way to the Bible's text it isn't something he did since launching: a
    /// scene turns active as its first frame draws, before or after the text by a pass, and counted as his it kept
    /// the text's row out of the log whenever it came first.
    static func foreground() {
        let now = uptime
        if acted || wroteContent || now - (windowAt ?? launchedAt) > launchWithin { acted = true }
        last = .named("foreground")
        lastAt = now
    }

    /// The Bible's text is on its way to the screen: it's there once this pass's commit is done.
    static func firstContent() {
        guard writer != nil, !wroteContent else { return }
        wroteContent = true
        awaitingContent = !acted
        LaunchPhases.mark(.content)
    }

    // MARK: Watching the run loop

    private static var observerMode: CFRunLoopMode = .commonModes

    private static func observe(mode: CFRunLoopMode) {
        observerMode = mode
        // First in line as a pass starts, last in line as one ends: after Core Animation's commit.
        let starts = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeTimers.rawValue, true, CFIndex.min) { _, activity in
            MainActor.assumeIsolated {
                let now = uptime
                // Lane w1-ink: the first round after a waking is the same pass, so its spans aren't let go there.
                let closes = activity == .afterWaiting || !pass.joinsWaking
                noted(activity == .afterWaiting ? pass.wake(now) : pass.round(now), closes: closes)
            }
        }
        let ends = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, true, CFIndex.max) { _, activity in
            MainActor.assumeIsolated {
                let now = uptime
                noted(activity == .beforeWaiting ? pass.sleep(now) : pass.left(now))
                if awaitingContent {
                    awaitingContent = false
                    // While it can still be the launch's text (or, after a window made late, that window's, counted
                    // from its first body): the scene turning active no longer rules a late one out, so the clock does.
                    // With what the launch reached, whether it is still being timed or was over before its text
                    // came (a tab in front that wasn't the Bible's, turned to later): the table keeps what it had
                    // at its end, and a text's row without it said nothing of where the time went.
                    let reached = LaunchPhases.report()
                    let phases = launching || !reached.marks.isEmpty ? reached : nil
                    if let windowAt {
                        if now - windowAt <= launchWithin { launch("window-content", now - windowAt, phases: phases) }
                    } else if now - launchedAt <= launchWithin {
                        launch("first-content", Date().timeIntervalSince(prewarmed ? began : processStart()), phases: phases)
                    }
                    busyUntil = max(busyUntil, now)
                }
                // A launch being timed is over once it has gone on as long as one may, or its frame is out, its text
                // isn't on its way and it has felt no stall for a while. One flag's read when none is.
                if launching {
                    if now - (windowAt ?? launchedAt) > launchWithin { endLaunch(.limit) }
                    else if frameLogged, !awaitingContent, now - busyUntil >= launchQuiet { endLaunch(.quiet) }
                }
            }
        }
        for observer in [starts, ends].compactMap({ $0 }) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, mode)
            observers.append(observer)
        }
    }

    private static func noted(_ stall: Pass.Stall?, closes: Bool = true) {
        // Lane w1-ink: the pass that just ended took its spans with it (TimingWork), felt or not.
        let work = closes ? TimingWork.endPass() : []
        guard let stall else { return }
        if launching { busyUntil = max(busyUntil, stall.began + stall.seconds) }
        var entry = Entry(at: Date(), event: "stall", seconds: stall.seconds, screen: screen?() ?? .launch, action: last,
                          ago: max(0, stall.began - lastAt), front: inFront, prewarm: nil)
        entry.work = work
        writer?.add(entry)
    }

    /// Lane w1-ink, for a test: the pass's spans as `noted` would take them, the slate cleared.
    static func endPassForTest() -> [(work: TimingWork, seconds: Double)] { TimingWork.endPass() }

    /// A launch's row, written at once (off this thread): the system may end a launch seconds after its frame, and
    /// a row waiting its half minute in memory would go with it.
    private static func launch(_ event: String, _ seconds: Double, phases: LaunchPhases.Report? = nil) {
        writer?.add(Entry(at: Date(), event: event, seconds: seconds, screen: nil, action: nil, ago: nil, front: nil, prewarm: prewarmed, phases: phases),
                    atOnce: true)
    }

    private static var inFront: Bool {
        #if DEBUG
        if let frontForTest { return frontForTest }
        #endif
        #if os(iOS)
        // Inactive still shows (a launch's first moments, Control Center pulled down over it).
        return UIApplication.shared.applicationState != .background
        #else
        return NSApp?.isActive ?? false
        #endif
    }

    /// The app is in the background as its first window is built (iPhone and iPad: a push or the installer
    /// started it). On the Mac a window's first body comes before the app is the one in front in any launch, so
    /// only the first frame's moment can say.
    private static var outOfSight: Bool {
        #if DEBUG
        if let frontForTest { return !frontForTest }
        #endif
        #if os(iOS)
        return UIApplication.shared.applicationState == .background
        #else
        return false
        #endif
    }

    // MARK: Leaving

    /// On going to the background: what's waiting, then this device's copy for the Mac, off the main thread and inside a
    /// background task, so iOS can't suspend the app with the file coordinator held.
    static func background() {
        guard let writer else { return }
        // A launch still being timed is over: he has left.
        if launching { endLaunch(.background) }
        #if os(iOS)
        var task = UIBackgroundTaskIdentifier.invalid
        let finish = { @MainActor in
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "Timing log") { MainActor.assumeIsolated { finish() } }
        writer.flush(copyNow: true) { DispatchQueue.main.async { MainActor.assumeIsolated { finish() } } }
        #else
        writer.flush(copyNow: true)
        #endif
    }

    /// On quitting (the Mac), the last thing done: what's waiting, and never long enough to be felt. No iCloud here.
    static func quitting() {
        // A launch still being timed is over, as when he leaves: its file mustn't read as a launch cut short.
        if launching { endLaunch(.background) }
        writer?.flushBriefly()
    }

    #if DEBUG
    /// A test says whether the app is in front (a test process never is).
    static var frontForTest: Bool?
    /// A test's own clock, moved by hand; nil is the real one.
    static var clockForTest: TimeInterval?

    /// A test's own log, its observers gone with it.
    static func stopForTest() {
        frontForTest = nil
        clockForTest = nil
        for observer in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, observerMode) }
        observerMode = .commonModes
        observers = []
        writer = nil
        screen = nil
        pass = Pass()
        last = .named("launch")
        wroteContent = false
        awaitingContent = false
        acted = false
        awaitingWindow = false
        sawWindow = false
        windowAt = nil
        launching = false
        frameLogged = false
        busyUntil = 0
        launchWithin = 60
        launchQuiet = 2
        youngWithin = 5
        LaunchPhases.close()
    }

    #endif

    // MARK: One pass

    /// One pass through the run loop: all the work of one waking, or of one time round without sleeping.
    struct Pass {
        struct Stall: Equatable {
            var began: Double
            var seconds: Double
        }

        /// iOS can freeze the process in the middle of a pass; a watchdog ends a real one long before this.
        /// The Mac has no such freeze and no such watchdog.
        var longest: Double = {
            #if os(iOS)
            60
            #else
            .infinity
            #endif
        }()
        private var began: Double?
        private var woke = false
        /// Lane w1-ink: the next `round` is the first after a waking, part of the same pass.
        var joinsWaking: Bool { woke }

        /// Woken: the work of this waking starts. It runs through the next `round`, its first.
        mutating func wake(_ now: Double) -> Stall? {
            let stall = closed(now)
            began = now
            woke = true
            return stall
        }

        /// Before timers. After a waking, part of the same pass; after anything else, a new one.
        mutating func round(_ now: Double) -> Stall? {
            if woke {
                woke = false
                return nil
            }
            let stall = closed(now)
            began = now
            return stall
        }

        /// About to sleep: the time asleep is nobody's.
        mutating func sleep(_ now: Double) -> Stall? {
            let stall = closed(now)
            began = nil
            woke = false
            return stall
        }

        /// The run loop was left. AppKit runs a click's or a key's work here, outside it, and a nested
        /// loop's caller goes on from here, so the time from now counts.
        mutating func left(_ now: Double) -> Stall? {
            let stall = closed(now)
            began = now
            woke = false
            return stall
        }

        private func closed(_ now: Double) -> Stall? {
            guard let began, now - began >= TimingLog.felt, now - began <= longest else { return nil }
            return Stall(began: began, seconds: now - began)
        }
    }

    // MARK: The file

    struct Entry: Sendable {
        var at: Date
        var event: String
        var seconds: Double
        var screen: TimingScreen?
        var action: Action?
        var ago: Double?
        var front: Bool?
        var prewarm: Bool?
        /// A launch's row: where its time went (LaunchPhases.swift).
        var phases: LaunchPhases.Report? = nil
        /// A launch cut short is logged by the launch after it: the version and build it was, when they aren't this one's.
        var was: Built? = nil
        /// Lane w1-ink: a stall's largest spans (TimingWork), written as `w` ({name: seconds}).
        var work: [(work: TimingWork, seconds: Double)] = []
    }

    /// A version and a build as the app's own Info.plist writes them: digits and dots, nothing else.
    struct Built: Sendable, Equatable {
        let version: String
        let build: String

        init?(version: String?, build: String?) {
            func plain(_ text: String?) -> String? {
                guard let text, (1...16).contains(text.count), text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
                return text
            }
            guard let version = plain(version), let build = plain(build) else { return nil }
            self.version = version
            self.build = build
        }
    }

    /// Who is writing: the same on every line, so a line needs nothing else to be read.
    struct Source: Sendable {
        var kind: String
        var model: String
        var os: String
        var version: String
        var build: String

        @MainActor static func here() -> Source {
            let info = Bundle.main.infoDictionary
            let v = ProcessInfo.processInfo.operatingSystemVersion
            var os = "\(v.majorVersion).\(v.minorVersion)"
            if v.patchVersion != 0 { os += ".\(v.patchVersion)" }
            return Source(kind: TimingLog.kind, model: hardware(), os: os,
                          version: info?["CFBundleShortVersionString"] as? String ?? "?", build: info?["CFBundleVersion"] as? String ?? "?")
        }

        private static func hardware() -> String {
            #if os(macOS)
            let key = "hw.model"
            #else
            let key = "hw.machine"
            #endif
            var size = 0
            sysctlbyname(key, nil, &size, nil, 0)
            guard size > 0 else { return "?" }
            var bytes = [CChar](repeating: 0, count: size)
            guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return "?" }
            return String(cString: bytes)
        }
    }

    /// Everything that touches a file, on one utility queue: never the main thread. The main thread only hands an
    /// entry over; the first one waiting schedules the next write, so an idle app has nothing scheduled either.
    final class Writer: @unchecked Sendable {
        static let maxWaiting = 200
        static let maxBytes = 512 * 1024
        static let keepBytes = 256 * 1024
        static let flushAfter: TimeInterval = 30
        static let copyEvery: TimeInterval = 600
        static let maxLaunchBytes = 64 * 1024

        let file: URL
        private let remote: (@Sendable () -> URL?)?
        private let source: Source
        private let queue = DispatchQueue(label: AppIdentity.timingLogQueue, qos: .utility)
        private let waiting = OSAllocatedUnfairLock(initialState: Waiting())
        private var lastCopy: Date?
        private var changedSinceCopy = false
        private var delay: TimeInterval
        /// What the launch under way has reached, until the launch is over; the build that last launched here. Derived,
        /// this device's, beside the log: neither is copied to iCloud Drive.
        var launchFile: URL { file.deletingLastPathComponent().appending(path: TimingLog.launchFileName) }
        var buildFile: URL { file.deletingLastPathComponent().appending(path: TimingLog.buildFileName) }
        /// This build's first launch on this device (read on the queue, before any row is written).
        private var firstOfBuild = false

        struct Waiting {
            var entries: [Entry] = []
            var scheduled = false
        }

        @MainActor init(folder: URL, remote: (@Sendable () -> URL?)?, flushAfter: TimeInterval = Writer.flushAfter, source: Source? = nil) {
            file = folder.appending(path: TimingLog.fileName)
            self.remote = remote
            self.delay = flushAfter
            self.source = source ?? Source.here()
        }

        /// Called on the main thread at the end of a stall. `atOnce`: written now, on the queue, and not copied to
        /// iCloud Drive for it (a launch's rows).
        func add(_ entry: Entry, atOnce: Bool = false) {
            let schedule = waiting.withLock { state -> Bool in
                state.entries.append(entry)
                if state.entries.count > Self.maxWaiting { state.entries.removeFirst(state.entries.count - Self.maxWaiting) }
                let was = state.scheduled
                state.scheduled = true
                return !was
            }
            if atOnce { queue.async { [self] in write(copyNow: false, mayCopy: false) } }
            else if schedule { queue.asyncAfter(deadline: .now() + delay) { [self] in write(copyNow: false) } }
        }

        // MARK: A launch

        /// As a launch begins, off the main thread: a launch before this one that never reached its first frame left
        /// what it had reached in its file, which becomes a `launch-cut-short` row; and whether this build has
        /// launched here before.
        func beginLaunch() {
            queue.async { [self] in
                let fm = FileManager.default
                // Its own file is a kilobyte; anything else of that name is taken away unread.
                let size = (try? fm.attributesOfItem(atPath: launchFile.path))?[.size] as? Int ?? 0
                if size > Self.maxLaunchBytes { try? fm.removeItem(at: launchFile) }
                if let data = try? Data(contentsOf: launchFile) {
                    if let kept = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                        var report = LaunchPhases.Report(kept: kept)
                        // A launch in the background that reached nothing but the app's own start had nobody waiting.
                        if report.marks.count > 1 || report.late {
                            let at = (kept["t"] as? String).flatMap { Self.stamp.date(from: $0) } ?? Date()
                            report.first = kept["first"] as? Bool ?? false
                            let entry = Entry(at: at, event: "launch-cut-short", seconds: report.at, screen: nil, action: nil, ago: nil, front: nil,
                                              prewarm: kept["prewarm"] as? Bool ?? false, phases: report,
                                              was: Built(version: kept["v"] as? String, build: kept["b"] as? String))
                            if (try? append([entry])) != nil { changedSinceCopy = true }
                        }
                    }
                    try? fm.removeItem(at: launchFile)
                }
                let build = source.version + " " + source.build
                firstOfBuild = (try? String(contentsOf: buildFile, encoding: .utf8)) != build
                if firstOfBuild {
                    try? fm.createDirectory(at: buildFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? Data(build.utf8).write(to: buildFile, options: .atomic)
                }
            }
        }

        /// What the launch has reached so far, into its file: asked for by a mark (any thread), written here.
        func keepLaunch() {
            // When it was last heard from: a launch the system ends was alive at its last mark.
            let asked = Date(), prewarm = TimingLog.prewarmed
            queue.async { [self] in
                guard let report = LaunchPhases.kept() else { return }
                var row = report.reached
                row["t"] = Self.stamp.string(from: asked)
                row["v"] = source.version
                row["b"] = source.build
                row["prewarm"] = prewarm
                if firstOfBuild { row["first"] = true }
                // Checked first: what isn't JSON raises there, past any `try`.
                guard JSONSerialization.isValidJSONObject(row),
                      let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
                try? FileManager.default.createDirectory(at: launchFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: launchFile, options: .atomic)
            }
        }

        /// The launch reached its first frame (or has no window to reach it with): its file goes.
        func launchReached() {
            queue.async { [self] in try? FileManager.default.removeItem(at: launchFile) }
        }

        func flush(copyNow: Bool, done: (@Sendable () -> Void)? = nil) {
            queue.async { [self] in
                write(copyNow: copyNow)
                done?()
            }
        }
        func flushAndWait() { queue.sync { [self] in write(copyNow: false, mayCopy: false) } }

        /// For quitting: gives the file a quarter of a second and goes on regardless.
        func flushBriefly() {
            let done = DispatchSemaphore(value: 0)
            queue.async { [self] in
                write(copyNow: false, mayCopy: false)
                done.signal()
            }
            _ = done.wait(timeout: .now() + 0.25)
        }

        private func write(copyNow: Bool, mayCopy: Bool = true) {
            let entries = waiting.withLock { state -> [Entry] in
                let entries = state.entries
                state.entries = []
                state.scheduled = false
                return entries
            }
            if !entries.isEmpty {
                try? append(entries)
                changedSinceCopy = true
            }
            if mayCopy, changedSinceCopy, copyNow || lastCopy.map({ Date().timeIntervalSince($0) >= Self.copyEvery }) ?? true { copy() }
        }

        private func append(_ entries: [Entry]) throws {
            let fm = FileManager.default
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let data = Data(entries.map(line).joined().utf8)
            try handle.write(contentsOf: data)
            if try handle.offset() > UInt64(Self.maxBytes) { try trim() }
        }

        /// The newest `keepBytes`, from the start of a whole line.
        private func trim() throws {
            let all = try Data(contentsOf: file)
            guard all.count > Self.keepBytes else { return }
            let tail = all.suffix(Self.keepBytes)
            guard let newline = tail.firstIndex(of: 0x0A) else { return }
            try Data(tail[tail.index(after: newline)...]).write(to: file, options: .atomic)
        }

        private static let stamp: ISO8601DateFormatter = ISO8601DateFormatter()

        func line(_ entry: Entry) -> String {
            var row: [String: Any] = [
                "t": Self.stamp.string(from: entry.at), "e": entry.event, "d": (entry.seconds * 1000).rounded() / 1000,
                "kind": source.kind, "model": source.model, "os": source.os, "v": source.version, "b": source.build,
            ]
            if let screen = entry.screen { row["scr"] = screen.rawValue }
            if let action = entry.action { row["act"] = action.name }
            if let ago = entry.ago { row["ago"] = (ago * 1000).rounded() / 1000 }
            if let front = entry.front { row["front"] = front }
            if let prewarm = entry.prewarm { row["prewarm"] = prewarm }
            if var phases = entry.phases {
                // A launch cut short says for itself whether it was its build's first; a row of this launch asks here.
                if entry.event != "launch-cut-short" { phases.first = firstOfBuild }
                let added = entry.event == "launch-cut-short" ? phases.reached : phases.fields
                row.merge(added) { own, _ in own }
            }
            if let was = entry.was { row["v"] = was.version; row["b"] = was.build }
            // Lane w1-ink: which work ran in the stall, by the names written in TimingWork.swift.
            if !entry.work.isEmpty {
                var spans: [String: Double] = [:]
                for item in entry.work where item.seconds.isFinite { spans[item.work.name] = (item.seconds * 1000).rounded() / 1000 }
                row["w"] = spans
            }
            // Checked first: what isn't JSON (a number that isn't one) raises there, past any `try`.
            guard JSONSerialization.isValidJSONObject(row) else { return "" }
            guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return "" }
            return String(decoding: data, as: UTF8.self) + "\n"
        }

        private func copy() {
            lastCopy = Date()
            guard let target = remote?(), let data = try? Data(contentsOf: file) else { return }
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try ReferenceSync.coordinateWriting(target) { try data.write(to: $0, options: .atomic) }
                changedSinceCopy = false
            } catch {
                Store.log.error("Timing log not copied to iCloud Drive: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

// MARK: w1-launch-sermon: the app's own work, named in the stalls after it (S17)

extension TimingLog {
    /// The app's own work starting (the reading's steps after a launch, the upkeep on coming to the front, the quiet
    /// moment's reads…), named for the stalls that follow it as an action is: his iPhone logged 519 felt stalls on the
    /// Bible page in a week with no named action near them. A TimingWork case (lane ink's one list of names), written
    /// `app.<name>`, so nothing of his comes in. Unlike `action` it isn't his: it never ends a launch's measure, and a
    /// first page shown after it is still the launch's.
    static func ownWork(_ work: TimingWork) {
        last = .own(work)
        lastAt = uptime
    }
}
