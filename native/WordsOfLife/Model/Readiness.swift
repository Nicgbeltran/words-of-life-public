import Foundation
import SwiftData

// "Is this iPad ready for Sunday?" (the newcomer walkthrough's ideas 50 and 1): what this device
// has, from what it can actually see, before the internet is gone. Scripture (the library built
// from the study's chapter records), the study's sync (SyncLedger), the reference library
// (ReferenceSync's files on this device, and versions waiting for a reopen), search by meaning,
// unfinished work from another device, and drawings still arriving. Each line says what's true
// now and, when something's missing, what to do. The first-run reader (ScriptureState) is the same
// facts for one question: why is there no Scripture yet?

/// The reference files on this device (ReferenceSync.files in ReferenceData.folder): here, a new
/// version expanded and waiting for the next launch, or not here.
struct LibraryFiles: Equatable {
    var here: [String] = []
    var staged: [String] = []
    var missing: [String] = []

    /// Files whose absence only means less to look at, never "not ready": the cover images (without them
    /// the Library draws its labels; lane library-covers), and the FASTER stages' behaviours (without them a
    /// journal day's stages have no dropdowns; lane journal).
    static let optional: Set<String> = [CoverImages.fileName, FasterScale.fileName]

    static func scan(_ folder: URL, names: [String] = ReferenceSync.files) -> LibraryFiles {
        let fm = FileManager.default
        let incoming = folder.appending(path: ReferenceSync.incomingName, directoryHint: .isDirectory)
        var files = LibraryFiles()
        for name in names where !optional.contains(name) {
            if fm.fileExists(atPath: incoming.appending(path: name + ".sha256").path) { files.staged.append(name) }
            if fm.fileExists(atPath: folder.appending(path: name).path) { files.here.append(name) } else if !files.staged.contains(name) { files.missing.append(name) }
        }
        return files
    }

    /// What each file holds, in words.
    static func label(_ name: String) -> String {
        switch name {
        case "nasb95-notes.sqlite3": "NASB’s notes"
        case "people.sqlite3": "people and places"
        case "crossrefs.sqlite3": "cross-references"
        case "wordstudy.sqlite3": "word study"
        case "linguistics.sqlite3": "clauses and referents"
        case "sermons.sqlite3": "Spurgeon’s sermons"
        case "sermonindex.sqlite3": "SermonIndex’s sermons"
        case "vault.sqlite3": "your Obsidian study notes"
        case "meaning.sqlite3": "search by meaning"
        case "books.sqlite3": "classic books"
        case Subjects.fileName: "what the books are about"
        case "library.sqlite3": "commentaries and translations"
        case EmbeddingModel.fileName: "the search-by-meaning model"
        case CoverImages.fileName: "cover images"
        default: name
        }
    }

    /// What a file is for, by study job (lane daily-plain, W1-22): the lines Ready for Sunday breaks the
    /// library into when something is missing or waiting. Search by meaning has its own line.
    static func job(_ name: String) -> String {
        switch name {
        case "crossrefs.sqlite3": "Cross references"
        case "wordstudy.sqlite3", "linguistics.sqlite3", NasbWords.fileName, Renderings.fileName, Differences.fileName, "variants.sqlite3": "Word study"
        case "library.sqlite3", "nasb95-notes.sqlite3": "Commentaries and translations"
        case "people.sqlite3", "atlas.sqlite3": "People and places"
        case "books.sqlite3", "sermons.sqlite3", "sermonindex.sqlite3", Subjects.fileName: "Books and sermons"
        case "vault.sqlite3": "Your Obsidian study notes"
        case "meaning.sqlite3", EmbeddingModel.fileName: "Search by meaning"
        case CoverImages.fileName: "Cover images"
        default: name.hasPrefix("facsimile") ? "Scanned books" : label(name)
        }
    }

    static func list(_ names: [String]) -> String {
        let words = names.map(label)
        guard words.count > 1 else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " and " + words.last!
    }
}

