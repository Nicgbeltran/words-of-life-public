#if DEBUG
import Foundation
import QuartzCore

/// Debug builds only, for SpeedUITests (`WOL_SPEED_DUMP=<file>`): what he feels, from inside the app.
/// A timer on the main run loop, in every mode. A gap between two ticks is a time the screen couldn't
/// answer, however it was caused, so a freeze needs no knowing where it comes from; XCUITest's own cost
/// neither hides nor inflates it. Each line is `stall <from> <to>`, in `systemUptime`, which the test
/// runner on the same simulator reads on the same clock, and once `first-frame <seconds since the
/// process began>`, by the rule `FirstFrame` gives for the commit having happened.
@MainActor
enum SpeedMeter {
    /// A gap shorter than this is a busy frame or two, not something felt. `WOL_SPEED_FELT` sets a finer one for a
    /// bench (lane w1-ink: the simulator on this Mac is about 2.5 times faster than his iPad, so 0.04 s here is 0.1 there).
    static let felt: TimeInterval = ProcessInfo.processInfo.environment["WOL_SPEED_FELT"].flatMap(Double.init).map { max(0.005, $0) } ?? TimingLog.felt
    private static var last = ProcessInfo.processInfo.systemUptime
    private static var file: FileHandle?

    static func startIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["WOL_SPEED_DUMP"], file == nil else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        file = FileHandle(forWritingAtPath: path)
        let began = TimingLog.processStart()
        let timer = Timer(timeInterval: 0.01, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        Task { @MainActor in
            await FirstFrame.handedOver()
            write(String(format: "first-frame %.3f\n", Date().timeIntervalSince(began)))
        }
    }

    /// The Bible's text committed to the screen (`first-content <seconds since the process began>`), once. `first-frame`
    /// is a timer's, and can land before the first layout. The tour's launch figure (lane speed-audit-17).
    static func firstContentCommitted() {
        guard file != nil, !wroteFirstContent else { return }
        wroteFirstContent = true
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { write(String(format: "first-content %.3f\n", Date().timeIntervalSince(TimingLog.processStart()))) }
        }
    }
    private static var wroteFirstContent = false

    /// A named moment in the log (`mark <name> <uptime>`), so a tour's stalls can be laid against its
    /// steps (DebugScene's `mark=` step, lane speed-audit). Nothing when the meter isn't running.
    static func mark(_ name: String) {
        guard file != nil else { return }
        write(String(format: "mark %@ %.3f\n", name.replacingOccurrences(of: " ", with: "_"), ProcessInfo.processInfo.systemUptime))
    }

    private static func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - last > felt { write(String(format: "stall %.3f %.3f\n", last, now)) }
        last = now
    }

    /// A line for the test beside the stalls: how many changes the page has had.
    static func note(_ line: String) {
        if file != nil { write(line + "\n") }
    }

    /// A named piece of main-thread work (TimingWork) and its seconds, `work <name> <seconds> <uptime at its end>`, when
    /// it took 2 ms or more: the bench names what ran inside each stall, as the device's log does (lane w1-ink).
    static func work(_ work: TimingWork, _ seconds: Double) {
        guard file != nil, seconds >= 0.002 else { return }
        write(String(format: "work %@ %.4f %.3f\n", work.name.replacingOccurrences(of: " ", with: "_"), seconds, ProcessInfo.processInfo.systemUptime))
    }

    /// How many times the drawing box's own body has run (lane w1-ink: a stroke should run it none).
    static var boxBodies = 0
    /// Counted from the box's body (`body <uptime>`): changes nothing on screen.
    static func boxBody() {
        boxBodies += 1
        if file != nil { write(String(format: "body %.3f\n", ProcessInfo.processInfo.systemUptime)) }
    }

    /// A page's strokes read on the main thread (`read <uptime>`, PencilConversion): no stroke should cause one.
    static func pageReadOnMain() {
        if file != nil { write(String(format: "read %.3f\n", ProcessInfo.processInfo.systemUptime)) }
    }

    /// The `changes` line: how many changes the page has had, how many times the page's strokes were read on the main
    /// thread (`pageStrokeReadsMain`) and how many times the box's body ran, since launch.
    static func changes(_ changes: Int) {
        guard file != nil else { return }
        let reads = ReaderWork.counts["pageStrokeReadsMain"] ?? 0
        write(String(format: "changes %d reads %d bodies %d at %.3f\n", changes, reads, boxBodies, ProcessInfo.processInfo.systemUptime))
    }

    private static func write(_ line: String) {
        try? file?.write(contentsOf: Data(line.utf8))
    }
}
#endif
