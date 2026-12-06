import Compression
import CryptoKit
import Foundation
import Observation
import os

/// The library on every device through iCloud Drive (docs/native-plan.md decision 35): the
/// reference files Python builds on the Mac (the open library, the classic books, Spurgeon, the
/// Obsidian vault's Bible study layer, cross-references, word study, people and places, NASB's
/// notes) go to the app's own iCloud Drive folder, and iPhone and iPad take each new version in.
///
/// - The Mac publishes: a file whose size or date changed is compressed (LZFSE) into
///   `Reference/<name>.lzfse` in the container, and `Reference/manifest.json` lists each with
///   the SHA-256 of its uncompressed bytes. Once uploaded, the Mac's copy is evicted, so the
///   Mac keeps no second copy of 3 GB.
/// - iPhone and iPad receive: a file whose SHA-256 differs from the one installed is downloaded,
///   expanded beside the reference folder and checked against the manifest, then staged; the
///   next launch moves it into place before anything opens it (a database is never replaced
///   under an open connection, and is never opened inside the container, where iCloud may be
///   changing it).
///
/// The study itself syncs separately, through CloudKit. `study.sqlite3` (the web app's study) isn't
/// sent. Since 2026-10-06 search by meaning goes too: `meaning.sqlite3` (the vectors Python made)
/// and the embedding model the app runs to search them (EmbeddingModel), sent straight from
/// Ollama's own file on the Mac, so nothing is copied there.
enum ReferenceSync {
    #if PUBLIC_EDITION
    static let containerID = AppIdentity.publicICloudContainer
    #else
    static let containerID = AppIdentity.iCloudContainer
    #endif
    static let folderName = "Reference"
    static let manifestName = "manifest.json"
    /// What's sent, in the order sent (the small ones first, so a device has something soon).
    static let files = ["nasb95-notes.sqlite3", FasterScale.fileName, Differences.fileName, "people.sqlite3", "crossrefs.sqlite3", "wordstudy.sqlite3", NasbWords.fileName, Renderings.fileName, "variants.sqlite3",
                        "facsimiles.sqlite3", "atlas.sqlite3", "linguistics.sqlite3", "sermons.sqlite3", "sermonindex.sqlite3", "vault.sqlite3", "meaning.sqlite3", EmbeddingModel.fileName, "books.sqlite3", Subjects.fileName,
                        CoverImages.fileName, "library.sqlite3"]
                        // The scanned books (decision 69), last: about 290 MB that compress little.
                        + facsimilePDFs
    static let facsimilePDFs = ["facsimile-trench-synonyms.pdf", "facsimile-strong-theology-1.pdf", "facsimile-strong-theology-2.pdf",
                                "facsimile-strong-theology-3.pdf", "facsimile-gesenius-kautzsch-cowley.pdf",
                                "facsimile-moulton-milligan.pdf", "facsimile-charles-pseudepigrapha.pdf"]
    /// On iPhone and iPad: what's installed (name → SHA-256), and new versions waiting for the next launch.
    static let installedName = "installed.json"
    static let incomingName = ".incoming"

    struct Entry: Codable, Equatable {
        var name: String
        var size: Int64
        var modified: Date
        var sha256: String
        var blob: String
        var blobSize: Int64
    }

    struct Manifest: Codable, Equatable {
        var format = 1
        var published = Date()
        var files: [Entry] = []
        func entry(_ name: String) -> Entry? { files.first { $0.name == name } }
    }

    enum Problem: Error, Equatable {
        case damaged(String)
        case noRoom(String)
    }

    // MARK: Compression and checksums

    private static let chunk = 1 << 20

    /// `source` compressed into `target` (LZFSE), with the SHA-256 and size of what was read.
    static func compress(_ source: URL, to target: URL) throws -> (sha256: String, size: Int64, blobSize: Int64) {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try create(target)
        defer { try? output.close() }
        var hasher = SHA256(), size: Int64 = 0
        let filter = try OutputFilter(.compress, using: .lzfse, bufferCapacity: chunk) { data in
            if let data { try output.write(contentsOf: data) }
        }
        while let data = try input.read(upToCount: chunk), !data.isEmpty {
            hasher.update(data: data)
            size += Int64(data.count)
            try filter.write(data)
        }
        try filter.finalize()
        let blobSize = Int64(try output.offset())
        return (hex(hasher.finalize()), size, blobSize)
    }