/// Why there's no Scripture in the reader yet, and what to do (idea 1), from what this device sees.
enum ScriptureState: Equatable {
    /// Mac: the Obsidian vault's NASB95 is there to read in.
    case importVault
    /// Mac: no vault where it's expected; a folder can be chosen.
    case chooseFolder
    /// Chapters are coming in: `have` of `of` so far.
    case arriving(have: Int, of: Int)
    /// Sync is on and hasn't been heard from yet.
    case connecting
    /// iCloud answered and has no Scripture yet: the Mac hasn't sent it (`since`: last heard).
    case waitingForMac(since: Date?)
    case notSignedIn
    case syncFailed(String)
    /// This copy doesn't sync (`reason`: it couldn't start); a folder is the way in.
    case syncOff(String?)

    static let chapters = 1189

    static func of(isMac: Bool, vaultExists: Bool, syncEnabled: Bool, syncProblem: String?, ledger: SyncLedger, records: Int) -> ScriptureState {
        if isMac { return vaultExists ? .importVault : .chooseFolder }
        guard syncEnabled, syncProblem == nil else { return .syncOff(syncProblem) }
        if records > 0 || ledger.receiving { return .arriving(have: records, of: chapters) }
        if ledger.account == .noAccount || ledger.failure?.words == "not signed in to iCloud" { return .notSignedIn }
        if let failure = ledger.failure { return .syncFailed(failure.words) }
        if let received = ledger.receivedAt { return .waitingForMac(since: received) }
        return .connecting
    }

    var title: String {
        switch self {
        case .importVault, .chooseFolder: "Bring in Scripture"
        case .arriving: "Scripture is arriving from iCloud"
        case .connecting: "Connecting to iCloud"
        case .waitingForMac: "Waiting for your Mac"
        case .notSignedIn: "Sign in to iCloud"
        case .syncFailed: "iCloud isn’t syncing"
        case .syncOff: "Bring in Scripture"
        }
    }

    /// What's happening and what to do, for this device.
    func detail(device: String) -> String {
        switch self {
        case .importVault: "Words of Life reads the \(StudyBible.id) chapter files in your Obsidian vault, without changing them. It then sends them through iCloud to your iPad and iPhone."
        case .chooseFolder: "Your Obsidian vault’s \(StudyBible.id) folder isn’t where Words of Life looks for it. Choose the folder with the chapter files."
        case .arriving(let have, let of):
            have == 0 ? "The first chapters are on their way. Keep Words of Life open, with the internet on, until they’re here; after that the Bible reads without the internet."
                : "\(have.formatted()) of \(of.formatted()) chapters are here. Keep Words of Life open, with the internet on, until all have come; after that the Bible reads without the internet."
        case .connecting: "Words of Life is asking iCloud for your study and the Scripture your Mac sends. This takes a moment the first time; keep the app open with the internet on."
        case .waitingForMac(let since):
            "iCloud answered\(since.map { " (\(ReadingAcross.when($0)))" } ?? ""), but there’s no Scripture in it yet: your Mac sends the \(StudyBible.id) once it has read it in. Open Words of Life on your Mac (with the internet on), then keep it open here."
        case .notSignedIn: "This \(device) isn’t signed in to iCloud, so Scripture and your study can’t come from your Mac. Sign in under Settings › your name, or bring Scripture in from a folder below."
        case .syncFailed(let why): "Sync stopped with: \(why). It’s tried again by itself. Meanwhile Scripture can come from a folder below."
        case .syncOff(let why):
            (why.map { "iCloud sync couldn’t start (\($0)), so Scripture can’t come from your Mac. " } ?? "This copy doesn’t sync, so Scripture comes from a folder. ")
                + "Copy the \(StudyBible.id) folder into Words of Life’s Documents/Import (Finder › your \(device) › Files), or choose it here."
        }
    }

    var symbol: String {
        switch self {
        case .importVault, .chooseFolder, .syncOff: "book.closed"
        case .arriving: "icloud.and.arrow.down"
        case .connecting, .waitingForMac: "icloud"
        case .notSignedIn, .syncFailed: "exclamationmark.icloud"
        }
    }

