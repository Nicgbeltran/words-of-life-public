import Foundation
import SwiftData

/// Legacy nonempty labels are protected: there is no sound way to infer who wrote them.
enum MarkLabel {
    /// A saved-state decision is made before the canvas changes. Rejections carry the latest
    /// saved words so the canvas can refresh while the editor keeps its uncommitted draft.
    struct Delivery {
        var accepted: Bool
        var mark: QuestionMark?
        var lease: Lease?
        var problem: String? = nil
        /// Unsaved ink may be read on the canvas, but cannot mutate its older saved flag.
        var localOnly: Bool = false
    }
    struct Correction: Equatable {
        var label: String
        var revision: String
        var at: Date
    }
    @MainActor static func correction(in flags: [QuestionFlag]) -> Correction? {
        flags.flatMap { flag -> [Correction] in
            guard flag.kind == "ink" else { return [] }
            var values = flag.resolvedCorrection.map { [$0] } ?? []
            if let label = flag.correctedLabel {
                // A legacy row has no correction clock. Its source's updatedAt may advance on
                // moves/rereads; use stable creation time so that cannot defeat a dated edit.
                values.append(Correction(label: label, revision: flag.correctionRevision, at: flag.correctionUpdatedAt ?? flag.createdAt))
            } else if flag.labelOrigin == "user" || (flag.labelOrigin.isEmpty && !flag.label.isEmpty) {
                values.append(Correction(label: flag.label, revision: flag.labelRevision, at: flag.createdAt))
            }
            return values
        }.max { (a: Correction, b: Correction) in
            if a.at != b.at { return a.at < b.at }
            if a.revision != b.revision { return a.revision < b.revision }
            return a.label < b.label
        }
    }
    static func canRead(label: String, origin: String) -> Bool {
        origin == "recognized" || (origin.isEmpty && label.isEmpty)
    }
    @MainActor static func mark(_ flag: QuestionFlag) -> QuestionMark {
        var mark = QuestionMark(id: flag.uid, rect: flag.region, label: flag.wordLabel, purpose: flag.purposeKind, outline: flag.loop)
        mark.labelOrigin = flag.wordOrigin; mark.labelRevision = flag.wordRevision
        mark.rawLabel = flag.rawLabel; mark.labelSuggestion = flag.labelSuggestion; mark.readingVersion = flag.readingVersion
        return mark
    }
    static func sameLabel(_ a: QuestionMark, _ b: QuestionMark) -> Bool {
        a.id == b.id && a.rect == b.rect && a.outline == b.outline && a.purpose == b.purpose
            && a.label == b.label && a.labelOrigin == b.labelOrigin && a.labelRevision == b.labelRevision
    }
    static func sameWords(_ a: QuestionMark, _ b: QuestionMark) -> Bool {
        a.id == b.id && a.label == b.label && a.labelOrigin == b.labelOrigin && a.labelRevision == b.labelRevision
    }
    static func words(from saved: QuestionMark, on canvas: QuestionMark) -> QuestionMark {
        var mark = canvas
        mark.label = saved.label; mark.labelOrigin = saved.labelOrigin; mark.labelRevision = saved.labelRevision
        mark.rawLabel = saved.rawLabel; mark.labelSuggestion = saved.labelSuggestion; mark.readingVersion = saved.readingVersion
        return mark
    }
    static func correcting(_ mark: QuestionMark, words: String) -> QuestionMark {
        var corrected = mark
        corrected.label = HandwritingConversion.joined(words)
        corrected.labelOrigin = "user"; corrected.labelRevision = UUID().uuidString
        corrected.labelSuggestion = ""
        return corrected
    }
    static func applying(_ result: MarkReading.Result, to mark: QuestionMark, revision: String) -> QuestionMark {
        var changed = mark
        changed.label = result.text; changed.rawLabel = result.raw; changed.labelSuggestion = result.suggestion
        changed.labelOrigin = "recognized"; changed.labelRevision = revision; changed.readingVersion = result.version
        return changed
    }
    /// A value lease captures the resolved record, including its immutable drawing's UID.
    struct Lease: Equatable {
        var mark: QuestionMark
        var drawingUID: String
        var updatedAt: Date
        var removedAt: Date?
        var leafUID: String? = nil
        var pageUID: String? = nil
        var elements: [WritingElement]? = nil
        @MainActor init(_ flag: QuestionFlag) {
            mark = MarkLabel.mark(flag); drawingUID = flag.drawingUID; updatedAt = flag.updatedAt; removedAt = flag.removedAt
        }
    }
}