    /// A compressed `blob` expanded into `target`, with the SHA-256 and size of what came out.
    static func expand(_ blob: URL, to target: URL) throws -> (sha256: String, size: Int64) {
        let input = try FileHandle(forReadingFrom: blob)
        defer { try? input.close() }
        let output = try create(target)
        defer { try? output.close() }
        var hasher = SHA256(), size: Int64 = 0
        let filter = try OutputFilter(.decompress, using: .lzfse, bufferCapacity: chunk) { data in
            guard let data else { return }
            hasher.update(data: data)
            size += Int64(data.count)
            try output.write(contentsOf: data)
        }
        while let data = try input.read(upToCount: chunk), !data.isEmpty {
            try filter.write(data)
        }
        try filter.finalize()
        return (hex(hasher.finalize()), size)
    }

    static func sha256(of url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hasher = SHA256()
        while let data = try input.read(upToCount: chunk), !data.isEmpty { hasher.update(data: data) }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    private static func create(_ url: URL) throws -> FileHandle {
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        return try FileHandle(forWritingTo: url)
    }

    // MARK: Coordinated reads and writes (iCloud may be changing the container's files)

    static func readManifest(in folder: URL) -> Manifest? {
        var found: Manifest?
        coordinateReading(folder.appending(path: manifestName)) { url in
            found = (try? Data(contentsOf: url)).flatMap { try? decoder.decode(Manifest.self, from: $0) }
        }
        return found
    }

    static func writeManifest(_ manifest: Manifest, in folder: URL) throws {
        let data = try encoder.encode(manifest)
        try coordinateWriting(folder.appending(path: manifestName)) { try data.write(to: $0, options: .atomic) }
    }

    /// Reads `url` while no one else (iCloud) changes it; the body handles its own errors.
    private static func coordinateReading(_ url: URL, _ body: (URL) -> Void) {
        var coordinated: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinated, byAccessor: body)
    }

    static func coordinateWriting(_ url: URL, _ body: (URL) throws -> Void) throws {
        var failure: Error?, coordinated: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinated) { url in
            do { try body(url) } catch { failure = error }
        }
        if let error = failure ?? coordinated { throw error }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: Publishing (the Mac)