    /// Bringing it in from a folder is the main way (not a fallback below the sync's words).
    var folderFirst: Bool {
        switch self {
        case .importVault, .chooseFolder, .syncOff: true
        default: false
        }
    }
}

/// The readiness page's lines.
struct Readiness {
    enum State: Equatable { case ready, waiting, problem, off }

    /// A line's one next step, an existing action (lane daily-plain): only Bible audio's sheet so far.
    enum Action: Equatable { case audio }

    struct Item: Identifiable, Equatable {
        var id: String
        var title: String
        var detail: String
        var state: State
        var action: Action? = nil
    }

    struct Facts {
        var device: String
        var isMac: Bool
        var books: Int
        var chapters: Int
        var records: Int
        var syncEnabled: Bool
        var syncProblem: String?
        var ledger: SyncLedger
        var files: LibraryFiles
        var libraryStatus: String
        var libraryTrouble: Bool
        var meaning: Bool
        var offers: [String]
        var missingDrawings: Int
        var prayer: PrayerAvailability? = nil
        /// Bible audio on this iPad or iPhone (nil: not looked at here, as in the sidebar's row).
        var audio: AudioHere? = nil
        var backups = BackupFacts()
    }

    /// The recording's chapters kept on this device (AudioBooksSheet's list), worked out off the body.
    struct AudioHere: Equatable {
        var chapters: Int
        var books: Int
        /// The voice that reads aloud is in this build (lane read-aloud): Bible audio needs no internet.
        var readAloud = false
    }

    /// The daily backup as this copy knows it (LifecycleBackups): never more than it checked.
    struct BackupFacts: Equatable {
        var keeps = true
        var checked = false
        var running = false
        var last: Date?
        var problem: String?
    }

    /// The backup's words, for Ready for Sunday's line and the Prayer strip's Save and sync details
    /// (one wording in both places, lane daily-plain W1-53). "Today" only when today's copy is there.
    static func backup(_ b: BackupFacts, device: String, syncOn: Bool, now: Date = .now, calendar: Calendar = .current) -> Item {
        let kept = "The 30 newest daily copies, and one a month for the 12 months before, stay on this \(device)."
        let syncWords = syncOn ? " iCloud syncs your study between your devices; a backup is a copy kept here." : " This copy doesn’t sync, so these copies are the only ones."
        guard b.keeps else {
            return Item(id: "backups", title: "This copy keeps no daily backups", detail: "A test or stray copy of Words of Life backs nothing up; the installed app does.", state: .off)
        }
        if let problem = b.problem {
            return Item(id: "backups", title: "Today’s backup couldn’t be written", detail: problem + (b.last.map { " The last one was \(SyncLedger.time($0))." } ?? ""), state: .problem)
        }
        guard let last = b.last else {
            return b.checked && !b.running
                ? Item(id: "backups", title: "No daily backup on this \(device) yet", detail: "One is written each day while Words of Life is open, once there's a study to copy." + syncWords, state: .off)
                : Item(id: "backups", title: "Checking the daily backup…", detail: kept + syncWords, state: .off)  // not "on its way" in the sidebar
        }
        let today = calendar.isDate(last, inSameDayAs: now)
        return Item(id: "backups", title: today ? "Daily backup on this \(device): today" : "Daily backup on this \(device): \(SyncLedger.time(last))",
                    detail: kept + syncWords, state: today ? .ready : .waiting)
    }

