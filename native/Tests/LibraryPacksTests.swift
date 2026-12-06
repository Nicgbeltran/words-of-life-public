import Compression
import CryptoKit
import XCTest

/// The public edition's library from outside its bundle (lane library-packs, Model/LibraryPacks.swift):
/// off unless an address is set; a download is checked file by file and switched in whole or not
/// at all; the newest whole library wins, the bundle on a tie. Made-up bytes only: no work's text.
@MainActor
final class LibraryPacksTests: XCTestCase {
    var folder: URL!
    let v1 = "20260110T120000Z", v2 = "20260210T120000Z", v3 = "20260310T120000Z"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-packs-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Made-up libraries

    /// A file's made-up contents: its label over and over, so it compresses and is told apart.
    private func bytes(_ label: String, count: Int = 4000) -> Data {
        Data(String(repeating: label + " ", count: count).utf8)
    }

    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private func xz(_ data: Data) throws -> Data {
        var out = Data()
        let filter = try OutputFilter(.compress, using: .lzma) { if let piece = $0 { out.append(piece) } }
        try filter.write(data)
        try filter.finalize()
        return out
    }

    /// A library as the app carries it: the files and `library.json` (none when `version` is nil).
    @discardableResult
    private func bundle(_ name: String, version: String?, _ files: [String: Data]) throws -> URL {
        let url = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (file, data) in files { try data.write(to: url.appending(path: file)) }
        if let version {
            let manifest = LibraryPacks.Manifest(format: 1, version: version, files: files.keys.sorted().map {
                LibraryPacks.File(name: $0, bytes: Int64(files[$0]!.count), sha256: sha(files[$0]!))
            })
            try JSONEncoder().encode(manifest).write(to: url.appending(path: "library.json"))
        }
        return url
    }

    /// A packs folder as `public_library.py --packs` writes it; returns the manifest's address.
    /// `spoil` changes one file's entry or pack after it is made.
    private func publish(_ name: String, version: String, _ files: [String: Data],
                         spoil: (inout LibraryPacks.File, URL) throws -> Void = { _, _ in }) throws -> URL {
        let url = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var entries: [LibraryPacks.File] = []
        for file in files.keys.sorted() {
            let data = files[file]!, digest = sha(data), pack = try xz(data)
            let packName = "\(file).\(digest.prefix(16)).xz"
            try pack.write(to: url.appending(path: packName))
            var entry = LibraryPacks.File(name: file, bytes: Int64(data.count), sha256: digest, url: packName,
                                          packBytes: Int64(pack.count), packSHA256: sha(pack))
            try spoil(&entry, url.appending(path: packName))
            entries.append(entry)
        }
        let manifest = url.appending(path: "manifest.json")
        try JSONEncoder().encode(LibraryPacks.Manifest(format: 1, version: version, files: entries)).write(to: manifest)
        return manifest
    }

    private func library(_ manifest: URL?, bundled: URL?, transport: any LibraryPackTransport = URLSessionPackTransport()) -> LibraryPacks {
        LibraryPacks(manifestURL: manifest, root: folder.appending(path: "LibraryPacks", directoryHint: .isDirectory), bundled: bundled,
                     transport: transport)
    }

    private func newer(_ packs: LibraryPacks, file: StaticString = #filePath, line: UInt = #line) async throws -> LibraryPacks.Plan {
        guard case .available(let plan) = try await packs.check() else {
            XCTFail("a newer library was expected", file: file, line: line)
            throw LibraryPacks.Problem.off
        }
        return plan
    }