    /// Sends each reference file in `source` whose size or date differs from the manifest's (and
    /// whose bytes differ: a file rebuilt the same is only re-dated) to `folder`, then the manifest.
    /// A file rebuilt while it was being read is left for the next time. Returns the names sent.
    /// `elsewhere` names files read from another place than `source` (the model, from Ollama's folder).
    @discardableResult
    static func publish(from source: URL, to folder: URL, names: [String] = files, elsewhere: [String: URL] = [:]) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest = readManifest(in: folder) ?? Manifest()
        var sent: [String] = [], changed = false
        for name in names {
            let file = elsewhere[name] ?? source.appending(path: name)
            guard let before = stamp(file) else {
                // Gone from the Mac: leave it out of the manifest, so devices keep what they have.
                if manifest.entry(name) != nil { manifest.files.removeAll { $0.name == name }; changed = true }
                continue
            }
            if let old = manifest.entry(name), old.size == before.size, abs(old.modified.timeIntervalSince(before.modified)) < 1 { continue }
            // Check SHA-256 before compressing hundreds of MB when only mtime changed.
            if let old = manifest.entry(name), old.size == before.size, let digest = try? sha256(of: file), digest == old.sha256,
               let after = stamp(file), after == before {
                manifest.files = manifest.files.map { $0.name == name ? Entry(name: name, size: before.size, modified: before.modified,
                                                                               sha256: old.sha256, blob: old.blob, blobSize: old.blobSize) : $0 }
                changed = true
                continue
            }
            let temp = fm.temporaryDirectory.appending(path: "wol-\(UUID().uuidString).lzfse")
            defer { try? fm.removeItem(at: temp) }
            let packed = try compress(file, to: temp)
            guard let after = stamp(file), after == before else { continue }  // rebuilt meanwhile
            let blob = name + ".lzfse"
            if let old = manifest.entry(name), old.sha256 == packed.sha256 {
                manifest.files = manifest.files.map { $0.name == name ? Entry(name: name, size: before.size, modified: before.modified,
                                                                               sha256: old.sha256, blob: old.blob, blobSize: old.blobSize) : $0 }
                changed = true
                continue
            }
            try coordinateWriting(folder.appending(path: blob)) { target in
                if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: temp) } else { try fm.moveItem(at: temp, to: target) }
            }
            let entry = Entry(name: name, size: packed.size, modified: before.modified, sha256: packed.sha256, blob: blob, blobSize: packed.blobSize)
            manifest.files.removeAll { $0.name == name }
            manifest.files.append(entry)
            manifest.files.sort { (names.firstIndex(of: $0.name) ?? 99) < (names.firstIndex(of: $1.name) ?? 99) }
            sent.append(name)
            changed = true
        }
        if changed {
            manifest.published = Date()
            try writeManifest(manifest, in: folder)
        }
        return sent
    }

    /// A file's size and modification date, to the second.
    static func stamp(_ url: URL) -> Stamp? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        return Stamp(size: Int64(size), modified: Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down)))
    }

    struct Stamp: Equatable {
        var size: Int64
        var modified: Date
    }

    /// On the Mac, the compressed copies already in iCloud are evicted, keeping only iCloud's.
    static func evictUploaded(in folder: URL, manifest: Manifest) -> Int {
        var evicted = 0
        for entry in manifest.files {
            let url = folder.appending(path: entry.blob)
            guard let v = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
                                                            .ubiquitousItemDownloadingStatusKey]),
                  v.isUbiquitousItem == true, v.ubiquitousItemIsUploaded == true, v.ubiquitousItemDownloadingStatus == .current else { continue }
            if (try? FileManager.default.evictUbiquitousItem(at: url)) != nil { evicted += 1 }
        }
        return evicted
    }

    // MARK: Receiving (iPhone and iPad)

    struct Received: Equatable {
        /// Expanded and checked, waiting for the next launch.
        var staged: [String] = []
        /// Still downloading from iCloud.
        var waiting: [String] = []
        /// Already the version the Mac sent.
        var current: [String] = []
        var problems: [String] = []
        var manifest: Manifest?
    }

    /// Brings in each file the manifest in `folder` lists whose version isn't the one installed in
    /// `reference`: downloaded from iCloud if need be (`waiting` until it's here), expanded and
    /// checked into `reference/.incoming`, then its iCloud copy evicted. A file already there
    /// without a record (copied with Finder or devicectl) is hashed, and kept if it matches.
    static func receive(from folder: URL, into reference: URL, freeSpace: (URL) -> Int64? = ReferenceSync.available) -> Received {
        var result = Received()
        let fm = FileManager.default
        let manifestURL = folder.appending(path: manifestName)
        guard downloaded(manifestURL), let manifest = readManifest(in: folder) else {
            if fm.fileExists(atPath: manifestURL.path) || isPlaceholder(manifestURL) { result.waiting.append(manifestName) }
            return result
        }
        result.manifest = manifest
        try? fm.createDirectory(at: reference, withIntermediateDirectories: true)
        excludeFromBackup(reference)
        let incoming = reference.appending(path: incomingName, directoryHint: .isDirectory)
        var installed = installedVersions(in: reference)
        // Only the files this build reads: a Mac on a newer build may list one it doesn't know yet,
        // which installStaged would never put in place, so it would come down again at every look.
        for entry in manifest.files where files.contains(entry.name) {
            let local = reference.appending(path: entry.name)
            if installed[entry.name] == nil, fm.fileExists(atPath: local.path), let sha = try? sha256(of: local) {
                installed[entry.name] = sha
                try? saveInstalled(installed, in: reference)
            }
            if installed[entry.name] == entry.sha256 { result.current.append(entry.name); continue }
            if (try? String(contentsOf: incoming.appending(path: entry.name + ".sha256"), encoding: .utf8)) == entry.sha256 {
                result.staged.append(entry.name)
                continue
            }
            let blob = folder.appending(path: entry.blob)
            let alreadyLocal = (try? blob.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .current
                || ((try? blob.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem != true && fm.fileExists(atPath: blob.path))
            let downloadBytes: Int64 = alreadyLocal ? 0 : entry.blobSize
            // Check free space BEFORE starting an iCloud download, budgeting expanded + compressed blob + 200 MB headroom.
            if let free = freeSpace(reference), free < entry.size + downloadBytes + 200_000_000 {
                result.problems.append("Not enough room on this device for \(entry.name)")
                continue
            }
            guard downloaded(blob) else { result.waiting.append(entry.name); continue }
            // Recheck space before expansion; if the device filled up meanwhile, evict the downloaded blob so it doesn't stay stranded.
            if let free = freeSpace(reference), free < entry.size + 200_000_000 {
                if (try? blob.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true {
                    try? fm.evictUbiquitousItem(at: blob)
                }
                result.problems.append("Not enough room on this device for \(entry.name)")
                continue
            }
            do {
                try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
                let part = incoming.appending(path: entry.name + ".part")
                var expanded: (sha256: String, size: Int64)?
                var failure: Error?
                coordinateReading(blob) { url in
                    do { expanded = try expand(url, to: part) } catch { failure = error }
                }
                if let failure { throw failure }
                guard let expanded, expanded.sha256 == entry.sha256, expanded.size == entry.size else {
                    try? fm.removeItem(at: part)
                    throw Problem.damaged(entry.name)  // a newer copy on its way, or a broken one: next time
                }
                let target = incoming.appending(path: entry.name)
                try? fm.removeItem(at: target)
                try fm.moveItem(at: part, to: target)
                try entry.sha256.write(to: incoming.appending(path: entry.name + ".sha256"), atomically: true, encoding: .utf8)
                if (try? blob.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true {
                    try? fm.evictUbiquitousItem(at: blob)
                }
                result.staged.append(entry.name)
            } catch {
                result.problems.append("\(entry.name): \(error)")
            }
        }
        return result
    }

    /// Derived reference DBs already live in iCloud Drive; exclude local copies from iCloud Device Backup.
    static func excludeFromBackup(_ folder: URL) {
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// At launch, before anything opens the reference files: each staged new version takes its
    /// file's place. Returns the names installed.
    @discardableResult
    static func installStaged(in reference: URL) -> [String] {
        let fm = FileManager.default
        if fm.fileExists(atPath: reference.path) { excludeFromBackup(reference) }
        let incoming = reference.appending(path: incomingName, directoryHint: .isDirectory)
        guard let names = try? fm.contentsOfDirectory(atPath: incoming.path) else { return [] }
        // Remove orphaned .part files left by interrupted expansions.
        for part in names where part.hasSuffix(".part") { try? fm.removeItem(at: incoming.appending(path: part)) }
        var installed = installedVersions(in: reference), done: [String] = []
        for stampName in names.sorted() where stampName.hasSuffix(".sha256") {
            let name = String(stampName.dropLast(".sha256".count))
            let file = incoming.appending(path: name), stampURL = incoming.appending(path: stampName)
            guard files.contains(name), let sha = try? String(contentsOf: stampURL, encoding: .utf8), fm.fileExists(atPath: file.path) else {
                // A file this build doesn't read (staged by another build) goes with its stamp.
                if !files.contains(name) { try? fm.removeItem(at: file) }
                try? fm.removeItem(at: stampURL)
                continue
            }
            let target = reference.appending(path: name)
            do {
                if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: file) } else { try fm.moveItem(at: file, to: target) }
                installed[name] = sha
                done.append(name)
            } catch {
                continue
            }
            try? fm.removeItem(at: stampURL)
        }
        if !done.isEmpty { try? saveInstalled(installed, in: reference) }
        return done
    }

    static func installedVersions(in reference: URL) -> [String: String] {
        (try? Data(contentsOf: reference.appending(path: installedName))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    private static func saveInstalled(_ versions: [String: String], in reference: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(versions).write(to: reference.appending(path: installedName), options: .atomic)
    }

    /// Whether a file is here to read: a plain file, or an iCloud one that's downloaded (else its
    /// download is started).
    static func downloaded(_ url: URL) -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values?.isUbiquitousItem == true else { return FileManager.default.fileExists(atPath: url.path) }
        if values?.ubiquitousItemDownloadingStatus == .current { return true }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return false
    }

    private static func isPlaceholder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    static func available(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: Running in the app

    /// Off with WOL_REFERENCE_SYNC=0, for scratch reference files (WOL_REFERENCE_DIR: never sent
    /// as the library), and for debug copies on a scratch store unless WOL_REFERENCE_SYNC=1 (to
    /// try the real sync without the real study).
    static var enabled: Bool {
        // The public edition carries its library inside the app (PublicEdition.seedLibrary).
        if StudyBible.isPublicEdition { return false }
        if Store.startup.isStrayCopy { return false }
        let env = ProcessInfo.processInfo.environment
        if env["WOL_REFERENCE_DIR"] != nil || env["WOL_REFERENCE_SYNC"] == "0" { return false }
        return env["WOL_STORE_DIR"] == nil || env["WOL_REFERENCE_SYNC"] == "1"
    }

    private static let log = Logger(subsystem: AppIdentity.logSubsystem, category: "ReferenceSync")

    /// Starts the work in the background: on the Mac, publishing now and every 15 minutes; on
    /// iPhone and iPad, taking new versions in now, then every 30 seconds while something is
    /// downloading and every 15 minutes otherwise.
    @MainActor static func start() {
        guard enabled, !ReferenceSyncStatus.shared.started else { return }
        ReferenceSyncStatus.shared.started = true
        #if os(iOS)
        // Keeps iCloud bringing the folder's listing up to date, so new versions are seen.
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K BEGINSWITH %@", NSMetadataItemPathKey, "")
        query.start()
        ReferenceSyncStatus.shared.query = query
        #endif
        Task.detached(priority: .utility) {
            var backoff = 30
            while !Task.isCancelled {
                if ProcessInfo.processInfo.isLowPowerModeEnabled {
                    try? await Task.sleep(for: .seconds(15 * 60))
                    continue
                }
                let busy = await runOnce()
                let wait = busy ? backoff : 15 * 60
                backoff = busy ? min(300, backoff * 2) : 30
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// The headline for what a pass on iPhone or iPad found. A file that couldn't come in (no
    /// room, a damaged copy) is never hidden behind "up to date": it said so while the reasons
    /// sat in the small print (Codex's iPad review, 2026-10-06).
    nonisolated static func statusLine(_ got: Received) -> String {
        let problems = got.problems.count
        let trouble = problems == 1 ? "1 file couldn’t come in" : "\(problems) files couldn’t come in"
        if got.manifest == nil {
            return got.waiting.isEmpty ? "The Mac hasn’t sent the library yet" : "Looking for the library in iCloud…"
        } else if !got.waiting.isEmpty {
            return "Downloading the library: \(got.waiting.count) of \(got.manifest?.files.count ?? 0) files to come"
                + (problems > 0 ? "; \(trouble)" : "")
        } else if problems > 0 {
            return got.staged.isEmpty ? "The library isn’t up to date: \(trouble)"
                : "Part of the library is ready (reopen Words of Life to use it); \(trouble)"
        } else if !got.staged.isEmpty {
            return "The library is updated: close and reopen Words of Life to use it"
        }
        return "The library is up to date"
    }

    /// One pass; true when something is still on its way.
    static func runOnce() async -> Bool {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: containerID) else {
            await ReferenceSyncStatus.shared.set("iCloud Drive isn’t available to Words of Life", detail: "Sign in to iCloud and turn on iCloud Drive in Settings.", trouble: true)
            return false
        }
        let folder = container.appending(path: folderName, directoryHint: .isDirectory)
        #if os(macOS)
        do {
            let model = EmbeddingModel.ollamaBlob().map { [EmbeddingModel.fileName: $0] } ?? [:]
            let sent = try publish(from: ReferenceData.folder, to: folder, elsewhere: model)
            log.info("Published to \(folder.path, privacy: .public): \(sent.joined(separator: ", "), privacy: .public)")
            let manifest = readManifest(in: folder) ?? Manifest()
            _ = evictUploaded(in: folder, manifest: manifest)
            let total = manifest.files.reduce(Int64(0)) { $0 + $1.blobSize }
            let uploading = manifest.files.filter { entry in
                let v = try? folder.appending(path: entry.blob).resourceValues(forKeys: [.ubiquitousItemIsUploadedKey])
                return v?.ubiquitousItemIsUploaded == false
            }.map(\.name)
            await ReferenceSyncStatus.shared.set(
                uploading.isEmpty ? "Library in iCloud: \(manifest.files.count) files" : "Uploading the library to iCloud…",
                detail: (sent.isEmpty ? "" : "Just sent: \(sent.joined(separator: ", ")). ")
                    + "\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)) compressed; iPhone and iPad take new versions in by themselves.")
            return !uploading.isEmpty
        } catch {
            log.error("Publishing failed: \(String(describing: error), privacy: .public)")
            await ReferenceSyncStatus.shared.set("Couldn’t send the library to iCloud", detail: "\(error)", trouble: true)
            return false
        }
        #else
        let got = receive(from: folder, into: ReferenceData.folder)
        log.info("Received: staged \(got.staged, privacy: .public), waiting \(got.waiting, privacy: .public), current \(got.current, privacy: .public), problems \(got.problems, privacy: .public)")
        await ReferenceSyncStatus.shared.set(statusLine(got), detail: (got.staged.isEmpty ? "" : "Ready: \(got.staged.joined(separator: ", ")). ")
                                             + got.problems.joined(separator: "; "), trouble: !got.problems.isEmpty)
        // Until the Mac's first manifest arrives, look again soon.
        return !got.waiting.isEmpty || got.manifest == nil
        #endif
    }
}

/// What the library's sync is doing, for the Open library page.
@MainActor @Observable
final class ReferenceSyncStatus {
    static let shared = ReferenceSyncStatus()
    var started = false
    @ObservationIgnored var query: NSMetadataQuery?
    var state = ""
    var detail = ""
    /// Something couldn't come in or go out: the sidebar shows the line in orange.
    var trouble = false
    var checked: Date?

    func set(_ state: String, detail: String, trouble: Bool = false) {
        self.state = state
        self.detail = detail
        self.trouble = trouble
        checked = Date()
    }
}
