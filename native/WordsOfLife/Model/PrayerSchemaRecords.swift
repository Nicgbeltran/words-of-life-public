import Foundation
import SwiftData

/// Append-only, encrypted version graphs. UIDs refer to records, never SwiftData relationships.
/// Removal/restoration is another version; originals and concurrent branches remain recoverable.
protocol PrayerVersionRecord: PrayerRecord, PersistentModel {
    var targetUID: String { get set }
    var baseUID: String? { get set }
    var mergeUIDsJSON: String { get set }
    var payloadJSON: String { get set }
    init(uid: String, targetUID: String, baseUID: String?, payloadJSON: String, at: Date)
}

@Model
final class PrayerAnswerEpisode: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerAnswerRevision: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerStateChange: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerEventChange: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerUpdateAmendment: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerPersonCard: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerSessionAddition: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerSchedule: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerNamedView: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerSharingPermission: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerHandAlias: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerPassageAttachment: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerRequestRedirect: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerWritingDraft: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerDisclosureBoundary: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerSharedReading: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerReminderPolicy: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

@Model
final class PrayerMetadataVersion: PrayerVersionRecord {
    var uid: String = ""
    var rank: Double = 0
    var targetUID: String = ""
    var baseUID: String?
    var mergeUIDsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var payloadJSON: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), targetUID: String, baseUID: String? = nil,
         payloadJSON: String, at: Date = .now) {
        self.uid = uid; self.targetUID = targetUID; self.baseUID = baseUID
        self.payloadJSON = payloadJSON; createdAt = at; updatedAt = at
    }
}