/// Plain editor state makes delayed machine updates testable without driving SwiftUI.
/// Machine-only rebases keep a typed draft; a changed user/source needs an explicit comparison.
struct MarkWordsDraft {
    var words = ""
    var observed: QuestionMark?
    var source: MarkLabel.Lease?
    var conflict: QuestionMark?
    var conflictSource: MarkLabel.Lease?
    var problem: String?

    mutating func open(_ mark: QuestionMark, source: MarkLabel.Lease?) {
        words = mark.label; observed = mark; self.source = source; conflict = nil; conflictSource = nil; problem = nil
    }
    @discardableResult
    mutating func receive(_ mark: QuestionMark, source: MarkLabel.Lease?, preservingDraft: Bool = false) -> Bool {
        guard let observed else { open(mark, source: source); return false }
        let sameSource = self.source?.drawingUID == source?.drawingUID && self.source?.removedAt == source?.removedAt
            && self.source?.mark.rect == source?.mark.rect && self.source?.mark.outline == source?.mark.outline
            && self.source?.mark.purpose == source?.mark.purpose && self.source?.elements == source?.elements
        let samePlace = observed.rect == mark.rect && observed.outline == mark.outline && observed.purpose == mark.purpose
        let sameWords = MarkLabel.sameWords(observed, mark)
        let machineOnly = MarkLabel.canRead(label: observed.label, origin: observed.labelOrigin)
            && MarkLabel.canRead(label: mark.label, origin: mark.labelOrigin)
        if !preservingDraft, words == observed.label {
            open(mark, source: source)
            return false
        } else if sameSource && samePlace && (sameWords || machineOnly) {
            self.observed = mark; self.source = source; conflict = nil; conflictSource = nil; problem = nil
            return true
        } else {
            conflict = mark
            conflictSource = source
            problem = "Newer words or ink arrived. Your draft is kept; compare before saving."
            return false
        }
    }
    mutating func compare(_ mark: QuestionMark, source: MarkLabel.Lease?, keepDraft: Bool) {
        if !keepDraft { words = mark.label }
        observed = mark; self.source = source; conflict = nil; conflictSource = nil; problem = nil
    }
}

