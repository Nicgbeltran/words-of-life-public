import Observation
import SwiftData
import XCTest

@MainActor final class LeafMigrationTests: XCTestCase {
    func testFrozenCoverageExplicitlyRecognizesProofAndNativeCopiesAndRejectsUnknownMigrationRows() throws {
        let root = "00000000-0000-0000-0000-000000000001", other = "00000000-0000-0000-0000-000000000002"
        let replay = LeafMigration.replay(input([rev("r",[],body(root),1)],[root:page([1200],width:1300)]))
        let snapshot = LeafMoveSnapshot(replay,note:"n",excluded:[])
        let coverage = LeafMigrationCache.Coverage(snapshots:["n":snapshot])
        let edges = ["copied":["source"]]
        let proof = WritingPiece(uid:WritingRule.contentUID(["leaf-copy-proof","n",root,WritingRule.json(edges)]),
            placeKind:"leaf",placeUID:WritingLeaves.noteUID("n"),anchor:anchor,space:"drawing-1000",elements:[],
            noteUID:"n",replaces:edges,sourceRecordUID:"leaf-revision/r",device:"")
        proof.pageUID = root
        XCTAssertTrue(coverage.accepts(proof))
        proof.uid = "unrecognized-proof"
        XCTAssertFalse(coverage.accepts(proof),"a proof-shaped unknown row is not retained proof")
        let copy = WritingPiece(placeKind:"leaf",placeUID:WritingLeaves.noteUID("n"),anchor:anchor,space:"drawing-1000",
            elements:replay.steps.flatMap(\.added).map(\.element),noteUID:"n",sourceRecordUID:"leaf-revision/r",device:"test")
        copy.pageUID = UUID().uuidString.lowercased(); copy.pageGeometryJSON = WritingLeaves.Geometry(try DrawingFormat.decode(XCTUnwrap(replay.pagesByRevision["r"]?.first?.bytes))).json
        XCTAssertTrue(coverage.accepts(copy),"Save as a New Note is a native UUID row, not a migration addition")
        copy.uid = "unknown-migration"
        XCTAssertFalse(coverage.accepts(copy))
        let elements = LeafMigration.elements(try DrawingFormat.decode(XCTUnwrap(replay.pagesByRevision["r"]?.first?.bytes)),note:"n",root:other)
        let losing = WritingPiece(uid:LeafMoveSnapshot.pieceUID(note:"n",step:"r",root:other,elements:elements),placeKind:"leaf",
            placeUID:SermonScroll.leafUID("s"),anchor:anchor,space:"drawing-1000",elements:elements,noteUID:"n",sourceRecordUID:"leaf-revision/r",device:"")
        losing.sessionUID = "s"; losing.pageUID = SermonScroll.legacyPage("n",other)
        XCTAssertFalse(coverage.accepts(losing),"an unmappable sermon migration addition fails closed")
    }

    /// A sermon page's handwriting moves into its sermon's scroll leaf, which belongs to no note. A
    /// question flagged on that page in the box is still its note's: the note lists it (batch 15's
    /// gate, QuestionsUITests: the flag was kept with no note, and the page listed 2 of 3).
    func testAQuestionOnAMovedSermonPageIsItsNotes() throws {
        let x = "00000000-0000-0000-0000-000000000001"
        let c = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        let a = StudyActions(context:c.mainContext), s = SermonSession(uid:"question-sermon")
        c.mainContext.insert(s)
        let n = Note(uid:"question-page",anchor:SermonRecord.anchor(s.uid)); c.mainContext.insert(n)
        c.mainContext.insert(Drawing(uid:x,data:page([200])))
        let revision = NoteRevision(uid:"r",noteUID:n.uid,parentUID:nil,body:body(x),createdAt:Date(timeIntervalSince1970:1))
        revision.leafVersion = 0; c.mainContext.insert(revision)
        try c.mainContext.save()
        XCTAssertTrue(try a.moveNoteHandwriting(n))
        let leaf = try XCTUnwrap(a.leaf(SermonScroll.leafUID(s.uid)))
        XCTAssertNil(leaf.noteUID, "the scroll's leaf is the sermon's")
        let page = try XCTUnwrap(a.leafPages(leaf).first?.0)
        XCTAssertEqual(a.leafPageNoteUID(leaf, page: page), n.uid)
        let mark = QuestionMark(rect: CGRect(x:200,y:30,width:80,height:40))
        try a.recordLeafQuestions([mark], baseline: [], leaf: leaf, page: page)
        XCTAssertEqual(a.questionFlag(mark.id)?.noteUID, n.uid)
        XCTAssertEqual(a.questions(of: n).map(\.id), [mark.id], "the page lists its question")
        // A page of strokes kept aside from it follows the page it was written on.
        let kept = SermonScrollKeep.page(writtenOn: page, width: 1200, reasons: [.wider])
        XCTAssertEqual(a.leafPageNoteUID(leaf, page: kept), n.uid)
        // A note in Trash owns nothing new (batch 17's review, P2 1).
        try a.trash(n)
        XCTAssertNil(a.leafPageNoteUID(leaf, page: page))
        XCTAssertNil(a.leafPageNoteUID(leaf, page: kept))
    }

    func testCompetingSermonMovesRejectUnmappedPagesInBothOrdersAndFreshRestore() throws {
        let x = "00000000-0000-0000-0000-000000000001", y = "00000000-0000-0000-0000-000000000002"
        let rows = [rev("empty",[],"Words",1),rev("x",["empty"],body(x),2),
                    rev("y",["empty"],body(y),3),rev("yx",["y"],body(x),4)]
        let bytes = [x:page([1200],width:1300),y:page([200],width:2600)]
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        func moved(_ sibling: Bool) throws -> (ModelContainer,StudyActions,WritingLeaf) {
            let c = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
            let a = StudyActions(context:c.mainContext), s = SermonSession(uid:"competing-sermon")
            c.mainContext.insert(s)
            let n = Note(uid:"competing-page",anchor:SermonRecord.anchor(s.uid)); c.mainContext.insert(n)
            for (id,data) in bytes { c.mainContext.insert(Drawing(uid:id,data:data)) }
            for r in rows where sibling || r.uid != "x" {
                let revision = NoteRevision(uid:r.uid,noteUID:n.uid,parentUID:r.parents.first,body:r.body,createdAt:r.at)
                revision.leafVersion = 0; c.mainContext.insert(revision)
            }
            try c.mainContext.save()
            let replay = LeafMigration.replay(a.leafInput(n))
            XCTAssertEqual(replay.roots[x],sibling ? x : y)
            XCTAssertTrue(try a.moveNoteHandwriting(n))
            return (c,a,try XCTUnwrap(a.leaf(SermonScroll.leafUID(s.uid))))
        }
        let expected = try DrawingFormat.decode(XCTUnwrap(bytes[x]))
        func check(_ a: StudyActions, _ leaf: WritingLeaf) throws {
            let pages = a.leafPages(leaf)
            XCTAssertEqual(pages.map(\.0),[SermonScroll.legacyPage("competing-page",y)])
            XCTAssertEqual(pages.map(\.1),[expected])
            XCTAssertEqual(pages.first?.1.width,1300)
            XCTAssertEqual(pages.first.flatMap { WritingLeaves.bounds($0.1) },WritingLeaves.bounds(expected))
            XCTAssertEqual(History.leafPages(a.historySnapshot(),place:leaf.uid,at:.distantFuture).map(\.1),[expected])
        }
        for loserFirst in [false,true] {
            let (c,a,leaf) = try moved(loserFirst), (peer,b,_) = try moved(!loserFirst)
            defer { withExtendedLifetime((c,peer)) {} }
            let allIDs = Set((a.fetch(WritingPiece.self)+b.fetch(WritingPiece.self)).map(\.uid))
            let incoming = try StudyExport.data(peer.mainContext)
            let report = try WebImport.run(incoming,context:c.mainContext,library:library)
            XCTAssertTrue(report.problems.isEmpty)
            try check(a,leaf)
            XCTAssertEqual(Set(a.fetch(WritingPiece.self).map(\.uid)),allIDs,"losing rows remain stored")
            let archive = try StudyExport.data(c.mainContext)
            let restored = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
            let imported = try WebImport.run(archive,context:restored.mainContext,library:library,mode:.verifiedFreshRestore)
            XCTAssertTrue(imported.problems.isEmpty)
            let back = StudyActions(context:restored.mainContext)
            XCTAssertEqual(Set(back.fetch(WritingPiece.self).map(\.uid)),allIDs)
            try check(back,XCTUnwrap(back.leaf(leaf.uid)))
        }
    }

