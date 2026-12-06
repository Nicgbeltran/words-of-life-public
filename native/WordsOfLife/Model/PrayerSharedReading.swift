import Foundation
import SwiftUI

/// Public passage references and opaque IDs only. Participants are repeated person query items;
/// no names, questions, study writing, meeting details or arbitrary return URLs cross this route.
struct SharedReadingRoute: Equatable {
    var agreementUID: String
    var personUIDs: [String]
    var passage: PassageRef?

    var url: URL? {
        guard PrayerTaskHandoff.validPrayerUID(agreementUID), !personUIDs.isEmpty,
              let people = try? personUIDs.map(PrayerSchema.personUID), Set(people).count == people.count else { return nil }
        var parts = URLComponents(); parts.scheme = PassageURL.scheme; parts.host = "shared-reading"
        parts.queryItems = [.init(name: "agreement", value: agreementUID)] + people.map { .init(name: "person", value: $0) }
        if let p = passage {
            guard PrayerRoute.name(p.book) != nil, p.chapter > 0, p.endChapter == nil, let start = p.verse, start > 0,
                  p.endVerse.map({ $0 >= start }) ?? true else { return nil }
            parts.queryItems! += [.init(name: "book", value: p.book), .init(name: "chapter", value: String(p.chapter)),
                                  .init(name: "start", value: String(start)), .init(name: "end", value: String(p.endVerse ?? start))]
        }
        guard let url = parts.url, url.absoluteString.utf8.count <= 8192 else { return nil }
        return url
    }

    static func parse(_ url: URL) -> Self? {
        guard url.absoluteString.utf8.count <= 8192, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == PassageURL.scheme, parts.host?.lowercased() == "shared-reading",
              parts.path.isEmpty, parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let query = parts.queryItems, query.allSatisfy({ ["agreement", "person", "book", "chapter", "start", "end"].contains($0.name) }) else { return nil }
        func one(_ name: String) -> String? { let items = query.filter { $0.name == name }; return items.count == 1 ? items[0].value : nil }
        guard let agreement = one("agreement"), PrayerTaskHandoff.validPrayerUID(agreement) else { return nil }
        let rawPeople = query.filter { $0.name == "person" }
        guard !rawPeople.isEmpty, rawPeople.allSatisfy({ $0.value != nil }),
              let people = try? rawPeople.map({ try PrayerSchema.personUID($0.value!) }), Set(people).count == people.count else { return nil }
        var passage: PassageRef?
        if query.contains(where: { ["book", "chapter", "start", "end"].contains($0.name) }) {
            guard let book = one("book"), PrayerRoute.name(book) != nil,
                  let chapter = one("chapter").flatMap(Int.init), chapter > 0,
                  let start = one("start").flatMap(Int.init), start > 0,
                  let end = one("end").flatMap(Int.init), end >= start else { return nil }
            passage = .init(book: book, chapter: chapter, verse: start, endVerse: end == start ? nil : end)
        }
        return Self(agreementUID: agreement, personUIDs: people, passage: passage)
    }
}

struct SharedReadingSnapshot: Identifiable, Codable, Equatable {
    var id: String
    var value: PrayerSchema.SharedReading
    var heads: Set<String>
    var route: SharedReadingRoute { .init(agreementUID: value.agreementUID, personUIDs: value.personUIDs, passage: value.passage.reference) }
}

extension StudyActions {
    func sharedReadingSnapshots() throws -> [SharedReadingSnapshot] {
        var result: [SharedReadingSnapshot] = []
        for rows in Dictionary(grouping: try prayerVersions(PrayerSharedReading.self), by: \.targetUID).values {
            let heads = try Self.prayerVersionHeads(rows)
            for row in heads {
                try PrayerSchema.validate(PrayerSharedReading.self, row.payloadJSON)
                let value = try PrayerSchema.decode(PrayerSchema.SharedReading.self, row.payloadJSON)
                result.append(.init(id: row.uid, value: value, heads: Set(heads.map(\.uid))))
            }
        }
        return result.sorted { ($0.value.agreementUID, $0.id) < ($1.value.agreementUID, $1.id) }
    }

    @discardableResult func saveReviewedSharedReading(_ value: PrayerSchema.SharedReading, library: Library,
                                                     baseUID: String?, observed: Set<String>, resolving: Bool = false,
                                                     approvedPassage: PrayerSchema.Passage? = nil) throws -> PrayerSharedReading {
        try requireHistoryNow()

        return try prayerTransaction {
            let checked = try reviewSharedReading(value, library: library, baseUID: baseUID, observed: observed,
                                                 resolving: resolving, approvedPassage: approvedPassage)
            let row = try saveSharedReading(checked, library: library, from: baseUID)
            if resolving { row.mergeUIDsJSON = try PrayerSchema.json(observed.sorted().filter { $0 != baseUID }) }
            return row
        }
    }

