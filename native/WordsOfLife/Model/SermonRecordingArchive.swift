import Foundation
import SwiftData

@MainActor
enum SermonRecordingArchive {
    static func recordingRow(_ r: SermonRecording) -> [String: Any] {
        ["id": r.uid, "session_id": r.sessionUID, "choice_json": r.choiceJSON,
         "created_at": StudyExport.iso(r.createdAt), "updated_at": StudyExport.iso(r.updatedAt), "removed_at": StudyExport.iso(r.removedAt),
         "created_at_reference": r.createdAt.timeIntervalSinceReferenceDate, "updated_at_reference": r.updatedAt.timeIntervalSinceReferenceDate,
         "removed_at_reference": r.removedAt.map { $0.timeIntervalSinceReferenceDate as Any } ?? NSNull()]
    }
    static func spanRow(_ r: ListeningSpan) -> [String: Any] {
        ["id": r.uid, "session_id": r.sessionUID, "recording_id": r.recordingUID, "edge": r.edge, "span_id": r.spanUID,
         "at": StudyExport.iso(r.at), "at_reference": r.at.timeIntervalSinceReferenceDate, "seconds": r.seconds, "rate": r.rate, "device": r.device]
    }
    static func key(_ row: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
    }
    static func uniqueRecordings(_ rows: [SermonRecording]) -> [SermonRecording] {
        Dictionary(grouping: rows, by: \.uid).values.compactMap(SermonRecordings.current).sorted { $0.uid < $1.uid }
    }
    static func uniqueSpans(_ rows: [ListeningSpan]) -> [ListeningSpan] {
        Dictionary(grouping: rows, by: \.uid).values.compactMap { $0.min { key(spanRow($0)) < key(spanRow($1)) } }.sorted { $0.uid < $1.uid }
    }
    static func readRecording(_ r: [String: Any]) throws -> SermonRecording {
        guard let uid = r["id"] as? String, !uid.isEmpty, let session = r["session_id"] as? String, !session.isEmpty,
              let json = r["choice_json"] as? String, let created = preciseDate(r, "created_at"), let updated = preciseDate(r, "updated_at") else {
            throw StudyActions.Problem.message("A sermon recording cannot be read")
        }
        let row = SermonRecording(sessionUID: session, choiceJSON: try SermonRecordings.encode(SermonRecordings.decode(json)))
        row.uid = uid; row.createdAt = created; row.updatedAt = updated
        if let removed = r["removed_at"], !(removed is NSNull) {
            guard let date = preciseDate(r, "removed_at") else { throw StudyActions.Problem.message("A recording's removal cannot be read") }
            row.removedAt = date
        }
        return row
    }
    static func readSpan(_ r: [String: Any]) throws -> ListeningSpan {
        guard let uid = r["id"] as? String, !uid.isEmpty, let session = r["session_id"] as? String, !session.isEmpty,
              let recording = r["recording_id"] as? String, !recording.isEmpty,
              let edge = r["edge"] as? String, ["start", "end"].contains(edge),
              let span = r["span_id"] as? String, !span.isEmpty, edge != "start" || uid == span,
              let at = preciseDate(r, "at"), let seconds = finite(r["seconds"]), seconds >= 0,
              let rate = finite(r["rate"]), rate > 0, let device = r["device"] as? String else {
            throw StudyActions.Problem.message("A listening span cannot be read")
        }
        return ListeningSpan(uid: uid, sessionUID: session, recordingUID: recording, edge: edge, spanUID: span,
                             at: at, seconds: seconds, rate: rate, device: device)
    }
    // ISO strings remain readable; Date's exact reference-epoch doubles preserve submillisecond
    // ordering too. A newer removal must not become older than a local live row on import.
    static func preciseDate(_ row: [String: Any], _ field: String) -> Date? {
        if let raw = row[field + "_reference"], !(raw is NSNull) {
            return finite(raw).map { Date(timeIntervalSinceReferenceDate: $0) }
        }
        return WebImport.date(row[field])
    }
    static func finite(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }
    static func canonicalRows(_ rows: [[String: Any]], recordings: Bool) throws -> [[String: Any]] {
        if recordings { return uniqueRecordings(try rows.map(readRecording)).map(recordingRow) }
        return uniqueSpans(try rows.map(readSpan)).map(spanRow)
    }
    /// Use exactly the importer's whole-row winner, including equal-date removal ties.
    static func previewResolution(incoming: [String: Any], saved: [String: Any], recordings: Bool) throws -> WebImport.PreviewResolution {
        if recordings {
            let row = try readRecording(incoming), local = try readRecording(saved)
            guard SermonRecordings.precedes(row, local) else { return .keepLocal }
            return row.removedAt == nil ? .replaceRecording : .removeRecording
        }
        return try key(spanRow(readSpan(incoming))) < key(spanRow(readSpan(saved))) ? .preferIncomingSpan : .keepLocal
    }
}

extension SermonRecordings {
    struct ImportCounts: Equatable {
        var recordings = 0
        var spans = 0
    }
    @MainActor
    @discardableResult
    static func importRows(recordings: [[String: Any]], spans: [[String: Any]], context: ModelContext) throws -> ImportCounts {
        // Validate every incoming row before changing anything. Native merge uses the same whole
        // row selection as reads/export; a stale live copy never resurrects a removal.
        let incoming = try recordings.map(SermonRecordingArchive.readRecording)
        let edges = try spans.map(SermonRecordingArchive.readSpan)
        var saved = Dictionary(grouping: try context.fetch(FetchDescriptor<SermonRecording>()), by: \.uid)
        var savedSpans = Dictionary(grouping: try context.fetch(FetchDescriptor<ListeningSpan>()), by: \.uid)
        var added = ImportCounts()
        for row in SermonRecordingArchive.uniqueRecordings(incoming) {
            if let current = current(saved[row.uid] ?? []), !precedes(row, current) { continue }
            context.insert(row); saved[row.uid, default: []].append(row); added.recordings += 1
        }
        for row in SermonRecordingArchive.uniqueSpans(edges) {
            let copies = savedSpans[row.uid] ?? []
            let key = SermonRecordingArchive.key(SermonRecordingArchive.spanRow(row))
            if copies.contains(where: { SermonRecordingArchive.key(SermonRecordingArchive.spanRow($0)) <= key }) { continue }
            // Even a conflicting immutable row is not edited: retain both and resolve identically.
            context.insert(row); savedSpans[row.uid, default: []].append(row); added.spans += 1
        }
        return added
    }
}
