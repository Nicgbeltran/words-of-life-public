import Foundation
import SwiftData
import os

/// Where the native app keeps its data, and iCloud sync (docs/native-plan.md, decisions 3–4).
enum Store {
    #if PUBLIC_EDITION
    static let containerID = AppIdentity.publicICloudContainer
    #else
    static let containerID = AppIdentity.iCloudContainer
    #endif
    static let log = Logger(subsystem: AppIdentity.logSubsystem, category: "store")

    private static let strayID = "\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.lowercased())"
    static var startup: StoreStartup {
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        #if CLOUD_SYNC
        let cloudSync = true
        #else
        let cloudSync = false
        #endif
        return StoreStartup(bundlePath: Bundle.main.bundleURL.path, home: NSHomeDirectory(),
                            environment: ProcessInfo.processInfo.environment,
                            productionFolder: URL.applicationSupportDirectory.appending(path: "\(PublicEdition.supportFolder)/Native", directoryHint: .isDirectory),
                            temporaryDirectory: FileManager.default.temporaryDirectory,
                            scratchID: strayID,
                            isMac: isMac, isDebug: isDebug, cloudSync: cloudSync, requiresSandbox: StudyBible.isPublicEdition)
    }

    /// Built with the CLOUD_SYNC flag, which project.yml gives both app targets along with the
    /// iCloud entitlements. `WOL_LOCAL_ONLY=1` turns it off for a run. A debug copy on a scratch
    /// store (`WOL_STORE_DIR`) never syncs, or its test data would reach the real study in iCloud;
    /// `WOL_SYNC=1` lets one sync on purpose.
    static var syncEnabled: Bool { startup.syncEnabled }

    /// Debug steps that write made-up records (the WOL_DEMO seeds) run only when this is true.
    static var isScratch: Bool { startup.isScratch }

    /// `~/Library/Application Support/Words of Life/Native` on the Mac (next to the web app's store,
    /// never inside it); the app's own Application Support on iPhone and iPad. `WOL_STORE_DIR`
    /// points a debug copy at a scratch folder.
    static var folder: URL { startup.folder }