    func testDeferredStartupDoesNotMoveOrProjectLeavesUntilTheReaderIsReady() async throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let fixture = try study(input([rev("r1", [], body(root), 1)], [root: page([10])]))
        defer { withExtendedLifetime(fixture.0) {} }
        let model = AppModel(library: try Library.inMemory(), context: fixture.0.mainContext,
            defaults: UserDefaults(suiteName: "n3-first-reader-\(UUID())")!, keepsArchive: false)
        let wasBackup = Store.n3Backup; Store.n3Backup = true
        defer { Store.n3Backup = wasBackup }
        model.defersLeafStartup = true
        let other = model.anotherWindow(slot: 1)
        XCTAssertTrue(other.defersLeafStartup, "Restored windows share the launch gate")
        XCTAssertNil(other.moveLeavesInBackground())
        if let task = model.moveLeavesInBackground() { await task.value }
        XCTAssertTrue(model.actions.fetch(WritingLeaf.self).isEmpty, "No first move before the first reader")
        XCTAssertTrue(model.leafBlocks(book: "Example", chapter: 1).isEmpty, "No leaf projection before the first reader")
        model.defersLeafStartup = false
        XCTAssertFalse(other.defersLeafStartup)
        await model.moveLeavesInBackground()?.value
        XCTAssertEqual(model.actions.fetch(WritingLeaf.self).count, 1)
        XCTAssertEqual(model.actions.leafPages(try XCTUnwrap(model.actions.fetch(WritingLeaf.self).first)).first?.1.strokes.count, 1)
    }

    /// Lane N3's gate (2026-10-31): leaves held back from the first layout, then the deferral's
    /// end and a pass with nothing to move, built the reader two or three more times just after
    /// launch (0.6-1 s of the iPad gate's main thread under load). The first layout projects
    /// leaves; only the move waits, and only a move redraws.
    func testOnlyTheMoveWaitsForTheFirstReaderAndOnlyAMoveRedraws() async throws {
        let wasBackup = Store.n3Backup; Store.n3Backup = true
        defer { Store.n3Backup = wasBackup }
        func settle(_ context: ModelContext) async throws {
            let cache = LeafMigrationCache.of(context)
            for _ in 0..<400 where cache.running { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertFalse(cache.running, "the background pass ends")
        }
        let root = "00000000-0000-0000-0000-000000000001"
        let fixture = try study(input([rev("r1", [], body(root), 1)], [root: page([10])]))
        defer { withExtendedLifetime(fixture.0) {} }
        let model = AppModel(library: try Library.inMemory(), context: fixture.0.mainContext,
            defaults: UserDefaults(suiteName: "n3-quiet-launch-\(UUID())")!, keepsArchive: false)
        model.defersLeafStartup = true
        var start = model.writingRevision
        await model.finishLeafStartup()
        try await settle(fixture.0.mainContext)
        XCTAssertFalse(model.defersLeafStartup)
        XCTAssertEqual(model.actions.fetch(WritingLeaf.self).count, 1, "the handwritten note moves once the reader is there")
        XCTAssertEqual(model.writingRevision, start + 1, "the move redraws; the deferral's end alone doesn't")

        // The next launch: the moved leaf is in the first layout, and neither the deferral's end
        // nor a pass with nothing left to move is a change any view redraws for.
        model.defersLeafStartup = true
        XCTAssertEqual(model.leafBlocks(book: "Example", chapter: 1).count, 1, "the first layout projects the leaf")
        start = model.writingRevision
        var redrawn = false
        withObservationTracking { _ = model.writingRevision; _ = model.defersLeafStartup } onChange: { redrawn = true }
        await model.finishLeafStartup()
        try await settle(fixture.0.mainContext)
        XCTAssertFalse(model.defersLeafStartup)
        XCTAssertEqual(model.writingRevision, start)
        XCTAssertFalse(redrawn)
    }

    /// The real-study trial (2026-11-01): a launch whose window task was cancelled in its
    /// breathing room, or that opened no window at all, left the move held back for good, and
    /// four minutes on the copy had no leaf. However the launch's tasks end, the move starts.
    func testTheMoveStartsAfterLaunchHoweverTheWindowTaskEnds() async throws {
        let wasBackup = Store.n3Backup; Store.n3Backup = true
        defer { Store.n3Backup = wasBackup }
        func settle(_ context: ModelContext) async throws {
            let cache = LeafMigrationCache.of(context)
            for _ in 0..<400 where cache.running { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertFalse(cache.running, "the background pass ends")
        }
        func launched(_ name: String) throws -> (ModelContainer, AppModel) {
            let root = "00000000-0000-0000-0000-000000000001"
            let fixture = try study(input([rev("r1", [], body(root), 1)], [root: page([10])]))
            let model = AppModel(library: try Library.inMemory(), context: fixture.0.mainContext,
                defaults: UserDefaults(suiteName: "n3-\(name)-\(UUID())")!, keepsArchive: false)
            model.defersLeafStartup = true
            return (fixture.0, model)
        }

        // The first window's task, cancelled before its breathing room is over.
        let (cancelledStudy, cancelled) = try launched("cancelled-window")
        defer { withExtendedLifetime(cancelledStudy) {} }
        let task = Task { await cancelled.finishLeafStartup() }
        task.cancel()
        await task.value
        try await settle(cancelledStudy.mainContext)
        XCTAssertFalse(cancelled.defersLeafStartup, "a cancelled window task still ends the wait")
        XCTAssertEqual(cancelled.actions.fetch(WritingLeaf.self).count, 1, "and the note moves")

        // No window at all: lifecycle maintenance once the wait has lasted long enough (App.init's
        // own timer asks the same question).
        let (windowlessStudy, windowless) = try launched("no-window")
        defer { withExtendedLifetime(windowlessStudy) {} }
        windowless.lifecycleMaintenance(at: .now)
        XCTAssertTrue(windowless.defersLeafStartup, "not straight after launch: the first window may still come")
        windowless.lifecycleMaintenance(at: .now.addingTimeInterval(60))
        try await settle(windowlessStudy.mainContext)
        XCTAssertFalse(windowless.defersLeafStartup)
        XCTAssertEqual(windowless.actions.fetch(WritingLeaf.self).count, 1, "a launch with no window still moves")
    }

    func testOnlyCurrentSnapshotAddressesCompleteMovesAndArchivesKeepStoredPieceIDs() throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let (container, actions, note) = try study(input([rev("r1",[],body(root),1)],[root:page([10],width:1300)]))
        defer { withExtendedLifetime(container) {} }
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let marker = try XCTUnwrap(actions.fetch(WritingPiece.self).first { $0.leafMoveJSON != nil })
        let raw = try XCTUnwrap(marker.leafMoveJSON)
        marker.uid = WritingRule.contentUID(["leaf-moved",note.uid])
        try container.mainContext.save()
        LeafMigrationCache.of(container.mainContext).replays.removeAll()
        XCTAssertNil(LeafMoveSnapshot.completionNote(marker),"a branch-only shared ID is not a completed snapshot")
        XCTAssertFalse(actions.noteHandwritingMoved(note))
        let row = WritingArchive.pieceRow(marker,iso: { _ in NSNull() })
        XCTAssertEqual(row["id"] as? String,marker.uid,"export keeps even an unrecognized piece under its stored ID")
        let exported = WritingArchive.exportRows(actions,inks:[],writing:[],iso: { _ in NSNull() })
        XCTAssertEqual(Set((exported.bible["pieces"] as? [[String:Any]] ?? []).compactMap { $0["id"] as? String }),Set(actions.fetch(WritingPiece.self).map(\.uid)))
        let fresh = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        var incoming = row; incoming["id"] = marker.uid
        _ = try WritingArchive.importRows(pieces:[incoming],changes:[],legacy:[:],context:fresh.mainContext,newInk:[],newWriting:[])
        XCTAssertEqual(try fresh.mainContext.fetch(FetchDescriptor<WritingPiece>()).map(\.uid),[marker.uid],"import also leaves the ID alone")
        var incomplete = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any])
        incomplete["firstPages"] = nil
        let withoutFirstPages = String(decoding:try JSONSerialization.data(withJSONObject:incomplete,options:.sortedKeys),as:UTF8.self)
        XCTAssertNil(LeafMoveSnapshot.read(withoutFirstPages),"the intermediate snapshot without firstPages is not a supported format")
        marker.leafMoveJSON = nil
        XCTAssertNil(LeafMoveSnapshot.completionNote(marker),"a completion always carries its coverage")
    }

    func testVerifiedFreshRestoreKeepsCurrentCompetingSnapshotsAndEveryPieceID() throws {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let anchor = try StudyActions.anchor(in:XCTUnwrap(library.chapter("Example",1)),start:2,end:2)
        let root = "00000000-0000-0000-0000-000000000001", later = "00000000-0000-0000-0000-000000000002"
        let rows = [rev("r2",[],body(root),1),rev("r10",["r2"],body(later),2)]
        func moved(_ count: Int) throws -> (ModelContainer,StudyActions,Note) {
            let container = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
            let actions = StudyActions(context:container.mainContext), note = Note(uid:"restore-note",anchor:anchor)
            container.mainContext.insert(note)
            for (id,bytes) in [root:page([10,200],width:1300),later:page([200],width:2600)] { container.mainContext.insert(Drawing(uid:id,data:bytes)) }
            for r in rows.prefix(count) { container.mainContext.insert(NoteRevision(uid:r.uid,noteUID:note.uid,parentUID:r.parents.first,body:r.body,createdAt:r.at)) }
            try container.mainContext.save()
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            return (container,actions,note)
        }
        for competing in [false,true] { for reverse in [false,true] {
            let (container,actions,note) = try moved(1)
            let (peer,other,_) = try moved(2)
            defer { withExtendedLifetime((container,peer)) {} }
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            let expected = actions.leafPages(leaf).map(\.1)
            if competing {
                let pieces = other.fetch(WritingPiece.self)
                for piece in reverse ? pieces.reversed().map({ $0 }) : pieces { receivePiece(piece,into:actions) }
                for change in other.fetch(WritingChange.self) { receiveChange(change,into:actions) }
                let r = rows[1]
                container.mainContext.insert(NoteRevision(uid:r.uid,noteUID:note.uid,parentUID:r.parents.first,body:r.body,createdAt:r.at))
                try container.mainContext.save()
            }
            let ids = Set(actions.fetch(WritingPiece.self).map(\.uid))
            let archive = try StudyExport.data(container.mainContext)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with:archive) as? [String:Any])
            let exported = try XCTUnwrap(object["writing_pieces"] as? [[String:Any]])
            XCTAssertEqual(Set(exported.compactMap { $0["id"] as? String }),ids)
            XCTAssertEqual(exported.filter { $0["leaf_move_raw"] != nil }.count,competing ? 2 : 1)
            let fresh = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
            let report = try WebImport.run(archive,context:fresh.mainContext,library:library,mode:.verifiedFreshRestore)
            XCTAssertTrue(report.problems.isEmpty)
            let back = StudyActions(context:fresh.mainContext), restored = try XCTUnwrap(back.leaf(leaf.uid))
            XCTAssertEqual(Set(back.fetch(WritingPiece.self).map(\.uid)),ids)
            XCTAssertEqual(back.leafPages(restored).map(\.1),expected)
            XCTAssertEqual(back.leafPages(restored).first?.1.width,1300)
            XCTAssertEqual(back.leafPages(restored).first.map { WritingLeaves.bounds($0.1) },expected.first.map(WritingLeaves.bounds))
            let after = try XCTUnwrap(try StudyExport.build(fresh.mainContext)["writing_pieces"] as? [[String:Any]])
            XCTAssertEqual(try JSONSerialization.data(withJSONObject:after,options:.sortedKeys),try JSONSerialization.data(withJSONObject:exported,options:.sortedKeys))
            XCTAssertEqual(back.editedOnOlderDevice(note.uid),competing)
        } }
    }

    func testCompletionIdentityKeepsLexicalRevisionKeysAndUnknownSnapshotFields() throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let (container, actions, note) = try study(input([rev("r2",[],body(root),1),rev("r10",["r2"],body(root),2)],[root:page([10,200],width:1300)]))
        defer { withExtendedLifetime(container) {} }
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let marker = try XCTUnwrap(actions.fetch(WritingPiece.self).first { $0.leafMoveJSON != nil })
        let raw = try XCTUnwrap(marker.leafMoveJSON)
        let decoded = try XCTUnwrap(LeafMoveSnapshot.read(raw))
        XCTAssertEqual(decoded.json,raw,"JSONSerialization's numeric key ordering must not change JSONEncoder's content address")
        XCTAssertEqual(decoded.uid(note.uid),marker.uid)
        XCTAssertEqual(LeafMoveSnapshot.completionNote(marker),note.uid)
        XCTAssertNotNil(actions.leafMoveSnapshot(note.uid),"a completed first move stays resolvable with a cold cache")
        // Unknown fields are part of the immutable identity, including their lexical keys.
        let future = String(raw.dropLast()) + ",\"z\":{\"x10\":1,\"x2\":2}}"
        marker.leafMoveJSON = future; marker.uid = WritingRule.contentUID(["leaf-moved",note.uid,future])
        XCTAssertEqual(try XCTUnwrap(LeafMoveSnapshot.read(future)).json,future)
        XCTAssertEqual(LeafMoveSnapshot.completionNote(marker),note.uid)
        XCTAssertEqual(WritingArchive.pieceRow(marker,iso: { _ in NSNull() })["id"] as? String,marker.uid)
    }

    func testCompetingFirstMovesChooseTheEarliestCoverageInEveryReceiptOrder() throws {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002", c = "00000000-0000-0000-0000-000000000003"
        let rows = [rev("r1", [], body(a), 1), rev("r2", ["r1"], body(b), 2), rev("r3", ["r2"], body(c), 3)]
        let bytes = [a: page([10,200],width:1300), b: page([200,700],width:2600), c: page([10,700],width:3900)]
        for cutoff in [1,2] { for reverse in [false,true] {
            let (ac, aa, an) = try study(input(Array(rows.prefix(cutoff)),bytes))
            let (bc, ba, bn) = try study(input(rows,bytes))
            defer { withExtendedLifetime((ac,bc)) {} }
            for actions in [aa,ba] { for row in actions.fetch(NoteRevision.self) { row.leafVersion = 0 }; try actions.context.save() }
            XCTAssertTrue(try aa.moveNoteHandwriting(an)); XCTAssertTrue(try ba.moveNoteHandwriting(bn))
            let al = try XCTUnwrap(aa.leaf(WritingLeaves.noteUID(an.uid))), bl = try XCTUnwrap(ba.leaf(al.uid))
            let expected = try XCTUnwrap(aa.leafPages(al).first?.1)
            let ap = aa.writingPieces(place:al.uid), bp = ba.writingPieces(place:al.uid)
            let changes = ba.writingChanges(place:al.uid)
            // Deliver the losing changes before/after the winning marker, on both peers.
            for event in (reverse ? [2,1,0] : [0,1,2]) {
                if event == 0 { for p in bp { receivePiece(p,into:aa) } }
                if event == 1 { for p in ap { receivePiece(p,into:ba) } }
                if event == 2 { for change in changes { receiveChange(change,into:aa) } }
                try ac.mainContext.save(); try bc.mainContext.save()
                XCTAssertEqual(aa.leafPages(al).first?.1,expected,"a losing move never changes the completed winner")
                if event == 1 || ba.writingPieces(place:al.uid).contains(where: { $0.leafMoveJSON == ap.first(where: { $0.leafMoveJSON != nil })?.leafMoveJSON }) {
                    XCTAssertEqual(ba.leafPages(bl).first?.1,expected)
                }
            }
            for r in rows.dropFirst(cutoff) { let row = NoteRevision(uid:r.uid,noteUID:an.uid,parentUID:r.parents.first,body:r.body,createdAt:r.at); row.leafVersion = 0; ac.mainContext.insert(row) }
            try ac.mainContext.save()
            for actions in [aa,ba] {
                let leaf = try XCTUnwrap(actions.leaf(al.uid)), note = try XCTUnwrap(actions.note(an.uid))
                XCTAssertTrue(actions.editedOnOlderDevice(note.uid))
                XCTAssertEqual(actions.leafPages(leaf).first?.1,expected)
                XCTAssertEqual(WritingLeaves.bounds(actions.leafPages(leaf)[0].1),WritingLeaves.bounds(expected))
                XCTAssertEqual(actions.leafPages(leaf)[0].1.width,cutoff == 1 ? 1300 : 2600)
                XCTAssertEqual(History.leafPages(actions.historySnapshot(),place:leaf.uid,at:.distantFuture).first?.1,expected)
                let restored = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
                defer { withExtendedLifetime(restored) {} }
                _ = try WebImport.run(StudyExport.data(actions.context),context:restored.mainContext)
                let imported = StudyActions(context:restored.mainContext)
                XCTAssertEqual(imported.leafPages(try XCTUnwrap(imported.leaf(leaf.uid))).first?.1,expected,"all competing snapshots survive the archive")
            }
        } }
        // Equal-size, incomparable revision sets use only their canonical content address.
        for reverse in [false,true] {
            let (ac,aa,an) = try study(input([rows[0]],bytes))
            let (bc,ba,bn) = try study(input([rev("other",[],body(b),4)],bytes))
            defer { withExtendedLifetime((ac,bc)) {} }
            XCTAssertTrue(try aa.moveNoteHandwriting(an)); XCTAssertTrue(try ba.moveNoteHandwriting(bn))
            let al = try XCTUnwrap(aa.leaf(WritingLeaves.noteUID(an.uid))), bl = try XCTUnwrap(ba.leaf(al.uid))
            let ap = aa.writingPieces(place:al.uid), bp = ba.writingPieces(place:al.uid)
            func identity(_ rows: [WritingPiece]) throws -> String {
                let raw = try XCTUnwrap(rows.first { $0.leafMoveJSON != nil }?.leafMoveJSON)
                let object = try JSONSerialization.jsonObject(with:Data(raw.utf8))
                let canonical = String(decoding:try JSONSerialization.data(withJSONObject:object,options:.sortedKeys),as:UTF8.self)
                return WritingRule.contentUID(["leaf-moved",an.uid,canonical])
            }
            let expected = try XCTUnwrap(identity(ap) < identity(bp) ? aa.leafPages(al).first?.1 : ba.leafPages(bl).first?.1)
            for event in (reverse ? [1,0] : [0,1]) {
                if event == 0 { for p in bp { receivePiece(p,into:aa) }; try ac.mainContext.save() }
                else { for p in ap { receivePiece(p,into:ba) }; try bc.mainContext.save() }
            }
            XCTAssertEqual(aa.leafPages(al).map(\.1),[expected]); XCTAssertEqual(ba.leafPages(bl).map(\.1),[expected])
        }
    }

    func testCopyFirstAcquiresProvenAncestryWithoutReplayingItsLaterLegacyEdits() throws {
        let root = "00000000-0000-0000-0000-000000000001", later = "00000000-0000-0000-0000-000000000002"
        for eraseFirst in [false,true] {
            let (container, actions, copy) = try study(input([rev("copy-r1",[],body(root),1)],[root:page([10,200],width:1300),later:page([10,200,900],width:2600)],note:"copy"))
            defer { withExtendedLifetime(container) {} }
            XCTAssertTrue(try actions.moveNoteHandwriting(copy))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
            let initial = actions.leafElements(leaf)
            let history = LeafWritingHistory(); history.adoptBaseline(initial)
            let before = history.capture(WritingLeaves.drawing(initial),baseline:initial)
            let moved = DrawingData(width:1300,height:500,paper:"grid",strokes:[stroke(1100),stroke(200)])
            history.edited(before,to:moved)
            _ = try actions.writeLeaf(leaf,page:root,baseline:initial,drawing:moved,history:history)
            let saved = Set(actions.writingPieces(place:leaf.uid).map(\.uid))
            let old = NoteRevision(uid:"copy-old",noteUID:copy.uid,parentUID:"copy-r1",body:body(later)); old.leafVersion = 0
            container.mainContext.insert(old)
            let sourceRoot = "00000000-0000-0000-0000-000000000003"
            let sourceRows = [rev("source-r1",[],body(sourceRoot),1),rev("source-r2",["source-r1"],body(root),2)]
            let sourceBytes = [sourceRoot:page([10,700],width:3900),root:page([10,200],width:1300)]
            let (sc, sourceActions, source) = try study(input(sourceRows,sourceBytes,note:"source"))
            defer { withExtendedLifetime(sc) {} }
            XCTAssertTrue(try sourceActions.moveNoteHandwriting(source))
            let sourceLeaf = try XCTUnwrap(sourceActions.leaf(WritingLeaves.noteUID(source.uid)))
            let sourceS = try XCTUnwrap(sourceActions.leafElements(sourceLeaf).first { $0.value(DrawingData.Stroke.self) == stroke(10) })
            try sourceActions.removeElements([sourceS.id],place:sourceLeaf.uid)
            if eraseFirst { for c in sourceActions.writingChanges(place:sourceLeaf.uid) { receiveChange(c,into:actions) }; try container.mainContext.save() }
            // Only durable source pieces/snapshot arrive: its Drawing and revision can lag.
            for p in sourceActions.writingPieces(place:sourceLeaf.uid) { receivePiece(p,into:actions) }
            if !eraseFirst { try container.mainContext.save(); for c in sourceActions.writingChanges(place:sourceLeaf.uid) { receiveChange(c,into:actions) } }
            // The copy's original legacy assets can also be absent on this device.
            container.mainContext.delete(try XCTUnwrap(actions.revisions(of:copy.uid).first { $0.uid == "copy-r1" }))
            container.mainContext.delete(try XCTUnwrap(actions.fetch(Drawing.self).first { $0.uid == root }))
            try container.mainContext.save(); LeafMigrationCache.of(actions.context).replays.removeAll()
            XCTAssertTrue(try actions.moveNoteHandwriting(copy))
            let shown = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            XCTAssertEqual(shown.strokes,[stroke(200)],"late shared immutable Drawing evidence reaches the copied lasso descendant")
            XCTAssertEqual(shown.width,1300); XCTAssertEqual(WritingLeaves.bounds(shown),CGRect(x:198,y:38,width:54,height:24))
            XCTAssertEqual(Set(actions.writingPieces(place:leaf.uid).map(\.uid)),saved,"ancestry indexing never replays a later legacy edit")
            // A later-arriving earlier source snapshot changes its accepted coverage, but
            // cannot revoke a shared-Drawing relation already proved by retained metadata.
            let (ec, ea, en) = try study(input([sourceRows[0]],sourceBytes,note:"source"))
            defer { withExtendedLifetime(ec) {} }
            XCTAssertTrue(try ea.moveNoteHandwriting(en))
            for p in ea.writingPieces(place:sourceLeaf.uid) where p.leafMoveJSON != nil { receivePiece(p,into:actions) }
            try container.mainContext.save()
            XCTAssertEqual(actions.leafPages(leaf).first?.1,shown,"election never forgets retained copy proof")
            XCTAssertEqual(History.leafPages(actions.historySnapshot(),place:leaf.uid,at:.distantFuture).first?.1,shown)
            let restored = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
            defer { withExtendedLifetime(restored) {} }
            _ = try WebImport.run(StudyExport.data(actions.context),context:restored.mainContext)
            let imported = StudyActions(context:restored.mainContext)
            XCTAssertEqual(imported.leafPages(try XCTUnwrap(imported.leaf(leaf.uid))).first?.1,shown)
        }
    }

    func receivePiece(_ original: WritingPiece, into actions: StudyActions) {
        guard !actions.fetch(WritingPiece.self).contains(where: { $0.uid == original.uid && $0.leafMoveJSON == original.leafMoveJSON }) else { return }
        let piece = WritingPiece(uid:original.uid,placeKind:original.placeKind,placeUID:original.placeUID,anchor:Anchor(resource:original.resource,book:original.book,chapter:original.chapter,start:original.start,end:original.end,sourceHash:original.sourceHash,quote:original.quote,startOffset:original.startOffset,endOffset:original.endOffset,contextBefore:original.contextBefore,contextAfter:original.contextAfter),space:original.space,elements:original.elementList,noteUID:original.noteUID,replaces:original.replaces,sourceRecordUID:original.sourceRecordUID,createdAt:original.createdAt,device:original.device)
        piece.pageUID = original.pageUID; piece.pageGeometryJSON = original.pageGeometryJSON; piece.leafMoveJSON = original.leafMoveJSON
        actions.context.insert(piece)
    }
    func receiveChange(_ row: WritingChange, into actions: StudyActions) {
        guard !actions.fetch(WritingChange.self).contains(where: { $0.uid == row.uid }) else { return }
        actions.context.insert(WritingChange(uid:row.uid,placeUID:row.placeUID,action:row.action,elementIDs:row.elementIDs,undoes:row.undoesUID,byPiece:row.byPieceUID,sourceRecordUID:row.sourceRecordUID,createdAt:row.createdAt,device:row.device))
    }

    func testFirstMoveProofAndUndrawnSeedNeverCoverMissingReadableInk() throws {
        let root = "00000000-0000-0000-0000-000000000001", fresh = "00000000-0000-0000-0000-000000000002"
        let (container, actions, source) = try study(input([rev("source", [], body(root), 1)], [root: page([10,200],width:1300)]))
        defer { withExtendedLifetime(container) {} }
        XCTAssertTrue(try actions.moveNoteHandwriting(source))
        let sourceLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(source.uid)))
        let erased = try XCTUnwrap(actions.leafElements(sourceLeaf).first { $0.value(DrawingData.Stroke.self) == stroke(10) })
        try actions.removeElements([erased.id],place:sourceLeaf.uid)
        container.mainContext.insert(Drawing(uid:fresh,data:page([10,200],width:1300)))
        let copy = try actions.newNote(anchor,body:body(fresh))
        let work = WorkInProgress(uid:"work",deviceID:"old",device:"old",slot:0)
        work.noteUID = copy.uid; work.baseRevision = "source"; work.state = "done"
        container.mainContext.insert(work); try container.mainContext.save()
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
        let ink = try XCTUnwrap(actions.writingPieces(place:leaf.uid).first { !$0.elementList.isEmpty && $0.pageUID != nil })
        XCTAssertEqual(ink.elementList.count,1)
        container.mainContext.delete(ink); try container.mainContext.save()
        LeafMigrationCache.of(actions.context).replays.removeAll()
        let pending = actions.notePages(copy)
        let raw = try XCTUnwrap(pending.last { $0.0 == fresh }?.1)
        XCTAssertEqual(raw.strokes,[stroke(10),stroke(200)])
        XCTAssertEqual(raw.width,1300); XCTAssertEqual(WritingLeaves.bounds(raw),CGRect(x:8,y:38,width:244,height:24))
        // A completion marker means N3 owns the note; arrival must not replay missing pieces.
        let count = actions.writingPieces(place:leaf.uid).count
        XCTAssertTrue(try actions.moveNoteHandwriting(copy)); XCTAssertEqual(actions.writingPieces(place:leaf.uid).count,count)
        let later = NoteRevision(noteUID:copy.uid,parentUID:actions.current(copy)?.uid,body:"An older device dropped the link")
        later.leafVersion = 0; container.mainContext.insert(later); try container.mainContext.save()
        let dated = History.leafPages(actions.historySnapshot(),place:leaf.uid,at:.distantFuture)
        XCTAssertEqual(dated.map(\.0),[fresh],"a later legacy revision cannot change the retained first-move layout")
        XCTAssertEqual(dated.first?.1.width,1300)
    }

    func testThousandsOfLegacyDropsKeepPerElementHistoryAndEveryRevisionPicture() throws {
        let targets = [3472, 2029, 692] + Array(repeating: 46, count: 9) + [44]
        var oldTotal = 0, newTotal = 0
        for (number, target) in targets.enumerated() {
            let data = try batchFixture(number: number, target: target)
            let replay = LeafMigration.replay(data)
            XCTAssertTrue(replay.complete, replay.held ?? "held")
            XCTAssertEqual(replay.steps.reduce(0) { $0 + $1.removed.count }, target)
            let (container, actions, note) = try study(data)
            defer { withExtendedLifetime(container) {} }
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            let coverage = try XCTUnwrap(actions.writingPieces(place:leaf.uid).first { $0.sourceRecordUID == "leaf-moved/" + note.uid }?.leafMoveJSON)
            XCTAssertLessThan(coverage.utf8.count,64_000,"coverage must not repeat every stroke across every old revision in one CloudKit field")
            let changes = actions.writingChanges(place: leaf.uid)
            let removals = changes.filter { $0.action == "remove" }
            print("N3 synthetic \(number): \(target) dropped elements / \(removals.count) removal rows / \(changes.count) total changes")
            XCTAssertEqual(removals.count, target)
            XCTAssertTrue(removals.allSatisfy { $0.elementIDs.count == 1 })
            let removalByUID = Dictionary(grouping: removals, by: \.uid)
            for step in replay.steps {
                XCTAssertEqual(removals.filter { $0.sourceRecordUID == "leaf-revision/" + step.uid }.count, step.removed.count)
                for element in step.removed {
                    let id = WritingRule.contentUID(["leaf-drop", note.uid, step.uid, element])
                    XCTAssertEqual(removalByUID[id]?.count, 1); XCTAssertEqual(removalByUID[id]?.first?.elementIDs, [element])
                }
            }
            XCTAssertTrue(removals.allSatisfy { $0.sourceRecordUID != nil && $0.byPieceUID == nil })
            let ever = Set(replay.steps.flatMap { $0.added.map { $0.element.id } })
            XCTAssertTrue(removals.allSatisfy { Set($0.elementIDs).isSubset(of: ever) })
            let pieces = actions.writingPieces(place: leaf.uid).map(WritingRule.piece)
            var old: [WritingRule.Change] = [], actual: [WritingRule.Change] = []
            for step in replay.steps {
                for id in step.removed.sorted() {
                    old.append(.init(uid: step.uid + id, remove: true, elementIDs: [id], byPiece: nil, sourceRecordUID: "leaf-revision/" + step.uid))
                }
                let restored = old.filter { $0.remove && $0.sourceRecordUID.map { step.ancestors.contains(String($0.dropFirst("leaf-revision/".count))) } == true && !Set($0.elementIDs).isDisjoint(with: step.returned) }
                old += restored.map { .init(uid: step.uid + $0.uid, remove: false, elementIDs: [], undoes: $0.uid, byPiece: nil) }
                actual = changes.filter { $0.createdAt <= step.at }.map(WritingRule.change)
                let written = pieces.filter { $0.createdAt <= step.at }
                let expected = WritingRule.shown(pieces: written, changes: old)
                let shown = WritingRule.shown(pieces: written, changes: actual)
                XCTAssertEqual(shown, expected, "\(number) / \(step.uid)")
                let original = try XCTUnwrap(replay.pagesByRevision[step.uid]?.first?.drawing)
                let a = WritingLeaves.drawing(expected, original: original), b = WritingLeaves.drawing(shown, original: original)
                XCTAssertEqual(a, b); XCTAssertEqual(WritingLeaves.bounds(a), WritingLeaves.bounds(b))
                XCTAssertEqual(b.width, 1300); XCTAssertTrue(b.strokes.allSatisfy { $0.size * 650 / Double(b.width) == 4 })
            }
            XCTAssertTrue(try actions.moveNoteHandwriting(note)); XCTAssertEqual(actions.writingChanges(place: leaf.uid).count, changes.count)
            let reverse = LeafMigration.replay(.init(uid: data.uid, revisions: data.revisions.reversed(), bytes: data.bytes))
            XCTAssertEqual(replay, reverse)
            oldTotal += target; newTotal += removals.count
        }
        XCTAssertEqual(oldTotal, 6651); XCTAssertEqual(newTotal, 6651)
    }

    func testPartialReturnsRestoreOnlyTheirOwnElements() throws {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002"
        let c = "00000000-0000-0000-0000-000000000003", d = "00000000-0000-0000-0000-000000000004"
        let rows = [rev("r1", [], body(a), 1), rev("r2", ["r1"], body(b), 2),
                    rev("r3", ["r2"], body(c), 3), rev("r4", ["r3"], body(d), 4)]
        let bytes = [a: page([10, 200, 400], width: 1300), b: page([700], width: 1300),
                     c: page([10, 700], width: 1300), d: page([10, 200, 700], width: 1300)]
        for incremental in [false, true] {
            let (container, actions, note) = try study(input(Array(rows.prefix(incremental ? 2 : 4)), bytes))
            defer { withExtendedLifetime(container) {} }
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            if incremental {
                XCTAssertEqual(actions.writingChanges(place: leaf.uid).filter { $0.action == "remove" }.count, 3)
                for row in rows.dropFirst(2) {
                    container.mainContext.insert(NoteRevision(uid: row.uid, noteUID: note.uid, parentUID: row.parents.first, body: row.body, createdAt: row.at))
                    try container.mainContext.save(); XCTAssertTrue(try actions.moveNoteHandwriting(note))
                    let expected = [stroke(700)]
                    XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, expected)
                }
            }
            let data = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            XCTAssertEqual(data.strokes, incremental ? [stroke(700)] : [stroke(10), stroke(200), stroke(700)])
            XCTAssertEqual(data.width, 1300); XCTAssertEqual(WritingLeaves.bounds(data), CGRect(x: incremental ? 698 : 8, y: 38, width: incremental ? 54 : 744, height: 24))
            let full = LeafMigration.replay(input(rows, bytes))
            let saved = actions.writingChanges(place: leaf.uid)
            XCTAssertEqual(saved.filter { $0.action == "remove" }.count, full.steps.reduce(0) { $0 + $1.removed.count })
            let pieces = actions.writingPieces(place: leaf.uid).map(WritingRule.piece)
            for (at, expected) in [(2.5, [stroke(700)]), (3.5, [stroke(10),stroke(700)]), (4.5, [stroke(10),stroke(200),stroke(700)])] {
                let date = Date(timeIntervalSince1970: at)
                let shown = WritingRule.shown(pieces: pieces.filter { $0.createdAt <= date }, changes: saved.filter { $0.createdAt <= date }.map(WritingRule.change))
                XCTAssertEqual(shown.compactMap { $0.value(DrawingData.Stroke.self) }, incremental ? [stroke(700)] : expected)
            }
            let count = actions.writingChanges(place: leaf.uid).count
            XCTAssertTrue(try actions.moveNoteHandwriting(note)); XCTAssertEqual(actions.writingChanges(place: leaf.uid).count, count)
        }
    }

    func testPerElementChangesBeforeRevisionsKeepEveryTwoDeviceArrivalPrefixCorrect() throws {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002", c = "00000000-0000-0000-0000-000000000003"
        let rows = [rev("r1", [], body(a), 1), rev("r2", ["r1"], body(b), 2), rev("r3", ["r2"], body(c), 3)]
        let bytes = [a: page([10,200], width: 1300), b: page([700], width: 1300), c: page([10,700], width: 1300)]
        let (leftStore, left, leftNote) = try study(input(rows, bytes))
        defer { withExtendedLifetime(leftStore) {} }
        XCTAssertTrue(try left.moveNoteHandwriting(leftNote))
        let leaf = try XCTUnwrap(left.leaf(WritingLeaves.noteUID(leftNote.uid)))
        let incoming = left.writingChanges(place: leaf.uid).sorted { $0.uid < $1.uid }
        XCTAssertEqual(incoming.count, 3)
        let original = LeafMigration.elements(try DrawingFormat.decode(bytes[a]!), note: leftNote.uid, root: a)
        let sID = original[0].id, tID = original[1].id
        func permutations(_ remaining: [Int]) -> [[Int]] {
            remaining.isEmpty ? [[]] : remaining.flatMap { first in permutations(remaining.filter { $0 != first }).map { [first] + $0 } }
        }
        func receive(_ row: WritingChange, into actions: StudyActions) {
            guard !actions.writingChanges(place: row.placeUID).contains(where: { $0.uid == row.uid }) else { return }
            actions.context.insert(WritingChange(uid: row.uid, placeUID: row.placeUID, action: row.action, elementIDs: row.elementIDs,
                undoes: row.undoesUID, byPiece: row.byPieceUID, sourceRecordUID: row.sourceRecordUID, createdAt: row.createdAt, device: row.device))
        }
        // Three immutable changes plus r2/r3: all 120 orders, including restore before drop,
        // and both removals before their own revision. Check BOTH devices at every prefix.
        for order in permutations(Array(0...4)) {
            let (rightStore, right, rightNote) = try study(input([rows[0]], bytes))
            defer { withExtendedLifetime(rightStore) {} }
            // Both peers project the SAME completed snapshot; only its immutable artifacts lag.
            // Competing first moves are a separate election regression above.
            _ = try right.addLeaf(rightNote.anchor,noteUID:rightNote.uid)
            for piece in left.writingPieces(place:leaf.uid) where piece.sourceRecordUID == "leaf-revision/r1" || piece.leafMoveJSON != nil { receivePiece(piece,into:right) }
            try rightStore.mainContext.save()
            let other = try XCTUnwrap(right.leaf(leaf.uid))
            var received: Set<Int> = []
            for event in order {
                received.insert(event)
                if event >= 3 {
                    let revision = rows[event - 2]
                    rightStore.mainContext.insert(NoteRevision(uid: revision.uid, noteUID: rightNote.uid, parentUID: revision.parents.first, body: revision.body, createdAt: revision.at))
                    if event == 3 {
                        for original in left.writingPieces(place:leaf.uid) where original.sourceRecordUID == "leaf-revision/r2" {
                            let piece = WritingPiece(uid:original.uid,placeKind:"leaf",placeUID:leaf.uid,anchor:other.anchor,space:"drawing-1000",elements:original.elementList,noteUID:rightNote.uid,sourceRecordUID:original.sourceRecordUID,createdAt:original.createdAt,device:"")
                            piece.pageUID = original.pageUID; piece.pageGeometryJSON = original.pageGeometryJSON; rightStore.mainContext.insert(piece)
                        }
                    }
                } else { receive(incoming[event], into: right) }
                try rightStore.mainContext.save()
                XCTAssertTrue(try right.moveNoteHandwriting(rightNote))
                XCTAssertTrue(right.noteHandwritingMoved(rightNote),"the leaf remains moved while a missing legacy parent waits")
                let delivered = received.filter { $0 < 3 }.map { incoming[$0] }
                let r2 = received.contains(3)
                let dropped = Set(delivered.filter { $0.action == "remove" }.flatMap(\.elementIDs))
                let returned = delivered.contains { $0.action == "restore" }
                var expected: [DrawingData.Stroke] = []
                if !dropped.contains(sID) || returned { expected.append(stroke(10)) }
                if !dropped.contains(tID) { expected.append(stroke(200)) }
                if r2 { expected.append(stroke(700)) }
                let shown = try XCTUnwrap(right.leafPages(other).first?.1)
                XCTAssertEqual(shown.strokes, expected, "order \(order), prefix \(received)")
                XCTAssertEqual(shown.width, 1300)
                XCTAssertEqual(WritingLeaves.bounds(shown), WritingLeaves.bounds(DrawingData(width: 1300,height: 500,paper: "grid",strokes: expected)))
                XCTAssertTrue(shown.strokes.allSatisfy { $0.size * 650 / Double(shown.width) == 2 })
                for row in right.writingChanges(place: leaf.uid) { receive(row, into: left) }
                try leftStore.mainContext.save(); XCTAssertTrue(try left.moveNoteHandwriting(leftNote))
                let leftPage = try XCTUnwrap(left.leafPages(leaf).first?.1)
                XCTAssertEqual(leftPage.strokes, [stroke(10),stroke(700)], "back-sync at every prefix")
                XCTAssertEqual(leftPage.width, 1300); XCTAssertEqual(WritingLeaves.bounds(leftPage), CGRect(x: 8,y: 38,width: 744,height: 24))
                XCTAssertTrue(leftPage.strokes.allSatisfy { $0.size * 650 / Double(leftPage.width) == 2 })
            }
            XCTAssertEqual(right.leafPages(other).first?.1, left.leafPages(leaf).first?.1)
            let saved = Set(right.writingChanges(place: leaf.uid).map(\.uid))
            XCTAssertEqual(saved, Set(left.writingChanges(place: leaf.uid).map(\.uid)))
            XCTAssertTrue(try right.moveNoteHandwriting(rightNote)); XCTAssertEqual(saved, Set(right.writingChanges(place: leaf.uid).map(\.uid)))
        }
    }

    func testReal0111FreshDrawingCopyHoldsWithoutProofAndRetainsRecoveredWorkProvenance() throws {
        for eraseFirst in [false, true] { for evidence in ["none", "none-with-new-ink", "work", "shared"] {
            let root = "00000000-0000-0000-0000-000000000001", fresh = "00000000-0000-0000-0000-000000000002"
            let blank = "00000000-0000-0000-0000-000000000003"
            let shared = evidence == "shared", proven = evidence == "work" || evidence == "shared"
            let sourceBody = shared ? body(root,blank) : body(root)
            let bytes = [root: page([10,200], width: 1300), blank: page([], width: 1300)]
            let (container, actions, source) = try study(input([rev("source-r1", [], sourceBody, 1)], bytes))
            defer { withExtendedLifetime(container) {} }
            XCTAssertTrue(try actions.moveNoteHandwriting(source))
            let sourceLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(source.uid)))
            let erased = try XCTUnwrap(actions.leafElements(sourceLeaf).first { $0.value(DrawingData.Stroke.self) == stroke(10) })
            if eraseFirst { try actions.removeElements([erased.id], place: sourceLeaf.uid) }
            // Simulated sync: the source's pieces/erase arrived before its immutable revision.
            container.mainContext.delete(try XCTUnwrap(actions.revisions(of: source.uid).first))
            LeafMigrationCache.of(actions.context).replays[source.uid] = nil
            try container.mainContext.save()
            // Actual v0.111.0-b143 output: a fresh Drawing, words minus the open drawing,
            // appended fresh link, and a parentless new-note revision. No Drawing copy marker.
            let replaced = shared ? blank : root
            let canvasBytes = shared ? page([700], width: 1300) : evidence == "none-with-new-ink" ? page([10,200,700], width: 1300) : bytes[root]!
            let canvas = try DrawingFormat.decode(canvasBytes)
            container.mainContext.insert(Drawing(uid: fresh, data: try DrawingFormat.encode(canvas)))
            let words = DrawingFormat.removing(replaced, from: sourceBody)
            let copy = try actions.newNote(anchor, body: DrawingFormat.putting(fresh, replacing: nil, in: words))
            var work: WorkInProgress?
            if evidence == "work" {
                // workSaved renames noteUID; finishWork clears payload/inkReplacing but keeps
                // baseRevision. This optional foreign base is actual 0.111 provenance.
                let record = WorkInProgress(uid: "legacy-work", deviceID: "old", device: "old", slot: 0)
                record.noteUID = copy.uid; record.baseRevision = "source-r1"; record.state = "done"
                container.mainContext.insert(record); work = record; try container.mainContext.save()
            }
            if !eraseFirst {
                XCTAssertEqual(try actions.moveNoteHandwriting(copy), evidence != "work")
                try actions.removeElements([erased.id], place: sourceLeaf.uid)
                XCTAssertEqual(actions.noteHandwritingMoved(copy), evidence != "work", "missing explicit copy provenance waits before first completion")
            }
            XCTAssertEqual(try actions.moveNoteHandwriting(copy), (shared || !eraseFirst) && evidence != "work", "explicit shared Drawing metadata can prove a copy before its source revision arrives")
            XCTAssertEqual(LeafMigrationCache.of(actions.context).held[copy.uid] != nil, (!shared && eraseFirst) || evidence == "work")
            container.mainContext.insert(NoteRevision(uid: "source-r1", noteUID: source.uid, parentUID: nil,
                body: sourceBody, createdAt: Date(timeIntervalSince1970: 1)))
            try container.mainContext.save(); XCTAssertTrue(try actions.moveNoteHandwriting(source))
            if proven {
                XCTAssertTrue(try actions.moveNoteHandwriting(copy))
                let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
                let pages = actions.leafPages(leaf)
                XCTAssertEqual(pages.map { $0.1.strokes }, shared ? [[stroke(200)],[stroke(700)]] : [[stroke(200)]])
                XCTAssertTrue(pages.allSatisfy { $0.1.width == 1300 })
                XCTAssertEqual(WritingLeaves.bounds(pages[0].1), CGRect(x: 198,y: 38,width: 54,height: 24))
                if let work {
                    let proof = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first { $0.elementList.isEmpty && !$0.replaces.isEmpty })
                    XCTAssertEqual(proof.replaces.count, 2)
                    container.mainContext.delete(work); try container.mainContext.save()
                    let count = actions.writingPieces(place: leaf.uid).count
                    XCTAssertTrue(try actions.moveNoteHandwriting(copy))
                    XCTAssertEqual(actions.writingPieces(place: leaf.uid).count, count, "proof survives work pruning and replay stays idempotent")
                    XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [stroke(200)])
                    let exported = try StudyExport.data(container.mainContext)
                    let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                    defer { withExtendedLifetime(restored) {} }
                    _ = try WebImport.run(exported, context: restored.mainContext)
                    let imported = StudyActions(context: restored.mainContext)
                    XCTAssertTrue(imported.fetch(WorkInProgress.self).isEmpty)
                    XCTAssertTrue(try imported.moveNoteHandwriting(XCTUnwrap(imported.note(source.uid))))
                    XCTAssertTrue(try imported.moveNoteHandwriting(XCTUnwrap(imported.note(copy.uid))))
                    let restoredLeaf = try XCTUnwrap(imported.leaf(leaf.uid))
                    XCTAssertEqual(imported.writingPieces(place: leaf.uid).first { $0.uid == proof.uid }?.replaces, proof.replaces)
                    XCTAssertEqual(imported.leafPages(restoredLeaf).first?.1, actions.leafPages(leaf).first?.1)
                    let again = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(restored.mainContext)) as? [String: Any])
                    let original = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
                    XCTAssertEqual(try JSONSerialization.data(withJSONObject: XCTUnwrap(again["writing_pieces"]), options: .sortedKeys),
                                   try JSONSerialization.data(withJSONObject: XCTUnwrap(original["writing_pieces"]), options: .sortedKeys))
                }
            } else if !eraseFirst {
                XCTAssertEqual(try actions.moveNoteHandwriting(copy), evidence != "work")
                XCTAssertTrue(actions.noteHandwritingMoved(copy))
                XCTAssertEqual(actions.notePages(copy).first?.1, canvas, "a later erase cannot reclassify an already moved note")
            } else {
                XCTAssertFalse(try actions.moveNoteHandwriting(copy), "a fresh UUID cannot prove which note supplied its stale canvas")
                XCTAssertFalse(actions.noteHandwritingMoved(copy))
                XCTAssertNotNil(LeafMigrationCache.of(actions.context).held[copy.uid])
                XCTAssertEqual(actions.notePages(copy).first?.1, canvas, "held writing stays intact in the old drawing box")
                XCTAssertEqual(actions.noteDrawing(fresh, noteUID: copy.uid), canvas)
                XCTAssertEqual(WritingLeaves.bounds(canvas), CGRect(x: 8,y: 38,width: evidence == "none-with-new-ink" ? 744 : 244,height: 24))
            }
            XCTAssertEqual(actions.leafPages(sourceLeaf).first?.1.strokes, [stroke(200)])
        } }
    }

    func testPerElementReturnsKeepIndependentEraseAndItsUndo() throws {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002", c = "00000000-0000-0000-0000-000000000003"
        let rows = [rev("root", [], body(a), 1), rev("drop", ["root"], body(b), 2), rev("return", ["drop"], body(c), 3)]
        let bytes = [a: page([10,200], width: 1300), b: page([700], width: 1300), c: page([10,700], width: 1300)]
        let (container, actions, note) = try study(input(rows, bytes))
        defer { withExtendedLifetime(container) {} }
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let id = try XCTUnwrap(LeafMigration.elements(try DrawingFormat.decode(bytes[a]!), note: note.uid, root: a).first?.id)
        let erased = try XCTUnwrap(actions.removeElements([id], place: leaf.uid))
        container.mainContext.insert(NoteRevision(uid: "later", noteUID: note.uid, parentUID: "return", body: rows[2].body, createdAt: rows[2].at))
        try container.mainContext.save(); XCTAssertTrue(try actions.moveNoteHandwriting(note))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [stroke(700)])
        XCTAssertFalse(actions.writingChanges(place: leaf.uid).contains { $0.action == "restore" && $0.undoesUID == erased.uid })
        try actions.restoreElements(undoing: erased.uid, place: leaf.uid)
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [stroke(10),stroke(700)])
        let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.width, 1300); XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 8,y: 38,width: 744,height: 24))
        XCTAssertTrue(kept.strokes.allSatisfy { $0.size * 650 / Double(kept.width) == 2 })
    }

    func testPerElementDropsKeepWithheldCopyElementsRemovedAfterTheSourceEraseIsRestored() throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let (container, actions, source) = try study(input([rev("source", [], body(root), 1)], [root: page([10,200,400], width: 1300)]))
        defer { withExtendedLifetime(container) {} }
        XCTAssertTrue(try actions.moveNoteHandwriting(source))
        let original = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(source.uid)))
        let erase = try XCTUnwrap(actions.removeElements(actions.leafElements(original).map(\.id), place: original.uid))
        let copy = try actions.newNote(anchor, body: body(root))
        let first = try XCTUnwrap(actions.current(copy))
        _ = try actions.edit(copy, from: first, body: "Words")
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
        XCTAssertTrue(actions.writingPieces(place: leaf.uid).filter(WritingRule.drawable).flatMap(\.elementList).isEmpty, "the copy's first elements were withheld")
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        let drops = actions.writingChanges(place: leaf.uid).filter { $0.action == "remove" }
        XCTAssertEqual(drops.count, 3); XCTAssertTrue(drops.allSatisfy { $0.elementIDs.count == 1 })
        try actions.restoreElements(undoing: erase.uid, place: original.uid)
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        XCTAssertTrue(actions.leafElements(leaf).isEmpty, "a valid legacy drop must survive a later arrival of its withheld addition")
        let data = try XCTUnwrap(actions.leafPages(original).first?.1)
        XCTAssertEqual(data.width, 1300); XCTAssertEqual(WritingLeaves.bounds(data), CGRect(x: 8, y: 38, width: 444, height: 24))
        XCTAssertEqual(data.strokes[0].size * 650 / Double(data.width), 2)
    }

    func testConcurrentPerElementReturnsKeepTheirOriginalStepIdentityWithClockSkew() throws {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002"
        let c = "00000000-0000-0000-0000-000000000003", d = "00000000-0000-0000-0000-000000000004"
        let rows = [rev("root", [], body(a), 1), rev("drop", ["root"], body(b), 2),
                    rev("left", ["drop"], body(c), 100), rev("right", ["drop"], body(d), 4),
                    rev("merge", ["left","right"], body(a), 5)]
        let data = input(rows, [a: page([10,200], width: 1300), b: page([700], width: 1300),
                                c: page([10,700], width: 1300), d: page([200,700], width: 1300)])
        let (container, actions, note) = try study(data)
        defer { withExtendedLifetime(container) {} }
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let changes = actions.writingChanges(place: leaf.uid), restores = changes.filter { $0.action == "restore" }
        XCTAssertEqual(restores.count, 4)
        XCTAssertTrue(restores.allSatisfy { row in
            guard let source = row.sourceRecordUID, let removal = row.undoesUID else { return false }
            return row.uid == WritingRule.contentUID(["leaf-return", note.uid, String(source.dropFirst("leaf-revision/".count)), removal])
        })
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [stroke(10),stroke(200)])
        XCTAssertEqual(actions.leafPages(leaf).first?.1.width, 1300)
    }

    private func batchFixture(number: Int, target: Int) throws -> LeafMigration.Input {
        let count = number < 3 ? [1200, 800, 300][number] : 16
        func pen(_ index: Int, version: Int = 0) -> DrawingData.Stroke {
            let x = Double(40 + index % 40 * 28), y = DrawingFormat.round1(Double(40 + index / 40 * 28) + Double(version) / 10)
            return .init(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 12, y + 10, 0.5]])
        }
        let initial = (0..<count).map { pen($0) }, remaining = target - count
        let quotas = [count] + (0..<11).map { remaining / 11 + ($0 < remaining % 11 ? 1 : 0) }
        var current = initial, returned: [DrawingData.Stroke] = [], rows: [LeafMigration.Revision] = [], bytes: [String: Data] = [:]
        for step in 0...12 {
            if step > 0 {
                for i in 0..<quotas[step - 1] { let index = (step * 17 + i) % count; current[index] = pen(index, version: step) }
                if step == 4 { returned += initial.prefix(count / 2) }
                if step == 8 { returned += initial.suffix(count - count / 2) }
            }
            let id = String(format: "%08x-0000-0000-0000-%012d", number + 1, step + 1)
            bytes[id] = try DrawingFormat.encode(DrawingData(width: 1300, height: 2000, paper: "grid", strokes: current + returned))
            rows.append(rev("n\(number)-r\(step)", step == 0 ? [] : ["n\(number)-r\(step - 1)"], body(id), Double(step + 1)))
        }
        return input(rows, bytes, note: "n\(number)")
    }

    func testBackgroundReplaySkipsAReleasedContainerEvenWhenWindowModelSurvives() async throws {
        let previous = Store.n3Backup
        Store.n3Backup = true
        defer { Store.n3Backup = previous }
        let root = "00000000-0000-0000-0000-000000000001"
        var container: ModelContainer?
        let model: AppModel
        do {
            let fixture = try study(input([rev("r1", [], body(root), 1)], [root: page([10])]))
            container = fixture.0
            defer { withExtendedLifetime(fixture.0) {} }
            model = AppModel(library: try Library.inMemory(), context: fixture.0.mainContext,
                defaults: UserDefaults(suiteName: "wol-leaf-lifetime-" + UUID().uuidString)!, keepsArchive: false)
        }
        weak var released = container
        let entered = expectation(description: "replay started")
        let gate = LeafReplayTestGate()
        let task = try XCTUnwrap(model.moveLeavesInBackground(replaying: { input in
            entered.fulfill()
            await gate.wait()
            return LeafMigration.replay(input)
        }))
        await fulfillment(of: [entered], timeout: 5)
        container = nil
        XCTAssertNil(released, "A background replay must not own the study")
        await gate.release()
        await task.value
        await Task.yield()
        XCTAssertFalse(model.studyAccess.isAvailable)
    }

    func testReplayCacheDoesNotReuseEqualLengthInkOrPreviousContainerOwner() throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let first = input([rev("r1", [], body(root), 1)], [root: page([10])])
        let second = input(first.revisions, [root: page([20])])
        XCTAssertEqual(first.bytes[root]?.count, second.bytes[root]?.count)
        XCTAssertNotEqual(first.signature, second.signature)
        var previousCache: LeafMigrationCache?
        do {
            let (container, actions, note) = try study(first)
            defer { withExtendedLifetime(container) {} }
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            previousCache = LeafMigrationCache.of(container.mainContext)
        }
        let (container, actions, note) = try study(second)
        defer { withExtendedLifetime(container) {} }
        XCTAssertFalse(previousCache === LeafMigrationCache.of(container.mainContext))
        XCTAssertTrue(LeafMigrationCache.of(container.mainContext).replays.isEmpty)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        XCTAssertEqual(LeafMigrationCache.of(container.mainContext).replays[note.uid], LeafMigration.replay(second))
    }

    let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 2, sourceHash: "hash", quote: "Example words", startOffset: 0, endOffset: 13)
    func stroke(_ x: Double, y: Double = 40) -> DrawingData.Stroke {
        .init(tool: "pen", color: "ink", size: 4, points: [[x, y, 0.5], [x + 50, y + 20, 0.7]])
    }
    func page(_ xs: [Double], width: Int = 1000) -> Data {
        try! DrawingFormat.encode(DrawingData(width: width, height: 500, paper: "grid", strokes: xs.map { stroke($0) }))
    }
    func body(_ ids: String...) -> String { "Words\n\n" + ids.map { "![Handwritten note](drawing:\($0))" }.joined(separator: "\n\n") }
    func rev(_ uid: String, _ parents: [String], _ body: String, _ t: Double) -> LeafMigration.Revision {
        .init(uid: uid, parents: parents, body: body, at: Date(timeIntervalSince1970: t))
    }
    func input(_ rows: [LeafMigration.Revision], _ bytes: [String: Data], note: String = "n") -> LeafMigration.Input {
        .init(uid: note, revisions: rows, bytes: bytes)
    }
    func study(_ input: LeafMigration.Input) throws -> (ModelContainer, StudyActions, Note) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext), note = Note(uid: input.uid, anchor: anchor)
        container.mainContext.insert(note)
        for (id, bytes) in input.bytes { container.mainContext.insert(Drawing(uid: id, data: bytes)) }
        for r in input.revisions { container.mainContext.insert(NoteRevision(uid: r.uid, noteUID: note.uid, parentUID: r.parents.first,
            body: r.body, createdAt: r.at, merges: Array(r.parents.dropFirst()))) }
        try container.mainContext.save()
        return (container, actions, note)
    }

    func testParentsMustArriveBeforeRevisionMoves() {
        let result = LeafMigration.replay(input([rev("child", ["parent"], body("00000000-0000-0000-0000-000000000002"), 2)], ["00000000-0000-0000-0000-000000000002": page([10])]))
        XCTAssertFalse(result.complete); XCTAssertTrue(result.steps.isEmpty)
    }

    func testDroppedLineageWithConflictingLastSpacesIsHeld() {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002", c = "00000000-0000-0000-0000-000000000003"
        let rows = [rev("root", [], body(a), 1), rev("left", ["root"], body(b), 2),
                    rev("right", ["root"], body(c), 3), rev("drop", ["left", "right"], "Words", 4)]
        let result = LeafMigration.replay(input(rows, [a: page([10]), b: page([10], width: 1300), c: page([10])]))
        XCTAssertFalse(result.complete)
        XCTAssertTrue(result.held?.contains("drawing spaces") == true)
        XCTAssertNil(result.pagesByRevision["drop"], "no arbitrary branch becomes the deleted page's space")
    }

    func testLegacyPageDeleteKeepsNewN3InkAndOriginalPageWidth() throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let data = input([rev("r1", [], body(root), 1)], [root: page([10], width: 1300)])
        let (container, actions, note) = try study(data)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let baseline = actions.leafElements(leaf, page: root)
        var fresh = stroke(1200, y: 200); fresh.size = 8
        try actions.writeLeaf(leaf, page: root, baseline: baseline,
            drawing: DrawingData(width: 1300, height: 500, paper: "grid", strokes: [stroke(10), fresh]))
        container.mainContext.insert(NoteRevision(uid: "drop", noteUID: note.uid, parentUID: "r1", body: "Words", createdAt: Date(timeIntervalSince1970: 2)))
        try container.mainContext.save(); XCTAssertTrue(try actions.moveNoteHandwriting(note))
        XCTAssertEqual(actions.leafPages(leaf).map(\.0), [root])
        let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.width, 1300); XCTAssertEqual(kept.strokes, [stroke(10), fresh])
        XCTAssertEqual(kept.strokes.last?.size, 8)
        XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 8, y: 38, width: 1246, height: 186))
        XCTAssertEqual(actions.drawingBytes(try XCTUnwrap(actions.fetch(Drawing.self).first)), data.bytes[root])
        let remaining = actions.leafElements(leaf, page: root)
        try actions.removeElements(remaining.map(\.id), place: leaf.uid)
        XCTAssertTrue(actions.leafElements(leaf).isEmpty, "only an N3 erase changes the leaf")
        XCTAssertEqual(actions.leafPages(leaf).map(\.0),[root],"the frozen first-move layout stays present")
    }

    func testDroppedPageRetainsLatestAncestralDimensionsNotRootsWithClockSkew() throws {
        let root = "00000000-0000-0000-0000-000000000001", wide = "00000000-0000-0000-0000-000000000002"
        let wideBytes = try DrawingFormat.encode(DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke(10)]))
        let data = input([rev("r1", [], body(root), 9), rev("r2", ["r1"], body(wide), 1)], [root: page([10]), wide: wideBytes])
        let (container, actions, note) = try study(data)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        var fresh = stroke(200, y: 200); fresh.size = 8
        try actions.writeLeaf(leaf, page: root, baseline: actions.leafElements(leaf),
            drawing: DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke(10), fresh]))
        container.mainContext.insert(NoteRevision(uid: "drop", noteUID: note.uid, parentUID: "r2", body: "Words", createdAt: Date(timeIntervalSince1970: 2)))
        try container.mainContext.save(); XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.width, 1300); XCTAssertEqual(kept.height, 700); XCTAssertEqual(kept.paper, "grid")
        XCTAssertEqual(kept.strokes, [stroke(10), fresh]); XCTAssertEqual(kept.strokes.last?.size, 8)
        XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 8, y: 38, width: 246, height: 186))
        let stack = WritingLeaves.stack([(root, kept)], textWidth: 650, lineHeight: 20)
        XCTAssertEqual(stack[0].scale * fresh.size, 4, accuracy: 0.001)
        XCTAssertEqual(actions.leafPages(leaf).map(\.0), [root])
    }

    func testRemovedNoteLeafFlagsStayOutOfTodayAndReturnOnRestore() throws {
        let root = "00000000-0000-0000-0000-000000000001"
        let data = input([rev("r1", [], body(root), 1)], [root: page([10])])
        let (container, actions, note) = try study(data)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let ids = actions.leafElements(leaf, page: root).map(\.id)
        for purpose in [QuestionPurpose.question, .prayer, .action] {
            let flag = QuestionFlag(uid: purpose.rawValue, noteUID: note.uid, purpose: purpose)
            flag.drawingUID = root; flag.leafUID = leaf.uid; flag.pageUID = root
            flag.elementIDsJSON = WritingRule.json(ids); flag.label = purpose.rawValue
            container.mainContext.insert(flag)
        }
        try container.mainContext.save()
        XCTAssertEqual(actions.questions(of: note).count, 3)
        try actions.remove(leaf)
        XCTAssertTrue(actions.questions(of: note).isEmpty)
        XCTAssertTrue(actions.questions().isEmpty, "Today must not fall back to frozen drawing links")
        XCTAssertEqual(actions.body(note), data.revisions[0].body)
        try actions.remove(leaf, restore: true)
        let restored = actions.questions(of: note)
        XCTAssertEqual(Set(restored.map(\.id)), Set(["question", "prayer", "action"]))
        XCTAssertEqual(restored.first?.region, CGRect(x: 8, y: 38, width: 54, height: 24))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.first?.size, 4)
    }
    func testMultipleReplacementsFollowRootInEveryArrivalOrder() {
        let first = rev("r1", [], body("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"), 1), second = rev("r2", ["r1"], body("00000000-0000-0000-0000-000000000003", "00000000-0000-0000-0000-000000000004"), 2)
        let bytes = ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-000000000002": page([100], width: 1300), "00000000-0000-0000-0000-000000000003": page([10, 300]), "00000000-0000-0000-0000-000000000004": page([100, 500], width: 1300)]
        let one = LeafMigration.replay(input([first, second], bytes)), two = LeafMigration.replay(input([second, first], bytes))
        XCTAssertTrue(one.complete); XCTAssertEqual(one, two)
        XCTAssertEqual(one.roots["00000000-0000-0000-0000-000000000003"], "00000000-0000-0000-0000-000000000001"); XCTAssertEqual(one.roots["00000000-0000-0000-0000-000000000004"], "00000000-0000-0000-0000-000000000002")
        XCTAssertEqual(one.steps.last?.added.count, 2)
        XCTAssertEqual(one.pagesByRevision["r2"]?.last?.drawing.width, 1300)
    }
    func testPerLineageDeleteAndReappendDoNotMoveSurvivingPage() {
        let rows = [rev("r1", [], body("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"), 1), rev("r2", ["r1"], body("00000000-0000-0000-0000-000000000002"), 2), rev("r3", ["r2"], body("00000000-0000-0000-0000-000000000002", "00000000-0000-0000-0000-000000000003"), 3)]
        let result = LeafMigration.replay(input(rows, ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-000000000002": page([200]), "00000000-0000-0000-0000-000000000003": page([10, 400])]))
        XCTAssertTrue(result.complete); XCTAssertEqual(result.roots["00000000-0000-0000-0000-000000000003"], "00000000-0000-0000-0000-000000000001")
        XCTAssertEqual(result.steps[1].removed, Set(result.steps[0].added.filter { $0.pageUID == "00000000-0000-0000-0000-000000000001" }.map { $0.element.id }))
        XCTAssertEqual(result.steps[2].returned.count, 1)
    }
    func testMergeDiffUsesUnionOfAllParents() {
        let rows = [rev("r1", [], body("00000000-0000-0000-0000-000000000001"), 1), rev("left", ["r1"], body("00000000-0000-0000-0000-00000000000a"), 2),
                    rev("right", ["r1"], body("00000000-0000-0000-0000-00000000000b"), 3), rev("merge", ["left", "right"], body("00000000-0000-0000-0000-00000000000a"), 4)]
        let result = LeafMigration.replay(input(rows, ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-00000000000a": page([10, 100]), "00000000-0000-0000-0000-00000000000b": page([10, 300])]))
        XCTAssertTrue(result.complete); XCTAssertEqual(result.steps.last?.removed.count, 1)
        XCTAssertTrue(result.steps.last?.added.isEmpty == true)
        XCTAssertFalse(result.steps.last!.removed.contains(result.steps[0].added[0].element.id))
    }
    func testMergeReturnsOnlyElementsDroppedOnAnAncestorBranch() {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002"
        let rows = [rev("r1", [], body(a, b), 1), rev("left", ["r1"], body(b), 2),
                    rev("right", ["r1"], body(a, b), 3), rev("merge", ["left", "right"], body(a, b), 4)]
        let replay = LeafMigration.replay(input(rows, [a: page([10]), b: page([200])]))
        XCTAssertTrue(replay.complete)
        let dropped = Set(replay.steps[0].added.filter { $0.pageUID == a }.map { $0.element.id })
        XCTAssertEqual(replay.steps.last?.returned, dropped, "a branch's drop is restored, without treating the surviving page as returned")
        XCTAssertTrue(replay.steps.last?.added.isEmpty == true)
    }
    func testTiedDroppedLineagesHoldAndZeroSharedMakesNewRoot() {
        let rows = [rev("r1", [], body("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"), 1), rev("r2", ["r1"], "Words", 2), rev("r3", ["r2"], body("00000000-0000-0000-0000-000000000005"), 3)]
        let tied = LeafMigration.replay(input(rows, ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-000000000002": page([10]), "00000000-0000-0000-0000-000000000005": page([10, 200])]))
        XCTAssertFalse(tied.complete); XCTAssertTrue(tied.held?.contains("tie") == true)
        let fresh = LeafMigration.replay(input(rows, ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-000000000002": page([10]), "00000000-0000-0000-0000-000000000005": page([500])]))
        XCTAssertTrue(fresh.complete); XCTAssertEqual(fresh.roots["00000000-0000-0000-0000-000000000005"], "00000000-0000-0000-0000-000000000005")
    }
    func testCycleAndDisagreeingParentLineagesHoldInsteadOfGuessing() {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002", c = "00000000-0000-0000-0000-000000000003"
        let cyclic = LeafMigration.replay(input([rev("x", ["y"], body(a), 1), rev("y", ["x"], body(b), 2)], [a: page([10]), b: page([200])]))
        XCTAssertFalse(cyclic.complete); XCTAssertTrue(cyclic.steps.isEmpty)
        let merge = LeafMigration.replay(input([rev("left", [], body(a), 1), rev("right", [], body(b), 2), rev("merge", ["left", "right"], body(c), 3)], [a: page([10]), b: page([200]), c: page([500])]))
        XCTAssertFalse(merge.complete); XCTAssertTrue(merge.held?.contains("disagree") == true)
    }

    func testMissingDrawingHoldsWithoutRemoval() {
        let result = LeafMigration.replay(input([rev("r1", [], body("00000000-0000-0000-0000-000000000006"), 1)], [:]))
        XCTAssertFalse(result.complete); XCTAssertTrue(result.steps.isEmpty)
    }
    func testLastContentFollowsAncestryWithClockSkewAndHoldsDivergentBranches() {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002"
        let c = "00000000-0000-0000-0000-000000000003", d = "00000000-0000-0000-0000-000000000004"
        let skewed = LeafMigration.replay(input([rev("r1", [], body(a), 9), rev("r2", ["r1"], body(b), 1),
            rev("r3", ["r2"], "Words", 2), rev("r4", ["r3"], body(c), 3)], [a: page([10]), b: page([200]), c: page([200])]))
        XCTAssertTrue(skewed.complete); XCTAssertEqual(skewed.roots[c], a)
        let divergent = LeafMigration.replay(input([rev("r1", [], body(a), 1), rev("left", ["r1"], body(b), 2),
            rev("right", ["r1"], body(c), 3), rev("drop", ["left", "right"], "Words", 4), rev("append", ["drop"], body(d), 5)],
            [a: page([10]), b: page([10, 100]), c: page([10, 200]), d: page([100])]))
        XCTAssertFalse(divergent.complete); XCTAssertTrue(divergent.held?.contains("last content") == true)
    }
    func testMigrationIsAddOnlyIdempotentAndPreservesWidthsAndBounds() throws {
        let data = input([rev("r1", [], body("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"), 1)], ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-000000000002": page([1200], width: 1300)])
        let (container, actions, note) = try study(data)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let count = actions.fetch(WritingPiece.self).count
        XCTAssertTrue(try actions.moveNoteHandwriting(note)); XCTAssertEqual(actions.fetch(WritingPiece.self).count, count)
        XCTAssertEqual(actions.revisions(of: note.uid).first?.body, data.revisions[0].body)
        XCTAssertEqual(actions.drawing("00000000-0000-0000-0000-000000000002")?.width, 1300)
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.map(\.0), ["00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"])
        XCTAssertEqual(pages[1].1.strokes, [stroke(1200)])
        XCTAssertEqual(WritingLeaves.bounds(pages[1].1)?.maxX, 1252)
        XCTAssertEqual(pages[1].1.strokes[0].size, 4)
        XCTAssertEqual(actions.drawingBytes(try XCTUnwrap(actions.fetch(Drawing.self).first { $0.uid == "00000000-0000-0000-0000-000000000002" })), data.bytes["00000000-0000-0000-0000-000000000002"])
        _ = container
    }
    func testEraseSurvivesOldEditDeleteMergeAndReappend() throws {
        for variant in 0..<4 {
            let data = input([rev("r1", [], body("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"), 1)], ["00000000-0000-0000-0000-000000000001": page([10]), "00000000-0000-0000-0000-000000000002": page([200])])
            let (container, actions, note) = try study(data)
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            let erased = try XCTUnwrap(actions.leafElements(leaf, page: "00000000-0000-0000-0000-000000000001").first)
            try actions.removeElements([erased.id], place: leaf.uid)
            container.mainContext.insert(Drawing(uid: "00000000-0000-0000-0000-000000000003", data: page([10, 400])))
            if variant == 0 {
                container.mainContext.insert(NoteRevision(uid: "r2", noteUID: note.uid, parentUID: "r1", body: body("00000000-0000-0000-0000-000000000003", "00000000-0000-0000-0000-000000000002"), createdAt: .init(timeIntervalSince1970: 2)))
            } else if variant == 1 {
                container.mainContext.insert(NoteRevision(uid: "r2", noteUID: note.uid, parentUID: "r1", body: body("00000000-0000-0000-0000-000000000001"), createdAt: .init(timeIntervalSince1970: 2)))
            } else if variant == 2 {
                container.mainContext.insert(NoteRevision(uid: "r2", noteUID: note.uid, parentUID: "r1", body: body("00000000-0000-0000-0000-000000000003", "00000000-0000-0000-0000-000000000002"), createdAt: .init(timeIntervalSince1970: 2)))
                container.mainContext.insert(NoteRevision(uid: "r3", noteUID: note.uid, parentUID: "r1", body: body("00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000002"), createdAt: .init(timeIntervalSince1970: 3)))
                container.mainContext.insert(NoteRevision(uid: "r4", noteUID: note.uid, parentUID: "r2", body: body("00000000-0000-0000-0000-000000000003", "00000000-0000-0000-0000-000000000002"), createdAt: .init(timeIntervalSince1970: 4), merges: ["r3"]))
            } else {
                container.mainContext.insert(NoteRevision(uid: "r2", noteUID: note.uid, parentUID: "r1", body: body("00000000-0000-0000-0000-000000000002"), createdAt: .init(timeIntervalSince1970: 2)))
                container.mainContext.insert(NoteRevision(uid: "r3", noteUID: note.uid, parentUID: "r2", body: body("00000000-0000-0000-0000-000000000002", "00000000-0000-0000-0000-000000000003"), createdAt: .init(timeIntervalSince1970: 3)))
            }
            try container.mainContext.save(); XCTAssertTrue(try actions.moveNoteHandwriting(note))
            XCTAssertFalse(actions.leafElements(leaf).contains { $0.id == erased.id }, "variant \(variant) resurrected ink")
        }
    }
    func testCrossNoteEraseHidesCopiedLassoDescendantsIncludingWithheldMigrationInk() throws {
        for eraseFirst in [false, true] {
            let root = "00000000-0000-0000-0000-000000000001"
            let (container, actions, note) = try study(input([rev("r1", [], body(root), 1)], [root: page([10, 200], width: 1300)]))
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let originalLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            let original = try XCTUnwrap(actions.leafElements(originalLeaf).first { $0.value(DrawingData.Stroke.self) == stroke(10) })
            var removal: WritingChange?
            if eraseFirst { removal = try actions.removeElements([original.id], place: originalLeaf.uid) }
            let copy = try actions.newNote(anchor, body: body(root))
            XCTAssertTrue(try actions.moveNoteHandwriting(copy))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
            let baseline = LeafMigration.elements(try DrawingFormat.decode(page([10, 200], width: 1300)), note: copy.uid, root: root)
            let history = LeafWritingHistory(); history.adoptBaseline(baseline)
            let old = history.capture(WritingLeaves.drawing(baseline), baseline: baseline)
            let moved = DrawingData(width: 1300, height: 500, paper: "grid", strokes: [stroke(1100), stroke(200)])
            history.edited(old, to: moved)
            try actions.writeLeaf(leaf, page: root, baseline: baseline, drawing: moved, history: history)
            let descendant = try XCTUnwrap(actions.writingPieces(place: leaf.uid).flatMap(\.elementList).first { $0.value(DrawingData.Stroke.self) == stroke(1100) })
            XCTAssertTrue(actions.writingPieces(place: leaf.uid).contains { $0.replaces[descendant.id]?.contains(baseline[0].id) == true })
            // A second device can deliver an edit that names only the withheld migration ID.
            // It did not see this box's direct pointer to the source note's erase.
            let remote = WritingElement.make(stroke(1100), kind: "stroke", id: "remote-" + copy.uid)
            let replica = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                elements: [remote], noteUID: copy.uid, replaces: [remote.id: [baseline[0].id]], device: "other-device")
            replica.pageUID = root; container.mainContext.insert(replica); try container.mainContext.save()
            if !eraseFirst { removal = try actions.removeElements([original.id], place: originalLeaf.uid) }
            XCTAssertEqual(actions.leafElements(leaf).compactMap { $0.value(DrawingData.Stroke.self) }, [stroke(200)])
            let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            XCTAssertEqual(kept.width, 1300)
            XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 198, y: 38, width: 54, height: 24))
            XCTAssertEqual(kept.strokes[0].size * 650 / Double(kept.width), 2)
            LeafMigrationCache.of(actions.context).replays.removeAll()
            XCTAssertEqual(actions.leafElements(leaf).compactMap { $0.value(DrawingData.Stroke.self) }, [stroke(200)], "persisted copy ancestry works before replay warms")
            XCTAssertEqual(History.placeState(actions.historySnapshot(), place: leaf.uid, at: .distantFuture).compactMap { $0.value(DrawingData.Stroke.self) }, [stroke(200)])
            try actions.restoreElements(undoing: try XCTUnwrap(removal).uid, place: originalLeaf.uid)
            XCTAssertTrue(actions.leafElements(leaf).contains { $0.id == descendant.id }, "taking back the actual erase reveals the same moved identity")
            XCTAssertTrue(History.placeState(actions.historySnapshot(), place: leaf.uid, at: .distantFuture).contains { $0.id == descendant.id })
            _ = container
        }
    }

    func testMovedIndependentNoteKeepsNewInkOpenableAndExportedAfterForeignErase() throws {
        let a = "00000000-0000-0000-0000-000000000001", b = "00000000-0000-0000-0000-000000000002"
        let (container, actions, source) = try study(input([rev("a1", [], body(a), 1)], [a: page([10], width: 1300), b: page([10], width: 1300)]))
        defer { withExtendedLifetime(container) {} }
        let other = try actions.newNote(anchor, body: body(b))
        XCTAssertTrue(try actions.moveNoteHandwriting(source)); XCTAssertTrue(try actions.moveNoteHandwriting(other))
        let leafA = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(source.uid)))
        let leafB = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(other.uid)))
        let baseline = actions.leafElements(leafB, page: b)
        let drawing = DrawingData(width: 1300, height: 500, paper: "grid", strokes: [stroke(10),stroke(1100)])
        _ = try actions.writeLeaf(leafB, page: b, baseline: baseline, drawing: drawing)
        try actions.removeElements(actions.leafElements(leafA).map(\.id), place: leafA.uid)
        XCTAssertTrue(actions.noteHandwritingMoved(other))
        XCTAssertTrue(try actions.moveNoteHandwriting(other))
        XCTAssertEqual(actions.notePages(other).first?.1, drawing)
        XCTAssertEqual(WritingLeaves.bounds(drawing), CGRect(x: 8,y: 38,width: 1144,height: 24))
        XCTAssertTrue(try XCTUnwrap(actions.notePages(other).first?.1).strokes.allSatisfy { $0.size * 650 / 1300 == 2 })
        XCTAssertTrue(actions.leafElements(leafA).isEmpty)
        let defaults = UserDefaults(suiteName: "wol-n3-late-erase-" + UUID().uuidString)!
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.openNoteLeaf(other)
        XCTAssertEqual(model.drawing?.leafUID, leafB.uid); XCTAssertEqual(model.drawing?.initial, drawing)
        let exported = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let pieces = try XCTUnwrap(archive["writing_pieces"] as? [[String: Any]])
        XCTAssertTrue(pieces.contains { ($0["note_id"] as? String) == other.uid && ($0["elements"] as? [[String: Any]])?.contains { ($0["body"] as? [String: Any])?["points"] as? [[Double]] == stroke(1100).points } == true })
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(restored) {} }
        _ = try WebImport.run(exported, context: restored.mainContext)
        let reader = StudyActions(context: restored.mainContext), note = try XCTUnwrap(reader.note(other.uid))
        XCTAssertTrue(reader.noteHandwritingMoved(note), "completion survives a cold cache and archive restore")
        XCTAssertEqual(reader.notePages(note).first?.1, drawing)
    }

    func testIndependentIdenticalPagesKeepTheirVerseBoxAfterAnotherNotesErase() throws {
        for eraseFirst in [true, false] {
            let root = "00000000-0000-0000-0000-000000000001", other = "00000000-0000-0000-0000-000000000002"
            let box = DrawingData.Text(x: 100, y: 100, width: 500, size: 20, color: "ink", text: "Synthetic verse box")
            let drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke(200)], texts: [box])
            let bytes = try DrawingFormat.encode(drawing)
            let (container, actions, a) = try study(input([rev("a1", [], body(root), 1)], [root: bytes, other: bytes]))
            defer { withExtendedLifetime(container) {} }
            let b = try actions.newNote(anchor, body: body(other))
            XCTAssertTrue(try actions.moveNoteHandwriting(a))
            let leafA = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(a.uid)))
            let erased = try XCTUnwrap(actions.leafElements(leafA).first { $0.kind == "text" })
            var erase: WritingChange?
            if eraseFirst { erase = try actions.removeElements([erased.id], place: leafA.uid) }
            XCTAssertEqual(try actions.moveNoteHandwriting(b), !eraseFirst)
            if !eraseFirst { erase = try actions.removeElements([erased.id], place: leafA.uid) }
            XCTAssertEqual(actions.noteHandwritingMoved(b), !eraseFirst, "only a first move may be held")
            XCTAssertEqual(try actions.moveNoteHandwriting(b), !eraseFirst)
            XCTAssertEqual(actions.leafPages(leafA).first?.1.texts, [], "A's erase stays erased while independent B is held intact")
            XCTAssertEqual(actions.notePages(b).first?.1, drawing, "never use a content match to delete B's independent writing")
            try actions.restoreElements(undoing: try XCTUnwrap(erase).uid, place: leafA.uid)
            XCTAssertTrue(try actions.moveNoteHandwriting(b))
            let leafB = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(b.uid)))
            XCTAssertEqual(actions.leafPages(leafA).first?.1.texts, [box])
            let kept = try XCTUnwrap(actions.leafPages(leafB).first?.1)
            XCTAssertEqual(kept, drawing)
            XCTAssertEqual(DrawingSelection.bounds(kept.strokes), CGRect(x: 198, y: 38, width: 54, height: 24))
            XCTAssertEqual(kept.strokes[0].size * 650 / Double(kept.width), 2)
            XCTAssertTrue(actions.writingChanges(place: leafB.uid).isEmpty)
            XCTAssertTrue(actions.noteHandwritingMoved(a)); XCTAssertTrue(actions.noteHandwritingMoved(b))
        }
    }

    func testSaveAsNewNoteExcludesGlobalEraseInBothArrivalOrders() throws {
        for eraseFirst in [true, false] {
            let data = input([rev("r1", [], body("00000000-0000-0000-0000-000000000001"), 1)], ["00000000-0000-0000-0000-000000000001": page([10, 200])])
            let (container, actions, note) = try study(data)
            try actions.moveNoteHandwriting(note)
            let oldLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            let erased = try XCTUnwrap(actions.leafElements(oldLeaf).first)
            if eraseFirst { try actions.removeElements([erased.id], place: oldLeaf.uid) }
            let newNote = Note(uid: "00000000-0000-0000-0000-000000000009", anchor: anchor); container.mainContext.insert(newNote)
            container.mainContext.insert(NoteRevision(uid: "new-r1", noteUID: newNote.uid, parentUID: nil, body: body("00000000-0000-0000-0000-000000000001")))
            try container.mainContext.save(); try actions.moveNoteHandwriting(newNote)
            if !eraseFirst { try actions.removeElements([erased.id], place: oldLeaf.uid) }
            let newLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(newNote.uid)))
            XCTAssertFalse(actions.leafElements(newLeaf).contains { $0.body == erased.body })
            XCTAssertTrue(actions.noteHandwritingMoved(newNote))
            _ = container
        }
    }
    func testTrashVisibilityIsDerivedAndLeafRemovalKeepsPieces() throws {
        let (container, actions, note) = try study(input([rev("r1", [], body("00000000-0000-0000-0000-000000000001"), 1)], ["00000000-0000-0000-0000-000000000001": page([10])]))
        try actions.moveNoteHandwriting(note)
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid))), count = actions.fetch(WritingPiece.self).count
        note.deletedAt = .now; XCTAssertTrue(actions.leaves(book: "Example", chapter: 1).isEmpty)
        note.deletedAt = nil; XCTAssertEqual(actions.leaves(book: "Example", chapter: 1).map(\.uid), [leaf.uid])
        try actions.remove(leaf); XCTAssertEqual(actions.fetch(WritingPiece.self).count, count)
        try actions.remove(leaf, restore: true); XCTAssertEqual(actions.leafElements(leaf).count, 1)
        _ = container
    }

    func testOldBuildFlagRegionChangesResolveAgainWithoutRewritingDrawingOrRegion() throws {
        let drawing = "00000000-0000-0000-0000-000000000001"
        let original = page([10, 200])
        let (container, actions, note) = try study(input([rev("r1", [], body(drawing), 1)], [drawing: original]))
        let flag = try actions.flagQuestion(on: note, drawing: drawing, region: CGRect(x: 0, y: 30, width: 80, height: 40))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let firstIDs = flag.elementIDsJSON
        flag.region = CGRect(x: 190, y: 30, width: 80, height: 40); try container.mainContext.save()
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        XCTAssertEqual(flag.elementIDsJSON, firstIDs, "a post-move pass does not reconcile old-device regions")
        XCTAssertEqual(actions.leafFlagRegion(flag)?.minX, 8)
        XCTAssertEqual(actions.leafFlagRegion(flag)?.maxY, 62)
        XCTAssertEqual(flag.region, CGRect(x: 190, y: 30, width: 80, height: 40))
        XCTAssertEqual(actions.drawingBytes(try XCTUnwrap(actions.fetch(Drawing.self).first)), original)
    }
}

