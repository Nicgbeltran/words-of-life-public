import Foundation
import Observation
import SwiftData

/// A piece and a legacy Drawing never share a correction key, including an empty drawing UID.
enum HandwritingTarget: Hashable, Sendable {
    case piece(String)
    case drawing(String)
}

/// The author's own words for a handwritten page, where recognition read it wrong (idea 56). His
/// writing, so it's in the synced study; the recognized text it corrects is derived data, read
/// afresh on each device (`HandwritingIndex`), and isn't.
///
/// Never changed once written, like a note's revisions: a later correction is a new record, the
/// newest for a drawing is the one used, and the earlier ones stay as its history (two devices
/// correcting before a sync both keep theirs; the later one shows). An empty `text` goes back to
/// what recognition reads. A drawing itself never changes (an edit saves a new one), so a
/// correction belongs to the drawing it was made on; the edited page is read afresh.
@Model
final class HandwritingCorrection {
    var uid: String = ""
    var drawingUID: String = ""
    var pieceUID: String? = nil
    /// The words, as he wants them searched ("" to use what's recognized again).
    @Attribute(.allowsCloudEncryption) var text: String = ""
    /// What recognition read when he corrected it, for the history.
    @Attribute(.allowsCloudEncryption) var recognized: String = ""
    var device: String = ""
    var createdAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), drawingUID: String, text: String, recognized: String, device: String,
         createdAt: Date = .now, pieceUID: String? = nil) {
        self.uid = uid
        self.drawingUID = drawingUID
        self.pieceUID = pieceUID
        self.text = text
        self.recognized = recognized
        self.device = device
        self.createdAt = createdAt
    }
}

extension StudyActions {
    /// The longest a correction can be.
    nonisolated static let handwritingLimit = 20_000

    /// Each drawing's newest correction.
    func handwritingCorrections() -> [String: HandwritingCorrection] {
        var newest: [String: HandwritingCorrection] = [:]
        for c in fetch(HandwritingCorrection.self).sorted(by: { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }) where c.pieceUID == nil {
            newest[c.drawingUID] = c
        }
        return newest
    }

