import XCTest

/// The library's way to iPhone and iPad through iCloud Drive (ReferenceSync.swift), with plain
/// folders standing in for the Mac's data folder, the iCloud container and a device's Reference
/// folder; the files are made up.
final class ReferenceSyncTests: XCTestCase {
    var root: URL!
    var mac: URL!, cloud: URL!, device: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "wol-sync-\(UUID().uuidString)")
        mac = root.appending(path: "mac")
        cloud = root.appending(path: "cloud/Reference")
        device = root.appending(path: "device/Reference")
        for folder in [mac!, cloud!, device!] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ name: String, _ text: String, in folder: URL? = nil, modified: Date? = nil) throws {
        let url = (folder ?? mac).appending(path: name)
        try Data(String(repeating: text, count: 2000).utf8).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
    }

    func testCompressionRoundTrip() throws {
        try write("books.sqlite3", "a made-up page of a book. ")
        let blob = root.appending(path: "books.lzfse"), back = root.appending(path: "books.back")
        let packed = try ReferenceSync.compress(mac.appending(path: "books.sqlite3"), to: blob)
        XCTAssertLessThan(packed.blobSize, packed.size / 10)  // repeated text compresses well
        let expanded = try ReferenceSync.expand(blob, to: back)
        XCTAssertEqual(expanded.sha256, packed.sha256)
        XCTAssertEqual(try Data(contentsOf: back), try Data(contentsOf: mac.appending(path: "books.sqlite3")))
        XCTAssertEqual(try ReferenceSync.sha256(of: back), packed.sha256)
    }

    func testTheMacPublishesWhatChanged() throws {
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        try write("books.sqlite3", "made-up books ", modified: earlier)
        try write("library.sqlite3", "a made-up library ", modified: earlier)
        try write("study.sqlite3", "The author's own notes, made up")  // never sent
        XCTAssertEqual(try ReferenceSync.publish(from: mac, to: cloud), ["books.sqlite3", "library.sqlite3"])
        let manifest = try XCTUnwrap(ReferenceSync.readManifest(in: cloud))
        XCTAssertEqual(manifest.files.map(\.name), ["books.sqlite3", "library.sqlite3"])  // the order sent
        XCTAssertEqual(manifest.files[0].blob, "books.sqlite3.lzfse")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloud.appending(path: "books.sqlite3.lzfse").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cloud.appending(path: "study.sqlite3.lzfse").path))

        // Nothing changed: nothing sent. Rebuilt the same: re-dated, not sent. Changed: sent.
        XCTAssertEqual(try ReferenceSync.publish(from: mac, to: cloud), [])
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_500)],
                                              ofItemAtPath: mac.appending(path: "books.sqlite3").path)
        XCTAssertEqual(try ReferenceSync.publish(from: mac, to: cloud), [])
        XCTAssertEqual(ReferenceSync.readManifest(in: cloud)?.entry("books.sqlite3")?.modified, Date(timeIntervalSince1970: 1_800_000_500))
        try write("library.sqlite3", "a rebuilt made-up library ")
        XCTAssertEqual(try ReferenceSync.publish(from: mac, to: cloud), ["library.sqlite3"])
        XCTAssertNotEqual(ReferenceSync.readManifest(in: cloud)?.entry("library.sqlite3")?.sha256, manifest.files[1].sha256)
    }

    func testADeviceTakesNewVersionsInAtTheNextLaunch() throws {
        try write("books.sqlite3", "made-up books ")
        try write("library.sqlite3", "a made-up library ")
        try ReferenceSync.publish(from: mac, to: cloud)
        // The device already has the books, copied with Finder; its library is an old one.
        try FileManager.default.copyItem(at: mac.appending(path: "books.sqlite3"), to: device.appending(path: "books.sqlite3"))
        try write("library.sqlite3", "an old made-up library ", in: device)
        let got = ReferenceSync.receive(from: cloud, into: device)
        XCTAssertEqual(got.current, ["books.sqlite3"])  // hashed, matched, kept: not downloaded again
        XCTAssertEqual(got.staged, ["library.sqlite3"])
        XCTAssertEqual(got.problems, [])
        // Staged, not yet in place: the open connection keeps reading the old file.
        XCTAssertEqual(try String(contentsOf: device.appending(path: "library.sqlite3"), encoding: .utf8).prefix(6), "an old")
        XCTAssertEqual(ReferenceSync.receive(from: cloud, into: device).staged, ["library.sqlite3"])  // not expanded twice
        // The next launch moves it into place and records it.
        XCTAssertEqual(ReferenceSync.installStaged(in: device), ["library.sqlite3"])
        XCTAssertEqual(try Data(contentsOf: device.appending(path: "library.sqlite3")), try Data(contentsOf: mac.appending(path: "library.sqlite3")))
        let installed = ReferenceSync.installedVersions(in: device)
        XCTAssertEqual(installed["library.sqlite3"], ReferenceSync.readManifest(in: cloud)?.entry("library.sqlite3")?.sha256)
        XCTAssertEqual(ReferenceSync.receive(from: cloud, into: device).current, ["books.sqlite3", "library.sqlite3"])
        XCTAssertEqual(ReferenceSync.installStaged(in: device), [])
    }

    func testAFileThisBuildDoesntReadIsLeftInTheCloud() throws {
        // The Mac runs a newer build that sends a file this one doesn't know: not brought down, so
        // not brought down again at every look; one staged by another build is cleared at launch.
        try write("books.sqlite3", "made-up books ")
        try write("future.sqlite3", "a made-up file of a later build ")
        try ReferenceSync.publish(from: mac, to: cloud, names: ReferenceSync.files + ["future.sqlite3"])
        let got = ReferenceSync.receive(from: cloud, into: device)
        XCTAssertEqual(got.staged, ["books.sqlite3"])
        XCTAssertEqual(got.problems, [])
        let incoming = device.appending(path: ".incoming")
        try write("future.sqlite3", "staged by another build ", in: incoming)
        try "made-up".write(to: incoming.appending(path: "future.sqlite3.sha256"), atomically: true, encoding: .utf8)
        XCTAssertEqual(ReferenceSync.installStaged(in: device), ["books.sqlite3"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming.appending(path: "future.sqlite3").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.appending(path: "future.sqlite3").path))
        XCTAssertTrue(ReferenceSync.files.contains(Renderings.fileName))
    }

    func testABrokenOrMissingCopyIsLeftForLater() throws {
        try write("books.sqlite3", "made-up books ")
        try ReferenceSync.publish(from: mac, to: cloud)
        // A blob that doesn't match the manifest (a newer one on its way, or damage) isn't staged.
        try write("other.sqlite3", "something else ")
        _ = try ReferenceSync.compress(mac.appending(path: "other.sqlite3"), to: cloud.appending(path: "books.sqlite3.lzfse"))
        let got = ReferenceSync.receive(from: cloud, into: device)
        XCTAssertEqual(got.staged, [])
        XCTAssertEqual(got.problems.count, 1)
        XCTAssertEqual(ReferenceSync.installStaged(in: device), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.appending(path: "books.sqlite3").path))
        // No room on the device: left for later, said so.
        try ReferenceSync.publish(from: mac, to: cloud.deletingLastPathComponent().appending(path: "fresh"))
        let full = ReferenceSync.receive(from: cloud.deletingLastPathComponent().appending(path: "fresh"), into: device, freeSpace: { _ in 1000 })
        XCTAssertEqual(full.staged, [])
        XCTAssertTrue(full.problems.first?.contains("Not enough room") ?? false)
        // No manifest yet: nothing to do.
        let none = ReferenceSync.receive(from: root.appending(path: "empty"), into: device)
        XCTAssertNil(none.manifest)
        XCTAssertEqual(none.staged + none.waiting + none.current, [])
    }

    func testAFileGoneFromTheMacLeavesTheManifest() throws {
        try write("books.sqlite3", "made-up books ")
        try write("people.sqlite3", "made-up people ")
        try ReferenceSync.publish(from: mac, to: cloud)
        try FileManager.default.removeItem(at: mac.appending(path: "people.sqlite3"))
        try ReferenceSync.publish(from: mac, to: cloud)
        XCTAssertEqual(ReferenceSync.readManifest(in: cloud)?.files.map(\.name), ["books.sqlite3"])
    }

    /// A file that couldn't come in is in the headline, never behind "up to date".
    func testStatusLineNamesFilesThatCouldNotComeIn() {
        var got = ReferenceSync.Received(manifest: ReferenceSync.Manifest())
        XCTAssertEqual(ReferenceSync.statusLine(got), "The library is up to date")
        got.problems = ["Not enough room on this device for library.sqlite3"]
        XCTAssertEqual(ReferenceSync.statusLine(got), "The library isn’t up to date: 1 file couldn’t come in")
        got.staged = ["books.sqlite3"]
        XCTAssertTrue(ReferenceSync.statusLine(got).hasPrefix("Part of the library is ready"))
        got.waiting = ["sermons.sqlite3"]
        XCTAssertTrue(ReferenceSync.statusLine(got).hasSuffix("1 file couldn’t come in"))
        XCTAssertEqual(ReferenceSync.statusLine(ReferenceSync.Received()), "The Mac hasn’t sent the library yet")
    }
}
