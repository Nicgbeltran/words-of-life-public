import Foundation

/// Collects only host-selected representations. Exact duplicates are removed without
/// choosing URL instead of text; additional selected links remain in the review body.
struct SharedPrayerSelection {
    private(set) var words: [String] = []
    private(set) var sources: [URL] = []
    mutating func addText(_ text: String?) {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !words.contains(text) else { return }
        words.append(text)
    }
    mutating func addTextItem(_ item: NSSecureCoding?) {
        if let text = item as? String { addText(text) }
        else if let text = item as? NSAttributedString { addText(text.string) }
        else if let data = item as? Data { addText(String(data: data, encoding: .utf8)) }
    }
    mutating func addURLItem(_ item: NSSecureCoding?) {
        let url: URL?
        if let value = item as? URL { url = value }
        else if let value = item as? String { url = URL(string: value) }
        else if let data = item as? Data, let text = String(data: data, encoding: .utf8) { url = URL(string: text) }
        else { url = nil }
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.absoluteString.count <= 8_192,
              !sources.contains(url) else { return }
        sources.append(url)
    }
    func intake() throws -> SharedPrayerIntake {
        guard !words.isEmpty || !sources.isEmpty else {
            throw NSError(domain: "PrayerShare", code: 1, userInfo: [NSLocalizedDescriptionKey: "Select text or an http/https link to share."])
        }
        var parts = words
        let extra = sources.dropFirst().map(\.absoluteString).filter { !words.contains($0) }
        if !extra.isEmpty { parts.append("Additional shared links:\n" + extra.joined(separator: "\n")) }
        let text = parts.joined(separator: "\n\n")
        guard text.count <= 100_000 else { throw NSError(domain: "PrayerShare", code: 3, userInfo: [NSLocalizedDescriptionKey: "Share at most 100,000 characters."]) }
        return SharedPrayerIntake(text: text, sourceURL: sources.first)
    }
}

/// Kept wire-compatible with PrayerCaptureDraft; the extension links no study models.
struct SharedPrayerIntake: Codable {
    var id = UUID()
    var text: String
    var sourceURL: URL?
    var updating = false
    func write(in folder: URL) throws {
        guard text.count <= 100_000 else { throw NSError(domain: "PrayerShare", code: 3, userInfo: [NSLocalizedDescriptionKey: "Share at most 100,000 characters."]) }
        if let sourceURL {
            guard ["http", "https"].contains(sourceURL.scheme?.lowercased() ?? ""), sourceURL.host != nil,
                  sourceURL.user == nil, sourceURL.password == nil, sourceURL.absoluteString.count <= 8_192 else { throw NSError(domain: "PrayerShare", code: 4) }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: folder.appending(path: id.uuidString + ".json"), options: .atomic)
    }
}
