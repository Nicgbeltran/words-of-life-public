import Foundation
import SwiftData

/// Add a Book…'s state (lane own-books): the file being read on a worker, then the check before it
/// goes in. Nothing is in the study until Add; the file waits in the app's own folder (Pending) so a
/// read the app's quitting stopped can be tried again.
@Observable
final class OwnBookAdding: Identifiable {
    enum Phase: Equatable {
        case reading(Double)
        case ready
        case failed(String)
    }

    let id = UUID()
    let fileName: String
    let fileSHA: String
    /// The file's copy in the app's own folder until it is added or cancelled.
    let pending: URL
    var phase: Phase = .reading(0)
    var book: OwnBookReader.Book?
    var title = ""
    var author = ""
    /// A work already in the Library with this title and author: the check says so, and Add makes the
    /// book one of that work's editions (Catalog.build).
    var alreadyHere: String?
    /// Runs of pages, when the person asks for them instead of the chapters found.
    var split: OwnBookReader.Split?
    @ObservationIgnored var task: Task<Void, Never>?

    init(fileName: String, fileSHA: String, pending: URL) {
        self.fileName = fileName
        self.fileSHA = fileSHA
        self.pending = pending
    }

    var isReading: Bool { if case .reading = phase { true } else { false } }
}

/// A fraction a worker sets and the main actor reads.
final class OwnBookProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0.0
    var value: Double {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

extension AppModel {
    var ownBooksIndexer: OwnBooksIndexer {
        if let made = ownBooksIndexerStore { return made }
        let made = OwnBooksIndexer(url: OwnBooksIndex.url(store: Store.folder))
        ownBooksIndexerStore = made
        return made
    }

    /// Where files wait while they're read.
    static func ownBooksPending(store: URL = Store.folder) -> URL {
        OwnBooksIndex.folder(store: store).appending(path: "Pending", directoryHint: .isDirectory)
    }

    // MARK: Add a Book…

    /// Add a Book… with a file from the picker or a drop: copied into the app's own folder and its
    /// checksum taken on a worker. A file already in the study (its uid) is never read again: it
    /// comes back from Trash if it was there, and opens.
    func addBook(from url: URL) {
        guard ownBookAdding?.isReading != true else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        let folder = Self.ownBooksPending()
        let name = url.lastPathComponent
        Task { [weak self] in
            let copied: Result<(URL, String), Error> = await LatestSearch.onWorker {
                do {
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    guard size <= OwnBookReader.maxBytes else { throw OwnBookReader.Failure.tooLarge }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appending(path: UUID().uuidString + "-" + name)
                    try FileManager.default.copyItem(at: url, to: target)
                    let data = try Data(contentsOf: target, options: .mappedIfSafe)
                    guard data.count <= OwnBookReader.maxBytes else {
                        try? FileManager.default.removeItem(at: target)
                        throw OwnBookReader.Failure.tooLarge
                    }
                    return .success((target, OwnBookReader.sha256(data)))
                } catch {
                    return .failure(error)
                }
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard let self else { return }
            switch copied {
            case .failure(let error):
                self.report(error)
            case .success(let (pending, sha)):
                self.startReading(pending: pending, fileName: name, sha: sha)
            }
        }
    }

    /// Reads a waiting file, unless its book is in the study already (then it opens, from Trash too).
    func startReading(pending: URL, fileName: String, sha: String) {
        let uid = OwnBooks.uid(fileSHA: sha)
        if !maintenanceActions.ownBookCopies(uid).isEmpty {
            try? maintenanceActions.restoreOwnBook(uid)
            try? FileManager.default.removeItem(at: pending)
            ownBooksStopped.removeAll { $0 == pending }
            refreshOwnBooksIndex { [weak self] in self?.openBook(Reading.BookID(kind: .classic, id: uid)) }
            return
        }
        let adding = OwnBookAdding(fileName: Self.fileName(ofPending: pending, fallback: fileName), fileSHA: sha, pending: pending)
        ownBookAdding = adding
        ownBooksStopped.removeAll { $0 == pending }
        read(adding)
    }

    /// "1F2E…-Calvin.pdf" (a waiting file) → "Calvin.pdf".
    static func fileName(ofPending url: URL, fallback: String) -> String {
        let name = url.lastPathComponent
        guard name.count > 37, name[name.index(name.startIndex, offsetBy: 36)] == "-" else { return fallback }
        return String(name.dropFirst(37))
    }

    /// Reads (or reads again, as runs of pages) the file being added, on a worker.
    func read(_ adding: OwnBookAdding) {
        adding.task?.cancel()
        adding.phase = .reading(0)
        adding.book = nil
        let context = OwnBookReader.Context(books: library.books().map { .init(name: $0.name, chapters: $0.chapters) },
                                            check: VerseCheck(last: library.lastVerses()))
        let pending = adding.pending, name = adding.fileName, split = adding.split
        let progress = OwnBookProgress()
        adding.task = Task { [weak self, weak adding] in
            let worker = Task.detached(priority: .userInitiated) { () -> Result<OwnBookReader.Book, Error> in
                do {
                    let data = try Data(contentsOf: pending, options: .mappedIfSafe)
                    return .success(try OwnBookReader.read(data, fileName: name, context: context, split: split) { progress.value = $0 })
                } catch {
                    return .failure(error)
                }
            }
            // The fraction read, shown five times a second while the worker reads.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let adding, adding.isReading else { break }
                adding.phase = .reading(progress.value)
                if progress.value >= 1 { break }
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let adding, let self else { return }
            switch result {
            case .success(let book):
                adding.book = book
                if adding.title.isEmpty { adding.title = book.title }
                if adding.author.isEmpty { adding.author = book.author }
                adding.alreadyHere = self.workAlreadyHere(title: adding.title, author: adding.author)
                adding.phase = .ready
            case .failure(let error):
                adding.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// A Library work with this title and author that isn't one the person added (from the catalog,
    /// if it's built; nil otherwise).
    func workAlreadyHere(title: String, author: String) -> String? {
        catalogCache?.first {
            $0.kind == .books && !$0.id.hasPrefix("book:own-") && Catalog.same($0.title, title) && Catalog.sameAuthor($0.author, author)
        }?.title
    }

    /// Add: the book and its file go in the study, the index is built again, and the book opens.
    func confirmAddBook() {
        guard let adding = ownBookAdding, let book = adding.book else { return }
        do {
            let file = try Data(contentsOf: adding.pending, options: .mappedIfSafe)
            let uid = try maintenanceActions.addOwnBook(book, title: adding.title, author: adding.author, fileName: adding.fileName,
                                                        file: file, fileSHA: adding.fileSHA)
            try? FileManager.default.removeItem(at: adding.pending)
            ownBooksStopped.removeAll { $0 == adding.pending }
            ownBookAdding = nil
            refreshOwnBooksIndex { [weak self] in self?.openBook(Reading.BookID(kind: .classic, id: uid)) }
        } catch {
            report(error)
        }
    }

    /// Cancel: nothing was added; the waiting file goes.
    func cancelAddBook() {
        guard let adding = ownBookAdding else { return }
        adding.task?.cancel()
        try? FileManager.default.removeItem(at: adding.pending)
        ownBooksStopped.removeAll { $0 == adding.pending }
        ownBookAdding = nil
    }

    /// Try Again on a read the app's quitting stopped.
    func tryAgain(stopped url: URL) {
        let name = url.lastPathComponent
        Task { [weak self] in
            let sha: String? = await LatestSearch.onWorker {
                (try? Data(contentsOf: url, options: .mappedIfSafe)).map(OwnBookReader.sha256)
            }
            guard let self else { return }
            guard let sha else {
                self.ownBooksStopped.removeAll { $0 == url }
                return
            }
            self.startReading(pending: url, fileName: name, sha: sha)
        }
    }

    /// Discard on a stopped read: the waiting file goes.
    func discard(stopped url: URL) {
        try? FileManager.default.removeItem(at: url)
        ownBooksStopped.removeAll { $0 == url }
    }

    // MARK: Changes

    func renameOwnBook(_ uid: String, title: String, author: String) {
        do { try maintenanceActions.renameOwnBook(uid, title: title, author: author) } catch { report(error) }
        refreshOwnBooksIndex()
    }

    func trashOwnBook(_ uid: String) {
        do { try maintenanceActions.trashOwnBook(uid) } catch { report(error) }
        refreshOwnBooksIndex()
    }

    func restoreOwnBook(_ uid: String) {
        do { try maintenanceActions.restoreOwnBook(uid) } catch { report(error) }
        refreshOwnBooksIndex()
    }

    // MARK: The index

    /// Builds this device's index of own books from the study again; the Library's catalog follows.
    func refreshOwnBooksIndex(done: (() -> Void)? = nil) {
        let entries = maintenanceActions.ownBookEntries()
        let stamp = ownBooksStampNow()
        ownBooksStamp = stamp
        ownBooksIndexer.rebuild(entries, stamp: stamp) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.catalogCache = nil
                self.aliasCache = nil
                self.catalogRevision += 1
                done?()
            }
        }
    }

    /// What the index was built from: each record's uid, state and pages.
    func ownBooksStampNow() -> [String] {
        maintenanceActions.allOwnBooks().map { "\($0.uid)|\($0.stateVersion)|\($0.contentSHA)|\($0.deletedAt == nil)" }.sorted()
    }

    /// After a sync import or at launch: built again only when the records changed, or the index is
    /// missing (a new device, a debug copy's first run).
    func refreshOwnBooksIfChanged() {
        let stamp = ownBooksStampNow()
        let missing = !FileManager.default.fileExists(atPath: ownBooksIndexer.url.path)
        // The first check after launch: the index on disk says what it was built from, so an
        // unchanged study isn't indexed again at each launch.
        if ownBooksStamp.isEmpty, !missing, OwnBooksIndex.storedStamp(at: ownBooksIndexer.url) == stamp {
            ownBooksStamp = stamp
            return
        }
        guard stamp != ownBooksStamp || (missing && !stamp.isEmpty) else { return }
        refreshOwnBooksIndex()
    }

    /// At launch, after the first frame: the index if it needs building, and reads the app's quitting stopped.
    func startOwnBooks() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.afterLaunchHold()
            self.refreshOwnBooksIfChanged()
            let folder = Self.ownBooksPending()
            let waiting = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
            // Only files an earlier run left: never the one this run is reading now.
            self.ownBooksStopped = waiting.filter { url in
                guard !url.lastPathComponent.hasPrefix("."), url != self.ownBookAdding?.pending else { return false }
                let made = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return made < self.ownBooksSince
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }
}
