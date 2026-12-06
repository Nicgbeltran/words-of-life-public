import SwiftData
import XCTest
import AVFoundation

/// Made-up clocks and sources only. These tests fail to compile on the pre-W2-10 models.
@MainActor
final class ListeningMomentTests: XCTestCase {
    private var players: [AudioPlayer] = []
    private var trackers: [ListeningPlayback] = []
    override func tearDown() async throws {
        for player in players { player.close(); player.clearSource() }
        for tracker in trackers { try tracker.stop(seconds: 0) }
        players.removeAll(); trackers.removeAll()
        try await super.tearDown()
    }
    let zero = Date(timeIntervalSince1970: 1000)
    func recording() -> ListeningMoments.Recording {
        .init(sessionUID: "s", recordingUID: "r", startsAt: 30, length: 400)
    }
    func edge(_ id: String, _ kind: String, _ at: Double, seconds: Double = 10, rate: Double = 1) -> ListeningMoments.Edge {
        .init(uid: id, sessionUID: "s", recordingUID: "r", edge: kind, spanUID: "start", at: zero.addingTimeInterval(at), seconds: seconds, rate: rate, device: "test")
    }
    func testImportCountsAndNamesKeepRecordingsAndSpansSeparateFromSermons() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let copy = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime((container, copy)) {} }
        let actions = StudyActions(context: container.mainContext)
        let sermon = try actions.startSermon(title: "Synthetic import")
        let recording = try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///synthetic.mp3"))
        let start = try actions.startListening(sessionUID: sermon.uid, recordingUID: XCTUnwrap(SermonRecordings.sourceUID(recording)), seconds: 0, rate: 1, at: zero)
        try actions.endListening(startUID: start.uid, seconds: 10, at: zero.addingTimeInterval(10))
        let data = try JSONSerialization.data(withJSONObject: StudyExport.build(container.mainContext))
        let report = try WebImport.run(data, context: copy.mainContext)
        XCTAssertEqual([report.sermons, report.sermonRecordings, report.listeningSpans], [1, 1, 2])
        XCTAssertTrue(report.description.contains("1 sermon recording,"))
        XCTAssertTrue(report.description.contains("2 listening spans,"))
        let again = try WebImport.run(data, context: copy.mainContext)
        XCTAssertEqual([again.sermons, again.sermonRecordings, again.listeningSpans], [0, 0, 0])
        XCTAssertEqual(WebImport.PreviewRow(section: "sermon_recordings", uid: "r", label: "r").sectionName, "Sermon recordings")
        XCTAssertEqual(WebImport.PreviewRow(section: "listening_spans", uid: "s", label: "s").sectionName, "Listening spans")
    }
    func testPartTwoModelAttributesAlreadyExistAndStartTimeRoundTrips() throws {
        let required: [String: Set<String>] = [
            "SermonSession": ["uid", "startedAt"],
            "WritingPiece": ["uid", "sessionUID", "pageUID", "createdAt", "placeKind", "placeUID", "space", "elements", "pageGeometryJSON", "device"],
            "WritingLeaf": ["uid", "sessionUID", "resource", "book", "chapter", "afterVerse", "kind", "removedAt"],
            "SermonRecording": ["uid", "sessionUID", "choiceJSON", "createdAt", "updatedAt", "removedAt"],
            "ListeningSpan": ["uid", "sessionUID", "recordingUID", "edge", "spanUID", "at", "seconds", "rate", "device"]]
        for (name, attributes) in required {
            let entity = try XCTUnwrap(Schema(StudySchema.models).entities.first { $0.name == name })
            XCTAssertTrue(Set(entity.attributes.map(\.name)).isSuperset(of: attributes), name)
        }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let copy = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime((container, copy)) {} }
        let sermon = try StudyActions(context: container.mainContext).startSermon(title: "Synthetic start")
        XCTAssertNil(sermon.startedAt, "Part 1 must not invent N4's start time")
        sermon.startedAt = zero
        try container.mainContext.save()
        let data = try JSONSerialization.data(withJSONObject: StudyExport.build(container.mainContext))
        _ = try WebImport.run(data, context: copy.mainContext, mode: .verifiedFreshRestore)
        XCTAssertEqual(try copy.mainContext.fetch(FetchDescriptor<SermonSession>()).first?.startedAt, zero)
    }
    func testStartTimeImportFillsOnlyMissingValuesAndLegacyArchivesLeaveItNil() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        _ = try SermonRecord.importRows(["sermons": [["id": "legacy", "title": "Synthetic"]]], context: context)
        let sermon = try XCTUnwrap(context.fetch(FetchDescriptor<SermonSession>()).first)
        XCTAssertNil(sermon.startedAt)
        XCTAssertEqual(try SermonRecord.importRows(["sermons": [["id": "legacy", "started_at": StudyExport.iso(zero)]]], context: context), 0)
        XCTAssertEqual(sermon.startedAt, zero)
        let rows: [[String: Any]] = [["id": "legacy"], ["id": "legacy", "started_at": NSNull()],
                                    ["id": "legacy", "started_at": StudyExport.iso(zero.addingTimeInterval(20))]]
        for row in rows {
            _ = try SermonRecord.importRows(["sermons": [row]], context: context)
            XCTAssertEqual(sermon.startedAt, zero, "An existing start is retained by additive import")
        }
    }

    func testPlayingPositionAndRateOverrideSermonClock() {
        for rate in [1.0, 1.5] {
            let spans = [edge("start", "start", 5, rate: rate), edge("end", "end", 25)]
            XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(15), recording: recording(), spans: spans,
                                                  sermonStart: zero, lastWritten: nil), 10 + 10 * rate)
        }
    }
    func testKilledPlayerRunsOnlyToLastWritingAndClosedSpanDoesNotRunOn() {
        let spans = [edge("start", "start", 5)]
        XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(20), recording: recording(), spans: spans,
                                              sermonStart: nil, lastWritten: zero.addingTimeInterval(20)), 25)
        XCTAssertNil(ListeningMoments.moment(at: zero.addingTimeInterval(21), recording: recording(), spans: spans,
                                            sermonStart: nil, lastWritten: zero.addingTimeInterval(20)))
        XCTAssertNil(ListeningMoments.moment(at: zero.addingTimeInterval(21), recording: recording(),
                                            spans: spans + [edge("end", "end", 20)], sermonStart: nil, lastWritten: zero.addingTimeInterval(40)))
    }
    func testFallbackBoundsAndNoRecording() {
        XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(45), recording: recording(), spans: [], sermonStart: zero, lastWritten: nil), 75)
        for t in [-31.0, 371] {
            XCTAssertNil(ListeningMoments.moment(at: zero.addingTimeInterval(t), recording: recording(), spans: [], sermonStart: zero, lastWritten: nil))
        }
        XCTAssertNil(ListeningMoments.moment(at: zero, recording: nil, spans: [], sermonStart: zero, lastWritten: zero))
        XCTAssertNil(ListeningMoments.moment(at: zero, recording: recording(), spans: [], sermonStart: nil, lastWritten: zero))
        for position in [-2.0, 401] {
            XCTAssertNil(ListeningMoments.moment(at: zero, recording: recording(),
                spans: [edge("start", "start", 0, seconds: position), edge("end", "end", 5)],
                sermonStart: nil, lastWritten: nil))
        }
        // No typed reference is accepted by the rule: it takes writing dates only.
    }
    func testDelayedInitialSeekCannotRestartAfterPauseBackgroundOrSourceChange() {
        for _ in ["pause", "background", "close"] {
            var intent = ListeningPlaybackIntent()
            let ticket = intent.beginSource(play: true)
            intent.request(play: false)
            XCTAssertFalse(intent.allowsPlay(after: ticket))
        }
        var intent = ListeningPlaybackIntent()
        let old = intent.beginSource(play: true)
        let new = intent.beginSource(play: true)
        XCTAssertFalse(intent.allowsPlay(after: old))
        XCTAssertTrue(intent.allowsPlay(after: new))
    }

    func testInitialAndLaterSeeksUseTheSameGeneration() {
        var seeks = ListeningSeekGeneration()
        let initial = seeks.begin()
        let scrub = seeks.begin()
        XCTAssertFalse(seeks.isCurrent(initial))
        XCTAssertTrue(seeks.isCurrent(scrub))
        seeks.invalidate()
        XCTAssertFalse(seeks.isCurrent(scrub))
    }

    func testCancelledInitialSeekCannotPauseANewerSkipOrScrub() async throws {
        for scrub in [false, true] {
            let initialEntered = expectation(description: "initial seek entered")
            let laterEntered = expectation(description: "later seek entered")
            let initialGate = ListeningTestGate(), laterGate = ListeningTestGate()
            var attempts = 0
            var sessionPreparations = 0
            let player = AudioPlayer(facsimiles: Facsimiles(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), seekRecording: { _, _ in
                attempts += 1
                if attempts == 1 {
                    initialEntered.fulfill(); await initialGate.wait()
                    return false
                }
                laterEntered.fulfill(); await laterGate.wait()
                return true
            }, prepareAudioSession: { sessionPreparations += 1 })
            players.append(player)
            let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let folder = FileManager.default.temporaryDirectory.appending(path: "wol-seek-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer {
                player.close(); player.clearSource()
                withExtendedLifetime(container) {}
                try? FileManager.default.removeItem(at: folder)
            }
            let source = try makeSource(in: container, link: silentRecording(in: folder).absoluteString)
            let initial = try XCTUnwrap(player.listen(to: source))
            await fulfillment(of: [initialEntered], timeout: 5)
            let later = try XCTUnwrap(scrub ? player.seek(to: 90) : player.skip(30))
            await fulfillment(of: [laterEntered], timeout: 5)
            await initialGate.release()
            await initial.value
            XCTAssertTrue(player.playing, "An obsolete cancellation must not cancel the newer play request")
            XCTAssertTrue(player.starting, "The initial completion must leave the newer seek pending")
            XCTAssertNil(player.problem)
            XCTAssertEqual(sessionPreparations, 0)
            await laterGate.release()
            await later.value
            XCTAssertTrue(player.playing)
            XCTAssertFalse(player.starting)
            XCTAssertNil(player.problem)
            XCTAssertEqual(sessionPreparations, 1, "A successful replacement seek must use the playback audio-session setup")
        }
    }

    func testSermonStartAdoptionPreviewMatchesActualImport() throws {
        let cases: [(Date?, Any, WebImport.PreviewResolution)] = [
            (nil, StudyExport.iso(zero), .adoptSermonStart),
            (zero, StudyExport.iso(zero.addingTimeInterval(30)), .keepLocal),
            (nil, NSNull(), .keepLocal),
            (nil, "invalid", .keepLocal)]
        for (localStart, archivedStart, resolution) in cases {
            let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            defer { withExtendedLifetime(container) {} }
            let sermon = try StudyActions(context: container.mainContext).startSermon(title: "Local synthetic sermon")
            sermon.startedAt = localStart
            try container.mainContext.save()
            let data = try JSONSerialization.data(withJSONObject: ["schema_version": 8, "sermon_study": ["sermons": [
                ["id": sermon.uid, "title": "Imported title stays out", "started_at": archivedStart]]]])
            let preview = try WebImport.preview(data, context: container.mainContext)
            let row = try XCTUnwrap(preview.conflicting.first { $0.section == "sermon_study.sermons" })
            XCTAssertEqual(row.resolution, resolution)
            if resolution == .adoptSermonStart {
                XCTAssertTrue(try XCTUnwrap(row.resolution).description.contains("start time will be adopted"))
            }
            _ = try WebImport.run(data, context: container.mainContext)
            XCTAssertEqual(sermon.startedAt, localStart ?? WebImport.date(archivedStart))
            XCTAssertEqual(sermon.title, "Local synthetic sermon")
        }
    }

    func testOpenSpanStopsAtTheNextDeviceStartAcrossRecordingAndSermonSources() {
        let a = edge("start", "start", 0)
        for session in ["s", "another-sermon"] {
            let b = ListeningMoments.Edge(uid: "b", sessionUID: session, recordingUID: "another-recording", edge: "start",
                spanUID: "b", at: zero.addingTimeInterval(20), seconds: 0, rate: 1, device: "test")
            XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(19), recording: recording(), spans: [a, b],
                sermonStart: nil, lastWritten: zero.addingTimeInterval(60)), 29)
            for t in [20.0, 30, 60] {
                XCTAssertNil(ListeningMoments.moment(at: zero.addingTimeInterval(t), recording: recording(), spans: [a, b],
                    sermonStart: nil, lastWritten: zero.addingTimeInterval(60)), "A must not extrapolate through B")
            }
            var otherDevice = b; otherDevice.device = "another-device"
            XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(30), recording: recording(), spans: [a, otherDevice],
                sermonStart: nil, lastWritten: zero.addingTimeInterval(60)), 40)
        }
    }

    func testBothAudioSourcesKeepSleepTimerAndOnlyChaptersOfferDownloads() {
        XCTAssertEqual(AudioMenu.items(sermon: true), [.sleepTimer])
        XCTAssertEqual(AudioMenu.items(sermon: false), [.sleepTimer, .chapterDownloads, .downloadedAudio])
        let timer = SleepTimer(.minutes(5), from: zero)
        XCTAssertTrue(timer.isDue(at: zero.addingTimeInterval(300)))
        XCTAssertEqual(AudioMenu.endMessage(title: "Synthetic sermon"), "Stops when Synthetic sermon ends")
        XCTAssertEqual(AudioMenu.endMessage(title: "Synthetic 1"), "Stops when Synthetic 1 ends")
    }

    func testMomentInputIncludesStartsFromOtherSermons() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        container.mainContext.insert(ListeningSpan(uid: "start", sessionUID: "s", recordingUID: "r", edge: "start", at: zero, seconds: 10, device: "test"))
        container.mainContext.insert(ListeningSpan(uid: "other", sessionUID: "other-sermon", recordingUID: "other-recording", edge: "start", at: zero.addingTimeInterval(20), seconds: 0, device: "test"))
        try container.mainContext.save()
        let spans = StudyActions(context: container.mainContext).listeningMomentEdges()
        XCTAssertEqual(Set(spans.map(\.sessionUID)), ["s", "other-sermon"])
        XCTAssertNil(ListeningMoments.moment(at: zero.addingTimeInterval(30), recording: recording(), spans: spans,
            sermonStart: nil, lastWritten: zero.addingTimeInterval(60)))
    }

    func testRecordingImportPreviewMatchesTheWinningImportedChoiceAndRemoval() throws {
        for (offset, removed, resolution) in [(20.0, false, WebImport.PreviewResolution.replaceRecording),
                                              (20, true, .removeRecording), (-20, false, .keepLocal),
                                              (0, true, .removeRecording), (0, false, .replaceRecording)] {
            let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            defer { withExtendedLifetime(container) {} }
            let actions = StudyActions(context: container.mainContext)
            let sermon = try actions.startSermon(title: "Synthetic import preview")
            let local = try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///local.mp3"))
            local.createdAt = zero; local.updatedAt = zero
            try container.mainContext.save()
            let incoming = SermonRecording(sessionUID: sermon.uid, choiceJSON: try SermonRecordings.encode(.init(kind: "audio", link: "file:///incoming.mp3")))
            incoming.createdAt = zero; incoming.updatedAt = zero.addingTimeInterval(offset)
            incoming.removedAt = removed ? incoming.updatedAt : nil
            let data = try JSONSerialization.data(withJSONObject: ["schema_version": 8,
                "sermon_recordings": [SermonRecordingArchive.recordingRow(incoming)]])
            let preview = try WebImport.preview(data, context: container.mainContext)
            let row = try XCTUnwrap(preview.conflicting.first { $0.section == "sermon_recordings" })
            XCTAssertEqual(row.resolution, resolution)
            if removed { XCTAssertTrue(try XCTUnwrap(row.resolution).description.contains("will be removed")) }
            else if resolution == .replaceRecording { XCTAssertTrue(try XCTUnwrap(row.resolution).description.contains("will replace")) }
            let expected = SermonRecordingArchive.recordingRow(resolution == .keepLocal ? local : incoming)
            _ = try WebImport.run(data, context: container.mainContext)
            let winner = try XCTUnwrap(actions.recording(of: sermon, includingRemoved: true))
            XCTAssertEqual(SermonRecordingArchive.key(SermonRecordingArchive.recordingRow(winner)), SermonRecordingArchive.key(expected))
        }
    }

    func testSpanImportPreviewUsesTheSameImmutableCopyWinnerAsImport() throws {
        for seconds in [1.0, 9] {
            let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            defer { withExtendedLifetime(container) {} }
            let local = ListeningSpan(uid: "span", sessionUID: "s", recordingUID: "r", edge: "start", at: zero, seconds: 5, device: "test")
            container.mainContext.insert(local)
            try container.mainContext.save()
            var row = SermonRecordingArchive.spanRow(local); row["seconds"] = seconds
            let data = try JSONSerialization.data(withJSONObject: ["schema_version": 8, "listening_spans": [row]])
            let preview = try WebImport.preview(data, context: container.mainContext)
            XCTAssertEqual(preview.conflicting.first?.resolution, seconds < 5 ? .preferIncomingSpan : .keepLocal)
            _ = try WebImport.run(data, context: container.mainContext)
            let saved = try container.mainContext.fetch(FetchDescriptor<ListeningSpan>())
            XCTAssertEqual(SermonRecordingArchive.uniqueSpans(saved).first?.seconds, min(seconds, 5))
        }
    }
    func testExportRetainsSubmillisecondRemovalOrderingOverLocalLiveCopy() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let live = SermonRecording(sessionUID: "s", choiceJSON: try SermonRecordings.encode(.init(kind: "audio", link: "file:///a.mp3")))
        live.updatedAt = Date(timeIntervalSinceReferenceDate: 1000.0002)
        container.mainContext.insert(live)
        let removed = SermonRecording(sessionUID: "s", choiceJSON: live.choiceJSON)
        removed.updatedAt = Date(timeIntervalSinceReferenceDate: 1000.0004)
        removed.removedAt = removed.updatedAt
        let row = SermonRecordingArchive.recordingRow(removed)
        _ = try SermonRecordings.importRows(recordings: [row], spans: [], context: container.mainContext)
        let winner = try XCTUnwrap(SermonRecordings.current(try container.mainContext.fetch(FetchDescriptor<SermonRecording>())))
        XCTAssertNotNil(winner.removedAt)
        XCTAssertEqual(winner.updatedAt, removed.updatedAt)
    }

    func testPlaybackSeekRateSourceChangeAndRepeatedStops() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext)
        let sermon = try actions.startSermon(title: "Synthetic")
        let row = try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///synthetic.mp3"))
        let tracker = ListeningPlayback(study: StudyContextAccess(container.mainContext), sessionUID: sermon.uid, recordingUID: try XCTUnwrap(SermonRecordings.sourceUID(row)))
        trackers.append(tracker)
        try tracker.play(seconds: 10, rate: 1, at: zero)
        try tracker.play(seconds: 10, rate: 1, at: zero)
        try tracker.change(from: 20, to: 600, rate: 1, at: zero.addingTimeInterval(10))
        try tracker.change(from: 610, to: 610, rate: 1.5, at: zero.addingTimeInterval(20))
        let edges = actions.listeningSpans(of: sermon.uid).map(ListeningMoments.edge)
        XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(15), recording: SermonRecordings.momentRecording(row), spans: edges, sermonStart: nil, lastWritten: zero.addingTimeInterval(25)), 605)
        XCTAssertEqual(ListeningMoments.moment(at: zero.addingTimeInterval(24), recording: SermonRecordings.momentRecording(row), spans: edges, sermonStart: nil, lastWritten: zero.addingTimeInterval(25)), 616)
        try tracker.stop(seconds: 617.5, at: zero.addingTimeInterval(25))
        try tracker.stop(seconds: 617.5, at: zero.addingTimeInterval(25))
        XCTAssertEqual(actions.listeningSpans(of: sermon.uid).count, 6)
        XCTAssertNil(tracker.startUID)
    }
    func testYouTubeMomentURLReplacesAnExistingTimeAndDoesNotAcceptFakeHost() throws {
        let choice = SermonRecordings.Choice(kind: "youtube", link: "https://www.youtube.com/watch?v=synthetic&t=3")
        XCTAssertEqual(SermonRecordings.openURL(choice, seconds: 74)?.absoluteString, "https://www.youtube.com/watch?v=synthetic&t=74")
        XCTAssertThrowsError(try SermonRecordings.checked(.init(kind: "youtube", link: "https://youtube.com.evil.invalid/watch?v=x")))
        XCTAssertEqual(try SermonRecordings.pasted("file:///synthetic.mp3").kind, "audio")
    }
    func testAdditiveSchemaUsesTheExistingBeforeSchemaBackup() throws {
        let previous = (Store.n2Backup, Store.n3Backup)
        defer { (Store.n2Backup, Store.n3Backup) = previous }
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-listening-migration-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let added: Set<ObjectIdentifier> = [ObjectIdentifier(SermonRecording.self), ObjectIdentifier(ListeningSpan.self)]
        let before = Schema(StudySchema.models.filter { !added.contains(ObjectIdentifier($0)) })
        do {
            let old = try ModelContainer(for: before, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            defer { withExtendedLifetime(old) {} }
            _ = try StudyActions(context: old.mainContext).startSermon(title: "Before recordings")
            Store.recordSchema(url, schema: before)
        }
        let (container, _, problem) = Store.makeContainer(folder: folder)
        defer { withExtendedLifetime(container) {} }
        XCTAssertNil(problem)
        XCTAssertEqual(StudyActions(context: container.mainContext).sermons().first?.title, "Before recordings")
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path)
        XCTAssertTrue(copies.contains { $0.hasPrefix("before-schema-") })
        XCTAssertTrue(try String(contentsOf: Store.schemaFile(url), encoding: .utf8).contains("ListeningSpan"))
    }

    /// The seek deliberately completes after the owning container dies. Previously both
    /// loadRecording's frame and the source retained actions/models from that dead study.
    func testDelayedPlayerCompletionAfterContainerReleaseDoesNotWrite() async throws {
        let entered = expectation(description: "seek entered")
        let gate = ListeningTestGate()
        let player = AudioPlayer(facsimiles: Facsimiles(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), seekRecording: { _, _ in
            entered.fulfill()
            await gate.wait()
            return true
        })
        players.append(player)
        var container: ModelContainer? = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        weak var released = container
        let source = try makeSource(in: XCTUnwrap(container))
        let task = Task { await player.loadRecording(source) }
        await fulfillment(of: [entered], timeout: 5)
        container = nil
        XCTAssertNil(released, "The player must not own a study's container")
        player.refreshRecordingSource()
        await gate.release()
        await task.value
        await Task.yield()
        player.pause()
        XCTAssertFalse(player.playing)
        XCTAssertNil(player.sermonSource)
        XCTAssertNil(player.recentSermon)
        XCTAssertFalse(source.study.isAvailable)
    }

    func testDelayedSpanStopAfterContainerReleaseIsSkipped() async throws {
        var container: ModelContainer? = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        weak var released = container
        let source = try makeSource(in: XCTUnwrap(container))
        let tracker = ListeningPlayback(study: source.study, sessionUID: source.sessionUID, recordingUID: source.recordingUID)
        trackers.append(tracker)
        XCTAssertTrue(try tracker.play(seconds: 0, rate: 1, at: zero))
        container = nil
        // An autoreleased or task-held reference can keep the container a moment past `nil`; what
        // matters is that the late stop below writes nothing once it's gone.
        for _ in 0..<200 where released != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(released)
        await Task.yield()
        XCTAssertFalse(try tracker.stop(seconds: 10, at: zero.addingTimeInterval(10)))
        XCTAssertNil(tracker.startUID)
    }

    func testClearingAPlayerRejectsItsOldSeekCompletionAfterAnotherLoad() async throws {
        let entered = expectation(description: "first seek entered")
        let gate = ListeningTestGate()
        var attempts = 0
        let player = AudioPlayer(facsimiles: Facsimiles(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), seekRecording: { _, _ in
            attempts += 1
            guard attempts == 1 else { return false }
            entered.fulfill()
            await gate.wait()
            return true
        })
        players.append(player)
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let source = try makeSource(in: container)
        let old = Task { await player.loadRecording(source) }
        await fulfillment(of: [entered], timeout: 5)
        player.clearSource()
        await player.loadRecording(source, seconds: 20)
        player.pause()
        await gate.release()
        await old.value
        XCTAssertFalse(player.playing)
        XCTAssertEqual(player.sourceTitle, "Synthetic playback")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<ListeningSpan>()), 0)
    }

    func testOldSpanCannotWriteIntoResetOrReplacementStudyWithSameUIDs() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let replacement = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime((container, replacement)) {} }
        let source = try makeSource(in: container)
        let tracker = ListeningPlayback(study: source.study, sessionUID: source.sessionUID, recordingUID: source.recordingUID)
        trackers.append(tracker)
        try tracker.play(seconds: 0, rate: 1, at: zero)
        let uid = try XCTUnwrap(tracker.startUID)
        // Retire callbacks BEFORE erasing stores. SwiftData's erased container cannot be
        // reused for inserts or fetches; keep it alive to exercise that exact hazard.
        source.study.invalidate()
        container.deleteAllData()
        let restored = try makeSource(in: replacement)
        XCTAssertEqual(restored.sessionUID, source.sessionUID)
        XCTAssertEqual(restored.recordingUID, source.recordingUID)
        replacement.mainContext.insert(ListeningSpan(uid: uid, sessionUID: restored.sessionUID, recordingUID: restored.recordingUID,
            edge: "start", at: zero, seconds: 0, rate: 1, device: "test"))
        try replacement.mainContext.save()
        var touchedContext = false
        XCTAssertNil(source.study.withActions { _ in touchedContext = true; return true })
        XCTAssertFalse(touchedContext, "Retirement must be checked before resolving any context")
        XCTAssertNil(source.refreshed())
        XCTAssertFalse(try tracker.stop(seconds: 10, at: zero.addingTimeInterval(10)))
        XCTAssertNil(tracker.startUID)
        XCTAssertFalse(try tracker.play(seconds: 20, rate: 1))
        XCTAssertNil(tracker.startUID)
        XCTAssertEqual(try replacement.mainContext.fetchCount(FetchDescriptor<ListeningSpan>()), 1,
                       "A late callback must neither end the restored start nor begin another")
    }

    func testChangingAMissingSpanDoesNotRestartPlayback() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let source = try makeSource(in: container)
        let tracker = ListeningPlayback(study: source.study, sessionUID: source.sessionUID, recordingUID: source.recordingUID)
        trackers.append(tracker)
        try tracker.play(seconds: 0, rate: 1, at: zero)
        let uid = try XCTUnwrap(tracker.startUID)
        for row in try container.mainContext.fetch(FetchDescriptor<ListeningSpan>(predicate: #Predicate { $0.uid == uid })) {
            container.mainContext.delete(row)
        }
        try container.mainContext.save()
        try tracker.change(from: 10, to: 20, rate: 1, at: zero.addingTimeInterval(10))
        XCTAssertNil(tracker.startUID)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<ListeningSpan>()), 0)
    }

    func testListenSelectsSermonSynchronouslyAndQueuedChapterPreloadCannotReplaceIt() async throws {
        let entered = expectation(description: "seek entered")
        let gate = ListeningTestGate()
        let player = AudioPlayer(facsimiles: Facsimiles(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)), seekRecording: { _, _ in
            entered.fulfill()
            await gate.wait()
            return false  // The made-up address has no media; keep its selected source visible.
        })
        players.append(player)
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let source = try makeSource(in: container)
        let chapter = ChapterAudio.Chapter(book: "Synthetic", chapter: 1, file: "synthetic.mp3", bytes: 0, sha256: "", seconds: 20)
        player.current = chapter
        let task = try XCTUnwrap(player.listen(to: source))
        // These checks run before a single yield: the bar may appear immediately after Listen.
        XCTAssertEqual(player.sermonSource?.sessionUID, source.sessionUID)
        XCTAssertEqual(player.sourceTitle, "Synthetic playback")
        XCTAssertNil(player.current)
        XCTAssertTrue(player.hasSource)
        XCTAssertTrue(player.starting)
        player.refreshRecordingSource()  // A view revision on Listen must keep this source.
        await fulfillment(of: [entered], timeout: 5)
        await player.preload(chapter)  // A fallback queued by an older empty bar is now too late.
        XCTAssertEqual(player.sermonSource?.sessionUID, source.sessionUID)
        XCTAssertNil(player.current)
        await gate.release()
        await task.value
        XCTAssertEqual(player.sourceTitle, "Synthetic playback")
        XCTAssertNil(player.current)
        XCTAssertFalse(player.starting)
    }

    /// Generated silence only: the successful resume must not race a missing-file failure.
    private func silentRecording(in folder: URL) throws -> URL {
        let bytes = 8_000 * 2 * 120
        var wav = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) }
        }
        wav.append(Data("RIFF".utf8)); append(UInt32(36 + bytes)); wav.append(Data("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(8_000)); append(UInt32(16_000)); append(UInt16(2)); append(UInt16(16))
        wav.append(Data("data".utf8)); append(UInt32(bytes)); wav.append(Data(repeating: 0, count: bytes))
        let url = folder.appending(path: "synthetic-silence.wav")
        try wav.write(to: url)
        return url
    }

    private func makeSource(in container: ModelContainer, link: String = "file:///synthetic.mp3") throws -> AudioPlayer.SermonSource {
        // These saves can leave autoreleased SwiftData objects until the next actor turn. The
        // lifetime tests must measure the returned source's ownership, not those setup temporaries.
        try autoreleasepool {
            let actions = StudyActions(context: container.mainContext)
            let sermon = try actions.startSermon(title: "Synthetic playback")
            sermon.uid = "synthetic-sermon"
            let choice = SermonRecordings.Choice(kind: "audio", link: link)
            let row = try actions.setRecording(sermon, choice: choice)
            return .init(sessionUID: sermon.uid, recordingUID: try XCTUnwrap(SermonRecordings.sourceUID(row)),
                         title: sermon.displayTitle, choice: choice, study: StudyContextAccess(container.mainContext))
        }
    }

    func testWholeChoiceWinnerTombstoneAndValidation() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext)
        let sermon = try actions.startSermon(title: "Synthetic talk")
        let first = try actions.setRecording(sermon, choice: .init(kind: "audio", link: "https://example.invalid/a.mp3", startsAt: 20))
        let second = SermonRecording(sessionUID: sermon.uid, choiceJSON: try SermonRecordings.encode(.init(kind: "youtube", link: "https://www.youtube.com/watch?v=madeup", startsAt: 80)))
        second.updatedAt = first.updatedAt.addingTimeInterval(1)
        container.mainContext.insert(second)
        try container.mainContext.save()
        XCTAssertEqual(SermonRecordings.current([first, second])?.choice?.kind, "youtube")
        XCTAssertEqual(SermonRecordings.current([second, first])?.choice?.startsAt, 80)
        second.updatedAt = first.updatedAt
        XCTAssertEqual(SermonRecordings.current([first, second])?.choiceJSON, SermonRecordings.current([second, first])?.choiceJSON)
        try actions.removeRecording(sermon)
        XCTAssertNil(actions.recording(of: sermon))
        XCTAssertNotNil(actions.recording(of: sermon, includingRemoved: true)?.removedAt)
        try actions.restoreRecording(sermon)
        XCTAssertNotNil(actions.recording(of: sermon))
        for invalid in [-1.0, .infinity, -.infinity, .nan] {
            XCTAssertThrowsError(try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///synthetic.mp3", startsAt: invalid)))
        }
        XCTAssertThrowsError(try actions.nudgeRecording(sermon, by: -.infinity))
    }
    func testSpansAreWrittenOnceAndDoNotFollowReplacementSource() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext, device: "test")
        let sermon = try actions.startSermon(title: "Synthetic")
        let a = SermonRecordings.Choice(kind: "audio", link: "file:///a.mp3", startsAt: 0)
        let row = try actions.setRecording(sermon, choice: a)
        let sourceA = try XCTUnwrap(SermonRecordings.sourceUID(row))
        let start = try actions.startListening(sessionUID: sermon.uid, recordingUID: sourceA, seconds: 10, rate: 1.5, at: zero)
        try actions.endListening(startUID: start.uid, seconds: 25, at: zero.addingTimeInterval(10))
        try actions.endListening(startUID: start.uid, seconds: 999, at: zero.addingTimeInterval(99))
        XCTAssertEqual(actions.listeningSpans(of: sermon.uid).count, 2)
        XCTAssertEqual(actions.listeningSpans(of: sermon.uid).first { $0.edge == "end" }?.seconds, 25)
        try actions.nudgeRecording(sermon, by: 10)
        XCTAssertEqual(SermonRecordings.sourceUID(row), sourceA)
        try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///b.mp3"))
        XCTAssertNotEqual(SermonRecordings.sourceUID(row), sourceA)
        XCTAssertNil(ListeningMoments.moment(at: zero.addingTimeInterval(5), recording: SermonRecordings.momentRecording(row),
                                            spans: actions.listeningSpans(of: sermon.uid).map(ListeningMoments.edge), sermonStart: nil, lastWritten: nil))
        try actions.setRecording(sermon, choice: a)
        XCTAssertEqual(SermonRecordings.sourceUID(row), sourceA)
    }
    func testArchiveRoundTripAndImportWinnerKeepsTombstonesAndSpanFamilies() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let copy = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime((container, copy)) {} }
        let actions = StudyActions(context: container.mainContext)
        let sermon = try actions.startSermon(title: "Synthetic")
        let recording = try actions.setRecording(sermon, choice: .init(kind: "audio", link: "file:///a.mp3", startsAt: 12))
        let start = try actions.startListening(sessionUID: sermon.uid, recordingUID: XCTUnwrap(SermonRecordings.sourceUID(recording)), seconds: 12, rate: 1, at: zero)
        try actions.endListening(startUID: start.uid, seconds: 22, at: zero.addingTimeInterval(10))
        try actions.removeRecording(sermon)
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertEqual((archive["sermon_recordings"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((archive["listening_spans"] as? [[String: Any]])?.count, 2)
        let data = try JSONSerialization.data(withJSONObject: archive)
        try WebImport.validateRestoreSections(data)
        _ = try WebImport.run(data, context: copy.mainContext)
        try WebImport.verifyRestored(data, context: copy.mainContext)
        let restored = StudyActions(context: copy.mainContext)
        XCTAssertNotNil(restored.fetch(SermonRecording.self).first?.removedAt)
        XCTAssertEqual(restored.fetch(ListeningSpan.self).count, 2)
        // Import older live state over a removal: it cannot resurrect the recording.
        var older = try XCTUnwrap((archive["sermon_recordings"] as? [[String: Any]])?.first)
        older["updated_at"] = StudyExport.iso(zero)
        older["updated_at_reference"] = zero.timeIntervalSinceReferenceDate
        older["removed_at"] = NSNull()
        older["removed_at_reference"] = NSNull()
        _ = try SermonRecordings.importRows(recordings: [older], spans: [], context: copy.mainContext)
        XCTAssertNotNil(restored.recording(of: sermon, includingRemoved: true)?.removedAt)
    }
}