    static func items(_ f: Facts, now: Date = .now) -> [Item] {
        var items: [Item] = []
        // Scripture
        if f.chapters >= ScriptureState.chapters {
            items.append(Item(id: "scripture", title: "\(StudyBible.id) is on this \(f.device)",
                              detail: "All \(f.books) books (\(f.chapters.formatted()) chapters) are here, and read without the internet.", state: .ready))
        } else if StudyBible.isPublicEdition {
            items.append(Item(id: "scripture", title: f.chapters > 0 ? "\(f.chapters.formatted()) of \(ScriptureState.chapters.formatted()) chapters here" : "No Scripture yet",
                              detail: "The \(StudyBible.name) comes inside Words of Life and is read in when it opens: open it again to finish.",
                              state: .problem))
        } else if f.chapters > 0 {
            items.append(Item(id: "scripture", title: "\(f.chapters.formatted()) of \(ScriptureState.chapters.formatted()) chapters here",
                              detail: f.isMac ? "Some of the \(StudyBible.id) is missing: Import Scripture from Obsidian reads it in again."
                                  : "The rest are on their way from iCloud. Keep Words of Life open with the internet on until they’ve come.",
                              state: .waiting))
        } else {
            let state = ScriptureState.of(isMac: f.isMac, vaultExists: false, syncEnabled: f.syncEnabled, syncProblem: f.syncProblem,
                                          ledger: f.ledger, records: f.records)
            var trouble = f.isMac || state == .notSignedIn
            if case .syncFailed = state { trouble = true }
            if case .syncOff = state { trouble = true }
            items.append(Item(id: "scripture", title: f.isMac ? "No Scripture yet" : state.title, detail: f.isMac
                                ? "Import Scripture from Obsidian (File menu, or the reader) reads the \(StudyBible.id) in." : state.detail(device: f.device),
                              state: trouble ? .problem : .waiting))
        }
        if let prayer = f.prayer { items.append(prayer.item) }
        // The study's sync
        let line = f.ledger.headline(enabled: f.syncEnabled, problem: f.syncProblem, device: f.device, now: now)
        var syncState = State.ready
        switch line.tone {
        case .good, .quiet: syncState = .ready
        case .waiting: syncState = .waiting
        case .bad: syncState = .problem
        }
        if !f.syncEnabled { syncState = .off }
        items.append(Item(id: "sync", title: "Your study: " + line.words,
                          detail: f.ledger.details(enabled: f.syncEnabled, device: f.device, now: now).joined(separator: " "), state: syncState))
        // The reference library
        let total = f.files.here.count + f.files.staged.filter { !f.files.here.contains($0) }.count + f.files.missing.count
        if StudyBible.isPublicEdition {
            items.append(f.files.missing.isEmpty
                ? Item(id: "library", title: "The library is on this \(f.device)",
                       detail: "Commentaries, translations, word study, people and places and the rest: all \(total) files here, read without the internet.",
                       state: .ready)
                : Item(id: "library", title: "The library: \(f.files.here.count) of \(total) files here",
                       detail: "Not here: \(LibraryFiles.list(f.files.missing)). They come inside Words of Life: open it again to put them back.",
                       state: .problem))
        } else if f.isMac {
            items.append(Item(id: "library", title: "The library: \(f.files.here.count) of \(total) files on this Mac",
                              detail: (f.files.missing.isEmpty ? "" : "Not built here: \(LibraryFiles.list(f.files.missing)). ")
                                  + (f.libraryStatus.isEmpty ? "The Mac sends the library to iCloud Drive for your iPad and iPhone." : f.libraryStatus + "."),
                              state: f.libraryTrouble ? .problem : f.files.missing.isEmpty ? .ready : .waiting))
        } else if f.libraryTrouble {
            items.append(Item(id: "library", title: "The library: something couldn’t come in", detail: f.libraryStatus, state: .problem))
        } else if f.files.staged.isEmpty && f.files.missing.isEmpty {
            items.append(Item(id: "library", title: "The library is on this \(f.device)",
                              detail: "Commentaries, translations, word study, people and places and the rest: all \(total) files here, read without the internet.",
                              state: .ready))
        } else {
            // Something is missing or waiting: a line per study job (W1-22), what it can do offline now.
            let names = (f.files.here + f.files.staged + f.files.missing).filter { LibraryFiles.job($0) != "Search by meaning" }
            var jobs: [String] = []
            for name in names where !jobs.contains(LibraryFiles.job(name)) { jobs.append(LibraryFiles.job(name)) }
            for job in jobs {
                let files = names.filter { LibraryFiles.job($0) == job }
                let staged = files.filter { f.files.staged.contains($0) }
                let missing = files.filter { f.files.missing.contains($0) }
                let item: Item
                if !staged.isEmpty {
                    item = Item(id: "library-" + job, title: job + ": a new version is ready",
                                detail: "Close Words of Life and open it again to use it.", state: .waiting)
                } else if !missing.isEmpty {
                    item = Item(id: "library-" + job, title: job + ": on its way",
                                detail: "Still to come from your Mac through iCloud Drive; it works offline once it’s here."
                                    + (f.libraryStatus.isEmpty ? "" : " (\(f.libraryStatus).)"), state: .waiting)
                } else {
                    item = Item(id: "library-" + job, title: job + ": here", detail: "Reads without the internet.", state: .ready)
                }
                items.append(item)
            }
        }
        // Search by meaning (the public edition has none to wait for)
        if !f.isMac && !StudyBible.isPublicEdition {
            items.append(Item(id: "meaning", title: f.meaning ? "Search by meaning works here" : "Search by meaning isn’t here yet",
                              detail: f.meaning ? "It came from your Mac with the library: the meaning vectors and your Mac’s model to search them, on this \(f.device)."
                                  : "It comes from your Mac with the library, through iCloud Drive: the meaning vectors and your Mac’s model to search them.",
                              state: f.meaning ? .ready : .waiting))
        }
        // Bible audio (W1-22): the recording's chapters fetched to this device; nothing is "on its way".
        if let audio = f.audio, audio.readAloud {
            // Read aloud by the voice on the device (lane read-aloud): the WEB recording is only the WEB's.
            items.append(Item(id: "audio", title: "Bible audio: read aloud on this \(f.device), no internet needed",
                              detail: "Listen reads the Bible on the page, or a book, with the voice on this \(f.device). "
                                + (audio.chapters > 0 ? "The World English Bible recording has \(audio.chapters.formatted()) chapters kept here; the rest plays while online."
                                                      : "The World English Bible recording, offered while the page shows the WEB, plays while online."),
                              state: .ready, action: .audio))
        } else if let audio = f.audio {
            items.append(audio.chapters > 0
                ? Item(id: "audio", title: "Bible audio: \(audio.chapters.formatted()) chapters on this \(f.device)",
                       detail: "\(audio.books == 1 ? "1 book" : "\(audio.books) books") play without the internet; the rest plays while online. Audio on this device… lists them.",
                       state: .ready, action: .audio)
                : Item(id: "audio", title: "Bible audio plays while online",
                       detail: "No chapters are kept on this \(f.device). Fetch a book from the player, or see Audio on this device….",
                       state: .off, action: .audio))
        }
        // Unfinished work
        items.append(f.offers.isEmpty
            ? Item(id: "work", title: "Nothing unfinished from another device", detail: "Notes being written elsewhere and not yet saved would be here to continue.", state: .ready)
            : Item(id: "work", title: f.offers.count == 1 ? "1 unfinished note to continue" : "\(f.offers.count) unfinished notes to continue",
                   detail: f.offers.joined(separator: "; "), state: .waiting))
        // Backups (W1-53)
        items.append(backup(f.backups, device: f.device, syncOn: f.syncEnabled, now: now))
        // Handwritten pages
        if f.missingDrawings > 0 {
            items.append(Item(id: "drawings", title: f.missingDrawings == 1 ? "1 handwritten page still arriving" : "\(f.missingDrawings) handwritten pages still arriving",
                              detail: f.syncEnabled ? "Their notes are here; the handwriting comes separately from iCloud, sent by the device that wrote it when it next syncs."
                                  : "Their notes are here but this copy doesn’t sync, so the handwriting isn’t.",
                              state: f.syncEnabled ? .waiting : .problem))
        } else {
            items.append(Item(id: "drawings", title: "Every handwritten page in your notes is here", detail: "Handwriting reads without the internet.", state: .ready))
        }
        return items
    }