final class LeafGeometryTests: XCTestCase {
    func testWiderPageAndPageOneGrowthDoNotOverlapPageTwoOrMoveItsInk() {
        let s = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[100, 100, 0.5], [1250, 120, 0.5]])
        var first = DrawingData(width: 1300, height: 300, paper: "grid", strokes: [s])
        let second = DrawingData(height: 400, paper: "plain", strokes: [s])
        let before = WritingLeaves.stack([("00000000-0000-0000-0000-000000000001", first), ("00000000-0000-0000-0000-000000000002", second)], textWidth: 650, lineHeight: 20)
        XCTAssertEqual(before[0].width, 1300); XCTAssertEqual(before[0].scale, 0.5, accuracy: 0.0001)
        first.strokes.append(.init(tool: "pen", color: "ink", size: 8, points: [[20, 900, 0.4], [300, 920, 0.8]]))
        let after = WritingLeaves.stack([("00000000-0000-0000-0000-000000000001", first), ("00000000-0000-0000-0000-000000000002", second)], textWidth: 650, lineHeight: 20)
        XCTAssertGreaterThan(after[1].originY, before[1].originY)
        XCTAssertEqual(after[1].originY, after[0].height * after[0].scale + 20, accuracy: 0.0001)
        XCTAssertEqual(after[1].drawing.strokes, [s]); XCTAssertEqual(after[1].drawing.strokes[0].size, 4)
    }
    /// Lane bible-space: a room is the space he chose. Writing never grows it, except that a stroke
    /// made below its foot stays in sight (down to its lowest point, no extra line); a room nobody
    /// sized shows its ink and a line as before, and never opens to a stored height.
    func testARoomIsTheSpaceHeChoseAndWritingNeverGrowsIt() {
        XCTAssertEqual(PageWritings.roomShownHeight(keep: true, height: 9, lowest: 3, lineEms: 2), 9, "ink inside: exactly the space chosen")
        XCTAssertEqual(PageWritings.roomShownHeight(keep: true, height: 9, lowest: nil, lineEms: 2), 9, "empty: the space chosen")
        XCTAssertEqual(PageWritings.roomShownHeight(keep: true, height: 9, lowest: 10.5, lineEms: 2), 10.5, "a stroke below the foot: shown, no extra line")
        XCTAssertEqual(PageWritings.roomShownHeight(keep: false, height: 100, lowest: 3, lineEms: 2), 5, "unsized: its ink and a line, as before")
        XCTAssertEqual(PageWritings.roomShownHeight(keep: false, height: 100, lowest: nil, lineEms: 2), 0, "unsized and empty: nothing, whatever height is stored")
    }
}

/// N3's replay suspension point owns no model or container. Release also works before wait.
private actor LeafReplayTestGate {
    private var opened = false
    private var waiting: CheckedContinuation<Void, Never>?
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func release() {
        opened = true
        waiting?.resume()
        waiting = nil
    }
}
