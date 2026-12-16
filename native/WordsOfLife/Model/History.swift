import Foundation

/// Date projections over immutable values. No contexts, writes, or arrival-order replay.
enum History {
    struct Reference: Codable, Hashable, Identifiable, Sendable {
        var resource = StudyBible.id
        var book: String
        var chapter: Int
        var verse: Int? = nil
        var id: String { "\(resource)|\(book)|\(chapter)|\(verse.map(String.init) ?? "")" }
        func contains(_ anchor: Anchor) -> Bool {
            anchor.overlaps(resource: resource, book: book, chapter: chapter, start: verse ?? 1, end: verse ?? Int.max)
        }
    }
    struct Moment: Identifiable, Equatable, Sendable {
        var id: String
        var at: Date
        var device: String = ""
        var label: String
    }
    struct Piece: Sendable {
        var row: WritingRule.Piece
        var place: String
        var kind: String
        var anchor: Anchor
        var space: String
        var page: String? = nil
        var geometry: WritingLeaves.Geometry? = nil
        var readable = true
    }
    struct Change: Sendable {
        var row: WritingRule.Change
        var place: String
        var at: Date
        var device: String = ""
    }
    struct NoteVersion: Sendable {
        var id: String
        var note: String
        var parent: String?
        var merges: [String]
        var body: String
        var at: Date
        var device: String
    }
    struct MarkVersionValue: Sendable {
        var id: String
        var mark: String
        var parent: String?
        var merges: [String]
        var snapshot: MarkSnapshot
        var removed: Bool
        var at: Date
        var device: String
        var assignedAt: Date?
        var source: String?
        var sourceMark: String?
    }
    struct Meaning: Sendable {
        var id: String
        var identity: String
        var name: String
        var at: Date
    }
    struct MarkState: Sendable {
        var version: MarkVersionValue
        var snapshot: MarkSnapshot
        var removed: Bool
        var meaning: String?
    }
    struct NoteOriginal: Sendable {
        var anchor: Anchor
        var at: Date
        var removedAt: Date? = nil
        var order: NoteStateOrder? = nil
        var rawVersion: Int? = nil
        var rawChangedAt: Date? = nil
        var intendedRemoval: Bool? = nil
    }
    struct NoteIdentity: Sendable {
        var id: String
        var anchor: Anchor
        var title: String
        var at: Date
        var removedAt: Date?
        /// Existence evidence is separate from the winning physical copy's state/creation key.
        var firstCreatedAt: Date? = nil
        var originals: [NoteOriginal] = []
        var originalAnchorKnown = true
        var notebook: String? = nil
        var highlight: String? = nil
    }
    struct Attachment: Sendable {
        var id: String
        var note: String
        var anchor: Anchor
        var at: Date
        var removedAt: Date?
        var stateVersion = 0
        var stateChangedAt: Date? = nil
        var stateChangeUID = ""
    }
    struct Place: Sendable {
        var id: String
        var kind: String
        var anchor: Anchor
        var at: Date
        var title: String
        var text: String
        var height: Double
        var order: Double
        var folded: Bool
        var removedAt: Date?
        var unavailable: String? = nil
        var inkKind: String = "free"
        var note: String? = nil
        /// A margin section's margin ("" right, "left"; lane side-margins).
        var side: String = ""
    }
    /// Encrypted in HistoryEvent.detail, retained in the existing archive section.
    struct FieldState: Codable, Equatable, Sendable {
        var family: String
        var values: [String: String]
        var predecessor: String? = nil
        var predecessors: [String]? = nil
        var parents: [String] { [predecessor].compactMap { $0 } + (predecessors ?? []) }
    }
    struct FieldEvent: Sendable {
        var id: String
        var item: String
        var at: Date
        var state: FieldState
    }
    struct StoryRow: Identifiable, Sendable {
        var id: String
        var kind: String
        var item: String
        var version: String? = nil
        var at: Date
        var title: String
        var detail: String = ""
        var endVerse: Int? = nil
        var reference: Reference
    }
    struct LeafVersion: Sendable {
        var note: String
        var revision: String
        var pages: [String]
        var geometries: [String: WritingLeaves.Geometry]
        var at: Date = .distantPast
        var head = false
    }
    struct Snapshot: Sendable {
        var leafVersions: [LeafVersion] = []
        var leafContributors: [String: [String]] = [:]
        var leafAncestry: [Piece] = []
        var pieces: [Piece] = []
        var changes: [Change] = []
        var notes: [NoteIdentity] = []
        var revisions: [NoteVersion] = []
        var attachments: [Attachment] = []
        var marks: [MarkVersionValue] = []
        var meanings: [Meaning] = []
        var places: [Place] = []
        var fields: [FieldEvent] = []
        var story: [StoryRow] = []
    }
    struct PageState: Sendable {
        var marks: [MarkState] = []
        var notes: [(NoteIdentity, NoteVersion)] = []
        var attachments: [Attachment] = []
        var places: [(Place, [WritingElement])] = []
        var links: [StoryRow] = []
        var unavailable: [String] = []
    }
    static func unique<T>(_ rows: [T], id: (T) -> String) -> [T] {
        var seen = Set<String>()
        return rows.filter { seen.insert(id($0)).inserted }
    }
    static func placeMoments(_ data: Snapshot, place: String) -> [Moment] {
        let additions = data.pieces.filter { $0.place == place }.map { Moment(id: $0.row.uid, at: $0.row.createdAt, label: "Writing") }
        let changes = data.changes.filter { $0.place == place }.map {
            Moment(id: $0.row.uid, at: $0.at, device: $0.device, label: $0.row.remove ? "Writing removed" : "Writing brought back")
        }
        return unique(additions + changes, id: \.id).sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }
    static func placeState(_ data: Snapshot, place: String, at: Date, through uid: String? = nil) -> [WritingElement] {
        if let identity = data.places.first(where: { $0.id == place }), identity.kind == "leaf", identity.unavailable != nil { return [] }
        func includes(_ date: Date, _ id: String) -> Bool { date < at || date == at && (uid == nil || id <= uid!) }
        let dated = data.pieces.filter { includes($0.row.createdAt, $0.row.uid) }
        let leaf = data.places.first { $0.id == place }?.kind == "leaf" || dated.contains { $0.place == place && $0.kind == "leaf" }
        let blocked = Set(dated.filter { $0.place == place && !$0.readable }.compactMap(\.page))
        let visible = visibleLeafContributors(data,place:place,at:at)
        let pieces = dated.filter { $0.place == place && $0.readable && !blocked.contains($0.page ?? "") && ($0.row.noteUID.map { visible?.contains($0) ?? true } ?? true) }
        return WritingRule.shown(pieces: pieces.map(\.row),
            changes: data.changes.filter { (leaf || $0.place == place) && includes($0.at, $0.row.uid) }.map(\.row),
            eraseSources: leaf ? dated.filter(\.readable).map(\.row) : [],
            ancestrySources: data.leafAncestry.filter { $0.place == place && includes($0.row.createdAt, $0.row.uid) }.map(\.row))
    }
    static func pageElements(_ data: Snapshot, place: String, page: String, at: Date, through uid: String? = nil) -> [WritingElement] {
        let ids = Set(data.pieces.filter { $0.place == place && $0.page == page }.flatMap { $0.row.elements.map(\.id) })
        return placeState(data, place: place, at: at, through: uid).filter { ids.contains($0.id) }
    }
    /// Named pages retain their drawing-1000 geometry; they never become margin-em pictures.
    static func leafPages(_ data: Snapshot, place: String, at: Date, through uid: String? = nil) -> [(String, DrawingData, WritingLeaves.Geometry?)] {
        if let identity = data.places.first(where: { $0.id == place }), identity.unavailable != nil { return [] }
        func includes(_ p: Piece) -> Bool { p.row.createdAt < at || p.row.createdAt == at && (uid == nil || p.row.uid <= uid!) }
        let visible = visibleLeafContributors(data,place:place,at:at)
        let all = data.pieces.filter { $0.place == place && includes($0) }
        let blocked = Set(all.filter { !$0.readable }.compactMap(\.page))
        let pieces = all.filter { $0.readable && !blocked.contains($0.page ?? "") && ($0.row.noteUID.map { visible?.contains($0) ?? true } ?? true) }.sorted { ($0.row.createdAt, $0.row.uid) < ($1.row.createdAt, $1.row.uid) }
        let groups = Dictionary(grouping: pieces, by: { $0.page ?? "" })
        let shown = placeState(data, place: place, at: at, through: uid), ids = Set(shown.map(\.id))
        let note = data.places.first { $0.id == place }?.note
        let contributors = (data.leafContributors[place] ?? [note].compactMap { $0 }).filter { visible?.contains($0) ?? true }
        let versions = contributors.compactMap { note -> LeafVersion? in
            let covered = Set(data.leafVersions.filter { $0.note == note }.map(\.revision))
            let head = noteHeads(data.revisions.filter { $0.note == note && $0.at <= at && covered.contains($0.id) }).first
            if let head { return data.leafVersions.first { $0.note == note && $0.revision == head.id } }
            // Original revisions may lag behind their immutable coverage. Frozen versions
            // retain source-step timing, so cold history can still order the named pages.
            return data.leafVersions.filter { $0.note == note && $0.at <= at }.max { a,b in
                (a.at,a.head ? 1 : 0,a.revision) < (b.at,b.head ? 1 : 0,b.revision)
            }
        }
        var order = versions.flatMap(\.pages), geometry = versions.reduce(into: [String: WritingLeaves.Geometry]()) { result, version in result.merge(version.geometries) { _, b in b } }
        let movedRoots = Set(data.leafVersions.filter { contributors.contains($0.note) }.flatMap { $0.geometries.keys })
        // Geometry remains evidence for session-owned touchups after their source note is
        // trashed. Hide that note's elements, not the surviving page's saved coordinate space.
        for p in all.sorted(by: { ($0.row.createdAt,$0.row.uid) < ($1.row.createdAt,$1.row.uid) }) {
            if let page = p.page, let g = p.geometry { geometry[page] = g }
        }
        order += groups.keys.filter { !order.contains($0) && (!movedRoots.contains($0) || groups[$0]!.contains { !$0.row.elements.filter { ids.contains($0.id) }.isEmpty }) }.sorted {
            (groups[$0]?.map(\.row.createdAt).min() ?? .distantPast, $0) < (groups[$1]?.map(\.row.createdAt).min() ?? .distantPast, $1)
        }
        let parents = geometry.compactMapValues(\.continuationOf)
        order += Set(parents.values).filter { !order.contains($0) && (groups[$0] != nil || geometry[$0] != nil) }.sorted()
        return WritingLeaves.orderedPages(order.filter { !blocked.contains($0) }, parents: parents).map { page in
            let mine = Set(groups[page, default: []].flatMap { $0.row.elements.map(\.id) })
            return (page, WritingLeaves.drawing(shown.filter { mine.contains($0.id) }, original: geometry[page]?.drawing), geometry[page])
        }
    }

