import XCTest

/// The release gate (native/tools/release-gate.sh; docs/verification.md › "The release gate").
///
/// The reliability classes are opt-in: each skips unless its own switch is set
/// (`TEST_RUNNER_WOL_TODAY_REGRESSION=1` and so on), so an ordinary run of the UI tests stays quick.
/// A skip is silent, though. A release run that forgot a switch, or ran on a simulator without the
/// fixtures a class needs, used to "pass" without checking anything. With
/// `TEST_RUNNER_WOL_RELEASE_GATE=1` every switch counts as set, anything that would have been a skip
/// fails and says what's missing, and the app under test must have the physical iPad's 1 MB main
/// stack (a Release link setting, project.yml), so a Debug build can't stand in for a Release one.
enum ReleaseGate {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    /// `TEST_RUNNER_WOL_RELEASE_GATE=1` (xcodebuild hands `TEST_RUNNER_` variables to the runner
    /// without the prefix).
    static var isRunning: Bool { environment["WOL_RELEASE_GATE"] == "1" }

    /// A class's own switch, set by itself or by the gate.
    static func isOn(_ key: String) -> Bool { environment[key] == "1" || isRunning }

    /// Throw this where a class would throw `XCTSkip(reason)`: outside the gate it is that skip;
    /// inside it, a failure naming what's missing.
    static func skip(_ reason: String) -> Error {
        isRunning ? Missing(reason: reason) : XCTSkip(reason)
    }

    /// Under the gate, fails unless the app under test was linked with the 1 MB main stack.
    /// The 0.66.3 and 0.71.1 stack overflows showed only with it; Debug, or a Release build
    /// without it, passes them (docs/ipad-reliability.md).
    static func requireIPadStack() throws {
        guard isRunning else { return }
        switch appMainStackSize() {
        case .some(oneMegabyte): return
        case .some(let size): throw Missing(reason: "the app under test has a \(size)-byte main stack, not the iPad's 1 MB: build for testing with -configuration Release")
        case .none: throw Missing(reason: "couldn't read the main stack size of the installed \(AppIdentity.bundleID)")
        }
    }

    static let oneMegabyte: UInt64 = 0x100000

    struct Missing: Error, CustomStringConvertible, LocalizedError {
        let reason: String
        var description: String {
            "Release gate: \(reason). The gate turns every reliability switch on, so what would have been a skip fails here (docs/verification.md › The release gate)."
        }
        var errorDescription: String? { description }
    }

    /// The installed app's `LC_MAIN` stack size. The test runner and the app under test are
    /// installed side by side in the simulator's `data/Containers/Bundle/Application` folder,
    /// which the runner can read.
    static func appMainStackSize(bundleID: String = AppIdentity.bundleID) -> UInt64? {
        let applications = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default
        for folder in (try? files.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? [] {
            for app in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where app.pathExtension == "app" {
                guard let info = NSDictionary(contentsOf: app.appending(path: "Info.plist")),
                      info["CFBundleIdentifier"] as? String == bundleID,
                      let executable = info["CFBundleExecutable"] as? String,
                      let binary = try? Data(contentsOf: app.appending(path: executable), options: .alwaysMapped) else { continue }
                return mainStackSize(binary)
            }
        }
        return nil
    }

    /// A thin 64-bit Mach-O's `entry_point_command.stacksize` (0 means the system default).
    static func mainStackSize(_ binary: Data) -> UInt64? {
        func u32(_ at: Int) -> UInt32 { binary.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) } }
        func u64(_ at: Int) -> UInt64 { binary.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt64.self) } }
        guard binary.count >= 32, u32(0) == 0xfeedfacf else { return nil } // MH_MAGIC_64
        var offset = 32 // sizeof(mach_header_64)
        for _ in 0..<Int(u32(16)) { // ncmds
            guard offset + 24 <= binary.count else { return nil }
            if u32(offset) == 0x80000028 { return u64(offset + 16) } // LC_MAIN: cmd, cmdsize, entryoff, stacksize
            offset += Int(u32(offset + 4))
        }
        return nil
    }
}
