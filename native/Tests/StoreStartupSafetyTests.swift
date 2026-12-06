import XCTest

/// A QA launch never opens the real study (lane safety, docs/lanes/safety.md; tasks
/// wol-1016-release-store-dir-real-study and wol-1017-debug-run-opens-real-study). QA intent is a
/// scratch store asked for (`WOL_STORE_DIR`), or on the Mac any copy that isn't the installed app;
/// never the `WOL_` prefix: `WOL_GREEN`, `WOL_IPAD` and `WOL_LANDING` are his shell's settings, and
/// the release gate's Release classes launch with `WOL_LOCAL_ONLY`/`WOL_REFERENCE_SYNC` and no store.
final class StoreStartupSafetyTests: XCTestCase {
    let home = "/Users/Example"
    let production = URL(fileURLWithPath: "/made-up/study", isDirectory: true)
    let temporary = URL(fileURLWithPath: "/made-up/tmp", isDirectory: true)
    let buildFolder = "/Users/Example/project/native/build/safety/Build/Products/Release/Words of Life.app"
    let simulatorApp = "/Users/Example/Library/Developer/CoreSimulator/Devices/ABC/data/Containers/Bundle/Application/DEF/WordsOfLife.app"
    let deviceApp = "/private/var/containers/Bundle/Application/DEF/WordsOfLife.app"

    func startup(_ path: String, _ environment: [String: String], isMac: Bool, isDebug: Bool,
                 isSimulator: Bool = false) -> StoreStartup {
        StoreStartup(bundlePath: path, home: home, environment: environment, productionFolder: production,
                     temporaryDirectory: temporary, scratchID: "one", isMac: isMac, isDebug: isDebug,
                     cloudSync: true, isSimulator: isSimulator)
    }

    /// Kept apart from the study with sync off, so nothing that reads `Store.folder` before the
    /// message (the archive writer, drawing checkpoints, the handwriting index, logs) can reach it.
    func assertRefusedAndClosed(_ launch: StoreStartup, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(launch.isStrayCopy, "\(what): refused", file: file, line: line)
        XCTAssertNotEqual(launch.folder, production, "\(what): never the study's folder", file: file, line: line)
        XCTAssertTrue(StoreStartup.apart(launch.folder, from: production), "\(what): apart from the study", file: file, line: line)
        XCTAssertTrue(launch.folder.path.hasPrefix(temporary.path + "/"), "\(what): a temporary folder", file: file, line: line)
        XCTAssertFalse(launch.syncEnabled, "\(what): sync off", file: file, line: line)
        XCTAssertFalse(launch.keepsViewSettings, "\(what): his view settings untouched", file: file, line: line)
        XCTAssertFalse(launch.isScratch, "\(what): no made-up records", file: file, line: line)
        XCTAssertNotNil(launch.notice, "\(what): says why", file: file, line: line)
    }

    func testAReleaseBuildGivenAScratchFolderRefusesAndNeverOpensTheStudy() {
        let scratch = ["WOL_STORE_DIR": "/made-up/test-study"]
        for environment in [scratch, scratch.merging(["WOL_SYNC": "1"]) { $1 },
                            scratch.merging(["WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0"]) { $1 }] {
            assertRefusedAndClosed(startup(buildFolder, environment, isMac: true, isDebug: false), "Mac build folder \(environment)")
            assertRefusedAndClosed(startup(simulatorApp, environment, isMac: false, isDebug: false, isSimulator: true),
                                   "simulator \(environment)")
            assertRefusedAndClosed(startup(deviceApp, environment, isMac: false, isDebug: false), "device \(environment)")
        }
        // Asked for a store, the notice says what a Release build doesn't take, on the Mac too
        // (not "Open Words of Life in Applications": the installed app is refused the same way).
        for launch in [startup(buildFolder, scratch, isMac: true, isDebug: false),
                       startup(home + "/Applications/Words of Life.app", scratch, isMac: true, isDebug: false),
                       startup(simulatorApp, scratch, isMac: false, isDebug: false)] {
            XCTAssertTrue(launch.notice?.contains("A Release build doesn't take WOL_STORE_DIR") == true, launch.notice ?? "no notice")
            XCTAssertFalse(launch.notice?.contains("Applications") == true, launch.notice ?? "no notice")
        }
        // Asked for nothing, a build-folder copy keeps its one notice.
        XCTAssertTrue(startup(buildFolder, [:], isMac: true, isDebug: false).notice?.contains("Open Words of Life in Applications") == true)
    }