    private func names(_ url: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

    private func problem(_ work: () async throws -> Void) async -> LibraryPacks.Problem? {
        do { try await work(); return nil } catch { return LibraryPacks.Problem(error) }
    }

    /// The network, counted; it can drop the line after some packs, leaving half of the next.
    final class Counted: LibraryPackTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = [], fetched: [String] = []
        var dropsAfter: Int?
        var manifests: [String] { lock.withLock { asked } }
        var downloads: [String] { lock.withLock { fetched } }
        private let real = URLSessionPackTransport()

        func data(from url: URL) async throws -> Data {
            lock.withLock { asked.append(url.lastPathComponent) }
            return try await real.data(from: url)
        }

        func download(from url: URL, to target: URL, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws {
            let count = lock.withLock { () -> Int in
                fetched.append(url.lastPathComponent)
                return fetched.count
            }
            if let dropsAfter, count > dropsAfter {
                try Data("half a pack".utf8).write(to: target)
                throw URLError(.networkConnectionLost)
            }
            try await real.download(from: url, to: target, limit: limit, progress: progress)
        }
    }

    // MARK: Off

    func testOffMakesNoRequestWritesNothingAndShowsNothing() async throws {
        XCTAssertNil(LibraryPacks.address(info: nil))
        XCTAssertNil(LibraryPacks.address(info: [:]))
        XCTAssertNil(LibraryPacks.address(info: ["WOLLibraryManifestURL": ""]), "the build setting's default")
        XCTAssertNil(LibraryPacks.address(info: ["WOLLibraryManifestURL": "  \n"]))
        XCTAssertNil(LibraryPacks.address(info: ["WOLLibraryManifestURL": "not an address"]))
        XCTAssertEqual(LibraryPacks.address(info: ["WOLLibraryManifestURL": "https://example.org/library/manifest.json"])?.host(), "example.org")

        // No address: the app has no LibraryPacks at all, so no row (LibraryUpdates.shared is this map).
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1")])
        let off = LibraryPacks.make(info: ["WOLLibraryManifestURL": ""], environment: [:], stray: false, support: folder, bundled: bundled)
        XCTAssertNil(off)
        XCTAssertNil(off.map { LibraryUpdates(packs: $0, launched: nil) }, "nothing to show")
        // A stray copy has none either, whatever the address.
        XCTAssertNil(LibraryPacks.make(info: ["WOLLibraryManifestURL": "https://example.org/m.json"], environment: [:], stray: true,
                                       support: folder, bundled: bundled))
        let on = try XCTUnwrap(LibraryPacks.make(info: ["WOLLibraryManifestURL": "https://example.org/m.json"], environment: [:], stray: false,
                                                 support: folder, bundled: bundled))
        XCTAssertEqual(on.root.lastPathComponent, "LibraryPacks")
        XCTAssertEqual(on.names?.contains("library.sqlite3"), true)

        // Asked anyway with no address: refused before the network, and nothing is made on disk.
        let counted = Counted()
        let packs = library(nil, bundled: bundled, transport: counted)
        let refused = await problem { _ = try await packs.check() }
        XCTAssertEqual(refused, .off)
        XCTAssertEqual(counted.manifests + counted.downloads, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: packs.root.path))
        XCTAssertEqual(packs.installed().folder, bundled, "the bundled library, as before")
    }

    func testOnlyASecureAddressIsAsked() async throws {
        let counted = Counted()
        let packs = library(URL(string: "http://example.org/manifest.json"), bundled: nil, transport: counted)
        let refused = await problem { _ = try await packs.check() }
        XCTAssertEqual(refused, .notSecure)
        XCTAssertEqual(counted.manifests, [], "plain http is never asked")
        XCTAssertTrue(LibraryPacks.isAllowed(URL(string: "https://example.org/manifest.json")!))
        XCTAssertTrue(LibraryPacks.isAllowed(URL(fileURLWithPath: "/tmp/manifest.json")))
    }

    // MARK: A good update

    func testAGoodUpdateFromAFileManifestFetchesOnlyWhatChangedAndSwitchesWhole() async throws {
        let a1 = bytes("a1"), b1 = bytes("b1"), b2 = bytes("b2 newer")
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": a1, "beta.sqlite3": b1])
        let manifest = try publish("published", version: v2, ["alpha.sqlite3": a1, "beta.sqlite3": b2])
        XCTAssertTrue(manifest.isFileURL)
        let counted = Counted()
        let packs = library(manifest, bundled: bundled, transport: counted)

        let plan = try await newer(packs)
        XCTAssertEqual(plan.download.map(\.name), ["beta.sqlite3"], "only the file that changed")
        XCTAssertEqual(plan.keep.map(\.name), ["alpha.sqlite3"])
        XCTAssertEqual(plan.bytes, plan.download[0].packBytes)
        XCTAssertEqual(counted.downloads, [], "a check fetches the list alone")
        XCTAssertEqual(packs.installed(), .init(manifest: packs.bundledManifest(), folder: bundled, downloaded: false))

        let heard = Heard()
        try await packs.update(plan) { heard.add($0) }
        XCTAssertEqual(counted.downloads.count, 1)
        XCTAssertEqual(heard.all.last, .init(done: plan.bytes, of: plan.bytes, finishing: true))

        let installed = packs.installed()
        XCTAssertTrue(installed.downloaded)
        XCTAssertEqual(installed.manifest?.version, v2)
        let version = try XCTUnwrap(installed.folder)
        XCTAssertEqual(version.path, packs.versions.appending(path: v2).path)
        XCTAssertEqual(names(version), ["alpha.sqlite3", "beta.sqlite3", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: version.appending(path: "alpha.sqlite3")), a1)
        XCTAssertEqual(try Data(contentsOf: version.appending(path: "beta.sqlite3")), b2)
        XCTAssertEqual(names(packs.incoming), [], "nothing left half done")
        XCTAssertEqual(names(packs.root), ["current.json", "incoming", "versions"])
        XCTAssertEqual(try Data(contentsOf: bundled.appending(path: "beta.sqlite3")), b1, "the bundle is never written")

        // The next launch puts it where the readers look, as it puts the bundled one.
        let reference = folder.appending(path: "Reference")
        PublicEdition.seedLibrary(into: reference, from: bundled)
        XCTAssertEqual(try Data(contentsOf: reference.appending(path: "beta.sqlite3")), b1)
        PublicEdition.seedLibrary(into: reference, from: version)
        XCTAssertEqual(try Data(contentsOf: reference.appending(path: "beta.sqlite3")), b2)
        XCTAssertEqual(names(reference).filter { $0.hasSuffix(".sqlite3") }, ["alpha.sqlite3", "beta.sqlite3"], "the list isn't copied")

        // Asked again: nothing newer, nothing fetched.
        let again = try await packs.check()
        XCTAssertEqual(again, .upToDate)
        XCTAssertEqual(counted.downloads.count, 1)
        XCTAssertEqual(packs.installed().manifest?.version, v2, "a check takes nothing away")
    }

