import Foundation
import Observation

/// Private Mac-only, explicit import session. Python parses selected source files; all study
/// mutations run through native checked ops. Daily prayer never invokes Python.
@MainActor @Observable
final class PrayerImportReview {
    var source: URL?
    var output: URL?
    var manifest: [String: Any] = [:]
    var names: [[String: Any]] = [] { didSet { needsCheck = true } }
    var dates: [[String: Any]] = [] { didSet { needsCheck = true } }
    var requestPathAliases: [String: String] = [:] { didSet { needsCheck = true } }
    var working = false
    var problem: String?
    var result: String?
    var updateChoices: [String: [String: Int]] = [:] { didSet { needsCheck = true } }
    var reviewTokens: [String: String] = [:]
    var acceptMetadata: [String: Bool] = [:]
    var needsCheck = true
    var currentWords: [String: String] = [:]
    var currentUpdates: [String: String] = [:]
    struct HandPreview {
        var entries: [String]
        var provenance: String
    }
    var currentHands: [String: [HandPreview]] = [:]

    var pending: [String] { manifest["pending"] as? [String] ?? [] }
    var counts: [String: Int] { (manifest["counts"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Int } }
    var revisions: [[String: Any]] { manifest["revisions"] as? [[String: Any]] ?? [] }
    var unresolved: [[String: Any]] { manifest["unresolved"] as? [[String: Any]] ?? [] }
    var canApply: Bool { !working && !needsCheck && problem == nil && pending.isEmpty && !manifest.isEmpty }

    /// Stable per explicitly selected source, with a descriptor for resuming older sessions.
    static func sessionDirectory(source: URL, root: URL) throws -> URL {
        let source = source.standardizedFileURL.resolvingSymlinksInPath()
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for folder in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let descriptor = folder.appending(path: "session.json")
            if let data = try? Data(contentsOf: descriptor),
               let row = try? JSONSerialization.jsonObject(with: data) as? [String: String], row["source"] == source.path {
                // Enumeration may expand /var or /tmp to /private even though URL
                // normalization and the newly created session use their shorter spelling.
                return folder.standardizedFileURL.resolvingSymlinksInPath()
            }
        }
        let folder = root.appending(path: ClaudeOps.prayerDigest(source.path), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["source": source.path]).write(to: folder.appending(path: "session.json"), options: .atomic)
        return folder
    }

    func choose(_ url: URL, output: URL, model: AppModel? = nil) async {
        source = url; self.output = output
        needsCheck = true; manifest = [:]; acceptMetadata = [:]; updateChoices = [:]
        await refresh(model: model)
    }