    func testAMacDebugRunWithATestFlagButNoScratchStoreRefuses() {
        for environment in [["WOL_DEMO": "note"], ["WOL_LOCAL_ONLY": "1"], ["WOL_SNAPSHOT": "/made-up/shot.png"],
                            ["WOL_GREEN": "/made-up/green", "WOL_IPAD": "x"], ["WOL_STORE_DIR": ""]] {
            assertRefusedAndClosed(startup(buildFolder, environment, isMac: true, isDebug: true), "Mac Debug \(environment)")
        }
        // A scratch store asked for is still opened, without sync.
        let scratch = startup(buildFolder, ["WOL_STORE_DIR": "/made-up/test-study", "WOL_DEMO": "note"], isMac: true, isDebug: true)
        XCTAssertFalse(scratch.isStrayCopy)
        XCTAssertEqual(scratch.folder.path, "/made-up/test-study")
        XCTAssertFalse(scratch.syncEnabled)
    }

    /// His installed app can't be stopped: release.sh reads WOL_IPAD and WOL_GREEN from his shell,
    /// and `launchctl setenv` reaches GUI apps.
    func testHisInstalledAppAndTheIPadsOwnAppAreNeverRefused() {
        let shell = ["WOL_IPAD": "00008112-000A", "WOL_GREEN": home + "/green", "WOL_LANDING": "1", "WOL_LOCAL_ONLY": "1"]
        for path in [home + "/Applications/Words of Life.app", "/Applications/Words of Life.app"] {
            for debug in [false, true] {
                let launch = startup(path, shell, isMac: true, isDebug: debug)
                XCTAssertFalse(launch.isStrayCopy, path)
                XCTAssertEqual(launch.folder, production, path)
                XCTAssertNil(launch.notice, path)
                XCTAssertFalse(launch.syncEnabled, "WOL_LOCAL_ONLY still turns sync off")
                XCTAssertTrue(startup(path, [:], isMac: true, isDebug: debug).syncEnabled, path)
            }
        }
        // Given a scratch store in Release, even the installed app is refused rather than open the
        // study the scratch store was meant to keep it from.
        for path in [home + "/Applications/Words of Life.app", "/Applications/Words of Life.app"] {
            assertRefusedAndClosed(startup(path, shell.merging(["WOL_STORE_DIR": "/made-up/test-study"]) { $1 }, isMac: true, isDebug: false),
                                   "installed Release with WOL_STORE_DIR, \(path)")
        }
        let device = startup(deviceApp, [:], isMac: false, isDebug: false)
        XCTAssertFalse(device.isStrayCopy)
        XCTAssertEqual(device.folder, production)
        XCTAssertTrue(device.syncEnabled)
        XCTAssertNil(device.notice)
    }