    /// Opens the study. `syncProblem` is shown in the sidebar; `storeProblem` (the store wouldn't
    /// open and a new one was started) as an alert.
    static func makeContainer(folder: URL = Store.folder) -> (ModelContainer, syncProblem: String?, storeProblem: String?) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let url = folder.appending(path: "Study.store")
        let schema = Schema(StudySchema.models)
        copyBeforeSchemaChange(url, schema: schema)
        n2Backup = copyBeforeWritingPieces(url)
        n3Backup = copyBeforeLeaves(url)
        n4Backup = copyBeforeLeaves(url, markerName: "Study.n4-backup", prefix: "before-n4-sermon-")
        if syncEnabled {
            do {
                let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: url, cloudKitDatabase: .private(containerID)))
                recordSchema(url, schema: schema)
                return (container, nil, nil)
            } catch {
                log.error("iCloud store failed to open: \(String(describing: error), privacy: .public)")
            }
        }
        let local = { try ModelContainer(for: schema, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none)) }
        do {
            let container = try local()
            recordSchema(url, schema: schema)
            return (container, syncEnabled ? "Couldn't start iCloud sync; working on this device only" : nil, nil)
        } catch {
            log.error("Study store failed to open: \(String(describing: error), privacy: .public)")
            // Never quit over this (a crash at every launch): keep the store that wouldn't open,
            // unchanged, start a new one, and say where the old one and the backups are.
            let kept = setAside(url)
            let whereKept = "It was kept unchanged as \(kept ?? url.lastPathComponent) in \(folder.path). Daily copies are in its Backups folder; Import study… in the sidebar brings one back."
            if let container = try? local() {
                recordSchema(url, schema: schema)
                return (container, nil, "Your study couldn't be opened (\(error.localizedDescription)), so a new one was started. " + whereKept)
            }
            // Not even a new store (a full disk, say): open in memory so the reason can be read.
            let memory = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            return (memory, nil, "Your study couldn't be opened (\(error.localizedDescription)). Nothing written now will be kept. " + whereKept)
        }
    }

    /// The store's three files (SQLite keeps recent changes in -wal until it checkpoints).
    static func files(_ url: URL) -> [URL] {
        ["", "-wal", "-shm"].map { url.deletingLastPathComponent().appending(path: url.lastPathComponent + $0) }
    }

    /// A short description of every model and attribute; when it changes, SwiftData migrates the
    /// store as it opens.
    static func fingerprint(_ schema: Schema) -> String {
        schema.entities.sorted { $0.name < $1.name }.map { entity in
            entity.name + "(" + entity.attributes.map { "\($0.name):\(String(describing: $0.valueType))" }.sorted().joined(separator: ",") + ")"
        }.joined(separator: ";")
    }

    static func schemaFile(_ url: URL) -> URL { url.deletingLastPathComponent().appending(path: "Study.schema") }

    static func recordSchema(_ url: URL, schema: Schema) {
        try? fingerprint(schema).write(to: schemaFile(url), atomically: true, encoding: .utf8)
    }

    /// Before a build with changed models opens the store (and migrates it), a copy of it as it
    /// was goes to Backups/before-schema-<time> (the web app's before-*-upgrade copies). The
    /// newest five are kept.
    static func copyBeforeSchemaChange(_ url: URL, schema: Schema, now: Date = .now) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              (try? String(contentsOf: schemaFile(url), encoding: .utf8)) != fingerprint(schema) else { return }
        LaunchPhases.fact(.schemaChanged)
        let backups = url.deletingLastPathComponent().appending(path: "Backups", directoryHint: .isDirectory)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        let target = backups.appending(path: "before-schema-\(stamp.string(from: now))", directoryHint: .isDirectory)
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        // External-storage attributes (drawings and source chapters) live beside SQLite, in a
        // hidden folder. A database copy without it cannot recover those records.
        let support = url.deletingLastPathComponent().appending(path: ".Study_SUPPORT", directoryHint: .isDirectory)
        for file in files(url) + [support] where fm.fileExists(atPath: file.path) {
            try? fm.copyItem(at: file, to: target.appending(path: file.lastPathComponent))
        }
        let older = ((try? fm.contentsOfDirectory(atPath: backups.path)) ?? []).filter { $0.hasPrefix("before-schema-") }.sorted(by: >)
        for name in older.dropFirst(5) { try? fm.removeItem(at: backups.appending(path: name)) }
    }

    /// Lane N2's copy: whether the background move of writing into pieces may run (a copy of the
    /// study from before it is kept, or there was no study to copy). Set as the store opens.
    static var n2Backup = false
    static var n3Backup = false
    static var n4Backup = false

    /// A separate checked, permanent backup. Every copied file (WAL/SHM and external assets too)
    /// is verified before the marker is written; failure leaves migration disabled.
    static func copyBeforeLeaves(_ url: URL, now: Date = .now, markerName: String = "Study.n3-backup", prefix: String = "before-n3-leaves-") -> Bool {
        let fm = FileManager.default, folder = url.deletingLastPathComponent()
        let marker = folder.appending(path: markerName)
        if fm.fileExists(atPath: marker.path) { return true }
        guard fm.fileExists(atPath: url.path) else { return (try? "new study".write(to: marker, atomically: true, encoding: .utf8)) != nil }
        let target = folder.appending(path: "Backups/\(prefix)\(Int(now.timeIntervalSince1970 * 1000))-\(UUID().uuidString)", directoryHint: .isDirectory)
        var ownsTarget = false, completed = false
        defer { if ownsTarget && !completed { try? fm.removeItem(at: target) } }
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            ownsTarget = true
            let support = folder.appending(path: ".Study_SUPPORT", directoryHint: .isDirectory)
            let sources = files(url) + [support, schemaFile(url)]
            for source in sources where fm.fileExists(atPath: source.path) { try fm.copyItem(at: source, to: target.appending(path: source.lastPathComponent)) }
            func entries(_ root: URL) throws -> [String: Int] {
                var result: [String: Int] = [:]
                for source in sources where fm.fileExists(atPath: source.path) {
                    let copy = root.appending(path: source.lastPathComponent)
                    let urls = [copy] + ((fm.enumerator(at: copy, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])?.allObjects as? [URL]) ?? [])
                    for file in urls {
                        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                        if values.isRegularFile == true { result[String(file.path.dropFirst(root.path.count))] = values.fileSize ?? -1 }
                    }
                }
                return result
            }
            guard try entries(folder) == entries(target) else { return false }
            try target.lastPathComponent.write(to: marker, atomically: true, encoding: .utf8)
            completed = true
            return true
        } catch { return false }
    }

    static func n2Marker(_ url: URL) -> URL { url.deletingLastPathComponent().appending(path: "Study.n2-backup") }

    /// Before the first build with writing pieces opens a study, a whole copy of it (the three files
    /// and the drawings' folder) goes to Backups/before-n2-pieces-<time>, never pruned, and only once
    /// that copy is checked is the `Study.n2-backup` marker written. Returns whether the marker is
    /// there; with no marker, nothing moves in the background (the sidebar's sync line says so).
    static func copyBeforeWritingPieces(_ url: URL, now: Date = .now) -> Bool {
        let fm = FileManager.default
        let marker = n2Marker(url)
        if fm.fileExists(atPath: marker.path) { return true }
        guard fm.fileExists(atPath: url.path) else {
            // A new study: nothing to copy.
            return (try? "new study".write(to: marker, atomically: true, encoding: .utf8)) != nil
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        let target = url.deletingLastPathComponent().appending(path: "Backups", directoryHint: .isDirectory)
            .appending(path: "before-n2-pieces-\(stamp.string(from: now))", directoryHint: .isDirectory)
        guard (try? fm.createDirectory(at: target, withIntermediateDirectories: true)) != nil else { return false }
        // A copy that fails part way is taken away again, so failed launches don't pile up copies.
        func failed() -> Bool { try? fm.removeItem(at: target); return false }
        let support = url.deletingLastPathComponent().appending(path: ".Study_SUPPORT", directoryHint: .isDirectory)
        let sources = (files(url) + [support]).filter { fm.fileExists(atPath: $0.path) }
        for file in sources {
            guard (try? fm.copyItem(at: file, to: target.appending(path: file.lastPathComponent))) != nil else { return failed() }
        }
        // Checked file by file: every file's size, and the drawings' folder file for file.
        func sizes(_ root: URL) -> [String: Int] {
            var found: [String: Int] = [:]
            let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
            while let u = walk?.nextObject() as? URL {
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                found[String(u.path.dropFirst(root.path.count))] = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            }
            return found
        }
        for file in sources {
            let copy = target.appending(path: file.lastPathComponent)
            let same = file == support ? sizes(file) == sizes(copy)
                : (try? fm.attributesOfItem(atPath: file.path)[.size] as? Int) == (try? fm.attributesOfItem(atPath: copy.path)[.size] as? Int)
            guard same else { return failed() }
        }
        return (try? target.lastPathComponent.write(to: marker, atomically: true, encoding: .utf8)) != nil || failed()
    }

    /// Moves a store that wouldn't open out of the way, all three files, and returns its new name.
    static func setAside(_ url: URL, now: Date = .now) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        let name = "Study-unopened-\(stamp.string(from: now)).store"
        for (file, suffix) in zip(files(url), ["", "-wal", "-shm"]) where fm.fileExists(atPath: file.path) {
            try? fm.moveItem(at: file, to: url.deletingLastPathComponent().appending(path: name + suffix))
        }
        return name
    }

    static func openLibrary() -> Library {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? Library(path: folder.appending(path: "Library.sqlite").path)) ?? (try! Library.inMemory())
    }
}
