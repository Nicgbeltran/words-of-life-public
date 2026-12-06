import SwiftData
import XCTest

@MainActor
final class AnchorCompatibilityTests: SchemaWaveTestCase {
    // Captured pre-lane keys, not encoded by the Anchor implementation under test.
    let oldAnchor = #"{"resource":"NASB95","book":"Example","chapter":1,"start":2,"end":2,"sourceHash":"old-hash","quote":"Invented words","startOffset":0,"endOffset":14,"contextBefore":"","contextAfter":""}"#

    func testPreLaneAnchorEnvelopesDecodeUnchanged() throws {
        let decoder = JSONDecoder()
        let a = try decoder.decode(Anchor.self, from: Data(oldAnchor.utf8))
        XCTAssertEqual(a.reference, "Example 1:2")
        let snapshot = "{\"uid\":\"old-mark\",\"anchor\":\(oldAnchor),\"color\":\"blue\",\"style\":\"wash\",\"presetName\":\"\",\"presetPalette\":\"\",\"createdAt\":0,\"updatedAt\":0}"
        XCTAssertEqual(try decoder.decode(MarkSnapshot.self, from: Data(snapshot.utf8)).anchor, a)
        XCTAssertEqual(MarkVersions.snapshot(snapshot)?.anchor, a, "N2's kept snapshot has the same old Anchor keys")
        let run: Anchor? = StudyWorkflows.decode(oldAnchor)
        XCTAssertEqual(run, a, "StudyRun.anchorJSON")
        let response = "{\"anchor\":\(oldAnchor),\"purpose\":\"question\",\"words\":\"Invented question\"}"
        XCTAssertEqual(try decoder.decode(PrayerPeopleWritingDrafts.Response.self, from: Data(response.utf8)).anchor, a)
        let clipping = "{\"kind\":\"anchor\",\"resource\":\"NASB95\",\"title\":\"Invented\",\"author\":\"\",\"place\":\"Example 1:2\",\"anchor\":\(oldAnchor),\"key\":\"\",\"number\":0,\"paragraph\":0}"
        XCTAssertEqual(try decoder.decode(ClippingSource.self, from: Data(clipping.utf8)).anchor, a)
    }

    func testSingleChapterCanonicalMarkSnapshotIsUnchanged() throws {
        let mark = Mark(uid: "fixed", anchor: try JSONDecoder().decode(Anchor.self, from: Data(oldAnchor.utf8)), color: "blue", style: "wash")
        mark.createdAt = Date(timeIntervalSince1970: 0); mark.updatedAt = mark.createdAt
        let canonical = MarkVersions.canonical(MarkSnapshot(mark))
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(canonical.utf8)) as? [String: Any])
        let anchor = try XCTUnwrap(row["anchor"] as? [String: Any])
        XCTAssertEqual(Set(anchor.keys), Set(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(oldAnchor.utf8)) as? [String: Any]).keys),
                       "Adding default tail keys changes N2 builtFrom hashes and creates false adoptions")
        XCTAssertEqual(MarkVersions.canonical(try XCTUnwrap(MarkVersions.snapshot(canonical))), canonical)
    }

    func testStoreWrittenBy0111LoadsAndExportsNoPassageNote() throws {
        // Only a synthetic store actually written by 0.111 counts as this proof. Never open the real study.
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/SchemaWave/0.111")
        guard FileManager.default.fileExists(atPath: fixture.appending(path: "Study.store").path) else {
            throw XCTSkip("Needs a synthetic 0.111 Study.store containing thought:legacy-capture; no historical store fixture is checked in")
        }
        let scratch = FileManager.default.temporaryDirectory.appending(path: "schema-wave-0111-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: fixture, to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let schema = Schema(StudySchema.models)
        let restored = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: scratch.appending(path: "Study.store"), cloudKitDatabase: .none))
        let archive = try StudyExport.build(restored.mainContext)
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertTrue(rows("notes", in: books).contains { $0["resource"] as? String == "thought:legacy-capture" })
        let fresh = try freshContainer()
        let data = try JSONSerialization.data(withJSONObject: archive)
        let report = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
    }
}