    func testALaterDownloadReplacesAnEarlierOneOnlyAfterItsSwitch() async throws {
        let a1 = bytes("a1")
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": a1])
        let first = library(try publish("two", version: v2, ["alpha.sqlite3": bytes("a2")]), bundled: bundled)
        try await first.update(try await newer(first))
        XCTAssertEqual(names(first.versions), [v2])

        // Version 3 arrives damaged: version 2 stays, whole and in use.
        let spoiled = library(try publish("three-bad", version: v3, ["alpha.sqlite3": bytes("a3")]) { entry, _ in
            entry.sha256 = String(repeating: "0", count: 64)
        }, bundled: bundled)
        let failed = await problem { try await spoiled.update(try await self.newer(spoiled)) }
        XCTAssertEqual(failed, .damaged("alpha.sqlite3"))
        XCTAssertEqual(names(spoiled.versions), [v2], "the old version is never removed before a switch")
        XCTAssertEqual(spoiled.installed().manifest?.version, v2)

        // Version 3 whole: it takes over, and then version 2 goes.
        let good = library(try publish("three", version: v3, ["alpha.sqlite3": bytes("a3")]), bundled: bundled)
        try await good.update(try await newer(good))
        XCTAssertEqual(good.installed().manifest?.version, v3)
        XCTAssertEqual(names(good.versions), [v3])
    }

    // MARK: What can go wrong

    func testAFileWithAWrongHashLeavesTheOldLibraryInPlace() async throws {
        let a1 = bytes("a1"), b1 = bytes("b1")
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": a1, "beta.sqlite3": b1])

        // The list's SHA-256 for beta isn't what its pack expands to.
        var packs = library(try publish("wrong-hash", version: v2, ["alpha.sqlite3": bytes("a2"), "beta.sqlite3": bytes("b2")]) { entry, _ in
            if entry.name == "beta.sqlite3" { entry.sha256 = String(repeating: "ab", count: 32) }
        }, bundled: bundled)
        var failed = await problem { try await packs.update(try await self.newer(packs)) }
        XCTAssertEqual(failed, .damaged("beta.sqlite3"))
        XCTAssertEqual(packs.installed(), .init(manifest: packs.bundledManifest(), folder: bundled, downloaded: false), "the bundled library still")
        XCTAssertFalse(FileManager.default.fileExists(atPath: packs.pointer.path), "no switch")
        XCTAssertEqual(names(packs.versions), [])
        XCTAssertEqual(names(packs.incoming.appending(path: v2)), ["alpha.sqlite3"], "the file that was right waits; nothing of the wrong one")

        // The pack itself was changed on the way (another pack's bytes under its name).
        let other = try xz(bytes("something else"))
        packs = self.library(try publish("wrong-pack", version: v3, ["alpha.sqlite3": bytes("a3")]) { _, pack in
            try other.write(to: pack)
        }, bundled: bundled)
        failed = await problem { try await packs.update(try await self.newer(packs)) }
        XCTAssertEqual(failed, .damaged("alpha.sqlite3"))
        XCTAssertFalse(packs.installed().downloaded)

        // A pack that expands to more than its entry says stops there.
        let big = folder.appending(path: "big.xz"), out = folder.appending(path: "big.out")
        try xz(bytes("too much", count: 100_000)).write(to: big)
        XCTAssertThrowsError(try LibraryPacks.expand(big, to: out, limit: 1000))
        XCTAssertLessThan(LibraryPacks.bytes(out) ?? 0, 4 << 20)
    }