    /// One word for the sidebar: ready, or how many things wait.
    static func summary(_ items: [Item]) -> (words: String, state: State) {
        if items.contains(where: { $0.state == .problem }) { return ("Something needs you", .problem) }
        let waiting = items.filter { $0.state == .waiting }.count
        return waiting == 0 ? ("Ready", .ready) : (waiting == 1 ? "1 thing on its way" : "\(waiting) things on their way", .waiting)
    }
}

extension AppModel {
    /// Chapter records in the study (what sync has brought, or this device imported), which the
    /// library is built from.
    var scriptureRecords: Int {
        _ = revision
        return (try? context.fetchCount(FetchDescriptor<SourceChapter>())) ?? 0
    }

    /// Drawings the notes name that aren't here, counted once per change to the study (the sidebar's
    /// row asks at every redraw, and it reads every revision).
    var missingDrawingCount: Int {
        if let cached = continuity.missingDrawings, cached.revision == revision { return cached.count }
        let count = actions.missingDrawings().count
        continuity.missingDrawings = (revision, count)
        return count
    }

    /// The sidebar's row: the last count known, read again a moment after a change, so the press that
    /// made the change doesn't wait for it (every note, revision and drawing, lane speed-audit-12).
    /// The readiness page itself reads `missingDrawingCount`.
    var missingDrawingCountKept: Int {
        _ = missingDrawingsEpoch
        guard let cached = continuity.missingDrawings else { readMissingDrawingsSoon(); return 0 }
        if cached.revision != revision { readMissingDrawingsSoon() }
        return cached.count
    }

