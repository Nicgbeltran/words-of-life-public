import SwiftData
import XCTest

/// Optional measurements against a private copied study, never the installed study.
/// This supplies timings for main-actor work that a process-alive UI check cannot see.
@MainActor
final class ResponsivenessAuditTests: XCTestCase {
    /// Component timings on synthetic disk data, not an iPad launch-metric substitute.
    func testN3LaunchPathsOnASeededScratchStudy() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n3-launch-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let configuration = ModelConfiguration(url: url, cloudKitDatabase: .none)
        try autoreleasepool {
            let seed = try ModelContainer(for: Schema(StudySchema.models), configurations: configuration)
            let context = seed.mainContext
            context.autosaveEnabled = false
            for i in 0..<1000 {
                let note = Note(uid: "launch-note-\(i)", anchor: anchor)
                context.insert(note)
                var body = "Synthetic launch note \(i)"
                if i < 13 {
                    let ink = DrawingData(width: 1300, height: 700, paper: "grid", strokes: (0..<200).map { j in
                        let x = Double(10 + j * 4)
                        return .init(tool: "pen", color: "ink", size: 4, points: [[x,10,0.5],[x+20,60,0.6]])
                    })
                    let drawing = Drawing(data: try DrawingFormat.encode(ink))
                    context.insert(drawing); body += "\n\n" + DrawingFormat.reference(drawing.uid)
                }
                var parent: String?
                for j in 0..<3 {
                    let revision = NoteRevision(noteUID: note.uid, parentUID: parent, body: body + "\nRevision \(j)", device: "Synthetic")
                    revision.leafVersion = 0; context.insert(revision); parent = revision.uid
                }
            }
            try context.save()
            let actions = StudyActions(context: context)
            for i in 0..<13 { XCTAssertTrue(try actions.moveNoteHandwriting(XCTUnwrap(actions.note("launch-note-\(i)")))) }
        }
        var times: [String: Double] = [:]
        func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
            let start = ProcessInfo.processInfo.systemUptime
            defer { times[name] = (ProcessInfo.processInfo.systemUptime - start) * 1000 }
            return try work()
        }
        // The permanent upgrade copy precedes opening the store; later launches check its marker.
        time("first checked backup") { XCTAssertTrue(Store.copyBeforeLeaves(url)) }
        time("existing backup marker") { XCTAssertTrue(Store.copyBeforeLeaves(url)) }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: configuration)
        let actions = StudyActions(context: container.mainContext)
        let model = time("model init") { AppModel(library: library, context: container.mainContext,
            defaults: UserDefaults(suiteName: "n3-launch-\(UUID())")!, keepsArchive: false) }
        // The first layout projects leaves itself (cold coverage included); only the move waits.
        model.defersLeafStartup = true
        time("first-frame leaf projection") { XCTAssertEqual(model.leafBlocks(book: "Example", chapter: 1).count, 13) }
        model.defersLeafStartup = false
        time("reader without leaves") { XCTAssertTrue(model.leafBlocks(book: "Empty", chapter: 1).isEmpty) }
        let cache = LeafMigrationCache.of(container.mainContext)
        cache.coverage = nil
        time("cold coverage") { XCTAssertEqual(cache.index(actions).completed.count, 13) }
        time("warm coverage") { XCTAssertEqual(cache.index(actions).completed.count, 13) }
        let note = try XCTUnwrap(actions.note("launch-note-0"))
        time("notePages") { XCTAssertEqual(actions.notePages(note).count, 1) }
        time("reader with thirteen leaves") { XCTAssertEqual(model.leafBlocks(book: "Example", chapter: 1).count, 13) }
        let wasBackup = Store.n3Backup
        Store.n3Backup = true
        defer { Store.n3Backup = wasBackup }
        cache.coverage = nil
        var longestGap = 0.0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                let start = ProcessInfo.processInfo.systemUptime
                try? await Task.sleep(for: .milliseconds(1))
                longestGap = max(longestGap, ProcessInfo.processInfo.systemUptime - start)
            }
        }
        await Task.yield()
        let began = ProcessInfo.processInfo.systemUptime
        let move = try XCTUnwrap(model.moveLeavesInBackground())
        await move.value
        heartbeat.cancel()
        await heartbeat.value
        times["background pass wall"] = (ProcessInfo.processInfo.systemUptime - began) * 1000
        times["background pass longest main-actor gap"] = longestGap * 1000
        XCTAssertEqual(actions.fetch(Note.self).count, 1000)
        XCTAssertEqual(actions.fetch(WritingLeaf.self).count, 13)
        print("N3 LAUNCH AUDIT: 1000 notes, 3000 revisions, 13 drawings/leaves, 2600 strokes; Mac Debug, synthetic disk store")
        for key in times.keys.sorted() { print(String(format: "N3 LAUNCH AUDIT %@: %.3f ms", key, times[key]!)) }
    }

    private func fixture() throws -> (ModelContainer, StudyActions, Note, Drawing) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let drawing = try actions.saveDrawing(DrawingData(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 30, 0.75]])
        ]))
        let anchor = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 6, endOffset: 12)
        let note = try actions.newNote(anchor, body: "Before\n\n" + DrawingFormat.reference(drawing.uid))
        return (container, actions, note, drawing)
    }

    func testSnapshotKeepsItsCapturedRevisionAndDrawingBytes() async throws {
        let (container, actions, note, drawing) = try fixture()
        let oldHead = try XCTUnwrap(actions.current(note)).uid
        let snapshot = try StudyExport.snapshot(container.mainContext)
        _ = try actions.edit(note, from: actions.current(note), body: "After")
        drawing.data = Data("changed after capture".utf8)
        try container.mainContext.save()
        let data = try await Task.detached { try snapshot.data() }.value
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((rows["notes"] as? [[String: Any]])?.first?["revision"] as? String, oldHead)
        XCTAssertEqual((rows["drawings"] as? [[String: Any]])?.first?["id"] as? String, drawing.uid)
        XCTAssertEqual((rows["revisions"] as? [[String: Any]])?.count, 1)
    }

    func testAutomaticBackupEncodesOffMainActorAndKeepsWholeStudy() async throws {
        let (container, _, _, drawing) = try fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-async-backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let began = expectation(description: "encoding started on worker")
        let gate = DispatchSemaphore(value: 0)
        let task = try XCTUnwrap(Backups.scheduleIfDue(container.mainContext, folder: folder) { snapshot in
            XCTAssertFalse(Thread.isMainThread, "Drawing decoding and encoding must not block taps")
            began.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            return try snapshot.data()
        })
        XCTAssertNil(Backups.scheduleIfDue(container.mainContext, folder: folder), "One worker per daily copy")
        await fulfillment(of: [began], timeout: 2)
        // This actor answered while encoding was still blocked. The old automatic export did
        // every drawing decode and JSON operation on this actor.
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        gate.signal()
        await task.value
        let copies = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(copies.count, 1)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(copies.first))) as? [String: Any])
        XCTAssertEqual((rows["notes"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((rows["drawings"] as? [[String: Any]])?.first?["id"] as? String, drawing.uid)
    }

    func testLateAutomaticArchiveCannotReplaceNewerOpsArchive() async throws {
        let (container, actions, note, _) = try fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-async-archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "study.json")
        let began = expectation(description: "old snapshot encoding")
        let gate = DispatchSemaphore(value: 0)
        let task = Task { @MainActor in
            await NativeArchive.writeAsynchronously(container.mainContext, to: file) { snapshot in
                XCTAssertFalse(Thread.isMainThread)
                began.fulfill()
                _ = gate.wait(timeout: .now() + 3)
                return try snapshot.data()
            }
        }
        await fulfillment(of: [began], timeout: 2)
        _ = try actions.edit(note, from: actions.current(note), body: "Newer ops result")
        NativeArchive.write(container.mainContext, to: file)
        let newer = try Data(contentsOf: file)
        gate.signal()
        await task.value
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    func testUnreadableDrawingKeepsPriorAutomaticBackupAndArchive() async throws {
        let (container, _, _, drawing) = try fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-async-safety-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Archive/study.json")
        NativeArchive.write(container.mainContext, to: file)
        let good = try Data(contentsOf: file)
        let backups = folder.appending(path: "Backups")
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        await try XCTUnwrap(Backups.scheduleIfDue(container.mainContext, now: day, folder: backups)).value
        let first = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        drawing.data = Data("not a drawing".utf8)
        try container.mainContext.save()
        await NativeArchive.writeAsynchronously(container.mainContext, to: file)
        await try XCTUnwrap(Backups.scheduleIfDue(container.mainContext, now: day.addingTimeInterval(86_400), folder: backups)).value
        XCTAssertEqual(try Data(contentsOf: file), good)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path), first)
    }

    func testMainActorWorkOnCopiedStudy() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_RESPONSIVENESS_AUDIT"] == "1",
              let path = env["WOL_STORE_DIR"], path.contains("/.local/") else {
            throw XCTSkip("Use WOL_RESPONSIVENESS_AUDIT=1 with a private .local WOL_STORE_DIR fixture")
        }
        XCTAssertFalse(AppModel.keepsViewSettings, "The audit must not write installed preferences")
        XCTAssertFalse(Store.syncEnabled, "The audit must not sync its fixture")
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let configuration = ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: configuration)
        let library = try Library(path: folder.appending(path: "Library.sqlite").path)
        let model = AppModel(library: library, context: container.mainContext, keepsArchive: false)
        var measurements: [String: [Double]] = [:]
        func time(_ name: String, _ work: () throws -> Void) rethrows {
            let start = Date()
            try work()
            measurements[name, default: []].append(Date().timeIntervalSince(start) * 1000)
        }
        for _ in 0..<3 {
            time("source-record reconciliation") { model.buildLibraryFromSync() }
            time("study lookup") { _ = model.lookup() }
            time("Today counts") { _ = model.waitingToday }
            try time("complete study export") { _ = try StudyExport.data(container.mainContext) }
            try time("main-actor snapshot capture") { _ = try StudyExport.snapshot(container.mainContext) }
            for (book, number) in [("Romans", 8), ("Psalms", 119), ("Genesis", 1), ("Revelation", 22)] {
                time("chapter and layout \(book) \(number)") {
                    model.location = .init(book: book, chapter: number)
                    if let chapter = model.chapter { _ = model.layout(chapter, dark: false) }
                }
                time("commentary \(book) \(number)") {
                    _ = model.columnCommentary("barnes", book: book, chapter: number)
                }
            }
        }
        for (name, values) in measurements.sorted(by: { $0.key < $1.key }) {
            print("RESPONSIVENESS \(name): \(values.map { String(format: "%.2f", $0) }.joined(separator: ", ")) ms")
        }
        let output = folder.appending(path: "responsiveness-audit.json")
        try JSONEncoder().encode(measurements).write(to: output, options: .atomic)
    }
}