extension StudyActions {
    func markLease(_ flag: QuestionFlag) -> MarkLabel.Lease {
        guard let uid = flag.leafUID, let page = flag.pageUID, let leaf = leaf(uid) else { return MarkLabel.Lease(flag) }
        return markLease(flag, LeafPageReads(self, leaf: leaf, page: page))
    }
    /// With the leaf, its note, its pieces and the page's elements read once for every mark on the page
    /// (lane leases-speed). `reads` must be the flag's own leaf, resolved, and its own page.
    func markLease(_ flag: QuestionFlag, _ reads: LeafPageReads) -> MarkLabel.Lease {
        var lease = MarkLabel.Lease(flag)
        if let uid = flag.leafUID, let page = flag.pageUID, reads.moved {
            let leaf = reads.leaf
            lease.mark = resolvedMark(flag, reads)
            lease.leafUID = uid; lease.pageUID = page
            lease.removedAt = flag.removedAt ?? leaf.removedAt ?? reads.note?.deletedAt
            lease.drawingUID = "leaf-page/" + uid + "/" + page
            lease.elements = reads.elements
        }
        return lease
    }
    func questionLeases(onLeaf leaf: WritingLeaf, page: String) -> [String: MarkLabel.Lease] {
        ReaderWork.count("leafLeaseReads")  // w1-ink: counted, so a test can say a page with no marks asks for none
        let flags = Questions.resolvedFlags(fetch(QuestionFlag.self, #Predicate { $0.kind == "ink" })).filter {
            $0.removedAt == nil && $0.leafUID == leaf.uid && $0.pageUID == page
        }
        guard !flags.isEmpty else { return [:] }  // a page with no marks reads none of the writing
        // The copy that wins (CloudKit can keep two), as each mark's own lease resolves it; when none resolves,
        // each mark's own lease and region (the flag's stored one) as before.
        guard let resolved = self.leaf(leaf.uid), resolved.uid == leaf.uid else {
            return Dictionary(flags.filter { leafFlagRegion($0) != nil }.map { ($0.uid, markLease($0)) }, uniquingKeysWith: { a, _ in a })
        }
        let reads = LeafPageReads(self, leaf: resolved, page: page)
        return Dictionary(flags.filter { leafFlagRegion($0, reads) != nil }.map { ($0.uid, markLease($0, reads)) },
                          uniquingKeysWith: { a, _ in a })
    }
    func markReadingSnapshot(_ flag: QuestionFlag) -> (mark: QuestionMark, drawing: DrawingData, lease: MarkLabel.Lease)? {
        if let uid = flag.leafUID, let page = flag.pageUID {
            guard let leaf = leaf(uid), leaf.removedAt == nil, leaf.noteUID.flatMap(note)?.deletedAt == nil,
                  leaf.noteUID == nil || leaf.noteUID.flatMap(note) != nil else { return nil }
            if leaf.noteUID.flatMap(note).map({ noteHandwritingMoved($0) }) ?? true {
                guard let data = leafPage(leaf, page: page), leafFlagRegion(flag) != nil else { return nil }
                return (resolvedMark(flag), data, markLease(flag))
            }
        }
        guard let drawing = drawing(flag.drawingUID) else { return nil }
        return (MarkLabel.mark(flag), drawing, markLease(flag))
    }
    func questionLeases(onDrawing uid: String) -> [String: MarkLabel.Lease] {
        let flags = Questions.resolvedFlags(fetch(QuestionFlag.self, #Predicate { $0.kind == "ink" })).filter { $0.drawingUID == uid && $0.removedAt == nil }
        return Dictionary(flags.map { ($0.uid, markLease($0)) }, uniquingKeysWith: { a, _ in a })
    }
    /// Single mutation path for recognition. A blank result never erases a useful previous read.
    /// Re-resolve the flag after async work, so edits, removal, relocation and sync win.
    @discardableResult
    func recordReading(_ result: MarkReading.Result, for uid: String, lease: MarkLabel.Lease? = nil,
                       expected: QuestionMark? = nil) throws -> Bool {
        try requireHistoryNow()

        guard let flag = questionFlag(uid), flag.kind == "ink", flag.removedAt == nil,
              MarkLabel.canRead(label: flag.wordLabel, origin: flag.wordOrigin), !result.text.isEmpty else { return false }
        if let lease, markLease(flag) != lease { return false }
        if let expected, !MarkLabel.sameLabel(markLease(flag).mark, expected) { return false }
        let label = try checkedLabel(result.text, flag.purposeKind)
        let raw = try checkedLabel(result.raw, flag.purposeKind)
        let suggestion = try checkedLabel(result.suggestion, flag.purposeKind)
        flag.label = label; flag.rawLabel = raw; flag.labelSuggestion = suggestion
        flag.labelOrigin = "recognized"; flag.labelRevision = result.revision
        flag.readingVersion = result.version
        advanceFlag(flag)
        log("\(flag.purpose)-words-read", flag.uid, flag.label)
        try context.save()
        return true
    }

    /// Snapshot bounded strings on the context's actor, not Note/Notebook models on the worker.
    func markVocabulary() -> [String] {
        let notes = fetch(Note.self, #Predicate { $0.deletedAt == nil }).sorted { $0.createdAt > $1.createdAt }.prefix(100)
        let words = currentWords()
        let texts = notes.map { String((words[$0.uid]?.body ?? "").prefix(4000)) }
        let notebooks = fetch(Notebook.self).prefix(100).map(\.name)
        return MarkReading.vocabulary(texts + notebooks)
    }
}

extension AppModel {
    /// Recovery uses its original word baseline. An older copy must be compared explicitly,
    /// rather than silently treating today's saved words as the draft's original observation.
    func restoreMarkReading(_ controller: DrawingController, request: DrawingRequest) {
        let saved: [QuestionMark]
        if let uid = request.leafUID, let page = request.pageUID, let leaf = actions.leaf(uid) { saved = actions.leafQuestionMarks(leaf, page: page) }
        else { saved = actions.questionMarks(onDrawing: request.replacing) }
        controller.questionsBaseline = request.questionsBaseline ?? saved
        controller.questions = request.questions ?? saved
        controller.questionsNeedingComparison = Set(request.questionsNeedingComparison ?? [])
        if let recovered = request.questions, request.questionsBaseline == nil {
            for mark in recovered where actions.questionFlag(mark.id) != nil {
                controller.questionsNeedingComparison.insert(mark.id)
            }
        }
        prepareMarkReading(controller, replacing: request.replacing, leafUID: request.leafUID, pageUID: request.pageUID)
        controller.restoreLocalReadings()
    }

    /// Used by the actual sheet and logic tests, keeping validation out of view-only closures.
    func prepareMarkReading(_ controller: DrawingController, replacing: String?, leafUID: String? = nil, pageUID: String? = nil) {
        controller.markVocabulary = markVocabularyKept(settled: true)  // read once per change of the study, in a quiet moment (lanes speed-audit-3, 12)
        if let leafUID, let pageUID, let leaf = actions.leaf(leafUID) {
            let key = "leaf-page/" + leafUID + "/" + pageUID
            controller.savedDrawingUID = key
            controller.savedMarkLeases = actions.questionLeases(onLeaf: leaf, page: pageUID)
            controller.savedDrawingSnapshot = { [weak self] (uid: String) -> DrawingData? in
                guard let self, uid == key, let leaf = actions.leaf(leafUID), leaf.removedAt == nil else { return nil }
                return actions.leafPages(leaf).first { $0.0 == pageUID }?.1
            }
        } else {
            controller.savedDrawingUID = replacing
            controller.savedMarkLeases = replacing.map { actions.questionLeases(onDrawing: $0) } ?? [:]
            controller.savedDrawingSnapshot = { [weak self] (uid: String) -> DrawingData? in self?.actions.drawing(uid) }
        }
        controller.readingRead = { [weak self] (id: String, result: MarkReading.Result, expected: QuestionMark,
                                                    source: MarkLabel.Lease?, matchesSavedInk: Bool) -> MarkLabel.Delivery in
            guard let self else { return .init(accepted: false, mark: nil, lease: nil) }
            return questionReadingRead(id, result, expected: expected, source: source, matchesSavedInk: matchesSavedInk)
        }
        controller.wordsCorrected = { [weak self] observed, words, source in
            guard let self else { return .init(accepted: false, mark: nil, lease: nil) }
            return correctMarkWords(observed, words: words, source: source, allowsUnsaved: true)
        }
    }
    func markRejection(_ id: String, _ problem: String? = nil, on canvas: QuestionMark? = nil) -> MarkLabel.Delivery {
        guard let current = actions.questionFlag(id), current.removedAt == nil else {
            return .init(accepted: false, mark: nil, lease: nil, problem: problem ?? "This mark is no longer on the saved page. Your draft is kept.")
        }
        let latest = actions.markLease(current).mark
        return .init(accepted: false, mark: canvas.map { MarkLabel.words(from: latest, on: $0) } ?? latest,
                     lease: actions.markLease(current), problem: problem)
    }
    func correctMarkWords(_ observed: QuestionMark, words: String, source: MarkLabel.Lease?, allowsUnsaved: Bool = false) -> MarkLabel.Delivery {
        let id = observed.id
        guard let current = actions.questionFlag(id) else {
            if source == nil, allowsUnsaved, words.count <= Questions.labelLimit {
                return .init(accepted: true, mark: MarkLabel.correcting(observed, words: words), lease: nil)
            }
            return markRejection(id, on: observed)
        }
        guard let source, current.kind == "ink", current.removedAt == nil,
              actions.markLease(current) == source, MarkLabel.sameWords(observed, source.mark) else {
            return markRejection(id, "The saved words or ink changed. Your draft is kept; compare before saving.", on: observed)
        }
        do {
            try actions.label(current, words)
            changed()
            let saved = actions.questionFlag(id) ?? current
            return .init(accepted: true, mark: MarkLabel.words(from: actions.markLease(saved).mark, on: observed), lease: actions.markLease(saved))
        } catch { return markRejection(id, error.localizedDescription, on: observed) }
    }
    /// One or every eligible saved mark. Each job snapshots ink on this actor, then runs OCR and
    /// the optional model on the worker. Never concurrent batches or unbounded image/model memory.
    @discardableResult func rereadMarks(_ ids: [String]) -> Task<Void, Never> {
        do { try actions.requireHistoryNow() } catch { report(error); return Task {} }
        let actions = maintenanceActions // accepted OCR may complete after the viewing mode changes
        let wanted = Array(Set(ids)).sorted(), container = context.container
        return Task { @MainActor [weak self, container] in
            // ModelContext does not own the test/scratch container across suspension.
            // The entire batch, including its last save, must finish before releasing it.
            defer { withExtendedLifetime(container) {} }
            guard let self else { return }
            let vocabulary = actions.markVocabulary()
            var changed = 0
            for id in wanted {
                guard markReadingIDs.insert(id).inserted else { continue }
                defer { markReadingIDs.remove(id) }
                guard let flag = actions.questionFlag(id), flag.kind == "ink", flag.removedAt == nil,
                      MarkLabel.canRead(label: flag.wordLabel, origin: flag.wordOrigin),
                      let snapshot = actions.markReadingSnapshot(flag) else { continue }
                let data = snapshot.drawing, lease = snapshot.lease, mark = snapshot.mark
                let openBox = activeDrawing
                let openChanges = openBox?.changes
                let result = await MarkReadingWorker.shared.read({ MarkReading.region(data, mark: mark) }, vocabulary: vocabulary)
                if let openBox, openBox.changes != openChanges { continue }
                do {
                    if try actions.recordReading(result, for: id, lease: lease) {
                        changed += 1
                        if let current = actions.questionFlag(id), let box = activeDrawing {
                            box.receiveReading(actions.markLease(current).mark, expected: mark)
                            box.savedMarkLeases[id] = actions.markLease(current)
                        }
                        self.changed()
                    }
                } catch { report(error) }
            }
            message = changed == 0 ? "No new words read; your corrections were kept" : "Read words for \(changed) mark\(changed == 1 ? "" : "s")"
        }
    }
    @discardableResult func rereadAllMarks() -> Task<Void, Never> {
        rereadMarks(Questions.resolvedFlags(actions.fetch(QuestionFlag.self)).filter {
            $0.kind == "ink" && $0.removedAt == nil && MarkLabel.canRead(label: $0.wordLabel, origin: $0.wordOrigin)
        }.map(\.uid))
    }

    func adoptLeafMarkReading(_ controller: DrawingController, leaf: WritingLeaf, page: String, drawing: DrawingData) {
        let uid = leaf.uid, key = "leaf-page/" + leaf.uid + "/" + page
        controller.savedDrawingUID = key
        controller.savedDrawingSnapshot = { [weak self] requested in
            guard let self, requested == key, let leaf = actions.leaf(uid), leaf.removedAt == nil else { return nil }
            return actions.leafPages(leaf).first { $0.0 == page }?.1
        }
        controller.adoptSavedMarks(actions.questionLeases(onLeaf: leaf, page: page), drawing: drawing)
    }
    func questionReadingRead(_ id: String, _ result: MarkReading.Result, expected: QuestionMark, source: MarkLabel.Lease?,
                             matchesSavedInk: Bool = false) -> MarkLabel.Delivery {
        let actions = maintenanceActions // delivery of an already accepted read, checked by its source lease
        if actions.questionFlag(id) == nil, source == nil {
            return .init(accepted: true, mark: MarkLabel.applying(result, to: expected, revision: result.revision), lease: nil)
        }
        guard let source, let current = actions.questionFlag(id), current.kind == "ink", current.removedAt == nil,
              actions.markLease(current) == source, MarkLabel.canRead(label: current.wordLabel, origin: current.wordOrigin) else {
            return markRejection(id, on: expected)
        }
        // The proof is computed from immutable ink/text on the worker. A moved/edited selection
        // is useful locally, but its reading does not describe this saved drawing and region.
        guard matchesSavedInk, MarkLabel.sameLabel(expected, source.mark) else {
            return .init(accepted: true, mark: MarkLabel.applying(result, to: expected, revision: result.revision),
                         lease: source, localOnly: true)
        }
        do {
            guard try actions.recordReading(result, for: id, lease: source, expected: expected), let saved = actions.questionFlag(id) else {
                return markRejection(id, on: expected)
            }
            changed()
            return .init(accepted: true, mark: MarkLabel.words(from: actions.markLease(saved).mark, on: expected), lease: actions.markLease(saved))
        } catch { return markRejection(id, error.localizedDescription, on: expected) }
    }
}
