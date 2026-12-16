import Foundation

/// The public edition's own steps (lane public-edition, docs/lanes/public-edition.md): the app as
/// other people get it through TestFlight, with the Berean Standard Bible as its study Bible
/// (StudyBible) and only freely licensed reference files, both inside the app. The author's build
/// carries neither folder, so everything here finds nothing and does nothing there.
enum PublicEdition {
    /// The app's folder under Application Support. The public edition has its own name, so even a
    /// copy run outside the sandbox (an unsigned debug build) never opens the author's study or puts
    /// its library over his reference files.
    #if PUBLIC_EDITION
    static let supportFolder = "Words of Life (Public)"
    #else
    static let supportFolder = "Words of Life"
    #endif

    /// The bundled study Bible's chapter files, in the vault's format (scripts/bsb_chapters.py).
    static var bibleFolder: URL? { Bundle.main.url(forResource: "public-bible", withExtension: nil) }
    /// The bundled free library (scripts/public_library.py).
    static var libraryFolder: URL? { Bundle.main.url(forResource: "public-library", withExtension: nil) }

    /// An app group's shared folder: the author's share inboxes, widgets and the task tracker. The public
    /// edition has none, and an unsandboxed Mac copy would be handed his folders without asking.
    static func groupContainer(_ identifier: String) -> URL? {
        if StudyBible.isPublicEdition { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// The files of the library this launch reads, as `seedLibrary` put it in place: the bundled
    /// one, or a newer one downloaded earlier (LibraryPacks). The names, not the folder: a second
    /// download in the same session removes the folder this launch seeded from. Nil before
    /// seeding, and always in the author's build.
    private(set) static var seededNames: [String]?

    /// The reference files the public edition reads this launch (what Ready for Sunday checks
    /// there): the seeded library's, so a downloaded library that adds a file is counted, and a
    /// build with nothing inside it doesn't say "all 0 files here" over a downloaded one.
    static var libraryNames: [String] { seededNames ?? libraryNames(in: libraryFolder) }

    static func libraryNames(in folder: URL?) -> [String] {
        guard let folder else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".sqlite3") }.sorted()
    }

    /// What a folder's contents were made from, kept in that folder (never in UserDefaults, which a
    /// debug copy shares: native/AGENTS.md).
    private static let libraryStamp = ".public-library"
    private static let bibleStamp = "public-bible.txt"

    /// Puts the bundled reference files in the reference folder, before anything opens them: when
    /// one is missing, or after an update brought a different library. A copy on the same volume
    /// is a clone, so it takes no room and no time; the copies stay out of device backups, since
    /// the app brings them back itself.
    static func seedLibrary(into folder: URL, from bundled: URL? = libraryFolder) {
        guard let bundled else { return }
        let fm = FileManager.default
        let names = libraryNames(in: bundled)
        guard !names.isEmpty else { return }
        seededNames = names
        let stamp = version(of: bundled, names: names)
        let stampFile = folder.appending(path: libraryStamp)
        let current = (try? String(contentsOf: stampFile, encoding: .utf8)) ?? ""
        let complete = names.allSatisfy { fm.fileExists(atPath: folder.appending(path: $0).path) }
        if current == stamp && complete { return }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in names {
                var target = folder.appending(path: name)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: bundled.appending(path: name), to: target)
                // Each copy, not the folder: on the Mac the folder holds the study (Native/).
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? target.setResourceValues(values)
            }
            try stamp.write(to: stampFile, atomically: true, encoding: .utf8)
        } catch {
            Store.log.error("Public library not put in place: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The bundled library's version: the report its builder wrote and each file's size.
    static func version(of bundled: URL, names: [String]) -> String {
        let fm = FileManager.default
        let report = (try? Data(contentsOf: bundled.appending(path: "report.json"))).map(ScriptureParser.sha256) ?? "none"
        let sizes = names.map { name -> String in
            let size = (try? fm.attributesOfItem(atPath: bundled.appending(path: name).path)[.size] as? Int) ?? 0
            return "\(name):\(size)"
        }
        #if PUBLIC_EDITION || LIBRARY_PACKS_TESTS
        // A downloaded library (LibraryPacks) has no report: its own list tells it from any other.
        if let pack = LibraryPacks.stamp(of: bundled) { return ([report, pack] + sizes).joined(separator: "\n") }
        #endif
        return ([report] + sizes).joined(separator: "\n")
    }

    /// The bundled chapters' manifest, or nil in a build without them.
    static func bibleManifest(_ folder: URL? = bibleFolder) -> String? {
        guard let folder else { return nil }
        return (try? String(contentsOf: folder.appending(path: "manifest.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the study's library should read the bundled chapters: never read, or an update
    /// brought different ones. The manifest read is kept beside the store.
    static func bibleNeedsReading(storeFolder: URL, hasBooks: Bool, folder: URL? = bibleFolder) -> Bool {
        guard let manifest = bibleManifest(folder) else { return false }
        if !hasBooks { return true }
        let read = (try? String(contentsOf: storeFolder.appending(path: bibleStamp), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return read != manifest
    }

    static func markBibleRead(storeFolder: URL, folder: URL? = bibleFolder) {
        guard let manifest = bibleManifest(folder) else { return }
        try? manifest.write(to: storeFolder.appending(path: bibleStamp), atomically: true, encoding: .utf8)
    }
}
