import Foundation

extension Prayers {
    /// Each value is one encrypted CloudKit field. Separate UID/name or kind/value fields are
    /// compatibility mirrors; field-wise CloudKit merging cannot synthesize a new tuple here.
    struct AssociationValue: Codable, Equatable { var clock: Double; var subjectKind: String; var personUID: String?; var personName: String }
    struct ScheduleValue: Codable, Equatable { var clock: Double; var kind: String; var value: String }
    struct RequesterValue: Codable, Equatable { var clock: Double; var personUID: String?; var name: String }
    static func atomicJSON<T: Encodable>(_ value: T) -> String { (try? PrayerSchema.json(value)) ?? "" }
    @MainActor static func associationValue(_ row: PrayerDetails) -> AssociationValue {
        var value = (try? PrayerSchema.decode(AssociationValue.self, row.associationJSON))
            ?? AssociationValue(clock: row.updatedAt.timeIntervalSince1970, subjectKind: row.subjectKind, personUID: row.personUID, personName: row.personName)
        value.personUID = value.personUID.flatMap { try? PrayerSchema.personUID($0) }
        return value
    }
    @MainActor static func scheduleValue(_ row: PrayerDetails) -> ScheduleValue {
        (try? PrayerSchema.decode(ScheduleValue.self, row.scheduleJSON))
            ?? ScheduleValue(clock: row.updatedAt.timeIntervalSince1970, kind: row.prayOnKind, value: row.prayOnValue)
    }
    @MainActor static func requesterValue(_ row: PrayerDetails) -> RequesterValue {
        var value = (try? PrayerSchema.decode(RequesterValue.self, row.requesterJSON))
            ?? RequesterValue(clock: row.updatedAt.timeIntervalSince1970, personUID: row.requestedByUID, name: row.requestedByName)
        value.personUID = value.personUID.flatMap { try? PrayerSchema.personUID($0) }
        return value
    }
    @MainActor static func validateAtomicValues(_ row: PrayerDetails) throws {
        if !row.associationJSON.isEmpty {
            let p = try PrayerSchema.decode(AssociationValue.self, row.associationJSON)
            try PrayerSchema.check(p.clock.isFinite && Prayers.subjects.contains(p.subjectKind) && p.personName.count <= 300, "The saved person association cannot be read")
            if let uid = p.personUID { _ = try PrayerSchema.personUID(uid) }
        }
        if !row.scheduleJSON.isEmpty {
            let p = try PrayerSchema.decode(ScheduleValue.self, row.scheduleJSON)
            try PrayerSchema.check(p.clock.isFinite && ["none", "weekday", "date"].contains(p.kind), "The saved schedule cannot be read")
            if p.kind == "date" { try StudyActions.checkPrayerDay(p.value) }
            if p.kind == "weekday" { try PrayerSchema.check(Prayers.weekdays.contains(p.value), "The saved weekday is invalid") }
        }
        if !row.requesterJSON.isEmpty {
            let p = try PrayerSchema.decode(RequesterValue.self, row.requesterJSON)
            try PrayerSchema.check(p.clock.isFinite && p.name.count <= 300, "The saved requester cannot be read")
            if let uid = p.personUID { _ = try PrayerSchema.personUID(uid) }
        }
    }
}
