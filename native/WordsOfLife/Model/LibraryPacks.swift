#if PUBLIC_EDITION || LIBRARY_PACKS_TESTS
import Compression
import CryptoKit
import Foundation
import Observation

/// A newer free library from outside the app (lane library-packs, docs/lanes/library-packs.md;
/// docs/testflight.md › "Sending content without a build"). The public edition only: this file is
/// compiled into the public targets and the logic tests, never into the author's build.
///
/// Off unless the app's Info.plist gives a manifest address (`WOLLibraryManifestURL`, empty by
/// default): then nothing here is made, read, fetched or shown, and the bundled library is used
/// as before. On, and only when the person asks:
///
/// - `check()` fetches `manifest.json` (scripts/public_library.py `--packs` writes it) and says
///   which files a newer library changes.
/// - `update()` fetches each changed file's pack into `LibraryPacks/incoming/<version>/`, expands
///   it and checks its size and SHA-256. When every file of the new version is there and checked,
///   the folder becomes `LibraryPacks/versions/<version>/` (one rename) and `current.json` names
///   it (one small file, written whole). A stopped or failed download changes neither.
/// - The next launch reads the library from that folder when it is whole and newer than the
///   bundled one (`launchFolder`, before anything opens a reference file): `PublicEdition.seedLibrary`
///   copies it into the reference folder exactly as it copies the bundled one. A database is never
///   replaced under an open connection.
///
/// It writes inside `LibraryPacks/` only: never the study, the reference folder or anything a
/// person made.
struct LibraryPacks: Sendable {
    static let infoKey = "WOLLibraryManifestURL"
    /// The manifest format this app reads (PACK_FORMAT in scripts/public_library.py).
    static let format = 1
    static let bundledManifestName = "library.json"
    static let manifestName = "manifest.json"
    static let folderName = "LibraryPacks"
    private static let chunk = 1 << 20
    /// The most a manifest may be: a real one is a few kilobytes.
    static let manifestLimit = 1 << 20
    /// Room kept free beyond what a download writes.
    static let margin = Int64(100 << 20)

    // MARK: The manifest

    struct File: Codable, Equatable, Sendable {
        var name: String
        var bytes: Int64
        var sha256: String
        /// The pack, beside the manifest (none in a bundled library's own `library.json`).
        var url: String?
        var packBytes: Int64?
        var packSHA256: String?

        enum CodingKeys: String, CodingKey {
            case name, bytes, sha256, url
            case packBytes = "pack_bytes"
            case packSHA256 = "pack_sha256"
        }
    }

    struct Manifest: Codable, Equatable, Sendable {
        var format: Int
        /// When the library was built, in UTC (`20261205T183000Z`): a later build sorts after.
        var version: String
        var files: [File]
    }

    enum Problem: Error, Equatable {
        case off
        case notSecure
        case noInternet
        case metered
        case unreachable(String)
        case badManifest(String)
        case newerFormat
        case noRoom(needed: Int64)
        case damaged(String)
        case stopped

        init(_ error: Error) {
            if let problem = error as? Problem { self = problem; return }
            if error is CancellationError { self = .stopped; return }
            if let url = error as? URLError {
                if url.code == .cancelled { self = .stopped; return }
                if let reason = url.networkUnavailableReason, reason == .expensive || reason == .constrained { self = .metered; return }
                if url.code == .notConnectedToInternet || url.code == .dataNotAllowed { self = .noInternet; return }
            }
            self = .unreachable(error.localizedDescription)
        }

        /// What the row says, in plain words.
        var words: String {
            switch self {
            case .off: ""
            case .notSecure: "The library’s address isn’t a secure one, so nothing was fetched."
            case .noInternet: "No internet connection. Try again when you’re online."
            case .metered: "This connection is mobile data, a hotspot or in Low Data Mode. Join Wi‑Fi, then download."
            case .unreachable(let detail): "The library couldn’t be reached. Try again later. (\(detail))"
            case .badManifest(let detail): "The list of library files couldn’t be used: \(detail). Nothing was changed."
            case .newerFormat: "This library needs a newer Words of Life. Update the app, then check again."
            case .noRoom(let needed): "Not enough room: the download needs \(LibraryPacks.size(needed)) free. Nothing was changed."
            case .damaged(let name): "\(name) didn’t arrive whole, so nothing was changed. Try again."
            case .stopped: "Stopped. The library here is unchanged."
            }
        }
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    static func isVersion(_ text: String) -> Bool {
        let c = Array(text.utf8)
        guard c.count == 16, c[8] == UInt8(ascii: "T"), c[15] == UInt8(ascii: "Z") else { return false }
        return c.enumerated().allSatisfy { $0.offset == 8 || $0.offset == 15 || ($0.element >= 48 && $0.element <= 57) }
    }