    func testAnInterruptedUpdateSwitchesNothingAndIsCleanedUp() async throws {
        let a1 = bytes("a1"), b1 = bytes("b1"), a2 = bytes("a2"), b2 = bytes("b2")
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": a1, "beta.sqlite3": b1])
        let manifest = try publish("published", version: v2, ["alpha.sqlite3": a2, "beta.sqlite3": b2])
        let dropping = Counted()
        dropping.dropsAfter = 1
        var packs = library(manifest, bundled: bundled, transport: dropping)
        let failed = await problem { try await packs.update(try await self.newer(packs)) }
        guard case .unreachable = failed else { return XCTFail("the line dropped: \(String(describing: failed))") }

        // Some files are there, none switched in: the old library is the one in use.
        XCTAssertEqual(names(packs.incoming.appending(path: v2)), ["alpha.sqlite3"], "the half pack is gone, the whole file waits")
        XCTAssertFalse(FileManager.default.fileExists(atPath: packs.pointer.path))
        XCTAssertEqual(packs.installed(), .init(manifest: packs.bundledManifest(), folder: bundled, downloaded: false))
        XCTAssertNil(packs.downloaded())

        // The same version again fetches only what is missing, then switches and leaves nothing behind.
        let working = Counted()
        packs = self.library(manifest, bundled: bundled, transport: working)
        try await packs.update(try await newer(packs))
        XCTAssertEqual(working.downloads.count, 1, "alpha had arrived whole")
        XCTAssertEqual(packs.installed().manifest?.version, v2)
        XCTAssertEqual(try Data(contentsOf: packs.versions.appending(path: "\(v2)/beta.sqlite3")), b2)
        XCTAssertEqual(names(packs.incoming), [])
    }

    func testLeftoversOfAnotherVersionAndFoldersNoPointerNamesAreRemoved() async throws {
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1")])
        let packs = library(try publish("published", version: v3, ["alpha.sqlite3": bytes("a3")]), bundled: bundled)
        let fm = FileManager.default
        // Version 2 stopped partway, and a version folder was left with no pointer to it.
        let stale = packs.incoming.appending(path: v2, directoryHint: .isDirectory), orphan = packs.versions.appending(path: v2, directoryHint: .isDirectory)
        try fm.createDirectory(at: stale, withIntermediateDirectories: true)
        try fm.createDirectory(at: orphan, withIntermediateDirectories: true)
        try bytes("half").write(to: stale.appending(path: "alpha.sqlite3.pack"))
        try bytes("a2").write(to: orphan.appending(path: "alpha.sqlite3"))
        XCTAssertEqual(packs.installed().folder, bundled, "neither is a library: the bundle is in use")

        _ = try await newer(packs)
        XCTAssertEqual(names(packs.incoming), [], "another version's leftovers can't be used")
        XCTAssertEqual(names(packs.versions), [])
        XCTAssertEqual(packs.installed().folder, bundled)

        // A pointer to a folder that lost a file is no library either.
        try await packs.update(try await newer(packs))
        XCTAssertTrue(packs.installed().downloaded)
        try fm.removeItem(at: packs.versions.appending(path: "\(v3)/alpha.sqlite3"))
        XCTAssertEqual(packs.installed().folder, bundled)
    }

    func testNoRoomChangesNothing() async throws {
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1")])
        var packs = library(try publish("published", version: v2, ["alpha.sqlite3": bytes("a2")]), bundled: bundled)
        packs.available = { _ in 1 << 20 }
        let plan = try await newer(packs)
        let failed = await problem { try await packs.update(plan) }
        guard case .noRoom = failed else { return XCTFail("no room: \(String(describing: failed))") }
        XCTAssertEqual(names(packs.incoming), [])
        XCTAssertFalse(packs.installed().downloaded)
    }

    func testACorruptPointerOrAFileOfAnotherSizeFallsBackToTheBundle() async throws {
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1"), "beta.sqlite3": bytes("b1")])
        let packs = library(try publish("published", version: v2, ["alpha.sqlite3": bytes("a2"), "beta.sqlite3": bytes("b2")]), bundled: bundled)
        try await packs.update(try await newer(packs))
        XCTAssertTrue(packs.installed().downloaded)
        let pointer = try Data(contentsOf: packs.pointer)

        // current.json cut short (a crash mid-write on a disk that doesn't write whole), or not JSON at all.
        for broken in [pointer.prefix(pointer.count / 2), Data("garbage".utf8), Data()] {
            try broken.write(to: packs.pointer)
            XCTAssertNil(packs.downloaded())
            XCTAssertEqual(packs.installed(), .init(manifest: packs.bundledManifest(), folder: bundled, downloaded: false), "the bundle at launch")
        }
        try pointer.write(to: packs.pointer)
        XCTAssertTrue(packs.installed().downloaded)

        // A file in the version's folder that is there but not at its size.
        let beta = packs.versions.appending(path: "\(v2)/beta.sqlite3")
        try bytes("b2 grown", count: 5000).write(to: beta)
        XCTAssertNil(packs.downloaded())
        XCTAssertEqual(packs.installed().folder, bundled)
        try Data().write(to: beta)
        XCTAssertEqual(packs.installed().folder, bundled, "an emptied file too")
    }