    /// A drawing's corrections, newest first.
    func corrections(of drawingUID: String) -> [HandwritingCorrection] {
        fetch(HandwritingCorrection.self, #Predicate { $0.drawingUID == drawingUID && $0.pieceUID == nil }).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
    }

    /// His words for a drawing's handwriting ("" goes back to what's recognized). Nil when they
    /// are those already.
    @discardableResult
    func correctHandwriting(_ drawingUID: String, to value: String, recognized: String) throws -> HandwritingCorrection? {
        try requireHistoryNow()

        guard !fetch(Drawing.self, #Predicate { $0.uid == drawingUID }).isEmpty else {
            throw Problem.message("That drawing isn't here (not synced yet?)")
        }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= Self.handwritingLimit else { throw Problem.message("Up to \(Self.handwritingLimit) characters for a page's words") }
        let current = corrections(of: drawingUID).first
        guard text != (current?.text ?? "") else { return nil }
        let correction = HandwritingCorrection(drawingUID: drawingUID, text: text, recognized: recognized, device: device)
        context.insert(correction)
        log("handwriting-corrected", drawingUID, text.isEmpty ? "back to the recognized words" : String(text.prefix(80)))
        try context.save()
        return correction
    }
}

/// Main-actor coordinator only. The shared worker reads whole visible places, rasterizes,
/// recognizes, attributes lines and writes SQLite. Any window's writing or backgrounding pauses
/// it. A cancelled/failed read is retryable; the legacy drawing reads remain compatibility entries.
@MainActor
@Observable
final class HandwritingIndex {
    static var current: HandwritingIndex?
    struct Entry: Codable, Sendable { var version: Int; var lines: [HandwritingReading.Line] }
    private(set) var version = 0
    private(set) var places: [HandwritingPlace] = []
    private(set) var progress = "Waiting to read handwriting"
    @ObservationIgnored private var read: [String: Entry] = [:]
    @ObservationIgnored private var legacyRoots: [String: String] = [:]
    @ObservationIgnored let worker: PieceHandwritingStore
    @ObservationIgnored let file: URL?
    @ObservationIgnored var delay: Duration = .seconds(8)
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var writers: [ObjectIdentifier: WeakWriter] = [:]
    @ObservationIgnored private var windows: [ObjectIdentifier: WeakModel] = [:]
    @ObservationIgnored private var active = true
    @ObservationIgnored private var again = false
    private final class WeakWriter { weak var owner: AnyObject?; init(_ owner: AnyObject) { self.owner = owner } }
    private final class WeakModel { weak var model: AppModel?; init(_ model: AppModel) { self.model = model } }
    init(folder: URL?) {
        file = folder?.appending(path: "Handwriting/read.json")
        worker = PieceHandwritingStore(folder: folder)
    }
    func lines(_ drawingUID: String) -> [HandwritingReading.Line]? {
        if let root = legacyRoots[drawingUID] {
            let pages = places.filter { $0.source.page == root }
            return pages.isEmpty ? nil : pages.flatMap(\.lines).map(\.reading)
        }
        return read[drawingUID]?.lines
    }
    /// Archive compatibility only. New piece OCR stays in the device index.
    func legacyLines(_ drawingUID: String) -> [HandwritingReading.Line]? { read[drawingUID]?.lines }
    var count: Int { read.count }
    func store(_ drawingUID: String, _ lines: [HandwritingReading.Line]) {
        read[drawingUID] = Entry(version: HandwritingReading.version, lines: lines)
        version += 1
        let worker = worker, entry = read[drawingUID]!
        Task { try? await worker.saveLegacy(drawingUID, entry: entry) }
    }
    func waiting(_ model: AppModel) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for (uid, words) in model.lookup().words.sorted(by: { $0.value.written > $1.value.written }) {
            // A moved note's leaf is read by place; its legacy pages kept beside the leaf still are by drawing.
            let drawings = model.actions.note(uid).map { note in
                model.handwritingHasMoved(note) ? model.actions.legacyNoteDrawings(note, body: words.body) : DrawingFormat.references(in: words.body)
            } ?? DrawingFormat.references(in: words.body)
            for uid in drawings where read[uid]?.version != HandwritingReading.version && seen.insert(uid).inserted { out.append(uid) }
        }
        return out
    }
    var paused: Bool {
        writers = writers.filter { $0.value.owner != nil }
        // The sermon scroll is a writing surface like the drawing box (live capture on the iPad).
        return !active || !writers.isEmpty || windows.values.contains { $0.model?.drawing != nil || $0.model?.sermonScrollInFront == true }
    }
    /// Reading the study's writing now: what would read it all again waits for the end.
    var catchingUp: Bool { task != nil }
    func writing(_ owner: AnyObject, _ on: Bool) {
        if on { writers[ObjectIdentifier(owner)] = WeakWriter(owner); task?.cancel() }
        else { writers.removeValue(forKey: ObjectIdentifier(owner)); resume() }
    }
    func foreground(_ on: Bool) { active = on; if !on { task?.cancel() } else { resume() } }
    private func resume() { if let model = windows.values.compactMap(\.model).first { catchUp(model) } }
    func catchUp(_ model: AppModel) {
        windows[ObjectIdentifier(model)] = WeakModel(model)
        if task != nil { again = true; return }
        guard !paused else { return }
        task = Task { @MainActor [weak self, weak model] in
            guard let self else { return }
            defer {
                self.task = nil
                self.version += 1  // what waited for the end (prepareHandwritingDecorations) goes now
                if !self.paused, self.again || Task.isCancelled { self.again = false; self.resume() }
            }
            do {
                try await Task.sleep(for: self.delay)
                let legacy = (try? await worker.legacy()) ?? [:]
                guard !Task.isCancelled else { return }
                read.merge(legacy) { a, _ in a }; version += 1
                while let model, !paused, !Task.isCancelled {
                    // Not under his hands: the inventory's build holds the main thread about 0.4 s on his
                    // study (lane speed-audit-3), so it waits for a pause in his input. After a launch's first
                    // reading, a long one, two minutes at most: five seconds is a pause between presses, and the
                    // build landed on the next (the sermon box's open, lane speed-audit-13). The first reading
                    // keeps the short wait: search and the page's references have nothing until it's done.
                    let first = places.isEmpty, pause = first ? AppModel.warmIdle : AppModel.inventoryIdle, most = first ? 60.0 : 120.0
                    var waited = 0.0
                    while UserActivity.idle < pause, waited < most, !paused, !Task.isCancelled {
                        try await Task.sleep(for: .milliseconds(500)); waited += 0.5
                    }
                    guard !Task.isCancelled, !paused else { return }
                    guard let inventory = await model.handwritingInventoryPaced(), !Task.isCancelled, !paused else { return }
                    let library = model.library
                    legacyRoots = inventory.legacyRoots
                    let prepare = Task.detached(priority: .utility) { try PieceHandwritingStore.places(inventory, library: library) }
                    let fresh = try await withTaskCancellationHandler { try await prepare.value } onCancel: { prepare.cancel() }
                    guard !Task.isCancelled, !paused else { return }
                    var nextPlaces: [HandwritingPlace] = []
                    var seenPlaceIDs = Set<String>()
                    nextPlaces.reserveCapacity(fresh.count)
                    seenPlaceIDs.reserveCapacity(fresh.count)
                    for place in fresh {
                        try Task.checkCancellation()
                        guard !paused else { return }
                        progress = "Reading \(nextPlaces.count + 1) of \(fresh.count) places"
                        let job = Task.detached(priority: .utility) { try await self.worker.read(place) }
                        let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                        guard !Task.isCancelled, !paused else { return }
                        nextPlaces.append(result)
                        seenPlaceIDs.insert(result.id)
                        // Publish bounded progress. Searches still join to fresh visible-element hashes.
                        // `version` moves once, at the end (the defer): every five places it restarted
                        // the reader's decorations and the open searches (lane speed-audit).
                        if nextPlaces.count % 5 == 0 || nextPlaces.count == fresh.count {
                            places = nextPlaces + places.filter { !seenPlaceIDs.contains($0.id) }
                            PageWritingWords.shared.changed()
                        }
                        await Task.yield()
                    }
                    places = nextPlaces
                    // Paused or stopped since the last place (he began to write): looking for what is waiting reads every
                    // note's words on the main thread. Reading starts again when he stops.
                    guard !Task.isCancelled, !paused else { return }
                    // Process all waiting legacy drawings without restarting the full inventory pass for each one.
                    for next in waiting(model) {
                        try Task.checkCancellation()
                        guard !paused else { return }
                        guard let data = model.actions.fetch(Drawing.self, #Predicate { $0.uid == next }).first.flatMap(model.actions.drawingBytes) else {
                            progress = "Some handwriting is still arriving"; return
                        }
                        let job = Task.detached(priority: .utility) { try HandwritingReading.readChecked(DrawingFormat.decode(data)) }
                        let found = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                        try Task.checkCancellation(); store(next, found)
                    }
                    progress = "\(places.count) places read on this device"
                    break
                }
            } catch is CancellationError { }
            catch {
                progress = "Handwriting will be retried: " + error.localizedDescription
                again = true
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

extension AppModel {
    /// A drawing's words for search and its card: his correction if he made one, else what this
    /// device read (nil while not read yet), and whether they're his.
    func handwriting(_ drawingUID: String) -> (text: String, corrected: Bool, lines: [HandwritingReading.Line])? {
        let lines = handwritingIndex?.lines(drawingUID)
        if let fixed = handwritingCorrectionsLookup()[drawingUID], !fixed.isEmpty { return (fixed, true, lines ?? []) }
        return lines.map { (HandwritingReading.text($0), false, $0) }
    }

    /// A legacy page kept beside a moved note's leaf (edited on an older build, or still arriving):
    /// its own reading, never sent to the leaf's root page, which holds the moved writing instead.
    func legacyHandwriting(_ drawingUID: String) -> (text: String, corrected: Bool, lines: [HandwritingReading.Line])? {
        let lines = handwritingIndex?.legacyLines(drawingUID)
        if let fixed = handwritingCorrectionsLookup()[drawingUID], !fixed.isEmpty { return (fixed, true, lines ?? []) }
        return lines.map { (HandwritingReading.text($0), false, $0) }
    }

    /// A note's drawings Your notes reads, with their words: all of them before its handwriting
    /// moves; after, only the legacy pages kept beside the leaf (main's notePages shows those too),
    /// since the leaf's writing is Your handwriting's.
    func searchedHandwriting(_ note: Note, body: String) -> [(uid: String, words: (text: String, corrected: Bool, lines: [HandwritingReading.Line]))] {
        if handwritingHasMoved(note) {
            return actions.legacyNoteDrawings(note, body: body).compactMap { uid in legacyHandwriting(uid).map { (uid, $0) } }
        }
        return DrawingFormat.references(in: body).compactMap { uid in handwriting(uid).map { (uid, $0) } }
    }

    /// The words handwritten in a note's drawings, for the words search.
    func handwritingWords(in body: String) -> String {
        DrawingFormat.references(in: body).compactMap { handwriting($0)?.text }.joined(separator: "\n")
    }

    /// Where a search's words are in a note's handwriting: the drawing, the line found (none when
    /// they're only in his correction, which has no place on the page), and the words.
    func handwritingMatch(in note: Note, query: String) -> (drawingUID: String, line: HandwritingReading.Line?, text: String, corrected: Bool)? {
        // Found once per note and search until the study or the handwriting read changes: every
        // card worked it out again at each redraw of the list (lane speed-audit).
        let key = listKey + "|" + query
        if handwritingMatchCache.key != key { handwritingMatchCache = (key, [:]) }
        if let known = handwritingMatchCache.found[note.uid] { return known }
        let found = findHandwritingMatch(in: note, query: query)
        handwritingMatchCache.found[note.uid] = .some(found)
        return found
    }

    private func findHandwritingMatch(in note: Note, query: String) -> (drawingUID: String, line: HandwritingReading.Line?, text: String, corrected: Bool)? {
        ReaderWork.count("handwritingMatchSearches")
        let terms = NoteFilter(query: query).terms
        guard !terms.isEmpty, passageQuery(query) == nil else { return nil }
        let body = lookup().words[note.uid]?.body ?? ""
        // Not when the typed words or title already hold them: the card shows those.
        let typed = NoteFilter.fold(note.title + "\n" + DrawingFormat.parts(of: body).compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined())
        if terms.allSatisfy({ typed.contains($0) }) { return nil }
        for (uid, words) in searchedHandwriting(note, body: body) {
            let folded = NoteFilter.fold(words.text)
            guard terms.contains(where: { folded.contains($0) }) else { continue }
            // The place on the page is where recognition found the words (his correction has none).
            let line = HandwritingReading.line(matching: query, in: words.lines)
            let shown = words.corrected ? Self.snippet(words.text, terms: terms) : line?.text ?? Self.snippet(words.text, terms: terms)
            return (uid, line, shown, words.corrected)
        }
        return nil
    }

    /// Around the first word found: up to 90 characters of a page's words.
    nonisolated static func snippet(_ text: String, terms: [String]) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " / ")
        let folded = NoteFilter.fold(flat)
        guard let term = terms.first(where: { folded.contains($0) }), let r = folded.range(of: term) else { return String(flat.prefix(90)) }
        let at = folded.distance(from: folded.startIndex, to: r.lowerBound)
        let start = max(0, at - 30)
        let piece = String(flat.dropFirst(start).prefix(90))
        return (start > 0 ? "…" : "") + piece + (start + 90 < flat.count ? "…" : "")
    }
}