    /// A shared sermon leaf has no owning note; apply each contributor's dated lifecycle.
    /// Erase/ancestry sources are retained separately so trash never resurrects copied ink.
    static func visibleLeafContributors(_ data: Snapshot, place: String, at: Date) -> Set<String>? {
        guard data.places.first(where: { $0.id == place })?.note == nil,
              let contributors = data.leafContributors[place], !contributors.isEmpty else { return nil }
        let fields = FieldIndex(data.fields,at:at), births = noteBirths(data,fields:fields)
        return Set(contributors.filter { uid in
            guard let note = data.notes.first(where: { $0.id == uid }), (births[uid] ?? note.at) <= at else { return false }
            if let lifecycle = fields[uid]?.state { return lifecycle.values["removed"] != "true" }
            let legacy = originals(note,fields:fields).filter { $0.at <= at && originalOrder($0,at:at).changedAt <= at }.map { originalOrder($0,at:at) }.max()
            return legacy?.removedAt == nil
        })
    }

    static func noteHeads(_ rows: [NoteVersion]) -> [NoteVersion] {
        let rows = unique(rows, id: \.id)
        let named = Set(rows.flatMap { [$0.parent].compactMap { $0 } + $0.merges })
        return rows.filter { !named.contains($0.id) }.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }
    static func markHeads(_ rows: [MarkVersionValue]) -> [MarkVersionValue] {
        let rows = unique(rows, id: \.id)
        let named = Set(rows.flatMap { [$0.parent].compactMap { $0 } + $0.merges })
        return rows.filter { !named.contains($0.id) }.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }
    /// Use N5's exact provenance rule on detached, unsaved values, with the graph bounded first.
    /// Construction never inserts a row or reads a context.
    static func markState(_ version: MarkVersionValue, graph: [MarkVersionValue], meanings: [Meaning]) -> MarkState {
        markState(version, models: graph.map(markModel), meanings: meanings)
    }
    /// One version as the rule reads it, its snapshot written out as JSON.
    static func markModel(_ v: MarkVersionValue) -> MarkVersion {
        ReaderWork.count("historyMarkModels")
        return MarkVersion(uid: v.id, markUID: v.mark, baseUID: v.parent, merges: v.merges,
            sourceMarkUID: v.sourceMark, snapshot: MarkVersions.canonical(v.snapshot), removed: v.removed, createdAt: v.at,
            device: v.device, meaningAssignedAt: v.assignedAt, meaningSourceUID: v.source)
    }
    /// Every version's state as of its own moment (the story's rows). Each version is written out once, by its place in
    /// the list (two copies of one uid may differ), and a moment's graph takes those made by then: written out again
    /// for every later version, his 502 versions made some 126,000, most of This Verse's History's wait (lane ipad-2x).
    static func markStates(_ versions: [MarkVersionValue], meanings: [Meaning]) -> [MarkState] {
        let models = versions.map(markModel)
        return versions.map { v in
            markState(v, models: zip(versions, models).compactMap { $0.at <= v.at ? $1 : nil }, meanings: meanings)
        }
    }
    private static func markState(_ version: MarkVersionValue, models: [MarkVersion], meanings: [Meaning]) -> MarkState {
        let own = models.filter { $0.markUID == version.mark }
        let model = models.first { $0.uid == version.id }!
        let assignment = MarkVersions.meaningState(model, in: models)
        var snapshot = version.snapshot
        if !snapshot.meaningKnown { snapshot.meaningUID = assignment.uid; snapshot.meaningKnown = assignment.known }
        let names = meanings.filter { $0.identity == assignment.uid }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        let meaning = names.last { $0.at <= (assignment.at ?? version.at) } ?? names.first { $0.at <= version.at }
        return MarkState(version: version, snapshot: snapshot, removed: MarkVersions.current(own)?.removed ?? version.removed, meaning: meaning?.name)
    }
    static func fieldDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let seconds = Double(text), seconds.isFinite { return Date(timeIntervalSince1970: seconds) }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
    static func noteOrder(_ event: FieldEvent) -> NoteStateOrder {
        let v = event.state.values, removed = v["removed"] == "true"
        let deleted = v["state_deleted"].flatMap { $0.isEmpty ? nil : $0 == "true" }
        return .init(version: Int(v["state_version"] ?? "") ?? 0,
            changedAt: fieldDate(v["state_changed_at"]), changeUID: v["state_change_id"] ?? "", stateDeleted: deleted,
            removedAt: removed ? fieldDate(v["deleted_at"]) ?? event.at : nil, createdAt: fieldDate(v["created_at"]) ?? event.at,
            title: v["title"] ?? "", notebook: v["notebook_id"] ?? "", highlight: v["highlight_id"] ?? "")
    }
    struct AttachmentOrder: Comparable {
        var version: Int
        var at: Date
        var removed: Bool
        var change: String
        var id: String
        static func < (a: Self, b: Self) -> Bool {
            if a.version != b.version { return a.version < b.version }
            if a.at != b.at { return a.at < b.at }
            if a.removed != b.removed { return !a.removed }
            return (a.change, a.id) < (b.change, b.id)
        }
    }
    static func attachmentOrder(_ attachment: Attachment) -> AttachmentOrder {
        .init(version: max(attachment.stateVersion, attachment.removedAt == nil ? 0 : 1),
            at: attachment.stateChangedAt ?? attachment.removedAt ?? attachment.at, removed: attachment.removedAt != nil,
            change: attachment.stateChangeUID.isEmpty ? attachment.id : attachment.stateChangeUID, id: attachment.id)
    }
    static func fieldEvent(_ data: Snapshot, item: String, at: Date) -> FieldEvent? {
        let rows = unique(data.fields.filter { $0.item == item && $0.at <= at }, id: \.id)
        return resolvedFieldEvents(rows)
    }
    private static func resolvedFieldEvents(_ rows: [FieldEvent]) -> FieldEvent? {
        let parents = Set(rows.flatMap { $0.state.parents })
        return rows.filter { !parents.contains($0.id) }.max { a, b in
            if a.state.family == "note", b.state.family == "note" {
                let first = noteOrder(a), second = noteOrder(b)
                if first != second { return first < second }
            }
            if a.state.family == "attachment", b.state.family == "attachment" {
                func order(_ e: FieldEvent) -> AttachmentOrder {
                    let v = e.state.values
                    return .init(version: max(Int(v["state_version"] ?? "") ?? 0, v["removed"] == "true" ? 1 : 0),
                        at: fieldDate(v["state_changed_at"]) ?? fieldDate(v["deleted_at"]) ?? fieldDate(v["created_at"]) ?? e.at,
                        removed: v["removed"] == "true", change: v["state_change_id"].flatMap { $0.isEmpty ? nil : $0 } ?? e.item, id: e.item)
                }
                let first = order(a), second = order(b)
                if first != second { return first < second }
            }
            return (a.at, a.id) < (b.at, b.id)
        }
    }
    static func fieldState(_ data: Snapshot, item: String, at: Date) -> FieldState? { fieldEvent(data, item: item, at: at)?.state }

