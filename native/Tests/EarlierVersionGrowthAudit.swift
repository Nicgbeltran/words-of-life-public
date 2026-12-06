import SwiftData
import XCTest

/// What keeping every earlier version of page writing costs (lane ni-fixes, W1-01; the data-safety
/// review asked for it measured on the QA store): each erase pass keeps a whole copy of the piece's
/// drawing (a Drawing, one CKAsset when synced, and a row of `page_writing.earlier` written inline in
/// the archive). On a scratch copy of the QA store only: `WOL_GROWTH_AUDIT=1` with a `WOL_STORE_DIR`
/// under `.local/`. It writes 500 versions of three pieces (one line, a room of three lines, a full
/// margin section) and reports the bytes per version, the store's growth and the archive's size and
/// write time before and after. If growth matters, the answer is N2's pieces, never pruning again.
@MainActor
final class EarlierVersionGrowthAudit: XCTestCase {
    func testWhatEveryEarlierVersionCosts() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_GROWTH_AUDIT"] == "1", let path = env["WOL_STORE_DIR"], path.contains("/.local/") else {
            throw XCTSkip("Use WOL_GROWTH_AUDIT=1 with a scratch WOL_STORE_DIR under .local (a copy of the QA store)")
        }
        XCTAssertFalse(AppModel.keepsViewSettings, "The audit must not write installed preferences")
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let container = try ModelContainer(for: Schema(StudySchema.models),
                                           configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let context = container.mainContext
        let actions = StudyActions(context: context, device: "Growth audit")

        func storeBytes() -> Int {
            var total = 0
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [])
            while let url = files?.nextObject() as? URL {
                let name = url.lastPathComponent
                guard name.hasPrefix("Study.store") || url.path.contains(".Study_SUPPORT") else { continue }
                total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
            return total
        }
        func archive() throws -> (bytes: Int, ms: Double) {
            let start = Date()
            let data = try StudyExport.data(context)
            let file = folder.appending(path: "growth-audit-study.json")
            try data.write(to: file, options: .atomic)
            let ms = Date().timeIntervalSince(start) * 1000
            try? FileManager.default.removeItem(at: file)
            return (data.count, ms)
        }
        /// A scribbled line of words, as handwriting comes out: `words` strokes of 25 points each.
        func writing(lines: Int, words: Int) -> [DrawingData.Stroke] {
            var strokes: [DrawingData.Stroke] = []
            for line in 0..<lines {
                for w in 0..<words {
                    let x0: Double = 20 + Double(w) * 80
                    let y: Double = (Double(line) + 0.75) * 1.52 * Double(PageWritings.referenceEm)
                    var points: [[Double]] = []
                    for i in 0...24 {
                        let x: Double = x0 + Double(i) * 2.6
                        let dy: Double = Double(i % 2) * 9
                        let force: Double = 0.5 + Double(i % 3) * 0.05
                        points.append([x, y - dy, force])
                    }
                    strokes.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 2.2, points: points))
                }
            }
            return strokes
        }

        try context.save()
        let before = (store: storeBytes(), archive: try archive())
        var report = ["QA store copy: \(path)",
                      "before: store \(before.store) bytes, archive \(before.archive.bytes) bytes written in \(Int(before.archive.ms)) ms"]
        let pieces: [(name: String, verse: Int, strokes: [DrawingData.Stroke])] = [
            ("one line (8 words)", 3, writing(lines: 1, words: 8)),
            ("a room of three lines (24 words)", 9, writing(lines: 3, words: 8)),
            ("a full section (12 lines, 96 words)", 15, writing(lines: 12, words: 8)),
        ]
        let versions = 500
        for piece in pieces {
            let room = try actions.makeRoom(book: "Romans", chapter: 8, start: piece.verse, end: piece.verse, lines: 12, lineEms: 1.52)
            try actions.write(room, strokes: piece.strokes, height: room.height)
            let perVersion = room.drawing.count
            let storeBefore = storeBytes(), archiveBefore = try archive()
            let start = Date(timeIntervalSinceNow: -Double(versions) * 60)
            for i in 0..<versions {
                actions.keepEarlier(room, now: start.addingTimeInterval(Double(i) * 60))
                if i % 50 == 49 { try context.save() }
            }
            try context.save()
            XCTAssertEqual(actions.earlierWriting(of: room.uid).count, versions)
            let storeAfter = storeBytes(), archiveAfter = try archive()
            report.append("\(piece.name): \(piece.strokes.count) strokes, \(perVersion) bytes a version; "
                          + "\(versions) versions: store +\(storeAfter - storeBefore) bytes "
                          + "(\((storeAfter - storeBefore) / versions) a version), archive \(archiveBefore.bytes) → \(archiveAfter.bytes) bytes "
                          + "(+\((archiveAfter.bytes - archiveBefore.bytes) / versions) a version), written in "
                          + "\(Int(archiveBefore.ms)) → \(Int(archiveAfter.ms)) ms")
            // Bring Back with nothing missing in any version looks at them all (the worst case): the
            // first look, and a second one.
            for look in ["first", "second"] {
                let bringStart = Date()
                _ = actions.earlierToBringBack(room)
                report.append("  Bring Back Earlier Writing's \(look) look at \(versions) versions, nothing missing: "
                              + "\(Int(Date().timeIntervalSince(bringStart) * 1000)) ms on the main actor")
            }
        }
        let after = (store: storeBytes(), archive: try archive())
        report.append("after: store \(after.store) bytes, archive \(after.archive.bytes) bytes written in \(Int(after.archive.ms)) ms")
        // The automatic archive and the daily backup capture a snapshot on the main actor and write it
        // on a worker: the capture is what holds taps up.
        for run in 1...3 {
            let captureStart = Date()
            let snapshot = try StudyExport.snapshot(context)
            let capture = Date().timeIntervalSince(captureStart) * 1000
            let workerStart = Date()
            let bytes = try snapshot.data().count
            report.append("snapshot \(run) of \(3 * versions) versions: main-actor capture \(Int(capture)) ms, worker \(Int(Date().timeIntervalSince(workerStart) * 1000)) ms, \(bytes) bytes")
        }
        let text = report.joined(separator: "\n")
        print("GROWTH AUDIT\n" + text)
        try text.write(to: folder.appending(path: "growth-audit.txt"), atomically: true, encoding: .utf8)
        let attachment = XCTAttachment(string: text)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