    /// `a` is a later library than `b` (none, or one from before versions: anything is later).
    static func isNewer(_ a: String, than b: String?) -> Bool {
        guard let b, isVersion(b) else { return true }
        return a > b
    }

    static func date(of version: String) -> Date? {
        guard isVersion(version) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return format.date(from: version)
    }

    /// A library file's name: lower-case letters, digits and hyphens, then `.sqlite3`. Never a
    /// path, so no manifest can name a file outside the folder it is written into.
    static func isFileName(_ name: String) -> Bool {
        guard name.hasSuffix(".sqlite3"), let first = name.utf8.first, first != UInt8(ascii: "-") else { return false }
        return name.dropLast(".sqlite3".count).utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == UInt8(ascii: "-") }
            && name.count > ".sqlite3".count
    }

    static func isHash(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    /// A pack's address inside the manifest: a path beside it (letters, digits, `.`, `-`, `_` and
    /// `/`), never a full address, an absolute path or one that climbs out with `..`.
    static func isPackPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("//") else { return false }
        guard path.split(separator: "/").allSatisfy({ $0 != ".." && $0 != "." }) else { return false }
        return path.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-/".unicodeScalars.contains($0) }
    }

    /// A manifest read and checked: `packs` for one fetched (every file has its pack), false for a
    /// library's own (`library.json` in the bundle, `manifest.json` in a downloaded version).
    static func manifest(from data: Data, packs: Bool) throws -> Manifest {
        struct Head: Decodable { var format: Int }
        guard data.count <= manifestLimit else { throw Problem.badManifest("it is far larger than a library list") }
        guard let head = try? JSONDecoder().decode(Head.self, from: data) else { throw Problem.badManifest("it isn’t a library list") }
        guard head.format <= format else { throw Problem.newerFormat }
        guard head.format == format, let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            throw Problem.badManifest("it isn’t a library list")
        }
        guard isVersion(manifest.version) else { throw Problem.badManifest("its version isn’t a date") }
        guard !manifest.files.isEmpty, manifest.files.count <= 64 else { throw Problem.badManifest("it lists no files, or too many") }
        guard Set(manifest.files.map(\.name)).count == manifest.files.count else { throw Problem.badManifest("it lists a file twice") }
        let most = Int64(1) << 36   // 64 GB a file: far past any library, and sums of them can't overflow
        for file in manifest.files {
            guard isFileName(file.name) else { throw Problem.badManifest("it names a file that isn’t a library file") }
            guard file.bytes > 0, file.bytes <= most, isHash(file.sha256) else { throw Problem.badManifest("\(file.name) has no size or checksum") }
            if packs {
                guard let url = file.url, isPackPath(url), let size = file.packBytes, size > 0, size <= most,
                      let sha = file.packSHA256, isHash(sha) else {
                    throw Problem.badManifest("\(file.name) has no pack")
                }
            }
        }
        return manifest
    }

    // MARK: Where things are

    /// The manifest's address, or nil: off.
    var manifestURL: URL?
    /// `LibraryPacks/`, in the app's own Application Support: the only folder this writes.
    var root: URL
    /// The library inside the app (`public-library`), with its `library.json` when it has one.
    var bundled: URL?
    var transport: any LibraryPackTransport = URLSessionPackTransport()
    /// The file names this app reads; others in a manifest are passed over (a later build may read them).
    var names: Set<String>? = nil
    /// Free room on the volume (a test gives its own).
    var available: @Sendable (URL) -> Int64? = { ReferenceSync.available($0) }

    var versions: URL { root.appending(path: "versions", directoryHint: .isDirectory) }
    var incoming: URL { root.appending(path: "incoming", directoryHint: .isDirectory) }
    var pointer: URL { root.appending(path: "current.json") }

    private struct Pointer: Codable { var version: String }

    /// The address from the app's Info.plist (and, in a debug copy, `WOL_LIBRARY_MANIFEST_URL`).
    /// Empty, missing or not an address: nil.
    static func address(info: [String: Any]?, environment: [String: String] = [:]) -> URL? {
        var text = (info?[infoKey] as? String) ?? ""
        #if DEBUG
        if let override = environment["WOL_LIBRARY_MANIFEST_URL"] { text = override }
        #endif
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = URL(string: text), url.scheme != nil else { return nil }
        return url
    }

    /// HTTPS only; `file:` for tests and for trying it in a simulator.
    static func isAllowed(_ url: URL) -> Bool { url.scheme == "https" || url.isFileURL }

    /// A server may send a request on only to HTTPS on the same host and port: never to another
    /// server, and never to plain http.
    static func allowsRedirect(from original: URL, to new: URL?) -> Bool {
        guard let new, new.scheme?.lowercased() == "https", let host = new.host()?.lowercased(),
              host == original.host()?.lowercased(), new.port == original.port else { return false }
        return true
    }

    /// The app's own, or nil while there is no address (and in a stray copy, which has no library of its own).
    /// A debug copy on a scratch study (`WOL_STORE_DIR`) has none either, so it never writes the
    /// installed public app's `LibraryPacks/`; only `WOL_LIBRARY_MANIFEST_URL` turns it on there, and
    /// then inside the scratch folder.
    static func make(info: [String: Any]?, environment: [String: String], stray: Bool, support: URL, bundled: URL?) -> LibraryPacks? {
        guard !stray, let url = address(info: info, environment: environment) else { return nil }
        var support = support
        if let scratch = environment["WOL_STORE_DIR"], !scratch.isEmpty {
            #if DEBUG
            guard environment["WOL_LIBRARY_MANIFEST_URL"] != nil else { return nil }
            support = URL(fileURLWithPath: scratch, isDirectory: true)
            #else
            return nil
            #endif
        }
        return LibraryPacks(manifestURL: url, root: support.appending(path: folderName, directoryHint: .isDirectory), bundled: bundled,
                            names: Set(ReferenceSync.files.filter { $0.hasSuffix(".sqlite3") }))
    }

    static let current: LibraryPacks? = make(
        info: Bundle.main.infoDictionary, environment: ProcessInfo.processInfo.environment, stray: Store.startup.isStrayCopy,
        support: URL.applicationSupportDirectory.appending(path: PublicEdition.supportFolder, directoryHint: .isDirectory),
        bundled: PublicEdition.libraryFolder)

    /// The version this launch reads (nil: the bundled library, from before versions or off).
    private(set) static var launched: String?

    /// At launch, before anything opens a reference file: the folder the library is read from.
    /// Off, this is the bundled folder and nothing is read. On, it costs one small file's read
    /// when nothing was ever downloaded, and never the network.
    static func launchFolder() -> URL? {
        guard let current else { return PublicEdition.libraryFolder }
        let installed = current.installed()
        launched = installed.manifest?.version
        return installed.folder
    }

    // MARK: What is installed

    struct Installed: Equatable, Sendable {
        var manifest: Manifest?
        var folder: URL?
        var downloaded: Bool
    }

    func bundledManifest() -> Manifest? {
        guard let bundled, let data = try? Data(contentsOf: bundled.appending(path: Self.bundledManifestName)) else { return nil }
        return try? Self.manifest(from: data, packs: false)
    }

    /// The downloaded library `current.json` names, when its folder holds every file at its size.
    /// (Each was checked by SHA-256 before the folder was put there; a launch only looks.)
    func downloaded() -> (manifest: Manifest, folder: URL)? {
        guard let data = try? Data(contentsOf: pointer), let named = try? JSONDecoder().decode(Pointer.self, from: data),
              Self.isVersion(named.version) else { return nil }
        let folder = versions.appending(path: named.version, directoryHint: .isDirectory)
        guard let listed = try? Data(contentsOf: folder.appending(path: Self.manifestName)),
              let manifest = try? Self.manifest(from: listed, packs: false), manifest.version == named.version else { return nil }
        for file in manifest.files where Self.bytes(folder.appending(path: file.name)) != file.bytes { return nil }
        return (manifest, folder)
    }

    /// What the library is read from: the downloaded one when it is whole and newer than the
    /// bundled one, else the bundle (so a new build with a newer library wins over an old download).
    func installed() -> Installed {
        guard let downloaded = downloaded() else { return Installed(manifest: bundledManifest(), folder: bundled, downloaded: false) }
        let bundle = bundledManifest()
        if Self.isNewer(downloaded.manifest.version, than: bundle?.version) {
            return Installed(manifest: downloaded.manifest, folder: downloaded.folder, downloaded: true)
        }
        return Installed(manifest: bundle, folder: bundled, downloaded: false)
    }

    /// What tells a downloaded library's copies in the reference folder from any other's
    /// (`PublicEdition.version`): two libraries can have files of the same sizes.
    static func stamp(of folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appending(path: manifestName)) else { return nil }
        return "pack:" + ScriptureParser.sha256(data)
    }

    // MARK: Checking

    struct Plan: Equatable, Sendable {
        var manifest: Manifest
        /// Changed files, fetched as packs.
        var download: [File]
        /// Files the library here already has, copied from it (a clone: no room, no network).
        var keep: [File]
        var bytes: Int64 { download.reduce(0) { $0 + ($1.packBytes ?? 0) } }
        /// The free room a download asks for: every pack, every file it expands to, and the margin.
        var needed: Int64 { download.reduce(LibraryPacks.margin) { $0 + ($1.packBytes ?? 0) + $1.bytes } }
    }

    enum Check: Equatable, Sendable {
        case upToDate
        case available(Plan)
    }

    /// Fetches the manifest and compares it with the library here. Nothing else is fetched.
    func check() async throws -> Check {
        guard let manifestURL else { throw Problem.off }
        guard Self.isAllowed(manifestURL) else { throw Problem.notSecure }
        let data: Data
        do { data = try await transport.data(from: manifestURL) } catch { throw Problem(error) }
        var manifest = try Self.manifest(from: data, packs: true)
        if let names { manifest.files.removeAll { !names.contains($0.name) } }
        guard !manifest.files.isEmpty else { throw Problem.badManifest("it lists no files this version of the app reads") }
        for file in manifest.files { _ = try packAddress(file) }
        let installed = installed()
        guard Self.isNewer(manifest.version, than: installed.manifest?.version) else {
            cleanUp(keepingIncoming: nil)
            return .upToDate
        }
        cleanUp(keepingIncoming: manifest.version)
        let have = Dictionary((installed.manifest?.files ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let keep = manifest.files.filter { have[$0.name]?.sha256 == $0.sha256 && have[$0.name]?.bytes == $0.bytes }
        return .available(Plan(manifest: manifest, download: manifest.files.filter { !keep.contains($0) }, keep: keep))
    }

    /// A pack's address: beside the manifest, on the same server.
    func packAddress(_ file: File) throws -> URL {
        guard let manifestURL, let path = file.url, Self.isPackPath(path),
              let url = URL(string: path, relativeTo: manifestURL)?.absoluteURL,
              url.scheme == manifestURL.scheme, url.host() == manifestURL.host(), url.port == manifestURL.port else {
            throw Problem.badManifest("\(file.name)’s pack isn’t beside the list")
        }
        return url
    }

    // MARK: Updating

    struct Progress: Equatable, Sendable {
        var done: Int64
        var of: Int64
        /// Every pack has come; the last files are being checked and put in place.
        var finishing = false
    }

    /// Fetches the plan's changed files, checks every file of the new version, and only then
    /// switches. Whatever fails or stops first, the library here stays as it was; files that
    /// arrived whole wait in `incoming/<version>/` for the next try of the same version.
    func update(_ plan: Plan, progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws {
        do {
            try await fetchAndSwitch(plan, progress: progress)
        } catch {
            throw Problem(error)
        }
    }

    private func fetchAndSwitch(_ plan: Plan, progress: @escaping @Sendable (Progress) -> Void) async throws {
        let fm = FileManager.default
        let version = plan.manifest.version
        let installed = installed()
        guard Self.isNewer(version, than: installed.manifest?.version) else { return }
        let needed = plan.needed
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folderURL = root
        try? folderURL.setResourceValues(values)
        if let free = available(root), free < needed { throw Problem.noRoom(needed: needed) }

        cleanUp(keepingIncoming: version)
        let folder = incoming.appending(path: version, directoryHint: .isDirectory)
        let final = versions.appending(path: version, directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Left from a try that stopped: half-fetched packs and anything this version doesn't list.
        let listed = Set(plan.manifest.files.map(\.name))
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !listed.contains(name) {
            try? fm.removeItem(at: folder.appending(path: name))
        }

        let meter = Meter(total: plan.bytes, report: progress)
        for file in plan.manifest.files {
            try Task.checkCancellation()
            let target = folder.appending(path: file.name)
            let fetched = plan.download.contains(file)
            if Self.verified(target, file) {
                if fetched { meter.finished(file.packBytes ?? 0) }
                continue
            }
            try? fm.removeItem(at: target)
            if !fetched, let from = installed.folder?.appending(path: file.name), (try? fm.copyItem(at: from, to: target)) != nil,
               Self.verified(target, file) {
                continue
            }
            // Changed, or the copy here isn't what its list says: fetched.
            try? fm.removeItem(at: target)
            if !fetched { meter.grow(file.packBytes ?? 0) }
            try await fetch(file, into: folder, meter: meter)
            meter.finished(file.packBytes ?? 0)
        }
        meter.finishing()
        try Task.checkCancellation()

        // Every file of the new version is here and checked: the switch.
        try JSONEncoder().encode(plan.manifest).write(to: folder.appending(path: Self.manifestName), options: .atomic)
        try fm.createDirectory(at: versions, withIntermediateDirectories: true)
        try? fm.removeItem(at: final)
        try fm.moveItem(at: folder, to: final)
        try JSONEncoder().encode(Pointer(version: version)).write(to: pointer, options: .atomic)
        // Old versions go only now, after the switch.
        cleanUp(keepingIncoming: nil)
    }

    private func fetch(_ file: File, into folder: URL, meter: Meter) async throws {
        let fm = FileManager.default
        let address = try packAddress(file)
        let pack = folder.appending(path: file.name + ".pack"), part = folder.appending(path: file.name + ".part")
        defer {
            try? fm.removeItem(at: pack)
            try? fm.removeItem(at: part)
        }
        do {
            try await transport.download(from: address, to: pack, limit: file.packBytes ?? 0) { meter.fetching($0) }
        } catch is PackTooLarge {
            throw Problem.damaged(file.name)
        }
        guard Self.bytes(pack) == file.packBytes else { throw Problem.damaged(file.name) }
        let expanded: (packSHA256: String, sha256: String, size: Int64)
        do {
            expanded = try Self.expand(pack, to: part, limit: file.bytes)
        } catch let error where error is CancellationError {
            throw error
        } catch {
            throw Problem.damaged(file.name)
        }
        guard expanded.packSHA256 == file.packSHA256, expanded.size == file.bytes, expanded.sha256 == file.sha256 else {
            throw Problem.damaged(file.name)
        }
        try fm.moveItem(at: part, to: folder.appending(path: file.name))
    }

    /// Takes away what no launch will read and no retry can use: other versions' unfinished
    /// downloads, version folders `current.json` doesn't name, and a downloaded library the
    /// bundled one has caught up with. Never the version in use, and never before a switch.
    func cleanUp(keepingIncoming keep: String?) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: incoming.path)) ?? [] where name != keep {
            try? fm.removeItem(at: incoming.appending(path: name))
        }
        var current = downloaded()?.manifest.version
        if let version = current, !Self.isNewer(version, than: bundledManifest()?.version) { current = nil }
        if current == nil, fm.fileExists(atPath: pointer.path) { try? fm.removeItem(at: pointer) }
        for name in (try? fm.contentsOfDirectory(atPath: versions.path)) ?? [] where name != current {
            try? fm.removeItem(at: versions.appending(path: name))
        }
    }

    // MARK: Files

    static func bytes(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// The file is there, at the size and SHA-256 its entry gives.
    static func verified(_ url: URL, _ file: File) -> Bool {
        guard bytes(url) == file.bytes else { return false }
        return (try? ReferenceSync.sha256(of: url)) == file.sha256
    }

    /// A pack (one xz stream, as scripts/public_library.py writes it) expanded into `target` by
    /// Apple's own Compression framework, with the SHA-256 of the pack and of what came out. It
    /// stops at `limit` bytes: a pack never writes more than its entry says.
    static func expand(_ pack: URL, to target: URL, limit: Int64) throws -> (packSHA256: String, sha256: String, size: Int64) {
        let input = try FileHandle(forReadingFrom: pack)
        defer { try? input.close() }
        try? FileManager.default.removeItem(at: target)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var packHasher = SHA256(), hasher = SHA256(), size: Int64 = 0
        let filter = try OutputFilter(.decompress, using: .lzma, bufferCapacity: chunk) { data in
            guard let data else { return }
            size += Int64(data.count)
            guard size <= limit else { throw Problem.damaged(target.lastPathComponent) }
            hasher.update(data: data)
            try output.write(contentsOf: data)
        }
        while let data = try input.read(upToCount: chunk), !data.isEmpty {
            try Task.checkCancellation()
            packHasher.update(data: data)
            try filter.write(data)
        }
        try filter.finalize()
        return (hex(packHasher.finalize()), hex(hasher.finalize()), size)
    }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// How far the packs have come, said at most a couple of hundred times however often the
    /// transport reports.
    private final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var total: Int64
        private var before: Int64 = 0
        private var said: Int64 = -1
        private let report: @Sendable (Progress) -> Void

        init(total: Int64, report: @escaping @Sendable (Progress) -> Void) {
            self.total = total
            self.report = report
        }

        func grow(_ bytes: Int64) { lock.withLock { total += bytes } }

        func fetching(_ got: Int64) {
            let say = lock.withLock { () -> Progress? in
                let done = min(before + got, total)
                guard said < 0 || done - said >= max(total / 200, 64 << 10) else { return nil }
                said = done
                return Progress(done: done, of: total)
            }
            if let say { report(say) }
        }

        func finished(_ bytes: Int64) {
            let say = lock.withLock { () -> Progress in
                before = min(before + bytes, total)
                said = before
                return Progress(done: before, of: total)
            }
            report(say)
        }

        func finishing() {
            let say = lock.withLock { () -> Progress in Progress(done: total, of: total, finishing: true) }
            report(say)
        }
    }
}

