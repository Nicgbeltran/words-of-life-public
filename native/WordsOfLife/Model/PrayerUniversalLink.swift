import Foundation

/// Background NFC delivers a browsing-web activity for an associated HTTPS domain.
/// Trust comes from the signed app configuration, never a host supplied in a tag.
enum PrayerUniversalLink {
    static var configuredHost: String? {
        host(Bundle.main.object(forInfoDictionaryKey: "PrayerUniversalLinkHost") as? String)
    }
    static func host(_ value: String?) -> String? {
        guard let value, value.contains("."), value.count <= 253,
              value.range(of: #"^[a-zA-Z0-9]+(?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?$"#, options: .regularExpression) != nil,
              value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")
              }) else { return nil }
        return value.lowercased()
    }
    static func url(for route: PrayerSystemRoute, host suppliedHost: String?) -> URL? {
        guard [.open, .add, .update].contains(route), let host = host(suppliedHost) else { return nil }
        return URL(string: "https://" + host + "/prayer/" + route.rawValue)
    }
    static func parse(_ url: URL, host suppliedHost: String?) -> PrayerSystemRoute? {
        guard let trusted = host(suppliedHost), let p = URLComponents(url: url, resolvingAgainstBaseURL: false),
              p.scheme?.lowercased() == "https", p.host?.lowercased() == trusted,
              p.user == nil, p.password == nil, p.port == nil, p.query == nil, p.fragment == nil,
              p.path == p.percentEncodedPath, p.path.hasPrefix("/prayer/"),
              let route = PrayerSystemRoute(rawValue: String(p.path.dropFirst(8))),
              [.open, .add, .update].contains(route) else { return nil }
        return route
    }
}