    struct FieldIndex: Sendable {
        var events: [String: FieldEvent]
        var noteBirths: [String: Date] = [:]
        var noteOriginals: [String: [NoteOriginal]] = [:]
        init<S: Sequence>(_ fields: S, at: Date) where S.Element == FieldEvent {
            var groups: [String: [FieldEvent]] = [:]
            for event in fields {
                if event.state.family == "note" {
                    let creation = min(History.fieldDate(event.state.values["created_at"]) ?? event.at, event.at)
                    noteBirths[event.item] = min(noteBirths[event.item] ?? creation, creation)
                    if let original = History.originalEvidence(event) { noteOriginals[event.item, default: []].append(original) }
                }
                if event.at <= at, event.state.family != "note" || (History.fieldDate(event.state.values["created_at"]) ?? event.at) <= at {
                    groups[event.item, default: []].append(event)
                }
            }
            events = groups.compactMapValues { History.resolvedFieldEvents(History.unique($0, id: \.id)) }
        }
        subscript(_ item: String) -> FieldEvent? { events[item] }
    }
    static func noteBirths(_ data: Snapshot, fields: FieldIndex) -> [String: Date] {
        var dates = fields.noteBirths
        func keep(_ uid: String, _ date: Date) { dates[uid] = min(dates[uid] ?? date, date) }
        for note in data.notes { keep(note.id, min(note.at, note.firstCreatedAt ?? note.at)) }
        for revision in data.revisions { keep(revision.note, revision.at) }
        for attachment in data.attachments { keep(attachment.note, attachment.at) }
        return dates
    }

