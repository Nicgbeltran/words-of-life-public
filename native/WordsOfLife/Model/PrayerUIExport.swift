import Foundation
import CoreText
import CoreGraphics

/// A deliberate selected copy, not the restore archive and never prayer evidence.
enum PrayerUIExport {
    /// Only the worker for the currently reviewed content may publish a preview, file or print job.
    struct Preparation {
        private var generation: UInt64 = 0
        private var active: UInt64?
        var making: Bool { active != nil }
        mutating func invalidate() { generation &+= 1; active = nil }
        mutating func begin() -> UInt64 { generation &+= 1; active = generation; return generation }
        @discardableResult mutating func finish(_ token: UInt64) -> Bool {
            guard token == generation, active == token else { return false }
            active = nil; return true
        }
    }
    struct Options: Equatable {
        var body = true
        var answers = true
        var developments = true
        var revisions = false
        var events = true
        var states = true
        var membership = true
        var removed = false
        var redact = ""
    }
    struct Record: Codable, Identifiable {
        var id: String
        var title: String
        var subjectKind: String
        var personUID: String?
        var personName: String
        var category: String
        var priority: String
        var pinKind: String
        var pinValue: String
        var state: String
        var createdOn: String?
        var body: String?
        var answer: String?
        var answeredOn: String?
        var timeline: [PrayerUI.TimelineEntry]
        var selectionDays: [String]
    }
    @MainActor static func records(_ items: [PrayerItem], data: PrayerUI.Data, options: Options) -> [Record] {
        let phrases = options.redact.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        func redact(_ text: String) -> String { phrases.reduce(text) { $0.replacingOccurrences(of: $1, with: "[redacted]", options: [.caseInsensitive]) } }
        return items.map { item in
            let timeline = data.timeline(item).filter { entry in
                guard options.removed || !entry.removed else { return false }
                if entry.kind.lowercased().contains("development") { return options.developments }
                if entry.kind.hasPrefix("Request revision") { return options.revisions }
                if entry.kind.hasPrefix("Prayer recorded") { return options.events }
                if entry.kind.contains("answer") || entry.kind.contains("Answer") { return options.answers }
                return options.states
            }.map { entry in var value = entry; value.text = redact(entry.text); return value }
            return Record(id: item.id, title: redact(item.title), subjectKind: item.details?.subjectKind ?? "topic",
                          personUID: item.details?.personUID, personName: redact(item.details?.personName ?? ""),
                          category: item.details?.category ?? "", priority: item.details?.priority ?? "",
                          pinKind: item.details?.prayOnKind ?? "none", pinValue: item.details?.prayOnValue ?? "",
                          state: item.isRemoved ? "removed" : item.isAnswered ? "answered" : item.isResting ? "resting" : "active",
                          createdOn: item.details?.createdOn, body: options.body ? redact(item.details?.body ?? item.title) : nil,
                          answer: options.answers ? redact(item.answer) : nil, answeredOn: item.prayerAnsweredOn,
                          timeline: timeline, selectionDays: options.membership ? Array(Set(data.hands.filter { $0.entries.contains { $0.prayerUID == item.id } }.map(\.day))).sorted() : [])
        }
    }
    static func markdown(_ records: [Record]) -> String {
        records.map { r in
            var text = "## \(r.title)\n\nID: \(r.id)\nSubject: \(r.subjectKind) \(r.personName)\nState: \(r.state)\nCategory: \(r.category) · Priority: \(r.priority)\nCreated: \(r.createdOn ?? "Unknown day")\nPin: \(r.pinKind) \(r.pinValue)\n"
            if let uid = r.personUID { text += "Person ID: \(uid)\n" }
            if let body = r.body { text += "\n\(body)\n" }
            if let answer = r.answer { text += "\nAnswer (\(r.answeredOn ?? "Unknown day")):\n\(answer)\n" }
            for entry in r.timeline { text += "\n### \(entry.kind) · \(entry.day)\(entry.removed ? " · removed" : "")\nID: \(entry.id)\n\(entry.text)\n" }
            if !r.selectionDays.isEmpty { text += "\nOn saved selections (not prayer evidence): " + r.selectionDays.joined(separator: ", ") + "\n" }
            return text
        }.joined(separator: "\n---\n\n")
    }
    static func json(_ records: [Record]) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(records), as: UTF8.self)
    }
    static func csvCell(_ text: String) -> String {
        // Human-readable CSV must not execute spreadsheet formulas. JSON retains exact raw text.
        let guarded = ["=", "+", "-", "@"].contains(String(text.first ?? " ")) ? "'" + text : text
        return "\"" + guarded.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    static func csv(_ records: [Record]) -> String {
        "request_id,title,subject,person_id,person_name,state,created_day,answer_day,body,answer\r\n" + records.map {
            [$0.id, $0.title, $0.subjectKind, $0.personUID ?? "", $0.personName, $0.state, $0.createdOn ?? "", $0.answeredOn ?? "", $0.body ?? "", $0.answer ?? ""].map(csvCell).joined(separator: ",")
        }.joined(separator: "\r\n")
    }
    /// CoreText paginates long words without clipping. No SwiftData models cross the worker.
    static func pdf(_ text: String) throws -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else { throw CocoaError(.fileWriteUnknown) }
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attributed = NSAttributedString(string: text.isEmpty ? "No sections selected." : text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var offset = 0
        while offset < attributed.length {
            context.beginPDFPage(nil)
            let path = CGPath(rect: CGRect(x: 40, y: 40, width: 532, height: 712), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let length = CTFrameGetVisibleStringRange(frame).length
            context.endPDFPage()
            guard length > 0 else { throw CocoaError(.fileWriteUnknown) }
            offset += length
        }
        context.closePDF()
        return output as Data
    }
}

extension PrayerUIExport {
    struct Session: Codable {
        var day: String
        var candidateUID: String
        var entries: [Prayers.HandEntry]
        var prayerRecords: [PrayerUI.TimelineEntry]
        var requests: [Record]
    }
    @MainActor static func session(_ hand: Prayers.Hand, records: [Record], data: PrayerUI.Data, options: Options) -> Session {
        let selectedIDs = Set(hand.rows.compactMap { row -> String? in
            guard PrayerWU2.personUID(row) == nil, let uid = row.entry.prayerUID else { return nil }
            return data.canonicalUID(for: uid)
        })
        let selectedPeople = Set(hand.rows.compactMap(PrayerWU2.personUID))
        let phrases = options.redact.split(whereSeparator: \.isNewline).map(String.init)
        let entries = hand.rows.map { row in Prayers.HandEntry(prayerUID: row.entry.prayerUID, title: phrases.reduce(row.entry.title) { $0.replacingOccurrences(of: $1, with: "[redacted]", options: .caseInsensitive) }) }
        let events = options.events ? data.events.filter { event in
            guard event.on == hand.on, options.removed || event.isLive else { return false }
            if let uid = event.prayerUID { return selectedIDs.contains(data.canonicalUID(for: uid)) }
            return event.personUID.map(selectedPeople.contains) == true
        }.map { event in
            PrayerUI.TimelineEntry(id: event.id, kind: "Prayer recorded (\(event.evidence))", day: event.on, text: "", removed: !event.isLive,
                                   originalPrayerUID: event.prayerUID, originalPersonUID: event.personUID)
        } : []
        return Session(day: hand.on, candidateUID: hand.candidateUID, entries: entries, prayerRecords: events, requests: records)
    }
    static func sessionMarkdown(_ session: Session) -> String {
        "# Selected prayer session · \(session.day)\n\nSelection candidate: \(session.candidateUID)\n\nSaved selected cards (viewing records no prayer):\n" + session.entries.map { "- \($0.title) · ID: \($0.prayerUID ?? "Unavailable / unresolved")" }.joined(separator: "\n") + "\n\nPrayer records for this day:\n" + session.prayerRecords.map { "- \($0.id) · \($0.kind)\($0.removed ? " · removed" : "")" }.joined(separator: "\n") + "\n\n" + markdown(session.requests)
    }
    static func sessionJSON(_ session: Session) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(session), as: UTF8.self)
    }
}
