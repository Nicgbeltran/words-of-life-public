import SwiftData
import XCTest

/// The public edition's own steps (lane public-edition): the bundled library put in place once and
/// again after an update, the bundled study Bible read once, and its chapters kept on this device
/// only (no synced chapter records). Synthetic files only; no Bible text in the repository.
@MainActor
final class PublicEditionTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-public-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, _ path: String) throws {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testSeedPutsTheBundledLibraryInPlaceOnceThenAgainAfterAnUpdate() throws {
        try write("one", "bundle/crossrefs.sqlite3")
        try write("{\"files\":1}", "bundle/report.json")
        let bundle = folder.appending(path: "bundle"), target = folder.appending(path: "Reference")
        PublicEdition.seedLibrary(into: target, from: bundle)
        XCTAssertEqual(try String(contentsOf: target.appending(path: "crossrefs.sqlite3"), encoding: .utf8), "one")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appending(path: "report.json").path), "only the databases")

        // Same bundle: the copy in place is left alone (a launch costs nothing).
        try Data("changed here".utf8).write(to: target.appending(path: "crossrefs.sqlite3"))
        PublicEdition.seedLibrary(into: target, from: bundle)
        XCTAssertEqual(try String(contentsOf: target.appending(path: "crossrefs.sqlite3"), encoding: .utf8), "changed here")

        // An update with another library: put in place again.
        try write("two!", "bundle/crossrefs.sqlite3")
        try write("{\"files\":2}", "bundle/report.json")
        PublicEdition.seedLibrary(into: target, from: bundle)
        XCTAssertEqual(try String(contentsOf: target.appending(path: "crossrefs.sqlite3"), encoding: .utf8), "two!")

        // A file gone from the folder comes back.
        try FileManager.default.removeItem(at: target.appending(path: "crossrefs.sqlite3"))
        PublicEdition.seedLibrary(into: target, from: bundle)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appending(path: "crossrefs.sqlite3").path))
    }

    func testOnlyTheSeededFilesLeaveTheBackupsNeverTheStudy() throws {
        // On the Mac the reference folder is the study's parent (Native/ inside it).
        try write("study", "Reference/Native/Study.store")
        try write("one", "bundle/crossrefs.sqlite3")
        try write("{}", "bundle/report.json")
        let target = folder.appending(path: "Reference")
        PublicEdition.seedLibrary(into: target, from: folder.appending(path: "bundle"))
        func excluded(_ url: URL) throws -> Bool { try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false }
        XCTAssertTrue(try excluded(target.appending(path: "crossrefs.sqlite3")))
        XCTAssertFalse(try excluded(target), "the folder holds the study")
        XCTAssertFalse(try excluded(target.appending(path: "Native")))
        XCTAssertFalse(try excluded(target.appending(path: "Native/Study.store")))
    }

    func testAPublicMacCopyOutsideItsSandboxOpensNothingOfHis() {
        let installed = "/Applications/Words of Life.app"
        func startup(_ environment: [String: String], requiresSandbox: Bool = true) -> StoreStartup {
            StoreStartup(bundlePath: installed, home: "/Users/Example", environment: environment,
                         productionFolder: URL(fileURLWithPath: "/made-up/Words of Life (Public)/Native", isDirectory: true),
                         temporaryDirectory: URL(fileURLWithPath: "/made-up/tmp", isDirectory: true), scratchID: "one",
                         isMac: true, isDebug: true, cloudSync: true, requiresSandbox: requiresSandbox)
        }
        let outside = startup([:])
        XCTAssertTrue(outside.isStrayCopy)
        XCTAssertFalse(outside.syncEnabled)
        XCTAssertTrue(outside.folder.path.hasPrefix("/made-up/tmp/"))
        let scratch = startup(["WOL_STORE_DIR": "/Users/Example/Library/Application Support/Words of Life/Native"])
        XCTAssertTrue(scratch.isStrayCopy, "not even a store it is pointed at")
        XCTAssertTrue(scratch.folder.path.hasPrefix("/made-up/tmp/"))
        let sandboxed = startup(["APP_SANDBOX_CONTAINER_ID": AppIdentity.publicBundleID])
        XCTAssertFalse(sandboxed.isStrayCopy)
        XCTAssertEqual(sandboxed.folder.path, "/made-up/Words of Life (Public)/Native")
        XCTAssertFalse(startup([:], requiresSandbox: false).isStrayCopy, "his installed build is unchanged")
    }

    func testReadyForSundayCountsTheLibraryThisLaunchReadsNotOnlyTheBundle() throws {
        // A downloaded library that adds a file the bundle lacks (LibraryPacks): Ready for Sunday
        // checks every file the seeded library has, not the bundle's list.
        try write("one", "download/crossrefs.sqlite3")
        try write("new", "download/added.sqlite3")
        try write("{}", "download/manifest.json")
        PublicEdition.seedLibrary(into: folder.appending(path: "Reference"), from: folder.appending(path: "download"))
        XCTAssertEqual(PublicEdition.libraryNames, ["added.sqlite3", "crossrefs.sqlite3"])
        // A second download in the same session removes the folder this launch seeded from; the
        // count stays the launch's until the next launch.
        try FileManager.default.removeItem(at: folder.appending(path: "download"))
        XCTAssertEqual(PublicEdition.libraryNames, ["added.sqlite3", "crossrefs.sqlite3"])
        XCTAssertEqual(PublicEdition.libraryNames(in: nil), [])
    }

    func testNoBundleSeedsNothing() {
        let target = folder.appending(path: "Reference")
        PublicEdition.seedLibrary(into: target, from: nil)
        PublicEdition.seedLibrary(into: target, from: folder.appending(path: "missing"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testTheBundledBibleIsReadOnceAndAgainWhenItChanges() throws {
        let bible = folder.appending(path: "public-bible"), store = folder.appending(path: "Store")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        XCTAssertFalse(PublicEdition.bibleNeedsReading(storeFolder: store, hasBooks: false, folder: nil), "The author's build has no bundle")
        try write("aaa\n", "public-bible/manifest.txt")
        XCTAssertTrue(PublicEdition.bibleNeedsReading(storeFolder: store, hasBooks: false, folder: bible))
        XCTAssertTrue(PublicEdition.bibleNeedsReading(storeFolder: store, hasBooks: true, folder: bible), "never read")
        PublicEdition.markBibleRead(storeFolder: store, folder: bible)
        XCTAssertFalse(PublicEdition.bibleNeedsReading(storeFolder: store, hasBooks: true, folder: bible))
        XCTAssertTrue(PublicEdition.bibleNeedsReading(storeFolder: store, hasBooks: false, folder: bible), "an empty library reads it")
        try write("bbb\n", "public-bible/manifest.txt")
        XCTAssertTrue(PublicEdition.bibleNeedsReading(storeFolder: store, hasBooks: true, folder: bible), "an update changed it")
    }

    func testBundledChaptersFillThisDeviceOnlyAndKeepTheirResource() throws {
        let chapter = """
        ---
        book: Example
        chapter: 1
        testament: OT
        book_order: 1
        verses: 3
        translation: BSB
        type: scripture
        ---
        # Example 1
        Example 1:1 — First words. ^v1
        > [!missing] Example 1:2 — Not in the text of the Berean Standard Bible; see its footnotes. ^v2
        Example 1:3 — Last words. ^v3

        """
        try write(chapter, "public-bible/01 Example/Example 01.md")
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        let report = ScriptureImport.fromFolder(folder.appending(path: "public-bible"), context: container.mainContext,
                                                library: library, keepRecords: false)
        XCTAssertEqual(report.added, 1)
        XCTAssertNotNil(library.hash(book: "Example", chapter: 1, resource: "BSB"))
        XCTAssertNil(library.hash(book: "Example", chapter: 1, resource: "NASB95"), "kept under its own Bible's name")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<SourceChapter>()), 0, "nothing sent through sync")
        let verses = try XCTUnwrap(library.chapter("Example", 1, resource: "BSB")).verses
        XCTAssertEqual(verses.count, 3)
        XCTAssertTrue(verses[1].missing, "a verse the BSB leaves out is marked, never filled")

        // The author's import still keeps a record per chapter for his other devices.
        let mine = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = ScriptureImport.fromFolder(folder.appending(path: "public-bible"), context: mine.mainContext, library: try Library.inMemory())
        XCTAssertEqual(try mine.mainContext.fetchCount(FetchDescriptor<SourceChapter>()), 1)
    }

    func testTheAuthorsBuildStudiesTheNASB95() {
        // The tests run his build: every default resource is the NASB95, as before the lane.
        XCTAssertEqual(StudyBible.id, "NASB95")
        XCTAssertEqual(AppModel.studyBible, "NASB95")
        XCTAssertFalse(StudyBible.isPublicEdition)
        XCTAssertEqual(StudyDocument.copyright, "NASB 1995 © The Lockman Foundation. Personal study, exported from Words of Life.")
        XCTAssertEqual(Store.containerID, AppIdentity.iCloudContainer)
        XCTAssertNotEqual(Store.containerID, AppIdentity.publicICloudContainer, "never the public edition's container")
        XCTAssertEqual(PublicEdition.supportFolder, "Words of Life", "his study and reference files stay where they are")
    }
}