    func testAPackLargerThanItsManifestSaysIsStoppedAndNotKept() async throws {
        XCTAssertFalse(LibraryPacks.isPastLimit(100, limit: 100))
        XCTAssertTrue(LibraryPacks.isPastLimit(101, limit: 100))

        // The network itself: a pack past its limit is refused and nothing is left at the target.
        let big = folder.appending(path: "big.xz"), target = folder.appending(path: "big.pack")
        try bytes("too much", count: 50_000).write(to: big)
        do {
            try await URLSessionPackTransport().download(from: big, to: target, limit: 1000) { _ in }
            XCTFail("a pack past its size was kept")
        } catch {
            XCTAssertTrue(error is PackTooLarge, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        // At its size it comes through.
        try await URLSessionPackTransport().download(from: big, to: target, limit: LibraryPacks.bytes(big)!) { _ in }
        XCTAssertEqual(LibraryPacks.bytes(target), LibraryPacks.bytes(big))

        // In an update: the same failure as a wrong size, and nothing of it kept.
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1")])
        let packs = library(try publish("understated", version: v2, ["alpha.sqlite3": bytes("a2")]) { entry, _ in
            entry.packBytes = 10
        }, bundled: bundled)
        let failed = await problem { try await packs.update(try await self.newer(packs)) }
        XCTAssertEqual(failed, .damaged("alpha.sqlite3"))
        XCTAssertEqual(names(packs.incoming.appending(path: v2)), [])
        XCTAssertFalse(packs.installed().downloaded)
    }

    func testAManifestOverOneMegabyteIsRefused() async throws {
        let huge = Data(repeating: UInt8(ascii: " "), count: LibraryPacks.manifestLimit + 1)
        XCTAssertThrowsError(try LibraryPacks.manifest(from: huge, packs: true)) { error in
            guard case .badManifest = error as? LibraryPacks.Problem else { return XCTFail("\(error)") }
        }
        // Fetched: refused by the transport as it reads.
        let file = folder.appending(path: "manifest.json")
        try huge.write(to: file)
        let refused = await problem { _ = try await self.library(file, bundled: nil).check() }
        guard case .badManifest = refused else { return XCTFail("\(String(describing: refused))") }
    }

    func testARedirectStaysOnTheSameServerOverHTTPS() {
        let original = URL(string: "https://library.example.org/packs/manifest.json")!
        XCTAssertTrue(LibraryPacks.allowsRedirect(from: original, to: URL(string: "https://library.example.org/packs/v2/manifest.json")))
        XCTAssertTrue(LibraryPacks.allowsRedirect(from: original, to: URL(string: "https://LIBRARY.example.org/other.xz")))
        XCTAssertFalse(LibraryPacks.allowsRedirect(from: original, to: URL(string: "https://elsewhere.example.org/manifest.json")), "another host")
        XCTAssertFalse(LibraryPacks.allowsRedirect(from: original, to: URL(string: "http://library.example.org/packs/manifest.json")), "plain http")
        XCTAssertFalse(LibraryPacks.allowsRedirect(from: original, to: URL(string: "https://library.example.org:8443/manifest.json")), "another port")
        XCTAssertFalse(LibraryPacks.allowsRedirect(from: original, to: URL(string: "file:///etc/hosts")))
        XCTAssertFalse(LibraryPacks.allowsRedirect(from: original, to: nil))
    }

    func testADebugCopyOnAScratchStudyNeverWritesTheInstalledAppsPacks() throws {
        let info: [String: Any] = ["WOLLibraryManifestURL": "https://example.org/m.json"]
        let support = folder.appending(path: "Words of Life (Public)", directoryHint: .isDirectory)
        let scratch = folder.appending(path: "scratch", directoryHint: .isDirectory)
        XCTAssertNil(LibraryPacks.make(info: info, environment: ["WOL_STORE_DIR": scratch.path], stray: false, support: support, bundled: nil),
                     "a scratch study: none, whatever the app's address")
        // Asked for by name in a debug copy: inside the scratch folder, never the installed app's.
        let asked = try XCTUnwrap(LibraryPacks.make(info: info, environment: ["WOL_STORE_DIR": scratch.path,
                                                                             "WOL_LIBRARY_MANIFEST_URL": "file:///tmp/m.json"],
                                                    stray: false, support: support, bundled: nil))
        XCTAssertEqual(asked.root.path, scratch.appending(path: "LibraryPacks").path)
        XCTAssertTrue(asked.manifestURL?.isFileURL == true)
        XCTAssertEqual(LibraryPacks.make(info: info, environment: [:], stray: false, support: support, bundled: nil)?.root.path,
                       support.appending(path: "LibraryPacks").path, "the app itself")
    }

    // MARK: Which library wins

    func testANewerBundledLibraryWinsOverADownload() async throws {
        let old = try bundle("bundle-1", version: v1, ["alpha.sqlite3": bytes("a1")])
        let manifest = try publish("published", version: v2, ["alpha.sqlite3": bytes("a2")])
        var packs = library(manifest, bundled: old)
        try await packs.update(try await newer(packs))
        XCTAssertEqual(packs.installed().folder?.path, packs.versions.appending(path: v2).path)

        // A new build brings version 3 inside the app: it is read, not the older download.
        let three = try bundle("bundle-3", version: v3, ["alpha.sqlite3": bytes("a3")])
        packs.bundled = three
        XCTAssertEqual(packs.installed(), .init(manifest: packs.bundledManifest(), folder: three, downloaded: false))
        // And the same version in both: the bundle.
        let same = try bundle("bundle-2", version: v2, ["alpha.sqlite3": bytes("a2")])
        packs.bundled = same
        XCTAssertEqual(packs.installed().folder, same)

        // The next check finds nothing newer and takes the passed-over download away.
        packs.bundled = three
        let check = try await packs.check()
        XCTAssertEqual(check, .upToDate)
        XCTAssertEqual(names(packs.versions), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: packs.pointer.path))

        // A bundle from before versions (no library.json) is older than any download.
        let unversioned = try bundle("bundle-0", version: nil, ["alpha.sqlite3": bytes("a0")])
        packs.bundled = unversioned
        let plan = try await newer(packs)
        XCTAssertEqual(plan.download.map(\.name), ["alpha.sqlite3"], "nothing is known to be the same")
        try await packs.update(plan)
        XCTAssertTrue(packs.installed().downloaded)
    }

    func testADownloadedLibrarysCopiesAreToldFromAnotherOfTheSameSizes() throws {
        // Two versions whose files have the same sizes (a SQLite file's size moves a page at a time).
        let one = folder.appending(path: "one", directoryHint: .isDirectory), two = folder.appending(path: "two", directoryHint: .isDirectory)
        for (url, version, text) in [(one, v2, "aaaa"), (two, v3, "bbbb")] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let data = Data(text.utf8)
            try data.write(to: url.appending(path: "alpha.sqlite3"))
            let manifest = LibraryPacks.Manifest(format: 1, version: version, files: [.init(name: "alpha.sqlite3", bytes: 4, sha256: sha(data))])
            try JSONEncoder().encode(manifest).write(to: url.appending(path: "manifest.json"))
        }
        XCTAssertNotEqual(PublicEdition.version(of: one, names: ["alpha.sqlite3"]), PublicEdition.version(of: two, names: ["alpha.sqlite3"]))
        let reference = folder.appending(path: "Reference")
        PublicEdition.seedLibrary(into: reference, from: one)
        PublicEdition.seedLibrary(into: reference, from: two)
        XCTAssertEqual(try String(contentsOf: reference.appending(path: "alpha.sqlite3"), encoding: .utf8), "bbbb")
    }