// MARK: The network

/// How the manifest and the packs are fetched: the network in the app, a counted stand-in in tests.
protocol LibraryPackTransport: Sendable {
    /// A small file's bytes (the manifest), never more than `LibraryPacks.manifestLimit`.
    func data(from url: URL) async throws -> Data
    /// A pack fetched into `target`, saying how many of its bytes have come. More than `limit`
    /// bytes (the pack's size in the manifest) stops it with `PackTooLarge`, and nothing is kept.
    func download(from url: URL, to target: URL, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws
}

/// A pack that came larger than its manifest says: stopped there.
struct PackTooLarge: Error {}

extension LibraryPacks {
    /// A download past this many bytes is stopped while it runs.
    static func isPastLimit(_ written: Int64, limit: Int64) -> Bool { written > limit }
}

/// URLSession, with no cache and no cookies kept. The manifest (a few hundred bytes, asked for by
/// hand) comes over any connection; packs never over mobile data, a hotspot or Low Data Mode.
struct URLSessionPackTransport: LibraryPackTransport {
    private static func configuration(metered: Bool) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.allowsExpensiveNetworkAccess = metered
        configuration.allowsConstrainedNetworkAccess = metered
        return configuration
    }

    static func accept(_ response: URLResponse?) throws {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw LibraryPacks.Problem.unreachable("the server answered \(http.statusCode)")
        }
    }

    func data(from url: URL) async throws -> Data {
        let session = URLSession(configuration: Self.configuration(metered: true), delegate: Redirects(original: url), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(from: url)
        try Self.accept(response)
        let limit = LibraryPacks.manifestLimit
        let tooLarge = LibraryPacks.Problem.badManifest("it is far larger than a library list")
        if response.expectedContentLength > Int64(limit) { bytes.task.cancel(); throw tooLarge }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { bytes.task.cancel(); throw tooLarge }
        }
        return data
    }

    /// Refuses a redirect to another server or to plain http (`LibraryPacks.allowsRedirect`).
    private final class Redirects: NSObject, URLSessionTaskDelegate, Sendable {
        let original: URL
        init(original: URL) { self.original = original }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(LibraryPacks.allowsRedirect(from: original, to: request.url) ? request : nil)
        }
    }

    func download(from url: URL, to target: URL, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let fetch = Fetch(original: url, target: target, limit: limit, progress: progress)
        let session = URLSession(configuration: Self.configuration(metered: false), delegate: fetch, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await fetch.run(session.downloadTask(with: url))
    }

    /// One download: the system's temporary file is moved to `target` before its callback returns
    /// (it is gone after), and the caller hears when the task is over.
    private final class Fetch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let original: URL
        private let target: URL
        private let limit: Int64
        private let progress: @Sendable (Int64) -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var moved: Result<Void, Error>?
        private var tooLarge = false

        init(original: URL, target: URL, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) {
            self.original = original
            self.target = target
            self.limit = limit
            self.progress = progress
        }

        func run(_ task: URLSessionDownloadTask) async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    lock.withLock { self.continuation = continuation }
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            // Larger than the manifest says: stopped now, not after the whole of it has come.
            if LibraryPacks.isPastLimit(totalBytesWritten, limit: limit) {
                lock.withLock { tooLarge = true }
                downloadTask.cancel()
                return
            }
            progress(totalBytesWritten)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(LibraryPacks.allowsRedirect(from: original, to: request.url) ? request : nil)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            let result = Result {
                try URLSessionPackTransport.accept(downloadTask.response)
                // However it came (a server that sent no progress), a pack past its size isn't kept.
                if LibraryPacks.isPastLimit(LibraryPacks.bytes(location) ?? 0, limit: limit) { throw PackTooLarge() }
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: location, to: target)
            }
            lock.withLock { moved = result }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let (continuation, moved, tooLarge) = lock.withLock { () -> (CheckedContinuation<Void, Error>?, Result<Void, Error>?, Bool) in
                defer { self.continuation = nil }
                return (self.continuation, self.moved, self.tooLarge)
            }
            if tooLarge {
                try? FileManager.default.removeItem(at: target)
                continuation?.resume(throwing: PackTooLarge())
            } else if let error {
                continuation?.resume(throwing: error)
            } else {
                continuation?.resume(with: moved ?? .failure(URLError(.badServerResponse)))
            }
        }
    }
}

