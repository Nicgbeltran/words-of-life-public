import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

struct PrayerSpotlightEntry: Equatable {
    var id: String
    var title: String
    var url: URL
    static func entries(generic: Bool, selected: Set<String>, people: [Prayers.Person]) -> [Self] {
        var result: [Self] = generic ? [.init(id: "prayer-open", title: "Prayer in Words of Life", url: PrayerSystemRoute.open.url)] : []
        var seen = Set<String>()
        for person in people {
            guard let uid = person.uid.flatMap(PrayerRoute.personUID), selected.contains(uid), seen.insert(uid).inserted else { continue }
            var parts = URLComponents(string: "\(PassageURL.scheme)://prayer")!
            parts.queryItems = [.init(name: "person", value: uid)]
            guard let url = parts.url else { continue }
            result.append(.init(id: "prayer-person/" + uid, title: "Prayer for " + person.name, url: url))
        }
        return result
    }
    static func route(identifier: String) -> URL? {
        if identifier == "prayer-open" { return PrayerSystemRoute.open.url }
        guard identifier.hasPrefix("prayer-person/"), let uid = PrayerRoute.personUID(String(identifier.dropFirst(14))) else { return nil }
        var parts = URLComponents(string: "\(PassageURL.scheme)://prayer")!
        parts.queryItems = [.init(name: "person", value: uid)]
        return parts.url
    }
}

@MainActor final class PrayerSpotlight {
    static let shared = PrayerSpotlight()
    static let domain = AppIdentity.prayerSpotlightDomain
    private var task: Task<Void, Never>?
    private var generation = 0
    private var last: [PrayerSpotlightEntry]?
    var failure: String?
    func reconcile(generic: Bool, selected: Set<String>, people: [Prayers.Person]) {
        let entries = PrayerSpotlightEntry.entries(generic: generic, selected: selected, people: people)
        guard entries != last || failure != nil else { return }
        last = entries; generation += 1
        let expected = generation, previous = task
        task = Task {
            await previous?.value // Serialize removal/addition so old writes cannot revive a removed name.
            guard generation == expected else { return }
            do {
                let index = CSSearchableIndex.default()
                try await index.deleteSearchableItems(withDomainIdentifiers: [Self.domain])
                let items = entries.map { entry in
                    let attributes = CSSearchableItemAttributeSet(contentType: .url)
                    attributes.title = entry.title
                    attributes.contentURL = entry.url
                    let item = CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: Self.domain, attributeSet: attributes)
                    item.expirationDate = .distantFuture
                    return item
                }
                if !items.isEmpty { try await index.indexSearchableItems(items) }
                failure = nil
            } catch { failure = "Spotlight could not update its navigation items. Reopen Privacy Destinations to retry." }
        }
    }
}