    // MARK: The manifest

    func testManifestRules() throws {
        func manifest(_ json: String, packs: Bool = true) throws -> LibraryPacks.Manifest { try LibraryPacks.manifest(from: Data(json.utf8), packs: packs) }
        let hash = String(repeating: "0f", count: 32)
        func entry(name: String = "alpha.sqlite3", url: String = "alpha.sqlite3.0f0f0f0f0f0f0f0f.xz", sha: String? = nil, bytes: String = "10") -> String {
            #"{"name":"\#(name)","bytes":\#(bytes),"sha256":"\#(sha ?? hash)","url":"\#(url)","pack_bytes":5,"pack_sha256":"\#(hash)"}"#
        }
        func list(_ entries: String, format: Int = 1, version: String = "20260201T000000Z") -> String {
            #"{"format":\#(format),"version":"\#(version)","files":[\#(entries)]}"#
        }
        let good = try manifest(list(entry()))
        XCTAssertEqual(good.files.first?.packBytes, 5)
        XCTAssertEqual(good.files.first?.url, "alpha.sqlite3.0f0f0f0f0f0f0f0f.xz")
        XCTAssertNoThrow(try manifest(list(entry(url: "packs/alpha.sqlite3.xz"))), "a path beside the list")
        XCTAssertNoThrow(try manifest(#"{"format":1,"version":"20260201T000000Z","files":[{"name":"alpha.sqlite3","bytes":10,"sha256":"\#(hash)"}]}"#, packs: false),
                         "a library's own list has no packs")

        func refused(_ json: String, _ why: String) {
            XCTAssertThrowsError(try manifest(json), why) { error in
                guard case .badManifest = error as? LibraryPacks.Problem else { return XCTFail("\(why): \(error)") }
            }
        }
        XCTAssertThrowsError(try manifest(list(entry(), format: 2))) { XCTAssertEqual($0 as? LibraryPacks.Problem, .newerFormat) }
        refused("not json", "not a list")
        refused(list(entry(), format: 0), "an unknown format")
        refused(list(entry(), version: "2026-02-01"), "a version that isn't a UTC time")
        refused(list(""), "no files")
        refused(list(entry() + "," + entry()), "a file twice")
        // A name is never a path: nothing can be written outside the version's folder.
        refused(list(entry(name: "../alpha.sqlite3")), "a name that climbs")
        refused(list(entry(name: "Native/Study.store")), "a name in the study")
        refused(list(entry(name: "alpha.txt")), "not a library file")
        refused(list(entry(name: ".sqlite3")), "no name")
        refused(list(entry(sha: "xyz")), "no checksum")
        refused(list(entry(bytes: "0")), "no size")
        refused(list(entry(bytes: "9223372036854775807")), "a size no library has")
        // A pack is beside the list, on the same server.
        refused(list(entry(url: "https://elsewhere.example/alpha.xz")), "a full address")
        refused(list(entry(url: "/alpha.xz")), "an absolute path")
        refused(list(entry(url: "../alpha.xz")), "a path that climbs")
        refused(list(entry(url: "a//b.xz")), "an empty step")
        refused(#"{"format":1,"version":"20260201T000000Z","files":[{"name":"alpha.sqlite3","bytes":10,"sha256":"\#(hash)"}]}"#, "no pack")

        XCTAssertTrue(LibraryPacks.isNewer("20260201T000000Z", than: "20260101T000000Z"))
        XCTAssertFalse(LibraryPacks.isNewer("20260101T000000Z", than: "20260101T000000Z"))
        XCTAssertFalse(LibraryPacks.isNewer("20260101T000000Z", than: "20260201T000000Z"))
        XCTAssertTrue(LibraryPacks.isNewer("20260101T000000Z", than: nil))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = try XCTUnwrap(LibraryPacks.date(of: "20261205T183000Z"))
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                       DateComponents(year: 2026, month: 12, day: 5, hour: 18, minute: 30))
        XCTAssertNil(LibraryPacks.date(of: "yesterday"))
    }

    func testFilesThisAppDoesNotReadArePassedOver() async throws {
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1")])
        var packs = library(try publish("published", version: v2, ["alpha.sqlite3": bytes("a2"), "later.sqlite3": bytes("new kind")]), bundled: bundled)
        packs.names = ["alpha.sqlite3"]
        let plan = try await newer(packs)
        XCTAssertEqual(plan.manifest.files.map(\.name), ["alpha.sqlite3"])
        try await packs.update(plan)
        XCTAssertEqual(names(packs.versions.appending(path: v2)), ["alpha.sqlite3", "manifest.json"])
        packs.names = ["other.sqlite3"]
        let none = await problem { _ = try await packs.check() }
        guard case .badManifest = none else { return XCTFail("nothing this app reads: \(String(describing: none))") }
    }

    /// A pack made by scripts/public_library.py's `compress()` (Python's xz) from a made-up SQLite
    /// file: the app's expander reads what the maker writes.
    func testTheAppExpandsAPackThePythonMakerWrote() throws {
        let base64 = "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AP/AJJdACmURZ1gyBn4JmSIjib+MZX9xxDwB+KeGl7KTWIVccUA66iUB0E3tIMESEs+etSl4HUnM+CYrZjW8q3XWWfUt9IjEJfca1C62E3jFdKbLuCpLW+Hj00i8aRJNklRreAAoDgtNKuIWiYv1I/Kd5uPOMD9oE8Me9oj2c6DbR1va2tCpwuSIpCcspOoTznqFSChacTnAAAA60LgGgQcNw8AAa4BgAgAAHBqaT6xxGf7AgAAAAAEWVo="
        let pack = folder.appending(path: "made-up.xz"), out = folder.appending(path: "made-up.sqlite3")
        try XCTUnwrap(Data(base64Encoded: base64)).write(to: pack)
        let expanded = try LibraryPacks.expand(pack, to: out, limit: 1024)
        XCTAssertEqual(expanded.size, 1024)
        XCTAssertEqual(expanded.sha256, "a62c3961d21cf5ede3de1d05736b4256de5fa1ee7376c5017aa67cc20a0e13d5")
        XCTAssertEqual(expanded.packSHA256, "f62a0c354ac5823cc4694b3553a648a1e2decba2ef4e3c2c1cbf11fb267a99ac")
        XCTAssertEqual(try Data(contentsOf: out).prefix(15), Data("SQLite format 3".utf8))
    }

    // MARK: The row

    func testTheRowSaysWhatItFoundAndThatANewLibraryOpensAtTheNextLaunch() async throws {
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1"), "beta.sqlite3": bytes("b1")])
        let manifest = try publish("published", version: v2, ["alpha.sqlite3": bytes("a1"), "beta.sqlite3": bytes("b2")])
        let packs = library(manifest, bundled: bundled)
        let row = LibraryUpdates(packs: packs, launched: v1)
        XCTAssertEqual(row.state, .idle)
        XCTAssertNil(row.statusLine)
        XCTAssertTrue(row.dateLine.contains("2026"), row.dateLine)
        XCTAssertEqual(LibraryUpdates(packs: packs, launched: nil).dateLine, "The library here came with the app.")

        await row.download()
        XCTAssertEqual(row.state, .idle, "nothing to download before a check found it")

        await row.check()
        guard case .available(let version, let files, let bytes, let needed) = row.state else { return XCTFail("\(row.state)") }
        XCTAssertEqual(version, v2)
        XCTAssertEqual(files, 1)
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertTrue(row.statusLine?.contains("1 file,") == true, row.statusLine ?? "")
        // The room it asks for is the room the download checks: packs, the files they expand to, the margin.
        let plan = try await newer(packs)
        XCTAssertEqual(needed, plan.needed)
        XCTAssertEqual(needed, LibraryPacks.margin + plan.download.reduce(0) { $0 + $1.packBytes! + $1.bytes })
        XCTAssertTrue(row.statusLine?.contains(", needs \(LibraryPacks.size(needed)) free.") == true, row.statusLine ?? "")
        var cramped = packs
        cramped.available = { _ in needed - 1 }
        let short = await problem { try await cramped.update(plan) }
        XCTAssertEqual(short, .noRoom(needed: needed), "one byte short of what the offer says is refused")

        await row.download()
        XCTAssertEqual(row.state, .ready(version: v2))
        XCTAssertTrue(row.statusLine?.hasPrefix("Ready: opens at the next launch.") == true, row.statusLine ?? "")
        // How to open it again, in this device's words.
        XCTAssertTrue(row.statusLine?.hasSuffix(LibraryUpdates.reopen) == true, row.statusLine ?? "")
        #if os(macOS)
        XCTAssertEqual(LibraryUpdates.reopen, "Quit Words of Life (⌘Q) and open it again.")
        #else
        XCTAssertEqual(LibraryUpdates.reopen, "Swipe Words of Life away in the app switcher, then open it.")
        #endif
        XCTAssertFalse(row.statusLine?.contains("close Words of Life") == true)
        XCTAssertFalse(row.isBusy)

        // Asked again in the same run: still waiting for its launch, not "newest" and not a second download.
        await row.check()
        XCTAssertEqual(row.state, .ready(version: v2))
        // The page opened again before that launch says so from the start; after it, the row is quiet.
        XCTAssertEqual(LibraryUpdates(packs: packs, launched: v1).state, .ready(version: v2))
        let after = LibraryUpdates(packs: packs, launched: v2)
        XCTAssertEqual(after.state, .idle)
        await after.check()
        XCTAssertEqual(after.state, .upToDate)
        XCTAssertEqual(after.statusLine, "This is the newest library.")
    }

    func testTheRowSaysAProblemInPlainWordsAndChangesNothing() async throws {
        let bundled = try bundle("bundle", version: v1, ["alpha.sqlite3": bytes("a1")])
        let missing = folder.appending(path: "nowhere/manifest.json")
        let row = LibraryUpdates(packs: library(missing, bundled: bundled), launched: v1)
        await row.check()
        guard case .failed(let words) = row.state else { return XCTFail("\(row.state)") }
        XCTAssertTrue(words.hasPrefix("The library couldn’t be reached."), words)
        XCTAssertFalse(row.isBusy)

        let spoiled = try publish("spoiled", version: v2, ["alpha.sqlite3": bytes("a2")]) { entry, _ in entry.packSHA256 = String(repeating: "1", count: 64) }
        let second = LibraryUpdates(packs: library(spoiled, bundled: bundled), launched: v1)
        await second.check()
        await second.download()
        XCTAssertEqual(second.state, .failed("alpha.sqlite3 didn’t arrive whole, so nothing was changed. Try again."))
        XCTAssertFalse(second.packs.installed().downloaded)

        for problem in [LibraryPacks.Problem.notSecure, .noInternet, .metered, .unreachable("x"), .badManifest("x"), .newerFormat,
                        .noRoom(needed: 5 << 20), .damaged("alpha.sqlite3"), .stopped] {
            XCTAssertFalse(problem.words.isEmpty)
            XCTAssertFalse(problem.words.contains("manifest"), "plain words: \(problem.words)")
        }
        XCTAssertEqual(LibraryPacks.Problem(URLError(.cancelled)), .stopped)
        XCTAssertEqual(LibraryPacks.Problem(CancellationError()), .stopped)
        XCTAssertEqual(LibraryPacks.Problem(URLError(.notConnectedToInternet)), .noInternet)
    }

    /// What a download said along the way.
    final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var said: [LibraryPacks.Progress] = []
        var all: [LibraryPacks.Progress] { lock.withLock { said } }
        func add(_ progress: LibraryPacks.Progress) { lock.withLock { said.append(progress) } }
    }
}
