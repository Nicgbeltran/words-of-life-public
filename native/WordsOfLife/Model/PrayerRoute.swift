import Foundation

/// A window's Prayer destination. Opening a link supplies a filter, never a study operation.
struct PrayerRoute: Equatable {
    var personUID: String
    var personName: String?
    var needsName = true
    /// A navigation hint can offer a rename, but never overwrites the saved name by itself.
    var suggestedName: String?
    var requestUID: String?
    /// `add=1`: open the new-request form for this person once they're named (the task tracker's
    /// Add a Request and "asked for prayer"). Nothing is saved until the author saves.
    var opensAdd = false

    /// All route fields participate so replacing a backlink reloads its exact request.
    var reloadIdentity: [String?] { [personUID, personName, String(needsName), suggestedName, requestUID, String(opensAdd)] }

    var confirmedPerson: Prayers.Person? {
        guard !needsName, let name = personName.flatMap(Self.name) else { return nil }
        return Prayers.Person(uid: personUID, name: name)
    }

    func prefilling(_ request: Prayers.Request) -> Prayers.Request {
        guard let person = confirmedPerson else { return request }
        var request = request
        request.subjectKind = "person"
        request.personUID = person.uid
        request.personName = person.name
        return request
    }

    static func personUID(_ value: String) -> String? {
        try? PrayerSchema.personUID(value)
    }

    static func name(_ value: String) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 300,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return name
    }

    static func parse(_ url: URL) -> PrayerRoute? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == PassageURL.scheme, parts.host?.lowercased() == "prayer",
              parts.path.isEmpty, parts.user == nil, parts.password == nil, parts.port == nil,
              parts.fragment == nil, let query = parts.queryItems,
              query.allSatisfy({ ["person", "name", "request", "add"].contains($0.name) }),
              query.filter({ $0.name == "add" }).allSatisfy({ $0.value == "1" }),
              query.filter({ $0.name == "add" }).count <= 1,
              query.filter({ $0.name == "person" }).count == 1,
              query.filter({ $0.name == "name" }).count <= 1,
              query.filter({ $0.name == "request" }).count <= 1,
              let raw = query.first(where: { $0.name == "person" })?.value,
              let uid = personUID(raw) else { return nil }
        let rawName = query.first(where: { $0.name == "name" })
        if let rawName, name(rawName.value ?? "") == nil { return nil }
        let request = query.first { $0.name == "request" }
        if let request, !PrayerTaskHandoff.validPrayerUID(request.value ?? "") { return nil }
        return PrayerRoute(personUID: uid, personName: rawName.flatMap { name($0.value ?? "") }, requestUID: request?.value,
                           opensAdd: query.contains { $0.name == "add" })
    }

    /// The same route for the uid a merged person now goes by (the task tracker's roster).
    func redirected(to uid: String) -> PrayerRoute {
        guard let uid = Self.personUID(uid), uid != personUID else { return self }
        var route = self
        route.personUID = uid
        return route
    }

    /// Saved request names win over a link's hint. Unknown IDs ask once before any explicit save.
    func resolving(names: [String: String]) -> PrayerRoute {
        guard let known = names[personUID].flatMap(Self.name) else { return self }
        let hint = personName.flatMap(Self.name)
        return PrayerRoute(personUID: personUID, personName: known, needsName: false,
                           suggestedName: hint != known ? hint : nil, requestUID: requestUID, opensAdd: opensAdd)
    }

    /// A request about someone merged in the task tracker belongs to whom they became (PeopleLink).
    func matches(personUID value: String?) -> Bool {
        value.flatMap(Self.personUID).map { PeopleLink.Current.shared.current($0) } == personUID
    }

    func matches(prayerUID: String, personUID: String?) -> Bool {
        matches(personUID: personUID) && (requestUID == nil || requestUID == prayerUID)
    }

    static func taskTrackerURL(_ uid: String) -> URL? {
        personUID(uid).flatMap { URL(string: "tasktracker://person/" + $0) }
    }
}
