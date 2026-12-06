import SwiftData
import PencilKit
import XCTest

/// Baseline tests use existing entry points so they compile before N4, then fail behaviorally.
@MainActor final class SermonScrollTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
            defaults: UserDefaults(suiteName: "wol-n4-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }
    func anchor(_ verse: Int = 1) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }
    /// Recovery is a wire format: these fields must survive decoding on a retry, not be
    /// reconstructed from the projected verse when the main passage has changed.
    func captured<T: Codable>(_ value: T, leaf: WritingLeaf, geometry: WritingLeaves.Geometry) throws -> T {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as? [String:Any])
        json["leafUID"] = leaf.uid
        json["geometry"] = try JSONSerialization.jsonObject(with:JSONEncoder().encode(geometry))
        return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:json))
    }

    func testTouchupAfterMainPassageKeepsDisplayedLeafPageAndWideStrokeBoundsThroughRecovery() throws {
        for migrated in [false,true] {
            let sermon = try actions.startSermon(), width = migrated ? 1300 : 1000
            let original = DrawingData(width:width,height:700,paper:"grid",strokes:[
                .init(tool:"pen",color:"blue",size:4,points:[[100,40,0.5],[200,60,0.7]])])
            let leaf: WritingLeaf, page: String
            if migrated {
                let drawing = try actions.saveDrawing(original)
                let note = try actions.addPage(to:sermon,body:DrawingFormat.reference(drawing.uid))
                XCTAssertTrue(try actions.moveNoteHandwriting(note))
                leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
                page = try XCTUnwrap(actions.handwritingPages(note).first?.0)
            } else {
                leaf = try actions.sermonLeaf(sermon); page = "start"
                _ = try actions.writeLeaf(leaf,page:page,baseline:[],drawing:original)
            }
            let stored = actions.writingPieces(place:leaf.uid).map { ($0.uid,$0.elements) }
            try actions.setMainPassage(sermon,.init(book:"Example",chapter:1,verse:2))
            let anchor = actions.sermonLeafAnchor(leaf)
            let stroke = DrawingData.Stroke(tool:"pen",color:"red",size:8,points:[[Double(width-160),150,0.5],[Double(width-50),170,0.7]])
            let target = try captured(SermonScrollStroke(session:sermon.uid,page:page,anchor:anchor,words:false,stroke:stroke),leaf:leaf,geometry:.init(original))
            let folder = FileManager.default.temporaryDirectory.appending(path:"n4-destination-"+UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:folder) }
            let input = SermonScrollInput(); input.model = model; input.session = sermon.uid; input.recover(in:folder)
            input.pending = [target]
            model.historyMode = .asOf(.now)
            XCTAssertFalse(input.flush()); XCTAssertEqual(input.pending.count,1)
            model.historyMode = .now
            try actions.setMainPassage(sermon,.init(book:"Example",chapter:1,verse:3))
            let recovered = SermonScrollInput(); recovered.model = model; recovered.session = sermon.uid; recovered.recover(in:folder)
            XCTAssertEqual(recovered.pending.count,1)
            XCTAssertTrue(recovered.flush(),recovered.problem ?? "save refused")
            let saved = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == page }?.1)
            XCTAssertEqual(saved.width,width); XCTAssertEqual(saved.paper,"grid")
            XCTAssertEqual(saved.strokes,[original.strokes[0],stroke])
            XCTAssertEqual(WritingLeaves.bounds(saved),WritingLeaves.bounds(.init(width:width,height:700,paper:"grid",strokes:original.strokes+[stroke])))
            XCTAssertNil(actions.leaf(SermonScroll.leafUID(sermon.uid,anchor:anchor)))
            let count = actions.writingPieces(place:leaf.uid).count
            recovered.pending = [target] // commit succeeded before a crash cleared the checkpoint
            XCTAssertTrue(recovered.flush()); XCTAssertEqual(actions.writingPieces(place:leaf.uid).count,count)
            recovered.session = sermon.uid; recovered.undo()
            XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == page }?.1.strokes,original.strokes)
            for (uid,bytes) in stored { XCTAssertEqual(actions.writingPieces(place:leaf.uid).first { $0.uid == uid }?.elements,bytes) }
        }
    }

    func testTypingAfterMainPassageKeepsMigratedPageGeometryThroughRecoveryAndRetry() throws {
        let sermon = try actions.startSermon()
        let original = DrawingData(width:1300,height:700,paper:"grid",strokes:[.init(tool:"pen",color:"blue",size:4,points:[[1200,40,0.5],[1250,60,0.7]])])
        let drawing = try actions.saveDrawing(original)
        let note = try actions.addPage(to:sermon,body:DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid))), page = try XCTUnwrap(actions.handwritingPages(note).first?.0)
        let originalElements = actions.leafElements(leaf,page:page)
        try actions.setMainPassage(sermon,.init(book:"Example",chapter:1,verse:2))
        let anchor = actions.sermonLeafAnchor(leaf)
        let text = try captured(SermonScrollText(session:sermon.uid,page:page,anchor:anchor,x:1080,y:260,text:"Kept words"),leaf:leaf,geometry:.init(original))
        let folder = FileManager.default.temporaryDirectory.appending(path:"n4-text-destination-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid; input.recover(in:folder)
        input.pendingText = text
        model.historyMode = .asOf(.now); XCTAssertFalse(input.saveText()); XCTAssertNotNil(input.pendingText)
        model.historyMode = .now
        let recovered = SermonScrollInput(); recovered.model = model; recovered.session = sermon.uid; recovered.recover(in:folder)
        XCTAssertTrue(recovered.saveText(),recovered.problem ?? "save refused")
        let saved = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == page }?.1), typed = try XCTUnwrap(saved.texts.first)
        XCTAssertEqual(typed.x,1080); XCTAssertEqual(typed.y,260); XCTAssertEqual(typed.width,220)
        XCTAssertEqual(typed.text,"Kept words"); XCTAssertEqual(saved.paper,"grid")
        let expected = WritingLeaves.drawing(originalElements + [WritingElement.make(typed,kind:"text")],original:original)
        XCTAssertEqual(saved.width,expected.width); XCTAssertGreaterThanOrEqual(saved.width,1300)
        XCTAssertEqual(WritingLeaves.bounds(saved),WritingLeaves.bounds(expected))
        XCTAssertTrue(originalElements.allSatisfy { actions.leafElements(leaf,page:page).contains($0) })
        XCTAssertNil(actions.leaf(SermonScroll.leafUID(sermon.uid,anchor:anchor)))
        recovered.session = sermon.uid; recovered.undo()
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == page }?.1.strokes,original.strokes)
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == page }?.1.texts,[])
    }

    func testCapturedLeafWaitsForMissingRemovedOrForeignOwnerWithoutChangingStudy() throws {
        let sermon = try actions.startSermon(), a = try anchor()
        let original = DrawingData(width:1300,height:700,paper:"grid",strokes:[])
        let foreign = try actions.sermonLeaf(actions.startSermon())
        let removed = try actions.sermonLeaf(sermon)
        try actions.remove(removed)
        let missing = WritingLeaf(uid:"not-arrived",anchor:a)
        for leaf in [missing,foreign,removed] {
            for typed in [false,true] {
                let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
                if typed {
                    input.pendingText = try captured(SermonScrollText(session:sermon.uid,page:"kept",anchor:a,x:100,y:100,text:"Wait"),leaf:leaf,geometry:.init(original))
                } else {
                    input.pending = [try captured(SermonScrollStroke(session:sermon.uid,page:"kept",anchor:a,words:false,
                        stroke:.init(tool:"pen",color:"red",size:8,points:[[100,100,0.5],[200,120,0.7]])),leaf:leaf,geometry:.init(original))]
                }
                let before = actions.fetch(WritingPiece.self).map(\.uid).sorted()
                XCTAssertFalse(input.flush()); XCTAssertNotNil(input.problem)
                XCTAssertEqual(actions.fetch(WritingPiece.self).map(\.uid).sorted(),before)
                XCTAssertTrue(typed ? input.pendingText != nil : input.pending.count == 1)
                XCTAssertNil(actions.leaf(SermonScroll.leafUID(sermon.uid,anchor:a)))
            }
        }
    }

    func testCapturedTouchupDoesNotShrinkAnotherBoxsLargerPage() throws {
        let sermon = try actions.startSermon(), leaf = try actions.sermonLeaf(sermon), page = "start"
        let original = DrawingData(width:1300,height:700,paper:"grid",strokes:[.init(tool:"pen",color:"blue",size:4,points:[[1200,40,0.5],[1250,60,0.7]])])
        _ = try actions.writeLeaf(leaf,page:page,baseline:[],drawing:original)
        try actions.setMainPassage(sermon,.init(book:"Example",chapter:1,verse:2))
        let stroke = DrawingData.Stroke(tool:"pen",color:"red",size:8,points:[[1100,150,0.5],[1250,170,0.7]])
        let target = try captured(SermonScrollStroke(session:sermon.uid,page:page,anchor:actions.sermonLeafAnchor(leaf),words:false,stroke:stroke),leaf:leaf,geometry:.init(original))
        var grown = original; grown.width = 2600; grown.height = 900; grown.paper = "lined"
        let later = DrawingData.Stroke(tool:"pen",color:"ink",size:4,points:[[2300,800,0.5],[2500,850,0.7]])
        grown.strokes.append(later)
        _ = try actions.writeLeaf(leaf,page:page,baseline:actions.leafElements(leaf,page:page),drawing:grown)
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid; input.pending = [target]
        XCTAssertTrue(input.flush(),input.problem ?? "save refused")
        let saved = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == page }?.1)
        XCTAssertEqual(saved.width,2600); XCTAssertEqual(saved.height,900); XCTAssertEqual(saved.paper,"lined")
        XCTAssertEqual(saved.strokes,grown.strokes+[stroke])
        XCTAssertEqual(WritingLeaves.bounds(saved),WritingLeaves.bounds(.init(width:2600,height:900,paper:"lined",strokes:grown.strokes+[stroke])))
    }

    func testRawPencilRecoveryKeepsCapturedWidePageThroughConversion() async throws {
        let sermon = try actions.startSermon()
        let original = DrawingData(width:1300,height:700,paper:"grid",strokes:[.init(tool:"pen",color:"blue",size:4,points:[[100,40,0.5],[200,60,0.7]])])
        let drawing = try actions.saveDrawing(original), note = try actions.addPage(to:sermon,body:DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid))), page = try XCTUnwrap(actions.handwritingPages(note).first?.0)
        try actions.setMainPassage(sermon,.init(book:"Example",chapter:1,verse:2))
        let stroke = DrawingData.Stroke(tool:"pen",color:"red",size:8,points:[[1100,150,0.5],[1250,170,0.7]])
        let target = try captured(SermonScrollStroke(session:sermon.uid,page:page,anchor:actions.sermonLeafAnchor(leaf),words:false,stroke:stroke),leaf:leaf,geometry:.init(original))
        // This fixture helper uses a fixed 1000-unit reference, so 500 makes the
        // same half-scale Pencil points as a 650-point view of this 1300-wide page.
        let native = PencilConversion.pencilKit(.init(width:1300,height:700,paper:"grid",strokes:[stroke]),width:500)
        let prepared = try StrokeOps.prepare(.addPencil(native,origin:.zero,em:18),on:Data())
        var expected = try XCTUnwrap(prepared.added.first)
        expected.points = expected.points.map { [$0[0]*2,$0[1]*2,$0[2]] }; expected.size *= 2
        expected = try XCTUnwrap(DrawingFormat.checked(.init(width:1300,height:700,paper:"grid",strokes:[expected])).strokes.first)
        let folder = FileManager.default.temporaryDirectory.appending(path:"n4-pencil-destination-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let input = SermonScrollInput(); input.model = model; input.recover(in:folder)
        input.pencils = [.init(target:target,bytes:native.dataRepresentation(),originX:0,originY:0,scale:2)]
        let recovered = SermonScrollInput(); recovered.model = model; recovered.session = sermon.uid; recovered.recover(in:folder)
        recovered.convertPencils()
        let deadline = Date.now.addingTimeInterval(5)
        while recovered.preparing > 0 && Date.now < deadline { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(recovered.preparing,0); XCTAssertTrue(recovered.flush(),recovered.problem ?? "save refused")
        let saved = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == page }?.1)
        XCTAssertEqual(saved.width,1300); XCTAssertEqual(saved.strokes,original.strokes+[expected])
        XCTAssertEqual(WritingLeaves.bounds(saved),WritingLeaves.bounds(.init(width:1300,height:700,paper:"grid",strokes:original.strokes+[expected])))
    }

    func testWritingArchiveKeepsSubmillisecondPageAndChangeOrder() throws {
        let leaf = try actions.addLeaf(anchor())
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000.1234567)
        let tick = t.timeIntervalSinceReferenceDate.ulp
        let stroke = DrawingData.Stroke(tool: "pen", color: "blue", size: 4.123,
            points: [[1200.123, 40.456, 0.543], [1250.456, 70.123, 0.789]])
        var originals: [WritingPiece] = []
        for (uid, page, parent, step) in [("z-source", "source", Optional<String>.none, 0),
                                         ("a-later", "later", nil, 4), ("m-tail", "tail", "source", 8)] {
            let e = WritingElement.make(stroke, kind: "stroke", id: uid + "/stroke")
            let p = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                elements: [e], createdAt: t.addingTimeInterval(Double(step) * tick), device: "fixture")
            p.pageUID = page; p.pageGeometryJSON = WritingLeaves.Geometry(.init(width: 1300, height: 700, paper: "grid", strokes: []), continuationOf: parent).json
            actions.context.insert(p); originals.append(p)
        }
        let removal = WritingChange(uid: "z-remove", placeUID: leaf.uid, action: "history-remove", elementIDs: ["z-source/stroke"],
            createdAt: t.addingTimeInterval(12 * tick), device: "fixture")
        let restore = WritingChange(uid: "a-restore", placeUID: leaf.uid, action: "restore", undoes: removal.uid,
            createdAt: t.addingTimeInterval(16 * tick), device: "fixture")
        actions.context.insert(removal); actions.context.insert(restore); try actions.context.save()
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.map(\.0), ["source", "tail", "later"])
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(actions.context)) as? [String: Any])
        archive["writing_pieces"] = (archive["writing_pieces"] as? [[String: Any]])?.reversed().map { $0 }
        archive["writing_changes"] = (archive["writing_changes"] as? [[String: Any]])?.reversed().map { $0 }
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: restored.mainContext, library: library)
        let there = StudyActions(context: restored.mainContext), copy = try XCTUnwrap(there.leaf(leaf.uid))
        XCTAssertEqual(there.leafPages(copy).map(\.0), pages.map(\.0))
        XCTAssertEqual(there.leafPageGeometries(copy), actions.leafPageGeometries(leaf))
        for p in originals {
            let saved = try XCTUnwrap(there.writingPieces(place: leaf.uid).first { $0.uid == p.uid })
            XCTAssertEqual(saved.createdAt, p.createdAt); XCTAssertEqual(saved.elementList, p.elementList)
        }
        for c in [removal, restore] {
            XCTAssertEqual(there.writingChanges(place: leaf.uid).first { $0.uid == c.uid }?.createdAt, c.createdAt)
        }
        for (_, drawing) in there.leafPages(copy) {
            XCTAssertEqual(drawing.width, 1300); XCTAssertEqual(drawing.strokes, [stroke])
            XCTAssertEqual(WritingLeaves.bounds(drawing), WritingLeaves.bounds(.init(width: 1300, height: 700, paper: "grid", strokes: [stroke])))
        }
    }

    func testWritingArchiveAcceptsOlderPrecisionAndTimezoneOffsets() throws {
        let whole = try XCTUnwrap(WebImport.date("2026-10-05T10:01:00Z"))
        for (text, fraction) in [("2026-10-05T10:01:00Z", 0.0), ("2026-10-05T10:01:00.1Z", 0.1),
                                 ("2026-10-05T10:01:00.123Z", 0.123), ("2026-10-05T10:01:00.123456Z", 0.123456),
                                 ("2026-10-05T03:01:00.123456789-07:00", 0.123456789),
                                 ("2026-10-05T12:01:00.123456789+02:00", 0.123456789)] {
            XCTAssertEqual(WritingArchive.date(text), whole.addingTimeInterval(fraction), text)
        }
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000.1234567)
        for time in [t, t.addingTimeInterval(4 * t.timeIntervalSinceReferenceDate.ulp)] {
            XCTAssertEqual(WritingArchive.date(WritingArchive.stamp(time, iso: StudyExport.iso)), time)
        }
        XCTAssertNil(WritingArchive.date("not a date"))
    }

    func testConvertedPencilWaitsForLiftThenCommitsItsCapturedGeometryOnce() async throws {
        let sermon = try actions.startSermon(), a = try anchor()
        let data = DrawingData(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "blue", size: 4, points: [[100, 80, 0.5], [800, 130, 0.5]])])
        let native = PencilConversion.pencilKit(data, width: 500)
        let converted = try StrokeOps.prepare(.addPencil(native, origin: .zero, em: 18), on: Data())
        var expected = try XCTUnwrap(converted.added.first)
        expected.points = expected.points.map { [$0[0] * 2, $0[1] * 2, $0[2]] }; expected.size *= 2
        expected = try XCTUnwrap(DrawingFormat.checked(.init(height: 300, paper: "plain", strokes: [expected])).strokes.first)
        let input = model.sermonScrollInput; input.model = model; input.session = sermon.uid; input.writing = true
        let target = SermonScrollStroke(uid: "captured-pencil", session: sermon.uid, page: "captured-drop", anchor: a, words: false, stroke: data.strokes[0])
        input.pencils = [.init(target: target, bytes: native.dataRepresentation(), originX: 0, originY: 0, scale: 2)]
        input.convertPencils()
        let deadline = Date().addingTimeInterval(5)
        while input.preparing > 0 && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(input.preparing, 0); XCTAssertTrue(input.pencils.isEmpty)
        XCTAssertEqual(input.pending.count, 1); XCTAssertFalse(input.flush(), "a stroke still under the pen waits")
        input.writing = false
        XCTAssertTrue(input.flush()); XCTAssertTrue(input.pending.isEmpty)
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: a)))
        let page = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == "captured-drop" }?.1)
        XCTAssertEqual(page.width, 1000); XCTAssertEqual(page.strokes, [expected])
        XCTAssertEqual(WritingLeaves.bounds(page), WritingLeaves.bounds(.init(height: 300, paper: "plain", strokes: [expected])))
        XCTAssertEqual(page.strokes.first!.size * 500 / Double(page.width), expected.size / 2)
        let pieces = actions.writingPieces(place: leaf.uid), saved = try XCTUnwrap(pieces.first)
        XCTAssertEqual(saved.sessionUID, sermon.uid); XCTAssertEqual(saved.pageUID, "captured-drop")
        XCTAssertEqual(saved.sourceRecordUID, "sermon-lift/captured-pencil/0")
        XCTAssertTrue(input.flush()); XCTAssertEqual(actions.writingPieces(place: leaf.uid).count, pieces.count)
    }

    func testSessionTaggedWordsAndLeavesAreDrawable() throws {
        let p = WritingPiece(placeKind: "words", placeUID: "ink", anchor: try anchor(), space: "word-em", elements: [], device: "test")
        p.sessionUID = "sermon"
        XCTAssertTrue(WritingRule.drawable(p), "Sermon ink is the Bible's ink")
        p.placeKind = "leaf"; p.space = "drawing-1000"; p.pageUID = "drop"
        XCTAssertTrue(WritingRule.drawable(p), "Sermon leaves must be visible on the Bible")
    }
    func testSermonButtonOpensTheBoxWithoutMakingLegacyPage() throws {
        model.sermonButton()
        let sermon = try XCTUnwrap(model.currentSermon)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid); XCTAssertNil(model.sermonScrollUID)
        XCTAssertNotNil(sermon.startedAt, "Opening the box starts its clock, as the scroll did")
        XCTAssertTrue(actions.items(in: sermon).isEmpty)
    }
    func testLegacySermonPageMovesWithoutChangingItsWordsOrDrawing() throws {
        let sermon = try actions.startSermon()
        let data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[1200, 40, 0.5], [1250, 70, 0.7]])])
        let drawing = try actions.saveDrawing(data)
        let body = "![Handwritten note](drawing:" + drawing.uid + ")"
        let note = try actions.addPage(to: sermon, body: body)
        let bytes = drawing.data
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        XCTAssertEqual(actions.body(note), body)
        XCTAssertEqual(drawing.data, bytes)
        let uid = "leaf/" + WritingRule.contentUID([sermon.uid])
        let leaf = try XCTUnwrap(actions.leaf(uid))
        XCTAssertEqual(leaf.sessionUID, sermon.uid)
        let page = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(page.width, 1300)
        XCTAssertEqual(page.strokes, data.strokes)
        XCTAssertEqual(WritingLeaves.bounds(page), WritingLeaves.bounds(data))
    }
    func testOpeningNoteDoesNotTargetNewMarginWriting() throws {
        let note = try actions.newNote(anchor(), body: "A note")
        model.open(note)
        XCTAssertNil(model.noteForNewWriting)
        XCTAssertNil(model.noteForNewMarks)
    }
    func testLeafIdentityIncludesBookAndUnplacedHasNoInventedVerse() throws {
        var other = try anchor(); other.book = "Another book"
        XCTAssertNotEqual(SermonScroll.leafUID("s", anchor: try anchor()), SermonScroll.leafUID("s", anchor: other))
        XCTAssertEqual(SermonScroll.leafUID("s"), "leaf/" + WritingRule.contentUID(["s"]))
        let sermon = try actions.startSermon()
        let leaf = try actions.sermonLeaf(sermon)
        XCTAssertEqual(leaf.afterVerse, 0); XCTAssertTrue(leaf.book.isEmpty); XCTAssertTrue(leaf.quote.isEmpty)
        let rows = WritingLeaves.exportRows([leaf], iso: StudyExport.iso)
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try WritingLeaves.importRows(rows, context: restored.mainContext)
        XCTAssertEqual(StudyActions(context: restored.mainContext).leaf(leaf.uid)?.afterVerse, 0)
        try actions.setMainPassage(sermon, PassageRef(book: "Example", chapter: 1, verse: 2, endVerse: 4))
        XCTAssertEqual(leaf.afterVerse, 2, "The first verse, never the last")
        XCTAssertEqual(leaf.uid, SermonScroll.leafUID(sermon.uid))
    }
    func testStartIsSetOnceAndEarlierPieceWins() throws {
        let sermon = try actions.startSermon()
        let early = Date(timeIntervalSince1970: 100), late = Date(timeIntervalSince1970: 200)
        try actions.startSermonScroll(sermon, at: late)
        try actions.startSermonScroll(sermon, at: early)
        XCTAssertEqual(sermon.startedAt, late)
        let piece = WritingPiece(placeKind: "words", placeUID: "ink", anchor: try anchor(), space: "word-em", elements: [], createdAt: early, device: "iPad")
        piece.sessionUID = sermon.uid; actions.context.insert(piece)
        XCTAssertEqual(actions.sermonStart(sermon), early)
    }
    func testRepeatedDropsKeepTimeOrderAndRemovedHeading() throws {
        let sermon = try actions.startSermon()
        let ref = PassageRef(book: "Example", chapter: 1, verse: 1)
        let a = try actions.dropInSermon(sermon, passage: ref, anchor: anchor())
        let b = try actions.dropInSermon(sermon, passage: ref, anchor: anchor())
        XCTAssertEqual(actions.passages(of: sermon).count, 1)
        XCTAssertNotEqual(a.uid, b.uid)
        XCTAssertEqual(actions.sermonStretches(sermon).map(\.uid), [a.uid, b.uid])
        try actions.removeSermonDrop(a)
        XCTAssertTrue(try XCTUnwrap(actions.sermonStretches(sermon).first).removed)
        let removal = try XCTUnwrap(actions.writingChanges(place: sermon.uid).first)
        _ = try actions.restoreElements(undoing: removal.uid, place: sermon.uid)
        XCTAssertFalse(try XCTUnwrap(actions.sermonStretches(sermon).first).removed)
        try actions.move(try XCTUnwrap(actions.passages(of: sermon).first), to: 0)
        XCTAssertEqual(actions.sermonStretches(sermon).map(\.uid), [a.uid, b.uid])
    }
    func testTwoStretchesShareOneLeafAndKeepLoadedBodies() throws {
        let sermon = try actions.startSermon()
        let a = try anchor(), stroke = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[70, 40, 0.5], [120, 80, 0.7]])
        let leaf = try actions.writeSermonLeaf(sermon, drop: "a", anchor: a, stroke: stroke)
        let first = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first)
        let savedID = try XCTUnwrap(first.elementList.first?.id), savedBytes = first.elements
        let second = try actions.writeSermonLeaf(sermon, drop: "b", anchor: a, stroke: stroke)
        XCTAssertEqual(leaf.uid, second.uid)
        XCTAssertEqual(actions.leafPages(leaf).map(\.0), ["a", "b"])
        XCTAssertEqual(first.elements, savedBytes)
        XCTAssertEqual(first.elementList.first?.id, savedID)
        for (_, page) in actions.leafPages(leaf) {
            XCTAssertEqual(page.strokes[0].size, stroke.size)
            XCTAssertEqual(WritingLeaves.bounds(page), WritingLeaves.bounds(DrawingData(height: 100, paper: "plain", strokes: [stroke])))
        }
    }
    func testPrintedVerseInkUsesBibleAnchorAndHasNoNote() throws {
        let sermon = try actions.startSermon(), a = try anchor(2)
        let stroke = InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]])
        let ink = try actions.writeSermonInk(sermon, drop: "drop", anchor: a, strokes: [stroke])
        XCTAssertNil(ink.noteUID)
        XCTAssertEqual(actions.inks(book: "Example", chapter: 1).first?.uid, ink.uid)
        XCTAssertEqual(actions.drawnStrokes(ink), [stroke])
        let piece = try XCTUnwrap(actions.writingPieces(place: ink.uid).first)
        XCTAssertEqual(piece.sessionUID, sermon.uid); XCTAssertEqual(piece.pageUID, "drop")
        XCTAssertEqual(piece.sourceHash, a.sourceHash); XCTAssertEqual(piece.quote, a.quote)
    }
    func testEveryNewWriteRefusesHistoricalBible() throws {
        let sermon = try actions.startSermon(), a = try anchor()
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 1), anchor: a)
        var blocked = actions; blocked.historyMutation = { false }
        let count = actions.fetch(WritingPiece.self).count
        XCTAssertThrowsError(try blocked.startSermonScroll(sermon))
        XCTAssertThrowsError(try blocked.sermonLeaf(sermon))
        XCTAssertThrowsError(try blocked.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 1), anchor: a))
        XCTAssertThrowsError(try blocked.removeSermonDrop(drop))
        XCTAssertThrowsError(try blocked.placeUnplacedSermonLeaf(sermon))
        XCTAssertThrowsError(try blocked.writeSermonInk(sermon, drop: drop.uid, anchor: a, strokes: []))
        XCTAssertThrowsError(try blocked.writeSermonLeaf(sermon, drop: drop.uid, anchor: a, stroke: .init(tool: "pen", color: "ink", size: 4, points: [[10, 20, 0.5]])))
        XCTAssertThrowsError(try blocked.writeSermonText(sermon, drop: drop.uid, anchor: a, x: 10, y: 20, text: "blocked", uid: "blocked"))
        XCTAssertEqual(actions.fetch(WritingPiece.self).count, count)
        XCTAssertNil(sermon.startedAt)
    }
    func testHistoryRemoveDoesNotEraseSessionReplacement() throws {
        let sermon = try actions.startSermon(), leaf = try actions.sermonLeaf(sermon, anchor: anchor())
        let old = WritingElement.make(DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[10, 10, 0.5], [50, 20, 0.5]]), kind: "stroke", id: "old")
        var moved = old; moved.id = "moved"
        for (id, e, replaces) in [("a", old, [String: [String]]()), ("b", moved, ["moved": ["old"]])] {
            let p = WritingPiece(uid: id, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: [e], replaces: replaces, device: "test")
            p.pageUID = "drop"; p.sessionUID = sermon.uid; actions.context.insert(p)
        }
        _ = try actions.removeElements(["old"], place: leaf.uid, onlyThese: true)
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), ["moved"])
    }
    func testMainArrivingAfterUnplacedWritingPlacesItWithoutChangingPieces() throws {
        let sermon = try actions.startSermon()
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[80, 40, 0.5], [180, 60, 0.5]])
        let leaf = try actions.writeSermonLeaf(sermon, drop: "start", anchor: nil, stroke: stroke)
        let bytes = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first?.elements)
        // CloudKit changes the sermon row without calling setMainPassage on this device.
        sermon.mainPassage = .init(book: "Example", chapter: 1, verse: 2, endVerse: 4)
        try actions.context.save()
        XCTAssertEqual(actions.leaves(book: "Example", chapter: 1).map(\.uid), [leaf.uid])
        XCTAssertEqual(model.leafBlocks(book: "Example", chapter: 1).first?.start, 2)
        XCTAssertEqual(actions.writingPieces(place: leaf.uid).first?.elements, bytes)
    }
    func testTwoLegacyNotesSharingOneDrawingHaveDistinctPagesAndKeepOrder() throws {
        let sermon = try actions.startSermon()
        let data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[1200, 40, 0.5], [1250, 70, 0.5]])])
        let drawing = try actions.saveDrawing(data)
        let first = try actions.addPage(to: sermon, body: "![Page](drawing:" + drawing.uid + ")")
        let second = try actions.addPage(to: sermon, body: "![Page](drawing:" + drawing.uid + ")")
        // Part rank must not override the stored page position.
        _ = try actions.put(first, in: sermon, part: "study", at: 0)
        XCTAssertTrue(try actions.moveNoteHandwriting(second))
        XCTAssertTrue(try actions.moveNoteHandwriting(first))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2); XCTAssertNotEqual(pages[0].0, pages[1].0)
        XCTAssertEqual(actions.handwritingPages(first).first?.0, pages[0].0)
        XCTAssertEqual(actions.handwritingPages(second).first?.0, pages[1].0)
        for (_, page) in pages { XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.strokes, data.strokes) }
        let original = try XCTUnwrap(actions.leafElements(leaf, page: pages[0].0).first)
        // N3 proves a copy when first revisions share an immutable Drawing UID. These two do.
        XCTAssertFalse(actions.copiedLeafElements(first.uid, replay: try XCTUnwrap(LeafMigrationCache.of(actions.context).replays[first.uid])).isEmpty)
        // A standing erase suppresses those copied seeds;
        // an exact history removal tests that the two page identities are independent.
        _ = try actions.removeElements([original.id], place: leaf.uid, onlyThese: true)
        XCTAssertTrue(try actions.moveNoteHandwriting(first))
        XCTAssertFalse(actions.leafElements(leaf).contains { $0.id == original.id })
        XCTAssertEqual(actions.leafElements(leaf, page: pages[1].0).count, 1)
        let erase = try XCTUnwrap(actions.removeElements([original.id], place: leaf.uid))
        XCTAssertTrue(actions.leafElements(leaf).isEmpty, "N2's standing erase also suppresses the other note's copy")
        _ = try actions.restoreElements(undoing: erase.uid, place: leaf.uid)
        XCTAssertEqual(actions.leafElements(leaf, page: pages[1].0).first?.value(DrawingData.Stroke.self), data.strokes.first)
    }

    func testIndependentIdenticalSermonPagesSurviveAnotherPagesStandingErase() throws {
        let sermon = try actions.startSermon()
        let data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[1200, 40, 0.5], [1250, 70, 0.5]])])
        let a = try actions.saveDrawing(data), b = try actions.saveDrawing(data)
        XCTAssertNotEqual(a.uid, b.uid)
        let first = try actions.addPage(to: sermon, body: DrawingFormat.reference(a.uid))
        let second = try actions.addPage(to: sermon, body: DrawingFormat.reference(b.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(first)); XCTAssertTrue(try actions.moveNoteHandwriting(second))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let firstPage = try XCTUnwrap(actions.handwritingPages(first).first?.0), secondPage = try XCTUnwrap(actions.handwritingPages(second).first?.0)
        let survivor = try XCTUnwrap(actions.leafElements(leaf, page: secondPage).first)
        XCTAssertTrue(actions.copiedLeafElements(second.uid, replay: try XCTUnwrap(LeafMigrationCache.of(actions.context).replays[second.uid])).isEmpty)
        _ = try actions.removeElements(actions.leafElements(leaf, page: firstPage).map(\.id), place: leaf.uid)
        XCTAssertTrue(try actions.moveNoteHandwriting(second))
        XCTAssertEqual(actions.leafElements(leaf, page: secondPage), [survivor])
        let page = try XCTUnwrap(actions.handwritingPages(second).first?.1)
        XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.strokes, data.strokes)
        XCTAssertEqual(WritingLeaves.bounds(page), WritingLeaves.bounds(data))
        XCTAssertTrue(History.placeState(actions.historySnapshot(), place: leaf.uid, at: .now.addingTimeInterval(1)).contains(survivor))
    }

    func testLocalSermonMoveIsNotANewNoteCopy() throws {
        let sermon = try actions.startSermon()
        let x = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[100, 40, 0.5], [150, 60, 0.5]])
        let z = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[200, 40, 0.5], [250, 60, 0.5]])
        let drawing = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: [x, z]))
        let note = try actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let page = try XCTUnwrap(actions.handwritingPages(note).first?.0)
        let original = actions.leafElements(leaf, page: page)
        let a = try XCTUnwrap(original.first { $0.value(DrawingData.Stroke.self) == x })
        let b = try XCTUnwrap(original.first { $0.value(DrawingData.Stroke.self) == z })
        _ = try actions.removeElements([b.id], place: leaf.uid)
        let moved = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [z])
        let kept = try actions.writeLeaf(leaf, page: page, baseline: [a], drawing: moved,
            replaces: [WritingElement.make(z, kind: "stroke").body: [a.id]])
        XCTAssertNotEqual(kept.first?.id, b.id)
        XCTAssertEqual(actions.leafElements(leaf, page: page), kept)
        let saved = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == page }?.1)
        XCTAssertEqual(saved.width, 1300); XCTAssertEqual(saved.strokes, [z])
        XCTAssertEqual(WritingLeaves.bounds(saved), WritingLeaves.bounds(moved))
        XCTAssertEqual(History.placeState(actions.historySnapshot(), place: leaf.uid, at: .now.addingTimeInterval(1)), kept)
    }

    func testSermonFirstMoveKeepsPerElementRemovalsAndReturns() throws {
        let sermon = try actions.startSermon()
        let strokes: [DrawingData.Stroke] = (0..<100).map { n in
            let x = Double(20 + n * 10)
            let points: [[Double]] = [[x, 40, 0.5], [x + 5, 60, 0.5]]
            return DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: points)
        }
        let drawing = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: strokes))
        let original = drawing.data
        let note = try actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
        let trimmed = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: Array(strokes.prefix(1))))
        _ = try actions.edit(note, from: actions.current(note), body: DrawingFormat.reference(trimmed.uid))
        let returned = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: Array(strokes.prefix(50))))
        _ = try actions.edit(note, from: actions.current(note), body: DrawingFormat.reference(returned.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let changes = actions.writingChanges(place: leaf.uid), restored = Set(changes.compactMap(\.undoesUID))
        let active = changes.filter { $0.action == "remove" && !restored.contains($0.uid) }
        XCTAssertEqual(changes.filter { $0.action == "remove" }.count, 99)
        XCTAssertTrue(changes.filter { $0.action == "remove" }.allSatisfy { $0.elementIDs.count == 1 })
        XCTAssertEqual(changes.filter { $0.action == "restore" }.count, 49)
        XCTAssertEqual(active.count, 50); XCTAssertTrue(active.allSatisfy { $0.elementIDs.count == 1 })
        let page = try XCTUnwrap(actions.handwritingPages(note).first?.1)
        XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.strokes, Array(strokes.prefix(50)))
        XCTAssertEqual(WritingLeaves.bounds(page), WritingLeaves.bounds(.init(width: 1300, height: 700, paper: "grid", strokes: Array(strokes.prefix(50)))))
        let count = changes.count
        XCTAssertTrue(try actions.moveNoteHandwriting(note)); XCTAssertEqual(actions.writingChanges(place: leaf.uid).count, count)
        XCTAssertEqual(drawing.data, original)
    }

    func testSermonRedirectUsesStoredBaselineAndOriginalLineageRoot() throws {
        let sermon = try actions.startSermon()
        let raw = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "red", size: 8.04, points: [[100.04, 100.04, 0.501], [170.04, 120.04, 0.501]])])
        let drawing = try actions.saveDrawing(raw), stored = try XCTUnwrap(actions.drawing(drawing.uid))
        XCTAssertNotEqual(raw, stored)
        let note = try actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid)), body = actions.body(note)
        model.editing = .init(noteUID: note.uid, anchor: note.anchor, highlightUID: nil, body: body, original: body, notebookUID: nil, tags: [])
        model.drawing = .init(replacing: drawing.uid, initial: raw)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        model.redirectMovedDrawing()
        let request = try XCTUnwrap(model.drawing), leaf = try XCTUnwrap(request.leafUID.flatMap(actions.leaf))
        XCTAssertEqual(request.pageUID, SermonScroll.legacyPage(note.uid, drawing.uid))
        XCTAssertEqual(request.leafBaseline, LeafMigration.elements(stored, note: note.uid, root: drawing.uid))
        let before = actions.leafElements(leaf)
        _ = try actions.writeLeaf(leaf, page: try XCTUnwrap(request.pageUID), baseline: request.leafBaseline, drawing: raw)
        XCTAssertEqual(actions.leafElements(leaf), before)
        let kept = try XCTUnwrap(actions.handwritingPages(note).first?.1)
        XCTAssertEqual(kept.strokes, stored.strokes); XCTAssertEqual(kept.width, 1300)
        XCTAssertEqual(WritingLeaves.bounds(kept), WritingLeaves.bounds(stored))
    }

    func testFailedSermonBackupCleansOnlyItsPartialCopy() throws {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let store = folder.appending(path: "Study.store"), bytes = Data("synthetic study".utf8)
        try bytes.write(to: store)
        let complete = folder.appending(path: "Backups/before-n4-sermon-completed")
        try fm.createDirectory(at: complete, withIntermediateDirectories: true)
        try bytes.write(to: complete.appending(path: "Study.store"))
        let unreadable = folder.appending(path: ".Study_SUPPORT/unreadable")
        try fm.createDirectory(at: unreadable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: unreadable); try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }
        for _ in 0..<2 {
            XCTAssertFalse(Store.copyBeforeLeaves(store, markerName: "Study.n4-backup", prefix: "before-n4-sermon-"))
            XCTAssertFalse(fm.fileExists(atPath: folder.appending(path: "Study.n4-backup").path))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: complete.deletingLastPathComponent().path), [complete.lastPathComponent])
            XCTAssertEqual(try Data(contentsOf: store), bytes)
            XCTAssertEqual(try Data(contentsOf: complete.appending(path: "Study.store")), bytes)
        }
    }
    func testDoneFoldsLeavesAndMakesDatedMarksAtEveryTouchedVerse() throws {
        let sermon = try actions.startSermon()
        sermon.heldOn = "2026-10-30"
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        _ = try actions.writeSermonInk(sermon, drop: "start", anchor: anchor(1), strokes: [
            .init(color: "blue", width: 0.2, points: [[0, 0, 0.5], [1, 1, 0.5]])])
        let leaf = try actions.writeSermonLeaf(sermon, drop: "drop", anchor: anchor(2), stroke:
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 20, 0.5], [60, 40, 0.5]]))
        model.openSermonScroll(sermon); model.doneSermonScroll()
        XCTAssertTrue(model.foldedLeaves.contains(leaf.uid)); XCTAssertNil(model.sermonScrollUID)
        let marks = model.pageWritingBlocks().filter { $0.uid.hasPrefix("sermon-mark/") }
        XCTAssertEqual(Set(marks.map(\.start)), [1, 2])
        XCTAssertTrue(marks.allSatisfy { $0.title.contains("30") })
        XCTAssertNil(model.noteForNewMarks)
    }
    func testDelayedInputKeepsCapturedDestinationAndLoadedBodies() throws {
        let sermon = try actions.startSermon()
        let a = try anchor(1), b = try anchor(2)
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[20, 30, 0.5], [80, 50, 0.5]])
        let input = model.sermonScrollInput; input.model = model
        input.pending = [.init(session: sermon.uid, page: "first", anchor: a, words: false, stroke: stroke)]
        _ = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: b)
        XCTAssertTrue(input.flush())
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: a)))
        let piece = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first)
        let bytes = piece.elements; let ids = piece.elementList.map(\.id)
        _ = try actions.writeSermonText(sermon, drop: "first", anchor: a, x: 100, y: 200, text: "Synthetic typed box", uid: UUID().uuidString)
        XCTAssertEqual(piece.elements, bytes); XCTAssertEqual(piece.elementList.map(\.id), ids)
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [stroke])
        let typed = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(typed.width, 1000)
        XCTAssertEqual(typed.texts.first?.y, 200)
        XCTAssertGreaterThanOrEqual(Double(typed.height), DrawingTexts.bounds(try XCTUnwrap(typed.texts.first)).maxY)
        XCTAssertEqual(actions.writingPieces(place: leaf.uid).first?.pageUID, "first")
        XCTAssertNil(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: b)))
    }

    func testFailedWordSaveKeepsPendingUntilRetryCommits() throws {
        #if DEBUG
        let sermon = try actions.startSermon()
        let input = model.sermonScrollInput; input.model = model
        input.pending = [.init(session: sermon.uid, page: "start", anchor: try anchor(), words: true,
            stroke: .init(tool: "pen", color: "blue", size: 0.2, points: [[0, 0, 0.5], [1, 1, 0.5]]))]
        StudyActions.failSaves = true
        defer { StudyActions.failSaves = false }
        XCTAssertFalse(input.flush()); XCTAssertEqual(input.pending.count, 1)
        XCTAssertTrue(actions.fetch(ScriptureInk.self).isEmpty, "a failed insert is rolled back")
        StudyActions.failSaves = false
        XCTAssertTrue(input.flush()); XCTAssertTrue(input.pending.isEmpty)
        let fresh = StudyActions(context: ModelContext(container))
        XCTAssertEqual(fresh.inks(book: "Example", chapter: 1).count, 1)
        XCTAssertEqual(fresh.drawnStrokes(try XCTUnwrap(fresh.inks(book: "Example", chapter: 1).first)).first?.width, 0.2)
        #endif
    }
    func testUntouchedPrecisionAndIDsSurviveBothLeafSavePaths() throws {
        for tracked in [false, true] {
            let sermon = try actions.startSermon(), leaf = try actions.sermonLeaf(sermon, anchor: anchor())
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4.123, points: [[10.123, 20.456, 0.543], [80.456, 40.123, 0.789]])
            let e = WritingElement.make(stroke, kind: "stroke", id: UUID().uuidString)
            let p = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: [e], device: "import")
            p.sessionUID = sermon.uid; p.pageUID = "start"; actions.context.insert(p); try actions.context.save()
            let baseline = actions.leafElements(leaf)
            var d = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            d.texts = [.init(x: 100, y: 200, width: 500, size: 20, color: "ink", text: "Typed later")]
            d.height = 400 // The box grows its canvas before submitting a text below y=100.
            let history = tracked ? LeafWritingHistory() : nil; history?.adoptBaseline(baseline)
            let kept = try actions.writeLeaf(leaf, page: "start", baseline: baseline, drawing: d, history: history)
            XCTAssertTrue(kept.contains(e)); XCTAssertTrue(actions.leafElements(leaf).contains(e))
            XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [stroke])
            XCTAssertEqual(p.elementList, [e])
        }
    }
    func testWithheldLegacyAncestrySurvivesInLiveAndHistory() throws {
        let a = try anchor(), sermon = try actions.startSermon()
        let drawing = try actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[20, 30, 0.5], [80, 50, 0.5]])]))
        let source = try actions.newNote(a, body: DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(source))
        let sourceLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(source.uid)))
        let original = try XCTUnwrap(actions.leafElements(sourceLeaf).first)
        _ = try actions.removeElements([original.id], place: sourceLeaf.uid)
        let copy = try actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let replay = try XCTUnwrap(LeafMigrationCache.of(actions.context).replays[copy.uid])
        let withheld = try XCTUnwrap(replay.steps.flatMap(\.added).first?.element)
        var moved = withheld; moved.id = "remote-move"
        let p = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: [moved], noteUID: copy.uid,
            replaces: [moved.id: [withheld.id]], device: "other")
        p.sessionUID = sermon.uid; p.pageUID = actions.handwritingPageUID(copy, root: drawing.uid); actions.context.insert(p); try actions.context.save()
        XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        XCTAssertTrue(History.placeState(actions.historySnapshot(), place: leaf.uid, at: .now.addingTimeInterval(1)).isEmpty)
        // A native session-owned lasso descendant still inherits the proved erase after the
        // old page note goes to Trash; lifecycle never discards undrawn copy ancestry.
        p.noteUID = nil; try actions.context.save()
        try actions.trash(copy)
        LeafMigrationCache.of(actions.context).replays.removeAll()
        XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        XCTAssertTrue(History.placeState(actions.historySnapshot(),place:leaf.uid,at:.now.addingTimeInterval(1)).isEmpty)
    }

    func testRecoveryKeepsCapturedStrokesTypedWordsAndUnconvertedPencilBytes() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n4-recovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = model.sermonScrollInput; input.model = model; input.recover(in: folder)
        let target = SermonScrollStroke(session: "original", page: "drop-A", anchor: try anchor(2), words: false,
            stroke: .init(tool: "pen", color: "blue", size: 4, points: [[20, 30, 0.5], [80, 50, 0.5]]))
        input.pending = [target]
        input.pendingText = .init(session: "original", page: "drop-A", anchor: try anchor(2), x: 100, y: 200, text: "Not saved yet")
        input.pencils = [.init(target: target, bytes: Data([1, 2, 3]), originX: 10, originY: 20, scale: 2)]
        let elsewhere = SermonScrollInput(); elsewhere.model = model; elsewhere.session = "a different sermon"; elsewhere.recover(in: folder)
        XCTAssertTrue(elsewhere.pending.isEmpty); XCTAssertNil(elsewhere.pendingText); XCTAssertTrue(elsewhere.pencils.isEmpty)
        let reopened = SermonScrollInput(); reopened.model = model; reopened.session = "original"; reopened.recover(in: folder)
        XCTAssertEqual(reopened.pending.first?.session, "original"); XCTAssertEqual(reopened.pending.first?.page, "drop-A")
        XCTAssertEqual(reopened.pending.first?.stroke, target.stroke)
        XCTAssertEqual(reopened.pendingText?.text, "Not saved yet"); XCTAssertEqual(reopened.pendingText?.session, "original")
        XCTAssertEqual(reopened.pencils.first?.bytes, Data([1, 2, 3])); XCTAssertEqual(reopened.pencils.first?.scale, 2)
    }
    /// The tab's ×: with the box open it waits for the box to finish, with its Done's rules; then the
    /// tab goes. A tab with no box open just closes.
    func testASermonsTabClosesThroughItsBox() throws {
        #if os(macOS)
        let sermon = try actions.startSermon()
        let tab = TabPage.sermonScroll(sermon.uid).id
        model.openSermonBox(sermon)
        XCTAssertTrue(model.tiles.allTabs.contains(tab))
        model.close(.page(.sermonScroll(sermon.uid)))
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, "not until the box has saved")
        XCTAssertTrue(model.tiles.allTabs.contains(tab))
        model.drawing = nil
        XCTAssertFalse(model.tiles.allTabs.contains(tab), "the box ended: its tab goes")

        model.openPage(.sermonScroll(sermon.uid))
        XCTAssertTrue(model.tiles.allTabs.contains(tab))
        model.close(.page(.sermonScroll(sermon.uid)))
        XCTAssertFalse(model.tiles.allTabs.contains(tab))
        XCTAssertNil(model.drawing)
        #endif
    }

    func testLeavingScrollWaitsForTheCapturedLiftAndAsyncBoxClose() throws {
        let sermon = try actions.startSermon()
        model.openSermonScroll(sermon)
        let before = model.tiles
        model.flushSermonScroll = { false }
        model.select(.bible); model.openPage(.search); model.showBible(); model.showReading()
        XCTAssertEqual(model.tiles, before)
        XCTAssertEqual(model.sermonScrollUID, sermon.uid)
        model.flushSermonScroll = { true }
        model.select(.bible)
        XCTAssertTrue(model.bibleOnScreen)
        model.drawing = .init()
        model.openSermonScroll(sermon)
        XCTAssertNotNil(model.sermonScrollQueued)
        model.drawing = nil // the completion of Keep Page / Take Page Out / Save as New Note
        model.openQueuedSermonScroll()
        XCTAssertNil(model.sermonScrollQueued)
        XCTAssertEqual(model.sermonScrollUID, sermon.uid)
    }

    func testRejectedStrokeAndTextLeaveNoEmptyLeafOrPendingHistory() throws {
        let sermon = try actions.startSermon()
        XCTAssertThrowsError(try actions.writeSermonLeaf(sermon, drop: "start", anchor: nil,
            stroke: .init(tool: "pen", color: "ink", size: 4, points: [[-1, 30, 0.5], [80, 50, 0.5]])))
        XCTAssertNil(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertThrowsError(try actions.writeSermonText(sermon, drop: "start", anchor: nil,
            x: -1, y: 10, text: "Kept for retry", uid: "rejected-text"))
        XCTAssertNil(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testOldDeviceEditStaysBesideFrozenSermonLeafAndNewNotesStillMove() throws {
        let sermon = try actions.startSermon()
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[20, 30, 0.5], [80, 50, 0.5]])
        let firstDrawing = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: [stroke]))
        let first = try actions.addPage(to: sermon, body: DrawingFormat.reference(firstDrawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(first))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let old = try XCTUnwrap(actions.leafElements(leaf).first)
        let arrived = try actions.addPage(to: sermon, body: DrawingFormat.reference(firstDrawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(arrived))
        let next = DrawingData.Stroke(tool: "pen", color: "blue", size: 8, points: [[1000, 130, 0.5], [1200, 150, 0.5]])
        let edited = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: [stroke, next]))
        let later = try actions.edit(first, from: actions.current(first), body: DrawingFormat.reference(edited.uid))
        later.leafVersion = 0; try actions.context.save()
        XCTAssertTrue(try actions.moveNoteHandwriting(first))
        XCTAssertEqual(actions.leafPages(leaf).count, 2)
        XCTAssertTrue(actions.leafElements(leaf).contains(old))
        let own = try XCTUnwrap(actions.handwritingPages(first).first?.1)
        XCTAssertEqual(own.width, 1300); XCTAssertEqual(own.strokes, [stroke])
        XCTAssertEqual(WritingLeaves.bounds(own), WritingLeaves.bounds(.init(width: 1300, height: 700, paper: "grid", strokes: [stroke])))
        XCTAssertEqual(actions.noteDrawing(firstDrawing.uid, noteUID: first.uid)?.strokes, [stroke])
        XCTAssertEqual(actions.noteDrawing(try XCTUnwrap(actions.handwritingPages(first).first?.0), noteUID: first.uid)?.strokes, [stroke])
        XCTAssertEqual(actions.handwritingPages(arrived).first?.1.strokes, [stroke])
        XCTAssertTrue(actions.editedOnOlderDevice(first.uid))
        XCTAssertEqual(actions.noteDrawing(edited.uid, noteUID:first.uid)?.strokes,[stroke,next])
        XCTAssertEqual(actions.notePages(first).count,2)
        XCTAssertEqual(actions.current(first)?.leafVersion,0)
        XCTAssertEqual(actions.current(arrived)?.leafVersion,1)
        let markers = actions.fetch(WritingPiece.self).filter { $0.leafMoveJSON != nil }
        XCTAssertEqual(markers.count,2); XCTAssertEqual(Set(markers.compactMap(LeafMoveSnapshot.completionNote)),Set([first.uid,arrived.uid]))
        LeafMigrationCache.of(actions.context).replays.removeAll()
        XCTAssertEqual(actions.handwritingPages(first).first?.1, own,"cold reads use frozen coverage")
        XCTAssertEqual(History.leafPages(actions.historySnapshot(),place:leaf.uid,at:.now.addingTimeInterval(1)).first?.1.strokes,[stroke])
        model.openNoteLeaf(first,drawingUID:edited.uid)
        XCTAssertTrue(try XCTUnwrap(model.drawing).legacyOnly)
        XCTAssertNil(model.drawing?.leafUID)
        XCTAssertEqual(model.drawing?.initial?.strokes,[stroke,next])
        let source = try XCTUnwrap(model.handwritingSource(sermon))
        XCTAssertEqual(source.drawings.count,3,"two live pages plus the later legacy Drawing")
        try actions.trash(first)
        XCTAssertEqual(actions.leafPages(leaf).count, 1)
        try actions.trash(first, restore: true)
        XCTAssertEqual(actions.leafPages(leaf).count, 2)
    }

    func testScrollCannotChangeDrawingPresenterWhileLegacyFallbackIsOpen() throws {
        let sermon = try actions.startSermon()
        model.openSermonScroll(sermon)
        model.drawing = AppModel.DrawingRequest(initial:.init(width:1300,height:700,paper:"grid",strokes:[]))
        let request = model.drawing?.id
        model.doneSermonScroll()
        XCTAssertEqual(model.sermonScrollUID,sermon.uid); XCTAssertEqual(model.drawing?.id,request)
        model.showSermonsPage(sermon)
        XCTAssertEqual(model.sermonScrollUID,sermon.uid); XCTAssertEqual(model.drawing?.id,request)
    }

    func testSermonMoveMetadataDoesNotBlockBringBackOrInventEarlierWriting() throws {
        let sermon = try actions.startSermon()
        let stroke = DrawingData.Stroke(tool:"pen",color:"blue",size:4,points:[[1200,40,0.5],[1250,70,0.7]])
        let source = DrawingData(width:1300,height:700,paper:"grid",strokes:[stroke])
        let drawing = try actions.saveDrawing(source)
        let note = try actions.addPage(to:sermon,body:DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let first = actions.leafElements(leaf), page = try XCTUnwrap(actions.handwritingPages(note).first?.0)
        let seed = WritingPiece(uid:WritingRule.contentUID(["leaf-copy-seed",note.uid]+first.map(\.id).sorted()),placeKind:"leaf",placeUID:leaf.uid,anchor:leaf.anchor,space:"drawing-1000",elements:first,noteUID:note.uid,sourceRecordUID:"leaf-copy-seed/"+note.uid,device:"")
        seed.sessionUID = sermon.uid; actions.context.insert(seed); try actions.context.save()
        XCTAssertTrue(WritingRule.leafMetadata(seed))
        XCTAssertTrue(actions.fetch(WritingPiece.self).filter { $0.leafMoveJSON != nil }.allSatisfy(WritingRule.leafMetadata))
        XCTAssertTrue(actions.historyPlacesWithEarlier([leaf.uid]).isEmpty)
        let moment = try XCTUnwrap(History.placeMoments(actions.historySnapshot(),place:leaf.uid).first)
        var later = source; later.strokes.append(.init(tool:"pen",color:"red",size:8,points:[[100,100,0.5],[200,120,0.5]]))
        _ = try actions.writeLeaf(leaf,page:page,baseline:first,drawing:later)
        let losing = WritingPiece(placeKind:"leaf",placeUID:leaf.uid,anchor:leaf.anchor,space:"future-space",elements:[],noteUID:note.uid,sourceRecordUID:"leaf-revision/losing-step",device:"")
        losing.sessionUID = sermon.uid; losing.pageUID = "unsupported-losing-page"; actions.context.insert(losing); try actions.context.save()
        XCTAssertNil(actions.placeBringBackPlan(leaf.uid,moment:moment).0.refusal)
        XCTAssertEqual(History.leafPages(actions.historySnapshot(),place:leaf.uid,at:moment.at,through:moment.id).first?.1,source)
        XCTAssertEqual(WritingLeaves.bounds(source),CGRect(x:1198,y:38,width:54,height:34))
    }

    func testSermonHistoryKeepsFrozenOrderWithoutRevisionsAndHonoursContributorTrash() throws {
        let sermon = try actions.startSermon()
        func saved(_ x: Double, _ width: Int) throws -> Drawing {
            try actions.saveDrawing(.init(width:width,height:700,paper:"grid",strokes:[.init(tool:"pen",color:"blue",size:4,points:[[x,40,0.5],[x+50,70,0.7]])]))
        }
        let a = try saved(100,1300), b = try saved(1700,2600), c = try saved(3300,3900)
        let note = try actions.addPage(to:sermon,body:DrawingFormat.reference(a.uid)+"\n"+DrawingFormat.reference(b.uid))
        _ = try actions.edit(note,from:actions.current(note),body:DrawingFormat.reference(b.uid)+"\n"+DrawingFormat.reference(a.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let sibling = try actions.addPage(to:sermon,body:DrawingFormat.reference(c.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(sibling))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let reordered = actions.leafPages(leaf)
        XCTAssertEqual(reordered.map { $0.1.width },[2600,1300,3900])
        let page = reordered[0].0
        var touched = reordered[0].1
        let native = DrawingData.Stroke(tool:"pen",color:"red",size:8,points:[[100,100,0.5],[200,120,0.7]])
        touched.strokes.append(native)
        _ = try actions.writeLeaf(leaf,page:page,baseline:actions.leafElements(leaf,page:page),drawing:touched)
        let expected = actions.leafPages(leaf)
        for revision in actions.fetch(NoteRevision.self) { actions.context.delete(revision) }
        try actions.context.save()
        let beforeTrash = Date.now
        try actions.trash(note)
        let data = actions.historySnapshot()
        let before = History.leafPages(data,place:leaf.uid,at:beforeTrash)
        XCTAssertEqual(before.map(\.0),expected.map(\.0)); XCTAssertEqual(before.map(\.1),expected.map(\.1))
        let after = History.leafPages(data,place:leaf.uid,at:.now.addingTimeInterval(1))
        XCTAssertEqual(after.map(\.1),actions.leafPages(leaf).map(\.1))
        let surviving = try XCTUnwrap(after.first { $0.0 == page }?.1)
        XCTAssertEqual(surviving.width,2600); XCTAssertEqual(surviving.paper,"grid")
        XCTAssertEqual(surviving.strokes,[native])
        XCTAssertEqual(WritingLeaves.bounds(surviving),WritingLeaves.bounds(.init(width:2600,height:700,paper:"grid",strokes:[native])))
        XCTAssertEqual(History.placeState(data,place:leaf.uid,at:.now.addingTimeInterval(1)).map(\.id),actions.leafElements(leaf).map(\.id))
    }

    func testFrozenSermonDropKeepsItsOwnerWithoutSourceRevisionsOrDrawings() throws {
        let sermon = try actions.startSermon()
        let stroke = DrawingData.Stroke(tool:"pen",color:"blue",size:4,points:[[1200,40,0.5],[1250,70,0.7]])
        let drawing = try actions.saveDrawing(.init(width:1300,height:700,paper:"grid",strokes:[stroke]))
        let dropped = try actions.addPage(to:sermon,body:DrawingFormat.reference(drawing.uid))
        _ = try actions.edit(dropped,from:actions.current(dropped),body:"Drawing link removed before first move")
        XCTAssertTrue(try actions.moveNoteHandwriting(dropped))
        let siblingDrawing = try actions.saveDrawing(.init(width:2600,height:900,paper:"lined",strokes:[stroke]))
        let sibling = try actions.addPage(to:sermon,body:DrawingFormat.reference(siblingDrawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(sibling))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let expected = actions.leafPages(leaf).map(\.1)
        XCTAssertEqual(expected.count,1); XCTAssertEqual(expected.first?.width,2600)
        for revision in actions.fetch(NoteRevision.self) { actions.context.delete(revision) }
        for drawing in actions.fetch(Drawing.self) { actions.context.delete(drawing) }
        try actions.context.save(); LeafMigrationCache.of(actions.context).replays.removeAll()
        XCTAssertEqual(actions.leafPages(leaf).map(\.1),expected)
        XCTAssertEqual(actions.leafElements(leaf).count,1)
        let history = History.leafPages(actions.historySnapshot(),place:leaf.uid,at:.now.addingTimeInterval(1))
        XCTAssertEqual(history.map(\.1),expected)
        XCTAssertEqual(history.first.map { WritingLeaves.bounds($0.1) },expected.first.map(WritingLeaves.bounds))
    }

    func testSharedSermonCoverageElectsEachContributorAndKeepsItsRemovals() throws {
        let sermon = try actions.startSermon()
        var notes: [Note] = []
        for x in [10.0, 400.0] {
            let strokes = [x,x+100].map { DrawingData.Stroke(tool:"pen",color:"ink",size:4,points:[[$0,40,0.5],[$0+50,60,0.7]]) }
            let original = try actions.saveDrawing(.init(width:1300,height:700,paper:"grid",strokes:strokes))
            let note = try actions.addPage(to:sermon,body:DrawingFormat.reference(original.uid))
            let next = try actions.saveDrawing(.init(width:2600,height:900,paper:"lined",strokes:Array(strokes.suffix(1))))
            _ = try actions.edit(note,from:actions.current(note),body:DrawingFormat.reference(next.uid))
            XCTAssertTrue(try actions.moveNoteHandwriting(note)); notes.append(note)
        }
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let expected = actions.leafPages(leaf).map(\.1)
        XCTAssertEqual(expected.count,2)
        XCTAssertTrue(expected.allSatisfy { $0.width == 2600 && $0.strokes.count == 1 })
        // Competing longer first-move snapshots lose independently for each source note.
        for note in notes {
            let elected = try XCTUnwrap(actions.leafMoveSnapshot(note.uid))
            var loser = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(elected.json.utf8)) as? [String:Any])
            var revisions = try XCTUnwrap(loser["revisions"] as? [String:String]); revisions["losing-"+note.uid] = "fingerprint"; loser["revisions"] = revisions
            let raw = String(decoding:try JSONSerialization.data(withJSONObject:loser,options:.sortedKeys),as:UTF8.self)
            let snapshot = try XCTUnwrap(LeafMoveSnapshot.read(raw))
            let marker = WritingPiece(uid:snapshot.uid(note.uid),placeKind:"leaf",placeUID:leaf.uid,anchor:leaf.anchor,space:"drawing-1000",elements:[],noteUID:note.uid,sourceRecordUID:"leaf-moved/"+note.uid,device:"")
            marker.sessionUID = sermon.uid; marker.leafMoveJSON = raw; actions.context.insert(marker)
            let bad = WritingElement.make(DrawingData.Stroke(tool:"pen",color:"red",size:8,points:[[2000,100,0.5],[2200,120,0.5]]),kind:"stroke",id:"losing/"+note.uid)
            let piece = WritingPiece(uid:WritingRule.contentUID(["leaf-piece",note.uid,"losing-"+note.uid,"bad",bad.id]),placeKind:"leaf",placeUID:leaf.uid,anchor:leaf.anchor,space:"drawing-1000",elements:[bad],noteUID:note.uid,sourceRecordUID:"leaf-revision/losing-"+note.uid,device:"")
            piece.sessionUID = sermon.uid; piece.pageUID = "bad"; actions.context.insert(piece)
            actions.context.insert(WritingChange(placeUID:leaf.uid,action:"remove",elementIDs:actions.leafElements(leaf).map(\.id),sourceRecordUID:"leaf-revision/losing-"+note.uid,device:""))
        }
        try actions.context.save()
        LeafMigrationCache.of(actions.context).replays.removeAll()
        XCTAssertEqual(actions.leafPages(leaf).map(\.1),expected)
        XCTAssertEqual(History.leafPages(actions.historySnapshot(),place:leaf.uid,at:.now.addingTimeInterval(1)).map(\.1),expected)
        let data = try StudyExport.data(actions.context)
        let fresh = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        _ = try WebImport.run(data,context:fresh.mainContext,library:library,mode:.verifiedFreshRestore)
        let back = StudyActions(context:fresh.mainContext)
        for drawing in back.fetch(Drawing.self) { fresh.mainContext.delete(drawing) }
        try fresh.mainContext.save()
        XCTAssertEqual(back.leafPages(try XCTUnwrap(back.leaf(leaf.uid))).map(\.1),expected,"frozen pages need neither legacy assets nor a replay cache")
        XCTAssertEqual(notes.map { back.handwritingPages(back.note($0.uid)!).first?.1.width },[2600,2600])
        XCTAssertEqual(expected.map(WritingLeaves.bounds),back.leafPages(try XCTUnwrap(back.leaf(leaf.uid))).map { WritingLeaves.bounds($0.1) })
    }

    func testContinuationTouchupKeepsItsDropAndOriginalGeometry() throws {
        let sermon = try actions.startSermon(), a = try anchor(2)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: a)
        let leaf = try actions.writeSermonLeaf(sermon, drop: drop.uid, anchor: a,
            stroke: .init(tool: "pen", color: "ink", size: 4, points: [[70, 5990, 0.5], [80, 6010, 0.7]]))
        let child = try XCTUnwrap(actions.leafPageGeometries(leaf).first { $0.value.continuationOf == drop.uid }?.key)
        let before = actions.writingPieces(place: leaf.uid).map { ($0.uid, $0.elements) }
        _ = try actions.writeSermonLeaf(sermon, drop: child, anchor: a,
            stroke: .init(tool: "pen", color: "blue", size: 8, points: [[100, 20, 0.5], [200, 40, 0.5]]))
        XCTAssertEqual(actions.leafPageGeometries(leaf)[child]?.continuationOf, drop.uid)
        XCTAssertEqual(try XCTUnwrap(actions.sermonStretches(sermon).first).pages.map(\.uid), [drop.uid, child])
        for (id, bytes) in before { XCTAssertEqual(actions.writingPieces(place: leaf.uid).first { $0.uid == id }?.elements, bytes) }
        let page = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == child }?.1)
        XCTAssertEqual(page.width, 1000)
        XCTAssertEqual(page.strokes.last?.size, 8)
        XCTAssertEqual(page.strokes.last?.points.last, [200, 40, 0.5])
    }

    // MARK: Review round 6: a stroke its place can't keep never jams the save queue.

    func scrollLayout(_ sermon: SermonSession, width: CGFloat) -> SermonScrollBoardLayout {
        let layout = SermonScrollBoardLayout(); layout.prepare(model: model, sermon: sermon, width: width, dark: false); return layout
    }
    /// The kept-aside pages of a sermon's leaf: each stroke whole, plus the line saying why.
    func keptAside(_ leaf: WritingLeaf) -> [(String, DrawingData)] { actions.leafPages(leaf).filter { $0.0.hasPrefix("kept/") } }
    /// The same shape (every point's offset from the first, scaled by `factor`), to the format's 0.1.
    func assertSameShape(_ kept: DrawingData.Stroke, _ written: DrawingData.Stroke, factor: Double = 1, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(kept.points.count, written.points.count, file: file, line: line)
        guard let k0 = kept.points.first, let w0 = written.points.first else { return XCTFail("no points", file: file, line: line) }
        for (k, w) in zip(kept.points, written.points) {
            XCTAssertEqual(k[0] - k0[0], (w[0] - w0[0]) * factor, accuracy: 0.11, file: file, line: line)
            XCTAssertEqual(k[1] - k0[1], (w[1] - w0[1]) * factor, accuracy: 0.11, file: file, line: line)
        }
    }
    /// The stroke past the edge is kept whole on a page of its own in the same leaf and stretch,
    /// and the valid stroke queued after it is saved where it was written.
    func assertBothKept(_ sermon: SermonSession, outside: SermonScrollStroke, inside: SermonScrollStroke,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [outside, inside]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused", file: file, line: line)
        XCTAssertTrue(input.pending.isEmpty, "the queue is jammed", file: file, line: line)
        let leaf = try XCTUnwrap(actions.leaf(outside.leafUID ?? SermonScroll.leafUID(sermon.uid, anchor: outside.anchor)), file: file, line: line)
        let page = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == inside.page }?.1, file: file, line: line)
        let rounded = try DrawingFormat.checked(.init(width: 1000, height: DrawingFormat.maxHeight, paper: "plain", strokes: [inside.stroke])).strokes
        XCTAssertEqual(page.strokes, rounded, "the later stroke is saved exactly where it was written (the format's 0.1)", file: file, line: line)
        let kept = keptAside(leaf)
        XCTAssertEqual(kept.count, 1, file: file, line: line)
        let aside = try XCTUnwrap(kept.first?.1, file: file, line: line)
        XCTAssertEqual(aside.strokes.count, 1, file: file, line: line)
        assertSameShape(try XCTUnwrap(aside.strokes.first, file: file, line: line), outside.stroke, file: file, line: line)
        XCTAssertEqual(aside.texts.count, 1, "a visible line says why it is there", file: file, line: line)
        XCTAssertFalse(aside.texts.first?.text.isEmpty ?? true, file: file, line: line)
        // In the stretch it was written in, so it shows on the scroll beside its writing.
        let stretch = try XCTUnwrap(actions.sermonStretches(sermon).first { $0.uid == inside.page || $0.pages.contains { $0.uid == inside.page } }, file: file, line: line)
        XCTAssertTrue(stretch.pages.contains { $0.uid == kept[0].0 }, file: file, line: line)
        // Retry after a crash that left the checkpoint: nothing is written twice.
        let count = actions.writingPieces(place: leaf.uid).count
        input.pending = [outside, inside]
        XCTAssertTrue(input.flush(), file: file, line: line)
        XCTAssertEqual(actions.writingPieces(place: leaf.uid).count, count, file: file, line: line)
    }

    func testStrokeIntoTheScrollsLeftMarginIsKeptAsideAndLaterStrokesSave() throws {
        let sermon = try actions.startSermon()
        let layout = scrollLayout(sermon, width: 800)
        let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.page == "start" })
        let y = gap.frame.minY + 30
        let begun = try XCTUnwrap(layout.target(CGPoint(x: gap.frame.minX + 50, y: y), model: model, session: sermon.uid))
        XCTAssertFalse(begun.0.words)
        let outside = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: [[10, y, 0.5], [60, y + 12, 0.6], [90, y + 4, 0.7]]), captured: begun)
        let inside = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "blue", size: 2, points: [[100, y, 0.5], [200, y + 10, 0.6]]), captured: begun)
        XCTAssertLessThan(try XCTUnwrap(outside.stroke.points.first?[0]), 0, "the fixture reproduces a negative x")
        try assertBothKept(sermon, outside: outside, inside: inside)
    }

    func testMacDragPastTheScrollsRightEdgeIsKeptAsideAndLaterStrokesSave() throws {
        let sermon = try actions.startSermon()
        let layout = scrollLayout(sermon, width: 800)
        let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.page == "start" })
        let y = gap.frame.minY + 30, x = gap.frame.maxX
        let begun = try XCTUnwrap(layout.target(CGPoint(x: x - 80, y: y), model: model, session: sermon.uid))
        let outside = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: [[x - 80, y, 0.5], [x + 10, y + 8, 0.5]]), captured: begun)
        let inside = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "blue", size: 2, points: [[100, y, 0.5], [200, y + 10, 0.6]]), captured: begun)
        XCTAssertGreaterThan(try XCTUnwrap(outside.stroke.points.last?[0]), 1000, "the fixture reproduces x above the page")
        try assertBothKept(sermon, outside: outside, inside: inside)
    }

    func testAscenderIntoTheVerseAboveIsKeptAndLaterStrokesSave() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let layout = scrollLayout(sermon, width: 800)
        let verse = try XCTUnwrap(layout.blocks.first { $0.text != nil && $0.anchor?.start == 1 })
        let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.frame.minY >= verse.frame.maxY - 0.5 })
        let x = gap.frame.minX + 120
        let top = CGPoint(x: x, y: verse.frame.maxY - 2)
        XCTAssertNil(layout.target(top, model: model, session: sermon.uid), "the ascender's top is in the verse block's padding")
        let begun = try XCTUnwrap(layout.target(CGPoint(x: x, y: gap.frame.minY + 20), model: model, session: sermon.uid))
        XCTAssertFalse(begun.0.words)
        let raw = DrawingData.Stroke(tool: "pen", color: "red", size: 2, points: [[x, gap.frame.minY + 20, 0.5], [top.x, top.y, 0.5], [x + 14, gap.frame.minY + 26, 0.5]])
        let later = DrawingData.Stroke(tool: "pen", color: "blue", size: 2, points: [[x + 40, gap.frame.minY + 10, 0.5], [x + 90, gap.frame.minY + 18, 0.5]])
        // As `finish` and `pencil` captured it before the fix (the gap where it began): kept aside.
        let outside = SermonScrollBoardLayout.normalized(raw, captured: begun)
        XCTAssertLessThan(try XCTUnwrap(outside.stroke.points.map { $0[1] }.min()), 0, "the fixture reproduces a negative y")
        try assertBothKept(sermon, outside: outside, inside: SermonScrollBoardLayout.normalized(later, captured: begun))
        // Routed by its whole path, as N3's `destination`: ink on the verse it reaches, never clamped.
        let routed = layout.route(top: top, bounds: SermonScrollBoardLayout.bounds(raw.points), begun: begun, model: model, session: sermon.uid)
        XCTAssertTrue(routed.0.words, "a path leaving its writing block is ink on the printed words")
        XCTAssertEqual(routed.0.anchor?.start, 1)
        XCTAssertTrue(routed.1.frame.intersects(SermonScrollBoardLayout.bounds(raw.points).insetBy(dx: -CGFloat(model.fontSize) * 3, dy: -CGFloat(model.fontSize) * 3)),
                      "routed ink is anchored to a verse beside the stroke")
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [SermonScrollBoardLayout.normalized(raw, captured: routed), SermonScrollBoardLayout.normalized(later, captured: begun)]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused"); XCTAssertTrue(input.pending.isEmpty)
        let ink = try XCTUnwrap(actions.inks(book: "Example", chapter: 1).first)
        XCTAssertEqual(ink.start, 1); XCTAssertEqual(actions.drawnStrokes(ink).first?.points.count, raw.points.count)
        XCTAssertEqual(actions.writingPieces(place: ink.uid).first?.sessionUID, sermon.uid)
    }

    func testPathsPastEitherEdgeRouteToTheNearestPrintedWordsAndInsidePathsStayInTheGap() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let layout = scrollLayout(sermon, width: 800)
        let verse = try XCTUnwrap(layout.blocks.first { $0.text != nil && $0.anchor?.start == 1 })
        let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.frame.minY >= verse.frame.maxY - 0.5 })
        let y = gap.frame.minY + 30
        let strokes: [[[Double]]] = [[[gap.frame.minX + 30, y, 0.5], [10, y + 20, 0.5]],
                                     [[gap.frame.maxX - 30, y, 0.5], [gap.frame.maxX + 10, y + 20, 0.5]]]
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        for points in strokes {
            let start = CGPoint(x: points[0][0], y: points[0][1])
            let begun = try XCTUnwrap(layout.target(start, model: model, session: sermon.uid))
            let top = CGPoint(x: points[0][0], y: points.map { $0[1] }.min()!)
            let routed = layout.route(top: top, bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
            XCTAssertTrue(routed.0.words); XCTAssertEqual(routed.0.anchor?.start, 1)
            XCTAssertTrue(routed.1.frame.intersects(SermonScrollBoardLayout.bounds(points).insetBy(dx: -CGFloat(model.fontSize) * 3, dy: -CGFloat(model.fontSize) * 3)))
            input.pending.append(SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: points), captured: routed))
        }
        let inner: [[Double]] = [[gap.frame.minX + 30, y, 0.5], [gap.frame.maxX - 30, y + 20, 0.5]]
        let begun = try XCTUnwrap(layout.target(CGPoint(x: inner[0][0], y: y), model: model, session: sermon.uid))
        let stays = layout.route(top: CGPoint(x: inner[0][0], y: y), bounds: SermonScrollBoardLayout.bounds(inner), begun: begun, model: model, session: sermon.uid)
        XCTAssertFalse(stays.0.words, "a path wholly inside the gap is the gap's writing")
        input.pending.append(SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "ink", size: 2, points: inner), captured: stays))
        XCTAssertTrue(input.flush(), input.problem ?? "save refused"); XCTAssertTrue(input.pending.isEmpty)
        XCTAssertEqual(actions.inks(book: "Example", chapter: 1).count, 2)
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: verse.anchor)))
        XCTAssertEqual(actions.leafPages(leaf).flatMap(\.1.strokes).count, 1)
        XCTAssertTrue(keptAside(leaf).isEmpty)
    }

    func testPenWidthsOutsideThePagesRangeAreKeptAsideNotClamped() throws {
        // The iPhone's narrow scroll makes a wide pen wider than 60 units; a wide Mac window makes
        // a fine pen finer than 1. Neither may jam the queue or be clamped where it was written.
        // (Since the column cap, a fine pen never maps below 1 unit; the finer branch stays as defence.)
        for (width, size) in [(CGFloat(402), 24.0)] {
            let sermon = try actions.startSermon()
            let layout = scrollLayout(sermon, width: width)
            let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.page == "start" })
            let y = gap.frame.minY + 30, x = gap.frame.minX + 40
            let begun = try XCTUnwrap(layout.target(CGPoint(x: x, y: y), model: model, session: sermon.uid))
            let odd = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: size, points: [[x, y, 0.5], [x + 60, y + 10, 0.5]]), captured: begun)
            let fine = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "blue", size: 4, points: [[x + 100, y, 0.5], [x + 150, y + 10, 0.5]]), captured: begun)
            XCTAssertFalse((1...60).contains(odd.stroke.size), "the fixture reproduces a size outside the format")
            let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
            input.pending = [odd, fine]
            XCTAssertTrue(input.flush(), input.problem ?? "save refused"); XCTAssertTrue(input.pending.isEmpty)
            let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
            XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "start" }?.1.strokes.count, 1)
            let (_, aside) = try XCTUnwrap(keptAside(leaf).first)
            let kept = try XCTUnwrap(aside.strokes.first)
            let factor = Double(aside.width) / 1000
            if odd.stroke.size < 1 {
                // A finer line keeps its look on a wider page: the same size and shape when drawn.
                XCTAssertEqual(kept.size / factor, odd.stroke.size, accuracy: 0.05)
                assertSameShape(kept, odd.stroke, factor: factor)
            } else {
                XCTAssertEqual(kept.size, 60); assertSameShape(kept, odd.stroke)
                XCTAssertTrue(aside.texts.first?.text.contains("wide") == true, aside.texts.first?.text ?? "no line")
            }
        }
    }

    func testThinnestPenOnAWideScrollIsWrittenNormallyInItsCentredColumn() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let layout = scrollLayout(sermon, width: 2400)
        // One centred column for printed verses, gaps and pages alike, at most 1000 points wide.
        XCTAssertFalse(layout.blocks.isEmpty)
        for block in layout.blocks {
            XCTAssertEqual(block.frame.width, SermonScrollBoardLayout.maxColumn)
            XCTAssertEqual(block.frame.minX, 700)
        }
        let verse = try XCTUnwrap(layout.blocks.first { $0.text != nil })
        let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.frame.minY >= verse.frame.maxY - 0.5 })
        let y = gap.frame.minY + 30, x = gap.frame.minX + 60
        let points: [[Double]] = [[x, y, 0.5], [x + 80, y + 12, 0.5]]
        let begun = try XCTUnwrap(layout.target(CGPoint(x: x, y: y), model: model, session: sermon.uid))
        let routed = layout.route(top: CGPoint(x: x, y: y), bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
        XCTAssertFalse(routed.0.words)
        let stroke = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "ink", size: 1, points: points), captured: routed)
        XCTAssertEqual(stroke.stroke.size, 1, accuracy: 0.0001)
        XCTAssertNil(SermonScrollKeep.problem(stroke))
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [stroke]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: verse.anchor)))
        let saved = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == "start" }?.1)
        XCTAssertEqual(saved.strokes.count, 1); XCTAssertEqual(saved.strokes.first?.size, 1)
        XCTAssertEqual(saved.strokes.first?.points.first?[0] ?? 0, 60, accuracy: 0.11, "where it was written in its block")
        XCTAssertTrue(keptAside(leaf).isEmpty, "a thin pen on a wide window is ordinary writing")
    }

    // MARK: Review round 7

    func testMarginStrokeFarDownALongStartPageIsKeptAsideInItsOwnStretchNotInk() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        // The start writing hangs under the main passage's first verse, about 2000 points tall here.
        let leaf = try actions.writeSermonLeaf(sermon, drop: "start", anchor: nil,
            stroke: .init(tool: "pen", color: "ink", size: 4, points: [[100, 40, 0.5], [200, 2500, 0.5]]))
        let layout = scrollLayout(sermon, width: 800)
        let page = try XCTUnwrap(layout.blocks.first { $0.leaf == leaf.uid && $0.page == "start" && $0.drawing != nil })
        XCTAssertGreaterThan(page.frame.height, 1600)
        let y = page.frame.minY + 1500
        let points: [[Double]] = [[page.frame.maxX - 30, y, 0.5], [page.frame.maxX + 10, y + 12, 0.5]]
        let begun = try XCTUnwrap(layout.target(CGPoint(x: points[0][0], y: y), model: model, session: sermon.uid))
        XCTAssertFalse(begun.0.words)
        let routed = layout.route(top: CGPoint(x: points[0][0], y: y), bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
        XCTAssertFalse(routed.0.words, "ink 80 ems from its word would be drawn where no cell shows it")
        XCTAssertEqual(routed.1.id, page.id)
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: points), captured: routed)]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused"); XCTAssertTrue(input.pending.isEmpty)
        XCTAssertTrue(actions.inks(book: "Example", chapter: 1).isEmpty)
        let kept = try XCTUnwrap(keptAside(leaf).first)
        XCTAssertEqual(SermonScrollKeep.writtenOn(kept.0), "start")
        XCTAssertTrue(try XCTUnwrap(actions.sermonStretches(sermon).first { $0.uid == "start" }).pages.contains { $0.uid == kept.0 })
        // Undo takes the stroke and, as it was the page's only stroke, the page's line with it.
        input.undo()
        XCTAssertTrue(keptAside(leaf).flatMap { $0.1.texts + [] }.isEmpty && keptAside(leaf).flatMap(\.1.strokes).isEmpty,
                      "no 'Kept aside' line is left on an empty page")
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "start" }?.1.strokes.count, 1, "the earlier writing stays")
        // Round 8: placed just under its line, not at the height written (no mostly blank page) ...
        let top = try XCTUnwrap(kept.1.strokes.first?.points.map { $0[1] }.min())
        XCTAssertEqual(top, SermonScrollKeep.band, accuracy: 0.11)
        XCTAssertLessThan(kept.1.height, 400)
        // ... and a later stroke kept on the page whose line Undo took gets its line again.
        var again = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: points), captured: routed)
        again.uid = UUID().uuidString.lowercased()
        input.pending = [again]; XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let back = try XCTUnwrap(keptAside(leaf).first { $0.0 == kept.0 }?.1)
        XCTAssertEqual(back.strokes.count, 1); XCTAssertEqual(back.texts.count, 1, "the line is shown again")
    }

    func testAStrokeWrittenOneWayIsNeverWrittenAgainAnother() throws {
        let sermon = try actions.startSermon()
        let layout = scrollLayout(sermon, width: 800)
        let gap = try XCTUnwrap(layout.blocks.first { $0.drawing != nil && $0.page == "start" })
        let y = gap.frame.minY + 30
        let begun = try XCTUnwrap(layout.target(CGPoint(x: gap.frame.minX + 50, y: y), model: model, session: sermon.uid))
        let outside = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: [[10, y, 0.5], [60, y + 12, 0.6]]), captured: begun)
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [outside]; XCTAssertTrue(input.flush())
        // The same stroke recovered under a build whose checks would keep it in place.
        var same = SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: [[100, y, 0.5], [160, y + 12, 0.6]]), captured: begun)
        same.uid = outside.uid
        input.pending = [same]; XCTAssertTrue(input.flush())
        XCTAssertTrue(actions.fetch(WritingPiece.self).filter { $0.sourceRecordUID == "sermon-lift/" + outside.uid }.isEmpty)
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        XCTAssertNil(actions.leafPages(leaf).first { $0.0 == "start" })
        _ = try actions.writeSermonLeaf(sermon, drop: "start", anchor: nil, stroke: same.stroke, uid: outside.uid)
        XCTAssertTrue(actions.fetch(WritingPiece.self).filter { $0.sourceRecordUID == "sermon-lift/" + outside.uid }.isEmpty)
    }

    func testAKeptAsideWordsStrokeMakesTheVersesLeafWithTheWholeVerseAnchor() throws {
        let sermon = try actions.startSermon()
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let word = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 8, endOffset: 14)
        let whole = try anchor(2)
        let far = SermonScrollStroke(session: sermon.uid, page: "start", anchor: word, words: true,
            stroke: .init(tool: "pen", color: "red", size: 0.1, points: [[0, 0, 0.5], [600, 2, 0.5]]))
        XCTAssertNotNil(SermonScrollKeep.problem(far), "600 ems is more than word ink keeps")
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [far]; XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: whole)))
        XCTAssertNotEqual(word.quote, whole.quote)
        XCTAssertEqual(leaf.quote, whole.quote, "the verse leaf gap writing makes, not the word's"); XCTAssertEqual(leaf.anchor.endOffset, whole.endOffset)
        XCTAssertEqual(keptAside(leaf).count, 1)
    }

    // MARK: Review round 8

    func testVerseInkDrawsAboveEveryCellAndTheGapsEraserTakesIt() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        let board = SermonScrollBoard(frame: .zero)
        board.configure(model, sermon.uid, input, 800, false)
        let verse = try XCTUnwrap(board.layout.blocks.first { $0.text != nil && $0.anchor?.start == 1 })
        let gap = try XCTUnwrap(board.layout.blocks.first { $0.drawing != nil && $0.frame.minY >= verse.frame.maxY - 0.5 })
        let y = gap.frame.minY + 20
        let points: [[Double]] = [[gap.frame.maxX - 60, y, 0.5], [gap.frame.maxX - 30, y + 10, 0.5], [gap.frame.maxX + 10, y + 20, 0.5]]
        let begun = try XCTUnwrap(board.layout.target(CGPoint(x: points[0][0], y: y), model: model, session: sermon.uid))
        let routed = board.layout.route(top: CGPoint(x: points[0][0], y: y), bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
        XCTAssertTrue(routed.0.words)
        input.pending = [SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: points), captured: routed)]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let ink = try XCTUnwrap(actions.inks(book: "Example", chapter: 1).first)
        board.configure(model, sermon.uid, input, 800, false)
        // Drawn by the one overlay, which sits above every cell (the gap's paper can't cover it).
        let overlayAt = try XCTUnwrap(board.subviews.firstIndex { $0 === board.inkOverlay })
        XCTAssertTrue(board.subviews[overlayAt...].allSatisfy { !($0 is SermonScrollCell) }, "the ink overlay is above every cell")
        let drawn = board.inkOverlay.drawn.values.flatMap { $0.flatMap(\.stroke.points) }
        for point in points where point[0] <= gap.frame.maxX {
            XCTAssertTrue(drawn.contains { abs($0[0] - point[0]) < 1 && abs($0[1] - point[1]) < 1 },
                          "ink written at \(point) inside the gap is drawn there")
        }
        // The eraser in the gap reaches it through verse 1's geometry.
        input.erasing = true
        let at = CGPoint(x: points[0][0], y: points[0][1])
        board.begin(at)
        board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[at.x, at.y, 0.5]]))
        XCTAssertTrue(actions.drawnStrokes(ink).isEmpty, "erased where it is drawn")
        board.configure(model, sermon.uid, input, 800, false)
        XCTAssertTrue(board.inkOverlay.drawn.isEmpty)
    }

    func testCircleRoundAFirstLineWordStaysInkOnThatVerse() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: 2))
        let layout = scrollLayout(sermon, width: 800)
        let verse2 = try XCTUnwrap(layout.blocks.first { $0.text != nil && $0.anchor?.start == 2 })
        let word = try XCTUnwrap(verse2.geometry?.place(verse: 2, offset: 8))
        let start = CGPoint(x: word.origin.x + 5, y: word.origin.y + word.em * 0.5)
        let begun = try XCTUnwrap(layout.target(start, model: model, session: sermon.uid))
        XCTAssertTrue(begun.0.words, "begun on verse 2's words")
        let top = CGPoint(x: start.x + 25, y: verse2.frame.minY - 4)
        let points: [[Double]] = [[start.x, start.y, 0.5], [top.x, top.y, 0.5], [start.x + 50, start.y, 0.5], [start.x + 25, start.y + word.em * 0.7, 0.5], [start.x, start.y, 0.5]]
        XCTAssertEqual(layout.target(top, model: model, session: sermon.uid)?.0.words, false, "the circle's top rises into the gap above")
        let routed = layout.route(top: top, bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
        XCTAssertTrue(routed.0.words); XCTAssertEqual(routed.0.anchor?.start, 2)
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: points), captured: routed)]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let verse1 = try XCTUnwrap(layout.blocks.first { $0.text != nil && $0.anchor?.start == 1 })
        XCTAssertTrue(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: verse1.anchor)).map { actions.leafPages($0).isEmpty } ?? true,
                      "nothing went into verse 1's leaf")
        XCTAssertEqual(actions.inks(book: "Example", chapter: 1).map(\.start), [2])
        let again = scrollLayout(sermon, width: 800)
        XCTAssertEqual(try XCTUnwrap(again.blocks.first { $0.text != nil && $0.anchor?.start == 2 }).frame.minY, verse2.frame.minY, "verse 2 hasn't moved")
    }

    func testAStrokeKeptAsideFromAMovedSermonPageShowsInThatNotesPages() throws {
        let sermon = try actions.startSermon()
        let original = DrawingData(width: 1000, height: 700, paper: "plain", strokes: [.init(tool: "pen", color: "blue", size: 4, points: [[100, 40, 0.5], [200, 60, 0.7]])])
        let drawing = try actions.saveDrawing(original)
        let note = try actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let page = try XCTUnwrap(actions.handwritingPages(note).first?.0)
        let stroke = try captured(SermonScrollStroke(session: sermon.uid, page: page, anchor: nil, words: false,
            stroke: .init(tool: "pen", color: "red", size: 4, points: [[-20, 100, 0.5], [80, 120, 0.5]])), leaf: leaf, geometry: .init(original))
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        input.pending = [stroke]; XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let pages = actions.handwritingPages(note).map(\.0)
        XCTAssertTrue(pages.contains { $0.hasPrefix("kept/") && SermonScrollKeep.writtenOn($0) == page }, "\(pages)")
        XCTAssertTrue(actions.notePages(note).contains { $0.0.hasPrefix("kept/") })
    }

    // MARK: Review round 9

    func testStrokesKeptOnOnePageStackInOrderAndEraseApart() throws {
        let sermon = try actions.startSermon()   // no main passage: nothing to be ink on
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        let board = SermonScrollBoard(frame: .zero)
        board.configure(model, sermon.uid, input, 800, false)
        let gap = try XCTUnwrap(board.layout.blocks.first { $0.drawing != nil && $0.page == "start" })
        let y = gap.frame.minY + 30
        func past(_ y: Double, _ color: String) throws -> SermonScrollStroke {
            let points: [[Double]] = [[gap.frame.maxX - 80, y, 0.5], [gap.frame.maxX + 10, y + 8, 0.5]]
            let begun = try XCTUnwrap(board.layout.target(CGPoint(x: points[0][0], y: y), model: model, session: sermon.uid))
            let routed = board.layout.route(top: CGPoint(x: points[0][0], y: y), bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
            XCTAssertFalse(routed.0.words)
            return SermonScrollBoardLayout.normalized(.init(tool: "pen", color: color, size: 2, points: points), captured: routed)
        }
        input.pending = [try past(y, "red"), try past(y + 100, "blue")]
        XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let (keptPage, page) = try XCTUnwrap(keptAside(leaf).first)
        XCTAssertEqual(keptAside(leaf).count, 1, "kept together on one page")
        let first = try XCTUnwrap(page.strokes.first { $0.color == "red" }), second = try XCTUnwrap(page.strokes.first { $0.color == "blue" })
        XCTAssertGreaterThan(second.points.map { $0[1] }.min()!, first.points.map { $0[1] }.max()!, "the second sits below the first")
        // Erasing the first leaves the second.
        board.configure(model, sermon.uid, input, 800, false)
        let block = try XCTUnwrap(board.layout.blocks.first { $0.page == keptPage })
        let k = Double(block.frame.width) / Double(block.drawing?.width ?? 1000)
        let at = CGPoint(x: block.frame.minX + first.points[0][0] * k, y: block.frame.minY + first.points[0][1] * k)
        input.erasing = true
        board.begin(at); board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[at.x, at.y, 0.5]]))
        XCTAssertEqual(keptAside(leaf).first { $0.0 == keptPage }?.1.strokes.map(\.color), ["blue"])
    }

    func testTallCircleReachingTheVerseAboveStaysInkOnItsOwnVerse() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: 2))
        let layout = scrollLayout(sermon, width: 402)   // the iPhone, where the gap is small
        let verse1 = try XCTUnwrap(layout.blocks.first { $0.text != nil && $0.anchor?.start == 1 })
        let verse2 = try XCTUnwrap(layout.blocks.first { $0.text != nil && $0.anchor?.start == 2 })
        let word = try XCTUnwrap(verse2.geometry?.place(verse: 2, offset: 8))
        let start = CGPoint(x: word.origin.x + 5, y: word.origin.y + word.em * 0.5)
        let begun = try XCTUnwrap(layout.target(start, model: model, session: sermon.uid))
        XCTAssertTrue(begun.0.words); XCTAssertEqual(begun.0.anchor?.start, 2)
        let above = try XCTUnwrap(verse1.geometry?.place(verse: 1, offset: 2))
        let lastLine = verse1.frame.maxY - 8 - above.em * 0.5
        let top = try XCTUnwrap([CGFloat(lastLine), above.origin.y + above.em * 0.5].map { CGPoint(x: start.x + 20, y: $0) }
            .first { layout.target($0, model: model, session: sermon.uid)?.0.words == true && layout.target($0, model: model, session: sermon.uid)?.0.anchor?.start == 1 })
        let points: [[Double]] = [[start.x, start.y, 0.5], [top.x, top.y, 0.5], [start.x + 40, start.y, 0.5], [start.x, start.y + word.em * 0.6, 0.5]]
        let routed = layout.route(top: top, bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
        XCTAssertTrue(routed.0.words); XCTAssertEqual(routed.0.anchor?.start, 2, "decided by the verse it began on")
    }

    func testOneEraserTouchIsOneUndoStep() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        let board = SermonScrollBoard(frame: .zero)
        board.configure(model, sermon.uid, input, 800, false)
        let verse = try XCTUnwrap(board.layout.blocks.first { $0.text != nil && $0.anchor?.start == 1 })
        let gap = try XCTUnwrap(board.layout.blocks.first { $0.drawing != nil && $0.frame.minY >= verse.frame.maxY - 0.5 })
        let y = gap.frame.minY + 20
        let inkPoints: [[Double]] = [[gap.frame.maxX - 60, y, 0.5], [gap.frame.maxX - 30, y + 10, 0.5], [gap.frame.maxX + 10, y + 20, 0.5]]
        let writing: [[Double]] = [[gap.frame.maxX - 100, y, 0.5], [gap.frame.maxX - 40, y + 2, 0.5]]
        for points in [inkPoints, writing] {
            let begun = try XCTUnwrap(board.layout.target(CGPoint(x: points[0][0], y: y), model: model, session: sermon.uid))
            let routed = board.layout.route(top: CGPoint(x: points[0][0], y: y), bounds: SermonScrollBoardLayout.bounds(points), begun: begun, model: model, session: sermon.uid)
            input.pending.append(SermonScrollBoardLayout.normalized(.init(tool: "pen", color: "red", size: 2, points: points), captured: routed))
        }
        XCTAssertTrue(input.flush(), input.problem ?? "save refused")
        let ink = try XCTUnwrap(actions.inks(book: "Example", chapter: 1).first)
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid, anchor: verse.anchor)))
        XCTAssertEqual(actions.leafElements(leaf).count, 1); XCTAssertEqual(actions.drawnStrokes(ink).count, 1)
        board.configure(model, sermon.uid, input, 800, false)
        let steps = input.undoSteps.count
        input.erasing = true
        let at = CGPoint(x: inkPoints[0][0], y: inkPoints[0][1])
        board.begin(at); board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[at.x, at.y, 0.5]]))
        XCTAssertTrue(actions.leafElements(leaf).isEmpty); XCTAssertTrue(actions.drawnStrokes(ink).isEmpty)
        XCTAssertEqual(input.undoSteps.count, steps + 1, "one touch, one undo step")
        input.undo()
        XCTAssertEqual(actions.leafElements(leaf).count, 1, "one Undo brings back the page's writing ...")
        XCTAssertEqual(actions.drawnStrokes(ink).count, 1, "... and the verse's ink")
    }

    func testInkOverlayKeepsBitmapsOnlyNearTheScreenAndDrawsTheSame() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        _ = try actions.writeSermonInk(sermon, drop: "start", anchor: anchor(1), strokes: [
            InkStroke(color: "red", width: 0.1, points: [[0, 0, 0.5], [3, 0.5, 0.5]], tool: "pen", dash: nil)])
        let input = SermonScrollInput(); input.model = model; input.session = sermon.uid
        let board = SermonScrollBoard(frame: .zero)
        board.configure(model, sermon.uid, input, 800, false)
        let drawn = board.inkOverlay.drawn
        XCTAssertEqual(drawn.count, 1); XCTAssertEqual(board.inkOverlay.layerIDs, Set(drawn.keys))
        board.inkOverlay.reveal(CGRect(x: 0, y: 100_000, width: 800, height: 900))
        XCTAssertTrue(board.inkOverlay.layerIDs.isEmpty, "no bitmap far from the screen")
        board.inkOverlay.reveal(CGRect(x: 0, y: 0, width: 800, height: 900))
        XCTAssertEqual(board.inkOverlay.layerIDs, Set(drawn.keys), "rebuilt as it comes near")
        XCTAssertEqual(board.inkOverlay.drawn, drawn, "the same drawing")
    }

    func testRecoveredQueueLoadsOnlyIntoItsOwnSermonsScroll() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n4-own-recovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try actions.startSermon(), second = try actions.startSermon()
        func stroke(_ sermon: SermonSession) -> SermonScrollStroke {
            .init(session: sermon.uid, page: "start", anchor: nil, words: false,
                  stroke: .init(tool: "pen", color: "blue", size: 4, points: [[20, 30, 0.5], [80, 50, 0.5]]))
        }
        let crashed = SermonScrollInput(); crashed.model = model; crashed.session = first.uid; crashed.recover(in: folder)
        crashed.pending = [stroke(first)]
        crashed.pendingText = .init(session: first.uid, page: "start", anchor: nil, x: 100, y: 200, text: "Not saved yet")
        // After a force quit, the next scroll opened is another sermon's: it takes none of it.
        let other = SermonScrollInput(); other.model = model; other.session = second.uid; other.recover(in: folder)
        XCTAssertTrue(other.pending.isEmpty); XCTAssertNil(other.pendingText); XCTAssertNil(other.problem)
        other.pending = [stroke(second)]
        XCTAssertTrue(other.flush(), other.problem ?? "save refused")
        XCTAssertNil(actions.leaf(SermonScroll.leafUID(first.uid)), "nothing of the first sermon was written from the second's scroll")
        // Its own scroll, opened later, still finds all of it (the second scroll's saves kept it).
        let own = SermonScrollInput(); own.model = model; own.session = first.uid; own.recover(in: folder)
        XCTAssertEqual(own.pending.map(\.session), [first.uid]); XCTAssertEqual(own.pendingText?.text, "Not saved yet")
        XCTAssertTrue(own.flush(), own.problem ?? "save refused")
        XCTAssertEqual(actions.leaf(SermonScroll.leafUID(first.uid)).map { actions.leafPages($0).flatMap(\.1.strokes).count }, 1)
    }

    // MARK: The pens over the page (decision 182)

    /// A sermon with a blank page, and a board on it.
    private func pensBoard() throws -> (SermonSession, SermonScrollBoard, SermonScrollInput) {
        let sermon = try actions.startSermon(), input = SermonScrollInput(), board = SermonScrollBoard()
        input.model = model; input.session = sermon.uid
        board.configure(model, sermon.uid, input, 800, false)
        return (sermon, board, input)
    }
    private func write(_ board: SermonScrollBoard, _ points: [[Double]], tool: String = "pen", color: String = "blue") {
        let first = CGPoint(x: points[0][0], y: points[0][1])
        board.begin(first)
        board.finish(.init(tool: tool, color: color, size: tool == "marker" ? 20 : 3, points: points))
    }
    private func writing(_ sermon: SermonSession) throws -> [DrawingData.Stroke] {
        actions.leaf(SermonScroll.leafUID(sermon.uid)).map { actions.leafPages($0).flatMap(\.1.strokes) } ?? []
    }

    func testTheEraserTakesAllItsPathCrossesNotOnlyWhereItBegan() throws {
        let (sermon, board, input) = try pensBoard()
        write(board, [[100, 60, 0.5], [300, 60, 0.5]]); write(board, [[100, 200, 0.5], [300, 200, 0.5]], color: "red"); write(board, [[500, 60, 0.5], [700, 60, 0.5]], color: "green")
        board.configure(model, sermon.uid, input, 800, false)
        XCTAssertEqual(try writing(sermon).count, 3)
        input.tool = .eraser; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: 200, y: 40))
        board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[200, 40, 0.5], [200, 120, 0.5], [200, 240, 0.5]]))
        XCTAssertEqual(try writing(sermon).map(\.color), ["green"], "both strokes it crossed, and not the one it didn't")
        let steps = input.undoSteps.count
        input.undo(); XCTAssertEqual(try writing(sermon).count, 3, "one Undo brings both back")
        XCTAssertEqual(input.undoSteps.count, steps - 1)
        input.redo(); XCTAssertEqual(try writing(sermon).map(\.color), ["green"], "Redo erases them again")
        input.undo(); XCTAssertEqual(try writing(sermon).count, 3)
    }

    func testTheEraserInsideADiagonalsBoxButOffItsLineTakesNothing() throws {
        let (sermon, board, input) = try pensBoard()
        write(board, [[100, 60, 0.5], [400, 300, 0.5]])
        board.configure(model, sermon.uid, input, 800, false)
        input.tool = .eraser; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: 380, y: 80)); board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[380, 80, 0.5]]))
        XCTAssertEqual(try writing(sermon).count, 1, "its box isn't its line")
    }

    func testTheLassoMovesWritingInOneUndoStepAndLosesNothing() throws {
        let (sermon, board, input) = try pensBoard()
        write(board, [[100, 60, 0.5], [160, 60, 0.5]]); write(board, [[500, 200, 0.5], [560, 200, 0.5]], color: "red")
        board.configure(model, sermon.uid, input, 800, false)
        let before = try writing(sermon)
        input.tool = .lasso; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: 60, y: 20))
        board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[60, 20, 0.5], [220, 20, 0.5], [220, 100, 0.5], [60, 100, 0.5]]))
        XCTAssertEqual(board.taken.map(\.stroke.color), ["blue"], "only what the loop holds")
        XCTAssertEqual(input.lassoed, 1)
        let steps = input.undoSteps.count
        board.putDown(by: CGPoint(x: 40, y: 90))
        XCTAssertEqual(input.lassoed, 0)
        let moved = try writing(sermon)
        XCTAssertEqual(moved.count, 2, "moved, not copied or lost")
        let blue = try XCTUnwrap(moved.first { $0.color == "blue" }), was = try XCTUnwrap(before.first { $0.color == "blue" })
        XCTAssertGreaterThan(blue.points[0][1], was.points[0][1] + 50)
        XCTAssertEqual(moved.first { $0.color == "red" }, before.first { $0.color == "red" }, "the other stroke stays")
        XCTAssertEqual(input.undoSteps.count, steps + 1, "one step")
        input.undo()
        let back = try writing(sermon)
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(back.first { $0.color == "blue" }?.points[0][1], was.points[0][1], "where it was")
        input.redo()
        XCTAssertEqual(try writing(sermon).first { $0.color == "blue" }?.points[0][1], blue.points[0][1])
        XCTAssertEqual(try writing(sermon).count, 2)
    }

    func testTheLassosDeleteComesBackWithUndo() throws {
        let (sermon, board, input) = try pensBoard()
        write(board, [[100, 60, 0.5], [160, 60, 0.5]])
        board.configure(model, sermon.uid, input, 800, false)
        input.tool = .lasso; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: 60, y: 20))
        board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[60, 20, 0.5], [220, 20, 0.5], [220, 100, 0.5], [60, 100, 0.5]]))
        board.deleteTaken()
        XCTAssertTrue(try writing(sermon).isEmpty)
        input.undo()
        XCTAssertEqual(try writing(sermon).count, 1)
    }

    func testTheLassoLetsGoWhenAnotherToolIsChosen() throws {
        let (sermon, board, input) = try pensBoard()
        write(board, [[100, 60, 0.5], [160, 60, 0.5]])
        board.configure(model, sermon.uid, input, 800, false)
        input.tool = .lasso; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: 60, y: 20))
        board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[60, 20, 0.5], [220, 20, 0.5], [220, 100, 0.5], [60, 100, 0.5]]))
        XCTAssertFalse(board.lifted.isHidden)
        input.tool = .pen; board.configure(model, sermon.uid, input, 800, false)
        XCTAssertTrue(board.lifted.isHidden); XCTAssertEqual(input.lassoed, 0)
        XCTAssertEqual(try writing(sermon).count, 1)
    }

    func testTheHighlighterOnAPageIsAMarkerStroke() throws {
        let (sermon, board, input) = try pensBoard()
        input.tool = .highlighter; board.configure(model, sermon.uid, input, 800, false)
        write(board, [[100, 60, 0.5], [300, 60, 0.5]], tool: "marker", color: "gold")
        XCTAssertEqual(try writing(sermon).map(\.tool), ["marker"])
    }

    func testTheHighlighterAcrossPrintedWordsIsARealHighlightUndoRedoable() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let input = SermonScrollInput(), board = SermonScrollBoard()
        input.model = model; input.session = sermon.uid
        board.configure(model, sermon.uid, input, 800, false)
        input.tool = .highlighter; board.configure(model, sermon.uid, input, 800, false)
        let verse = try XCTUnwrap(board.layout.blocks.first { $0.text != nil })
        let at = try XCTUnwrap(verse.geometry?.place(verse: 1, offset: 8))
        let y = at.origin.y + at.em * 0.5
        write(board, [[at.origin.x, y, 0.5], [at.origin.x + 60, y, 0.5]], tool: "marker", color: "gold")
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        func lit() -> Int { actions.liveMarks(#Predicate { $0.book == "Example" }).count }
        _ = chapter
        XCTAssertEqual(lit(), 1, "a highlight on the verse, as on the Bible")
        board.configure(model, sermon.uid, input, 800, false)
        XCTAssertTrue(try writing(sermon).isEmpty, "no stroke kept")
        input.undo(); XCTAssertEqual(lit(), 0)
        input.redo(); XCTAssertEqual(lit(), 1)
        input.tool = .eraser; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: at.origin.x, y: y)); board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[at.origin.x, y, 0.5], [at.origin.x + 60, y, 0.5]]))
        XCTAssertEqual(lit(), 0, "the eraser takes it off")
        input.undo(); XCTAssertEqual(lit(), 1, "and Undo brings it back")
    }

    func testWipingWritingOffAHighlightedVerseKeepsTheHighlight() throws {
        let sermon = try actions.startSermon()
        try actions.setMainPassage(sermon, .init(book: "Example", chapter: 1, verse: 1))
        let input = SermonScrollInput(), board = SermonScrollBoard()
        input.model = model; input.session = sermon.uid
        board.configure(model, sermon.uid, input, 800, false)
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        _ = try actions.highlight(anchor(1), color: "gold", in: chapter)
        func lit() -> Int { actions.liveMarks(#Predicate { $0.book == "Example" }).count }
        let verse = try XCTUnwrap(board.layout.blocks.first { $0.text != nil })
        let at = try XCTUnwrap(verse.geometry?.place(verse: 1, offset: 8))
        let y = at.origin.y + at.em * 0.5
        write(board, [[at.origin.x, y, 0.5], [at.origin.x + 60, y + 2, 0.5]], color: "red")
        board.configure(model, sermon.uid, input, 800, false)
        XCTAssertEqual(actions.inks(book: "Example", chapter: 1).flatMap { actions.drawnStrokes($0) }.count, 1)
        input.tool = .eraser; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: at.origin.x, y: y)); board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[at.origin.x, y, 0.5], [at.origin.x + 60, y, 0.5]]))
        XCTAssertTrue(actions.inks(book: "Example", chapter: 1).flatMap { actions.drawnStrokes($0) }.isEmpty, "the ink goes")
        XCTAssertEqual(lit(), 1, "the highlight stays")
    }

    func testAPutDownThatCantBeSavedLeavesTheWritingWhereItWas() throws {
        let (sermon, board, input) = try pensBoard()
        write(board, [[100, 60, 0.5], [160, 60, 0.5]])
        board.configure(model, sermon.uid, input, 800, false)
        input.tool = .lasso; board.configure(model, sermon.uid, input, 800, false)
        board.begin(CGPoint(x: 60, y: 20))
        board.finish(.init(tool: "pen", color: "ink", size: 1, points: [[60, 20, 0.5], [220, 20, 0.5], [220, 100, 0.5], [60, 100, 0.5]]))
        input.writing = true   // the queue refuses: "Wait for the pen to lift"
        board.putDown(by: CGPoint(x: 40, y: 90))
        input.writing = false
        XCTAssertEqual(try writing(sermon).count, 1)
        XCTAssertTrue(input.pending.isEmpty, "no copy waits to be written later")
    }

    func testAStrokeOnAPageIsDrawnWithoutANewLayoutAndTheBibleWaitsForTheScroll() throws {
        let (sermon, board, input) = try pensBoard()
        model.sermonScrollUID = sermon.uid; model.openPage(.sermonScroll(sermon.uid))
        XCTAssertTrue(model.sermonScrollInFront)
        write(board, [[100, 60, 0.5], [160, 60, 0.5]])
        board.configure(model, sermon.uid, input, 800, false)
        let revision = model.writingRevision
        write(board, [[100, 120, 0.5], [160, 120, 0.5]], color: "red")
        XCTAssertEqual(model.writingRevision, revision, "the reader isn't worked out again for every stroke")
        XCTAssertTrue(model.scrollWritingWaiting)
        board.update(model, sermon.uid, input, 800, false)
        XCTAssertTrue(input.justKept.isEmpty)
        XCTAssertTrue(board.layout.blocks.contains { $0.drawing?.strokes.contains { $0.color == "red" } == true }, "the stroke shows at once")
        model.settleScrollWriting()
        XCTAssertEqual(model.writingRevision, revision + 1, "and is told when the scroll leaves the front")
        XCTAssertFalse(model.scrollWritingWaiting)
    }

    // MARK: Lane tall-pages

    private func tallSermonPage(height: Int, strokes: [DrawingData.Stroke]) throws -> (sermon: SermonSession, drop: String, leaf: WritingLeaf, anchor: Anchor) {
        let sermon = try actions.startSermon(), a = try anchor(2)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: a)
        let leaf = try actions.sermonLeaf(sermon, anchor: a)
        try actions.writeLeaf(leaf, page: drop.uid, baseline: [], drawing: DrawingData(height: height, paper: "plain", strokes: strokes))
        return (sermon, drop.uid, leaf, a)
    }

    /// The scroll lays a continuation out at its parent's join, as the reader does: 6,000 for a page
    /// that never grew, though its last stroke is drawn 10 units past its foot (every stored
    /// continuation stays where it was), and the parent's own height once it has been grown past that.
    func testTheScrollLaysAContinuationOutAtItsParentsJoin() throws {
        for stored in [6000, 9000] {
            let wide = DrawingData.Stroke(tool: "marker", color: "gold", size: 20, points: [[300, Double(stored) - 100, 0.5], [320, Double(stored), 0.5]])
            let made = try tallSermonPage(height: stored, strokes: [wide])
            try actions.writeLeaf(made.leaf, page: "child", baseline: [],
                drawing: DrawingData(height: 150, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[100, 20, 0.5], [200, 40, 0.5]])]),
                continuationOf: made.drop)
            XCTAssertEqual(actions.leafPages(made.leaf).first { $0.0 == made.drop }?.1.height, stored, "its height isn't its ink's outline")
            let blocks = scrollLayout(made.sermon, width: 800).blocks.filter { $0.drawing != nil }
            let parent = try XCTUnwrap(blocks.first { $0.page == made.drop }), child = try XCTUnwrap(blocks.first { $0.page == "child" })
            let scale = Double(parent.frame.width) / 1000
            XCTAssertEqual(Double(child.frame.minY - parent.frame.minY), Double(stored) * scale, accuracy: 0.01, "a parent \(stored) tall")
            // The reader's blocks agree with the scroll.
            XCTAssertEqual(LeafContinuation.join(height: try XCTUnwrap(parent.drawing).height), Double(stored))
        }
    }

    /// A stroke wholly below the tallest page (24,010 to 24,100) on a sermon's 23,800 page with no
    /// continuation: the scroll's writer skips a part with no ink, and still keeps the parent 24,000
    /// tall in the same save, so the stroke shows at 24,010, where it was drawn. Words typed at
    /// y 8,000 on it then stay on it; words typed below the tallest page go on a new page.
    func testTheSermonWritersKeepATallParentsHeightAndTypeOnAGrownPage() throws {
        let made = try tallSermonPage(height: 23_800, strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [200, 220, 0.5]])])
        _ = try actions.writeSermonLeaf(made.sermon, drop: made.drop, anchor: made.anchor,
            stroke: .init(tool: "pen", color: "ink", size: 4, points: [[70, 24_010, 0.5], [80, 24_100, 0.7]]))
        XCTAssertEqual(actions.leafPageGeometries(made.leaf)[made.drop]?.height, 24_000, "the parent's height is stored, though none of the stroke is on it")
        let child = try XCTUnwrap(actions.leafPageGeometries(made.leaf).first { $0.value.continuationOf == made.drop }?.key)
        var pages = actions.leafPages(made.leaf)
        XCTAssertEqual(pages.first { $0.0 == made.drop }?.1.strokes.count, 1)
        XCTAssertEqual(pages.first { $0.0 == made.drop }?.1.height, 24_000)
        XCTAssertEqual(pages.first { $0.0 == child }?.1.strokes.first?.points.map { $0[1] }, [10, 100])
        let blocks = scrollLayout(made.sermon, width: 800).blocks.filter { $0.drawing != nil }
        let parent = try XCTUnwrap(blocks.first { $0.page == made.drop }), below = try XCTUnwrap(blocks.first { $0.page == child })
        let scale = Double(parent.frame.width) / 1000
        XCTAssertEqual(Double(below.frame.minY - parent.frame.minY) / scale + 10, 24_010, accuracy: 0.05, "the ink shows where it was drawn")
        // Typed at y 8,000 on the grown page: on it, and no new page.
        let count = actions.leafPageGeometries(made.leaf).count
        _ = try actions.writeSermonText(made.sermon, drop: made.drop, anchor: made.anchor, x: 100, y: 8000, text: "Typed low on a long page", uid: UUID().uuidString.lowercased())
        pages = actions.leafPages(made.leaf)
        XCTAssertEqual(actions.leafPageGeometries(made.leaf).count, count, "no new page")
        XCTAssertEqual(pages.first { $0.0 == made.drop }?.1.texts.map(\.y), [8000])
        // Typed below the tallest page of a tall page with no continuation: a new page, the parent kept 24,000 tall.
        let other = try tallSermonPage(height: 12_000, strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [200, 220, 0.5]])])
        _ = try actions.writeSermonText(other.sermon, drop: other.drop, anchor: other.anchor, x: 100, y: 24_010, text: "Past the foot", uid: UUID().uuidString.lowercased())
        XCTAssertEqual(actions.leafPageGeometries(other.leaf)[other.drop]?.height, 24_000)
        let typed = try XCTUnwrap(actions.leafPageGeometries(other.leaf).first { $0.value.continuationOf == other.drop }?.key)
        XCTAssertEqual(actions.leafPages(other.leaf).first { $0.0 == typed }?.1.texts.map(\.y), [10])
    }
}
