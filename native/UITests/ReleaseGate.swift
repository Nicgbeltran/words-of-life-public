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
        if isRunning { try checkIPadStack() }
    }

    /// Every installed copy of the app has exactly the 1 MB main stack. A wrong size fails at once. Only while there is
    /// nothing to read (an install still going on) does it look again, for 30 s, and then it fails saying what it found.
    /// It never goes by the built product: that isn't what the simulator runs.
    static func checkIPadStack(within seconds: TimeInterval = 30) throws {
        let end = Date().addingTimeInterval(seconds)
        while true {
            let found = appMainStacks()
            if let wrong = found.sizes.first(where: { $0 != oneMegabyte }) {
                throw Missing(reason: "the app under test has a \(wrong)-byte main stack, not the iPad's 1 MB: build for testing with -configuration Release")
            }
            if !found.sizes.isEmpty, found.unread.isEmpty { return }
            guard Date() < end else {
                throw Missing(reason: "couldn't read the main stack size of the installed \(AppIdentity.bundleID) in \(Int(seconds)) s: \(found.unread.isEmpty ? found.looked : found.unread.joined(separator: "; "))")
            }
            Thread.sleep(forTimeInterval: 0.5)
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

    /// The simulator's own `data` folder (`…/Devices/<UDID>/data`), which the runner can read. Found by the device's
    /// identifier in the runner's path, never by counting folders up from it: iOS can run the runner from
    /// `data/Library/Caches/…/Dead/temp.…` after replacing it, and two folders up from there holds no apps
    /// (ListeningMomentUITests, 2026-12-11).
    static func deviceData(of path: URL = Bundle.main.bundleURL) -> URL? {
        let parts = path.pathComponents
        guard let device = parts.indices.dropLast().first(where: { UUID(uuidString: parts[$0]) != nil && parts[$0 + 1] == "data" }) else { return nil }
        return URL(fileURLWithPath: NSString.path(withComponents: Array(parts[...(device + 1)])), isDirectory: true)
    }

    /// The `LC_MAIN` stack size of each installed copy of the app, the copies that couldn't be read, and where it looked.
    private static func appMainStacks() -> (sizes: [UInt64], unread: [String], looked: String) {
        guard let data = deviceData() else { return ([], [], "no simulator's data folder in the runner's path \(Bundle.main.bundlePath)") }
        let applications = data.appending(path: "Containers/Bundle/Application")
        let files = FileManager.default
        var sizes: [UInt64] = [], unread: [String] = [], others = 0
        for folder in (try? files.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? [] {
            for app in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where app.pathExtension == "app" {
                guard let info = NSDictionary(contentsOf: app.appending(path: "Info.plist")),
                      info["CFBundleIdentifier"] as? String == AppIdentity.bundleID else { others += 1; continue }
                if let executable = info["CFBundleExecutable"] as? String,
                   let binary = try? Data(contentsOf: app.appending(path: executable), options: .alwaysMapped),
                   let size = mainStackSize(binary) {
                    sizes.append(size)
                } else {
                    unread.append("its program couldn't be read in \(app.path)")
                }
            }
        }
        return (sizes, unread, "no copy of it among \(others) other apps in \(applications.path)")
    }

    /// What a test throws when a book's page hasn't opened in its wait. A skip only where the classic books are really
    /// absent (no `books.sqlite3` in the reference folder of the app's own data); anything else is a failure.
    static func bookPageMissing(after seconds: Int) -> Error {
        if hasClassicBooks() == false { return XCTSkip("The Institutes isn't on this simulator (books.sqlite3 in Documents/Reference)") }
        return PageNotOpened(seconds: seconds)
    }

    /// nil when the app's data folder couldn't be found, which says nothing about the books.
    private static func hasClassicBooks() -> Bool? {
        guard let data = deviceData(),
              let containers = try? FileManager.default.contentsOfDirectory(at: data.appending(path: "Containers/Data/Application"), includingPropertiesForKeys: nil) else { return nil }
        let own = containers.filter {
            NSDictionary(contentsOf: $0.appending(path: ".com.apple.mobile_container_manager.metadata.plist"))?["MCMMetadataIdentifier"] as? String == AppIdentity.bundleID
        }
        if own.isEmpty { return nil }
        return own.contains { FileManager.default.fileExists(atPath: $0.appending(path: "Documents/Reference/books.sqlite3").path) }
    }

    struct PageNotOpened: Error, CustomStringConvertible, LocalizedError {
        let seconds: Int
        var description: String { "the book's page didn't open in \(seconds) s" }
        var errorDescription: String? { description }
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