    func reviewSharedReading(_ value: PrayerSchema.SharedReading, library: Library, baseUID: String?,
                             observed: Set<String>, resolving: Bool = false,
                             approvedPassage: PrayerSchema.Passage? = nil) throws -> PrayerSchema.SharedReading {
        guard PrayerTaskHandoff.validPrayerUID(value.agreementUID) else { throw Problem.message("Copy the agreement ID from People") }
        var checked = value
        checked.personUIDs = try value.personUIDs.map(PrayerSchema.personUID)
        guard !checked.personUIDs.isEmpty, Set(checked.personUIDs).count == checked.personUIDs.count else { throw Problem.message("Choose each agreement participant once") }
        if let link = checked.nextMeetingURL, !Self.validSharedReadingMeetingURL(link) { throw Problem.message("Use a person, task or event link from the task tracker") }
        let heads = try prayerVersionHeads(PrayerSharedReading.self, targetUID: checked.agreementUID)
        guard Set(heads.map(\.uid)) == observed else { throw Problem.message("Shared study writing changed. Compare the new versions before saving.") }
        if heads.count > 1 && !resolving { throw Problem.message("Compare the study versions and choose to resolve those shown") }
        guard baseUID.map({ observed.contains($0) }) ?? heads.isEmpty else { throw Problem.message("Name the shared study version you reviewed") }
        try PrayerSchema.validate(PrayerSharedReading.self, PrayerSchema.json(checked))
        guard checked.passage == (try Self.validatedPrayerPassage(checked.passage.reference, library: library)) else {
            throw Problem.message("Review the current \(StudyBible.id) shared passage")
        }
        // Compare structured references and hashes, never the spelling in a text field.
        // Approval names exactly the source shown; another source refresh invalidates it.
        let changedPassage = try heads.contains {
            try PrayerSchema.decode(PrayerSchema.SharedReading.self, $0.payloadJSON).passage != checked.passage
        }
        if changedPassage && approvedPassage != checked.passage {
            throw Problem.message("Review and approve the current \(StudyBible.id) passage before changing its saved source")
        }
        return checked
    }

    nonisolated static func validSharedReadingMeetingURL(_ value: String) -> Bool {
        guard value.utf8.count <= 8192, let parts = URLComponents(string: value), parts.scheme == "slots",
              ["person", "task", "event"].contains(parts.host ?? ""), parts.user == nil, parts.password == nil,
              parts.port == nil, parts.query == nil, parts.fragment == nil else { return false }
        let uid = String(parts.path.dropFirst())
        return parts.path.hasPrefix("/") && !uid.contains("/") && PrayerTaskHandoff.validPrayerUID(uid)
            && (parts.host != "person" || PrayerRoute.personUID(uid) != nil)
    }
}

extension AppModel {
    func beginSharedReading(selection anchor: Anchor) {
        beginSharedReading(.init(book: anchor.book, chapter: anchor.chapter, verse: anchor.start,
                                 endVerse: anchor.end == anchor.start ? nil : anchor.end))
    }

    /// The selected-verse entry freezes its exact anchor before the selection bar disappears. No reader
    /// entrance calls these since lane prayer-plain (W1-54); kept as the passage-keeping path
    /// PrayerWJ2Tests covers, for a People picker if one is ever commissioned (D13).
    func beginSharedReading(_ passage: PassageRef) {
        column = .content
        sharedReadingRoute = nil; sharedReadingPassage = passage; showingSharedReading = true
    }

    /// Prayer's ⋯ › Continue reading together…: the People agreements panel with no passage chosen
    /// (since lane prayer-plain the reader has no entrance; a new link's passage is typed).
    func beginSharedReadingFromPrayer() {
        sharedReadingRoute = nil; sharedReadingPassage = nil; showingSharedReading = true
    }

    @discardableResult func openSharedReadingURL(_ url: URL) -> Bool {
        guard let route = SharedReadingRoute.parse(url) else { return false }
        do {
            let saved = try actions.sharedReadingSnapshots().filter { $0.value.agreementUID == route.agreementUID && !$0.value.removed }
            // Saved study metadata wins; a changed People hint is reviewed in the editor.
            let passage = saved.first?.value.passage.reference ?? route.passage
            if let passage {
                let current = try StudyActions.validatedPrayerPassage(passage, library: library)
                // A changed saved source opens its review panel, rather than leaving a valid
                // link with no destination. Continue/Peek still require source approval.
                if saved.first?.value.passage.sourceHash == nil || saved.first?.value.passage.sourceHash == current.sourceHash { show(passage) }
            }
            showingPrayer = false; showingToday = false
            column = .content
            sharedReadingRoute = route; sharedReadingPassage = passage; showingSharedReading = true
            return true
        } catch { problem = error.localizedDescription; return false }
    }
}