    static func originalEvidence(_ event: FieldEvent) -> NoteOriginal? {
        guard event.state.family == "note", let text = event.state.values["original_anchor"],
              let anchor = try? JSONDecoder().decode(Anchor.self, from: Data(text.utf8)) else { return nil }
        return .init(anchor: anchor, at: fieldDate(event.state.values["created_at"]) ?? event.at)
    }
    static func originals(_ note: NoteIdentity, fields: FieldIndex) -> [NoteOriginal] {
        (note.originals.isEmpty ? [.init(anchor: note.anchor, at: note.at, removedAt: note.removedAt)] : note.originals)
            + (fields.noteOriginals[note.id] ?? [])
    }
    static func originalOrder(_ original: NoteOriginal, at: Date) -> NoteStateOrder {
        var order = original.order ?? .init(version: 0, changedAt: nil, changeUID: "", stateDeleted: nil,
            removedAt: original.removedAt, createdAt: original.at, title: "")
        if original.removedAt.map({ $0 > at }) == true {
            let priorRemoval = original.intendedRemoval == true ? original.rawChangedAt.flatMap { $0 <= at ? $0 : nil } : nil
            order.removedAt = priorRemoval; order.removed = priorRemoval != nil
            order.version = original.rawVersion ?? (original.order == nil ? 0 : order.version)
            order.legacy = false
            if original.rawChangedAt == nil { order.changedAt = original.at }
        }
        // Current mutable names/filing cannot select an earlier original place.
        order.title = ""; order.notebook = ""; order.highlight = ""
        return order
    }
    /// Immutable copy evidence determines place; revision/existence dates cannot supply an anchor.
    static func originalAnchor(_ note: NoteIdentity, fields: FieldIndex, at: Date) -> Anchor? {
        let candidates = originals(note, fields: fields).filter { $0.at <= at }
        if let event = fields[note.id] {
            if let own = originalEvidence(event), own.at <= at { return own.anchor }
            if let date = fieldDate(event.state.values["created_at"]) {
                let matching = Set(candidates.filter { $0.at == date }.map(\.anchor))
                if matching.count == 1 { return matching.first }
            }
        }
        let dated = candidates.filter { originalOrder($0, at: at).changedAt <= at }
        let selected: [NoteOriginal]
        if let order = dated.map({ originalOrder($0, at: at) }).max() { selected = dated.filter { originalOrder($0, at: at) == order } }
        else if let latest = candidates.map(\.at).max() { selected = candidates.filter { $0.at == latest } }
        else { return nil }
        let anchors = Set(selected.map(\.anchor))
        return anchors.count == 1 ? anchors.first : nil
    }