    private func readMissingDrawingsSoon() {
        guard !missingDrawingsReadComing else { return }
        missingDrawingsReadComing = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: AppModel.missingDrawingsPause)
            guard let self else { return }
            self.missingDrawingsReadComing = false
            let before = self.continuity.missingDrawings?.count
            let count = self.missingDrawingCount
            if before != count { self.missingDrawingsEpoch &+= 1 }
        }
    }

    /// What the readiness page reads, now. `keptMissing`: the sidebar's row, which waits for no count.
    func readinessFacts(keptMissing: Bool = false) -> Readiness.Facts {
        _ = revision
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        let status = ReferenceSyncStatus.shared
        // On the Mac the search-by-meaning model is Ollama's own file, sent from there, not one in
        // the reference folder.
        var names = isMac ? ReferenceSync.files.filter { $0 != EmbeddingModel.fileName } : ReferenceSync.files
        // The public edition reads its own library: the one inside the app, or a newer download.
        if StudyBible.isPublicEdition { names = PublicEdition.libraryNames }
        return Readiness.Facts(device: Device.kind, isMac: isMac, books: books.count, chapters: books.reduce(0) { $0 + $1.chapters },
                               records: scriptureRecords, syncEnabled: Store.syncShown, syncProblem: syncProblem, ledger: pulse.ledger,
                               files: LibraryFiles.scan(ReferenceData.folder, names: names), libraryStatus: status.state, libraryTrouble: status.trouble,
                               meaning: Meaning.available,
                               offers: workOffers().map { "\($0.reference) (\($0.kindWords)) started \(Self.whose($0))" },
                               missingDrawings: keptMissing ? missingDrawingCountKept : missingDrawingCount, prayer: prayerOfflineAvailability(),
                               backups: backupFacts)
    }

    /// The daily backup as this copy knows it, from the kept status only (no file scan): the Prayer
    /// strip reads it on its own, without the rest of the readiness facts.
    var backupFacts: Readiness.BackupFacts {
        .init(keeps: keepsArchive, checked: pulse.backupStatus.checked, running: pulse.backupStatus.running,
              last: pulse.backupStatus.lastSuccessful, problem: pulse.backupStatus.problem)
    }
}