    /// A Debug scratch store that is the study's folder, inside it or above it, or a link to it,
    /// is the study: refused, never opened (the data-safety review of this lane, 2026-10-22).
    func testADebugScratchStoreThatIsTheStudyIsRefused() throws {
        let installed = home + "/Applications/Words of Life.app"
        for folder in ["/made-up/study", "/made-up/study/", "/made-up/other/../study", "/Made-Up/Study",
                       "/made-up/study/inside", "/made-up"] {
            let environment = ["WOL_STORE_DIR": folder]
            assertRefusedAndClosed(startup(buildFolder, environment, isMac: true, isDebug: true), "Mac build folder \(folder)")
            assertRefusedAndClosed(startup(installed, environment, isMac: true, isDebug: true), "Mac installed \(folder)")
            assertRefusedAndClosed(startup(simulatorApp, environment, isMac: false, isDebug: true, isSimulator: true), "simulator \(folder)")
            XCTAssertTrue(startup(buildFolder, environment, isMac: true, isDebug: true).notice?.contains("study's own folder") == true, folder)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wol-safety-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let study = root.appendingPathComponent("study", isDirectory: true)
        try FileManager.default.createDirectory(at: study, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("looks-like-scratch")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: study)
        let linked = StoreStartup(bundlePath: buildFolder, home: home, environment: ["WOL_STORE_DIR": link.path],
                                  productionFolder: study, temporaryDirectory: temporary, scratchID: "one",
                                  isMac: true, isDebug: true, cloudSync: true, isSimulator: false)
        XCTAssertTrue(linked.isStrayCopy, "a link to the study's folder is the study")
        XCTAssertTrue(StoreStartup.apart(linked.folder, from: study))
        XCTAssertFalse(linked.syncEnabled)
    }

    /// The release gate's shipping-configuration classes (DrawingLaunch, TodayNavigation,
    /// ReleaseGate, IPadReliability, Responsiveness, …) launch the Release app on a simulator with
    /// sync switches and no store: they open the simulator's own study.
    func testTheGatesReleaseLaunchesOnASimulatorStillOpenTheirStudy() {
        for environment in [["WOL_LOCAL_ONLY": "1"], ["WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_PENCIL_ONLY": "1"]] {
            let launch = startup(simulatorApp, environment, isMac: false, isDebug: false, isSimulator: true)
            XCTAssertFalse(launch.isStrayCopy)
            XCTAssertEqual(launch.folder, production)
            XCTAssertFalse(launch.syncEnabled)
            XCTAssertTrue(launch.keepsViewSettings)
            XCTAssertNil(launch.notice)
        }
    }

    /// A simulator's study is the simulator's own, so a Debug run there isn't refused; its sync is
    /// forced off instead, or a signed-in simulator would send test data to his iCloud.
    func testASimulatorDebugRunWithoutAScratchStoreOpensItsOwnStudyWithSyncOff() {
        for environment in [[:], ["WOL_DEMO": "note"], ["WOL_SYNC": "1"]] {
            let launch = startup(simulatorApp, environment, isMac: false, isDebug: true, isSimulator: true)
            XCTAssertFalse(launch.isStrayCopy, "\(environment)")
            XCTAssertEqual(launch.folder, production, "\(environment)")
            XCTAssertFalse(launch.syncEnabled, "\(environment)")
            XCTAssertNil(launch.notice, "\(environment)")
        }
        // On the iPad itself a Debug run is his study as before.
        XCTAssertTrue(startup(deviceApp, [:], isMac: false, isDebug: true).syncEnabled)
        // A scratch store on the simulator syncs only when asked, as before.
        XCTAssertTrue(startup(simulatorApp, ["WOL_STORE_DIR": "/made-up/test-study", "WOL_SYNC": "1"],
                              isMac: false, isDebug: true, isSimulator: true).syncEnabled)
    }

    /// Memory's handwriting calibration pages go beside the store a launch opens: a refused launch's
    /// temporary folder or a scratch store, never the study's Documents (the data-safety review of
    /// this lane, 2026-10-22: they went to the real Native/Documents on a refused launch).
    func testHandwritingCalibrationFollowsTheStoreALaunchOpens() {
        let documents = URL(fileURLWithPath: "/made-up/study/Documents", isDirectory: true)
        let refused = startup(buildFolder, ["WOL_DEMO": "note"], isMac: true, isDebug: true)
        let page = MemoryHandwritingCalibration.folder(startup: refused, documents: documents)
        XCTAssertTrue(page.path.hasPrefix(refused.folder.path + "/"), page.path)
        XCTAssertTrue(StoreStartup.apart(page, from: production), page.path)
        let scratch = startup(buildFolder, ["WOL_STORE_DIR": "/made-up/test-study"], isMac: true, isDebug: true)
        XCTAssertEqual(MemoryHandwritingCalibration.folder(startup: scratch, documents: documents).path,
                       "/made-up/test-study/Documents/HandwritingCalibration")
        let installed = startup(home + "/Applications/Words of Life.app", [:], isMac: true, isDebug: false)
        XCTAssertEqual(MemoryHandwritingCalibration.folder(startup: installed, documents: documents).path,
                       "/made-up/study/Documents/HandwritingCalibration")
    }

    /// An empty `WOL_STORE_DIR` named the working folder, so calibration pages went to
    /// `<working folder>/Documents/HandwritingCalibration` (the same review).
    func testAnEmptyScratchStoreNeverPutsCalibrationInTheWorkingFolder() {
        setenv("WOL_STORE_DIR", "", 1)
        defer { unsetenv("WOL_STORE_DIR") }
        let relative = URL(fileURLWithPath: "").appending(path: "Documents/HandwritingCalibration", directoryHint: .isDirectory)
        XCTAssertNotEqual(MemoryHandwritingCalibration.folder.standardizedFileURL.path, relative.standardizedFileURL.path)
    }
}
