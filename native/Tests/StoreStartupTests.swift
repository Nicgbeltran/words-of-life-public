import XCTest

final class StoreStartupTests: XCTestCase {
    let home = "/Users/Example"
    let production = URL(fileURLWithPath: "/made-up/study", isDirectory: true)
    let temporary = URL(fileURLWithPath: "/made-up/tmp", isDirectory: true)

    func startup(_ path: String, environment: [String: String] = [:], isMac: Bool = true,
                 isDebug: Bool = true, scratchID: String = "one") -> StoreStartup {
        StoreStartup(bundlePath: path, home: home, environment: environment, productionFolder: production,
                     temporaryDirectory: temporary, scratchID: scratchID, isMac: isMac, isDebug: isDebug, cloudSync: true)
    }

    func testUninstalledMacLaunchWithoutTestVariablesChoosesBlankLocalStudyBeforeStorage() throws {
        let path = "/Users/Example/project/worktree/build/Words of Life.app"
        // Model migration in a Release worktree copy is just as dangerous as in Debug.
        for debug in [false, true] {
            let launch = startup(path, environment: ["PATH": "/usr/bin"], isDebug: debug)
            XCTAssertTrue(launch.isStrayCopy)
            XCTAssertEqual(launch.folder, temporary.appendingPathComponent("wol-stray-one", isDirectory: true))
            XCTAssertNotEqual(launch.folder, production)
            XCTAssertFalse(launch.syncEnabled)
            XCTAssertFalse(launch.keepsViewSettings)
            XCTAssertTrue(try XCTUnwrap(launch.notice).contains("blank scratch study"))
            XCTAssertTrue(try XCTUnwrap(launch.notice).contains("sync off"))
            XCTAssertNotEqual(launch.folder, startup(path, isDebug: debug, scratchID: "two").folder,
                              "Each launch gets a fresh folder, even if a process ID is reused")
        }
    }

    /// Debug steps that write made-up records (draftseed, askseed, the prayer and sermon seeds) run
    /// only on a scratch study: a `WOL_STORE_DIR` apart from the study's folder, with sync off.
    /// Before, any `WOL_STORE_DIR` passed, the study's own folder and a synced one too (Codex on
    /// draftseed, 2026-10-20).
    func testOnlyAScratchFolderApartFromTheStudyWithSyncOffTakesMadeUpRecords() throws {
        let path = home + "/project/build/Words of Life.app"
        XCTAssertTrue(startup(path, environment: ["WOL_STORE_DIR": "/made-up/test-study"]).isScratch)
        for folder in ["/made-up/study", "/made-up/study/", "/made-up/other/../study", "/Made-Up/Study",
                       "/made-up/study/inside", "/made-up", ""] {
            XCTAssertFalse(startup(path, environment: ["WOL_STORE_DIR": folder]).isScratch, folder)
        }
        XCTAssertFalse(startup(path, environment: ["WOL_STORE_DIR": "/made-up/test-study", "WOL_SYNC": "1"]).isScratch,
                       "a synced scratch study would send made-up records to iCloud")
        XCTAssertFalse(startup(path, environment: ["WOL_STORE_DIR": "/made-up/test-study"], isDebug: false).isScratch)
        XCTAssertFalse(startup("/Applications/Words of Life.app").isScratch)
        XCTAssertFalse(startup(path, environment: ["PATH": "/usr/bin"]).isScratch, "a stray copy's blank study isn't asked for")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wol-scratch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let study = root.appendingPathComponent("study", isDirectory: true)
        try FileManager.default.createDirectory(at: study, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("looks-like-scratch")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: study)
        let linked = StoreStartup(bundlePath: path, home: home, environment: ["WOL_STORE_DIR": link.path], productionFolder: study,
                                  temporaryDirectory: temporary, scratchID: "one", isMac: true, isDebug: true, cloudSync: true)
        XCTAssertFalse(linked.isScratch, "a symlink to the study's folder is the study")
    }

    func testInstalledAppsAndDeliberateTestRunsKeepTheirExistingStartupChoices() {
        for path in ["/Applications/Words of Life.app", home + "/Applications/Words of Life.app",
                     home + "/Applications/Study/Words of Life.app"] {
            let launch = startup(path)
            XCTAssertFalse(launch.isStrayCopy)
            XCTAssertEqual(launch.folder, production)
            XCTAssertTrue(launch.syncEnabled)
            XCTAssertTrue(launch.keepsViewSettings)
            XCTAssertNil(launch.notice)
        }
        let path = home + "/project/build/Words of Life.app"
        let scratch = startup(path, environment: ["WOL_STORE_DIR": "/made-up/test-study"])
        XCTAssertFalse(scratch.isStrayCopy)
        XCTAssertEqual(scratch.folder.path, "/made-up/test-study")
        XCTAssertFalse(scratch.syncEnabled)
        XCTAssertFalse(scratch.keepsViewSettings)
        XCTAssertTrue(startup(path, environment: ["WOL_STORE_DIR": "/made-up/test-study", "WOL_SYNC": "1"]).syncEnabled)
        XCTAssertFalse(startup(path, environment: ["WOL_LOCAL_ONLY": "1"]).syncEnabled)
        XCTAssertTrue(startup(path, environment: ["WOL_DEMO": ""]).isStrayCopy,
                      "A WOL_* key without a scratch store opens no study (lane safety, 2026-10-22: it opened the real one)")
        XCTAssertFalse(startup("/mobile/App.app", isMac: false).isStrayCopy)
        XCTAssertEqual(startup("/mobile/App.app", isMac: false).folder, production)
    }

    func testInstalledFolderCheckUsesDirectoryBoundariesAndNormalizesTraversal() {
        for path in ["/Applications-copy/App.app", home + "/Applications-copy/App.app",
                     "/Applications/../tmp/App.app", home + "/Applications/../project/App.app"] {
            XCTAssertTrue(startup(path).isStrayCopy, path)
        }
        XCTAssertFalse(startup(home + "/Applications/./App.app").isStrayCopy)
        XCTAssertTrue(startup(home + "/project/App.app", environment: ["OTHER_WOL_DEMO": "1"]).isStrayCopy)
    }
}