    /// Resolve dated sibling states before pairing the winner with the reserved full anchor.
    /// A place's story can still use the returned anchor after detachment; as-of hides it.
    static func resolvedAttachments(_ data: Snapshot, at: Date) -> [Attachment] {
        resolvedAttachments(data, at: at, fields: data.fields)
    }
    static func resolvedAttachments<S: Sequence>(_ data: Snapshot, at: Date, fields: S) -> [Attachment] where S.Element == FieldEvent {
        resolvedAttachments(data, at: at, index: FieldIndex(fields, at: at))
    }
    private static func resolvedAttachments(_ data: Snapshot, at: Date, index: FieldIndex) -> [Attachment] {
        let dated = data.attachments.filter { $0.at <= at }.map { row in
            var row = row
            if let event = index[row.id] {
                let v = event.state.values
                row.removedAt = v["removed"] == "true" ? fieldDate(v["deleted_at"]) ?? event.at : nil
                row.stateVersion = Int(v["state_version"] ?? "") ?? 0
                row.stateChangedAt = fieldDate(v["state_changed_at"]) ?? (v["state_version"] == nil ? event.at : nil)
                row.stateChangeUID = v["state_change_id"] ?? ""
            } else {
                if row.stateChangedAt.map({ $0 > at }) == true { row.stateVersion = 0; row.stateChangedAt = nil; row.stateChangeUID = "" }
                if row.removedAt.map({ $0 > at }) == true { row.removedAt = nil }
            }
            return row
        }
        struct Place: Hashable { var note: String; var anchor: Anchor }
        return Dictionary(grouping: dated, by: { Place(note: $0.note, anchor: $0.anchor.firstChapter) }).values.compactMap { group in
            guard let current = group.max(by: { attachmentOrder($0) < attachmentOrder($1) }) else { return nil }
            guard Set(group.map(\.anchor)).count > 1, var reserved = group.min(by: { ($0.at, $0.id) < ($1.at, $1.id) }) else { return current }
            reserved.removedAt = current.removedAt; reserved.stateVersion = current.stateVersion
            reserved.stateChangedAt = current.stateChangedAt; reserved.stateChangeUID = current.stateChangeUID
            return reserved
        }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }
    static func pageState(_ data: Snapshot, reference: Reference, at: Date) -> PageState {
        var page = PageState()
        let fields = FieldIndex(data.fields, at: at), births = noteBirths(data, fields: fields)
        let graph = data.marks.filter { $0.at <= at }
        for rows in Dictionary(grouping: graph, by: \.mark).values {
            guard let head = markHeads(rows).first, reference.contains(head.snapshot.anchor) else { continue }
            let state = markState(head, graph: graph, meanings: data.meanings)
            if !state.removed { page.marks.append(state) }
        }
        let attachments = resolvedAttachments(data, at: at, index: fields)
        page.attachments = attachments
        let attachedNotes = Dictionary(grouping: attachments.filter { $0.removedAt == nil && reference.contains($0.anchor) }, by: \.note)
        let revisions = Dictionary(grouping: data.revisions.filter { $0.at <= at }, by: \.note)
        for var note in data.notes where (births[note.id] ?? note.at) <= at {
            let original = originalAnchor(note, fields: fields, at: at)
            let attached = attachedNotes[note.id]?.first
            guard original.map(reference.contains) == true || attached != nil else { continue }
            let lifecycle = fields[note.id]?.state
            let legacy = originals(note, fields: fields).filter { $0.at <= at && originalOrder($0, at: at).changedAt <= at }.map { originalOrder($0, at: at) }.max()
            let legacyRemoval = legacy?.removedAt
            let removed = lifecycle?.values["removed"] == "true" || (lifecycle == nil && legacyRemoval != nil)
            note.removedAt = removed ? fieldDate(lifecycle?.values["deleted_at"]) ?? legacyRemoval ?? fields[note.id]?.at : nil
            note.title = lifecycle?.values["title"] ?? ""
            note.notebook = lifecycle?.values["notebook_id"].flatMap { $0.isEmpty ? nil : $0 }
            note.highlight = lifecycle?.values["highlight_id"].flatMap { $0.isEmpty ? nil : $0 }
            note.originalAnchorKnown = original != nil
            note.anchor = original ?? attached!.anchor
            if original == nil { page.unavailable.append("Earlier original note place unavailable") }
            if lifecycle == nil { page.unavailable.append("Earlier note title and lifecycle unavailable") }
            else if lifecycle?.values["state_version"] == nil { page.unavailable.append("Earlier ordered note lifecycle unavailable") }
            if !removed, let head = noteHeads(revisions[note.id] ?? []).first {
                note.at = births[note.id] ?? note.at
                page.notes.append((note, head))
            }
        }
        for var place in data.places where place.at <= at {
            if place.kind == "leaf", let raw = fields[place.id]?.state.values["anchor"],
               let anchor = try? JSONDecoder().decode(Anchor.self, from: Data(raw.utf8)) { place.anchor = anchor }
            guard reference.contains(place.anchor) else { continue }
            if let state = fields[place.id]?.state {
                if state.values["removed"] == "true" { continue }
                place.anchor.end = Int(state.values["end"] ?? "") ?? place.anchor.end
                place.inkKind = state.values["inkKind"] ?? "free"
                place.text = state.values["text"] ?? ""; place.title = state.values["title"] ?? ""
                place.height = Double(state.values["height"] ?? "") ?? 0
                place.order = Double(state.values["order"] ?? "") ?? 0; place.folded = state.values["folded"] == "true"
                place.side = state.values["side"] ?? ""
            } else {
                if place.removedAt.map({ $0 <= at }) == true {
                    page.unavailable.append("Earlier place lifecycle unavailable")
                    continue
                }
                // Current fields are not historical evidence.
                place.text = ""; place.title = "Earlier settings unavailable"; place.folded = false; place.height = 0; place.order = 0
                place.unavailable = place.unavailable ?? "Earlier typed text and place settings unavailable"
            }
            if place.kind == "leaf", let uid = place.note {
                guard let note = data.notes.first(where: { $0.id == uid }), (births[uid] ?? note.at) <= at else { continue }
                let lifecycle = fields[uid]?.state
                let legacy = originals(note, fields: fields).filter { $0.at <= at && originalOrder($0, at: at).changedAt <= at }.map { originalOrder($0, at: at) }.max()
                if lifecycle?.values["removed"] == "true" || lifecycle == nil && legacy?.removedAt != nil { continue }
            }
            if let why = place.unavailable { page.unavailable.append(why) }
            page.places.append((place, placeState(data, place: place.id, at: at)))
        }
        page.links = unique(data.story, id: { $0.id + $0.reference.id }).compactMap { row in
            guard row.kind == "link", row.at <= at, row.reference.resource == reference.resource,
                  row.reference.book == reference.book, row.reference.chapter == reference.chapter,
                  reference.verse == nil || row.reference.verse == reference.verse else { return nil }
            guard let state = fields[row.item]?.state else { page.unavailable.append("Earlier link state unavailable"); return nil }
            guard state.values["removed"] != "true" else { return nil }
            var dated = row; dated.detail = state.values["note"] ?? ""
            return dated
        }
        page.marks.sort { ($0.version.at, $0.version.id) < ($1.version.at, $1.version.id) }
        page.notes.sort { ($0.1.at, $0.0.id) > ($1.1.at, $1.0.id) }
        page.places.sort { ($0.0.anchor.start, $0.0.order, $0.0.id) < ($1.0.anchor.start, $1.0.order, $1.0.id) }
        page.unavailable = Array(Set(page.unavailable)).sorted()
        return page
    }
    static func verseStory(_ data: Snapshot, reference: Reference) -> [StoryRow] {
        let rows = data.story.filter { row in
            guard row.reference.resource == reference.resource, row.reference.book == reference.book,
                  row.reference.chapter == reference.chapter else { return false }
            guard let asked = reference.verse, let start = row.reference.verse else { return true }
            return start <= asked && asked <= (row.endVerse ?? start)
        }.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
        return unique(rows, id: \.id)
    }
    struct PlaceDiff: Sendable {
        var target: [WritingElement]
        var added: [WritingElement]
        var removed: [WritingElement]
        var refusal: String?
        /// Computed after restoring blockers, including extras those restores expose.
        var selectiveRemovalIDs: [String] = []
    }
    static func placeDiff(_ data: Snapshot, place: String, moment: Moment, readiness: String? = nil) -> PlaceDiff {
        let target = placeState(data, place: place, at: moment.at, through: moment.id)
        let now = placeState(data, place: place, at: .distantFuture)
        let old = Set(target.map(\.id)), current = Set(now.map(\.id))
        let added = now.filter { !old.contains($0.id) }, removed = target.filter { !current.contains($0.id) }
        return PlaceDiff(target: target, added: added, removed: removed,
            refusal: readiness)
    }
    struct TextPart: Identifiable, Equatable, Sendable {
        var id: Int
        var text: String
        var kind: String
    }
    static func textDiff(before: String, after: String) -> [TextPart] {
        let old = before.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let new = after.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        // CollectionDifference avoids an unbounded quadratic LCS allocation for a 100k note.
        let diff = new.difference(from: old)
        let removed = Set(diff.removals.compactMap { if case .remove(let i, _, _) = $0 { return i }; return nil })
        let added = Set(diff.insertions.compactMap { if case .insert(let i, _, _) = $0 { return i }; return nil })
        var parts: [TextPart] = [], o = 0
        for (n, word) in new.enumerated() {
            while o < old.count && removed.contains(o) { parts.append(.init(id: parts.count, text: old[o] + " ", kind: "removed")); o += 1 }
            parts.append(.init(id: parts.count, text: word + " ", kind: added.contains(n) ? "added" : "same"))
            if !added.contains(n), o < old.count { o += 1 }
        }
        while o < old.count { parts.append(.init(id: parts.count, text: old[o] + " ", kind: "removed")); o += 1 }
        return parts
    }
}
