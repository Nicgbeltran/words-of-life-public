import SwiftData
import XCTest

/// The import review on a real backup (review-1015: every revision of a backup made before
/// 2026-10-15 showed as Conflicting). Opt-in, on private copies only: `WOL_IMPORT_AUDIT_BACKUP`
/// names a copied backup and `WOL_IMPORT_AUDIT_STUDY` a copied study folder (Study.store,
/// Library.sqlite and .Study_SUPPORT, made with sqlite3 `.backup` and `cp -R`), both under `.local/`.
/// It writes counts and field names, never words, to `WOL_IMPORT_AUDIT_REPORT` (a `.local` JSON file).
@MainActor
final class ImportReviewAuditTests: XCTestCase {
    /// Where an archive keeps note revisions (revisionSections).
    let revisionSections: Set<String> = ["revisions", "book_study.revisions", "sermon_study.revisions"]

    func testARealBackupShowsOnlyRealConflicts() throws {
        let env = ProcessInfo.processInfo.environment
        guard let backupPath = env["WOL_IMPORT_AUDIT_BACKUP"], let studyPath = env["WOL_IMPORT_AUDIT_STUDY"],
              backupPath.contains("/.local/"), studyPath.contains("/.local/") else {
            throw XCTSkip("Use WOL_IMPORT_AUDIT_BACKUP and WOL_IMPORT_AUDIT_STUDY with private .local copies")
        }
        let backup = try Data(contentsOf: URL(fileURLWithPath: backupPath))
        let folder = URL(fileURLWithPath: studyPath, isDirectory: true)
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        var report: [String: Any] = [:]

        // 1. A fresh study restored from the backup, then the same backup reviewed against it:
        //    every record is here already and the same, so nothing is new and nothing conflicts.
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let restored = try WebImport.run(backup, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let again = try WebImport.preview(backup, context: fresh.mainContext)
        report["restored"] = ["notes": restored.notes, "revisions": restored.revisions, "problems": restored.problems.count]
        report["against its own restore"] = try summary(again, archive: backup, context: fresh.mainContext)
        XCTAssertEqual(again.conflicting.map(\.section), [], "a backup reviewed against its own restore conflicts nowhere")
        XCTAssertEqual(again.added.map(\.section), [])

        // 2. The same backup reviewed against the study as it is now (a copy): what conflicts is
        //    what changed since, never a revision (they don't change) and never `merges` alone.
        let study = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let now = try WebImport.preview(backup, context: study.mainContext)
        let current = try summary(now, archive: backup, context: study.mainContext)
        report["against the study now"] = current
        let fields = current["conflicting fields"] as? [String: [String: Int]] ?? [:]
        for section in revisionSections { XCTAssertNil(fields[section], "\(section): a revision doesn't change") }
        XCTAssertFalse(fields.values.contains { $0.keys.contains("merges") }, "no row conflicts over merges")

        if let out = env["WOL_IMPORT_AUDIT_REPORT"], out.contains("/.local/") {
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: out))
        }
    }

    /// Counts by section, and for each conflicting section the fields that differ (names only).
    private func summary(_ preview: WebImport.Preview, archive: Data, context: ModelContext) throws -> [String: Any] {
        func counts(_ rows: [WebImport.PreviewRow]) -> [String: Int] { Dictionary(rows.map { ($0.section, 1) }, uniquingKeysWith: +) }
        let incoming = try XCTUnwrap(JSONSerialization.jsonObject(with: archive) as? [String: Any])
        let existing = try StudyExport.build(context)
        func rows(_ archive: [String: Any], _ section: String) -> [[String: Any]] {
            let path = section.split(separator: ".").map(String.init)
            var node: Any? = archive
            for key in path.dropLast() { node = (node as? [String: Any])?[key] }
            return (node as? [String: Any])?[path.last ?? ""] as? [[String: Any]] ?? []
        }
        var fields: [String: [String: Int]] = [:]
        for row in preview.conflicting {
            let mine = rows(existing, row.section).first { $0["id"] as? String == row.uid }
            let theirs = rows(incoming, row.section).first { $0["id"] as? String == row.uid }
            guard let mine, let theirs else { fields[row.section, default: [:]]["(compound key)", default: 0] += 1; continue }
            for key in Set(mine.keys).union(theirs.keys) {
                let a = theirs[key].map { try? JSONSerialization.data(withJSONObject: [$0], options: [.sortedKeys]) } ?? nil
                let b = mine[key].map { try? JSONSerialization.data(withJSONObject: [$0], options: [.sortedKeys]) } ?? nil
                if theirs[key] == nil && revisionSections.contains(row.section) && key == "merges" { continue }
                if a != b { fields[row.section, default: [:]][key, default: 0] += 1 }
            }
        }
        return ["added": counts(preview.added), "skipped": counts(preview.skipped), "conflicting": counts(preview.conflicting),
                "conflicting fields": fields]
    }
}