// MARK: What the row shows

/// Check for a Newer Library, in Ready for Sunday's library item (Views/LibraryUpdatesRow.swift): one check or download
/// at a time, off the main actor, and only when asked. Nothing here runs at launch.
@MainActor @Observable
final class LibraryUpdates {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, files: Int, bytes: Int64, needed: Int64)
        case downloading(done: Int64, of: Int64)
        case finishing
        /// Downloaded and checked: the next launch reads it.
        case ready(version: String)
        case failed(String)
    }

    /// The app's row, or nil while no address is set: nothing is shown and nothing is fetched.
    static let shared: LibraryUpdates? = LibraryPacks.current.map { LibraryUpdates(packs: $0, launched: LibraryPacks.launched) }

    let packs: LibraryPacks
    /// The version this launch reads.
    let launched: String?
    private(set) var state: State = .idle
    private var plan: LibraryPacks.Plan?
    private var work: Task<Void, Never>?

    init(packs: LibraryPacks, launched: String?) {
        self.packs = packs
        self.launched = launched
        if let waiting { state = .ready(version: waiting) }
    }

    /// A library downloaded and checked that this launch isn't reading yet.
    private var waiting: String? {
        let installed = packs.installed()
        guard installed.downloaded, let version = installed.manifest?.version, version != launched else { return nil }
        return version
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .finishing: true
        default: false
        }
    }

    static func day(_ version: String?) -> String? {
        version.flatMap(LibraryPacks.date(of:))?.formatted(date: .long, time: .omitted)
    }

    /// The library this launch reads, by its date.
    var dateLine: String {
        if let day = Self.day(launched) { return "The library here is from \(day)." }
        return "The library here came with the app."
    }

    /// What the row says under its date, or nil before anything was asked.
    var statusLine: String? {
        switch state {
        case .idle: nil
        case .checking: "Checking…"
        case .upToDate: "This is the newest library."
        case .available(let version, let files, let bytes, let needed):
            "A newer library\(Self.day(version).map { " (\($0))" } ?? ""): \(files == 1 ? "1 file" : "\(files) files"), \(LibraryPacks.size(bytes)), needs \(LibraryPacks.size(needed)) free. It downloads over Wi‑Fi."
        case .downloading(let done, let of):
            "Downloading: \(LibraryPacks.size(done)) of \(LibraryPacks.size(of)). Keep Words of Life open."
        case .finishing: "Checking the files…"
        case .ready(let version):
            "Ready: opens at the next launch." + (Self.day(version).map { " The library from \($0) is on this \(Device.kind)." } ?? "") + " " + Self.reopen
        case .failed(let words): words
        }
    }

    /// How to open the app again on this kind of device, so the next launch reads the new library.
    static var reopen: String {
        #if os(macOS)
        "Quit Words of Life (⌘Q) and open it again."
        #else
        "Swipe Words of Life away in the app switcher, then open it."
        #endif
    }

    /// 0 to 1 while a download runs.
    var fraction: Double? {
        guard case .downloading(let done, let of) = state, of > 0 else { return nil }
        return min(1, Double(done) / Double(of))
    }

    /// Check for a Newer Library.
    func check() async {
        guard !isBusy else { return }
        state = .checking
        plan = nil
        let packs = packs
        switch await Self.worker({ try await packs.check() }) {
        case .success(.upToDate):
            // Nothing newer to fetch: what was downloaded already still waits for its launch.
            state = waiting.map { .ready(version: $0) } ?? .upToDate
        case .success(.available(let plan)):
            self.plan = plan
            state = .available(version: plan.manifest.version, files: plan.download.count, bytes: plan.bytes, needed: plan.needed)
        case .failure(let problem):
            state = .failed(problem.words)
        }
    }

    /// Download: the plan the last check found.
    func download() async {
        guard case .available = state, let plan else { return }
        state = .downloading(done: 0, of: plan.bytes)
        let packs = packs
        let result = await Self.worker {
            try await packs.update(plan) { progress in
                Task { @MainActor in self.heard(progress) }
            }
        }
        switch result {
        case .success:
            self.plan = nil
            state = waiting.map { .ready(version: $0) } ?? .upToDate
        case .failure(.stopped):
            state = .available(version: plan.manifest.version, files: plan.download.count, bytes: plan.bytes, needed: plan.needed)
        case .failure(let problem):
            state = .failed(problem.words)
        }
    }

    private func heard(_ progress: LibraryPacks.Progress) {
        switch state {
        case .downloading, .finishing: state = progress.finishing ? .finishing : .downloading(done: progress.done, of: progress.of)
        default: break
        }
    }

    /// The row's buttons: one piece of work at a time, which Stop ends.
    func start(_ action: @escaping @MainActor (LibraryUpdates) async -> Void) {
        guard work == nil else { return }
        work = Task { [weak self] in
            guard let self else { return }
            await action(self)
            self.work = nil
        }
    }

    func stop() { work?.cancel() }

    /// The work itself runs on a worker, never the main actor; cancelling the caller cancels it.
    private static func worker<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async -> Result<T, LibraryPacks.Problem> {
        let task = Task.detached(priority: .utility) { () -> Result<T, LibraryPacks.Problem> in
            do { return .success(try await body()) } catch { return .failure(LibraryPacks.Problem(error)) }
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
#endif