    func refresh(saveChoices: Bool = false, model: AppModel? = nil) async {
        #if os(macOS)
        guard let source, let output, !working else { return }
        working = true; problem = nil; result = nil; reviewTokens = [:]
        needsCheck = true
        defer { working = false }
        do {
            if saveChoices {
                try write(["version": 1, "names": names, "requestPathAliases": requestPathAliases], to: output.appending(path: "names.json"))
                try write(["version": 1, "dates": dates], to: output.appending(path: "dates.json"))
            }
            if let model {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                let receipts = Self.receiptSnapshot(model)
                let path = output.appending(path: "native-receipts.json")
                try write(receipts, to: path)
                _ = try await Self.python("print(json.dumps(p.reconcile_native_receipts(sys.argv[2],p.load_json(p.Path(sys.argv[2])/'names.json',{}),p.load_json(sys.argv[3]))))", arguments: [output.path, path.path])
            }
            let data = try await Self.parse(source: source, output: output)
            guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any], value["version"] as? Int == 1 else {
                throw StudyActions.Problem.message("Unsupported prayer review format")
            }
            manifest = value
            requestPathAliases = (value["names"] as? [String: Any])?["requestPathAliases"] as? [String: String] ?? [:]
            names = (value["names"] as? [String: Any])?["names"] as? [[String: Any]] ?? []
            names = names.flatMap { row -> [[String: Any]] in
                let paths = row["paths"] as? [String] ?? []
                if paths.count <= 1 { return [row] }
                return paths.map { path in var copy = row; copy["paths"] = [path]; return copy }
            }
            dates = (value["dates"] as? [String: Any])?["dates"] as? [[String: Any]] ?? []
            if let model { loadSnapshot(model) }
            needsCheck = false
        } catch { problem = error.localizedDescription }
        #endif
    }

    func loadSnapshot(_ model: AppModel) {
        // All fetches occur at refresh/mutation boundaries, never from the SwiftUI body.
        let requests = Dictionary(model.actions.prayers(includeRemoved: true).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        currentWords = requests.mapValues { $0.details?.body ?? $0.text }
        currentUpdates = Dictionary(model.actions.fetch(PrayerUpdate.self).sorted { $0.updatedAt < $1.updatedAt }.map { ($0.uid, $0.text) }, uniquingKeysWith: { _, b in b })
        let hands = model.actions.fetch(PrayerHand.self)
        currentHands = [:]
        let runner = ClaudeOps(model: model, id: "review", author: "The author", modelName: "local-import", request: "Observe selected source review", sources: [])
        for candidate in revisions {
            guard let payload = (candidate["ops"] as? [[String: Any]])?.first, let uid = payload["uid"] as? String else { continue }
            if payload["op"] as? String == "importPrayer" { reviewTokens[uid] = try? runner.prayerReviewToken(for: uid) }
            if payload["op"] as? String == "importPrayerHand" {
                currentHands[uid] = hands.filter { ($0.uid == uid || $0.uid.hasPrefix(uid + "/import/")) && $0.removedAt == nil }.map { row in
                    let entries = (try? JSONSerialization.jsonObject(with: Data(row.entriesJSON.utf8))) as? [[String: Any]] ?? []
                    return HandPreview(entries: entries.map { ($0["title"] as? String ?? $0["label"] as? String ?? "Prayer") + " · " + ($0["prayerUID"] as? String ?? "Unresolved") }, provenance: row.provenanceJSON)
                }
            }
        }
    }

    static func receiptSnapshot(_ model: AppModel) -> [[String: Any]] {
        let children = Set(model.actions.fetch(PrayerUpdate.self).map(\.uid) + model.actions.fetch(PrayerHand.self).map(\.uid))
        return model.actions.fetch(PrayerImportItem.self).map { row in
            let version = row.recordUID + "/import/" + row.contentHash
            return ["sourcePath": row.sourcePath, "fragmentKey": row.fragmentKey, "contentHash": row.contentHash,
                    "recordUID": row.recordUID, "lastImportedRevisionUID": row.lastImportedRevisionUID as Any? ?? NSNull(),
                    "acceptedAt": row.createdAt.timeIntervalSince1970,
                    "versionUID": children.contains(version) ? version : row.recordUID]
        }
    }

    private func write(_ object: Any, to url: URL) throws {
        guard !url.isFileURL || !((try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false) else {
            throw StudyActions.Problem.message("Review files must not be symbolic links")
        }
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
    }

    #if os(macOS)
    nonisolated private static func python(_ code: String, arguments: [String]) async throws -> Data {
        guard let parser = Bundle.main.url(forResource: "prayer_import", withExtension: "py") else {
            throw StudyActions.Problem.message("The local prayer parser is missing from this build")
        }
        return try await Task.detached(priority: .userInitiated) {
            let task = Process(), pipe = Pipe(), errorPipe = Pipe()
            task.executableURL = URL(fileURLWithPath: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") ? "/opt/homebrew/bin/python3" : "/usr/bin/python3")
            task.arguments = ["-I", "-c", "import importlib.util,json,sys; s=importlib.util.spec_from_file_location('prayer_import',sys.argv[1]); p=importlib.util.module_from_spec(s); s.loader.exec_module(p); " + code, parser.path] + arguments
            task.environment = ["PATH": "/opt/homebrew/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "LANG": "en_US.UTF-8"]
            task.standardOutput = pipe; task.standardError = errorPipe
            try task.run()
            // Drain stderr concurrently so >64 KB of stderr output cannot deadlock the child process.
            let errDone = DispatchGroup()
            errDone.enter()
            DispatchQueue.global(qos: .utility).async {
                _ = errorPipe.fileHandleForReading.readDataToEndOfFile()
                errDone.leave()
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            errDone.wait()
            // Parser errors are bounded; keep source prose out of the generic error surface.
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw StudyActions.Problem.message("The source or review choices need correction. Check the selected folders and dates.") }
            return data
        }.value
    }

    nonisolated private static func parse(source: URL, output: URL) async throws -> Data {
        try await python("r=p.prepare(sys.argv[2],sys.argv[3],dry_run=True); print(json.dumps(p.review_model(r),ensure_ascii=False))", arguments: [source.path, output.path])
    }

    func apply(_ model: AppModel) async {
        guard canApply, let output else { return }
        working = true; problem = nil
        defer { working = false; needsCheck = true; loadSnapshot(model) }
        do {
            let paths = manifest["batches"] as? [String] ?? []
            var added = 0
            for path in paths {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                guard url.deletingLastPathComponent() == output.standardizedFileURL else { throw StudyActions.Problem.message("A batch is outside this review directory") }
                guard var object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
                    throw StudyActions.Problem.message("A review batch file isn't a JSON object")
                }
                object["model"] = "local-import"; object["author"] = "The author"; object["request"] = "Apply the explicitly reviewed Ebenezer import"
                object["dryRun"] = true
                let check = ClaudeOps.run(object, name: UUID().uuidString, model: model)
                guard check.problems.isEmpty else { throw StudyActions.Problem.message(check.problems.joined(separator: "\n")) }
                object["dryRun"] = false
                let report = ClaudeOps.run(object, name: UUID().uuidString, model: model)
                let reportURL = output.appending(path: "native-report.json")
                try write(report.row, to: reportURL)
                _ = try await Self.python("print(json.dumps(p.confirm_native_report(sys.argv[2],p.load_json(p.Path(sys.argv[2])/'names.json'),sys.argv[3],p.load_json(sys.argv[4]))))", arguments: [output.path, url.path, reportURL.path])
                added += report.outcomes.filter { $0.status == "did" }.count
                guard report.problems.isEmpty, report.ran, report.outcomes.count == (object["ops"] as? [Any])?.count else { throw StudyActions.Problem.message("Import stopped. Earlier accepted records stay saved; refresh this review to resume.") }
            }
            model.changed()
            if model.keepsArchive { NativeArchive.write(model.context) }
            result = "Accepted \(added) changes. Earlier records and unresolved historical labels are retained."
        } catch { model.changed(); problem = error.localizedDescription }
    }

    func accept(_ candidate: [String: Any], model: AppModel) async throws {
        guard !working, !needsCheck, let output,
              revisions.contains(where: { (try? ClaudeOps.prayerJSON($0)) == (try? ClaudeOps.prayerJSON(candidate)) }) else {
            throw StudyActions.Problem.message("Check the displayed choices again before accepting a source version")
        }
        working = true; defer { working = false }
        guard let payload = (candidate["ops"] as? [[String: Any]])?.first,
              let uid = payload["uid"] as? String, let previous = candidate["previousHash"] as? String else {
            throw StudyActions.Problem.message("This source day needs explicit occurrence reconciliation")
        }
        var op: [String: Any] = ["op": "acceptPrayerImport", "payload": payload, "previousHash": previous]
        if payload["op"] as? String == "importPrayer" {
            let receipts = model.actions.fetch(PrayerImportItem.self).filter { $0.recordUID == uid && $0.contentHash == previous }
            guard let base = receipts.first?.lastImportedRevisionUID else { throw StudyActions.Problem.message("Accepted imported base is missing; restore its provenance before review") }
            op["base"] = base; op["fields"] = ["body"]
            if acceptMetadata[uid] == true {
                op["fields"] = Self.suppliedMetadataFields(payload)
                guard let token = reviewTokens[uid] else { throw StudyActions.Problem.message("Refresh and observe the local details before accepting metadata") }
                op["expected"] = token
            }
        }
        let report = ClaudeOps.run(["ops": [op], "model": "local-import", "author": "The author", "request": "Accept this selected source revision"], name: UUID().uuidString, model: model)
        guard report.problems.isEmpty else { throw StudyActions.Problem.message(report.problems.joined(separator: "\n")) }
        model.changed()
        if model.keepsArchive { NativeArchive.write(model.context) }
        let fingerprint = try ClaudeOps.prayerDigest(ClaudeOps.prayerJSON(op))
        let batch = output.appending(path: "prayer-import-review-" + fingerprint + ".ops.json")
        try write(["ops": [op]], to: batch)
        let reportURL = output.appending(path: "native-review-report.json")
        try write(report.row, to: reportURL)
        _ = try await Self.python("print(json.dumps(p.confirm_native_report(sys.argv[2],p.load_json(p.Path(sys.argv[2])/'names.json'),sys.argv[3],p.load_json(sys.argv[4]))))", arguments: [output.path, batch.path, reportURL.path])
        result = "Accepted this source version; earlier writing and provenance remain. Refresh to check reconciliation counts."
        needsCheck = true
        loadSnapshot(model)
    }

    static func suppliedMetadataFields(_ payload: [String: Any]) -> [String] {
        ["body", "title", "subject", "category", "priority", "prayOn", "created", "isMonument", "dailyEnabled", "status", "answer"].filter {
            payload[$0 == "title" ? "label" : $0] != nil
        }
    }

    func reconcile(_ candidate: [String: Any], model: AppModel? = nil) async throws {
        guard let output, let hash = candidate["reviewHash"] as? String,
              let previous = candidate["previousItems"] as? [[String: Any]] else { throw StudyActions.Problem.message("Invalid update day review") }
        let choices = updateChoices[hash] ?? [:]
        let ids = previous.compactMap { $0["recordUID"] as? String }
        guard ids.allSatisfy({ choices[$0] != nil && choices[$0] != 0 }) else {
            throw StudyActions.Problem.message("Choose a current occurrence or explicit removal for every earlier update")
        }
        let positions = ids.compactMap { choices[$0] }.filter { $0 > 0 }
        guard Set(positions).count == positions.count else { throw StudyActions.Problem.message("Two earlier updates cannot own the same occurrence") }
        let path = output.appending(path: "update-review.json")
        var days = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: path))) as? [String: Any])?["days"] as? [[String: Any]] ?? []
        days.removeAll { $0["reviewHash"] as? String == hash }
        days.append(["reviewHash": hash, "choices": ids.map { uid -> [String: Any] in
            ["recordUID": uid, "position": choices[uid]! > 0 ? choices[uid]! as Any : NSNull()]
        }])
        try write(["version": 1, "days": days], to: path)
        await refresh(saveChoices: true, model: model)
    }
    #endif
}
