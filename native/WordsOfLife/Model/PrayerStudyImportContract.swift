import Foundation
import SwiftData

extension WebImport {
    enum PreviewResolution: Equatable {
        case keepLocal, replaceRecording, removeRecording, preferIncomingSpan, adoptSermonStart
        var description: String {
            switch self {
            case .keepLocal: "The local version will be kept."
            case .replaceRecording: "The imported recording will replace the local recording."
            case .removeRecording: "The recording will be removed; its choice will be retained."
            case .preferIncomingSpan: "Both span copies will be retained; the imported copy will be used."
            case .adoptSermonStart: "The archived sermon start time will be adopted; local writing will be kept."
            }
        }
    }
    struct PreviewRow: Identifiable {
        var section: String
        var uid: String
        var label: String
        var resolution: PreviewResolution? = nil
        var id: String { section + "/" + uid }
        var sectionName: String {
            switch section {
            case "sermon_recordings": return "Sermon recordings"
            case "listening_spans": return "Listening spans"
            default: return section
            }
        }
    }
    struct Preview {
        var added: [PreviewRow] = []
        var skipped: [PreviewRow] = []
        var conflicting: [PreviewRow] = []
        var canRestoreFresh = false
    }
    /// Explicit archive sections prevent an unreadable/unknown section from disappearing through
    /// a conditional cast. Older archives may omit sections; present sections must be readable.
    private static let collections: [String: Set<String>] = [
        "": ["note_attachments", "resources", "notes", "revisions", "highlights", "style_presets", "notebooks", "tags", "notebook_items", "tag_items", "bookmarks", "drafts", "saved_filters", "drawings", "review_items", "reading_log", "reading_plans", "reading_plan_skips", "memory_verses", "passage_links", "topic_studies", "topic_study_items", "study_boards", "discourse_arcs", "book_outline", "marked_words" /* w1-inductive */, "removed_highlights", "removed_highlight_items", "mark_versions", "meaning_versions", "writing_pieces", "writing_changes", "studied_words", "page_photos", "feature_use", "feature_use_started", "up_next", "writing_leaves", "sermon_recordings", "listening_spans", "reference_choices",
             // Lane own-books: books the person added (pages, never files) and an Export's own files.
             "own_books", "own_book_files"],
        "book_study": ["notes", "revisions", "highlights", "removed_highlights", "removed_highlight_items", "mark_versions", "notebook_items", "tag_items", "review_items", "places", "ink", "writing", "earlier_writing", "pieces", "piece_changes", "drafts", "leaves"],
        "legacy_writing": ["ink", "writing"], "book_study.legacy_writing": ["ink", "writing"],
        "board_writing": ["leaves", "pieces", "piece_changes"],  // lane study-board-zones
        "sermon_study": ["notes", "revisions", "notebook_items", "tag_items", "review_items", "sermons", "passages", "entries", "templates", "outlines"],
        "study_workflows": ["methods", "runs", "answers"],
        "clippings": ["collections", "cards", "comments"],
        "study_setups": ["pen_sets", "arrangements"], "handwriting": ["corrections"],
        "question_study": ["questions"], "scripture_ink": ["inks"], "commentary_reads": ["reads"], "commentary_order": ["orders"], "page_writing": ["writing", "earlier"],
        "retained_study_context": ["events"],
        "manuscripts": ["manuscripts", "revisions"], "sermon_prep": ["preps", "revisions"],  // w1-writing
        "lessons": ["lessons", "questions", "writing"],  // w1-lesson: group lessons (Lessons.swift)
        "prayer_study": ["details", "updates", "events", "hands", "revisions", "import_items", "settings"],
        "prayer_study.records": ["PrayerMetadataVersion", "PrayerAnswerEpisode", "PrayerAnswerRevision", "PrayerStateChange", "PrayerEventChange", "PrayerUpdateAmendment", "PrayerPersonCard", "PrayerSessionAddition", "PrayerSchedule", "PrayerNamedView", "PrayerSharingPermission", "PrayerHandAlias", "PrayerPassageAttachment", "PrayerRequestRedirect", "PrayerWritingDraft", "PrayerDisclosureBoundary", "PrayerSharedReading", "PrayerReminderPolicy"]
    ]
    private static func indexedRows(_ archive: [String: Any]) throws -> [String: [String: [String: Any]]] {
        var result: [String: [String: [String: Any]]] = [:]
        func identity(_ row: [String: Any], key: String) throws -> String {
            func text(_ field: String) throws -> String {
                guard let value = row[field] as? String, !value.isEmpty else { throw StudyActions.Problem.message("A \(key) record needs its \(field)") }
                return value
            }
            let fields: [String]
            switch key {
            case "topic_study_items":
                guard let number = row["position"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite, number.doubleValue == Double(number.intValue), number.intValue >= 0 else { throw StudyActions.Problem.message("A topic study item needs its position") }
                let position = number.intValue
                guard let kind = row["kind"] as? String, let locatorFields = StudyItem.identity[kind],
                      let rawLocator = row["locator"] as? String,
                      let locator = try? JSONSerialization.jsonObject(with: Data(rawLocator.utf8)) as? [String: Any],
                      locatorFields.allSatisfy({ field in
                          if let text = locator[field] as? String { return !text.isEmpty }
                          if let number = locator[field] as? NSNumber { return CFGetTypeID(number) != CFBooleanGetTypeID() && number.doubleValue.isFinite }
                          return false
                      }), let rawSnapshot = row["snapshot"] as? String,
                      (try? JSONSerialization.jsonObject(with: Data(rawSnapshot.utf8))) is [String: Any] else {
                    throw StudyActions.Problem.message("A topic study item's locator or saved words cannot be read")
                }
                return TopicStudies.json([try text("study_id"), String(position)])
            case "feature_use_started": fields = ["device_id"]
            case "up_next": fields = ["uid", "device"]
            case "places": fields = ["book"]
            case "notebook_items": fields = ["item_type", "item_id", "notebook_id"]
            case "tag_items": fields = ["item_type", "item_id", "tag_id"]
            case "review_items": fields = ["item_type", "item_id"]
            default: fields = ["id"]
            }
            let values = try fields.map(text)
            // Preview consumers use the archive's ID verbatim. Only compound keys
            // need JSON encoding to distinguish components containing separators.
            return values.count == 1 ? values[0] : TopicStudies.json(values)
        }
        func visit(_ object: [String: Any], path: String) throws {
            for (key, value) in object {
                let name = path.isEmpty ? key : path + "." + key
                if collections[path]?.contains(key) == true {
                    guard let rows = value as? [[String: Any]] else { throw StudyActions.Problem.message("The \(name) section is not a record list") }
                    let canonical = ["sermon_recordings", "listening_spans"].contains(name)
                        ? try SermonRecordingArchive.canonicalRows(rows, recordings: name == "sermon_recordings") : rows
                    for row in canonical {
                        let uid = try identity(row, key: key)
                        if key == "notes" { _ = try NoteRows.checkedState(row) }
                        guard result[name]?[uid] == nil else { throw StudyActions.Problem.message("The \(name) section has a duplicate record identity") }
                        result[name, default: [:]][uid] = row
                    }
                } else if collections[name] != nil {
                    guard let nested = value as? [String: Any] else { throw StudyActions.Problem.message("The \(name) section cannot be read") }
                    try visit(nested, path: name)
                } else if path == "handwriting" && key == "read" {
                    // Recognized text is derived per device; only the user's corrections restore.
                    guard value is [String: String] else { throw StudyActions.Problem.message("The derived handwriting section cannot be read") }
                } else if (path.isEmpty && ["schema_version", "topic_studies_version"].contains(key)) || (!path.isEmpty && ["version", "schema_revision"].contains(key)) {
                    let supported = key == "schema_version" ? 1...8 : (key == "schema_revision" ? 1...2 : 1...1)
                    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                          number.doubleValue == Double(number.intValue), supported.contains(number.intValue) else { throw StudyActions.Problem.message("The \(name) version is not supported") }
                } else if path.isEmpty && key == "exported_at" {
                    guard date(value) != nil else { throw StudyActions.Problem.message("The backup timestamp cannot be read") }
                } else {
                    throw StudyActions.Problem.message("The \(name) section is not supported for a verified restore")
                }
            }
        }
        try visit(archive, path: "")
        return result
    }
    static func preview(_ data: Data, context: ModelContext) throws -> Preview {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["schema_version"] as? Int, (1...8).contains(version) else { throw StudyActions.Problem.message("Choose a Words of Life study export") }
        let existing = try indexedRows(StudyExport.build(context)), incoming = try indexedRows(object)
        var preview = Preview()
        preview.canRestoreFresh = try freshRestoreIsEmpty(context)
        // `resources` is an export manifest, emitted even for an empty study, not saved
        // records. Ignore it in preview counts; validation/restore still checks it.
        // Real singleton records (such as prayer settings) use the ordinary comparison.
        for section in incoming.keys.sorted() where section != "resources" {
            for uid in (incoming[section] ?? [:]).keys.sorted() {
                let row = incoming[section]![uid]!
                let label = row["title"] as? String ?? row["name"] as? String ?? row["label"] as? String ?? String(uid.prefix(32))
                var item = PreviewRow(section: section, uid: uid, label: label)
                if var saved = existing[section]?[uid] {
                    // A note revision never changes. An archive from before `merges` were exported
                    // (2026-10-15) says nothing about them, so its revision is the one here whatever
                    // they are; compared with the export's `[]`, every revision showed as Conflicting.
                    if revisionSections.contains(section), row["merges"] == nil { saved["merges"] = nil }
                    // Older notes carry no ordered Trash/Restore state; their deleted_at still compares.
                    if ["notes", "book_study.notes", "sermon_study.notes"].contains(section) {
                        for field in ["state_version", "state_changed_at", "state_change_id", "state_deleted"] where row[field] == nil { saved[field] = nil }
                    }
                    // A place from before Finished (lane Lib, 2026-10-18) says nothing about it either.
                    if section == "book_study.places" { for field in ["finished_at", "reopened_at"] where row[field] == nil { saved[field] = nil } }
                    if ["highlights", "removed_highlights", "book_study.highlights", "book_study.removed_highlights"].contains(section), row["meaning"] == nil { saved["meaning"] = nil }
                    // A plan from before reading days (lane Plan reading days) says nothing about them.
                    if section == "reading_plans" { for field in ["reading_days", "reading_days_from"] where row[field] == nil { saved[field] = nil } }
                    // w1-doctrine: a topic study from before summaries and headings says nothing about them.
                    if section == "topic_studies" { for field in ["summary", "headings"] where row[field] == nil { saved[field] = nil } }
                    let a = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
                    let b = try JSONSerialization.data(withJSONObject: saved, options: [.sortedKeys])
                    if a == b { preview.skipped.append(item) }
                    else {
                        if ["sermon_recordings", "listening_spans"].contains(section) {
                            item.resolution = try SermonRecordingArchive.previewResolution(incoming: row, saved: saved, recordings: section == "sermon_recordings")
                        } else if section == "sermon_study.sermons", date(saved["started_at"]) == nil, date(row["started_at"]) != nil {
                            item.resolution = .adoptSermonStart
                        } else { item.resolution = .keepLocal }
                        preview.conflicting.append(item)
                    }
                } else { preview.added.append(item) }
            }
        }
        return preview
    }
    /// Where note revisions are in an archive: the Bible's, books' and sermons' (not prayers').
    static let revisionSections: Set<String> = ["revisions", "book_study.revisions", "sermon_study.revisions"]

    /// Reference chapters and automatic, mergeable usage metadata do not occupy a study.
    static func freshRestoreIsEmpty(_ context: ModelContext) throws -> Bool {
        func occupied<T: PersistentModel>(_ type: T.Type) throws -> Bool { try context.fetchCount(FetchDescriptor<T>()) > 0 }
        for type in StudySchema.models where ObjectIdentifier(type) != ObjectIdentifier(SourceChapter.self)
            && ObjectIdentifier(type) != ObjectIdentifier(FeatureUse.self) {
            if try occupied(type) { return false }
        }
        return true
    }

    static func verifyRestored(_ data: Data, context: ModelContext) throws {
        guard let expected = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw StudyActions.Problem.message("The backup cannot be read") }
        let wanted = try indexedRows(expected), restored = try indexedRows(StudyExport.build(context))
        let revisionNote = Dictionary(try context.fetch(FetchDescriptor<NoteRevision>()).map { ($0.uid, $0.noteUID) }, uniquingKeysWith: { a, _ in a })
        for (section, rows) in wanted {
            // An Export's own book files come back as the books' files, never as exported rows (lane own-books).
            if section == "own_book_files" {
                let actions = StudyActions(context: context)
                for row in rows.values where actions.ownBookFile(row["book"] as? String ?? "")?.sha256 != row["sha"] as? String {
                    throw StudyActions.Problem.message("The fresh restore did not retain a book's file; nothing was imported")
                }
                continue
            }
            for (uid, row) in rows {
                guard let saved = restored[section]?[uid] else { throw StudyActions.Problem.message("The fresh restore did not retain a \(section) record; nothing was imported") }
                for (field, given) in row {
                    // Usage merges monotonically with this device's automatic records, including
                    // an idle counting-start marker. Verify the identity fields as usual.
                    if section == "feature_use" {
                        if field == "count", let expected = given as? Int, let actual = saved[field] as? Int, actual >= expected { continue }
                        if field == "updated_at" { continue }
                    }
                    if section == "feature_use_started", field == "started_at",
                       let expected = date(given), let actual = date(saved[field]), actual <= expected { continue }
                    // A revision's merges as the restore keeps them (`keptMerges`): one naming itself
                    // or another note's revision was never true of this note.
                    let value = revisionSections.contains(section) && field == "merges"
                        ? keptMerges(given, of: uid, note: row["note_id"] as? String ?? "", revisionNote: revisionNote) : given
                    guard let actual = saved[field], try sameRestoredValue(value, actual, field: field) else {
                        throw StudyActions.Problem.message("The fresh restore did not retain \(section).\(field); nothing was imported")
                    }
                }
            }
        }
    }
    static func validateRestoreSections(_ data: Data) throws {
        guard let archive = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw StudyActions.Problem.message("The backup cannot be read") }
        _ = try indexedRows(archive)
    }
    private static func sameRestoredValue(_ expected: Any, _ actual: Any, field: String) throws -> Bool {
        // Dates and encoded JSON may be serialized differently without changing their contents.
        if field.hasSuffix("_at") || ["at", "day_start", "day_end"].contains(field),
           let a = date(expected), let b = date(actual) { return abs(a.timeIntervalSince(b)) < 0.001 }
        let jsonFields: Set<String> = ["locator", "snapshot", "data", "outline", "strokes", "pens", "setup", "definition", "tracks"]
        if field.hasSuffix("_json") || jsonFields.contains(field), let a = expected as? String, let b = actual as? String {
            // Empty strings are allowed for old atomic fields and outline-less questions.
            if a == b { return true }
            guard let x = try? JSONSerialization.jsonObject(with: Data(a.utf8), options: [.fragmentsAllowed]),
                  let y = try? JSONSerialization.jsonObject(with: Data(b.utf8), options: [.fragmentsAllowed]) else { return false }
            return try canonicalRestoreValue(x) == canonicalRestoreValue(y)
        }
        return try canonicalRestoreValue(expected) == canonicalRestoreValue(actual)
    }
    private static func canonicalRestoreValue(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
    }
}
