import Foundation
import MetricKit

/// Crash and hang reports from iPhone and iPad, kept where you can reach them: iOS hands
/// MetricKit's diagnostic payloads to the app (on the next launch after a crash, about once a
/// day), and they are written as JSON to Documents/Diagnostics, which Finder's file sharing shows.
/// On the Mac the system's own reports are in ~/Library/Logs/DiagnosticReports. The newest 30 are kept.
final class Diagnostics: NSObject, MXMetricManagerSubscriber {
    static let shared = Diagnostics()
    static let keep = 30

    static var folder: URL { URL.documentsDirectory.appending(path: "Diagnostics", directoryHint: .isDirectory) }

    func start() {
        MXMetricManager.shared.add(self)
        // Reports that arrived while the app wasn't listening.
        didReceive(MXMetricManager.shared.pastDiagnosticPayloads)
        didReceive(MXMetricManager.shared.pastPayloads)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard !payloads.isEmpty else { return }
        let items = payloads.map { (end: $0.timeStampEnd, data: $0.jsonRepresentation()) }
        persist(items, prefix: "diagnostic-")
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        guard !payloads.isEmpty else { return }
        let items = payloads.map { (end: $0.timeStampEnd, data: $0.jsonRepresentation()) }
        persist(items, prefix: "metric-")
    }

    private func persist(_ items: [(end: Date, data: Data)], prefix: String) {
        let folder = Self.folder
        let deviceTag = "\(Device.isPhone ? "iphone" : "ipad")-\(Device.id.prefix(8))"
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let remote = FileManager.default.url(forUbiquityContainerIdentifier: ReferenceSync.containerID)?
                .appending(path: "Timing", directoryHint: .isDirectory)
            if let remote { try? FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true) }
            let stamp = ISO8601DateFormatter()
            for item in items {
                let ts = stamp.string(from: item.end).replacingOccurrences(of: ":", with: "-")
                let localName = "\(prefix)\(ts).json"
                try? item.data.write(to: folder.appending(path: localName), options: .atomic)
                if let remote {
                    let remoteName = "\(deviceTag)-\(localName)"
                    try? item.data.write(to: remote.appending(path: remoteName), options: .atomic)
                }
            }
            Self.prune(folder, prefix: prefix)
            if let remote { Self.prune(remote, prefix: "\(deviceTag)-\(prefix)") }
        }
    }

    /// Keeps the newest `keep` reports (their names sort by time).
    static func prune(_ folder: URL, prefix: String = "diagnostic-") {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted()
        for name in names.dropLast(keep) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }
}
